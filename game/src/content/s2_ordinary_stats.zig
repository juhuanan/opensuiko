//! Effective physical stats at ordinary S2 battle entry, without a new
//! character or inventory owner. Only neutral humans, before temporary
//! battle statuses. Missing source rules or socketed effects are not zeros.
const std = @import("std");

/// BOGU's signed armor defense followed by its seven signed stat modifiers.
pub const Armor = [8]i8;
/// Already decoded from this character's ARMSD class/curve and TABLE's
/// sixteen level entries. A character must use their own curve and level.
pub const Weapon = struct {
    cid: u8,
    class: u2,
    power: [16]u8,

    pub fn at(w: Weapon, cid: u8, level: u8) !u8 {
        if (cid == 0 or cid >= 85 or cid != w.cid) return error.StaleS2CommandActor;
        if (level == 0 or level > w.power.len) return error.UnboundS2CommandWeapon;
        return w.power[level - 1];
    }
};
/// Frozen FST combatant +20..32 operands, not the mutable +48..60 result.
pub const Words = [7]u16;

/// Collect signed equipment effects before clamping. The native defense
/// operand is base index 2, not 3. No S1 item/equipment lookup occurs.
pub const Adjusted = struct {
    base: [7]i32,
    armor: i32 = 0,

    pub fn init(stats: [7]u8) Adjusted {
        var out: Adjusted = .{ .base = undefined };
        for (&out.base, stats) |*v, b| v.* = b;
        return out;
    }

    pub fn wear(self: *Adjusted, effect: Armor) void {
        self.armor += effect[0];
        for (&self.base, effect[1..]) |*v, bonus| v.* += bonus;
    }

    pub fn equipped(stats: [7]u8, actor: anytype, armor_rows: []const Armor) !Adjusted {
        var sums = init(stats);
        for (actor.armor) |id| try sums.addArmorId(id, armor_rows);
        for (actor.accessories) |h| if (h.item_type & 0x70 == 0x10) try sums.addArmorId(h.item, armor_rows);
        return sums;
    }
    fn addArmorId(s: *Adjusted, id: u8, rows: []const Armor) !void {
        if (id == 0) return;
        if (id >= rows.len) return error.MissingS2StartingArmor;
        s.wear(rows[id]);
    }

    /// SLUS 80088864 adds weapon power after the signed armor modifiers.
    pub fn offense(self: Adjusted, power: u8) struct { attack: u16, speed: u16, luck: u16 } {
        return .{ .attack = @intCast(@min(999, std.math.clamp(self.base[0], 0, 999) + power)), .speed = @intCast(std.math.clamp(self.base[5], 0, 999)), .luck = @intCast(std.math.clamp(self.base[6], 0, 999)) };
    }
    /// FST 40920 imports the seven adjusted stats and replaces slots 0/2
    /// with the current armed Attack and armored Defense from the two getters.
    pub fn combatWords(self: Adjusted, power: u8) !Words {
        var words: Words = undefined;
        for (&words, self.base) |*v, n| v.* = @intCast(std.math.clamp(n, 0, 999));
        words[0] = self.offense(power).attack;
        words[2] = (try self.defenseEvasion()).defense;
        return words;
    }

    /// SLUS 80088508/800889B8; FST 80040920..80040A28.
    /// For this boundary no weapon power/party attack is needed.
    pub fn defenseEvasion(self: Adjusted) !struct { defense: u16, evasion: u16 } {
        const defense = std.math.clamp(self.base[2], 0, 999) + self.armor;
        if (defense < 0) return error.UnboundS2StartingArmor;
        return .{ .defense = @intCast(@min(999, defense)), .evasion = @intCast(std.math.clamp(self.base[4], 0, 999)) };
    }
};
