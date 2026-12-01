const std = @import("std");
const field = @import("field");
const journey = @import("journey");
const canonical_combat = @import("combat.zig");
const prepareWithCarriedMedicine = canonical_combat.prepareWithCarriedMedicine;
const finishBattleWith = canonical_combat.finishBattleWith;
const finishBattleWithInput = canonical_combat.finishBattleWithInput;
const finishContinuousBattle = canonical_combat.finishContinuousBattle;
const canonical_field_input = @import("field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const drainFieldEventCursor = canonical_field_input.drainFieldEventCursor;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkTo = canonical_field_input.walkTo;
const interactFacing = canonical_field_input.interactFacing;
const canonical_party = @import("party.zig");
const finishHeadquartersPartySelection = canonical_party.finishHeadquartersPartySelection;

const EncounterResolution = enum { injected, played, prepared, prepared_retreat, retreat };

pub fn walkThroughEncounters(allocator: std.mem.Allocator, state: *journey.State, target_room: ?[]const u8, target_x: i32, target_y: i32, choices: []const u8, encounters: EncounterResolution) !void {
    for (0..32) |_| {
        if (state.mode == .field and state.field_event == null and state.field_state.dialogue == null and state.field_state.rest_ticks == 0 and state.field_state.remaining == 0) switch (encounters) {
            .prepared, .prepared_retreat => {
                try prepareWithCarriedMedicine(state, .mega_medicine);
                try prepareWithCarriedMedicine(state, .medicine);
            },
            else => {},
        };
        const room_ok = if (target_room) |want| std.mem.eql(u8, currentRoomName(state), want) else false;
        const pos_ok = target_room == null and state.field_state.x == target_x and state.field_state.y == target_y;
        try walkTo(allocator, state, target_room, target_x, target_y, if (room_ok or pos_ok) choices else &.{});
        if (state.mode == .battle) {
            switch (encounters) {
                .injected => try finishBattleWith(state, .victory),
                .played => try finishBattleWithInput(state, .free_will),
                .prepared => try finishBattleWithInput(state, .travel),
                .prepared_retreat => try finishBattleWithInput(state, if (!state.combat.canEscape()) .travel else .retreat),
                .retreat => try finishBattleWithInput(state, .retreat),
            }
            continue;
        }
        if (target_room) |want| {
            if (!std.mem.eql(u8, currentRoomName(state), want)) continue;
            if (choices.len > 0 and state.field_event != null) _ = try drainFieldEvent(state, choices);
        } else if (state.field_state.x != target_x or state.field_state.y != target_y) {
            continue;
        }
        return;
    }
    return error.FieldEventTimeout;
}

pub fn finishFieldOrEncountersUntilRoom(allocator: std.mem.Allocator, state: *journey.State, hops: []const struct { want: []const u8, x: i32, y: i32 }, encounters: EncounterResolution) !void {
    for (hops) |hop| {
        errdefer std.debug.print("Route stopped in {s} at ({d},{d}) on the way to {s} via ({d},{d})\n", .{ currentRoomName(state), state.field_state.x, state.field_state.y, hop.want, hop.x, hop.y });
        try walkThroughEncounters(allocator, state, hop.want, hop.x, hop.y, &.{}, encounters);
        try std.testing.expectEqualStrings(hop.want, currentRoomName(state));
    }
}

pub fn drainStoryAndEvents(state: *journey.State, target_room: ?[]const u8, choices: []const u8) !void {
    var cursor: usize = 0;
    for (0..32) |_| {
        if (state.party_selection != null) {
            try finishHeadquartersPartySelection(state, null, null);
            continue;
        }
        if (state.mode == .battle) {
            try finishContinuousBattle(state);
            continue;
        }
        if (state.field_event != null and state.mode == .field) {
            _ = try drainFieldEventCursor(state, choices, &cursor);
            continue;
        }
        if (state.mode != .field) break;
        if (cursor == choices.len) {
            if (target_room == null or std.mem.eql(u8, currentRoomName(state), target_room.?)) break;
        }
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expectEqual(choices.len, cursor);
    if (target_room) |want| try std.testing.expectEqualStrings(want, currentRoomName(state));
}

pub fn walkContinuousHop(allocator: std.mem.Allocator, state: *journey.State, target_room: ?[]const u8, target_x: i32, target_y: i32, choices: []const u8) !void {
    errdefer std.debug.print("Continuous hop failed from {s} ({d},{d}) -> {?s} ({d},{d}) mode={s}\n", .{
        currentRoomName(state), state.field_state.x, state.field_state.y, target_room, target_x, target_y, @tagName(state.mode),
    });
    for (0..64) |_| {
        if (state.party_selection != null) {
            try finishHeadquartersPartySelection(state, null, null);
            continue;
        }
        if (state.mode == .battle) {
            try finishContinuousBattle(state);
            if (state.mode == .field and state.field_event == null and state.field_state.dialogue == null and state.field_state.rest_ticks == 0 and state.field_state.remaining == 0 and state.party_selection == null) {
                const room = currentRoomName(state);
                if (std.mem.startsWith(u8, room, "world_h") or std.mem.startsWith(u8, room, "ve3_room_") or std.mem.startsWith(u8, room, "vf1_room_") or std.mem.startsWith(u8, room, "vf2_room_") or
                    std.mem.startsWith(u8, room, "vh1_room_") or std.mem.startsWith(u8, room, "vs1_room_") or
                    std.mem.startsWith(u8, room, "vad_room_"))
                {
                    try prepareWithCarriedMedicine(state, .mega_medicine);
                }
            }
            continue;
        }
        if (target_room) |want| {
            if (std.mem.eql(u8, currentRoomName(state), want)) {
                if (state.field_event != null and choices.len == 0) {
                    _ = try drainFieldEvent(state, &.{});
                }
                if (state.field_event == null and state.party_selection == null) return;
            }
        } else if (state.field_state.x == target_x and state.field_state.y == target_y and state.field_event == null and state.party_selection == null) {
            return;
        }
        try walkTo(allocator, state, target_room, target_x, target_y, choices);
        if (state.mode == .battle) continue;
        if (state.party_selection != null) {
            try finishHeadquartersPartySelection(state, null, null);
        }
        if (target_room != null or choices.len > 0) {
            try drainStoryAndEvents(state, target_room, &.{});
            return;
        }
    }
    return error.ContinuousNavigationTimeout;
}

pub fn talkToRecruit(allocator: std.mem.Allocator, state: *journey.State, x: i32, y: i32, facing: field.Direction, choices: []const u8, slot: u8) !void {
    errdefer std.debug.print("Recruit slot {d} was not earned on this visit to {s} (castle tier {d})\n", .{
        slot, currentRoomName(state), state.combat.progress.story.scenario.?.castle_tier,
    });
    try walkContinuousHop(allocator, state, null, x, y, &.{});
    try interactFacing(state, facing, choices);
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[slot] & 3);
}
