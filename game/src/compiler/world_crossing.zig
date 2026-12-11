//! Canonical Lake Toran terrain and normal-boat atlas contribution.
//! No preview/review artifacts and no package mutation.
const std = @import("std");
const maps = @import("world_maps.zig");
const art = @import("world_terrain_art.zig");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const lzss = @import("lzss.zig");
const png = @import("rgba_png.zig");
const ps1_reader = @import("ps1_reader.zig");
const zon_fmt = @import("zon_fmt.zig");
const ps1 = @import("ps1_release.zig");
const main_base = catalog.main_base;

pub const atlas_path = "travel/crossing.png";
/// Canonical ZON doc emitted by the room-art composer.
pub const zon_path = "travel/crossing.zon";
const base = 0x80080000;
const width = 256;
const height = 352;
const tile_count = 5 * maps.tiles_per_page;
const pose_count = 12;
const clip_count = 4;
const boat_slot = 2;
const tile_height = 320;

const Point = struct { x: u16, y: u16 };
const Rect = struct { x: u16, y: u16, w: u16, h: u16 };
const Frame = struct { pose: u8, ticks: u16 };
const Pose = struct {
    width: u8,
    height: u8,
    anchor: Point,
    texel_x: u8,
    texel_y: u8,
    flip_x: bool,
    flip_y: bool,
};

const Boat = struct {
    texels: []const u8,
    palette: [32]u16,
    poses: [pose_count]Pose,
    clips: [clip_count][4]Frame,
    proof: BoatProof,
};

const BoatProof = struct {
    resource: u8 = boat_slot,
    section: usize,
    palette: usize,
    poses: [pose_count]usize,
    animations: [clip_count]usize,
    compressed: usize,
    compressed_bytes: usize,
    decoded_bytes: usize,
    decoded_sha256: []const u8,
};

pub const Proof = struct {
    schema: []const u8 = "suikoden-crossing-art-native-proof/1",
    decoder: []const u8 = "world_crossing/1 + " ++ maps.decoder,
    source: maps.Source,
    main: maps.Source,
    boat: BoatProof,
    terrain: struct {
        pages: [5]usize,
        palettes: []const usize,
        tilemap: usize,
    },
    source_words: []const Anchor,
    atlas_sha256: []const u8,
    scope: []const u8 = "Normal boat and Region J terrain only; prior-region water-phase carry and media acceptance are not qualified.",
};

pub const Packet = struct {
    // Required document identity: no defaults, or compact ZON would drop them.
    schema: []const u8,
    region: []const u8,
    atlas: []const u8,
    atlas_width: u16,
    atlas_height: u16,
    cells: []const u16,
    tiles: [tile_count]Rect,
    poses: [pose_count]Rect,
    anchors: [pose_count]Point,
    clips: [clip_count][4]Frame,
    direction_clips: [clip_count]u16,
    initial_clip: u8,
    initial_water_tile: u16,
    hero_x: u16,
    hero_y: u16,
    atlas_sha256: []const u8,
};

pub const Contribution = struct {
    packet: Packet,
    png_bytes: []const u8,
    rgba: []const png.Pixel,
    proof: Proof,

    /// Canonical ZON emission for `travel/crossing.zon`.
    pub fn zon(self: Contribution, arena: std.mem.Allocator) ![]u8 {
        return zon_fmt.stringifyCompactAlloc(arena, self.packet);
    }
};

const Anchor = struct { address: u32, word: u32 };
const main_anchors = [_]Anchor{
    .{ .address = 0x80126800, .word = 0x90a20277 },
    .{ .address = 0x80126808, .word = 0x30420020 },
    .{ .address = 0x8012680c, .word = 0x1040000a },
    .{ .address = 0x80127ea4, .word = 0x0c0499fd },
    .{ .address = 0x80127eac, .word = 0x14400005 },
    .{ .address = 0x80127eb0, .word = 0x34100004 },
    .{ .address = 0x80127ec0, .word = 0x24500001 },
    .{ .address = 0x80127ec4, .word = 0x8e22000c },
    .{ .address = 0x80127ec8, .word = 0x00108080 },
    .{ .address = 0x80127ecc, .word = 0x02021021 },
    .{ .address = 0x80128118, .word = 0x0c049d94 },
    .{ .address = 0x80128128, .word = 0x0c049de1 },
    .{ .address = 0x80128130, .word = 0x0c049cc7 },
    .{ .address = 0x80128138, .word = 0x0c049af3 },
    .{ .address = 0x80127460, .word = 0x0c031091 },
    .{ .address = 0x8012776c, .word = 0x0c031091 },
    .{ .address = 0x80127564, .word = 0x0c030f6b },
    .{ .address = 0x800c4268, .word = 0x2442ffff },
    .{ .address = 0x8016f33c, .word = 1 },
    .{ .address = 0x8016f340, .word = 3 },
    .{ .address = 0x8016f344, .word = 0 },
    .{ .address = 0x8016f348, .word = 2 },
};

fn ptr(raw: []const u8, offset: usize) !usize {
    return ps1_reader.pointer(raw, offset, base);
}

fn decodePose(raw: []const u8, offset: usize) !Pose {
    if (offset > raw.len or raw.len - offset < 16) return error.TruncatedBoatPose;
    const e = raw[offset..][0..16];
    if (e[0] != 1 or (e[2] != 16 and e[2] != 24) or e[3] != 16 or
        e[8] != 0 or e[9] != 0 or e[10] != 0 or e[12] != e[2] or e[13] != e[3] or
        e[14] != 0 or e[15] & ~@as(u8, 3) != 0)
        return error.UnsupportedBoatPose;
    const x = (e[11] & 15) * 8;
    const y = (e[11] >> 4) * 8;
    if (@as(usize, x) + e[2] > maps.page_pixels or @as(usize, y) + e[3] > maps.page_pixels)
        return error.BoatPoseOutsidePage;
    return .{
        .width = e[2],
        .height = e[3],
        .anchor = .{ .x = e[4], .y = e[5] },
        .texel_x = x,
        .texel_y = y,
        .flip_x = e[15] & 2 != 0,
        .flip_y = e[15] & 1 != 0,
    };
}

fn decodeBoat(arena: std.mem.Allocator, raw: []const u8, descriptor: usize) !Boat {
    const resources = try ptr(raw, descriptor + 12);
    const section = try ptr(raw, resources + boat_slot * 4);
    if (raw.len - section < 24 or !std.mem.eql(u8, raw[section..][0..6], &.{ 12, 0, 4, 0, 1, 0x81 }))
        return error.UnsupportedBoatSection;
    const page = try ptr(raw, try ptr(raw, section + 8));
    const clut = try ptr(raw, try ptr(raw, section + 12));
    const pose_table = try ptr(raw, section + 16);
    const clip_table = try ptr(raw, section + 20);
    const decoded = try lzss.decodeContainer(arena, raw, page);
    if (decoded.output.len != maps.page_pixels * maps.page_pixels) return error.InvalidBoatPageSize;
    var boat: Boat = undefined;
    boat.texels = decoded.output;
    boat.proof = .{
        .section = section,
        .palette = clut,
        .poses = undefined,
        .animations = undefined,
        .compressed = page,
        .compressed_bytes = decoded.used - 4,
        .decoded_bytes = boat.texels.len,
        .decoded_sha256 = try arena.dupe(u8, &catalog.sha256Hex(boat.texels)),
    };
    for (&boat.palette, 0..) |*word, i| word.* = try catalog.readU16(raw, clut + 2 * i);
    for (&boat.poses, &boat.proof.poses, 0..) |*pose, *addr, i| {
        addr.* = try ptr(raw, pose_table + 4 * i);
        pose.* = try decodePose(raw, addr.*);
    }
    for (&boat.clips, &boat.proof.animations, 0..) |*clip, *addr, i| {
        addr.* = try ptr(raw, clip_table + 4 * i);
        if (raw.len - addr.* < 12) return error.TruncatedBoatClip;
        const f = raw[addr.*..][0..12];
        if (f[0] != clip.len or f[1] != 3) return error.UnsupportedBoatClip;
        for (clip, [_]u8{ 0, 1, 2, 1 }, 0..) |*frame, local, j| {
            const pose = f[4 + j * 2];
            const ticks = f[5 + j * 2];
            if (pose != i * 3 + local or ticks != 9) return error.UnsupportedBoatClip;
            frame.* = .{ .pose = pose, .ticks = ticks };
        }
    }
    return boat;
}

fn source(entry: catalog.CatalogEntry, bytes: []const u8) maps.Source {
    return .{ .path = entry.path, .lba = entry.lba, .size = entry.size, .sha256 = catalog.sha256Hex(bytes) };
}

pub fn compile(io: std.Io, arena: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !Contribution {
    const exe = try ps1.executables(io, arena, image, entries);
    defer exe.deinit(arena);
    return compileForLayout(io, arena, image, entries, exe.main, try ps1.RoomLayout.forRelease(exe.profile.id));
}

// Only the checked lake instructions, their callees, and the four direction
// entries use these link groups. Pointers inside the lake itself are unchanged.
fn lakeAddress(layout: ps1.RoomLayout, comptime address: u32) u32 {
    if (layout.id == .japan_original) {
        return switch (address) {
            0x800c3dac => 0x800c3eb8,
            0x800c4244, 0x800c4268 => address + layout.graphics_code_shift,
            0x801267f4...0x80126b00 => address + layout.lake_early_code_shift,
            0x80126bcc => 0x8012c254,
            0x8012731c => 0x8012c95c,
            0x80127460, 0x80127564 => address + 0x5620,
            0x80127650 => 0x8012cc74,
            0x8012776c, 0x80127784 => address + 0x560c,
            0x80127ea4...0x80127ecc => address + layout.river_code_shift,
            0x80128118...0x80128138 => address + 0x55fc,
            0x8016f33c...0x8016f348 => layout.mode1_table - (0x8016f3b4 - address),
            else => @compileError("unmapped lake source address"),
        };
    }
    return switch (address) {
        0x800c3dac, 0x800c4244, 0x800c4268 => address + layout.graphics_code_shift,
        0x801267f4...0x80126c00 => address + layout.lake_early_code_shift,
        0x80126c01...0x80128138 => address + layout.river_code_shift,
        0x8016f33c...0x8016f348 => layout.mode1_table - (0x8016f3b4 - address),
        else => @compileError("unmapped lake source address"),
    };
}

pub fn compileForLayout(io: std.Io, arena: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, main: catalog.ExeImage, layout: ps1.RoomLayout) !Contribution {
    const lake = try catalog.findEntry(entries, maps.Region.j.sourcePath());
    const raw = try image.extract(io, arena, lake.lba, lake.size);
    const lake_source = source(lake, raw);
    const main_source: maps.Source = .{ .path = "MAIN.EXE", .lba = main.lba, .size = main.size, .sha256 = main.file_sha256 };
    const anchors = try arena.alloc(Anchor, main_anchors.len);
    inline for (main_anchors, 0..) |pin, i| {
        const address = lakeAddress(layout, pin.address);
        const word = if (comptime pin.word >> 26 == 3) blk: {
            const target = comptime ((pin.address + 4) & 0xF0000000) | ((pin.word & 0x03FFFFFF) << 2);
            break :blk (pin.word & 0xFC000000) | ((lakeAddress(layout, target) >> 2) & 0x03FFFFFF);
        } else pin.word;
        if (try catalog.vword(main.body, main_base, address) != word) return error.UnsupportedCrossingSource;
        anchors[i] = .{ .address = address, .word = word };
    }
    var direction_clips: [clip_count]u16 = undefined;
    for (&direction_clips, 0..) |*clip, i| {
        clip.* = @intCast(try catalog.vword(main.body, main_base, lakeAddress(layout, 0x8016f33c) + 4 * @as(u32, @intCast(i))));
    }

    const map = try maps.decode(arena, raw);
    const boat = try decodeBoat(arena, raw, map.header.descriptor_offset);
    const pixels = try arena.alloc(png.Pixel, width * height);
    @memset(pixels, .{ 0, 0, 0, 0 });
    const cells = try arena.alloc(u16, map.cells.len);
    for (cells, map.cells) |*code, tile| code.* = @backingInt(tile);
    var packet: Packet = .{
        .schema = "suikoden-crossing-art/1",
        .region = "region_j",
        .atlas = atlas_path,
        .atlas_width = width,
        .atlas_height = height,
        .cells = cells,
        .tiles = undefined,
        .poses = undefined,
        .anchors = undefined,
        .clips = boat.clips,
        .direction_clips = direction_clips,
        .initial_clip = 0,
        .initial_water_tile = 10,
        .hero_x = 160,
        .hero_y = 128,
        .atlas_sha256 = undefined,
    };
    for (&packet.tiles, 0..) |*rect, i| {
        const tile = art.terrainTile(map, @fromBackingInt(@intCast(i)), .skip_zero);
        rect.* = .{ .x = @intCast(i % 16 * 16), .y = @intCast(i / 16 * 16), .w = 16, .h = 16 };
        for (tile, 0..) |row, y| @memcpy(pixels[(@as(usize, rect.y) + y) * width + rect.x ..][0..16], &row);
    }
    for (boat.poses, &packet.poses, &packet.anchors, 0..) |pose, *rect, *anchor, i| {
        rect.* = .{ .x = @intCast(i % 10 * 24), .y = @intCast(tile_height + i / 10 * 16), .w = pose.width, .h = pose.height };
        anchor.* = pose.anchor;
        for (0..pose.height) |y| {
            const v = pose.texel_y + if (pose.flip_y) pose.height - 1 - y else y;
            for (0..pose.width) |x| {
                const u = pose.texel_x + if (pose.flip_x) pose.width - 1 - x else x;
                const texel = boat.texels[v * maps.page_pixels + u];
                if (texel >= boat.palette.len) return error.InvalidBoatPaletteIndex;
                pixels[(@as(usize, rect.y) + y) * width + rect.x + x] = art.pixel555(boat.palette[texel], .skip_zero);
            }
        }
    }
    const atlas = try png.encode(arena, width, height, pixels);
    packet.atlas_sha256 = try arena.dupe(u8, &catalog.sha256Hex(atlas));
    const palettes = try arena.alloc(usize, map.palettes.len);
    for (palettes, map.palettes) |*at, palette| at.* = palette.span.offset;
    var pages: [5]usize = undefined;
    for (&pages, map.pages) |*at, page| at.* = page.container.offset;
    return .{
        .packet = packet,
        .png_bytes = atlas,
        .rgba = pixels,
        .proof = .{
            .source = lake_source,
            .main = main_source,
            .boat = boat.proof,
            .terrain = .{ .pages = pages, .palettes = palettes, .tilemap = map.header.cells_container.offset },
            .source_words = anchors,
            .atlas_sha256 = packet.atlas_sha256,
        },
    };
}

test "boat pose rejects flipped crops outside its indexed page" {
    const malformed = [_]u8{ 1, 0, 24, 16, 4, 0, 0, 0, 0, 0, 0, 15, 24, 16, 0, 2 };
    try std.testing.expectError(error.BoatPoseOutsidePage, decodePose(&malformed, 0));
}
