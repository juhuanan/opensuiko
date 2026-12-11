//! Native battle systems compiler: spells, runes, magic capacity thresholds,
//! equipment compatibility, growth/EXP tables, protection pairs/clocks,
//! medicine timings, round-start config, encounter music, and EXP award math.
//!
//! Python reference oracles:
//!   kit/tools/journey_magic.py        (systems.spells + soul_eater rune)
//!   kit/tools/export_demo_batch.py    (magic_thresholds, unite)
//!   kit/tools/preparation.py          (equipment, rune compatibility, weapon elements)
//!   kit/tools/export_world_travel.py  (protection_export, medicine_timings, round_start_timing)
//!   kit/tools/exp_award.py            (award_pool)
//!   kit/tools/export_battle_audio.py  (encounter_music)
const std = @import("std");
const battle_art = @import("battle_art.zig");
const catalog = @import("catalog.zig");
const characters = @import("characters.zig");
const char_content = @import("character_content");
const growth = @import("growth.zig");
const items = @import("items.zig");
const item_tables = @import("item_tables.zig");
const japanese_text = @import("japanese_text.zig");
const magic = @import("magic.zig");
const prep_content = @import("preparation_content");
const ps1 = @import("ps1_release.zig");
const text = @import("text.zig");

pub const main_base: u32 = items.main_base;

pub const SpellKind = enum {
    damage,
    heal,
    revive,
    cure,
    sleep,
    skill_bonus_scale,
    defense_bonus_scale,
    protection,
    source_rule,
};

pub const Element = enum { fire, water, earth, lightning, wind };

pub const EquipmentCategory = enum { head, body, shield, accessory };

pub const SystemSpell = struct {
    id: []const u8,
    name: []const u8,
    kind: SpellKind,
    allies: bool,
    group: bool,
    power: u16,
    element: ?Element = null,
    full_heal: bool = false,
    clear_status: bool = false,
    sleep_failure_percent: ?u8 = null,
    field_use: bool = true,
};

pub const PhysicalSpec = struct {
    power: u32,
    recovery_rounds: u32,
};

pub const SystemRune = struct {
    id: []const u8,
    name: []const u8,
    spell_names: [4][]const u8,
    spells: [4]?usize,
    physical: ?PhysicalSpec = null,
    crystal: ?[]const u8 = null,
    allowed_members: ?[]const []const u8 = null,
};

pub const SystemEquipment = struct {
    id: []const u8,
    name: []const u8,
    category: EquipmentCategory,
    bonuses: [8]i8,
    allowed_members: []const []const u8,
};

pub const UniteRule = struct {
    name: []const u8,
    members: []const []const u8,
    power: u32,
};

pub const AdditionalUniteRule = struct {
    name: []const u8,
    members: []const []const u8,
    power: u32,
    recovery_rounds: u32,
};

pub const Systems = struct {
    spells: []SystemSpell,
    runes: []SystemRune,
    magic_thresholds: [4][9]u16,
    equipment: []SystemEquipment,
    stat_growth: [48]u32,
    hp_growth: [48]u32,
    experience: [30]u32,
    unite: UniteRule,
    additional_unites: [1]AdditionalUniteRule,
    sleep_recovery_percent: u32 = 50,
};

pub const ProtectionCharacter = struct {
    id: []const u8,
    character_type: u8,
};

pub const ProtectionPair = struct {
    ward: []const u8,
    protector: []const u8,
};

pub const Protection = struct {
    characters: []ProtectionCharacter,
    pairs: []ProtectionPair,
    hurt_duration: u32,
    ward_return_duration: u32,
};

pub const MedicineTiming = struct {
    id: []const u8,
    target_start: u32,
    pending_tick: u32,
    impact_tick: u32,
    target_release: u32,
    owner_release: u32,
};

pub const RoundStart = struct {
    camera_choices: u32,
    selection_delay: u32,
};

pub fn enemyExpSum(xp_table: *const [30]u32, enemy_levels: []const u8, char_level: u8) u32 {
    var total: u32 = 0;
    for (enemy_levels) |el| {
        const diff: i32 = @as(i32, el) - @as(i32, char_level);
        const clamped = std.math.clamp(diff, @as(i32, -14), @as(i32, 15));
        const idx: usize = @intCast(clamped + 14);
        total += xp_table[idx];
    }
    return total;
}

/// Port of `exp_award.award_pool([5]*N, [0]*N, levels)[1]`.
pub fn awardPerMemberForParty(xp_table: *const [30]u32, enemy_levels: []const u8, party_size: u32) u32 {
    const raw = enemyExpSum(xp_table, enemy_levels, 5);
    return @divTrunc(raw, party_size);
}

/// Port of `exp_award.award_pool([5]*6, [0]*6, levels)[1]`.
pub fn awardPerMember(xp_table: *const [30]u32, enemy_levels: []const u8) u32 {
    return awardPerMemberForParty(xp_table, enemy_levels, 6);
}

pub const EncounterMusic = enum { normal, boss };

pub fn encounterMusic(flags: u32) EncounterMusic {
    return if (flags & 0x40000000 != 0) .boss else .normal;
}

pub fn encounterMusicOpt(flags: u32) ?EncounterMusic {
    return if (flags & 0x40000000 != 0) .boss else null;
}

pub fn runeSlugFromName(allocator: std.mem.Allocator, name: []const u8) ![]const u8 {
    const stripped = if (std.mem.endsWith(u8, name, " Rune"))
        name[0 .. name.len - " Rune".len]
    else
        name;
    const lowered = try allocator.alloc(u8, stripped.len);
    for (stripped, lowered) |c, *dst| {
        dst.* = if (c == ' ') '_' else std.ascii.toLower(c);
    }
    return lowered;
}

pub fn buildSystems(
    allocator: std.mem.Allocator,
    main_body: []const u8,
    slus_body: []const u8,
    tables: item_tables.Output,
    magic_out: magic.Output,
    prep: prep_content.PreparationData,
    party_order_0_52: []const []const u8,
    late_members: []const LateMemberInfo,
) !Systems {
    return buildSystemsForLayout(allocator, main_body, slus_body, tables, magic_out, prep, party_order_0_52, late_members, .reference);
}

pub fn buildSystemsForLayout(
    allocator: std.mem.Allocator,
    main_body: []const u8,
    slus_body: []const u8,
    tables: item_tables.Output,
    magic_out: magic.Output,
    prep: prep_content.PreparationData,
    party_order_0_52: []const []const u8,
    late_members: []const LateMemberInfo,
    layout: ps1.MainLayout,
) !Systems {
    const growth_tables = try growth.compileForLayout(main_body, slus_body, layout);

    const DamageSpec = struct { native: u8, element: Element, power: u16 };
    const damage_specs = [_]DamageSpec{
        .{ .native = 1, .element = .fire, .power = 100 },
        .{ .native = 2, .element = .fire, .power = 150 },
        .{ .native = 3, .element = .fire, .power = 400 },
        .{ .native = 4, .element = .fire, .power = 700 },
        .{ .native = 14, .element = .wind, .power = 400 },
        .{ .native = 16, .element = .wind, .power = 500 },
        .{ .native = 17, .element = .lightning, .power = 150 },
        .{ .native = 18, .element = .lightning, .power = 100 },
        .{ .native = 19, .element = .lightning, .power = 600 },
        .{ .native = 20, .element = .lightning, .power = 1000 },
        .{ .native = 22, .element = .earth, .power = 300 },
        .{ .native = 24, .element = .earth, .power = 700 },
    };

    var spell_list: std.ArrayList(SystemSpell) = .empty;
    var index_by_native: [256]?usize = @splat(null);

    const jp = layout.id.isJapanese();
    const spell_ptr_table: u32 = switch (layout.id) {
        .japan_1_1 => 0x8016F218,
        .japan_original => 0x8016F218 + 0x34FC,
        else => layout.data(magic.spell_ptr_va),
    };
    const spell_flags_off: usize = if (jp) 0x10 else magic.flags_off;
    const fieldUseBit = struct {
        fn get(body: []const u8, table_va: u32, flags_off: usize, native_id: u8) !bool {
            const ptr = try catalog.vword(body, main_base, table_va + 4 * @as(u32, native_id));
            const off = try catalog.toOffset(main_base, ptr, body.len);
            return body[off + flags_off] & 8 != 0;
        }
    }.get;

    // Initial 7 spells from export_demo_batch + export_rules
    const InitSpec = struct { native: u8, kind: SpellKind, allies: bool, group: bool, power: u16, element: ?Element = null, full_heal: bool = false, clear_status: bool = false, sleep_fail: ?u8 = null };
    const init_specs = [_]InitSpec{
        .{ .native = 1, .kind = .damage, .allies = false, .group = false, .power = 100, .element = .fire },
        .{ .native = 2, .kind = .damage, .allies = false, .group = true, .power = 150, .element = .fire },
        .{ .native = 9, .kind = .heal, .allies = true, .group = false, .power = 999, .full_heal = true, .clear_status = true },
        .{ .native = 11, .kind = .heal, .allies = true, .group = true, .power = 300, .clear_status = true },
        .{ .native = 30, .kind = .revive, .allies = true, .group = true, .power = 100, .full_heal = true, .clear_status = true },
        .{ .native = 15, .kind = .cure, .allies = true, .group = false, .power = 999, .full_heal = true, .clear_status = true },
        .{ .native = 13, .kind = .sleep, .allies = false, .group = true, .power = 1, .sleep_fail = 30 },
    };

    for (init_specs) |sp| {
        const idx = spell_list.items.len;
        index_by_native[sp.native] = idx;
        try spell_list.append(allocator, .{
            .id = try std.fmt.allocPrint(allocator, "spell_{d}", .{sp.native}),
            .name = tables.tables.spell_names[sp.native - 1].?,
            .kind = sp.kind,
            .allies = sp.allies,
            .group = sp.group,
            .power = sp.power,
            .element = sp.element,
            .full_heal = sp.full_heal,
            .clear_status = sp.clear_status,
            .sleep_failure_percent = sp.sleep_fail,
            .field_use = try fieldUseBit(main_body, spell_ptr_table, spell_flags_off, sp.native),
        });
    }

    // journey_magic DAMAGE overwrites 1..2 in-place and appends rest in insertion order
    for (damage_specs) |ds| {
        const ptr = try catalog.vword(main_body, main_base, spell_ptr_table + 4 * @as(u32, ds.native));
        const off = try catalog.toOffset(main_base, ptr, main_body.len);
        const flags = main_body[off + spell_flags_off];
        const obj: SystemSpell = .{
            .id = try std.fmt.allocPrint(allocator, "spell_{d}", .{ds.native}),
            .name = tables.tables.spell_names[ds.native - 1].?,
            .kind = .damage,
            .allies = false,
            .group = (flags & 2) == 0,
            .power = ds.power,
            .element = ds.element,
            .field_use = (flags & 8) != 0,
        };
        if (index_by_native[ds.native]) |slot| {
            spell_list.items[slot] = obj;
        } else {
            index_by_native[ds.native] = spell_list.items.len;
            try spell_list.append(allocator, obj);
        }
    }

    // spell_12, 10, 21, 23
    index_by_native[12] = spell_list.items.len;
    try spell_list.append(allocator, .{
        .id = "spell_12",
        .name = tables.tables.spell_names[11].?,
        .kind = .heal,
        .allies = true,
        .group = true,
        .power = 300,
        .clear_status = true,
        .field_use = try fieldUseBit(main_body, spell_ptr_table, spell_flags_off, 12),
    });
    for ([3]struct { n: u8, kind: SpellKind, allies: bool, group: bool, power: u16 }{
        .{ .n = 10, .kind = .skill_bonus_scale, .allies = false, .group = true, .power = 80 },
        .{ .n = 21, .kind = .defense_bonus_scale, .allies = true, .group = false, .power = 150 },
        .{ .n = 23, .kind = .protection, .allies = true, .group = false, .power = 3 },
    }) |sp| {
        index_by_native[sp.n] = spell_list.items.len;
        try spell_list.append(allocator, .{
            .id = try std.fmt.allocPrint(allocator, "spell_{d}", .{sp.n}),
            .name = tables.tables.spell_names[sp.n - 1].?,
            .kind = sp.kind,
            .allies = sp.allies,
            .group = sp.group,
            .power = sp.power,
            .field_use = try fieldUseBit(main_body, spell_ptr_table, spell_flags_off, sp.n),
        });
    }

    // Remaining supported source_rule spells from magic_out
    for (magic_out.rules.spells) |sr| {
        if (!std.mem.eql(u8, sr.status, "supported")) continue;
        if (index_by_native[sr.native_id] != null) continue;
        index_by_native[sr.native_id] = spell_list.items.len;
        try spell_list.append(allocator, .{
            .id = sr.id,
            .name = sr.name,
            .kind = .source_rule,
            .allies = std.mem.eql(u8, sr.target_side, "ally"),
            .group = !std.mem.eql(u8, sr.selection, "single"),
            .power = 1,
            .field_use = try fieldUseBit(main_body, spell_ptr_table, spell_flags_off, sr.native_id),
        });
    }

    // Helper lookup for member IDs by rune name and equipment compatibility
    var member_idx_0_52 = std.StringHashMap(void).init(allocator);
    defer member_idx_0_52.deinit();
    for (party_order_0_52) |id| try member_idx_0_52.put(id, {});

    // Runes (31 from MAIN + masked_rune_32 + soul_eater)
    var runes_list: std.ArrayList(SystemRune) = .empty;
    var prep_rune_by_name = std.StringHashMap(@TypeOf(prep.runes[0])).init(allocator);
    defer prep_rune_by_name.deinit();
    var rune_names_by_addr_idx: [31][]const u8 = undefined;
    for (tables.tables.runes, 0..) |r, i| {
        rune_names_by_addr_idx[i] = r.name;
    }
    // Map preparation rune rows by rune name (`0x8016A0E0` / `rune_names`)
    for (prep.runes) |pr| {
        if (pr.rune >= 1 and pr.rune <= tables.tables.rune_names.len) {
            if (tables.tables.rune_names[pr.rune - 1]) |rn| {
                try prep_rune_by_name.put(rn, pr);
            }
        }
    }

    const jp_rune_ids = [31][]const u8{
        "fire",    "water",        "wind",       "lightning", "earth",   "resurrection", "boar",
        "shrike",  "falcon",       "hate",       "trick",     "clone",   "double-beat",  "killer",
        "counter", "spark",        "hazy",       "gale",      "sunbeam", "holy",         "true_holy",
        "fortune", "prosperity",   "champion's", "turtle",    "phero",   "rage",         "flowing",
        "cyclone", "mother_earth", "thunder",
    };
    for (tables.tables.runes, 0..) |rt, rt_idx| {
        var s_names: [4][]const u8 = undefined;
        var s_idxs: [4]?usize = undefined;
        for (rt.spell_ids, 0..) |sid, k| {
            s_names[k] = if (sid != 0) tables.tables.spell_names[sid - 1].? else "-";
            s_idxs[k] = if (sid != 0) index_by_native[sid] else null;
        }
        const pr_opt = prep_rune_by_name.get(rt.name);
        var allowed_opt: ?[]const []const u8 = null;
        var crystal_opt: ?[]const u8 = null;
        var physical_opt: ?PhysicalSpec = null;
        if (pr_opt) |pr| {
            crystal_opt = pr.id;
            if (pr.rune == 8 or pr.rune == 13) {
                physical_opt = .{ .power = 2, .recovery_rounds = 1 };
            }
            var allowed: std.ArrayList([]const u8) = .empty;
            // Ordered by party[0..52], then late_members whose seed rune matches
            var pr_allowed = std.StringHashMap(void).init(allocator);
            defer pr_allowed.deinit();
            for (pr.allowed_members) |m| try pr_allowed.put(m, {});
            for (party_order_0_52) |id| {
                if (pr_allowed.contains(id)) try allowed.append(allocator, id);
            }
            for (late_members) |lm| {
                if (lm.rune_name) |rn| {
                    if (std.mem.eql(u8, rn, rt.name)) {
                        var found = false;
                        for (allowed.items) |existing_id| {
                            if (std.mem.eql(u8, existing_id, lm.id)) {
                                found = true;
                                break;
                            }
                        }
                        if (!found) try allowed.append(allocator, lm.id);
                    }
                }
            }
            allowed_opt = try allowed.toOwnedSlice(allocator);
        }
        try runes_list.append(allocator, .{
            .id = if (jp or text.active_pal_translation != null) jp_rune_ids[rt_idx] else try runeSlugFromName(allocator, rt.name),
            .name = rt.name,
            .spell_names = s_names,
            .spells = s_idxs,
            .crystal = crystal_opt,
            .allowed_members = allowed_opt,
            .physical = physical_opt,
        });
    }

    // masked_rune_32 (Ted)
    try runes_list.append(allocator, .{
        .id = "masked_rune_32",
        .name = "??????",
        .spell_names = .{ "??????", "??????", "??????", "??????" },
        .spells = .{ null, null, null, null },
        .allowed_members = try allocator.dupe([]const u8, &.{"ted"}),
    });

    // Soul Eater (Hero)
    const se_rec = try catalog.vword(main_body, main_base, switch (layout.id) {
        .japan_1_1 => 0x8016C1C0,
        .japan_original => 0x8016C1C0 + 0x34FC,
        else => layout.data(item_tables.rune_name_ptr_va),
    });
    const se_name = if (jp) blk: {
        const off = try catalog.toOffset(main_base, se_rec, main_body.len);
        if (off + 14 > main_body.len) return error.SoulEaterNameMissing;
        var buf: [16]u8 = @splat(0);
        @memcpy(buf[0..14], main_body[off..][0..14]);
        const label = try japanese_text.itemName(allocator, &buf);
        if (label.len == 0) return error.SoulEaterNameMissing;
        break :blk label;
    } else (try catalog.nameAt(allocator, main_body, main_base, se_rec, 0x14)) orelse return error.SoulEaterNameMissing;
    var se_spell_names: [4][]const u8 = undefined;
    var se_spells: [4]?usize = undefined;
    const se_spell_off: u32 = if (jp) 0x15 else 0x1B;
    for (0..4) |tier| {
        const nid = try catalog.vbyte(main_body, main_base, se_rec + se_spell_off + @as(u32, @intCast(tier)));
        const idx = index_by_native[nid] orelse return error.MissingSoulEaterSpell;
        se_spells[tier] = idx;
        se_spell_names[tier] = spell_list.items[idx].name;
    }
    try runes_list.append(allocator, .{
        .id = "soul_eater",
        .name = se_name,
        .spell_names = se_spell_names,
        .spells = se_spells,
        .allowed_members = try allocator.dupe([]const u8, &.{"hero"}),
    });

    // Equipment: order from prep.equipment, filtered by party[0..52] + tunic/circlet/robe (late) + equipped on all catalogue members
    var eq_list: std.ArrayList(SystemEquipment) = .empty;
    for (prep.equipment) |eq| {
        var eq_allowed_set = std.StringHashMap(void).init(allocator);
        defer eq_allowed_set.deinit();
        for (eq.allowed_members) |m| try eq_allowed_set.put(m, {});
        var allowed: std.ArrayList([]const u8) = .empty;
        for (party_order_0_52) |id| {
            if (eq_allowed_set.contains(id)) try allowed.append(allocator, id);
        }
        const is_common_late = std.mem.eql(u8, eq.id, "tunic") or std.mem.eql(u8, eq.id, "circlet") or std.mem.eql(u8, eq.id, "robe");
        for (late_members) |lm| {
            var add_it = is_common_late and lm.is_late;
            if (!add_it) {
                for (lm.equipped_ids) |eid| {
                    if (std.mem.eql(u8, eid, eq.id)) {
                        add_it = true;
                        break;
                    }
                }
            }
            if (add_it) {
                var already = false;
                for (allowed.items) |x| {
                    if (std.mem.eql(u8, x, lm.id)) {
                        already = true;
                        break;
                    }
                }
                if (!already) try allowed.append(allocator, lm.id);
            }
        }
        try eq_list.append(allocator, .{
            .id = eq.id,
            .name = eq.name,
            .category = switch (eq.category) {
                .head => .head,
                .body => .body,
                .shield => .shield,
                .accessory => .accessory,
            },
            .bonuses = eq.bonuses,
            .allowed_members = try allowed.toOwnedSlice(allocator),
        });
    }

    var magic_thresholds: [4][9]u16 = undefined;
    const thresh_base: u32 = switch (layout.id) {
        .japan_1_1 => 0x8016C5E0,
        .japan_original => 0x8016C5E0 + 0x34FC,
        else => layout.data(magic.thresholds_va),
    };
    for (0..4) |tier| {
        for (0..9) |k| {
            magic_thresholds[tier][k] = try catalog.vbyte(main_body, main_base, thresh_base + @as(u32, @intCast(tier * 9 + k)));
        }
    }

    const unite0 = tables.tables.unites[0];
    return .{
        .spells = try spell_list.toOwnedSlice(allocator),
        .runes = try runes_list.toOwnedSlice(allocator),
        .magic_thresholds = magic_thresholds,
        .equipment = try eq_list.toOwnedSlice(allocator),
        .stat_growth = growth_tables.stat_table,
        .hp_growth = growth_tables.hp_table,
        .experience = growth_tables.xp_table,
        .unite = .{
            .name = unite0.name,
            .members = &.{ "pahn", "gremio" },
            .power = 2,
        },
        .additional_unites = .{
            .{
                .name = "Fisherman attack",
                .members = &.{ "tai_ho", "yam_koo" },
                .power = 3,
                .recovery_rounds = 1,
            },
        },
    };
}

pub const LateMemberInfo = struct {
    id: []const u8,
    rune_name: ?[]const u8,
    equipped_ids: []const []const u8,
    is_late: bool = true,
};

pub fn buildProtection(
    allocator: std.mem.Allocator,
    main_body: []const u8,
    b_data: []const u8,
    roster: []const char_content.SourceTemplate,
    play_resources: []const catalog.PlayResource,
) !Protection {
    return buildProtectionForLayout(allocator, main_body, b_data, roster, play_resources, .reference);
}

pub fn buildProtectionForLayout(
    allocator: std.mem.Allocator,
    main_body: []const u8,
    b_data: []const u8,
    roster: []const char_content.SourceTemplate,
    play_resources: []const catalog.PlayResource,
    layout: ps1.MainLayout,
) !Protection {
    var play_by_cid = std.AutoHashMap(u32, catalog.PlayResource).init(allocator);
    defer play_by_cid.deinit();
    for (play_resources) |r| try play_by_cid.put(r.character_id, r);

    var name_by_cid = std.AutoHashMap(u32, []const u8).init(allocator);
    defer name_by_cid.deinit();

    const chars = try allocator.alloc(ProtectionCharacter, roster.len);
    for (roster, chars) |tpl, *dst| {
        const res = play_by_cid.get(tpl.id) orelse return error.MissingPlayResource;
        const sid = if (layout.id.isJapanese() or text.active_pal_translation != null)
            @import("character_ids").partyKey(@intCast(tpl.id)) orelse return error.UnknownProtectionCharacter
        else
            try items.stableId(allocator, tpl.name.?);
        try name_by_cid.put(tpl.id, sid);
        dst.* = .{ .id = sid, .character_type = res.characterType() };
    }

    var pairs: std.ArrayList(ProtectionPair) = .empty;
    var off: usize = @intCast((switch (layout.id) {
        .japan_1_1 => @as(u32, 0x8016E728),
        .japan_original => @as(u32, 0x8016E728 + 0x34FC),
        else => layout.data(0x8016C814),
    }) - main_base);
    while (main_body[off] != 255) {
        const ward_id = main_body[off];
        const prot_id = main_body[off + 1];
        off += 2;
        try pairs.append(allocator, .{
            .ward = name_by_cid.get(ward_id) orelse return error.UnknownProtectionCharacter,
            .protector = name_by_cid.get(prot_id) orelse return error.UnknownProtectionCharacter,
        });
        if (pairs.items.len > 108) return error.UnterminatedProtectorTable;
    }

    const d_base: i64 = 0x80080000;
    const b_dir: i64 = std.mem.readInt(u32, b_data[0..4], .little);
    const b_shift: i64 = b_dir - 0x80081B84;
    const h0 = std.mem.readInt(u16, b_data[@intCast(0x8009EFD2 - d_base + b_shift)..][0..2], .little);
    const h1 = std.mem.readInt(u16, b_data[@intCast(0x8009EFE8 - d_base + b_shift)..][0..2], .little);
    const h2 = std.mem.readInt(u16, b_data[@intCast(0x8009F06E - d_base + b_shift)..][0..2], .little);
    const h3 = std.mem.readInt(u16, b_data[@intCast(0x8009F078 - d_base + b_shift)..][0..2], .little);
    const ward_dur_va: u32 = switch (layout.id) {
        .japan_1_1 => 0x8016E1D2,
        .japan_original => 0x8016E1D2 + 0x34FC,
        else => layout.data(0x8016C2BE),
    };
    const ward_dur = std.mem.readInt(u16, main_body[ward_dur_va - main_base ..][0..2], .little);

    return .{
        .characters = chars,
        .pairs = try pairs.toOwnedSlice(allocator),
        .hurt_duration = @as(u32, h0) + h1 + h2 + h3,
        .ward_return_duration = ward_dur,
    };
}

pub fn buildRoundStart(main_body: []const u8) !RoundStart {
    return buildRoundStartForLayout(main_body, .reference);
}

pub fn buildRoundStartForLayout(main_body: []const u8, layout: ps1.MainLayout) !RoundStart {
    if (layout.id == .japan_original) {
        // Original Japan (GCC 2.5.x) computes `% 3` via reciprocal multiplier 0x55555556.
        if (try catalog.vword(main_body, main_base, 0x800FC564) != 0x3C035555 or
            try catalog.vword(main_body, main_base, 0x800FC568) != 0x34635556 or
            try catalog.vword(main_body, main_base, 0x800FC720) != 0x3403001E)
        {
            return error.RoundStartInstructionChanged;
        }
        return .{ .camera_choices = 3, .selection_delay = 30 };
    }
    if (try catalog.vword(main_body, main_base, layout.battleCode(0x800F70A0)) != 0x34030003 or
        try catalog.vword(main_body, main_base, layout.battleCode(0x800F7288)) != 0x3403001E)
    {
        return error.RoundStartInstructionChanged;
    }
    return .{ .camera_choices = 3, .selection_delay = 30 };
}

pub fn computeMedicineTiming(
    allocator: std.mem.Allocator,
    id: []const u8,
    play_data: []const u8,
) !MedicineTiming {
    const sec = std.mem.readInt(u32, play_data[36..40], .little);
    const sel = [_]usize{ 13, 14, 15 };
    var art = try battle_art.decodeSectionArt(allocator, play_data, sec, 0, .{
        .animation_indices = &sel,
        .selected_poses_only = true,
        .axis_aligned_packet = true,
    });
    defer art.deinit(allocator);

    const animDur = struct {
        fn get(pairs: []const battle_art.AnimPair) u32 {
            var total: u32 = 0;
            for (pairs) |p| total += if (p.ticks == 0) 256 else p.ticks;
            return total;
        }
    }.get;
    const d13 = animDur(art.animations[13]);
    const d14 = animDur(art.animations[14]);
    const d15 = animDur(art.animations[15]);
    const start = d13 + d14 + 1;
    const pending = start + 30 + 1;
    const fade = (255 - 128 + 3) / 4;
    return .{
        .id = id,
        .target_start = start,
        .pending_tick = pending,
        .impact_tick = pending + 1,
        .target_release = pending + fade + 1,
        .owner_release = start + 60 + d15 - 1,
    };
}

test "encounter music and exp math" {
    try std.testing.expectEqual(EncounterMusic.normal, encounterMusic(0));
    try std.testing.expectEqual(EncounterMusic.boss, encounterMusic(0x40000000));
    var xp: [30]u32 = @splat(100);
    xp[14] = 600;
    try std.testing.expectEqual(@as(u32, 100), awardPerMember(&xp, &.{5}));
}
