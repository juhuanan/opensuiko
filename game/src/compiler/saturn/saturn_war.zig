//! Sega Saturn War Battle (`W_DATA.BIN`) dual-layer scene extractor.
//!
//! Hardware-proven layout of `W_DATA.BIN` (1,141,775 B):
//!   Nine sector-aligned dual-layer War Battle backdrops at sectors
//!   `[0, 34, 63, 88, 118, 148, 181, 214, 249]`, matching all 9 canonical
//!   OpenSuiko war scenarios (visually verified 1-to-1 against PC/PS1):
//!     0: `northern_checkpoint` (KITA)    3: `scarleticia_pollen`   (SCA1)
//!     1: `pannu_yakuta`        (KUWA)    4: `scarleticia_antidote` (SCA2)
//!     2: `gregminster`         (LAST)    5: `teo_before_fire_spear`(TEO1)
//!     6: `teo_fire_spear`      (TEO2)    7: `shasarazade`          (SHAS)
//!     8: `garan`               (GARA)
//!
//! Each scene begins with:
//!   - `[+0x000..+0x200)`: 512 B big-endian BGR555 256-color palette
//!   - `[+0x200..+0x45C)`: foreground VDP2 16-bit PNT (`20x15` = 320x240)
//!   - `[+0x45C..+0x5E0)`: scrolling sky VDP2 16-bit PNT (`16x12` = 256x192)
//!   - LZSS container #1: foreground 16x16 8bpp tile cells (index 0 transparent)
//!   - 4-byte-aligned LZSS container #2: scrolling sky 16x16 8bpp tile cells
//!
//! Emits runtime drop-in files matching `war_view_platform.ExternalBackdrop`:
//!   - `scenarios/<id>_battlefield.png` (`320x240`, transparent where sky shows)
//!   - `scenarios/<id>_sky.png` (`320x240`, tiled sky masked to sky pixels so
//!     `bf`-over-`sky` and `sky`-over-`bf` both composite identically)
//!   - `scenarios/<id>_composite.png` (`320x240` full composite)
//!   - `raw/<id>_sky_tile.png` (`256x192` seamless unmasked scrolling sky tile)
//!   - `war.zon` (`suikoden-saturn-war/1`)
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const lzss = @import("compiler_shared").lzss;
const rgba_png = @import("compiler_shared").rgba_png;
const saturn_color = @import("saturn_color.zig");
const saturn_portraits = @import("saturn_portraits.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_vdp2 = @import("saturn_vdp2.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const ScenarioSpec = struct {
    id: []const u8,
    sector_offset: u32,
};

pub const scene_count: usize = 9;
pub const scenarios = [scene_count]ScenarioSpec{
    .{ .id = "northern_checkpoint", .sector_offset = 0 },
    .{ .id = "pannu_yakuta", .sector_offset = 34 },
    .{ .id = "gregminster", .sector_offset = 63 },
    .{ .id = "scarleticia_pollen", .sector_offset = 88 },
    .{ .id = "scarleticia_antidote", .sector_offset = 118 },
    .{ .id = "teo_before_fire_spear", .sector_offset = 148 },
    .{ .id = "teo_fire_spear", .sector_offset = 181 },
    .{ .id = "shasarazade", .sector_offset = 214 },
    .{ .id = "garan", .sector_offset = 249 },
};

pub const DecodedWarScene = struct {
    fg_width: u32,
    fg_height: u32,
    battlefield_pixels: []rgba_png.Pixel,
    masked_sky_pixels: []rgba_png.Pixel,
    composite_pixels: []rgba_png.Pixel,
    sky_tile_width: u32,
    sky_tile_height: u32,
    sky_tile_pixels: []rgba_png.Pixel,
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

    // Build disjoint sky mask (alpha=255 only where battlefield is transparent)
    // and full composite so draw order between battlefield and sky is invariant.
    const masked_sky = try allocator.alloc(rgba_png.Pixel, fg.pixels.len);
    errdefer allocator.free(masked_sky);
    const comp = try allocator.alloc(rgba_png.Pixel, fg.pixels.len);
    errdefer allocator.free(comp);
    for (0..fg.height) |y| {
        const sy = y % sky.height;
        for (0..fg.width) |x| {
            const idx = y * fg.width + x;
            const fp = fg.pixels[idx];
            const sp = sky.pixels[sy * sky.width + (x % sky.width)];
            if (fp[3] != 0) {
                masked_sky[idx] = .{ 0, 0, 0, 0 };
                comp[idx] = fp;
            } else {
                masked_sky[idx] = sp;
                comp[idx] = sp;
            }
        }
    }

    return .{
        .fg_width = fg.width,
        .fg_height = fg.height,
        .battlefield_pixels = fg.pixels,
        .masked_sky_pixels = masked_sky,
        .composite_pixels = comp,
        .sky_tile_width = sky.width,
        .sky_tile_height = sky.height,
        .sky_tile_pixels = sky.pixels,
    };
}

pub const ExportedWarScene = struct {
    index: u8,
    id: []const u8,
    sector_offset: u32,
    width: u32,
    height: u32,
    sky_tile_width: u32,
    sky_tile_height: u32,
    battlefield_file: []const u8,
    sky_file: []const u8,
    sky_tile_file: []const u8,
    composite_file: []const u8,
    battlefield_sha256: [64]u8,
    sky_sha256: [64]u8,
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

    try out_dir.createDirPath(io, "scenarios");
    try out_dir.createDirPath(io, "raw");

    const out = try allocator.alloc(ExportedWarScene, scene_count);
    errdefer allocator.free(out);

    for (scenarios, 0..) |spec, i| {
        const sc = try decodeScene(allocator, wdata, spec.sector_offset);
        defer allocator.free(sc.battlefield_pixels);
        defer allocator.free(sc.masked_sky_pixels);
        defer allocator.free(sc.composite_pixels);
        defer allocator.free(sc.sky_tile_pixels);

        const bf_rel = try std.fmt.allocPrint(allocator, "scenarios/{s}_battlefield.png", .{spec.id});
        const sky_rel = try std.fmt.allocPrint(allocator, "scenarios/{s}_sky.png", .{spec.id});
        const comp_rel = try std.fmt.allocPrint(allocator, "scenarios/{s}_composite.png", .{spec.id});
        const tile_rel = try std.fmt.allocPrint(allocator, "raw/{s}_sky_tile.png", .{spec.id});

        const bf_png = try rgba_png.encode(allocator, sc.fg_width, sc.fg_height, sc.battlefield_pixels);
        defer allocator.free(bf_png);
        try out_dir.writeFile(io, .{ .sub_path = bf_rel, .data = bf_png });

        const sky_png = try rgba_png.encode(allocator, sc.fg_width, sc.fg_height, sc.masked_sky_pixels);
        defer allocator.free(sky_png);
        try out_dir.writeFile(io, .{ .sub_path = sky_rel, .data = sky_png });

        const comp_png = try rgba_png.encode(allocator, sc.fg_width, sc.fg_height, sc.composite_pixels);
        defer allocator.free(comp_png);
        try out_dir.writeFile(io, .{ .sub_path = comp_rel, .data = comp_png });

        const tile_png = try rgba_png.encode(allocator, sc.sky_tile_width, sc.sky_tile_height, sc.sky_tile_pixels);
        defer allocator.free(tile_png);
        try out_dir.writeFile(io, .{ .sub_path = tile_rel, .data = tile_png });

        out[i] = .{
            .index = @intCast(i),
            .id = spec.id,
            .sector_offset = spec.sector_offset,
            .width = sc.fg_width,
            .height = sc.fg_height,
            .sky_tile_width = sc.sky_tile_width,
            .sky_tile_height = sc.sky_tile_height,
            .battlefield_file = bf_rel,
            .sky_file = sky_rel,
            .sky_tile_file = tile_rel,
            .composite_file = comp_rel,
            .battlefield_sha256 = catalog.sha256Hex(bf_png),
            .sky_sha256 = catalog.sha256Hex(sky_png),
            .composite_sha256 = catalog.sha256Hex(comp_png),
        };
    }

    const Row = struct {
        index: u8,
        id: []const u8,
        sector_offset: u32,
        width: u32,
        height: u32,
        sky_tile_width: u32,
        sky_tile_height: u32,
        battlefield_file: []const u8,
        sky_file: []const u8,
        sky_tile_file: []const u8,
        composite_file: []const u8,
        battlefield_sha256: []const u8,
        sky_sha256: []const u8,
        composite_sha256: []const u8,
    };
    const Manifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        source_file: []const u8,
        scenarios: []const Row,
    };
    const rows = try allocator.alloc(Row, out.len);
    defer allocator.free(rows);
    for (out, rows) |*o, *r| {
        r.* = .{
            .index = o.index,
            .id = o.id,
            .sector_offset = o.sector_offset,
            .width = o.width,
            .height = o.height,
            .sky_tile_width = o.sky_tile_width,
            .sky_tile_height = o.sky_tile_height,
            .battlefield_file = o.battlefield_file,
            .sky_file = o.sky_file,
            .sky_tile_file = o.sky_tile_file,
            .composite_file = o.composite_file,
            .battlefield_sha256 = &o.battlefield_sha256,
            .sky_sha256 = &o.sky_sha256,
            .composite_sha256 = &o.composite_sha256,
        };
    }
    const manifest = try zon.stringifyAlloc(allocator, Manifest{
        .schema = "suikoden-saturn-war/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .source_file = "W_DATA.BIN",
        .scenarios = rows,
    });
    defer allocator.free(manifest);
    try out_dir.writeFile(io, .{ .sub_path = "war.zon", .data = manifest });

    return out;
}

/// Offset of the 116-entry war commander portrait archive inside `W_DATA.BIN`.
/// Table of 116 big-endian `u32` offsets relative to `0x8C800 + 116 * 4`; each
/// entry is a standard Konami LZSS container decoding to `56x64` 8bpp pixel
/// indices (0..127) using the master portrait palette at boot `0x0605DF10`.
pub const war_portraits_offset: usize = 0x8C800;
pub const war_portrait_count: usize = 116;

pub fn exportWarPortraits(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    boot: []const u8,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) !usize {
    const wdata = try saturn_release.readFile(io, allocator, image, iso_entries, "W_DATA.BIN");
    defer allocator.free(wdata);
    const data_base = war_portraits_offset + war_portrait_count * 4;
    if (data_base > wdata.len) return error.TruncatedWarData;

    const pal_off: usize = @intCast(saturn_portraits.palette_boot_va - saturn_release.japan_1_006_profile.boot_load_addr);
    if (pal_off + saturn_portraits.palette_bytes > boot.len) return error.BootBinaryTooShort;
    var pal: [128]rgba_png.Pixel = undefined;
    for (0..128) |i| {
        const c = std.mem.readInt(u16, boot[pal_off + i * 2 ..][0..2], .big);
        pal[i] = saturn_color.vdp2Rgba(c, 1, false);
    }

    try out_dir.createDirPath(io, "portraits");
    const pw: u32 = saturn_portraits.width;
    const ph: u32 = saturn_portraits.height;
    const cols: u32 = 16;
    const rows: u32 = (war_portrait_count + cols - 1) / cols;
    const sheet = try allocator.alloc(rgba_png.Pixel, cols * pw * rows * ph);
    defer allocator.free(sheet);
    @memset(sheet, .{ 0, 0, 0, 0 });

    const pixels = try allocator.alloc(rgba_png.Pixel, pw * ph);
    defer allocator.free(pixels);

    const PortraitRow = struct { index: u16, file: []const u8, sha256: []const u8 };
    var p_rows = try allocator.alloc(PortraitRow, war_portrait_count);
    defer allocator.free(p_rows);

    for (0..war_portrait_count) |i| {
        const rel = std.mem.readInt(u32, wdata[war_portraits_offset + i * 4 ..][0..4], .big);
        const dec = try lzss.decodeContainer(allocator, wdata, data_base + rel);
        defer allocator.free(dec.output);
        if (dec.output.len < pw * ph) return error.TruncatedWarPortrait;

        const cx: u32 = @intCast((i % cols) * pw);
        const cy: u32 = @intCast((i / cols) * ph);
        for (0..ph) |y| {
            for (0..pw) |x| {
                const px = pal[dec.output[y * pw + x] & 0x7F];
                pixels[y * pw + x] = px;
                sheet[(cy + y) * (cols * pw) + (cx + x)] = px;
            }
        }
        const png = try rgba_png.encode(allocator, pw, ph, pixels);
        defer allocator.free(png);
        const sub = try std.fmt.allocPrint(allocator, "portraits/war_portrait_{d:0>3}.png", .{i});
        try out_dir.writeFile(io, .{ .sub_path = sub, .data = png });
        p_rows[i] = .{
            .index = @intCast(i),
            .file = sub,
            .sha256 = try allocator.dupe(u8, &catalog.sha256Hex(png)),
        };
    }

    const sheet_png = try rgba_png.encode(allocator, cols * pw, rows * ph, sheet);
    defer allocator.free(sheet_png);
    try out_dir.writeFile(io, .{ .sub_path = "portraits/sheet.png", .data = sheet_png });

    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-war-portraits/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .source_file = "W_DATA.BIN",
        .source_offset = war_portraits_offset,
        .portrait_width = pw,
        .portrait_height = ph,
        .sheet_file = "portraits/sheet.png",
        .sheet_sha256 = catalog.sha256Hex(sheet_png),
        .portraits = p_rows,
    });
    defer allocator.free(manifest);
    try out_dir.writeFile(io, .{ .sub_path = "portraits/portraits.zon", .data = manifest });
    return war_portrait_count;
}

test "scenarios are strictly ordered and cover all 9 canonical war IDs" {
    try std.testing.expectEqual(@as(usize, 9), scenarios.len);
    for (1..scenarios.len) |i| {
        try std.testing.expect(scenarios[i].sector_offset > scenarios[i - 1].sector_offset);
    }
    try std.testing.expectEqualStrings("northern_checkpoint", scenarios[0].id);
    try std.testing.expectEqualStrings("pannu_yakuta", scenarios[1].id);
    try std.testing.expectEqualStrings("gregminster", scenarios[2].id);
    try std.testing.expectEqualStrings("garan", scenarios[8].id);
}
