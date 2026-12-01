const std = @import("std");
const battle = @import("battle");
const field = @import("field");
const allocator = std.testing.allocator;

test "Flaming particle replay exhaustion rolls back time RNG and game state" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const packet = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer packet.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, 17);
    try state.attachSpellScenes(&packet.value);
    const id = packet.value.indexOf("spell_1").?;
    var setup = battle.systems.Draws{ .bios_state = 17 };
    const instance = try battle.spell_scene.Instance.begin(&packet.value, id, .{ 120, 50, 0 }, .{ -120, 40, 0 }, battle.drops.initial_camera, &setup);
    state.phase = .resolving;
    state.active = .{ .actor = 0, .target = state.partyCount(), .kind = .cast, .spell = 0, .scene = instance };
    state.action_ticks = 64;
    const before = state;
    const tape: [79]u15 = @splat(100);
    var draws = battle.systems.Draws{ .values = &tape };
    try std.testing.expectError(error.RandomInputExhausted, state.tickReplay(.{}, &draws));
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    try std.testing.expectEqual(before.action_ticks, state.action_ticks);
    try std.testing.expectEqualDeep(before.active, state.active);
    try std.testing.expect(before.progress.equal(state.progress));
}

test "imported spells dispatch normally apply once at source impact and return the camera" {
    const host = try battle.IntegrationHost.init(allocator);
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const packet = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer packet.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    for ([_]usize{ 0, 2 }) |spell| {
        var members: [6]battle.Member = undefined;
        var state = try battle.State.init(content.value, rules.value, &members, 17);
        state.integration = .{ .host = host };
        try state.attachSpellScenes(&packet.value);
        state.characterMut(0).rune = if (spell == 0) 0 else 1;
        state.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        state.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
        state.progress.party.at(1).hp = 35;
        const target = if (spell == 0) state.partyCount() else 1;
        const hp = state.hp(target);
        state.actions = @splat(.defend);
        state.actions[0] = .{ .spell = .{ .index = spell, .target = if (spell == 0) 0 else 1 } };
        state.acted = @splat(true);
        state.acted[0] = false;
        state.phase = .resolving;
        state.nextAction();
        try std.testing.expect(state.hasSpellScene());
        const impact = state.impactTick();
        try std.testing.expectEqual(@as(u16, if (spell == 0) 294 else 306), impact);
        while (state.active != null) {
            if (state.effectTicks() < impact) try std.testing.expectEqual(hp, state.hp(target));
            state.tick(.{});
        }
        try std.testing.expect(if (spell == 0) state.hp(target) < hp else state.hp(target) > hp);
        try std.testing.expectEqual(@as(u8, 8), state.progress.party.at(0).rune_charges[0]);
        const after = state.hp(target);
        state.openAfterRound();
        for (0..31) |_| state.tick(.{});
        try std.testing.expectEqualDeep(battle.drops.initial_camera, battle.layout.currentCamera(state));
        for (0..10) |_| state.tick(.{});
        try std.testing.expectEqual(after, state.hp(target));
    }
}

test "Flaming target recoil starts with the burst before damage and leaves other actors alone" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer parsed.deinit();
    const packet = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer packet.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(parsed.value, rules.value, &members, 17);
    try state.attachSpellScenes(&packet.value);
    var draws = battle.systems.Draws{ .bios_state = 17 };
    const scene = try battle.spell_scene.Instance.begin(&packet.value, packet.value.indexOf("spell_1").?, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    state.active = .{ .actor = 0, .target = state.partyCount(), .kind = .cast, .spell = 0, .scene = scene };
    const hp = state.hp(state.partyCount());
    state.action_ticks = 224;
    try std.testing.expect(state.spellReaction(state.partyCount()) == null);
    for ([_]u16{ 225, 226, 227, 231, 232, 236, 237, 247, 252, 257, 260 }) |tick| {
        state.action_ticks = tick;
        const reaction = state.spellReaction(state.partyCount()).?;
        const expected: [2]i16 = if (tick < 227) .{ 0, 0 } else if (tick >= 257) .{ 0, 5 } else if (((tick - 227) / 5) % 2 == 0) .{ -5, 0 } else .{ 0, 5 };
        try std.testing.expectEqualDeep(expected, reaction.offset);
        try std.testing.expect(reaction.entry != null);
        try std.testing.expect(state.spellReaction(0) == null);
        const layout = battle.layout.actorLayout(state, state.partyCount());
        const entry = packet.value.entries[reaction.entry.?];
        const home = battle.layout.position(state, state.partyCount());
        try std.testing.expectApproxEqAbs(home.x + @as(f32, if (expected[0] < 0) -10 else 0), layout.point.x, 0.01);
        try std.testing.expectApproxEqAbs(home.y + @as(f32, if (expected[1] > 0) 10 else 0), layout.point.y, 0.01);
        try std.testing.expectEqual(entry.x, layout.sprite.rect.x);
        try std.testing.expectEqual(-entry.dx, layout.sprite.anchor_x);
        try std.testing.expectEqual(hp, state.hp(state.partyCount()));
    }
    state.action_ticks = 261;
    try std.testing.expect(state.spellReaction(state.partyCount()) == null);
    state.active.?.scene.?.spell = packet.value.indexOf("spell_9").?;
    state.action_ticks = 225;
    try std.testing.expect(state.spellReaction(state.partyCount()) == null);
}

test "imported hit palettes cycle and restore without changing recoil or random state" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    const packet = &parsed.value;
    var draws = battle.systems.Draws{ .bios_state = 17 };
    const instance = try battle.spell_scene.Instance.begin(packet, packet.indexOf("spell_1").?, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    const pose = packet.hurt_poses[0];
    const Case = struct { tick: u16, palette: ?u8 };
    for ([_]Case{ .{ .tick = 225, .palette = null }, .{ .tick = 226, .palette = 0 }, .{ .tick = 228, .palette = 0 }, .{ .tick = 229, .palette = 1 }, .{ .tick = 232, .palette = 1 }, .{ .tick = 233, .palette = 2 }, .{ .tick = 236, .palette = 2 }, .{ .tick = 237, .palette = 0 }, .{ .tick = 256, .palette = 1 }, .{ .tick = 257, .palette = null }, .{ .tick = 260, .palette = null } }) |case| {
        const reaction = battle.spell_scene.reactionAt(packet, &instance, case.tick, pose.id).?;
        try std.testing.expectEqual(if (case.palette) |index| pose.flash_entries.?[index] else pose.entry, reaction.entry.?);
    }
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    var invalid = parsed.value;
    const poses = try allocator.dupe(battle.spell_scene.HurtPose, packet.hurt_poses);
    defer allocator.free(poses);
    poses[0].flash_entries.?[0] = 4095;
    invalid.hurt_poses = poses;
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
    poses[0] = packet.hurt_poses[0];
    poses[0].flash_entries.?[0] = packet.hurt_poses[1].entry;
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
    invalid = parsed.value;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    invalid.spells = spells;
    var frames: [36]?u8 = @splat(null);
    frames[0] = 7;
    spells[0].program.?.reaction.?.flash_frames = &frames;
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
}

test "Firestorm captures only living enemies and hits each once after group recoil" {
    const host = try battle.IntegrationHost.init(allocator);
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const packet = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer packet.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, 17);
    state.integration = .{ .host = host };
    for (state.content.encounters, 0..) |encounter, i| if (encounter.enemies.len >= 3) {
        state.encounter = i;
        state.startEncounter();
        break;
    };
    try std.testing.expect(state.enemyCount() >= 3);
    try state.attachSpellScenes(&packet.value);
    state.enemy_hp[0] = 0;
    for (1..state.enemyCount()) |index| state.enemy_hp[index] = 1;
    state.characterMut(0).rune = 0;
    state.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    state.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    state.actions = @splat(.defend);
    state.actions[0] = .{ .spell = .{ .index = 1, .target = 0 } };
    state.acted = @splat(true);
    state.acted[0] = false;
    state.phase = .resolving;
    const before = state.enemy_hp;
    state.nextAction();
    try std.testing.expect(state.hasSpellScene());
    try std.testing.expectEqual(state.enemyCount() - 1, state.active.?.scene.?.target_count);
    try std.testing.expectEqual(state.partyCount() + 1, state.active.?.target);
    try std.testing.expectEqual(@as(u16, 369), state.impactTick());
    try std.testing.expectEqual(@as(u16, 434), state.actionDuration());
    while (state.active != null and state.effectTicks() < 369) {
        const tick = state.effectTicks();
        try std.testing.expectEqualDeep(before, state.enemy_hp);
        try std.testing.expect(state.spellReaction(state.partyCount()) == null);
        for (1..state.enemyCount()) |enemy| {
            const reaction = state.spellReaction(state.partyCount() + enemy);
            try std.testing.expectEqual(tick >= 337, reaction != null);
        }
        state.tick(.{});
    }
    try std.testing.expectEqual(@as(u16, 465), state.actionDuration());
    while (state.active != null) {
        const tick = state.effectTicks();
        const response = state.spellReaction(state.partyCount() + 1).?;
        if (tick == 370) try std.testing.expectEqual(@as(u8, 1), response.animation);
        if (tick == 371) {
            try std.testing.expectEqual(@as(u8, 1), response.animation);
            try std.testing.expectEqualDeep([2]i16{ 0, 5 }, response.offset);
        }
        if (tick == 372) try std.testing.expectEqual(@as(u8, 3), response.animation);
        if (tick == 373) try std.testing.expectEqual(battle.spell_scene.Blend.subtractive, response.blend);
        if (tick == 374) try std.testing.expectEqual(@as(u8, 126), response.tint);
        try std.testing.expect(state.replay_unsupported == null);
        state.tick(.{});
    }
    try std.testing.expectEqual(@as(u16, 465), state.action_ticks);
    try std.testing.expectEqual(@as(u16, 0), state.enemy_hp[0]);
    for (1..state.enemyCount()) |enemy| try std.testing.expect(state.enemy_hp[enemy] < before[enemy]);
    try std.testing.expectEqual(@as(u8, 8), state.progress.party.at(0).rune_charges[1]);
    try std.testing.expectEqual(@as(u8, 9), state.progress.party.at(0).rune_charges[0]);
    const after = state.enemy_hp;
    for (0..10) |_| state.tick(.{});
    try std.testing.expectEqualDeep(after, state.enemy_hp);
}

test "spell KO data validates and preserves the source busy release boundary" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    const packet = parsed.value;
    const flaming = packet.spells[packet.indexOf("spell_1").?].program.?;
    const firestorm = packet.spells[packet.indexOf("spell_2").?].program.?;
    try std.testing.expectEqual(@as(u16, 294), battle.spell_scene.knockoutStart(flaming));
    try std.testing.expectEqual(@as(u16, 371), battle.spell_scene.knockoutStart(firestorm));
    const hurt = packet.hurt_poses[0];
    const start = battle.spell_scene.knockoutAt(hurt, firestorm, 0).?;
    try std.testing.expectEqual(hurt.entry, start.entry.?);
    try std.testing.expectEqualDeep([2]i16{ 0, 5 }, start.offset);
    for (0..95) |age| {
        const frame = battle.spell_scene.knockoutAt(hurt, firestorm, @intCast(age)).?;
        try std.testing.expectEqual(age < 92, frame.visible);
        try std.testing.expectEqual(@as(u8, @intCast(128 - @min(128, (age -| 2) * 2))), frame.tint);
    }
    var invalid = packet;
    var poses = [_]battle.spell_scene.HurtPose{hurt};
    poses[0].knockout.?.duration = 1;
    invalid.hurt_poses = &poses;
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
}

test "Fog screen strips validate and white flicker follows the presentation phase" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    const packet = parsed.value;
    var draws = battle.systems.Draws{ .bios_state = 17 };
    var instance = try battle.spell_scene.Instance.begin(&packet, packet.indexOf("spell_10").?, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    const actor = packet.hurt_poses[0];
    try std.testing.expectEqual(actor.white_entry.?, battle.spell_scene.reactionAt(&packet, &instance, 224, actor.id).?.entry.?);
    instance.flicker_phase = 1;
    try std.testing.expectEqual(actor.entry, battle.spell_scene.reactionAt(&packet, &instance, 224, actor.id).?.entry.?);
    var invalid = packet;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    invalid.spells = spells;
    var layer = [_]battle.spell_scene.ScreenLayer{spells[9].program.?.screen_layers[0]};
    spells[9].program.?.screen_layers = &layer;
    layer[0].copies = 3;
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
    layer[0] = packet.spells[9].program.?.screen_layers[0];
    var samples = [_]?battle.spell_scene.ScreenSample{.{ .vertices = &.{}, .tint = 128 }};
    layer[0].samples = &samples;
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
}

test "Spark coordinator preserves ordinary draws then overrides party order across busy masks" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    const base = try battle.State.init(content.value, rules.value, &members, 17);
    const count = base.partyCount();
    const limit = @as(usize, 1) << @intCast(count);
    const values: [32]u15 = @splat(99);
    for (0..limit) |acted| for (0..limit) |busy| {
        var normal = base;
        for (0..count) |i| {
            normal.acted[i] = acted & (@as(usize, 1) << @intCast(i)) != 0;
            if (busy & (@as(usize, 1) << @intCast(i)) != 0) normal.party_strikes[i] = .{ .actor = i, .target = count };
        }
        var spark = normal;
        var ordinary_draws = battle.systems.Draws{ .values = &values };
        var spark_draws = battle.systems.Draws{ .values = &values };
        normal.replay_draws = &ordinary_draws;
        spark.replay_draws = &spark_draws;
        const ordinary = normal.coordinatorChoice();
        spark.spark_pending = true;
        const actual = spark.coordinatorChoice();
        const expected = for (0..count) |i| {
            const mask = @as(usize, 1) << @intCast(i);
            if ((acted | busy) & mask == 0) break battle.Coordinator.Choice{ .actor = i };
        } else ordinary;
        try std.testing.expectEqualDeep(expected, actual);
        try std.testing.expectEqual(ordinary_draws.cursor, spark_draws.cursor);
        try std.testing.expectEqual(acted != limit - 1, spark.spark_pending);
    };
}

test "generated healing binds one to six party slots without consuming unused orbit draws" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    const packet = &parsed.value;
    const index = packet.indexOf("spell_11").?;
    const party: [7]battle.spell_scene.Target = @splat(.{ .position = .{ 128, 0, 0 } });
    for (1..7) |count| {
        var draws = battle.systems.Draws{ .bios_state = 17 };
        var instance = try battle.spell_scene.Instance.beginForParty(packet, index, .{ 120, 50, 0 }, .{ 128, 0, 0 }, battle.drops.initial_camera, &draws, party[0..count]);
        try std.testing.expectEqual(count * 12, draws.cursor);
        try instance.advance(packet, 97, &draws);
        const frame = battle.spell_scene.frameAt(packet, &instance, 97);
        try std.testing.expectEqual(64 + count * 4, frame.count);
        try std.testing.expectEqual(count * 12, draws.cursor);
    }
    var draws = battle.systems.Draws{ .bios_state = 17 };
    try std.testing.expectError(error.InvalidSpellTargets, battle.spell_scene.Instance.beginForParty(packet, index, .{ 0, 0, 0 }, .{ 0, 0, 0 }, battle.drops.initial_camera, &draws, &.{}));
    try std.testing.expectError(error.InvalidSpellTargets, battle.spell_scene.Instance.beginForParty(packet, index, .{ 0, 0, 0 }, .{ 0, 0, 0 }, battle.drops.initial_camera, &draws, &party));
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    var invalid = packet.*;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    const objects = try allocator.dupe(battle.spell_scene.Object, spells[index].program.?.objects);
    defer allocator.free(objects);
    invalid.spells = spells;
    spells[index].program.?.objects = objects;
    objects[1].random_size.?.draw = 12;
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
}

test "generated support response holds idle and restores both palette and RGB" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    const packet = &parsed.value;
    const index = packet.indexOf("spell_11").?;
    const party = [_]battle.spell_scene.Target{.{ .position = .{ 128, 0, 0 } }};
    var draws = battle.systems.Draws{ .bios_state = 17 };
    const instance = try battle.spell_scene.Instance.beginForParty(packet, index, .{ 120, 50, 0 }, .{ 128, 0, 0 }, battle.drops.initial_camera, &draws, &party);
    const actor = for (packet.hurt_poses) |pose| {
        if (std.mem.eql(u8, pose.id, "hero")) break pose;
    } else unreachable;
    const normal = battle.spell_scene.reactionAt(packet, &instance, 246, "hero").?;
    try std.testing.expectEqual(@as(u8, 0), normal.animation);
    try std.testing.expectEqual(@as(?u16, actor.entry), normal.entry);
    const white = battle.spell_scene.reactionAt(packet, &instance, 248, "hero").?;
    try std.testing.expectEqual(actor.white_entry, white.entry);
    try std.testing.expectEqualDeep([3]u8{ 255, 255, 64 }, white.color);
    const restored = battle.spell_scene.reactionAt(packet, &instance, 295, "hero").?;
    try std.testing.expectEqual(@as(?u16, actor.entry), restored.entry);
    try std.testing.expectEqualDeep([3]u8{ 128, 128, 128 }, restored.color);
    try std.testing.expect(battle.spell_scene.reactionAt(packet, &instance, 306, "hero") != null);
    try std.testing.expect(battle.spell_scene.reactionAt(packet, &instance, 307, "hero") == null);
}
