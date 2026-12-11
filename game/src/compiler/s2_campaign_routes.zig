//! Conservative static lowering after the caller binds the actual source
//! and target scene and verifies this event is not owned by the S2 VM.
const std = @import("std");
const package = @import("s2_field_package.zig");

pub const Hold = error{ UnsupportedFacingPredicate, RectangleOutOfBounds, SpawnOutOfBounds, SpawnNotWalkable };

/// Native rectangle predicates compare inclusive half-tile coordinates.
/// Static Exit has no trigger-facing gate; a source predicate cannot be
/// translated to an arrival facing. Do not clip, relocate, or repair.
pub fn directRect(warp: anytype, source: package.Room, target: package.Room) Hold!package.Exit {
    if (warp.facing != null) return error.UnsupportedFacingPredicate;
    const x: i32 = @as(i32, warp.min_hx) * 8;
    const y: i32 = @as(i32, warp.min_hy) * 8;
    const end_x = (@as(i32, warp.max_hx) + 1) * 8;
    const end_y = (@as(i32, warp.max_hy) + 1) * 8;
    if (x >= end_x or y >= end_y or end_x > source.width or end_y > source.height)
        return error.RectangleOutOfBounds;
    const sx = @as(i32, warp.spawn_hx) * 8;
    const sy = @as(i32, warp.spawn_hy) * 8;
    if (target.width <= 0 or target.height <= 0 or @mod(target.width, 8) != 0 or @mod(target.height, 8) != 0 or sx >= target.width or sy >= target.height)
        return error.SpawnOutOfBounds;
    const idx: usize = @as(usize, warp.spawn_hy) * @as(usize, @intCast(@divExact(target.width, 8))) + warp.spawn_hx;
    if (idx >= target.walkable.len or target.walkable[idx] != '1') return error.SpawnNotWalkable;
    return .{ .x = x, .y = y, .w = end_x - x, .h = end_y - y, .room = target.id, .spawn_x = sx, .spawn_y = sy, .source_arrival = true };
}

test "static rectangle is exact and never transforms a trigger-facing gate into arrival" {
    const room: package.Room = .{
        .id = "bound",
        .title = "bound",
        .width = 16,
        .height = 16,
        .walkable = "1011",
        .draws = &.{},
        .npcs = &.{},
        .exits = &.{},
        .scenery_atlas = "",
    };
    const Warp = struct { min_hx: u8 = 1, max_hx: u8 = 1, min_hy: u8 = 0, max_hy: u8 = 1, spawn_hx: u8 = 0, spawn_hy: u8 = 1, facing: ?u8 = null };
    const exit = try directRect(Warp{}, room, room);
    try std.testing.expectEqual(@as(i32, 8), exit.x);
    try std.testing.expectEqual(@as(i32, 16), exit.h);
    try std.testing.expectEqual(@as(i32, 8), exit.spawn_y);
    try std.testing.expect(exit.arrival_facing == null);
    try std.testing.expectError(error.UnsupportedFacingPredicate, directRect(Warp{ .facing = 0 }, room, room));
    try std.testing.expectError(error.RectangleOutOfBounds, directRect(Warp{ .max_hx = 2 }, room, room));
    try std.testing.expectError(error.SpawnOutOfBounds, directRect(Warp{ .spawn_hx = 2 }, room, room));
    try std.testing.expectError(error.SpawnNotWalkable, directRect(Warp{ .spawn_hx = 1, .spawn_hy = 0 }, room, room));
}
