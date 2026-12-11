const std = @import("std");
const field = @import("field");
const journey = @import("journey");
const pause_menu = @import("pause_menu");
const canonical_field_input = @import("../canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkStep = canonical_field_input.walkStep;
const walkTo = canonical_field_input.walkTo;
const interactFacing = canonical_field_input.interactFacing;
const canonical_routes = @import("../canonical/routes.zig");
const sailBoat = canonical_routes.sailBoat;
const canonical_travel_input = @import("../canonical/travel_input.zig");
const walkThroughEncounters = canonical_travel_input.walkThroughEncounters;
const finishFieldOrEncountersUntilRoom = canonical_travel_input.finishFieldOrEncountersUntilRoom;
const drainStoryAndEvents = canonical_travel_input.drainStoryAndEvents;
const walkContinuousHop = canonical_travel_input.walkContinuousHop;

pub fn finishHeadquartersPartySelectionFill(state: *journey.State, required: []const u8, preferred: []const []const u8, max_party: usize) !void {
    for (0..2000) |tick| {
        if (state.party_selection != null) break;
        try std.testing.expect(state.field_event != null);
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = (tick & 1) == 0 } }, .{});
    }
    var view: journey.party_selection.View = .{};
    var choices: [78][]const u8 = undefined;
    var required_added = false;
    for (0..1200) |_| {
        const active = state.party_selection orelse break;
        const roster = try view.read(state);
        if (!required_added) {
            for (roster.active) |member| {
                if (std.mem.eql(u8, member, required)) {
                    required_added = true;
                    break;
                }
            }
        }
        const candidates = active.menu.list(roster, &choices);
        const target: ?usize = if (state.combat.partyCount() < max_party and candidates.len > 0) target: {
            if (!required_added) {
                for (candidates, 0..) |candidate, i| {
                    if (std.mem.eql(u8, candidate, required)) break :target i;
                }
                return error.MissingSelectorCandidate;
            }
            for (preferred) |wanted| {
                for (candidates, 0..) |candidate, i| {
                    if (std.mem.eql(u8, candidate, wanted)) break :target i;
                }
            }
            break :target 0;
        } else null;
        const controls: journey.party_selection.selector.Controls = switch (active.menu.phase) {
            .main => .{ .confirm = target != null, .cancel = target == null },
            .list => list: {
                const index = target orelse break :list .{ .cancel = true };
                const cur_col = active.menu.cursor / 10;
                const cur_row = active.menu.cursor % 10;
                const tgt_col = index / 10;
                const tgt_row = index % 10;
                if (cur_col < tgt_col) break :list .{ .right = true };
                if (cur_col > tgt_col) break :list .{ .left = true };
                if (cur_row < tgt_row) break :list .{ .down = true };
                if (cur_row > tgt_row) break :list .{ .up = true };
                break :list .{ .confirm = true };
            },
            .confirmation, .full => .{ .confirm = true },
            else => .{},
        };
        try state.tickPartySelection(controls);
    }
    try std.testing.expect(state.party_selection == null);
    try std.testing.expect(required_added);
    _ = try drainFieldEvent(state, &.{});
    // Original 1995 Japan (SLPS_000.97) keeps Mathiu's HQ party-menu loop flag
    // (scenario_0044 & 2) set after option 0 ("Add to party") until option 2
    // ("Don't change") is selected.
    if (canonical_field_input.scenarioBitSet(state, 44, 2)) {
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(state, &.{2});
    }
}

pub fn walkToScriptedBattle(allocator: std.mem.Allocator, state: *journey.State, approach_x: i32, approach_y: i32, trigger_x: i32, trigger_y: i32, choices: []const u8, battle_id: []const u8) !void {
    try walkThroughEncounters(allocator, state, null, approach_x, approach_y, &.{}, .played);
    try walkTo(allocator, state, null, trigger_x, trigger_y, choices);
    try std.testing.expectEqual(journey.Mode.battle, state.mode);
    try std.testing.expectEqualStrings(battle_id, state.combat.content.encounters[state.combat.encounter].id);
}

pub fn crossKakuToToran(allocator: std.mem.Allocator, state: *journey.State, dock: ?[]const u8) !void {
    errdefer if (state.field_state.progress.story.scenario) |story| {
        var recruited: usize = 0;
        for (story.recruit_flags) |flags| recruited += @intFromBool(flags & 3 != 0);
        std.debug.print("Toran approach at {s}, castle tier {d}, {d} recruits, story {x}/{x}, Garan {x}\n", .{
            currentRoomName(state), story.castle_tier, recruited, story.scenario[15], story.scenario[29], story.scenario[230],
        });
    };
    try walkTo(allocator, state, null, 152, 552, &.{});
    var ferry_choice: usize = 0;
    _ = try walkStep(state, .right, &.{0}, &ferry_choice);
    try std.testing.expectEqual(@as(usize, 1), ferry_choice);
    try std.testing.expectEqualStrings("world_j", currentRoomName(state));
    try std.testing.expect(state.boat_travel != null);
    for (0..340) |_| {
        if (state.field_state.x == 100 * 8) break;
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .left } }, .{});
    }
    try std.testing.expectEqual(@as(i32, 100 * 8), state.field_state.x);
    for (0..32) |_| {
        if (state.boat_travel == null) break;
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
    }
    try std.testing.expect(state.boat_travel == null);
    const docks = [_][]const u8{ "vb5ag_room_0", "vb5bg_room_0", "vb5cg_room_0" };
    const tier = state.field_state.progress.story.scenario.?.castle_tier;
    const destination = dock orelse docks[@min(tier -| 1, 2)];
    const arrival = currentRoomName(state);
    for ([_][]const u8{ "vb5i2_room_0", "vb5i3_room_0", "vb5i4_room_0" }) |upgrade| {
        if (!std.mem.eql(u8, arrival, upgrade)) continue;
        try drainStoryAndEvents(state, destination, &.{});
        break;
    }
    try std.testing.expectEqualStrings(destination, currentRoomName(state));
}

pub fn walkFromToranDockToCouncil(allocator: std.mem.Allocator, state: *journey.State) !void {
    if (std.mem.eql(u8, currentRoomName(state), "vb5cg_room_0")) {
        try walkToExpandedCouncilStairs(allocator, state);
        try walkContinuousHop(allocator, state, "vb5c4_room_0", 248, 224, &.{});
        return;
    }
    if (std.mem.eql(u8, currentRoomName(state), "vb5bg_room_0")) {
        try walkTo(allocator, state, null, 128, 168, &.{});
        if (std.mem.eql(u8, currentRoomName(state), "vb5b4_room_3")) {
            try finishFieldOrEncountersUntilRoom(allocator, state, &.{
                .{ .want = "vb5b4_room_1", .x = 360, .y = 272 },
                .{ .want = "vb5b4_room_0", .x = 360, .y = 128 },
                .{ .want = "vb5b4_room_2", .x = 216, .y = 56 },
                .{ .want = "vb5b3_room_0", .x = 136, .y = 224 },
            }, .retreat);
            return;
        }
        try std.testing.expectEqualStrings("vb5bg_room_1", currentRoomName(state));
        try finishFieldOrEncountersUntilRoom(allocator, state, &.{
            .{ .want = "vb5bg_room_7", .x = 328, .y = 328 },
            .{ .want = "vb5b1_room_0", .x = 248, .y = 224 },
            .{ .want = "vb5b1_room_6", .x = 216, .y = 56 },
            .{ .want = "vb5b2_room_0", .x = 248, .y = 224 },
            .{ .want = "vb5b2_room_4", .x = 312, .y = 56 },
            .{ .want = "vb5b3_room_0", .x = 248, .y = 224 },
        }, .retreat);
        return;
    }
    try walkTo(allocator, state, "vb5ag_room_1", 128, 168, &.{});
    try walkTo(allocator, state, "vb5ag_room_7", 328, 328, &.{});
    try walkTo(allocator, state, "vb5a1_room_0", 248, 224, &.{});
    try walkTo(allocator, state, "vb5a1_room_6", 248, 56, &.{});
    try walkTo(allocator, state, "vb5a2_room_0", 248, 224, &.{});
}

fn walkToExpandedCouncilStairs(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb5cg_room_1", .x = 128, .y = 168, .choices = &.{} },
        .{ .want = "vb5cg_room_7", .x = 328, .y = 328, .choices = &.{} },
        .{ .want = "vb5c1_room_0", .x = 248, .y = 224, .choices = &.{} },
        .{ .want = "vb5c1_room_6", .x = 232, .y = 56, .choices = &.{} },
        .{ .want = "vb5c2_room_0", .x = 248, .y = 224, .choices = &.{} },
        .{ .want = "vb5c2_room_4", .x = 312, .y = 56, .choices = &.{} },
        .{ .want = "vb5c3_room_0", .x = 248, .y = 224, .choices = &.{} },
        .{ .want = "vb5c3_room_3", .x = 248, .y = 56, .choices = &.{} },
    });
}

pub fn walkFromExpandedCouncilToDock(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb5c4_room_2", .x = 184, .y = 56, .choices = &.{} },
        .{ .want = "vb5c3_room_0", .x = 136, .y = 224, .choices = &.{} },
        .{ .want = "vb5c3_room_2", .x = 376, .y = 56, .choices = &.{} },
        .{ .want = "vb5c2_room_0", .x = 136, .y = 224, .choices = &.{} },
        // Cross the hallway below Sergei’s elevator before walking up to the stairs.
        .{ .want = null, .x = 184, .y = 80, .choices = &.{} },
        .{ .want = "vb5c2_room_3", .x = 184, .y = 56, .choices = &.{} },
        .{ .want = "vb5c1_room_0", .x = 136, .y = 224, .choices = &.{} },
        .{ .want = "vb5c1_room_7", .x = 344, .y = 56, .choices = &.{} },
        .{ .want = "vb5cg_room_1", .x = 136, .y = 224, .choices = &.{} },
        .{ .want = "vb5cg_room_0", .x = 192, .y = 616, .choices = &.{} },
    });
}

pub fn walkFromRegionDToKaku(allocator: std.mem.Allocator, state: *journey.State) !void {
    try finishFieldOrEncountersUntilRoom(allocator, state, &.{
        .{ .want = "vb4_room_0", .x = 1128, .y = 496 },
        .{ .want = "world_b", .x = 600, .y = 328 },
        .{ .want = "vb2_room_0", .x = 648, .y = 328 },
    }, .retreat);
}

pub fn crossRegionDToToran(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkFromRegionDToKaku(allocator, state);
    try crossKakuToToran(allocator, state, null);
}

pub fn restInKaku(allocator: std.mem.Allocator, state: *journey.State) !void {
    errdefer std.debug.print("restInKaku failed: money={d}, party={d}, hero_hp={d}\n", .{ state.combat.progress.money, state.combat.partyCount(), state.combat.progress.party.at(0).hp });
    try walkTo(allocator, state, "vb2_room_3", 464, 128, &.{});
    try walkTo(allocator, state, null, 248, 128, &.{});
    try interactFacing(state, .up, &.{0});
    for (state.combat.progress.party.items()) |member| try std.testing.expectEqual(member.max_hp, member.hp);
    try walkTo(allocator, state, "vb2_room_0", 248, 240, &.{});
}

pub fn crossToranToRegionD(allocator: std.mem.Allocator, state: *journey.State) !void {
    try crossToranToKaku(allocator, state);
    try restInKaku(allocator, state);
    try finishFieldOrEncountersUntilRoom(allocator, state, &.{
        .{ .want = "world_b", .x = 280, .y = 48 },
        .{ .want = "vb4_room_0", .x = 256, .y = 568 },
        .{ .want = "world_d", .x = 128, .y = 328 },
    }, .retreat);
}

pub fn crossToranToKaku(allocator: std.mem.Allocator, state: *journey.State) !void {
    const departure = currentRoomName(state);
    if (std.mem.eql(u8, departure, "vb5c4_room_0")) {
        try walkFromExpandedCouncilToDock(allocator, state);
    } else if (std.mem.eql(u8, departure, "vb5b3_room_0")) {
        try finishFieldOrEncountersUntilRoom(allocator, state, &.{
            .{ .want = "vb5b3_room_2", .x = 328, .y = 56 },
            .{ .want = "vb5b2_room_0", .x = 136, .y = 224 },
            .{ .want = "vb5b2_room_3", .x = 184, .y = 56 },
            .{ .want = "vb5b1_room_0", .x = 136, .y = 224 },
            .{ .want = "vb5b1_room_7", .x = 344, .y = 56 },
            .{ .want = "vb5bg_room_1", .x = 136, .y = 224 },
            .{ .want = "vb5bg_room_0", .x = 192, .y = 616 },
        }, .retreat);
    } else if (!std.mem.eql(u8, departure, "vb5cg_room_0")) {
        try walkTo(allocator, state, "vb5a2_room_3", 184, 56, &.{});
        try walkTo(allocator, state, "vb5a1_room_0", 136, 224, &.{});
        try walkTo(allocator, state, "vb5a1_room_7", 344, 56, &.{});
        try walkTo(allocator, state, "vb5ag_room_1", 136, 224, &.{});
        try walkTo(allocator, state, "vb5ag_room_0", 192, 616, &.{});
    }
    try walkTo(allocator, state, "world_j", 224, 344, &.{0});
    try sailToKaku(state);
}

fn sailToKaku(state: *journey.State) !void {
    try std.testing.expect(state.boat_travel != null);
    for (0..320) |_| {
        if (state.field_state.x == 118 * 8) break;
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
    }
    try std.testing.expectEqual(@as(i32, 118 * 8), state.field_state.x);
    for (0..32) |_| {
        if (state.boat_travel == null) break;
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
    }
    try std.testing.expectEqualStrings("vb2_room_0", currentRoomName(state));
    try std.testing.expect(state.boat_travel == null);
}

pub fn restInNorthernSwallowPass(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkTo(allocator, state, "vg1_room_5", 248, 120, &.{});
    try walkTo(allocator, state, null, 48, 192, &.{});
    try interactFacing(state, .up, &.{0});
    for (state.combat.progress.party.items()) |member| try std.testing.expectEqual(member.max_hp, member.hp);
    try walkTo(allocator, state, "vg1_room_0", 184, 336, &.{});
}

pub fn sailKirovToToran(state: *journey.State) !void {
    var harbor_choice: usize = 0;
    _ = try walkStep(state, .right, &.{0}, &harbor_choice);
    try std.testing.expectEqual(@as(usize, 1), harbor_choice);
    try std.testing.expectEqualStrings("world_j", currentRoomName(state));
    try std.testing.expectEqual(@as(i32, 47 * 8), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 13 * 8), state.field_state.y);
    try sailBoat(state, &.{
        .{ .direction = .down, .cells = 5 },  .{ .direction = .right, .cells = 1 },
        .{ .direction = .down, .cells = 3 },  .{ .direction = .right, .cells = 1 },
        .{ .direction = .down, .cells = 7 },  .{ .direction = .right, .cells = 1 },
        .{ .direction = .down, .cells = 20 }, .{ .direction = .right, .cells = 54 },
        .{ .direction = .down, .cells = 1 },  .{ .direction = .right, .cells = 1 },
        .{ .direction = .down, .cells = 1 },  .{ .direction = .right, .cells = 1 },
        .{ .direction = .down, .cells = 4 },  .{ .direction = .right, .cells = 1 },
        .{ .direction = .down, .cells = 1 },  .{ .direction = .right, .cells = 1 },
        .{ .direction = .down, .cells = 20 }, .{ .direction = .left, .cells = 8 },
        .{ .direction = .up, .cells = 1 },
    });
}

fn isProtectedCampaignItem(id: field.items.Id) bool {
    return switch (id) {
        .medicine, .mega_medicine, .sacrificial_buddha, .blinking_mirror, .escape_talisman, .sugar, .yardstick, .salt, .soy_sauce, .soap, .red_flower_seeds, .blue_flower_seeds, .yellow_flower_seeds, .toe_shoes, .opal, .nameless_urn, .sound_crystal, .window_crystal, .war_scroll => true,
        else => false,
    };
}

pub fn sellExcessDropsAtShop(state: *journey.State, member: usize, target_max_count: usize, sell_medicine: bool) !void {
    try std.testing.expectEqual(.shop, state.menu.phase);
    if (state.combat.progress.party.at(member).inventory.count() <= target_max_count) return;
    const confirm: pause_menu.Input = .{ .field = .{ .action = true } };
    const cancel: pause_menu.Input = .{ .field = .{ .cancel = true } };
    var tried_mask: u16 = 0;
    for (0..18) |_| {
        if (state.combat.progress.party.at(member).inventory.count() <= target_max_count) break;
        const slots_len = state.combat.progress.party.at(member).inventory.count();
        if (slots_len == 0) break;
        const wanted = for (0..slots_len) |i| {
            const bit = @as(u16, 1) << @intCast(i);
            if ((tried_mask & bit) != 0) continue;
            const item = state.combat.progress.party.at(member).inventory.slots[i] orelse continue;
            const surplus_medicine = sell_medicine and (item.id == .medicine or item.id == .mega_medicine);
            if ((isProtectedCampaignItem(item.id) and !surplus_medicine) or state.combat.itemEquipped(member, i)) {
                tried_mask |= bit;
                continue;
            }
            break i;
        } else break;
        if (state.menu.phase == .shop) {
            while (state.menu.shop_choice != 1) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
            _ = try state.tickWithFieldEvents(confirm, .{});
        }
        try std.testing.expectEqual(.sell_items, state.menu.phase);
        while (state.menu.member != member) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        while (state.menu.slot != wanted) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        if (state.menu.phase == .confirm_sell) {
            _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
            _ = try state.tickWithFieldEvents(confirm, .{});
            if (state.menu.phase == .shop_notice) _ = try state.tickWithFieldEvents(confirm, .{});
            tried_mask = 0;
        } else {
            if (state.menu.phase == .shop_notice) _ = try state.tickWithFieldEvents(confirm, .{});
            tried_mask |= @as(u16, 1) << @intCast(wanted);
        }
    }
    if (state.menu.phase == .sell_items) _ = try state.tickWithFieldEvents(cancel, .{});
    try std.testing.expectEqual(.shop, state.menu.phase);
    while (state.menu.shop_choice != 0) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .up } }, .{});
}

pub const ContinuousHop = struct { want: ?[]const u8, x: i32, y: i32, choices: []const u8 };

pub fn walkContinuousRoute(allocator: std.mem.Allocator, state: *journey.State, hops: []const ContinuousHop) !void {
    for (hops) |hop| {
        try walkContinuousHop(allocator, state, hop.want, hop.x, hop.y, hop.choices);
    }
}

pub fn walkToNeclordTowerEntry(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve3_room_2", .x = 248, .y = 56, .choices = &.{} },
        .{ .want = "ve3_room_4", .x = 280, .y = 56, .choices = &.{} },
        .{ .want = "ve3_room_3", .x = 184, .y = 184, .choices = &.{} },
        .{ .want = "ve3_room_5", .x = 248, .y = 376, .choices = &.{} },
        .{ .want = null, .x = 192, .y = 120, .choices = &.{} },
    });
}

pub fn walkToNeclordTowerTop(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve3_room_9", .x = 192, .y = 80, .choices = &.{} },
        .{ .want = "ve3_room_10", .x = 152, .y = 80, .choices = &.{} },
        .{ .want = "ve3_room_27", .x = 776, .y = 184, .choices = &.{} },
        .{ .want = "ve3_room_11", .x = 152, .y = 200, .choices = &.{} },
        .{ .want = "ve3_room_14", .x = 208, .y = 312, .choices = &.{} },
        .{ .want = "ve3_room_11", .x = 152, .y = 80, .choices = &.{} },
        .{ .want = "ve3_room_15", .x = 88, .y = 96, .choices = &.{} },
        .{ .want = "ve3_room_20", .x = 744, .y = 72, .choices = &.{} },
        .{ .want = "ve3_room_21", .x = 152, .y = 96, .choices = &.{} },
        .{ .want = "ve3_room_22", .x = 208, .y = 176, .choices = &.{} },
        .{ .want = "ve3_room_15", .x = 152, .y = 192, .choices = &.{} },
        .{ .want = "ve3_room_23", .x = 408, .y = 368, .choices = &.{} },
    });
}

pub fn walkOutOfNeclordTower(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve3_room_15", .x = 312, .y = 512, .choices = &.{} },
        .{ .want = "ve3_room_22", .x = 48, .y = 72, .choices = &.{} },
        .{ .want = "ve3_room_21", .x = 152, .y = 96, .choices = &.{} },
        .{ .want = "ve3_room_20", .x = 752, .y = 176, .choices = &.{} },
        .{ .want = "ve3_room_15", .x = 152, .y = 192, .choices = &.{} },
        .{ .want = "ve3_room_11", .x = 416, .y = 136, .choices = &.{} },
        .{ .want = "ve3_room_14", .x = 184, .y = 152, .choices = &.{} },
        .{ .want = "ve3_room_11", .x = 152, .y = 272, .choices = &.{} },
        .{ .want = "ve3_room_27", .x = 424, .y = 184, .choices = &.{} },
        .{ .want = "ve3_room_10", .x = 152, .y = 80, .choices = &.{} },
        .{ .want = "ve3_room_9", .x = 184, .y = 184, .choices = &.{} },
        .{ .want = "ve3_room_5", .x = 152, .y = 224, .choices = &.{} },
        .{ .want = "ve3_room_3", .x = 184, .y = 328, .choices = &.{} },
        .{ .want = "ve3_room_4", .x = 88, .y = 64, .choices = &.{} },
        .{ .want = "ve3_room_2", .x = 776, .y = 184, .choices = &.{} },
        .{ .want = "ve3_room_1", .x = 120, .y = 136, .choices = &.{} },
        .{ .want = "ve6_room_0", .x = 248, .y = 480, .choices = &.{} },
    });
}
