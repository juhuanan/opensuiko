const std = @import("std");
const world = @import("world");
const allocator = std.testing.allocator;
const battle = @import("battle");
const world_battle = @import("world_battle");
const field = @import("field");
const world_field = @import("world_field");
const support = @import("world_fixtures.zig");
const CombatFixture = support.CombatFixture;
const finishEntrance = support.finishEntrance;

fn armBattle(session: *world_field.Session, draws: *world.Draws) !void {
    for (0..5) |_| {
        for (0..16) |_| _ = try session.tickWorld(.{ .direction = .south }, draws, 30, false, false);
    }
    const handoff = try session.tickWorld(.{}, draws, 30, false, false);
    try std.testing.expectEqualStrings("world_b_encounter_2", handoff.battle.id);
}

test "world battle entry carries live roster rune pieces with identity and rollback checks" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.base.value, fixture.items.value, &members, 1234);
    combat.characterMut(0).stats.attack = 500;
    var session = try world_field.Session.open(allocator, fixture.map.value, fixture.rooms.value, field.State.init(fixture.rooms.value, combat.progress), .south);
    defer session.deinit();
    var adapter: world_battle.Adapter = .{};
    defer adapter.deinit(allocator);
    var receipt: u64 = 0;
    session.travel.mode = .battle_pending;
    session.travel.selected = fixture.map.value.encounters[1].id;
    const values: [256]u15 = @splat(255);
    var draws: world.Draws = .{ .values = &values };

    var leader = @import("character").OwnedCharacter.fromOwned(combat.ownedMember(0));
    leader.extra = .{ .member_id = "wrong_member", .weapon_element = .fire, .weapon_fragments = .{ 4, 0, 0, 0, 0 } };
    try std.testing.expectError(error.InvalidCharacterExtra, leader.validateLocks());
    leader.extra.member_id = leader.owned.member.id;
    try leader.validateLocks();
    combat.characterMut(0).extra = leader.extra;
    try std.testing.expect((try session.tickWorld(.{}, &draws, 30, false, false)) == .battle);
    const field_party = session.field_state.progress.party;
    session.field_state.progress.party = .init(members[0..5]);
    const cursor = draws.cursor;
    try std.testing.expectError(error.WorldPartyMismatch, adapter.beginTransactional(&session, &combat, fixture.overlay.value, draws, receipt));
    try std.testing.expectEqual(.battle, session.travel.mode);
    try std.testing.expectEqual(cursor, draws.cursor);
    try std.testing.expect(adapter.transaction == null);
    session.field_state.progress.party = field_party;
    try adapter.beginTransactional(&session, &combat, fixture.overlay.value, draws, receipt);
    try std.testing.expectEqual(battle.Phase.entering, combat.phase);
    const entrance_origin = battle.layout.worldPoint(combat, .{ .x = 0, .y = 0, .z = 0 });
    try std.testing.expectEqual(@as(f32, 480), entrance_origin.x);
    try std.testing.expectEqual(@as(f32, 360), entrance_origin.y);
    try std.testing.expectEqual(battle.systems.WeaponRune.fire, combat.weaponAugment(0).rune);
    try std.testing.expectEqual(@as(u8, 4), combat.weaponAugment(0).fragments);
    var neutral = combat;
    neutral.characterMut(0).extra = .{ .member_id = "" };
    try std.testing.expect(combat.resolvePhysicalDamage(0, combat.partyCount(), 0, false) > neutral.resolvePhysicalDamage(0, neutral.partyCount(), 0, false));
    try std.testing.expectError(error.WorldBattleNotReady, adapter.beginTransactional(&session, &combat, fixture.overlay.value, draws, receipt));
    try finishEntrance(&adapter, &session, &combat, &draws, &receipt);
    _ = try adapter.tickTransactional(&session, &combat, .{ .down = true }, &draws, &receipt);
    _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
    for (0..200) |_| {
        if (combat.phase == .escaped) break;
        _ = try adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt);
    }
    try std.testing.expectEqual(battle.Phase.escaped, combat.phase);
    try std.testing.expectEqual(.returned, try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt));
    try std.testing.expectEqual(@as(u64, 1), receipt);
    combat.characterMut(0).extra.weapon_element = .wind;
    combat.characterMut(0).extra.weapon_fragments = .{ 0, 0, 5, 0, 0 };
    session.travel.mode = .battle_pending;
    session.travel.selected = fixture.map.value.encounters[1].id;
    try std.testing.expect((try session.tickWorld(.{}, &draws, 30, false, false)) == .battle);
    try adapter.beginTransactional(&session, &combat, fixture.overlay.value, draws, receipt);
    try std.testing.expectEqual(battle.systems.WeaponRune.wind, combat.weaponAugment(0).rune);
    try std.testing.expectEqual(@as(u8, 5), combat.weaponAugment(0).fragments);
}

test "Dodge world schema requires owner signals and defender motion while legacy content remains readable" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    var data = fixture.overlay.value;
    const timings = try allocator.dupe(battle.PartyAttackTiming, data.party_attacks);
    defer allocator.free(timings);
    data.party_attacks = timings;
    const original = timings[0];
    timings[0].dodge_start_tick = null;
    try std.testing.expectError(error.MissingPartyDodgeTiming, data.view(fixture.map.value, fixture.base.value));
    data.schema = "suikoden-world-battle/23";
    _ = try data.view(fixture.map.value, fixture.base.value);
    data.schema = "suikoden-world-battle/25";
    timings[0] = original;
    const enemies = try allocator.dupe(battle.Profile, data.enemies);
    defer allocator.free(enemies);
    data.enemies = enemies;
    enemies[0].dodge = null;
    try std.testing.expectError(error.MissingWorldDodge, data.view(fixture.map.value, fixture.base.value));
    data.schema = "suikoden-world-battle/23";
    _ = try data.view(fixture.map.value, fixture.base.value);
}

test "B battle overlay preserves source holes, stats and unsupported policies and cannot render with A assets" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    try std.testing.expectError(error.UnsupportedWorldBattleSchema, world_battle.load(allocator, ".{ .schema = \"suikoden-world-battle/6\" }"));
    try std.testing.expectError(error.UnsupportedWorldBattleSchema, world_battle.load(allocator, ".{ .schema = \"suikoden-world-battle/100\", .enemies = .{ .{ .action_policy = \"future\" } } }"));
    const view = try fixture.overlay.value.view(fixture.map.value, fixture.base.value);
    try std.testing.expectEqual(@as(usize, 4), view.enemies.len);
    const squirrel = view.enemies[view.enemyIndex("flying_squirrel").?];
    try std.testing.expectEqual(@as(u16, 90), squirrel.max_hp);
    try std.testing.expectEqual(@as(u16, 99), squirrel.stats.attack);
    try std.testing.expectEqualStrings("holy_crystal", @tagName(squirrel.drops.?[0].item.?));
    try std.testing.expectEqualStrings("Peeing Boy", view.enemies[view.enemyIndex("killer_rabbit").?].drops.?[2].item.?.name());
    try std.testing.expectEqualStrings("Phero crystal", view.enemies[view.enemyIndex("beast_commander").?].drops.?[1].item.?.name());
    try std.testing.expectEqualSlices(u8, &.{ 0, 2 }, view.encounters[1].source_slots.?);
    try std.testing.expectEqual(@as(f32, -50), view.encounters[1].positions[1].y);
    try std.testing.expect(fixture.overlay.value.supports(view.encounters[1]));
    try std.testing.expect(!fixture.overlay.value.supports(view.encounters[0]));
    for (view.encounters, [_]bool{ false, true, true, true, false, true, false, false }) |entry, supported| try std.testing.expectEqual(supported, fixture.overlay.value.supports(entry));
    try std.testing.expectError(error.SimulationOnlyBattleContent, view.validateAtlas(4096, 4096));
    var bad = fixture.overlay.value;
    bad.unsupported_enemies = &.{};
    try std.testing.expectError(error.InvalidWorldBattleData, bad.view(fixture.map.value, fixture.base.value));
}

test "all eight B rosters allow verified Run and Let go without executing unsupported enemy actions" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    const combat_session = @import("combat_session");
    const view = try fixture.overlay.value.view(fixture.map.value, fixture.base.value);
    for (0..8) |index| for ([_]bool{ false, true }) |release| {
        var members: [6]battle.Member = undefined;
        var source = try battle.State.init(fixture.base.value, fixture.items.value, &members, 1234);
        for (0..6) |slot| source.characterMut(slot).level = if (release) 99 else 1;
        members[0].hp -= 7;
        const original = members;
        var session = try world_field.Session.open(allocator, fixture.map.value, fixture.rooms.value, field.State.init(fixture.rooms.value, source.progress), .south);
        defer session.deinit();
        session.travel.mode = .battle;
        session.travel.selected = fixture.map.value.encounters[index].id;
        const camera = session.travel.camera;
        var draws: world.Draws = .{ .values = &.{255} };
        if (!fixture.overlay.value.supports(view.encounters[index])) {
            var adapter: world_battle.Adapter = .{};
            defer adapter.deinit(allocator);
            try std.testing.expectError(error.UnsupportedWorldEncounter, adapter.beginTransactional(&session, &source, fixture.overlay.value, draws, 0));
        }

        // Exercise the escape rules without admitting an unsupported roster into world gameplay.
        source.content = view;
        source.encounter = index;
        const fingerprint = try combat_session.fingerprint(source);
        var scratch: [6]battle.Member = undefined;
        var combat = try combat_session.Session.begin(.{
            .id = "b_escape_reference",
            .receipt = "1",
            .content_id = fixture.map.value.id,
            .encounter_id = view.encounters[index].id,
            .content_fingerprint = &fingerprint,
        }, source, &scratch, draws);
        try std.testing.expectEqual(index, combat.state.encounter);
        try std.testing.expectEqual(fixture.overlay.value.encounters[index].enemies.len, combat.state.enemyCount());
        if (index == 3) try std.testing.expectEqual(@as(usize, 1), combat.state.enemySourceSlot(0));
        try combat.tick(.{ .down = true }, &draws);
        try combat.tick(.{ .confirm = true }, &draws);
        for (0..200) |_| {
            if (combat.state.phase == .escaped) break;
            try combat.tick(.{}, &draws);
        }
        const result = try combat.result(draws);
        try std.testing.expectEqual(if (release) combat_session.Outcome.released else .fled, result.outcome);
        try std.testing.expectEqualDeep(original, scratch);
        try session.finishBattle(if (release) .released else .fled, source.progress);
        try std.testing.expectEqualDeep(camera, session.travel.camera);
        try std.testing.expectEqualDeep(original, members);
        try std.testing.expectEqual(@as(usize, if (release) 0 else 1), draws.cursor);
    };
}

test "world encounter runs actual combat and rewards then resumes without reseeding, healing or chaining demos" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.base.value, fixture.items.value, &members, 1234);
    combat.progress.money = 1500;
    members[0].hp -= 7;
    const hp = members[0].hp;
    const inventory = members[0].inventory;
    const initial_members = members;
    var session = try world_field.Session.open(allocator, fixture.map.value, fixture.rooms.value, field.State.init(fixture.rooms.value, combat.progress), .south);
    defer session.deinit();
    var values: [4096]u15 = @splat(255);
    values[0] = 0;
    values[1] = 4095;
    var draws: world.Draws = .{ .values = &values };
    try armBattle(&session, &draws);
    const camera = session.travel.camera;
    const random = combat.random;
    var adapter: world_battle.Adapter = .{};
    defer adapter.deinit(allocator);
    var receipt: u64 = 0;
    try adapter.beginTransactional(&session, &combat, fixture.overlay.value, draws, receipt);
    try std.testing.expectEqual(@as(u16, hp), members[0].hp);
    try std.testing.expectEqual(@as(u32, 1500), combat.progress.money);
    try std.testing.expectEqual(@as(usize, 2), combat.enemyCount());
    try std.testing.expectEqual(@as(usize, 2), combat.enemySourceSlot(1));
    try std.testing.expectEqualStrings("Flying Squirrel", combat.enemy(1).name);
    var reward_rollback_checked = false;
    for (0..10000) |_| {
        if (combat.phase == .victory) break;
        if (!reward_rollback_checked and combat.active != null and combat.enemy_hp[0] == 0 and combat.enemy_hp[1] == 0 and combat.action_ticks + 1 >= combat.actionDuration()) {
            const before_reward = combat;
            const before_members = adapter.transaction.?.scratch;
            const old_cursor = draws.cursor;
            draws.values = values[0..old_cursor];
            adapter.transaction.?.session.draws.values = draws.values;
            try std.testing.expectError(error.RandomInputExhausted, adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt));
            try std.testing.expectEqualDeep(before_reward, combat);
            try std.testing.expectEqualDeep(before_members, adapter.transaction.?.scratch);
            try std.testing.expectEqual(old_cursor, draws.cursor);
            draws.values = &values;
            adapter.transaction.?.session.draws.values = draws.values;
            @memset(values[old_cursor..], 0);
            reward_rollback_checked = true;
        }
        const buttons: battle.Input = switch (combat.phase) {
            .command => if (combat.firstAttackTarget(combat.actor) != null or combat.picker.selected == .defend)
                .{ .confirm = true }
            else
                .{ .down = true },
            .target => if (combat.selection == 0 and combat.enemy_hp[1] != 0 and combat.canAttackTarget(combat.actor, 1))
                .{ .right = true }
            else
                .{ .confirm = true },
            .battle_menu, .confirm_round => .{ .confirm = true },
            else => .{},
        };
        _ = try adapter.tickTransactional(&session, &combat, buttons, &draws, &receipt);
    }
    try std.testing.expectEqual(.victory, combat.phase);
    try std.testing.expect(reward_rollback_checked);
    try std.testing.expectEqual(@as(u32, 200), combat.reward_money);
    try std.testing.expectEqual(@as(u32, 1700), combat.progress.money);
    var living: usize = 0;
    for (combat.progress.party.items(), 0..) |member, index| {
        if (member.hp > 0) {
            living += 1;
            try std.testing.expect(combat.award_exp[index] > 0);
        } else try std.testing.expectEqual(@as(u32, 0), combat.award_exp[index]);
    }
    try std.testing.expect(living > 0);
    var rewarded_inventory = inventory;
    rewarded_inventory.slots[rewarded_inventory.count()] = .{ .id = .holy_crystal, .uses = 0 };
    try std.testing.expectEqualDeep(rewarded_inventory, combat.progress.party.at(0).inventory);
    try std.testing.expect(combat.drop_received);
    try std.testing.expectEqualDeep(initial_members, members);
    try std.testing.expectEqual(@as(u32, 1500), session.field_state.progress.money);
    const final_hp = combat.progress.party.at(0).hp;
    const cursor = draws.cursor;
    try std.testing.expectEqual(.returned, try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt));
    try std.testing.expectEqual(@as(u64, 1), receipt);
    try std.testing.expectEqualDeep(rewarded_inventory, members[0].inventory);
    try std.testing.expectEqualDeep(camera, session.travel.camera);
    try std.testing.expectEqual(@as(u16, final_hp), session.field_state.progress.party.at(0).hp);
    try std.testing.expectEqual(@as(u32, 1700), session.field_state.progress.money);
    try std.testing.expectEqual(cursor, draws.cursor);
    try std.testing.expect(cursor > 2);
    try std.testing.expectEqualDeep(random, combat.random);
    try std.testing.expectEqualStrings("bonbon", combat.content.enemies[0].id);
    try std.testing.expectEqual(.world, session.travel.mode);
    try std.testing.expectError(error.WorldBattleNotReady, adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt));
    try std.testing.expectEqual(@as(u32, 1700), session.field_state.progress.money);
}

test "world battle replay exhaustion preserves owned state and cursors" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.base.value, fixture.items.value, &members, 1234);
    var session = try world_field.Session.open(allocator, fixture.map.value, fixture.rooms.value, field.State.init(fixture.rooms.value, combat.progress), .south);
    defer session.deinit();
    var draws: world.Draws = .{ .values = &.{ 0, 4095 } };
    try armBattle(&session, &draws);
    var adapter: world_battle.Adapter = .{};
    defer adapter.deinit(allocator);
    var receipt: u64 = 0;
    const before_members = members;
    session.travel.selected = "world_b_encounter_2";
    try adapter.beginTransactional(&session, &combat, fixture.overlay.value, draws, receipt);
    try finishEntrance(&adapter, &session, &combat, &draws, &receipt);
    _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
    for (0..combat.partyCount()) |_| {
        try std.testing.expectEqual(.command, combat.phase);
        if (combat.picker.selected != .defend)
            _ = try adapter.tickTransactional(&session, &combat, .{ .down = true }, &draws, &receipt);
        _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
    }
    try std.testing.expectEqual(.confirm_round, combat.phase);
    _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
    const before = combat;
    try std.testing.expectError(error.RandomInputExhausted, adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt));
    try std.testing.expectEqualDeep(before, combat);
    try std.testing.expectEqualDeep(before_members, members);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
    try std.testing.expectEqual(@as(u64, 0), receipt);
}

test "world battle Run and Let go resolve through combat while defeat never heals or restarts" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    for (0..4) |scenario| {
        var members: [6]battle.Member = @splat(.{ .id = "", .name = "", .hp = 0, .max_hp = 0, .status = .unconscious, .rune_charges = @splat(0), .max_rune_charges = @splat(0) });
        var battle_content = fixture.base.value;
        if (scenario == 3) {
            battle_content.initial_party = battle_content.initial_party.?[0..3];
            battle_content.party_positions = battle_content.party_positions[0..3];
        }
        const count = battle_content.initialPartyCount();
        var combat = try battle.State.init(battle_content, fixture.items.value, members[0..count], 1234);
        combat.progress.money = 1500;
        if (scenario == 1) {
            for (0..combat.partyCount()) |member| combat.characterMut(member).level = 20;
        }
        if (scenario == 2) for (&members) |*member| {
            member.hp = 1;
        };
        const initial_members = members;
        var session = try world_field.Session.open(allocator, fixture.map.value, fixture.rooms.value, field.State.init(fixture.rooms.value, combat.progress), .south);
        defer session.deinit();
        var values: [4096]u15 = @splat(255);
        values[0] = 0;
        values[1] = 4095;
        var draws: world.Draws = .{ .values = &values };
        try armBattle(&session, &draws);
        const original_encounter = combat.encounter;
        const camera = session.travel.camera;
        var adapter: world_battle.Adapter = .{};
        defer adapter.deinit(allocator);
        var receipt: u64 = 0;
        try adapter.beginTransactional(&session, &combat, fixture.overlay.value, draws, receipt);
        try finishEntrance(&adapter, &session, &combat, &draws, &receipt);
        _ = try adapter.tickTransactional(&session, &combat, .{ .cancel = true }, &draws, &receipt);
        try std.testing.expectEqual(.battle_menu, combat.phase);
        if (scenario != 2) {
            _ = try adapter.tickTransactional(&session, &combat, .{ .down = true }, &draws, &receipt);
            _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
            for (0..200) |_| {
                if (combat.phase == .escaped) break;
                _ = try adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt);
            }
            try std.testing.expectEqual(.escaped, combat.phase);
            try std.testing.expectEqual(scenario == 1, combat.released_enemies);
            try std.testing.expectEqual(@as(usize, if (scenario == 1) 2 else 3), draws.cursor);
            try std.testing.expectEqual(.returned, try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt));
            try std.testing.expectEqual(@as(u64, 1), receipt);
            try std.testing.expectEqual(original_encounter, combat.encounter);
            try std.testing.expectEqualDeep(camera, session.travel.camera);
            try std.testing.expectEqual(@as(u32, 1500), session.field_state.progress.money);
            try std.testing.expectEqual(@as(u16, 0), session.travel.travel_counter);
            try std.testing.expectEqualDeep(initial_members[0..count], members[0..count]);
        } else {
            for (0..10000) |_| {
                if (combat.phase == .defeat) break;
                const buttons: battle.Input = switch (combat.phase) {
                    .battle_menu, .confirm_round => .{ .confirm = true },
                    .command => if (combat.picker.selected == .defend) .{ .confirm = true } else .{ .down = true },
                    else => .{},
                };
                _ = try adapter.tickTransactional(&session, &combat, buttons, &draws, &receipt);
            }
            try std.testing.expectEqual(.defeat, combat.phase);
            const cursor = draws.cursor;
            try std.testing.expectEqual(.defeated, try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt));
            try std.testing.expectEqualDeep(initial_members, members);
            try std.testing.expectEqual(cursor, draws.cursor);
            try std.testing.expectEqual(@as(u64, 0), receipt);
            try std.testing.expectEqual(.battle, session.travel.mode);
            try std.testing.expectEqual(@as(u32, 1500), session.field_state.progress.money);
        }
    }
}

test "transactional Bribe charges the party only after the escape commits" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.base.value, fixture.items.value, &members, 1234);
    combat.progress.money = 600;
    var session = try world_field.Session.open(allocator, fixture.map.value, fixture.rooms.value, field.State.init(fixture.rooms.value, combat.progress), .south);
    defer session.deinit();
    session.travel.mode = .battle;
    session.travel.selected = fixture.map.value.encounters[1].id;
    var values = [_]u15{ 0, 4095, 255, 8, 16, 32, 64, 128 };
    var draws: world.Draws = .{ .values = &values };
    var adapter: world_battle.Adapter = .{};
    defer adapter.deinit(allocator);
    var receipt: u64 = 0;
    try adapter.beginTransactional(&session, &combat, fixture.overlay.value, draws, receipt);
    try finishEntrance(&adapter, &session, &combat, &draws, &receipt);
    _ = try adapter.tickTransactional(&session, &combat, .{ .down = true }, &draws, &receipt);
    _ = try adapter.tickTransactional(&session, &combat, .{ .down = true }, &draws, &receipt);
    _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
    try std.testing.expectEqual(battle.Phase.escaped, combat.phase);
    const after_escape = combat.progress.money;
    const before_commit = draws;
    session.field_state.progress.money += 1;
    try std.testing.expectError(error.StaleCombatMoney, adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt));
    try std.testing.expectEqualDeep(before_commit, draws);
    try std.testing.expectEqual(@as(u32, 601), session.field_state.progress.money);
    session.field_state.progress.money -= 1;
    _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
    try std.testing.expect(after_escape <= 600);
}
