//! MAIN's world-point and loader directories, and the existing room package
//! projection. Room geometry and package mutation belong to the caller.
const std = @import("std");
const catalog = @import("catalog.zig");
const maps = @import("world_maps.zig");
const nav = @import("world_navigation.zig");
const RoomLayout = @import("ps1_release.zig").RoomLayout;
const main_base = catalog.main_base;

const western_master_count = 344;
const region_count = 12;
const record_size = 14;
const max_points = 64;

pub fn regionFor(slot: usize) ?maps.Region {
    const regions = [_]?maps.Region{ .a, .b, .c, .d, .e, .f, .g, .h, null, .j, .k, .z };
    return if (slot < regions.len) regions[slot] else null;
}

pub const Kind = enum(u8) {
    automatic = 0,
    gated = 2,
    end = 8,
    _,
};

pub const Point = struct {
    kind: Kind,
    room_number: u8,
    camera: maps.Cell,
    spawn_half_cells: struct { x: u8, y: u8 },
    source_offset: usize,
};

pub const RegionDirectory = struct {
    points: []const Point = &.{},
    field_sources: []const ?catalog.CatalogEntry,
};

pub const Directories = [region_count]RegionDirectory;

fn mainWord(body: []const u8, address: u32) !u32 {
    return catalog.vword(body, main_base, address);
}

pub fn resolveMasterDescriptor(body: []const u8, entries: []const catalog.CatalogEntry, address: u32) !catalog.CatalogEntry {
    return resolveMasterDescriptorForLayout(body, entries, address, .{});
}

pub fn resolveMasterDescriptorForLayout(body: []const u8, entries: []const catalog.CatalogEntry, address: u32, layout: RoomLayout) !catalog.CatalogEntry {
    return resolveDescriptor(body, entries, address, layout.master_table, western_master_count);
}

fn resolveDescriptor(body: []const u8, entries: []const catalog.CatalogEntry, address: u32, master_table: u32, master_count: u32) !catalog.CatalogEntry {
    if (address < master_table or address >= master_table + master_count * 8 or
        (address - master_table) % 8 != 0)
        return error.InvalidWorldLoaderDescriptor;
    const size = try mainWord(body, address);
    const lba = try mainWord(body, address + 4);
    var result: ?catalog.CatalogEntry = null;
    for (entries) |entry| {
        if (entry.dir or entry.size != size or entry.lba != lba) continue;
        if (result != null) return error.AmbiguousWorldLoaderFile;
        result = entry;
    }
    return result orelse error.MissingWorldLoaderFile;
}

fn readPoint(body: []const u8, offset: usize) !Point {
    if (offset > body.len or record_size > body.len - offset) return error.TruncatedWorldPoint;
    const record = body[offset..][0..record_size];
    return .{
        .kind = @fromBackingInt(@intCast(record[0])),
        .room_number = record[1],
        .camera = .{
            .column = try catalog.readU16(record, 2),
            .row = try catalog.readU16(record, 4),
        },
        .spawn_half_cells = .{ .x = record[6], .y = record[7] },
        .source_offset = offset,
    };
}

fn readPoints(arena: std.mem.Allocator, body: []const u8, address: u32) ![]const Point {
    const offset = try catalog.toOffset(main_base, address, body.len);
    var points: [max_points]Point = undefined;
    for (&points, 0..) |*point, index| {
        point.* = try readPoint(body, offset + index * record_size);
        if (point.kind == .end) return arena.dupe(Point, points[0..index]);
    }
    return error.MissingWorldPointTerminator;
}

/// Long-lived slices (including catalog path strings) borrow the caller's
/// arena or catalog. Source-only kinds, zero markers and loader holes survive.
pub fn decode(arena: std.mem.Allocator, body: []const u8, entries: []const catalog.CatalogEntry) !Directories {
    return decodeForLayout(arena, body, entries, .{});
}

pub fn decodeForLayout(arena: std.mem.Allocator, body: []const u8, entries: []const catalog.CatalogEntry, layout: RoomLayout) !Directories {
    return decodeDirectory(arena, body, entries, layout, western_master_count);
}

/// The Japanese world loader is qualified independently of the boot UI and river graphics.
pub fn decodeJapanese(arena: std.mem.Allocator, body: []const u8, entries: []const catalog.CatalogEntry) !Directories {
    return decodeDirectory(arena, body, entries, .{
        .loader_pair = @as(u32, 0x80136DD0),
        .master_table = @as(u32, 0x8016675C),
        .mode1_table = @as(u32, 0x80171164),
        .point_table = @as(u32, 0x80171E14),
    }, 341);
}

fn decodeDirectory(arena: std.mem.Allocator, body: []const u8, entries: []const catalog.CatalogEntry, layout: anytype, master_count: u32) !Directories {
    const upper = try mainWord(body, layout.loader_pair);
    const lower = try mainWord(body, layout.loader_pair + 4);
    if (upper >> 16 != 0x3c01 or lower >> 16 != 0x2421)
        return error.InvalidWorldLoaderAnchor;
    const immediate: i16 = @bitCast(@as(u16, @truncate(lower)));
    const table = (upper << 16) +% @as(u32, @bitCast(@as(i32, immediate)));
    var starts: [region_count]u32 = undefined;
    for (&starts, 0..) |*start, i| {
        start.* = try mainWord(body, table + 4 * @as(u32, @intCast(i)));
        if (start.* < main_base or start.* >= table or (table - start.*) % 4 != 0)
            return error.InvalidWorldLoaderInterval;
    }

    var result: Directories = undefined;
    for (&result, starts, 0..) |*directory, start, i| {
        const index: u32 = @intCast(i);
        var end = table;
        for (starts) |other| if (other > start) {
            end = @min(end, other);
        };
        const files = try arena.alloc(?catalog.CatalogEntry, (end - start) / 4);
        for (files, 0..) |*file, j| {
            const address = try mainWord(body, start + 4 * @as(u32, @intCast(j)));
            file.* = if (address == 0) null else try resolveDescriptor(body, entries, address, layout.master_table, master_count);
        }
        directory.* = .{ .field_sources = files };
        if (regionFor(i)) |region| {
            const map_file = try resolveDescriptor(body, entries, try mainWord(body, layout.mode1_table + 4 * index), layout.master_table, master_count);
            if (!std.mem.eql(u8, map_file.path, region.sourcePath())) return error.InvalidWorldRegionBinding;
            directory.points = try readPoints(arena, body, try mainWord(body, layout.point_table + 4 * index));
        }
    }
    return result;
}

pub const Room = struct {
    id: []const u8,
    width: u32,
    height: u32,
    walkable: []const u8,

    fn contains(self: Room, x: u32, y: u32) bool {
        return x < self.width and y < self.height;
    }
};

pub const Entry = struct {
    id: []const u8,
    world_room: []const u8,
    point: u8,
    area: []const u8,
    return_x: u32,
    return_y: u32,
};

pub const Condition = struct {
    // Required runtime-visible fields; no defaults so compact ZON keeps them.
    kind: enum { story_mask_clear },
    flag: struct { id: []const u8, mask: u8 },
};

pub const Exit = struct {
    x: u32,
    y: u32,
    // Required runtime-visible fields; no defaults so compact ZON keeps them.
    w: u32,
    h: u32,
    room: []const u8,
    spawn_x: u32,
    spawn_y: u32,
    world_entry: []const u8,
    conditions: ?[1]Condition = null,
    source_arrival: bool = false,
};

pub const Placement = struct { world_room: []const u8, exit: Exit };
pub const Projection = struct { entries: []const Entry, placements: []const Placement };

fn findRoom(rooms: []const Room, id: []const u8) ?Room {
    for (rooms) |room| if (std.mem.eql(u8, room.id, id)) return room;
    return null;
}

fn stem(path: []const u8) []const u8 {
    // ISO catalog paths always use slashes, regardless of the host.
    const filename = if (std.mem.lastIndexOfScalar(u8, path, '/')) |index| path[index + 1 ..] else path;
    return if (std.mem.lastIndexOfScalar(u8, filename, '.')) |index| filename[0..index] else filename;
}

pub fn sourceArea(dirs: Directories, room_id: []const u8) ?[]const u8 {
    const end = std.mem.indexOf(u8, room_id, "_room_") orelse room_id.len;
    const area = room_id[0..end];
    for (dirs) |dir| {
        for (dir.field_sources) |source| if (source) |file| {
            if (std.ascii.eqlIgnoreCase(stem(file.path), area)) return area;
        };
    }
    return null;
}

/// Canonical entry and exit rows, in source order. The package writer omits
/// null optional fields, assigns source_area, and owns room schema selection.
pub fn project(arena: std.mem.Allocator, dirs: Directories, rooms: []const Room) !Projection {
    var entries: std.ArrayList(Entry) = .empty;
    var placements: std.ArrayList(Placement) = .empty;
    const pixels = nav.package_cell_pixels;
    for (dirs, 0..) |dir, i| {
        const region = regionFor(i) orelse continue;
        const world = findRoom(rooms, region.roomId()) orelse continue;
        for (dir.points, 0..) |point, index| {
            if (index >= dir.field_sources.len) continue;
            const file = dir.field_sources[index] orelse continue;
            const x = (@as(u32, point.camera.column) + 10) * pixels;
            const y = (@as(u32, point.camera.row) + 10) * pixels;
            if (!world.contains(x, y)) continue;
            const area = try std.ascii.allocLowerString(arena, stem(file.path));
            const id = try std.fmt.allocPrint(arena, "{s}_point_{d}", .{ world.id, index });
            try entries.append(arena, .{
                .id = id,
                .world_room = world.id,
                .point = @intCast(index),
                .area = area,
                .return_x = x,
                .return_y = y,
            });
            if (point.kind != .automatic and point.kind != .gated) continue;
            if (point.camera.column == 0 and point.camera.row == 0) continue;
            const target_id = try std.fmt.allocPrint(arena, "{s}_room_{d}", .{ area, point.room_number });
            const target = findRoom(rooms, target_id) orelse continue;
            const spawn_x = @as(u32, point.spawn_half_cells.x) * pixels;
            const spawn_y = @as(u32, point.spawn_half_cells.y) * pixels;
            if (!target.contains(spawn_x, spawn_y)) return error.WorldSpawnOutOfBounds;
            const width = target.width / pixels;
            const cell = @as(usize, spawn_y / pixels) * width + spawn_x / pixels;
            if (cell >= target.walkable.len) return error.InvalidWorldDestinationGrid;
            try placements.append(arena, .{ .world_room = world.id, .exit = .{
                .x = x,
                .y = y - 2 * pixels,
                .w = 2 * pixels,
                .h = 2 * pixels,
                .room = target.id,
                .spawn_x = spawn_x,
                .spawn_y = spawn_y,
                .world_entry = id,
                .conditions = if (point.kind == .gated) .{.{
                    .kind = .story_mask_clear,
                    .flag = .{ .id = "scenario_0017", .mask = 1 },
                }} else null,
                .source_arrival = target.walkable[cell] != '1',
            } });
        }
    }
    return .{ .entries = try entries.toOwnedSlice(arena), .placements = try placements.toOwnedSlice(arena) };
}

pub fn initialEntry(slus: catalog.ExeImage, start_area: ?[]const u8, projected: Projection) !?[]const u8 {
    const offset = (try @import("new_game_seed.zig").locate(slus.body, catalog.slus_base)).data_offset;
    const region = regionFor(slus.body[offset + 2]) orelse return error.InvalidWorldBootRegion;
    const area = start_area orelse return null;
    for (projected.entries) |entry| {
        if (entry.point == slus.body[offset] and std.mem.eql(u8, entry.world_room, region.roomId()) and
            std.mem.eql(u8, entry.area, area)) return entry.id;
    }
    return null;
}

test "point decoder requires the full fourteen-byte record" {
    const row = [_]u8{ 0, 0, 86, 0, 83, 0, 33, 43, 12, 4, 78, 0, 0, 0 };
    try std.testing.expectError(error.TruncatedWorldPoint, readPoint(row[0..13], 0));
    const item = try readPoint(&row, 0);
    try std.testing.expectEqual(.automatic, item.kind);
    try std.testing.expectEqual(86, item.camera.column);
    try std.testing.expectEqual(83, item.camera.row);
}
