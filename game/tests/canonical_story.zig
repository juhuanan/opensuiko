const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const canonical_field_input = @import("canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const setScenarioBit = canonical_field_input.setScenarioBit;
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkTo = canonical_field_input.walkTo;
const interactFacing = canonical_field_input.interactFacing;
const enterCallbackRoom = canonical_field_input.enterCallbackRoom;
const canonical_harness = @import("canonical/harness.zig");
const CanonicalHarness = canonical_harness.CanonicalHarness;
const canonical_party = @import("canonical/party.zig");
const expectPartyOrder = canonical_party.expectPartyOrder;
const carriesSharedItem = canonical_party.carriesSharedItem;
const finishHeadquartersPartySelection = canonical_party.finishHeadquartersPartySelection;
const makeRoomForRecruit = canonical_party.makeRoomForRecruit;
const trainMember = canonical_party.trainMember;
const canonical_routes = @import("canonical/routes.zig");
const receivePrisonPapers = canonical_routes.receivePrisonPapers;
const inspectNeclordPainting = canonical_routes.inspectNeclordPainting;
const solveNeclordPaintings = canonical_routes.solveNeclordPaintings;
const canonical_travel_input = @import("canonical/travel_input.zig");
const walkContinuousHop = canonical_travel_input.walkContinuousHop;

test "Kouan guards clear the mansion doorway during the same visit" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();
    setScenarioBit(&state, 13, 0x7d);
    try enterCallbackRoom(&state, "vb3_room_0", .{ .x = 376, .y = 232 });
    const visit = state.field_state.room_entries;

    _ = try state.tickWithFieldEvents(.{}, .{});
    const event = state.field_event orelse return error.MissingKouanGuardScene;
    try std.testing.expectEqualStrings("vb3_room_0_e18_ordinary", event.session.instance.?.program_id);
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 13, 0x80));
    try std.testing.expectEqual(visit, state.field_state.room_entries);

    try walkTo(allocator, &state, "vb3_room_5", 400, 160, &.{});
    try std.testing.expectEqualStrings("vb3_room_5", currentRoomName(&state));
}

test "Flik's Toran council takes both replies and reserves Viktor's place" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const Case = struct { room: []const u8, x: i32, y: i32, entity: usize, members: []const []const u8, reply: u8, expected_count: usize };
    const cases = [_]Case{
        .{ .room = "vb5a2_room_0", .x = 53, .y = 28, .entity = 31, .members = &.{"viktor"}, .reply = 0, .expected_count = 2 },
        .{ .room = "vb5a2_room_0", .x = 53, .y = 28, .entity = 31, .members = &.{"cleo"}, .reply = 1, .expected_count = 3 },
        .{ .room = "vb5a2_room_0", .x = 53, .y = 28, .entity = 31, .members = &.{ "cleo", "gremio", "pahn", "luc", "camille" }, .reply = 0, .expected_count = 6 },
        .{ .room = "vb5b3_room_0", .x = 60, .y = 33, .entity = 18, .members = &.{ "cleo", "gremio", "pahn", "luc", "camille" }, .reply = 1, .expected_count = 6 },
        .{ .room = "vb5c4_room_0", .x = 42, .y = 20, .entity = 23, .members = &.{"viktor"}, .reply = 0, .expected_count = 2 },
    };
    for (cases) |case| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        for (case.members) |member| try state.joinPartyMember(state.party_catalog.?, state.party_bindings, member);
        state.field_state.enterRoom(state.package.roomIndex(case.room).?, .{ .x = case.x * 8, .y = case.y * 8 });
        state.enterEncounterRoom();
        try state.initializeRoomVisit();
        setScenarioBit(&state, 230, 2);
        _ = try state.tickWithFieldEvents(.{}, .{});
        const owner = state.field_event orelse return error.MissingFlikCouncil;
        const program = owner.binding.content.program(owner.session.instance.?.program_id).?;
        try std.testing.expectEqual(case.entity, program.entity);
        _ = try drainFieldEvent(&state, &.{case.reply});
        if (case.members.len == 5) {
            try std.testing.expect(state.party_selection != null);
            try makeRoomForRecruit(&state, "camille");
        }
        try std.testing.expect(state.party_selection == null and state.field_event == null);
        try std.testing.expect(scenarioBitSet(&state, 230, 4));
        var viktors: usize = 0;
        for (state.combat.progress.party.items()) |member| {
            if (std.mem.eql(u8, member.id, "viktor")) viktors += 1;
            try std.testing.expect(!std.mem.eql(u8, member.id, "camille"));
        }
        try std.testing.expectEqual(1, viktors);
        try std.testing.expectEqual(case.expected_count, state.combat.partyCount());
        try std.testing.expect(std.mem.indexOfScalar(u8, &state.field_state.auxiliary_party.?, 35) != null);
    }
}

test "Toran rescue briefing gives Mathiu's letter and forged orders through field input" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();
    setScenarioBit(&state, 18, 8);
    setScenarioBit(&state, 194, 1);
    state.field_state.enterRoom(state.package.roomIndex("vb5b3_room_0").?, .{ .x = 464, .y = 160 });
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    try std.testing.expect(!scenarioBitSet(&state, 230, 64));
    try std.testing.expect(!carriesSharedItem(&state, "mathiu_s_letter__source_90"));
    try receivePrisonPapers(&state, .letter);
    try walkTo(std.testing.allocator, &state, null, 344, 408, &.{});
    try interactFacing(&state, .down, &.{});
    try std.testing.expect(scenarioBitSet(&state, 44, 2));
    _ = try state.tickWithFieldEvents(.{}, .{});
    try finishHeadquartersPartySelection(&state, null, null);
    setScenarioBit(&state, 195, 8);
    try std.testing.expect(!carriesSharedItem(&state, "fake_orders"));
    try receivePrisonPapers(&state, .orders);
}

test "Neclord castle residents clear the path during Viktor's farewell" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();
    try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "viktor");
    setScenarioBit(&state, 204, 1);
    setScenarioBit(&state, 206, 1 | 2 | 16);
    try enterCallbackRoom(&state, "ve6_room_0", .{ .x = 312, .y = 80 });
    state.field_state.setWorldEntry(state.package, "world_e_point_5");
    const visit = state.field_state.room_entries;
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{1});
    try std.testing.expect(scenarioBitSet(&state, 206, 4));
    try std.testing.expectEqual(visit, state.field_state.room_entries);
    try walkTo(std.testing.allocator, &state, "world_e", 312, 496, &.{});
    try std.testing.expectEqualStrings("world_e", currentRoomName(&state));
}

test "Tigerwolf sentinel doorway runs arrival only on its incoming cell" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    for ([_]bool{ false, true }) |from_door| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        setScenarioBit(&state, 210, 2);
        if (from_door) {
            setScenarioBit(&state, 210, 1);
            try enterCallbackRoom(&state, "va9_room_0", .{ .x = 184, .y = 360 });
            try walkTo(std.testing.allocator, &state, "va9_room_1", 184, 368, &.{});
            try std.testing.expectEqualStrings("va9_room_1", currentRoomName(&state));
            _ = try state.tickWithFieldEvents(.{}, .{});
            _ = try drainFieldEvent(&state, &.{});
            try std.testing.expect(scenarioBitSet(&state, 210, 1));
            try std.testing.expectEqual(@as(i32, 248), state.field_state.x);
            try std.testing.expectEqual(@as(i32, 48), state.field_state.y);
            try walkTo(std.testing.allocator, &state, "va9_room_0", 248, 32, &.{});
            try std.testing.expectEqualStrings("va9_room_0", currentRoomName(&state));
        } else {
            try enterCallbackRoom(&state, "va9_room_1", .{ .x = 376, .y = 272 });
            _ = try state.tickWithFieldEvents(.{}, .{});
            try walkTo(std.testing.allocator, &state, null, 384, 272, &.{});
            _ = try state.tickWithFieldEvents(.{}, .{});
            try std.testing.expect(!scenarioBitSet(&state, 210, 1));
            try std.testing.expect(state.field_event == null);
        }
    }
}

test "canonical dragon audience checks whether Liukan is in the party" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    for ([_]bool{ false, true }) |with_liukan| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        if (with_liukan) try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "liukan");
        setScenarioBit(&state, 207, 8);
        state.field_state.enterRoom(state.package.roomIndex("vf3_room_2").?, .{ .x = 136, .y = 264 });
        state.field_state.setWorldEntry(state.package, "world_f_point_2");
        state.enterEncounterRoom();

        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{0});
        try std.testing.expect(scenarioBitSet(&state, 208, 8) == with_liukan);
        try std.testing.expectEqualStrings(if (with_liukan) "vf1_room_8" else "vf3_room_2", currentRoomName(&state));
    }
}

test "canonical Pahn duel aftermath returns to the right castle tier" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const cases = [_]struct { tier: u8, result: u8, active: bool, room: []const u8, point: u8 }{
        .{ .tier = 2, .result = 2, .active = false, .room = "vb5b3_room_0", .point = 27 },
        .{ .tier = 3, .result = 2, .active = true, .room = "vb5c3_room_0", .point = 19 },
        .{ .tier = 4, .result = 1, .active = true, .room = "vb5c3_room_0", .point = 19 },
    };
    for (cases) |case| {
        errdefer std.debug.print("Pahn duel aftermath at castle tier {d}, result {d}\n", .{ case.tier, case.result });
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        if (case.active) try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "pahn");
        state.combat.progress.story.scenario.?.castle_tier = case.tier;
        state.combat.progress.story.recruitment_tier = case.tier;
        state.field_state.progress = state.combat.progress;
        setScenarioBit(&state, 33, 128);
        setScenarioBit(&state, 34, case.result);
        state.field_state.enterRoom(state.package.roomIndex("vb7d_room_0").?, .{ .x = 160, .y = 160 });
        state.field_state.setWorldEntry(state.package, "world_b_point_41");
        state.enterEncounterRoom();

        _ = try state.tickWithFieldEvents(.{}, .{});
        const event = state.field_event orelse return error.MissingDuelAftermath;
        const instance = event.session.instance.?;
        try std.testing.expectEqualStrings(if (case.result == 2) "vb7d_room_0_e05_ordinary" else "vb7d_room_0_e03_ordinary", instance.program_id);
        try std.testing.expect(instance.execution.path != null);
        try std.testing.expectEqual(@as(usize, 0), try drainFieldEvent(&state, &.{}));
        try std.testing.expectEqualStrings(case.room, currentRoomName(&state));
        try std.testing.expectEqual(case.point, state.field_state.worldEntry(state.package).?.point);
        try expectPartyOrder(&state, if (case.result == 2) &.{"hero"} else &.{ "hero", "pahn" });
        try std.testing.expect(scenarioBitSet(&state, 34, case.result));
    }
}

test "canonical Pahn duel outcomes return to Toran through ordinary inputs" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    for ([_]bool{ false, true }) |prepared| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "pahn");
        try expectPartyOrder(&state, &.{ "hero", "pahn" });
        if (prepared) try trainMember(&state, 1, 75);
        state.combat.progress.story.scenario.?.markCharacterLoaded(6);
        state.combat.progress.story.scenario.?.castle_tier = 2;
        state.combat.progress.story.recruitment_tier = 2;
        state.field_state.progress = state.combat.progress;
        setScenarioBit(&state, 194, 1);
        setScenarioBit(&state, 230, 64);
        setScenarioBit(&state, 232, 1);
        state.field_state.enterRoom(state.package.roomIndex("vb7d_room_0").?, .{ .x = 160, .y = 160 });
        state.field_state.setWorldEntry(state.package, "world_b_point_41");
        state.enterEncounterRoom();

        _ = try state.tickWithFieldEvents(.{}, .{});
        try std.testing.expect(state.field_event != null);
        _ = try drainFieldEvent(&state, &.{1});
        try std.testing.expectEqualStrings("pahn_teo", state.active_duel.?.state.duel.id);
        for (0..6000) |_| {
            const active = state.active_duel orelse break;
            _ = try state.tickWithFieldEvents(.{}, .{
                .confirm = active.state.phase == .choosing or active.state.phase == .finished,
            });
        }
        try std.testing.expect(state.active_duel == null and state.scripted_battle == null);
        try std.testing.expect(scenarioBitSet(&state, 33, 128));
        try std.testing.expectEqual(@as(u8, if (prepared) 1 else 2), state.field_state.progress.story.scenario.?.scenario[34] & 3);
        for (0..3) |_| {
            if (std.mem.eql(u8, currentRoomName(&state), "vb5b3_room_0")) break;
            _ = try state.tickWithFieldEvents(.{}, .{});
            _ = try drainFieldEvent(&state, &.{});
        }
        try std.testing.expectEqual(journey.Mode.field, state.mode);
        try std.testing.expectEqualStrings("vb5b3_room_0", currentRoomName(&state));
        try expectPartyOrder(&state, if (prepared) &.{ "hero", "pahn" } else &.{"hero"});

        const flags: u8 = if (prepared) 1 else 0x42;
        try std.testing.expectEqual(flags, state.field_state.progress.story.scenario.?.recruit_flags[6]);
        try std.testing.expectEqual(flags, state.combat.progress.story.scenario.?.recruit_flags[6]);

        var save_dir = std.testing.tmpDir(.{});
        defer save_dir.cleanup();
        try journey.save(io, allocator, save_dir.dir, state);
        var next_harness = try CanonicalHarness.load(allocator, io);
        defer next_harness.deinit();
        var next_members: [battle.Party.roster_capacity]battle.Member = undefined;
        var next = try next_harness.newState(&next_members);
        defer next.releaseRestoredSave();
        defer next.deinitActiveModes();
        try journey.restore(io, allocator, save_dir.dir, &next);
        try std.testing.expectEqualStrings("vb5b3_room_0", currentRoomName(&next));
        try std.testing.expectEqualDeep(state.combat.progress.story, next.combat.progress.story);
        try expectPartyOrder(&next, if (prepared) &.{ "hero", "pahn" } else &.{"hero"});

        // Emulate the recruited byte retained by an older save after the loss.
        if (!prepared) {
            next.field_state.progress.story.scenario.?.recruit_flags[6] = 1;
            next.combat.progress.story.scenario.?.recruit_flags[6] = 1;
        }
        try walkTo(allocator, &next, null, 464, 160, &.{});
        try interactFacing(&next, .up, &.{});
        _ = try next.tickWithFieldEvents(.{}, .{});
        var view: journey.party_selection.View = .{};
        const roster = try view.read(&next);
        const pahn = for (roster.characters) |candidate| {
            if (std.mem.eql(u8, candidate.id, "pahn")) break candidate;
        } else return error.MissingPahn;
        try std.testing.expectEqual(prepared, pahn.recruited);
        try finishHeadquartersPartySelection(&next, null, null);

        try next.startEnding(allocator);
        try std.testing.expectEqual(flags, next.active_ending.?.recruit_flags[6]);
        try std.testing.expectEqual(@as(u16, if (prepared) 0 else 1), next.active_ending.?.census.lost_alternate);
    }
}

test "canonical final field event runs the ending with partial and full rosters" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    for ([_]bool{ false, true }) |full_roster| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        state.combat.progress.story.scenario.?.recruit_flags = @splat(if (full_roster) 1 else 0);
        state.field_state.progress = state.combat.progress;
        setScenarioBit(&state, 26, 8);
        state.field_state.enterRoom(state.package.roomIndex("vac_room_15").?, .{ .x = 120, .y = 104 });
        state.enterEncounterRoom();

        _ = try state.tickWithFieldEvents(.{}, .{});
        try std.testing.expect(state.field_event != null);
        _ = try drainFieldEvent(&state, &.{});
        try std.testing.expectEqual(journey.Mode.ending, state.mode);
        try std.testing.expectEqualStrings("ending:main", state.scripted_battle.?.request.id);
        const ending = state.active_ending.?;
        try std.testing.expectEqual(@as(u16, if (full_roster) 108 else 1), ending.census.recruited);
        try std.testing.expectEqual(@as(u16, if (full_roster) 0 else 107), ending.census.absent);
        const confirms = ending.parsed.value.bounded_ending.main_ending_phases + 1;
        for (0..confirms) |_| _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });

        try std.testing.expectEqual(journey.Mode.field, state.mode);
        try std.testing.expect(state.active_ending == null);
        try std.testing.expect(state.scripted_battle == null);
        _ = try drainFieldEvent(&state, &.{});
        try std.testing.expect(state.field_event == null);
    }
}

test "canonical Soniere warehouse keeps equipped and capped items with Gremio" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "gremio");
    try std.testing.expect(try state.combat.progress.party.at(1).inventory.receive(.needle));
    state.combat.progress.storage.counts.needle = field.game_state.storage.capacity;
    state.combat.progress.story.scenario.?.recruit_flags[2] = 1;
    state.combat.progress.story.scenario.?.soul_eater_spell_slots = 2;
    state.field_state.progress = state.combat.progress;
    setScenarioBit(&state, 196, 1 | 2 | 8);
    state.field_state.enterRoom(state.package.roomIndex("vd5_room_1").?, .{ .x = 72, .y = 408 });
    state.enterEncounterRoom();

    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expect(state.field_event != null);
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("vb5b4_room_3", currentRoomName(&state));
    try std.testing.expectEqual(1, state.combat.progress.storage.quantity(.medicine));
    try std.testing.expectEqual(field.game_state.storage.capacity, state.combat.progress.storage.quantity(.needle));
    const gremio = for (state.roster.reserves) |entry| {
        const member = state.combat.reserveMember(entry orelse continue).owned;
        if (std.mem.eql(u8, member.member.id, "gremio")) break member;
    } else return error.MissingGremioReserve;
    const bag = gremio.member.inventory;
    try std.testing.expectEqual(3, bag.count());
    try std.testing.expectEqual(.leather_coat, bag.slots[0].?.id);
    try std.testing.expectEqual(.cape, bag.slots[1].?.id);
    try std.testing.expectEqual(.needle, bag.slots[2].?.id);
}

test "canonical harbor briefing resumes an older save before departing for Rikon" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    state.field_state.enterRoom(state.package.roomIndex("vb4_room_0").?, .{ .x = 400, .y = 144 });
    state.enterEncounterRoom();
    setScenarioBit(&state, 198, 1 | 4 | 8);
    const legacy = try journey.Snapshot.capture(state);
    try legacy.apply(&state);

    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expect(state.field_event != null);
    _ = try drainFieldEvent(&state, &.{});
    try expectPartyOrder(&state, &.{ "hero", "viktor", "flik", "gremio" });
    try std.testing.expect(scenarioBitSet(&state, 198, 1 | 2 | 4 | 8));
}

test "canonical Neclord paintings require the original sequence to open the passage" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    for ([_]i32{ 272, 408, 192, 344 }) |first| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        try enterCallbackRoom(&state, "ve3_room_5", .{ .x = first, .y = 144 });
        if (first == 344) {
            try solveNeclordPaintings(harness.allocator, &state);
            try walkContinuousHop(harness.allocator, &state, "ve3_room_9", 192, 80, &.{});
        } else {
            try inspectNeclordPainting(harness.allocator, &state, first);
            try std.testing.expect(scenarioBitSet(&state, 221, 4));
            try std.testing.expect(!scenarioBitSet(&state, 206, 8));
        }
    }
}

test "Dwarves' Vault guard opens the way from the world entrance" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();
    setScenarioBit(&state, 16, 8);
    try enterCallbackRoom(&state, "vc3_room_0", .{ .x = 184, .y = 216 });
    try walkTo(std.testing.allocator, &state, null, 200, 72, &.{});
    try interactFacing(&state, .left, &.{});
    try std.testing.expect(scenarioBitSet(&state, 16, 16));
    try walkTo(std.testing.allocator, &state, "vc3_room_1", 184, 96, &.{});
    try std.testing.expectEqualStrings("vc3_room_1", currentRoomName(&state));
}

test "Toran night briefing returns travelling companions to the selectable roster" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    for ([_][]const u8{ "vb5c4_room_3", "vb5c4_room_7" }) |room| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "hix");
        state.field_state.auxiliary_party = .{ 63, 255, 255, 255, 255, 255 };
        setScenarioBit(&state, 31, 16);
        try enterCallbackRoom(&state, room, .{ .x = 40, .y = 88 });
        for (0..2) |_| {
            _ = try state.tickWithFieldEvents(.{}, .{});
            _ = try drainFieldEvent(&state, &.{});
            if (scenarioBitSet(&state, 31, 32)) break;
        }
        try std.testing.expect(scenarioBitSet(&state, 31, 32));
        try expectPartyOrder(&state, &.{"hero"});
        try std.testing.expect(std.mem.indexOfScalar(u8, &state.field_state.auxiliary_party.?, 63) == null);
    }
}

test "recruiting Hellion opens the way to the Blinking Mirror on the same visit" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();
    state.combat.progress.story.scenario.?.castle_tier = 2;
    try enterCallbackRoom(&state, "vd2_room_4", .{ .x = 304, .y = 104 });
    const visit = state.field_state.room_entries;
    try interactFacing(&state, .up, &.{0});
    try expectPartyOrder(&state, &.{ "hero", "hellion" });
    try walkTo(allocator, &state, null, 328, 96, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(canonical_party.carriesPartyItem(&state, .blinking_mirror));
    try std.testing.expectEqual(visit, state.field_state.room_entries);
}
