//! Sega Saturn portrait decoder (`Q_FACE.XXX` + boot `0` CRAM palette).
//! Each of the 112 VFS entries in `Q_FACE.XXX` is a standard Suikoden LZSS
//! container decoding to 3,584 bytes = 56x64 8bpp linear pixel indices (0..127).
//!
//! Provenance (boot `0` load base 0x06004000):
//! - Portrait VDP1 draw command at 0x0601D0D0 uses CMDPMOD=0x0098 (128-color
//!   color bank), CMDCOLR=0x2680 (CRAM index 0x0680 = byte offset 0x25F00D00),
//!   CMDSRCA=0xFC80 (VDP1 VRAM 0x25C7E400), CMDSIZE=0x0740 (56x64).
//! - CRAM uploader at 0x06024AD8 copies 0x0605DE10..0x0605E010 into
//!   0x25F00C00..0x25F00DFF, placing the 128-color (256-byte) big-endian
//!   BGR555 master portrait palette at boot VA 0x0605DF10 (+0x59F10).
//! - The 112-entry (character_id, Q_FACE_vfs_ptr) table lives in STONE.BIN at
//!   +0x23404 (and IKKI.BIN at +0x1044).
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const lzss = @import("compiler_shared").lzss;
const rgba_png = @import("compiler_shared").rgba_png;
const saturn_color = @import("saturn_color.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const width: u32 = 56;
pub const height: u32 = 64;
pub const plane_bytes: usize = width * height;
pub const expected_count: usize = 112;
pub const palette_boot_va: u32 = 0x0605DF10;
pub const palette_bytes: usize = 128 * 2;
pub const stone_table_offset: usize = 0x23404;
pub const qface_vfs_va: u32 = 0x0605ACB8;

pub const ExportedPortrait = struct {
    index: u16,
    vfs_id: u16,
    source_character_id: u16,
    sector_offset: u32,
    compressed_bytes: u32,
    file: []const u8,
    png_sha256: [64]u8,
};

/// Parse the 112-entry `(source_character_id: u32 BE, qface_vfs_va: u32 BE)`
/// table in `STONE.BIN` at +0x23404, returning the `04_PLAY` character ID for
/// each `Q_FACE.XXX` ordinal `0..111`.
pub fn parseStoneCharacterIds(stone_bytes: []const u8) ![expected_count]u16 {
    if (stone_table_offset + expected_count * 8 > stone_bytes.len) return error.InvalidStonePortraitTable;
    var ids: [expected_count]u16 = @splat(0xFFFF);
    var seen: [expected_count]bool = @splat(false);
    for (0..expected_count) |i| {
        const rec = stone_bytes[stone_table_offset + i * 8 ..][0..8];
        const cid = std.mem.readInt(u32, rec[0..4], .big);
        const ptr = std.mem.readInt(u32, rec[4..8], .big);
        if (ptr < qface_vfs_va or (ptr - qface_vfs_va) % saturn_vfs.record_stride != 0) {
            return error.InvalidStonePortraitTable;
        }
        const ordinal: usize = @intCast((ptr - qface_vfs_va) / saturn_vfs.record_stride);
        if (ordinal >= expected_count or seen[ordinal]) return error.InvalidStonePortraitTable;
        seen[ordinal] = true;
        ids[ordinal] = @intCast(cid);
    }
    return ids;
}

pub fn decodePlane(allocator: std.mem.Allocator, compressed: []const u8) ![]u8 {
    const decoded = try lzss.decodeContainer(allocator, compressed, 0);
    errdefer allocator.free(decoded.output);
    if (decoded.output.len != plane_bytes) return error.InvalidSaturnPortraitSize;
    return decoded.output;
}

pub fn decodePalette128(palette_be: []const u8) [128]rgba_png.Pixel {
    std.debug.assert(palette_be.len >= palette_bytes);
    var out: [128]rgba_png.Pixel = undefined;
    for (0..128) |i| {
        out[i] = saturn_color.vdp2Rgba(saturn_color.readBe16(palette_be, i * 2), @intCast(i), true);
    }
    return out;
}

pub fn renderPixels(plane: []const u8, palette: *const [128]rgba_png.Pixel, out: *[plane_bytes]rgba_png.Pixel) !void {
    if (plane.len != plane_bytes) return error.InvalidSaturnPortraitSize;
    for (plane, out) |idx, *px| {
        if (idx >= 128) return error.PortraitIndexOutOfRange;
        px.* = palette[idx];
    }
}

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
) ![]ExportedPortrait {
    const pal_off: usize = @intCast(palette_boot_va - saturn_release.japan_1_006_profile.boot_load_addr);
    if (pal_off + palette_bytes > boot.len) return error.MissingPortraitPalette;
    const pal_bytes = boot[pal_off..][0..palette_bytes];
    const palette = decodePalette128(pal_bytes);

    const stone = try saturn_release.readFile(io, allocator, image, iso_entries, "STONE.BIN");
    defer allocator.free(stone);
    const char_ids = try parseStoneCharacterIds(stone);

    const face_entries = saturn_vfs.sliceForContainer(vfs, "Q_FACE.XXX");
    if (face_entries.len != expected_count) return error.UnexpectedPortraitCount;

    const results = try allocator.alloc(ExportedPortrait, face_entries.len);
    errdefer allocator.free(results);

    // Also compose a 14x8 contact sheet for quick inspection.
    const cols: u32 = 14;
    const rows: u32 = 8;
    const sheet_w: u32 = cols * width;
    const sheet_h: u32 = rows * height;
    const sheet = try allocator.alloc(rgba_png.Pixel, @as(usize, sheet_w) * sheet_h);
    defer allocator.free(sheet);
    @memset(sheet, .{ 0, 0, 0, 0 });

    var pixels: [plane_bytes]rgba_png.Pixel = undefined;
    for (face_entries, 0..) |entry, i| {
        const raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, entry);
        defer allocator.free(raw);
        const plane = try decodePlane(allocator, raw);
        defer allocator.free(plane);
        try renderPixels(plane, &palette, &pixels);

        const png = try rgba_png.encode(allocator, width, height, &pixels);
        defer allocator.free(png);
        const name = try std.fmt.allocPrint(allocator, "portrait_{d:0>3}.png", .{i});
        try out_dir.writeFile(io, .{ .sub_path = name, .data = png });

        const gx: u32 = @intCast(i % cols);
        const gy: u32 = @intCast(i / cols);
        for (0..height) |y| {
            const dst_row = (@as(usize, gy) * height + y) * sheet_w + @as(usize, gx) * width;
            @memcpy(sheet[dst_row..][0..width], pixels[y * width ..][0..width]);
        }

        results[i] = .{
            .index = @intCast(i),
            .vfs_id = entry.id,
            .source_character_id = char_ids[i],
            .sector_offset = entry.sector_offset,
            .compressed_bytes = entry.byte_size,
            .file = name,
            .png_sha256 = catalog.sha256Hex(png),
        };
    }

    const sheet_png = try rgba_png.encode(allocator, sheet_w, sheet_h, sheet);
    defer allocator.free(sheet_png);
    try out_dir.writeFile(io, .{ .sub_path = "portraits_sheet.png", .data = sheet_png });

    const ManifestEntry = struct {
        index: u16,
        vfs_id: u16,
        source_character_id: u16,
        sector_offset: u32,
        compressed_bytes: u32,
        width: u32,
        height: u32,
        file: []const u8,
        png_sha256: []const u8,
    };
    const Manifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        palette_source: []const u8,
        palette_sha256: []const u8,
        character_id_source: []const u8,
        sheet_file: []const u8,
        sheet_sha256: []const u8,
        portraits: []const ManifestEntry,
    };
    const pal_sha = catalog.sha256Hex(pal_bytes);
    const sheet_sha = catalog.sha256Hex(sheet_png);
    const items = try allocator.alloc(ManifestEntry, results.len);
    defer allocator.free(items);
    for (results, items) |*r, *m| {
        m.* = .{
            .index = r.index,
            .vfs_id = r.vfs_id,
            .source_character_id = r.source_character_id,
            .sector_offset = r.sector_offset,
            .compressed_bytes = r.compressed_bytes,
            .width = width,
            .height = height,
            .file = r.file,
            .png_sha256 = &r.png_sha256,
        };
    }
    const manifest_bytes = try zon.stringifyAlloc(allocator, Manifest{
        .schema = "suikoden-saturn-portraits/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .palette_source = "0@0x0605DF10",
        .palette_sha256 = &pal_sha,
        .character_id_source = "STONE.BIN+0x23404",
        .sheet_file = "portraits_sheet.png",
        .sheet_sha256 = &sheet_sha,
        .portraits = items,
    });
    defer allocator.free(manifest_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "portraits.zon", .data = manifest_bytes });

    return results;
}

test "renderPixels maps index 0 transparent and non-zero through 128-color BGR555 palette" {
    var pal_bytes: [palette_bytes]u8 = @splat(0);
    std.mem.writeInt(u16, pal_bytes[0..2], 0x7FFF, .big); // index 0 -> transparent
    std.mem.writeInt(u16, pal_bytes[2..4], 0x001F, .big); // index 1 -> red
    const pal = decodePalette128(&pal_bytes);

    var plane: [plane_bytes]u8 = @splat(0);
    plane[1] = 1;
    var out: [plane_bytes]rgba_png.Pixel = undefined;
    try renderPixels(&plane, &pal, &out);
    try std.testing.expectEqual(rgba_png.Pixel{ 0, 0, 0, 0 }, out[0]);
    try std.testing.expectEqual(rgba_png.Pixel{ 255, 0, 0, 255 }, out[1]);
}
