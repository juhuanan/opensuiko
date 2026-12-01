const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const field = h.field;
const world_battle = h.world_battle;
const stateBytes = h.stateBytes;

test "generated Water heals living allies at246 and binds four orbits per party slot" {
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
    try combat.attachSpellScenes(&packet.value);
    combat.characterMut(0).rune = fixture.view.systems.?.runeIndex("water");
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    for (combat.progress.party.items(), 0..) |member, index| {
        member.max_hp = 1000;
        member.hp = if (index == 2) 0 else @intCast(10 + index);
        member.status = if (index == 2) .unconscious else .poisoned;
    }
    combat.protection[3] = 2;
    combat.rune_blocked[4] = true;
    combat.accuracy_reduced[4] = true;
    const enemy_hp = combat.enemy_hp;
    var spell_index: usize = 0;
    for (fixture.view.systems.?.spells, 0..) |spell, index| if (std.mem.eql(u8, spell.id, "spell_11")) {
        spell_index = index;
    };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell_index, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    try std.testing.expectEqual(@as(u8, 6), combat.active.?.scene.?.party_count);
    try std.testing.expectEqual(@as(u8, 5), combat.active.?.scene.?.target_count);
    while (combat.active != null) {
        const tick = combat.effectTicks();
        for (combat.progress.party.items(), 0..) |member, index| {
            const hp: u16 = if (index == 2) 0 else @intCast(10 + index + @as(usize, if (tick >= 246 and index != 3) 300 else 0));
            try std.testing.expectEqual(hp, member.hp);
            if (tick >= 246 and index != 2) try std.testing.expectEqual(.healthy, member.status);
        }
        try std.testing.expectEqualDeep(enemy_hp, combat.enemy_hp);
        try std.testing.expect(combat.spellReaction(2) == null);
        if (tick >= 246) {
            try std.testing.expect(!combat.rune_blocked[4]);
            try std.testing.expect(!combat.accuracy_reduced[4]);
            try std.testing.expectEqual(@as(u8, 0), combat.spellReaction(0).?.animation);
        }
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 307), combat.action_ticks);
    try std.testing.expectEqual(@as(u8, 8), combat.progress.party.at(0).rune_charges[2]);
    try std.testing.expectEqual(@as(usize, 73), draws.cursor);
}

test "all four source consumables dispatch with exact effects and separate owner recovery" {
    const source = try world_battle.load(allocator, world_battle.zon);
    defer source.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const ids = [_]field.items.Id{ .medicine, .mega_medicine, .antitoxin, .needle };
    for (ids) |id| for (0..6) |user| for (0..6) |target| for ([_]bool{ false, true }) |protected| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.content.medicine_timings = source.value.medicine_timings;
        combat.progress.party.at(target).max_hp = 1000;
        combat.progress.party.at(target).hp = 100;
        combat.progress.party.at(target).status = .poisoned;
        combat.progress.party.at(target).balloons = 2;
        combat.rune_blocked[target] = true;
        combat.accuracy_reduced[target] = true;
        combat.unbalanced[target] = 2;
        combat.protection[target] = if (protected) 3 else 0;
        combat.progress.party.at(user).inventory.slots = @splat(null);
        combat.progress.party.at(user).inventory.slots[0] = .{ .id = id, .uses = 1 };
        combat.progress.party.at(user).inventory.slots[1] = .{ .id = .bandanna, .uses = 0 };
        combat.actions = @splat(.defend);
        combat.actions[user] = .{ .item = .{ .slot = 0, .target = target, .id = id } };
        combat.acted = @splat(true);
        combat.phase = .resolving;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = user, .cached = .round_end };
        var draws = rules.Draws{ .values = &.{} };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(id, combat.medicine_action.?.id);
        try std.testing.expectEqual(field.items.Id.bandanna, combat.progress.party.at(user).inventory.slots[0].?.id);
        const timing = combat.medicine_action.?.timing;
        const impact_delay: u16 = switch (id) {
            .medicine, .mega_medicine => 32,
            .antitoxin => 31,
            .needle => 12,
            else => unreachable,
        };
        const release_delay: u16 = switch (id) {
            .medicine, .mega_medicine => 64,
            .antitoxin => 33,
            .needle => 14,
            else => unreachable,
        };
        try std.testing.expectEqual(timing.target_start + impact_delay, timing.impact_tick);
        try std.testing.expectEqual(timing.target_start + release_delay, timing.target_release);
        const end = if (user == target) timing.target_release else @max(timing.owner_release, timing.target_release);
        while (combat.medicine_action.?.ticks < end) {
            const age = combat.medicine_action.?.ticks;
            const after = age >= timing.impact_tick;
            const amount: u16 = if (!after or protected) 0 else switch (id) {
                .medicine => 100,
                .mega_medicine => 500,
                else => 0,
            };
            try std.testing.expectEqual(@as(u16, 100) + amount, combat.progress.party.at(target).hp);
            try std.testing.expectEqual(if (after and id == .antitoxin) field.game_state.Status.healthy else .poisoned, combat.progress.party.at(target).status);
            try std.testing.expectEqual(@as(u8, if (after and id == .needle) 1 else 2), combat.progress.party.at(target).balloons);
            try std.testing.expectEqual(age >= timing.target_release, combat.medicine_action.?.target_released);
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expect(combat.medicine_action.?.owner_released);
        try std.testing.expect(combat.medicine_action.?.target_released);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
        try std.testing.expect(combat.rune_blocked[target] and combat.accuracy_reduced[target]);
        try std.testing.expectEqual(@as(u8, 2), combat.unbalanced[target]);
        try std.testing.expectEqual(@as(u8, if (protected) 3 else 0), combat.protection[target]);
    };
}

test "no-effect cure self-use spends a use and retains the preparation owner" {
    const source = try world_battle.load(allocator, world_battle.zon);
    defer source.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    for ([_]field.items.Id{ .antitoxin, .needle }) |id| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.content.medicine_timings = source.value.medicine_timings;
        combat.actions = @splat(.defend);
        combat.actions[0] = .{ .item = .{ .slot = 0, .target = 0, .id = id } };
        combat.progress.party.at(0).inventory.slots[0] = .{ .id = id, .uses = 2 };
        combat.acted = @splat(true);
        combat.phase = .resolving;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = 0, .cached = .round_end };
        var draws = rules.Draws{ .values = &.{} };
        try combat.tickReplay(.{}, &draws);
        const timing = combat.medicine_action.?.timing;
        while (combat.medicine_action.?.ticks < timing.owner_release) {
            if (combat.medicine_action.?.ticks >= timing.target_start) {
                try std.testing.expect(combat.medicine_action.?.target_released);
                try std.testing.expect(combat.medicine_action.?.target_interrupted);
                try std.testing.expect(!combat.medicine_action.?.owner_released);
            }
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expect(combat.medicine_action.?.owner_released);
        try std.testing.expectEqual(@as(u16, 1), combat.progress.party.at(0).inventory.slots[0].?.uses);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    }
}

test "source Earth spell buffs preserve ailments and accept a Turtle target" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    for ([_][]const u8{ "Clay Guardian", "Copper Flesh", "Guardian of Earth" }) |name| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        const systems = combat.content.systems.?;
        const spell = for (systems.spells, 0..) |definition, i| {
            if (std.mem.eql(u8, definition.name, name)) break i;
        } else return error.MissingBuff;
        combat.characterMut(0).rune = for (systems.runes, 0..) |rune, i| {
            var owns = false;
            for (rune.spells) |maybe| if (maybe == spell) {
                owns = true;
            };
            if (owns) break i;
        } else return error.MissingBuffRune;
        combat.characterMut(1).rune = systems.runeIndex("turtle").?;
        combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        combat.progress.party.at(1).status = .poisoned;
        combat.progress.party.at(1).balloons = 2;
        combat.asleep[1] = 1;
        combat.unbalanced[1] = 2;
        combat.accuracy_reduced[1] = true;
        combat.rune_blocked[1] = true;
        combat.temporary_stats[1] = .{ .defense_bonus = -51, .skill_bonus = 73 };
        combat.temporary_stats[2].defense_bonus = 50;
        var draws = rules.Draws{ .values = &.{} };
        combat.replay_draws = &draws;
        const before = combat.progress.party.at(1).hp;
        var effect = battle.Effect{ .actor = 0, .target = 1, .kind = .cast, .spell = spell };
        combat.applySpell(&effect);
        combat.replay_draws = null;
        try std.testing.expectEqual(@as(@FieldType(battle.Effect, "kind"), .cast), effect.kind);
        const copper = std.mem.eql(u8, name, "Copper Flesh");
        try std.testing.expectEqual(@as(i16, if (copper) -51 else -76), combat.temporary_stats[1].defense_bonus);
        try std.testing.expectEqual(@as(i16, 73), combat.temporary_stats[1].skill_bonus);
        try std.testing.expectEqual(@as(u8, if (copper) 3 else 0), combat.protection[1]);
        try std.testing.expectEqual(@as(i16, if (std.mem.eql(u8, name, "Guardian of Earth")) 75 else 50), combat.temporary_stats[2].defense_bonus);
        try std.testing.expectEqual(before, combat.progress.party.at(1).hp);
        try std.testing.expectEqual(field.game_state.Status.poisoned, combat.progress.party.at(1).status);
        try std.testing.expectEqual(@as(u8, 2), combat.progress.party.at(1).balloons);
        try std.testing.expectEqual(@as(u8, 1), combat.asleep[1]);
        try std.testing.expectEqual(@as(u8, 2), combat.unbalanced[1]);
        try std.testing.expect(combat.accuracy_reduced[1] and combat.rune_blocked[1]);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    }
}

test "generated Clay applies one Turtle-compatible buff and rolls back a late particle draw failure" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    for ([_]bool{ true, false }) |exhaust| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachSpellScenes(&packet.value);
        combat.characterMut(0).rune = combat.content.systems.?.runeIndex("earth").?;
        combat.characterMut(1).rune = combat.content.systems.?.runeIndex("turtle").?;
        combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        combat.temporary_stats[1].defense_bonus = -51;
        const spell = for (combat.content.systems.?.spells, 0..) |entry, i| {
            if (std.mem.eql(u8, entry.name, "Clay Guardian")) break i;
        } else unreachable;
        combat.actions = @splat(.defend);
        combat.actions[0] = .{ .spell = .{ .index = spell, .target = 1 } };
        combat.acted = @splat(true);
        combat.acted[0] = false;
        combat.phase = .resolving;
        const short_values: [30]u15 = @splat(0);
        var draws = if (exhaust) rules.Draws{ .values = &short_values } else rules.Draws{ .bios_state = 17 };
        combat.replay_draws = &draws;
        combat.nextAction();
        combat.replay_draws = null;
        while (combat.effectTicks() < 176) try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(@as(i16, -51), combat.temporary_stats[1].defense_bonus);
        if (exhaust) {
            const before = try stateBytes(combat);
            defer allocator.free(before);
            const cursor = draws.cursor;
            try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
            const after = try stateBytes(combat);
            defer allocator.free(after);
            try std.testing.expectEqualSlices(u8, before, after);
            try std.testing.expectEqual(cursor, draws.cursor);
            continue;
        }
        const hp = combat.progress.party.at(1).hp;
        var stopped_draws: usize = 0;
        while (combat.active != null) {
            const age = combat.effectTicks();
            if (age == 272) stopped_draws = draws.cursor;
            try std.testing.expectEqual(@as(i16, if (age < 177) -51 else -76), combat.temporary_stats[1].defense_bonus);
            try std.testing.expectEqual(hp, combat.progress.party.at(1).hp);
            if (age == 210 or age == 244) try std.testing.expectEqualDeep([3]u8{ 128, 128, 128 }, combat.spellReaction(1).?.color);
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(stopped_draws, draws.cursor);
        try std.testing.expectEqual(@as(u8, 8), combat.progress.party.at(0).rune_charges[0]);
        try std.testing.expectEqual(@as(u16, 337), combat.action_ticks);
    }
}

test "generated Guardian of Earth buffs living allies once at289 and releases353" {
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
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.name, "Guardian of Earth")) break i;
    } else unreachable;
    combat.characterMut(0).rune = for (systems.runes, 0..) |rune, i| {
        var owns = false;
        for (rune.spells) |maybe| if (maybe == spell) {
            owns = true;
        };
        if (owns) break i;
    } else unreachable;
    combat.characterMut(1).rune = systems.runeIndex("turtle").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.temporary_stats[1].defense_bonus = -51;
    combat.temporary_stats[2].defense_bonus = 50;
    combat.progress.party.at(2).hp = 0;
    combat.progress.party.at(2).status = .unconscious;
    combat.protection[1] = 2;
    const hp = combat.progress.party.at(1).hp;
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 1 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    try std.testing.expectEqual(@as(u8, 5), combat.active.?.scene.?.target_count);
    var stop_draws: usize = 0;
    while (combat.active != null) {
        const age = combat.effectTicks();
        if (age == 320) stop_draws = draws.cursor;
        try std.testing.expectEqual(@as(i16, if (age < 289) -51 else -76), combat.temporary_stats[1].defense_bonus);
        try std.testing.expectEqual(@as(i16, 50), combat.temporary_stats[2].defense_bonus);
        try std.testing.expectEqual(hp, combat.progress.party.at(1).hp);
        try std.testing.expect(combat.spellReaction(2) == null);
        if (age == 161 or age == 193 or age == 225 or age == 257) try std.testing.expectEqualDeep([3]u8{ 128, 128, 128 }, combat.spellReaction(1).?.color);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(stop_draws, draws.cursor);
    try std.testing.expectEqual(@as(u8, 8), combat.progress.party.at(0).rune_charges[3]);
    try std.testing.expectEqual(@as(u16, 353), combat.action_ticks);
}

test "generated Copper Flesh protects a Turtle target at225 and releases449" {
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
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_23")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("earth").?;
    combat.characterMut(1).rune = systems.runeIndex("turtle").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(1).status = .poisoned;
    const hp = combat.progress.party.at(1).hp;
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 1 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    const cursor = draws.cursor;
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u8, if (age < 225) 0 else 3), combat.protection[1]);
        try std.testing.expectEqual(hp, combat.progress.party.at(1).hp);
        try std.testing.expectEqual(field.game_state.Status.poisoned, combat.progress.party.at(1).status);
        if (age == 225 or age == 259 or age == 293) try std.testing.expectEqualDeep([3]u8{ 128, 128, 128 }, combat.spellReaction(1).?.color);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(cursor, draws.cursor);
    try std.testing.expectEqual(@as(u8, 8), combat.progress.party.at(0).rune_charges[2]);
    try std.testing.expectEqual(@as(u16, 449), combat.action_ticks);
}

test "generated Mother Ocean binds fallen allies and heals once at366 before release431" {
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
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_30")) break i;
    } else unreachable;
    combat.characterMut(0).rune = for (systems.runes, 0..) |rune, i| {
        var owns = false;
        for (rune.spells) |maybe| if (maybe == spell) {
            owns = true;
        };
        if (owns) break i;
    } else unreachable;
    combat.characterMut(1).rune = systems.runeIndex("turtle").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(1).status = .poisoned;
    combat.progress.party.at(1).hp = 1;
    combat.progress.party.at(2).hp = 0;
    combat.progress.party.at(2).status = .unconscious;
    combat.progress.party.at(3).hp = combat.progress.party.at(3).max_hp / 2;
    combat.progress.party.at(3).balloons = 3;
    combat.beginDeparture(3);
    combat.protection[1] = 2;
    combat.progress.party.at(4).hp = 0;
    combat.progress.party.at(4).status = .unconscious;
    combat.rune_blocked[4] = true;
    combat.protection[4] = 2;
    var fallback_members = members;
    var fallback = combat;
    fallback.integration = null;
    fallback.progress.party = .init(&fallback_members);
    fallback.knockout_pending[2] = true;
    var effect: battle.Effect = .{ .kind = .cast, .actor = 0, .target = 1, .spell = spell };
    fallback.applySpell(&effect);
    try std.testing.expect(!fallback.knockout_pending[2]);
    try std.testing.expectEqual(@as(u16, 0), fallback_members[4].hp);
    try std.testing.expectEqual(.unconscious, fallback_members[4].status);
    try std.testing.expect(!fallback.rune_blocked[4]);
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 1 } };
    combat.actions[2] = null;
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.acted[2] = false;
    combat.acted[3] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    const cursor = draws.cursor;
    try std.testing.expectEqual(@as(u8, 6), combat.active.?.scene.?.target_count);
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, 1), combat.progress.party.at(1).hp);
        try std.testing.expectEqual(if (age < 366) field.game_state.Status.poisoned else field.game_state.Status.healthy, combat.progress.party.at(1).status);
        try std.testing.expectEqual(@as(u16, if (age < 366) 0 else combat.progress.party.at(2).max_hp), combat.progress.party.at(2).hp);
        try std.testing.expectEqual(if (age < 366) field.game_state.Status.unconscious else field.game_state.Status.healthy, combat.progress.party.at(2).status);
        try std.testing.expectEqual(age >= 366, combat.acted[2]);
        try std.testing.expect(!combat.acted[3]);
        try std.testing.expectEqual(age < 366, combat.departed[3]);
        try std.testing.expectEqual(@as(u16, if (age < 366) combat.progress.party.at(3).max_hp / 2 else combat.progress.party.at(3).max_hp), combat.progress.party.at(3).hp);
        try std.testing.expectEqual(@as(u8, if (age < 366) 3 else 0), combat.progress.party.at(3).balloons);
        try std.testing.expectEqual(@as(u16, 0), combat.progress.party.at(4).hp);
        try std.testing.expectEqual(.unconscious, combat.progress.party.at(4).status);
        try std.testing.expect(!combat.knockout_pending[4]);
        try std.testing.expectEqual(age < 366, combat.rune_blocked[4]);
        if (age == 247) try std.testing.expect(combat.spellReaction(2) != null);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(cursor, draws.cursor);
    try std.testing.expectEqual(@as(u8, 8), combat.progress.party.at(0).rune_charges[3]);
    try std.testing.expectEqual(@as(u16, 431), combat.action_ticks);
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(@as(usize, 3), combat.active.?.actor);
    try std.testing.expectEqual(.defend, combat.active.?.kind);
}

test "generated Rain of Kindness heals living allies once396 and releases397" {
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
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_12")) break i;
    } else unreachable;
    combat.characterMut(0).rune = for (systems.runes, 0..) |rune, i| {
        var owns = false;
        for (rune.spells) |maybe| if (maybe == spell) {
            owns = true;
        };
        if (owns) break i;
    } else unreachable;
    combat.characterMut(1).rune = systems.runeIndex("turtle").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(1).status = .poisoned;
    combat.progress.party.at(1).hp = 1;
    combat.progress.party.at(2).hp = 0;
    combat.progress.party.at(2).status = .unconscious;
    combat.protection[1] = 2;
    combat.progress.party.at(3).hp = 1;
    combat.progress.party.at(3).status = .poisoned;
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 1 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    var cursor = draws.cursor;
    try std.testing.expectEqual(@as(u8, 5), combat.active.?.scene.?.target_count);
    while (combat.active != null) {
        const age = combat.effectTicks();
        if (age == 336) cursor = draws.cursor;
        try std.testing.expectEqual(@as(u16, 1), combat.progress.party.at(1).hp);
        try std.testing.expectEqual(if (age < 396) field.game_state.Status.poisoned else field.game_state.Status.healthy, combat.progress.party.at(1).status);
        try std.testing.expectEqual(@as(u16, 0), combat.progress.party.at(2).hp);
        try std.testing.expectEqual(@as(u16, if (age < 396) 1 else combat.progress.party.at(3).max_hp), combat.progress.party.at(3).hp);
        try std.testing.expectEqual(field.game_state.Status.unconscious, combat.progress.party.at(2).status);
        if (age == 277) {
            try std.testing.expect(combat.spellReaction(2) == null);
            try std.testing.expect(combat.spellReaction(3) != null);
        }
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(cursor, draws.cursor);
    try std.testing.expectEqual(@as(u8, 8), combat.progress.party.at(0).rune_charges[3]);
    try std.testing.expectEqual(@as(u16, 397), combat.action_ticks);
}

test "generated sound scenes revive368 or heal364 and consume only scheduled draws" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    for ([_][]const u8{ "spell_6", "spell_7" }, 0..) |id, variant| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachSpellScenes(&packet.value);
        const systems = combat.content.systems.?;
        const spell = for (systems.spells, 0..) |entry, i| {
            if (std.mem.eql(u8, entry.id, id)) break i;
        } else unreachable;
        combat.characterMut(0).rune = for (systems.runes, 0..) |rune, i| {
            var owns = false;
            for (rune.spells) |maybe| if (maybe == spell) {
                owns = true;
            };
            if (owns) break i;
        } else unreachable;
        combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
        combat.progress.party.at(1).hp = if (variant == 0) 0 else 1;
        combat.progress.party.at(1).status = if (variant == 0) .unconscious else .poisoned;
        combat.progress.party.at(2).hp = 0;
        combat.progress.party.at(2).status = .unconscious;
        combat.actions = @splat(.defend);
        combat.actions[0] = .{ .spell = .{ .index = spell, .target = 1 } };
        combat.acted = @splat(true);
        combat.acted[0] = false;
        combat.phase = .resolving;
        var draws = rules.Draws{ .bios_state = 17 };
        combat.replay_draws = &draws;
        combat.nextAction();
        combat.replay_draws = null;
        const cursor = draws.cursor;
        const impact: u16 = if (variant == 0) 368 else 364;
        const healed: u16 = if (variant == 0) combat.progress.party.at(1).max_hp / 3 else @min(combat.progress.party.at(1).max_hp, 301);
        while (combat.active != null) {
            const age = combat.effectTicks();
            try std.testing.expectEqual(if (age < impact) @as(u16, if (variant == 0) 0 else 1) else healed, combat.progress.party.at(1).hp);
            try std.testing.expectEqual(@as(u16, 0), combat.progress.party.at(2).hp);
            if (age >= impact) try std.testing.expectEqual(field.game_state.Status.healthy, combat.progress.party.at(1).status);
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(cursor + @as(usize, if (variant == 0) 33 else 162), draws.cursor);
        try std.testing.expectEqual(impact + 1, combat.action_ticks);
    }
}

test "generated Healing Wind respects HP protection cures288 and releases289 without visual draws" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    for ([_]u8{ 0, 2 }) |protection| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachSpellScenes(&packet.value);
        const systems = combat.content.systems.?;
        const spell = for (systems.spells, 0..) |entry, i| {
            if (std.mem.eql(u8, entry.id, "spell_15")) break i;
        } else unreachable;
        combat.characterMut(0).rune = for (systems.runes, 0..) |rune, i| {
            var owns = false;
            for (rune.spells) |maybe| if (maybe == spell) {
                owns = true;
            };
            if (owns) break i;
        } else unreachable;
        combat.characterMut(1).rune = systems.runeIndex("turtle").?;
        combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
        combat.progress.party.at(1).status = .poisoned;
        combat.progress.party.at(1).hp = 1;
        combat.progress.party.at(2).hp = 0;
        combat.progress.party.at(2).status = .unconscious;
        combat.protection[1] = protection;
        combat.actions = @splat(.defend);
        combat.actions[0] = .{ .spell = .{ .index = spell, .target = 1 } };
        combat.acted = @splat(true);
        combat.acted[0] = false;
        combat.phase = .resolving;
        var draws = rules.Draws{ .bios_state = 17 };
        combat.replay_draws = &draws;
        combat.nextAction();
        combat.replay_draws = null;
        const cursor = draws.cursor;
        while (combat.active != null) {
            const age = combat.effectTicks();
            try std.testing.expectEqual(@as(u16, if (age < 288 or protection != 0) 1 else combat.progress.party.at(1).max_hp), combat.progress.party.at(1).hp);
            try std.testing.expectEqual(if (age < 288) field.game_state.Status.poisoned else field.game_state.Status.healthy, combat.progress.party.at(1).status);
            try std.testing.expectEqual(@as(u16, 0), combat.progress.party.at(2).hp);
            try std.testing.expectEqual(field.game_state.Status.unconscious, combat.progress.party.at(2).status);
            try std.testing.expect(combat.spellReaction(2) == null);
            if (age == 193) try std.testing.expectEqual(@as(u8, 0), combat.spellReaction(1).?.animation);
            try std.testing.expectEqual(@as(u8, if (age < 288) 9 else 8), combat.progress.party.at(0).rune_charges[2]);
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(cursor, draws.cursor);
        try std.testing.expectEqual(@as(u8, 8), combat.progress.party.at(0).rune_charges[2]);
        try std.testing.expectEqual(@as(u16, 289), combat.action_ticks);
    }
}

test "generated Wind of Sleep preserves KO gaps wards and HP protection and rolls only361" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    for ([_]bool{ false, true }) |immune| {
        var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
        defer fixture.deinit();
        for (fixture.profiles.?) |*profile| if (std.mem.eql(u8, profile.id, "bonbon")) {
            profile.death_immune = immune;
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
        combat.protection[combat.partyCount() + 2] = 2;
        try combat.attachSpellScenes(&packet.value);
        const systems = combat.content.systems.?;
        const spell = for (systems.spells, 0..) |entry, i| {
            if (std.mem.eql(u8, entry.id, "spell_13")) break i;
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
        try std.testing.expectEqual(@as(usize, 101), draws.cursor);
        var status_draw: usize = 0;
        var expected_sleep = [2]u8{ 0, 0 };
        while (combat.active != null) {
            const age = combat.effectTicks();
            try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
            try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[1]);
            try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
            try std.testing.expectEqual(@as(u8, 2), combat.protection[combat.partyCount() + 2]);
            if (age < 361 or immune) {
                try std.testing.expectEqual(@as(u8, 0), combat.asleep[combat.partyCount() + 1]);
                try std.testing.expectEqual(@as(u8, 0), combat.asleep[combat.partyCount() + 2]);
            }
            try std.testing.expectEqual(@as(u8, if (age < 361) 9 else 8), combat.progress.party.at(0).rune_charges[0]);
            try std.testing.expect(combat.spellReaction(combat.partyCount()) == null);
            const reaction = combat.spellReaction(combat.partyCount() + 1);
            if (immune or age < 193 or age >= 360) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
            if (age == 360) {
                status_draw = draws.cursor;
                if (!immune) {
                    const values: [8192]u15 = @splat(32767);
                    var short = rules.Draws{ .values = values[0 .. status_draw + 1], .cursor = status_draw };
                    const before = try stateBytes(combat);
                    defer allocator.free(before);
                    const before_members = members;
                    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short));
                    const after = try stateBytes(combat);
                    defer allocator.free(after);
                    try std.testing.expectEqualSlices(u8, before, after);
                    try std.testing.expectEqualDeep(before_members, members);
                    try std.testing.expectEqual(status_draw, short.cursor);

                    var oracle = draws;
                    for (&expected_sleep) |*status| status.* = if ((@as(u32, try oracle.next()) * 100 / 32767) % 100 >= 30) 1 else 0;
                }
            }
            if (age >= 361) try std.testing.expectEqual(status_draw + @as(usize, if (immune) 0 else 2), draws.cursor);
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(@as(u16, 417), combat.action_ticks);
        try std.testing.expectEqual(expected_sleep[0], combat.asleep[combat.partyCount() + 1]);
        try std.testing.expectEqual(expected_sleep[1], combat.asleep[combat.partyCount() + 2]);
    }
}
