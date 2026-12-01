const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const allocator = std.testing.allocator;
const equal = std.testing.expectEqual;
const expect = std.testing.expect;
const support = @import("journey_fixtures.zig");
const Fixtures = support.Fixtures;
const confirm = support.confirm;
const spellIndex = support.spellIndex;
const castNow = support.castNow;

test "Turtle blocks new status changes and individual Unite recovery without clearing existing ailments" {
    const host = try battle.IntegrationHost.init(allocator);
    defer host.deinit();
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    try state.beginEncounter(0);
    const combat = &state.combat;
    try expect(combat.inflictStatus(0, .poison));
    try expect(!combat.inflictStatus(0, .poison));
    for (0..3) |_| try expect(combat.inflictStatus(0, .balloon));
    try expect(!combat.inflictStatus(0, .balloon));
    try expect(combat.inflictStatus(0, .sleep));
    try expect(!combat.inflictStatus(0, .sleep));
    try equal(@as(u8, 3), members[0].balloons);
    const turtle = combat.content.systems.?.runeIndex("turtle").?;
    combat.characterMut(0).rune = turtle;
    const existing = members[0];
    for (std.enums.values(battle.Ailment)) |ailment| try expect(!combat.inflictStatus(0, ailment));
    try std.testing.expectEqualDeep(existing, members[0]);
    try equal(@as(u8, 1), combat.asleep[0]);
    combat.characterMut(5).rune = turtle;
    combat.active = .{ .actor = 4, .partner = 5, .target = 6, .kind = .unite, .amount = 0 };
    combat.phase = .resolving;
    combat.action_ticks = combat.actionDuration() - 1;
    combat.tick(.{});
    try equal(@as(u8, 2), combat.unbalanced[4]);
    try equal(@as(u8, 0), combat.unbalanced[5]);
    combat.characterMut(3).rune = turtle;
    combat.characterMut(0).rune = combat.content.systems.?.runeIndex("earth").?;
    combat.asleep[0] = 0;
    combat.characterMut(0).stats.magic = 200;
    combat.refillMagic(0);
    const protection = spellIndex(combat.*, "spell_23");
    const tier = combat.spellTier(0, protection).?;
    const charges = members[0].rune_charges[tier];
    combat.integration = .{ .host = host };
    combat.active = .{ .actor = 0, .target = 3, .kind = .cast, .spell = protection };
    combat.action_ticks = combat.impactTick() - 1;
    combat.tick(.{});
    // Copper Flesh calls the direct setter, bypassing Turtle's acquisition gate.
    try equal(@as(u8, 3), combat.protection[3]);
    try equal(charges - 1, members[0].rune_charges[tier]);
    try expect(!combat.inflictStatus(99, .sleep));
    members[1].hp = 0;
    try expect(!combat.inflictStatus(1, .poison));
}

test "accuracy and Rune blocking are distinct, cure at full HP and leave recovery/protection intact" {
    const host = try battle.IntegrationHost.init(allocator);
    defer host.deinit();
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    try state.beginEncounter(0);
    const combat = &state.combat;
    combat.integration = .{ .host = host };
    const fire = spellIndex(combat.*, "spell_1");
    try expect(combat.canCast(0, fire));
    try expect(combat.inflictStatus(0, .rune_blocked));
    try expect(!combat.canCast(0, fire));
    try expect(!combat.hasMagic(0));
    try expect(combat.canAttackTarget(0, 0));
    try expect(combat.inflictStatus(0, .accuracy_reduced));
    try expect(!combat.inflictStatus(0, .accuracy_reduced));
    try expect(combat.inflictStatus(0, .sleep));
    try expect(!combat.canAttackTarget(0, 0));
    try expect(combat.canPhysicalRune(2));
    try expect(combat.inflictStatus(2, .rune_blocked));
    try expect(!combat.canPhysicalRune(2));
    combat.unbalanced[0] = 2;
    combat.protection[0] = 3;
    combat.characterMut(1).rune = combat.content.systems.?.runeIndex("water").?;
    combat.refillMagic(1);
    const heal = spellIndex(combat.*, "spell_9");
    const tier = combat.spellTier(1, heal).?;
    const before = members[1].rune_charges[tier];
    try equal(members[0].max_hp, members[0].hp);
    try combat.castFieldSpell(1, heal, 0);
    try expect(!combat.rune_blocked[0]);
    try expect(!combat.accuracy_reduced[0]);
    try equal(@as(u8, 0), combat.asleep[0]);
    try equal(@as(u8, 2), combat.unbalanced[0]);
    try equal(@as(u8, 3), combat.protection[0]);
    try equal(before - 1, members[1].rune_charges[tier]);
    try expect(combat.rune_blocked[2]);
    combat.unbalanced[0] = 0;
    try expect(combat.canCast(0, fire));
    combat.accuracy_reduced[0] = true;
    combat.phase = .escaped;
    confirm(&state);
    try equal(.field, state.mode);
    try expect(!combat.rune_blocked[2] and !combat.accuracy_reduced[0]);
}

test "native poison costs five percent at one battle boundary and a cure prevents the next tick" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    try state.beginEncounter(0);
    members[1].hp = 1;
    members[1].status = .poisoned;
    members[0].status = .poisoned;
    const before = members[0].hp;
    combat.phase = .resolving;
    combat.active = null;
    combat.acted = @splat(true);
    combat.tick(.{});
    try equal(before - members[0].max_hp / 20, members[0].hp);
    try equal(@as(u16, 0), members[1].hp);
    try equal(field.game_state.Status.unconscious, members[1].status);
    const after = members[0].hp;
    combat.tick(.{});
    try equal(after, members[0].hp);
    members[0].inventory.slots[0] = .{ .id = .antitoxin, .uses = 4 };
    try combat.progress.useItem(combat.rules, 0, 0, 0);
    combat.phase = .resolving;
    combat.active = null;
    combat.acted = @splat(true);
    combat.tick(.{});
    try equal(after, members[0].hp);
    try equal(@as(u16, 0), battle.systems.battlePoison(19));
    try equal(battle.systems.FieldPoison{ .cured = false, .damage = 0 }, battle.systems.fieldPoison(20, 100, 255));
    try equal(battle.systems.FieldPoison{ .cured = true, .damage = 0 }, battle.systems.fieldPoison(100, 100, 0));
}

test "Fog and Clay scale additive bonuses and Copper Flesh preserves unrelated effects" {
    const host = try battle.IntegrationHost.init(allocator);
    defer host.deinit();
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    try state.beginEncounter(0);
    combat.integration = .{ .host = host };
    combat.characterMut(1).rune = combat.content.systems.?.runeIndex("water").?;
    combat.refillMagic(1);
    combat.temporary_stats[6].skill_bonus = 100;
    const base_skill = combat.stats(6).skill - 100;
    castNow(combat, 1, spellIndex(combat.*, "spell_10"), 6);
    try equal(@as(i16, 80), combat.temporary_stats[6].skill_bonus);
    try equal(base_skill + 80, combat.stats(6).skill);
    castNow(combat, 1, spellIndex(combat.*, "spell_10"), 6);
    try equal(@as(i16, 64), combat.temporary_stats[6].skill_bonus);
    combat.characterMut(1).rune = combat.content.systems.?.runeIndex("earth").?;
    combat.refillMagic(1);
    combat.temporary_stats[0].defense_bonus = 100;
    const defense = combat.stats(0).defense - 100;
    castNow(combat, 1, spellIndex(combat.*, "spell_21"), 0);
    try equal(@as(i16, 150), combat.temporary_stats[0].defense_bonus);
    try equal(defense + 150, combat.stats(0).defense);
    members[0].status = .poisoned;
    members[0].balloons = 2;
    combat.unbalanced[0] = 1;
    castNow(combat, 1, spellIndex(combat.*, "spell_23"), 0);
    try equal(@as(u8, 3), combat.protection[0]);
    try equal(field.game_state.Status.poisoned, members[0].status);
    try equal(@as(u8, 2), members[0].balloons);
    try equal(@as(u8, 1), combat.unbalanced[0]);
    const hp = members[0].hp;
    combat.active = .{ .actor = 6, .target = 0, .kind = .attack, .amount = 50 };
    combat.action_ticks = combat.impactTick() - 1;
    combat.tick(.{});
    try equal(hp, members[0].hp);
    try equal(@as(u32, 0), combat.active.?.amount);
    for ([_]u8{ 2, 1, 0 }) |rounds| {
        combat.phase = .resolving;
        combat.active = null;
        combat.acted = @splat(true);
        combat.tick(.{});
        try equal(rounds, combat.protection[0]);
    }
    combat.startEncounter();
    try equal(@as(i16, 0), combat.temporary_stats[0].defense_bonus);
    try equal(@as(i16, 0), combat.temporary_stats[6].skill_bonus);
}

test "Copper Flesh blocks healing HP changes and leaves cures and item consumption intact" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    try state.beginEncounter(0);
    members[0].hp = 10;
    members[0].status = .poisoned;
    members[0].balloons = 1;
    combat.protection[0] = 3;
    combat.characterMut(1).rune = combat.content.systems.?.runeIndex("water").?;
    combat.refillMagic(1);
    castNow(combat, 1, spellIndex(combat.*, "spell_9"), 0);
    try equal(@as(u16, 10), members[0].hp);
    try equal(field.game_state.Status.healthy, members[0].status);
    try equal(@as(u8, 0), members[0].balloons);
    try equal(@as(u8, 3), combat.protection[0]);
    var expected = members[1].inventory;
    expected.slots[0].?.uses -= 1;
    combat.actions[1] = .{ .item = .{ .slot = 0, .target = 0, .id = .medicine } };
    combat.active = .{ .actor = 1, .target = 0, .kind = .item, .item_id = .medicine };
    combat.action_ticks = combat.impactTick() - 1;
    combat.tick(.{});
    try equal(.item, combat.active.?.kind);
    try std.testing.expectEqualDeep(expected, members[1].inventory);
    try equal(@as(u16, 10), members[0].hp);
}

test "round end promotes living rear identities into front vacancies and short weapons follow the new rows" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    try state.beginEncounter(0);
    const hero_inventory = members[0].inventory;
    try equal(.back, combat.partyRow(3));
    try expect(!combat.canAttackTarget(3, 0));
    members[0].hp = 0;
    members[0].status = .unconscious;
    combat.phase = .resolving;
    combat.active = null;
    combat.acted = @splat(true);
    combat.tick(.{});
    try equal(.front, combat.partyRow(3));
    try equal(.back, combat.partyRow(0));
    try expect(combat.canAttackTarget(3, 0));
    try std.testing.expectEqualDeep(hero_inventory, members[0].inventory);
    try std.testing.expectEqualStrings("viktor", members[3].id);
    members[0].hp = 1;
    members[0].status = .healthy;
    // Revival preserves the occupied front slot rather than pushing another member out.
    combat.promoteRearMembers();
    try equal(.back, combat.partyRow(0));
    state.mode = .field;
    combat.phase = .battle_menu;
    const saved = try journey.Snapshot.capture(state);
    combat.setFormation(.{ 0, 1, 2, 3, 4, 5 });
    try saved.apply(&state);
    try equal(.front, state.combat.partyRow(3));
    try equal(.back, state.combat.partyRow(0));
}

test "front promotion handles every KO mask without duplicating identities or moving conscious front members" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    for (0..64) |mask| {
        state.combat.setFormation(.{ 0, 1, 2, 3, 4, 5 });
        for (members[0..6], 0..) |*member, i| {
            member.hp = if (mask & (@as(usize, 1) << @intCast(i)) != 0) 0 else member.max_hp;
            member.status = if (member.hp == 0) .unconscious else .healthy;
        }
        state.combat.promoteRearMembers();
        var seen: u8 = 0;
        for (state.combat.formationOrder()) |member| seen |= @as(u8, 1) << @intCast(member);
        try equal(@as(u8, 63), seen);
        for (0..3) |i| if (members[i].hp > 0) try equal(.front, state.combat.partyRow(i));
        var vacancy = false;
        var rear_alive = false;
        for (0..6) |i| {
            vacancy = vacancy or (state.combat.partyRow(i) == .front and members[i].hp == 0);
            rear_alive = rear_alive or (state.combat.partyRow(i) == .back and members[i].hp > 0);
        }
        try expect(!vacancy or !rear_alive);
    }
}
