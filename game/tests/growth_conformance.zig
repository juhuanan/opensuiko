//! Consumer conformance test for C3 extracted growth tables.
//!
//! Verifies that `growth_content.GrowthTables` feeds directly into the existing
//! `battle_rules` consumer (`Systems.stat_growth`, `Systems.hp_growth`,
//! `Systems.experience`, `battle_rules.statIndex`) without duplicating runtime
//! advancement arithmetic inside the compiler.
const std = @import("std");
const battle_rules = @import("battle_rules");
const growth = @import("growth_content");

test "battle_rules.Systems and statIndex consume growth tables cleanly" {
    try std.testing.expectEqual(@as(usize, 12), battle_rules.statIndex(19, 4));
    try std.testing.expectEqual(@as(usize, 13), battle_rules.statIndex(20, 4));
    try std.testing.expectEqual(@as(usize, 43), battle_rules.statIndex(79, 14));
    try std.testing.expectEqual(@as(usize, 44), battle_rules.statIndex(80, 14));
    try std.testing.expectEqual(@as(usize, 27), battle_rules.statIndex(14, 9));
    try std.testing.expectEqual(@as(usize, 28), battle_rules.statIndex(15, 9));

    var raw_tables: growth.GrowthTables = .{
        .stat_table = @splat(0),
        .hp_table = @splat(0),
        .xp_table = @splat(0),
    };
    raw_tables.stat_table[13] = 384;
    raw_tables.hp_table[13] = 640;
    for (&raw_tables.xp_table, 0..) |*slot, i| slot.* = @intCast(i + 1);
    try raw_tables.validate();

    const spell = [_]battle_rules.Spell{.{
        .id = "spell_1",
        .name = "Fire",
        .kind = .damage,
        .allies = false,
        .group = false,
        .power = 100,
    }};
    const rune = [_]battle_rules.Rune{.{
        .id = "fire",
        .name = "Fire",
        .spell_names = @splat("Fire"),
        .spells = .{ 0, null, null, null },
    }};

    const systems: battle_rules.Systems = .{
        .spells = &spell,
        .runes = &rune,
        .equipment = &.{},
        .magic_thresholds = @splat(.{ 1, 2, 3, 4, 5, 6, 7, 8, 9 }),
        .stat_growth = raw_tables.stat_table,
        .hp_growth = raw_tables.hp_table,
        .experience = raw_tables.xp_table,
        .unite = .{ .name = "Unite", .members = .{ "a", "b" }, .power = 1 },
    };
    try systems.validate();
    try std.testing.expectEqual(@as(u32, 384), systems.stat_growth[battle_rules.statIndex(20, 4)]);
    try std.testing.expectEqual(@as(u32, 640), systems.hp_growth[battle_rules.statIndex(20, 4)]);
    try std.testing.expectEqual(@as(u32, 30), systems.experience[29]);
}
