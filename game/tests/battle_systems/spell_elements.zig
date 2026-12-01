const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const field = h.field;
const stateBytes = h.stateBytes;

test "generated Angry Blow lands twice reacts189 damages240 and releases305" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "crow", .max_hp = 5000 });
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len > 0 and std.mem.eql(u8, encounter.enemies[0], "crow")) {
        combat.encounter = i;
        combat.startEncounter();
        break;
    };
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_17")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("lightning").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    const before = draws.cursor;
    try std.testing.expectEqualDeep([2]i32{ -5, -13 }, combat.active.?.scene.?.target_idle_center);
    try std.testing.expectEqualDeep([2]i32{ 3, -9 }, combat.active.?.scene.?.target_center);
    const pose = for (packet.value.hurt_poses) |entry| {
        if (std.mem.eql(u8, entry.id, "crow")) break entry;
    } else unreachable;
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, if (age < 240) 5000 else 4818), combat.enemy_hp[0]);
        if (age < 240) try std.testing.expectEqual(before + @as(usize, if (age < 177) 0 else if (age < 189) 2 else if (age < 201) 5 else 6), draws.cursor);
        try std.testing.expectEqual(@as(u8, if (age < 240) 9 else 8), combat.progress.party.at(0).rune_charges[0]);
        const reaction = combat.spellReaction(combat.partyCount());
        if (age < 189 or age >= 223) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
        if (age == 192) try std.testing.expectEqual(pose.shock_entries.?[0], reaction.?.entry.?);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 305), combat.action_ticks);
}

test "generated Rainstorm keeps KO formation gaps reacts289 damages345 and releases409" {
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
    for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
        combat.encounter = i;
        combat.startEncounter();
        break;
    };
    try std.testing.expectEqual(@as(usize, 3), combat.enemyCount());
    combat.enemy_hp[0] = 0;
    combat.protection[combat.partyCount() + 2] = 2;
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_18")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("lightning").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    const before = draws.cursor;
    try std.testing.expectEqual(@as(u8, 2), combat.active.?.scene.?.target_count);
    try std.testing.expectEqual(@as(?u8, 1), combat.active.?.scene.?.targets[0].formation_slot);
    try std.testing.expectEqual(@as(?u8, 2), combat.active.?.scene.?.targets[1].formation_slot);
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
        try std.testing.expectEqual(@as(u16, if (age < 345) 5000 else 4868), combat.enemy_hp[1]);
        try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
        if (age >= 289) try std.testing.expectEqual(before + 30, draws.cursor);
        try std.testing.expectEqual(@as(u8, if (age < 345) 9 else 8), combat.progress.party.at(0).rune_charges[1]);
        try std.testing.expect(combat.spellReaction(combat.partyCount()) == null);
        const reaction = combat.spellReaction(combat.partyCount() + 1);
        if (age < 289 or age >= 323) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
        if (age == 288) {
            const short_values: [32]u15 = @splat(0);
            var short_draws = rules.Draws{ .values = short_values[0 .. draws.cursor + 2], .cursor = draws.cursor };
            const state_before = try stateBytes(combat);
            defer allocator.free(state_before);
            try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short_draws));
            const state_after = try stateBytes(combat);
            defer allocator.free(state_after);
            try std.testing.expectEqualSlices(u8, state_before, state_after);
            try std.testing.expectEqual(draws.cursor, short_draws.cursor);
        }
        if (age == 289) {
            try std.testing.expect(!combat.active.?.scene.?.particles[0].splash_active);
            try std.testing.expect(combat.active.?.scene.?.particles[1].splash_active);
            try std.testing.expect(combat.active.?.scene.?.particles[2].splash_active);
        }
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 409), combat.action_ticks);
}

test "generated arranged lightning reacts268 damages337 and releases401 without visual draws" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "crow", .max_hp = 5000 });
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len > 0 and std.mem.eql(u8, encounter.enemies[0], "crow")) {
        combat.encounter = i;
        combat.startEncounter();
        break;
    };
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_19")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("lightning").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    const before = draws.cursor;
    try std.testing.expectEqualDeep([2]i32{ -5, -13 }, combat.active.?.scene.?.target_idle_center);
    try std.testing.expectEqualDeep([2]i32{ 3, -9 }, combat.active.?.scene.?.target_center);
    const pose = for (packet.value.hurt_poses) |entry| {
        if (std.mem.eql(u8, entry.id, "crow")) break entry;
    } else unreachable;
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, if (age < 337) 5000 else 4368), combat.enemy_hp[0]);
        try std.testing.expectEqual(before, draws.cursor);
        try std.testing.expectEqual(@as(u8, if (age < 337) 9 else 8), combat.progress.party.at(0).rune_charges[2]);
        const reaction = combat.spellReaction(combat.partyCount());
        if (age < 268 or age >= 302) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
        if (age == 272) try std.testing.expectEqual(pose.shock_entries.?[0], reaction.?.entry.?);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 401), combat.action_ticks);
}

test "generated contracting lightning preserves reaction gaps damages384 and releases385" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "crow", .max_hp = 5000 });
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len > 0 and std.mem.eql(u8, encounter.enemies[0], "crow")) {
        combat.encounter = i;
        combat.startEncounter();
        break;
    };
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_20")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("lightning").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    const before = draws.cursor;
    try std.testing.expectEqualDeep([2]i32{ -5, -13 }, combat.active.?.scene.?.target_idle_center);
    try std.testing.expectEqualDeep([2]i32{ 3, -9 }, combat.active.?.scene.?.target_center);
    const pose = for (packet.value.hurt_poses) |entry| {
        if (std.mem.eql(u8, entry.id, "crow")) break entry;
    } else unreachable;
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, if (age < 384) 5000 else 3968), combat.enemy_hp[0]);
        try std.testing.expectEqual(before, draws.cursor);
        try std.testing.expectEqual(@as(u8, if (age < 384) 9 else 8), combat.progress.party.at(0).rune_charges[3]);
        const reaction = combat.spellReaction(combat.partyCount());
        if (!(age >= 225 and age < 259) and !(age >= 261 and age < 295) and !(age >= 297 and age < 331)) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
        if (age == 264) try std.testing.expectEqual(pose.shock_entries.?[0], reaction.?.entry.?);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 385), combat.action_ticks);
}

test "generated Storm keeps KO formation gaps reacts171 damages224 and releases281" {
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
    for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
        combat.encounter = i;
        combat.startEncounter();
        break;
    };
    try std.testing.expectEqual(@as(usize, 3), combat.enemyCount());
    combat.enemy_hp[0] = 0;
    combat.protection[combat.partyCount() + 2] = 2;
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_16")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("wind").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    const before = draws.cursor;
    try std.testing.expectEqual(@as(u8, 2), combat.active.?.scene.?.target_count);
    try std.testing.expectEqual(@as(?u8, 1), combat.active.?.scene.?.targets[0].formation_slot);
    try std.testing.expectEqual(@as(?u8, 2), combat.active.?.scene.?.targets[1].formation_slot);
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
        try std.testing.expectEqual(@as(u16, if (age < 224) 5000 else 4468), combat.enemy_hp[1]);
        try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
        if (age >= 224) try std.testing.expectEqual(before, draws.cursor);
        try std.testing.expectEqual(@as(u8, if (age < 224) 9 else 8), combat.progress.party.at(0).rune_charges[3]);
        try std.testing.expect(combat.spellReaction(combat.partyCount()) == null);
        const reaction = combat.spellReaction(combat.partyCount() + 1);
        if (age < 171 or age >= 186) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 281), combat.action_ticks);
}

test "generated paired wind reacts163 damages208 and releases265 without visual draws" {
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
    for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len > 0 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
        combat.encounter = i;
        combat.startEncounter();
        break;
    };
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_14")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("wind").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    const before = draws.cursor;
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, if (age < 208) 5000 else 4568), combat.enemy_hp[0]);
        try std.testing.expectEqual(before, draws.cursor);
        try std.testing.expectEqual(@as(u8, if (age < 208) 9 else 8), combat.progress.party.at(0).rune_charges[1]);
        const reaction = combat.spellReaction(combat.partyCount());
        if (age < 163 or age >= 178) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
        if (age == 164) try std.testing.expectEqualDeep([3]u8{ 64, 64, 255 }, reaction.?.color);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 265), combat.action_ticks);
}

test "generated Dancing Flames repeats target reactions preserves KO gaps damages493 and releases494" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    for (fixture.profiles.?) |*profile| if (std.mem.eql(u8, profile.id, "bonbon")) {
        profile.fire_affinity = .neutral;
        profile.affinities = .{};
    };
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
        combat.encounter = i;
        combat.startEncounter();
        break;
    };
    combat.enemy_hp[0] = 0;
    combat.protection[combat.partyCount() + 2] = 2;
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_3")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("fire").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    try std.testing.expectEqual(@as(usize, 31), draws.cursor);
    var stop_draws: usize = 0;
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
        try std.testing.expectEqual(@as(u16, if (age < 493) 5000 else 4568), combat.enemy_hp[1]);
        try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
        try std.testing.expectEqual(@as(u8, if (age < 493) 9 else 8), combat.progress.party.at(0).rune_charges[2]);
        try std.testing.expect(combat.spellReaction(combat.partyCount()) == null);
        const reaction = combat.spellReaction(combat.partyCount() + 1);
        if (age < 238 or age >= 454) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
        if (age == 237) {
            const short_values: [33]u15 = @splat(0);
            var short_draws = rules.Draws{ .values = &short_values, .cursor = draws.cursor };
            const before = try stateBytes(combat);
            defer allocator.free(before);
            try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short_draws));
            const after = try stateBytes(combat);
            defer allocator.free(after);
            try std.testing.expectEqualSlices(u8, before, after);
            try std.testing.expectEqual(draws.cursor, short_draws.cursor);
        }
        if (age == 429) stop_draws = draws.cursor;
        if (age >= 430) try std.testing.expectEqual(stop_draws, draws.cursor);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(usize, 151), draws.cursor);
    try std.testing.expectEqual(@as(u16, 494), combat.action_ticks);
}

test "generated Judgment retargets KO respects protection and ignores death ward damages504 releases505" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    for ([_]bool{ false, true }) |protected| {
        var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
        defer fixture.deinit();
        for (fixture.profiles.?) |*profile| if (std.mem.eql(u8, profile.id, "bonbon")) {
            profile.death_immune = true;
        };
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
            combat.encounter = i;
            combat.startEncounter();
            break;
        };
        combat.enemy_hp[0] = 0;
        if (protected) combat.protection[combat.partyCount() + 1] = 2;
        try combat.attachSpellScenes(&packet.value);
        const systems = combat.content.systems.?;
        const spell = for (systems.spells, 0..) |entry, i| {
            if (std.mem.eql(u8, entry.id, "spell_28")) break i;
        } else unreachable;
        // Soul Eater's story attachment remains separate from this scene fixture.
        const runes = try allocator.alloc(rules.Rune, systems.runes.len + 1);
        defer allocator.free(runes);
        @memcpy(runes[0..systems.runes.len], systems.runes);
        runes[systems.runes.len] = .{ .id = "soul_eater", .name = "Soul Eater", .spell_names = .{ "-", "-", "-", systems.spells[spell].name }, .spells = .{ null, null, null, spell } };
        var view = systems;
        view.runes = runes;
        combat.content.systems = view;
        combat.characterMut(0).rune = systems.runes.len;
        combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
        combat.actions = @splat(.defend);
        combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
        combat.acted = @splat(true);
        combat.acted[0] = false;
        combat.phase = .resolving;
        var draws = rules.Draws{ .bios_state = 17 };
        combat.replay_draws = &draws;
        combat.nextAction();
        combat.replay_draws = null;
        try std.testing.expectEqual(combat.partyCount() + 1, combat.active.?.target);
        try std.testing.expectEqual(@as(usize, 31), draws.cursor);
        var mote_spawns: usize = 0;
        for (4..15) |i| mote_spawns += 1 + (95 - combat.active.?.scene.?.draws[2 * i] % 48) / 34;
        while (combat.active != null) {
            const age = combat.effectTicks();
            try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
            try std.testing.expectEqual(@as(u16, if (age < 504 or protected) 5000 else 3468), combat.enemy_hp[1]);
            try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
            try std.testing.expectEqual(@as(u8, if (age < 504) 9 else 8), combat.progress.party.at(0).rune_charges[3]);
            try std.testing.expect(combat.spellReaction(combat.partyCount()) == null);
            const reaction = combat.spellReaction(combat.partyCount() + 1);
            if (age < 303 or age >= 425) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
            if (age == 288) {
                const short_values: [32]u15 = @splat(0);
                var short_draws = rules.Draws{ .values = &short_values, .cursor = draws.cursor };
                const before = try stateBytes(combat);
                defer allocator.free(before);
                try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short_draws));
                const after = try stateBytes(combat);
                defer allocator.free(after);
                try std.testing.expectEqualSlices(u8, before, after);
                try std.testing.expectEqual(draws.cursor, short_draws.cursor);
            }
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(@as(usize, 31 + 50) + 3 * mote_spawns, draws.cursor);
        try std.testing.expectEqual(@as(u16, 505), combat.action_ticks);
    }
}

test "generated Shining Wind heals cures and damages384 with distinct reactions and releases385" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    for ([_]bool{ false, true }) |protected| {
        var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
        defer fixture.deinit();
        for (fixture.profiles.?) |*profile| if (std.mem.eql(u8, profile.id, "bonbon")) {
            profile.affinities = .{};
        };
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
            combat.encounter = i;
            combat.startEncounter();
            break;
        };
        combat.enemy_hp[0] = 0;
        if (protected) combat.protection[combat.partyCount() + 1] = 2;
        for (combat.progress.party.items(), 0..) |member, i| {
            member.max_hp = 1000;
            member.hp = if (i == 2) 0 else @intCast(10 + i);
            member.status = if (i == 2) .unconscious else .poisoned;
        }
        combat.protection[3] = 2;
        combat.rune_blocked[4] = true;
        combat.accuracy_reduced[4] = true;
        try combat.attachSpellScenes(&packet.value);
        combat.characterMut(0).rune = fixture.view.systems.?.runeIndex("cyclone");
        combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
        const spell = for (fixture.view.systems.?.spells, 0..) |entry, i| {
            if (std.mem.eql(u8, entry.id, "spell_31")) break i;
        } else unreachable;
        combat.actions = @splat(.defend);
        combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
        combat.acted = @splat(true);
        combat.acted[0] = false;
        combat.phase = .resolving;
        var draws = rules.Draws{ .bios_state = 17 };
        combat.replay_draws = &draws;
        combat.nextAction();
        combat.replay_draws = null;
        try std.testing.expectEqual(@as(usize, 121), draws.cursor);
        while (combat.active != null) {
            const age = combat.effectTicks();
            try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
            try std.testing.expectEqual(@as(u16, if (age < 384 or protected) 5000 else 4468), combat.enemy_hp[1]);
            try std.testing.expectEqual(@as(u16, if (age < 384) 5000 else 4468), combat.enemy_hp[2]);
            if (age == 384) {
                const effect = combat.active.?;
                const first = @as(u16, 1) << @intCast(combat.partyCount() + 1);
                const second = @as(u16, 1) << @intCast(combat.partyCount() + 2);
                try std.testing.expectEqual(second | (if (protected) @as(u16, 0) else first), effect.spell_hp_loss);
                try std.testing.expectEqual(@as(u32, 500), effect.amounts[0]);
                try std.testing.expectEqual(@as(u32, if (protected) 0 else 532), effect.amounts[combat.partyCount() + 1]);
                try std.testing.expectEqual(@as(u32, 532), effect.amounts[combat.partyCount() + 2]);
            }
            for (combat.progress.party.items(), 0..) |member, i| {
                const hp: u16 = if (i == 2) 0 else @intCast(10 + i + @as(usize, if (age >= 384 and i != 3) 500 else 0));
                try std.testing.expectEqual(hp, member.hp);
                try std.testing.expectEqual(if (i == 2) field.game_state.Status.unconscious else if (age < 384) field.game_state.Status.poisoned else field.game_state.Status.healthy, member.status);
                if (i == 2) try std.testing.expect(combat.spellReaction(i) == null);
            }
            const ally = combat.spellReaction(0);
            const enemy = combat.spellReaction(combat.partyCount() + 1);
            if (age == 162) {
                try std.testing.expect(ally != null and enemy != null);
                try std.testing.expectEqualDeep([3]u8{ 255, 255, 64 }, ally.?.color);
            }
            if (age >= 354) try std.testing.expect(ally == null);
            if (age >= 337) try std.testing.expect(enemy == null);
            try std.testing.expectEqual(@as(u8, if (age < 384) 9 else 8), combat.progress.party.at(0).rune_charges[3]);
            if (age == 96) {
                const short_values: [123]u15 = @splat(0);
                var short_draws = rules.Draws{ .values = &short_values, .cursor = draws.cursor };
                const before = try stateBytes(combat);
                defer allocator.free(before);
                try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short_draws));
                const after = try stateBytes(combat);
                defer allocator.free(after);
                try std.testing.expectEqualSlices(u8, before, after);
                try std.testing.expectEqual(draws.cursor, short_draws.cursor);
            }
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(@as(u16, 385), combat.action_ticks);
        try std.testing.expect(!combat.rune_blocked[4] and !combat.accuracy_reduced[4]);
    }
}

test "generated Explosion preserves RNG scale KO gaps protection damages448 and releases449" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    for (fixture.profiles.?) |*profile| if (std.mem.eql(u8, profile.id, "bonbon")) {
        profile.fire_affinity = .neutral;
        profile.affinities = .{};
    };
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
        combat.encounter = i;
        combat.startEncounter();
        break;
    };
    combat.enemy_hp[0] = 0;
    combat.protection[combat.partyCount() + 2] = 2;
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_4")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("fire").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    try std.testing.expectEqual(@as(usize, 71), draws.cursor);
    var first_flame: u16 = 320;
    var first_burst: u16 = 320;
    const initial = combat.active.?.scene.?.draws;
    for (0..15) |i| first_flame = @min(first_flame, 225 + initial[40 + 2 * i] % 96);
    for (0..20) |i| first_burst = @min(first_burst, 225 + initial[2 * i] % 72);
    var stop_draws: usize = 0;
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
        try std.testing.expectEqual(@as(u16, if (age < 448) 5000 else 4268), combat.enemy_hp[1]);
        try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
        try std.testing.expectEqual(@as(u8, if (age < 448) 9 else 8), combat.progress.party.at(0).rune_charges[3]);
        try std.testing.expect(combat.spellReaction(combat.partyCount()) == null);
        const reaction = combat.spellReaction(combat.partyCount() + 1);
        if (age < 257 or age >= 329) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
        if (age == 96 or age + 1 == @min(first_flame, first_burst)) {
            const short_values: [8192]u15 = @splat(0);
            const available: usize = if (age == 96 or first_flame <= first_burst) 2 else 3;
            var short_draws = rules.Draws{ .values = short_values[0 .. draws.cursor + available], .cursor = draws.cursor };
            const before = try stateBytes(combat);
            defer allocator.free(before);
            try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short_draws));
            const after = try stateBytes(combat);
            defer allocator.free(after);
            try std.testing.expectEqualSlices(u8, before, after);
            try std.testing.expectEqual(draws.cursor, short_draws.cursor);
        }
        if (age == 320) stop_draws = draws.cursor;
        if (age >= 321) try std.testing.expectEqual(stop_draws, draws.cursor);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 449), combat.action_ticks);
}

test "generated Earthquake preserves bounce RNG KO gaps protection damages257 and releases321" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    for (fixture.profiles.?) |*profile| if (std.mem.eql(u8, profile.id, "bonbon")) {
        profile.fire_affinity = .neutral;
        profile.affinities = .{};
    };
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
        combat.encounter = i;
        combat.startEncounter();
        break;
    };
    combat.enemy_hp[0] = 0;
    combat.protection[combat.partyCount() + 2] = 2;
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_24")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("earth").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    try std.testing.expectEqual(@as(usize, 101), draws.cursor);
    var stop_draws: usize = 0;
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
        try std.testing.expectEqual(@as(u16, if (age < 257) 5000 else 4268), combat.enemy_hp[1]);
        try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
        try std.testing.expectEqual(@as(u8, if (age < 257) 9 else 8), combat.progress.party.at(0).rune_charges[3]);
        try std.testing.expect(combat.spellReaction(combat.partyCount()) == null);
        const reaction = combat.spellReaction(combat.partyCount() + 1);
        if (age < 159 or age >= 191) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
        if (age == 128 or age == 141) {
            const short_values: [8192]u15 = @splat(0);
            const available: usize = 2;
            var short_draws = rules.Draws{ .values = short_values[0 .. draws.cursor + available], .cursor = draws.cursor };
            const before = try stateBytes(combat);
            defer allocator.free(before);
            try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short_draws));
            const after = try stateBytes(combat);
            defer allocator.free(after);
            try std.testing.expectEqualSlices(u8, before, after);
            try std.testing.expectEqual(draws.cursor, short_draws.cursor);
        }
        if (age == 256) stop_draws = draws.cursor;
        if (age >= 257) try std.testing.expectEqual(stop_draws, draws.cursor);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 321), combat.action_ticks);
}

test "generated Thunder God keeps radial draws KO gaps protection damage484 and release485" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    for (fixture.profiles.?) |*profile| if (std.mem.eql(u8, profile.id, "bonbon")) {
        profile.fire_affinity = .neutral;
        profile.affinities = .{};
    };
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
        combat.encounter = i;
        combat.startEncounter();
        break;
    };
    combat.enemy_hp[0] = 0;
    combat.protection[combat.partyCount() + 2] = 2;
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_32")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("thunder").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    try std.testing.expectEqual(@as(usize, 97), draws.cursor);
    var stop_draws: usize = 0;
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
        try std.testing.expectEqual(@as(u16, if (age < 484) 5000 else 4068), combat.enemy_hp[1]);
        try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
        try std.testing.expectEqual(@as(u8, if (age < 484) 9 else 8), combat.progress.party.at(0).rune_charges[3]);
        try std.testing.expect(combat.spellReaction(combat.partyCount()) == null);
        const reaction = combat.spellReaction(combat.partyCount() + 1);
        if (age < 357 or (age >= 391 and age < 393) or age >= 427) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
        if (age == 176 or age == 356) {
            const short_values: [8192]u15 = @splat(0);
            const available: usize = if (age == 176) 1 else 5;
            var short_draws = rules.Draws{ .values = short_values[0 .. draws.cursor + available], .cursor = draws.cursor };
            const before = try stateBytes(combat);
            defer allocator.free(before);
            try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short_draws));
            const after = try stateBytes(combat);
            defer allocator.free(after);
            try std.testing.expectEqualSlices(u8, before, after);
            try std.testing.expectEqual(draws.cursor, short_draws.cursor);
        }
        if (age == 397) stop_draws = draws.cursor;
        if (age >= 398) try std.testing.expectEqual(stop_draws, draws.cursor);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 485), combat.action_ticks);
}

test "generated Final Flame keeps staged draws KO gaps protection damage584 and release586" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    for (fixture.profiles.?) |*profile| if (std.mem.eql(u8, profile.id, "bonbon")) {
        profile.fire_affinity = .neutral;
        profile.affinities = .{};
    };
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
        combat.encounter = i;
        combat.startEncounter();
        break;
    };
    combat.enemy_hp[0] = 0;
    combat.protection[combat.partyCount() + 2] = 2;
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_29")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("rage").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    try std.testing.expectEqual(@as(usize, 121), draws.cursor);
    var stop_draws: usize = 0;
    var focus_impulses: usize = 0;
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
        try std.testing.expectEqual(@as(u16, if (age < 584) 5000 else 4068), combat.enemy_hp[1]);
        try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
        try std.testing.expectEqual(@as(u8, if (age < 584) 9 else 8), combat.progress.party.at(0).rune_charges[3]);
        try std.testing.expect(combat.spellReaction(combat.partyCount()) == null);
        const reaction = combat.spellReaction(combat.partyCount() + 1);
        if (age < 229 or age >= 517) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
        if (age != 0 and combat.active.?.scene.?.last_landing == age) {
            const instance = &combat.active.?.scene.?;
            const expected = battle.spell_scene.instanceCameraAt(packet.value.spells[instance.spell].program.?, instance, age);
            try std.testing.expectEqualDeep(expected, battle.layout.currentCamera(combat));
            const base = battle.spell_scene.cameraAt(packet.value.spells[instance.spell].program.?, age, instance.initial_camera);
            try std.testing.expectEqual(base.focus[2] + 5, expected.focus[2]);
            try std.testing.expectEqualDeep(base, battle.layout.cameraForTransition(&combat));
            if (focus_impulses == 0) {
                var overlap = combat;
                overlap.enemy_magic_pulse = .{ .issued_at = overlap.camera_ticks -% 1, .delta_q12 = 7 * 4096 };
                var visible = expected;
                visible.focus[2] += 7;
                try std.testing.expectEqualDeep(visible, battle.layout.currentCamera(overlap));
                const frame = overlap.spellSceneFrame();
                const projected = battle.spell_scene.frameWithCamera(&packet.value, instance, age, visible);
                try std.testing.expect(projected.count > 0);
                try std.testing.expectEqualDeep(projected.commands[0..projected.count], frame.commands[0..frame.count]);
                overlap.holdSpellCamera();
                try std.testing.expectEqualDeep(base, overlap.source_camera_hold.?);
                overlap.camera_ticks +%= 1;
                try std.testing.expectEqualDeep(expected, battle.layout.currentCamera(overlap));
            }
            focus_impulses += 1;
        }
        if (age == 64 or age == 372) {
            const short_values: [8192]u15 = @splat(0);
            const available: usize = if (age == 64) 1 else 3;
            var short_draws = rules.Draws{ .values = short_values[0 .. draws.cursor + available], .cursor = draws.cursor };
            const before = try stateBytes(combat);
            defer allocator.free(before);
            try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short_draws));
            const after = try stateBytes(combat);
            defer allocator.free(after);
            try std.testing.expectEqualSlices(u8, before, after);
            try std.testing.expectEqual(draws.cursor, short_draws.cursor);
        }
        if (age == 488) stop_draws = draws.cursor;
        if (age >= 489) try std.testing.expectEqual(stop_draws, draws.cursor);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 586), combat.action_ticks);
    try std.testing.expect(focus_impulses > 0);
}
