//! Suikoden II (`CDROM/*_AR*/W*.BIN`) world-map tilemap & renderer.
//!
//! Verified on `WA.BIN`, `WB.BIN`, `WC.BIN`, `WD.BIN`, `WE.BIN`, `WG.BIN`,
//! `WH.BIN`, `WI.BIN`, `WJ.BIN`, `WK.BIN` (all load at Buffer 2 `0x8015DC50`):
//! WF uses the same graphics layout, linked at 0x80179800.
//! - Uses the same area header layout as `V*.BIN` (`hdr[1] == 1`, `hdr[2]` ->
//!   1 world-map room struct at `room_ram`).
//! - World tiles are **8x8 4bpp** (256 tiles per 128x128 4bpp page = 8,192 B):
//!     * `page_idx = tid >> 8` (`0 .. npages - 1`)
//!     * `tile_in_page = tid & 0xFF` (`u = (idx & 15) * 8`, `v = (idx >> 4) * 8`)
//!     * `clut_sel[page_idx]` is 256 bytes (1 CLUT index per 8x8 tile)
//!     * `cluts[clut_idx]` is 16 x u16 LE RGB555 (32 B each; 38..60 CLUTs/region)
//!     * `layer[0]` decompresses to `(width / 8) * (height / 8) * 2` bytes (`u16` tiles)
//!     * `page_abr[page_idx]` selects PS1 GPU ABR semi-transparency (`4` opaque, `2` B-F).

const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const rgba_png = @import("compiler_shared").rgba_png;
const s2_area = @import("s2_area.zig");
const s2_lzss = @import("compiler_shared").s2_lzss;
const zon_fmt = @import("compiler_shared").zon_fmt;

pub const Pixel = rgba_png.Pixel;
pub const world_base: u32 = s2_area.buffer2_base;
pub const page_4bpp_bytes: usize = 8192;

pub const Error = error{
    InvalidWorldHeader,
    InvalidWorldPointer,
    UnexpectedWorldPageSize,
    UnexpectedWorldMapSize,
};

pub const WorldMapRecord = struct {
    path: []const u8,
    png_file: []const u8,
    width: u16,
    height: u16,
    pages: u32,
    cluts: u32,
    rgba_sha256: []const u8,
};

pub const WorldManifest = struct {
    schema: []const u8 = "suikoden2-world/1",
    origin: []const u8 = "s2-extracted-world-art/1",
    maps_decoded: usize,
    maps_skipped: usize,
    combined_rgba_sha256: []const u8,
    records: []const WorldMapRecord,
};

fn ramOff(data: []const u8, base: u32, ram: u32) Error!usize {
    if (ram < base) return error.InvalidWorldPointer;
    const off: usize = ram - base;
    if (off >= data.len) return error.InvalidWorldPointer;
    return off;
}

fn readU32(data: []const u8, base: u32, ram: u32) Error!u32 {
    const off = try ramOff(data, base, ram);
    if (off + 4 > data.len) return error.InvalidWorldPointer;
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

fn readU16(data: []const u8, base: u32, ram: u32) Error!u16 {
    const off = try ramOff(data, base, ram);
    if (off + 2 > data.len) return error.InvalidWorldPointer;
    return std.mem.readInt(u16, data[off..][0..2], .little);
}

const compact_base: u32 = 0x80179800;

fn roomAt(data: []const u8, base: u32) Error!u32 {
    if (data.len < 64) return error.InvalidWorldHeader;
    const header = std.mem.readInt(u32, data[0..4], .little);
    const offset = try ramOff(data, base, header);
    if (header & 3 != 0 or data.len - offset < 36 or try readU32(data, base, header + 4) != 1)
        return error.InvalidWorldHeader;
    const table = try readU32(data, base, header + 8);
    const room = try readU32(data, base, table);
    if ((table | room) & 3 != 0 or data.len - try ramOff(data, base, room) < 64)
        return error.InvalidWorldHeader;
    return room;
}

pub fn worldLoadBase(data: []const u8) Error!u32 {
    const normal = if (roomAt(data, world_base)) |_| true else |_| false;
    const compact = if (roomAt(data, compact_base)) |_| true else |_| false;
    if (normal == compact) return error.InvalidWorldHeader;
    return if (normal) world_base else compact_base;
}

/// SLUS 80099858, 800998CC/99984, 80099ABC..99B44. One 8-pixel
/// layer, one low blocking bit per 2-bit tile entry. Palette and color
/// do not determine collision. Bit-12+ map entries use the extra
/// collision-only page, not a graphics page.
fn rawGround(a: std.mem.Allocator, data: []const u8, base: u32, room: u32, page_count: usize, tiles: []const u8) !?[]u8 {
    const ro = try ramOff(data, base, room);
    if (data[ro + 4] != 1 or data[ro + 5] != 1) return null;
    const headers = try readU32(data, base, room + 8);
    const layer = try ramOff(data, base, try readU32(data, base, headers));
    if (data.len - layer < 10) return error.InvalidWorldHeader;
    if (data[layer + 8] != 1 or data[layer + 9] != 0) return null;
    const table = try readU32(data, base, room + 40);
    // No original WA..WK has a null table. The retail routine takes a
    // different early-return path there; do not turn its preview into terrain.
    if (table == 0) return null;
    const table_offset = try ramOff(data, base, table);
    const out = try a.alloc(u8, tiles.len / 2);
    errdefer a.free(out);
    for (out, 0..) |*cell, i| {
        const tile = std.mem.readInt(u16, tiles[i * 2 ..][0..2], .little);
        const page = if (tile & 0xf000 != 0) page_count else @as(usize, tile >> 8);
        if (tile & 0xf000 == 0 and page >= page_count) return error.InvalidWorldHeader;
        if (table_offset + (page + 1) * 4 > data.len) return error.InvalidWorldPointer;
        const at = table_offset + page * 4;
        const ptr = std.mem.readInt(u32, data[at..][0..4], .little);
        const block = try ramOff(data, base, ptr);
        if (data.len - block < 64) return error.InvalidWorldPointer;
        const index: usize = tile & 255;
        const shift: u3 = @intCast(6 - (index % 4) * 2);
        cell.* = if (data[block + index / 4] >> shift & 1 == 0) '1' else '0';
    }
    return out;
}

pub const HeroNavigation = struct { anchors: []u8, unresolved_west_rows: u8 };

/// SLUS 8009A2BC..8009A3B4 default type-1 hero ground query at
/// (x,y-8) and (x-8,y-8). At x=0 the second probe addresses the last
/// tile of the preceding row in this 8-pixel format. Never read outside
/// the original tile buffer for the first source row's west probe.
pub fn heroNavigation(a: std.mem.Allocator, terrain: []const u8, columns: usize) !HeroNavigation {
    if (columns == 0 or terrain.len == 0 or terrain.len % columns != 0)
        return error.InvalidWorldHeader;
    for (terrain) |cell| if (cell != '0' and cell != '1') return error.InvalidWorldHeader;
    const rows = terrain.len / columns;
    const anchors = try a.alloc(u8, terrain.len);
    for (0..rows) |y| {
        const r = (y -| 1) * columns;
        for (anchors[y * columns ..][0..columns], 0..) |*cell, x| {
            const west = if (r + x == 0) '0' else terrain[r + x - 1];
            cell.* = if (west == '1' and terrain[r + x] == '1') '1' else '0';
        }
    }
    return .{ .anchors = anchors, .unresolved_west_rows = if (terrain[0] == '1') @intCast(@min(rows, 2)) else 0 };
}

pub fn renderWorldFromBytes(
    allocator: std.mem.Allocator,
    data: []const u8,
) !struct {
    width: u16,
    height: u16,
    pages: u32,
    cluts: u32,
    pixels: []Pixel,
    walkable: ?[]u8, // null: no qualified native collision projection
} {
    const base = try worldLoadBase(data);
    const room_ram = try roomAt(data, base);
    const width = try readU16(data, base, room_ram + 0);
    const height = try readU16(data, base, room_ram + 2);
    if (width == 0 or height == 0 or (width % 8) != 0 or (height % 8) != 0) return error.InvalidWorldHeader;
    const tw: usize = width / 8;
    const th: usize = height / 8;

    const npages: usize = try readU32(data, base, room_ram + 12);
    const abr_ram = try readU32(data, base, room_ram + 16);
    const pages_ram = try readU32(data, base, room_ram + 20);
    const layer_data_ram = try readU32(data, base, room_ram + 24);
    const ncluts: usize = try readU32(data, base, room_ram + 28);
    const cluts_ram = try readU32(data, base, room_ram + 32);
    const clut_sel_ram = try readU32(data, base, room_ram + 36);

    const abr_off = try ramOff(data, base, abr_ram);
    if (abr_off + npages > data.len) return error.InvalidWorldHeader;
    const abrs = data[abr_off .. abr_off + npages];

    const pages = try allocator.alloc([]u8, npages);
    var pages_init: usize = 0;
    defer {
        for (pages[0..pages_init]) |p| allocator.free(p);
        allocator.free(pages);
    }
    const clut_sels = try allocator.alloc([]const u8, npages);
    defer allocator.free(clut_sels);

    for (0..npages) |pi| {
        const p_ram = try readU32(data, base, pages_ram + @as(u32, @intCast(pi * 4)));
        const dec = try s2_lzss.decodeContainer(allocator, data, try ramOff(data, base, p_ram));
        if (dec.output.len != page_4bpp_bytes) {
            allocator.free(dec.output);
            return error.UnexpectedWorldPageSize;
        }
        pages[pi] = dec.output;
        pages_init += 1;

        const cs_ram = try readU32(data, base, clut_sel_ram + @as(u32, @intCast(pi * 4)));
        const cs_off = try ramOff(data, base, cs_ram);
        if (cs_off + 256 > data.len) return error.InvalidWorldHeader;
        clut_sels[pi] = data[cs_off .. cs_off + 256];
    }

    const cluts = try allocator.alloc([16]u16, ncluts);
    defer allocator.free(cluts);
    for (0..ncluts) |ci| {
        const c_ram = try readU32(data, base, cluts_ram + @as(u32, @intCast(ci * 4)));
        const c_off = try ramOff(data, base, c_ram);
        if (c_off + 32 > data.len) return error.InvalidWorldHeader;
        for (0..16) |k| cluts[ci][k] = std.mem.readInt(u16, data[c_off + k * 2 ..][0..2], .little);
    }

    const ld0_ram = try readU32(data, base, layer_data_ram);
    const ldec = try s2_lzss.decodeContainer(allocator, data, try ramOff(data, base, ld0_ram));
    defer allocator.free(ldec.output);
    if (ldec.output.len != tw * th * 2) return error.UnexpectedWorldMapSize;

    const walkable = try rawGround(allocator, data, base, room_ram, npages, ldec.output);
    errdefer if (walkable) |grid| allocator.free(grid);
    const pixels = try allocator.alloc(Pixel, @as(usize, width) * height);
    @memset(pixels, .{ 0, 0, 0, 255 });

    for (0..th) |ty| {
        for (0..tw) |tx| {
            const tid = std.mem.readInt(u16, ldec.output[(ty * tw + tx) * 2 ..][0..2], .little);
            const page_idx: usize = tid >> 8;
            const tile_in_page: usize = tid & 0xFF;
            if (page_idx >= npages) continue;
            const page = pages[page_idx];
            const abr = abrs[page_idx];
            const clut_idx = clut_sels[page_idx][tile_in_page];
            if (clut_idx >= ncluts) continue;
            const clut = &cluts[clut_idx];
            const tex_u: usize = (tile_in_page & 15) * 8;
            const tex_v: usize = (tile_in_page >> 4) * 8;
            for (0..8) |py| {
                const src_row = (tex_v + py) * 64;
                const dst_row = (ty * 8 + py) * width + tx * 8;
                for (0..8) |px| {
                    const sx = tex_u + px;
                    const byte = page[src_row + (sx >> 1)];
                    const idx: usize = if ((sx & 1) == 0) (byte & 0x0F) else (byte >> 4);
                    if (idx == 0) continue;
                    const word = clut[idx];
                    if (word == 0) continue;
                    const sr: u8 = @intCast((word & 31) * 255 / 31);
                    const sg: u8 = @intCast(((word >> 5) & 31) * 255 / 31);
                    const sb: u8 = @intCast(((word >> 10) & 31) * 255 / 31);
                    const dst = &pixels[dst_row + px];
                    if (abr < 4 and (word & 0x8000) != 0) {
                        const b = s2_area.blendPsxAbr(.{ dst[0], dst[1], dst[2] }, .{ sr, sg, sb }, abr);
                        dst.* = .{ b[0], b[1], b[2], 255 };
                    } else {
                        dst.* = .{ sr, sg, sb, 255 };
                    }
                }
            }
        }
    }

    return .{
        .width = width,
        .height = height,
        .pages = @intCast(npages),
        .cluts = @intCast(ncluts),
        .pixels = pixels,
        .walkable = walkable,
    };
}

fn entryPathLessThan(_: void, a: catalog.CatalogEntry, b: catalog.CatalogEntry) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

fn isRegionWorldPath(path: []const u8) bool {
    if (!std.mem.startsWith(u8, path, "CDROM/") or !std.mem.endsWith(u8, path, ".BIN")) return false;
    const slash = std.mem.lastIndexOfScalar(u8, path, '/') orelse return false;
    const dir_part = path[6..slash];
    if (std.mem.indexOf(u8, dir_part, "_AR") == null) return false;
    const file_part = path[slash + 1 ..];
    return file_part.len == 6 and file_part[0] == 'W';
}

pub fn extractToDir(
    io: std.Io,
    gpa: std.mem.Allocator,
    out_arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir: std.Io.Dir,
) !WorldManifest {
    var w_entries: std.ArrayList(catalog.CatalogEntry) = .empty;
    defer w_entries.deinit(gpa);
    for (entries) |entry| {
        if (!entry.dir and isRegionWorldPath(entry.path)) {
            try w_entries.append(gpa, entry);
        }
    }
    std.mem.sort(catalog.CatalogEntry, w_entries.items, {}, entryPathLessThan);

    var records: std.ArrayList(WorldMapRecord) = .empty;
    var skipped: usize = 0;
    var combined = std.crypto.hash.sha2.Sha256.init(.{});

    for (w_entries.items) |entry| {
        var map_arena = std.heap.ArenaAllocator.init(gpa);
        defer map_arena.deinit();
        const a = map_arena.allocator();
        const data = try image.extract(io, a, entry.lba, entry.size);
        const rendered = renderWorldFromBytes(a, data) catch |err| switch (err) {
            // An unknown graphics layout is not a guessed map.
            error.InvalidWorldHeader => {
                skipped += 1;
                continue;
            },
            else => return err,
        };

        const slash = std.mem.lastIndexOfScalar(u8, entry.path, '/').?;
        const stem = entry.path[slash + 1 .. entry.path.len - 4];
        var lower_stem: [8]u8 = undefined;
        for (stem, 0..) |ch, i| lower_stem[i] = std.ascii.toLower(ch);
        const png_name = try std.fmt.allocPrint(out_arena, "world_{s}.png", .{lower_stem[0..stem.len]});
        const png_bytes = try rgba_png.encode(a, rendered.width, rendered.height, rendered.pixels);
        try out_dir.writeFile(io, .{ .sub_path = png_name, .data = png_bytes });

        const rgba_bytes = std.mem.sliceAsBytes(rendered.pixels);
        const map_sha = try out_arena.dupe(u8, &catalog.sha256Hex(rgba_bytes));
        combined.update(entry.path);
        combined.update(rgba_bytes);

        try records.append(out_arena, .{
            .path = try out_arena.dupe(u8, entry.path),
            .png_file = png_name,
            .width = rendered.width,
            .height = rendered.height,
            .pages = rendered.pages,
            .cluts = rendered.cluts,
            .rgba_sha256 = map_sha,
        });
    }

    const manifest = WorldManifest{
        .maps_decoded = records.items.len,
        .maps_skipped = skipped,
        .combined_rgba_sha256 = try out_arena.dupe(u8, &std.fmt.bytesToHex(combined.finalResult(), .lower)),
        .records = try records.toOwnedSlice(out_arena),
    };
    const zon_bytes = try zon_fmt.stringifyAlloc(out_arena, manifest);
    try out_dir.writeFile(io, .{ .sub_path = "world.zon", .data = zon_bytes });
    return manifest;
}

test "isRegionWorldPath matches WA..WK only" {
    try std.testing.expect(isRegionWorldPath("CDROM/010_ARA/WA.BIN"));
    try std.testing.expect(isRegionWorldPath("CDROM/110_ARK/WK.BIN"));
    try std.testing.expect(!isRegionWorldPath("CDROM/010_ARA/VA01.BIN"));
    try std.testing.expect(!isRegionWorldPath("CDROM/290_WAR/WAR_01.BIN"));
}

test "world native collision selects packed low bits rather than palette or an open fallback" {
    const a = std.testing.allocator;
    var bytes: [248]u8 = @splat(0);
    bytes[4] = 1;
    bytes[5] = 1;
    bytes[76] = 1;
    for ([_][2]u32{ .{ 8, world_base + 64 }, .{ 64, world_base + 68 }, .{ 40, world_base + 80 }, .{ 80, world_base + 100 }, .{ 84, world_base + 180 } }) |p|
        std.mem.writeInt(u32, bytes[p[0]..][0..4], p[1], .little);
    bytes[100] = 0b00_01_10_11;
    bytes[243] = 0b00_00_00_01;
    const grid = (try rawGround(a, &bytes, world_base, world_base, 1, &.{ 0, 0, 1, 0, 2, 0, 3, 0, 255, 0xf0 })).?;
    defer a.free(grid);
    try std.testing.expectEqualStrings("10100", grid);
    try std.testing.expectError(error.InvalidWorldHeader, rawGround(a, &bytes, world_base, world_base, 1, &.{ 0, 1 }));
    bytes[76] = 0;
    try std.testing.expect((try rawGround(a, &bytes, world_base, world_base, 1, &.{})) == null);
}

test "hero anchor uses preceding source row at west and only holds unresolved first tile" {
    const a = std.testing.allocator;
    const nav = try heroNavigation(a, "101" ++ "110" ++ "111" ++ "111", 3);
    defer a.free(nav.anchors);
    try std.testing.expectEqualStrings("000" ++ "000" ++ "110" ++ "011", nav.anchors);
    try std.testing.expectEqual(@as(u8, 2), nav.unresolved_west_rows);
}
