const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const event_runtime = @import("event_runtime");
const zon = @import("zon_load");
const canonical_combat = @import("canonical/combat.zig");
const finishBattleWith = canonical_combat.finishBattleWith;
const canonical_field_input = @import("canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const setScenarioBit = canonical_field_input.setScenarioBit;
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkTo = canonical_field_input.walkTo;
const interactFacing = canonical_field_input.interactFacing;
const stepToCoord = canonical_field_input.stepToCoord;
const canonical_field_packet = @import("canonical/field_packet.zig");
const FieldRooms = canonical_field_packet.FieldRooms;
const canonicalFieldRoom = canonical_field_packet.canonicalFieldRoom;
const canonical_harness = @import("canonical/harness.zig");
const CanonicalHarness = canonical_harness.CanonicalHarness;
const canonical_routes = @import("canonical/routes.zig");
const sailToranToRegionG = canonical_routes.sailToranToRegionG;
const finishDragonFlight = canonical_routes.finishDragonFlight;
const canonical_travel_input = @import("canonical/travel_input.zig");
const walkThroughEncounters = canonical_travel_input.walkThroughEncounters;
const finishFieldOrEncountersUntilRoom = canonical_travel_input.finishFieldOrEncountersUntilRoom;

test "canonical world arrival preserves blocked source return through reload" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    // Supplied exit fixture isolates arrival validation from campaign combat.
    state.field_state.enterRoom(state.package.roomIndex("va8_room_0").?, .{ .x = 176, .y = 320 });
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("world_a", currentRoomName(&state));
    try std.testing.expectEqual(@as(i32, 344), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 456), state.field_state.y);
    const room = state.package.rooms[state.field_state.room];
    try std.testing.expect(!room.canStand(344, 456));
    try journey.save(io, allocator, temp.dir, state);
    try journey.restore(io, allocator, temp.dir, &state);
    state.bind();
    try std.testing.expectEqual(@as(i32, 456), state.field_state.y);
    var invalid = try journey.Snapshot.capture(state);
    invalid.x = 336;
    try std.testing.expect(!room.canStand(336, 456));
    try std.testing.expectError(error.InvalidSave, invalid.validate(state));
    invalid.x = room.width;
    try std.testing.expectError(error.InvalidSave, invalid.validate(state));
    try stepToCoord(&state, .down);
    try std.testing.expectEqual(@as(i32, 464), state.field_state.y);
    try stepToCoord(&state, .up);
    try std.testing.expectEqual(@as(i32, 464), state.field_state.y);
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var entry = try canonicalFieldRoom(a, "va8_room_0");
    const programs = try a.dupe(event_runtime.Program, entry.content.programs);
    var changed = false;
    for (programs) |*program| {
        if (program.entity != 1) continue;
        const commands = try a.dupe(event_runtime.Command, program.commands);
        commands[commands.len - 1].x = 160;
        program.commands = commands;
        changed = true;
    }
    try std.testing.expect(changed);
    entry.content.programs = programs;
    const malformed: FieldRooms.Packet = .{ .schema = FieldRooms.current_schema, .rooms = &.{entry} };
    try std.testing.expectError(error.InvalidFieldEventTransition, FieldRooms.open(a, try zon.stringifyAlloc(a, malformed), state.package));
}

test "canonical Toran boat upgrade requires an active pilot and sails to Region G" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();
    state.field_state.enterRoom(state.package.roomIndex("vb5bg_room_0").?, .{ .x = 192, .y = 344 });
    state.field_state.setWorldEntry(state.package, "world_j_point_24");
    state.combat.progress.story.scenario.?.castle_tier = 2;
    state.combat.progress.story.recruitment_tier = 2;
    state.field_state.progress = state.combat.progress;
    setScenarioBit(&state, 29, 64);
    setScenarioBit(&state, 231, 16);
    state.enterEncounterRoom();
    // The boat builder stands at (144, 352). Talk from one down-facing interaction offset away.
    try walkTo(allocator, &state, null, 144, 336, &.{});
    try interactFacing(&state, .down, &.{0});
    try std.testing.expectEqualStrings("vb5bg_room_0", currentRoomName(&state));
    try std.testing.expect(!scenarioBitSet(&state, 231, 32) and !scenarioBitSet(&state, 199, 1));
    try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "tai_ho");
    try interactFacing(&state, .down, &.{1});
    try std.testing.expectEqualStrings("vb5bg_room_0", currentRoomName(&state));
    try std.testing.expect(!scenarioBitSet(&state, 231, 32) and !scenarioBitSet(&state, 199, 1));
    try interactFacing(&state, .down, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 231, 32) and scenarioBitSet(&state, 199, 1));
    try std.testing.expect(std.mem.indexOfScalar(u8, &state.field_state.auxiliary_party.?, 32) != null);
    try sailToranToRegionG(allocator, &state);
}

test "island return flight leaves a walkable route to the palace" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    setScenarioBit(&state, 2, 4);
    setScenarioBit(&state, 20, 32);
    state.field_state.enterRoom(state.package.roomIndex("va4_room_0").?, .{ .x = 152, .y = 80 });
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("vaa_room_0", currentRoomName(&state));
    const arrival: field.Point = .{ .x = state.field_state.x, .y = state.field_state.y };
    try std.testing.expect(!scenarioBitSet(&state, 20, 16));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 20, 16));
    try std.testing.expectEqual(arrival.x, state.field_state.x);
    try std.testing.expectEqual(arrival.y, state.field_state.y);
    try walkTo(allocator, &state, "vaa_room_1", 312, 96, &.{});
    try std.testing.expectEqualStrings("vaa_room_1", currentRoomName(&state));
}

test "canonical scripted dragon flight lands in both Region F destinations" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();
    setScenarioBit(&state, 207, 16);
    state.field_state.enterRoom(state.package.roomIndex("vf3_room_0").?, .{ .x = 200, .y = 384 });
    state.field_state.setWorldEntry(state.package, "world_f_point_2");
    state.enterEncounterRoom();

    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try finishDragonFlight(&state, "vf2_room_0");
    try std.testing.expectEqualStrings("world_f_point_1", state.field_state.worldEntry(state.package).?.id);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 209, 1 | 16));
    try std.testing.expectEqual(@as(i32, 80), state.field_state.y);

    try walkTo(allocator, &state, "world_f", 152, 112, &.{});
    try finishDragonFlight(&state, "vf3_room_0");
    try std.testing.expectEqualStrings("world_f_point_2", state.field_state.worldEntry(state.package).?.id);
}

test "canonical dragon ride home reaches the dock for each Toran tier" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    for ([_]u8{ 2, 3, 4 }) |tier| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        state.combat.progress.story.scenario.?.castle_tier = tier;
        state.combat.progress.story.recruitment_tier = tier;
        state.field_state.progress = state.combat.progress;
        setScenarioBit(&state, 220, 32);
        state.field_state.enterRoom(state.package.roomIndex("vf3_room_0").?, .{ .x = 248, .y = 256 });
        state.field_state.setWorldEntry(state.package, "world_f_point_2");
        state.enterEncounterRoom();

        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
        try std.testing.expectEqualStrings(if (tier == 2) "vb5bg_room_0" else "vb5cg_room_0", currentRoomName(&state));
        try std.testing.expectEqualStrings(if (tier == 2) "world_b_point_24" else "world_b_point_16", state.field_state.worldEntry(state.package).?.id);
    }
}

test "canonical audited field destinations at Gregminster, Shasarazade and Toran" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();

    const street = state.package.roomIndex("vac_room_0").?;
    // The two arrival scenes precede free movement through the capital.
    setScenarioBit(&state, 25, 1 | 2);
    const doors = [_]field.Point{
        .{ .x = 131 * 8, .y = 44 * 8 },
        .{ .x = 73 * 8, .y = 79 * 8 },
        .{ .x = 27 * 8, .y = 36 * 8 },
    };
    for (doors) |door| {
        errdefer std.debug.print("Gregminster door at ({d},{d})\n", .{ door.x, door.y });
        state.field_state.enterRoom(street, door);
        state.enterEncounterRoom();
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
        for (0..120) |_| {
            const event = state.field_event orelse return error.MissingDoorResponse;
            if (event.session.text_job) |job| {
                const response = event.binding.dialogue.texts[job.text];
                const expected = "Locked.";
                try std.testing.expectEqual(expected.len, response.tokens.len);
                for (response.tokens, 0..) |token, i| try std.testing.expectEqualStrings(expected[i..][0..1], token.text.?);
                break;
            }
            _ = try state.tickWithFieldEvents(.{}, .{});
        } else return error.MissingDoorResponse;
        _ = try drainFieldEvent(&state, &.{});
        try std.testing.expectEqual(street, state.field_state.room);
    }

    state.field_state.enterRoom(state.package.roomIndex("vs2_room_0").?, .{ .x = 43 * 8, .y = 23 * 8 });
    state.field_state.setWorldEntry(state.package, "world_j_point_0");
    state.enterEncounterRoom();
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("vs1_room_1", currentRoomName(&state));
    try std.testing.expectEqual(@as(u8, 49), state.field_state.worldEntry(state.package).?.point);

    const council_dock = state.room_battles.?.bindingFor("vb5bg_room_0").?.content.program("vb5bg_room_0_e19_ordinary").?;
    const lake = state.room_battles.?.bindingFor("vb5cg_room_3").?.content.program("vb5cg_room_3_e10_ordinary").?;
    for ([_]struct { program: @TypeOf(lake), target: []const u8 }{
        .{ .program = council_dock, .target = "vb5b3_room_0" },
        .{ .program = council_dock, .target = "vb5c4_room_0" },
        .{ .program = lake, .target = "vb9_room_0" },
    }) |route| {
        for (route.program.commands) |command| {
            if (command.kind == .room_transition and std.mem.eql(u8, command.destination.?, route.target)) break;
        } else return error.MissingToranTransition;
    }

    setScenarioBit(&state, 25, 8);
    state.field_state.enterRoom(state.package.roomIndex("vad_room_9").?, .{ .x = 19 * 8, .y = 55 * 8 });
    state.enterEncounterRoom();
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqual(journey.Mode.battle, state.mode);
    try std.testing.expectEqualStrings("vzv_dir_194d8_1", state.combat.content.encounters[state.combat.encounter].id);
}

test "canonical Region C entrance selects the later village after the story changes" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    setScenarioBit(&state, 17, 1);
    state.field_state.enterRoom(state.package.roomIndex("world_c").?, .{ .x = 624, .y = 544 });
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    try stepToCoord(&state, .up);
    try std.testing.expectEqualStrings("vc5_room_0", currentRoomName(&state));
    try std.testing.expectEqualStrings("world_c_point_4", state.field_state.worldEntry(state.package).?.id);
}

test "canonical M01-M03 route to VB6 Great Forest, spell barrier, and Kobold Village exit" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);

    // Traverse from world_a to Kwaba Fortress (va6_room_1 -> va6_room_0).
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vaa_room_1", .x = 448, .y = 208 },
        .{ .want = "vaa_room_0", .x = 256, .y = 832 },
        .{ .want = "vaa_room_10", .x = 296, .y = 744 },
        .{ .want = "va1_room_0", .x = 144, .y = 232 },
        .{ .want = "world_a", .x = 720, .y = 872 },
    }, .injected);
    try walkThroughEncounters(allocator, &state, "va6_room_1", 480, 888, &.{}, .injected);
    try walkTo(allocator, &state, "va6_room_0", 184, 232, &.{});

    // Gatekeeper blocks south crossing before Ain Gide grants passage (scenario[10]&8).
    const gate_y = 152;
    try walkTo(allocator, &state, null, 248, gate_y - 8, &.{});
    try std.testing.expectEqual(@as(i32, gate_y - 8), state.field_state.y);
    var choice_cursor: usize = 0;
    try std.testing.expect(try canonical_field_input.walkStep(&state, .down, &.{}, &choice_cursor));
    try std.testing.expectEqualStrings("va6_room_0", currentRoomName(&state));
    try std.testing.expect(state.field_state.y < gate_y);
    try std.testing.expect(!scenarioBitSet(&state, 10, 8));

    // Re-enter va6_room_1 with storyline entry bit (scenario[10]|=4) -> Ain Gide grants pass -> cross into world_b.
    setScenarioBit(&state, 10, 4);
    try walkTo(allocator, &state, "va6_room_1", 248, 48, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 10, 8));

    try walkTo(allocator, &state, "va6_room_0", 184, 232, &.{});
    try walkTo(allocator, &state, "va6_room_2", 248, 152, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{1});
    try std.testing.expect(scenarioBitSet(&state, 10, 16));

    try walkTo(allocator, &state, "world_b", 24, 232, &.{});
    try std.testing.expectEqualStrings("world_b", currentRoomName(&state));

    // Walk across Region B into Great Forest Village (vb6_room_0 -> vb6_room_1).
    try walkThroughEncounters(allocator, &state, "vb6_room_0", 768, 728, &.{}, .injected);
    try walkTo(allocator, &state, "vb6_room_1", 488, 56, &.{});

    // Without Kirkis/Sylvina/Stallion/Ruby, stepping onto x=480 in vb6_room_1 warps Hero back to (24, 240).
    try walkThroughEncounters(allocator, &state, null, 472, 240, &.{}, .injected);
    if (state.mode == .battle) try finishBattleWith(&state, .victory);
    try stepToCoord(&state, .right);
    try std.testing.expectEqualStrings("vb6_room_1", currentRoomName(&state));
    try std.testing.expectEqual(@as(i32, 24), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 240), state.field_state.y);

    // With Kirkis joined (character index 4), pass x=480 through vb6_room_1..5 to Kobold Village (vb6_room_6).
    try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "kirkis");
    state.field_state.progress = state.combat.progress;

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb6_room_2", .x = 488, .y = 208 },
        .{ .want = "vb6_room_3", .x = 360, .y = 32 },
        .{ .want = "vb6_room_2", .x = 8, .y = 144 },
        .{ .want = "vb6_room_3", .x = 360, .y = 272 },
        .{ .want = "vb6_room_4", .x = 360, .y = 280 },
        .{ .want = "vb6_room_5", .x = 368, .y = 272 },
        .{ .want = "vb6_room_6", .x = 360, .y = 80 },
    }, .injected);
    try std.testing.expectEqualStrings("vb6_room_6", currentRoomName(&state));
}

test "world entry context survives rooms and reload before retained return" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    try std.testing.expectEqualStrings("world_a_point_9", state.field_state.worldEntry(state.package).?.id);
    state.field_state.enterRoom(state.package.roomIndex("world_a").?, .{ .x = 584, .y = 392 });
    state.field_state.reconcileWorldEntry(state.package, null);
    for (0..state.package.step_ticks) |_| state.field_state.tick(state.package, .{ .direction = .up });
    try std.testing.expectEqualStrings("va1_room_0", currentRoomName(&state));
    try std.testing.expectEqualStrings("world_a_point_0", state.field_state.worldEntry(state.package).?.id);
    const house_index = state.package.roomIndex("va1_room_1").?;
    const house = state.package.rooms[house_index];
    const floor = std.mem.indexOfScalar(u8, house.walkable, '1').?;
    const columns: usize = @intCast(@divExact(house.width, 8));
    state.field_state.enterRoom(house_index, .{ .x = @intCast(floor % columns * 8), .y = @intCast(floor / columns * 8) });
    state.field_state.reconcileWorldEntry(state.package, null);
    const saved = try journey.Snapshot.capture(state);
    const bytes = try journey.encodeSnapshot(allocator, &saved);
    defer allocator.free(bytes);
    var fresh_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&fresh_members);
    const parsed = try journey.decodeSnapshot(allocator, bytes, restored);
    defer parsed.deinit();
    try parsed.value.apply(&restored);
    try std.testing.expectEqualStrings("world_a_point_0", restored.field_state.worldEntry(restored.package).?.id);
    restored.field_state.enterRoom(restored.package.roomIndex("va1_room_0").?, .{ .x = 808, .y = 872 });
    for (0..8) |_| {
        _ = try restored.tickWithFieldEvents(.{}, .{});
        if (std.mem.eql(u8, currentRoomName(&restored), "world_a") and restored.field_event == null) break;
    }
    try std.testing.expectEqualStrings("world_a", currentRoomName(&restored));
    try std.testing.expectEqual(@as(i32, 584), restored.field_state.x);
    try std.testing.expectEqual(@as(i32, 392), restored.field_state.y);
    var invalid = saved;
    invalid.world_context.?.entry = "world_b_point_0";
    try std.testing.expectError(error.InvalidSave, invalid.validate(restored));
    var legacy = saved;
    legacy.world_context = null;
    try legacy.apply(&restored);
    try std.testing.expectEqualStrings("world_a_point_0", restored.field_state.worldEntry(restored.package).?.id);
    restored.field_state.setWorldEntry(restored.package, "world_a_point_8");
    restored.field_state.enterRoom(restored.package.roomIndex("va8_room_1").?, .{ .x = 144, .y = 160 });
    restored.field_state.reconcileWorldEntry(restored.package, null);
    try std.testing.expectEqualStrings("world_a_point_8", restored.field_state.worldEntry(restored.package).?.id);
    restored.field_state.setWorldEntry(restored.package, "world_a_point_7");
    restored.field_state.enterRoom(restored.package.roomIndex("va8_room_0").?, .{ .x = 176, .y = 320 });
    for (0..8) |_| {
        _ = try restored.tickWithFieldEvents(.{}, .{});
        if (std.mem.eql(u8, currentRoomName(&restored), "world_a") and restored.field_event == null) break;
    }
    try std.testing.expectEqualStrings("world_a", currentRoomName(&restored));
    try std.testing.expectEqual(@as(i32, 344), restored.field_state.x);
    try std.testing.expectEqual(@as(i32, 456), restored.field_state.y);
    const fixed_return = try journey.Snapshot.capture(restored);
    try fixed_return.validate(restored);
    restored.field_state.setWorldEntry(restored.package, "world_b_point_0");
    restored.field_state.enterRoom(restored.package.roomIndex("vb1_room_0").?, .{ .x = 184, .y = 616 });
    for (0..8) |_| {
        _ = try restored.tickWithFieldEvents(.{}, .{});
        if (std.mem.eql(u8, currentRoomName(&restored), "world_b") and restored.field_event == null) break;
    }
    try std.testing.expectEqualStrings("world_b", currentRoomName(&restored));
    try std.testing.expectEqual(@as(i32, 768), restored.field_state.x);
    try std.testing.expectEqual(@as(i32, 176), restored.field_state.y);
    restored.field_state.setWorldEntry(restored.package, "world_a_point_5");
    restored.field_state.enterRoom(restored.package.roomIndex("va6_room_1").?, .{ .x = 184, .y = 56 });
    try std.testing.expect(restored.package.rooms[restored.field_state.room].canStand(184, 56));
    const arrival = try journey.Snapshot.capture(restored);
    try arrival.validate(restored);
}
