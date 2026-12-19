//! Persistent character data and rules shared by field, party menus and battle.
const std = @import("std");
const game_state = @import("game_state");
const items = game_state.items;
pub const systems = @import("battle_rules");

pub const Member = game_state.Member;
pub const max_owned = game_state.Party.roster_capacity;
pub const max_active = game_state.Party.capacity;
pub const reserve_capacity = max_owned - max_active;
pub const Reserves = [reserve_capacity]?OwnedMember;
pub const ReserveExtras = [reserve_capacity]?CharacterExtra;
pub const SharedItems = [7]?[]const u8;
pub const Stats = struct { attack: u16, defense: u16, skill: u16, speed: u16, magic: u16 = 0, luck: u16 = 0, magic_defense: u16 = 0 };
pub const RuneSlot = enum(u8) { head = 0, right_hand = 1, left_hand = 2 };
pub const RuneLoadout = struct {
    head: ?usize = null,
    right_hand: ?usize = null,
    left_hand: ?usize = null,

    pub fn slot(self: RuneLoadout, which: RuneSlot) ?usize {
        return switch (which) {
            .head => self.head,
            .right_hand => self.right_hand,
            .left_hand => self.left_hand,
        };
    }

    pub fn setSlot(self: *RuneLoadout, which: RuneSlot, value: ?usize) void {
        switch (which) {
            .head => self.head = value,
            .right_hand => self.right_hand = value,
            .left_hand => self.left_hand = value,
        }
    }

    pub fn count(self: RuneLoadout) u8 {
        var n: u8 = 0;
        if (self.head != null) n += 1;
        if (self.right_hand != null) n += 1;
        if (self.left_hand != null) n += 1;
        return n;
    }

    pub fn isEmpty(self: RuneLoadout) bool {
        return self.head == null and self.right_hand == null and self.left_hand == null;
    }
};
pub const OwnedMember = struct {
    member: Member,
    level: u8,
    experience: u32,
    stats: Stats,
    weapon_level: u8,
    loadout: systems.Loadout,
    rune: ?usize,
    rune_slots: RuneLoadout = .{},
};
pub const OwnedCharacter = struct {
    owned: OwnedMember,
    extra: CharacterExtra = .{ .member_id = "" },

    pub fn fromOwned(owned: OwnedMember) OwnedCharacter {
        return .{ .owned = owned, .extra = .{ .member_id = owned.member.id } };
    }

    pub fn fromOwnedAndExtra(owned: OwnedMember, extra: CharacterExtra) OwnedCharacter {
        return .{ .owned = owned, .extra = extra };
    }

    pub fn ownedMember(self: OwnedCharacter) OwnedMember {
        return self.owned;
    }

    pub fn updateOwnedMember(self: *OwnedCharacter, owned: OwnedMember) void {
        self.owned = owned;
    }

    pub fn derivedWeaponAugment(self: OwnedCharacter) systems.WeaponAugment {
        return weaponAugment(self.extra);
    }

    pub fn toLegacyExtra(self: OwnedCharacter) CharacterExtra {
        return self.extra;
    }

    pub fn validateLocks(self: OwnedCharacter) !void {
        if (self.extra.member_id.len != 0 and !std.mem.eql(u8, self.extra.member_id, self.owned.member.id)) return error.InvalidCharacterExtra;
        for (self.extra.locked_equipment, std.enums.values(systems.EquipmentSlot)) |locked, slot| {
            if (locked and self.owned.loadout.get(slot) == null) return error.InvalidCharacterExtra;
        }
    }
};
pub const WeaponAugment = struct { element: systems.WeaponRune = .none, fragments: [5]u8 = @splat(0) };

/// Authentic Suikoden II Weapon Rune slot (embedded on a character's weapon
/// independently of Head / Right Hand / Left Hand body rune slots).
pub const S2WeaponRune = enum(u8) {
    none = 0,
    fury,
    fire_lizard,
    double_beat,
    killer,
    drain,
    kindness,
    water,
    counter,
    gale,
    warrior,
    wizard,

    pub fn label(self: S2WeaponRune) []const u8 {
        return switch (self) {
            .none => "None",
            .fury => "Fury",
            .fire_lizard => "Fire Lizard",
            .double_beat => "Double-Beat",
            .killer => "Killer",
            .drain => "Drain",
            .kindness => "Kindness",
            .water => "Water",
            .counter => "Counter",
            .gale => "Gale",
            .warrior => "Warrior",
            .wizard => "Wizard",
        };
    }

    pub fn passiveId(self: S2WeaponRune) ?[]const u8 {
        return switch (self) {
            .double_beat => "double-beat",
            .killer => "killer",
            .counter => "counter",
            .gale => "gale",
            .water => "sunbeam",
            else => null,
        };
    }
};

pub const CharacterExtra = struct {
    member_id: []const u8,
    weapon_element: systems.WeaponRune = .none,
    // Fire, water, wind, thunder, earth, in source order.
    weapon_fragments: [5]u8 = @splat(0),
    locked_equipment: [5]bool = @splat(false),
    s2_weapon_rune: S2WeaponRune = .none,

    pub fn matches(self: CharacterExtra, member_id: []const u8) bool {
        if (self.member_id.len != 0) return std.mem.eql(u8, self.member_id, member_id);
        return self.weapon_element == .none and self.s2_weapon_rune == .none and std.mem.allEqual(u8, &self.weapon_fragments, 0) and
            std.mem.allEqual(bool, &self.locked_equipment, false);
    }

    pub fn validate(self: CharacterExtra, owned: OwnedMember) !void {
        if (!std.mem.eql(u8, self.member_id, owned.member.id)) return error.InvalidCharacterExtra;
        for (self.locked_equipment, std.enums.values(systems.EquipmentSlot)) |locked, slot| {
            if (locked and owned.loadout.get(slot) == null) return error.InvalidCharacterExtra;
        }
    }
};
pub const Row = enum {
    front,
    back,
    pub fn label(self: Row) []const u8 {
        return if (self == .front) "Front" else "Back";
    }
};
pub const WeaponRange = enum {
    short,
    medium,
    long,
    pub fn label(self: WeaponRange) []const u8 {
        return switch (self) {
            .short => "Short",
            .medium => "Medium",
            .long => "Long",
        };
    }
    pub fn reaches(self: WeaponRange, from: Row, target: Row) bool {
        return switch (self) {
            .short => from == .front and target == .front,
            .medium => target == .front,
            .long => true,
        };
    }
};

pub fn weaponAugment(extra: CharacterExtra) systems.WeaponAugment {
    const rune = extra.weapon_element;
    return .{ .rune = rune, .fragments = if (rune == .none) 0 else extra.weapon_fragments[@backingInt(rune) - 1] };
}

/// Compact active-order data for saves and detached combat adapters.
pub const ActiveRoster = struct {
    extras: [max_active]CharacterExtra = @splat(.{ .member_id = "" }),
    levels: [max_active]u8 = @splat(1),
    experience: [max_active]u32 = @splat(0),
    base_stats: [max_active]Stats = @splat(.{ .attack = 0, .defense = 0, .skill = 0, .speed = 0 }),
    weapon_levels: [max_active]u8 = @splat(1),
    loadouts: [max_active]systems.Loadout = @splat(.{}),
    runes: [max_active]?usize = @splat(null),
    rune_slots: [max_active]RuneLoadout = @splat(.{}),
    formation: [max_active]u8 = .{ 0, 1, 2, 3, 4, 5 },

    pub fn owned(self: *const ActiveRoster, index: usize, member: Member) OwnedMember {
        return .{
            .member = member,
            .level = self.levels[index],
            .experience = self.experience[index],
            .stats = self.base_stats[index],
            .weapon_level = self.weapon_levels[index],
            .loadout = self.loadouts[index],
            .rune = self.runes[index],
            .rune_slots = self.rune_slots[index],
        };
    }

    pub fn update(self: *ActiveRoster, index: usize, member: OwnedMember) void {
        self.levels[index] = member.level;
        self.experience[index] = member.experience;
        self.base_stats[index] = member.stats;
        self.weapon_levels[index] = member.weapon_level;
        self.loadouts[index] = member.loadout;
        self.runes[index] = member.rune;
        self.rune_slots[index] = member.rune_slots;
    }
};

pub const State = struct {
    extra: CharacterExtra = .{ .member_id = "" },
    level: u8 = 1,
    experience: u32 = 0,
    stats: Stats = .{ .attack = 0, .defense = 0, .skill = 0, .speed = 0 },
    weapon_level: u8 = 1,
    loadout: systems.Loadout = .{},
    rune: ?usize = null,
    rune_slots: RuneLoadout = .{},

    pub fn owned(self: State, member: Member) OwnedMember {
        return .{
            .member = member,
            .level = self.level,
            .experience = self.experience,
            .stats = self.stats,
            .weapon_level = self.weapon_level,
            .loadout = self.loadout,
            .rune = self.rune,
            .rune_slots = self.rune_slots,
        };
    }

    pub fn update(self: *State, member: OwnedMember) void {
        self.level = member.level;
        self.experience = member.experience;
        self.stats = member.stats;
        self.weapon_level = member.weapon_level;
        self.loadout = member.loadout;
        self.rune = member.rune;
        self.rune_slots = member.rune_slots;
    }
};

pub const Formation = struct {
    const Party = game_state.Party;
    const Position = union(enum) { member: Party.Slot, empty: u8 };
    positions: [max_active]Position = .{
        .{ .empty = 0 }, .{ .empty = 1 }, .{ .empty = 2 },
        .{ .empty = 3 }, .{ .empty = 4 }, .{ .empty = 5 },
    },

    pub const default_order = [max_active]u8{ 0, 1, 2, 3, 4, 5 };

    pub fn fromOrder(party: Party, order: [max_active]u8) Formation {
        var result: Formation = undefined;
        for (&result.positions, order) |*position, i| {
            position.* = if (i < party.len) .{ .member = party.slot(i) } else .{ .empty = i };
        }
        return result;
    }

    pub fn ordered(self: Formation, party: Party) [max_active]u8 {
        var result: [max_active]u8 = undefined;
        for (self.positions, &result) |position, *index| index.* = switch (position) {
            .member => |id| @intCast(party.indexOf(id).?),
            .empty => |i| i,
        };
        return result;
    }

    pub fn positionOf(self: Formation, slot_id: Party.Slot) usize {
        for (self.positions, 0..) |position, i| if (position == .member and position.member == slot_id) return i;
        unreachable;
    }

    pub fn replace(self: *Formation, old_id: Party.Slot, new_id: Party.Slot) void {
        self.positions[self.positionOf(old_id)] = .{ .member = new_id };
    }

    pub fn append(self: *Formation, count: usize, id: Party.Slot) void {
        const previous = for (self.positions[count..], count..) |position, i| {
            if (position.empty == count) break i;
        } else unreachable;
        self.positions[previous] = self.positions[count];
        self.positions[count] = .{ .member = id };
    }

    pub fn remove(self: *Formation, count: usize, id: Party.Slot) void {
        const index = self.positionOf(id);
        const last = count - 1;
        std.mem.copyForwards(Position, self.positions[index..last], self.positions[index + 1 .. count]);
        self.positions[last] = .{ .empty = @intCast(last) };
    }

    pub fn swap(self: *Formation, first: usize, second: usize) void {
        std.mem.swap(Position, &self.positions[first], &self.positions[second]);
    }
};

pub const Profile = struct {
    id: []const u8,
    name: []const u8,
    growth: [6]u4,
    weapon: ?systems.Weapon,
    weapon_range: ?WeaponRange,
    rune: ?[]const u8,
    rune_locked: bool,
};

pub const MagicCapacitySource = enum { stat_table, s2_actor };

/// Immutable rule data. The lookup borrows the package's profile slice.
pub const Rules = struct {
    magic_capacity_source: MagicCapacitySource = .stat_table,
    tables: ?systems.Systems,
    profiles: ?*const anyopaque,
    profile_count: usize,
    lookup: *const fn (*const anyopaque, usize, []const u8) ?Profile,

    pub fn profile(self: Rules, id: []const u8) ?Profile {
        return self.lookup(self.profiles orelse return null, self.profile_count, id);
    }

    pub fn attachWeaponPiece(self: Rules, owner: *OwnedMember, slot: usize, target: *CharacterExtra, replace: bool) !void {
        var next_owner = owner.*;
        const inventory = &next_owner.member.inventory;
        if (slot >= inventory.count()) return error.InvalidItem;
        const element: systems.WeaponRune = switch (inventory.slots[slot].?.id) {
            .fire_rune_piece => .fire,
            .water_rune_piece => .water,
            .wind_rune_piece => .wind,
            .thunder_rune_piece => .thunder,
            .earth_rune_piece => .earth,
            else => return error.UnsupportedWeaponPiece,
        };
        const index = @backingInt(element) - 1;
        if (target.weapon_element != .none and target.weapon_element != element and !replace) {
            return error.ReplacementConfirmationRequired;
        }
        const count = target.weapon_fragments[index];
        if ((target.weapon_element == .none or target.weapon_element == element) and count >= 9) {
            return error.WeaponPieceLimit;
        }

        inventory.remove(slot);
        try self.validate(next_owner);
        owner.member.inventory = inventory.*;
        target.weapon_element = element;
        target.weapon_fragments = @splat(0);
        target.weapon_fragments[index] = count +% 1;
    }

    pub fn validateCharacter(self: Rules, char: OwnedCharacter) !void {
        try self.validate(char.ownedMember());
        try char.validateLocks();
    }

    pub fn validate(self: Rules, owned_member: OwnedMember) !void {
        const member = owned_member.member;
        try member.validate();
        const template = self.profile(member.id) orelse return error.InvalidMember;
        if (member.max_hp > 9999 or (member.hp == 0) != (member.status == .unconscious) or
            (!std.mem.eql(u8, member.id, "hero") and !std.mem.eql(u8, member.name, template.name)) or owned_member.level == 0 or
            owned_member.level > 99 or owned_member.experience >= 1000) return error.InvalidMember;
        const stats = owned_member.stats;
        for ([_]u16{ stats.attack, stats.defense, stats.skill, stats.speed, stats.magic, stats.luck, stats.magic_defense }) |value| {
            if (value > 9999) return error.InvalidMember;
        }
        if (owned_member.weapon_level == 0 or owned_member.weapon_level > 16) return error.InvalidWeapon;
        if (self.tables) |tables| {
            for (std.enums.values(systems.EquipmentSlot)) |slot| {
                self.checkEquipment(owned_member, slot, owned_member.loadout.get(slot)) catch return error.InvalidEquipment;
            }
            if (owned_member.rune) |id| {
                if (id >= tables.runes.len) return error.InvalidRune;
                const definition = tables.runes[id];
                const original = template.rune != null and std.mem.eql(u8, template.rune.?, definition.id);
                if (template.rune_locked and !original) return error.InvalidRune;
                if (!original and !definition.allows(template.id)) return error.InvalidRune;
            } else if (template.rune_locked) return error.RuneLocked;
            for ([_]?usize{ owned_member.rune_slots.head, owned_member.rune_slots.right_hand, owned_member.rune_slots.left_hand }) |slot_rune| {
                if (slot_rune) |id| {
                    if (id >= tables.runes.len) return error.InvalidRune;
                    const definition = tables.runes[id];
                    const original = template.rune != null and std.mem.eql(u8, template.rune.?, definition.id);
                    if (!original and !definition.allows(template.id)) return error.InvalidRune;
                }
            }
        } else {
            // An S2 actor can exist before its native gear and rune systems
            // are modeled. Never accept invented shared slots or bypass S1.
            if (self.magic_capacity_source != .s2_actor) return error.SystemsUnavailable;
            for (std.enums.values(systems.EquipmentSlot)) |slot| {
                if (owned_member.loadout.get(slot) != null) return error.InvalidEquipment;
            }
            if (template.rune_locked) return error.RuneLocked;
            if (owned_member.rune != null or !owned_member.rune_slots.isEmpty()) return error.InvalidRune;
        }
        switch (self.magic_capacity_source) {
            .stat_table => if (!std.mem.eql(u16, &self.magicCapacity(owned_member), &member.max_rune_charges)) return error.InvalidMagicCapacity,
            .s2_actor => for (member.max_rune_charges) |maximum| {
                // Member.validate already checked current <= maximum.
                if (maximum > 0xf) return error.InvalidMagicCapacity;
            },
        }
    }

    pub fn checkEquipment(self: Rules, owned_member: OwnedMember, slot: systems.EquipmentSlot, item: ?usize) !void {
        const tables = self.tables orelse return error.InvalidEquipment;
        const id = item orelse return;
        if (id >= tables.equipment.len or !tables.equipment[id].allows(owned_member.member.id, slot)) return error.InvalidEquipment;
        if (self.magic_capacity_source == .s2_actor or std.mem.startsWith(u8, tables.equipment[id].id, "s2_bogu_")) return;
        var needed: usize = 1;
        for (std.enums.values(systems.EquipmentSlot)) |other| {
            if (other != slot and owned_member.loadout.get(other) == item) needed += 1;
        }
        if (self.gearCount(owned_member, id) < needed) return error.ItemUnavailable;
    }

    pub fn gearCount(self: Rules, owned_member: OwnedMember, item: usize) usize {
        const id = std.meta.stringToEnum(items.Id, self.tables.?.equipment[item].id) orelse return 0;
        var count: usize = 0;
        for (owned_member.member.inventory.slots) |slot| {
            if (slot != null and slot.?.id == id) count += 1;
        }
        return count;
    }

    pub fn itemEquipped(self: Rules, owned_member: OwnedMember, slot: usize) bool {
        const tables = self.tables orelse return false;
        return wearsItem(tables.equipment, owned_member, slot);
    }

    pub fn equipOwned(self: Rules, owned_member: *OwnedMember, slot: systems.EquipmentSlot, item: ?usize) !void {
        try self.checkEquipment(owned_member.*, slot, item);
        self.equip(owned_member, slot, item);
    }

    pub fn equip(self: Rules, owned_member: *OwnedMember, slot: systems.EquipmentSlot, item: ?usize) void {
        owned_member.loadout.set(slot, item);
        self.refreshMagic(owned_member);
    }

    pub fn checkRuneTarget(self: Rules, member: OwnedMember) !void {
        if (self.tables == null) return error.InvalidRune;
        if ((self.profile(member.member.id) orelse return error.InvalidRune).rune_locked) return error.RuneLocked;
    }

    pub fn attachmentRune(self: Rules, member_id: []const u8, inventory: items.Inventory, slot: usize) !usize {
        const tables = self.tables orelse return error.InvalidRune;
        if (slot >= inventory.count()) return error.InvalidItem;
        const id = @tagName(inventory.slots[slot].?.id);
        for (tables.runes, 0..) |definition, index| {
            if (definition.crystal == null or !std.mem.eql(u8, definition.crystal.?, id)) continue;
            if (!definition.allows(member_id)) return error.IncompatibleRune;
            return index;
        }
        return error.InvalidItem;
    }

    pub fn detachRune(self: Rules, member: *OwnedMember) !void {
        const tables = self.tables orelse return error.InvalidRune;
        const index = member.rune orelse return error.InvalidRune;
        if (index >= tables.runes.len) return error.InvalidRune;
        const definition = tables.runes[index];
        const id = std.meta.stringToEnum(items.Id, definition.crystal orelse return error.RuneLocked) orelse return error.InvalidRune;
        const inventory = &member.member.inventory;
        const count = inventory.count();
        if (count == inventory.slots.len) return error.InventoryFull;
        inventory.slots[count] = .{ .id = id, .uses = 0 };
        member.rune = null;
    }

    pub fn magicCapacity(self: Rules, member: OwnedMember) [4]u16 {
        var magic_bonus: i16 = 0;
        for (std.enums.values(systems.EquipmentSlot)) |slot| if (member.loadout.get(slot)) |id| {
            magic_bonus += self.tables.?.equipment[id].bonuses[4];
        };
        return self.tables.?.magicCapacity(bonus(member.stats.magic, magic_bonus));
    }

    pub fn refreshMagic(self: Rules, member: *OwnedMember) void {
        const maximum = self.magicCapacity(member.*);
        member.member.max_rune_charges = maximum;
        for (&member.member.rune_charges, maximum) |*current, cap| current.* = @min(current.*, cap);
    }

    pub fn refillMagic(self: Rules, member: *OwnedMember) void {
        const maximum = self.magicCapacity(member.*);
        member.member.max_rune_charges = maximum;
        member.member.rune_charges = maximum;
    }

    pub fn levelUp(self: Rules, member: *OwnedMember, randoms: [7]u15) void {
        if (member.level == 99) return;
        const tables = self.tables.?;
        member.level += 1;
        const growth = self.profile(member.member.id).?.growth;
        const stats = &member.stats;
        const columns = [_]*u16{ &stats.attack, &stats.skill, &stats.defense, &stats.speed, &stats.magic, &stats.luck };
        for (columns, growth, 0..) |column, rate, i| {
            const gain = (tables.stat_growth[systems.statIndex(member.level, rate)] + (randoms[i] & 255)) >> 8;
            column.* = @intCast(@min(255, column.* + gain));
        }
        const band: usize = if (member.level < 20) 0 else if (member.level < 60) 1 else 2;
        const gain = (tables.hp_growth[@as(usize, growth[0]) * 3 + band] + (randoms[6] & 511)) >> 8;
        member.member.max_hp = @intCast(@min(9999, @as(u32, member.member.max_hp) + gain));
        member.member.hp = @intCast(@min(member.member.max_hp, @as(u32, member.member.hp) + gain));
        self.refreshMagic(member);
    }

    pub fn sharpenPrice(self: Rules, member: OwnedMember, limit: u8) !u32 {
        if (limit == 0 or limit > 16) return error.InvalidMember;
        const template = self.profile(member.member.id) orelse return error.InvalidMember;
        const weapon = template.weapon orelse return error.InvalidWeapon;
        if (member.weapon_level == 0 or member.weapon_level > 16) return error.InvalidWeapon;
        if (member.weapon_level >= limit) return error.WeaponLimit;
        return weapon.upgrade_costs[member.weapon_level];
    }

    pub fn sharpen(self: Rules, member: *OwnedMember, limit: u8, money: *u32) !void {
        const price = try self.sharpenPrice(member.*, limit);
        if (money.* < price) return error.InsufficientFunds;
        member.weapon_level += 1;
        money.* -= price;
    }

    pub fn characterEquippedStats(self: Rules, char: OwnedCharacter) Stats {
        return self.equippedStats(char.ownedMember(), char.derivedWeaponAugment());
    }

    pub fn equippedStats(self: Rules, member: OwnedMember, augment: systems.WeaponAugment) Stats {
        var result = member.stats;
        if (self.tables) |rules| if (member.rune) |index| {
            if (std.mem.eql(u8, rules.runes[index].id, "gale")) result.speed = @intCast(@min(9999, @as(u32, result.speed) * 2));
        };
        var total: [8]i16 = @splat(0);
        for (std.enums.values(systems.EquipmentSlot)) |slot| if (member.loadout.get(slot)) |item| {
            for (self.tables.?.equipment[item].bonuses, 0..) |value, column| total[column] += value;
        };
        if (self.profile(member.member.id).?.weapon) |weapon| {
            total[6] += @as(i16, @intCast(weapon.powers[member.weapon_level - 1])) - @as(i16, @intCast(weapon.powers[weapon.initial_level - 1]));
        }
        result.attack = bonus(result.attack, total[0] + total[6]);
        result.skill = bonus(result.skill, total[1] + if (augment.rune == .earth) @as(i16, augment.fragments) * 2 else 0);
        result.defense = bonus(result.defense, total[2] + total[7] + if (augment.rune == .wind) @as(i16, augment.fragments) * 3 else 0);
        result.speed = bonus(result.speed, total[3]);
        result.magic = bonus(result.magic, total[4]);
        result.luck = bonus(result.luck, total[5]);
        return result;
    }
};

pub fn wearsItem(equipment: []const systems.Equipment, member: OwnedMember, slot: usize) bool {
    const item = member.member.inventory.slots[slot] orelse return false;
    var worn: usize = 0;
    for (std.enums.values(systems.EquipmentSlot)) |place| if (member.loadout.get(place)) |gear| {
        if (gear < equipment.len and std.mem.eql(u8, @tagName(item.id), equipment[gear].id)) worn += 1;
    };
    for (member.member.inventory.slots[0..slot]) |other| {
        if (other != null and other.?.id == item.id) worn -|= 1;
    }
    return worn > 0;
}

pub fn bonus(value: u16, amount: i16) u16 {
    return @intCast(std.math.clamp(@as(i32, value) + amount, 0, 9999));
}
