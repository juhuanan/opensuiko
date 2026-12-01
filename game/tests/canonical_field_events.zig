const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const party_session = @import("party_session");
const event_runtime = @import("event_runtime");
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
const canonical_field_packet = @import("canonical/field_packet.zig");
const canonicalFieldPacket = canonical_field_packet.canonicalFieldPacket;
const canonicalFieldRoom = canonical_field_packet.canonicalFieldRoom;
const canonical_harness = @import("canonical/harness.zig");
const CanonicalHarness = canonical_harness.CanonicalHarness;

test "canonical dialogue choice branches have a fresh prompt on every incoming path" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const packet = try canonicalFieldPacket(allocator);
    const Visit = struct { pc: usize, prompt: bool };
    var work: std.ArrayList(Visit) = .empty;
    var branches: usize = 0;
    var programs: usize = 0;
    var failures: usize = 0;
    for (packet.rooms) |room| for (room.content.programs) |program| {
        for (program.commands) |cmd| {
            if (cmd.kind == .branch_choice) break;
        } else continue;
        programs += 1;
        const seen = try allocator.alloc([2]bool, program.commands.len);
        @memset(seen, .{ false, false });
        try work.append(allocator, .{ .pc = 0, .prompt = false });
        while (work.pop()) |visit| {
            const prior = &seen[visit.pc];
            if (prior[@intFromBool(visit.prompt)]) continue;
            const cmd = program.commands[visit.pc];
            if (cmd.kind == .branch_choice) {
                if (!prior[0] and !prior[1]) branches += 1;
                if (!visit.prompt) {
                    std.debug.print("Missing fresh dialogue choice in {s} at command {d}\n", .{ program.id, visit.pc });
                    failures += 1;
                }
            }
            prior[@intFromBool(visit.prompt)] = true;
            const prompt = cmd.kind == .choice or (visit.prompt and cmd.kind != .branch_choice);
            if (cmd.targets) |targets| for (targets) |pc| try work.append(allocator, .{ .pc = pc, .prompt = prompt });
            for ([_]?u16{ cmd.target, cmd.escape_target, cmd.defeat_target, cmd.failure_target, if (cmd.inventory) |edit| edit.failure_target else null }) |target| {
                if (target) |pc| try work.append(allocator, .{ .pc = pc, .prompt = prompt });
            }
            if ((cmd.targets == null or cmd.kind == .branch_choice) and cmd.kind != .jump and cmd.kind != .end_stream and cmd.kind != .room_transition and cmd.kind != .world_transition)
                try work.append(allocator, .{ .pc = visit.pc + 1, .prompt = prompt });
        }
    };
    std.debug.print("Checked {d} reachable dialogue branches in {d} programs across {d} rooms\n", .{ branches, programs, packet.rooms.len });
    try std.testing.expect(branches > 0);
    try std.testing.expectEqual(@as(usize, 0), failures);
}

test "Kouan wheel spin programs retain their four packaged sound commands" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const room = try canonicalFieldRoom(arena.allocator(), "vb3_room_28");
    for ([_][]const u8{ "vb3_room_28_e02_ordinary", "vb3_room_28_e04_ordinary" }) |id| {
        const spin = room.content.program(id) orelse return error.MissingWheelSpin;
        var cues: usize = 0;
        for (spin.commands) |command| {
            if (command.kind == .play_sound and command.cue == 0x052a) cues += 1;
        }
        try std.testing.expectEqual(@as(usize, 4), cues);
    }
}

test "canonical field payment and dock encounters follow the original branches" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;

    for ([_]u32{ 199, 200, 201, 0 }, [_]u8{ 0, 0, 1, 1 }) |balance, reply| {
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        const street = state.package.roomIndex("vd1_room_0").?;
        setScenarioBit(&state, 0xCF, 2);
        state.combat.progress.money = balance;
        state.field_state.progress.money = balance;
        state.field_state.enterRoom(street, .{ .x = 376, .y = 456 });
        state.enterEncounterRoom();
        try state.initializeRoomVisit();
        const rooms = state.room_battles.?;
        const binding = rooms.bindingFor("vd1_room_0").?;
        const residents = rooms.settledForVisit(binding, state.field_state.room_entries) orelse return error.MissingMealStaging;
        for ([_]u8{ 2, 5, 7, 8, 10 }) |entity| {
            const position = binding.interactionPosition(entity, &residents.state) orelse continue;
            try std.testing.expectEqual(field.Point{ .x = 2032, .y = 2032 }, position);
        }
        try std.testing.expectEqual(field.Point{ .x = 2032, .y = 2032 }, binding.interactionPosition(5, &residents.state).?);
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
        const meal = state.field_event orelse return error.MissingVincentMeal;
        try std.testing.expectEqualStrings("vd1_room_0_e00_interaction", meal.session.instance.?.program_id);
        var cursor: usize = 0;
        var lines = [_]ExpectedLine{ .{ .phrase = if (reply == 0) "Aha, we are both" else "Oh, even you think" }, .{ .phrase = "Lost 200 bits" } };
        try std.testing.expectEqual(@as(usize, 1), try drainFieldEventObserving(&state, &.{reply}, &cursor, &lines));
        try std.testing.expect(lines[0].seen);
        try std.testing.expectEqual(balance >= 200, lines[1].seen);
        try std.testing.expect(scenarioBitSet(&state, 0xC3, 0x10));
        try std.testing.expectEqual(balance < 200, scenarioBitSet(&state, 0xC3, 0x20));
        const remaining = if (balance < 200) balance else balance - 200;
        try std.testing.expectEqual(remaining, state.combat.progress.money);
        try std.testing.expectEqual(remaining, state.field_state.progress.money);
        if (balance < 200) {
            try std.testing.expectEqualStrings("vd1_room_6", currentRoomName(&state));
            try std.testing.expectEqual(field.Point{ .x = 240, .y = 80 }, field.Point{ .x = state.field_state.x, .y = state.field_state.y });
            _ = try state.tickWithFieldEvents(.{}, .{});
            var dishes = [_]ExpectedLine{.{ .phrase = "Why should we have to wash" }};
            _ = try drainFieldEventObserving(&state, &.{}, &cursor, &dishes);
            try std.testing.expect(dishes[0].seen);
            try std.testing.expect(scenarioBitSet(&state, 0xC3, 0x40));
        } else {
            try std.testing.expectEqual(field.Point{ .x = 376, .y = 480 }, field.Point{ .x = state.field_state.x, .y = state.field_state.y });
        }
        try std.testing.expectEqual(street, state.field_state.room);
        state.field_state.enterRoom(street, .{ .x = 376, .y = 456 });
        state.enterEncounterRoom();
        try state.initializeRoomVisit();
        const returned = (try rooms.constructActorsForVisit(binding, state.field_state.progress.story.scenario.?, state.field_state.room_entries)).?;
        try std.testing.expectEqual(field.Point{ .x = 400, .y = 480 }, binding.interactionPosition(5, &returned).?);
        state.field_state.facing = .up;
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
        try std.testing.expect(state.field_event == null);
        try std.testing.expectEqual(remaining, state.field_state.progress.money);
        if (balance == 199 or balance == 200) {
            const snapshot = try journey.Snapshot.capture(state);
            const bytes = try journey.encodeSnapshot(harness.allocator, &snapshot);
            defer harness.allocator.free(bytes);
            var restored_members: [battle.Party.roster_capacity]battle.Member = undefined;
            var restored = try harness.newState(&restored_members);
            defer restored.deinitActiveModes();
            const decoded = try journey.decodeSnapshot(harness.allocator, bytes, restored);
            defer decoded.deinit();
            try decoded.value.apply(&restored);
            try std.testing.expectEqual(remaining, restored.field_state.progress.money);
            try std.testing.expect(scenarioBitSet(&restored, 0xC3, 0x10));
            try std.testing.expectEqual(balance < 200, scenarioBitSet(&restored, 0xC3, 0x40));
            _ = try restored.tickWithFieldEvents(.{}, .{});
            _ = try restored.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
            try std.testing.expect(restored.field_event == null);
        }
    }

    // The informant returns the largest offer. The script tests that balance
    // and deliberately omits the deduction found on the three smaller offers.
    for ([_]u32{ 100, 300, 10000, 25000 }, 0..) |fee, option| for ([_]u32{ fee - 1, fee }) |balance| {
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        state.combat.progress.money = balance;
        state.field_state.progress.money = balance;
        state.field_state.enterRoom(state.package.roomIndex("ve3_room_24").?, .{ .x = 256, .y = 176 });
        state.enterEncounterRoom();
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
        const encounter = state.field_event orelse return error.MissingInformant;
        try std.testing.expectEqualStrings("ve3_room_24_e00_interaction", encounter.session.instance.?.program_id);
        var lines = [_]ExpectedLine{ .{ .phrase = "I know you're almost" }, .{ .phrase = "I'll return the money" } };
        var cursor: usize = 0;
        try std.testing.expectEqual(@as(usize, 2), try drainFieldEventObserving(&state, &.{ 0, @intCast(option) }, &cursor, &lines));
        try std.testing.expectEqual(balance < fee, lines[0].seen);
        try std.testing.expectEqual(balance == 25000, lines[1].seen);
        try std.testing.expectEqual(if (balance < fee or option == 3) balance else 0, state.combat.progress.money);
    };

    for ([_]bool{ false, true }) |staged| {
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        setScenarioBit(&state, 15, 2);
        const rooms = state.room_battles.?;
        const dock = state.package.roomIndex("vb5ag_room_0").?;
        const binding = rooms.bindingFor("vb5ag_room_0").?;
        state.field_state.enterRoom(dock, if (staged) .{ .x = 136, .y = 312 } else .{ .x = 128, .y = 272 });
        state.enterEncounterRoom();
        if (staged) {
            try state.initializeRoomVisit();
            var actors = (try rooms.constructActorsForVisit(binding, state.field_state.progress.story.scenario.?, state.field_state.room_entries)).?;
            try std.testing.expectEqual(field.Point{ .x = 2040, .y = 2040 }, binding.interactionPosition(4, &actors).?);
            state.field_state.facing = .up;
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
            try std.testing.expect(state.field_event == null);
            // Supply a staged actor as the precondition for the alternate talk
            // path. The ordinary shoreline trigger exercises its own source placement.
            try actors.place(binding.ordinary.?, "vb5ag_room_0_actor_04_004", 136, 304);
            rooms.settled_actors = .{ .room = binding.room, .visit = state.field_state.room_entries, .state = try actors.settle(binding.ordinary.?, binding.animations) };
            _ = try state.tickWithFieldEvents(.{}, .{});
        }
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = staged } }, .{});
        const rescue = state.field_event orelse return error.MissingKirkisDockEncounter;
        try std.testing.expectEqualStrings(if (staged) "vb5ag_room_0_e04_interaction" else "vb5ag_room_0_e09_ordinary", rescue.session.instance.?.program_id);
        _ = try drainFieldEvent(&state, &.{});
        try std.testing.expectEqualStrings("vb5a2_room_0", currentRoomName(&state));
        try std.testing.expectEqual(field.Point{ .x = 80, .y = 232 }, field.Point{ .x = state.field_state.x, .y = state.field_state.y });
        try std.testing.expect(scenarioBitSet(&state, 15, 4));
    }
}

test "canonical interactions honor live room flag predicates before dispatch" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    for ([_]struct { room: []const u8, entity: u8, mask: u8 }{
        .{ .room = "va1_room_3", .entity = 12, .mask = 1 },
        .{ .room = "va1_room_7", .entity = 6, .mask = 2 },
    }) |sample| {
        var binding = state.room_battles.?.bindingFor(sample.room).?;
        var party_ids: [6]u8 = undefined;
        for (state.field_state.progress.party.items(), 0..) |member, i| party_ids[i] = state.combat.integration.?.host.characterId(member.id).?;
        binding.party = party_ids[0..state.field_state.progress.party.len];
        const construction = try binding.constructRoomActors(state.field_state.progress.story.scenario.?);
        state.field_state.enterRoom(state.package.roomIndex(sample.room).?, .{ .x = 80, .y = 80 });
        state.field_state.local_flags.values[5] = 0;
        try std.testing.expectError(error.UnavailableFieldInteraction, @import("field_events").Session.beginInteraction(binding, state.field_state, 1, sample.entity, construction));
        state.field_state.local_flags.values[5] = sample.mask ^ 3;
        try std.testing.expectError(error.UnavailableFieldInteraction, @import("field_events").Session.beginInteraction(binding, state.field_state, 1, sample.entity, construction));
        state.field_state.local_flags.values[5] |= sample.mask;
        const interaction = try @import("field_events").Session.beginInteraction(binding, state.field_state, 1, sample.entity, construction);
        try std.testing.expectEqual(sample.entity, binding.content.program(interaction.instance.?.program_id).?.entity);
        const saved = try journey.Snapshot.capture(state);
        // Snapshot validation also requires an actual walkable standing point.
        const room = state.package.rooms[state.field_state.room];
        const floor = std.mem.indexOfScalar(u8, room.walkable, '1').?;
        const columns: usize = @intCast(@divExact(room.width, 8));
        var valid_save = saved;
        valid_save.x = @intCast(floor % columns * 8);
        valid_save.y = @intCast(floor / columns * 8);
        var fresh_members: [battle.Party.roster_capacity]battle.Member = undefined;
        var restored = try harness.newState(&fresh_members);
        try valid_save.apply(&restored);
        const restored_construction = try binding.constructRoomActors(restored.field_state.progress.story.scenario.?);
        _ = try @import("field_events").Session.beginInteraction(binding, restored.field_state, 1, sample.entity, restored_construction);
        restored.field_state.local_flags.values[5] &= ~sample.mask;
        try std.testing.expectError(error.UnavailableFieldInteraction, @import("field_events").Session.beginInteraction(binding, restored.field_state, 1, sample.entity, restored_construction));
    }
}

test "canonical source eligibility gates use live castle tier and recruitment flags" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    var binding = state.room_battles.?.bindingFor("vb1_room_4").?;
    const party_ids = [_]u8{state.combat.integration.?.host.characterId(state.field_state.progress.party.at(0).id).?};
    binding.party = &party_ids;
    const room_index = state.package.roomIndex(binding.room).?;
    const room = state.package.rooms[room_index];
    const floor = std.mem.indexOfScalar(u8, room.walkable, '1').?;
    const columns: usize = @intCast(@divExact(room.width, 8));
    state.field_state.enterRoom(room_index, .{ .x = @intCast(floor % columns * 8), .y = @intCast(floor / columns * 8) });
    state.field_state.progress.story.scenario.?.castle_tier = 0;
    var construction = try binding.constructRoomActors(state.field_state.progress.story.scenario.?);
    try std.testing.expectError(error.UnavailableFieldInteraction, @import("field_events").Session.beginInteraction(binding, state.field_state, 1, 1, construction));
    state.field_state.progress.story.scenario.?.castle_tier = 1;
    construction = try binding.constructRoomActors(state.field_state.progress.story.scenario.?);
    _ = try @import("field_events").Session.beginInteraction(binding, state.field_state, 1, 1, construction);
    state.combat.progress = state.field_state.progress;
    const saved = try journey.Snapshot.capture(state);
    var fresh_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&fresh_members);
    try saved.apply(&restored);
    _ = try @import("field_events").Session.beginInteraction(binding, restored.field_state, 1, 1, try binding.constructRoomActors(restored.field_state.progress.story.scenario.?));
    state.field_state.progress.story.scenario.?.castle_tier = 2;
    setScenarioBit(&state, 14, 16);
    construction = try binding.constructRoomActors(state.field_state.progress.story.scenario.?);
    try std.testing.expectError(error.UnavailableFieldInteraction, @import("field_events").Session.beginInteraction(binding, state.field_state, 1, 5, construction));
    binding.party = &.{30};
    construction = try binding.constructRoomActors(state.field_state.progress.story.scenario.?);
    _ = try @import("field_events").Session.beginInteraction(binding, state.field_state, 1, 5, construction);
    binding = state.room_battles.?.bindingFor("vb2_room_8").?;
    binding.party = &party_ids;
    state.field_state.enterRoom(state.package.roomIndex(binding.room).?, .{ .x = 176, .y = 120 });
    setScenarioBit(&state, 12, 1);
    construction = try binding.constructRoomActors(state.field_state.progress.story.scenario.?);
    var session: @import("field_events").Session = undefined;
    for ([_]u8{ 0, 1, 3, 5 }) |flags| {
        state.field_state.progress.story.scenario.?.recruit_flags[32] = flags;
        const admitted = try @import("field_events").Session.beginRoomEvent(&session, binding, state.field_state, 1, if (construction) |*actors| actors else null, .ordinary, null);
        try std.testing.expectEqual(flags == 1 or flags == 5, admitted);
        if (admitted) try std.testing.expectEqualStrings("vb2_room_8_e01_ordinary", session.instance.?.program_id);
    }
}

test "canonical money predicates read current field funds before interaction" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    var binding = state.room_battles.?.bindingFor("vb6_room_12").?;
    const party_ids = [_]u8{state.combat.integration.?.host.characterId(state.field_state.progress.party.at(0).id).?};
    binding.party = &party_ids;
    const room_index = state.package.roomIndex(binding.room).?;
    const room = state.package.rooms[room_index];
    const floor = std.mem.indexOfScalar(u8, room.walkable, '1').?;
    const columns: usize = @intCast(@divExact(room.width, 8));
    state.field_state.enterRoom(room_index, .{ .x = @intCast(floor % columns * 8), .y = @intCast(floor / columns * 8) });
    setScenarioBit(&state, 19, 8);
    state.field_state.progress.story.scenario.?.castle_tier = 2;
    const construction = try binding.constructRoomActors(state.field_state.progress.story.scenario.?);
    for ([_]u32{ 0, 9999, 10000, 999999, 9999 }) |money| {
        state.field_state.progress.money = money;
        if (money < 10000) {
            try std.testing.expectError(error.UnavailableFieldInteraction, @import("field_events").Session.beginInteraction(binding, state.field_state, 1, 3, construction));
        } else {
            const interaction = try @import("field_events").Session.beginInteraction(binding, state.field_state, 1, 3, construction);
            try std.testing.expectEqualStrings("vb6_room_12_e03_interaction", interaction.instance.?.program_id);
        }
    }
    state.field_state.progress.money = 10000;
    state.combat.progress = state.field_state.progress;
    const saved = try journey.Snapshot.capture(state);
    var fresh_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&fresh_members);
    try saved.apply(&restored);
    _ = try @import("field_events").Session.beginInteraction(binding, restored.field_state, 1, 3, try binding.constructRoomActors(restored.field_state.progress.story.scenario.?));
}

test "canonical shared conversations use source props and fixed live actor ownership" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    var binding = state.room_battles.?.bindingFor("vb2_room_5").?;
    const party_ids = [_]u8{state.combat.integration.?.host.characterId(state.field_state.progress.party.at(0).id).?};
    binding.party = &party_ids;
    state.field_state.enterRoom(state.package.roomIndex(binding.room).?, .{ .x = 112, .y = 152 });
    var actors = (try binding.constructRoomActors(state.field_state.progress.story.scenario.?)).?;
    var interaction = try @import("field_events").Session.beginInteraction(binding, state.field_state, 1, 11, actors);
    try std.testing.expectEqualStrings("vb2_room_5_e11_interaction", interaction.instance.?.program_id);
    const point = binding.interactionPosition(11, &actors).?;
    for (0..8) |_| {
        if (interaction.boxes[0].anchor != null) break;
        _ = try interaction.tick(binding, &state.field_state, false);
    }
    try std.testing.expectEqual(field.Point{ .x = point.x + 8, .y = point.y - 24 }, interaction.boxes[0].anchor.?);
    const program = binding.content.program("vb2_room_5_e11_interaction").?;
    try actors.release(binding.ordinary.?, program.owner_actors.?[0]);
    try std.testing.expectError(error.IneligibleFieldInteraction, @import("field_events").Session.beginInteraction(binding, state.field_state, 2, 11, actors));
    state.field_state.progress.story.scenario.?.recruit_flags[92] = 1;
    actors = (try binding.constructRoomActors(state.field_state.progress.story.scenario.?)).?;
    try std.testing.expectError(error.IneligibleFieldInteraction, @import("field_events").Session.beginInteraction(binding, state.field_state, 2, 11, actors));
    const prop = binding.population.entities[9];
    try std.testing.expectEqual(.event, prop.record_role);
    try std.testing.expect(prop.source_character_id == null and !prop.population_candidate);
    const notice = try @import("field_events").Session.beginInteraction(binding, state.field_state, 3, 9, actors);
    try std.testing.expectEqualStrings("vb2_room_5_e09_interaction", notice.instance.?.program_id);
}

test "canonical level predicates use live roster levels and select the source fallback" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    for ([_]u8{ 34, 35 }) |level| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "kirkis");
        state.combat.characterMut(1).level = level;
        setScenarioBit(&state, 19, 8);
        setScenarioBit(&state, 160, 8);
        state.field_state.progress.story.scenario.?.castle_tier = 2;
        state.combat.progress = state.field_state.progress;
        state.field_state.enterRoom(state.package.roomIndex("vb6_room_12").?, .{ .x = 152, .y = 80 });
        try std.testing.expect(state.package.rooms[state.field_state.room].canStand(152, 80));
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
        const owner = state.field_event orelse return error.MissingLevelInteraction;
        try std.testing.expectEqualStrings(if (level == 34) "vb6_room_12_e06_interaction" else "vb6_room_12_e05_interaction", owner.session.instance.?.program_id);
        try std.testing.expectEqual(level, owner.binding.character_levels.?[4]);
        try std.testing.expectEqual(state.combat.characterAt(0).level, owner.binding.character_levels.?[8]);
        if (level == 35) {
            var missing = owner.binding.*;
            missing.character_levels = null;
            try std.testing.expectError(error.MissingFieldCharacterLevels, @import("field_events").Session.beginInteraction(missing, state.field_state, 99, 5, owner.session.ordinary_actors));
            var invalid = owner.binding.character_levels.?.*;
            invalid[4] = 100;
            missing.character_levels = &invalid;
            try std.testing.expectError(error.InvalidFieldCharacterLevel, missing.validateContext());
        }
    }
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    var seeded = try party_session.catalogue.materializeBound(state.combat.content.characterRules(), state.party_catalog.?, "kirkis", state.party_bindings);
    seeded.owned.level = 37;
    try state.retainReserve(seeded.owned);
    const saved = try journey.Snapshot.capture(state);
    var fresh_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&fresh_members);
    try saved.apply(&restored);
    _ = try restored.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(@as(u8, 37), restored.room_battles.?.character_levels[4]);
    for (restored.party_catalog.?.characters) |character| {
        if (character.source_character_id == 4 or character.source_character_id == 8) continue;
        try std.testing.expectEqual(character.seed.level, restored.room_battles.?.character_levels[character.source_character_id]);
    }
    try std.testing.expectEqual(@as(u8, 0), restored.room_battles.?.character_levels[255]);
}

test "Sarady inn staff are available after the tea scene" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    setScenarioBit(&state, 8, 4);
    const before_tea = state.field_state.progress.story.scenario.?;
    state.field_state.enterRoom(state.package.roomIndex("va8_room_10").?, .{ .x = 312, .y = 224 });
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqualStrings("va8_room_10_e03_ordinary", state.field_event.?.session.instance.?.program_id);
    _ = try drainFieldEvent(&state, &.{1});
    try std.testing.expect(scenarioBitSet(&state, 8, 8));

    const rooms = state.room_battles.?;
    const binding = rooms.active_binding;
    try std.testing.expectEqualStrings("va8_room_10", binding.room);
    try std.testing.expect(rooms.settledForVisit(binding, state.field_state.room_entries) == null);
    var old_save = try journey.Snapshot.capture(state);
    const old_actors = (try binding.constructRoomActors(before_tea)).?;
    old_save.room_actors = try old_actors.settle(binding.ordinary.?, binding.animations);
    try old_save.apply(&state);
    state.bind();
    try std.testing.expect(rooms.settledForVisit(binding, state.field_state.room_entries) == null);
    try walkTo(allocator, &state, null, 232, 176, &.{});
    try interactFacing(&state, .right, &.{});
    try std.testing.expect(scenarioBitSet(&state, 8, 16));
    try walkTo(allocator, &state, null, 304, 176, &.{});
    try interactFacing(&state, .left, &.{});
    try std.testing.expect(scenarioBitSet(&state, 8, 32));
}

test "canonical source chest preserves acquisition message and retries full bags" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    for (0..state.combat.partyCount()) |member| state.combat.characterMut(member).loadout = .{};
    for (state.combat.progress.party.items()) |member| for (&member.inventory.slots) |*slot| {
        slot.* = .{ .id = .medicine, .uses = 6 };
    };
    state.field_state.progress = state.combat.progress;
    setScenarioBit(&state, 3, 32);
    const room_index = state.package.roomIndex("va2_room_3").?;
    const room = state.package.rooms[room_index];
    try std.testing.expect(room.canStand(512, 296));
    state.field_state.enterRoom(room_index, .{ .x = 512, .y = 296 });
    _ = try state.tickWithFieldEvents(.{}, .{});
    const open_chest: pause_menu.Input = .{ .field = .{ .action = true, .direction = .up } };
    for ([_]bool{ true, false }) |full| {
        if (!full) state.field_state.progress.party.at(0).inventory.remove(0);
        _ = try state.tickWithFieldEvents(open_chest, .{});
        const owner = state.field_event orelse return error.MissingChestInteraction;
        try std.testing.expectEqualStrings("va2_room_3_e27_interaction", owner.session.instance.?.program_id);
        var anchored = false;
        for (0..2000) |tick| {
            const session = (state.field_event orelse break).session;
            if (!anchored and session.boxes[0].phase == .opening) {
                try std.testing.expectEqual(session.hero.x + 8, session.boxes[0].anchor.?.x);
                try std.testing.expectEqual(session.hero.y - 24, session.boxes[0].anchor.?.y);
                anchored = true;
            }
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = tick % 2 == 0 } }, .{});
        }
        try std.testing.expect(state.field_event == null and anchored);
        const flag_set = state.field_state.progress.story.scenario.?.scenario[172] & 0x10 != 0;
        try std.testing.expectEqual(!full, flag_set);
        for (state.field_state.progress.party.items()) |member| try std.testing.expectEqual(@as(usize, 9), member.inventory.count());
    }
    _ = try state.tickWithFieldEvents(open_chest, .{});
    try std.testing.expect(state.field_event == null);
}

test "canonical item predicates use active bags and equipped gear" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    for ([_]bool{ false, true }) |equipped| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        inline for (.{ .head, .body, .shield, .accessory_one, .accessory_two }) |slot| try state.combat.equipSlot(0, slot, null);
        state.combat.progress.party.at(0).inventory = .{};
        try std.testing.expect(try state.combat.progress.party.at(0).inventory.receive(.medicine));
        try std.testing.expect(try state.combat.progress.party.at(0).inventory.receive(.bandanna));
        try state.combat.equipSlot(0, .head, if (equipped) state.combat.gearIndex(.bandanna).? else null);
        state.field_state.progress = state.combat.progress;
        var reserve = try party_session.catalogue.materializeBound(state.combat.content.characterRules(), state.party_catalog.?, "kirkis", state.party_bindings);
        reserve.owned.loadout = .{};
        reserve.owned.member.inventory = .{};
        try std.testing.expect(try reserve.owned.member.inventory.receive(.antitoxin));
        try state.retainReserve(reserve.owned);
        state.field_state.enterRoom(state.package.roomIndex("vb2_room_5").?, .{ .x = 112, .y = 152 });
        _ = try state.tickWithFieldEvents(.{}, .{});
        var binding = state.room_battles.?.active_binding;
        try std.testing.expectEqualStrings("vb2_room_5", binding.room);
        const presence = binding.item_presence.?;
        try std.testing.expect(std.mem.indexOfScalar(u16, presence.carried, field.items.Id.medicine.sourceId()) != null);
        try std.testing.expect(std.mem.indexOfScalar(u16, presence.carried, field.items.Id.antitoxin.sourceId()) == null);
        try std.testing.expectEqual(equipped, std.mem.indexOfScalar(u16, presence.equipped, field.items.Id.bandanna.sourceId()) != null);
        const entities = try allocator.dupe(@TypeOf(binding.population.entities[0]), binding.population.entities);
        defer allocator.free(entities);
        binding.population.entities = entities;
        const programs = try allocator.dupe(event_runtime.Program, binding.content.programs);
        defer allocator.free(programs);
        binding.content.programs = programs;
        const program_index = for (programs, 0..) |program, index| {
            if (program.entity == 9) break index;
        } else return error.MissingItemQueryFixture;
        const construction = try binding.constructRoomActors(state.field_state.progress.story.scenario.?);
        for ([_]struct { id: field.items.Id, require_equipped: bool, matches: bool }{
            .{ .id = .medicine, .require_equipped = false, .matches = true },
            .{ .id = .medicine, .require_equipped = true, .matches = false },
            .{ .id = .bandanna, .require_equipped = false, .matches = true },
            .{ .id = .bandanna, .require_equipped = true, .matches = equipped },
            .{ .id = .antitoxin, .require_equipped = false, .matches = false },
        }) |query| {
            const selection = [_]event_runtime.Selection{.{ .kind = .has_item, .index = @intCast(query.id.sourceId()), .require_key = query.require_equipped }};
            programs[program_index].selection = &selection;
            const terms = [_]@TypeOf(entities[9].event_selection.terms[0]){ .{ .kind = .interaction }, .{ .kind = .has_item, .item_id = query.id.sourceId(), .require_key = query.require_equipped } };
            entities[9].event_selection.terms = &terms;
            if (query.matches) {
                _ = try @import("field_events").Session.beginInteraction(binding, state.field_state, 1, 9, construction);
                var missing = binding;
                missing.item_presence = null;
                try std.testing.expectError(error.MissingFieldItemPresence, @import("field_events").Session.beginInteraction(missing, state.field_state, 1, 9, construction));
            } else {
                try std.testing.expectError(error.UnavailableFieldInteraction, @import("field_events").Session.beginInteraction(binding, state.field_state, 1, 9, construction));
            }
        }
        for (state.shared_item_catalogue.?.items) |row| if (row.controller.tag) |tag| {
            const id = std.meta.stringToEnum(field.items.Id, tag).?;
            try std.testing.expectEqual(row.source_item_id, id.sourceId());
            try std.testing.expectEqual(row.equipment_slot != null, id.equipment());
        };
    }
}
