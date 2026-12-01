const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const pause_menu = @import("pause_menu");
const canonical_field_input = @import("canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const setScenarioBit = canonical_field_input.setScenarioBit;
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const ExpectedLine = canonical_field_input.ExpectedLine;
const drainFieldEventObserving = canonical_field_input.drainFieldEventObserving;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkTo = canonical_field_input.walkTo;
const interactFacing = canonical_field_input.interactFacing;
const enterCallbackRoom = canonical_field_input.enterCallbackRoom;
const canonical_harness = @import("canonical/harness.zig");
const CanonicalHarness = canonical_harness.CanonicalHarness;
const canonical_party = @import("canonical/party.zig");
const expectPartyOrder = canonical_party.expectPartyOrder;
const carriesSharedItem = canonical_party.carriesSharedItem;
const carriesPartyItem = canonical_party.carriesPartyItem;
const makeRoomForRecruit = canonical_party.makeRoomForRecruit;
const trainMember = canonical_party.trainMember;
const canonical_travel_input = @import("canonical/travel_input.zig");
const drainStoryAndEvents = canonical_travel_input.drainStoryAndEvents;
const walkContinuousHop = canonical_travel_input.walkContinuousHop;
const talkToRecruit = canonical_travel_input.talkToRecruit;

test "canonical recruitment hand-in consumes the opal and recruits Esmeralda" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();
    state.combat.progress.story.scenario.?.castle_tier = 2;
    state.field_state.progress = state.combat.progress;
    setScenarioBit(&state, 161, 1);
    state.field_state.enterRoom(state.package.roomIndex("vd1_room_7").?, .{ .x = 336, .y = 144 });
    state.enterEncounterRoom();

    const interact: pause_menu.Input = .{ .field = .{ .action = true, .direction = .up } };
    _ = try state.tickWithFieldEvents(interact, .{});
    const fallback = state.field_event orelse return error.MissingRecruitmentDialogue;
    try std.testing.expectEqualStrings("vd1_room_7_e01_interaction", fallback.session.instance.?.program_id);
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(state.field_state.progress.story.scenario.?.recruit_flags[57] & 1 == 0);

    state.shared_items = try state.bindSharedItems(.{ "opal", null, null, null, null, null, null });
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try state.tickWithFieldEvents(interact, .{});
    const owner = state.field_event orelse return error.MissingRecruitmentHandIn;
    try std.testing.expectEqualStrings("vd1_room_7_e00_interaction", owner.session.instance.?.program_id);
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(!carriesSharedItem(&state, "opal"));
    try std.testing.expect(state.field_state.progress.story.scenario.?.recruit_flags[57] & 1 != 0);

    var bag_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var bag_state = try harness.newState(&bag_members);
    defer bag_state.deinitActiveModes();
    bag_state.combat.progress.story.scenario.?.castle_tier = 2;
    const bag = &bag_state.combat.progress.party.at(0).inventory;
    const opal_slot = bag.count();
    try std.testing.expect(try bag.receive(.opal));
    try std.testing.expect(try bag.receive(.medicine));
    bag_state.field_state.progress = bag_state.combat.progress;
    setScenarioBit(&bag_state, 161, 1);
    bag_state.field_state.enterRoom(bag_state.package.roomIndex("vd1_room_7").?, .{ .x = 336, .y = 144 });
    bag_state.enterEncounterRoom();
    _ = try bag_state.tickWithFieldEvents(interact, .{});
    const bag_owner = bag_state.field_event orelse return error.MissingRecruitmentHandIn;
    try std.testing.expectEqualStrings("vd1_room_7_e00_interaction", bag_owner.session.instance.?.program_id);
    _ = try drainFieldEvent(&bag_state, &.{});
    try std.testing.expectEqual(opal_slot + 1, bag.count());
    try std.testing.expectEqual(.medicine, bag.slots[opal_slot].?.id);
    try std.testing.expect(bag_state.field_state.progress.story.scenario.?.recruit_flags[57] & 1 != 0);
}

test "canonical Pannu Yakuta recruits Valeria at the hero's level plus two advances" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    for ([_]bool{ false, true }) |full| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        if (full) for ([_][]const u8{ "pahn", "cleo", "gremio", "viktor", "camille" }) |member| {
            try state.joinPartyMember(state.party_catalog.?, state.party_bindings, member);
        };
        const expected_level = state.combat.characterAt(0).level + 3; // Valeria starts at level one.
        setScenarioBit(&state, 18, 4);
        state.field_state.enterRoom(state.package.roomIndex("vc4_room_0").?, .{ .x = 248, .y = 464 });
        state.field_state.setWorldEntry(state.package, "world_c_point_3");
        state.enterEncounterRoom();

        _ = try state.tickWithFieldEvents(.{}, .{});
        const owner = state.field_event orelse return error.MissingValeriaRecruitment;
        try std.testing.expectEqualStrings("vc4_room_0_e05_ordinary", owner.session.instance.?.program_id);
        _ = try drainFieldEvent(&state, &.{});
        try std.testing.expectEqualStrings("world_c", currentRoomName(&state));
        try std.testing.expect(state.field_state.progress.story.scenario.?.recruit_flags[36] & 1 != 0);
        try std.testing.expect(std.mem.indexOfScalar(u8, &state.field_state.auxiliary_party.?, 36) != null);
        if (full) {
            for (state.roster.reserves) |entry| {
                const owned = state.combat.reserveMember(entry orelse continue).owned;
                if (!std.mem.eql(u8, owned.member.id, "valeria")) continue;
                try std.testing.expectEqual(expected_level, owned.level);
                break;
            } else return error.MissingValeriaReserve;
        } else {
            try expectPartyOrder(&state, &.{ "hero", "valeria" });
            try std.testing.expectEqual(expected_level, state.combat.characterAt(1).level);
        }
    }
}

test "canonical recruitment counts living recruits for Quincy's offer" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    for ([_]bool{ false, true }) |pahn_alive| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        const story = &state.combat.progress.story.scenario.?;
        story.castle_tier = 2;
        @memset(story.recruit_flags[0..81], 1);
        story.recruit_flags[68] = 0;
        if (!pahn_alive) story.recruit_flags[6] = 2;
        state.field_state.progress = state.combat.progress;
        state.field_state.enterRoom(state.package.roomIndex("vb4_room_0").?, .{ .x = 184, .y = 152 });
        state.enterEncounterRoom();

        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
        const owner = state.field_event orelse return error.MissingRecruitmentDialogue;
        try std.testing.expectEqualStrings(if (pahn_alive) "vb4_room_0_e12_interaction" else "vb4_room_0_e13_interaction", owner.session.instance.?.program_id);
        _ = try drainFieldEvent(&state, &.{0});
        try std.testing.expect((state.field_state.progress.story.scenario.?.recruit_flags[68] & 1 != 0) == pahn_alive);
    }
}

test "canonical smith recruitment earns the four prerequisite recruits" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();

    // Stage the relevant chapter and room entries with an empty recruit roster.
    state.combat.progress.story.scenario.?.castle_tier = 2;
    state.field_state.progress = state.combat.progress;
    setScenarioBit(&state, 200, 1);
    const recruits = [_]struct { room: []const u8, spawn: field.Point, facing: ?field.Direction, recruit: u8 }{
        .{ .room = "vb6_room_10", .spawn = .{ .x = 184, .y = 120 }, .facing = .up, .recruit = 70 },
        .{ .room = "vc2_room_5", .spawn = .{ .x = 232, .y = 168 }, .facing = .down, .recruit = 69 },
        .{ .room = "vg1_room_0", .spawn = .{ .x = 336, .y = 464 }, .facing = null, .recruit = 5 },
        .{ .room = "ve1_room_4", .spawn = .{ .x = 120, .y = 192 }, .facing = .left, .recruit = 72 },
    };
    for (recruits[0..3]) |step| {
        try std.testing.expectEqual(@as(u8, 0), state.combat.progress.story.scenario.?.recruit_flags[step.recruit] & 3);
        state.field_state.enterRoom(state.package.roomIndex(step.room).?, step.spawn);
        state.enterEncounterRoom();
        if (step.facing) |facing| {
            try interactFacing(&state, facing, &.{0});
        } else {
            _ = try state.tickWithFieldEvents(.{}, .{});
            _ = try drainFieldEvent(&state, &.{});
        }
        try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[step.recruit] & 3);
    }

    // Before Moose joins and below Castle Tier 4, Mace declines via e02 and e01 respectively.
    state.field_state.enterRoom(state.package.roomIndex("vf2_room_6").?, .{ .x = 40, .y = 96 });
    state.enterEncounterRoom();
    try walkTo(allocator, &state, "vf4_room_1", 88, 104, &.{});
    try std.testing.expectEqualStrings("vf4_room_1", currentRoomName(&state));
    try walkTo(allocator, &state, null, 136, 96, &.{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
    try std.testing.expectEqualStrings("vf4_room_1_e02_interaction", state.field_event.?.session.instance.?.program_id);
    _ = try drainFieldEvent(&state, &.{0});
    try std.testing.expectEqual(@as(u8, 0), state.combat.progress.story.scenario.?.recruit_flags[71] & 3);

    state.combat.progress.story.scenario.?.castle_tier = 4;
    state.field_state.progress = state.combat.progress;
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
    try std.testing.expectEqualStrings("vf4_room_1_e01_interaction", state.field_event.?.session.instance.?.program_id);
    _ = try drainFieldEvent(&state, &.{0});
    try std.testing.expectEqual(@as(u8, 0), state.combat.progress.story.scenario.?.recruit_flags[71] & 3);
    try walkTo(allocator, &state, "vf2_room_6", 152, 224, &.{});
    try std.testing.expectEqualStrings("vf2_room_6", currentRoomName(&state));

    state.combat.progress.story.scenario.?.castle_tier = 2;
    state.field_state.progress = state.combat.progress;
    {
        const step = recruits[3];
        try std.testing.expectEqual(@as(u8, 0), state.combat.progress.story.scenario.?.recruit_flags[step.recruit] & 3);
        state.field_state.enterRoom(state.package.roomIndex(step.room).?, step.spawn);
        state.enterEncounterRoom();
        try interactFacing(&state, step.facing.?, &.{0});
        try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[step.recruit] & 3);
    }
    try expectPartyOrder(&state, &.{ "hero", "maas", "meese", "mose", "ronnie", "moose" });

    state.combat.progress.story.scenario.?.castle_tier = 4;
    state.field_state.progress = state.combat.progress;
    state.field_state.enterRoom(state.package.roomIndex("vf2_room_6").?, .{ .x = 40, .y = 96 });
    state.enterEncounterRoom();
    try walkTo(allocator, &state, "vf4_room_1", 88, 104, &.{});
    try walkTo(allocator, &state, null, 136, 96, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[71] & 3);
    const mace_reserved = for (state.roster.reserves) |reserve| {
        if (reserve != null and std.mem.eql(u8, state.combat.progress.party.backing()[reserve.?].id, "mace")) break true;
    } else false;
    try std.testing.expect(mace_reserved);
    try walkTo(allocator, &state, "vf2_room_6", 152, 224, &.{});
    try std.testing.expectEqualStrings("vf2_room_6", currentRoomName(&state));
    try std.testing.expectEqual(state.combat.progress.story.scenario.?.recruit_flags, state.field_state.progress.story.scenario.?.recruit_flags);
}

test "canonical Gremio revival requires 107 living recruits" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    for ([_]bool{ false, true }) |pahn_survived| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        const story = &state.combat.progress.story.scenario.?;
        // This fixture isolates the revival scene at the roster threshold.
        story.castle_tier = 4;
        story.recruit_flags = @splat(1);
        story.recruit_flags[2] = 2;
        story.recruit_flags[6] = if (pahn_survived) 1 else 0x42;
        story.scenario[34] = if (pahn_survived) 1 else 2;
        state.field_state.progress = state.combat.progress;
        setScenarioBit(&state, 32, 16);
        try std.testing.expectEqual(@as(u8, if (pahn_survived) 107 else 106), story.recruitCount());
        state.field_state.enterRoom(state.package.roomIndex("vb5c4_room_8").?, .{ .x = 472, .y = 80 });
        state.enterEncounterRoom();

        _ = try state.tickWithFieldEvents(.{}, .{});
        const owner = state.field_event orelse return error.MissingRevivalScene;
        try std.testing.expectEqualStrings(if (pahn_survived) "vb5c4_room_8_e07_ordinary" else "vb5c4_room_8_e08_ordinary", owner.session.instance.?.program_id);
        _ = try drainFieldEvent(&state, &.{});
        try std.testing.expectEqualStrings("vb5cc_room_3", currentRoomName(&state));
        try std.testing.expect(scenarioBitSet(&state, 32, 32));
        const result = state.combat.progress.story.scenario.?;
        try std.testing.expectEqual(@as(u8, if (pahn_survived) 1 else 2), result.recruit_flags[2]);
        try std.testing.expectEqual(@as(u8, if (pahn_survived) 1 else 0x42), result.recruit_flags[6]);
        try std.testing.expectEqual(@as(u8, if (pahn_survived) 108 else 106), result.recruitCount());
        try std.testing.expectEqual(result.recruit_flags, state.field_state.progress.story.scenario.?.recruit_flags);
    }
}

test "canonical field recruitments charge Fu Su Lu and train both Kobold Village reserves" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    const Case = struct { balance: u32, replies: []const u8, paid: bool = false };
    for ([_]Case{
        .{ .balance = 9999, .replies = &.{ 0, 0 } },
        .{ .balance = 10000, .replies = &.{ 0, 1 } },
        .{ .balance = 10001, .replies = &.{1} },
        .{ .balance = 10000, .replies = &.{ 0, 0 }, .paid = true },
        .{ .balance = 10001, .replies = &.{ 0, 0 }, .paid = true },
    }) |case| {
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        try trainMember(&state, 0, 12);
        state.combat.progress.story.scenario.?.castle_tier = 2;
        state.combat.progress.story.recruitment_tier = 2;
        state.combat.progress.money = case.balance;
        state.field_state.progress = state.combat.progress;
        setScenarioBit(&state, 19, 8);
        state.field_state.enterRoom(state.package.roomIndex("vb6_room_12").?, .{ .x = 128, .y = 192 });
        state.enterEncounterRoom();
        try state.initializeRoomVisit();
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
        const owner = state.field_event orelse return error.MissingFuSuLu;
        try std.testing.expectEqualStrings(if (case.balance < 10000) "vb6_room_12_e04_interaction" else "vb6_room_12_e03_interaction", owner.session.instance.?.program_id);
        var cursor: usize = 0;
        var lines = [_]ExpectedLine{.{ .phrase = "seem to have enough" }};
        try std.testing.expectEqual(case.replies.len, try drainFieldEventObserving(&state, case.replies, &cursor, &lines));
        try std.testing.expectEqual(case.balance < 10000, lines[0].seen);
        const remaining = case.balance - @as(u32, if (case.paid) 10000 else 0);
        try std.testing.expectEqual(remaining, state.field_state.progress.money);
        try std.testing.expectEqual(remaining, state.combat.progress.money);
        try std.testing.expectEqual(case.paid, state.field_state.progress.story.scenario.?.recruit_flags[65] & 1 != 0);
        if (case.paid) {
            try expectPartyOrder(&state, &.{"hero"});
            try expectReserveLevel(&state, "fu_su_lu", 16);
            _ = try state.tickWithFieldEvents(.{}, .{});
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
            try std.testing.expect(state.field_event == null);
        }
    }

    var state = try harness.newState(&members);
    defer state.deinitActiveModes();
    try trainMember(&state, 0, 21);
    try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "kirkis");
    try trainMember(&state, 1, 35);
    state.combat.progress.story.scenario.?.castle_tier = 2;
    state.combat.progress.story.recruitment_tier = 2;
    state.field_state.progress = state.combat.progress;
    setScenarioBit(&state, 19, 8);
    setScenarioBit(&state, 160, 8);
    state.field_state.enterRoom(state.package.roomIndex("vb6_room_12").?, .{ .x = 152, .y = 72 });
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(state.field_state.progress.story.scenario.?.recruit_flags[51] & 1 != 0);
    try expectReserveLevel(&state, "rubi", 25);
}

fn expectReserveLevel(state: *const journey.State, id: []const u8, level: u8) !void {
    for (state.roster.reserves) |entry| {
        const owned = state.combat.reserveMember(entry orelse break).owned;
        if (std.mem.eql(u8, owned.member.id, id)) return std.testing.expectEqual(level, owned.level);
    }
    return error.MissingRecruitedReserve;
}

test "canonical field recruitments apply hero-relative growth to Flik and Blackman" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const Case = struct { id: []const u8, room: []const u8, position: field.Point, reply: u8, level: u8 };
    for ([_]Case{
        .{ .id = "flik", .room = "vb2_room_2", .position = .{ .x = 264, .y = 144 }, .reply = 1, .level = 16 },
        .{ .id = "blackman", .room = "vg2_room_0", .position = .{ .x = 232, .y = 56 }, .reply = 0, .level = 15 },
    }) |case| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        try trainMember(&state, 0, 12);
        try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "viktor");
        state.combat.progress.story.scenario.?.castle_tier = 2;
        state.combat.progress.story.recruitment_tier = 2;
        state.field_state.progress = state.combat.progress;
        setScenarioBit(&state, 230, 4);
        state.field_state.enterRoom(state.package.roomIndex(case.room).?, case.position);
        state.enterEncounterRoom();
        try state.initializeRoomVisit();
        try interactFacing(&state, .up, &.{case.reply});
        try expectReserveLevel(&state, case.id, case.level);
    }
}

test "canonical field recruitments charge Kage's fee and pay for Jabba's urn" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    for ([_]u32{ 19999, 20000, 20001 }, [_]u8{ 0, 0, 1 }) |balance, reply| {
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        try trainMember(&state, 0, 12);
        state.combat.progress.money = balance;
        state.combat.progress.story.scenario.?.castle_tier = 2;
        state.combat.progress.story.recruitment_tier = 2;
        state.field_state.progress = state.combat.progress;
        state.field_state.enterRoom(state.package.roomIndex("vg3_room_1").?, .{ .x = 112, .y = 88 });
        state.enterEncounterRoom();
        try state.initializeRoomVisit();
        try interactFacing(&state, .up, &.{reply});
        const hired = balance >= 20000 and reply == 0;
        const remaining = balance - @as(u32, if (hired) 20000 else 0);
        try std.testing.expectEqual(remaining, state.combat.progress.money);
        try std.testing.expectEqual(hired, state.field_state.progress.story.scenario.?.recruit_flags[22] & 1 != 0);
        if (hired) {
            try expectReserveLevel(&state, "kage", 17);
            const snapshot = try journey.Snapshot.capture(state);
            const bytes = try journey.encodeSnapshot(harness.allocator, &snapshot);
            defer harness.allocator.free(bytes);
            var restored_members: [battle.Party.roster_capacity]battle.Member = undefined;
            var restored = try harness.newState(&restored_members);
            defer restored.deinitActiveModes();
            const decoded = try journey.decodeSnapshot(harness.allocator, bytes, restored);
            defer decoded.deinit();
            try decoded.value.apply(&restored);
            try expectReserveLevel(&restored, "kage", 17);
            try std.testing.expectEqual(remaining, restored.field_state.progress.money);
            _ = try restored.tickWithFieldEvents(.{}, .{});
            _ = try restored.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
            try std.testing.expect(restored.field_event == null);
        }
    }
    for ([_]u8{ 0, 1 }) |reply| {
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        state.combat.progress.story.scenario.?.castle_tier = 2;
        state.combat.progress.story.recruitment_tier = 2;
        try std.testing.expect(try state.combat.progress.party.at(0).inventory.receive(.nameless_urn));
        state.field_state.progress = state.combat.progress;
        const initial = state.combat.progress.money;
        state.field_state.enterRoom(state.package.roomIndex("vd3_room_1").?, .{ .x = 184, .y = 144 });
        state.enterEncounterRoom();
        try state.initializeRoomVisit();
        try interactFacing(&state, .up, &.{reply});
        try std.testing.expectEqual(initial + @as(u32, if (reply == 1) 100 else 0), state.combat.progress.money);
        try std.testing.expectEqual(reply == 0, state.field_state.progress.story.scenario.?.recruit_flags[96] & 1 != 0);
        try std.testing.expectEqual(reply == 0, carriesPartyItem(&state, .nameless_urn));
    }
}

test "canonical field callback lets Hix join and enter Neclord's castle across party sizes" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const companions = [_][]const u8{ "viktor", "cleo", "flik", "pahn", "camille" };
    // Earlier packages could leave both mandatory companions behind at Lorimar.
    for ([_]usize{ 6, 3, 4, 5, 1, 2 }) |count| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        for (companions[0 .. count - 1]) |id| try state.joinPartyMember(state.party_catalog.?, state.party_bindings, id);
        setScenarioBit(&state, 204, 1);
        try enterCallbackRoom(&state, "ve6_room_0", .{ .x = 440, .y = 136 });
        _ = try state.tickWithFieldEvents(.{}, .{});
        const owner = state.field_event orelse return error.MissingHix;
        const program = owner.binding.content.program(owner.session.instance.?.program_id).?;
        try std.testing.expectEqualStrings("ve6_room_0_e00_ordinary", program.id);
        const approach = for (program.commands) |cmd| {
            if (cmd.kind != .branch_party_size) continue;
            const arm = program.commands[cmd.targets.?[count -| 3]..];
            const first = for (arm) |step| {
                if (step.kind != .label) break step;
            } else return error.MissingHixApproach;
            try std.testing.expectEqual(.queue_track, first.kind);
            break first.track.?;
        } else return error.MissingHixApproach;
        for (0..3500) |tick| {
            if (owner.session.ordinary_track) |job| {
                try std.testing.expectEqualStrings(approach, owner.binding.content.tracks[job.track].id);
                if (!job.state.active) {
                    try std.testing.expectEqual(@as(i32, 136), owner.session.hero.y);
                    break;
                }
            }
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = tick % 2 == 0 } }, .{});
        } else return error.MissingHixApproach;
        const replies: []const u8 = if (count == 3) &.{ 0, 1 } else &.{1};
        var lines = [_]ExpectedLine{.{ .phrase = "Reduce membership by one" }};
        var cursor: usize = 0;
        _ = try drainFieldEventObserving(&state, replies, &cursor, &lines);
        try std.testing.expectEqual(replies.len, cursor);
        try std.testing.expectEqual(count == 6, state.party_selection != null);
        try std.testing.expectEqual(count == 6, lines[0].seen);
        if (count == 6) try makeRoomForRecruit(&state, "camille");
        try drainStoryAndEvents(&state, "ve3_room_1", &.{});
        try std.testing.expect(scenarioBitSet(&state, 206, 1));
        try std.testing.expect(scenarioBitSet(&state, 221, 128));
        try std.testing.expectEqual(@min(count + 1, 6), state.combat.partyCount());
        try std.testing.expectEqualStrings("hix", state.combat.progress.party.at(state.combat.partyCount() - 1).id);
        try std.testing.expectEqual(@as(u8, 38), state.combat.characterAt(state.combat.partyCount() - 1).level);
        try std.testing.expect(std.mem.indexOfScalar(u8, &state.field_state.auxiliary_party.?, 63) != null);
    }
}

test "canonical field callback at Lorimar admits the missing companion and remembers Pahn" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    for ([_]bool{ false, true }) |followup| {
        const member: []const u8 = if (followup) "cleo" else "viktor";
        const member_id: u8 = if (followup) 1 else 35;
        const pahn_outcomes: []const bool = if (followup) &.{ false, true } else &.{false};
        for (pahn_outcomes) |pahn_dead| for ([_]bool{ false, true }) |present| for ([_]bool{ true, false }) |full| {
            var members: [battle.Party.roster_capacity]battle.Member = undefined;
            var state = try harness.newState(&members);
            defer state.deinitActiveModes();
            for ([_][]const u8{ if (followup) "viktor" else "flik", "camille", "kirkis" }) |id| try state.joinPartyMember(state.party_catalog.?, state.party_bindings, id);
            try state.joinPartyMember(state.party_catalog.?, state.party_bindings, if (present) member else "gremio");
            if (full) try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "tai_ho");
            setScenarioBit(&state, 232, 16);
            if (followup) setScenarioBit(&state, 202, 1);
            if (pahn_dead) state.combat.progress.story.scenario.?.recruit_flags[6] |= 2;
            try enterCallbackRoom(&state, "ve4_room_0", .{ .x = 368, .y = if (followup) 232 else 56 });
            _ = try state.tickWithFieldEvents(.{}, .{});
            const program = (state.field_event orelse return error.MissingLorimarGate).session.instance.?.program_id;
            try std.testing.expectEqualStrings(if (followup) "ve4_room_0_e05_ordinary" else "ve4_room_0_e00_ordinary", program);
            var lines = [_]ExpectedLine{ .{ .phrase = "Reduce membership by one" }, .{ .phrase = "And Pahn..." }, .{ .phrase = "upstage me" } };
            var cursor: usize = 0;
            _ = try drainFieldEventObserving(&state, &.{}, &cursor, &lines);
            try std.testing.expectEqual(full and !present, state.party_selection != null);
            try std.testing.expectEqual(full and !present, lines[0].seen);
            if (followup) {
                try std.testing.expectEqual(pahn_dead, lines[1].seen);
                try std.testing.expectEqual(!pahn_dead, lines[2].seen);
            }
            if (state.party_selection != null) try makeRoomForRecruit(&state, "tai_ho");
            try std.testing.expect(state.field_event == null);
            try std.testing.expect(scenarioBitSet(&state, 202, if (followup) 3 else 1));
            try std.testing.expectEqual(@as(usize, if (full or !present) 6 else 5), state.combat.partyCount());
            var copies: usize = 0;
            for (state.combat.progress.party.items()) |active| if (std.mem.eql(u8, active.id, member)) {
                copies += 1;
            };
            try std.testing.expectEqual(@as(usize, 1), copies);
            try std.testing.expect(std.mem.indexOfScalar(u8, &state.field_state.auxiliary_party.?, member_id) != null);
            if (followup and full and !present and pahn_dead) {
                const snapshot = try journey.Snapshot.capture(state);
                const bytes = try journey.encodeSnapshot(harness.allocator, &snapshot);
                defer harness.allocator.free(bytes);
                var restored_members: [battle.Party.roster_capacity]battle.Member = undefined;
                var restored = try harness.newState(&restored_members);
                defer restored.deinitActiveModes();
                const decoded = try journey.decodeSnapshot(harness.allocator, bytes, restored);
                defer decoded.deinit();
                try decoded.value.apply(&restored);
                try std.testing.expectEqualStrings("cleo", restored.combat.progress.party.at(5).id);
                try drainStoryAndEvents(&restored, null, &.{ 1, 1 });
                try walkContinuousHop(harness.allocator, &restored, "world_e", 368, 696, &.{});
                try std.testing.expect(scenarioBitSet(&restored, 202, 31));
            }
        };
    }
}

test "canonical field callback in Moravia sends Kessler and Ledon past the hero without an active slot" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const Case = struct { entity: u8, character: u8, x: i32, side: i32, flag: u8 };
    for ([_]Case{ .{ .entity = 0, .character = 40, .x = 240, .side = -1, .flag = 4 }, .{ .entity = 1, .character = 78, .x = 272, .side = 1, .flag = 8 } }) |case| {
        for ([_]i32{ 0, 8, 16 }) |distance_x| {
            var members: [battle.Party.roster_capacity]battle.Member = undefined;
            var state = try harness.newState(&members);
            defer state.deinitActiveModes();
            const party = [_][]const u8{ "hero", "viktor", "cleo", "flik", "pahn", "camille" };
            const count: usize = if (distance_x == 16) 5 else 6;
            for (party[1..count]) |id| try state.joinPartyMember(state.party_catalog.?, state.party_bindings, id);
            setScenarioBit(&state, 199, 1);
            const pos = field.Point{ .x = case.x + case.side * distance_x, .y = if (distance_x == 0) 248 else 240 };
            try enterCallbackRoom(&state, "vg3_room_0", pos);
            const facing: field.Direction = if (distance_x == 0) .up else if (case.side < 0) .right else .left;
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = facing } }, .{});
            try std.testing.expect(state.field_event != null);
            var last_y: i32 = 240;
            for (0..2000) |tick| {
                const owner = state.field_event orelse break;
                if (owner.binding.interactionPosition(case.entity, &owner.session.ordinary_actors.?)) |point| {
                    if (point.y > 240 and point.y < 1000) {
                        try std.testing.expectEqual(if (distance_x == 16) case.x else case.x + case.side * 32, point.x);
                        last_y = point.y;
                    }
                }
                _ = try state.tickWithFieldEvents(.{ .field = .{ .action = tick % 2 == 0 } }, .{});
            }
            try std.testing.expect(state.field_event == null);
            try std.testing.expect(scenarioBitSet(&state, 199, case.flag));
            try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[case.character] & 3);
            try expectPartyOrder(&state, party[0..count]);
            if (case.entity == 0) try expectReserveLevel(&state, "kessler", 16);
            try std.testing.expectEqual(@as(i32, 440), last_y);
            _ = try state.tickWithFieldEvents(.{}, .{});
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = facing } }, .{});
            try std.testing.expect(state.field_event == null);
            if (case.entity == 0 and distance_x == 0) {
                try talkToRecruit(harness.allocator, &state, 272, 248, .up, &.{}, 78);
                try std.testing.expect(scenarioBitSet(&state, 199, 12));
                try expectPartyOrder(&state, &party);
                try walkContinuousHop(harness.allocator, &state, "vg3_room_1", 328, 120, &.{});
            }
        }
    }
}

test "canonical field recruitments use party size for Gen and Kamandol" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const Case = struct { id: []const u8, room: []const u8, program: []const u8, y: i32, flag: u8, mask: u8, replies: []const u8 };
    for ([_]Case{
        .{ .id = "gen", .room = "vd2_room_1", .program = "vd2_room_1_e02_interaction", .y = 120, .flag = 193, .mask = 16, .replies = &.{1} },
        .{ .id = "gen", .room = "vd2_room_1", .program = "vd2_room_1_e03_interaction", .y = 120, .flag = 193, .mask = 16, .replies = &.{1} },
        .{ .id = "kamandol", .room = "vd2_room_2", .program = "vd2_room_2_e00_interaction", .y = 152, .flag = 192, .mask = 8, .replies = &.{} },
    }) |case| {
        for ([_]bool{ false, true }) |full| {
            var members: [battle.Party.roster_capacity]battle.Member = undefined;
            var state = try harness.newState(&members);
            defer state.deinitActiveModes();
            for ([_][]const u8{ "gremio", "cleo", "viktor", "pahn" }) |id|
                try state.joinPartyMember(state.party_catalog.?, state.party_bindings, id);
            if (full) try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "camille");
            state.field_state.progress = state.combat.progress;
            setScenarioBit(&state, case.flag, case.mask);
            if (std.mem.eql(u8, case.program, "vd2_room_1_e03_interaction")) setScenarioBit(&state, 192, 2);
            state.field_state.enterRoom(state.package.roomIndex(case.room).?, .{ .x = 184, .y = case.y });
            state.enterEncounterRoom();
            try state.initializeRoomVisit();
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
            const owner = state.field_event orelse return error.MissingTeienRecruit;
            try std.testing.expectEqualStrings(case.program, owner.session.instance.?.program_id);
            var lines = [_]ExpectedLine{.{ .phrase = "Reduce party membership by one" }};
            var cursor: usize = 0;
            _ = try drainFieldEventObserving(&state, case.replies, &cursor, &lines);
            try std.testing.expectEqual(full, lines[0].seen);
            try std.testing.expectEqual(full, state.party_selection != null);
            if (full) try makeRoomForRecruit(&state, "camille");
            try std.testing.expect(state.field_event == null);
            try std.testing.expectEqual(@as(usize, 6), state.combat.partyCount());
            try std.testing.expectEqualStrings(case.id, state.combat.progress.party.at(5).id);
            const member: u8 = if (std.mem.eql(u8, case.id, "gen")) 20 else 67;
            try std.testing.expect(std.mem.indexOfScalar(u8, &state.field_state.auxiliary_party.?, member) != null);
        }
    }
}

test "canonical field recruitments and rewards pay the displayed treasure once" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    const Reward = struct { room: []const u8, position: field.Point, amount: u32, flag: u8, mask: u8 };
    for ([_]Reward{
        .{ .room = "vaa_room_1", .position = .{ .x = 552, .y = 272 }, .amount = 100, .flag = 47, .mask = 8 },
        .{ .room = "ve2_room_11", .position = .{ .x = 56, .y = 168 }, .amount = 5000, .flag = 184, .mask = 4 },
    }) |reward| {
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        const initial = state.combat.progress.money;
        state.field_state.enterRoom(state.package.roomIndex(reward.room).?, reward.position);
        state.enterEncounterRoom();
        try state.initializeRoomVisit();
        try interactFacing(&state, .up, &.{});
        try std.testing.expectEqual(initial + reward.amount, state.combat.progress.money);
        try std.testing.expect(scenarioBitSet(&state, reward.flag, reward.mask));
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
        if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
        try std.testing.expectEqual(initial + reward.amount, state.field_state.progress.money);
    }
}

test "canonical Kirkis recruitment makes room in a full party" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    for ([_][]const u8{ "gremio", "cleo", "viktor", "pahn", "luc" }) |id| {
        try state.joinPartyMember(state.party_catalog.?, state.party_bindings, id);
    }
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor", "pahn", "luc" });
    const luc = state.combat.ownedMember(5);
    state.field_state.progress = state.combat.progress;
    setScenarioBit(&state, 15, 4);
    state.field_state.enterRoom(state.package.roomIndex("vb5a2_room_0").?, .{ .x = 128, .y = 272 });
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqualStrings("vb5a2_room_0_e19_ordinary", state.field_event.?.session.instance.?.program_id);
    _ = try drainFieldEvent(&state, &.{0});
    try std.testing.expect(state.party_selection != null);

    var tried_hero = false;
    var refused = false;
    for (0..300) |_| {
        const active = state.party_selection orelse break;
        const controls: journey.party_selection.selector.Controls = switch (active.menu.phase) {
            .list => if (!tried_hero) protected: {
                tried_hero = true;
                break :protected .{ .confirm = true };
            } else if (active.menu.cursor < 5) .{ .down = true } else .{ .confirm = true },
            .confirmation => if (!refused) decline: {
                refused = true;
                break :decline .{ .cancel = true };
            } else .{ .confirm = true },
            else => .{},
        };
        try state.tickPartySelection(controls);
    }
    try std.testing.expect(state.party_selection == null and refused);
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor", "pahn" });
    _ = try drainFieldEvent(&state, &.{});
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor", "pahn", "kirkis" });
    try std.testing.expect(scenarioBitSet(&state, 15, 4 | 8));
    for (state.roster.reserves) |entry| {
        const owned = state.combat.reserveMember(entry orelse continue).owned;
        if (std.mem.eql(u8, owned.member.id, "luc")) {
            try std.testing.expectEqualDeep(luc, owned);
            break;
        }
    } else return error.MissingSelectorReserve;
}
