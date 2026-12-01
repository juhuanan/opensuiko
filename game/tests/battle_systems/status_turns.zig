const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const field = h.field;
const world_battle = h.world_battle;
const queueRound = h.queueRound;
const stateBytes = h.stateBytes;
const sourceRoundBoundary = h.sourceRoundBoundary;

test "Sleep source round continuation applies poison protection and balloons without a party wake draw" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon_c);
    defer source.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
    combat.integration = .{ .host = host };
    try sourceRoundBoundary(&combat, source.value);
    combat.progress.party.at(0).hp = 1;
    combat.progress.party.at(0).status = .poisoned;
    combat.progress.party.at(1).balloons = 3;
    const departed_hp = combat.progress.party.at(1).hp;
    combat.progress.party.at(2).status = .poisoned;
    combat.progress.party.at(2).hp = 100;
    combat.protection[2] = 2;
    combat.unbalanced[2] = 1;
    combat.asleep[2] = 1;
    combat.progress.party.at(3).hp = 6;
    combat.progress.party.at(3).status = .poisoned;
    combat.protection[3] = 1;
    combat.characterMut(4).rune = combat.content.systems.?.runeIndex("sunbeam").?;
    combat.progress.party.at(4).hp = 50;
    combat.progress.party.at(4).status = .poisoned;
    combat.progress.party.at(5).hp = 100;
    combat.progress.party.at(5).status = .poisoned;
    var draws = rules.Draws{ .values = &.{} };
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(@as(@FieldType(battle.Coordinator, "stage"), .round_setup), combat.coordinator.?.stage);
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(battle.Phase.battle_menu, combat.phase);
    try std.testing.expectEqual(@as(u32, 2), combat.round);
    try std.testing.expectEqual(@as(u16, 0), combat.progress.party.at(0).hp);
    try std.testing.expectEqual(field.game_state.Status.unconscious, combat.progress.party.at(0).status);
    try std.testing.expect(combat.departed[1]);
    try std.testing.expectEqual(departed_hp, combat.progress.party.at(1).hp);
    try std.testing.expectEqual(@as(u16, 100), combat.progress.party.at(2).hp);
    try std.testing.expectEqual(@as(u8, 1), combat.protection[2]);
    try std.testing.expectEqual(@as(u8, 1), combat.asleep[2]);
    try std.testing.expectEqual(@as(usize, 1), combat.formationSlot(3));
    try std.testing.expectEqual(@as(u16, 0), combat.hp(3));
    try std.testing.expectEqual(@as(u16, 50), combat.progress.party.at(4).hp);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    const after = combat.hp(5);
    try std.testing.expectEqual(@as(u16, 100) - rules.battlePoison(combat.progress.party.at(5).max_hp), after);
    for (0..3) |_| try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(after, combat.hp(5));
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
}

test "Sleep source wake rolls belong only to living enemies and preserve percentage endpoints" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
    try std.testing.expectEqual(@as(?u8, 50), combat.content.systems.?.sleep_recovery_percent);
    var empty = rules.Draws{ .values = &.{} };
    combat.replay_draws = &empty;
    for (0..combat.partyCount()) |actor| {
        combat.acted[actor] = false;
        try std.testing.expect(combat.inflictStatus(actor, .sleep));
        try std.testing.expect(combat.acted[actor]);
        try std.testing.expect(!combat.inflictStatus(actor, .sleep));
        for (0..4) |_| combat.recoverSleep(actor);
        try std.testing.expectEqual(@as(u8, 1), combat.asleep[actor]);
    }
    try std.testing.expectEqual(@as(usize, 0), empty.cursor);
    try std.testing.expect(!combat.replay_exhausted);
    const enemy = combat.partyCount();
    for ([_]?u8{ 50, null }) |recovery_percent| {
        combat.content.systems.?.sleep_recovery_percent = recovery_percent;
        for ([_]u15{ 0, 16383, 16384, 32767 }) |roll| {
            combat.asleep[enemy] = 1;
            var draws = rules.Draws{ .values = &.{roll} };
            combat.replay_draws = &draws;
            combat.recoverSleep(enemy);
            try std.testing.expectEqual(@as(u8, if (roll < 16384) 0 else 1), combat.asleep[enemy]);
            try std.testing.expectEqual(@as(usize, 1), draws.cursor);
        }
    }
    combat.enemy_hp[0] = 0;
    combat.asleep[enemy] = 1;
    combat.replay_draws = &empty;
    combat.recoverSleep(enemy);
    try std.testing.expectEqual(@as(u8, 1), combat.asleep[enemy]);
    try std.testing.expectEqual(@as(usize, 0), empty.cursor);
    try std.testing.expect(!combat.replay_exhausted);
    combat.replay_draws = null;
}

test "Sleep acquired after selection cancels every queued party command without spending resources" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const commands = [_]battle.Action{ .{ .attack = 0 }, .{ .rune_attack = 0 }, .defend, .{ .item = .{ .slot = 0, .target = 0 } }, .{ .spell = .{ .index = 0, .target = 0 } }, .{ .unite = 0 }, .{ .assist = 0 } };
    for (0..6) |actor| for (commands) |command| for ([_]bool{ false, true }) |scripted| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
        combat.phase = .resolving;
        combat.active = null;
        combat.actions[actor] = command;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = actor };
        if (scripted) {
            var acquisition = rules.Draws{ .values = &.{0} };
            combat.replay_draws = &acquisition;
            try combat.requestActorStatus(actor, .{ .kind = .sleep, .threshold_percent = 100 });
            try std.testing.expectEqual(@as(usize, 1), acquisition.cursor);
            combat.replay_draws = null;
        } else try std.testing.expect(combat.inflictStatus(actor, .sleep));
        const before = members;
        const enemy_hp = combat.enemy_hp;
        var draws = rules.Draws{ .values = &.{} };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.active == null and combat.medicine_action == null and !combat.unite_vm.hasActors());
        try std.testing.expect(combat.coordinator.?.stage == .select and combat.coordinator.?.completed);
        try std.testing.expect(combat.acted[actor]);
        try std.testing.expectEqual(@as(u16, 0), combat.coordinator.?.remaining);
        try std.testing.expectEqualDeep(before, members);
        try std.testing.expectEqualDeep(enemy_hp, combat.enemy_hp);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    };
}

test "Sleep source rounds skip sleeping actors before priority and roll back a later enemy wake" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon_c);
    defer source.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
    combat.integration = .{ .host = host };
    try sourceRoundBoundary(&combat, source.value);
    const count = combat.partyCount() + combat.enemyCount();
    for (0..count) |actor| combat.asleep[actor] = 1;
    combat.progress.party.at(0).status = .poisoned;
    const hp = combat.hp(0);
    const poison = rules.battlePoison(combat.progress.party.at(0).max_hp);
    const charges = combat.progress.party.at(0).rune_charges;
    const inventory = combat.progress.party.at(0).inventory;
    var values: [16]u15 = @splat(32767);
    var draws = rules.Draws{ .values = &values };
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.coordinator.?.stage == .round_setup);
    const before = try stateBytes(combat);
    defer allocator.free(before);
    const before_members = members;
    draws.values = values[0..1];
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
    const after = try stateBytes(combat);
    defer allocator.free(after);
    try std.testing.expectEqualStrings(before, after);
    try std.testing.expectEqualDeep(before_members, members);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    draws.values = &values;
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(@as(u32, 2), combat.round);
    try std.testing.expectEqual(hp - poison, combat.hp(0));
    try std.testing.expectEqual(combat.enemyCount(), draws.cursor);
    try std.testing.expect(combat.phase == .battle_menu);
    try combat.tickReplay(.{ .confirm = true }, &draws);
    try std.testing.expect(combat.phase == .confirm_round);
    for (combat.actions) |action| try std.testing.expect(action == null);
    try combat.tickReplay(.{ .confirm = true }, &draws);
    try std.testing.expect(combat.round_start_pending);
    try combat.tickReplay(.{}, &draws);
    for (0..count) |actor| try std.testing.expect(combat.acted[actor]);
    for (0..300) |_| {
        if (combat.phase != .resolving) break;
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expect(combat.phase == .battle_menu and combat.round == 3);
    for (0..count) |actor| try std.testing.expectEqual(@as(u8, 1), combat.asleep[actor]);
    try std.testing.expectEqual(hp - poison * 2, combat.hp(0));
    try std.testing.expectEqual(combat.enemyCount() * 2 + 1, draws.cursor);
    try std.testing.expectEqualDeep(charges, combat.progress.party.at(0).rune_charges);
    try std.testing.expectEqualDeep(inventory, combat.progress.party.at(0).inventory);
}

test "third-balloon departure of the last active members reaches defeat with HP retained" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon_c);
    defer source.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
    combat.integration = .{ .host = host };
    try sourceRoundBoundary(&combat, source.value);
    for (combat.progress.party.items()) |member| member.balloons = 3;
    var draws = rules.Draws{};
    try combat.tickReplay(.{}, &draws);
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(battle.Phase.defeat, combat.phase);
    for (combat.progress.party.items(), 0..) |member, i| {
        try std.testing.expect(member.hp > 0);
        try std.testing.expect(combat.departed[i]);
    }
    try std.testing.expect(combat.hasDepartureFlights());
    for (0..97) |_| {
        if (!combat.hasDepartureFlights()) break;
        combat.tick(.{ .restart = true });
    }
    try std.testing.expectEqual(battle.Phase.defeat, combat.phase);
    try std.testing.expect(!combat.hasDepartureFlights());
}

test "Turtle skips only its own Unite recovery and its status RNG draw" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
    combat.integration = .{ .host = host };
    combat.unbalanced[1] = 1;
    combat.characterMut(4).rune = combat.content.systems.?.runeIndex("turtle").?;
    try queueRound(&combat, .unite);
    combat.active = .{ .actor = 4, .target = combat.partyCount(), .kind = .unite, .unite_boundary = true };
    const values = [_]u15{100};
    var draws = rules.Draws{ .values = &values };
    combat.replay_draws = &draws;
    defer combat.replay_draws = null;
    combat.finishUnite();
    try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[4]);
    try std.testing.expectEqual(@as(u8, 2), combat.unbalanced[5]);
    try std.testing.expectEqual(@as(usize, 1), draws.cursor);
    try std.testing.expect(!combat.replay_exhausted);
}

test "integrated Phero uses source character types and agrees with all retained protection witnesses" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/blacksmith_battle.json", allocator, .limited(1024 * 1024));
    defer allocator.free(bytes);
    const content = try battle.load(allocator, bytes);
    defer content.deinit();
    const world_data = try world_battle.load(allocator, world_battle.zon);
    defer world_data.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const Case = struct { target: usize, hp: u16, dead_mask: u8, phero: bool, ids: [6][]const u8, protector: ?usize };
    const cases = try std.json.parseFromSlice([]const Case, allocator, @embedFile("../fixtures/world_protection.json"), .{});
    defer cases.deinit();
    for (cases.value) |row| {
        var view = content.value;
        view.protection = world_data.value.protection;
        view.initial_party = &row.ids;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        for (0..6) |index| {
            combat.progress.party.at(index).max_hp = 100;
            combat.progress.party.at(index).hp = if (index == row.target) row.hp else if (row.dead_mask & (@as(u8, 1) << @intCast(index)) != 0) 0 else 100;
            combat.departed[index] = row.dead_mask & (@as(u8, 1) << @intCast(index)) != 0;
            combat.characterMut(index).rune = null;
        }
        if (row.phero) for (view.systems.?.runes, 0..) |rune, index| if (std.mem.eql(u8, rune.id, "phero")) {
            combat.characterMut(row.target).rune = index;
            break;
        };
        if (row.phero) try std.testing.expect(std.mem.indexOf(u8, combat.runeHint(row.target), "protect") != null);
        const before = combat.random;
        try std.testing.expectEqual(row.protector, try combat.protector(row.target));
        try std.testing.expectEqualDeep(before, combat.random);
        if (row.phero and row.target == 3 and row.hp == 24 and row.dead_mask == 0 and std.mem.eql(u8, row.ids[2], "cleo")) {
            // A busy unrelated actor no longer blocks everyone; only the selected candidate's lock matters.
            combat.active = .{ .actor = 0, .target = 4, .kind = .attack };
            try std.testing.expectEqual(@as(?usize, 2), try combat.protector(3));
            combat.active.?.target = 2;
            try std.testing.expectEqual(@as(?usize, null), try combat.protector(3));
            combat.active = null;
            combat.content.protection = null;
            try std.testing.expectError(error.MissingProtectionCharacterType, combat.protector(3));
        }
    }
}

test "Roc source contact accepts sleep and protection without curing a surviving target" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const host = try hostFixture();
    defer host.deinit();
    const source = try world_battle.load(allocator, world_battle.zon);
    defer source.deinit();
    const art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_roc_art.json"));
    defer art.deinit();
    const encounter = for (source.value.encounters) |entry| {
        if (entry.enemies.len == 1 and std.mem.eql(u8, entry.enemies[0], "roc")) break entry;
    } else return error.MissingRocFixture;
    var encounters = [_]battle.Encounter{encounter};
    for (0..8) |scenario| {
        const mode = scenario % 4;
        const sleeping = mode != 1;
        const protected = mode == 1 or mode == 2;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        combat.content.enemies = source.value.enemies;
        combat.content.encounters = &encounters;
        combat.content.protection = source.value.protection;
        if (scenario >= 4) combat.content.world_art = art.value;
        combat.encounter = 0;
        combat.startEncounter();
        combat.active = null;
        combat.phase = .resolving;
        combat.acted = @splat(true);
        const owner = combat.partyCount();
        combat.acted[owner] = false;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner };
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        combat.actions = @splat(null);
        for (1..combat.partyCount()) |member| {
            combat.progress.party.at(member).hp = 0;
            combat.progress.party.at(member).status = .unconscious;
        }
        combat.progress.party.at(0).max_hp = 1000;
        combat.progress.party.at(0).hp = if (mode == 3) 1 else 1000;
        combat.progress.party.at(0).status = if (mode == 2) .poisoned else .healthy;
        combat.asleep[0] = @intFromBool(sleeping);
        combat.protection[0] = if (protected) 2 else 0;
        const hp = combat.hp(0);
        var draws = rules.Draws{ .values = &.{ 51, 0, 51 } };
        var contact = false;
        var returned = false;
        var rollback = false;
        for (0..180) |_| {
            if (combat.active != null and combat.active.?.kind == .attack and combat.effectTicks() + 1 == combat.enemy(0).ordinary_timing.?.impact_tick) {
                const before_hp = combat.hp(0);
                const before_status = combat.progress.party.at(0).status;
                var refused = combat;
                var short = rules.Draws{ .values = &.{} };
                try std.testing.expectError(error.RandomInputExhausted, refused.tickReplay(.{}, &short));
                try std.testing.expectEqual(before_hp, refused.hp(0));
                try std.testing.expectEqual(before_status, refused.progress.party.at(0).status);
                try std.testing.expectEqualDeep(combat.asleep, refused.asleep);
                try std.testing.expectEqualDeep(combat.protection, refused.protection);
                try std.testing.expectEqualDeep(combat.active, refused.active);
                try std.testing.expectEqual(@as(usize, 0), short.cursor);
                rollback = true;
            }
            try combat.tickReplay(.{}, &draws);
            if (!contact and draws.cursor == 3) {
                contact = true;
                try std.testing.expectEqual(combat.enemy(0).ordinary_timing.?.impact_tick, combat.effectTicks());
                if (protected) try std.testing.expectEqual(hp, combat.hp(0)) else try std.testing.expect(combat.hp(0) < hp);
                try std.testing.expectEqual(@as(u8, @intFromBool(sleeping)), combat.asleep[0]);
            }
            if (contact and mode != 3) {
                try std.testing.expectEqual(@as(u8, @intFromBool(sleeping)), combat.asleep[0]);
                if (mode == 2) try std.testing.expectEqual(field.game_state.Status.poisoned, combat.progress.party.at(0).status);
            }
            if (contact and combat.active == null) {
                returned = true;
                break;
            }
        }
        try std.testing.expect(contact and returned and rollback);
        try std.testing.expectEqual(@as(usize, 3), draws.cursor);
        if (mode == 3) {
            try std.testing.expectEqual(@as(u16, 0), combat.hp(0));
            try std.testing.expectEqual(@as(u8, 0), combat.asleep[0]);
            try std.testing.expectEqual(field.game_state.Status.unconscious, combat.progress.party.at(0).status);
        }
    }
}
