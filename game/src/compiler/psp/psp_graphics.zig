//! Pure-Zig linear 8bpp + RGBA8888 CLUT image extractor for PSP
//! *Genso Suikoden I & II* (`ULJM-05086`, `gsd1.bin`).
//!
//! Verified statically against `ULJM-05086` v2.00:
//! - PSP textures in `gsd1.bin` are linear (unswizzled) 8bpp indexed planes
//!   paired with 256-entry RGBA8888 (`[R, G, B, A]`) CLUTs (`0x400` bytes each).
//! - Widescreen screens (`0x22000` bytes) use a 512-pixel power-of-two texture
//!   stride for the native 480x272 PSP framebuffer; extracting columns `0..480`
//!   recovers exact 480x272 PNGs without the 32-pixel stride padding.
const std = @import("std");
const psp_iso = @import("psp_iso.zig");
const rgba_png = @import("compiler_shared").rgba_png;
const zon = @import("compiler_shared").zon_fmt;

pub const clut256_bytes: usize = 256 * 4;
pub const portrait_dim: u32 = 64;
pub const portrait_bytes: usize = portrait_dim * portrait_dim;
pub const page128_dim: u32 = 128;
pub const page128_bytes: usize = page128_dim * page128_dim;
pub const screen_stride: u32 = 512;
pub const screen_width: u32 = 480;
pub const screen_height: u32 = 272;
pub const screen_bytes: usize = screen_stride * screen_height;

pub const Section2Slot = struct {
    count: u32,
    offset: u32,
};

pub const Section2Header = struct {
    slots: [12]Section2Slot,
};

pub const ExportedImage = struct {
    source: []const u8,
    index: u32,
    width: u32,
    height: u32,
    file: []const u8,
    png_sha256: [64]u8,
};

pub const GraphicsSummary = struct {
    images_written: usize,
    sources_processed: usize,
};

pub fn parseSection2Header(sec2: []const u8) !Section2Header {
    if (sec2.len < 0x60) return error.Section2TooShort;
    var hdr: Section2Header = undefined;
    for (0..12) |i| {
        hdr.slots[i] = .{
            .count = std.mem.readInt(u32, sec2[i * 8 ..][0..4], .little),
            .offset = std.mem.readInt(u32, sec2[i * 8 + 4 ..][0..4], .little),
        };
    }
    return hdr;
}

pub fn readOffsetTable(allocator: std.mem.Allocator, data: []const u8, base_off: u32, count: u32) ![]u32 {
    const start: usize = base_off;
    const needed = try std.math.mul(usize, count, 4);
    const end = try std.math.add(usize, start, needed);
    if (end > data.len) return error.OffsetTableOutOfBounds;
    const out = try allocator.alloc(u32, count);
    for (0..count) |i| {
        out[i] = std.mem.readInt(u32, data[start + i * 4 ..][0..4], .little);
    }
    return out;
}

pub fn decodeClut256(clut_bytes: []const u8) ![256]rgba_png.Pixel {
    if (clut_bytes.len < clut256_bytes) return error.ClutTooShort;
    var pal: [256]rgba_png.Pixel = undefined;
    for (0..256) |i| {
        pal[i] = .{
            clut_bytes[i * 4 + 0],
            clut_bytes[i * 4 + 1],
            clut_bytes[i * 4 + 2],
            clut_bytes[i * 4 + 3],
        };
    }
    return pal;
}

pub fn render8bppPng(
    allocator: std.mem.Allocator,
    indices: []const u8,
    stride: u32,
    width: u32,
    height: u32,
    clut_bytes: []const u8,
) ![]u8 {
    if (width == 0 or height == 0 or stride < width) return error.InvalidDimensions;
    const needed = try std.math.mul(usize, stride, height);
    if (indices.len < needed) return error.PixelBufferTooShort;
    const pal = try decodeClut256(clut_bytes);
    const pixels = try allocator.alloc(rgba_png.Pixel, try std.math.mul(usize, width, height));
    defer allocator.free(pixels);
    for (0..height) |y| {
        const src_row = indices[y * stride ..][0..width];
        const dst_row = pixels[y * width ..][0..width];
        for (src_row, dst_row) |idx, *px| {
            px.* = pal[idx];
        }
    }
    return try rgba_png.encode(allocator, width, height, pixels);
}

fn writePngAndRecord(
    io: std.Io,
    allocator: std.mem.Allocator,
    out_dir: []const u8,
    rel_path: []const u8,
    source_label: []const u8,
    index: u32,
    width: u32,
    height: u32,
    png_bytes: []const u8,
    records: *std.ArrayList(ExportedImage),
) !void {
    const full = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel_path });
    defer allocator.free(full);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = full, .data = png_bytes });

    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(png_bytes, &digest, .{});
    try records.append(allocator, .{
        .source = try allocator.dupe(u8, source_label),
        .index = index,
        .width = width,
        .height = height,
        .file = try allocator.dupe(u8, rel_path),
        .png_sha256 = std.fmt.bytesToHex(digest, .lower),
    });
}

fn writeImageManifest(
    io: std.Io,
    allocator: std.mem.Allocator,
    out_dir: []const u8,
    name: []const u8,
    category: []const u8,
    records: []const ExportedImage,
) !void {
    const path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, name });
    defer allocator.free(path);
    const body = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-graphics/1",
        .category = category,
        .count = records.len,
        .images = records,
    });
    defer allocator.free(body);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = body });
}

fn freeRecords(allocator: std.mem.Allocator, records: *std.ArrayList(ExportedImage)) void {
    for (records.items) |r| {
        allocator.free(r.source);
        allocator.free(r.file);
    }
    records.deinit(allocator);
}

/// Export all 130 `g1_main.bin` portraits plus the 78 playable character `.bin` portraits.
pub fn exportPortraits(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, out_dir: []const u8) !GraphicsSummary {
    var gsd = try iso.openGsd(io, allocator, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    const sub = try std.fmt.allocPrint(allocator, "{s}/portraits", .{out_dir});
    defer allocator.free(sub);
    try cwd.createDirPath(io, sub);

    var records: std.ArrayList(ExportedImage) = .empty;
    defer freeRecords(allocator, &records);

    var sources: usize = 0;

    // 1. g1_main.bin: Section-2 slot 0 (130 x 64x64 8bpp) + slot 5 (130 x RGBA8888 CLUT).
    {
        const raw = try gsd.extractNamed(io, allocator, &iso.image, "g1_main.bin");
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec2 = try hdr.sec2.slice(raw);
        const s2h = try parseSection2Header(sec2);
        const pix_slot = s2h.slots[0];
        const clut_slot = s2h.slots[5];
        if (pix_slot.count == 0 or pix_slot.count != clut_slot.count) return error.InvalidPortraitPack;

        const pix_offs = try readOffsetTable(allocator, sec2, pix_slot.offset, pix_slot.count);
        defer allocator.free(pix_offs);
        const clut_offs = try readOffsetTable(allocator, sec2, clut_slot.offset, clut_slot.count);
        defer allocator.free(clut_offs);

        for (0..pix_slot.count) |i| {
            const po: usize = pix_offs[i];
            const co: usize = clut_offs[i];
            if (po + portrait_bytes > sec2.len or co + clut256_bytes > sec2.len) return error.PortraitSliceOutOfBounds;
            const png = try render8bppPng(allocator, sec2[po .. po + portrait_bytes], portrait_dim, portrait_dim, portrait_dim, sec2[co .. co + clut256_bytes]);
            defer allocator.free(png);
            const rel = try std.fmt.allocPrint(allocator, "portraits/main_{d:0>3}.png", .{i});
            defer allocator.free(rel);
            try writePngAndRecord(io, allocator, out_dir, rel, "gsd1/g1_main.bin", @intCast(i), portrait_dim, portrait_dim, png, &records);
        }
        sources += 1;
    }

    // 2. All 78 playable character `.bin` files (`u[12] == u[11] + 0x1000`, `len == u[12] + 0x400`).
    for (gsd.entries) |entry| {
        const raw = try gsd.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        if (hdr.sec1.length < 0x40) continue;
        const sec1 = try hdr.sec1.slice(raw);
        const portrait_off = std.mem.readInt(u32, sec1[11 * 4 ..][0..4], .little);
        const clut_off = std.mem.readInt(u32, sec1[12 * 4 ..][0..4], .little);
        if (portrait_off == 0 or clut_off != portrait_off + portrait_bytes or sec1.len != clut_off + clut256_bytes) continue;

        const png = try render8bppPng(allocator, sec1[portrait_off .. portrait_off + portrait_bytes], portrait_dim, portrait_dim, portrait_dim, sec1[clut_off .. clut_off + clut256_bytes]);
        defer allocator.free(png);
        const stem = if (std.mem.endsWith(u8, entry.name, ".bin")) entry.name[0 .. entry.name.len - 4] else entry.name;
        const rel = try std.fmt.allocPrint(allocator, "portraits/char_{s}.png", .{stem});
        defer allocator.free(rel);
        const src_label = try std.fmt.allocPrint(allocator, "gsd1/{s}", .{entry.name});
        defer allocator.free(src_label);
        try writePngAndRecord(io, allocator, out_dir, rel, src_label, 0, portrait_dim, portrait_dim, png, &records);
        sources += 1;
    }

    try writeImageManifest(io, allocator, out_dir, "portraits/manifest.zon", "portraits", records.items);
    return .{ .images_written = records.items.len, .sources_processed = sources };
}

/// Export PSP widescreen screens (`logo.bin`, `omake.bin`, `save.bin`),
/// Stone Tablet pages (`stone.bin`), and window frame sheets (`gsd1_window_csr_0..4.bin`).
pub fn exportScreens(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, out_dir: []const u8) !GraphicsSummary {
    var gsd = try iso.openGsd(io, allocator, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    const sub = try std.fmt.allocPrint(allocator, "{s}/screens", .{out_dir});
    defer allocator.free(sub);
    try cwd.createDirPath(io, sub);

    var records: std.ArrayList(ExportedImage) = .empty;
    defer freeRecords(allocator, &records);
    var sources: usize = 0;

    // 1. Widescreen 480x272 screens (stride 512, 0x22000 bytes) in logo.bin, omake.bin, save.bin.
    const wide_sources = [_]struct { member: []const u8, prefix: []const u8 }{
        .{ .member = "logo.bin", .prefix = "logo" },
        .{ .member = "omake.bin", .prefix = "omake" },
        .{ .member = "save.bin", .prefix = "save" },
    };
    for (wide_sources) |ws| {
        const raw = try gsd.extractNamed(io, allocator, &iso.image, ws.member);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec2 = try hdr.sec2.slice(raw);
        const s2h = try parseSection2Header(sec2);
        const img_slot = s2h.slots[3];
        const clut_slot = s2h.slots[5];
        if (img_slot.count == 0 or clut_slot.count == 0) continue;

        const img_offs = try readOffsetTable(allocator, sec2, img_slot.offset, img_slot.count);
        defer allocator.free(img_offs);
        const clut_offs = try readOffsetTable(allocator, sec2, clut_slot.offset, clut_slot.count);
        defer allocator.free(clut_offs);

        var next_end: usize = sec2.len;
        for (4..12) |s| {
            if (s2h.slots[s].count > 0 and s2h.slots[s].offset > img_slot.offset and s2h.slots[s].offset < next_end) {
                next_end = s2h.slots[s].offset;
            }
        }

        for (0..img_slot.count) |i| {
            const start: usize = img_offs[i];
            const end: usize = if (i + 1 < img_slot.count) img_offs[i + 1] else next_end;
            if (end <= start or end - start != screen_bytes) continue;
            const ci: usize = if (i < clut_offs.len) i else 0;
            const co: usize = clut_offs[ci];
            if (co + clut256_bytes > sec2.len) return error.ClutOutOfBounds;

            const png = try render8bppPng(allocator, sec2[start..end], screen_stride, screen_width, screen_height, sec2[co .. co + clut256_bytes]);
            defer allocator.free(png);
            const rel = try std.fmt.allocPrint(allocator, "screens/{s}_{d:0>3}.png", .{ ws.prefix, i });
            defer allocator.free(rel);
            const src_label = try std.fmt.allocPrint(allocator, "gsd1/{s}", .{ws.member});
            defer allocator.free(src_label);
            try writePngAndRecord(io, allocator, out_dir, rel, src_label, @intCast(i), screen_width, screen_height, png, &records);
        }
        sources += 1;
    }

    // 2. stone.bin: 18 x 128x128 Stone Tablet of Stars pages (slot 3 + slot 5 CLUT).
    {
        const raw = try gsd.extractNamed(io, allocator, &iso.image, "stone.bin");
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec2 = try hdr.sec2.slice(raw);
        const s2h = try parseSection2Header(sec2);
        const img_slot = s2h.slots[3];
        const clut_slot = s2h.slots[5];
        const img_offs = try readOffsetTable(allocator, sec2, img_slot.offset, img_slot.count);
        defer allocator.free(img_offs);
        const clut_offs = try readOffsetTable(allocator, sec2, clut_slot.offset, clut_slot.count);
        defer allocator.free(clut_offs);
        const co: usize = clut_offs[0];
        for (0..img_slot.count) |i| {
            const po: usize = img_offs[i];
            if (po + page128_bytes > sec2.len or co + clut256_bytes > sec2.len) return error.PageOutOfBounds;
            const png = try render8bppPng(allocator, sec2[po .. po + page128_bytes], page128_dim, page128_dim, page128_dim, sec2[co .. co + clut256_bytes]);
            defer allocator.free(png);
            const rel = try std.fmt.allocPrint(allocator, "screens/stone_{d:0>2}.png", .{i});
            defer allocator.free(rel);
            try writePngAndRecord(io, allocator, out_dir, rel, "gsd1/stone.bin", @intCast(i), page128_dim, page128_dim, png, &records);
        }
        sources += 1;
    }

    // 3. Window border/cursor sheets (`gsd1_window_csr_0..4.bin` + `gsd1_window_col_0.bin`).
    {
        const col_raw = try gsd.extractNamed(io, allocator, &iso.image, "gsd1_window_col_0.bin");
        defer allocator.free(col_raw);
        const col_hdr = try psp_iso.parseBinHeader(col_raw);
        const col_sec = try col_hdr.sec1.slice(col_raw);
        if (col_sec.len < clut256_bytes) return error.ClutTooShort;

        for (0..5) |i| {
            const member = try std.fmt.allocPrint(allocator, "gsd1_window_csr_{d}.bin", .{i});
            defer allocator.free(member);
            const raw = try gsd.extractNamed(io, allocator, &iso.image, member);
            defer allocator.free(raw);
            const hdr = try psp_iso.parseBinHeader(raw);
            const sec1 = try hdr.sec1.slice(raw);
            const png = try render8bppPng(allocator, sec1[0..page128_bytes], page128_dim, page128_dim, page128_dim, col_sec[0..clut256_bytes]);
            defer allocator.free(png);
            const rel = try std.fmt.allocPrint(allocator, "screens/window_csr_{d}.png", .{i});
            defer allocator.free(rel);
            const src_label = try std.fmt.allocPrint(allocator, "gsd1/{s}", .{member});
            defer allocator.free(src_label);
            try writePngAndRecord(io, allocator, out_dir, rel, src_label, @intCast(i), page128_dim, page128_dim, png, &records);
            sources += 1;
        }
    }

    try writeImageManifest(io, allocator, out_dir, "screens/manifest.zon", "screens", records.items);
    return .{ .images_written = records.items.len, .sources_processed = sources };
}

/// Export all 3 Suikoden I duels (`pan_teo.bin`, `shu_kwa.bin`, `shu_teo.bin`):
/// 3 sky/backdrop pages, 2 fighter face/ground atlases, and 1 HUD health-bar sheet per duel.
pub fn exportDuels(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, out_dir: []const u8) !GraphicsSummary {
    var gsd = try iso.openGsd(io, allocator, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    const sub = try std.fmt.allocPrint(allocator, "{s}/duels", .{out_dir});
    defer allocator.free(sub);
    try cwd.createDirPath(io, sub);

    var records: std.ArrayList(ExportedImage) = .empty;
    defer freeRecords(allocator, &records);

    const duel_names = [_]struct { member: []const u8, stem: []const u8 }{
        .{ .member = "pan_teo.bin", .stem = "pan_teo" },
        .{ .member = "shu_kwa.bin", .stem = "shu_kwa" },
        .{ .member = "shu_teo.bin", .stem = "shu_teo" },
    };

    for (duel_names) |duel| {
        const raw = try gsd.extractNamed(io, allocator, &iso.image, duel.member);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec1 = try hdr.sec1.slice(raw);
        if (sec1.len < 11 * 4) return error.DuelHeaderTooShort;

        var u: [11]u32 = undefined;
        for (0..11) |i| u[i] = std.mem.readInt(u32, sec1[i * 4 ..][0..4], .little);
        const src_label = try std.fmt.allocPrint(allocator, "gsd1/{s}", .{duel.member});
        defer allocator.free(src_label);

        // u[4]: 3 sky/backdrop 128x128 pages + u[5]: sky CLUT
        const sky_offs = try readOffsetTable(allocator, sec1, u[4], 3);
        defer allocator.free(sky_offs);
        const sky_clut: usize = u[5];
        for (0..3) |i| {
            const po: usize = sky_offs[i];
            const png = try render8bppPng(allocator, sec1[po .. po + page128_bytes], page128_dim, page128_dim, page128_dim, sec1[sky_clut .. sky_clut + clut256_bytes]);
            defer allocator.free(png);
            const rel = try std.fmt.allocPrint(allocator, "duels/{s}_sky_{d}.png", .{ duel.stem, i });
            defer allocator.free(rel);
            try writePngAndRecord(io, allocator, out_dir, rel, src_label, @intCast(i), page128_dim, page128_dim, png, &records);
        }

        // u[6]: 2 fighter 128x128 atlases + u[7]: 2 fighter CLUTs
        const f_offs = try readOffsetTable(allocator, sec1, u[6], 2);
        defer allocator.free(f_offs);
        const fc_offs = try readOffsetTable(allocator, sec1, u[7], 2);
        defer allocator.free(fc_offs);
        for (0..2) |i| {
            const po: usize = f_offs[i];
            const co: usize = fc_offs[i];
            const png = try render8bppPng(allocator, sec1[po .. po + page128_bytes], page128_dim, page128_dim, page128_dim, sec1[co .. co + clut256_bytes]);
            defer allocator.free(png);
            const rel = try std.fmt.allocPrint(allocator, "duels/{s}_fighter_{d}.png", .{ duel.stem, i });
            defer allocator.free(rel);
            try writePngAndRecord(io, allocator, out_dir, rel, src_label, @intCast(3 + i), page128_dim, page128_dim, png, &records);
        }

        // u[8]: HUD health-bar 128x128 sheet + u[9]: HUD CLUT
        const hud_po: usize = u[8];
        const hud_co: usize = u[9];
        const hud_png = try render8bppPng(allocator, sec1[hud_po .. hud_po + page128_bytes], page128_dim, page128_dim, page128_dim, sec1[hud_co .. hud_co + clut256_bytes]);
        defer allocator.free(hud_png);
        const hud_rel = try std.fmt.allocPrint(allocator, "duels/{s}_hud.png", .{duel.stem});
        defer allocator.free(hud_rel);
        try writePngAndRecord(io, allocator, out_dir, hud_rel, src_label, 5, page128_dim, page128_dim, hud_png, &records);
    }

    try writeImageManifest(io, allocator, out_dir, "duels/manifest.zon", "duels", records.items);
    return .{ .images_written = records.items.len, .sources_processed = duel_names.len };
}

/// Export all 9 Suikoden I war scenarios (`war_*.bin`): war portraits and 128x128 sheets.
pub fn exportWars(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, out_dir: []const u8) !GraphicsSummary {
    var gsd = try iso.openGsd(io, allocator, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    const sub = try std.fmt.allocPrint(allocator, "{s}/war", .{out_dir});
    defer allocator.free(sub);
    try cwd.createDirPath(io, sub);

    var records: std.ArrayList(ExportedImage) = .empty;
    defer freeRecords(allocator, &records);
    var sources: usize = 0;

    for (gsd.entries) |entry| {
        if (!std.mem.startsWith(u8, entry.name, "war_") or !std.mem.endsWith(u8, entry.name, ".bin")) continue;
        const stem = entry.name[0 .. entry.name.len - 4];
        const scen_dir = try std.fmt.allocPrint(allocator, "{s}/war/{s}", .{ out_dir, stem });
        defer allocator.free(scen_dir);
        try cwd.createDirPath(io, scen_dir);

        const raw = try gsd.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec1 = try hdr.sec1.slice(raw);
        if (sec1.len < 11 * 4) return error.WarHeaderTooShort;

        var u: [11]u32 = undefined;
        for (0..11) |i| u[i] = std.mem.readInt(u32, sec1[i * 4 ..][0..4], .little);
        const src_label = try std.fmt.allocPrint(allocator, "gsd1/{s}", .{entry.name});
        defer allocator.free(src_label);

        // War portraits: u[0] count, u[1] pixel offset table, u[2] CLUT offset table.
        const p_count = u[0];
        const p_offs = try readOffsetTable(allocator, sec1, u[1], p_count);
        defer allocator.free(p_offs);
        const c_offs = try readOffsetTable(allocator, sec1, u[2], p_count);
        defer allocator.free(c_offs);
        for (0..p_count) |i| {
            const po: usize = p_offs[i];
            const co: usize = c_offs[i];
            const png = try render8bppPng(allocator, sec1[po .. po + portrait_bytes], portrait_dim, portrait_dim, portrait_dim, sec1[co .. co + clut256_bytes]);
            defer allocator.free(png);
            const rel = try std.fmt.allocPrint(allocator, "war/{s}/portrait_{d:0>3}.png", .{ stem, i });
            defer allocator.free(rel);
            try writePngAndRecord(io, allocator, out_dir, rel, src_label, @intCast(i), portrait_dim, portrait_dim, png, &records);
        }

        // War 128x128 sprite/map sheets: u[5] count (4), u[6] sheet offsets, u[7] CLUT count (5), u[8] CLUT offsets.
        const s_count = u[5];
        const sc_count = u[7];
        if (s_count > 0 and sc_count > 0) {
            const s_offs = try readOffsetTable(allocator, sec1, u[6], s_count);
            defer allocator.free(s_offs);
            const sc_offs = try readOffsetTable(allocator, sec1, u[8], sc_count);
            defer allocator.free(sc_offs);
            const co: usize = sc_offs[0];
            for (0..s_count) |i| {
                const po: usize = s_offs[i];
                if (po + page128_bytes > sec1.len) continue;
                const png = try render8bppPng(allocator, sec1[po .. po + page128_bytes], page128_dim, page128_dim, page128_dim, sec1[co .. co + clut256_bytes]);
                defer allocator.free(png);
                const rel = try std.fmt.allocPrint(allocator, "war/{s}/sheet_{d}.png", .{ stem, i });
                defer allocator.free(rel);
                try writePngAndRecord(io, allocator, out_dir, rel, src_label, @intCast(p_count + i), page128_dim, page128_dim, png, &records);
            }
        }
        sources += 1;
    }

    try writeImageManifest(io, allocator, out_dir, "war/manifest.zon", "war", records.items);
    return .{ .images_written = records.items.len, .sources_processed = sources };
}

fn exportCharSpriteGroup(
    io: std.Io,
    allocator: std.mem.Allocator,
    sec1: []const u8,
    group_off: u32,
    out_dir: []const u8,
    stem: []const u8,
    kind: []const u8,
    src_label: []const u8,
    records: *std.ArrayList(ExportedImage),
) !void {
    const base: usize = group_off;
    if (base == 0 or base + 10 * 4 > sec1.len) return;
    const pix_tbl = std.mem.readInt(u32, sec1[base + 7 * 4 ..][0..4], .little);
    const clut_tbl = std.mem.readInt(u32, sec1[base + 8 * 4 ..][0..4], .little);
    if (pix_tbl == 0 or clut_tbl == 0 or clut_tbl <= pix_tbl or clut_tbl + 4 > sec1.len) return;

    const clut_off = std.mem.readInt(u32, sec1[clut_tbl..][0..4], .little);
    if (clut_off == 0 or clut_off + clut256_bytes > sec1.len) return;

    const page_count = (clut_tbl - pix_tbl) / page128_bytes;
    if (page_count == 0 or page_count > 8) return;

    for (0..page_count) |pi| {
        if (pix_tbl + pi * 4 + 4 > sec1.len) break;
        const po = std.mem.readInt(u32, sec1[pix_tbl + pi * 4 ..][0..4], .little);
        if (po == 0 or po + page128_bytes > sec1.len) break;
        const png = try render8bppPng(allocator, sec1[po .. po + page128_bytes], page128_dim, page128_dim, page128_dim, sec1[clut_off .. clut_off + clut256_bytes]);
        defer allocator.free(png);
        const rel = try std.fmt.allocPrint(allocator, "characters/{s}_{s}_{d}.png", .{ stem, kind, pi });
        defer allocator.free(rel);
        try writePngAndRecord(io, allocator, out_dir, rel, src_label, @intCast(pi), page128_dim, page128_dim, png, records);
    }
}

/// Export all 78 playable character `.bin` battle sprite sheets (`u[9]`),
/// field sprite sheets (`u[10]`), and 64x64 portraits (`u[11]`/`u[12]`).
pub fn exportCharacters(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, out_dir: []const u8) !GraphicsSummary {
    var gsd = try iso.openGsd(io, allocator, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    const sub = try std.fmt.allocPrint(allocator, "{s}/characters", .{out_dir});
    defer allocator.free(sub);
    try cwd.createDirPath(io, sub);

    var records: std.ArrayList(ExportedImage) = .empty;
    defer freeRecords(allocator, &records);
    var sources: usize = 0;

    for (gsd.entries) |entry| {
        const raw = try gsd.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        if (hdr.sec1.length < 0x40) continue;
        const sec1 = try hdr.sec1.slice(raw);
        const portrait_off = std.mem.readInt(u32, sec1[11 * 4 ..][0..4], .little);
        const clut_off = std.mem.readInt(u32, sec1[12 * 4 ..][0..4], .little);
        if (portrait_off == 0 or clut_off != portrait_off + portrait_bytes or sec1.len != clut_off + clut256_bytes) continue;

        const stem = if (std.mem.endsWith(u8, entry.name, ".bin")) entry.name[0 .. entry.name.len - 4] else entry.name;
        const src_label = try std.fmt.allocPrint(allocator, "gsd1/{s}", .{entry.name});
        defer allocator.free(src_label);

        const battle_off = std.mem.readInt(u32, sec1[9 * 4 ..][0..4], .little);
        const field_off = std.mem.readInt(u32, sec1[10 * 4 ..][0..4], .little);
        try exportCharSpriteGroup(io, allocator, sec1, battle_off, out_dir, stem, "battle", src_label, &records);
        try exportCharSpriteGroup(io, allocator, sec1, field_off, out_dir, stem, "field", src_label, &records);

        const p_png = try render8bppPng(allocator, sec1[portrait_off .. portrait_off + portrait_bytes], portrait_dim, portrait_dim, portrait_dim, sec1[clut_off .. clut_off + clut256_bytes]);
        defer allocator.free(p_png);
        const p_rel = try std.fmt.allocPrint(allocator, "characters/{s}_portrait.png", .{stem});
        defer allocator.free(p_rel);
        try writePngAndRecord(io, allocator, out_dir, p_rel, src_label, 99, portrait_dim, portrait_dim, p_png, &records);
        sources += 1;
    }

    try writeImageManifest(io, allocator, out_dir, "characters/manifest.zon", "characters", records.items);
    return .{ .images_written = records.items.len, .sources_processed = sources };
}

/// Export all 11 world-region 128x128 minimap PNGs from `a_data.bin`..`z_data.bin`
/// (`u[5]` pixels + `u[6]` RGBA8888 CLUT).
pub fn exportWorldMinimaps(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, out_dir: []const u8) !GraphicsSummary {
    var gsd = try iso.openGsd(io, allocator, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    const sub = try std.fmt.allocPrint(allocator, "{s}/world", .{out_dir});
    defer allocator.free(sub);
    try cwd.createDirPath(io, sub);

    var records: std.ArrayList(ExportedImage) = .empty;
    defer freeRecords(allocator, &records);
    var sources: usize = 0;

    for (gsd.entries) |entry| {
        if (!std.mem.endsWith(u8, entry.name, "_data.bin")) continue;
        const raw = try gsd.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec1 = try hdr.sec1.slice(raw);
        if (sec1.len < 8 * 4) continue;

        const pix_off = std.mem.readInt(u32, sec1[5 * 4 ..][0..4], .little);
        const clut_off = std.mem.readInt(u32, sec1[6 * 4 ..][0..4], .little);
        if (pix_off == 0 or clut_off != pix_off + page128_bytes or clut_off + clut256_bytes > sec1.len) continue;

        const png = try render8bppPng(allocator, sec1[pix_off .. pix_off + page128_bytes], page128_dim, page128_dim, page128_dim, sec1[clut_off .. clut_off + clut256_bytes]);
        defer allocator.free(png);
        const stem = entry.name[0 .. entry.name.len - 4];
        const rel = try std.fmt.allocPrint(allocator, "world/{s}_minimap.png", .{stem});
        defer allocator.free(rel);
        const src_label = try std.fmt.allocPrint(allocator, "gsd1/{s}", .{entry.name});
        defer allocator.free(src_label);
        try writePngAndRecord(io, allocator, out_dir, rel, src_label, 0, page128_dim, page128_dim, png, &records);
        sources += 1;
    }

    try writeImageManifest(io, allocator, out_dir, "world/manifest.zon", "world", records.items);
    return .{ .images_written = records.items.len, .sources_processed = sources };
}

/// Export verified 128x128 Section-2 UI & minigame packs (`boot.bin`, `karuta.bin`,
/// `coin.bin`, `wall.bin`, `books.bin`, `azukari.bin`, `bath.bin`, `loading.bin`,
/// `melsel.bin`, `sdtest.bin`, `winsel.bin`).
pub fn exportMinigamesAndUi(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, out_dir: []const u8) !GraphicsSummary {
    var gsd = try iso.openGsd(io, allocator, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    const sub = try std.fmt.allocPrint(allocator, "{s}/minigames", .{out_dir});
    defer allocator.free(sub);
    try cwd.createDirPath(io, sub);

    var records: std.ArrayList(ExportedImage) = .empty;
    defer freeRecords(allocator, &records);
    var sources: usize = 0;

    const packs = [_][]const u8{
        "boot.bin",
        "karuta.bin",
        "coin.bin",
        "wall.bin",
        "books.bin",
        "azukari.bin",
        "bath.bin",
        "loading.bin",
        "melsel.bin",
        "sdtest.bin",
        "winsel.bin",
    };

    for (packs) |member| {
        const raw = try gsd.extractNamed(io, allocator, &iso.image, member);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec2 = try hdr.sec2.slice(raw);
        const s2h = try parseSection2Header(sec2);
        const clut_slot = s2h.slots[5];
        if (clut_slot.count == 0) continue;
        const clut_offs = try readOffsetTable(allocator, sec2, clut_slot.offset, clut_slot.count);
        defer allocator.free(clut_offs);

        const stem = member[0 .. member.len - 4];
        const src_label = try std.fmt.allocPrint(allocator, "gsd1/{s}", .{member});
        defer allocator.free(src_label);

        for ([_]usize{ 1, 3 }) |slot_idx| {
            const slot = s2h.slots[slot_idx];
            if (slot.count == 0) continue;
            const img_offs = try readOffsetTable(allocator, sec2, slot.offset, slot.count);
            defer allocator.free(img_offs);

            var next_end: usize = sec2.len;
            for (slot_idx + 1..12) |s| {
                if (s2h.slots[s].count > 0 and s2h.slots[s].offset > slot.offset and s2h.slots[s].offset < next_end) {
                    next_end = s2h.slots[s].offset;
                }
            }

            for (0..slot.count) |i| {
                const start: usize = img_offs[i];
                const end: usize = if (i + 1 < slot.count) img_offs[i + 1] else next_end;
                if (end <= start or end - start != page128_bytes) continue;
                const ci: usize = if (i < clut_offs.len) i else 0;
                const co: usize = clut_offs[ci];
                if (co + clut256_bytes > sec2.len) continue;
                const png = try render8bppPng(allocator, sec2[start..end], page128_dim, page128_dim, page128_dim, sec2[co .. co + clut256_bytes]);
                defer allocator.free(png);
                const rel = try std.fmt.allocPrint(allocator, "minigames/{s}_s{d}_{d:0>2}.png", .{ stem, slot_idx, i });
                defer allocator.free(rel);
                try writePngAndRecord(io, allocator, out_dir, rel, src_label, @intCast(i), page128_dim, page128_dim, png, &records);
            }
        }
        sources += 1;
    }

    try writeImageManifest(io, allocator, out_dir, "minigames/manifest.zon", "minigames", records.items);
    return .{ .images_written = records.items.len, .sources_processed = sources };
}

pub const FontSummary = struct {
    mapped_codepoints: usize,
    glyph_count: usize,
    atlas_width: u32,
    atlas_height: u32,
};

pub const FontMapping = struct {
    codepoint: u16,
    glyph_index: u16,
};

/// Export the PSP Japanese 16x16 8bpp font (`gsd1_font_jpn_all.bin`):
/// `0x00000..0x1FFFF` is the 65,536-entry UTF-16 BMP -> glyph index table;
/// `0x20000..` holds 1,879 x 16x16 8bpp glyphs rendered with `gsd1_window_col_0.bin`.
pub fn exportFont(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, out_dir: []const u8) !FontSummary {
    var gsd = try iso.openGsd(io, allocator, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    const sub = try std.fmt.allocPrint(allocator, "{s}/font", .{out_dir});
    defer allocator.free(sub);
    try cwd.createDirPath(io, sub);

    const font_raw = try gsd.extractNamed(io, allocator, &iso.image, "gsd1_font_jpn_all.bin");
    defer allocator.free(font_raw);
    const font_hdr = try psp_iso.parseBinHeader(font_raw);
    const body = try font_hdr.sec1.slice(font_raw);
    const bmp_table_bytes: usize = 65536 * 2;
    if (body.len <= bmp_table_bytes) return error.FontTooShort;

    const col_raw = try gsd.extractNamed(io, allocator, &iso.image, "gsd1_window_col_0.bin");
    defer allocator.free(col_raw);
    const col_hdr = try psp_iso.parseBinHeader(col_raw);
    const col_sec = try col_hdr.sec1.slice(col_raw);
    var pal = try decodeClut256(col_sec);
    // Ensure standard text ink (1=white) and drop shadow (2=dark gray) are visible even if CLUT slot 2 is transparent.
    if (pal[1][3] == 0) pal[1] = .{ 255, 255, 255, 255 };
    if (pal[2][3] == 0) pal[2] = .{ 48, 48, 56, 255 };

    var mappings: std.ArrayList(FontMapping) = .empty;
    defer mappings.deinit(allocator);
    for (0..65536) |cp| {
        const gi = std.mem.readInt(u16, body[cp * 2 ..][0..2], .little);
        if (gi != 0) {
            try mappings.append(allocator, .{ .codepoint = @intCast(cp), .glyph_index = gi });
        }
    }

    const glyph_bytes: usize = 16 * 16;
    const glyph_data = body[bmp_table_bytes..];
    const glyph_count = glyph_data.len / glyph_bytes;
    const cols: u32 = 32;
    const rows: u32 = @intCast((glyph_count + cols - 1) / cols);
    const atlas_w: u32 = cols * 16;
    const atlas_h: u32 = rows * 16;

    const pixels = try allocator.alloc(rgba_png.Pixel, @as(usize, atlas_w) * atlas_h);
    defer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 0 });

    for (0..glyph_count) |gi| {
        const gx: u32 = @intCast((gi % cols) * 16);
        const gy: u32 = @intCast((gi / cols) * 16);
        const g = glyph_data[gi * glyph_bytes ..][0..glyph_bytes];
        for (0..16) |y| {
            for (0..16) |x| {
                const idx = g[y * 16 + x];
                if (idx == 0) continue;
                pixels[(gy + @as(u32, @intCast(y))) * atlas_w + gx + @as(u32, @intCast(x))] = pal[idx];
            }
        }
    }

    const png = try rgba_png.encode(allocator, atlas_w, atlas_h, pixels);
    defer allocator.free(png);
    const png_path = try std.fmt.allocPrint(allocator, "{s}/font/psp_jpn_atlas.png", .{out_dir});
    defer allocator.free(png_path);
    try cwd.writeFile(io, .{ .sub_path = png_path, .data = png });

    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(png, &digest, .{});

    const mpath = try std.fmt.allocPrint(allocator, "{s}/font/manifest.zon", .{out_dir});
    defer allocator.free(mpath);
    const mbytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-font/1",
        .source = "gsd1/gsd1_font_jpn_all.bin",
        .glyph_dim = 16,
        .glyph_count = glyph_count,
        .mapped_codepoints = mappings.items.len,
        .atlas_file = "font/psp_jpn_atlas.png",
        .atlas_width = atlas_w,
        .atlas_height = atlas_h,
        .atlas_sha256 = std.fmt.bytesToHex(digest, .lower),
        .mappings = mappings.items,
    });
    defer allocator.free(mbytes);
    try cwd.writeFile(io, .{ .sub_path = mpath, .data = mbytes });

    return .{
        .mapped_codepoints = mappings.items.len,
        .glyph_count = glyph_count,
        .atlas_width = atlas_w,
        .atlas_height = atlas_h,
    };
}

test "render8bppPng crops 512-stride screen to 480x272 RGBA PNG" {
    const allocator = std.testing.allocator;
    var indices = try allocator.alloc(u8, 4 * 2);
    defer allocator.free(indices);
    // Stride 4, width 2, height 2; columns 2..3 are ignored padding.
    indices[0] = 1;
    indices[1] = 2;
    indices[2] = 99;
    indices[3] = 99;
    indices[4] = 2;
    indices[5] = 1;
    indices[6] = 99;
    indices[7] = 99;

    var clut: [clut256_bytes]u8 = @splat(0);
    clut[1 * 4 ..][0..4].* = .{ 255, 0, 0, 255 };
    clut[2 * 4 ..][0..4].* = .{ 0, 255, 0, 255 };

    const png = try render8bppPng(allocator, indices, 4, 2, 2, &clut);
    defer allocator.free(png);

    const decoded = try rgba_png.decode(allocator, png, 2, 2);
    defer allocator.free(decoded);
    try std.testing.expectEqual(rgba_png.Pixel{ 255, 0, 0, 255 }, decoded[0]);
    try std.testing.expectEqual(rgba_png.Pixel{ 0, 255, 0, 255 }, decoded[1]);
    try std.testing.expectEqual(rgba_png.Pixel{ 0, 255, 0, 255 }, decoded[2]);
    try std.testing.expectEqual(rgba_png.Pixel{ 255, 0, 0, 255 }, decoded[3]);
}
