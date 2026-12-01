const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const spells_mod = h.spells_mod;
const Tape = h.Tape;
const queueRound = h.queueRound;
const tickToVictory = h.tickToVictory;

test "spell impact follows the reviewed spell plan with one atomic charge spend" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    const Case = struct { hp: u16, magic: u16, damage: u16 };
    for ([_]Case{
        .{ .hp = 5000, .magic = 65, .damage = 264 },
        .{ .hp = 18, .magic = 65, .damage = 264 },
        .{ .hp = 18, .magic = 9999, .damage = 10198 },
    }) |case| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 0x5355494b);
        combat.integration = .{ .host = host };
        combat.characterMut(0).stats.magic = case.magic;
        var tape = Tape{};
        var draws = tape.init();
        const before = combat.progress.party.at(0).rune_charges[0];
        try std.testing.expect(before > 0);
        try queueRound(&combat, .spell);
        combat.enemy_hp[0] = case.hp;
        try combat.tickReplay(.{ .confirm = true }, &draws);
        var ticks: usize = 0;
        while (combat.enemy_hp[0] == case.hp and ticks < 500) : (ticks += 1) try combat.tickReplay(.{}, &draws);
        try std.testing.expect(ticks < 500);
        try std.testing.expectEqual(case.hp -| case.damage, combat.enemy_hp[0]);
        try std.testing.expectEqual(@as(u32, @min(case.damage, 9999)), combat.active.?.amounts[combat.partyCount()]);
        try std.testing.expectEqual(before - 1, combat.progress.party.at(0).rune_charges[0]);
    }
}

test "integrated Drops cures live ailments even at full HP and preserves protection" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const system = fixture.view.systems.?;
    var spell_index: usize = 0;
    for (system.spells, 0..) |spell, i| if (std.mem.eql(u8, spell.name, "Drops of Kindness")) {
        spell_index = i;
    };
    for ([_]bool{ false, true }) |protected| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        var draws = rules.Draws{};
        combat.replay_draws = &draws;
        combat.characterMut(0).rune = system.runeIndex("water");
        combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        const target: usize = 1;
        combat.progress.party.at(target).status = .poisoned;
        combat.progress.party.at(target).balloons = 2;
        combat.accuracy_reduced[target] = true;
        combat.rune_blocked[target] = true;
        combat.asleep[target] = 1;
        combat.unbalanced[target] = 1;
        combat.protection[target] = if (protected) 2 else 0;
        const hp = combat.hp(target);
        var effect = battle.Effect{ .actor = 0, .target = target, .kind = .cast, .spell = spell_index };
        combat.applySpell(&effect);
        try std.testing.expectEqual(.cast, effect.kind);
        try std.testing.expectEqual(hp, combat.hp(target));
        try std.testing.expectEqual(.healthy, combat.progress.party.at(target).status);
        try std.testing.expectEqual(@as(u8, 0), combat.progress.party.at(target).balloons);
        try std.testing.expect(!combat.accuracy_reduced[target]);
        try std.testing.expect(!combat.rune_blocked[target]);
        try std.testing.expectEqual(@as(u8, 0), combat.asleep[target]);
        try std.testing.expectEqual(@as(u8, 1), combat.unbalanced[target]);
        try std.testing.expectEqual(@as(u8, if (protected) 2 else 0), combat.protection[target]);
        try std.testing.expectEqual(@as(u16, 8), combat.progress.party.at(0).rune_charges[0]);
    }
}

test "integrated spell adapter transfers resistance and immunity or refuses unknown required facts" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    var system = fixture.view.systems.?;
    const spells = try allocator.alloc(rules.Spell, system.spells.len);
    defer allocator.free(spells);
    @memcpy(spells[0..system.spells.len], system.spells);
    const runes = try allocator.dupe(rules.Rune, system.runes);
    defer allocator.free(runes);
    const spell_index = system.spells.len - 1;
    system.spells = spells;
    system.runes = runes;
    fixture.view.systems = system;
    for (runes) |*rune| for (&rune.spells, &rune.spell_names) |*slot, *name| {
        if (slot.* == spell_index) {
            slot.* = null;
            name.* = "-";
        }
    };
    runes[0].spells[0] = spell_index;
    const Case = struct { name: []const u8, affinity: ?rules.Affinity = null, immune: ?bool = null, expected_hp: ?u16 };
    const cases = [_]Case{
        .{ .name = "Scolding", .affinity = .resistant, .expected_hp = 4949 },
        .{ .name = "Scolding", .affinity = .immune, .expected_hp = 5000 },
        .{ .name = "Scolding", .expected_hp = null },
        .{ .name = "Deadly Fingertips", .immune = true, .expected_hp = 5000 },
        .{ .name = "Deadly Fingertips", .immune = false, .expected_hp = 0 },
        .{ .name = "Deadly Fingertips", .expected_hp = null },
        .{ .name = "Voice of Earth", .expected_hp = null },
    };
    for (cases) |case| {
        spells[spell_index] = .{ .id = "adapter_spell", .name = case.name, .kind = .damage, .allies = false, .group = false, .power = 70, .field_use = false };
        runes[0].spell_names[0] = case.name;
        for (fixture.profiles.?) |*profile| {
            profile.other_affinity = case.affinity;
            profile.death_immune = case.immune;
            profile.airborne = null;
        }
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        var draws = rules.Draws{};
        combat.replay_draws = &draws;
        combat.characterMut(0).rune = 0;
        combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        var effect = battle.Effect{ .actor = 0, .target = combat.partyCount(), .kind = .cast, .spell = spell_index };
        combat.applySpell(&effect);
        try std.testing.expectEqual(case.expected_hp orelse 5000, combat.enemy_hp[0]);
        try std.testing.expectEqual(@as(u16, if (case.expected_hp == null) 9 else 8), combat.progress.party.at(0).rune_charges[0]);
        try std.testing.expectEqual(case.expected_hp == null, effect.kind == .unavailable);
    }
}

test "physical rune techniques use the technique numerator and spend no charge" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();

    const Case = struct {
        rune: usize,
        amount: u32,
        charges: [4]u16,
    };
    var cases: [2]Case = undefined;
    for (&cases, [_]usize{ 7, 10 }) |*entry, rune_index| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 0x5355494b);
        combat.integration = .{ .host = host };
        // Pahn is the third owned member in the fixture.
        combat.characterMut(2).rune = rune_index;
        entry.charges = combat.progress.party.at(2).rune_charges;
        var tape = Tape{};
        var draws = tape.init();
        try queueRound(&combat, .rune);
        try combat.tickReplay(.{ .confirm = true }, &draws);
        var ticks: usize = 0;
        while (combat.enemy_hp[0] == 5000 and ticks < 500) : (ticks += 1) try combat.tickReplay(.{}, &draws);
        entry.amount = 5000 - combat.enemy_hp[0];
        try std.testing.expectEqual(entry.charges, combat.progress.party.at(2).rune_charges);
    }
    // Shrike stores numerator 20/10, Trick 15/10, over the same base draw tape:
    // 3 * shrike == 4 * trick, allowing the source truncation of at most 4.
    const shrike: i64 = cases[0].amount;
    const trick: i64 = cases[1].amount;
    try std.testing.expect(@abs(shrike * 3 - trick * 4) <= 4);
    try std.testing.expect(shrike > 0 and trick > 0);

    // Hate's auxiliary actor family is a typed refusal, not an ordinary strike.
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 0x5355494b);
    combat.integration = .{ .host = host };
    combat.characterMut(2).rune = 9; // Hate Rune catalogue index -> source byte 11
    try std.testing.expect(!combat.canPhysicalRune(2));
}

test "queued physical rune retargets a defeated enemy and skips an empty formation" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    combat.encounter = 1;
    combat.startEncounter();
    combat.characterMut(2).rune = 7; // Shrike Rune, source byte 9.
    combat.enemy_hp[0] = 0;
    combat.enemy_hp[1] = 5000;
    combat.enemy_hp[2] = 5000;
    const charges = combat.progress.party.at(2).rune_charges;
    try std.testing.expect(combat.canPhysicalRune(2));
    try std.testing.expect(combat.beginRuneAttack(2, 0));
    try std.testing.expectEqual(combat.partyCount() + 1, combat.active.?.target);
    try std.testing.expectEqual(@as(?usize, combat.partyCount()), combat.active.?.retargeted_from);
    try std.testing.expectEqual(charges, combat.progress.party.at(2).rune_charges);
    const damage = combat.active.?.amount;
    combat.phase = .resolving;
    var tape = Tape{};
    var draws = tape.init();
    for (0..500) |_| {
        if (combat.enemy_hp[1] < 5000) break;
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, @intCast(5000 - damage)), combat.enemy_hp[1]);

    combat.active = null;
    combat.enemy_hp = @splat(0);
    try std.testing.expect(!combat.beginRuneAttack(2, 0));
    combat.phase = .resolving;
    combat.actions = @splat(.defend);
    combat.actions[2] = .{ .rune_attack = 0 };
    combat.acted = @splat(true);
    combat.acted[2] = false;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = 2 };
    combat.active = .{ .actor = 0, .target = combat.partyCount(), .kind = .attack };
    const before = combat.coordinator.?;
    combat.advanceCoordinator();
    try std.testing.expectEqualDeep(before, combat.coordinator.?);
    try std.testing.expect(!combat.acted[2]);
    combat.active = null;
    combat.advanceCoordinator();
    try std.testing.expect(combat.acted[2] and combat.coordinator.?.completed);
    try std.testing.expectEqual(.select, combat.coordinator.?.stage);
    try std.testing.expectEqual(charges, combat.progress.party.at(2).rune_charges);
    try tickToVictory(&combat, &draws, 300);
}

test "queued spells reject invalid spell indices and target slots before effects start" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    combat.phase = .resolving;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
    combat.actor_camera = try @TypeOf(combat.actor_camera.?).init(battle.layout.currentCamera(combat));
    for ([_]struct { rune: usize, spell: usize, invalid_target: usize }{
        .{ .rune = 0, .spell = 0, .invalid_target = combat.enemyCount() },
        .{ .rune = 0, .spell = 0, .invalid_target = std.math.maxInt(usize) },
        .{ .rune = 1, .spell = 2, .invalid_target = combat.partyCount() },
        .{ .rune = 0, .spell = std.math.maxInt(usize), .invalid_target = 0 },
    }) |case| {
        combat.characterMut(0).rune = case.rune;
        combat.progress.party.at(0).rune_charges[0] = 1;
        if (case.spell != std.math.maxInt(usize)) try std.testing.expect(combat.canCast(0, case.spell));
        const command = battle.Action{ .spell = .{ .index = case.spell, .target = case.invalid_target } };
        combat.actions[0] = command;
        const before = combat;
        const before_members = members;
        try std.testing.expect(!combat.beginSpellAction(0, command.spell));
        try std.testing.expectEqualDeep(before, combat);
        var draws = rules.Draws{ .values = &.{} };
        try std.testing.expectError(error.UnsupportedCoordinatorAction, combat.tickReplay(.{}, &draws));
        try std.testing.expectEqualDeep(before, combat);
        try std.testing.expectEqualDeep(before_members, members);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    }
}

test "queued offensive spells skip empty enemies without blocking ally spells" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    for ([_]struct { rune: usize, spell: usize, allies: bool }{
        .{ .rune = 0, .spell = 0, .allies = false },
        .{ .rune = 0, .spell = 1, .allies = false },
        .{ .rune = 1, .spell = 2, .allies = true },
        .{ .rune = 1, .spell = 3, .allies = true },
    }) |case| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        combat.characterMut(0).rune = case.rune;
        combat.characterMut(0).stats.magic = 200;
        combat.refillMagic(0);
        try std.testing.expect(combat.canCast(0, case.spell));
        combat.enemy_hp = @splat(0);
        combat.phase = .resolving;
        combat.actions = @splat(.defend);
        combat.actions[0] = .{ .spell = .{ .index = case.spell, .target = 0 } };
        combat.acted = @splat(true);
        combat.acted[0] = false;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
        const charges = members[0].rune_charges;
        const random = combat.random;
        combat.advanceCoordinator();
        try std.testing.expectEqualDeep(charges, members[0].rune_charges);
        if (case.allies) {
            try std.testing.expect(combat.active != null and combat.active.?.kind == .cast);
        } else {
            try std.testing.expect(combat.active == null and combat.acted[0] and combat.coordinator.?.completed);
            try std.testing.expectEqualDeep(random, combat.random);
            var tape = Tape{};
            var draws = tape.init();
            try tickToVictory(&combat, &draws, 300);
        }
    }
}

test "the spell plan and bridge expose the same reviewed catalogue the spell path uses" {
    const host = try hostFixture();
    defer host.deinit();
    const ruleset = host.spellRules();
    try std.testing.expectEqual(@as(usize, 33), ruleset.counts().supported + ruleset.counts().partial + ruleset.counts().blocked);
    const index = host.spellIndexForName("Flaming Arrows").?;
    try std.testing.expectEqual(@as(u8, 1), ruleset.spells[index].native_id);
    try std.testing.expectEqual(spells_mod.rules.family_version, spells_mod.plan.family_version);
    try std.testing.expectEqual(@as(usize, 32), host.uniteCatalogue().provenCount());
    try std.testing.expectEqual(@as(usize, 0), host.uniteCatalogue().blockedCount());
}

test "normal ticks use the integrated spell path and retain the saved PRNG sequence" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    var live_members: [6]battle.Member = undefined;
    var replay_members: [6]battle.Member = undefined;
    var live = try battle.State.init(fixture.view, fixture.items.value, &live_members, 8123);
    var replay = try battle.State.init(fixture.view, fixture.items.value, &replay_members, 8123);
    live.integration = .{ .host = host };
    replay.integration = .{ .host = host };
    try queueRound(&live, .spell);
    try queueRound(&replay, .spell);
    var draws = rules.Draws{ .prng = replay.random };
    live.tick(.{ .confirm = true });
    try replay.tickReplay(.{ .confirm = true }, &draws);
    var ticks: usize = 0;
    while (live.enemy_hp[0] == 5000 and ticks < 500) : (ticks += 1) {
        live.tick(.{});
        try replay.tickReplay(.{}, &draws);
    }
    try std.testing.expect(ticks < 500);
    try std.testing.expectEqual(@as(u16, 4736), live.enemy_hp[0]);
    try std.testing.expectEqualDeep(replay.enemy_hp, live.enemy_hp);
    try std.testing.expectEqualDeep(replay_members, live_members);
    try std.testing.expectEqualDeep(draws.prng.?, live.random);
}

test "rune source identity survives a compacted and reordered catalogue" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var systems = fixture.view.systems.?;
    const fire = systems.runes[0];
    var compact = [_]rules.Rune{
        systems.runes[7],                                                                                  fire,
        .{ .id = "masked_rune_32", .name = "??????", .spell_names = @splat("-"), .spells = @splat(null) }, .{ .id = "soul_eater", .name = "Soul Eater", .spell_names = @splat("-"), .spells = @splat(null) },
    };
    systems.runes = &compact;
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
    combat.content.systems = systems;
    combat.characterMut(0).rune = 1;
    try std.testing.expectEqual(@as(?u8, 2), combat.runeByteFor(0));
    combat.characterMut(0).rune = 0;
    try std.testing.expectEqual(@as(?u8, 9), combat.runeByteFor(0));
    combat.characterMut(0).rune = 2;
    try std.testing.expectEqual(@as(?u8, 32), combat.runeByteFor(0));
    combat.characterMut(0).rune = 3;
    try std.testing.expectEqual(@as(?u8, 1), combat.runeByteFor(0));
}

test "all exported source-rule spells reach their reviewed effects through the normal owner" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    const systems = fixture.view.systems.?;
    var covered: usize = 0;
    for (systems.spells, 0..) |spell, spell_index| {
        if (spell.kind != .source_rule) continue;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
        var rune_index: ?usize = null;
        for (systems.runes, 0..) |rune, index| {
            for (rune.spells) |slot| if (slot == spell_index) {
                rune_index = index;
            };
        }
        // Soul Eater rules are testable before its story attachment is recovered.
        var single_rune = [_]rules.Rune{.{ .id = "soul_eater", .name = "Soul Eater", .spell_names = .{ spell.name, "-", "-", "-" }, .spells = .{ spell_index, null, null, null } }};
        if (rune_index) |index| {
            combat.characterMut(0).rune = index;
        } else {
            var rule_view = systems;
            rule_view.runes = &single_rune;
            combat.content.systems = rule_view;
            combat.characterMut(0).rune = 0;
        }
        combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        combat.progress.party.at(0).hp = 1;
        var effect = battle.Effect{ .actor = 0, .target = if (spell.allies) 0 else combat.partyCount(), .kind = .cast, .spell = spell_index };
        // A host-free caller must never interpret a complex rule as generic healing.
        combat.applySpell(&effect);
        try std.testing.expectEqual(@as(@FieldType(battle.Effect, "kind"), .unavailable), effect.kind);
        try std.testing.expectEqual(@as(u8, 9), combat.progress.party.at(0).rune_charges[combat.spellTier(0, spell_index).?]);
        combat.integration = .{ .host = host };
        effect.kind = .cast;
        combat.applySpell(&effect);
        try std.testing.expect(effect.kind != .unavailable);
        try std.testing.expectEqual(@as(u8, 8), combat.progress.party.at(0).rune_charges[combat.spellTier(0, spell_index).?]);
        covered += 1;
    }
    try std.testing.expectEqual(@as(usize, 12), covered);
}

test "Queued rune actions wait for target release and retire on rune block or recovery" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();

    const Case = struct { actor: usize, rune: usize, command: battle.Action };
    const cases = [_]Case{
        .{ .actor = 0, .rune = 0, .command = .{ .spell = .{ .index = 0, .target = 0 } } },
        .{ .actor = 2, .rune = 7, .command = .{ .rune_attack = 0 } },
    };
    for (cases) |case| for ([_]bool{ false, true }) |recovering| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        combat.encounter = 1;
        combat.startEncounter();
        combat.characterMut(case.actor).rune = case.rune;
        combat.progress.party.at(case.actor).rune_charges[0] = 1;
        switch (case.command) {
            .spell => |cast| try std.testing.expect(combat.canCast(case.actor, cast.index)),
            .rune_attack => try std.testing.expect(combat.canPhysicalRune(case.actor)),
            else => unreachable,
        }
        combat.phase = .resolving;
        combat.actions[case.actor] = case.command;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = case.actor };
        if (recovering) for ([_]bool{ true, false }) |coordinated| {
            var waiting = combat;
            const replacement = waiting.partyCount() + 1;
            waiting.enemy_hp[0] = 0;
            waiting.front_projectiles[0] = .{ .actor = replacement, .target = 1 };
            if (coordinated) {
                const random = waiting.random;
                waiting.advanceCoordinator();
                try std.testing.expectEqual(.dispatch, waiting.coordinator.?.stage);
                try std.testing.expectEqual(case.actor, waiting.coordinator.?.current_actor);
                try std.testing.expectEqualDeep(random, waiting.random);
            } else {
                waiting.coordinator = null;
                waiting.acted = @splat(true);
                waiting.acted[case.actor] = false;
                waiting.nextAction();
                try std.testing.expectEqual(@as(?usize, case.actor), waiting.pending_party_actor);
            }
            const random = waiting.random;
            if (coordinated) waiting.advanceCoordinator() else waiting.nextAction();
            try std.testing.expect(waiting.active == null and !waiting.acted[case.actor]);
            try std.testing.expectEqualDeep(random, waiting.random);
            waiting.front_projectiles[0] = null;
            if (coordinated) waiting.advanceCoordinator() else waiting.nextAction();
            try std.testing.expectEqual(replacement, waiting.active.?.target);
            try std.testing.expectEqual(waiting.partyCount(), waiting.active.?.retargeted_from.?);
            try std.testing.expect(waiting.pending_party_actor == null);
        };
        var acquisition = rules.Draws{ .values = &.{0} };
        combat.replay_draws = &acquisition;
        if (recovering) {
            try combat.requestUniteRecovery(case.actor, 2);
        } else {
            try combat.requestActorStatus(case.actor, .{ .kind = .rune_blocked, .threshold_percent = 100 });
        }
        try std.testing.expectEqual(@as(usize, 1), acquisition.cursor);
        combat.replay_draws = null;
        try std.testing.expect(if (recovering) combat.unbalanced[case.actor] == 2 else combat.rune_blocked[case.actor]);
        try std.testing.expect(!combat.acted[case.actor]);

        const before = members;
        const enemy_hp = combat.enemy_hp;
        var draws = rules.Draws{ .values = &.{} };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.acted[case.actor] and combat.coordinator.?.completed);
        try std.testing.expectEqual(.select, combat.coordinator.?.stage);
        try std.testing.expect(combat.active == null and !combat.unite_vm.hasActors());
        try std.testing.expectEqualDeep(before, members);
        try std.testing.expectEqualDeep(enemy_hp, combat.enemy_hp);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    };
}
