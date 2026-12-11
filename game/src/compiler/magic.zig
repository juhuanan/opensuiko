//! Native magic, spell rules and rune-crystal compiler (C5).
//!
//! Ports `kit/tools/spell_rules.py` (`suikoden-battle-spell-rules/1`) and
//! `kit/tools/export_party_session_crystals.py` (`suikoden-party-rune-crystals/1`),
//! keeping semantic gameplay rules cleanly separated from spell animation and
//! visual-effect compilation.
const std = @import("std");
const source_input = @import("source_input.zig");
const catalog = @import("catalog.zig");
const content = @import("magic_content");
const item_tables = @import("item_tables.zig");
const items = @import("items.zig");
const japanese_text = @import("japanese_text.zig");
const text = @import("text.zig");
const prep_content = @import("preparation_content");
const ps1 = @import("ps1_release.zig");
const zon = @import("zon_fmt.zig");

const main_base = items.main_base;

pub const spell_ptr_va: u32 = 0x8016D33C;
pub const descriptor_size: u32 = 0x20;
pub const name_limit: usize = 0x16;
pub const flags_off: usize = 0x16;
pub const callback_off: usize = 0x1C;
pub const callback_to_init: u32 = 0x28;

pub const dmg_consumer_va: u32 = 0x80125B28;
pub const hp_gate_va: u32 = 0x800E1654;
pub const cure_va: u32 = 0x801204EC;
pub const status_set_va: u32 = 0x800E04DC;
pub const spend_charge_va: u32 = 0x800F5344;
pub const refill_va: u32 = 0x800CA60C;
pub const thresholds_va: u32 = 0x8016A60C;
pub const spell_menu_va: u32 = 0x800EF67C;
pub const aux_dispatch_record_va: u32 = 0x8016F234;

pub const field_use_bit: u16 = 8;
pub const unresisted_channel: u8 = 7;

const provenance = @import("compiler_provenance").sources;
pub const source_pin: source_input.Witness = .{
    .zon_sha256 = provenance.magic_catalogue.zon_sha256[0..64].*,
    .historical_sha256 = provenance.magic_catalogue.historical_sha256[0..64].*,
};

pub const Error = error{
    UnsupportedMagicCatalogue,
    InvalidSpellCount,
    SpellOrderMismatch,
    SpellNameMismatch,
    TargetClassMismatch,
    FieldUseMismatch,
    InvalidFieldSpellTarget,
    MultipleDamageCalls,
    DamageOperandsMissing,
    UnsupportedAffinityChannel,
    InstructionAssertionFailed,
    GuardianRecordChanged,
    CatalogueDisagreesWithSource,
    UnresolvedEffect,
    AmbiguousRuneName,
    MissingRuneMapping,
    CrystalIdentityMismatch,
    DuplicateRuneBinding,
    InvalidSpellNameByte,
    OutOfMemory,
};

pub const MagicCatalogue = struct {
    pub const Effect = struct {
        id: []const u8,
        name: []const u8,
        kind: []const u8,
        allies: bool,
        group: bool,
        power: u16 = 0,
        element: ?[]const u8 = null,
        field_use: bool = false,
        full_heal: ?bool = null,
        clear_status: ?bool = null,
        sleep_failure_percent: ?u8 = null,
    };
    pub const Spell = struct {
        id: []const u8,
        name: []const u8,
        field_use: bool,
        individual: bool,
        effect: ?Effect = null,
        unavailable: ?[]const u8 = null,
    };
    pub const Rune = struct {
        key: []const u8,
        name: []const u8,
        crystal_id: ?u16 = null,
    };

    schema: []const u8,
    spells: []const Spell,
    runes: []const Rune,
};

const DescriptorFacts = struct {
    descriptor: u32,
    name: []const u8,
    flags: u16,
    callback: u32,
    init: u32,
    region_end: u32,
};

const DamageSite = struct {
    call: u32,
    power: u16,
    variant: u16,
    channel: u8,
};

pub const DamageOperands = struct { channel: u8, power: u16 };

pub const CompiledSpell = struct {
    rule: content.SpellRule,
    descriptor: u32,
    callback: u32,
    initializer: u32,
    region_end: u32,
    damage_call: ?u32,
    damage_operands: ?DamageOperands,
    airborne_gate: ?[]const u8,
};

pub const Output = struct {
    rules: content.MagicRules,
    compiled_spells: [content.spell_count]CompiledSpell,
    main_lba: u64,
    main_size: u64,
    main_body_sha256: [64]u8,
    catalogue_sha256: [64]u8,
};

const channel_names = [8]?[]const u8{
    "fire",
    "water",
    "earth",
    "lightning",
    "wind",
    null,
    null,
    null,
};

const TargetMeta = struct {
    class_name: []const u8,
    side: []const u8,
    selection: []const u8,
};

const target_meta = [4]TargetMeta{
    .{ .class_name = "all_allies", .side = "ally", .selection = "all" },
    .{ .class_name = "all_enemies", .side = "enemy", .selection = "all" },
    .{ .class_name = "single_ally", .side = "ally", .selection = "single" },
    .{ .class_name = "single_enemy", .side = "enemy", .selection = "single" },
};

fn decodeSpellName(allocator: std.mem.Allocator, raw: []const u8) ![]const u8 {
    if (text.active_charmap != null) {
        const end = std.mem.indexOfScalar(u8, raw, 0) orelse raw.len;
        const raw_decoded = try text.decodeText(allocator, raw[0..end], 0);
        defer allocator.free(raw_decoded);
        const decoded = try allocator.dupe(u8, std.mem.trimEnd(u8, raw_decoded, " \t\r\n"));
        if (decoded.len == 0 or std.mem.indexOf(u8, decoded, "\\x") != null) return error.InvalidSpellNameByte;
        return decoded;
    }
    var out: std.ArrayList(u8) = .empty;
    for (raw) |v| {
        if (v == 0) break;
        if (v == 0x10) {
            try out.append(allocator, ' ');
        } else if (v >= 0x11 and v <= 0x2A) {
            try out.append(allocator, 'a' + (v - 0x11));
        } else if (v >= 0x2B and v <= 0x44) {
            try out.append(allocator, 'A' + (v - 0x2B));
        } else if (v >= 0x45 and v <= 0x4E) {
            try out.append(allocator, '0' + (v - 0x45));
        } else {
            return error.InvalidSpellNameByte;
        }
    }
    return out.toOwnedSlice(allocator);
}

fn jalTarget(ins: u32, pc: u32) ?u32 {
    if ((ins >> 26) != 3) return null;
    return (pc & 0xF0000000) | ((ins & 0x03FFFFFF) << 2);
}

fn ori(ins: u32) ?struct { rt: u8, imm: u16 } {
    if ((ins >> 26) != 0x0D or ((ins >> 21) & 0x1F) != 0) return null;
    return .{ .rt = @intCast((ins >> 16) & 0x1F), .imm = @intCast(ins & 0xFFFF) };
}

fn assertWordForLayout(body: []const u8, va: u32, expected: u32, layout: ps1.MainLayout) !void {
    if (layout.id == .japan_original) return;
    const shifted = if (layout.id == .japan_1_1) switch (va) {
        0x800E5A00...0x800E5AFF => va + 0x5844,
        0x80103300...0x801034FF => va + 0x5F5C,
        0x80104100...0x801042FF => va + 0x5F84,
        0x80105700...0x801057FF => va + 0x600C,
        0x8010B800...0x8010B9FF => va + 0x6340,
        0x80112600...0x801126FF => va + 0x6610,
        else => if (va < 0x800E8000) layout.midBattleCode(va) else layout.battleCode(va),
    } else if (va < 0x800E8000) layout.midBattleCode(va) else layout.battleCode(va);
    const got = try catalog.vword(body, main_base, shifted);
    if (layout.id == .north_america_1_1) {
        if (got != expected) return error.InstructionAssertionFailed;
    } else if ((expected >> 26) == 3) {
        if ((got >> 26) != 3) return error.InstructionAssertionFailed;
    } else if (expected == 0x8C42BE3C or expected == 0x3C068017 or expected == 0x24C6F234) {
        if ((got >> 16) != (expected >> 16)) return error.InstructionAssertionFailed;
    } else if (got != expected) {
        if (text.active_pal_translation == .spanish and switch (va) {
            0x80112694 => got == 0x94820028,
            0x8011269C => got == 0x00021843,
            0x801126A0 => got == 0x00230821,
            0x801126AC, 0x801126B0 => got == 0x00000000,
            else => false,
        }) return;
        return error.InstructionAssertionFailed;
    }
}

fn findDamageSite(body: []const u8, desc: DescriptorFacts, dmg_target: u32) !?DamageSite {
    var call_pc: ?u32 = null;
    var pc = desc.init;
    while (pc < desc.region_end) : (pc += 4) {
        const ins = try catalog.vword(body, main_base, pc);
        if (jalTarget(ins, pc) == dmg_target) {
            if (call_pc != null) return error.MultipleDamageCalls;
            call_pc = pc;
        }
    }
    const call = call_pc orelse return null;

    var power: ?u16 = null;
    var variant: ?u16 = null;
    var channel: ?u16 = null;
    const backs = [_]u32{ 4, 8, 12, 16, 20 };
    for (backs) |back| {
        const ins = try catalog.vword(body, main_base, call - back);
        if (ins == 0xAFA20010) {
            const prev = try catalog.vword(body, main_base, call - back - 4);
            if (ori(prev)) |parsed_prev| {
                if (parsed_prev.rt == 2) power = parsed_prev.imm;
            }
        }
        if (ori(ins)) |parsed| {
            if (parsed.rt == 4) {
                variant = parsed.imm;
            } else if (parsed.rt == 5) {
                channel = parsed.imm;
            }
        }
        if (ins == 0x00002821 and channel == null) channel = 0;
    }
    if (power == null) {
        const candidates = [_]u32{ call + 4, call - 4, call - 8, call - 12, call - 16, call - 20 };
        for (candidates) |store_pc| {
            const st = try catalog.vword(body, main_base, store_pc);
            if ((st & 0xFFE0FFFF) != 0xAFA00010) continue;
            const reg: u8 = @intCast((st >> 16) & 31);
            const limit: u32 = if (store_pc > desc.init + 160) store_pc - 160 else desc.init;
            var scan: u32 = store_pc;
            while (scan > limit) {
                scan -= 4;
                if (ori(try catalog.vword(body, main_base, scan))) |parsed_prev| {
                    if (parsed_prev.rt == reg) {
                        power = parsed_prev.imm;
                        break;
                    }
                }
            }
            if (power != null) break;
        }
    }

    const pwr = power orelse return error.DamageOperandsMissing;
    _ = variant orelse return error.DamageOperandsMissing;
    const ch = channel orelse return error.DamageOperandsMissing;
    if (ch >= 8) return error.UnsupportedAffinityChannel;

    return .{
        .call = call,
        .power = pwr,
        .variant = variant.?,
        .channel = @intCast(ch),
    };
}

fn elementToChannel(name: []const u8) !u8 {
    if (std.mem.eql(u8, name, "fire")) return 0;
    if (std.mem.eql(u8, name, "water")) return 1;
    if (std.mem.eql(u8, name, "earth")) return 2;
    if (std.mem.eql(u8, name, "lightning")) return 3;
    if (std.mem.eql(u8, name, "wind")) return 4;
    return error.UnsupportedAffinityChannel;
}

fn buildCatalogueSteps(allocator: std.mem.Allocator, eff: MagicCatalogue.Effect) ![]const content.SpellStep {
    if (std.mem.eql(u8, eff.kind, "damage")) {
        const ch = if (eff.element) |el| try elementToChannel(el) else unresisted_channel;
        const steps = try allocator.alloc(content.SpellStep, 1);
        steps[0] = .{
            .order = 0,
            .op = .damage,
            .target = if (!eff.group) "selected" else "all_enemies",
            .power = eff.power,
            .channel = ch,
            .channel_name = eff.element,
            .resisted = eff.element != null,
        };
        return steps;
    }
    if (std.mem.eql(u8, eff.kind, "heal")) {
        const clear_status = eff.clear_status orelse false;
        const n: usize = if (clear_status) 2 else 1;
        const steps = try allocator.alloc(content.SpellStep, n);
        const tgt = if (!eff.group) "selected" else "all_allies";
        const amt: content.HealAmount = if (eff.full_heal orelse false)
            .to_max
        else
            .{ .flat = eff.power };
        steps[0] = .{
            .order = 0,
            .op = .heal,
            .target = tgt,
            .amount = amt,
        };
        if (clear_status) {
            steps[1] = .{
                .order = 1,
                .op = .clear_status,
                .target = tgt,
            };
        }
        return steps;
    }
    if (std.mem.eql(u8, eff.kind, "revive")) {
        const clear_status = eff.clear_status orelse false;
        const n: usize = if (clear_status) 3 else 2;
        const steps = try allocator.alloc(content.SpellStep, n);
        const amt: content.HealAmount = if (eff.full_heal orelse false)
            .to_max
        else
            .{ .fraction = .{ .numerator = eff.power, .denominator = 100 } };
        steps[0] = .{ .order = 0, .op = .revive, .target = "all_allies" };
        steps[1] = .{ .order = 1, .op = .heal, .target = "all_allies", .amount = amt };
        if (clear_status) {
            steps[2] = .{ .order = 2, .op = .clear_status, .target = "all_allies" };
        }
        return steps;
    }
    if (std.mem.eql(u8, eff.kind, "sleep")) {
        const steps = try allocator.alloc(content.SpellStep, 1);
        steps[0] = .{
            .order = 0,
            .op = .sleep,
            .target = "all_enemies",
            .power = eff.power,
            .failure_percent = eff.sleep_failure_percent,
        };
        return steps;
    }
    if (std.mem.eql(u8, eff.kind, "skill_bonus_scale") or std.mem.eql(u8, eff.kind, "defense_bonus_scale")) {
        const field = if (std.mem.eql(u8, eff.kind, "skill_bonus_scale")) "skill" else "defense";
        const tgt = if (!eff.allies)
            "all_enemies"
        else if (eff.group)
            "all_allies"
        else
            "selected";
        const steps = try allocator.alloc(content.SpellStep, 1);
        steps[0] = .{
            .order = 0,
            .op = .scale_bonus,
            .target = tgt,
            .field = field,
            .percent = eff.power,
        };
        return steps;
    }
    if (std.mem.eql(u8, eff.kind, "protection")) {
        const steps = try allocator.alloc(content.SpellStep, 1);
        steps[0] = .{
            .order = 0,
            .op = .protection,
            .target = "selected",
            .power = eff.power,
            .status_class = 8,
            .duration = 2,
        };
        return steps;
    }
    if (std.mem.eql(u8, eff.kind, "cure")) {
        const tgt = if (!eff.group) "selected" else "all_allies";
        const amt: content.HealAmount = if (eff.full_heal orelse false)
            .to_max
        else
            .{ .flat = eff.power };
        const steps = try allocator.alloc(content.SpellStep, 2);
        steps[0] = .{ .order = 0, .op = .heal, .target = tgt, .amount = amt };
        steps[1] = .{ .order = 1, .op = .clear_status, .target = tgt };
        return steps;
    }
    return error.CatalogueDisagreesWithSource;
}

const AssertionPair = struct { va: u32, word: u32 };

const spell5_asserts = [_]AssertionPair{
    .{ .va = 0x801033D4, .word = 0x34020046 },
    .{ .va = 0x801033DC, .word = 0x34040001 },
    .{ .va = 0x801033E0, .word = 0x34050005 },
    .{ .va = 0x801033E8, .word = 0x0C0496CA },
    .{ .va = 0x801033F4, .word = 0x0C038595 },
};
const spell5_notes = [_][]const u8{
    "one selected enemy (target class 3)",
    "affinity channel 5 is a real coefficient column but has no name in the corpus; it is exported unnamed",
};

const spell6_asserts = [_]AssertionPair{
    .{ .va = 0x801041A8, .word = 0xA0400B85 },
    .{ .va = 0x801041B0, .word = 0x8C42BE3C },
    .{ .va = 0x801041BC, .word = 0x84450B50 },
    .{ .va = 0x801041C0, .word = 0x34020003 },
    .{ .va = 0x801041F4, .word = 0x0C038595 },
    .{ .va = 0x801041FC, .word = 0x0C04813B },
    .{ .va = 0x80104200, .word = 0x02002021 },
};
const spell6_notes = [_][]const u8{
    "one selected ally (target class 2)",
    "source order: clear the KO byte, heal max_hp/3, then run the general cure",
    "the heal reads 0xB50 (+0x10), which the HP gate compares as the maximum because 0xB52 (+0x12) is current HP",
};

const spell8_asserts = [_]AssertionPair{
    .{ .va = 0x80105720, .word = 0x00511021 },
    .{ .va = 0x8010572C, .word = 0x1062000B },
    .{ .va = 0x80105734, .word = 0x340201F4 },
    .{ .va = 0x8010573C, .word = 0x34040004 },
    .{ .va = 0x80105740, .word = 0x34050005 },
    .{ .va = 0x80105748, .word = 0x0C0496CA },
    .{ .va = 0x80105754, .word = 0x0C038595 },
};
const spell8_notes = [_][]const u8{
    "all living enemies (target class 1); the loop skips the +0x45 KO byte",
    "affinity channel 5 is the same unnamed column as Scolding",
    "the impact region writes no status, and no timed status setter is called, so no charm effect is claimed",
};

const spell25_asserts = [_]AssertionPair{
    .{ .va = 0x801142F0, .word = 0xAFA20010 },
    .{ .va = 0x80114308, .word = 0x14400005 },
    .{ .va = 0x80114320, .word = 0x96620026 },
    .{ .va = 0x80114328, .word = 0x30424000 },
    .{ .va = 0x8011436C, .word = 0xA0A00052 },
    .{ .va = 0x80114384, .word = 0xA0440B85 },
    .{ .va = 0x80114398, .word = 0xA0440B86 },
};
const spell25_notes = [_][]const u8{
    "one selected enemy (target class 3)",
    "the source target flag 0x4000 blocks the instant KO; the flag name is not established, only its bit and address",
    "on success HP is not changed: the ko path decrements the living count, clears unit+0x52, and sets the KO and down bytes",
    "the damage consumer call before the branch is the nonzero probe; its element-7 result is never applied on the ko path",
};

const spell27_asserts = [_]AssertionPair{
    .{ .va = 0x80116058, .word = 0x90420B85 },
    .{ .va = 0x801160A8, .word = 0x94420026 },
    .{ .va = 0x801160B0, .word = 0x30424000 },
    .{ .va = 0x801160D0, .word = 0xA0400052 },
    .{ .va = 0x801160E4, .word = 0xA0550B85 },
    .{ .va = 0x801160F8, .word = 0xA0550B86 },
};
const spell27_notes = [_][]const u8{
    "all living enemies (target class 1)",
    "same bit-0x4000 immunity and the same per-target KO writes as Deadly Fingertips",
};

const spell31_asserts = [_]AssertionPair{
    .{ .va = 0x8010B87C, .word = 0x34100054 },
    .{ .va = 0x8010B898, .word = 0x14400006 },
    .{ .va = 0x8010B8A8, .word = 0x2405FE0C },
    .{ .va = 0x8010B8AC, .word = 0x0C04813B },
    .{ .va = 0x8010B904, .word = 0x340201F4 },
    .{ .va = 0x8010B910, .word = 0x34050004 },
    .{ .va = 0x8010B918, .word = 0x0C0496CA },
    .{ .va = 0x8010B924, .word = 0x0C038595 },
};
const spell31_notes = [_][]const u8{
    "mixed sides: all living allies first, then all living enemies",
    "the ally pass heals the flat 500 then cures; the enemy pass damages the flat 500 with affinity channel 4 (wind)",
    "no revive: both loops skip the KO byte",
};

const spell33_asserts = [_]AssertionPair{
    .{ .va = 0x80112684, .word = 0x90A20B85 },
    .{ .va = 0x80112694, .word = 0x84820042 },
    .{ .va = 0x8011269C, .word = 0x00021840 },
    .{ .va = 0x801126A0, .word = 0x00621821 },
    .{ .va = 0x801126AC, .word = 0x00031843 },
    .{ .va = 0x801126B0, .word = 0xA4830042 },
    .{ .va = 0x80112600, .word = 0x3C068017 },
    .{ .va = 0x80112604, .word = 0x24C6F234 },
    .{ .va = 0x80112608, .word = 0x0C038E08 },
    .{ .va = 0x800E5A60, .word = 0xA0490004 },
    .{ .va = 0x800E5A70, .word = 0xA0480005 },
};
const spell33_notes = [_][]const u8{
    "the only state-changing sequence is the defence-bonus scale over living allies: lh +0x42, \u{00d7}3/2 truncating toward zero, store",
    "the scale multiplies the current temporary bonus column, so a clean zero bonus stays zero (the same scoped clean-state result Clay Guardian has)",
    "the shared record 0x8016F234 selects idle animation, waits, changes packet CLUT/RGB, restores them and terminates; its complete chain contains no rule callback",
};

fn buildSevenSpell(
    allocator: std.mem.Allocator,
    sid: usize,
    body: []const u8,
    site: ?DamageSite,
    layout: ps1.MainLayout,
) !struct {
    family: []const u8,
    status: []const u8,
    steps: []const content.SpellStep,
    notes: []const []const u8,
} {
    switch (sid) {
        5 => {
            for (spell5_asserts) |a| try assertWordForLayout(body, a.va, a.word, layout);
            const s = site orelse return error.DamageOperandsMissing;
            const steps = try allocator.alloc(content.SpellStep, 1);
            steps[0] = .{
                .order = 0,
                .op = .damage,
                .target = "selected",
                .power = s.power,
                .channel = s.channel,
                .channel_name = null,
                .resisted = true,
            };
            return .{ .family = "damage", .status = "supported", .steps = steps, .notes = &spell5_notes };
        },
        6 => {
            for (spell6_asserts) |a| try assertWordForLayout(body, a.va, a.word, layout);
            const steps = try allocator.alloc(content.SpellStep, 3);
            steps[0] = .{ .order = 0, .op = .revive, .target = "selected" };
            steps[1] = .{
                .order = 1,
                .op = .heal,
                .target = "selected",
                .amount = .{ .max_fraction = .{ .numerator = 1, .denominator = 3 } },
            };
            steps[2] = .{ .order = 2, .op = .clear_status, .target = "selected" };
            return .{ .family = "revive", .status = "supported", .steps = steps, .notes = &spell6_notes };
        },
        8 => {
            for (spell8_asserts) |a| try assertWordForLayout(body, a.va, a.word, layout);
            const s = site orelse return error.DamageOperandsMissing;
            const steps = try allocator.alloc(content.SpellStep, 1);
            steps[0] = .{
                .order = 0,
                .op = .damage,
                .target = "all_enemies",
                .power = s.power,
                .channel = s.channel,
                .channel_name = null,
                .resisted = true,
            };
            return .{ .family = "damage", .status = "supported", .steps = steps, .notes = &spell8_notes };
        },
        25 => {
            for (spell25_asserts) |a| try assertWordForLayout(body, a.va, a.word, layout);
            const steps = try allocator.alloc(content.SpellStep, 1);
            steps[0] = .{ .order = 0, .op = .instant_ko, .target = "selected", .immune_flag = 0x4000 };
            return .{ .family = "instant_ko", .status = "supported", .steps = steps, .notes = &spell25_notes };
        },
        27 => {
            for (spell27_asserts) |a| try assertWordForLayout(body, a.va, a.word, layout);
            const steps = try allocator.alloc(content.SpellStep, 1);
            steps[0] = .{ .order = 0, .op = .instant_ko, .target = "all_enemies", .immune_flag = 0x4000 };
            return .{ .family = "instant_ko", .status = "supported", .steps = steps, .notes = &spell27_notes };
        },
        31 => {
            for (spell31_asserts) |a| try assertWordForLayout(body, a.va, a.word, layout);
            const s = site orelse return error.DamageOperandsMissing;
            const steps = try allocator.alloc(content.SpellStep, 3);
            steps[0] = .{ .order = 0, .op = .heal, .target = "all_allies", .amount = .{ .flat = 500 } };
            steps[1] = .{ .order = 1, .op = .clear_status, .target = "all_allies" };
            steps[2] = .{
                .order = 2,
                .op = .damage,
                .target = "all_enemies",
                .power = s.power,
                .channel = s.channel,
                .channel_name = channel_names[s.channel],
                .resisted = true,
            };
            return .{ .family = "heal_and_damage", .status = "supported", .steps = steps, .notes = &spell31_notes };
        },
        33 => {
            for (spell33_asserts) |a| try assertWordForLayout(body, a.va, a.word, layout);
            const steps = try allocator.alloc(content.SpellStep, 1);
            steps[0] = .{
                .order = 0,
                .op = .scale_bonus,
                .target = "all_allies",
                .field = "defense",
                .percent = 150,
            };
            return .{ .family = "defense_bonus_scale", .status = "supported", .steps = steps, .notes = &spell33_notes };
        },
        else => unreachable,
    }
}

pub fn compile(
    allocator: std.mem.Allocator,
    main_exe: catalog.ExeImage,
    tables: item_tables.Output,
    rune_bindings: []const prep_content.RuneCompatibility,
    magic_bytes: []const u8,
) !Output {
    return compileForLayout(allocator, main_exe, tables, rune_bindings, magic_bytes, .reference);
}

pub fn compileForLayout(
    allocator: std.mem.Allocator,
    main_exe: catalog.ExeImage,
    tables: item_tables.Output,
    rune_bindings: []const prep_content.RuneCompatibility,
    magic_bytes: []const u8,
    layout: ps1.MainLayout,
) !Output {
    const catalogue = try source_input.read(MagicCatalogue, allocator, magic_bytes);
    if (!std.mem.eql(u8, catalogue.schema, "suikoden-magic-actions-catalogue/1") or catalogue.spells.len != content.spell_count) {
        return error.UnsupportedMagicCatalogue;
    }

    const body = main_exe.body;
    const jp = layout.id.isJapanese();
    const spell_table_va: u32 = switch (layout.id) {
        .japan_1_1 => 0x8016F218,
        .japan_original => 0x8016F218 + 0x34FC,
        else => layout.data(spell_ptr_va),
    };
    const desc_size: usize = if (jp) 0x18 else descriptor_size;
    const desc_flags_off: usize = if (jp) 0x10 else flags_off;
    const desc_cb_off: usize = if (jp) 0x14 else callback_off;

    // Extract descriptor headers for spells 1..33 and sort by init VA to bound scan regions.
    var descs: [content.spell_count]DescriptorFacts = undefined;
    for (1..content.spell_count + 1) |sid| {
        const ptr = try catalog.vword(body, main_base, spell_table_va + 4 * @as(u32, @intCast(sid)));
        const off = try catalog.toOffset(main_base, ptr, body.len);
        if (off + desc_size > body.len) return error.CatalogueDisagreesWithSource;
        const raw = body[off .. off + desc_size];
        const cb = try catalog.readU32(raw, desc_cb_off);
        descs[sid - 1] = .{
            .descriptor = ptr,
            .name = if (jp) try japanese_text.itemName(allocator, raw[0..16]) else try decodeSpellName(allocator, raw[0..name_limit]),
            .flags = try catalog.readU16(raw, desc_flags_off),
            .callback = cb,
            .init = cb + callback_to_init,
            .region_end = 0,
        };
    }
    var order: [content.spell_count]usize = undefined;
    for (0..content.spell_count) |i| order[i] = i;
    const OrderSort = struct {
        d: *const [content.spell_count]DescriptorFacts,
        fn less(self: @This(), a: usize, b: usize) bool {
            return self.d[a].init < self.d[b].init;
        }
    };
    std.mem.sort(usize, &order, OrderSort{ .d = &descs }, OrderSort.less);
    const body_end_va: u32 = main_base + @as(u32, @intCast(body.len));
    for (order, 0..) |idx, pos| {
        descs[idx].region_end = if (pos + 1 < content.spell_count) descs[order[pos + 1]].init else body_end_va;
    }

    var rules_spells: [content.spell_count]content.SpellRule = undefined;
    var compiled_spells: [content.spell_count]CompiledSpell = undefined;

    for (1..content.spell_count + 1) |sid| {
        const cat = catalogue.spells[sid - 1];
        const expected_id = try std.fmt.allocPrint(allocator, "spell_{d}", .{sid});
        if (!std.mem.eql(u8, cat.id, expected_id)) return error.SpellOrderMismatch;
        const desc = descs[sid - 1];
        const expected_name = if (layout.id == .north_america_1_0 and sid == 11)
            catalogue.spells[11].name
        else if (layout.id == .north_america_1_0 and sid == 12)
            catalogue.spells[10].name
        else
            cat.name;
        if (!jp and text.active_pal_translation == null and !std.mem.eql(u8, desc.name, expected_name)) return error.SpellNameMismatch;

        const klass_idx: u2 = @intCast(desc.flags & 3);
        const tm = target_meta[klass_idx];
        const expected_group = std.mem.eql(u8, tm.selection, "all");
        if (cat.individual == expected_group) return error.TargetClassMismatch;

        const field_use = (desc.flags & field_use_bit) != 0;
        if (field_use != cat.field_use) return error.FieldUseMismatch;
        if (field_use and !std.mem.eql(u8, tm.side, "ally")) return error.InvalidFieldSpellTarget;

        const site = try findDamageSite(body, desc, layout.battleCode(dmg_consumer_va));

        var family: []const u8 = undefined;
        var status: []const u8 = undefined;
        var family_source: []const u8 = undefined;
        var steps: []const content.SpellStep = undefined;
        var notes: []const []const u8 = &.{};
        var damage_call: ?u32 = null;
        var damage_operands: ?DamageOperands = null;

        const is_seven = switch (sid) {
            5, 6, 8, 25, 27, 31, 33 => true,
            else => false,
        };
        if (is_seven) {
            const seven = try buildSevenSpell(allocator, sid, body, site, layout);
            family = seven.family;
            status = seven.status;
            family_source = "spell_rules.static";
            steps = seven.steps;
            notes = seven.notes;
            if (site) |s| damage_call = s.call;
        } else {
            const eff = cat.effect orelse return error.UnresolvedEffect;
            family = eff.kind;
            status = "supported";
            family_source = "d.catalogue";
            steps = try buildCatalogueSteps(allocator, eff);
            if (site) |s| {
                if (!std.mem.eql(u8, eff.kind, "damage") or s.power != eff.power) {
                    return error.CatalogueDisagreesWithSource;
                }
                if (eff.element) |el| {
                    const ch_name = channel_names[s.channel] orelse return error.CatalogueDisagreesWithSource;
                    if (!std.mem.eql(u8, ch_name, el)) return error.CatalogueDisagreesWithSource;
                }
                damage_call = s.call;
                damage_operands = .{ .channel = s.channel, .power = s.power };
            }
        }

        var airborne_gate: ?[]const u8 = null;
        if (sid == 22) {
            try assertWordForLayout(body, 0x80113464, 0x94420026, layout);
            try assertWordForLayout(body, 0x8011346C, 0x30420020, layout);
            try assertWordForLayout(body, 0x80113470, 0x1440000F, layout);
            const mutable_steps = try allocator.dupe(content.SpellStep, steps);
            mutable_steps[0].airborne_immune = true;
            steps = mutable_steps;
            airborne_gate = "0x80113464..0x80113470";
        }

        const rule = content.SpellRule{
            .native_id = @intCast(sid),
            .id = cat.id,
            .name = desc.name,
            .target_class = @fromBackingInt(@intCast(klass_idx)),
            .target_class_name = tm.class_name,
            .target_side = tm.side,
            .selection = tm.selection,
            .field_use = field_use,
            .family = family,
            .family_source = family_source,
            .status = status,
            .steps = steps,
            .notes = notes,
            .blocker = null,
        };
        rules_spells[sid - 1] = rule;
        compiled_spells[sid - 1] = .{
            .rule = rule,
            .descriptor = desc.descriptor,
            .callback = desc.callback,
            .initializer = desc.init,
            .region_end = desc.region_end,
            .damage_call = damage_call,
            .damage_operands = damage_operands,
            .airborne_gate = airborne_gate,
        };
    }

    // Charge refill thresholds (4 rows x 9 u8) and spend/dispatch assertions.
    var thresholds: [4][9]u8 = undefined;
    const thresh_off = try catalog.toOffset(main_base, switch (layout.id) {
        .japan_1_1 => 0x8016C5E0,
        .japan_original => 0x8016C5E0 + 0x34FC,
        else => layout.data(thresholds_va),
    }, body.len);
    if (thresh_off + 36 > body.len) return error.CatalogueDisagreesWithSource;
    for (0..4) |tier| {
        @memcpy(&thresholds[tier], body[thresh_off + 9 * tier .. thresh_off + 9 * (tier + 1)]);
    }
    try assertWordForLayout(body, 0x800F5370, 0x90620008, layout);
    try assertWordForLayout(body, 0x800F5378, 0x10400005, layout);
    try assertWordForLayout(body, 0x800F538C, 0xA0620008, layout);
    try assertWordForLayout(body, 0x800F56FC, 0x0C03D4D1, layout);

    // Shared Guardian visual response check (`AUX_DISPATCH_RECORD`).
    const aux_expected = [_]u16{ 4, 0, 3, 2, 38, 41, 255, 255, 64, 3, 48, 41, 128, 128, 128, 39, 0, 0 };
    const aux_off = try catalog.toOffset(main_base, switch (layout.id) {
        .japan_1_1 => 0x80170FDC,
        .japan_original => 0x80170FDC + 0x34FC,
        else => layout.data(aux_dispatch_record_va),
    }, body.len);
    for (aux_expected, 0..) |exp, idx| {
        const got = try catalog.readU16(body, aux_off + 2 * idx);
        if (got != exp) return error.GuardianRecordChanged;
    }

    var channels: [8]content.AffinityChannel = undefined;
    for (0..8) |c| {
        channels[c] = .{
            .channel = @intCast(c),
            .name = channel_names[c],
            .resisted = c != unresisted_channel,
        };
    }

    // Rune crystal bindings bridging `preparation.rune_bindings()` and `catalogue.runes`.
    if (rune_bindings.len != content.rune_binding_count) return error.MissingRuneMapping;
    var rune_addr_to_name = std.AutoHashMap(u32, []const u8).init(allocator);
    defer rune_addr_to_name.deinit();
    for (tables.tables.runes, tables.provenance.rune_addrs) |r, addr| {
        try rune_addr_to_name.put(addr, r.name);
    }
    var cat_by_name = std.StringHashMap(MagicCatalogue.Rune).init(allocator);
    defer cat_by_name.deinit();
    var cat_by_crystal = std.AutoHashMap(u16, MagicCatalogue.Rune).init(allocator);
    defer cat_by_crystal.deinit();
    for (catalogue.runes) |r| {
        const res = try cat_by_name.getOrPut(r.name);
        if (res.found_existing) return error.AmbiguousRuneName;
        res.value_ptr.* = r;
        if (r.crystal_id) |cid| try cat_by_crystal.put(cid, r);
    }

    var crystal_bindings: [content.rune_binding_count]content.RuneCrystalBinding = undefined;
    var seen_keys = std.StringHashMap(void).init(allocator);
    defer seen_keys.deinit();
    const rune_ptrs_va: u32 = switch (layout.id) {
        .japan_1_1 => 0x8016C1BC,
        .japan_original => 0x8016C1BC + 0x34FC,
        else => layout.data(item_tables.rune_name_count_word_va),
    };
    for (rune_bindings, 0..) |rb, i| {
        const rune_ptr = try catalog.vword(body, main_base, rune_ptrs_va + 4 * @as(u32, rb.rune));
        const rune_name = rune_addr_to_name.get(rune_ptr) orelse return error.MissingRuneMapping;
        const cat_rune = if (jp or text.active_pal_translation != null)
            cat_by_crystal.get(rb.crystal) orelse return error.MissingRuneMapping
        else
            cat_by_name.get(rune_name) orelse return error.MissingRuneMapping;
        const cat_crystal = cat_rune.crystal_id orelse return error.CrystalIdentityMismatch;
        if (cat_crystal != rb.crystal) return error.CrystalIdentityMismatch;
        const seen = try seen_keys.getOrPut(cat_rune.key);
        if (seen.found_existing) return error.DuplicateRuneBinding;
        crystal_bindings[i] = .{
            .rune_id = cat_rune.key,
            .source_item_id = rb.crystal,
            .item_id = rb.id,
            .item_name = rb.name,
        };
    }

    const rules = content.MagicRules{
        .thresholds = thresholds,
        .affinity_channels = channels,
        .spells = rules_spells,
        .crystal_bindings = crystal_bindings,
    };
    try rules.validate();

    return .{
        .rules = rules,
        .compiled_spells = compiled_spells,
        .main_lba = main_exe.lba,
        .main_size = main_exe.size,
        .main_body_sha256 = main_exe.body_sha256,
        .catalogue_sha256 = source_pin.sourceDigest(magic_bytes),
    };
}

fn hexVa(allocator: std.mem.Allocator, va: u32) ![]const u8 {
    return std.fmt.allocPrint(allocator, "0x{X:0>8}", .{va});
}

/// Emit `battle_systems/spell_rules.zon` (`suikoden-battle-spell-rules/1`).
pub fn emitSpellRulesZon(allocator: std.mem.Allocator, out_data: Output) ![]const u8 {
    const TargetEntry = struct { name: []const u8, selection: []const u8, side: []const u8 };
    const SpellRow = struct {
        blocker: ?[]const u8,
        callback: []const u8,
        descriptor: []const u8,
        evidence: struct {
            airborne_gate: ?[]const u8 = null,
            damage_call: ?[]const u8 = null,
            damage_operands: ?DamageOperands = null,
        },
        family: []const u8,
        family_source: []const u8,
        field_use: bool,
        id: []const u8,
        initializer: []const u8,
        name: []const u8,
        native_id: u16,
        notes: []const []const u8,
        region_end: []const u8,
        selection: []const u8,
        status: []const u8,
        steps: []const content.SpellStep,
        target_class: content.TargetClass,
        target_class_name: []const u8,
        target_side: []const u8,
    };
    const spells_out = try allocator.alloc(SpellRow, out_data.compiled_spells.len);
    for (out_data.compiled_spells, spells_out) |sp, *dst| {
        const r = sp.rule;
        dst.* = .{
            .blocker = r.blocker,
            .callback = try hexVa(allocator, sp.callback),
            .descriptor = try hexVa(allocator, sp.descriptor),
            .evidence = .{
                .airborne_gate = sp.airborne_gate,
                .damage_call = if (sp.damage_call) |dc| try hexVa(allocator, dc) else null,
                .damage_operands = if (!std.mem.eql(u8, r.family_source, "spell_rules.static")) sp.damage_operands else null,
            },
            .family = r.family,
            .family_source = r.family_source,
            .field_use = r.field_use,
            .id = r.id,
            .initializer = try hexVa(allocator, sp.initializer),
            .name = r.name,
            .native_id = r.native_id,
            .notes = r.notes,
            .region_end = try hexVa(allocator, sp.region_end),
            .selection = r.selection,
            .status = r.status,
            .steps = r.steps,
            .target_class = r.target_class,
            .target_class_name = r.target_class_name,
            .target_side = r.target_side,
        };
    }
    var targets: [4]TargetEntry = undefined;
    for (target_meta, &targets) |tm, *dst| {
        dst.* = .{ .name = tm.class_name, .selection = tm.selection, .side = tm.side };
    }
    return zon.stringifyAlloc(allocator, .{
        .affinity_channels = out_data.rules.affinity_channels,
        .d_contract = .{
            .catalogue_sha256 = provenance.magic_catalogue.historical_sha256,
            .commit = provenance.spell_rules.commit,
            .contract_sha256 = provenance.spell_rules.contract_sha256,
            .family_version = 2,
            .targeting_sha256 = provenance.spell_rules.targeting_sha256,
            .version = 1,
        },
        .damage = .{
            .affinity_source = "target record +0x20 + channel; 0 = neutral, 1 = weak (x2), 2 = resistant (/2, truncating), 3 = immune (0)",
            .caster_magic_source = "caster scene slot +0x2C read as an unsigned halfword and halved",
            .consumer = try hexVa(allocator, dmg_consumer_va),
            .formula = "base = power + caster.magic / 2; resisted channels multiply base by the target affinity coefficient",
            .unresisted_channel = unresisted_channel,
            .unresisted_rule = "channel 7 returns the base before the coefficient read",
        },
        .hp_gate = .{
            .fields = .{ .hp = "+0x12", .max_hp = "+0x10", .status = "+0x4A", .status_protection_bit = 0x8000 },
            .routine = try hexVa(allocator, hp_gate_va),
            .rule = "a negative change heals, a positive change damages, the protection bit zeroes the change and returns -1",
        },
        .ordering = .{
            .mixed_sides = "Shining Wind resolves its ally steps before its enemy steps",
            .steps = "steps run in the exported order for each target; a target that appears in several steps keeps one cumulative change record",
            .targets = "ascending scene slot order (0xB40 + 84 * slot), KO targets skipped by group loops",
        },
        .pack = "battle-spell-rules",
        .presentation = .{
            .code = "presentation_correction_unavailable",
            .detail = "The reviewed spell-presentation correction is not present in this repository, so no spell presentation identity, frame, plane residency or audio binding is reviewed. Rule readiness below is independent of it: no presentation field is derived and no substitute is synthesised. Any presentation integration must supply the 33 identity-to-frames binding, valid slot range, page lifetime and impact/finish/termination before any presentation consumer is wired.",
            .owner = "magic_actions",
            .package = "spell_presentation",
            .required_interface = "spell_identity_to_presentation_frames_and_audio",
            .status = "unavailable",
        },
        .schema = content.MagicRules.schema_id,
        .source = .{
            .descriptor_table = try hexVa(allocator, spell_ptr_va),
            .file = "MAIN.EXE",
            .header = catalog.psx_header_size,
            .image_sha256 = try allocator.dupe(u8, &out_data.main_body_sha256),
            .lba = out_data.main_lba,
            .size = out_data.main_size,
        },
        .spells = spells_out,
        .status = .{
            .cure = try hexVa(allocator, cure_va),
            .cure_classes = .{ 0, 1, 2, 3, 4, 5, 6 },
            .excluded_classes = .{ 7, 8 },
            .ordering = "spells that both change HP and cure run the HP change first, then the cure; damage spells do not cure",
            .setter = try hexVa(allocator, status_set_va),
        },
        .target_classes = .{
            .@"0" = targets[0],
            .@"1" = targets[1],
            .@"2" = targets[2],
            .@"3" = targets[3],
        },
        .tier_charge = .{
            .counter_record = "persistent character record +0x08 + tier (tiers 1..4 -> 0x09..0x0C)",
            .dispatch_boundary = .{
                .note = "the accepted C/D contract commits charge and effects at one impact boundary; the port preserves one charge per cast and the nonzero-only decrement, and records the source split boundary here rather than changing the contract silently",
                .rule = "the magic dispatcher spends the tier charge before dispatching the action callback",
                .site = "0x800F56E8..0x800F571C",
            },
            .menu_reader = try hexVa(allocator, spell_menu_va),
            .menu_rule = "the spell menu suppresses a tier whose counter is zero, so insufficient charge is not selectable",
            .refill_routine = try hexVa(allocator, refill_va),
            .refill_rule = "one charge per threshold the MGC stat (+0x14) is strictly greater than; equality earns nothing",
            .spend_routine = try hexVa(allocator, spend_charge_va),
            .spend_rule = "decrement 0x08+tier only when the counter is nonzero; a zero counter is never made negative",
            .threshold_table = try hexVa(allocator, thresholds_va),
            .thresholds = out_data.rules.thresholds,
        },
        .tier_source = "rune record +0x1B..+0x1E: four 1-based spell ids, slot index 0..3 is the tier",
    });
}

/// Emit `party_session/crystals.zon` (`suikoden-party-rune-crystals/1`).
pub fn emitCrystalsZon(allocator: std.mem.Allocator, out_data: Output) ![]const u8 {
    return zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-party-rune-crystals/1",
        .magic_sha256 = try allocator.dupe(u8, &out_data.catalogue_sha256),
        .source = "preparation.rune_bindings; item_tables.runes; MAIN 0x8016B080",
        .bindings = out_data.rules.crystal_bindings,
    });
}

test "decodeSpellName handles uppercase, lowercase, digits and spaces" {
    const allocator = std.testing.allocator;
    // "Fire 2" -> F=0x2B+5=0x30, i=0x11+8=0x19, r=0x11+17=0x22, e=0x11+4=0x15, ' '=0x10, '2'=0x45+2=0x47
    const bytes = [_]u8{ 0x30, 0x19, 0x22, 0x15, 0x10, 0x47, 0x00, 0xFF };
    const decoded = try decodeSpellName(allocator, &bytes);
    defer allocator.free(decoded);
    try std.testing.expectEqualStrings("Fire 2", decoded);
}
