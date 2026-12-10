//! Suikoden II (`CDROM/*_AR*/W*.BIN`) world-map tilemap & renderer.
//!
//! Verified on `WA.BIN`, `WB.BIN`, `WC.BIN`, `WD.BIN`, `WE.BIN`, `WG.BIN`,
//! `WH.BIN`, `WI.BIN`, `WJ.BIN`, `WK.BIN` (all load at Buffer 2 `0x8015DC50`):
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
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const rgba_png = @import("rgba_png.zig");
const s2_area = @import("s2_area.zig");
const s2_lzss = @import("s2_lzss.zig");
const zon_fmt = @import("zon_fmt.zig");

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

pub fn renderWorldFromBytes(
    allocator: std.mem.Allocator,
    data: []const u8,
) !struct {
    width: u16,
    height: u16,
    pages: u32,
    cluts: u32,
    pixels: []Pixel,
} {
    if (data.len < 64) return error.InvalidWorldHeader;
    const entry = std.mem.readInt(u32, data[0..4], .little);
    if (entry < world_base or entry - world_base + 36 > data.len) return error.InvalidWorldHeader;

    const rtbl = try readU32(data, world_base, entry + 8);
    const room_ram = try readU32(data, world_base, rtbl);
    const width = try readU16(data, world_base, room_ram + 0);
    const height = try readU16(data, world_base, room_ram + 2);
    if (width == 0 or height == 0 or (width % 8) != 0 or (height % 8) != 0) return error.InvalidWorldHeader;
    const tw: usize = width / 8;
    const th: usize = height / 8;

    const npages: usize = try readU32(data, world_base, room_ram + 12);
    const abr_ram = try readU32(data, world_base, room_ram + 16);
    const pages_ram = try readU32(data, world_base, room_ram + 20);
    const layer_data_ram = try readU32(data, world_base, room_ram + 24);
    const ncluts: usize = try readU32(data, world_base, room_ram + 28);
    const cluts_ram = try readU32(data, world_base, room_ram + 32);
    const clut_sel_ram = try readU32(data, world_base, room_ram + 36);

    const abr_off = try ramOff(data, world_base, abr_ram);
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
        const p_ram = try readU32(data, world_base, pages_ram + @as(u32, @intCast(pi * 4)));
        const dec = try s2_lzss.decodeContainer(allocator, data, try ramOff(data, world_base, p_ram));
        if (dec.output.len != page_4bpp_bytes) {
            allocator.free(dec.output);
            return error.UnexpectedWorldPageSize;
        }
        pages[pi] = dec.output;
        pages_init += 1;

        const cs_ram = try readU32(data, world_base, clut_sel_ram + @as(u32, @intCast(pi * 4)));
        const cs_off = try ramOff(data, world_base, cs_ram);
        if (cs_off + 256 > data.len) return error.InvalidWorldHeader;
        clut_sels[pi] = data[cs_off .. cs_off + 256];
    }

    const cluts = try allocator.alloc([16]u16, ncluts);
    defer allocator.free(cluts);
    for (0..ncluts) |ci| {
        const c_ram = try readU32(data, world_base, cluts_ram + @as(u32, @intCast(ci * 4)));
        const c_off = try ramOff(data, world_base, c_ram);
        if (c_off + 32 > data.len) return error.InvalidWorldHeader;
        for (0..16) |k| cluts[ci][k] = std.mem.readInt(u16, data[c_off + k * 2 ..][0..2], .little);
    }

    const ld0_ram = try readU32(data, world_base, layer_data_ram);
    const ldec = try s2_lzss.decodeContainer(allocator, data, try ramOff(data, world_base, ld0_ram));
    defer allocator.free(ldec.output);
    if (ldec.output.len != tw * th * 2) return error.UnexpectedWorldMapSize;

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
            // WF.BIN (103 KB) is a non-standard sub-overlay linked at 0x80179800.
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
