//! Sega Saturn auxiliary disc bank & SH-2 overlay decoder:
//!   - `MURA_*3.BIN`: 78 per-sub-area extra 8x8 8bpp tile banks via `boot '0' 0x0605B6A4`
//!   - `SP_FSE_0.BIN`: LZSS-compressed 8x8 8bpp field/menu effect tile sheet (46,048 B)
//!   - `JIJI.BIN`: 16 VFS sub-entries (4bpp packed graphic slices)
//!   - `EF.BIN`: 51 VFS SH-2 battle/field effect overlays loaded at `0x060B0000`
//!   - `KABE.BIN`: SH-2 window-border/wallpaper overlay (`0x0606E430`) + BGR555 palette at `+0x08`
//!   - `DRAG.BIN` (`0x0608A1F0`), `MELO.BIN` (`0x06090A90`), `BGM.BIN` (`0x060AA750`):
//!     SH-2 minigame / sound-set / sound-test overlays
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const lzss = @import("compiler_shared").lzss;
const rgba_png = @import("compiler_shared").rgba_png;
const saturn_color = @import("saturn_color.zig");
const saturn_mura = @import("saturn_mura.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const OverlayHeader = struct {
    name: []const u8,
    size: usize,
    load_or_table_va: u32,
    entry_va: u32,
    sha256: [64]u8,
};

pub fn parseOverlayHeader(name: []const u8, bytes: []const u8) !OverlayHeader {
    if (bytes.len < 8) return error.SaturnOverlayTooShort;
    return .{
        .name = name,
        .size = bytes.len,
        .load_or_table_va = std.mem.readInt(u32, bytes[0..4], .big),
        .entry_va = std.mem.readInt(u32, bytes[4..8], .big),
        .sha256 = catalog.sha256Hex(bytes),
    };
}

/// Decode `SP_FSE_0.BIN` (`[u32 LE payload_len][LZSS stream]` -> 8x8 8bpp tiles)
/// and render its decoded tiles as a clean 32-column contact sheet PNG.
pub fn decodeSpFse0Tiles(
    allocator: std.mem.Allocator,
    raw: []const u8,
    palette: *const [256]rgba_png.Pixel,
) !struct {
    decoded_len: usize,
    tile_count: usize,
    width: u32,
    height: u32,
    png: []u8,
    decoded_sha256: [64]u8,
} {
    const dec = try lzss.decodeContainer(allocator, raw, 0);
    defer allocator.free(dec.output);
    const tile_count = dec.output.len / 64;
    if (tile_count == 0) return error.EmptySpFse0;

    const cols: u32 = 32;
    const rows: u32 = @intCast((tile_count + cols - 1) / cols);
    const w: u32 = cols * 8;
    const h: u32 = rows * 8;
    const canvas = try allocator.alloc(rgba_png.Pixel, @as(usize, w) * h);
    defer allocator.free(canvas);
    @memset(canvas, .{ 0, 0, 0, 0 });

    for (0..tile_count) |ti| {
        const tx = (ti % cols) * 8;
        const ty = (ti / cols) * 8;
        const tile = dec.output[ti * 64 ..][0..64];
        for (0..8) |py| {
            const dst_row = (ty + py) * w + tx;
            for (0..8) |px| {
                canvas[dst_row + px] = palette[tile[py * 8 + px]];
            }
        }
    }
    const png = try rgba_png.encode(allocator, w, h, canvas);
    return .{
        .decoded_len = dec.output.len,
        .tile_count = tile_count,
        .width = w,
        .height = h,
        .png = png,
        .decoded_sha256 = catalog.sha256Hex(dec.output),
    };
}

/// Render `KABE.BIN`'s 16-entry BGR555 wallpaper palette at offset `+0x08` as a
/// 256x16 swatch PNG (16x16 per swatch).
pub fn renderKabePaletteSwatch(allocator: std.mem.Allocator, kabe: []const u8) ![]u8 {
    if (kabe.len < 0x08 + 32) return error.SaturnOverlayTooShort;
    const w: u32 = 256;
    const h: u32 = 16;
    const canvas = try allocator.alloc(rgba_png.Pixel, w * h);
    defer allocator.free(canvas);
    for (0..16) |ci| {
        const word = saturn_color.readBe16(kabe, 8 + ci * 2);
        const px = saturn_color.vdp2Rgba(word, @intCast(ci), false);
        for (0..16) |y| {
            for (0..16) |x| {
                canvas[y * w + ci * 16 + x] = px;
            }
        }
    }
    return rgba_png.encode(allocator, w, h, canvas);
}

pub const ExtraBanksSummary = struct {
    mura3_banks: usize,
    mura3_total_tiles: usize,
    sp_fse0_tiles: usize,
    jiji_entries: usize,
    ef_overlays: usize,
    standalone_overlays: usize,
};

pub fn exportAll(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    boot: []const u8,
    vfs: []const saturn_vfs.Entry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) !ExtraBanksSummary {
    const Mura3Row = struct {
        area: []const u8,
        area_index: u8,
        sub_index: u8,
        container: []const u8,
        vfs_id: u16,
        size: usize,
        tile_count_8x8: usize,
        sha256: []const u8,
    };
    const VfsSliceRow = struct {
        index: u16,
        vfs_id: u16,
        sector_offset: u32,
        size: u32,
        first_word_va: u32,
        sha256: []const u8,
    };
    const OverlayRow = struct {
        file: []const u8,
        size: usize,
        load_or_table_va: u32,
        entry_va: u32,
        sha256: []const u8,
    };

    // 1. MURA_*3.BIN (all 78 sub-area extra tile banks via 0x0605B6A4)
    var m3_rows: std.ArrayList(Mura3Row) = .empty;
    var m3_total_tiles: usize = 0;
    for (0..saturn_mura.area_count) |area_idx| {
        const bindings = try saturn_mura.parseAreaBindings(allocator, boot, vfs, area_idx);
        defer allocator.free(bindings);
        for (bindings) |b| {
            const m3e = b.m3_vfs orelse continue;
            const raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, m3e);
            defer allocator.free(raw);
            const tiles = raw.len / 64;
            m3_total_tiles += tiles;
            try m3_rows.append(allocator, .{
                .area = saturn_mura.area_labels[area_idx],
                .area_index = b.area_index,
                .sub_index = b.sub_index,
                .container = m3e.container,
                .vfs_id = m3e.id,
                .size = raw.len,
                .tile_count_8x8 = tiles,
                .sha256 = try allocator.dupe(u8, &catalog.sha256Hex(raw)),
            });
        }
    }

    // 2. SP_FSE_0.BIN (LZSS -> 8x8 8bpp effect tile sheet)
    const vil_entries = saturn_vfs.sliceForContainer(vfs, "VIL_PAL.BIN");
    const pal_raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, vil_entries[0]);
    defer allocator.free(pal_raw);
    const pal256 = saturn_color.decodePalette256(pal_raw[0..512], true);

    const sp_raw = try saturn_release.readFile(io, allocator, image, iso_entries, "SP_FSE_0.BIN");
    defer allocator.free(sp_raw);
    const sp_dec = try decodeSpFse0Tiles(allocator, sp_raw, &pal256);
    defer allocator.free(sp_dec.png);
    try out_dir.writeFile(io, .{ .sub_path = "sp_fse_0_tiles.png", .data = sp_dec.png });

    // 3. JIJI.BIN (16 VFS sub-entries)
    const jiji_entries = saturn_vfs.sliceForContainer(vfs, "JIJI.BIN");
    var jiji_rows: std.ArrayList(VfsSliceRow) = .empty;
    for (jiji_entries, 0..) |je, ji| {
        const raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, je);
        defer allocator.free(raw);
        const w0 = if (raw.len >= 4) std.mem.readInt(u32, raw[0..4], .big) else 0;
        try jiji_rows.append(allocator, .{
            .index = @intCast(ji),
            .vfs_id = je.id,
            .sector_offset = je.sector_offset,
            .size = je.byte_size,
            .first_word_va = w0,
            .sha256 = try allocator.dupe(u8, &catalog.sha256Hex(raw)),
        });
    }

    // 4. EF.BIN (51 SH-2 effect overlays @ 0x060B0000)
    const ef_entries = saturn_vfs.sliceForContainer(vfs, "EF.BIN");
    var ef_rows: std.ArrayList(VfsSliceRow) = .empty;
    for (ef_entries, 0..) |ee, ei| {
        const raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, ee);
        defer allocator.free(raw);
        const w0 = if (raw.len >= 4) std.mem.readInt(u32, raw[0..4], .big) else 0;
        try ef_rows.append(allocator, .{
            .index = @intCast(ei),
            .vfs_id = ee.id,
            .sector_offset = ee.sector_offset,
            .size = ee.byte_size,
            .first_word_va = w0,
            .sha256 = try allocator.dupe(u8, &catalog.sha256Hex(raw)),
        });
    }

    // 5. Standalone SH-2 overlays: KABE.BIN (+ palette swatch), DRAG.BIN, MELO.BIN, BGM.BIN
    const overlay_names = [_][]const u8{ "KABE.BIN", "DRAG.BIN", "MELO.BIN", "BGM.BIN" };
    var ovl_rows: [overlay_names.len]OverlayRow = undefined;
    for (overlay_names, 0..) |name, oi| {
        const raw = try saturn_release.readFile(io, allocator, image, iso_entries, name);
        defer allocator.free(raw);
        const hdr = try parseOverlayHeader(name, raw);
        if (std.mem.eql(u8, name, "KABE.BIN")) {
            const swatch = try renderKabePaletteSwatch(allocator, raw);
            defer allocator.free(swatch);
            try out_dir.writeFile(io, .{ .sub_path = "kabe_palette.png", .data = swatch });
        }
        ovl_rows[oi] = .{
            .file = name,
            .size = hdr.size,
            .load_or_table_va = hdr.load_or_table_va,
            .entry_va = hdr.entry_va,
            .sha256 = try allocator.dupe(u8, &hdr.sha256),
        };
    }

    const manifest_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-extra-banks/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .sp_fse_0 = .{
            .source_size = sp_raw.len,
            .decoded_size = sp_dec.decoded_len,
            .tile_count_8x8 = sp_dec.tile_count,
            .sheet_file = "sp_fse_0_tiles.png",
            .sheet_width = sp_dec.width,
            .sheet_height = sp_dec.height,
            .decoded_sha256 = &sp_dec.decoded_sha256,
        },
        .mura3_banks = m3_rows.items,
        .jiji_entries = jiji_rows.items,
        .ef_overlays = ef_rows.items,
        .overlays = ovl_rows,
    });
    defer allocator.free(manifest_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "extra_banks.zon", .data = manifest_bytes });

    return .{
        .mura3_banks = m3_rows.items.len,
        .mura3_total_tiles = m3_total_tiles,
        .sp_fse0_tiles = sp_dec.tile_count,
        .jiji_entries = jiji_rows.items.len,
        .ef_overlays = ef_rows.items.len,
        .standalone_overlays = ovl_rows.len,
    };
}

test "parseOverlayHeader and renderKabePaletteSwatch validate Saturn SH-2 overlays" {
    var buf: [64]u8 = @splat(0);
    std.mem.writeInt(u32, buf[0..4], 0x0606E430, .big);
    std.mem.writeInt(u32, buf[4..8], 0x0606E474, .big);
    std.mem.writeInt(u16, buf[8..10], 0x7FFF, .big);
    const hdr = try parseOverlayHeader("KABE.BIN", &buf);
    try std.testing.expectEqual(@as(u32, 0x0606E430), hdr.load_or_table_va);
    try std.testing.expectEqual(@as(u32, 0x0606E474), hdr.entry_va);

    const png = try renderKabePaletteSwatch(std.testing.allocator, &buf);
    defer std.testing.allocator.free(png);
    try std.testing.expect(png.len > 64);
    try std.testing.expectEqualStrings("\x89PNG\r\n\x1a\n", png[0..8]);
}
