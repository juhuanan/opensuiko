//! Sega Saturn VDP2 2x2 (16x16 pixel) 8bpp tilemap still-screen decoder.
//!
//! Layout shared by K_LOGO.BIN, TM_LOGO.BIN, TOSYO.BIN, and E_DATA.BIN[1..3]:
//!   +0x00: width_tiles  (u16 BE, e.g. 20 -> 320 px)
//!   +0x02: height_tiles (u16 BE, e.g. 15 -> 240 px, or 16 -> 256 px)
//!   +0x04: Pattern Name Table (width_tiles * height_tiles * u16 BE).
//!          Each PNT entry `e` addresses a 16x16 8bpp character cell at byte
//!          offset `(e & 0x7FFF) * 32`, laid out as four 8x8 8bpp tiles in
//!          VDP2 2x2 order: top-left (+0), top-right (+64), bottom-left (+128),
//!          bottom-right (+192).
//!   +4 + w*h*2: Suikoden LZSS container (`[u32 LE comp_len][lzss]`) decoding
//!          the character cell bank.
//!
//! Palettes come from the owning overlay's verified CRAM upload tables:
//!   - K_LOGO.BIN:     TAKU.BIN  +0x8A8C (VA 0x06076A8C -> CRAM 0x25F00000)
//!   - TOSYO.BIN:      BOOK.BIN  +0x0008 (VA 0x0606E008 -> CRAM 0x25F00000)
//!   - E_DATA.BIN[1]:  END.BIN   +0x511C (VA 0x0607311C -> CRAM 0x25F00200)
//!   - E_DATA.BIN[2]:  END.BIN   +0x577C (VA 0x0607377C -> CRAM 0x25F00800)
//!   - E_DATA.BIN[3]:  END.BIN   +0x577C (VA 0x0607377C -> CRAM 0x25F00800)
//!
//! Overlay-embedded 32-bit PNT backdrops (32-tile-wide 2-word VDP2 PNT +
//! uncompressed 16x16 8bpp cells + trailing 512-byte BGR555 palette):
//!   - TITLE.BIN: PNT +0x00E84, cells +0x01E84 (119,808 B), pal +0x1F284 (384x240)
//!   - STONE.BIN: PNT +0x00340, cells +0x01340 (111,616 B), pal +0x1C740 (320x480)
//!   - WIND.BIN:  PNT +0x0050C, cells +0x0150C (119,808 B), pal +0x1E90C (320x240)
//!   - NAME.BIN:  PNT +0x051F0, cells +0x061F0 ( 76,800 B), pal +0x18DF0 (512x256)
//!   - OVER.BIN:  PNT +0x092AC, cells +0x0A2AC ( 79,872 B), pal +0x1DAAC (512x512)
//!   - SOKO.BIN:  PNT +0x00480, cells +0x00C80 (119,808 B), pal +0x1E080 (320x240)
//!
//! Bathhouse backgrounds (`BATH_BG.BIN` VFS[0..3] + `BATH_BG.BIN` VFS[4] 512 B palette):
//!   - Shared 20x15 16-bit PNT in `BATH.BIN` at +0x06EB8 (VA 0x06074EB8),
//!     addressing 16x16 8bpp cells inside each LZSS-decoded 98,304 B bank.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const lzss = @import("compiler_shared").lzss;
const rgba_png = @import("compiler_shared").rgba_png;
const saturn_color = @import("saturn_color.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const DecodedScreen = struct {
    width: u32,
    height: u32,
    pixels: []rgba_png.Pixel,
};

/// Decode a 16-bit VDP2 PNT (2x2 16x16 8bpp cells) given pre-separated
/// PNT bytes, decoded cell bank, and big-endian BGR555 palette.
pub fn decodePnt16BitRaw(
    allocator: std.mem.Allocator,
    pnt_bytes: []const u8,
    cells: []const u8,
    palette_be: []const u8,
    tw: usize,
    th: usize,
    transparent_zero: bool,
) !DecodedScreen {
    if (tw == 0 or th == 0 or tw * th * 2 > pnt_bytes.len) return error.InvalidVdp2Screen;
    var palette: [256]rgba_png.Pixel = @splat(.{ 0, 0, 0, 255 });
    const color_count = @min(@as(usize, 256), palette_be.len / 2);
    for (0..color_count) |i| {
        palette[i] = saturn_color.vdp2Rgba(saturn_color.readBe16(palette_be, i * 2), @intCast(i), transparent_zero);
    }

    const width: u32 = @intCast(tw * 16);
    const height: u32 = @intCast(th * 16);
    const pixels = try allocator.alloc(rgba_png.Pixel, @as(usize, width) * height);
    errdefer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 255 });

    for (0..th) |ty| {
        for (0..tw) |tx| {
            const pnt = saturn_color.readBe16(pnt_bytes, (ty * tw + tx) * 2);
            const cell_off: usize = @as(usize, pnt & 0x7FFF) * 32;
            if (cell_off + 256 > cells.len) continue;
            const cell = cells[cell_off..][0..256];

            for (0..4) |sub| {
                const sub_x: usize = (sub & 1) * 8;
                const sub_y: usize = (sub >> 1) * 8;
                const sub_tile = cell[sub * 64 ..][0..64];
                for (0..8) |py| {
                    const dst_y = ty * 16 + sub_y + py;
                    const dst_row = dst_y * width + tx * 16 + sub_x;
                    for (0..8) |px| {
                        pixels[dst_row + px] = palette[sub_tile[py * 8 + px]];
                    }
                }
            }
        }
    }
    return .{ .width = width, .height = height, .pixels = pixels };
}

/// Decode a VDP2 2x2 (16x16) 8bpp PNT+LZSS screen using a big-endian BGR555 palette.
pub fn decodePnt16x16(
    allocator: std.mem.Allocator,
    screen_bytes: []const u8,
    palette_be: []const u8,
    transparent_zero: bool,
) !DecodedScreen {
    if (screen_bytes.len < 8) return error.InvalidVdp2Screen;
    const tw: usize = saturn_color.readBe16(screen_bytes, 0);
    const th: usize = saturn_color.readBe16(screen_bytes, 2);
    if (tw == 0 or th == 0 or tw > 64 or th > 64) return error.InvalidVdp2Dimensions;
    const pnt_end = 4 + tw * th * 2;
    if (pnt_end + 4 > screen_bytes.len) return error.InvalidVdp2Screen;

    const decoded = try lzss.decodeContainer(allocator, screen_bytes, pnt_end);
    defer allocator.free(decoded.output);
    return decodePnt16BitRaw(allocator, screen_bytes[4..pnt_end], decoded.output, palette_be, tw, th, transparent_zero);
}

/// Decode a VDP2 32-bit-PNT (2-word per entry, 32-tile-wide plane) screen
/// backed by raw uncompressed 16x16 8bpp cells and a 256-color BGR555 palette.
/// Supports VDP2 horizontal flip (bit 30) and vertical flip (bit 31).
pub fn decodePnt32Bit16x16(
    allocator: std.mem.Allocator,
    pnt_bytes: []const u8,
    cells: []const u8,
    palette_be: []const u8,
    out_tw: usize,
    out_th: usize,
    transparent_zero: bool,
) !DecodedScreen {
    const plane_stride: usize = 32;
    if (out_tw == 0 or out_th == 0 or out_tw > plane_stride) return error.InvalidVdp2Dimensions;
    if (out_th * plane_stride * 4 > pnt_bytes.len) return error.InvalidVdp2Screen;

    var palette: [256]rgba_png.Pixel = @splat(.{ 0, 0, 0, 255 });
    const color_count = @min(@as(usize, 256), palette_be.len / 2);
    for (0..color_count) |i| {
        palette[i] = saturn_color.vdp2Rgba(saturn_color.readBe16(palette_be, i * 2), @intCast(i), transparent_zero);
    }

    const width: u32 = @intCast(out_tw * 16);
    const height: u32 = @intCast(out_th * 16);
    const pixels = try allocator.alloc(rgba_png.Pixel, @as(usize, width) * height);
    errdefer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 255 });

    for (0..out_th) |ty| {
        for (0..out_tw) |tx| {
            const pnt = std.mem.readInt(u32, pnt_bytes[(ty * plane_stride + tx) * 4 ..][0..4], .big);
            const flip_x = (pnt & 0x40000000) != 0;
            const flip_y = (pnt & 0x80000000) != 0;
            const cell_off: usize = @as(usize, pnt & 0x7FFF) * 32;
            if (cell_off + 256 > cells.len) continue;
            const cell = cells[cell_off..][0..256];

            for (0..16) |py| {
                const sy = if (flip_y) (15 - py) else py;
                const sub_y = sy >> 3;
                const in_y = sy & 7;
                const dst_row = (ty * 16 + py) * width + tx * 16;
                for (0..16) |px| {
                    const sx = if (flip_x) (15 - px) else px;
                    const sub_x = sx >> 3;
                    const in_x = sx & 7;
                    const sub = (sub_y << 1) | sub_x;
                    const idx = cell[sub * 64 + in_y * 8 + in_x];
                    pixels[dst_row + px] = palette[idx];
                }
            }
        }
    }

    return .{ .width = width, .height = height, .pixels = pixels };
}

pub const ExportedStill = struct {
    id: []const u8,
    source_file: []const u8,
    palette_source: []const u8,
    width: u32,
    height: u32,
    file: []const u8,
    png_sha256: [64]u8,
};

pub fn exportVerifiedStills(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    vfs: []const saturn_vfs.Entry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) ![]ExportedStill {
    const taku = try saturn_release.readFile(io, allocator, image, iso_entries, "TAKU.BIN");
    defer allocator.free(taku);
    const book = try saturn_release.readFile(io, allocator, image, iso_entries, "BOOK.BIN");
    defer allocator.free(book);
    const end_ovl = try saturn_release.readFile(io, allocator, image, iso_entries, "END.BIN");
    defer allocator.free(end_ovl);

    const k_logo = try saturn_release.readFile(io, allocator, image, iso_entries, "K_LOGO.BIN");
    defer allocator.free(k_logo);
    const tosyo = try saturn_release.readFile(io, allocator, image, iso_entries, "TOSYO.BIN");
    defer allocator.free(tosyo);
    const tm_logo = try saturn_release.readFile(io, allocator, image, iso_entries, "TM_LOGO.BIN");
    defer allocator.free(tm_logo);
    const kabe_ovl = try saturn_release.readFile(io, allocator, image, iso_entries, "KABE.BIN");
    defer allocator.free(kabe_ovl);
    const wall_bin = try saturn_release.readFile(io, allocator, image, iso_entries, "WALL.BIN");
    defer allocator.free(wall_bin);

    const edata_vfs = saturn_vfs.sliceForContainer(vfs, "E_DATA.BIN");
    if (edata_vfs.len < 4) return error.MissingEndingData;
    const ed1 = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, edata_vfs[1]);
    defer allocator.free(ed1);
    const ed2 = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, edata_vfs[2]);
    defer allocator.free(ed2);
    const ed3 = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, edata_vfs[3]);
    defer allocator.free(ed3);

    const Job = struct {
        id: []const u8,
        source_file: []const u8,
        palette_source: []const u8,
        out_name: []const u8,
        data: []const u8,
        palette: []const u8,
        transparent_zero: bool,
    };
    const jobs = [_]Job{
        .{
            .id = "konami_logo",
            .source_file = "K_LOGO.BIN",
            .palette_source = "TAKU.BIN+0x8A8C",
            .out_name = "konami_logo.png",
            .data = k_logo,
            .palette = taku[0x8A8C..][0..96],
            .transparent_zero = false,
        },
        .{
            .id = "library_screen",
            .source_file = "TOSYO.BIN",
            .palette_source = "BOOK.BIN+0x0008",
            .out_name = "library_screen.png",
            .data = tosyo,
            .palette = book[0x0008..][0..512],
            .transparent_zero = false,
        },
        .{
            .id = "ending_screen_1",
            .source_file = "E_DATA.BIN[1]",
            .palette_source = "END.BIN+0x511C",
            .out_name = "ending_screen_1.png",
            .data = ed1,
            .palette = end_ovl[0x511C..][0..512],
            .transparent_zero = false,
        },
        .{
            .id = "ending_screen_2",
            .source_file = "E_DATA.BIN[2]",
            .palette_source = "END.BIN+0x577C",
            .out_name = "ending_screen_2.png",
            .data = ed2,
            .palette = end_ovl[0x577C..][0..512],
            .transparent_zero = false,
        },
        .{
            .id = "ending_screen_3",
            .source_file = "E_DATA.BIN[3]",
            .palette_source = "END.BIN+0x577C",
            .out_name = "ending_screen_3.png",
            .data = ed3,
            .palette = end_ovl[0x577C..][0..512],
            .transparent_zero = false,
        },
        .{
            .id = "truemotion_logo",
            .source_file = "TM_LOGO.BIN",
            .palette_source = "TAKU.BIN+0x8A8C",
            .out_name = "tm_logo.png",
            .data = tm_logo,
            .palette = taku[0x8A8C..][0..512],
            .transparent_zero = false,
        },
    };

    const OverlayJob = struct {
        id: []const u8,
        source_file: []const u8,
        palette_source: []const u8,
        out_name: []const u8,
        pnt_off: usize,
        cells_off: usize,
        pal_off: usize,
        tw: usize,
        th: usize,
    };
    const overlay_jobs = [_]OverlayJob{
        .{ .id = "title_screen", .source_file = "TITLE.BIN", .palette_source = "TITLE.BIN+0x1F284", .out_name = "title_screen.png", .pnt_off = 0x00E84, .cells_off = 0x01E84, .pal_off = 0x1F284, .tw = 20, .th = 15 },
        .{ .id = "stone_tablet_bg", .source_file = "STONE.BIN", .palette_source = "STONE.BIN+0x1C740", .out_name = "stone_tablet_bg.png", .pnt_off = 0x00340, .cells_off = 0x01340, .pal_off = 0x1C740, .tw = 20, .th = 30 },
        .{ .id = "wind_menu_bg", .source_file = "WIND.BIN", .palette_source = "WIND.BIN+0x1E90C", .out_name = "wind_menu_bg.png", .pnt_off = 0x0050C, .cells_off = 0x0150C, .pal_off = 0x1E90C, .tw = 20, .th = 15 },
        .{ .id = "name_entry_bg", .source_file = "NAME.BIN", .palette_source = "NAME.BIN+0x18DF0", .out_name = "name_entry_bg.png", .pnt_off = 0x051F0, .cells_off = 0x061F0, .pal_off = 0x18DF0, .tw = 20, .th = 15 },
        .{ .id = "gameover_save_bg", .source_file = "OVER.BIN", .palette_source = "OVER.BIN+0x1DAAC", .out_name = "gameover_save_bg.png", .pnt_off = 0x092AC, .cells_off = 0x0A2AC, .pal_off = 0x1DAAC, .tw = 20, .th = 15 },
        .{ .id = "warehouse_bg", .source_file = "SOKO.BIN", .palette_source = "SOKO.BIN+0x1E080", .out_name = "warehouse_bg.png", .pnt_off = 0x00480, .cells_off = 0x00C80, .pal_off = 0x1E080, .tw = 20, .th = 15 },
        .{ .id = "coliseum_arena_bg", .source_file = "TOGI.BIN", .palette_source = "TOGI.BIN+0x13C40", .out_name = "togi_coliseum_bg.png", .pnt_off = 0x00040, .cells_off = 0x01040, .pal_off = 0x13C40, .tw = 20, .th = 15 },
        .{ .id = "dice_bowl_bg", .source_file = "DICE.BIN", .palette_source = "DICE.BIN+0x05454", .out_name = "dice_bowl_bg.png", .pnt_off = 0x00654, .cells_off = 0x00E54, .pal_off = 0x05454, .tw = 20, .th = 15 },
        .{ .id = "dice_tatami_bg", .source_file = "DICE.BIN", .palette_source = "DICE.BIN+0x06654", .out_name = "dice_tatami_bg.png", .pnt_off = 0x05654, .cells_off = 0x05E54, .pal_off = 0x06654, .tw = 20, .th = 15 },
        .{ .id = "card_table_bg", .source_file = "CARD.BIN", .palette_source = "CARD.BIN+0x04314", .out_name = "card_table_bg.png", .pnt_off = 0x00714, .cells_off = 0x00F14, .pal_off = 0x04314, .tw = 20, .th = 15 },
        .{ .id = "coin_table_bg", .source_file = "COIN.BIN", .palette_source = "COIN.BIN+0x083A0", .out_name = "coin_table_bg.png", .pnt_off = 0x047A0, .cells_off = 0x04FA0, .pal_off = 0x083A0, .tw = 20, .th = 15 },
    };

    const bath_ovl = try saturn_release.readFile(io, allocator, image, iso_entries, "BATH.BIN");
    defer allocator.free(bath_ovl);
    const bath_vfs = saturn_vfs.sliceForContainer(vfs, "BATH_BG.BIN");
    if (bath_vfs.len < 5) return error.MissingBathData;
    const bath_pal = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, bath_vfs[4]);
    defer allocator.free(bath_pal);

    const results = try allocator.alloc(ExportedStill, jobs.len + overlay_jobs.len + 5);
    errdefer allocator.free(results);

    for (jobs, 0..) |job, i| {
        const screen = try decodePnt16x16(allocator, job.data, job.palette, job.transparent_zero);
        defer allocator.free(screen.pixels);
        const png = try rgba_png.encode(allocator, screen.width, screen.height, screen.pixels);
        defer allocator.free(png);
        try out_dir.writeFile(io, .{ .sub_path = job.out_name, .data = png });
        results[i] = .{
            .id = job.id,
            .source_file = job.source_file,
            .palette_source = job.palette_source,
            .width = screen.width,
            .height = screen.height,
            .file = job.out_name,
            .png_sha256 = catalog.sha256Hex(png),
        };
    }

    for (overlay_jobs, 0..) |oj, k| {
        const raw = try saturn_release.readFile(io, allocator, image, iso_entries, oj.source_file);
        defer allocator.free(raw);
        const screen = try decodePnt32Bit16x16(
            allocator,
            raw[oj.pnt_off..oj.cells_off],
            raw[oj.cells_off..oj.pal_off],
            raw[oj.pal_off..][0..512],
            oj.tw,
            oj.th,
            false,
        );
        defer allocator.free(screen.pixels);
        const png = try rgba_png.encode(allocator, screen.width, screen.height, screen.pixels);
        defer allocator.free(png);
        try out_dir.writeFile(io, .{ .sub_path = oj.out_name, .data = png });
        results[jobs.len + k] = .{
            .id = oj.id,
            .source_file = oj.source_file,
            .palette_source = oj.palette_source,
            .width = screen.width,
            .height = screen.height,
            .file = oj.out_name,
            .png_sha256 = catalog.sha256Hex(png),
        };
    }

    const bath_ids = [_][]const u8{ "bath_bg_0", "bath_bg_1", "bath_bg_2", "bath_bg_3" };
    const bath_srcs = [_][]const u8{ "BATH_BG.BIN[0]", "BATH_BG.BIN[1]", "BATH_BG.BIN[2]", "BATH_BG.BIN[3]" };
    const bath_files = [_][]const u8{ "bath_bg_0.png", "bath_bg_1.png", "bath_bg_2.png", "bath_bg_3.png" };
    for (0..4) |bi| {
        const comp = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, bath_vfs[bi]);
        defer allocator.free(comp);
        const dec = try lzss.decodeContainer(allocator, comp, 0);
        defer allocator.free(dec.output);
        const screen = try decodePnt16BitRaw(allocator, bath_ovl[0x06EB8..][0..600], dec.output, bath_pal, 20, 15, false);
        defer allocator.free(screen.pixels);
        const png = try rgba_png.encode(allocator, screen.width, screen.height, screen.pixels);
        defer allocator.free(png);
        try out_dir.writeFile(io, .{ .sub_path = bath_files[bi], .data = png });
        results[jobs.len + overlay_jobs.len + bi] = .{
            .id = bath_ids[bi],
            .source_file = bath_srcs[bi],
            .palette_source = "BATH_BG.BIN[4]",
            .width = screen.width,
            .height = screen.height,
            .file = bath_files[bi],
            .png_sha256 = catalog.sha256Hex(png),
        };
    }

    // Ancient stone wall puzzle background (`WALL.BIN` 20x16 PNT + LZSS @0x1418 + `KABE.BIN+0x008` pal).
    {
        const dec_wall = try lzss.decodeContainer(allocator, wall_bin, 0x1418);
        defer allocator.free(dec_wall.output);
        const screen = try decodePnt16BitRaw(allocator, wall_bin[4..644], dec_wall.output, kabe_ovl[0x008..][0..512], 20, 16, false);
        defer allocator.free(screen.pixels);
        const png = try rgba_png.encode(allocator, screen.width, screen.height, screen.pixels);
        defer allocator.free(png);
        try out_dir.writeFile(io, .{ .sub_path = "wall_bg.png", .data = png });
        results[jobs.len + overlay_jobs.len + 4] = .{
            .id = "wall_bg",
            .source_file = "WALL.BIN",
            .palette_source = "KABE.BIN+0x008",
            .width = screen.width,
            .height = screen.height,
            .file = "wall_bg.png",
            .png_sha256 = catalog.sha256Hex(png),
        };
    }

    const ManifestEntry = struct {
        id: []const u8,
        source_file: []const u8,
        palette_source: []const u8,
        width: u32,
        height: u32,
        file: []const u8,
        png_sha256: []const u8,
    };
    const Manifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        stills: []const ManifestEntry,
    };
    const items = try allocator.alloc(ManifestEntry, results.len);
    defer allocator.free(items);
    for (results, items) |*r, *m| {
        m.* = .{
            .id = r.id,
            .source_file = r.source_file,
            .palette_source = r.palette_source,
            .width = r.width,
            .height = r.height,
            .file = r.file,
            .png_sha256 = &r.png_sha256,
        };
    }
    const manifest_bytes = try zon.stringifyAlloc(allocator, Manifest{
        .schema = "suikoden-saturn-stills/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .stills = items,
    });
    defer allocator.free(manifest_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "stills.zon", .data = manifest_bytes });

    return results;
}

test "decodePnt16x16 places four 8x8 sub-tiles in VDP2 2x2 order" {
    // Build a 1x1-tile (16x16) screen with PNT entry 0 and an uncompressed
    // LZSS container (literal runs) of 256 bytes: TL=1, TR=2, BL=3, BR=4.
    var payload: std.ArrayList(u8) = .empty;
    defer payload.deinit(std.testing.allocator);
    // Header: w=1, h=1, PNT[0]=0
    try payload.appendSlice(std.testing.allocator, &.{ 0x00, 0x01, 0x00, 0x01, 0x00, 0x00 });
    // LZSS container: 4 literal runs of 64 bytes each: control byte 0xC0 + (64-8) = 0xF8
    // Flag byte 0x0F (4 control tokens) -> 1 + 4*(1 + 64) = 261 bytes
    const comp_len: u32 = 261;
    var len_buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &len_buf, comp_len, .little);
    try payload.appendSlice(std.testing.allocator, &len_buf);
    try payload.append(std.testing.allocator, 0x0F);
    for ([_]u8{ 1, 2, 3, 4 }) |val| {
        try payload.append(std.testing.allocator, 0xF8);
        try payload.appendNTimes(std.testing.allocator, val, 64);
    }

    var pal: [10]u8 = @splat(0);
    std.mem.writeInt(u16, pal[2..4], 0x001F, .big); // 1 = red
    std.mem.writeInt(u16, pal[4..6], 0x03E0, .big); // 2 = green
    std.mem.writeInt(u16, pal[6..8], 0x7C00, .big); // 3 = blue
    std.mem.writeInt(u16, pal[8..10], 0x7FFF, .big); // 4 = white

    const screen = try decodePnt16x16(std.testing.allocator, payload.items, &pal, false);
    defer std.testing.allocator.free(screen.pixels);
    try std.testing.expectEqual(@as(u32, 16), screen.width);
    try std.testing.expectEqual(@as(u32, 16), screen.height);
    try std.testing.expectEqual(rgba_png.Pixel{ 255, 0, 0, 255 }, screen.pixels[0]); // TL (0,0)
    try std.testing.expectEqual(rgba_png.Pixel{ 0, 255, 0, 255 }, screen.pixels[8]); // TR (8,0)
    try std.testing.expectEqual(rgba_png.Pixel{ 0, 0, 255, 255 }, screen.pixels[8 * 16]); // BL (0,8)
    try std.testing.expectEqual(rgba_png.Pixel{ 255, 255, 255, 255 }, screen.pixels[8 * 16 + 8]); // BR (8,8)
}
