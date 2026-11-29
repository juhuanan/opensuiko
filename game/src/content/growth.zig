//! Typed growth and experience progression tables (C3).
//!
//! Extracted from MAIN.EXE (`stat_table`, `hp_table`, `xp_table`) and SLUS_002.92
//! boot-seed constants. Runtime level advancement stays in `character.zig` and
//! `battle_rules.zig`, which consume these extracted tables.
const std = @import("std");

pub const table_entries: usize = 48; // 16 growth classes x 3 level bands
pub const xp_entries: usize = 30; // level difference -14..+15
pub const xp_diff_min: i8 = -14;
pub const xp_diff_max: i8 = 15;

pub const exp_per_level: u16 = 1000;
pub const max_level: u8 = 99;
pub const stat_rand_bits: u4 = 8;
pub const hp_rand_bits: u4 = 9;
pub const min_battle_award: u32 = 5;
pub const fortune_rune_id: u8 = 0x16;

pub const LevelBand = struct {
    first: u8,
    second: u8,
};

pub const GrowthTables = struct {
    pub const schema_id = "suikoden-growth-tables/1";

    schema: []const u8 = schema_id,
    stat_table: [table_entries]u32,
    hp_table: [table_entries]u32,
    xp_table: [xp_entries]u32,
    stat_band_lt9: LevelBand = .{ .first = 20, .second = 60 },
    stat_band_9_10: LevelBand = .{ .first = 15, .second = 60 },
    stat_band_11_13: LevelBand = .{ .first = 20, .second = 60 },
    stat_band_14: LevelBand = .{ .first = 60, .second = 80 },
    hp_band: LevelBand = .{ .first = 20, .second = 60 },
    exp_per_level: u16 = exp_per_level,
    max_level: u8 = max_level,
    stat_rand_bits: u4 = stat_rand_bits,
    hp_rand_bits: u4 = hp_rand_bits,
    min_battle_award: u32 = min_battle_award,
    fortune_rune_id: u8 = fortune_rune_id,

    pub fn validate(self: GrowthTables) !void {
        if (!std.mem.eql(u8, self.schema, schema_id)) return error.UnsupportedGrowthSchema;
        if (self.exp_per_level != 1000 or self.max_level != 99) return error.InvalidGrowthConstants;
        if (self.stat_rand_bits != 8 or self.hp_rand_bits != 9) return error.InvalidGrowthConstants;
        for (self.stat_table ++ self.hp_table) |v| {
            if (v > 32768) return error.InvalidGrowthEntry;
        }
        for (self.xp_table, 0..) |v, i| {
            if (v == 0 or v > 1_000_000) return error.InvalidXpEntry;
            if (i > 0 and v < self.xp_table[i - 1]) return error.NonMonotoneXpTable;
        }
    }
};
