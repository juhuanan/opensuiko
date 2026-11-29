//! Typed item, equipment, weapon, rune, spell-name and unite definitions (C2).
//!
//! Represents disc-derived MAIN.EXE records without carrying runtime admission
//! policies or inventing unsupported item effects.
const std = @import("std");

pub const item_count: usize = 179;
pub const weapon_count: usize = 65;
pub const blacksmith_weapon_count: usize = 79;
pub const rune_record_count: usize = 31;
pub const rune_name_count: usize = 33;
pub const spell_name_count: usize = 33;
pub const unite_count: usize = 32;
pub const class_handler_count: usize = 58;

pub const EquipmentCategory = enum { head, body, shield, accessory };

pub const ItemEntry = struct {
    id: u16,
    name: []const u8,
    price: u32,
    flags: u16,
    class: u8,
    kind: u16,
    stride: i32,
    equipment_category: ?EquipmentCategory,
    equipment_type_mask: u8,
    restriction_flags: u16,
    bonuses: [8]i8,
    appraisal_tier: u8,
    usable: bool,
    requires_target: bool,
    battle_usable: bool,
    max_uses: u8,
    handler_index: u8,
};

pub const WeaponTier = struct {
    tier: u8,
    name: ?[]const u8,
    power_threshold: u8,
};

pub const PlayerWeapon = struct {
    id: u8,
    tiers: [3]WeaponTier,
};

pub const BlacksmithWeapon = struct {
    id: u8,
    name: []const u8,
    power_threshold: u8,
    sharpen_curve: u8,
};

pub const SharpenCurve = struct {
    id: u8,
    levels: [16]u16,
};

pub const RuneRecord = struct {
    index: u8,
    name: []const u8,
    class_word: u32,
    kind_word: u32,
    spell_ids: [4]u8,
};

pub const UniteRecord = struct {
    index: u8,
    name: []const u8,
    flags: u16,
    members: []const u8,
    member_count: u8,
    unite_id: u8,
};

pub const Tables = struct {
    items: [item_count]ItemEntry,
    class_handlers: [class_handler_count][2]u32,
    weapons: [weapon_count]PlayerWeapon,
    blacksmith_weapons: [blacksmith_weapon_count]BlacksmithWeapon,
    sharpen: [blacksmith_weapon_count]SharpenCurve,
    upgrade_costs: [16]u32,
    rune_names: [rune_name_count]?[]const u8,
    runes: [rune_record_count]RuneRecord,
    spell_names: [spell_name_count]?[]const u8,
    unites: [unite_count]UniteRecord,

    pub fn validate(self: Tables) !void {
        for (self.items, 1..) |item, id| {
            if (item.id != id or item.name.len == 0 or item.stride == 0) return error.InvalidItemTable;
        }
        for (self.weapons, 1..) |w, id| {
            if (w.id != id) return error.InvalidWeaponTable;
            if (w.tiers[1].power_threshold <= w.tiers[0].power_threshold) return error.InvalidWeaponCurve;
            if (w.tiers[2].power_threshold != 0) return error.InvalidWeaponCurve;
        }
        for (self.runes, 0..) |r, idx| {
            if (r.index != idx or r.name.len == 0) return error.InvalidRuneTable;
            for (r.spell_ids) |sid| {
                if (sid > spell_name_count) return error.InvalidRuneSpellId;
            }
        }
        for (self.unites, 0..) |u, idx| {
            if (u.index != idx or u.member_count == 0 or u.member_count > 4) return error.InvalidUniteTable;
            if (u.members.len != u.member_count) return error.InvalidUniteTable;
        }
    }
};
