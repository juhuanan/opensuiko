//! Pure-Zig parser for Suikoden PC `G1` `.DAT` area/room map files.
//!
//! Hardware-proven from `GSDLL.DLL`:
//! - `CDanjon::Create` (`0x1002c680`) + `CPart::CPart` (`0x1002d730`): multi-room
//!   dungeon `.DAT` (`0x80`-byte header + `room_count * 4` u32 offsets + rooms).
//! - `CVillage::Create` (`0x10036932`): single-room village/interior `.DAT`
//!   (`0x8C`-byte header + inline room sections).
//! - Shared room sections: `w * h` collision/grid bytes, `exit_count * 12` exit
//!   records, `entrance_count` `CHouseEntrance` (`0x10019590`: 46 B + `a*6` + `b*6`),
//!   `door_count * 6` doors (`0x10006921`), `object_count` static scenery objects
//!   (`0x1004d206`), and `anime_count` animated scenery objects (`0x1004d473`).
const std = @import("std");
const pc_iso = @import("pc_iso.zig");
const pc_text = @import("pc_text.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const Kind = enum { dungeon, village, house };

pub const ExitRecord = struct {
    raw: [12]u8,
};

pub const DoorRecord = struct {
    tile_id: u16,
    x: u16,
    y: u16,
};

pub const EntranceRecord = struct {
    target_path: []const u8,
    entry_cells: [][3]u16,
    return_cells: [][3]u16,
};

pub const ObjectPart = struct {
    raw: [12]u8,
};

pub const Placement = struct {
    x: u16,
    y: u16,
    z: u16,
};

pub const StaticObject = struct {
    width: u16,
    height: u16,
    layer: u16,
    parts: []ObjectPart,
    collision: []const u8,
    placements: []Placement,
};

pub const AnimeFrame = struct {
    width: u16,
    height: u16,
    meta: [8]u8,
    parts: []ObjectPart,
    collision: []const u8,
};

pub const AnimatedObject = struct {
    frames: []AnimeFrame,
    placements: []Placement,
};

pub const Room = struct {
    index: usize,
    width: u16,
    height: u16,
    grid: []const u8,
    exits: []ExitRecord,
    entrances: []EntranceRecord,
    doors: []DoorRecord,
    objects: []StaticObject,
    animations: []AnimatedObject,
};

pub const DatFile = struct {
    kind: Kind,
    title_raw: []const u8,
    tile_cbm: []const u8,
    parts_cbm: []const u8,
    color_key: [3]u8,
    rooms: []Room,
    consumed_bytes: usize,
};

fn trimCstr(slice: []const u8) []const u8 {
    const end = std.mem.indexOfScalar(u8, slice, 0) orelse slice.len;
    return slice[0..end];
}

fn readU16(data: []const u8, pos: *usize) !u16 {
    if (pos.* + 2 > data.len) return error.TruncatedDat;
    const v = std.mem.readInt(u16, data[pos.*..][0..2], .little);
    pos.* += 2;
    return v;
}

fn readBytes(data: []const u8, pos: *usize, len: usize) ![]const u8 {
    if (pos.* + len > data.len) return error.TruncatedDat;
    const s = data[pos.* .. pos.* + len];
    pos.* += len;
    return s;
}

fn readTriples(allocator: std.mem.Allocator, data: []const u8, pos: *usize, count: usize) ![][3]u16 {
    const out = try allocator.alloc([3]u16, count);
    for (out) |*rec| {
        rec[0] = try readU16(data, pos);
        rec[1] = try readU16(data, pos);
        rec[2] = try readU16(data, pos);
    }
    return out;
}

fn readPlacements(allocator: std.mem.Allocator, data: []const u8, pos: *usize, count: usize) ![]Placement {
    const out = try allocator.alloc(Placement, count);
    for (out) |*p| {
        p.x = try readU16(data, pos);
        p.y = try readU16(data, pos);
        p.z = try readU16(data, pos);
    }
    return out;
}

fn readParts(allocator: std.mem.Allocator, data: []const u8, pos: *usize, count: usize) ![]ObjectPart {
    const out = try allocator.alloc(ObjectPart, count);
    for (out) |*part| {
        const s = try readBytes(data, pos, 12);
        @memcpy(&part.raw, s);
    }
    return out;
}

fn parseRoomBody(
    allocator: std.mem.Allocator,
    data: []const u8,
    pos: *usize,
    index: usize,
    width: u16,
    height: u16,
    door_count: u16,
    exit_count: u16,
    entrance_count: u16,
    object_count: u16,
    anime_count: u16,
) !Room {
    const grid_len: usize = @as(usize, width) * height;
    const grid = try readBytes(data, pos, grid_len);

    const exits = try allocator.alloc(ExitRecord, exit_count);
    for (exits) |*ex| {
        const s = try readBytes(data, pos, 12);
        @memcpy(&ex.raw, s);
    }

    const entrances = try allocator.alloc(EntranceRecord, entrance_count);
    for (entrances) |*en| {
        const hdr = try readBytes(data, pos, 0x2E);
        const count_a = std.mem.readInt(u16, hdr[0x2A..0x2C], .little);
        const count_b = std.mem.readInt(u16, hdr[0x2C..0x2E], .little);
        en.* = .{
            .target_path = trimCstr(hdr[0..0x2A]),
            .entry_cells = try readTriples(allocator, data, pos, count_a),
            .return_cells = try readTriples(allocator, data, pos, count_b),
        };
    }

    const doors = try allocator.alloc(DoorRecord, door_count);
    for (doors) |*d| {
        d.* = .{
            .tile_id = try readU16(data, pos),
            .x = try readU16(data, pos),
            .y = try readU16(data, pos),
        };
    }

    const objects = try allocator.alloc(StaticObject, object_count);
    for (objects) |*obj| {
        const ow = try readU16(data, pos);
        const oh = try readU16(data, pos);
        const layer = try readU16(data, pos);
        const part_count = try readU16(data, pos);
        const place_count = try readU16(data, pos);
        const parts = try readParts(allocator, data, pos, part_count);
        const coll = try readBytes(data, pos, @as(usize, ow) * oh);
        const places = try readPlacements(allocator, data, pos, place_count);
        obj.* = .{
            .width = ow,
            .height = oh,
            .layer = layer,
            .parts = parts,
            .collision = coll,
            .placements = places,
        };
    }

    const animations = try allocator.alloc(AnimatedObject, anime_count);
    for (animations) |*anim| {
        const frame_count = try readU16(data, pos);
        const place_count = try readU16(data, pos);
        const frames = try allocator.alloc(AnimeFrame, frame_count);
        for (frames) |*fr| {
            const fhdr = try readBytes(data, pos, 14);
            const fw = std.mem.readInt(u16, fhdr[0..2], .little);
            const fh = std.mem.readInt(u16, fhdr[2..4], .little);
            const part_count = std.mem.readInt(u16, fhdr[12..14], .little);
            const parts = try readParts(allocator, data, pos, part_count);
            const coll = try readBytes(data, pos, @as(usize, fw) * fh);
            fr.* = .{
                .width = fw,
                .height = fh,
                .meta = fhdr[4..12].*,
                .parts = parts,
                .collision = coll,
            };
        }
        const places = try readPlacements(allocator, data, pos, place_count);
        anim.* = .{ .frames = frames, .placements = places };
    }

    return .{
        .index = index,
        .width = width,
        .height = height,
        .grid = grid,
        .exits = exits,
        .entrances = entrances,
        .doors = doors,
        .objects = objects,
        .animations = animations,
    };
}

fn looksLikeDungeon(data: []const u8) bool {
    if (data.len < 0x84) return false;
    const room_count = std.mem.readInt(u16, data[0x7E..0x80], .little);
    if (room_count == 0 or room_count > 256) return false;
    const first_off = std.mem.readInt(u32, data[0x80..0x84], .little);
    return first_off == 0x80 + @as(u32, room_count) * 4;
}

fn looksLikeVillage(data: []const u8) bool {
    if (data.len < 0x8C) return false;
    const path = trimCstr(data[0x2E..0x56]);
    if (path.len < 5) return false;
    return std.ascii.endsWithIgnoreCase(path, ".cbm");
}

fn parseHouseRoom(allocator: std.mem.Allocator, data: []const u8) !DatFile {
    if (data.len < 0x3C) return error.TruncatedHouseHeader;
    const w = std.mem.readInt(u16, data[0x2A..0x2C], .little);
    const h = std.mem.readInt(u16, data[0x2C..0x2E], .little);
    const door_part_a = std.mem.readInt(u16, data[0x2E..0x30], .little);
    const door_part_b = std.mem.readInt(u16, data[0x30..0x32], .little);
    const exit_a = std.mem.readInt(u16, data[0x32..0x34], .little);
    const exit_b = std.mem.readInt(u16, data[0x34..0x36], .little);
    const door_count = std.mem.readInt(u16, data[0x36..0x38], .little);
    const object_count = std.mem.readInt(u16, data[0x38..0x3A], .little);
    const anime_count = std.mem.readInt(u16, data[0x3A..0x3C], .little);

    var pos: usize = 0x3C;
    const grid = try readBytes(data, &pos, @as(usize, w) * h);

    const total_exits: usize = @as(usize, exit_a) + exit_b;
    const exits = try allocator.alloc(ExitRecord, total_exits);
    for (exits) |*ex| {
        const s = try readBytes(data, &pos, 12);
        @memcpy(&ex.raw, s);
    }

    // CHouse::DoorSetting (`0x10048fb3`): door_part_a*6 + door_part_b*6 + door_count*10
    _ = try readBytes(data, &pos, @as(usize, door_part_a) * 6);
    _ = try readBytes(data, &pos, @as(usize, door_part_b) * 6);
    const doors = try allocator.alloc(DoorRecord, door_count);
    for (doors) |*d| {
        const raw_d = try readBytes(data, &pos, 10);
        d.* = .{
            .tile_id = std.mem.readInt(u16, raw_d[0..2], .little),
            .x = std.mem.readInt(u16, raw_d[2..4], .little),
            .y = std.mem.readInt(u16, raw_d[4..6], .little),
        };
    }

    const objects = try allocator.alloc(StaticObject, object_count);
    for (objects) |*obj| {
        const ow = try readU16(data, &pos);
        const oh = try readU16(data, &pos);
        const layer = try readU16(data, &pos);
        const part_count = try readU16(data, &pos);
        const place_count = try readU16(data, &pos);
        const parts = try readParts(allocator, data, &pos, part_count);
        const coll = try readBytes(data, &pos, @as(usize, ow) * oh);
        const places = try readPlacements(allocator, data, &pos, place_count);
        obj.* = .{ .width = ow, .height = oh, .layer = layer, .parts = parts, .collision = coll, .placements = places };
    }

    const animations = try allocator.alloc(AnimatedObject, anime_count);
    for (animations) |*anim| {
        const frame_count = try readU16(data, &pos);
        const place_count = try readU16(data, &pos);
        const frames = try allocator.alloc(AnimeFrame, frame_count);
        for (frames) |*fr| {
            const fhdr = try readBytes(data, &pos, 14);
            const fw = std.mem.readInt(u16, fhdr[0..2], .little);
            const fh = std.mem.readInt(u16, fhdr[2..4], .little);
            const part_count = std.mem.readInt(u16, fhdr[12..14], .little);
            const parts = try readParts(allocator, data, &pos, part_count);
            const coll = try readBytes(data, &pos, @as(usize, fw) * fh);
            fr.* = .{ .width = fw, .height = fh, .meta = fhdr[4..12].*, .parts = parts, .collision = coll };
        }
        const places = try readPlacements(allocator, data, &pos, place_count);
        anim.* = .{ .frames = frames, .placements = places };
    }

    const rooms = try allocator.alloc(Room, 1);
    rooms[0] = .{
        .index = 0,
        .width = w,
        .height = h,
        .grid = grid,
        .exits = exits,
        .entrances = &.{},
        .doors = doors,
        .objects = objects,
        .animations = animations,
    };
    return .{
        .kind = .house,
        .title_raw = trimCstr(data[0x02..0x2A]),
        .tile_cbm = "",
        .parts_cbm = "",
        .color_key = .{ 0, 0, 0 },
        .rooms = rooms,
        .consumed_bytes = pos,
    };
}

/// Parse a `G1` `.DAT` file (multi-room dungeon, single-room village, or indoor house).
/// Uses the supplied arena allocator for room/slice allocations; `data` must
/// outlive the returned `DatFile`.
pub fn parse(allocator: std.mem.Allocator, data: []const u8) !DatFile {
    if (data.len < 0x3C or !std.mem.eql(u8, data[0..2], "G1")) return error.InvalidDatMagic;

    if (looksLikeDungeon(data)) {
        const room_count = std.mem.readInt(u16, data[0x7E..0x80], .little);
        const offsets_end: usize = 0x80 + @as(usize, room_count) * 4;
        if (offsets_end > data.len) return error.TruncatedDatOffsets;
        const rooms = try allocator.alloc(Room, room_count);
        var max_end: usize = offsets_end;
        for (0..room_count) |i| {
            const roff = std.mem.readInt(u32, data[0x80 + i * 4 ..][0..4], .little);
            if (roff < offsets_end or roff + 14 > data.len) return error.InvalidDatRoomOffset;
            var pos: usize = roff;
            const w = try readU16(data, &pos);
            const h = try readU16(data, &pos);
            const door_count = try readU16(data, &pos);
            const exit_count = try readU16(data, &pos);
            const entrance_count = try readU16(data, &pos);
            const object_count = try readU16(data, &pos);
            const anime_count = try readU16(data, &pos);
            rooms[i] = try parseRoomBody(allocator, data, &pos, i, w, h, door_count, exit_count, entrance_count, object_count, anime_count);
            if (pos > max_end) max_end = pos;
        }
        return .{
            .kind = .dungeon,
            .title_raw = trimCstr(data[0x02..0x2A]),
            .tile_cbm = trimCstr(data[0x2A..0x52]),
            .parts_cbm = trimCstr(data[0x52..0x7A]),
            .color_key = .{ data[0x7A], data[0x7B], data[0x7C] },
            .rooms = rooms,
            .consumed_bytes = max_end,
        };
    }

    if (!looksLikeVillage(data)) return parseHouseRoom(allocator, data);

    const w = std.mem.readInt(u16, data[0x2A..0x2C], .little);
    const h = std.mem.readInt(u16, data[0x2C..0x2E], .little);
    const door_count = std.mem.readInt(u16, data[0x82..0x84], .little);
    const exit_count = std.mem.readInt(u16, data[0x84..0x86], .little);
    const entrance_count = std.mem.readInt(u16, data[0x86..0x88], .little);
    const object_count = std.mem.readInt(u16, data[0x88..0x8A], .little);
    const anime_count = std.mem.readInt(u16, data[0x8A..0x8C], .little);
    var pos: usize = 0x8C;
    const rooms = try allocator.alloc(Room, 1);
    rooms[0] = try parseRoomBody(allocator, data, &pos, 0, w, h, door_count, exit_count, entrance_count, object_count, anime_count);
    return .{
        .kind = .village,
        .title_raw = trimCstr(data[0x02..0x2A]),
        .tile_cbm = trimCstr(data[0x2E..0x56]),
        .parts_cbm = trimCstr(data[0x56..0x7E]),
        .color_key = .{ data[0x7E], data[0x7F], data[0x80] },
        .rooms = rooms,
        .consumed_bytes = pos,
    };
}

pub const VerifyDatResult = struct {
    files: usize = 0,
    dungeons: usize = 0,
    villages: usize = 0,
    houses: usize = 0,
    non_g1_skipped: usize = 0,
    total_rooms: usize = 0,
    exact_eof: usize = 0,
};

pub fn verifyAll(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso) !VerifyDatResult {
    var result: VerifyDatResult = .{};
    for (iso.entries) |entry| {
        if (!std.mem.startsWith(u8, entry.path, "DATA/") or !std.mem.endsWith(u8, entry.path, ".DAT")) continue;
        const raw = try iso.readEntry(io, allocator, entry);
        defer allocator.free(raw);
        if (raw.len < 2 or !std.mem.eql(u8, raw[0..2], "G1")) {
            result.non_g1_skipped += 1;
            continue;
        }
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        const dat = parse(arena.allocator(), raw) catch |err| {
            std.log.err("DAT parse failed on {s} ({d} B): {s}", .{ entry.path, raw.len, @errorName(err) });
            return err;
        };
        result.files += 1;
        switch (dat.kind) {
            .dungeon => result.dungeons += 1,
            .village => result.villages += 1,
            .house => result.houses += 1,
        }
        result.total_rooms += dat.rooms.len;
        if (dat.consumed_bytes == raw.len) result.exact_eof += 1;
    }
    return result;
}

pub fn exportAll(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !VerifyDatResult {
    const RoomRec = struct {
        index: usize,
        width: u16,
        height: u16,
        exits: usize,
        entrances: usize,
        doors: usize,
        objects: usize,
        animations: usize,
    };
    const DatRec = struct {
        source: []const u8,
        kind: []const u8,
        title_utf8: []const u8,
        tile_cbm: []const u8,
        parts_cbm: []const u8,
        color_key: [3]u8,
        exact_eof: bool,
        rooms: []const RoomRec,
    };

    var selected: std.ArrayList(pc_iso.AssetEntry) = .empty;
    for (iso.entries) |entry| {
        if (std.mem.startsWith(u8, entry.path, "DATA/") and std.mem.endsWith(u8, entry.path, ".DAT")) {
            try selected.append(allocator, entry);
        }
    }
    std.mem.sort(pc_iso.AssetEntry, selected.items, {}, struct {
        fn less(_: void, a: pc_iso.AssetEntry, b: pc_iso.AssetEntry) bool {
            return std.mem.lessThan(u8, a.path, b.path);
        }
    }.less);

    var summary: VerifyDatResult = .{};
    var recs: std.ArrayList(DatRec) = .empty;
    for (selected.items) |entry| {
        const raw = try iso.readEntry(io, allocator, entry);
        if (raw.len < 2 or !std.mem.eql(u8, raw[0..2], "G1")) {
            summary.non_g1_skipped += 1;
            continue;
        }
        const dat = try parse(allocator, raw);
        summary.files += 1;
        switch (dat.kind) {
            .dungeon => summary.dungeons += 1,
            .village => summary.villages += 1,
            .house => summary.houses += 1,
        }
        summary.total_rooms += dat.rooms.len;
        if (dat.consumed_bytes == raw.len) summary.exact_eof += 1;

        const rrecs = try allocator.alloc(RoomRec, dat.rooms.len);
        for (dat.rooms, rrecs) |r, *rr| {
            rr.* = .{
                .index = r.index,
                .width = r.width,
                .height = r.height,
                .exits = r.exits.len,
                .entrances = r.entrances.len,
                .doors = r.doors.len,
                .objects = r.objects.len,
                .animations = r.animations.len,
            };
        }
        const enc = pc_text.Encoding.fromRelease(iso.info.release);
        const title_utf8 = try pc_text.decodeToUtf8(allocator, dat.title_raw, enc);
        try recs.append(allocator, .{
            .source = entry.path,
            .kind = @tagName(dat.kind),
            .title_utf8 = title_utf8,
            .tile_cbm = dat.tile_cbm,
            .parts_cbm = dat.parts_cbm,
            .color_key = dat.color_key,
            .exact_eof = dat.consumed_bytes == raw.len,
            .rooms = rrecs,
        });
    }

    try out_dir.createDirPath(io, "maps");
    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-dat-maps/1",
        .release = @tagName(iso.info.release),
        .file_count = summary.files,
        .dungeon_count = summary.dungeons,
        .village_count = summary.villages,
        .house_count = summary.houses,
        .non_g1_skipped = summary.non_g1_skipped,
        .total_rooms = summary.total_rooms,
        .exact_eof_count = summary.exact_eof,
        .maps = recs.items,
    });
    try out_dir.writeFile(io, .{ .sub_path = "maps/maps.zon", .data = manifest });
    return summary;
}

test "parse decodes minimal synthetic village and dungeon G1 DAT files" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // 1. Village: 2x2 grid, 0 exits/entrances/doors/objects/anims
    var vil: [0x8C + 4]u8 = @splat(0);
    @memcpy(vil[0..2], "G1");
    @memcpy(vil[2..6], "Test");
    std.mem.writeInt(u16, vil[0x2A..0x2C], 2, .little);
    std.mem.writeInt(u16, vil[0x2C..0x2E], 2, .little);
    @memcpy(vil[0x2E..][0..7], "a\\b.cbm");
    vil[0x7E] = 1;
    vil[0x7F] = 2;
    vil[0x80] = 3;
    @memcpy(vil[0x8C..][0..4], &[_]u8{ 0, 1, 2, 3 });
    const dv = try parse(alloc, &vil);
    try std.testing.expectEqual(Kind.village, dv.kind);
    try std.testing.expectEqual(@as(usize, vil.len), dv.consumed_bytes);
    try std.testing.expectEqual(@as(usize, 1), dv.rooms.len);
    try std.testing.expectEqual(@as(u16, 2), dv.rooms[0].width);
    try std.testing.expectEqual([3]u8{ 1, 2, 3 }, dv.color_key);

    // 2. Dungeon: 1 room at offset 0x84, 2x1 grid
    var dun: [0x84 + 14 + 2]u8 = @splat(0);
    @memcpy(dun[0..2], "G1");
    std.mem.writeInt(u16, dun[0x7E..0x80], 1, .little);
    std.mem.writeInt(u32, dun[0x80..0x84], 0x84, .little);
    std.mem.writeInt(u16, dun[0x84..0x86], 2, .little);
    std.mem.writeInt(u16, dun[0x86..0x88], 1, .little);
    const dd = try parse(alloc, &dun);
    try std.testing.expectEqual(Kind.dungeon, dd.kind);
    try std.testing.expectEqual(@as(usize, dun.len), dd.consumed_bytes);
    try std.testing.expectEqual(@as(usize, 1), dd.rooms.len);
    try std.testing.expectEqual(@as(u16, 2), dd.rooms[0].width);
}
