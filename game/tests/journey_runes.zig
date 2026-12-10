const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const party_session = @import("party_session");
const allocator = std.testing.allocator;
const equal = std.testing.expectEqual;
const expect = std.testing.expect;
const support = @import("journey_fixtures.zig");
const Fixtures = support.Fixtures;
const confirm = support.confirm;
const spellIndex = support.spellIndex;
const castNow = support.castNow;

test "journey encounter carries rune pieces into battle and retry" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    state.combat.characterMut(0).extra = .{ .member_id = "wrong_member", .weapon_element = .fire, .weapon_fragments = .{ 3, 0, 0, 0, 0 } };
    const before = state.combat;
    try std.testing.expectError(error.InvalidExtras, state.beginEncounter(0));
    try expect(state.checkpoint == null and state.mode == .field);
    try std.testing.expectEqualDeep(before, state.combat);
    state.combat.characterMut(0).extra.member_id = "";
    try std.testing.expectError(error.InvalidExtras, state.beginEncounter(0));
    state.combat.characterMut(0).extra = .{ .member_id = state.combat.progress.party.at(0).id, .weapon_element = .wind, .weapon_fragments = .{ 0, 0, 3, 0, 0 } };
    state.save_name = .{};
    try state.beginEncounter(0);
    try expect(state.combat.weaponAugment(0).rune == .wind);
    try equal(@as(u8, 3), state.combat.weaponAugment(0).fragments);
    state.combat.phase = .defeat;
    state.mode = .defeat;
    _ = state.tick(.{}, .{ .confirm = true });
    try equal(.battle, state.mode);
    try equal(@as(u8, 0), state.save_name.len);
    try expect(state.combat.weaponAugment(0).rune == .wind);
    try equal(@as(u8, 3), state.combat.weaponAugment(0).fragments);
}

test "journey item menu attaches each weapon rune piece and persists its battle effects" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    const Case = struct { id: field.items.Id, element: @FieldType(party_session.CharacterExtra, "weapon_element"), index: usize };
    const cases = [_]Case{
        .{ .id = .fire_rune_piece, .element = .fire, .index = 0 },
        .{ .id = .water_rune_piece, .element = .water, .index = 1 },
        .{ .id = .wind_rune_piece, .element = .wind, .index = 2 },
        .{ .id = .thunder_rune_piece, .element = .thunder, .index = 3 },
        .{ .id = .earth_rune_piece, .element = .earth, .index = 4 },
    };
    for (cases) |case| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try fixtures.session(&members);
        const before = state.combat.stats(1);
        members[0].inventory.slots[0] = .{ .id = case.id, .uses = 0 };
        const next_item = members[0].inventory.slots[1].?;
        state.menu.phase = .item_action;
        state.menu.member = 0;
        state.menu.slot = 0;
        confirm(&state);
        try equal(.item_target, state.menu.phase);
        _ = state.tick(.{ .field = .{ .menu_direction = .down } }, .{});
        confirm(&state);
        try equal(.item_notice, state.menu.phase);
        try equal(next_item.id, members[0].inventory.slots[0].?.id);
        try equal(case.element, state.combat.characterAt(1).extra.weapon_element);
        try equal(@as(u8, 1), state.combat.characterAt(1).extra.weapon_fragments[case.index]);
        try equal(@as(u8, 1), state.combat.weaponAugment(1).fragments);
        try equal(before.defense + if (case.element == .wind) @as(u16, 3) else 0, state.combat.stats(1).defense);
        try equal(before.skill + if (case.element == .earth) @as(u16, 2) else 0, state.combat.stats(1).skill);
        var directory = std.testing.tmpDir(.{});
        defer directory.cleanup();
        try journey.save(std.testing.io, allocator, directory.dir, state);
        state.combat.characterMut(1).extra = .{ .member_id = "" };
        try journey.restore(std.testing.io, allocator, directory.dir, &state);
        try equal(case.element, state.combat.characterAt(1).extra.weapon_element);
        try equal(@as(u8, 1), state.combat.weaponAugment(1).fragments);
        try equal(before.defense + if (case.element == .wind) @as(u16, 3) else 0, state.combat.stats(1).defense);
        try equal(before.skill + if (case.element == .earth) @as(u16, 2) else 0, state.combat.stats(1).skill);
        try state.beginEncounter(0);
        try equal(@as(u8, 1), state.combat.weaponAugment(1).fragments);
    }
}

test "weapon rune piece replacement requires confirmation and the cap preserves inventory" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    members[0].inventory.slots[0] = .{ .id = .water_rune_piece, .uses = 0 };
    state.combat.characterMut(1).extra = .{ .member_id = members[1].id, .weapon_element = .wind, .weapon_fragments = .{ 0, 0, 2, 0, 0 } };
    state.menu.phase = .item_action;
    confirm(&state);
    _ = state.tick(.{ .field = .{ .menu_direction = .down } }, .{});
    confirm(&state);
    try equal(.confirm_weapon_piece, state.menu.phase);
    confirm(&state);
    try equal(.item_target, state.menu.phase);
    try equal(.water_rune_piece, members[0].inventory.slots[0].?.id);
    try equal(@as(u8, 2), state.combat.characterAt(1).extra.weapon_fragments[2]);
    confirm(&state);
    _ = state.tick(.{ .right = true }, .{});
    confirm(&state);
    try equal(.item_notice, state.menu.phase);
    try equal(.water, state.combat.characterAt(1).extra.weapon_element);
    try equal([5]u8{ 0, 1, 0, 0, 0 }, state.combat.characterAt(1).extra.weapon_fragments);
    members[0].inventory.slots[0] = .{ .id = .water_rune_piece, .uses = 0 };
    state.combat.characterMut(1).extra.weapon_fragments[1] = 9;
    state.menu.phase = .item_action;
    state.menu.slot = 0;
    confirm(&state);
    _ = state.tick(.{ .field = .{ .menu_direction = .down } }, .{});
    confirm(&state);
    try equal(.item_notice, state.menu.phase);
    try equal(@as(u8, 9), state.combat.characterAt(1).extra.weapon_fragments[1]);
    try equal(.water_rune_piece, members[0].inventory.slots[0].?.id);
}

test "weapon rune piece can target its owner without losing shifted equipment" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    members[0].inventory.slots[1] = .{ .id = .earth_rune_piece, .uses = 0 };
    try expect(state.combat.itemEquipped(0, 2));
    const before_skill = state.combat.stats(0).skill;
    state.menu.phase = .item_action;
    state.menu.slot = 1;
    confirm(&state);
    confirm(&state);
    try equal(.item_notice, state.menu.phase);
    try equal(.earth, state.combat.characterAt(0).extra.weapon_element);
    try equal(before_skill + 2, state.combat.stats(0).skill);
    try equal(.bandanna, members[0].inventory.slots[1].?.id);
    try expect(state.combat.itemEquipped(0, 1));
    members[0].inventory.slots[2] = .{ .id = .earth_rune_piece, .uses = 0 };
    state.menu.phase = .item_action;
    state.menu.slot = 2;
    confirm(&state);
    confirm(&state);
    try equal(@as(u8, 2), state.combat.characterAt(0).extra.weapon_fragments[4]);
    try equal(before_skill + 4, state.combat.stats(0).skill);
    try expect(state.combat.itemEquipped(0, 1));
}

test "reserve rune pieces follow their owner through swaps saves and battle" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    var reserve = state.combat.ownedMember(0);
    const profile = state.combat.content.partyProfile("maas").?;
    reserve.member.id = profile.id;
    reserve.member.name = profile.name;
    try state.retainReserve(reserve);
    state.combat.characterMut(0).extra = .{ .member_id = members[0].id, .weapon_element = .fire, .weapon_fragments = .{ 2, 0, 0, 0, 0 } };
    state.combat.characters[state.roster.reserves[0].?].extra = .{ .member_id = profile.id, .weapon_element = .wind, .weapon_fragments = .{ 0, 0, 3, 0, 0 } };
    try state.swapReserve("hero", "maas");
    try expect(state.combat.characterAt(0).extra.weapon_element == .wind);
    try expect(state.combat.reserveMember(state.roster.reserves[0].?).extra.weapon_element == .fire);
    var neutral = state.combat;
    neutral.characterMut(0).extra = .{ .member_id = "" };
    try equal(neutral.stats(0).defense + 9, state.combat.stats(0).defense);
    try std.testing.expectEqualStrings("hero", state.combat.reserveMember(state.roster.reserves[0].?).owned.member.id);
    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();
    try journey.save(std.testing.io, allocator, directory.dir, state);
    try state.swapReserve("maas", "hero");
    try journey.restore(std.testing.io, allocator, directory.dir, &state);
    try equal(state.combat.progress.party.at(0).id.ptr, state.combat.characterAt(0).extra.member_id.ptr);
    try equal(state.combat.reserveMember(state.roster.reserves[0].?).owned.member.id.ptr, state.combat.reserveMember(state.roster.reserves[0].?).extra.member_id.ptr);
    neutral = state.combat;
    neutral.characterMut(0).extra = .{ .member_id = "" };
    try equal(neutral.stats(0).defense + 9, state.combat.stats(0).defense);
    try state.beginEncounter(0);
    try expect(state.combat.weaponAugment(0).rune == .wind);
    try equal(@as(u8, 3), state.combat.weaponAugment(0).fragments);
    state.combat.phase = .defeat;
    state.mode = .defeat;
    _ = state.tick(.{}, .{ .confirm = true });
    try expect(state.combat.weaponAugment(0).rune == .wind);
    state.mode = .field;
    try state.swapReserve("maas", "hero");
    try expect(state.combat.characterAt(0).extra.weapon_element == .fire);
    try expect(state.combat.reserveMember(state.roster.reserves[0].?).extra.weapon_element == .wind);
    const before = try journey.Snapshot.capture(state);
    var bad = before;
    bad.reserve_extras = null;
    try std.testing.expectError(error.MissingReserveExtras, bad.apply(&state));
    bad = before;
    bad.reserve_extras.?[0].?.member_id = "hero";
    try std.testing.expectError(error.InvalidExtras, bad.apply(&state));
    bad = before;
    bad.reserve_extras.?[1] = .{ .member_id = "maas" };
    try std.testing.expectError(error.InvalidExtras, bad.apply(&state));
    try std.testing.expectEqualDeep(before, try journey.Snapshot.capture(state));
    bad = before;
    bad.reserve_extras = null;
    try std.testing.expectError(error.MissingReserveExtras, bad.apply(&state));
    try std.testing.expectEqualDeep(before, try journey.Snapshot.capture(state));
}

test "connected spells match static source semantic vectors and preserve rune ownership and charges" {
    const host = try battle.IntegrationHost.init(allocator);
    defer host.deinit();
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    const Vectors = struct { damage: []const struct { power: u16, magic: u16, affinity: battle.systems.Affinity, damage: u32 }, status: []const struct { roll: u15, sleep: bool, recover: bool } };
    const vectors = try @import("zon_load").document.parse(Vectors, allocator, @embedFile("fixtures/synthetic/journey_rules.zon"), .{});
    defer vectors.deinit();
    for (vectors.value.damage) |row| try equal(row.damage, battle.systems.elementalDamage(row.power, row.magic, row.affinity));
    for (vectors.value.status) |row| {
        try equal(row.sleep, battle.systems.statusPercent(row.roll) >= 30);
        try equal(row.recover, @as(u32, row.roll) * 100 / 32767 < 50);
    }
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    try state.beginEncounter(0);
    combat.integration = .{ .host = host };
    const arrows = spellIndex(combat.*, "spell_1");
    const before = members[0].rune_charges[0];
    castNow(combat, 0, arrows, 8);
    try equal(@as(u32, 264), combat.active.?.amounts[8]);
    try equal(@as(u16, 18), combat.enemy_hp[0]);
    try equal(@as(u16, 18), combat.enemy_hp[1]);
    try equal(@as(u16, 0), combat.enemy_hp[2]);
    try equal(before - 1, members[0].rune_charges[0]);
    const charges = members[1].rune_charges;
    castNow(combat, 1, arrows, 6);
    try equal(.unavailable, combat.active.?.kind);
    try equal(charges, members[1].rune_charges);
    combat.integration = null;
    combat.characterMut(1).rune = combat.content.systems.?.runeIndex("water").?;
    combat.refillMagic(1);
    members[2].hp = 3;
    members[2].status = .poisoned;
    combat.asleep[2] = 1;
    castNow(combat, 1, spellIndex(combat.*, "spell_9"), 2);
    try equal(members[2].max_hp, members[2].hp);
    try equal(.healthy, members[2].status);
    try equal(@as(u8, 0), combat.asleep[2]);
    for (members[0..6]) |*member| member.hp = 1;
    const group_charges = members[1].rune_charges[2];
    castNow(combat, 1, spellIndex(combat.*, "spell_11"), 0);
    for (members[0..6]) |member| try equal(member.max_hp, member.hp);
    try equal(group_charges - 1, members[1].rune_charges[2]);
    combat.characterMut(1).rune = combat.content.systems.?.runeIndex("flowing").?;
    combat.characterMut(1).stats.magic = 255;
    combat.refillMagic(1);
    members[0].hp = 0;
    members[0].status = .unconscious;
    members[3].hp = 1;
    castNow(combat, 1, spellIndex(combat.*, "spell_30"), 0);
    for (members[0..6]) |member| {
        try equal(member.max_hp, member.hp);
        try equal(.healthy, member.status);
    }
    const no_effect = members[1].rune_charges;
    castNow(combat, 1, spellIndex(combat.*, "spell_30"), 0);
    try equal(.unavailable, combat.active.?.kind);
    try equal(no_effect, members[1].rune_charges);
    members[2].balloons = 3;
    combat.unbalanced[2] = 1;
    castNow(combat, 1, spellIndex(combat.*, "spell_30"), 0);
    try equal(@as(u8, 0), members[2].balloons);
    try equal(@as(u8, 1), combat.unbalanced[2]);
    try equal(no_effect[3] - 1, members[1].rune_charges[3]);
}

test "both connected Unites use distinct native tracks, exact chosen target and one combined hit" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    for ([_][2]usize{ .{ 1, 2 }, .{ 2, 1 }, .{ 4, 5 }, .{ 5, 4 } }) |pair| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try fixtures.session(&members);
        try state.beginEncounter(0);
        const combat = &state.combat;
        combat.actions = @splat(.defend);
        combat.actions[pair[1]] = null;
        combat.choose(pair[0]);
        combat.queue(.{ .unite = 2 });
        try equal(pair[0], combat.actions[pair[1]].?.assist);
        combat.characterMut(pair[0]).stats.speed = 999;
        combat.phase = .resolving;
        combat.tick(.{});
        try equal(.unite, combat.active.?.kind);
        try equal(@as(usize, 8), combat.active.?.target);
        const motion = combat.actionMotion(pair[0]).?;
        try expect(motion.stages.len == (if (pair[0] >= 4) @as(usize, 2) else 1));
        try expect(combat.attackFrames(pair[0]).ptr != fixtures.content.value.party[pair[0]].attack.ptr);
        const home = combat.content.formation_slots[combat.formationSlot(pair[0])];
        const target = combat.content.encounters[combat.encounter].positions[2];
        try std.testing.expectEqualDeep(home, battle.presentation.actorPosition(home, target, motion, motion.duration));
        for (0..motion.duration + 1) |tick| {
            const pos = battle.presentation.actorPosition(home, target, motion, @intCast(tick));
            const projected = battle.presentation.project(combat.content.camera, pos);
            try expect(std.math.isFinite(projected.x) and std.math.isFinite(projected.y) and projected.depth > 0);
        }
        combat.action_ticks = combat.impactTick() - 1;
        combat.tick(.{});
        try equal(@as(u16, 18), combat.enemy_hp[0]);
        try equal(@as(u16, 18), combat.enemy_hp[1]);
        try equal(@as(u16, 0), combat.enemy_hp[2]);
        const after = combat.enemy_hp;
        while (combat.active != null) combat.tick(.{});
        try equal(after, combat.enemy_hp);
    }
}

test "Fisherman recovery restricts Attack, Rune and Unite for one following round while Item and Defend remain available" {
    const host = try battle.IntegrationHost.init(allocator);
    defer host.deinit();
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    try state.beginEncounter(0);
    const combat = &state.combat;
    combat.actions = @splat(.defend);
    combat.actions[5] = null;
    combat.choose(4);
    combat.queue(.{ .unite = 2 });
    combat.characterMut(4).stats.speed = 999;
    combat.phase = .resolving;
    combat.tick(.{});
    try equal(.unite, combat.active.?.kind);
    combat.action_ticks = combat.impactTick() - 1;
    combat.tick(.{});
    while (combat.active != null) combat.tick(.{});
    try equal(@as(u8, 2), combat.unbalanced[4]);
    try equal(@as(u8, 2), combat.unbalanced[5]);
    for (0..20000) |_| {
        if (combat.phase != .resolving) break;
        combat.tick(.{});
    }
    try equal(.battle_menu, combat.phase);
    try equal(@as(u8, 1), combat.unbalanced[4]);
    try expect(!combat.canAttackTarget(4, 0));
    const sleep = spellIndex(combat.*, "spell_13");
    {
        combat.integration = .{ .host = host };
        defer combat.integration = null;
        try expect(!combat.canCast(4, sleep));
    }
    try expect(!combat.canUnite(4));
    combat.choose(4);
    try equal(.defend, combat.picker.selected);
    try expect(combat.progress.party.at(4).inventory.count() > 0);
    members[4].hp = 1;
    castNow(combat, 1, spellIndex(combat.*, "spell_11"), 4);
    try equal(members[4].max_hp, members[4].hp);
    try equal(@as(u8, 1), combat.unbalanced[4]);
    combat.active = null;
    combat.actions = @splat(.defend);
    combat.acted = @splat(false);
    combat.phase = .resolving;
    for (0..20000) |_| {
        if (combat.phase != .resolving) break;
        combat.tick(.{});
    }
    try equal(.battle_menu, combat.phase);
    try equal(@as(u8, 0), combat.unbalanced[4]);
    try equal(@as(u8, 0), combat.unbalanced[5]);
    try expect(combat.canUnite(4));
    combat.integration = .{ .host = host };
    try expect(combat.canCast(4, sleep));
}

test "expanded damage magic resolves each source element and consumes the owning rune tier once" {
    const host = try battle.IntegrationHost.init(allocator);
    defer host.deinit();
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    combat.integration = .{ .host = host };
    const cases = .{
        .{ "fire", "spell_3", @as(u16, 400), true },
        .{ "fire", "spell_4", @as(u16, 700), true },
        .{ "wind", "spell_14", @as(u16, 400), false },
        .{ "wind", "spell_16", @as(u16, 500), true },
        .{ "lightning", "spell_17", @as(u16, 150), false },
        .{ "lightning", "spell_18", @as(u16, 100), true },
        .{ "lightning", "spell_19", @as(u16, 600), false },
        .{ "lightning", "spell_20", @as(u16, 1000), false },
        .{ "earth", "spell_22", @as(u16, 300), true },
        .{ "earth", "spell_24", @as(u16, 700), true },
    };
    inline for (cases) |row| {
        combat.encounter = 0;
        combat.startEncounter();
        combat.characterMut(0).stats.magic = 255;
        combat.characterMut(0).rune = combat.content.systems.?.runeIndex(row[0]).?;
        combat.refillMagic(0);
        const spell = spellIndex(combat.*, row[1]);
        const tier = combat.spellTier(0, spell).?;
        const charge = members[0].rune_charges[tier];
        castNow(combat, 0, spell, combat.partyCount());
        const expected = battle.systems.elementalDamage(row[2], combat.stats(0).magic, combat.enemyAffinity(0, combat.content.systems.?.spells[spell].element.?));
        try equal(expected, combat.active.?.amounts[combat.partyCount()]);
        try equal(@as(u16, 0), combat.enemy_hp[0]);
        try equal(charge - 1, members[0].rune_charges[tier]);
        try equal(row[3], combat.content.systems.?.spells[spell].group);
        const hp = combat.enemy_hp;
        combat.tick(.{});
        try equal(hp, combat.enemy_hp);
        try equal(charge - 1, members[0].rune_charges[tier]);
        try std.testing.expectError(error.InvalidSpell, combat.castFieldSpell(0, spell, 1));
    }
}

test "Rain of Kindness heals living allies by300 with cures while preserving recovery and knockouts" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    combat.characterMut(1).rune = combat.content.systems.?.runeIndex("flowing").?;
    combat.refillMagic(1);
    for (members[0..6], 0..) |*member, i| {
        member.hp = if (i == 2) 0 else 1;
        member.status = if (i == 2) .unconscious else .poisoned;
        member.balloons = if (i == 2) 0 else 2;
    }
    combat.unbalanced[0] = 1;
    combat.asleep[0] = 1;
    const before = members[1].rune_charges[2];
    try combat.castFieldSpell(1, spellIndex(combat.*, "spell_12"), 0);
    for (members[0..6], 0..) |member, i| {
        try equal(if (i == 2) @as(u16, 0) else @min(member.max_hp, 301), member.hp);
        try equal(if (i == 2) field.game_state.Status.unconscious else field.game_state.Status.healthy, member.status);
        try equal(@as(u8, 0), member.balloons);
    }
    try equal(@as(u8, 0), combat.asleep[0]);
    try equal(@as(u8, 1), combat.unbalanced[0]);
    try equal(before - 1, members[1].rune_charges[2]);
}

test "Gale, Fortune, Sunbeam and stacked Prosperity use live rune ownership" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    const rules = combat.content.systems.?;
    combat.characterMut(0).rune = null;
    const speed = combat.stats(0).speed;
    combat.characterMut(0).rune = rules.runeIndex("gale").?;
    try equal(speed * 2, combat.stats(0).speed);
    combat.characterMut(0).rune = null;
    const award = combat.experienceAward(0);
    combat.characterMut(0).rune = rules.runeIndex("fortune").?;
    try equal(award * 2, combat.experienceAward(0));
    members[0].hp = 0;
    try equal(@as(u32, 0), combat.experienceAward(0));
    members[0].hp = members[0].max_hp;
    combat.characterMut(0).rune = rules.runeIndex("sunbeam").?;
    members[0].status = .poisoned;
    combat.phase = .resolving;
    combat.active = null;
    combat.acted = @splat(true);
    const hp = members[0].hp;
    combat.tick(.{});
    try equal(hp + 5 - members[0].max_hp / 20, members[0].hp);
    members[0].status = .healthy;
    members[0].hp = 1;
    combat.phase = .resolving;
    combat.active = null;
    combat.acted = @splat(true);
    combat.tick(.{});
    try equal(@as(u16, 6), members[0].hp);
    combat.characterMut(0).rune = rules.runeIndex("prosperity").?;
    combat.characterMut(1).rune = rules.runeIndex("prosperity").?;
    members[1].hp = 0;
    members[1].status = .unconscious;
    var money: u32 = 0;
    for (0..combat.enemyCount()) |i| money += combat.enemy(i).money;
    const before = combat.progress.money;
    combat.enemy_hp = @splat(0);
    combat.phase = .resolving;
    combat.active = .{ .actor = 0, .target = combat.partyCount(), .kind = .defend };
    combat.action_ticks = combat.actionDuration() - 1;
    combat.tick(.{});
    try equal(money * 4, combat.reward_money);
    try equal(before + money * 4, combat.progress.money);
    try expect(!combat.hasMagic(0));
    try std.testing.expectEqualStrings("Passive: doubles battle money.", combat.runeHint(0));
}

test "passive round HP and unconscious Prosperity owner matrices retain source semantics" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    for ([_]u16{ 19, 100, 120, 999 }) |maximum| {
        for ([_]bool{ false, true }) |sunbeam| for ([_]bool{ false, true }) |poisoned| {
            for ([_]u16{ 1, maximum - 1, maximum }) |hp| for ([_]u8{ 0, 1, 2 }) |protection| {
                var members: [battle.Party.roster_capacity]battle.Member = undefined;
                var state = try fixtures.session(&members);
                const combat = &state.combat;
                combat.characterMut(0).rune = if (sunbeam) combat.content.systems.?.runeIndex("sunbeam").? else null;
                members[0].max_hp = maximum;
                members[0].hp = hp;
                members[0].status = if (poisoned) .poisoned else .healthy;
                combat.protection[0] = protection;
                combat.applyRoundBoundaryStatuses();
                const regeneration: i32 = if (sunbeam) 5 else 0;
                const poison: i32 = if (poisoned) maximum / 20 else 0;
                const expected: u16 = if (protection == 2) hp else @intCast(std.math.clamp(@as(i32, hp) + regeneration - poison, 0, maximum));
                try equal(expected, members[0].hp);
                try equal(protection -| 1, combat.protection[0]);
                try equal(expected == 0, members[0].status == .unconscious);
            };
        };
    }
    for (0..64) |mask| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try fixtures.session(&members);
        const combat = &state.combat;
        const rune = combat.content.systems.?.runeIndex("prosperity").?;
        var owners: u5 = 0;
        for (members[0..6], 0..) |*member, i| {
            const owns = mask & (@as(usize, 1) << @intCast(i)) != 0;
            combat.characterMut(i).rune = if (owns) rune else null;
            owners += @intFromBool(owns);
            member.hp = 0;
            member.status = .unconscious;
        }
        var base_money: u32 = 0;
        for (0..combat.enemyCount()) |i| base_money += combat.enemy(i).money;
        combat.progress.money = 0;
        combat.commitRewards();
        try equal(base_money << owners, combat.reward_money);
        try equal(@min(field.game_state.max_money, combat.reward_money), combat.progress.money);
        for (combat.award_exp) |award| try equal(@as(u32, 0), award);
    }
}

test "Boar and Clone choose exact targets without charges then reserve one recovery turn" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    for ([_]usize{ 2, 3 }) |actor| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try fixtures.session(&members);
        const combat = &state.combat;
        try state.beginEncounter(0);
        if (actor == 3) {
            const slot = members[3].inventory.count();
            members[3].inventory.slots[slot] = .{ .id = .clone_crystal, .uses = 0 };
            try combat.attachRune(3, 3, slot);
            try expect(!combat.canAttackTarget(3, 2));
        }
        members[actor].rune_charges = @splat(0);
        try expect(combat.canUseRune(actor));
        combat.choose(actor);
        combat.picker.selected = .rune;
        combat.tick(.{ .confirm = true });
        try equal(.rune_target, combat.phase);
        combat.tick(.{ .down = true });
        combat.tick(.{ .down = true });
        try equal(@as(usize, 2), combat.selection);
        combat.tick(.{ .confirm = true });
        try equal(@as(usize, 2), combat.actions[actor].?.rune_attack);
        combat.acted = @splat(true);
        combat.acted[actor] = false;
        combat.phase = .resolving;
        combat.active = null;
        combat.tick(.{});
        try expect(combat.active.?.rune_attack);
        try equal(combat.partyCount() + 2, combat.active.?.target);
        const first = combat.enemy_hp[0];
        const second = combat.enemy_hp[1];
        const third = combat.enemy_hp[2];
        const damage = combat.active.?.amount;
        try expect(damage > 0 and damage % 2 == 0);
        combat.action_ticks = combat.impactTick() - 1;
        combat.tick(.{});
        try equal(first, combat.enemy_hp[0]);
        try equal(second, combat.enemy_hp[1]);
        try equal(@as(u16, @intCast(@as(u32, third) -| damage)), combat.enemy_hp[2]);
        try equal([4]u16{ 0, 0, 0, 0 }, members[actor].rune_charges);
        const hit = combat.enemy_hp;
        combat.tick(.{});
        try equal(hit, combat.enemy_hp);
        combat.action_ticks = combat.actionDuration() - 1;
        combat.tick(.{});
        try equal(@as(u8, 2), combat.unbalanced[actor]);
        combat.tick(.{});
        try equal(@as(u8, 1), combat.unbalanced[actor]);
        try expect(!combat.canUseRune(actor));
        try expect(!combat.canAttackTarget(actor, 0));
        combat.phase = .resolving;
        combat.active = null;
        combat.acted = @splat(true);
        combat.tick(.{});
        try equal(@as(u8, 0), combat.unbalanced[actor]);
        try expect(combat.canUseRune(actor));
    }
}

test "an interrupted physical rune causes no damage, charge cost or recovery" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    try state.beginEncounter(0);
    combat.choose(2);
    combat.queue(.{ .rune_attack = 2 });
    combat.acted = @splat(true);
    combat.acted[2] = false;
    combat.phase = .resolving;
    combat.active = null;
    combat.tick(.{});
    const before = combat.enemy_hp;
    const charges = members[2].rune_charges;
    combat.asleep[2] = 1;
    combat.action_ticks = combat.impactTick() - 1;
    combat.tick(.{});
    try equal(.unavailable, combat.active.?.kind);
    try equal(before, combat.enemy_hp);
    try equal(charges, members[2].rune_charges);
    try equal(@as(u8, 0), combat.unbalanced[2]);
}
