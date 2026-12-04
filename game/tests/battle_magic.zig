const std = @import("std");
const battle = @import("battle");
const field = @import("field");
const allocator = std.testing.allocator;
const battle_fixtures = @import("battle_fixtures.zig");
const choose = battle_fixtures.choose;

test "canonical Firestorm applies damage to an enemy" {
    const host = try battle.IntegrationHost.init(allocator);
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, 17);
    state.characterMut(0).rune = 0;
    state.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    state.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    try std.testing.expect(!state.canCast(0, 1));
    state.integration = .{ .host = host };
    const enemy = state.partyCount();
    const before = state.hp(enemy);
    var effect = battle.Effect{ .actor = 0, .target = enemy, .kind = .cast, .spell = 1 };
    state.applySpell(&effect);
    try std.testing.expect(effect.amounts[enemy] > 0);
    try std.testing.expect(state.hp(enemy) < before);
}

test "canonical Drops of Kindness heals an ally and spends a charge" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, 17);
    state.characterMut(0).rune = 1;
    state.progress.party.at(0).rune_charges = .{ 9, 0, 0, 0 };
    state.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    for (state.progress.party.items()) |member| member.hp = member.max_hp;
    state.choose(0);
    try choose(&state, .rune);
    try std.testing.expect(!state.canSelectSpell(2));
    state.tick(.{ .confirm = true });
    try std.testing.expectEqual(.spell, state.phase);

    state.progress.party.at(1).hp = 1;
    state.progress.party.at(2).hp = 0;
    state.progress.party.at(2).status = .unconscious;
    state.progress.party.at(3).hp = 1;
    state.tick(.{ .confirm = true });
    try std.testing.expectEqual(.spell_target, state.phase);
    try std.testing.expectEqual(@as(usize, 1), state.selection);
    state.tick(.{ .right = true });
    try std.testing.expectEqual(@as(usize, 3), state.selection);
    state.progress.party.at(3).hp = state.progress.party.at(3).max_hp;
    state.tick(.{ .confirm = true });
    try std.testing.expectEqual(.spell_target, state.phase);
    try std.testing.expect(state.actions[0] == null);
    try std.testing.expectEqual(@as(usize, 1), state.selection);
    state.tick(.{ .confirm = true });
    const queued = state.actions[0].?.spell;
    var effect = battle.Effect{ .actor = 0, .target = queued.target, .kind = .cast, .spell = queued.index };
    state.applySpell(&effect);
    try std.testing.expect(state.hp(1) > 1);
    try std.testing.expectEqual(@as(u8, 8), state.progress.party.at(0).rune_charges[0]);
}

test "canonical rune spells apply damage or connect and spend a charge" {
    const host = try battle.IntegrationHost.init(allocator);
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    const systems = content.value.systems.?;
    for (systems.spells, 0..) |spell, spell_index| {
        if (spell.kind == .source_rule) continue;
        errdefer std.debug.print("spell {s} at index {d}\n", .{ spell.name, spell_index });
        var rune_index: ?usize = null;
        for (systems.runes, 0..) |rune, index| {
            for (rune.spells) |slot| if (slot == spell_index) {
                rune_index = index;
                break;
            };
            if (rune_index != null) break;
        }
        try std.testing.expect(rune_index != null);
        var members: [6]battle.Member = undefined;
        var state = try battle.State.init(content.value, rules.value, &members, 17);
        state.characterMut(0).rune = rune_index;
        state.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        state.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
        if (spell.kind != .damage) state.progress.party.at(0).hp = 1;
        switch (spell.kind) {
            .damage => state.integration = .{ .host = host },
            .skill_bonus_scale, .defense_bonus_scale, .protection, .sleep => {
                try std.testing.expect(!state.canCast(0, spell_index));
                state.integration = .{ .host = host };
            },
            else => {},
        }
        const target = if (spell.kind != .damage and spell.allies) 0 else state.partyCount();
        const before = state.hp(target);
        var effect = battle.Effect{ .actor = 0, .target = target, .kind = .cast, .spell = spell_index };
        state.applySpell(&effect);
        if (spell.kind == .damage) {
            try std.testing.expect(effect.amounts[target] > 0);
            try std.testing.expect(state.hp(target) < before);
            continue;
        }
        try std.testing.expect(effect.affected != 0);
        var remaining: u16 = 0;
        for (state.progress.party.at(0).rune_charges) |charge| remaining += charge;
        try std.testing.expectEqual(@as(u16, 35), remaining);
    }
}

test "canonical unite owners resolve their partners" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, 17);
    const Pair = struct { owner: usize, partner: usize, name: ?[]const u8 = null };
    for ([_]Pair{ .{ .owner = 2, .partner = 1 }, .{ .owner = 5, .partner = 4, .name = "Fisherman attack" } }) |pair| {
        const definition = state.uniteDefinition(pair.owner) orelse return error.MissingUnite;
        if (pair.name) |name| try std.testing.expectEqualStrings(name, definition.name);
        try std.testing.expectEqual(@as(?usize, pair.partner), state.unitePartner(pair.owner));
        try std.testing.expect(state.canUnite(pair.owner));
    }
}

test "magic rune selector follows the source table" {
    const rules = @import("battle").systems;
    try std.testing.expectEqual(@as(?u8, 7), rules.magicRuneSelector(1, 0));
    try std.testing.expectEqual(@as(?u8, 1), rules.magicRuneSelector(27, 0));
    try std.testing.expectEqual(@as(?u8, 4), rules.magicRuneSelector(31, 0));
    try std.testing.expectEqual(@as(?u8, 3), rules.magicRuneSelector(8, 3));
    try std.testing.expectEqual(@as(u32, 50), rules.magicSelectorDamage(100, 7, 0));
    try std.testing.expectEqual(@as(u32, 100), rules.magicSelectorDamage(100, 2, 5));
    try std.testing.expectEqual(@as(u32, 50), rules.magicSelectorDamage(100, 2, 2));
}

test "source-rule spell vocabulary requires battle schema sixteen" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer parsed.deinit();
    var content = parsed.value;
    content.schema = "suikoden-battle-trial/15";
    try std.testing.expectError(error.UnsupportedBattleSchema, content.validate());
}

test "programmed Drops rolls back exhausted setup draws and heals at callback 306" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    const scenes = try battle_fixtures.loadSpellScenesAlloc(allocator);
    defer scenes.deinit();
    const tape: [64]u15 = @splat(100);
    for ([_]usize{ 18, tape.len }) |available| {
        var members: [6]battle.Member = undefined;
        var state = try battle.State.init(content.value, rules.value, &members, 17);
        try state.attachSpellScenes(&scenes.value);
        state.characterMut(0).rune = 1;
        state.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        state.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
        state.progress.party.at(1).hp = 35;
        state.actions = @splat(.defend);
        state.actions[0] = .{ .spell = .{ .index = 2, .target = 1 } };
        state.acted = @splat(true);
        state.acted[0] = false;
        state.phase = .resolving;
        var draws = battle.systems.Draws{ .values = tape[0..available] };
        if (available == 18) {
            try std.testing.expectError(error.RandomInputExhausted, state.tickReplay(.{}, &draws));
            try std.testing.expectEqual(@as(usize, 0), draws.cursor);
            try std.testing.expectEqual(@as(u16, 35), state.hp(1));
            try std.testing.expectEqual(@as(u8, 9), state.progress.party.at(0).rune_charges[0]);
            try std.testing.expect(state.active == null);
            continue;
        }
        state.replay_draws = &draws;
        state.nextAction();
        state.replay_draws = null;
        try std.testing.expect(state.hasSpellScene());
        try std.testing.expectEqual(@as(usize, 19), draws.cursor);
        try std.testing.expectEqual(@as(u16, 306), state.impactTick());
        try std.testing.expectEqual(@as(u16, 307), state.actionDuration());
        for (0..310) |_| {
            if (state.active == null) break;
            const tick = state.effectTicks();
            if (tick < 306) try std.testing.expectEqual(@as(u16, 35), state.hp(1));
            if (tick == 100) {
                const base = battle.layout.cameraForTransition(&state);
                const original = state.spellSceneFrame();
                try std.testing.expect(original.count > 0);
                state.enemy_magic_pulse = .{ .issued_at = state.camera_ticks -% 1, .delta_q12 = 5 * 4096 };
                var pulsed = base;
                pulsed.focus[2] += 5;
                try std.testing.expectEqualDeep(pulsed, battle.layout.worldProjection(&state).standard);
                try std.testing.expectEqualDeep(base, battle.layout.cameraForTransition(&state));
                try std.testing.expect(!std.meta.eql(original.commands[0].vertices, state.spellSceneFrame().commands[0].vertices));
            }
            state.tick(.{});
        }
        try std.testing.expect(state.hp(1) > 35);
        try std.testing.expectEqual(@as(u8, 8), state.progress.party.at(0).rune_charges[0]);
    }
}

test "source sleep honors the exported ward before drawing" {
    const host = try battle.IntegrationHost.init(allocator);
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    const profiles = try allocator.dupe(battle.Profile, content.value.enemies);
    defer allocator.free(profiles);
    for (profiles) |*profile| profile.death_immune = true;
    var view = content.value;
    view.enemies = profiles;
    const systems = view.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (entry.kind == .sleep) break i;
    } else unreachable;
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(view, rules.value, &members, 17);
    state.integration = .{ .host = host };
    state.characterMut(0).rune = systems.runeIndex("wind").?;
    state.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    state.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    var draws = battle.systems.Draws{ .values = &.{} };
    state.replay_draws = &draws;
    var effect = battle.Effect{ .actor = 0, .target = state.partyCount(), .kind = .cast, .spell = spell };
    state.applySpell(&effect);
    try std.testing.expect(!state.replay_exhausted);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    for (state.asleep[state.partyCount() .. state.partyCount() + state.enemyCount()]) |sleep| try std.testing.expectEqual(@as(u8, 0), sleep);
    try std.testing.expectEqual(@as(u8, 8), state.progress.party.at(0).rune_charges[0]);
}
