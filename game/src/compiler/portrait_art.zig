//! Portrait pixels and source identities. Atlas placement is a room
//! compiler concern; a FACE ordinal is never a room image or gameplay ID.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const lzss = @import("lzss.zig");
const region = @import("region.zig");
const war = @import("war_visual.zig");
const rgba = @import("ui_pixels.zig").rgba;
const Pixel = @import("rgba_png.zig").Pixel;
const Allocator = std.mem.Allocator;

pub const side = 64;
const plane_size = side * side;
const overlay_base = 0x80010000;
const face_dir = "DATA/03_SHIRO/DATA/";
const war_path = "DATA/16_WAR/WAR_KUWA.BIN";
const vaa = "DATA/01_AREA.A/VAA.BIN";
const va1 = "DATA/01_AREA.A/VA1.BIN";
const va2 = "DATA/01_AREA.A/VA2.BIN";
const va4 = "DATA/01_AREA.A/VA4.BIN";
const va6 = "DATA/01_AREA.A/VA6.BIN";
const vb2 = "DATA/02_AREA.B/VB2.BIN";
const vb3 = "DATA/02_AREA.B/VB3.BIN";
const vb6 = "DATA/02_AREA.B/VB6.BIN";
const hq = "DATA/02_AREA.B/VB5A2.BIN";

pub const Payload = struct {
    indices: []const u8,
    palette_le: []const u8,
    image_offset: usize,
    palette_offset: usize,
    compressed_bytes: usize,

    pub fn pixels(self: Payload) [plane_size]Pixel {
        var result: [plane_size]Pixel = undefined;
        for (&result, self.indices) |*pixel, index| {
            const word = std.mem.readInt(u16, self.palette_le[@as(usize, index) * 2 ..][0..2], .little);
            pixel.* = rgba(word, .binary);
        }
        return result;
    }
};

pub fn decodePayload(allocator: Allocator, raw: []const u8, image_offset: usize, palette_offset: usize) !Payload {
    if (image_offset >= raw.len or palette_offset > raw.len or raw.len - palette_offset < 512)
        return error.PortraitSourceSpan;
    const decoded = try lzss.decodeContainer(allocator, raw, image_offset);
    errdefer allocator.free(decoded.output);
    if (decoded.output.len != plane_size) return error.InvalidPortraitPlaneSize;
    return .{
        .indices = decoded.output,
        .palette_le = raw[palette_offset..][0..512],
        .image_offset = image_offset,
        .palette_offset = palette_offset,
        .compressed_bytes = decoded.used - 4,
    };
}

const Origin = struct { entry: catalog.CatalogEntry, raw: []const u8 };
const SourceCache = struct {
    io: std.Io,
    allocator: Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    origins: std.StringHashMapUnmanaged(Origin) = .empty,

    fn get(self: *SourceCache, path: []const u8) !Origin {
        if (self.origins.get(path)) |found| return found;
        const entry = try catalog.findEntry(self.entries, path);
        const raw = try self.image.extract(self.io, self.allocator, entry.lba, entry.size);
        try self.origins.put(self.allocator, entry.path, .{ .entry = entry, .raw = raw });
        return self.origins.get(path).?;
    }
};

pub const ImageCode = enum(u8) { _ };
pub const RoomPortrait = struct { image_code: ImageCode, id: []const u8, source: catalog.CatalogEntry, room: ?u8, data: Payload };
const RoomSpec = struct { u8, []const u8, []const u8, u8 };

// First qualified room resource for each legacy image code, in the
// composer's encounter order. The independent gate rederives this list
// from AREA_ENTRIES; no offsets or texture coordinates are copied.
const canonical_rooms = [_]RoomSpec{
    .{ 19, "futch", vaa, 0 },                        .{ 110, "teo", vaa, 0 },
    .{ 113, "kraze", vaa, 1 },                       .{ 114, "kanaan", vaa, 1 },
    .{ 16, "kasim", vaa, 2 },                        .{ 111, "barbarosa", vaa, 2 },
    .{ 112, "windy", vaa, 2 },                       .{ 35, "viktor", va1, 0 },
    .{ 1, "cleo", va1, 1 },                          .{ 2, "gremio", va1, 1 },
    .{ 6, "pahn", va1, 1 },                          .{ 108, "ted", va1, 1 },
    .{ 46, "marie", va1, 3 },                        .{ 10, "sonya", va1, 7 },
    .{ 28, "milich", va1, 10 },                      .{ 12, "varkas", va2, 0 },
    .{ 31, "sydonia", va2, 0 },                      .{ 103, "marco", va2, 0 },
    .{ 26, "luc", va4, 3 },                          .{ 118, "leknaat", va4, 10 },
    .{ 117, "ain_gide", va6, 0 },                    .{ 105, "chandler", va6, 2 },
    .{ 9, "sylvina", vb6, 6 },                       .{ 14, "kuromimi", vb6, 6 },
    .{ 21, "humphrey", vb6, 6 },                     .{ 27, "mathiu", vb6, 6 },
    .{ 75, "stallion", vb6, 6 },                     .{ 70, "maas", vb6, 10 },
    .{ 109, "odessa", "DATA/01_AREA.A/VA3.BIN", 1 }, .{ 32, "tai_ho", vb2, 0 },
    .{ 38, "yam_koo", vb2, 0 },                      .{ 3, "camille", vb2, 5 },
    .{ 4, "kirkis", "DATA/01_AREA.A/VAAD.BIN", 1 },  .{ 36, "valeria", "DATA/06_AREA.C/VC4.BIN", 0 },
    .{ 25, "kwanda", "DATA/06_AREA.C/VC6.BIN", 0 },
};

pub const RoomContribution = struct {
    canonical: [1 + canonical_rooms.len]RoomPortrait,
    // Opening placements are distinct from canonical field placements.
    opening: [4]RoomPortrait,
    opening_missing: ImageCode = @fromBackingInt(@intCast(119)),
    crossing: [3]RoomPortrait,
};

fn pointer(raw: []const u8, at: usize) !?usize {
    const address = try catalog.readU32(raw, at);
    return catalog.toOffset(overlay_base, address, raw.len) catch null;
}

fn roomOffsets(raw: []const u8, room: u8, code: u8) !struct { usize, usize } {
    const record = (try region.roomRecord(raw, room)) orelse return error.MissingPortraitRoom;
    const sec = (try region.sectionOffset(raw, record.section)) orelse return error.MissingPortraitSection;
    const tab = (try pointer(raw, sec + 0x34)) orelse return error.MissingPortraitRecords;
    const arr = (try pointer(raw, sec + 0x20)) orelse return error.MissingPortraitContexts;
    var found: ?usize = null;
    for (0..32) |i| {
        const entry = (try pointer(raw, tab + 4 * i)) orelse break;
        const field = try catalog.readU32(raw, entry);
        if (field > 255 or (try pointer(raw, arr + 4 * (i + 1))) == null) break;
        if (field == code) found = entry;
    }
    const offset = found orelse return error.MissingPortraitRecord;
    return .{
        (try pointer(raw, offset + 4)) orelse return error.MissingPortraitImage,
        (try pointer(raw, offset + 8)) orelse return error.MissingPortraitPalette,
    };
}

fn roomPortrait(cache: *SourceCache, spec: RoomSpec) !RoomPortrait {
    const code, const name, const path, const room = spec;
    const source = try cache.get(path);
    const image_at, const palette_at = try roomOffsets(source.raw, room, code);
    return buildRoomPortrait(cache.allocator, code, name, source, room, image_at, palette_at);
}

fn playPortrait(cache: *SourceCache, code: u8, name: []const u8, path: []const u8) !RoomPortrait {
    const source = try cache.get(path);
    if (source.raw.len == 0 or source.raw[0] != code) return error.MismatchedPlayPortrait;
    return buildRoomPortrait(cache.allocator, code, name, source, null, try catalog.readU32(source.raw, 44), try catalog.readU32(source.raw, 48));
}

fn buildRoomPortrait(allocator: Allocator, code: u8, name: []const u8, source: Origin, room: ?u8, image_at: usize, palette_at: usize) !RoomPortrait {
    return .{
        .image_code = @fromBackingInt(@intCast(code)),
        .id = try std.fmt.allocPrint(allocator, "portrait_{d:0>3}_{s}", .{ code, name }),
        .source = source.entry,
        .room = room,
        .data = try decodePayload(allocator, source.raw, image_at, palette_at),
    };
}

fn splitCell(page: []const u8, cell: u8) [plane_size]u8 {
    var result: [plane_size]u8 = undefined;
    for (0..side) |y| {
        const x_off = @as(usize, cell % 2) * side;
        const y_off = @as(usize, cell / 2) * side;
        @memcpy(result[y * side ..][0..side], page[(y_off + y) * side * 2 + x_off ..][0..side]);
    }
    return result;
}

fn decodePage(cache: *SourceCache, page: u8) !struct { Origin, []const u8 } {
    if (page >= 27) return error.InvalidFacePage;
    var buf: [64]u8 = undefined;
    const path = try std.fmt.bufPrint(&buf, face_dir ++ "FACE_{d:0>2}.BIN", .{@as(usize, page) + 1});
    const origin = try cache.get(path);
    const indices = try lzss.decodeContainerStrict(cache.allocator, origin.raw);
    if (indices.len != 4 * plane_size) return error.InvalidFacePageSize;
    return .{ origin, indices };
}

fn sameArt(a: Payload, b: Payload) bool {
    return std.mem.eql(u8, a.indices, b.indices) and std.mem.eql(u8, a.palette_le, b.palette_le);
}

fn verifyHeadquarters(cache: *SourceCache, portrait: RoomPortrait) !void {
    const raw = (try cache.get(hq)).raw;
    const at = 0x6d878 + @as(usize, @backingInt(portrait.image_code)) * 3;
    if (raw.len < at + 3) return error.PortraitSourceSpan;
    const cell = raw[at + 1];
    const pal = raw[at + 2];
    if (cell >= 4 or pal >= 9) return error.InvalidHqPortraitSelector;
    _, const page = try decodePage(cache, raw[at]);
    defer cache.allocator.free(page);
    const indices = splitCell(page, cell);
    const palette_at = (try pointer(raw, 0x6d854 + @as(usize, pal) * 4)) orelse return error.MissingPortraitPalette;
    if (raw.len - palette_at < 512) return error.PortraitSourceSpan;
    if (!std.mem.eql(u8, &indices, portrait.data.indices) or
        !std.mem.eql(u8, raw[palette_at..][0..512], portrait.data.palette_le))
        return error.HqPortraitMismatch;
}

/// Call with the compiler's build arena: portrait palettes borrow source spans.
pub fn compileRooms(io: std.Io, allocator: Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !RoomContribution {
    var cache: SourceCache = .{ .io = io, .allocator = allocator, .image = image, .entries = entries };
    defer cache.origins.deinit(allocator);
    const hero = try playPortrait(&cache, 8, "hero", "DATA/04_PLAY/SHU.BIN");
    var output: RoomContribution = undefined;
    output.opening_missing = @fromBackingInt(@intCast(119));
    output.canonical[0] = hero;
    for (canonical_rooms, output.canonical[1..]) |spec, *portrait| portrait.* = try roomPortrait(&cache, spec);
    output.opening = .{
        hero,                                                    try roomPortrait(&cache, .{ 110, "teo", vaa, 2 }),
        try roomPortrait(&cache, .{ 111, "barbarosa", vaa, 2 }), try roomPortrait(&cache, .{ 112, "windy", vaa, 2 }),
    };
    const krin = try playPortrait(&cache, 15, "krin", "DATA/04_PLAY/CRI.BIN");
    const giovanni = try roomPortrait(&cache, .{ 44, "giovanni", vb3, 0 });
    const juppo = try playPortrait(&cache, 39, "juppo", "DATA/04_PLAY/JUP.BIN");
    if (!sameArt(krin.data, (try roomPortrait(&cache, .{ 15, "krin", vb3, 2 })).data) or
        !sameArt(juppo.data, (try roomPortrait(&cache, .{ 39, "juppo", vb3, 20 })).data)) return error.CrossingPortraitMismatch;
    output.crossing = .{ krin, giovanni, juppo };
    for (output.crossing) |portrait| try verifyHeadquarters(&cache, portrait);
    return output;
}

pub const FaceIndex = enum(u8) { _ };
pub const Face = struct {
    index: FaceIndex,
    name: []const u8,
    source: catalog.CatalogEntry,
    quadrant: u8,
    war_source: catalog.CatalogEntry,
    data: Payload,
};

/// Optional source collection, not the canonical room portrait bank.
/// `main_names` comes from the gameplay compiler's MAIN character-name list.
pub fn compileFace(io: std.Io, allocator: Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, main_names: []const []const u8) ![108]Face {
    if (main_names.len != 124) return error.InvalidPortraitNameInventory;
    var cache: SourceCache = .{ .io = io, .allocator = allocator, .image = image, .entries = entries };
    defer cache.origins.deinit(allocator);
    const war_source = try cache.get(war_path);
    const reference = try war.decode(allocator, war_source.raw);
    if (reference.portraits.len != 111) return error.InvalidWarPortraitInventory;
    var result: [108]Face = undefined;
    for (0..27) |page_id| {
        const origin, const page = try decodePage(&cache, @intCast(page_id));
        defer allocator.free(page);
        for (0..4) |cell| {
            const index = page_id * 4 + cell;
            const war_portrait = reference.portraits[index];
            const indices = splitCell(page, @intCast(cell));
            if (!std.mem.eql(u8, &indices, war_portrait.page.indices)) return error.FaceWarPlaneMismatch;
            result[index] = .{
                .index = @fromBackingInt(@intCast(index)),
                .name = main_names[index],
                .source = origin.entry,
                .quadrant = @intCast(cell),
                .war_source = war_source.entry,
                .data = .{
                    .indices = war_portrait.page.indices,
                    .palette_le = war_portrait.palette,
                    .image_offset = 0,
                    .palette_offset = war_portrait.palette_offset,
                    .compressed_bytes = origin.raw.len - 4,
                },
            };
        }
    }
    return result;
}

test "FACE quadrant uses row-major order without conflating indices" {
    var page: [4 * plane_size]u8 = undefined;
    for (0..side * 2) |y| {
        @memset(page[y * side * 2 ..][0..side], if (y < side) 1 else 3);
        @memset(page[y * side * 2 + side ..][0..side], if (y < side) 2 else 4);
    }
    const cell = splitCell(&page, 2);
    try std.testing.expect(std.mem.allEqual(u8, &cell, 3));
    try std.testing.expectError(error.PortraitSourceSpan, decodePayload(std.testing.allocator, "", 0, 0));
}
