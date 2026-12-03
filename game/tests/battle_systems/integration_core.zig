const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const field = h.field;
const host_mod = h.host_mod;
const world_battle = h.world_battle;
const combat_session = h.combat_session;
const techniques_mod = h.techniques_mod;
const outcomes_mod = h.outcomes_mod;
const Tape = h.Tape;
const queueRound = h.queueRound;
const tickToVictory = h.tickToVictory;
const stateBytes = h.stateBytes;

test "host binds the reviewed spell, unite and outcome catalogues and the character ids" {
    const host = try hostFixture();
    defer host.deinit();
    try std.testing.expectEqual(@as(?u8, 8), host.characterId("Hero"));
    try std.testing.expectEqual(@as(?u8, 38), host.characterId("yam_koo"));
    try std.testing.expectEqual(@as(?u8, 32), host.characterId("Tai Ho"));
    try std.testing.expectEqual(@as(?u8, null), host.characterId("not a character"));
    try std.testing.expectEqual(@as(usize, 33), host.spellRules().spells.len);
    try std.testing.expect(host.spellIndexForName("Flaming Arrows") != null);
    try std.testing.expect(host.spellIndexForName("No Such Spell") == null);
    try std.testing.expect(host.uniteCatalogue().count() == 32);
    try std.testing.expect(host.uniteCatalogue().blockedCount() == 0);
    try std.testing.expectEqual(@as(?u8, 9), host.runeByte(7));
    try std.testing.expectEqual(@as(?u8, 33), host.runeByte(20));
}

test "scripted outcome commits exactly once and preserves its owner across a snapshot" {
    const host = try hostFixture();
    defer host.deinit();
    const asset = host.outcomeAsset();
    const battle_contract = outcomes_mod.battleById(asset, "va2-s0-e11") orelse return error.MissingBattle;
    var scripted = try host_mod.ScriptedOutcome.begin(asset, battle_contract.id, 7);
    const consequence = try scripted.resolve(.{ .live_enemies = 0, .end_flag = false, .defeat_flag = false });
    try std.testing.expectEqual(outcomes_mod.Branch.victory, consequence.branch);
    const captured = scripted.host;
    const another = outcomes_mod.battleById(asset, "va2-s5-e7") orelse return error.MissingBattle;
    try std.testing.expectError(error.BattleMismatch, host_mod.resumeScripted(asset, another.id, captured));
    var other = host_mod.ScriptedOutcome{ .host = .{}, .battle = another };
    try std.testing.expectError(error.BattleMismatch, other.restore(captured));
    try std.testing.expectError(error.BattleMismatch, other.adopt(captured, captured.token));
    try std.testing.expectEqual(outcomes_mod.Phase.idle, other.host.phase);
    var malformed = captured;
    malformed.battle_len = 255;
    try std.testing.expectError(error.InvalidSnapshot, host_mod.resumeScripted(asset, battle_contract.id, malformed));
    var resumed = try host_mod.resumeScripted(asset, battle_contract.id, captured);
    const receipt = try resumed.host.commit();
    try std.testing.expectEqualStrings(battle_contract.id, receipt.id());
    try std.testing.expectEqual(@as(u32, 1), receipt.sequence);
    try std.testing.expectError(error.AlreadyCommitted, resumed.host.commit());
    var foreign = try host_mod.ScriptedOutcome.begin(asset, battle_contract.id, 8);
    try std.testing.expectError(error.OwnershipMismatch, foreign.adopt(captured, 8));
    var pending = try host_mod.ScriptedOutcome.begin(asset, battle_contract.id, 9);
    _ = try pending.resolve(.{ .live_enemies = 1, .end_flag = false, .defeat_flag = false });
    try std.testing.expectError(error.ResultPending, pending.host.commit());
}

test "an ordinary round still rewards and returns through the integrated state" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 0x5355494b);
    combat.integration = .{ .host = host };
    var tape = Tape{};
    var draws = tape.init();
    try queueRound(&combat, .ordinary);
    try combat.tickReplay(.{ .confirm = true }, &draws);
    try tickToVictory(&combat, &draws, 2000);
    try std.testing.expectEqual(field.game_state.Status.healthy, combat.progress.party.at(0).status);
    try std.testing.expect(combat.reward_received > 0);
}

test "a mid-update draw exhaustion restores the exact state and draw cursor" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 0x5355494b);
    combat.integration = .{ .host = host };
    var tape = Tape{};
    var draws = tape.init();
    try queueRound(&combat, .spell);
    try combat.tickReplay(.{ .confirm = true }, &draws);
    const saved = try stateBytes(combat);
    defer allocator.free(saved);
    var short: [1]u15 = .{1234};
    var short_draws = rules.Draws{ .values = &short };
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short_draws));
    const restored = try stateBytes(combat);
    defer allocator.free(restored);
    try std.testing.expectEqualStrings(saved, restored);
    try std.testing.expectEqual(short_draws.cursor, @as(usize, 0));
}

test "a mid-round checkpoint continues in a fresh session without drift" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();

    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 0x5355494b);
    combat.integration = .{ .host = host };
    var tape = Tape{};
    var draws = tape.init();
    var fingerprint = try combat_session.fingerprint(combat);
    const entry: combat_session.Entry = .{
        .id = "battle-integration",
        .receipt = "1",
        .content_id = "fixture",
        .encounter_id = combat.content.encounters[combat.encounter].id,
        .content_fingerprint = fingerprint[0..],
    };
    var scratch: [6]battle.Member = undefined;
    var session = try combat_session.Session.begin(entry, combat, &scratch, draws);
    session.integration = host;
    session.state.integration = .{ .host = host };

    // Ordinary menu path: confirm the intro, queue the first round, confirm it.
    try session.tick(.{ .confirm = true }, &draws);
    try std.testing.expectEqual(battle.Phase.command, session.state.phase);
    var guard: usize = 0;
    while (session.state.phase == .command and guard < 12) : (guard += 1) {
        if (session.state.canAttackTarget(session.state.actor, 0)) session.state.queue(.{ .attack = 0 }) else session.state.queue(.defend);
    }
    try session.tick(.{ .confirm = true }, &draws);
    var warmup: usize = 0;
    while (session.state.phase == .resolving and warmup < 7) : (warmup += 1) try session.tick(.{}, &draws);
    const checkpoint = try session.capture(draws);
    const checkpoint_cursor = draws.cursor;

    try tickToVictory(&session.state, &draws, 4000);
    const expected = try stateBytes(session.state);
    defer allocator.free(expected);
    const expected_cursor = draws.cursor;

    // Fresh session over the same content and a reset copy of the same tape.
    var members2: [6]battle.Member = undefined;
    var combat2 = try battle.State.init(fixture.view, fixture.items.value, &members2, 0x5355494b);
    combat2.integration = .{ .host = host };
    var tape2 = Tape{};
    var draws2 = tape2.init();
    var fingerprint2 = try combat_session.fingerprint(combat2);
    const entry2: combat_session.Entry = .{
        .id = "battle-integration",
        .receipt = "1",
        .content_id = "fixture",
        .encounter_id = combat2.content.encounters[combat2.encounter].id,
        .content_fingerprint = fingerprint2[0..],
    };
    var scratch2: [6]battle.Member = undefined;
    var session2 = try combat_session.Session.begin(entry2, combat2, &scratch2, draws2);
    session2.integration = host;
    try session2.restore(checkpoint, &draws2);
    try std.testing.expectEqual(checkpoint_cursor, draws2.cursor);
    try tickToVictory(&session2.state, &draws2, 4000);
    const resumed = try stateBytes(session2.state);
    defer allocator.free(resumed);
    try std.testing.expectEqualStrings(expected, resumed);
    try std.testing.expectEqual(expected_cursor, draws2.cursor);
}

test "rune/weapon identity survives a transition guard and a substitution is refused" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 0x5355494b);
    combat.integration = .{ .host = host };
    combat.progress.party.at(2).name = "Renamed display text";
    const source = try world_battle.loadoutOf(host, &combat, 2);
    try std.testing.expectEqual(@as(u16, 6), source.member);
    combat.progress.party.at(2).rune_charges[0] += 1;
    const spent = try world_battle.loadoutOf(host, &combat, 2);
    const carried = try techniques_mod.carry.carry(source, spent);
    try std.testing.expectEqual(source.rune.byte, carried.rune.byte);
    try std.testing.expectEqual(source.weapon_level, carried.weapon_level);
    var changed = spent;
    changed.rune.byte = if (spent.rune.byte == 9) 10 else 9;
    try std.testing.expectError(error.RuneChanged, techniques_mod.carry.carry(source, changed));
    var leveled = spent;
    leveled.weapon_level +|= 1;
    try std.testing.expectError(error.LoadoutChanged, techniques_mod.carry.carry(source, leveled));
}

test "reward money saturates at the shared cap and experience levels are bounded" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 0x5355494b);
    combat.integration = .{ .host = host };
    combat.progress.money = field.game_state.max_money - 1;
    combat.characterMut(0).experience = std.math.maxInt(u32) - 5;
    var tape = Tape{};
    var draws = tape.init();
    try queueRound(&combat, .ordinary);
    try combat.tickReplay(.{ .confirm = true }, &draws);
    try tickToVictory(&combat, &draws, 4000);
    try std.testing.expectEqual(field.game_state.max_money, combat.progress.money);
    try std.testing.expectEqual(@as(u32, 1), combat.reward_received);
    try std.testing.expect(combat.characterAt(0).experience < 1000 or combat.characterAt(0).level == 99);
}
