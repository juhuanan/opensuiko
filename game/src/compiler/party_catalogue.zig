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
const text = @import("text.zig");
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
    const resources = try catalog.loadPlayResourcesForRelease(io, arena, image, entries, exe.profile.id);
    const roster = try characters.compileForRelease(arena, exe, resources);
    if (exe.profile.id.isJapanese()) return japanese(arena, exe.profile.id, exe.main.body, roster.templates, resources);
    const layout = try ps1.PartyLayout.forRelease(exe.profile.id);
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
    const canonical_ids = text.active_pal_translation != null;
    var item_keys: [180]?[]const u8 = @splat(null);
    if (canonical_ids) {
        for (std.enums.values(@import("field").items.Id)) |id| {
            item_keys[id.sourceId()] = @tagName(id);
        }
    }
    var name_counts = std.StringHashMap(u16).init(allocator);
    defer name_counts.deinit();
    if (!canonical_ids) {
        for (tables.tables.items) |it| {
            const sid = try items.stableId(allocator, it.name);
            const entry = try name_counts.getOrPut(sid);
            if (!entry.found_existing) entry.value_ptr.* = 0;
            entry.value_ptr.* += 1;
        }
    }

    var equipment: [@import("item_tables_content").item_count]EquipItem = undefined;
    for (tables.tables.items, &equipment) |it, *entry| {
        const slug = if (canonical_ids)
            item_keys[it.id] orelse try items.stableId(allocator, it.name)
        else blk: {
            const sid = try items.stableId(allocator, it.name);
            break :blk if (name_counts.get(sid).? > 1)
                try std.fmt.allocPrint(allocator, "{s}__source_{d}", .{ sid, it.id })
            else
                sid;
        };
        entry.* = .{ .key = slug, .flags = it.flags, .mask = it.equipment_type_mask };
    }

    return buildRows(allocator, main_body, roster, play_resources, &equipment, &tables.tables.rune_names, .{
        .directory = layout.table(item_tables.weapon_blacksmith_ptr_va),
        .curves = layout.table(item_tables.sharpen_bonus_va),
    });
}

const EquipItem = struct { key: []const u8, flags: u16, mask: u8 };
const Weapons = struct { directory: u32, curves: u32, japanese: bool = false };

fn jpAddress(body: []const u8, site: u32) !u32 {
    return @import("war_source.zig").address(body, try catalog.toOffset(main_base, site, body.len));
}

/// The Japanese equipment consumer, blacksmith and rune menu each load
/// their own directory. Inventory and equipment compatibility use source IDs.
pub fn japanese(a: std.mem.Allocator, release: ps1.Id, body: []const u8, roster: char_content.RosterTemplates, resources: []const catalog.PlayResource) ![]CharacterFacts {
    const layout = try ps1.PartyLayout.forRelease(release);
    const item_dir = if (release == .japan_1_1) try jpAddress(body, 0x800D7970) else layout.table(0x80167658);
    const rune_dir = if (release == .japan_1_1) try jpAddress(body, 0x80147AE8) else layout.table(0x8016A0E4);
    const weapon_dir = if (release == .japan_1_1) try jpAddress(body, 0x800D98B0) else layout.table(0x80165890);
    const curves = if (release == .japan_1_1) try jpAddress(body, 0x800D98C8) else layout.table(0x801659D0);
    if (try catalog.vword(body, main_base, rune_dir - 4) != 31 or try catalog.vword(body, main_base, weapon_dir) != 77) return error.UnqualifiedJapanesePartyTables;
    var equipment: [@import("item_tables_content").item_count]EquipItem = undefined;
    for (std.enums.values(@import("field").items.Id)) |id| {
        const n = id.sourceId();
        const ptr = try catalog.vword(body, main_base, item_dir + 4 * @as(u32, n));
        const flags = try catalog.vhalf(body, main_base, ptr + 0x14);
        equipment[n - 1] = .{ .key = @tagName(id), .flags = flags, .mask = @truncate(try catalog.vhalf(body, main_base, ptr + 0x16)) };
    }
    var rune_names: [@import("item_tables_content").rune_name_count]?[]const u8 = undefined;
    for (&rune_names, 0..) |*name, i| {
        const ptr = try catalog.vword(body, main_base, rune_dir + 4 * @as(u32, @intCast(i)));
        name.* = try jpName(a, body, ptr);
        if (i + 1 == 32) {
            if (!std.mem.eql(u8, name.* orelse return error.UnqualifiedJapanesePartyTables, "？？？？？？？")) return error.UnqualifiedJapanesePartyTables;
            name.* = null; // The ownership binding supplies Ted's masked rune.
        }
    }
    return buildRows(a, body, roster, resources, &equipment, &rune_names, .{ .directory = weapon_dir, .curves = curves, .japanese = true });
}

fn jpName(a: std.mem.Allocator, body: []const u8, addr: u32) !?[]const u8 {
    const off = try catalog.toOffset(main_base, addr, body.len);
    if (body.len - off < 16) return error.SourceShort;
    const label = try @import("japanese_text.zig").itemName(a, body[off..][0..16]);
    return if (label.len == 0) null else label;
}

fn buildRows(allocator: std.mem.Allocator, main_body: []const u8, roster: char_content.RosterTemplates, play_resources: []const catalog.PlayResource, equipment: []const EquipItem, rune_names: []const ?[]const u8, weapons: Weapons) ![]CharacterFacts {
    if (roster.templates.len != 78) return error.CharacterCountMismatch;
    var res_by_cid = std.AutoHashMap(u32, catalog.PlayResource).init(allocator);
    defer res_by_cid.deinit();
    for (play_resources) |res| try res_by_cid.put(res.character_id, res);
    const char_rows = try allocator.alloc(CharacterFacts, roster.templates.len);
    for (roster.templates, char_rows) |tpl, *dst| {
        const res = res_by_cid.get(tpl.id) orelse return error.CharacterResourceIdentityMismatch;
        if (res.header[0] != tpl.id) return error.CharacterResourceIdentityMismatch;
        const stable_name = if (weapons.japanese or text.active_pal_translation != null)
            @import("character_ids").partyKey(res.character_id) orelse return error.CharacterResourceIdentityMismatch
        else
            try items.stableId(allocator, tpl.name.?);

        const weapon_ptr = try catalog.vword(main_body, main_base, weapons.directory + 4 * @as(u32, tpl.weapon_id));
        const weapon_off = try catalog.toOffset(main_base, weapon_ptr, main_body.len);
        const tier_bytes: u32 = if (weapons.japanese) 24 else 28;
        const threshold: u32 = if (weapons.japanese) 16 else 21;
        if (main_body.len - weapon_off < tier_bytes * 3 + 4) return error.SourceShort;
        const first = main_body[weapon_off + threshold];
        const second = main_body[weapon_off + tier_bytes + threshold];
        var tiers: [3]?[]const u8 = undefined;
        for (&tiers, 0..) |*name, k| {
            const addr = weapon_ptr + tier_bytes * @as(u32, @intCast(k));
            name.* = if (weapons.japanese) try jpName(allocator, main_body, addr) else try catalog.nameAt(allocator, main_body, main_base, addr, 0x1C);
        }
        const curve = main_body[weapon_off + 3 * tier_bytes];
        const sha = try allocator.dupe(u8, &res.sha256);

        var inv_list: std.ArrayList(InvRow) = .empty;
        for (tpl.inventory[0..tpl.inventory_count]) |entry| {
            if (entry.id == 0 or entry.id > equipment.len) return error.UnresolvedItem;
            const it = equipment[entry.id - 1];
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
                .id = it.key,
                .source_item_id = entry.id,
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
            w_powers[idx] = try catalog.vhalf(main_body, main_base, weapons.curves + 32 * @as(u32, curve) + 2 * @as(u32, @intCast(idx)));
        }

        const rune_id = tpl.rune_id;
        const rune_name: ?[]const u8 = if (rune_id > 0 and rune_id <= rune_names.len)
            rune_names[rune_id - 1]
        else
            null;

        var eq_list: std.ArrayList([]const u8) = .empty;
        for (equipment) |it| {
            if ((it.flags & 0x80) != 0 and preparation.compatibleResource(res, it.flags, it.mask)) {
                try eq_list.append(allocator, it.key);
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
