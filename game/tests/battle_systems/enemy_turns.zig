const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const battle_systems = h.battle_systems;
const world_battle = h.world_battle;
const sourceRoundBoundary = h.sourceRoundBoundary;

test "Legacy archer waits for pending front knockouts without target draws" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon_c);
    defer source.deinit();
    for ([_]bool{ false, true }) |active_effect| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        try sourceRoundBoundary(&combat, source.value);
        const owner = combat.partyCount();
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner };
        for (combat.progress.party.items()) |member| {
            member.hp = 0;
            member.status = .unconscious;
        }
        combat.knockout_pending[0] = true;
        if (active_effect) combat.active = .{ .actor = 0, .target = 0, .kind = .defend };
        var draws = rules.Draws{ .values = &.{} };
        combat.replay_draws = &draws;
        try std.testing.expect(!combat.frontProjectileDecision(owner));
        try std.testing.expectEqual(if (active_effect) @as(?usize, null) else owner, combat.pending_enemy_actor);
        try std.testing.expect(!combat.acted[owner] and draws.cursor == 0);
        combat.active = null;
        combat.knockout_pending[0] = false;
        try std.testing.expect(combat.frontProjectileDecision(owner));
        try std.testing.expect(combat.acted[owner] and combat.pending_enemy_actor == null);
        try std.testing.expectEqual(.select, combat.coordinator.?.stage);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    }
}

test "Rabbit live and shared decisions agree on source projectile target boundaries" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon);
    defer source.deinit();
    const effects = try battle_systems.enemy.load(allocator);
    defer effects.deinit();
    const policies = try @import("campaign_policies").enemy_policy.load(allocator);
    defer policies.deinit();
    const rabbit_encounter = for (source.value.encounters) |encounter| {
        if (encounter.enemies.len >= 2 and std.mem.eql(u8, encounter.enemies[0], "killer_rabbit")) break encounter;
    } else return error.MissingRabbitFixture;
    var encounters = [_]battle.Encounter{rabbit_encounter};
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.content.enemies = source.value.enemies;
    combat.content.encounters = &encounters;
    combat.content.protection = source.value.protection;
    combat.encounter = 0;
    combat.startEncounter();
    combat.phase = .resolving;
    const owner = combat.partyCount();
    var rows: [6]battle_systems.enemy.PartyRow = undefined;
    for (&rows, 0..) |*row, slot| row.* = .{ .slot = @intCast(slot), .front = combat.partyRow(slot) == .front, .active = true, .locked = false };
    for ([_]u15{ 0, 1, 327, 328, 16383, 16384, 16711, 17000, 32439, 32766, 32767 }) |roll| {
        combat.active = null;
        const values = [_]u15{ 20000, roll };
        var live = rules.Draws{ .values = &values };
        combat.replay_draws = &live;
        combat.rabbitDecision(owner);
        const expected = (@as(usize, roll) * 100 / 32767) % combat.partyCount();
        try std.testing.expect(combat.active.?.projectile and combat.active.?.target == expected);
        try std.testing.expect(combat.acted[owner] and combat.pending_enemy_actor == null);
        var planned = rules.Draws{ .values = &values };
        const outcome = try battle_systems.enemy.decide(&effects.value, &policies.value, "area_b.enemy.01", &rows, .{ .slot = 0, .front = true }, @intCast(combat.partyCount()), &planned);
        try std.testing.expect(outcome == .special and outcome.special.target_slot.? == expected);
        try std.testing.expectEqual(@as(usize, 2), live.cursor);
        try std.testing.expectEqual(live.cursor, planned.cursor);
    }
    combat.replay_draws = null;
}

test "Rabbit checks locked projectile and ordinary targets before drawing" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon);
    defer source.deinit();
    const rabbit_encounter = for (source.value.encounters) |encounter| {
        if (encounter.enemies.len >= 2 and std.mem.eql(u8, encounter.enemies[0], "killer_rabbit")) break encounter;
    } else return error.MissingRabbitFixture;
    var encounters = [_]battle.Encounter{rabbit_encounter};
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.content.enemies = source.value.enemies;
    combat.content.encounters = &encounters;
    combat.content.protection = source.value.protection;
    combat.encounter = 0;
    combat.startEncounter();
    combat.active = null;
    combat.phase = .resolving;
    const owner = combat.partyCount();
    combat.front_projectiles[0] = .{ .actor = owner + 1, .target = 0 };
    // Projectile chooses locked Hero, then ordinary fallback skips Hero and selects Gremio.
    var draws = rules.Draws{ .values = &.{ 32767, 0, 32767, 0 } };
    combat.replay_draws = &draws;
    combat.rabbitDecision(owner);
    try std.testing.expect(combat.active.?.kind == .attack and !combat.active.?.projectile);
    try std.testing.expectEqual(@as(usize, 1), combat.active.?.target);
    try std.testing.expectEqual(@as(usize, 4), draws.cursor);
    try std.testing.expect(combat.pending_enemy_actor == null and combat.acted[owner]);
}

test "Rabbit retries locked and pending-knockout fronts without target draws" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon);
    defer source.deinit();
    const rabbit_encounter = for (source.value.encounters) |encounter| {
        if (encounter.enemies.len >= 2 and std.mem.eql(u8, encounter.enemies[0], "killer_rabbit")) break encounter;
    } else return error.MissingRabbitFixture;
    var encounters = [_]battle.Encounter{rabbit_encounter};
    for ([_]enum { locked, pending_knockout, inactive }{ .locked, .pending_knockout, .inactive }) |case| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.content.enemies = source.value.enemies;
        combat.content.encounters = &encounters;
        combat.encounter = 0;
        combat.startEncounter();
        combat.active = null;
        combat.phase = .resolving;
        const owner = combat.partyCount();
        for (1..combat.partyCount()) |member| if (combat.partyRow(member) == .front) {
            combat.progress.party.at(member).hp = 0;
            combat.progress.party.at(member).status = .unconscious;
        };
        if (case != .locked) {
            combat.progress.party.at(0).hp = 0;
            combat.knockout_pending[0] = case == .pending_knockout;
            if (case == .inactive) combat.progress.party.at(0).status = .unconscious;
        } else {
            combat.front_projectiles[0] = .{ .actor = owner + 1, .target = 0 };
        }
        var draws = rules.Draws{ .values = &.{ 0, 32767, 0 } };
        combat.replay_draws = &draws;
        combat.rabbitDecision(owner);
        try std.testing.expect(combat.active == null);
        try std.testing.expectEqual(@as(usize, 1), draws.cursor);
        if (case == .inactive) {
            try std.testing.expect(combat.acted[owner] and combat.pending_enemy_actor == null);
            continue;
        }
        try std.testing.expect(!combat.acted[owner] and combat.pending_enemy_actor == owner);
        combat.front_projectiles[0] = null;
        combat.knockout_pending[0] = false;
        combat.progress.party.at(0).hp = 1;
        combat.replay_draws = null;
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.acted[owner] and combat.pending_enemy_actor == null);
        try std.testing.expect(combat.active.?.projectile and combat.active.?.target == 0);
        try std.testing.expectEqual(@as(usize, 3), draws.cursor);
    }
}

test "Roc skips its turn when no living front target remains" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon);
    defer source.deinit();
    const roc_encounter = for (source.value.encounters) |encounter| {
        if (encounter.enemies.len == 1 and std.mem.eql(u8, encounter.enemies[0], "roc")) break encounter;
    } else return error.MissingRocFixture;
    var encounters = [_]battle.Encounter{roc_encounter};
    for ([_]bool{ false, true }) |party_defeated| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.content.enemies = source.value.enemies;
        combat.content.encounters = &encounters;
        combat.content.protection = source.value.protection;
        combat.encounter = 0;
        combat.startEncounter();
        combat.active = null;
        combat.phase = .resolving;
        combat.acted = @splat(true);
        const owner = combat.partyCount();
        combat.acted[owner] = false;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner };
        for (0..combat.partyCount()) |member| if (combat.partyRow(member) == .front or party_defeated) {
            combat.progress.party.at(member).hp = 0;
            combat.progress.party.at(member).status = .unconscious;
        };
        var draws = rules.Draws{ .values = &.{} };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(.select, combat.coordinator.?.stage);
        try std.testing.expect(combat.acted[owner] and combat.coordinator.?.completed);
        try std.testing.expect(combat.pending_enemy_actor == null and combat.active == null);
        for (0..200) |_| {
            if (combat.phase != .resolving) break;
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(if (party_defeated) battle.Phase.defeat else .battle_menu, combat.phase);
        if (!party_defeated) try std.testing.expectEqual(battle.Row.front, combat.partyRow(3));
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    }
}

test "Roc retries a locked or RNG-rejected front target without another priority selection" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon);
    defer source.deinit();
    const roc_encounter = for (source.value.encounters) |encounter| {
        if (encounter.enemies.len == 1 and std.mem.eql(u8, encounter.enemies[0], "roc")) break encounter;
    } else return error.MissingRocFixture;
    var encounters = [_]battle.Encounter{roc_encounter};
    for ([_]bool{ false, true }) |locked| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.content.enemies = source.value.enemies;
        combat.content.encounters = &encounters;
        combat.content.protection = source.value.protection;
        combat.encounter = 0;
        combat.startEncounter();
        combat.phase = .resolving;
        combat.acted = @splat(true);
        const owner = combat.partyCount();
        combat.acted[owner] = false;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner };
        for (1..combat.partyCount()) |member| {
            combat.progress.party.at(member).hp = 0;
            combat.progress.party.at(member).status = .unconscious;
        }
        combat.active = if (locked) .{ .actor = 0, .target = 0, .kind = .defend } else null;
        const values = [_]u15{ 50, 51, 0 };
        var draws = rules.Draws{ .values = if (locked) values[1..] else &values };
        combat.replay_draws = &draws;
        combat.rocDecision(owner);
        try std.testing.expectEqual(if (locked) @as(?usize, null) else owner, combat.pending_enemy_actor);
        try std.testing.expect(!combat.acted[owner] and combat.coordinator.?.stage == .dispatch);
        try std.testing.expectEqual(@as(usize, if (locked) 0 else 1), draws.cursor);
        combat.active = null;
        combat.rocDecision(owner);
        try std.testing.expect(combat.pending_enemy_actor == null and combat.acted[owner]);
        try std.testing.expect(combat.active.?.kind == .attack and combat.active.?.target == 0);
        try std.testing.expectEqual(@as(usize, if (locked) 2 else 3), draws.cursor);
    }
}

test "Roc waits while an active target reaction advances and then attacks" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon);
    defer source.deinit();
    const roc_encounter = for (source.value.encounters) |encounter| {
        if (encounter.enemies.len == 1 and std.mem.eql(u8, encounter.enemies[0], "roc")) break encounter;
    } else return error.MissingRocFixture;
    var encounters = [_]battle.Encounter{roc_encounter};
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.content.enemies = source.value.enemies;
    combat.content.encounters = &encounters;
    combat.content.protection = source.value.protection;
    combat.encounter = 0;
    combat.startEncounter();
    combat.phase = .resolving;
    combat.acted = @splat(true);
    const owner = combat.partyCount();
    combat.acted[owner] = false;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = owner };
    for (1..combat.partyCount()) |member| {
        combat.progress.party.at(member).hp = 0;
        combat.progress.party.at(member).status = .unconscious;
    }
    combat.active = .{ .actor = 0, .target = 0, .kind = .defend };
    var draws = rules.Draws{ .values = &.{ 51, 0 } };
    var waited: usize = 0;
    while (combat.active != null and combat.active.?.kind == .defend and waited < 100) : (waited += 1) {
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.pending_enemy_actor == null and !combat.acted[owner]);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    }
    try std.testing.expect(waited > 0 and combat.active == null);
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.active.?.kind == .attack and combat.active.?.target == 0);
    try std.testing.expect(combat.acted[owner]);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
}

test "Roc waits for a front knockout to settle or revive before deciding its target" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon);
    defer source.deinit();
    const roc_encounter = for (source.value.encounters) |encounter| {
        if (encounter.enemies.len == 1 and std.mem.eql(u8, encounter.enemies[0], "roc")) break encounter;
    } else return error.MissingRocFixture;
    var encounters = [_]battle.Encounter{roc_encounter};
    for ([_]bool{ false, true }) |revives| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.content.enemies = source.value.enemies;
        combat.content.encounters = &encounters;
        combat.content.protection = source.value.protection;
        combat.encounter = 0;
        combat.startEncounter();
        combat.active = null;
        combat.phase = .resolving;
        combat.acted = @splat(true);
        const owner = combat.partyCount();
        combat.acted[owner] = false;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner };
        for (0..combat.partyCount()) |member| if (member != 3) {
            combat.progress.party.at(member).hp = 0;
            combat.progress.party.at(member).status = .unconscious;
        };
        combat.progress.party.at(0).inventory = .{};
        if (revives) combat.progress.party.at(0).inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
        combat.markPartyKnockout(0);
        var draws = rules.Draws{ .values = &.{ 51, 0 } };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(!combat.acted[owner] and combat.pending_enemy_actor == owner);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
        if (revives) {
            try std.testing.expect(combat.revivals[0] != null);
            var waited: usize = 0;
            while (combat.revivals[0] != null and waited < 150) : (waited += 1) {
                try combat.tickReplay(.{}, &draws);
                try std.testing.expect(!combat.acted[owner] and combat.active == null);
                try std.testing.expectEqual(@as(usize, 0), draws.cursor);
            }
            try std.testing.expect(combat.revivals[0] == null and combat.hp(0) > 0);
            try combat.tickReplay(.{}, &draws);
            try std.testing.expect(combat.active.?.kind == .attack and combat.active.?.target == 0);
            try std.testing.expectEqual(@as(usize, 2), draws.cursor);
        } else {
            try combat.tickReplay(.{}, &draws);
            try std.testing.expect(combat.acted[owner] and combat.pending_enemy_actor == null);
            try std.testing.expectEqual(.select, combat.coordinator.?.stage);
            try std.testing.expectEqual(@as(usize, 0), draws.cursor);
        }
    }
}
