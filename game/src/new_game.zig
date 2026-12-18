//! Versioned campaign start data, independent of any field scene.
const std = @import("std");
const field = @import("field");
const validation = @import("validation");
const zon = @import("zon_load");

/// Canonical Suikoden I seed admitted by the source-witness comparison in test-campaign.
pub const canonical_digest = "ad1204e3f7202a32bbced509581bcb10c43eb45dd52d538fcb9813501e66b575";

pub fn verifyCanonical(bytes: []const u8) !void {
    return verifyCanonicalFor(bytes, canonical_digest);
}

pub fn verifyCanonicalFor(bytes: []const u8, expected_digest: []const u8) !void {
    if (!validation.isLowerHex64(expected_digest)) return error.CanonicalSeedMismatch;
    if (!std.mem.eql(u8, &validation.sha256Hex(bytes), expected_digest)) return error.CanonicalSeedMismatch;
}

pub const BaseStats = struct { power: u8, skill: u8, defense: u8, speed: u8, magic: u8, luck: u8, magic_defense: u8 = 0 };
pub const OpeningRunes = struct { head: ?[]const u8 = null, right_hand: ?[]const u8 = null, left_hand: ?[]const u8 = null };
pub const Equipment = struct { head: ?field.items.Id = null, body: ?field.items.Id = null, shield: ?field.items.Id = null, accessory_one: ?field.items.Id = null, accessory_two: ?field.items.Id = null };
pub const Hero = struct {
    member: field.game_state.Member,
    level: u8,
    experience: u16,
    base_stats: BaseStats,
    weapon_level: u8,
    rune: ?[]const u8,
    runes: OpeningRunes = .{},
    equipped: Equipment,

    pub fn validate(self: Hero) !void {
        var members = [_]field.game_state.Member{self.member};
        try (field.game_state.Progress{ .party = .init(&members), .money = 0 }).validate();
        if (!std.mem.eql(u8, self.member.id, "hero") or self.level == 0 or self.level > 99 or self.weapon_level == 0 or self.weapon_level > 16) return error.InvalidOpeningHero;
        if (self.rune != null) return error.UnsupportedOpeningRune;
        for ([_]?[]const u8{ self.runes.head, self.runes.right_hand, self.runes.left_hand }) |slot_rune| {
            if (slot_rune) |id| {
                if (!validation.isPrintableUtf8(id, 64)) return error.UnsupportedOpeningRune;
            }
        }
        var worn: [5]?usize = @splat(null);
        inline for (.{ "head", "body", "shield", "accessory_one", "accessory_two" }, 0..) |slot, i| {
            if (@field(self.equipped, slot)) |id| {
                for (self.member.inventory.slots, 0..) |item, index| {
                    if (item != null and item.?.id == id) {
                        worn[i] = index;
                        break;
                    }
                }
                if (worn[i] == null) return error.UnownedOpeningEquipment;
                for (worn[0..i]) |other| if (other != null and other == worn[i]) return error.DuplicateOpeningEquipment;
            }
        }
    }
};

pub const Config = struct {
    pub const path = "new_game.zon";
    pub const max_bytes = 16 * 1024;

    schema: []const u8,
    room: []const u8,
    spawn: field.Point,
    default_name: []const u8,
    money: u32,
    hero: Hero,
    story_defaults: enum { field_programs, none },
    pub fn isPcProfile(self: Config) bool {
        return std.mem.eql(u8, self.schema, "suikoden-new-game/pc-1") or
            std.mem.eql(u8, self.schema, "suikoden-new-game/psp-1");
    }

    pub fn validate(self: Config, package: field.Package) !void {
        const pc_profile = self.isPcProfile();
        if (!pc_profile and !std.mem.eql(u8, self.schema, "suikoden-new-game/1")) return error.UnsupportedNewGameSchema;
        try self.hero.validate();
        const max_name_bytes: usize = if (pc_profile) 24 else 8;
        if (self.money > field.game_state.max_money or self.default_name.len == 0 or self.default_name.len > max_name_bytes) return error.InvalidNewGameSeed;
        // There is one initial entry, shared with the field package and its
        // spatial validation; reject inconsistent producer output.
        if (!std.mem.eql(u8, self.room, package.start_room) or self.spawn.x != package.start_x or self.spawn.y != package.start_y) return error.NewGameEntryMismatch;
        const room = package.rooms[package.roomIndex(self.room) orelse return error.NewGameEntryMismatch];
        if (!room.canStand(self.spawn.x, self.spawn.y)) return error.NewGameEntryMismatch;
    }
};

pub const Parsed = zon.Parsed(Config);

pub fn load(allocator: std.mem.Allocator, bytes: []const u8, package: field.Package) !Parsed {
    if (bytes.len > Config.max_bytes) return error.NewGameSeedTooLarge;
    const parsed = try zon.parseFromSlice(Config, allocator, bytes, .{});
    errdefer parsed.deinit();
    try parsed.value.validate(package);
    return parsed;
}
