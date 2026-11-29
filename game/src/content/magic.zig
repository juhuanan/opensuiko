//! Typed magic, spell rule, charge threshold and rune-crystal definitions (C5).
//!
//! Keeps semantic gameplay rules cleanly separated from spell animation and
//! visual-effect compilation.
const std = @import("std");

pub const spell_count: usize = 33;
pub const rune_binding_count: usize = 29;

pub const TargetClass = enum(u2) {
    all_allies = 0,
    all_enemies = 1,
    single_ally = 2,
    single_enemy = 3,
};

pub const AffinityChannel = struct {
    channel: u8,
    name: ?[]const u8,
    resisted: bool,
};

pub const StepOp = enum {
    damage,
    heal,
    revive,
    clear_status,
    sleep,
    scale_bonus,
    protection,
    instant_ko,
};

pub const HealAmount = union(enum) {
    to_max,
    flat: u16,
    fraction: struct { numerator: u16, denominator: u16 },
    max_fraction: struct { numerator: u16, denominator: u16 },
};

pub const SpellStep = struct {
    order: u8,
    op: StepOp,
    target: []const u8,
    power: ?u16 = null,
    channel: ?u8 = null,
    channel_name: ?[]const u8 = null,
    resisted: ?bool = null,
    airborne_immune: bool = false,
    amount: ?HealAmount = null,
    failure_percent: ?u8 = null,
    field: ?[]const u8 = null,
    percent: ?u16 = null,
    status_class: ?u8 = null,
    duration: ?u8 = null,
    immune_flag: ?u16 = null,
};

pub const SpellRule = struct {
    native_id: u8,
    id: []const u8,
    name: []const u8,
    target_class: TargetClass,
    target_class_name: []const u8,
    target_side: []const u8,
    selection: []const u8,
    field_use: bool,
    family: []const u8,
    family_source: []const u8,
    status: []const u8,
    steps: []const SpellStep,
    notes: []const []const u8,
    blocker: ?[]const u8,
};

pub const RuneCrystalBinding = struct {
    rune_id: []const u8,
    source_item_id: u16,
    item_id: []const u8,
    item_name: []const u8,
};

pub const MagicRules = struct {
    pub const schema_id = "suikoden-battle-spell-rules/1";

    schema: []const u8 = schema_id,
    thresholds: [4][9]u8,
    affinity_channels: [8]AffinityChannel,
    spells: [spell_count]SpellRule,
    crystal_bindings: [rune_binding_count]RuneCrystalBinding,

    pub fn validate(self: MagicRules) !void {
        if (!std.mem.eql(u8, self.schema, schema_id)) return error.UnsupportedMagicSchema;
        for (self.thresholds) |row| {
            for (row, 0..) |t, i| {
                if (i > 0 and t <= row[i - 1]) return error.InvalidChargeThresholds;
            }
        }
        for (self.spells, 1..) |sp, sid| {
            if (sp.native_id != sid or sp.name.len == 0 or sp.steps.len == 0) return error.InvalidSpellRule;
            for (sp.steps, 0..) |step, idx| {
                if (step.order != idx) return error.UnorderedSpellSteps;
            }
            if (sp.field_use and !std.mem.eql(u8, sp.target_side, "ally")) return error.InvalidFieldSpellTarget;
        }
        for (self.crystal_bindings, 0..) |b, i| {
            if (b.rune_id.len == 0 or b.item_id.len == 0 or b.source_item_id == 0) return error.InvalidCrystalBinding;
            for (self.crystal_bindings[0..i]) |prev| {
                if (std.mem.eql(u8, prev.rune_id, b.rune_id)) return error.DuplicateCrystalBinding;
            }
        }
    }
};
