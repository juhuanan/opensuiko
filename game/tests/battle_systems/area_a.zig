//! Full source A catalogue and status-bearing enemy rounds.
const std = @import("std");
const h = @import("helpers.zig");
const battle = h.battle;
const allocator = std.testing.allocator;

test "all nine Area A formations complete source enemy rounds with poison and Turtle" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const fixture = try h.fixtures.EnemyFixtures.init(arena.allocator());
    const host = try h.hostFixture();
    defer host.deinit();
    var cases: usize = 0;
    for (fixture.content.encounters, 0..) |encounter, encounter_index| {
        if (!std.mem.startsWith(u8, encounter.id, "area_a_")) continue;
        var has_mosquito = false;
        for (encounter.enemies) |id| has_mosquito = has_mosquito or std.mem.eql(u8, id, "mosquito");
        for (0..3) |variant| {
            var members: [6]battle.Member = undefined;
            var combat = try h.startEnemyBattle(&fixture, host, &members, encounter_index);
            h.defendEnemyRound(&combat, variant == 2);
            const charges = members;
            var values: [16384]u15 = @splat(if (variant == 1) 6554 else 51);
            var draws = h.rules.Draws{ .values = &values };
            for (0..6000) |_| {
                combat.tickReplay(.{}, &draws) catch |err| {
                    std.debug.print("Area A {s} variant={d} tick={d}: {s}\n", .{ encounter.id, variant, combat.camera_ticks, @errorName(err) });
                    return err;
                };
                if (combat.phase != .resolving) break;
            }
            if (combat.phase != .battle_menu or combat.round != 2) std.debug.print("unfinished Area A {s} variant={d} tick={d}\n", .{ encounter.id, variant, combat.camera_ticks });
            try std.testing.expect(combat.phase == .battle_menu and combat.round == 2);
            var poisoned = false;
            for (charges, members) |before, after| {
                poisoned = poisoned or after.status == .poisoned;
                try std.testing.expect(after.hp > 0);
                try std.testing.expectEqualDeep(before.rune_charges, after.rune_charges);
            }
            try std.testing.expectEqual(has_mosquito and variant == 0, poisoned);
            try std.testing.expect(!combat.unite_vm.hasActors() and !combat.hasUniteReturns());
            cases += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 27), cases);
}

test "battle catalogue permits 512 definitions while retaining encounter and combatant bounds" {
    const parsed = try h.fixtures.loadUnitesBattleAlloc(allocator);
    defer parsed.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var entries: [513]battle.Encounter = undefined;
    for (&entries, 0..) |*entry, index| {
        entry.* = parsed.value.encounters[0];
        entry.id = try std.fmt.allocPrint(arena.allocator(), "catalogue_{d}", .{index});
    }
    var content = parsed.value;
    content.encounters = entries[0..512];
    try content.validate();
    content.encounters = &entries;
    try std.testing.expectError(error.InvalidBattleContent, content.validate());
    content.encounters = entries[0..1];
    entries[0].enemies = &.{ "bonbon", "bonbon", "bonbon", "bonbon", "bonbon", "bonbon", "bonbon" };
    try std.testing.expectError(error.InvalidEncounter, content.validate());
}
