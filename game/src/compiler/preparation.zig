//! Native weapon, equipment and rune preparation compiler (C4): ports `kit/tools/preparation.py`.
//!
//! Resolves character resource headers from `DATA/04_PLAY/*.BIN`, weapon curves/names/
//! upgrade costs/elements/ranges from `MAIN.EXE`, equipment eligibility across all 78x58
//! combinations, and rune eligibility across all 78x29 bindings.
const std = @import("std");
const catalog = @import("catalog.zig");
const characters = @import("characters.zig");
const char_content = @import("character_content");
const content = @import("preparation_content");
const item_tables = @import("item_tables.zig");
const items = @import("items.zig");
const ps1 = @import("ps1_release.zig");
const zon = @import("zon_fmt.zig");

const main_base = items.main_base;

const rune_mapping_table_va: u32 = 0x8016B080;
const rune_pointer_table_va: u32 = 0x8016A0E0;
const item_ptr_table_va: u32 = item_tables.item_ptr_table;

pub const Error = error{
    MissingResourceHeader,
    ResourceIdentityMismatch,
    UnboundWeaponName,
    UnsupportedWeaponRange,
    UnsupportedWeaponElement,
    RuneRestrictedCheckChanged,
    OutOfMemory,
};

/// `preparation.compatible`: checks flags & 0xF00 class restriction against header[10]
/// (for character_type < 4) and kind & header[11] mask.
pub fn compatible(header: [32]u8, flags: u16, kind: u8) bool {
    const restriction = flags & 0x0F00;
    const character_type = header[10];
    if (restriction != 0 and character_type < 4) {
        const type_bits = [4]u16{ 0x0100, 0x0200, 0x0800, 0x0400 };
        if ((restriction & type_bits[character_type]) == 0) return false;
    }
    return (kind & header[11]) != 0;
}

pub fn weaponElement(code: u8) content.WeaponElement {
    return switch (code) {
        1 => .fire,
        2 => .water,
        3 => .earth,
        4 => .lightning,
        5 => .wind,
        else => .none,
    };
}

pub fn weaponRange(code: u8) !content.WeaponRange {
    return switch (code) {
        1 => .short,
        2 => .long,
        3 => .medium,
        else => error.UnsupportedWeaponRange,
    };
}

pub fn compile(
    allocator: std.mem.Allocator,
    main_body: []const u8,
    roster: char_content.RosterTemplates,
    tables: item_tables.Output,
    play_resources: []const catalog.PlayResource,
) !content.PreparationData {
    return compileForLayout(allocator, main_body, roster, tables, play_resources, .reference);
}

pub fn compileForLayout(
    allocator: std.mem.Allocator,
    main_body: []const u8,
    roster: char_content.RosterTemplates,
    tables: item_tables.Output,
    play_resources: []const catalog.PlayResource,
    layout: ps1.MainLayout,
) !content.PreparationData {
    // Verify the source instruction words for rune restriction check (0x800D8E68).
    const restriction_word = try catalog.vword(main_body, main_base, layout.shopCode(0x800D8E68));
    if ((restriction_word & 0xFFFF) != 0x8000) return error.RuneRestrictedCheckChanged;

    var res_by_cid = std.AutoHashMap(u32, catalog.PlayResource).init(allocator);
    defer res_by_cid.deinit();
    for (play_resources) |res| {
        try res_by_cid.put(res.character_id, res);
    }

    const resources = try allocator.alloc(content.CharacterResourceHeader, roster.templates.len);
    const weapons = try allocator.alloc(content.CharacterWeapon, roster.templates.len);

    for (roster.templates, 0..) |tpl, i| {
        const res = res_by_cid.get(tpl.id) orelse return error.MissingResourceHeader;
        if (res.header[0] != tpl.id) return error.ResourceIdentityMismatch;
        const stable = try items.stableId(allocator, tpl.name.?);

        var allowed_runes: [8]u8 = undefined;
        @memcpy(&allowed_runes, res.header[12..20]);
        resources[i] = .{
            .character_id = tpl.id,
            .id = stable,
            .sprite_file = res.sprite_file,
            .resource_sha256 = res.sha256,
            .header_sha256 = catalog.sha256Hex(&res.header),
            .character_type = res.header[10],
            .equipment_kind_mask = res.header[11],
            .allowed_restricted_runes = allowed_runes,
        };

        const weapon_ptr = try catalog.vword(main_body, main_base, layout.data(item_tables.weapon_blacksmith_ptr_va) + 4 * @as(u32, tpl.weapon_id));
        const weapon_off = try catalog.toOffset(main_base, weapon_ptr, main_body.len);
        if (weapon_off + 0x58 > main_body.len) return error.SourceShort;
        const first = main_body[weapon_off + 0x15];
        const second = main_body[weapon_off + 0x31];

        var tier_names: [3][]const u8 = undefined;
        for ([3]u32{ 0, 0x1C, 0x38 }, 0..) |sub_off, t| {
            const addr = weapon_ptr + sub_off;
            const decoded = if (try catalog.nameAt(allocator, main_body, main_base, addr, 0x1C)) |nm|
                try std.mem.replaceOwned(u8, allocator, nm, "&", "\u{e054}")
            else blk: {
                const raw_lit = (try catalog.literalAt(allocator, main_body, main_base, addr, 0x15)) orelse return error.UnboundWeaponName;
                const with_5b = try std.mem.replaceOwned(u8, allocator, raw_lit, "\\x5b", "\u{e05b}");
                break :blk try std.mem.replaceOwned(u8, allocator, with_5b, "&", "\u{e054}");
            };
            tier_names[t] = decoded;
        }

        const curve = main_body[weapon_off + 0x54];
        const elem_code = main_body[weapon_off + 0x55];
        const range_code = main_body[weapon_off + 0x56];
        const range_val = try weaponRange(range_code);

        var level_names: [16][]const u8 = undefined;
        var level_powers: [16]u16 = undefined;
        for (0..16) |idx| {
            const level: u8 = @intCast(idx + 1);
            const tier_idx: usize = if (level < first) 0 else if (level < second) 1 else 2;
            level_names[idx] = tier_names[tier_idx];
            level_powers[idx] = try catalog.vhalf(main_body, main_base, layout.data(item_tables.sharpen_bonus_va) + 32 * @as(u32, curve) + 2 * @as(u32, @intCast(idx)));
        }

        const initial_power = level_powers[tpl.weapon_level - 1];
        var deltas: [16]i32 = undefined;
        for (level_powers, 0..) |pwr, idx| {
            deltas[idx] = @as(i32, pwr) - @as(i32, initial_power);
        }

        weapons[i] = .{
            .id = tpl.id,
            .stable_id = stable,
            .name = tpl.name.?,
            .weapon_id = tpl.weapon_id,
            .initial_level = tpl.weapon_level,
            .initial_power = initial_power,
            .family = curve,
            .range = range_code,
            .range_name = range_val,
            .element_code = elem_code,
            .element = weaponElement(elem_code),
            .names = level_names,
            .powers = level_powers,
            .deltas = deltas,
            .upgrade_costs = tables.tables.upgrade_costs,
            .source_element_type = tpl.element_type,
            .source_fragment_counts = tpl.element_coefficients,
        };
    }

    // Disambiguate duplicate item stable IDs identically to generate_item_ledger / export_party_session_catalogue.
    var name_counts = std.StringHashMap(u16).init(allocator);
    defer name_counts.deinit();
    for (tables.tables.items) |it| {
        const sid = try items.stableId(allocator, it.name);
        const entry = try name_counts.getOrPut(sid);
        if (!entry.found_existing) entry.value_ptr.* = 0;
        entry.value_ptr.* += 1;
    }

    var eq_list: std.ArrayList(content.EquipmentCompatibility) = .empty;
    for (tables.tables.items) |it| {
        const cat = it.equipment_category orelse continue;
        const base_sid = try items.stableId(allocator, it.name);
        const sid = if (name_counts.get(base_sid).? > 1)
            try std.fmt.allocPrint(allocator, "{s}__source_{d}", .{ base_sid, it.id })
        else
            base_sid;

        var allowed: std.ArrayList([]const u8) = .empty;
        for (roster.templates, resources) |tpl, res| {
            const play = res_by_cid.get(tpl.id).?;
            if (compatible(play.header, it.flags, it.equipment_type_mask)) {
                try allowed.append(allocator, res.id);
            }
        }
        try eq_list.append(allocator, .{
            .id = sid,
            .source_item_id = it.id,
            .name = it.name,
            .category = cat,
            .bonuses = it.bonuses,
            .allowed_members = try allowed.toOwnedSlice(allocator),
        });
    }

    var rune_list: std.ArrayList(content.RuneCompatibility) = .empty;
    for (1..30) |row_idx| {
        const map_va = layout.data(rune_mapping_table_va) + 4 * @as(u32, @intCast(row_idx));
        const rune_id = try catalog.vhalf(main_body, main_base, map_va);
        const crystal_id = try catalog.vhalf(main_body, main_base, map_va + 2);
        const rune_ptr = try catalog.vword(main_body, main_base, layout.data(rune_pointer_table_va) + 4 * @as(u32, rune_id));
        const item_ptr = try catalog.vword(main_body, main_base, layout.data(item_ptr_table_va) + 4 * @as(u32, crystal_id));
        const name = (try catalog.nameAt(allocator, main_body, main_base, item_ptr, 24)) orelse return error.NameNotText;
        const restricted = ((try catalog.vhalf(main_body, main_base, rune_ptr + 22)) & 0x8000) != 0;
        var allowed: std.ArrayList([]const u8) = .empty;
        for (resources) |res| {
            const ok = !restricted or std.mem.indexOfScalar(u8, &res.allowed_restricted_runes, @intCast(rune_id)) != null;
            if (ok) try allowed.append(allocator, res.id);
        }
        try rune_list.append(allocator, .{
            .rune = rune_id,
            .crystal = crystal_id,
            .id = try items.stableId(allocator, name),
            .name = name,
            .price = try catalog.vword(main_body, main_base, item_ptr + 24),
            .restricted = restricted,
            .allowed_members = try allowed.toOwnedSlice(allocator),
        });
    }

    const data = content.PreparationData{
        .resources = resources,
        .weapons = weapons,
        .equipment = try eq_list.toOwnedSlice(allocator),
        .runes = try rune_list.toOwnedSlice(allocator),
    };
    try data.validate();
    return data;
}

/// Emit character weapon progression as ZON (`suikoden-character-weapons/1`).
pub fn emitCharacterWeaponsZon(allocator: std.mem.Allocator, data: content.PreparationData) ![]const u8 {
    const CharRow = struct {
        id: u32,
        name: []const u8,
        weapon_id: u8,
        initial_level: u8,
        initial_power: u16,
        family: u8,
        range: u8,
        range_name: content.WeaponRange,
        element: u8,
        names: [16][]const u8,
        powers: [16]u16,
        deltas: [16]i32,
        upgrade_costs: [16]u32,
        source_initial: struct {
            element_type: u8,
            fragment_counts: [5]u8,
        },
    };
    const char_rows = try allocator.alloc(CharRow, data.weapons.len);
    var referenced: [80]bool = @splat(false);
    var ref_count: usize = 0;
    var distinct_names = std.StringHashMap(void).init(allocator);
    defer distinct_names.deinit();
    for (data.weapons, char_rows) |ch, *dst| {
        if (ch.weapon_id < referenced.len and !referenced[ch.weapon_id]) {
            referenced[ch.weapon_id] = true;
            ref_count += 1;
        }
        try distinct_names.put(ch.name, {});
        dst.* = .{
            .id = ch.id,
            .name = ch.name,
            .weapon_id = ch.weapon_id,
            .initial_level = ch.initial_level,
            .initial_power = ch.initial_power,
            .family = ch.family,
            .range = ch.range,
            .range_name = ch.range_name,
            .element = ch.element_code,
            .names = ch.names,
            .powers = ch.powers,
            .deltas = ch.deltas,
            .upgrade_costs = ch.upgrade_costs,
            .source_initial = .{
                .element_type = ch.source_element_type,
                .fragment_counts = ch.source_fragment_counts,
            },
        };
    }
    var unbound: std.ArrayList(u8) = .empty;
    for (1..80) |wid| {
        if (!referenced[wid]) try unbound.append(allocator, @intCast(wid));
    }
    return zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-character-weapons/1",
        .pack = "character_weapons",
        .version = "character_weapons.1",
        .fields = .{
            .names = "16 level names from the source tier rule (thresholds at record +0x15/+0x31)",
            .powers = "16 u16 source attack values; the row is the weapon record byte +0x54",
            .deltas = "powers[i] - powers[initial_level-1]; the port's authored-ATK policy uses this delta",
            .upgrade_costs = "16 u32 at 0x8016AF2C; index = current level, value = price of the next level",
        },
        .characters = char_rows,
        .unbound_weapon_ids = try unbound.toOwnedSlice(allocator),
        .counts = .{
            .characters = data.weapons.len,
            .weapon_ids_referenced = ref_count,
            .distinct_names = distinct_names.count(),
        },
    });
}

test "compatible matches preparation restriction bitmask table" {
    var hdr: [32]u8 = @splat(0);
    hdr[10] = 0; // type 0 -> requires 0x100 if restricted
    hdr[11] = 0x01; // kind bit 0
    try std.testing.expect(compatible(hdr, 0x0180, 0x01));
    try std.testing.expect(!compatible(hdr, 0x0280, 0x01));
    try std.testing.expect(!compatible(hdr, 0x0180, 0x02));
    // Character type >= 4 bypasses restriction bitmask but still checks kind.
    hdr[10] = 4;
    try std.testing.expect(compatible(hdr, 0x0280, 0x01));
    try std.testing.expect(!compatible(hdr, 0x0280, 0x02));
}
