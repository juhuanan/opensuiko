//! Embedded source auto-route sequences and the qualified first Kaku landing.
//! Field events retain ownership of boarding, departure effects and arrival.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const points = @import("world_points.zig");
const items = @import("items.zig");

pub const Direction = enum(u2) { north, east, south, west };
pub const Segment = struct { direction: Direction, count: u8 };
pub const Route = struct { offset: usize, consumed: usize, steps: u16, segments: []const Segment };

const route_count = 5;
const max_segments_and_end = 128;
const vectors = [_][2]i16{ .{ 0, -1 }, .{ 1, 0 }, .{ 0, 1 }, .{ -1, 0 } };
const main_sha = "439a166609dab8cde26249bd7661a835e4d55e79bb37a964761c981524e89d95";
const caller_sha = "cff3f996221e90b6b2571570e8ecda957ed24f4153e438bd255dcf879db0d442";

pub const Landing = struct {
    caller_sha256: []const u8,
    selector: u8,
    start: [2]u16,
    point: [2]u16,
    spawn: [2]u16,
    world_room: []const u8,
    island_room: []const u8,
};

pub const Output = struct {
    routes: [route_count]Route,
    first_crossing: Landing,
};

fn readRoute(arena: std.mem.Allocator, body: []const u8, offset: usize) !Route {
    var list: [max_segments_and_end]Segment = undefined;
    var steps: u16 = 0;
    var cursor = offset;
    for (&list, 0..) |*segment, i| {
        if (cursor >= body.len) return error.TruncatedWorldAutoRoute;
        const direction = body[cursor];
        cursor += 1;
        if (direction == 0xff) return .{
            .offset = offset,
            .consumed = cursor - offset,
            .steps = steps,
            .segments = try arena.dupe(Segment, list[0..i]),
        };
        if (cursor >= body.len) return error.TruncatedWorldAutoRoute;
        const count = body[cursor];
        cursor += 1;
        if (direction >= 4 or count == 0) return error.InvalidWorldRouteSegment;
        segment.* = .{ .direction = @fromBackingInt(@intCast(direction)), .count = count };
        steps += count;
    }
    return error.UnterminatedWorldAutoRoute;
}

pub fn decodeRoutes(arena: std.mem.Allocator, main: []const u8) ![route_count]Route {
    const base = items.main_base;
    for (vectors, 0..) |v, i| {
        const index: u32 = @intCast(i);
        const dx: i16 = @bitCast(try catalog.vhalf(main, base, 0x8016f31c + index * 4));
        const dy: i16 = @bitCast(try catalog.vhalf(main, base, 0x8016f32c + index * 4));
        if (dx != v[0] or dy != v[1]) return error.UnsupportedWorldRouteDirections;
    }
    var routes: [route_count]Route = undefined;
    for (&routes, 0..) |*route, i| {
        const address = try catalog.vword(main, base, 0x8016f2f0 + 4 * @as(u32, @intCast(i)));
        route.* = try readRoute(arena, main, try catalog.toOffset(base, address, main.len));
    }
    return routes;
}

const fragment_offset = 0x2bfc0;
const crossing_fragment = [_]u8{ 0x42, 0x0c, 0x42, 0x14, 0x4e, 4, 3, 0xfb, 9, 119, 75, 0xfd };
const kaku_path = "DATA/02_AREA.B/VB2.BIN";
const island_path = "DATA/02_AREA.B/VB5I0.BIN";

pub fn compile(io: std.Io, arena: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !Output {
    const main = try catalog.loadMain(io, arena, image, entries);
    const kaku = try catalog.findEntry(entries, kaku_path);
    const caller = try image.extract(io, arena, kaku.lba, kaku.size);
    const caller_identity = catalog.sha256Hex(caller);
    if (!std.mem.eql(u8, &caller_identity, caller_sha) or !std.mem.eql(u8, &main.file_sha256, main_sha) or
        caller.len < fragment_offset + crossing_fragment.len)
        return error.UnsupportedWorldRouteSource;
    const actual = caller[fragment_offset..][0..crossing_fragment.len];
    if (!std.mem.eql(u8, actual, &crossing_fragment)) return error.UnsupportedCrossingHandoff;
    const routes = try decodeRoutes(arena, main.body);
    const dirs = try points.decode(arena, main.body, entries);
    const region = actual[8];
    const selector = actual[5];
    const start = [2]u16{ actual[9], actual[10] };
    const island_index = 44;
    const directory = dirs[region];
    if (directory.points.len <= island_index or directory.field_sources.len <= island_index)
        return error.MissingCrossingDestination;
    const point = directory.points[island_index];
    const island = directory.field_sources[island_index] orelse return error.MissingCrossingDestination;
    if (@backingInt(point.kind) != 9 or point.room_number != 0 or !std.mem.eql(u8, island.path, island_path))
        return error.UnsupportedCrossingDestination;
    if (try catalog.vword(main.body, items.main_base, 0x8016f37c + 4 * 9) != 0x80128874 or
        try catalog.vword(main.body, items.main_base, 0x80128898) != 0x30420020)
        return error.UnsupportedCrossingDestination;
    // Check the static route span, not the runtime's motion or timing.
    var end = [2]i32{ start[0], start[1] };
    for (routes[selector].segments) |segment| {
        const vector = vectors[@backingInt(segment.direction)];
        for (&end, vector) |*cell, delta| cell.* += @as(i32, delta) * segment.count;
    }
    if (!std.mem.eql(i32, &end, &.{ 100, 74 }) or
        end[0] < point.camera.column or end[0] > @as(i32, point.camera.column) + 1 or
        end[1] < point.camera.row or end[1] > @as(i32, point.camera.row) + 1)
        return error.InvalidCrossingEndpoint;
    return .{
        .routes = routes,
        .first_crossing = .{
            .world_room = "world_j",
            .island_room = "vb5i0_room_0",
            .caller_sha256 = try arena.dupe(u8, &caller_identity),
            .selector = selector,
            .start = start,
            .point = .{ point.camera.column, point.camera.row },
            .spawn = .{ @as(u16, point.spawn_half_cells.x) * 8, @as(u16, point.spawn_half_cells.y) * 8 },
        },
    };
}

/// Exact existing embedded-source artifact. Its Python producer remains the
/// permanent parity oracle; this does not regenerate unrelated HQ exports.
pub fn emitZig(arena: std.mem.Allocator, output: Output) ![]u8 {
    var buf: std.Io.Writer.Allocating = .init(arena);
    errdefer buf.deinit();
    const writer = &buf.writer;
    try writer.writeAll(
        \\//! Generated by kit/tools/export_scripted_travel.py; see its retained proof.
        \\pub const Direction = enum(u2) { north, east, south, west };
        \\pub const Pair = struct { direction: Direction, count: u8 };
        \\pub const sequences = [_][]const Pair{
        \\
    );
    for (output.routes) |route| {
        try writer.writeAll("    &.{ ");
        for (route.segments, 0..) |segment, i| {
            if (i != 0) try writer.writeAll(", ");
            try writer.print(".{{ .direction = .{s}, .count = {d} }}", .{ @tagName(segment.direction), segment.count });
        }
        try writer.writeAll(" },\n");
    }
    const first = output.first_crossing;
    try writer.print(
        \\}};
        \\pub const first_crossing = .{{
        \\    .world_room = "{s}",
        \\    .island_room = "{s}",
        \\    .caller_sha256 = "{s}",
        \\    .selector = @as(u8, {d}),
        \\    .start = [2]u16{{ {d}, {d} }},
        \\    .point = [2]u16{{ {d}, {d} }},
        \\    .spawn = [2]u16{{ {d}, {d} }},
        \\}};
        \\
    , .{
        first.world_room, first.island_room, first.caller_sha256, first.selector,
        first.start[0],   first.start[1],    first.point[0],      first.point[1],
        first.spawn[0],   first.spawn[1],
    });
    return buf.toOwnedSlice();
}

test "source route segments require direction, nonzero count and terminator" {
    const a = std.testing.allocator;
    try std.testing.expectError(error.InvalidWorldRouteSegment, readRoute(a, &.{ 4, 1, 255 }, 0));
    try std.testing.expectError(error.InvalidWorldRouteSegment, readRoute(a, &.{ 1, 0, 255 }, 0));
    try std.testing.expectError(error.TruncatedWorldAutoRoute, readRoute(a, &.{ 1, 2 }, 0));
    const route = try readRoute(a, &.{ 1, 3, 2, 5, 255, 0 }, 0);
    defer a.free(route.segments);
    try std.testing.expectEqual(5, route.consumed);
    try std.testing.expectEqual(8, route.steps);
}
