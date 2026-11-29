//! Typed weapon, equipment compatibility and rune preparation definitions (C4).
const std = @import("std");
const item_tables = @import("item_tables_content");

pub const WeaponElement = enum { none, fire, water, earth, lightning, wind };
pub const WeaponRange = enum { short, long, medium };

pub const CharacterResourceHeader = struct {
    character_id: u32,
    id: []const u8,
    sprite_file: []const u8,
    resource_sha256: [64]u8,
    header_sha256: [64]u8,
    character_type: u8,
    equipment_kind_mask: u8,
    allowed_restricted_runes: [8]u8,
};

pub const CharacterWeapon = struct {
    id: u32,
    stable_id: []const u8,
    name: []const u8,
    weapon_id: u8,
    initial_level: u8,
    initial_power: u16,
    family: u8,
    range: u8,
    range_name: WeaponRange,
    element_code: u8,
    element: WeaponElement,
    names: [16][]const u8,
    powers: [16]u16,
    deltas: [16]i32,
    upgrade_costs: [16]u32,
    source_element_type: u8,
    source_fragment_counts: [5]u8,
};

pub const EquipmentCompatibility = struct {
    id: []const u8,
    source_item_id: u16,
    name: []const u8,
    category: item_tables.EquipmentCategory,
    bonuses: [8]i8,
    allowed_members: []const []const u8,
};

pub const RuneCompatibility = struct {
    rune: u16,
    crystal: u16,
    id: []const u8,
    name: []const u8,
    price: u32,
    restricted: bool,
    allowed_members: []const []const u8,
};

pub const PreparationData = struct {
    pub const schema_id = "suikoden-character-weapons/1";

    schema: []const u8 = schema_id,
    resources: []const CharacterResourceHeader,
    weapons: []const CharacterWeapon,
    equipment: []const EquipmentCompatibility,
    runes: []const RuneCompatibility,

    pub fn validate(self: PreparationData) !void {
        if (!std.mem.eql(u8, self.schema, schema_id)) return error.UnsupportedPreparationSchema;
        if (self.resources.len != 78 or self.weapons.len != 78) return error.InvalidCharacterCount;
        if (self.equipment.len != 58) return error.InvalidEquipmentCount;
        if (self.runes.len != 29) return error.InvalidRuneBindingCount;
        for (self.weapons) |w| {
            if (w.initial_level == 0 or w.initial_level > 16) return error.InvalidWeaponLevel;
            if (w.initial_power != w.powers[w.initial_level - 1]) return error.InvalidWeaponPower;
            for (w.names) |nm| {
                if (nm.len == 0) return error.EmptyWeaponName;
            }
            for (w.powers, w.deltas) |pwr, delta| {
                if (delta != @as(i32, pwr) - @as(i32, w.initial_power)) return error.InvalidWeaponDelta;
            }
        }
    }
};
