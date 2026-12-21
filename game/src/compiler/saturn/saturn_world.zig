//! Sega Saturn world map extractor (`SOTO.BIN` + `PUNI.BIN` + `VIL_PAL.BIN[0]`).
//!
//! Hardware-proven from boot `0` (0x06018FE0..0x06019008):
//! - `SOTO.BIN` (VFS entries 343..354, Low Work RAM 0x00270000) holds up to 12
//!   world-map region overlays; `+0x1C` points to a descriptor `{ w: u16 BE,
//!   h: u16 BE, tilemap_va: u32 BE }` (`160x120` 16x16 tiles = `2560x1920 px`).
//! - `tilemap_va` points to a Suikoden LZSS container decoding to `w * h * 2`
//!   bytes (`38,400 B`) of big-endian 16-bit VDP2 Pattern Name Table entries.
//! - `PUNI.BIN` (VFS entries 355..366) holds the paired LZSS-compressed 81,920 B
//!   VDP2 16x16 8bpp tile banks (`320` cells per region).
//! - `VIL_PAL.BIN[0]` (VFS ID 79, 512 B) supplies the world-map 256-color
//!   big-endian BGR555 palette (uploaded to CRAM 0x25F00400 alongside PUNI.BIN).
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const lzss = @import("compiler_shared").lzss;
const rgba_png = @import("compiler_shared").rgba_png;
const saturn_vdp2 = @import("saturn_vdp2.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const soto_base: u32 = 0x00270000;
pub const world_palette_vil_index: usize = 0;

pub const WorldRegionHeader = struct {
    width_tiles: u16,
    height_tiles: u16,
    tilemap_off: usize,
};

pub fn parseSotoHeader(soto: []const u8) !WorldRegionHeader {
    if (soto.len < 0x28) return error.TruncatedSotoOverlay;
    const desc_va = std.mem.readInt(u32, soto[0x1C..0x20], .big);
    if (desc_va < soto_base) return error.InvalidSotoPointer;
    const desc_off: usize = @intCast(desc_va - soto_base);
    if (desc_off + 8 > soto.len) return error.InvalidSotoPointer;
    const tw = std.mem.readInt(u16, soto[desc_off..][0..2], .big);
    const th = std.mem.readInt(u16, soto[desc_off + 2 ..][0..2], .big);
    const tm_va = std.mem.readInt(u32, soto[desc_off + 4 ..][0..4], .big);
    if (tw == 0 or th == 0 or tw > 256 or th > 256 or tm_va < soto_base) return error.InvalidSotoDescriptor;
    const tm_off: usize = @intCast(tm_va - soto_base);
    if (tm_off + 4 > soto.len) return error.InvalidSotoPointer;
    return .{ .width_tiles = tw, .height_tiles = th, .tilemap_off = tm_off };
}

pub const ExportedWorldRegion = struct {
    region_index: u8,
    soto_vfs_id: u16,
    puni_vfs_id: u16,
    width: u32,
    height: u32,
    file: []const u8,
    png_sha256: [64]u8,
};

pub fn exportAll(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    vfs: []const saturn_vfs.Entry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) ![]ExportedWorldRegion {
    const vil_entries = saturn_vfs.sliceForContainer(vfs, "VIL_PAL.BIN");
    if (world_palette_vil_index >= vil_entries.len) return error.MissingWorldPalette;
    const pal_bytes = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, vil_entries[world_palette_vil_index]);
    defer allocator.free(pal_bytes);

    const soto_entries = saturn_vfs.sliceForContainer(vfs, "SOTO.BIN");
    const puni_entries = saturn_vfs.sliceForContainer(vfs, "PUNI.BIN");
    const count = @min(soto_entries.len, puni_entries.len);

    var results: std.ArrayList(ExportedWorldRegion) = .empty;
    errdefer results.deinit(allocator);

    for (0..count) |i| {
        if (soto_entries[i].byte_size < 0x40 or puni_entries[i].byte_size < 8) continue;
        const soto = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, soto_entries[i]);
        defer allocator.free(soto);
        const hdr = parseSotoHeader(soto) catch continue;

        const tm_dec = lzss.decodeContainer(allocator, soto, hdr.tilemap_off) catch continue;
        defer allocator.free(tm_dec.output);
        if (tm_dec.output.len < @as(usize, hdr.width_tiles) * @as(usize, hdr.height_tiles) * 2) continue;

        const puni = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, puni_entries[i]);
        defer allocator.free(puni);
        const tile_dec = lzss.decodeContainer(allocator, puni, 0) catch continue;
        defer allocator.free(tile_dec.output);

        const screen = try saturn_vdp2.decodePnt16BitRaw(
            allocator,
            tm_dec.output,
            tile_dec.output,
            pal_bytes,
            hdr.width_tiles,
            hdr.height_tiles,
            false,
        );
        defer allocator.free(screen.pixels);
        const png = try rgba_png.encode(allocator, screen.width, screen.height, screen.pixels);
        defer allocator.free(png);

        const fname = try std.fmt.allocPrint(allocator, "world_{d:0>2}.png", .{i});
        try out_dir.writeFile(io, .{ .sub_path = fname, .data = png });
        try results.append(allocator, .{
            .region_index = @intCast(i),
            .soto_vfs_id = soto_entries[i].id,
            .puni_vfs_id = puni_entries[i].id,
            .width = screen.width,
            .height = screen.height,
            .file = fname,
            .png_sha256 = catalog.sha256Hex(png),
        });
    }

    const ManifestRegion = struct {
        region_index: u8,
        soto_vfs_id: u16,
        puni_vfs_id: u16,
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
        regions: []const ManifestRegion,
    };
    const pal_sha = catalog.sha256Hex(pal_bytes);
    const mregions = try allocator.alloc(ManifestRegion, results.items.len);
    defer allocator.free(mregions);
    for (results.items, mregions) |*r, *m| {
        m.* = .{
            .region_index = r.region_index,
            .soto_vfs_id = r.soto_vfs_id,
            .puni_vfs_id = r.puni_vfs_id,
            .width = r.width,
            .height = r.height,
            .file = r.file,
            .png_sha256 = &r.png_sha256,
        };
    }
    const manifest_bytes = try zon.stringifyAlloc(allocator, Manifest{
        .schema = "suikoden-saturn-world/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .palette_source = "VIL_PAL.BIN[0]",
        .palette_sha256 = &pal_sha,
        .regions = mregions,
    });
    defer allocator.free(manifest_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "world.zon", .data = manifest_bytes });

    return results.toOwnedSlice(allocator);
}

test "parseSotoHeader decodes 160x120 descriptor pointer and tilemap offset" {
    var fake: [0x60]u8 = @splat(0);
    std.mem.writeInt(u32, fake[0x1C..0x20], soto_base + 0x40, .big);
    std.mem.writeInt(u16, fake[0x40..0x42], 160, .big);
    std.mem.writeInt(u16, fake[0x42..0x44], 120, .big);
    std.mem.writeInt(u32, fake[0x44..0x48], soto_base + 0x50, .big);

    const hdr = try parseSotoHeader(&fake);
    try std.testing.expectEqual(@as(u16, 160), hdr.width_tiles);
    try std.testing.expectEqual(@as(u16, 120), hdr.height_tiles);
    try std.testing.expectEqual(@as(usize, 0x50), hdr.tilemap_off);
}
