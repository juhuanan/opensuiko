const std = @import("std");
const field = @import("field");
const journey = @import("journey");
const canonical_field_input = @import("field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const drainFieldEvent = canonical_field_input.drainFieldEvent;

pub fn expectPartyOrder(state: *const journey.State, expected: []const []const u8) !void {
    try std.testing.expectEqual(expected.len, state.combat.progress.party.len);
    for (expected, 0..) |id, idx| {
        try std.testing.expectEqualStrings(id, state.combat.progress.party.at(idx).id);
    }
}

pub fn carriesSharedItem(state: *const journey.State, expected: []const u8) bool {
    for (state.shared_items) |maybe| {
        const item = maybe orelse continue;
        if (std.mem.eql(u8, item, expected)) return true;
    }
    return false;
}

pub fn carriesPartyItem(state: *const journey.State, expected: field.items.Id) bool {
    for (state.combat.progress.party.items()) |member| {
        for (member.inventory.slots[0..member.inventory.count()]) |item| {
            if (item.?.id == expected) return true;
        }
    }
    return false;
}

pub fn finishHeadquartersPartySelection(state: *journey.State, admit: ?[]const u8, forced: ?[]const []const u8) !void {
    errdefer if (state.party_selection) |active| {
        std.debug.print("Headquarters party selector stopped in {s}, action {s}, cursor {d}, party count {d}\n", .{
            @tagName(active.menu.phase), @tagName(active.menu.action), active.menu.cursor, state.combat.partyCount(),
        });
    };
    for (0..2000) |tick| {
        if (state.party_selection != null) break;
        try std.testing.expect(state.field_event != null);
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = (tick & 1) == 0 } }, .{});
    }
    const initial = state.party_selection orelse return error.MissingFieldPartySelectRequest;
    var view: journey.party_selection.View = .{};
    const roster = try view.read(state);
    if (forced) |expected| {
        try std.testing.expectEqual(expected.len, roster.forced.len);
        for (expected, roster.forced) |id, actual| try std.testing.expectEqualStrings(id, actual);
    }
    var choices: [78][]const u8 = undefined;
    const target = if (admit) |id| target: {
        for (initial.menu.list(roster, &choices), 0..) |candidate, i| {
            if (std.mem.eql(u8, candidate, id)) break :target i;
        }
        std.debug.print("Headquarters selector does not offer {s}\n", .{id});
        return error.MissingSelectorCandidate;
    } else null;
    for (0..300) |_| {
        const active = state.party_selection orelse break;
        const controls: journey.party_selection.selector.Controls = switch (active.menu.phase) {
            .main => .{
                .confirm = target != null and state.combat.partyCount() == roster.active.len,
                .cancel = target == null or state.combat.partyCount() > roster.active.len,
            },
            .list => list: {
                const index = target orelse return error.UnexpectedSelectorList;
                if (state.combat.partyCount() > roster.active.len) break :list .{ .cancel = true };
                break :list .{
                    .right = active.menu.cursor / 10 < index / 10,
                    .down = active.menu.cursor / 10 == index / 10 and active.menu.cursor < index,
                    .confirm = active.menu.cursor == index,
                };
            },
            .confirmation, .full => .{ .confirm = true },
            else => .{},
        };
        try state.tickPartySelection(controls);
    }
    try std.testing.expect(state.party_selection == null);
    _ = try drainFieldEvent(state, &.{});
    // Original 1995 Japan (SLPS_000.97) keeps Mathiu's HQ party-menu loop flag
    // (scenario_0044 & 2) set after option 0 ("Add to party") until option 2
    // ("Don't change") is selected.
    if (canonical_field_input.scenarioBitSet(state, 44, 2)) {
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(state, &.{2});
    }
}

pub fn makeRoomForRecruit(state: *journey.State, eject: ?[]const u8) !void {
    var view: journey.party_selection.View = .{};
    const roster = try view.read(state);
    errdefer if (state.party_selection) |active| {
        std.debug.print("Party removal stopped in {s} at {s}, action {s}, active {any}, forced {any}\n", .{
            @tagName(active.menu.phase), currentRoomName(state), @tagName(active.menu.action), roster.active, roster.forced,
        });
    };
    const selected = for (roster.active, 0..) |member, index| {
        if (!roster.ejectable(member)) continue;
        if (eject == null or std.mem.eql(u8, member, eject.?)) break index;
    } else return error.MissingSelectorCandidate;
    for (0..300) |_| {
        const active = state.party_selection orelse break;
        const removed = state.combat.partyCount() < roster.active.len;
        if (!roster.reserve_slot and removed and active.menu.phase == .main) return;
        try state.tickPartySelection(switch (active.menu.phase) {
            .main => .{ .down = !roster.reserve_slot and active.menu.action == .admit, .confirm = !roster.reserve_slot and active.menu.action == .eject },
            .list => controls: {
                try std.testing.expectEqual(.eject, active.menu.action);
                if (removed) break :controls .{ .cancel = true };
                break :controls .{ .down = active.menu.cursor < selected, .confirm = active.menu.cursor == selected };
            },
            .confirmation => .{ .confirm = true },
            else => .{},
        });
    }
    if (!roster.reserve_slot or state.party_selection != null) return error.HeadquartersEjectionTimeout;
    _ = try drainFieldEvent(state, &.{});
}

pub fn trainMember(state: *journey.State, member: usize, target: u8) !void {
    const level = state.combat.characterAt(member).level;
    for (0..target -| level) |step| {
        var rolls: [7]u15 = undefined;
        for (&rolls) |*roll| roll.* = state.combat.roll();
        state.combat.levelUp(member, rolls);
        try std.testing.expectEqual(level + @as(u8, @intCast(step + 1)), state.combat.characterAt(member).level);
    }
}
