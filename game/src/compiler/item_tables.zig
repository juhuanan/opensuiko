//! Native MAIN.EXE item, equipment, weapon, rune, spell-name and unite decoder (C2).
//!
//! Ports the authoritative Reading A (pointer-array bounded id space) from
//! `kit/tools/item_tables.py`. Reading B (`main_item_tables.py` fixed-stride runs)
//! is intentionally not promoted as an authoritative schema.
const std = @import("std");
const catalog = @import("catalog.zig");
const content = @import("item_tables_content");
const japanese_text = @import("japanese_text.zig");
const zon = @import("zon_fmt.zig");

const ps1 = @import("ps1_release.zig");
const main_base = catalog.main_base;

pub const item_ptr_table: u32 = 0x80167658;
pub const item_region_lo: u32 = 0x801686CC;
pub const item_region_hi: u32 = 0x8016A0E0;

const item_price_off: u32 = 0x18;
const item_class_off: u32 = 0x1C;
const item_kind_off: u32 = 0x1E;

const class_handlers_va: u32 = 0x80167928;
pub const weapon_table_va: u32 = 0x80166000;
const weapon_stride: u32 = 0x58;
const weapon_subs = [3]u32{ 0x00, 0x1C, 0x38 };
const weapon_tier_power_off: u32 = 0x15;

pub const weapon_blacksmith_ptr_va: u32 = 0x80165890;
pub const weapon_char_region_va: u32 = 0x80165B30;
pub const sharpen_level_table_va: u32 = 0x8016AF2C;
pub const sharpen_bonus_va: u32 = 0x801659D0;

pub const rune_name_count_word_va: u32 = 0x8016A0E0;
pub const rune_name_ptr_va: u32 = 0x8016A0E4;
pub const rune_table_va: u32 = 0x8016A1B0;
const rune_stride: u32 = 0x24;
const rune_class_off: u32 = 0x14;
const rune_kind_off: u32 = 0x18;
const rune_spell_off: u32 = 0x1B;

pub const rune_effect_kinds_va: u32 = 0x8016AB68;
pub const spell_name_ptr_va: u32 = 0x8016D340;

pub const unite_table_va: u32 = 0x8016CD0C;
const unite_stride: u32 = 0x24;
pub const unite_ptr_va: u32 = 0x8016D18C;

pub const Provenance = struct {
    item_addrs: [content.item_count]u32,
    weapon_addrs: [content.weapon_count]u32,
    blacksmith_addrs: [content.blacksmith_weapon_count]u32,
    sharpen_addrs: [content.blacksmith_weapon_count]u32,
    rune_addrs: [content.rune_record_count]u32,
    unite_addrs: [content.unite_count]u32,
};

pub const Output = struct {
    tables: content.Tables,
    provenance: Provenance,
};

pub fn compile(io: std.Io, allocator: std.mem.Allocator, image: anytype) !Output {
    const body = (try catalog.readReferenceMain(io, allocator, image)).body;
    return compileFromMainBody(allocator, body);
}

pub fn compileFromMainBody(allocator: std.mem.Allocator, body: []const u8) !Output {
    return compileForLayout(allocator, body, .reference);
}

fn jpName(allocator: std.mem.Allocator, body: []const u8, va: u32, limit: usize) !?[]const u8 {
    const off = try catalog.toOffset(main_base, va, body.len);
    if (off + limit > body.len or limit > 16) return error.SourceShort;
    var buf: [16]u8 = @splat(0);
    @memcpy(buf[0..limit], body[off..][0..limit]);
    const label = try japanese_text.itemName(allocator, &buf);
    return if (label.len == 0) null else label;
}

pub fn compileForLayout(allocator: std.mem.Allocator, body: []const u8, layout: ps1.PartyLayout) !Output {
    const jp = layout.id == .japan_1_1;
    const price_off: u32 = if (jp) 0x10 else item_price_off;
    const class_off: u32 = if (jp) 0x14 else item_class_off;
    const kind_off: u32 = if (jp) 0x16 else item_kind_off;
    const bonus_off: u32 = if (jp) 0x18 else 32;
    const wp_stride: u32 = if (jp) 0x4C else weapon_stride;
    const wp_subs: [3]u32 = if (jp) .{ 0x00, 0x18, 0x30 } else weapon_subs;
    const wp_power_off: u32 = if (jp) 0x10 else weapon_tier_power_off;
    const wp_curve_off: u32 = if (jp) 0x48 else 0x54;
    const rn_stride: u32 = if (jp) 0x1C else rune_stride;
    const rn_class_off: u32 = if (jp) 0x0E else rune_class_off;
    const rn_kind_off: u32 = if (jp) 0x12 else rune_kind_off;
    const rn_spell_off: u32 = if (jp) 0x15 else rune_spell_off;
    const un_stride: u32 = if (jp) 0x1C else unite_stride;
    const un_flags_off: u32 = if (jp) 0x10 else 0x16;
    const un_count_off: u32 = if (jp) 0x12 else 0x18;
    const un_id_off: u32 = if (jp) 0x13 else 0x19;
    const un_members_off: u32 = if (jp) 0x14 else 0x1A;

    // Verify item pointer array bounds (Reading A discriminator).
    if (try catalog.vword(body, main_base, layout.table(item_ptr_table)) == 0) return error.InvalidItemPointerTable;
    const after_last = try catalog.vword(body, main_base, layout.table(item_ptr_table) + 4 * @as(u32, content.item_count + 1));
    if (after_last >= layout.table(item_region_lo) and after_last < layout.table(item_region_hi)) return error.ItemPointerArrayNotBounded;

    var ptrs: [content.item_count]u32 = undefined;
    for (0..content.item_count) |i| {
        const ptr = try catalog.vword(body, main_base, layout.table(item_ptr_table) + 4 * @as(u32, @intCast(i + 1)));
        if (ptr < layout.table(item_region_lo) or ptr >= layout.table(item_region_hi)) return error.PointerOutsideSource;
        ptrs[i] = ptr;
    }

    var tables: content.Tables = undefined;
    var prov: Provenance = undefined;

    for (0..content.item_count) |i| {
        const p = ptrs[i];
        const next_p: u32 = if (i + 1 < content.item_count) ptrs[i + 1] else layout.table(item_region_hi);
        const stride_i32: i32 = @as(i32, @intCast(next_p - main_base)) - @as(i32, @intCast(p - main_base));
        const name = (if (jp) try jpName(allocator, body, p, 0x10) else try catalog.nameAt(allocator, body, main_base, p, 0x18)) orelse return error.NameNotText;
        const flags = try catalog.vhalf(body, main_base, p + class_off);
        const class: u8 = @truncate(flags);
        const kind = try catalog.vhalf(body, main_base, p + kind_off);
        const eq_bits = flags & 0xE0;
        const eq_cat: ?content.EquipmentCategory = switch (eq_bits) {
            0x80 => .head,
            0xA0 => .body,
            0xC0 => .shield,
            0xE0 => .accessory,
            0 => null,
            else => return error.UnknownEquipmentClass,
        };
        var bonuses: [8]i8 = @splat(0);
        if (eq_cat != null) {
            const off = try catalog.toOffset(main_base, p + bonus_off, body.len);
            if (off + 8 > body.len) return error.SourceShort;
            for (0..8) |b| bonuses[b] = @bitCast(body[off + b]);
        }
        const tier: u8 = switch (flags & 0x7000) {
            0 => 0,
            0x1000 => 1,
            0x2000 => 2,
            0x4000 => 3,
            else => return error.UnknownAppraisalFamily,
        };
        const usable = (flags & 8) != 0;

        tables.items[i] = .{
            .id = @intCast(i + 1),
            .name = name,
            .price = try catalog.vword(body, main_base, p + price_off),
            .flags = flags,
            .class = class,
            .kind = kind,
            .stride = stride_i32,
            .equipment_category = eq_cat,
            .equipment_type_mask = if (eq_cat != null) @truncate(kind) else 0,
            .restriction_flags = flags & 0x0F00,
            .bonuses = bonuses,
            .appraisal_tier = tier,
            .usable = usable,
            .requires_target = (flags & 2) != 0,
            .battle_usable = (flags & 4) != 0,
            .max_uses = if (usable) @truncate(kind) else 0,
            .handler_index = @truncate(kind >> 8),
        };
        prov.item_addrs[i] = p;
    }

    // Verify exact region end and expected class runs (8, 16, 4, 30).
    const last_end: i64 = @as(i64, prov.item_addrs[content.item_count - 1]) + tables.items[content.item_count - 1].stride;
    if (last_end != layout.table(item_region_hi)) {
        return error.ItemRegionNotConsumed;
    }

    for (0..content.class_handler_count) |i| {
        const va = layout.table(class_handlers_va) + 8 * @as(u32, @intCast(i));
        tables.class_handlers[i] = .{
            try catalog.vword(body, main_base, va),
            try catalog.vword(body, main_base, va + 4),
        };
    }

    for (0..content.weapon_count) |i| {
        const base_va = layout.table(weapon_table_va) + wp_stride * @as(u32, @intCast(i));
        prov.weapon_addrs[i] = base_va;
        var tiers: [3]content.WeaponTier = undefined;
        for (wp_subs, 0..) |sub_off, k| {
            const addr = base_va + sub_off;
            tiers[k] = .{
                .tier = @intCast(k + 1),
                .name = if (jp) try jpName(allocator, body, addr, 0x10) else try catalog.nameAt(allocator, body, main_base, addr, 0x1C),
                .power_threshold = try catalog.vbyte(body, main_base, addr + wp_power_off),
            };
        }
        tables.weapons[i] = .{ .id = @intCast(i + 1), .tiers = tiers };
    }

    for (0..content.blacksmith_weapon_count) |i| {
        const ptr = try catalog.vword(body, main_base, layout.table(weapon_blacksmith_ptr_va) + 4 * @as(u32, @intCast(i + 1)));
        prov.blacksmith_addrs[i] = ptr;
        tables.blacksmith_weapons[i] = .{
            .id = @intCast(i + 1),
            .name = (if (jp) try jpName(allocator, body, ptr, 0x10) else try catalog.nameAt(allocator, body, main_base, ptr, 0x1C)) orelse return error.NameNotText,
            .power_threshold = try catalog.vbyte(body, main_base, ptr + wp_power_off),
            .sharpen_curve = try catalog.vbyte(body, main_base, ptr + wp_curve_off),
        };
        const sh_va = layout.table(sharpen_bonus_va) + 0x20 * @as(u32, @intCast(i + 1));
        prov.sharpen_addrs[i] = sh_va;
        var levels: [16]u16 = undefined;
        for (0..16) |lvl| {
            levels[lvl] = try catalog.vhalf(body, main_base, sh_va + 2 * @as(u32, @intCast(lvl)));
        }
        tables.sharpen[i] = .{ .id = @intCast(i + 1), .levels = levels };
    }

    for (0..16) |lvl| {
        tables.upgrade_costs[lvl] = try catalog.vword(body, main_base, layout.table(sharpen_level_table_va) + 4 * @as(u32, @intCast(lvl)));
    }
    if (tables.upgrade_costs[0] != 0 or tables.upgrade_costs[15] != 0x11170) return error.InvalidSharpenLevelTable;

    if (try catalog.vword(body, main_base, layout.table(rune_name_count_word_va)) != content.rune_record_count) {
        return error.RuneCountChanged;
    }
    for (0..content.rune_name_count) |i| {
        const ptr = try catalog.vword(body, main_base, layout.table(rune_name_ptr_va) + 4 * @as(u32, @intCast(i)));
        tables.rune_names[i] = if (jp) try jpName(allocator, body, ptr, 0x10) else try catalog.literalAt(allocator, body, main_base, ptr, 0x14);
    }

    for (0..content.rune_record_count) |i| {
        const addr = layout.table(rune_table_va) + rn_stride * @as(u32, @intCast(i));
        prov.rune_addrs[i] = addr;
        var sids: [4]u8 = undefined;
        for (0..4) |b| sids[b] = try catalog.vbyte(body, main_base, addr + rn_spell_off + @as(u32, @intCast(b)));
        tables.runes[i] = .{
            .index = @intCast(i),
            .name = (if (jp) try jpName(allocator, body, addr, 0x0E) else try catalog.nameAt(allocator, body, main_base, addr, 0x14)) orelse return error.NameNotText,
            .class_word = try catalog.vword(body, main_base, addr + rn_class_off),
            .kind_word = try catalog.vword(body, main_base, addr + rn_kind_off),
            .spell_ids = sids,
        };
    }

    for (0..content.spell_name_count) |i| {
        const ptr = try catalog.vword(body, main_base, layout.table(spell_name_ptr_va) + 4 * @as(u32, @intCast(i)));
        tables.spell_names[i] = if (jp) (jpName(allocator, body, ptr, 0x10) catch |err| switch (err) {
            error.UnsupportedJapaneseGlyph => null,
            else => return err,
        }) else try catalog.nameAt(allocator, body, main_base, ptr, 0x18);
    }

    if (try catalog.vword(body, main_base, layout.table(unite_ptr_va)) != 0) return error.InvalidUnitePointerTable;
    for (0..content.unite_count) |i| {
        const addr = layout.table(unite_table_va) + un_stride * @as(u32, @intCast(i));
        if (try catalog.vword(body, main_base, layout.table(unite_ptr_va) + 4 * @as(u32, @intCast(i + 1))) != addr) {
            return error.UnitePointerMismatch;
        }
        prov.unite_addrs[i] = addr;
        const count = try catalog.vbyte(body, main_base, addr + un_count_off);
        if (count == 0 or count > 10) return error.InvalidUniteTable;
        var raw_members: [10]u8 = undefined;
        for (0..count) |k| raw_members[k] = try catalog.vbyte(body, main_base, addr + un_members_off + @as(u32, @intCast(k)));
        var trimmed_len: usize = count;
        while (trimmed_len > 0 and raw_members[trimmed_len - 1] == 0) trimmed_len -= 1;
        tables.unites[i] = .{
            .index = @intCast(i),
            .name = (if (jp) try jpName(allocator, body, addr, 0x10) else try catalog.literalAt(allocator, body, main_base, addr, 0x14)) orelse return error.NameNotText,
            .flags = try catalog.vhalf(body, main_base, addr + un_flags_off),
            .members = try allocator.dupe(u8, raw_members[0..trimmed_len]),
            .member_count = count,
            .unite_id = try catalog.vbyte(body, main_base, addr + un_id_off),
        };
    }

    try verifyInvariants(body, tables, prov, layout);
    return .{ .tables = tables, .provenance = prov };
}

fn verifyInvariants(body: []const u8, tables: content.Tables, prov: Provenance, layout: ps1.PartyLayout) !void {
    try tables.validate();

    // Verify equipment class counts [8, 16, 4, 30].
    var eq_counts = [4]usize{ 0, 0, 0, 0 };
    for (tables.items) |it| {
        if (it.equipment_category) |cat| eq_counts[@backingInt(cat)] += 1;
    }
    if (!std.mem.eql(usize, &eq_counts, &.{ 8, 16, 4, 30 })) return error.EquipmentCountsChanged;

    // Verify blacksmith 14+65 split.
    const wp_stride: u32 = if (layout.id == .japan_1_1) 0x4C else weapon_stride;
    if (prov.blacksmith_addrs[0] != layout.table(weapon_char_region_va) or prov.blacksmith_addrs[14] != layout.table(weapon_table_va)) {
        return error.BlacksmithSplitChanged;
    }
    for (1..content.weapon_count) |k| {
        if (prov.blacksmith_addrs[14 + k] != layout.table(weapon_table_va) + wp_stride * @as(u32, @intCast(k))) {
            return error.BlacksmithSplitChanged;
        }
    }

    // Verify casting runes vs passive runes (6..25 must carry zero spells).
    var casting: usize = 0;
    for (tables.runes, 0..) |r, i| {
        const has_spells = !std.mem.allEqual(u8, &r.spell_ids, 0);
        if (i >= 6 and i < 26 and has_spells) return error.PassiveRuneHasSpells;
        if (has_spells) {
            casting += 1;
            for (r.spell_ids) |sid| {
                if (sid == 0 or tables.spell_names[sid - 1] == null) return error.InvalidRuneSpellId;
            }
        }
    }
    if (casting != 11) return error.CastingRuneCountChanged;

    // Verify rune effect kinds [0] == 0 and [1..7] inside MAIN.EXE.
    if (try catalog.vword(body, main_base, layout.table(rune_effect_kinds_va)) != 0) return error.InvalidRuneEffectKinds;
    for (1..8) |i| {
        const k = try catalog.vword(body, main_base, layout.table(rune_effect_kinds_va) + 4 * @as(u32, @intCast(i)));
        if (k < main_base or k >= 0x80180000) return error.InvalidRuneEffectKinds;
    }
}

/// Emit item, equipment, weapon, rune, spell-name and unite tables as ZON.
pub fn emitZon(allocator: std.mem.Allocator, out_data: Output) ![]const u8 {
    const t = out_data.tables;
    const p = out_data.provenance;

    const ItemRow = struct { id: u16, addr: u32, stride: i32, name: []const u8, price: u32, class: u8, kind: u16 };
    const TierRow = struct { tier: u8, off: u32, name: ?[]const u8, power: u8 };
    const WeaponRow = struct { id: u8, addr: u32, names: [3]?[]const u8, tiers: [3]TierRow };
    const BlacksmithRow = struct { id: u8, addr: u32, name: []const u8, power: u8, sharpen_cost: u8 };
    const SharpenRow = struct { id: u8, addr: u32, levels: [16]u16 };
    const RuneRow = struct { index: u8, addr: u32, name: []const u8, class: u32, kind: u32, spell_ids: [4]u8 };
    const UniteRow = struct {
        index: u8,
        addr: u32,
        name: []const u8,
        name_addr: u32,
        flags_addr: u32,
        count_addr: u32,
        members_addr: u32,
        unite_id_addr: u32,
        flags: u16,
        members: []const u8,
        member_count: u8,
        unite_id: u8,
    };

    const items_rows = try allocator.alloc(ItemRow, t.items.len);
    for (t.items, p.item_addrs, items_rows) |it, addr, *dst| {
        dst.* = .{ .id = it.id, .addr = addr, .stride = it.stride, .name = it.name, .price = it.price, .class = it.class, .kind = it.kind };
    }
    const weapon_rows = try allocator.alloc(WeaponRow, t.weapons.len);
    for (t.weapons, p.weapon_addrs, weapon_rows) |wp, addr, *dst| {
        var names: [3]?[]const u8 = undefined;
        var tiers: [3]TierRow = undefined;
        for (wp.tiers, weapon_subs, &names, &tiers) |tier, sub, *n_dst, *t_dst| {
            n_dst.* = tier.name;
            t_dst.* = .{ .tier = tier.tier, .off = sub, .name = tier.name, .power = tier.power_threshold };
        }
        dst.* = .{ .id = wp.id, .addr = addr, .names = names, .tiers = tiers };
    }
    const bs_rows = try allocator.alloc(BlacksmithRow, t.blacksmith_weapons.len);
    for (t.blacksmith_weapons, p.blacksmith_addrs, bs_rows) |bw, addr, *dst| {
        dst.* = .{ .id = bw.id, .addr = addr, .name = bw.name, .power = bw.power_threshold, .sharpen_cost = bw.sharpen_curve };
    }
    const sharpen_rows = try allocator.alloc(SharpenRow, t.sharpen.len);
    for (t.sharpen, p.sharpen_addrs, sharpen_rows) |sh, addr, *dst| {
        dst.* = .{ .id = sh.id, .addr = addr, .levels = sh.levels };
    }
    const rune_rows = try allocator.alloc(RuneRow, t.runes.len);
    for (t.runes, p.rune_addrs, rune_rows) |r, addr, *dst| {
        dst.* = .{ .index = r.index, .addr = addr, .name = r.name, .class = r.class_word, .kind = r.kind_word, .spell_ids = r.spell_ids };
    }
    const unite_rows = try allocator.alloc(UniteRow, t.unites.len);
    for (t.unites, p.unite_addrs, unite_rows) |u, addr, *dst| {
        dst.* = .{
            .index = u.index,
            .addr = addr,
            .name = u.name,
            .name_addr = addr,
            .flags_addr = addr + 22,
            .count_addr = addr + 24,
            .members_addr = addr + 26,
            .unite_id_addr = addr + 25,
            .flags = u.flags,
            .members = u.members,
            .member_count = u.member_count,
            .unite_id = u.unite_id,
        };
    }
    return zon.stringifyAlloc(allocator, .{
        .items = items_rows,
        .weapons = weapon_rows,
        .blacksmith_weapons = bs_rows,
        .sharpen = sharpen_rows,
        .rune_names = t.rune_names,
        .runes = rune_rows,
        .spell_names = t.spell_names,
        .unites = unite_rows,
    });
}

test "item_tables invariants reject unbounded pointer word 0" {
    const body = try std.testing.allocator.alloc(u8, @intCast(item_ptr_table - main_base + 16));
    defer std.testing.allocator.free(body);
    @memset(body, 0);
    try std.testing.expectError(error.InvalidItemPointerTable, compileFromMainBody(std.testing.allocator, body));
}
