//! Standalone Sega Saturn War Battle rules compiler (`WAR.BIN`).
//!
//! Hardware-proven tables in `WAR.BIN` (load base `0x0606E000`, 85,596 B):
//!   - `+0x00DC8` (108 B): 108-Star war character ID roster (exact PS1 twin of `WAR_GARA +0x1BADC`)
//!   - `+0x0183C` (108 B): 108-Star war ability/rank table (exact PS1 twin of `WAR_GARA +0x171A0`)
//!   - `+0x02CAC` (28 B):  war unit matchup / strength matrix (exact PS1 twin of `WAR_GARA +0x1BB48`)
//!   - `+0x02BB8` (9 u32 BE ptrs): 9 canonical scenarios' enemy unit arrays
//!     (unit counts `[5, 5, 5, 5, 3, 3, 5, 5, 6]`, 12 B per unit:
//!      `[0]` unit_type, `[1]` strength, `[4..8]` commander_name_va, `[8]` commander_id)
//!   - `+0x02C4C` (9 u32 BE ptrs): 9 canonical scenarios' phase/script arrays
//!     (lengths `[12, 12, 12, 12, 8, 8, 12, 12, 14]`)
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const saturn_gameplay = @import("saturn_gameplay.zig");
const saturn_release = @import("saturn_release.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const overlay_base: u32 = 0x0606E000;
pub const roster_ids_off: usize = 0x00DC8;
pub const star_abilities_off: usize = 0x0183C;
pub const scenario_units_ptr_off: usize = 0x02BB8;
pub const scenario_phases_ptr_off: usize = 0x02C4C;
pub const matchup_matrix_off: usize = 0x02CAC;

pub const scenario_ids = [9][]const u8{
    "pannu_yakuta",
    "garan",
    "scarleticia_pollen",
    "scarleticia_antidote",
    "teo_before_fire_spear",
    "teo_fire_spear",
    "northern_checkpoint",
    "shasarazade",
    "gregminster",
};

pub const expected_unit_counts = [9]usize{ 5, 5, 5, 5, 3, 3, 5, 5, 6 };
pub const expected_phase_bytes = [9]usize{ 12, 12, 12, 12, 8, 8, 12, 12, 14 };

pub const EnemyUnit = struct {
    unit_type: u8,
    strength: u8,
    commander_id: u8,
    commander_name_jp: []const u8,
};

pub const WarScenarioRule = struct {
    index: u8,
    id: []const u8,
    enemy_units: []const EnemyUnit,
    phase_bytes: []const u16,
};

pub const WarRulesSummary = struct {
    stars: usize,
    scenarios: usize,
    total_enemy_units: usize,
};

fn vaOff(len: usize, va: u32) !usize {
    if (va < overlay_base) return error.InvalidWarPointer;
    const off: usize = @intCast(va - overlay_base);
    if (off >= len) return error.InvalidWarPointer;
    return off;
}

pub fn exportAll(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) !WarRulesSummary {
    const war = try saturn_release.readFile(io, allocator, image, iso_entries, "WAR.BIN");
    defer allocator.free(war);
    if (war.len < matchup_matrix_off + 28) return error.WarBinaryTooShort;

    var star_ids: [108]u8 = undefined;
    @memcpy(&star_ids, war[roster_ids_off..][0..108]);
    var star_abilities: [108]u8 = undefined;
    @memcpy(&star_abilities, war[star_abilities_off..][0..108]);
    var matchup_matrix: [28]u8 = undefined;
    @memcpy(&matchup_matrix, war[matchup_matrix_off..][0..28]);

    var scenarios_out: [9]WarScenarioRule = undefined;
    var total_units: usize = 0;

    for (0..9) |si| {
        const units_va = std.mem.readInt(u32, war[scenario_units_ptr_off + si * 4 ..][0..4], .big);
        const phases_va = std.mem.readInt(u32, war[scenario_phases_ptr_off + si * 4 ..][0..4], .big);
        const u_off = try vaOff(war.len, units_va);
        const p_off = try vaOff(war.len, phases_va);

        const u_cnt = expected_unit_counts[si];
        if (u_off + u_cnt * 12 > war.len) return error.WarScenarioTruncated;
        const units = try allocator.alloc(EnemyUnit, u_cnt);
        for (0..u_cnt) |ui| {
            const rec = war[u_off + ui * 12 ..][0..12];
            const name_va = std.mem.readInt(u32, rec[4..8], .big);
            const name_off = try vaOff(war.len, name_va);
            const name_jp = try saturn_gameplay.decodeSaturnDirectU16Name(allocator, war[name_off..@min(war.len, name_off + 32)]);
            units[ui] = .{
                .unit_type = rec[0],
                .strength = rec[1],
                .commander_id = rec[8],
                .commander_name_jp = name_jp,
            };
        }
        total_units += u_cnt;

        const p_len = expected_phase_bytes[si];
        if (p_off + p_len > war.len) return error.WarScenarioTruncated;
        const phases = try allocator.alloc(u16, p_len);
        for (war[p_off..][0..p_len], phases) |b, *dst| dst.* = b;

        scenarios_out[si] = .{
            .index = @intCast(si),
            .id = scenario_ids[si],
            .enemy_units = units,
            .phase_bytes = phases,
        };
    }

    const bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-war-rules/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .source_file = "WAR.BIN",
        .star_character_ids = star_ids,
        .star_abilities = star_abilities,
        .matchup_matrix = matchup_matrix,
        .scenarios = scenarios_out,
    });
    defer allocator.free(bytes);
    try out_dir.writeFile(io, .{ .sub_path = "war_rules.zon", .data = bytes });

    return .{
        .stars = 108,
        .scenarios = 9,
        .total_enemy_units = total_units,
    };
}

test "war scenario unit counts sum to 42 enemy units across all 9 battles" {
    var total: usize = 0;
    for (expected_unit_counts) |c| total += c;
    try std.testing.expectEqual(@as(usize, 42), total);
    try std.testing.expectEqualStrings("pannu_yakuta", scenario_ids[0]);
    try std.testing.expectEqualStrings("gregminster", scenario_ids[8]);
}
