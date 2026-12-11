//! Integrated host bindings for the shared combat owners.
//!
//! This module owns the shared battle-systems data: one instance parses the
//! reviewed spell rule catalogue, the Unite catalogue and the scripted outcome
//! asset for a session.  It deliberately imports no battle/session module, so
//! `battle.zig`, `world_battle.zig`, and the save owner can all consume it
//! without a cycle.
//!
//! The character id table is generated from the tracked character table; a
//! profile id is normalised (lower-case, alphanumeric only) before the lookup, so
//! `yam_koo` and `Yam Koo` agree.  A missing id is `null`, never a guess: the
//! callers refuse.

const std = @import("std");
const spells_mod = @import("spells/root.zig");
const techniques_mod = @import("techniques/root.zig");
const unite_mod = @import("unite/root.zig");
const outcomes_mod = @import("outcomes.zig");
const battle_assets = @import("battle_systems_data");
const outcomes_data = battle_assets.outcomes;

pub const data = struct {
    pub const character_ids = @import("character_ids");
};
pub const character_ids = data.character_ids;

pub const rules = spells_mod.rules;
pub const plan = spells_mod.plan;
pub const Catalogue = unite_mod.Catalogue;

pub const Host = struct {
    allocator: std.mem.Allocator,
    spell: @import("zon_load").Parsed(spells_mod.rules.Rules),
    unite: unite_mod.Catalogue,
    outcomes: outcomes_mod.Opened,

    pub fn init(allocator: std.mem.Allocator) !*Host {
        const self = try allocator.create(Host);
        errdefer allocator.destroy(self);
        self.allocator = allocator;
        self.spell = try spells_mod.rules.loadZon(allocator, spells_mod.asset.zon);
        errdefer self.spell.deinit();
        self.unite = try unite_mod.load(allocator);
        errdefer self.unite.deinit(allocator);
        self.outcomes = try outcomes_mod.openZon(allocator, outcomes_data.zon);
        return self;
    }

    pub fn deinit(self: *Host) void {
        self.outcomes.deinit();
        self.unite.deinit(self.allocator);
        self.spell.deinit();
        self.allocator.destroy(self);
    }

    pub fn spellRules(self: *const Host) *const spells_mod.rules.Rules {
        return &self.spell.value;
    }

    pub fn uniteCatalogue(self: *const Host) *const unite_mod.Catalogue {
        return &self.unite;
    }

    /// Rule index for a shared spell entry, matched by its canonical spell ID
    /// (`"spell_1"` .. `"spell_33"`), independent of localized display names.
    pub fn spellIndexForId(self: *const Host, id: []const u8) ?usize {
        for (self.spell.value.spells, 0..) |spell, index| {
            if (std.mem.eql(u8, spell.id, id)) return index;
        }
        return null;
    }

    /// Rule index for a shared spell entry, matched by its exported name.  The
    /// shared catalogue and the source descriptor list are not in the same
    /// order, so the name is a fallback identity join; an unknown name is `null`.
    pub fn spellIndexForName(self: *const Host, name: []const u8) ?usize {
        for (self.spell.value.spells, 0..) |spell, index| {
            if (std.mem.eql(u8, spell.name, name)) return index;
        }
        return null;
    }

    /// Reference lookup for the unfiltered source catalogue (Fire first).
    /// Runtime lists can be compacted; use battle.State.runeByteFor there.
    pub fn runeByte(self: *const Host, catalogue_index: usize) ?u8 {
        _ = self;
        const index = std.math.cast(u8, catalogue_index) orelse return null;
        return techniques_mod.physical.runeByteFromCatalogue(index);
    }

    pub fn characterId(self: *const Host, name: []const u8) ?u8 {
        _ = self;
        var buffer: [64]u8 = undefined;
        if (name.len > buffer.len) return null;
        var length: usize = 0;
        for (name) |c| {
            if (c >= 'A' and c <= 'Z') {
                buffer[length] = c + 32;
            } else if ((c >= 'a' and c <= 'z') or (c >= '0' and c <= '9')) {
                buffer[length] = c;
            } else continue;
            length += 1;
        }
        return character_ids.idOf(buffer[0..length]);
    }
};
