//! Typed source character template definitions (SLUS_002.92 78 x 0x50 new-game records).
//!
//! Preserves the distinction between source seed templates and runtime owned/recruited
//! party members. Uninterpreted fields (`spell_index0`, `opaque_17`, `opaque_1e`,
//! `opaque_tail`) are preserved as explicit opaque bytes without invented meanings.
const std = @import("std");

pub const template_count: usize = 78;
pub const inventory_capacity: usize = 9;
pub const max_level: u8 = 99;
pub const exp_per_level: u16 = 1000;

pub const InventorySeed = struct {
    id: u16,
    slot_flags: u8,
    uses: u8,
};

pub const SourceTemplate = struct {
    row: u8,
    id: u32,
    name: ?[]const u8,
    sprite_file: ?[]const u8,
    portrait_index: ?u16,
    hp_max: u16,
    hp_current: u16,
    /// Byte +0x08 (not yet proven as a spell slot; kept opaque).
    spell_index0: u8,
    /// Bytes +0x09..+0x0C: initial spell-tier charges (tiers 1..4).
    spell_charges: [4]u8,
    level: u8,
    experience: u16,
    stats: [6]u8,
    status: u8,
    opaque_17: u8,
    growth: [6]u8,
    opaque_1e: u8,
    inventory_count: u8,
    inventory: [inventory_capacity]InventorySeed,
    weapon_id: u8,
    weapon_level: u8,
    element_type: u8,
    element_coefficients: [5]u8,
    rune_id: u8,
    rune_locked: u8,
    opaque_tail: [2]u8,
};

pub const RosterTemplates = struct {
    pub const schema_id = "suikoden-character-templates/1";

    schema: []const u8 = schema_id,
    templates: []const SourceTemplate,

    pub fn validate(self: RosterTemplates) !void {
        if (!std.mem.eql(u8, self.schema, schema_id)) return error.UnsupportedTemplateSchema;
        if (self.templates.len != template_count) return error.InvalidTemplateCount;
        for (self.templates, 0..) |tpl, i| {
            if (tpl.row != i) return error.InvalidTemplateOrder;
            if (tpl.name == null or tpl.name.?.len == 0) return error.MissingCharacterName;
            if (tpl.sprite_file == null or tpl.sprite_file.?.len == 0) return error.MissingSpriteFile;
            if (tpl.level == 0 or tpl.level > max_level) return error.InvalidTemplateLevel;
            if (tpl.experience >= exp_per_level) return error.InvalidTemplateExperience;
            if (tpl.inventory_count > inventory_capacity) return error.InvalidTemplateInventoryCount;
            if (tpl.weapon_level == 0 or tpl.weapon_level > 16) return error.InvalidTemplateWeaponLevel;
            if (tpl.element_type > 5) return error.InvalidTemplateElementType;
            for (tpl.growth) |g| {
                if (g > 15) return error.InvalidTemplateGrowth;
            }
            for (self.templates[0..i]) |other| {
                if (other.id == tpl.id) return error.DuplicateCharacterId;
                if (std.mem.eql(u8, other.name.?, tpl.name.?)) return error.DuplicateCharacterName;
            }
        }
    }
};
