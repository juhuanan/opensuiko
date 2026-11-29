//! Native growth and progression table extractor (C3): ports data extraction from
//! `kit/tools/growth_rules.py` and `kit/tools/exp_award.py`.
//!
//! Does NOT duplicate runtime level advancement logic (`character.Rules.levelUp`);
//! instead validates the defining instruction encodings and extracts the tables into
//! typed `content.growth.GrowthTables`.
const std = @import("std");
const catalog = @import("catalog.zig");
const content = @import("growth_content");
const items = @import("items.zig");
const zon = @import("zon_fmt.zig");

const main_base = items.main_base;
const slus_base = catalog.slus_base;

pub const xp_table_va: u32 = 0x8016BDC8;
pub const xp_table_lo_va: u32 = 0x8016BD90;
pub const hp_table_va: u32 = 0x8016BE08;
pub const stat_table_va: u32 = 0x8016BEC8;

pub const boot_seed_src_va: u32 = 0x80042FE0;
pub const boot_seed_len: usize = 0x1D60;

const WordPin = struct { va: u32, word: u32 };

const main_word_pins = [_]WordPin{
    .{ .va = 0x800C4A38, .word = 0x28821AF4 }, // slti v0,a0,0x1AF4 (0x294 + 78*0x50)
    .{ .va = 0x800E9CEC, .word = 0x9262000D }, // lbu v0,0x0D(s3)
    .{ .va = 0x800E9CF4, .word = 0x2C420063 }, // sltiu v0,v0,0x63 (max_level = 99)
    .{ .va = 0x800E9D18, .word = 0xA262000D }, // sb v0,0x0D(s3)
    .{ .va = 0x800E9D00, .word = 0x3C168017 }, // lui s6,0x8017
    .{ .va = 0x800E9D04, .word = 0x26D6BEC8 }, // addiu s6,s6,-0x4138 -> 0x8016BEC8
    .{ .va = 0x800E9E04, .word = 0x2463BE08 }, // addiu v1,v1,-0x41F8 -> 0x8016BE08
    .{ .va = 0x800E9D8C, .word = 0x28420100 }, // slti v0,v0,0x100 (0xFF saturation)
    .{ .va = 0x800E89D4, .word = 0x286303E8 }, // slti v1,v1,0x3E8 (1000 EXP/level)
    .{ .va = 0x800E8A04, .word = 0x2442FC18 }, // addiu v0,v0,-0x3E8
    .{ .va = 0x800E8A20, .word = 0x0C03A731 }, // jal 0x800E9CC4 (level_up)
    .{ .va = 0x800E9C28, .word = 0x28A20009 }, // slti v0,a1,9
    .{ .va = 0x800E9C30, .word = 0x28820014 }, // slti v0,a0,20
    .{ .va = 0x800E9C34, .word = 0x28A2000B }, // slti v0,a1,11
    .{ .va = 0x800E9C3C, .word = 0x2882000F }, // slti v0,a0,15
    .{ .va = 0x800E9C48, .word = 0x2882003C }, // slti v0,a0,60
    .{ .va = 0x800E9C78, .word = 0x28820050 }, // slti v0,a0,80
    .{ .va = 0x800E9DBC, .word = 0x2AA20014 }, // HP band < 20
    .{ .va = 0x800E9DD0, .word = 0x2AA2003C }, // HP band < 60
    .{ .va = 0x800E9764, .word = 0x3C118017 }, // XP table lui
    .{ .va = 0x800E9768, .word = 0x2631BDC8 }, // XP table 0x8016BDC8
    .{ .va = 0x800E98D4, .word = 0x28420005 }, // min_award = 5
    .{ .va = 0x800E98F0, .word = 0x34020016 }, // Fortune rune = 0x16
};

pub fn compile(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog.CatalogEntry) !content.GrowthTables {
    const main_body = try items.mainBody(io, allocator, image);
    const slus = try catalog.loadSlus(io, allocator, image, entries);
    return compileFromImages(main_body, slus.body);
}

pub fn compileFromImages(main_body: []const u8, slus_body: []const u8) !content.GrowthTables {
    for (main_word_pins) |pin| {
        const got = try catalog.vword(main_body, main_base, pin.va);
        if (got != pin.word) return error.GrowthInstructionMismatch;
    }

    // Verify SLUS boot seed copy source/destination/length and initial party seed.
    const slus_src_lo = try catalog.vword(slus_body, slus_base, 0x80017554);
    const slus_len = try catalog.vword(slus_body, slus_base, 0x80017564);
    if ((slus_src_lo & 0xFFFF) != 0x2FE0 or (slus_len & 0xFFFF) != boot_seed_len) {
        return error.BootSeedChanged;
    }
    const boot_off = try catalog.toOffset(slus_base, boot_seed_src_va, slus_body.len);
    if (boot_off + boot_seed_len > slus_body.len) return error.SourceShort;
    if (slus_body[boot_off + 0x08] != 8) return error.BootSeedPartyChanged;

    var stat_table: [content.table_entries]u32 = undefined;
    var hp_table: [content.table_entries]u32 = undefined;
    var xp_table: [content.xp_entries]u32 = undefined;

    for (0..content.table_entries) |i| {
        const idx: u32 = @intCast(i);
        stat_table[i] = try catalog.vword(main_body, main_base, stat_table_va + 4 * idx);
        hp_table[i] = try catalog.vword(main_body, main_base, hp_table_va + 4 * idx);
    }
    for (0..content.xp_entries) |i| {
        const idx: u32 = @intCast(i);
        xp_table[i] = try catalog.vword(main_body, main_base, xp_table_lo_va + 4 * idx);
    }

    const tables: content.GrowthTables = .{
        .stat_table = stat_table,
        .hp_table = hp_table,
        .xp_table = xp_table,
    };
    try tables.validate();
    return tables;
}

pub fn emitGrowthZon(allocator: std.mem.Allocator, tables: content.GrowthTables) ![]const u8 {
    return zon.stringifyAlloc(allocator, .{
        .schema = tables.schema,
        .exp_per_level = tables.exp_per_level,
        .max_level = tables.max_level,
        .stat_rand_bits = tables.stat_rand_bits,
        .hp_rand_bits = tables.hp_rand_bits,
        .stat_table_va = "0x8016bec8",
        .hp_table_va = "0x8016be08",
        .stat_table = tables.stat_table,
        .hp_table = tables.hp_table,
        .stat_tier_bands = .{
            .@"rate<9" = [2]u8{ tables.stat_band_lt9.first, tables.stat_band_lt9.second },
            .@"9..10" = [2]u8{ tables.stat_band_9_10.first, tables.stat_band_9_10.second },
            .@"11..13" = [2]u8{ tables.stat_band_11_13.first, tables.stat_band_11_13.second },
            .@"rate==14" = [2]u8{ tables.stat_band_14.first, tables.stat_band_14.second },
        },
        .hp_tier_bands = [2]u8{ tables.hp_band.first, tables.hp_band.second },
    });
}

pub fn emitExpAwardZon(allocator: std.mem.Allocator, tables: content.GrowthTables) ![]const u8 {
    return zon.stringifyAlloc(allocator, .{
        .xp_table_base = "0x8016bdc8",
        .dl_range = [2]i32{ content.xp_diff_min, content.xp_diff_max },
        .entries = tables.xp_table,
        .min_award = tables.min_battle_award,
        .double_class = tables.fortune_rune_id,
    });
}

test "growth tables validation rejects non-monotone XP table" {
    var tables = content.GrowthTables{
        .stat_table = @splat(256),
        .hp_table = @splat(512),
        .xp_table = @splat(10),
    };
    tables.xp_table[1] = 5;
    try std.testing.expectError(error.NonMonotoneXpTable, tables.validate());
}
