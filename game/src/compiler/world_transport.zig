//! Qualified travel handoffs supplied to the field/event package compiler.
//! No event scheduling, story mutation, or route execution belongs here.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const directories = @import("world_points.zig");
const maps = @import("world_maps.zig");
const nav = @import("world_navigation.zig");

pub const Destination = struct {
    room: []const u8,
    spawn: nav.PackagePoint,
    retained_entry: []const u8,
};

pub const Flight = struct {
    source_file: []const u8,
    entity: u8,
    selector: u8,
    source_camera: maps.Cell,
    start_cell: maps.Cell,
    landing: Destination,
};

pub const CastleLanding = struct {
    tier: u8,
    boat_point: u8,
    required_clear: struct { byte: u8, mask: u8 },
    landing: Destination,
    onward: Destination,
};

pub const UpgradeLaunch = struct {
    source_file: []const u8,
    entity: u8,
    requires_character: u8,
    world_room: []const u8 = "world_j",
    camera: maps.Cell,
    upgrade_flag: struct { byte: u8, mask: u8 },
    sail_flag: struct { byte: u8, mask: u8 },
    recruits: [2]u16,
    /// Existing lowering is adapted (including authored dialogue). This
    /// only qualifies the source handoff, not a complete callback port.
    parity_only: bool = true,
};

pub const Contribution = struct {
    flights: [3]Flight,
    dragon_return: [3]Destination,
    castle_landings: [3]CastleLanding,
    upgrades: [2]UpgradeLaunch,
};

fn fragment(raw: []const u8, offset: usize, expected: []const u8) ![]const u8 {
    if (offset > raw.len or raw.len - offset < expected.len) return error.TruncatedTransportFragment;
    const bytes = raw[offset..][0..expected.len];
    if (!std.mem.eql(u8, bytes, expected)) return error.ChangedTransportFragment;
    return bytes;
}

fn checkEntity(arena: std.mem.Allocator, raw: []const u8, index: u8, id: u16, stream: usize) !void {
    const field = @import("region.zig");
    const room = (try field.roomRecord(raw, 0)) orelse return error.MissingTransportRoom;
    const entities = try field.roomEntities(arena, raw, room);
    if (index >= entities.len or entities[index].id != id or entities[index].stream_offsets[2] != stream)
        return error.ChangedTransportEntity;
}

fn destination(arena: std.mem.Allocator, dirs: directories.Directories, region: u8, world: maps.Region, index: u8, room: u8, x: u8, y: u8) !Destination {
    const slots = dirs[region].field_sources;
    if (index >= slots.len) return error.MissingTransportDestination;
    const entry = slots[index] orelse return error.MissingTransportDestination;
    const basename = std.fs.path.stem(entry.path);
    return .{
        .room = try std.fmt.allocPrint(arena, "{s}_room_{d}", .{ try std.ascii.allocLowerString(arena, basename), room }),
        .spawn = .{ .x = @as(u32, x) * nav.package_cell_pixels, .y = @as(u32, y) * nav.package_cell_pixels },
        .retained_entry = try std.fmt.allocPrint(arena, "{s}_point_{d}", .{ world.roomId(), index }),
    };
}

fn pointDestination(arena: std.mem.Allocator, dirs: directories.Directories, region: u8, world: maps.Region, index: u8, kind: u8) !Destination {
    const rows = dirs[region].points;
    if (index >= rows.len or @backingInt(rows[index].kind) != kind) return error.ChangedTransportPoint;
    const point = rows[index];
    return destination(arena, dirs, region, world, index, point.room_number, point.spawn_half_cells.x, point.spawn_half_cells.y);
}

pub fn compile(io: std.Io, arena: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !Contribution {
    const main = try catalog.loadMain(io, arena, image, entries);
    const dirs = try directories.decode(arena, main.body, entries);
    var result: Contribution = undefined;
    const flights = [_]struct { file: []const u8, entity: u8, stream: usize, offset: usize, selector: u8, x: u8, y: u8, landing: u8 }{
        .{ .file = "DATA/09_AREA.F/VF3.BIN", .entity = 1, .stream = 0x47ea4, .offset = 0x47eb5, .selector = 0, .x = 67, .y = 43, .landing = 1 },
        .{ .file = "DATA/09_AREA.F/VF3.BIN", .entity = 3, .stream = 0x47f1c, .offset = 0x47f5d, .selector = 0, .x = 67, .y = 43, .landing = 1 },
        .{ .file = "DATA/09_AREA.F/VF2.BIN", .entity = 1, .stream = 0x3dfb0, .offset = 0x3dfc1, .selector = 1, .x = 14, .y = 60, .landing = 2 },
    };
    for (flights, &result.flights) |spec, *flight| {
        const file = try catalog.findEntry(entries, spec.file);
        const raw = try image.extract(io, arena, file.lba, file.size);
        try checkEntity(arena, raw, spec.entity, 255, spec.stream);
        const bytes = try fragment(raw, spec.offset, &.{ 0x42, 0x0d, 0x4e, spec.selector, 3, 0xfe, spec.x, spec.y, 0xfd });
        flight.* = .{
            .source_file = spec.file,
            .entity = spec.entity,
            .selector = bytes[3],
            .source_camera = .{ .column = bytes[6], .row = bytes[7] },
            .start_cell = .{ .column = @as(u16, bytes[6]) + 10, .row = @as(u16, bytes[7]) + 8 },
            .landing = try pointDestination(arena, dirs, 5, .f, spec.landing, 0),
        };
        if (spec.entity == 1 and spec.selector == 0) {
            try checkEntity(arena, raw, 2, 255, 0x47ec0);
            _ = try fragment(raw, 0x47eef, &.{ 0x3d, 0x17, 0x2f, 4, 0xfb, 0xfc, 0xf9 });
            for ([_]usize{ 0x47ef9, 0x47f05, 0x47f11 }, [_]u8{ 24, 16, 16 }, &result.dragon_return) |offset, point, *home| {
                const tail = try fragment(raw, offset, &.{ 3, 0xfa, 1, point, 0, 16, 43 });
                home.* = try destination(arena, dirs, tail[2], .b, tail[3], tail[4], tail[5], tail[6]);
            }
        }
    }

    for ([_][]const u8{ "VB5I2", "VB5I3", "VB5I4" }, [_]usize{ 0x1446b, 0x1498f, 0x14ad3 }, [_]u8{ 29, 29, 30 }, [_]u8{ 64, 128, 1 }, [_]u8{ 24, 16, 16 }, &result.castle_landings, 0..) |name, offset, byte, mask, point, *row, i| {
        const path = try std.fmt.allocPrint(arena, "DATA/02_AREA.B/{s}.BIN", .{name});
        const file = try catalog.findEntry(entries, path);
        const raw = try image.extract(io, arena, file.lba, file.size);
        try checkEntity(arena, raw, 1, 0, offset - 7);
        const tail = try fragment(raw, offset, &.{ 9, byte, mask, 3, 0xfc, point, 0, 17, 43, 0xfd });
        const index: u8 = @intCast(45 + i);
        const source = dirs[9].field_sources[index] orelse return error.MissingCastleLanding;
        if (!std.mem.eql(u8, source.path, path)) return error.ChangedCastleLanding;
        row.* = .{
            .tier = @intCast(i + 2),
            .boat_point = index,
            .required_clear = .{ .byte = tail[1], .mask = tail[2] },
            .landing = try pointDestination(arena, dirs, 9, .j, index, @intCast(10 + i)),
            .onward = try destination(arena, dirs, 9, .j, tail[5], tail[6], tail[7], tail[8]),
        };
    }
    const upgrades = [_]struct { path: []const u8, entity: u8, stream: usize, offer: usize, tail: usize, start: usize, end: usize, sha: []const u8 }{
        .{ .path = "DATA/02_AREA.B/VB5BG.BIN", .entity = 1, .stream = 0x48de0, .offer = 0x48e22, .tail = 0x48e57, .start = 0x1080, .end = 0x120c, .sha = "71e9c62e80b5ed9078353c9757d82494ab43182a38f8730d4d4c7bb7cc391fb2" },
        .{ .path = "DATA/02_AREA.B/VB5CG.BIN", .entity = 2, .stream = 0x49574, .offer = 0x495b7, .tail = 0x495ec, .start = 0x0bc4, .end = 0x0d50, .sha = "9387fc74f9dcdc461e051f68758c9363b275e422fef6d443b2508150fcaa21dd" },
    };
    for (upgrades, &result.upgrades) |spec, *row| {
        const file = try catalog.findEntry(entries, spec.path);
        const raw = try image.extract(io, arena, file.lba, file.size);
        try checkEntity(arena, raw, spec.entity, 20, spec.stream);
        const overlay = 0x80010000;
        const root = try catalog.toOffset(overlay, try catalog.readU32(raw, 0), raw.len);
        const table = try catalog.readU32(raw, root + 16);
        if (try catalog.vword(raw, overlay, table + 13 * 4) != overlay + spec.start)
            return error.ChangedBoatUpgradeCallback;
        if (raw.len < spec.end or !std.mem.eql(u8, &catalog.sha256Hex(raw[spec.start..spec.end]), spec.sha))
            return error.ChangedBoatUpgradeCallback;
        const offer = try fragment(raw, spec.offer, &.{ 0x2f, 0x82, 0xfc, 0x3d, 3, 32, 0x2f, 2, 0xf8, 9, 231, 32, 9, 199, 1, 0x45, 67, 0x45, 20, 0x4a, 0, 32 });
        const tail = try fragment(raw, spec.tail, &.{ 0x42, 12, 3, 0xfb, 9, 100, 75 });
        row.* = .{
            .source_file = spec.path,
            .entity = spec.entity,
            .requires_character = offer[5],
            .camera = .{ .column = tail[5], .row = tail[6] },
            .upgrade_flag = .{ .byte = offer[10], .mask = offer[11] },
            .sail_flag = .{ .byte = offer[13], .mask = offer[14] },
            .recruits = .{ offer[16], offer[18] },
        };
    }
    return result;
}
