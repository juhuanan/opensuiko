//! Native party session source catalogue compiler (C6): ports
//! `kit/tools/export_party_session_catalogue.py`.
//!
//! The standalone output retains source facts and provenance. The package uses
//! the runtime projection of these same records.
const std = @import("std");
const catalog = @import("catalog.zig");
const characters = @import("characters.zig");
const char_content = @import("character_content");
const item_tables = @import("item_tables.zig");
const items = @import("items.zig");
const zon = @import("zon_fmt.zig");
const preparation = @import("preparation.zig");

const ps1 = @import("ps1_release.zig");
const main_base = catalog.main_base;

pub const Error = error{
    CharacterCountMismatch,
    CharacterResourceIdentityMismatch,
    UnresolvedItem,
    UnsupportedEquipmentSlot,
    OutOfMemory,
};

const InvRow = struct {
    id: []const u8,
    source_item_id: u16,
    source_status: u8,
    uses: u8,
    slot: ?[]const u8,
    locked: bool,
    identified: bool,
};
pub const CharacterFacts = struct {
    id: []const u8,
    name: []const u8,
    source_character_id: u32,
    resource: []const u8,
    resource_sha256: []const u8,
    resource_provenance: struct {
        file: []const u8,
        lba: u64,
        size: u64,
        sha256: []const u8,
    },
    growth: [6]u8,
    seed: struct {
        hp: u16,
        max_hp: u16,
        level: u8,
        experience: u32,
        stats: [6]u8,
        status: ?[]const u8,
        source_status: u8,
        charges: [4]u8,
        inventory: []const InvRow,
        weapon: struct {
            level: u8,
            names: [16]?[]const u8,
            powers: [16]u16,
        },
        rune_source_id: u8,
        rune_name: ?[]const u8,
        rune_unresolved: bool,
        rune_locked: bool,
        weapon_element: enum { none, fire, water, wind, thunder, earth },
        weapon_fragments: [5]u8,
    },
    allowed_equipment: []const []const u8,
};

pub fn widenStats(values: [6]u8) [6]u16 {
    var result: [6]u16 = undefined;
    for (values, &result) |value, *out| out.* = value;
    return result;
}

pub fn fromDisc(io: std.Io, arena: std.mem.Allocator, image: *@import("disc.zig").Image, entries: []const catalog.CatalogEntry) ![]CharacterFacts {
    const exe = try ps1.executables(io, arena, image, entries);
    defer exe.deinit(arena);
    const layout = try ps1.PartyLayout.forRelease(exe.profile.id);
    const resources = try catalog.loadPlayResources(io, arena, image, entries);
    const roster = try characters.compileForLayout(arena, exe.boot, exe.main.body, resources, layout);
    const tables = try item_tables.compileForLayout(arena, exe.main.body, layout);
    return build(arena, exe.main.body, roster.templates, tables, resources, layout);
}

pub fn build(
    allocator: std.mem.Allocator,
    main_body: []const u8,
    roster: char_content.RosterTemplates,
    tables: item_tables.Output,
    play_resources: []const catalog.PlayResource,
    layout: ps1.PartyLayout,
) ![]CharacterFacts {
    if (roster.templates.len != 78) return error.CharacterCountMismatch;

    var res_by_cid = std.AutoHashMap(u32, catalog.PlayResource).init(allocator);
    defer res_by_cid.deinit();
    for (play_resources) |res| {
        try res_by_cid.put(res.character_id, res);
    }

    var item_by_id = std.AutoHashMap(u16, @TypeOf(tables.tables.items[0])).init(allocator);
    defer item_by_id.deinit();
    var name_counts = std.StringHashMap(u16).init(allocator);
    defer name_counts.deinit();
    for (tables.tables.items) |it| {
        try item_by_id.put(it.id, it);
        const sid = try items.stableId(allocator, it.name);
        const entry = try name_counts.getOrPut(sid);
        if (!entry.found_existing) entry.value_ptr.* = 0;
        entry.value_ptr.* += 1;
    }

    var item_slug_by_id = std.AutoHashMap(u16, []const u8).init(allocator);
    defer item_slug_by_id.deinit();
    for (tables.tables.items) |it| {
        const sid = try items.stableId(allocator, it.name);
        const slug = if (name_counts.get(sid).? > 1)
            try std.fmt.allocPrint(allocator, "{s}__source_{d}", .{ sid, it.id })
        else
            sid;
        try item_slug_by_id.put(it.id, slug);
    }

    const char_rows = try allocator.alloc(CharacterFacts, roster.templates.len);
    for (roster.templates, char_rows) |tpl, *dst| {
        const res = res_by_cid.get(tpl.id) orelse return error.CharacterResourceIdentityMismatch;
        if (res.header[0] != tpl.id) return error.CharacterResourceIdentityMismatch;
        const stable_name = try items.stableId(allocator, tpl.name.?);

        const weapon_ptr = try catalog.vword(main_body, main_base, layout.table(item_tables.weapon_blacksmith_ptr_va) + 4 * @as(u32, tpl.weapon_id));
        const weapon_off = try catalog.toOffset(main_base, weapon_ptr, main_body.len);
        if (weapon_off + 0x58 > main_body.len) return error.SourceShort;
        const first = main_body[weapon_off + 0x15];
        const second = main_body[weapon_off + 0x31];
        const tiers = [3]?[]const u8{
            try catalog.nameAt(allocator, main_body, main_base, weapon_ptr + 0x00, 0x1C),
            try catalog.nameAt(allocator, main_body, main_base, weapon_ptr + 0x1C, 0x1C),
            try catalog.nameAt(allocator, main_body, main_base, weapon_ptr + 0x38, 0x1C),
        };
        const curve = main_body[weapon_off + 0x54];
        const sha = try allocator.dupe(u8, &res.sha256);

        var inv_list: std.ArrayList(InvRow) = .empty;
        for (tpl.inventory[0..tpl.inventory_count]) |entry| {
            const it = item_by_id.get(entry.id) orelse return error.UnresolvedItem;
            const slot_num: u8 = if (it.flags & 0x80 != 0) entry.slot_flags & 0x7F else 0;
            if (slot_num > 5) return error.UnsupportedEquipmentSlot;
            const slot_name: ?[]const u8 = switch (slot_num) {
                0 => null,
                1 => "head",
                2 => "body",
                3 => "shield",
                4 => "accessory_one",
                5 => "accessory_two",
                else => unreachable,
            };
            try inv_list.append(allocator, .{
                .id = item_slug_by_id.get(it.id).?,
                .source_item_id = it.id,
                .source_status = entry.slot_flags,
                .uses = entry.uses,
                .slot = slot_name,
                .locked = slot_name != null and (entry.slot_flags & 0x80) != 0,
                .identified = (it.flags & 0x7000) == 0 or entry.slot_flags == 0xFF,
            });
        }

        var w_names: [16]?[]const u8 = undefined;
        var w_powers: [16]u16 = undefined;
        for (0..16) |idx| {
            const lvl = idx + 1;
            const tier_idx: usize = if (lvl < first) 0 else if (lvl < second) 1 else 2;
            w_names[idx] = tiers[tier_idx];
            w_powers[idx] = try catalog.vhalf(main_body, main_base, layout.table(item_tables.sharpen_bonus_va) + 32 * @as(u32, curve) + 2 * @as(u32, @intCast(idx)));
        }

        const rune_id = tpl.rune_id;
        const rune_name: ?[]const u8 = if (rune_id > 0 and rune_id <= tables.tables.rune_names.len)
            tables.tables.rune_names[rune_id - 1]
        else
            null;

        var eq_list: std.ArrayList([]const u8) = .empty;
        for (tables.tables.items) |it| {
            if ((it.flags & 0x80) != 0 and preparation.compatible(res.header, it.flags, it.equipment_type_mask)) {
                try eq_list.append(allocator, item_slug_by_id.get(it.id).?);
            }
        }

        dst.* = .{
            .id = stable_name,
            .name = tpl.name.?,
            .source_character_id = tpl.id,
            .resource = res.sprite_file,
            .resource_sha256 = sha,
            .resource_provenance = .{
                .file = res.path,
                .lba = res.lba,
                .size = res.size,
                .sha256 = sha,
            },
            .growth = tpl.growth,
            .seed = .{
                .hp = tpl.hp_current,
                .max_hp = tpl.hp_max,
                .level = tpl.level,
                .experience = tpl.experience,
                .stats = tpl.stats,
                .status = if (tpl.status == 0) "healthy" else null,
                .source_status = tpl.status,
                .charges = tpl.spell_charges,
                .inventory = try inv_list.toOwnedSlice(allocator),
                .weapon = .{ .level = tpl.weapon_level, .names = w_names, .powers = w_powers },
                .rune_source_id = rune_id,
                .rune_name = rune_name,
                .rune_unresolved = rune_id != 0 and rune_name == null,
                .rune_locked = tpl.rune_locked != 0,
                .weapon_element = switch (tpl.element_type) {
                    0 => .none,
                    1 => .fire,
                    2 => .water,
                    3 => .wind,
                    4 => .thunder,
                    5 => .earth,
                    else => return error.UnsupportedEquipmentSlot,
                },
                .weapon_fragments = tpl.element_coefficients,
            },
            .allowed_equipment = try eq_list.toOwnedSlice(allocator),
        };
    }

    return char_rows;
}

pub fn emitZon(allocator: std.mem.Allocator, char_rows: []CharacterFacts) ![]const u8 {
    return zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-party-source-facts/1",
        .characters = char_rows,
        .scope = "Source seed facts only. These do not grant recruitment or provide battle assets. Source rune and status IDs require explicit runtime mappings.",
    });
}
