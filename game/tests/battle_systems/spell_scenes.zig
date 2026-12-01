const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const world_battle = h.world_battle;
const combat_session = h.combat_session;
const sourceRoundBoundary = h.sourceRoundBoundary;

test "combat checkpoints rebind imported spell data and refuse a different library" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const scene_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(scene_bytes);
    const packet = try battle.spell_scene.load(allocator, scene_bytes);
    defer packet.deinit();
    var rebound = packet.value;
    var members: [6]battle.Member = undefined;
    var source = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    const old_identity = try combat_session.fingerprint(source);
    try source.attachSpellScenes(&packet.value);
    var identity = try combat_session.fingerprint(source);
    try std.testing.expect(!std.mem.eql(u8, &old_identity, &identity));
    const entry = combat_session.Entry{ .id = "scene-checkpoint", .receipt = "1", .content_id = "fixture", .encounter_id = source.content.encounters[source.encounter].id, .content_fingerprint = &identity };
    var scratch: [6]battle.Member = undefined;
    var draws = rules.Draws{ .prng = .init(17) };
    _ = try draws.next();
    var session = try combat_session.Session.begin(entry, source, &scratch, draws);
    const checkpoint = try session.capture(draws);
    var other_draws = draws;
    other_draws.prng = .init(18);
    try std.testing.expectError(error.RandomStreamMismatch, session.tick(.{}, &other_draws));
    session.state.spell_scenes = &rebound;
    try session.restore(checkpoint, &draws);
    try std.testing.expectEqualDeep(checkpoint.draws, draws);
    try std.testing.expect(session.state.spell_scenes == &rebound);
    session.state.spell_scenes = null;
    try std.testing.expectError(error.CombatContentMismatch, session.restore(checkpoint, &draws));
}

test "imported Firestorm shares the action camera and drives group damage without hitting KO slots" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    for (combat.content.encounters, 0..) |encounter, index| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
        combat.encounter = index;
        combat.startEncounter();
        break;
    };
    try std.testing.expectEqual(@as(usize, 3), combat.enemyCount());
    try combat.attachSpellScenes(&packet.value);
    combat.enemy_hp[0] = 0;
    combat.characterMut(0).rune = fixture.view.systems.?.runeIndex("fire");
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    var firestorm: usize = 0;
    for (fixture.view.systems.?.spells, 0..) |spell, i| if (std.mem.eql(u8, spell.id, "spell_2")) {
        firestorm = i;
    };
    var fallback = combat;
    fallback.spell_scenes = null;
    try fallback.requestRoundCamera(0, 20);
    fallback.advanceActorCamera();
    var continuing = fallback.actor_camera.?;
    try std.testing.expect(fallback.beginSpellAction(0, .{ .index = firestorm, .target = @as(usize, 1) }));
    try std.testing.expectEqualDeep(continuing, fallback.actor_camera.?);
    continuing.advance();
    fallback.advanceActorCamera();
    try std.testing.expectEqualDeep(continuing, fallback.actor_camera.?);
    combat.actions[0] = .{ .spell = .{ .index = firestorm, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    const initial_camera = battle.layout.cameraForTransition(&combat);
    combat.enemy_magic_pulse = .{ .issued_at = combat.camera_ticks -% 1, .delta_q12 = 5 * 4096 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    try std.testing.expectEqualDeep(initial_camera, combat.active.?.scene.?.initial_camera);
    try std.testing.expectEqual(initial_camera.focus[2] + 5, battle.layout.currentCamera(combat).focus[2]);
    try std.testing.expectEqual(@as(u8, 2), combat.active.?.scene.?.target_count);
    const program = packet.value.spells[combat.active.?.scene.?.spell].program.?;
    while (combat.active != null) {
        const tick = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
        for (1..3) |enemy| try std.testing.expectEqual(@as(u16, if (tick < 369) 5000 else 4636), combat.enemy_hp[enemy]);
        try std.testing.expect(combat.spellReaction(combat.partyCount()) == null);
        if (tick == 257) {
            // Accept the next party actor while the spell's focus impulse is due.
            const before = combat.actor_camera.?;
            const cursor = draws.cursor;
            combat.round_camera_choice = 0;
            combat.acted[1] = false;
            combat.coordinator = .{ .stage = .check, .current_actor = 0, .cached = .{ .actor = 1 }, .elapsed = combat.action_ticks };
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqual(.dispatch, combat.coordinator.?.stage);
            try std.testing.expectEqual(cursor, draws.cursor);
            try std.testing.expectEqual(@as(u16, 258), combat.effectTicks());
            const controller = combat.actor_camera.?;
            const round_x = -32 * 4096;
            try std.testing.expectEqual(@as(u16, 19), controller.remaining[0]);
            try std.testing.expectEqual(before.current[0][0] + @divTrunc(round_x - before.current[0][0], 20), controller.current[0][0]);
            const base = controller.sample();
            try std.testing.expectEqualDeep(base, battle.layout.cameraForTransition(&combat));
            var visible = base;
            visible.focus[0] -= 3;
            visible.focus[2] += 5;
            try std.testing.expectEqualDeep(visible, battle.layout.currentCamera(combat));
            const projected = battle.spell_scene.frameWithCamera(&packet.value, &combat.active.?.scene.?, 258, visible);
            const frame = combat.spellSceneFrame();
            try std.testing.expect(projected.count > 0);
            try std.testing.expectEqualDeep(projected.commands[0..projected.count], frame.commands[0..frame.count]);
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqualDeep(combat.actor_camera.?.sample(), battle.layout.currentCamera(combat));
            continue;
        }
        if (tick == 305) {
            const before = combat.actor_camera.?.current[0][0];
            try std.testing.expectEqual(@as(i32, -32 * 4096), before);
            try combat.tickReplay(.{}, &draws);
            const controller = combat.actor_camera.?;
            const request = program.cameras[2];
            try std.testing.expectEqual(request.at, combat.effectTicks());
            try std.testing.expectEqual(request.updates - 1, controller.remaining[0]);
            try std.testing.expectEqual(before + @divTrunc(request.target.focus[0] * 4096 - before, request.updates), controller.current[0][0]);
            try std.testing.expectEqualDeep(controller.sample(), battle.layout.currentCamera(combat));
            continue;
        }
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 434), combat.action_ticks);
    try std.testing.expectEqual(@as(u8, 8), combat.progress.party.at(0).rune_charges[1]);
    try std.testing.expectEqual(@as(u8, 9), combat.progress.party.at(0).rune_charges[0]);
    try std.testing.expectEqual(@as(usize, 1), draws.cursor);
}

test "imported Fog retains enemy bonuses and applies its group modifier only on impact" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    for (combat.content.encounters, 0..) |encounter, index| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
        combat.encounter = index;
        combat.startEncounter();
        break;
    };
    try std.testing.expectEqual(@as(usize, 3), combat.enemyCount());
    try combat.attachSpellScenes(&packet.value);
    combat.enemy_hp[0] = 0;
    const party = combat.partyCount();
    combat.temporary_stats[party].skill_bonus = 70;
    combat.temporary_stats[party + 1] = .{ .skill_bonus = 50, .defense_bonus = 91 };
    combat.temporary_stats[party + 2] = .{ .skill_bonus = -51, .defense_bonus = -7 };
    combat.characterMut(0).rune = fixture.view.systems.?.runeIndex("water");
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    var spell_index: usize = 0;
    for (fixture.view.systems.?.spells, 0..) |spell, i| if (std.mem.eql(u8, spell.id, "spell_10")) {
        spell_index = i;
    };
    var draws = rules.Draws{ .bios_state = 17 };
    for (0..2) |cast| {
        combat.actions = @splat(.defend);
        combat.actions[0] = .{ .spell = .{ .index = spell_index, .target = 0 } };
        combat.acted = @splat(true);
        combat.acted[0] = false;
        combat.phase = .resolving;
        combat.replay_draws = &draws;
        combat.nextAction();
        combat.replay_draws = null;
        const hp = combat.enemy_hp;
        try std.testing.expectEqual(@as(u8, 2), combat.active.?.scene.?.target_count);
        while (combat.active != null) {
            const tick = combat.effectTicks();
            const expected: i16 = if (cast == 0) (if (tick < 223) 50 else 40) else (if (tick < 223) 40 else 32);
            try std.testing.expectEqual(expected, combat.temporary_stats[party + 1].skill_bonus);
            try std.testing.expectEqual(@as(i16, if (cast == 0 and tick < 223) -51 else -expected), combat.temporary_stats[party + 2].skill_bonus);
            try std.testing.expectEqual(@as(i16, 70), combat.temporary_stats[party].skill_bonus);
            try std.testing.expectEqual(@as(i16, 91), combat.temporary_stats[party + 1].defense_bonus);
            try std.testing.expectEqual(@as(i16, -7), combat.temporary_stats[party + 2].defense_bonus);
            try std.testing.expectEqualDeep(hp, combat.enemy_hp);
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(@as(u16, 319), combat.action_ticks);
    }
    try std.testing.expectEqual(@as(u8, 7), combat.progress.party.at(0).rune_charges[1]);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
}

test "Spark launches an ordinary source strike and lets remaining allies follow before enemies" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon_c);
    defer source.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    try sourceRoundBoundary(&combat, source.value);
    combat.content.party_attacks = source.value.party_attacks;
    combat.characterMut(0).rune = fixture.view.systems.?.runeIndex("spark");
    try std.testing.expect(combat.hasRune(0, "spark"));
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .attack = 0 };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.acted[1] = false;
    combat.acted[2] = false;
    for (0..combat.enemyCount()) |i| combat.acted[combat.partyCount() + i] = false;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
    var values: [2048]u15 = @splat(99);
    values[0] = 0;
    var draws = rules.Draws{ .values = &values };
    combat.replay_draws = &draws;
    combat.advanceCoordinator();
    combat.replay_draws = null;
    try std.testing.expect(combat.replay_unsupported == null);
    try std.testing.expect(combat.party_strikes[0] != null);
    try std.testing.expect(combat.spark_pending);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
    var saw_first = false;
    var ticks: usize = 0;
    while (combat.spark_pending and ticks < 500) : (ticks += 1) {
        if (combat.acted[1] and !combat.acted[2]) saw_first = true;
        for (0..combat.enemyCount()) |i| try std.testing.expect(!combat.acted[combat.partyCount() + i]);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expect(ticks < 500);
    try std.testing.expect(saw_first);
    try std.testing.expect(combat.acted[1] and combat.acted[2]);
    try std.testing.expect(!combat.spark_pending);
}
