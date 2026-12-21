//! Pure-Zig visual and gallery-snapshot extractors for PSP *Genso Suikoden II*
//! (`PSP_GAME/USRDIR/bin/gsd2.bin` on `ULJM-05086` v2.00).
//!
//! Supported formats (all statically verified against `gsd2.bin`):
//! - **Widescreen 480x272 screens**: 53 Section-2 packs carrying `slot 10`
//!   (`0x40000`-byte 512-stride 8bpp images, dereferenced via `u32` pointer table)
//!   paired with `slot 11` (`0x400`-byte RGBA8888 CLUTs, dereferenced via `u32`
//!   pointer table), plus embedded raw PNGs (`icon0.bin`, `pic1.bin`) and all 8
//!   Suikoden II window/cursor sheets (`gsd2_window_csr_0..7.bin` + `col_0..7.bin`).
//! - **Suikoden II Japanese 16x16 8bpp font** (`gsd2_font_jpn_all.bin`):
//!   `0x20000`-byte UTF-16 BMP lookup table + 1,879 16x16 glyphs.
//! - **Playable character sprites & portraits** (all 111 `player_*.bin` files):
//!   - Field sprite (`u[6]`, `s1`-relative `pix_tbl` at `+0x42C`, `clut_tbl` at `+0x430`,
//!     128x128 8bpp RGBA8888).
//!   - Battle sprite sheet (83 combat files with `u[2] != 0`: `npages` 128x128 8bpp
//!     pages tiled 2-across using `u[2] + 0x42C` / `u[2] + 0x430`).
//!   - 64x64 8bpp portrait (`u[7]`) colored via `main.bin` Section-2 `slot 4`
//!     (73 shared 256-color RGBA8888 portrait CLUTs: formula `31 + (char_id - 1) / 4`
//!     for the standard roster + verified slot-4 resolution for alternate/guest IDs).
//! - **Ending portraits** (`ending.bin` Section-2 `slot 0`: 117 64x64 8bpp portraits
//!   matched against `main.bin` `slot 4`).
//! - **Event Viewer state snapshots** (`g2mem_000..011.bin`: 12 `0x4CFC`-byte states).
const std = @import("std");
const psp_iso = @import("psp_iso.zig");
const psp_text = @import("psp_text.zig");
const rgba_png = @import("compiler_shared").rgba_png;
const zon = @import("compiler_shared").zon_fmt;

const gsd2_iso_path = "PSP_GAME/USRDIR/bin/gsd2.bin";
const clut256_bytes: usize = 256 * 4;
const screen_stride: usize = 512;
const screen_w: u32 = 480;
const screen_h: u32 = 272;
const screen_buf_bytes: usize = 512 * 512;
const sprite_page_bytes: usize = 128 * 128;
const portrait_bytes: usize = 64 * 64;
const g2mem_expected_bytes: usize = 0x4CFC;

pub const ScreensSummary = struct {
    packs_processed: usize,
    screens_written: usize,
    embedded_pngs_written: usize,
    windows_written: usize,
};

pub const FontSummary = struct {
    mapped_codepoints: usize,
    glyph_count: usize,
    atlas_width: u32,
    atlas_height: u32,
};

pub const CharactersSummary = struct {
    players_processed: usize,
    field_sheets_written: usize,
    battle_sheets_written: usize,
    player_portraits_written: usize,
    ending_portraits_written: usize,
};

pub const SnapshotsSummary = struct {
    snapshots_written: usize,
};

pub const S2CompileSummary = struct {
    screens: ScreensSummary,
    font: FontSummary,
    characters: CharactersSummary,
    snapshots: SnapshotsSummary,
    text_files_written: usize,
    text_lines: usize,
};

const ScreenRecord = struct {
    source: []const u8,
    index: usize,
    width: u32,
    height: u32,
    file: []const u8,
    sha256: [64]u8,
};

const FontMapping = struct {
    codepoint: u16,
    glyph_index: u16,
};

const CharacterRecord = struct {
    source: []const u8,
    char_id: u32,
    field_file: []const u8,
    battle_file: ?[]const u8,
    battle_pages: u32,
    portrait_file: []const u8,
    portrait_clut_index: usize,
};

const EndingPortraitRecord = struct {
    index: usize,
    clut_index: usize,
    file: []const u8,
};

const SnapshotRecord = struct {
    index: usize,
    source: []const u8,
    bytes: usize,
    file: []const u8,
    sha256: [64]u8,
};

pub fn normalizeAlpha(ci: u8, raw_a: u8, opaque_bg: bool) u8 {
    if (opaque_bg) return 255;
    if (ci == 0) return 0;
    if (raw_a >= 0xFE) return 255;
    if (raw_a > 0) return @intCast(@min(@as(u16, 255), @as(u16, raw_a) * 2));
    return 0;
}

pub fn render8bppPng(
    allocator: std.mem.Allocator,
    indices: []const u8,
    stride: usize,
    width: u32,
    height: u32,
    clut: []const u8,
    opaque_bg: bool,
) ![]u8 {
    if (clut.len < clut256_bytes) return error.ClutTooShort;
    if (indices.len < @as(usize, height) * stride) return error.PixelsTooShort;

    var pal: [256]rgba_png.Pixel = undefined;
    for (0..256) |i| {
        const off = i * 4;
        pal[i] = .{
            clut[off],
            clut[off + 1],
            clut[off + 2],
            normalizeAlpha(@intCast(i), clut[off + 3], opaque_bg),
        };
    }

    const pixels = try allocator.alloc(rgba_png.Pixel, @as(usize, width) * height);
    defer allocator.free(pixels);
    for (0..height) |y| {
        const src_row = indices[y * stride ..][0..width];
        const dst_row = pixels[y * width ..][0..width];
        for (0..width) |x| {
            dst_row[x] = pal[src_row[x]];
        }
    }
    return rgba_png.encode(allocator, width, height, pixels);
}

fn readU32(buf: []const u8, off: usize) !u32 {
    if (off + 4 > buf.len) return error.UnexpectedEof;
    return std.mem.readInt(u32, buf[off..][0..4], .little);
}

fn stripBinSuffix(name: []const u8) []const u8 {
    return if (std.mem.endsWith(u8, name, ".bin")) name[0 .. name.len - 4] else name;
}

/// Computes horizontal RGB smoothness across a 64x64 8bpp portrait for a candidate
/// 256-entry RGBA8888 CLUT. The true CLUT has ~2x-3x lower total neighbor delta.
pub fn portraitClutGradientScore(pixels: []const u8, clut: []const u8) u64 {
    var total: u64 = 0;
    var y: usize = 0;
    while (y < 64) : (y += 2) {
        const row = y * 64;
        for (0..63) |x| {
            const a = @as(usize, pixels[row + x]) * 4;
            const b = @as(usize, pixels[row + x + 1]) * 4;
            total += @abs(@as(i32, clut[a]) - @as(i32, clut[b]));
            total += @abs(@as(i32, clut[a + 1]) - @as(i32, clut[b + 1]));
            total += @abs(@as(i32, clut[a + 2]) - @as(i32, clut[b + 2]));
        }
    }
    return total;
}

/// Resolves the `main.bin` slot-4 CLUT index for a `player_*.bin` portrait.
/// Standard roster IDs follow the exact 4-per-CLUT bank formula `31 + (char_id - 1) / 4`.
/// Alternate/guest characters whose portrait lives in another bank are resolved
/// cleanly across `main.bin` slot 4 when another CLUT lowers the gradient score
/// decisively (>1.5x better) or when `char_id` exceeds the formula bank range.
pub fn resolvePlayerPortraitClut(char_id: u32, pixels: []const u8, cluts: []const []const u8) usize {
    var best_idx: usize = 0;
    var best_score: u64 = std.math.maxInt(u64);
    for (cluts, 0..) |clut, ci| {
        const s = portraitClutGradientScore(pixels, clut);
        if (s < best_score) {
            best_score = s;
            best_idx = ci;
        }
    }
    if (char_id >= 1) {
        const formula_idx: usize = 31 + @as(usize, @intCast((char_id - 1) / 4));
        if (formula_idx < cluts.len) {
            const formula_score = portraitClutGradientScore(pixels, cluts[formula_idx]);
            // Trust the exact formula unless an alternate bank is decisively smoother (>1.4x).
            if (formula_score * 10 <= best_score * 14) {
                return formula_idx;
            }
        }
    }
    return best_idx;
}

pub fn loadMainSlot4Cluts(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    gsd2: *const psp_iso.GsdArchive,
) !struct { raw: []u8, cluts: [][]const u8 } {
    const raw = try gsd2.extractNamed(io, allocator, &iso.image, "main.bin");
    errdefer allocator.free(raw);
    const hdr = try psp_iso.parseBinHeader(raw);
    const sec2 = try hdr.sec2.slice(raw);
    if (sec2.len < 128) return error.InvalidMainSec2;

    const count = try readU32(sec2, 4 * 8);
    const rel = try readU32(sec2, 4 * 8 + 4);
    if (count == 0 or count > 256) return error.InvalidPortraitClutCount;

    const cluts = try allocator.alloc([]const u8, count);
    errdefer allocator.free(cluts);
    for (0..count) |i| {
        const ptr = try readU32(sec2, rel + i * 4);
        if (@as(usize, ptr) + clut256_bytes > sec2.len) return error.ClutOutOfBounds;
        cluts[i] = sec2[ptr .. ptr + clut256_bytes];
    }
    return .{ .raw = raw, .cluts = cluts };
}

pub fn exportS2Screens(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_dir: []const u8,
) !ScreensSummary {
    const cwd = std.Io.Dir.cwd();
    const screens_dir = try std.fmt.allocPrint(allocator, "{s}/s2/screens", .{out_dir});
    defer allocator.free(screens_dir);
    try cwd.createDirPath(io, screens_dir);

    var gsd2 = try iso.openGsd(io, allocator, gsd2_iso_path);
    defer gsd2.deinit();

    var records: std.ArrayList(ScreenRecord) = .empty;
    defer {
        for (records.items) |r| {
            allocator.free(r.source);
            allocator.free(r.file);
        }
        records.deinit(allocator);
    }

    var packs_processed: usize = 0;
    var screens_written: usize = 0;
    var embedded_pngs: usize = 0;
    var windows_written: usize = 0;

    // 1. Embedded raw PNGs (icon0.bin, pic1.bin)
    for ([_][]const u8{ "icon0.bin", "pic1.bin" }) |name| {
        const entry = gsd2.find(name) orelse continue;
        const raw = try gsd2.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec2 = try hdr.sec2.slice(raw);
        if (sec2.len >= 24 and std.mem.eql(u8, sec2[0..4], "\x89PNG")) {
            const w = std.mem.readInt(u32, sec2[16..20], .big);
            const h = std.mem.readInt(u32, sec2[20..24], .big);
            const stem = stripBinSuffix(name);
            const rel_file = try std.fmt.allocPrint(allocator, "s2/screens/{s}.png", .{stem});
            errdefer allocator.free(rel_file);
            const full_path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel_file });
            defer allocator.free(full_path);
            try cwd.writeFile(io, .{ .sub_path = full_path, .data = sec2 });

            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(sec2, &digest, .{});
            try records.append(allocator, .{
                .source = try allocator.dupe(u8, name),
                .index = 0,
                .width = w,
                .height = h,
                .file = rel_file,
                .sha256 = std.fmt.bytesToHex(digest, .lower),
            });
            embedded_pngs += 1;
        }
    }

    // 2. All Section-2 slot 10 + slot 11 widescreen 480x272 screen packs
    for (gsd2.entries) |entry| {
        if (!std.mem.endsWith(u8, entry.name, ".bin")) continue;
        if (std.mem.eql(u8, entry.name, "icon0.bin") or std.mem.eql(u8, entry.name, "pic1.bin")) continue;
        // A valid slot-10 + slot-11 screen pack requires at least one 0x40000 pixel buffer + 0x400 CLUT.
        if (entry.dsize < screen_buf_bytes + clut256_bytes) continue;
        if (std.mem.startsWith(u8, entry.name, "player_") or std.mem.startsWith(u8, entry.name, "g2mem_")) continue;

        const raw = try gsd2.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(raw);
        const hdr = psp_iso.parseBinHeader(raw) catch continue;
        const sec2 = hdr.sec2.slice(raw) catch continue;
        if (sec2.len < 128) continue;
        if (std.mem.eql(u8, sec2[0..4], "\x89PNG")) continue;

        const pix_cnt = readU32(sec2, 10 * 8) catch continue;
        const pix_tbl = readU32(sec2, 10 * 8 + 4) catch continue;
        const clut_cnt = readU32(sec2, 11 * 8) catch continue;
        const clut_tbl = readU32(sec2, 11 * 8 + 4) catch continue;
        if (pix_cnt == 0 or clut_cnt == 0 or pix_cnt > 64 or clut_cnt > 64) continue;
        if (@as(usize, pix_tbl) + @as(usize, pix_cnt) * 4 > sec2.len) continue;
        if (@as(usize, clut_tbl) + @as(usize, clut_cnt) * 4 > sec2.len) continue;

        var wrote_any = false;
        const stem = stripBinSuffix(entry.name);
        for (0..pix_cnt) |si| {
            const p_off = readU32(sec2, pix_tbl + si * 4) catch break;
            const c_idx = @min(si, clut_cnt - 1);
            const c_off = readU32(sec2, clut_tbl + c_idx * 4) catch break;
            if (@as(usize, p_off) + screen_buf_bytes > sec2.len) continue;
            if (@as(usize, c_off) + clut256_bytes > sec2.len) continue;

            const png = try render8bppPng(
                allocator,
                sec2[p_off .. p_off + screen_buf_bytes],
                screen_stride,
                screen_w,
                screen_h,
                sec2[c_off .. c_off + clut256_bytes],
                true,
            );
            defer allocator.free(png);

            const rel_file = try std.fmt.allocPrint(allocator, "s2/screens/{s}_{d:0>3}.png", .{ stem, si });
            errdefer allocator.free(rel_file);
            const full_path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel_file });
            defer allocator.free(full_path);
            try cwd.writeFile(io, .{ .sub_path = full_path, .data = png });

            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(png, &digest, .{});
            try records.append(allocator, .{
                .source = try allocator.dupe(u8, entry.name),
                .index = si,
                .width = screen_w,
                .height = screen_h,
                .file = rel_file,
                .sha256 = std.fmt.bytesToHex(digest, .lower),
            });
            screens_written += 1;
            wrote_any = true;
        }
        if (wrote_any) packs_processed += 1;
    }

    // 3. All 8 Suikoden II window/cursor frames (gsd2_window_csr_0..7 + col_0..7)
    for (0..8) |wi| {
        const csr_name = try std.fmt.allocPrint(allocator, "gsd2_window_csr_{d}.bin", .{wi});
        defer allocator.free(csr_name);
        const col_name = try std.fmt.allocPrint(allocator, "gsd2_window_col_{d}.bin", .{wi});
        defer allocator.free(col_name);

        const csr_raw = gsd2.extractNamed(io, allocator, &iso.image, csr_name) catch continue;
        defer allocator.free(csr_raw);
        const col_raw = gsd2.extractNamed(io, allocator, &iso.image, col_name) catch continue;
        defer allocator.free(col_raw);

        const csr_hdr = try psp_iso.parseBinHeader(csr_raw);
        const col_hdr = try psp_iso.parseBinHeader(col_raw);
        const csr_px = try csr_hdr.sec1.slice(csr_raw);
        const col_clut = try col_hdr.sec1.slice(col_raw);
        if (csr_px.len < sprite_page_bytes or col_clut.len < clut256_bytes) continue;

        const png = try render8bppPng(allocator, csr_px[0..sprite_page_bytes], 128, 128, 128, col_clut[0..clut256_bytes], false);
        defer allocator.free(png);

        const rel_file = try std.fmt.allocPrint(allocator, "s2/screens/window_{d}.png", .{wi});
        errdefer allocator.free(rel_file);
        const full_path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel_file });
        defer allocator.free(full_path);
        try cwd.writeFile(io, .{ .sub_path = full_path, .data = png });

        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(png, &digest, .{});
        try records.append(allocator, .{
            .source = try allocator.dupe(u8, csr_name),
            .index = wi,
            .width = 128,
            .height = 128,
            .file = rel_file,
            .sha256 = std.fmt.bytesToHex(digest, .lower),
        });
        windows_written += 1;
    }

    const mpath = try std.fmt.allocPrint(allocator, "{s}/s2/screens/manifest.zon", .{out_dir});
    defer allocator.free(mpath);
    const mbytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden2-psp-screens/1",
        .packs_processed = packs_processed,
        .screens_written = screens_written,
        .embedded_pngs_written = embedded_pngs,
        .windows_written = windows_written,
        .entries = records.items,
    });
    defer allocator.free(mbytes);
    try cwd.writeFile(io, .{ .sub_path = mpath, .data = mbytes });

    return .{
        .packs_processed = packs_processed,
        .screens_written = screens_written,
        .embedded_pngs_written = embedded_pngs,
        .windows_written = windows_written,
    };
}

pub fn exportS2Font(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_dir: []const u8,
) !FontSummary {
    const cwd = std.Io.Dir.cwd();
    const font_dir = try std.fmt.allocPrint(allocator, "{s}/s2/font", .{out_dir});
    defer allocator.free(font_dir);
    try cwd.createDirPath(io, font_dir);

    var gsd2 = try iso.openGsd(io, allocator, gsd2_iso_path);
    defer gsd2.deinit();

    const font_raw = try gsd2.extractNamed(io, allocator, &iso.image, "gsd2_font_jpn_all.bin");
    defer allocator.free(font_raw);
    const hdr = try psp_iso.parseBinHeader(font_raw);
    const body = try hdr.sec1.slice(font_raw);
    const bmp_table_bytes: usize = 65536 * 2;
    if (body.len <= bmp_table_bytes) return error.InvalidFontBinary;

    // Load default window CLUT for crisp text ink + drop shadow (matches S1 font layout)
    var pal: [256]rgba_png.Pixel = @splat(.{ 0, 0, 0, 0 });
    if (gsd2.extractNamed(io, allocator, &iso.image, "gsd2_window_col_0.bin")) |col_raw| {
        defer allocator.free(col_raw);
        if (psp_iso.parseBinHeader(col_raw)) |ch| {
            if (ch.sec1.slice(col_raw)) |clut| {
                if (clut.len >= clut256_bytes) {
                    for (0..256) |i| {
                        pal[i] = .{ clut[i * 4], clut[i * 4 + 1], clut[i * 4 + 2], normalizeAlpha(@intCast(i), clut[i * 4 + 3], false) };
                    }
                }
            } else |_| {}
        } else |_| {}
    } else |_| {}
    if (pal[1][3] == 0) pal[1] = .{ 255, 255, 255, 255 };
    if (pal[2][3] == 0) pal[2] = .{ 48, 48, 56, 255 };

    var mappings: std.ArrayList(FontMapping) = .empty;
    defer mappings.deinit(allocator);
    for (0..65536) |cp| {
        const gi = std.mem.readInt(u16, body[cp * 2 ..][0..2], .little);
        if (gi != 0) try mappings.append(allocator, .{ .codepoint = @intCast(cp), .glyph_index = gi });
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
    const png_path = try std.fmt.allocPrint(allocator, "{s}/s2/font/psp_s2_jpn_atlas.png", .{out_dir});
    defer allocator.free(png_path);
    try cwd.writeFile(io, .{ .sub_path = png_path, .data = png });

    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(png, &digest, .{});

    const mpath = try std.fmt.allocPrint(allocator, "{s}/s2/font/manifest.zon", .{out_dir});
    defer allocator.free(mpath);
    const mbytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden2-psp-font/1",
        .source = "gsd2/gsd2_font_jpn_all.bin",
        .glyph_dim = 16,
        .glyph_count = glyph_count,
        .mapped_codepoints = mappings.items.len,
        .atlas_file = "s2/font/psp_s2_jpn_atlas.png",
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

pub const RgbaImage = struct {
    width: u32,
    height: u32,
    pixels: []rgba_png.Pixel,

    pub fn deinit(self: *RgbaImage, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }
};

pub fn renderPortraitRgba(
    allocator: std.mem.Allocator,
    indices: []const u8,
    clut: []const u8,
) ![]rgba_png.Pixel {
    if (clut.len < clut256_bytes) return error.ClutOutOfBounds;
    if (indices.len < portrait_bytes) return error.PixelsTooShort;
    var pal: [256]rgba_png.Pixel = undefined;
    for (0..256) |i| {
        const o = i * 4;
        pal[i] = .{ clut[o], clut[o + 1], clut[o + 2], normalizeAlpha(@intCast(i), clut[o + 3], false) };
    }
    const pixels = try allocator.alloc(rgba_png.Pixel, portrait_bytes);
    for (0..portrait_bytes) |i| pixels[i] = pal[indices[i]];
    return pixels;
}

pub const AnimFrame = struct {
    piece_idx: u8,
    duration: u8,
};

pub const AnimClip = struct {
    frames: []const AnimFrame,
};

pub fn parseSectionAnims(
    allocator: std.mem.Allocator,
    sec1: []const u8,
    section_off: usize,
) ![]const AnimClip {
    if (section_off + 0x20 > sec1.len) return &.{};
    const f_cnt = std.mem.readInt(u16, sec1[section_off + 2 ..][0..2], .little);
    const f_tab = try readU32(sec1, section_off + 0x1C);
    if (f_tab == 0 or @as(usize, f_tab) + @as(usize, f_cnt) * 8 > sec1.len) return &.{};

    const clips = try allocator.alloc(AnimClip, f_cnt);
    for (0..f_cnt) |fi| {
        const hdr_off = @as(usize, f_tab) + fi * 8;
        const fc = std.mem.readInt(u16, sec1[hdr_off..][0..2], .little);
        const fptr = try readU32(sec1, hdr_off + 4);
        if (fc == 0 or fptr == 0 or @as(usize, fptr) + @as(usize, fc) * 4 > sec1.len) {
            clips[fi] = .{ .frames = &.{} };
            continue;
        }
        const frames = try allocator.alloc(AnimFrame, fc);
        for (0..fc) |ki| {
            const fo = @as(usize, fptr) + ki * 4;
            frames[ki] = .{
                .piece_idx = sec1[fo],
                .duration = @max(@as(u8, 1), sec1[fo + 1]),
            };
        }
        clips[fi] = .{ .frames = frames };
    }
    return clips;
}

pub fn renderSectionPieceRgba(
    allocator: std.mem.Allocator,
    sec1: []const u8,
    section_off: usize,
    piece_idx: usize,
) !?RgbaImage {
    if (section_off + 0x434 > sec1.len) return null;
    const e_cnt = std.mem.readInt(u16, sec1[section_off..][0..2], .little);
    if (piece_idx >= e_cnt) return null;
    const e_tab = try readU32(sec1, section_off + 0x18);
    const pix_tbl = try readU32(sec1, section_off + 0x42C);
    const clut_tbl = try readU32(sec1, section_off + 0x430);
    if (e_tab == 0 or pix_tbl == 0 or clut_tbl == 0) return null;

    const po = @as(usize, e_tab) + piece_idx * 20;
    if (po + 20 > sec1.len) return null;
    const sp_cnt = std.mem.readInt(u16, sec1[po..][0..2], .little);
    const sp_ptr = try readU32(sec1, po + 8);
    if (sp_cnt == 0 or sp_ptr == 0 or @as(usize, sp_ptr) + @as(usize, sp_cnt) * 12 > sec1.len) return null;

    var min_x: i32 = std.math.maxInt(i32);
    var min_y: i32 = std.math.maxInt(i32);
    var max_x: i32 = std.math.minInt(i32);
    var max_y: i32 = std.math.minInt(i32);
    var drawn_subs: usize = 0;

    for (0..sp_cnt) |si| {
        const so = @as(usize, sp_ptr) + si * 12;
        const page_idx: usize = sec1[so + 8];
        const clut_idx: usize = sec1[so + 9];
        if (page_idx >= 16 or clut_idx >= 16) continue;
        const pt_off = @as(usize, pix_tbl) + page_idx * 4;
        const ct_off = @as(usize, clut_tbl) + clut_idx * 4;
        if (pt_off + 4 > sec1.len or ct_off + 4 > sec1.len) continue;
        const p_off = std.mem.readInt(u32, sec1[pt_off..][0..4], .little);
        const c_off = std.mem.readInt(u32, sec1[ct_off..][0..4], .little);
        if (p_off == 0 or @as(usize, p_off) + sprite_page_bytes > sec1.len) continue;
        if (c_off == 0 or @as(usize, c_off) + clut256_bytes > sec1.len) continue;

        const dx: i32 = std.mem.readInt(i16, sec1[so..][0..2], .little);
        const dy: i32 = std.mem.readInt(i16, sec1[so + 2 ..][0..2], .little);
        const sw: i32 = @as(i32, sec1[so + 6]) + 1;
        const sh: i32 = @as(i32, sec1[so + 7]) + 1;
        min_x = @min(min_x, dx);
        min_y = @min(min_y, dy);
        max_x = @max(max_x, dx + sw);
        max_y = @max(max_y, dy + sh);
        drawn_subs += 1;
    }
    if (drawn_subs == 0 or max_x <= min_x or max_y <= min_y) return null;

    const out_w: u32 = @intCast(max_x - min_x);
    const out_h: u32 = @intCast(max_y - min_y);
    if (out_w > 512 or out_h > 512) return null;

    const pixels = try allocator.alloc(rgba_png.Pixel, @as(usize, out_w) * out_h);
    errdefer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 0 });

    var si: usize = sp_cnt;
    while (si > 0) {
        si -= 1;
        const so = @as(usize, sp_ptr) + si * 12;
        const page_idx: usize = sec1[so + 8];
        const clut_idx: usize = sec1[so + 9];
        if (page_idx >= 16 or clut_idx >= 16) continue;
        const pt_off = @as(usize, pix_tbl) + page_idx * 4;
        const ct_off = @as(usize, clut_tbl) + clut_idx * 4;
        if (pt_off + 4 > sec1.len or ct_off + 4 > sec1.len) continue;
        const p_off = std.mem.readInt(u32, sec1[pt_off..][0..4], .little);
        const c_off = std.mem.readInt(u32, sec1[ct_off..][0..4], .little);
        if (p_off == 0 or @as(usize, p_off) + sprite_page_bytes > sec1.len) continue;
        if (c_off == 0 or @as(usize, c_off) + clut256_bytes > sec1.len) continue;

        const page = sec1[p_off .. @as(usize, p_off) + sprite_page_bytes];
        const clut = sec1[c_off .. @as(usize, c_off) + clut256_bytes];

        const dx: i32 = std.mem.readInt(i16, sec1[so..][0..2], .little);
        const dy: i32 = std.mem.readInt(i16, sec1[so + 2 ..][0..2], .little);
        const src_u: usize = sec1[so + 4];
        const src_v: usize = sec1[so + 5];
        const sw: usize = @as(usize, sec1[so + 6]) + 1;
        const sh: usize = @as(usize, sec1[so + 7]) + 1;
        const flags = sec1[so + 10];
        const hflip = (flags & 2) != 0;
        const vflip = (flags & 1) != 0;

        for (0..sh) |ry| {
            const sy = src_v + (if (vflip) (sh - 1 - ry) else ry);
            if (sy >= 128) continue;
            const py: usize = @intCast(dy - min_y + @as(i32, @intCast(ry)));
            for (0..sw) |rx| {
                const sx = src_u + (if (hflip) (sw - 1 - rx) else rx);
                if (sx >= 128) continue;
                const cidx = page[sy * 128 + sx];
                if (cidx == 0) continue;
                const co = @as(usize, cidx) * 4;
                const alpha = normalizeAlpha(cidx, clut[co + 3], false);
                if (alpha == 0) continue;
                const px: usize = @intCast(dx - min_x + @as(i32, @intCast(rx)));
                pixels[py * out_w + px] = .{ clut[co], clut[co + 1], clut[co + 2], alpha };
            }
        }
    }
    return .{ .width = out_w, .height = out_h, .pixels = pixels };
}

pub fn renderTiledPagesRgba(
    allocator: std.mem.Allocator,
    sec1: []const u8,
    pix_tbl: usize,
    clut_tbl: usize,
    page_count: u32,
) !RgbaImage {
    const clut_off = try readU32(sec1, clut_tbl);
    if (@as(usize, clut_off) + clut256_bytes > sec1.len) return error.ClutOutOfBounds;
    const clut = sec1[clut_off .. clut_off + clut256_bytes];

    var pal: [256]rgba_png.Pixel = undefined;
    for (0..256) |i| {
        const o = i * 4;
        pal[i] = .{ clut[o], clut[o + 1], clut[o + 2], normalizeAlpha(@intCast(i), clut[o + 3], false) };
    }

    const cols: u32 = if (page_count == 1) 1 else 2;
    const rows: u32 = (page_count + cols - 1) / cols;
    const out_w: u32 = cols * 128;
    const out_h: u32 = rows * 128;

    const pixels = try allocator.alloc(rgba_png.Pixel, @as(usize, out_w) * out_h);
    errdefer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 0 });

    for (0..page_count) |pi| {
        const p_off = try readU32(sec1, pix_tbl + pi * 4);
        if (@as(usize, p_off) + sprite_page_bytes > sec1.len) return error.PixelsOutOfBounds;
        const page = sec1[p_off .. p_off + sprite_page_bytes];
        const base_x: u32 = @intCast((pi % cols) * 128);
        const base_y: u32 = @intCast((pi / cols) * 128);
        for (0..128) |y| {
            const dst = pixels[(base_y + @as(u32, @intCast(y))) * out_w + base_x ..][0..128];
            const src = page[y * 128 ..][0..128];
            for (0..128) |x| dst[x] = pal[src[x]];
        }
    }
    return .{ .width = out_w, .height = out_h, .pixels = pixels };
}

fn renderTiledPagesPng(
    allocator: std.mem.Allocator,
    sec1: []const u8,
    pix_tbl: usize,
    clut_tbl: usize,
    page_count: u32,
) ![]u8 {
    var img = try renderTiledPagesRgba(allocator, sec1, pix_tbl, clut_tbl, page_count);
    defer img.deinit(allocator);
    return rgba_png.encode(allocator, img.width, img.height, img.pixels);
}

pub fn exportS2CharactersAndPortraits(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_dir: []const u8,
) !CharactersSummary {
    const cwd = std.Io.Dir.cwd();
    const chars_dir = try std.fmt.allocPrint(allocator, "{s}/s2/characters", .{out_dir});
    defer allocator.free(chars_dir);
    try cwd.createDirPath(io, chars_dir);

    const p_players_dir = try std.fmt.allocPrint(allocator, "{s}/s2/portraits/players", .{out_dir});
    defer allocator.free(p_players_dir);
    try cwd.createDirPath(io, p_players_dir);

    const p_ending_dir = try std.fmt.allocPrint(allocator, "{s}/s2/portraits/ending", .{out_dir});
    defer allocator.free(p_ending_dir);
    try cwd.createDirPath(io, p_ending_dir);

    var gsd2 = try iso.openGsd(io, allocator, gsd2_iso_path);
    defer gsd2.deinit();

    const main_cluts = try loadMainSlot4Cluts(io, allocator, iso, &gsd2);
    defer allocator.free(main_cluts.cluts);
    defer allocator.free(main_cluts.raw);

    var char_records: std.ArrayList(CharacterRecord) = .empty;
    defer {
        for (char_records.items) |r| {
            allocator.free(r.source);
            allocator.free(r.field_file);
            if (r.battle_file) |bf| allocator.free(bf);
            allocator.free(r.portrait_file);
        }
        char_records.deinit(allocator);
    }

    var players_processed: usize = 0;
    var field_written: usize = 0;
    var battle_written: usize = 0;
    var player_portraits_written: usize = 0;

    // 1. All 111 player_*.bin character bundles
    for (gsd2.entries) |entry| {
        if (!std.mem.startsWith(u8, entry.name, "player_") or !std.mem.endsWith(u8, entry.name, ".bin")) continue;
        const raw = try gsd2.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec1 = try hdr.sec1.slice(raw);
        if (sec1.len < 32) continue;

        const char_id = try readU32(sec1, 0);
        const battle_off = try readU32(sec1, 2 * 4);
        const field_off = try readU32(sec1, 6 * 4);
        const portrait_off = try readU32(sec1, 7 * 4);
        const stem = stripBinSuffix(entry.name);

        // Field sprite (128x128 8bpp)
        const f_pix_tbl = try readU32(sec1, field_off + 0x42C);
        const f_clut_tbl = try readU32(sec1, field_off + 0x430);
        const f_png = try renderTiledPagesPng(allocator, sec1, f_pix_tbl, f_clut_tbl, 1);
        defer allocator.free(f_png);
        const field_rel = try std.fmt.allocPrint(allocator, "s2/characters/{s}_field.png", .{stem});
        errdefer allocator.free(field_rel);
        const field_full = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, field_rel });
        defer allocator.free(field_full);
        try cwd.writeFile(io, .{ .sub_path = field_full, .data = f_png });
        field_written += 1;

        // Battle sprite sheet (when u[2] != 0)
        var battle_rel: ?[]const u8 = null;
        var battle_pages: u32 = 0;
        if (battle_off != 0 and @as(usize, battle_off) + 0x434 <= sec1.len) {
            const npages = try readU32(sec1, battle_off + 0x20);
            const b_pix_tbl = try readU32(sec1, battle_off + 0x42C);
            const b_clut_tbl = try readU32(sec1, battle_off + 0x430);
            if (npages >= 1 and npages <= 8 and b_pix_tbl != 0 and b_clut_tbl != 0) {
                const b_png = try renderTiledPagesPng(allocator, sec1, b_pix_tbl, b_clut_tbl, npages);
                defer allocator.free(b_png);
                const brel = try std.fmt.allocPrint(allocator, "s2/characters/{s}_battle.png", .{stem});
                errdefer allocator.free(brel);
                const bfull = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, brel });
                defer allocator.free(bfull);
                try cwd.writeFile(io, .{ .sub_path = bfull, .data = b_png });
                battle_rel = brel;
                battle_pages = npages;
                battle_written += 1;
            }
        }

        // Portrait (64x64 8bpp at u[7], colored from main.bin slot 4)
        if (@as(usize, portrait_off) + portrait_bytes > sec1.len) return error.PortraitOutOfBounds;
        const p_px = sec1[portrait_off .. portrait_off + portrait_bytes];
        const clut_idx = resolvePlayerPortraitClut(char_id, p_px, main_cluts.cluts);
        const p_png = try render8bppPng(allocator, p_px, 64, 64, 64, main_cluts.cluts[clut_idx], false);
        defer allocator.free(p_png);
        const p_rel = try std.fmt.allocPrint(allocator, "s2/portraits/players/{s}.png", .{stem});
        errdefer allocator.free(p_rel);
        const p_full = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, p_rel });
        defer allocator.free(p_full);
        try cwd.writeFile(io, .{ .sub_path = p_full, .data = p_png });
        player_portraits_written += 1;

        try char_records.append(allocator, .{
            .source = try allocator.dupe(u8, entry.name),
            .char_id = char_id,
            .field_file = field_rel,
            .battle_file = battle_rel,
            .battle_pages = battle_pages,
            .portrait_file = p_rel,
            .portrait_clut_index = clut_idx,
        });
        players_processed += 1;
    }

    // 2. ending.bin slot 0 (117 64x64 8bpp 108-Star ending portraits)
    var ending_records: std.ArrayList(EndingPortraitRecord) = .empty;
    defer {
        for (ending_records.items) |r| allocator.free(r.file);
        ending_records.deinit(allocator);
    }

    const ending_raw = try gsd2.extractNamed(io, allocator, &iso.image, "ending.bin");
    defer allocator.free(ending_raw);
    const ending_hdr = try psp_iso.parseBinHeader(ending_raw);
    const ending_sec2 = try ending_hdr.sec2.slice(ending_raw);
    const ending_cnt = try readU32(ending_sec2, 0);
    const ending_tbl = try readU32(ending_sec2, 4);

    for (0..ending_cnt) |ei| {
        const ptr = try readU32(ending_sec2, ending_tbl + ei * 4);
        if (@as(usize, ptr) + portrait_bytes > ending_sec2.len) return error.EndingPortraitOutOfBounds;
        const p_px = ending_sec2[ptr .. ptr + portrait_bytes];
        // Best CLUT from main.bin slot 4
        var best_ci: usize = 0;
        var best_score: u64 = std.math.maxInt(u64);
        for (main_cluts.cluts, 0..) |clut, ci| {
            const s = portraitClutGradientScore(p_px, clut);
            if (s < best_score) {
                best_score = s;
                best_ci = ci;
            }
        }
        const png = try render8bppPng(allocator, p_px, 64, 64, 64, main_cluts.cluts[best_ci], false);
        defer allocator.free(png);
        const rel_file = try std.fmt.allocPrint(allocator, "s2/portraits/ending/portrait_{d:0>3}.png", .{ei});
        errdefer allocator.free(rel_file);
        const full_path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel_file });
        defer allocator.free(full_path);
        try cwd.writeFile(io, .{ .sub_path = full_path, .data = png });

        try ending_records.append(allocator, .{
            .index = ei,
            .clut_index = best_ci,
            .file = rel_file,
        });
    }

    // Write characters manifest
    const cm_path = try std.fmt.allocPrint(allocator, "{s}/s2/characters/manifest.zon", .{out_dir});
    defer allocator.free(cm_path);
    const cm_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden2-psp-characters/1",
        .players_processed = players_processed,
        .field_sheets_written = field_written,
        .battle_sheets_written = battle_written,
        .entries = char_records.items,
    });
    defer allocator.free(cm_bytes);
    try cwd.writeFile(io, .{ .sub_path = cm_path, .data = cm_bytes });

    // Write portraits manifest
    const pm_path = try std.fmt.allocPrint(allocator, "{s}/s2/portraits/manifest.zon", .{out_dir});
    defer allocator.free(pm_path);
    const pm_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden2-psp-portraits/1",
        .clut_source = "gsd2/main.bin#sec2.slot4",
        .clut_count = main_cluts.cluts.len,
        .player_portraits = player_portraits_written,
        .ending_portraits = ending_records.items.len,
        .ending = ending_records.items,
    });
    defer allocator.free(pm_bytes);
    try cwd.writeFile(io, .{ .sub_path = pm_path, .data = pm_bytes });

    return .{
        .players_processed = players_processed,
        .field_sheets_written = field_written,
        .battle_sheets_written = battle_written,
        .player_portraits_written = player_portraits_written,
        .ending_portraits_written = ending_records.items.len,
    };
}

pub fn exportS2Snapshots(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_dir: []const u8,
) !SnapshotsSummary {
    const cwd = std.Io.Dir.cwd();
    const snap_dir = try std.fmt.allocPrint(allocator, "{s}/s2/gallery/event_snapshots", .{out_dir});
    defer allocator.free(snap_dir);
    try cwd.createDirPath(io, snap_dir);

    var gsd2 = try iso.openGsd(io, allocator, gsd2_iso_path);
    defer gsd2.deinit();

    var records: std.ArrayList(SnapshotRecord) = .empty;
    defer {
        for (records.items) |r| {
            allocator.free(r.source);
            allocator.free(r.file);
        }
        records.deinit(allocator);
    }

    for (0..12) |i| {
        const name = try std.fmt.allocPrint(allocator, "g2mem_{d:0>3}.bin", .{i});
        defer allocator.free(name);
        const raw = gsd2.extractNamed(io, allocator, &iso.image, name) catch continue;
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const state = try hdr.sec1.slice(raw);
        if (state.len != g2mem_expected_bytes) return error.UnexpectedG2MemSize;

        const rel_file = try std.fmt.allocPrint(allocator, "s2/gallery/event_snapshots/g2mem_{d:0>3}.state", .{i});
        errdefer allocator.free(rel_file);
        const full_path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel_file });
        defer allocator.free(full_path);
        try cwd.writeFile(io, .{ .sub_path = full_path, .data = state });

        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(state, &digest, .{});
        try records.append(allocator, .{
            .index = i,
            .source = try allocator.dupe(u8, name),
            .bytes = state.len,
            .file = rel_file,
            .sha256 = std.fmt.bytesToHex(digest, .lower),
        });
    }

    const mpath = try std.fmt.allocPrint(allocator, "{s}/s2/gallery/manifest.zon", .{out_dir});
    defer allocator.free(mpath);
    const mbytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden2-psp-gallery/1",
        .snapshot_size_bytes = g2mem_expected_bytes,
        .snapshots = records.items,
    });
    defer allocator.free(mbytes);
    try cwd.writeFile(io, .{ .sub_path = mpath, .data = mbytes });

    return .{ .snapshots_written = records.items.len };
}

pub fn compileS2Assets(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_dir: []const u8,
) !S2CompileSummary {
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, out_dir);

    const screens = try exportS2Screens(io, allocator, iso, out_dir);
    const font = try exportS2Font(io, allocator, iso, out_dir);
    const characters = try exportS2CharactersAndPortraits(io, allocator, iso, out_dir);
    const snapshots = try exportS2Snapshots(io, allocator, iso, out_dir);

    const text_dir = try std.fmt.allocPrint(allocator, "{s}/s2/text", .{out_dir});
    defer allocator.free(text_dir);
    const text = try psp_text.exportArchiveText(io, allocator, iso, gsd2_iso_path, "s2", text_dir);

    const summary: S2CompileSummary = .{
        .screens = screens,
        .font = font,
        .characters = characters,
        .snapshots = snapshots,
        .text_files_written = text.files_written,
        .text_lines = text.total_lines,
    };

    const top_path = try std.fmt.allocPrint(allocator, "{s}/s2/manifest.zon", .{out_dir});
    defer allocator.free(top_path);
    const top_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden2-psp-assets/1",
        .release = @tagName(iso.info.release),
        .disc_id = iso.info.sfo.disc_id,
        .disc_version = iso.info.sfo.disc_version,
        .viewport = .{ .width = screen_w, .height = screen_h, .widescreen = true },
        .summary = summary,
    });
    defer allocator.free(top_bytes);
    try cwd.writeFile(io, .{ .sub_path = top_path, .data = top_bytes });

    return summary;
}

test "normalizeAlpha treats 0xFE/0xFF as opaque and forces opaque_bg to 255" {
    try std.testing.expectEqual(@as(u8, 0), normalizeAlpha(0, 0xFF, false));
    try std.testing.expectEqual(@as(u8, 255), normalizeAlpha(0, 0, true));
    try std.testing.expectEqual(@as(u8, 255), normalizeAlpha(1, 0xFE, false));
    try std.testing.expectEqual(@as(u8, 255), normalizeAlpha(1, 0xFF, false));
    try std.testing.expectEqual(@as(u8, 128), normalizeAlpha(5, 64, false));
}

test "resolvePlayerPortraitClut selects formula bank for standard IDs and smoother alternate bank for exceptions" {
    const allocator = std.testing.allocator;
    // Build a smooth horizontal ramp portrait in indices 1..64.
    var pixels: [portrait_bytes]u8 = undefined;
    for (0..64) |y| {
        for (0..64) |x| {
            pixels[y * 64 + x] = @intCast(x + 1);
        }
    }

    // Create 40 CLUTs: CLUT 31 is smooth (matches char_id=3 -> 31 + (3-1)/4 = 31),
    // CLUT 35 is noisy (to test char_id=19 -> formula 35 overridden by smooth CLUT 38).
    var storage: [40][clut256_bytes]u8 = undefined;
    var slices: [40][]const u8 = undefined;
    for (0..40) |ci| {
        @memset(&storage[ci], 0);
        for (1..65) |i| {
            const v: u8 = if (ci == 38)
                @intCast(i)
            else if (ci == 31)
                @intCast(i * 3)
            else if (i % 2 == 0)
                250
            else
                5;
            storage[ci][i * 4 ..][0..4].* = .{ v, v, v, 0xFE };
        }
        slices[ci] = &storage[ci];
    }

    // With char_id=3 (formula 31, step 3) vs char_id=19 (formula 35, noisy step 245):
    // Make CLUT 31 strictly best for first check, then CLUT 38 strictly best for exception check.
    const smooth31_only = slices[0..38];
    try std.testing.expectEqual(@as(usize, 31), resolvePlayerPortraitClut(3, &pixels, smooth31_only));
    try std.testing.expectEqual(@as(usize, 38), resolvePlayerPortraitClut(19, &pixels, &slices));

    const png = try render8bppPng(allocator, &pixels, 64, 64, 64, slices[31], false);
    defer allocator.free(png);
    const decoded = try rgba_png.decode(allocator, png, 64, 64);
    defer allocator.free(decoded);
    try std.testing.expectEqual(rgba_png.Pixel{ 3, 3, 3, 255 }, decoded[0]);
    try std.testing.expectEqual(rgba_png.Pixel{ 192, 192, 192, 255 }, decoded[63]);
}

test "parseSectionAnims and renderSectionPieceRgba compose mirrored subpieces" {
    const a = std.testing.allocator;
    const sec_size = 0x5000;
    const buf = try a.alloc(u8, sec_size);
    defer a.free(buf);
    @memset(buf, 0);

    const w16 = struct {
        fn put(b: []u8, o: usize, v: u16) void {
            std.mem.writeInt(u16, b[o..][0..2], v, .little);
        }
    }.put;
    const w32 = struct {
        fn put(b: []u8, o: usize, v: u32) void {
            std.mem.writeInt(u32, b[o..][0..4], v, .little);
        }
    }.put;
    const wi16 = struct {
        fn put(b: []u8, o: usize, v: i16) void {
            std.mem.writeInt(i16, b[o..][0..2], v, .little);
        }
    }.put;

    // Section @ 0x00: e_cnt=1, f_cnt=1, e_tab=0x500, f_tab=0x520, pix_tbl=0x42C, clut_tbl=0x430
    w16(buf, 0, 1);
    w16(buf, 2, 1);
    w32(buf, 0x18, 0x500);
    w32(buf, 0x1C, 0x520);
    w32(buf, 0x42C, 0x600);
    w32(buf, 0x430, 0x620);
    // f_tab[0]: fc=2, fptr=0x540 -> frames (0, 8), (0, 6)
    w16(buf, 0x520, 2);
    w32(buf, 0x524, 0x540);
    buf[0x540] = 0;
    buf[0x541] = 8;
    buf[0x544] = 0;
    buf[0x545] = 6;
    // e_tab[0]: sp_cnt=1, w=2, h=1, sp_ptr=0x560
    w16(buf, 0x500, 1);
    w16(buf, 0x502, 2);
    w16(buf, 0x504, 1);
    w32(buf, 0x508, 0x560);
    // subpiece: dx=-1, dy=-1, u=0, v=0, w_m1=1, h_m1=0, page=0, clut=0, flags=2 (HFLIP)
    wi16(buf, 0x560, -1);
    wi16(buf, 0x562, -1);
    buf[0x564] = 0;
    buf[0x565] = 0;
    buf[0x566] = 1;
    buf[0x567] = 0;
    buf[0x568] = 0;
    buf[0x569] = 0;
    buf[0x56A] = 2;

    // pix_tbl[0] -> 0x1000, clut_tbl[0] -> 0x700
    w32(buf, 0x600, 0x1000);
    w32(buf, 0x620, 0x700);
    buf[0x1000] = 1;
    buf[0x1001] = 2;
    buf[0x700 + 4 ..][0..4].* = .{ 10, 20, 30, 0xFE };
    buf[0x700 + 8 ..][0..4].* = .{ 40, 50, 60, 0xFE };

    const clips = try parseSectionAnims(a, buf, 0);
    defer {
        for (clips) |c| a.free(c.frames);
        a.free(clips);
    }
    try std.testing.expectEqual(@as(usize, 1), clips.len);
    try std.testing.expectEqual(@as(usize, 2), clips[0].frames.len);
    try std.testing.expectEqual(@as(u8, 6), clips[0].frames[1].duration);

    var img = (try renderSectionPieceRgba(a, buf, 0, 0)).?;
    defer img.deinit(a);
    try std.testing.expectEqual(@as(u32, 2), img.width);
    try std.testing.expectEqual(@as(u32, 1), img.height);
    // HFLIP swapped pixel 0 and pixel 1
    try std.testing.expectEqual(rgba_png.Pixel{ 40, 50, 60, 255 }, img.pixels[0]);
    try std.testing.expectEqual(rgba_png.Pixel{ 10, 20, 30, 255 }, img.pixels[1]);
}
