//! Persistent character values for the headquarters details window.
const std = @import("std");
const character = @import("character");
const party = @import("session.zig");

pub const Details = struct {
    level: u16,
    max_hp: u16,
    power: u16,
    skill: u16,
    defense: u16,
    speed: u16,
    magic: u16,
    luck: u16,
    attack: u16 = 0,
    armour: u16 = 0,
    charges: [4]u16,
    range: character.WeaponRange,
    rune: ?[]const u8,

    pub fn derive(character_rules: character.Rules, char: character.OwnedCharacter) !Details {
        const rules = character_rules.tables orelse return error.MissingSelectorSystems;
        try character_rules.validateCharacter(char);
        const profile = character_rules.profile(char.owned.member.id) orelse return error.MissingSelectorProfile;
        const weapon = profile.weapon orelse return error.MissingSelectorWeapon;
        // Native base attack retains the initial weapon power; menu PWR excludes it.
        const power = std.math.sub(u16, char.owned.stats.attack, weapon.powers[weapon.initial_level - 1]) catch return error.InvalidSelectorPower;
        var result: Details = .{
            .level = char.owned.level,
            .max_hp = char.owned.member.max_hp,
            .power = power,
            .skill = char.owned.stats.skill,
            .defense = char.owned.stats.defense,
            .speed = char.owned.stats.speed,
            .magic = char.owned.stats.magic,
            .luck = char.owned.stats.luck,
            .charges = char.owned.member.rune_charges,
            .range = profile.weapon_range orelse return error.MissingSelectorWeaponRange,
            .rune = if (char.owned.rune) |index| rules.runes[index].name else null,
        };
        if (char.owned.rune) |index| if (std.mem.eql(u8, rules.runes[index].id, "gale")) {
            result.speed *%= 2;
        };
        const augment = char.derivedWeaponAugment();
        if (augment.rune == .wind) result.defense +%= @as(u16, augment.fragments) * 3;
        if (augment.rune == .earth) result.skill +%= @as(u16, augment.fragments) * 2;
        for (std.enums.values(character.systems.EquipmentSlot)) |slot| if (char.owned.loadout.get(slot)) |index| {
            const bonuses = rules.equipment[index].bonuses;
            inline for (.{ &result.power, &result.skill, &result.defense, &result.speed, &result.magic, &result.luck, &result.attack, &result.armour }, 0..) |value, column| {
                value.* +%= @as(u16, @bitCast(@as(i16, bonuses[column])));
            }
        };
        result.attack +%= result.power;
        result.attack +%= weapon.powers[char.owned.weapon_level - 1];
        result.armour +%= result.defense;
        return result;
    }
};
