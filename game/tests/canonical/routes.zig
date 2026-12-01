const std = @import("std");
const field = @import("field");
const journey = @import("journey");
const canonical_field_input = @import("field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const drainFieldEventCursor = canonical_field_input.drainFieldEventCursor;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkStep = canonical_field_input.walkStep;
const walkTo = canonical_field_input.walkTo;
const interactFacing = canonical_field_input.interactFacing;
const stepToCoord = canonical_field_input.stepToCoord;
const canonical_party = @import("party.zig");
const carriesSharedItem = canonical_party.carriesSharedItem;
const canonical_travel_input = @import("travel_input.zig");
const walkThroughEncounters = canonical_travel_input.walkThroughEncounters;
const finishFieldOrEncountersUntilRoom = canonical_travel_input.finishFieldOrEncountersUntilRoom;
const walkContinuousHop = canonical_travel_input.walkContinuousHop;

pub fn freeRocklandPrisoners(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkTo(allocator, state, "va2_room_0", 8, 232, &.{});
    try std.testing.expectEqualStrings("va2_room_0", currentRoomName(state));
    // The west passage lands inside the stockade. The front door leads to the same room.
    try std.testing.expectEqual(@as(i32, 312), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 128), state.field_state.y);
    try walkTo(allocator, state, null, 232, 80, &.{});
    try interactFacing(state, .up, &.{});
    try std.testing.expect(scenarioBitSet(state, 7, 8));
    try walkTo(allocator, state, "va2_room_3", 320, 120, &.{});
    try walkTo(allocator, state, null, 440, 368, &.{});
    try std.testing.expect(scenarioBitSet(state, 7, 16));
    try walkTo(allocator, state, "va2_room_0", 616, 496, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expect(scenarioBitSet(state, 7, 32));
}

pub fn enterLenankampHideout(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkThroughEncounters(allocator, state, "va3_room_0", 560, 640, &.{}, .retreat);
    try walkTo(allocator, state, null, 360, 240, &.{});
    try stepToCoord(state, .right);
    try stepToCoord(state, .up);
    try std.testing.expectEqualStrings("va3_room_2", currentRoomName(state));
}

pub fn reachTigerwolfInnApproach(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkTo(allocator, state, "va3_room_2", 296, 48, &.{});
    try walkTo(allocator, state, "va3_room_0", 248, 352, &.{});
    try walkTo(allocator, state, "world_a", 608, 640, &.{});
    try walkThroughEncounters(allocator, state, "va8_room_0", 344, 440, &.{}, .retreat);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expect(scenarioBitSet(state, 8, 2));
    try finishFieldOrEncountersUntilRoom(allocator, state, &.{
        .{ .want = "va8_room_1", .x = 352, .y = 56 },
        .{ .want = "va8_room_2", .x = 280, .y = 56 },
        .{ .want = "va8_room_3", .x = 488, .y = 56 },
        .{ .want = "va8_room_4", .x = 184, .y = 56 },
        .{ .want = "va8_room_5", .x = 152, .y = 56 },
    }, .retreat);
}

pub fn exitTigerwolfNorth(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkTo(allocator, state, null, 184, 128, &.{});
    try finishFieldOrEncountersUntilRoom(allocator, state, &.{
        .{ .want = "va8_room_6", .x = 264, .y = 48 },
        .{ .want = "va8_room_7", .x = 280, .y = 56 },
        .{ .want = "va8_room_8", .x = 184, .y = 56 },
        .{ .want = "va8_room_9", .x = 104, .y = 56 },
        .{ .want = "world_a", .x = 152, .y = 56 },
    }, .retreat);
}

pub fn returnTigerwolfSouth(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkThroughEncounters(allocator, state, "va8_room_9", 272, 280, &.{}, .retreat);
    try finishFieldOrEncountersUntilRoom(allocator, state, &.{
        .{ .want = "va8_room_8", .x = 104, .y = 480 },
        .{ .want = "va8_room_7", .x = 168, .y = 320 },
        .{ .want = "va8_room_6", .x = 392, .y = 480 },
        .{ .want = "va8_room_5", .x = 248, .y = 320 },
        .{ .want = "va8_room_4", .x = 104, .y = 320 },
        .{ .want = "va8_room_3", .x = 392, .y = 320 },
        .{ .want = "va8_room_2", .x = 184, .y = 320 },
        .{ .want = "va8_room_1", .x = 520, .y = 320 },
        .{ .want = "va8_room_0", .x = 16, .y = 280 },
        .{ .want = "world_a", .x = 176, .y = 320 },
    }, .prepared);
}

const BoatLeg = struct { direction: field.Direction, cells: u8 };

pub fn sailBoat(state: *journey.State, legs: []const BoatLeg) !void {
    var sailed: usize = 0;
    errdefer std.debug.print("Upgraded voyage after {d} cells, {s} ({d},{d}), {s}\n", .{
        sailed, currentRoomName(state), state.field_state.x, state.field_state.y, if (state.boat_travel != null) "aboard" else "ashore",
    });
    const boat = state.boat_travel orelse return error.BoatNotAboard;
    try std.testing.expect(boat.session.vessel.?.upgraded);
    for (legs) |leg| for (0..leg.cells) |_| {
        try std.testing.expect(state.boat_travel != null);
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = leg.direction } }, .{});
        while (state.field_state.remaining != 0) _ = try state.tickWithFieldEvents(.{}, .{});
        sailed += 1;
    };
}

pub fn sailToranToRegionG(allocator: std.mem.Allocator, state: *journey.State) !void {
    try std.testing.expectEqual(@as(i32, 100 * 8), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 75 * 8), state.field_state.y);

    // Each leg uses ordinary directional input, including the two upgrade-only cells.
    try sailBoat(state, &.{
        .{ .direction = .right, .cells = 3 }, .{ .direction = .up, .cells = 1 },
        .{ .direction = .right, .cells = 1 }, .{ .direction = .up, .cells = 15 },
        .{ .direction = .right, .cells = 2 }, .{ .direction = .up, .cells = 1 },
        .{ .direction = .right, .cells = 1 }, .{ .direction = .up, .cells = 1 },
        .{ .direction = .right, .cells = 1 }, .{ .direction = .up, .cells = 28 },
        .{ .direction = .left, .cells = 44 }, .{ .direction = .up, .cells = 1 },
        .{ .direction = .left, .cells = 1 },  .{ .direction = .up, .cells = 1 },
        .{ .direction = .left, .cells = 1 },  .{ .direction = .up, .cells = 2 },
        .{ .direction = .left, .cells = 3 },  .{ .direction = .up, .cells = 1 },
        .{ .direction = .left, .cells = 1 },  .{ .direction = .up, .cells = 1 },
        .{ .direction = .left, .cells = 8 },  .{ .direction = .up, .cells = 1 },
        .{ .direction = .left, .cells = 1 },  .{ .direction = .up, .cells = 1 },
        .{ .direction = .left, .cells = 1 },  .{ .direction = .up, .cells = 9 },
    });
    try std.testing.expectEqualStrings("vg1_room_0", currentRoomName(state));
    try std.testing.expectEqualStrings("world_j_point_2", state.field_state.worldEntry(state.package).?.id);
    try std.testing.expectEqual(@as(u8, 0), state.combat.progress.story.scenario.?.world_mode);
    try std.testing.expect(state.boat_travel == null);
    try (try journey.Snapshot.capture(state.*)).validate(state.*);
    try walkTo(allocator, state, null, 200, 472, &.{});
}

pub fn receivePrisonPapers(state: *journey.State, step: enum { letter, orders }) !void {
    const expanded = std.mem.eql(u8, currentRoomName(state), "vb5b3_room_0");
    const program: []const u8 = switch (step) {
        .letter => if (expanded) "vb5b3_room_0_e49_interaction" else "vb5a2_room_0_rescue_briefing",
        .orders => if (expanded) "vb5b3_room_0_e50_interaction" else "vb5a2_room_0_prison_orders",
    };
    try walkTo(std.testing.allocator, state, null, 464, 160, &.{});
    if (state.field_event != null) _ = try drainFieldEvent(state, &.{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
    const briefing = state.field_event orelse return error.MissingPrisonBriefing;
    try std.testing.expectEqualStrings(program, briefing.session.instance.?.program_id);
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expect(carriesSharedItem(state, if (step == .letter) "mathiu_s_letter__source_90" else "fake_orders"));
    try std.testing.expect(scenarioBitSet(state, 230, if (step == .letter) 64 else 64 | 128));
}

pub fn inspectNeclordPainting(allocator: std.mem.Allocator, state: *journey.State, x: i32) !void {
    try walkContinuousHop(allocator, state, null, state.field_state.x, 144, &.{});
    try walkContinuousHop(allocator, state, null, x, 144, &.{});
    try walkContinuousHop(allocator, state, null, x, 120, &.{});
    var cursor: usize = 0;
    _ = try walkStep(state, .up, &.{0}, &cursor);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEventCursor(state, &.{0}, &cursor);
    try std.testing.expectEqual(@as(usize, 1), cursor);
}

pub fn solveNeclordPaintings(allocator: std.mem.Allocator, state: *journey.State) !void {
    for ([_]i32{ 344, 272, 408, 192 }, [_]usize{ 206, 221, 206, 206 }, [_]u8{ 128, 1, 64, 8 }) |x, flag, mask| {
        try inspectNeclordPainting(allocator, state, x);
        try std.testing.expect(scenarioBitSet(state, flag, mask));
        try std.testing.expect(!scenarioBitSet(state, 221, 4));
    }
}

pub fn finishDragonFlight(state: *journey.State, destination: []const u8) !void {
    const active = state.auto_travel orelse return error.MissingScriptedFlight;
    try std.testing.expect(active.flight);
    for (0..2000) |_| {
        if (state.auto_travel == null) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    } else return error.ScriptedFlightTimeout;
    try std.testing.expectEqualStrings(destination, currentRoomName(state));
    try std.testing.expectEqual(@as(u8, 0), state.field_state.progress.story.scenario.?.world_mode);
}
