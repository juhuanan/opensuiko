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

fn sourceDoubleBeat(combat: *battle.State, data: world_battle.Data, art: battle.world_art.Data, actor: usize, target: usize) void {
    combat.content.enemies = data.enemies;
    combat.content.encounters = data.encounters;
    combat.content.party_attacks = data.party_attacks;
    combat.content.world_art = art;
    combat.encounter = for (data.encounters, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, art.encounter)) break i;
    } else unreachable;
    combat.startEncounter();
    combat.active = null;
    combat.phase = .resolving;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = actor };
    combat.acted = @splat(true);
    combat.acted[actor] = false;
    combat.actions = @splat(.defend);
    combat.actions[actor] = .{ .attack = target };
    for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
    combat.characterMut(actor).rune = combat.content.systems.?.runeIndex("double-beat").?;
    combat.characterMut(actor).stats.attack = 100;
    combat.characterMut(actor).stats.skill = 9999;
    combat.characterMut(actor).stats.luck = 0;
    for (0..combat.enemyCount()) |enemy| combat.enemy_hp[enemy] = 20000;
}

test "queued normal attacks wait for the replacement before aiming the critical camera" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const data = try world_battle.load(allocator, world_battle.zon_c);
    defer data.deinit();
    const art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_c_party_art.json"));
    defer art.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    sourceDoubleBeat(&combat, data.value, art.value, 0, 0);
    combat.characterMut(0).rune = null;
    try combat.attachSpellScenes(&scenes.value);
    var encounters = [_]battle.Encounter{combat.content.encounters[combat.encounter]};
    encounters[0].enemy_rows = &.{ .front, .back };
    combat.content.encounters = &encounters;
    combat.encounter = 0;
    combat.enemy_hp[0] = 0;
    const replacement = combat.partyCount() + 1;
    try std.testing.expect(!combat.canAttackTarget(0, 1));

    const prior = combat.partyAttackTiming(1).?;
    combat.party_strikes[1] = .{ .actor = 1, .target = replacement, .ticks = prior.impact_tick + prior.target_release_delay - 3, .owner_released = true };
    var draws = rules.Draws{ .values = &.{ 51, 0, 51 } };
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(@as(usize, 1), combat.actions[0].?.attack);
    try std.testing.expectEqual(@as(i8, @intCast(replacement + 1)), combat.last_targets[0]);
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.coordinatorLocked(replacement));
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    try std.testing.expect(combat.party_strikes[0] == null and combat.actor_camera == null);

    for (0..3) |_| {
        if (combat.party_strikes[0] != null) break;
        try combat.tickReplay(.{}, &draws);
    }
    const strike = combat.party_strikes[0] orelse return error.AttackDidNotStart;
    try std.testing.expect(strike.critical);
    try std.testing.expectEqual(replacement, strike.target);
    const position = art.value.enemy_positions[1].toQ12Rounded();
    try std.testing.expectEqualSlices(i32, position[0..2], combat.actor_camera.?.target[0][0..2]);
    const impact = combat.partyAttackTiming(0).?.impact_tick;
    for (strike.ticks..impact - 1) |_| try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
    try std.testing.expectEqual(@as(u16, 20000), combat.enemy_hp[1]);
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(@as(usize, 3), draws.cursor);
    try std.testing.expect(combat.enemy_hp[1] < 20000 and combat.enemy_hp[0] == 0);
}

test "Double-Beat source coordinator repeats five melee actors before home and retains the first reaction" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const b = try world_battle.load(allocator, world_battle.zon);
    defer b.deinit();
    const c = try world_battle.load(allocator, world_battle.zon_c);
    defer c.deinit();
    const b_art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_b_party_art.json"));
    defer b_art.deinit();
    const c_art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_c_party_art.json"));
    defer c_art.deinit();
    const Reference = struct {
        cases: []const struct { region: []const u8, actor: usize, current: usize, target: usize, origin: battle.Position, positions: []const battle.Position },
    };
    const reference = try std.json.parseFromSlice(Reference, allocator, @embedFile("../fixtures/double_beat_motion.json"), .{ .ignore_unknown_fields = true });
    defer reference.deinit();
    var checked: usize = 0;
    inline for (.{ .{ b.value, b_art.value }, .{ c.value, c_art.value } }) |pair| {
        for (reference.value.cases) |case| {
            if (!std.mem.eql(u8, case.region, if (pair[1].c_tracks == null) "b" else "c")) continue;
            const actor = case.actor;
            var members: [6]battle.Member = undefined;
            var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
            sourceDoubleBeat(&combat, pair[0], pair[1], actor, case.current);
            try std.testing.expect(combat.canFreeWill());
            const timing = combat.partyAttackTiming(actor).?;
            const home = pair[1].formation_slots[actor];
            const next = case.target;
            const charge_before = members[actor].rune_charges;
            const values: [6]u15 = @splat(51);
            var draws = rules.Draws{ .values = &values };
            var first_damage: u16 = 0;
            var origin = home;
            for (1..timing.return_tick + timing.release_tick + 1) |tick| {
                if (tick == timing.return_tick) origin = battle.world_art.actorSample(pair[1], &combat, actor).sample.position;
                try combat.tickReplay(.{}, &draws);
                if (tick == timing.impact_tick) {
                    first_damage = 20000 - combat.enemy_hp[case.current];
                    try std.testing.expect(first_damage > 0);
                }
                try std.testing.expectEqual(@as(u16, 20000) - (if (tick >= timing.impact_tick) first_damage else 0) - (if (next == case.current and tick >= timing.return_tick + timing.impact_tick) first_damage else 0), combat.enemy_hp[case.current]);
                if (next != case.current) try std.testing.expectEqual(@as(u16, 20000) - (if (tick >= timing.return_tick + timing.impact_tick) first_damage else 0), combat.enemy_hp[next]);
                const expected_draws: usize = if (tick < timing.impact_tick) 2 else if (tick < timing.return_tick) 3 else if (tick < timing.return_tick + timing.impact_tick) 5 else 6;
                try std.testing.expectEqual(expected_draws, draws.cursor);
                try std.testing.expectEqual(tick < timing.return_tick, combat.double_beat_pending[actor]);
                try std.testing.expectEqual(tick < timing.return_tick + timing.release_tick, combat.coordinatorLocked(actor));
                try std.testing.expectEqual(tick >= timing.return_tick and tick < timing.impact_tick + timing.target_release_delay, combat.party_strikes[6 + actor] != null);
                const visual = battle.world_art.actorSample(pair[1], &combat, actor).sample;
                if (tick == timing.return_tick) {
                    try std.testing.expectEqualDeep(origin, visual.position);
                    try std.testing.expectEqualDeep(case.origin, origin);
                    try std.testing.expectEqualDeep(origin, combat.party_strikes[actor].?.origin.?);
                    try std.testing.expect(!combat.party_strikes[actor].?.returning);
                    try std.testing.expectEqual(next + combat.partyCount(), combat.party_strikes[actor].?.target);
                }
                if (tick >= timing.return_tick and tick < timing.return_tick + timing.release_tick) {
                    const age: u16 = @intCast(tick - timing.return_tick);
                    try std.testing.expectEqualDeep(case.positions[age], visual.position);
                    if (age >= timing.motion.?.return_start + timing.motion.?.retreat.ticks) try std.testing.expectEqualDeep(home, visual.position);
                }
            }
            try std.testing.expectEqualDeep(charge_before, members[actor].rune_charges);
            for (combat.party_strikes) |strike| try std.testing.expect(strike == null);
            checked += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 15), checked);
}

test "Double-Beat source coordinator keeps a lethal first target's KO while striking the next" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const host = try hostFixture();
    defer host.deinit();
    const data = try world_battle.load(allocator, world_battle.zon_c);
    defer data.deinit();
    const art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_c_party_art.json"));
    defer art.deinit();
    const Case = enum { ordinary, unbalanced, protected, sleeping_target };
    for ([_]Case{ .ordinary, .unbalanced, .protected, .sleeping_target }) |case| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        sourceDoubleBeat(&combat, data.value, art.value, 0, 0);
        combat.enemy_hp[0] = 1;
        if (case == .unbalanced) {
            combat.integration = .{ .host = host };
            combat.content.round_start = data.value.round_start;
            var interrupted = combat;
            interrupted.unbalanced[0] = 2;
            var empty = rules.Draws{ .values = &.{} };
            try interrupted.tickReplay(.{}, &empty);
            try std.testing.expect(interrupted.acted[0] and interrupted.coordinator.?.completed);
            try std.testing.expect(interrupted.party_strikes[0] == null);
            try std.testing.expectEqual(@as(u16, 1), interrupted.enemy_hp[0]);
        }
        var simultaneous = [_]battle.PartyAttackTiming{combat.partyAttackTiming(0).?};
        if (case == .protected) {
            simultaneous[0].target_release_delay = simultaneous[0].return_tick - simultaneous[0].impact_tick;
            try simultaneous[0].validate();
            combat.content.party_attacks = &simultaneous;
        }
        const timing = combat.partyAttackTiming(0).?;
        const down = timing.impact_tick + timing.target_release_delay;
        const cleanup = down + combat.enemy(0).knockout_ticks.? - 1;
        const values: [6]u15 = @splat(51);
        var draws = rules.Draws{ .values = &values };
        const replacement = combat.partyCount() + 1;
        for (1..timing.return_tick + timing.release_tick + 1) |tick| {
            if (case == .unbalanced and tick == timing.return_tick) combat.unbalanced[0] = 2;
            if (case == .protected and tick == timing.return_tick + timing.impact_tick) combat.protection[replacement] = 2;
            if (case == .sleeping_target and tick == timing.return_tick) try std.testing.expect(combat.inflictStatus(replacement, .sleep));
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqual(tick >= timing.impact_tick, combat.enemy_hp[0] == 0);
            try std.testing.expectEqual(tick >= down, combat.enemyInactive(0));
            if (tick >= timing.return_tick) try std.testing.expectEqual(case != .unbalanced and tick < cleanup, combat.party_strikes[6] != null);
            const followup_damages = case == .ordinary or case == .sleeping_target;
            try std.testing.expectEqual(followup_damages and tick >= timing.return_tick + timing.impact_tick, combat.enemy_hp[1] < 20000);
        }
        for (combat.party_strikes) |strike| try std.testing.expect(strike == null);
        try std.testing.expectEqual(@as(usize, if (case == .unbalanced) 3 else 6), draws.cursor);
        if (case == .sleeping_target) try std.testing.expectEqual(@as(u8, 1), combat.asleep[replacement]);
        if (case == .unbalanced) {
            try std.testing.expectEqual(.battle_menu, combat.phase);
            try std.testing.expectEqual(@as(u8, 1), combat.unbalanced[0]);
        }
    }
}

test "Double-Beat source coordinator carries the latch and rolls back an exhausted repeat" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const data = try world_battle.load(allocator, world_battle.zon_c);
    defer data.deinit();
    const art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_c_party_art.json"));
    defer art.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    sourceDoubleBeat(&combat, data.value, art.value, 0, 0);
    const timing = combat.partyAttackTiming(0).?;
    const first: [3]u15 = @splat(51);
    var draws = rules.Draws{ .values = &first };
    for (1..timing.return_tick) |_| try combat.tickReplay(.{}, &draws);
    const before = try stateBytes(combat);
    defer allocator.free(before);
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
    const after = try stateBytes(combat);
    defer allocator.free(after);
    try std.testing.expectEqualSlices(u8, before, after);
    try std.testing.expectEqual(@as(usize, 3), draws.cursor);
    try std.testing.expect(combat.double_beat_pending[0]);
    for ([_][]const u15{ &.{51}, &.{ 51, 0 } }) |failure| {
        draws = .{ .values = failure };
        const expected_error = if (failure.len == 1) error.RandomInputExhausted else error.UnsupportedCoordinatorAction;
        try std.testing.expectError(expected_error, combat.tickReplay(.{}, &draws));
        const unchanged = try stateBytes(combat);
        defer allocator.free(unchanged);
        try std.testing.expectEqualSlices(u8, before, unchanged);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    }
    const second: [3]u15 = @splat(51);
    draws = .{ .values = &second };
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.party_strikes[0].?.origin != null);
    try std.testing.expect(!combat.double_beat_pending[0]);

    var carried_members: [6]battle.Member = undefined;
    var carried = try battle.State.init(fixture.view, fixture.items.value, &carried_members, 17);
    sourceDoubleBeat(&carried, data.value, art.value, 0, 1);
    carried.double_beat_pending[0] = true;
    draws = .{ .values = &first };
    for (1..timing.release_tick + 1) |_| try carried.tickReplay(.{}, &draws);
    try std.testing.expect(!carried.double_beat_pending[0]);
    try std.testing.expectEqual(@as(u16, 20000), carried.enemy_hp[0]);
    try std.testing.expect(carried.enemy_hp[1] < 20000);
    try std.testing.expectEqual(@as(usize, 3), draws.cursor);
    try std.testing.expect(carried.party_strikes[0] == null);
}

test "Double-Beat source coordinator retains an unsuccessful latch through a lethal last target" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const data = try world_battle.load(allocator, world_battle.zon);
    defer data.deinit();
    const art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_b_party_art.json"));
    defer art.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    sourceDoubleBeat(&combat, data.value, art.value, 0, 0);
    combat.enemy_hp[0] = 1;
    const timing = combat.partyAttackTiming(0).?;
    const cleanup = timing.impact_tick + timing.target_release_delay + combat.enemy(0).knockout_ticks.? - 1;
    const values: [3]u15 = @splat(51);
    var draws = rules.Draws{ .values = &values };
    for (1..cleanup + 1) |tick| {
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.double_beat_pending[0]);
        try std.testing.expect(combat.party_strikes[6] == null);
        if (tick < timing.release_tick) try std.testing.expect(combat.coordinatorLocked(0)) else try std.testing.expect(!combat.coordinatorLocked(0));
    }
    try std.testing.expect(combat.party_strikes[0] == null);
    try std.testing.expectEqual(@as(usize, 3), draws.cursor);
}

test "Double-Beat source motion validation preserves legacy clocks and rejects unsafe geometry" {
    const data = try world_battle.load(allocator, world_battle.zon);
    defer data.deinit();
    const valid = data.value.party_attacks[0];
    try valid.validate();
    for (0..4) |fault| {
        var bad = valid;
        switch (fault) {
            0 => bad.motion.?.approach.ticks = 1,
            1 => bad.motion.?.approach.velocity.x = std.math.nan(f32),
            2 => bad.motion.?.return_start = bad.return_tick - 1,
            3 => bad.motion.?.retreat.ticks = 256,
            else => unreachable,
        }
        try std.testing.expectError(error.InvalidPartyAttackTiming, bad.validate());
    }
    var legacy = valid;
    legacy.motion = null;
    try legacy.validate();
    const bytes = try std.json.Stringify.valueAlloc(allocator, legacy, .{});
    defer allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "motion") == null);
}

test "Dodge B C misses follow source signals and integer geometry without critical damage or effect draws" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const b = try world_battle.load(allocator, world_battle.zon);
    defer b.deinit();
    const c = try world_battle.load(allocator, world_battle.zon_c);
    defer c.deinit();
    const b_art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_b_party_art.json"));
    defer b_art.deinit();
    const c_art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_c_party_art.json"));
    defer c_art.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    const Reference = struct {
        cases: []const struct { region: []const u8, actor: usize, target: usize, restored: bool, start: u16, retreat_start: u16, release: u16, samples: []const struct { position: battle.Position, pose: u16 } },
    };
    const reference = try std.json.parseFromSlice(Reference, allocator, @embedFile("../fixtures/physical_dodge_vectors.json"), .{ .ignore_unknown_fields = true });
    defer reference.deinit();
    var checked: usize = 0;
    inline for (.{ .{ b.value, b_art.value }, .{ c.value, c_art.value } }) |pair| {
        for (reference.value.cases) |case| {
            if (!std.mem.eql(u8, case.region, if (pair[1].c_tracks == null) "b" else "c")) continue;
            var members: [6]battle.Member = undefined;
            var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
            sourceDoubleBeat(&combat, pair[0], pair[1], case.actor, case.target);
            combat.characterMut(case.actor).rune = null;
            combat.roc_idle_at = 0;
            combat.roc_home_restored = case.restored;
            try combat.attachSpellScenes(&packet.value);
            const timing = combat.partyAttackTiming(case.actor).?;
            const target = combat.partyCount() + case.target;
            const before = members[case.actor].rune_charges;
            const values = [_]u15{99};
            var draws = rules.Draws{ .values = &values };
            for (1..@max(timing.release_tick, case.release) + 1) |tick| {
                try combat.tickReplay(.{}, &draws);
                try std.testing.expectEqual(@as(usize, 1), draws.cursor);
                try std.testing.expectEqual(@as(u16, 20000), combat.enemy_hp[case.target]);
                try std.testing.expectEqual(before, members[case.actor].rune_charges);
                try std.testing.expect(combat.actor_camera == null);
                try std.testing.expectEqual(@as(usize, 0), combat.spellSceneFrame().count);
                try std.testing.expect(combat.spellReaction(target) == null);
                try std.testing.expectEqual(tick < case.release, combat.coordinatorLocked(target));
                try std.testing.expectEqual(tick < timing.release_tick, combat.coordinatorLocked(case.actor));
                if (tick >= case.start) {
                    if (tick < case.release) {
                        const strike = combat.party_strikes[case.actor].?;
                        try std.testing.expect(strike.missed and !strike.critical);
                    }
                    try std.testing.expectEqual(case.retreat_start, combat.enemy(case.target).dodge.?.retreatStart(timing));
                    const actual = battle.world_art.actorSample(pair[1], &combat, target);
                    const expected = case.samples[tick - case.start];
                    try std.testing.expectEqualDeep(expected.position, actual.sample.position);
                    try std.testing.expectEqual(expected.pose, actual.sample.pose);
                }
            }
            try std.testing.expect(combat.party_strikes[case.actor] == null);
            checked += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 20), checked);
}

test "Dodge Double-Beat mixtures keep miss ordinary and critical draws with independent targets" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const b = try world_battle.load(allocator, world_battle.zon);
    defer b.deinit();
    const c = try world_battle.load(allocator, world_battle.zon_c);
    defer c.deinit();
    const b_art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_b_party_art.json"));
    defer b_art.deinit();
    const c_art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_c_party_art.json"));
    defer c_art.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var checked: usize = 0;
    inline for (.{ .{ b.value, b_art.value }, .{ c.value, c_art.value } }) |pair| {
        for ([_]usize{ 0, 1, 2, 4, 5 }) |actor| for (0..pair[1].enemy_positions.len) |target| for (0..9) |combination| {
            var members: [6]battle.Member = undefined;
            var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
            sourceDoubleBeat(&combat, pair[0], pair[1], actor, target);
            combat.roc_idle_at = 0;
            try combat.attachSpellScenes(&packet.value);
            const timing = combat.partyAttackTiming(actor).?;
            const next = (target + 1) % combat.enemyCount();
            const outcomes = [_]usize{ combination % 3, combination / 3 };
            const misses = [_]bool{ outcomes[0] == 2, outcomes[1] == 2 };
            var values: [6]u15 = undefined;
            var n: usize = 0;
            for (misses, outcomes) |miss, outcome| {
                values[n] = if (miss) 99 else 51;
                n += 1;
                if (!miss) {
                    values[n] = if (outcome == 1) 0 else 51;
                    values[n + 1] = 51;
                    n += 2;
                }
            }
            var draws = rules.Draws{ .values = values[0..n] };
            for (1..timing.return_tick + timing.release_tick + 1) |tick| {
                try combat.tickReplay(.{}, &draws);
                var cursor: usize = if (misses[0]) 1 else 2 + @as(usize, @intFromBool(tick >= timing.impact_tick));
                if (tick >= timing.return_tick) cursor += if (misses[1]) 1 else 2 + @as(usize, @intFromBool(tick >= timing.return_tick + timing.impact_tick));
                try std.testing.expectEqual(cursor, draws.cursor);
                for (0..combat.enemyCount()) |enemy| {
                    const amount = rules.physicalDamage(combat.stats(actor).attack, combat.stats(combat.partyCount() + enemy).defense, 51, false);
                    var hits: u32 = 0;
                    if (!misses[0] and tick >= timing.impact_tick and enemy == target) hits += if (outcomes[0] == 1) 3 else 1;
                    if (!misses[1] and tick >= timing.return_tick + timing.impact_tick and enemy == next) hits += if (outcomes[1] == 1) 3 else 1;
                    try std.testing.expectEqual(@as(u16, 20000) - @as(u16, @intCast(amount * hits)), combat.enemy_hp[enemy]);
                }
                if (tick == 1) try std.testing.expectEqual(misses[0], combat.party_strikes[actor].?.missed);
                if (tick == timing.return_tick) {
                    try std.testing.expectEqual(misses[1], combat.party_strikes[actor].?.missed);
                    try std.testing.expectEqual(next + combat.partyCount(), combat.party_strikes[actor].?.target);
                }
                for ([_]usize{ actor, 6 + actor }) |slot| if (combat.party_strikes[slot]) |strike| {
                    const anchor = if (strike.missed) timing.dodge_start_tick.? else timing.impact_tick;
                    try std.testing.expectEqual(strike.ticks >= anchor and strike.ticks < anchor + 30, strike.showsFeedback(timing));
                };
            }
            try std.testing.expectEqual(n, draws.cursor);
            try std.testing.expect(!combat.double_beat_pending[actor]);
            for (combat.party_strikes) |strike| try std.testing.expect(strike == null);
            checked += 1;
        };
    }
    try std.testing.expectEqual(@as(usize, 135), checked);
}

test "Dodge Spark latch and failed launch or follow-up restore both reaction lifetimes" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const data = try world_battle.load(allocator, world_battle.zon_c);
    defer data.deinit();
    const art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_c_party_art.json"));
    defer art.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    sourceDoubleBeat(&combat, data.value, art.value, 0, 0);
    const before = try stateBytes(combat);
    defer allocator.free(before);
    var empty = rules.Draws{ .values = &.{} };
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &empty));
    const after = try stateBytes(combat);
    defer allocator.free(after);
    try std.testing.expectEqualSlices(u8, before, after);
    const saved = combat.content.party_attacks;
    var legacy = try allocator.dupe(battle.PartyAttackTiming, saved);
    defer allocator.free(legacy);
    legacy[0].dodge_start_tick = null;
    combat.content.party_attacks = legacy;
    const refused = try stateBytes(combat);
    defer allocator.free(refused);
    var missing = rules.Draws{ .values = &.{99} };
    try std.testing.expectError(error.UnsupportedCoordinatorAction, combat.tickReplay(.{}, &missing));
    const still_legacy = try stateBytes(combat);
    defer allocator.free(still_legacy);
    try std.testing.expectEqualSlices(u8, refused, still_legacy);
    try std.testing.expectEqual(@as(usize, 0), missing.cursor);
    combat.content.party_attacks = saved;
    var draws = rules.Draws{ .values = &.{99} };
    const timing = combat.partyAttackTiming(0).?;
    for (1..timing.return_tick) |_| try combat.tickReplay(.{}, &draws);
    const waiting = try stateBytes(combat);
    defer allocator.free(waiting);
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
    const unchanged = try stateBytes(combat);
    defer allocator.free(unchanged);
    try std.testing.expectEqualSlices(u8, waiting, unchanged);
    try std.testing.expectEqual(@as(usize, 1), draws.cursor);
    try std.testing.expect(combat.double_beat_pending[0]);
    try std.testing.expect(combat.party_strikes[0].?.missed);
    try std.testing.expect(combat.party_strikes[6] == null);
    combat.characterMut(0).rune = combat.content.systems.?.runeIndex("spark").?;
    combat.party_strikes = @splat(null);
    combat.actions[0] = .{ .attack = 0 };
    combat.acted[0] = false;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
    draws = .{ .values = &.{99} };
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.spark_pending and combat.party_strikes[0].?.missed);
    try std.testing.expectEqual(@as(usize, 1), draws.cursor);
}

test "Dodge complete queued party rounds return to the menu and can repeat with settled recipients" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const b = try world_battle.load(allocator, world_battle.zon);
    defer b.deinit();
    const c = try world_battle.load(allocator, world_battle.zon_c);
    defer c.deinit();
    const b_art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_b_party_art.json"));
    defer b_art.deinit();
    const c_art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_c_party_art.json"));
    defer c_art.deinit();
    inline for (.{ .{ b.value, b_art.value }, .{ c.value, c_art.value } }) |pair| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        sourceDoubleBeat(&combat, pair[0], pair[1], 0, 0);
        combat.content.round_start = pair[0].round_start;
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        combat.roc_idle_at = 0;
        const values: [4096]u15 = @splat(99);
        var draws = rules.Draws{ .values = &values };
        for (0..2) |_| {
            const round = combat.round;
            combat.phase = .resolving;
            combat.coordinator = .{ .stage = .select, .current_actor = 0, .remaining = 30, .completed = true };
            combat.acted = @splat(true);
            combat.actions = @splat(.defend);
            for ([_]usize{ 0, 1, 2, 4, 5 }) |actor| {
                combat.actions[actor] = .{ .attack = 0 };
                combat.acted[actor] = false;
            }
            var starts: usize = 0;
            for (0..1400) |_| {
                try combat.tickReplay(.{}, &draws);
                for (combat.party_strikes[0..6]) |maybe| if (maybe) |strike| {
                    if (strike.ticks == 1) {
                        try std.testing.expect(strike.missed);
                        starts += 1;
                    }
                };
                if (combat.phase == .battle_menu) break;
            }
            try std.testing.expectEqual(@as(usize, 5), starts);
            try std.testing.expectEqual(round + 1, combat.round);
            try std.testing.expectEqual(battle.Phase.battle_menu, combat.phase);
            for (combat.party_strikes) |strike| try std.testing.expect(strike == null);
            for (combat.enemy_hp[0..combat.enemyCount()]) |hp| try std.testing.expectEqual(@as(u16, 20000), hp);
        }
    }
}

test "Dodge data rejects unsafe jumps and preserves omitted legacy fields" {
    const data = try world_battle.load(allocator, world_battle.zon);
    defer data.deinit();
    const valid = for (data.value.enemies) |enemy| {
        if (std.mem.eql(u8, enemy.id, "roc")) break enemy;
    } else unreachable;
    try valid.dodge.?.validate();
    for (0..5) |fault| {
        var bad = valid.dodge.?;
        switch (fault) {
            0 => bad.back.ticks = 1,
            1 => bad.retreat.velocity.z = std.math.nan(f32),
            2 => bad.back.offset.x = 5000,
            3 => bad.ready_wait = 0,
            4 => bad.animation = 64,
            else => unreachable,
        }
        try std.testing.expectError(error.InvalidDodge, bad.validate());
    }
    var timing = data.value.party_attacks[0];
    timing.dodge_start_tick = timing.impact_tick;
    try std.testing.expectError(error.InvalidPartyAttackTiming, timing.validate());
    timing.dodge_start_tick = null;
    try timing.validate();
    const old_clock = try std.json.Stringify.valueAlloc(allocator, timing, .{});
    defer allocator.free(old_clock);
    try std.testing.expect(std.mem.indexOf(u8, old_clock, "dodge_start_tick") == null);
    var profile = valid;
    profile.dodge = null;
    const old_profile = try std.json.Stringify.valueAlloc(allocator, profile, .{});
    defer allocator.free(old_profile);
    try std.testing.expect(std.mem.indexOf(u8, old_profile, "\"dodge\":") == null);
}

test "Critical and ordinary B C hits retain source impact births damage and camera clocks" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const b = try world_battle.load(allocator, world_battle.zon);
    defer b.deinit();
    const c = try world_battle.load(allocator, world_battle.zon_c);
    defer c.deinit();
    const b_art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_b_party_art.json"));
    defer b_art.deinit();
    const c_art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_c_party_art.json"));
    defer c_art.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    const Reference = struct {
        camera: struct { updates: u16, target: struct { position: [3]i32, angles: [3]i32, c: [3]i32, d: [3]i32 } },
        cases: []const struct { region: []const u8, actor: usize, target: usize, critical: bool, spawns: []const struct { at: u16, animation: u8, position_q12: [3]i32, center: [2]i8 } },
    };
    const reference = try std.json.parseFromSlice(Reference, allocator, @embedFile("../fixtures/physical_impact_vectors.json"), .{ .ignore_unknown_fields = true });
    defer reference.deinit();
    var checked: usize = 0;
    inline for (.{ .{ b.value, b_art.value }, .{ c.value, c_art.value } }) |pair| {
        for (reference.value.cases) |case| {
            if (!std.mem.eql(u8, case.region, if (pair[1].c_tracks == null) "b" else "c")) continue;
            var members: [6]battle.Member = undefined;
            var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
            sourceDoubleBeat(&combat, pair[0], pair[1], case.actor, case.target);
            combat.characterMut(case.actor).rune = null;
            combat.roc_idle_at = 0;
            combat.camera_ticks = 300;
            try combat.attachSpellScenes(&packet.value);
            const timing = combat.partyAttackTiming(case.actor).?;
            const damage = rules.physicalDamage(combat.stats(case.actor).attack, combat.stats(combat.partyCount() + case.target).defense, 51, false) * @as(u32, if (case.critical) 3 else 1);
            const values = [_]u15{ 51, if (case.critical) 0 else 51, 51 };
            var draws = rules.Draws{ .values = &values };
            var initial: [4][3]i32 = undefined;
            const launch_camera = battle.layout.currentCamera(combat);
            inline for (.{ "focus", "angles", "translation", "scale" }, 0..) |name, channel| {
                for (0..3) |axis| initial[channel][axis] = @field(launch_camera, name)[axis] * 4096;
            }
            for (1..timing.release_tick + 1) |tick| {
                try combat.tickReplay(.{}, &draws);
                try std.testing.expectEqual(@as(u16, 20000) - @as(u16, @intCast(if (tick >= timing.impact_tick) damage else 0)), combat.enemy_hp[case.target]);
                try std.testing.expectEqual(@as(usize, if (tick < timing.impact_tick) 2 else 3), draws.cursor);
                if (case.critical) {
                    const controller = combat.actor_camera.?;
                    var focus = reference.value.camera.target.position;
                    focus[0] = @intFromFloat(pair[1].enemy_positions[case.target].x * 4096);
                    focus[1] = @intFromFloat(pair[1].enemy_positions[case.target].y * 4096);
                    const destination = [_][3]i32{ focus, reference.value.camera.target.angles, reference.value.camera.target.c, reference.value.camera.target.d };
                    try std.testing.expectEqualDeep(destination, controller.target);
                    for (0..4) |channel| for (0..3) |axis| {
                        const age: i32 = @intCast(tick);
                        const expected = if (age <= 20) initial[channel][axis] + @divTrunc(destination[channel][axis] - initial[channel][axis], 20) * age else destination[channel][axis];
                        try std.testing.expectEqual(expected, controller.current[channel][axis]);
                    };
                } else try std.testing.expect(combat.actor_camera == null);
                const frame = combat.spellSceneFrame();
                var count: usize = 0;
                for (case.spawns, 0..) |spawn, i| {
                    if (tick < spawn.at) continue;
                    const clip = for (packet.value.unite_impacts) |clip| {
                        if (clip.id == spawn.animation) break clip;
                    } else unreachable;
                    var left = tick - spawn.at + 1;
                    var texture: ?u16 = null;
                    for (clip.frames) |entry| {
                        if (left < entry.ticks) {
                            texture = entry.entry;
                            break;
                        }
                        left -= entry.ticks;
                    }
                    if (texture == null) continue;
                    const birth = combat.party_strikes[case.actor].?.impact_births[i].?;
                    try std.testing.expectEqualDeep(spawn.position_q12, birth.position_q12);
                    try std.testing.expectEqualDeep(spawn.center, birth.center);
                    try std.testing.expectEqual(texture, frame.commands[count].texture);
                    try std.testing.expectEqual(battle.spell_scene.Blend.@"opaque", frame.commands[count].blend);
                    count += 1;
                }
                try std.testing.expectEqual(count, frame.count);
                try std.testing.expectEqual(count != 0, combat.hasSourceEffect());
                const white = tick >= timing.impact_tick + (if (case.actor == 2) @as(usize, 0) else 2) and tick < timing.impact_tick + (if (case.actor == 2) @as(usize, 19) else 6);
                const response = combat.spellReaction(combat.partyCount() + case.target);
                try std.testing.expectEqual(white, response != null);
                if (response) |sample| {
                    const expected = for (packet.value.physical_white_poses) |pose| {
                        if (std.mem.eql(u8, pose.id, combat.enemy(case.target).id)) break pose.entry;
                    } else unreachable;
                    try std.testing.expectEqual(expected, sample.entry.?);
                    const actor = battle.layout.actorLayout(combat, combat.partyCount() + case.target);
                    const entry = packet.value.entries[expected];
                    try std.testing.expectEqualDeep(battle.Rect{ .x = entry.x, .y = entry.y, .w = entry.w, .h = entry.h }, actor.sprite.rect);
                }
            }
            checked += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 30), checked);
}

test "Critical Double-Beat combinations keep both damage draws and bind the second camera to the moving target" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const b = try world_battle.load(allocator, world_battle.zon);
    defer b.deinit();
    const c = try world_battle.load(allocator, world_battle.zon_c);
    defer c.deinit();
    const ba = try battle.world_art.load(allocator, @embedFile("../fixtures/world_b_party_art.json"));
    defer ba.deinit();
    const ca = try battle.world_art.load(allocator, @embedFile("../fixtures/world_c_party_art.json"));
    defer ca.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    const Reference = struct { cases: []const struct { region: []const u8, actor: usize, target: usize, critical: bool, repeat_target: usize, repeat_focus_q12: [3]i32 } };
    const reference = try std.json.parseFromSlice(Reference, allocator, @embedFile("../fixtures/physical_impact_vectors.json"), .{ .ignore_unknown_fields = true });
    defer reference.deinit();
    var checked: usize = 0;
    for (reference.value.cases) |case| {
        if (case.actor != 0 or case.target != 0 or case.critical) continue;
        const data = if (std.mem.eql(u8, case.region, "b")) b.value else c.value;
        const art = if (std.mem.eql(u8, case.region, "b")) ba.value else ca.value;
        for (0..4) |mask| {
            var members: [6]battle.Member = undefined;
            var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
            sourceDoubleBeat(&combat, data, art, 0, 0);
            combat.roc_idle_at = 0;
            try combat.attachSpellScenes(&packet.value);
            const timing = combat.partyAttackTiming(0).?;
            const first = mask & 1 != 0;
            const second = mask & 2 != 0;
            const values = [_]u15{ 51, if (first) 0 else 51, 51, 51, if (second) 0 else 51, 51 };
            var draws = rules.Draws{ .values = &values };
            const amount = rules.physicalDamage(combat.stats(0).attack, combat.stats(6).defense, 51, false);
            for (1..timing.return_tick + timing.release_tick + 1) |tick| {
                try combat.tickReplay(.{}, &draws);
                const one: u16 = @intCast(if (tick >= timing.impact_tick) amount * @as(u32, if (first) 3 else 1) else 0);
                const two: u16 = @intCast(if (tick >= timing.return_tick + timing.impact_tick) amount * @as(u32, if (second) 3 else 1) else 0);
                try std.testing.expectEqual(@as(u16, 20000) - one - (if (case.repeat_target == 0) two else 0), combat.enemy_hp[0]);
                if (case.repeat_target != 0) try std.testing.expectEqual(@as(u16, 20000) - two, combat.enemy_hp[case.repeat_target]);
                if (tick == timing.return_tick and second) try std.testing.expectEqualDeep(case.repeat_focus_q12, combat.actor_camera.?.target[0]);
            }
            try std.testing.expectEqual(@as(usize, 6), draws.cursor);
            checked += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 8), checked);
}

test "Critical Killer threshold and lethal Pahn impacts preserve KO locks and rollback a birth" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const data = try world_battle.load(allocator, world_battle.zon_c);
    defer data.deinit();
    const art = try battle.world_art.load(allocator, @embedFile("../fixtures/world_c_party_art.json"));
    defer art.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    for ([_]bool{ false, true }) |killer| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        sourceDoubleBeat(&combat, data.value, art.value, 0, 0);
        combat.characterMut(0).rune = if (killer) combat.content.systems.?.runeIndex("killer").? else null;
        try combat.attachSpellScenes(&packet.value);
        const values = [_]u15{ 51, 25 };
        var draws = rules.Draws{ .values = &values };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(killer, combat.party_strikes[0].?.critical);
    }
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    sourceDoubleBeat(&combat, data.value, art.value, 2, 0);
    combat.characterMut(2).rune = null;
    combat.enemy_hp[0] = 1;
    try combat.attachSpellScenes(&packet.value);
    const timing = combat.partyAttackTiming(2).?;
    const launch = [_]u15{ 51, 0 };
    var draws = rules.Draws{ .values = &launch };
    for (1..timing.impact_tick) |_| try combat.tickReplay(.{}, &draws);
    const before = try stateBytes(combat);
    defer allocator.free(before);
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
    const after = try stateBytes(combat);
    defer allocator.free(after);
    try std.testing.expectEqualSlices(u8, before, after);
    try std.testing.expect(combat.party_strikes[2].?.impact_births[0] == null);
    const variance = [_]u15{51};
    draws = .{ .values = &variance };
    const down = timing.impact_tick + timing.target_release_delay;
    const cleanup = down + combat.enemy(0).knockout_ticks.? - 1;
    for (timing.impact_tick..cleanup + 1) |tick| {
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
        try std.testing.expectEqual(tick >= down, combat.enemyInactive(0));
        try std.testing.expectEqual(tick < cleanup, combat.coordinatorLocked(6));
        if (tick < down) try std.testing.expect(battle.world_art.actorSample(art.value, &combat, 6).visible);
    }
    try std.testing.expectEqual(@as(usize, 1), draws.cursor);
}
