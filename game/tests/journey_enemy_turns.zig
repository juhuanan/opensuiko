const std = @import("std");
const battle = @import("battle");
const allocator = std.testing.allocator;
const equal = std.testing.expectEqual;
const expect = std.testing.expect;
const support = @import("journey_fixtures.zig");
const Fixtures = support.Fixtures;
const spellIndex = support.spellIndex;

fn nextChosenEnemyTarget(combat: *battle.State, enemy_index: usize) !usize {
    for (0..128) |_| switch (try combat.chooseEnemyTarget(enemy_index)) {
        .selected => |target| return target,
        .none => return error.NoEnemyTarget,
        .pending => continue,
    };
    return error.TargetSelectionTimedOut;
}

fn nextEnemyAttack(combat: *battle.State) !battle.Effect {
    for (0..128) |_| {
        combat.tick(.{});
        if (combat.active) |effect| return effect;
        if (combat.pending_enemy_actor == null) return error.MissingEnemyTurn;
    }
    return error.TargetSelectionTimedOut;
}

test "BonBon uses exported jump contact and return phases with one physical impact" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    combat.phase = .resolving;
    const actor = combat.partyCount();
    const motion = combat.enemy(0).motion.?;
    try equal(@as(u16, 12), motion.approach.ticks);
    try equal(@as(u16, 30), motion.retreat.ticks);
    const home = battle.layout.homePosition(combat, actor);
    const contact = battle.presentation.offset(battle.layout.homePosition(combat, 0), motion.approach.offset);
    combat.active = .{ .actor = actor, .target = 0, .kind = .attack, .amount = 1 };
    try equal(@as(u16, 12), combat.impactTick());
    try equal(@as(u16, 43), combat.actionDuration());
    try std.testing.expectEqualDeep(home, battle.layout.worldPosition(combat, actor));
    const hp = members[0].hp;
    const framing = battle.layout.framing(combat.*);
    for (1..44) |tick| {
        combat.tick(.{});
        try equal(hp - @as(u16, if (tick >= 12) 1 else 0), members[0].hp);
        if (tick < 43) {
            const expected = if (tick <= 13) battle.presentation.leap(home, contact, motion.approach, @intCast(tick)) else battle.presentation.leap(contact, home, motion.retreat, @intCast(tick - 13));
            try std.testing.expectEqualDeep(expected, battle.layout.worldPosition(combat, actor));
            try std.testing.expectEqualDeep(framing, battle.layout.framing(combat.*));
        }
    }
    try expect(combat.active == null);
    try std.testing.expectEqualDeep(home, battle.layout.worldPosition(combat, actor));
    var bad = fixtures.content.value;
    const profiles = try allocator.dupe(battle.Profile, bad.enemies);
    defer allocator.free(profiles);
    bad.enemies = profiles;
    profiles[0].motion.?.duration += 1;
    try std.testing.expectError(error.InvalidBattleAssets, bad.validate());
    profiles[0].motion.?.duration -= 1;
    profiles[0].motion.?.approach.acceleration_step = -0.01;
    try std.testing.expectError(error.InvalidBattleAssets, bad.validate());
    profiles[0].motion.?.approach.acceleration_step = std.math.floatTrueMin(f32);
    try std.testing.expectError(error.InvalidBattleAssets, bad.validate());
}

test "an enemy that falls asleep during target selection skips its turn without a roll" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    const enemy = combat.partyCount();
    for ([_]bool{ false, true }) |pending| {
        combat.startEncounter();
        combat.phase = .resolving;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = enemy, .remaining = 7 };
        if (pending) combat.pending_enemy_actor = enemy;
        combat.asleep[enemy] = 1;
        var draws = battle.systems.Draws{ .values = &.{} };
        try combat.tickReplay(.{}, &draws);
        try expect(combat.acted[enemy] and combat.active == null);
        try expect(combat.pending_enemy_actor == null and combat.coordinator.?.completed);
        try equal(.select, combat.coordinator.?.stage);
        try equal(@as(i32, 7), combat.coordinator.?.remaining);
    }
}

test "Spark ordinary attack drains remaining allies in party order after priority rolls" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    combat.characterMut(0).rune = combat.content.systems.?.runeIndex("spark").?;
    try std.testing.expectEqualStrings("Passive: allies follow an ordinary attack.", combat.runeHint(0));
    combat.phase = .resolving;
    combat.enemy_hp = @splat(1000);
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .attack = 0 };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    const charges = members[0].rune_charges;
    combat.tick(.{});
    try expect(combat.spark_pending);
    while (combat.active != null) combat.tick(.{});
    // Make every enemy faster than every ally; Spark still selects party identity order.
    var enemies: [4]battle.Profile = undefined;
    @memcpy(&enemies, combat.content.enemies);
    for (&enemies) |*enemy| enemy.stats.speed = 9999;
    combat.content.enemies = &enemies;
    for (0..combat.partyCount()) |i| combat.characterMut(i).stats.speed = 1;
    for (combat.acted[1 .. 6 + combat.enemyCount()]) |*acted| acted.* = false;
    for (1..6) |wanted| {
        var expected = combat.random;
        for (0..6 - wanted + combat.enemyCount()) |_| _ = expected.random().int(u15);
        combat.tick(.{});
        try equal(wanted, combat.active.?.actor);
        try equal(.defend, combat.active.?.kind);
        try std.testing.expectEqualDeep(expected, combat.random);
        while (combat.active != null) combat.tick(.{});
    }
    try expect((try nextEnemyAttack(combat)).actor >= combat.partyCount());
    try expect(!combat.spark_pending);
    try std.testing.expectEqualDeep(charges, members[0].rune_charges);

    combat.active = null;
    combat.spark_pending = true;
    combat.acted = @splat(false);
    combat.acted[0] = true;
    members[1].hp = 0;
    combat.departed[2] = true;
    combat.asleep[3] = 1;
    combat.actions[4] = .{ .assist = 0 };
    combat.tick(.{});
    try equal(@as(usize, 5), combat.active.?.actor);
    combat.clearTemporaryStats();
    try expect(!combat.spark_pending);

    combat.active = null;
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.actions[0] = .defend;
    combat.tick(.{});
    try expect(!combat.spark_pending);
    combat.active = null;
    combat.acted[3] = false;
    combat.asleep[3] = 0;
    combat.characterMut(3).rune = combat.characterAt(0).rune;
    combat.unbalanced[3] = 1;
    combat.actions[3] = .{ .attack = 0 };
    combat.tick(.{});
    try equal(.unavailable, combat.active.?.kind);
    try expect(!combat.spark_pending);
}

test "Double-beat preserves native target scan, latch, impact and continuous follow-up motion" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    const vectors = try @import("zon_load").parseFromSlice([]const struct { usize, u6, usize, ?usize }, allocator, @embedFile("fixtures/synthetic/double_beat_targets.zon"), .{});
    defer vectors.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    combat.characterMut(0).rune = combat.content.systems.?.runeIndex("double-beat").?;
    const encounters = try allocator.dupe(battle.Encounter, combat.content.encounters);
    defer allocator.free(encounters);
    combat.content.encounters = encounters;
    combat.encounter = 0;
    const ids: [6][]const u8 = @splat("bonbon");
    const rows: [6]battle.Row = @splat(.front);
    for (vectors.value) |row| {
        const count, const dead, const current, const wanted = row;
        encounters[0].enemies = ids[0..count];
        encounters[0].positions = combat.content.formation_slots[0..count];
        encounters[0].enemy_rows = rows[0..count];
        combat.double_beat_pending[0] = true;
        for (0..count) |i| combat.enemy_hp[i] = if (dead & (@as(u6, 1) << @intCast(i)) != 0) 0 else 1000;
        try equal(wanted, combat.nextDoubleBeatTarget(0, current));
    }
    encounters[0].enemies = ids[0..3];
    encounters[0].positions = combat.content.formation_slots[0..3];
    encounters[0].enemy_rows = rows[0..3];
    combat.enemy_hp = @splat(1000);
    combat.double_beat_pending = @splat(false);
    combat.phase = .resolving;
    combat.actions[0] = .{ .attack = 0 };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    const charges = members[0].rune_charges;
    combat.tick(.{});
    try expect(combat.double_beat_pending[0]);
    const first = combat.active.?;
    const ready = combat.content.party[0].motion.?.ready_tick.?;
    try equal(ready, combat.actionDuration());
    while (combat.action_ticks < combat.impactTick() - 1) combat.tick(.{});
    try equal(@as(u16, 1000), combat.enemy_hp[0]);
    combat.tick(.{});
    try equal(@as(u16, 1000) - @as(u16, @intCast(first.amount)), combat.enemy_hp[0]);
    while (combat.action_ticks < ready - 1) combat.tick(.{});
    const contact = battle.layout.worldPosition(combat, 0);
    combat.tick(.{});
    const second = combat.active.?;
    try equal(@as(?usize, combat.partyCount()), second.followup_from);
    try equal(combat.partyCount() + 1, second.target);
    try equal(@as(u16, 0), combat.action_ticks);
    try std.testing.expectEqualDeep(contact, battle.layout.worldPosition(combat, 0));
    try expect(!combat.double_beat_pending[0]);
    const frame = battle.layout.framing(combat.*);
    try expect(frame.zoom > 0 and frame.zoom <= 1);
    while (combat.action_ticks < combat.impactTick()) combat.tick(.{});
    const hp = @as(u16, 1000) - @as(u16, @intCast(second.amount));
    try equal(hp, combat.enemy_hp[1]);
    combat.tick(.{});
    try equal(hp, combat.enemy_hp[1]);
    while (combat.active != null) combat.tick(.{});
    try std.testing.expectEqualDeep(combat.content.party_positions[0], battle.layout.homePosition(combat, 0));
    try std.testing.expectEqualDeep(charges, members[0].rune_charges);
    // The stop-before-wrap case retains the latch; the following turn clears it.
    combat.enemy_hp = .{ 0, 1000, 0, 0, 0, 0 };
    combat.actions[0] = .{ .attack = 1 };
    combat.acted[0] = false;
    combat.tick(.{});
    try expect(combat.double_beat_pending[0]);
    try equal(combat.content.party[0].motion.?.duration, combat.actionDuration());
    while (combat.active != null) combat.tick(.{});
    combat.acted[0] = false;
    combat.tick(.{});
    try expect(!combat.double_beat_pending[0]);
    try equal(@as(?usize, null), combat.active.?.followup_from);
    combat.clearTemporaryStats();
    for (combat.double_beat_pending) |pending| try expect(!pending);
    var bad = fixtures.content.value;
    const profiles = try allocator.dupe(battle.Profile, bad.party);
    defer allocator.free(profiles);
    bad.party = profiles;
    var motion = profiles[0].motion.?;
    motion.ready_tick = null;
    profiles[0].motion = motion;
    try std.testing.expectError(error.MissingAttackReady, bad.validate());
    motion.ready_tick = motion.impact_tick - 1;
    profiles[0].motion = motion;
    try std.testing.expectError(error.InvalidBattleAssets, bad.validate());
}

test "ordinary attacks consume hit then eligible party critical then impact rolls" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var enemies: [4]battle.Profile = undefined;
    @memcpy(&enemies, fixtures.content.value.enemies);
    enemies[0].stats.skill = 20;
    for ([_]bool{ false, true }) |dodges| {
        enemies[0].dodges_attacks = dodges;
        for (0..64) |seed| {
            var members: [battle.Party.roster_capacity]battle.Member = undefined;
            var state = try fixtures.session(&members);
            state.combat.content.enemies = &enemies;
            try state.beginEncounter(0);
            const combat = &state.combat;
            combat.characterMut(0).stats.skill = 20;
            combat.characterMut(0).stats.luck = 20;
            combat.random = .init(seed);
            combat.phase = .resolving;
            combat.actions[0] = .{ .attack = 0 };
            combat.acted = @splat(true);
            combat.acted[0] = false;
            var expected = combat.random;
            _ = expected.random().int(u15); // Sole eligible actor's priority.
            const hit = expected.random().int(u15) % 100 < 80 or !dodges;
            const critical = hit and expected.random().int(u15) % 100 < 5;
            if (hit) _ = expected.random().int(u15); // Physical impact amount.
            combat.tick(.{});
            if (hit) try equal(.attack, combat.active.?.kind) else try equal(.miss, combat.active.?.kind);
            try equal(critical, combat.active.?.critical);
            try std.testing.expectEqualDeep(expected, combat.random);
        }
    }
}

test "Crow can target surviving rear members and Ant special hits once with source roll boundaries" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    const vectors = try @import("zon_load").parseFromSlice([]const struct { u15, bool }, allocator, @embedFile("fixtures/synthetic/ant_special.zon"), .{});
    defer vectors.deinit();
    for (vectors.value) |row| try equal(row[1], battle.antSpecial(row[0]));
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    try state.beginEncounter(1);
    try std.testing.expectEqualStrings("crow", state.combat.enemy(0).id);
    for (members[0..3]) |*member| {
        member.hp = 0;
        member.status = .unconscious;
    }
    for (0..32) |_| {
        const target = try nextChosenEnemyTarget(&state.combat, 0);
        try expect(target >= 3);
        try equal(.back, state.combat.partyRow(target));
    }
    var special_count: usize = 0;
    var normal_count: usize = 0;
    for (0..64) |_| {
        state.combat.restart();
        state.mode = .field;
        try state.beginEncounter(2);
        const combat = &state.combat;
        // Advance the retained generator so both branches execute across trials.
        for (0..special_count + normal_count) |_| _ = combat.random.random().int(u15);
        try std.testing.expectEqualStrings("red_soldier_ant", combat.enemy(0).id);
        combat.phase = .resolving;
        combat.actions = @splat(.defend);
        combat.acted = @splat(true);
        combat.acted[combat.partyCount()] = false;
        const effect = try nextEnemyAttack(combat);
        try equal(combat.partyCount(), effect.actor);
        if (effect.enemy_special) {
            special_count += 1;
            try expect(!effect.critical);
            try equal(.attack, effect.kind);
            const before = members[effect.target].hp;
            while (combat.action_ticks < combat.impactTick()) combat.tick(.{});
            const after = before -| @as(u16, @intCast(effect.amount));
            try equal(after, members[effect.target].hp);
            combat.tick(.{});
            try equal(after, members[effect.target].hp);
        } else normal_count += 1;
    }
    try expect(special_count > 0 and normal_count > 0);
}

test "three balloons depart at the boundary, retain HP, skip actions and EXP, and allow group revival" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    try state.beginEncounter(0);
    const combat = &state.combat;
    const hp = members[0].hp;
    members[0].status = .poisoned;
    for (0..3) |_| try expect(combat.inflictStatus(0, .balloon));
    try expect(combat.participates(0));
    combat.phase = .resolving;
    combat.acted = @splat(true);
    combat.tick(.{});
    try expect(combat.departed[0]);
    try expect(!combat.participates(0));
    try equal(hp, members[0].hp);
    try equal(.poisoned, members[0].status);
    try equal(@as(u32, 0), combat.experienceAward(0));
    try equal(@as(u8, 3), members[0].balloons);
    try expect(!combat.canAttackTarget(0, 0));
    try expect(!combat.canPhysicalRune(0));
    try equal(.back, combat.partyRow(0));
    try equal(.front, combat.partyRow(3));
    try expect(combat.actor != 0);
    for (0..10) |_| try expect(try nextChosenEnemyTarget(combat, 0) != 0);
    const drops = spellIndex(combat.*, "spell_9");
    const mother = spellIndex(combat.*, "spell_30");
    try expect(!combat.spellValid(combat.content.systems.?.spells[drops], 0));
    try expect(combat.spellValid(combat.content.systems.?.spells[mother], 0));
    combat.characterMut(1).rune = combat.content.systems.?.runeIndex("flowing");
    combat.refillMagic(1);
    try combat.castFieldSpell(1, mother, 0);
    try expect(combat.participates(0));
    try expect(!combat.departed[0]);
    try equal(@as(u8, 0), members[0].balloons);
    try equal(.healthy, members[0].status);
    try equal(members[0].max_hp, members[0].hp);
    const hat = combat.gearIndex(.pointed_hat).?;
    try combat.equip(0, hat);
    try expect(!combat.inflictStatus(0, .balloon));
    try combat.equip(0, null);
    members[0].inventory.slots[2] = .{ .id = .pointed_hat, .uses = 0 };
    try expect(combat.inflictStatus(0, .balloon));

    // One or two balloons do not depart; Needle can prevent the pending third.
    for (1..4) |count| {
        combat.departed = @splat(false);
        members[0].balloons = @intCast(count);
        if (count == 3) {
            members[1].inventory.slots[0] = .{ .id = .needle, .uses = 4 };
            try combat.progress.useItem(combat.rules, 1, 0, 0);
        }
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.tick(.{});
        try expect(combat.participates(0));
    }
    for (members[0..6]) |*member| member.balloons = 3;
    combat.phase = .resolving;
    combat.acted = @splat(true);
    combat.tick(.{});
    try equal(.defeat, combat.phase);
    for (members[0..6]) |member| try expect(member.hp > 0);
    combat.clearTemporaryStats();
    for (combat.departed) |departed| try expect(!departed);
}

test "source enemy policy honors formation, excludes KO and remains usable after the front falls" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    try state.combat.swapFormation(0, 3);
    for (0..128) |_| {
        const target = try nextChosenEnemyTarget(&state.combat, 0);
        try equal(.front, state.combat.partyRow(target));
        try expect(target != 0);
    }
    for (0..3) |slot| {
        const member = state.combat.formationOrder()[slot];
        members[member].hp = 0;
        members[member].status = .unconscious;
    }
    state.combat.encounter = 2;
    try expect(try state.combat.chooseEnemyTarget(1) == .none);
    try expect(try state.combat.chooseEnemyTarget(0) == .none);
    state.combat.promoteRearMembers();
    for (0..32) |_| {
        const target = try nextChosenEnemyTarget(&state.combat, 0);
        try expect(members[target].hp > 0);
        try equal(.front, state.combat.partyRow(target));
    }
}
