const std = @import("std");
const battle = @import("battle");
const field = @import("field");
const allocator = std.testing.allocator;

test "scene experience keeps ten-point floor wrap cap and party growth draw order" {
    const parsed = try @import("battle_fixtures.zig").loadBattle("blacksmith_battle.zon", allocator);
    defer parsed.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(parsed.value, rules.value, &members, 17);
    for (@as([6]u32, .{ 999, 995, 9, 0, 999, 999 }), 0..) |value, member| state.characterMut(member).experience = value;
    state.characterMut(0).level = 5;
    state.characterMut(1).level = 98;
    state.characterMut(4).level = 99;
    state.characterMut(5).level = 99;
    var draws = state;
    for (0..14) |_| _ = draws.roll();
    try state.sceneExperience(true);
    try std.testing.expectEqualSlices(u32, &.{ 9, 5, 19, 10, 9, 9 }, &state.activeCharacters().experience);
    try std.testing.expectEqual(@as(u8, 6), state.characterAt(0).level);
    try std.testing.expectEqual(@as(u8, 99), state.characterAt(1).level);
    try std.testing.expectEqualDeep(draws.random, state.random);
    const levels = state.activeCharacters().levels;
    try state.sceneExperience(false);
    try std.testing.expectEqualSlices(u32, &.{ 0, 0, 9, 0, 0, 0 }, &state.activeCharacters().experience);
    try std.testing.expectEqualDeep(levels, state.activeCharacters().levels);
    try std.testing.expectEqualDeep(draws.random, state.random);
}

test "Hazy and Killer agree with static source probability vectors" {
    const Vectors = struct { hits: []const [5]u16, critical: []const [5]u16 };
    const vectors = try @import("zon_load").parseFromSlice(Vectors, allocator, @embedFile("fixtures/synthetic/passive_offense.zon"), .{});
    defer vectors.deinit();
    for (vectors.value.hits) |row| try std.testing.expectEqual(row[4] != 0, battle.hitsWithAccuracyPenalty(row[0], row[1], @intCast(row[3]), row[2] != 0));
    for (vectors.value.critical) |row| try std.testing.expectEqual(row[4] != 0, battle.critical(row[0], row[1], row[2] != 0, @intCast(row[3])));
}

test "three source encounters load and trial state starts independently" {
    const content = try @import("battle_fixtures.zig").loadBattle("battle_trial.zon", allocator);
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [2]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, 17);
    try std.testing.expectEqual(@as(usize, 3), content.value.encounters.len);
    try std.testing.expectEqual(@as(usize, 1), state.enemyCount());
    try std.testing.expectEqual(@as(u16, 100), state.hp(0));
    try std.testing.expectEqual(@as(usize, 2), members[0].inventory.count());
    state.tick(.{ .confirm = true });
    try std.testing.expectEqual(.command, state.phase);
}

test "combat arithmetic agrees with original damage, hit and priority instructions" {
    const Damage = struct { attack: u16, defense: u16, roll: u15, defending: bool, damage: u32 };
    const Accuracy = struct { skill: u16, target_skill: u16, roll: u15, hit: bool };
    const Speed = struct { speeds: [3]u16, rolls: [3]u15, chosen: usize };
    const Vectors = struct { damage: []Damage, accuracy: []Accuracy, speed: []Speed };
    const vectors = try @import("zon_load").parseFromSlice(Vectors, allocator, @embedFile("fixtures/synthetic/battle_math.zon"), .{});
    defer vectors.deinit();
    for (vectors.value.damage) |row| try std.testing.expectEqual(row.damage, battle.physicalDamage(row.attack, row.defense, row.roll, row.defending));
    for (vectors.value.accuracy) |row| try std.testing.expectEqual(row.hit, battle.hits(row.skill, row.target_skill, row.roll));
    for (vectors.value.speed) |row| {
        var best = battle.priority(row.speeds[0], row.rolls[0]);
        var chosen: usize = 0;
        for (1..3) |index| {
            const value = battle.priority(row.speeds[index], row.rolls[index]);
            if (value > best) {
                best = value;
                chosen = index;
            }
        }
        try std.testing.expectEqual(row.chosen, chosen);
    }
}

test "physical weapon weakness and rune pieces apply before critical damage" {
    const content = try @import("battle_fixtures.zig").loadBattle("journey_battle.zon", allocator);
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, 17);
    const party = try allocator.dupe(battle.Profile, content.value.party);
    defer allocator.free(party);
    const enemies = try allocator.dupe(battle.Profile, content.value.enemies);
    defer allocator.free(enemies);
    state.content.party = party;
    state.content.enemies = enemies;
    const target_name = state.enemy(0).id;
    const enemy = for (enemies) |*value| {
        if (std.mem.eql(u8, value.id, target_name)) break value;
    } else return error.MissingEnemy;
    enemy.stats.defense = 50;
    enemy.stats.attack = 100;
    enemy.affinities = .{ .fire = .weak, .earth = .weak };
    state.characterMut(0).stats.attack = 100;
    state.characterMut(0).stats.defense = 50;
    state.characterMut(0).loadout = .{};
    party[0].weapon.?.element = .fire;
    state.content.schema = "suikoden-battle-trial/31";
    try std.testing.expectError(error.UnsupportedBattleSchema, state.content.validate());
    state.content.schema = battle.current_schema;
    try state.content.validate();
    enemy.affinities = null;
    try std.testing.expectError(error.MissingElementalAffinities, state.content.validate());
    enemy.affinities = .{ .fire = .weak, .earth = .weak };
    const target = state.partyCount();
    try std.testing.expectEqual(@as(u32, 82), state.resolvePhysicalDamage(0, target, 0, false));
    state.characterMut(0).extra = .{ .member_id = state.progress.party.at(0).id, .weapon_element = .fire, .weapon_fragments = .{ 3, 0, 0, 0, 0 } };
    try std.testing.expectEqual(@as(u32, 94), state.resolvePhysicalDamage(0, target, 0, false));
    state.characterMut(0).extra = .{ .member_id = state.progress.party.at(0).id, .weapon_element = .wind, .weapon_fragments = .{ 0, 0, 3, 0, 0 } };
    try std.testing.expectEqual(@as(u32, 94), state.resolvePhysicalDamage(0, target, 0, false));
    state.characterMut(0).extra = .{ .member_id = state.progress.party.at(0).id, .weapon_element = .earth, .weapon_fragments = .{ 0, 0, 0, 0, 9 } };
    try std.testing.expectEqual(@as(u32, 55), state.resolvePhysicalDamage(0, target, 0, false));
    enemy.affinities.?.wind = .weak;
    try std.testing.expectEqual(@as(u32, 82), state.resolvePhysicalDamage(0, target, 0, false));
    state.characterMut(0).extra = .{ .member_id = state.progress.party.at(0).id, .weapon_element = .water, .weapon_fragments = .{ 0, 9, 0, 0, 0 } };
    try std.testing.expectEqual(@as(u32, 55), state.resolvePhysicalDamage(0, target, 0, false));
    try std.testing.expectEqual(@as(u32, 27), state.resolvePhysicalDamage(target, 0, 0, true));
    state.characterMut(0).extra = .{ .member_id = state.progress.party.at(0).id, .weapon_element = .fire, .weapon_fragments = .{ 3, 0, 0, 0, 0 } };
    var draws = battle.systems.Draws{ .values = &.{ 0, 99, 0 } };
    state.replay_draws = &draws;
    state.beginAttack(0, 0, false, null);
    try std.testing.expectEqual(@as(u32, 94), state.active.?.amount);
    try std.testing.expectEqual(@as(usize, 3), draws.cursor);
    party[0].weapon.?.element = null;
    state.characterMut(0).extra = .{ .member_id = "" };
    try std.testing.expectEqual(@as(u32, 55), state.resolvePhysicalDamage(0, target, 0, false));
}
