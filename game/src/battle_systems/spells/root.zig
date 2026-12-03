//! Spell rules and impact planning for the battle runtime.

pub const rules = @import("rules.zig");
pub const plan = @import("plan.zig");
pub const asset = @import("battle_systems_data").spell_rules;

pub const loadRules = rules.load;
pub const max_targets = rules.max_targets;
