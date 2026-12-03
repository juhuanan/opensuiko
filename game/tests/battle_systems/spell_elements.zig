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
    const packet = try h.fixtures.loadSpellScenes();
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    try h.startEnemyFormation(&combat, "crow", null);
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = try h.spellIndex(systems, "spell_17");
    combat.characterMut(0).rune = systems.runeIndex("lightning").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    var draws = h.startSpellReplay(&combat, spell);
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
    const packet = try h.fixtures.loadSpellScenes();
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    try h.startEnemyFormation(&combat, "bonbon", 3);
    try std.testing.expectEqual(@as(usize, 3), combat.enemyCount());
    combat.enemy_hp[0] = 0;
    combat.protection[combat.partyCount() + 2] = 2;
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = try h.spellIndex(systems, "spell_18");
    combat.characterMut(0).rune = systems.runeIndex("lightning").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    var draws = h.startSpellReplay(&combat, spell);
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

test "arranged and contracting lightning preserve reaction windows, damage and release timing" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "crow", .max_hp = 5000 });
    defer fixture.deinit();
    const packet = try h.fixtures.loadSpellScenes();
    defer packet.deinit();
    const Window = struct { start: u16, end: u16 };
    const cases = [_]struct {
        id: []const u8,
        damage_tick: u16,
        hp_after: u16,
        charge_slot: usize,
        reactions: []const Window,
        shock_tick: u16,
        release_tick: u16,
    }{
        .{ .id = "spell_19", .damage_tick = 337, .hp_after = 4368, .charge_slot = 2, .reactions = &.{.{ .start = 268, .end = 302 }}, .shock_tick = 272, .release_tick = 401 },
        .{ .id = "spell_20", .damage_tick = 384, .hp_after = 3968, .charge_slot = 3, .reactions = &.{ .{ .start = 225, .end = 259 }, .{ .start = 261, .end = 295 }, .{ .start = 297, .end = 331 } }, .shock_tick = 264, .release_tick = 385 },
    };
    for (cases) |case| {
        errdefer std.debug.print("Lightning scene {s}\n", .{case.id});
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        try h.startEnemyFormation(&combat, "crow", null);
        try combat.attachSpellScenes(&packet.value);
        const systems = combat.content.systems.?;
        const spell = try h.spellIndex(systems, case.id);
        combat.characterMut(0).rune = systems.runeIndex("lightning").?;
        combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
        var draws = h.startSpellReplay(&combat, spell);
        const before = draws.cursor;
        try std.testing.expectEqualDeep([2]i32{ -5, -13 }, combat.active.?.scene.?.target_idle_center);
        try std.testing.expectEqualDeep([2]i32{ 3, -9 }, combat.active.?.scene.?.target_center);
        const pose = for (packet.value.hurt_poses) |entry| {
            if (std.mem.eql(u8, entry.id, "crow")) break entry;
        } else unreachable;
        while (combat.active != null) {
            const age = combat.effectTicks();
            try std.testing.expectEqual(@as(u16, if (age < case.damage_tick) 5000 else case.hp_after), combat.enemy_hp[0]);
            try std.testing.expectEqual(before, draws.cursor);
            try std.testing.expectEqual(@as(u8, if (age < case.damage_tick) 9 else 8), combat.progress.party.at(0).rune_charges[case.charge_slot]);
            const reaction = combat.spellReaction(combat.partyCount());
            const reacting = for (case.reactions) |window| {
                if (age >= window.start and age < window.end) break true;
            } else false;
            try std.testing.expectEqual(reacting, reaction != null);
            if (age == case.shock_tick) try std.testing.expectEqual(pose.shock_entries.?[0], reaction.?.entry.?);
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(case.release_tick, combat.action_ticks);
    }
}

test "generated Storm keeps KO formation gaps reacts171 damages224 and releases281" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    const packet = try h.fixtures.loadSpellScenes();
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    try h.startEnemyFormation(&combat, "bonbon", 3);
    try std.testing.expectEqual(@as(usize, 3), combat.enemyCount());
    combat.enemy_hp[0] = 0;
    combat.protection[combat.partyCount() + 2] = 2;
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = try h.spellIndex(systems, "spell_16");
    combat.characterMut(0).rune = systems.runeIndex("wind").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    var draws = h.startSpellReplay(&combat, spell);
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
    const packet = try h.fixtures.loadSpellScenes();
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    try h.startEnemyFormation(&combat, "bonbon", null);
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = try h.spellIndex(systems, "spell_14");
    combat.characterMut(0).rune = systems.runeIndex("wind").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    var draws = h.startSpellReplay(&combat, spell);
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
    const packet = try h.fixtures.loadSpellScenes();
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    try h.startEnemyFormation(&combat, "bonbon", 3);
    combat.enemy_hp[0] = 0;
    combat.protection[combat.partyCount() + 2] = 2;
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = try h.spellIndex(systems, "spell_3");
    combat.characterMut(0).rune = systems.runeIndex("fire").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    var draws = h.startSpellReplay(&combat, spell);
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
            try h.expectSpellDrawRollback(&combat, &short_draws, draws.cursor);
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
    const packet = try h.fixtures.loadSpellScenes();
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
        try h.startEnemyFormation(&combat, "bonbon", 3);
        combat.enemy_hp[0] = 0;
        if (protected) combat.protection[combat.partyCount() + 1] = 2;
        try combat.attachSpellScenes(&packet.value);
        const systems = combat.content.systems.?;
        const spell = try h.spellIndex(systems, "spell_28");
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
        var draws = h.startSpellReplay(&combat, spell);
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
                try h.expectSpellDrawRollback(&combat, &short_draws, draws.cursor);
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
    const packet = try h.fixtures.loadSpellScenes();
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
        try h.startEnemyFormation(&combat, "bonbon", 3);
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
        const spell = try h.spellIndex(fixture.view.systems.?, "spell_31");
        var draws = h.startSpellReplay(&combat, spell);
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
                try h.expectSpellDrawRollback(&combat, &short_draws, draws.cursor);
            }
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(@as(u16, 385), combat.action_ticks);
        try std.testing.expect(!combat.rune_blocked[4] and !combat.accuracy_reduced[4]);
    }
}

const RollbackProbe = struct { tick: u16, available: usize };
const AreaSpell = struct {
    spell: []const u8,
    rune: []const u8,
    initial_draws: usize,
    damage_tick: u16,
    remaining_hp: u16,
    release_tick: u16,
    last_draw_tick: u16,
    reactions: []const struct { start: u16, end: u16 },
    rollback: []const RollbackProbe,
    special: enum { ordinary, explosion, final_flame },
};

fn explosionProbe(initial: []const u15) RollbackProbe {
    var flame: u16 = 320;
    var burst: u16 = 320;
    for (0..15) |i| flame = @min(flame, 225 + initial[40 + 2 * i] % 96);
    for (0..20) |i| burst = @min(burst, 225 + initial[2 * i] % 72);
    return .{ .tick = @min(flame, burst) - 1, .available = if (flame <= burst) 2 else 3 };
}

fn checkFlameCamera(combat: *battle.State, packet: *const battle.spell_scene.Packet, age: u16, first: bool) !void {
    const instance = &combat.active.?.scene.?;
    const expected = battle.spell_scene.instanceCameraAt(packet.spells[instance.spell].program.?, instance, age);
    try std.testing.expectEqualDeep(expected, battle.layout.currentCamera(combat.*));
    const base = battle.spell_scene.cameraAt(packet.spells[instance.spell].program.?, age, instance.initial_camera);
    try std.testing.expectEqual(base.focus[2] + 5, expected.focus[2]);
    try std.testing.expectEqualDeep(base, battle.layout.cameraForTransition(combat));
    if (first) {
        var overlap = combat.*;
        overlap.enemy_magic_pulse = .{ .issued_at = overlap.camera_ticks -% 1, .delta_q12 = 7 * 4096 };
        var visible = expected;
        visible.focus[2] += 7;
        try std.testing.expectEqualDeep(visible, battle.layout.currentCamera(overlap));
        const frame = overlap.spellSceneFrame();
        const projected = battle.spell_scene.frameWithCamera(packet, instance, age, visible);
        try std.testing.expect(projected.count > 0);
        try std.testing.expectEqualDeep(projected.commands[0..projected.count], frame.commands[0..frame.count]);
        overlap.holdSpellCamera();
        try std.testing.expectEqualDeep(base, overlap.source_camera_hold.?);
        overlap.camera_ticks +%= 1;
        try std.testing.expectEqualDeep(expected, battle.layout.currentCamera(overlap));
    }
}

fn checkAreaSpell(case: AreaSpell) !void {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    for (fixture.profiles.?) |*profile| if (std.mem.eql(u8, profile.id, "bonbon")) {
        profile.fire_affinity = .neutral;
        profile.affinities = .{};
    };
    const packet = try h.fixtures.loadSpellScenes();
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    try h.startEnemyFormation(&combat, "bonbon", 3);
    combat.enemy_hp[0] = 0;
    combat.protection[combat.partyCount() + 2] = 2;
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = try h.spellIndex(systems, case.spell);
    combat.characterMut(0).rune = systems.runeIndex(case.rune).?;
    combat.progress.party.at(0).rune_charges = @splat(9);
    combat.progress.party.at(0).max_rune_charges = @splat(9);
    var draws = h.startSpellReplay(&combat, spell);
    try std.testing.expectEqual(case.initial_draws, draws.cursor);
    const burst = if (case.special == .explosion) explosionProbe(&combat.active.?.scene.?.draws) else null;
    var stop_draws: usize = 0;
    var focus_impulses: usize = 0;
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
        try std.testing.expectEqual(if (age < case.damage_tick) @as(u16, 5000) else case.remaining_hp, combat.enemy_hp[1]);
        try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
        try std.testing.expectEqual(@as(u8, if (age < case.damage_tick) 9 else 8), combat.progress.party.at(0).rune_charges[3]);
        try std.testing.expect(combat.spellReaction(combat.partyCount()) == null);
        const reacting = for (case.reactions) |window| {
            if (age >= window.start and age < window.end) break true;
        } else false;
        try std.testing.expectEqual(reacting, combat.spellReaction(combat.partyCount() + 1) != null);
        if (case.special == .final_flame and age != 0 and combat.active.?.scene.?.last_landing == age) {
            try checkFlameCamera(&combat, &packet.value, age, focus_impulses == 0);
            focus_impulses += 1;
        }
        const available = for (case.rollback) |probe| {
            if (age == probe.tick) break probe.available;
        } else if (burst != null and age == burst.?.tick) burst.?.available else null;
        if (available) |count| {
            const values: [8192]u15 = @splat(0);
            var short_draws = rules.Draws{ .values = values[0 .. draws.cursor + count], .cursor = draws.cursor };
            try h.expectSpellDrawRollback(&combat, &short_draws, draws.cursor);
        }
        if (age == case.last_draw_tick) stop_draws = draws.cursor;
        if (age > case.last_draw_tick) try std.testing.expectEqual(stop_draws, draws.cursor);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(case.release_tick, combat.action_ticks);
    if (case.special == .final_flame) try std.testing.expect(focus_impulses > 0);
}

test "generated Explosion preserves RNG scale KO gaps protection damages448 and releases449" {
    try checkAreaSpell(.{
        .spell = "spell_4",
        .rune = "fire",
        .initial_draws = 71,
        .damage_tick = 448,
        .remaining_hp = 4268,
        .release_tick = 449,
        .last_draw_tick = 320,
        .reactions = &.{.{ .start = 257, .end = 329 }},
        .rollback = &.{.{ .tick = 96, .available = 2 }},
        .special = .explosion,
    });
}

test "generated Earthquake preserves bounce RNG KO gaps protection damages257 and releases321" {
    try checkAreaSpell(.{
        .spell = "spell_24",
        .rune = "earth",
        .initial_draws = 101,
        .damage_tick = 257,
        .remaining_hp = 4268,
        .release_tick = 321,
        .last_draw_tick = 256,
        .reactions = &.{.{ .start = 159, .end = 191 }},
        .rollback = &.{ .{ .tick = 128, .available = 2 }, .{ .tick = 141, .available = 2 } },
        .special = .ordinary,
    });
}

test "generated Thunder God keeps radial draws KO gaps protection damage484 and release485" {
    try checkAreaSpell(.{
        .spell = "spell_32",
        .rune = "thunder",
        .initial_draws = 97,
        .damage_tick = 484,
        .remaining_hp = 4068,
        .release_tick = 485,
        .last_draw_tick = 397,
        .reactions = &.{ .{ .start = 357, .end = 391 }, .{ .start = 393, .end = 427 } },
        .rollback = &.{ .{ .tick = 176, .available = 1 }, .{ .tick = 356, .available = 5 } },
        .special = .ordinary,
    });
}

test "generated Final Flame keeps staged draws KO gaps protection damage584 and release586" {
    try checkAreaSpell(.{
        .spell = "spell_29",
        .rune = "rage",
        .initial_draws = 121,
        .damage_tick = 584,
        .remaining_hp = 4068,
        .release_tick = 586,
        .last_draw_tick = 488,
        .reactions = &.{.{ .start = 229, .end = 517 }},
        .rollback = &.{ .{ .tick = 64, .available = 1 }, .{ .tick = 372, .available = 3 } },
        .special = .final_flame,
    });
}
