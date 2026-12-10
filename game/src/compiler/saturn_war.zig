//! Sega Saturn War Battle (`W_DATA.BIN`) dual-layer scene extractor.
//!
//! Hardware-proven layout of `W_DATA.BIN` (1,141,775 B):
//!   Nine sector-aligned dual-layer War Battle backdrops at sectors
//!   `[0, 34, 63, 88, 118, 148, 181, 214, 249]`. Each scene begins with:
//!     - `[+0x000..+0x200)`: 512 B big-endian BGR555 256-color palette
//!     - `[+0x200..+0x45C)`: foreground VDP2 16-bit PNT (`20x15` = 320x240)
//!     - `[+0x45C..+0x5E0)`: scrolling sky VDP2 16-bit PNT (`16x12` = 256x192)
//!     - LZSS container #1: foreground 16x16 8bpp tile cells (index 0 transparent)
//!     - 4-byte-aligned LZSS container #2: scrolling sky 16x16 8bpp tile cells
//!
//! Exports each scene's foreground (`war_XX_fg.png`), tiled sky (`war_XX_sky.png`),
//! and 320x240 composite (`war_XX_composite.png`), plus `war.zon`.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const lzss = @import("lzss.zig");
const rgba_png = @import("rgba_png.zig");
const saturn_color = @import("saturn_color.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_vdp2 = @import("saturn_vdp2.zig");
const zon = @import("zon_fmt.zig");

pub const scene_count: usize = 9;
pub const scene_sectors = [scene_count]u32{ 0, 34, 63, 88, 118, 148, 181, 214, 249 };

pub const DecodedWarScene = struct {
    fg_width: u32,
    fg_height: u32,
    fg_pixels: []rgba_png.Pixel,
    sky_width: u32,
    sky_height: u32,
    sky_pixels: []rgba_png.Pixel,
    composite_pixels: []rgba_png.Pixel,
};

pub fn decodeScene(allocator: std.mem.Allocator, wdata: []const u8, sector_index: u32) !DecodedWarScene {
    const pos: usize = @as(usize, sector_index) * 2048;
    if (pos + 516 > wdata.len) return error.WarSceneTruncated;

    const pal_bytes = wdata[pos..][0..512];
    const w0: usize = std.mem.readInt(u16, wdata[pos + 512 ..][0..2], .big);
    const h0: usize = std.mem.readInt(u16, wdata[pos + 514 ..][0..2], .big);
    if (w0 != 20 or h0 != 15) return error.UnexpectedWarForegroundDimensions;

    const pnt1_off = pos + 516;
    const pnt1_bytes = wdata[pnt1_off..][0 .. w0 * h0 * 2];
    const pnt2_hdr = pnt1_off + w0 * h0 * 2;
    const w1: usize = std.mem.readInt(u16, wdata[pnt2_hdr..][0..2], .big);
    const h1: usize = std.mem.readInt(u16, wdata[pnt2_hdr + 2 ..][0..2], .big);
    if (w1 != 16 or h1 != 12) return error.UnexpectedWarSkyDimensions;

    const pnt2_off = pnt2_hdr + 4;
    const pnt2_bytes = wdata[pnt2_off..][0 .. w1 * h1 * 2];
    const lz1_off = pnt2_off + w1 * h1 * 2;

    const d1 = try lzss.decodeContainer(allocator, wdata, lz1_off);
    defer allocator.free(d1.output);
    const lz2_off = (lz1_off + d1.used + 3) & ~@as(usize, 3);
    const d2 = try lzss.decodeContainer(allocator, wdata, lz2_off);
    defer allocator.free(d2.output);

    const fg = try saturn_vdp2.decodePnt16BitRaw(allocator, pnt1_bytes, d1.output, pal_bytes, w0, h0, true);
    errdefer allocator.free(fg.pixels);
    const sky = try saturn_vdp2.decodePnt16BitRaw(allocator, pnt2_bytes, d2.output, pal_bytes, w1, h1, false);
    errdefer allocator.free(sky.pixels);

    // Composite tiled scrolling sky behind transparent-zero foreground.
    const comp = try allocator.alloc(rgba_png.Pixel, fg.pixels.len);
    errdefer allocator.free(comp);
    for (0..fg.height) |y| {
        const sy = y % sky.height;
        for (0..fg.width) |x| {
            const fp = fg.pixels[y * fg.width + x];
            comp[y * fg.width + x] = if (fp[3] != 0) fp else sky.pixels[sy * sky.width + (x % sky.width)];
        }
    }

    return .{
        .fg_width = fg.width,
        .fg_height = fg.height,
        .fg_pixels = fg.pixels,
        .sky_width = sky.width,
        .sky_height = sky.height,
        .sky_pixels = sky.pixels,
        .composite_pixels = comp,
    };
}

pub const ExportedWarScene = struct {
    index: u8,
    sector_offset: u32,
    fg_width: u32,
    fg_height: u32,
    sky_width: u32,
    sky_height: u32,
    fg_file: []const u8,
    sky_file: []const u8,
    composite_file: []const u8,
    composite_sha256: [64]u8,
};

pub fn exportAll(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) ![]ExportedWarScene {
    const wdata = try saturn_release.readFile(io, allocator, image, iso_entries, "W_DATA.BIN");
    defer allocator.free(wdata);

    const out = try allocator.alloc(ExportedWarScene, scene_count);
    errdefer allocator.free(out);

    for (scene_sectors, 0..) |sec, i| {
        const sc = try decodeScene(allocator, wdata, sec);
        defer allocator.free(sc.fg_pixels);
        defer allocator.free(sc.sky_pixels);
        defer allocator.free(sc.composite_pixels);

        const fg_name = try std.fmt.allocPrint(allocator, "war_{d:0>2}_fg.png", .{i});
        const sky_name = try std.fmt.allocPrint(allocator, "war_{d:0>2}_sky.png", .{i});
        const comp_name = try std.fmt.allocPrint(allocator, "war_{d:0>2}_composite.png", .{i});

        const fg_png = try rgba_png.encode(allocator, sc.fg_width, sc.fg_height, sc.fg_pixels);
        defer allocator.free(fg_png);
        try out_dir.writeFile(io, .{ .sub_path = fg_name, .data = fg_png });

        const sky_png = try rgba_png.encode(allocator, sc.sky_width, sc.sky_height, sc.sky_pixels);
        defer allocator.free(sky_png);
        try out_dir.writeFile(io, .{ .sub_path = sky_name, .data = sky_png });

        const comp_png = try rgba_png.encode(allocator, sc.fg_width, sc.fg_height, sc.composite_pixels);
        defer allocator.free(comp_png);
        try out_dir.writeFile(io, .{ .sub_path = comp_name, .data = comp_png });

        out[i] = .{
            .index = @intCast(i),
            .sector_offset = sec,
            .fg_width = sc.fg_width,
            .fg_height = sc.fg_height,
            .sky_width = sc.sky_width,
            .sky_height = sc.sky_height,
            .fg_file = fg_name,
            .sky_file = sky_name,
            .composite_file = comp_name,
            .composite_sha256 = catalog.sha256Hex(comp_png),
        };
    }

    const Row = struct {
        index: u8,
        sector_offset: u32,
        fg_width: u32,
        fg_height: u32,
        sky_width: u32,
        sky_height: u32,
        fg_file: []const u8,
        sky_file: []const u8,
        composite_file: []const u8,
        composite_sha256: []const u8,
    };
    const Manifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        source_file: []const u8,
        scenes: []const Row,
    };
    const rows = try allocator.alloc(Row, out.len);
    defer allocator.free(rows);
    for (out, rows) |*o, *r| {
        r.* = .{
            .index = o.index,
            .sector_offset = o.sector_offset,
            .fg_width = o.fg_width,
            .fg_height = o.fg_height,
            .sky_width = o.sky_width,
            .sky_height = o.sky_height,
            .fg_file = o.fg_file,
            .sky_file = o.sky_file,
            .composite_file = o.composite_file,
            .composite_sha256 = &o.composite_sha256,
        };
    }
    const manifest = try zon.stringifyAlloc(allocator, Manifest{
        .schema = "suikoden-saturn-war/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .source_file = "W_DATA.BIN",
        .scenes = rows,
    });
    defer allocator.free(manifest);
    try out_dir.writeFile(io, .{ .sub_path = "war.zon", .data = manifest });

    return out;
}

test "scene_sectors are strictly increasing across all 9 war battlefields" {
    try std.testing.expectEqual(@as(usize, 9), scene_sectors.len);
    for (1..scene_sectors.len) |i| {
        try std.testing.expect(scene_sectors[i] > scene_sectors[i - 1]);
    }
    _ = saturn_color;
}
