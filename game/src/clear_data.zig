//! Persistent Clear-Data save (`clear_data.zon`, `suikoden-clear-data/1`).
//!
//! Mirrors PSP *Genso Suikoden I*'s post-credits Clear Data save
//! (`「クリアデータをセーブしますか？」`):
//! - Unlocks post-game Omake/Gallery modes (Sound Mode, Movie Viewer,
//!   Event Viewer, Ending Viewer, Staff Roll).
//! - Records the hero/castle names, ending kind (108 Stars vs partial roster),
//!   potch, play ticks, and party stats/equipment/runes for Suikoden I -> II
//!   carryover without requiring a pre-final-boss save slot.
const std = @import("std");

pub const filename = "clear_data.zon";
pub const schema_id = "suikoden-clear-data/1";
pub const max_bytes = 32 * 1024;
pub const max_stars: u8 = 108;

pub const EndingKind = enum {
    partial_roster,
    full_108_stars,
};

pub const GalleryUnlocks = struct {
    sound_mode: bool = true,
    movie_viewer: bool = true,
    event_viewer: bool = true,
    ending_viewer: bool = true,
    staff_roll: bool = true,

    pub fn locked() GalleryUnlocks {
        return .{
            .sound_mode = false,
            .movie_viewer = false,
            .event_viewer = false,
            .ending_viewer = false,
            .staff_roll = false,
        };
    }

    pub fn allUnlocked() GalleryUnlocks {
        return .{};
    }
};

pub const CarryoverMember = struct {
    character_id: u16,
    level: u8,
    weapon_level: u8,
    rune_id: ?u16 = null,
    armor_ids: [3]?u16 = .{ null, null, null },
};

pub const Record = struct {
    schema: []const u8 = schema_id,
    edition: []const u8 = "ps1",
    hero_name: []const u8 = "Tir",
    castle_name: []const u8 = "Toran",
    ending: EndingKind = .partial_roster,
    stars_recruited: u8 = 1,
    play_ticks: u64 = 0,
    money: u32 = 0,
    party: []const CarryoverMember = &.{},
    gallery: GalleryUnlocks = .allUnlocked(),

    pub fn validate(self: Record) !void {
        if (!std.mem.eql(u8, self.schema, schema_id)) return error.UnsupportedClearDataSchema;
        if (self.hero_name.len == 0 or self.hero_name.len > 32) return error.InvalidHeroName;
        if (self.castle_name.len == 0 or self.castle_name.len > 32) return error.InvalidCastleName;
        if (self.stars_recruited == 0 or self.stars_recruited > max_stars) return error.InvalidStarCount;
        if (self.ending == .full_108_stars and self.stars_recruited < max_stars) return error.InconsistentEnding;
        if (self.party.len > 6) return error.InvalidPartySize;
        for (self.party) |m| {
            if (m.level == 0 or m.level > 99) return error.InvalidMemberLevel;
            if (m.weapon_level == 0 or m.weapon_level > 16) return error.InvalidWeaponLevel;
        }
    }
};

pub const ParsedClearData = struct {
    arena: std.heap.ArenaAllocator,
    value: Record,

    pub fn deinit(self: *ParsedClearData) void {
        self.arena.deinit();
    }
};

pub fn write(io: std.Io, allocator: std.mem.Allocator, directory: std.Io.Dir, record: Record) !void {
    try record.validate();
    const bytes = try std.fmt.allocPrint(allocator, "{f}", .{std.zon.fmt(record, .{})});
    defer allocator.free(bytes);
    if (bytes.len > max_bytes) return error.ClearDataTooLarge;
    var atomic = try directory.createFileAtomic(io, filename, .{ .replace = true });
    defer atomic.deinit(io);
    try atomic.file.writeStreamingAll(io, bytes);
    try atomic.file.sync(io);
    try atomic.replace(io);
}

pub const s2_flag_imported: u8 = 0x02;
pub const s2_flag_gremio_alive: u8 = 0x04;

pub const ReturningBonus = struct {
    s1_char_id: u16,
    s2_char_id: u16,
    s2_profile_id: []const u8,
    level_bonus: u8,
    weapon_level_bonus: u8,
};

pub const S2Carryover = struct {
    hero_name: []const u8,
    castle_name: []const u8,
    full_108_stars: bool,
    story_96_mask: u8,
    bonuses: [6]ReturningBonus = undefined,
    bonus_len: usize = 0,

    pub fn activeBonuses(self: *const S2Carryover) []const ReturningBonus {
        return self.bonuses[0..self.bonus_len];
    }

    pub fn bonusForS2CharId(self: *const S2Carryover, s2_char_id: u16) ?ReturningBonus {
        for (self.bonuses[0..self.bonus_len]) |b| {
            if (b.s2_char_id == s2_char_id) return b;
        }
        return null;
    }

    pub fn bonusForProfileId(self: *const S2Carryover, profile_id: []const u8) ?ReturningBonus {
        for (self.bonuses[0..self.bonus_len]) |b| {
            if (std.mem.eql(u8, b.s2_profile_id, profile_id)) return b;
        }
        return null;
    }
};

pub fn isSuikoden1ClearData(record: Record) bool {
    return std.mem.eql(u8, record.edition, "s1") or
        std.mem.eql(u8, record.edition, "ps1") or
        std.mem.eql(u8, record.edition, "psp");
}

pub fn mapS1ToS2Character(s1_char_id: u16) ?struct { s2_char_id: u16, profile_id: []const u8 } {
    return switch (s1_char_id) {
        0 => .{ .s2_char_id = 82, .profile_id = "s2_char_82" }, // Tir / McDohl
        4 => .{ .s2_char_id = 3, .profile_id = "viktor" },
        5 => .{ .s2_char_id = 2, .profile_id = "flik" },
        10 => .{ .s2_char_id = 48, .profile_id = "s2_char_48" }, // Humphrey
        16 => .{ .s2_char_id = 41, .profile_id = "s2_char_41" }, // Luc
        18 => .{ .s2_char_id = 60, .profile_id = "s2_char_60" }, // Tai Ho
        19 => .{ .s2_char_id = 61, .profile_id = "s2_char_61" }, // Yam Koo
        24 => .{ .s2_char_id = 51, .profile_id = "s2_char_51" }, // Hix
        25 => .{ .s2_char_id = 52, .profile_id = "s2_char_52" }, // Tengaar
        27 => .{ .s2_char_id = 36, .profile_id = "s2_char_36" }, // Valeria
        29 => .{ .s2_char_id = 54, .profile_id = "s2_char_54" }, // Futch
        35 => .{ .s2_char_id = 55, .profile_id = "s2_char_55" }, // Meg
        37 => .{ .s2_char_id = 46, .profile_id = "s2_char_46" }, // Clive
        39 => .{ .s2_char_id = 58, .profile_id = "s2_char_58" }, // Stallion
        44 => .{ .s2_char_id = 63, .profile_id = "s2_char_63" }, // Sheena
        55 => .{ .s2_char_id = 35, .profile_id = "s2_char_35" }, // Kasumi
        65 => .{ .s2_char_id = 64, .profile_id = "s2_char_64" }, // Apple
        72 => .{ .s2_char_id = 49, .profile_id = "s2_char_49" }, // Pesmerga
        else => null,
    };
}

pub fn buildS2Carryover(record: Record) S2Carryover {
    const full_108 = record.ending == .full_108_stars and record.stars_recruited >= max_stars;
    var out = S2Carryover{
        .hero_name = record.hero_name,
        .castle_name = record.castle_name,
        .full_108_stars = full_108,
        .story_96_mask = s2_flag_imported | (if (full_108) s2_flag_gremio_alive else 0),
    };
    for (record.party) |m| {
        if (out.bonus_len >= out.bonuses.len) break;
        const mapped = mapS1ToS2Character(m.character_id) orelse continue;
        const lvl_bonus: u8 = if (m.level >= 60) 5 else if (m.level >= 45) 3 else if (m.level >= 30) 1 else 0;
        const wep_bonus: u8 = if (m.weapon_level >= 15) 3 else if (m.weapon_level >= 12) 2 else if (m.weapon_level >= 9) 1 else 0;
        out.bonuses[out.bonus_len] = .{
            .s1_char_id = m.character_id,
            .s2_char_id = mapped.s2_char_id,
            .s2_profile_id = mapped.profile_id,
            .level_bonus = lvl_bonus,
            .weapon_level_bonus = wep_bonus,
        };
        out.bonus_len += 1;
    }
    return out;
}

pub fn read(io: std.Io, allocator: std.mem.Allocator, directory: std.Io.Dir) !ParsedClearData {
    const bytes = try directory.readFileAlloc(io, filename, allocator, .limited(max_bytes));
    defer allocator.free(bytes);
    const source = try allocator.allocSentinel(u8, bytes.len, 0);
    defer allocator.free(source);
    @memcpy(source, bytes);

    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const value = try std.zon.parse.fromSlice(Record, .{
        .gpa = arena.allocator(),
        .arena = arena.allocator(),
        .source = source,
        .diagnostics = &diagnostics,
    });
    try value.validate();
    return .{ .arena = arena, .value = value };
}

test "clear_data round-trips full 108-star carryover record atomically" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();

    const party = [_]CarryoverMember{
        .{ .character_id = 0, .level = 62, .weapon_level = 16, .rune_id = 1, .armor_ids = .{ 12, 34, null } },
        .{ .character_id = 4, .level = 60, .weapon_level = 16, .rune_id = 8, .armor_ids = .{ 15, null, null } },
    };
    const record: Record = .{
        .edition = "psp",
        .hero_name = "Tir",
        .castle_name = "Toran",
        .ending = .full_108_stars,
        .stars_recruited = 108,
        .play_ticks = 60 * 60 * 14,
        .money = 999999,
        .party = &party,
        .gallery = .allUnlocked(),
    };
    try write(io, allocator, temp.dir, record);

    var loaded = try read(io, allocator, temp.dir);
    defer loaded.deinit();
    try std.testing.expectEqualStrings("psp", loaded.value.edition);
    try std.testing.expectEqual(EndingKind.full_108_stars, loaded.value.ending);
    try std.testing.expectEqual(@as(u8, 108), loaded.value.stars_recruited);
    try std.testing.expectEqual(@as(usize, 2), loaded.value.party.len);
    try std.testing.expectEqual(@as(u8, 16), loaded.value.party[0].weapon_level);
    try std.testing.expect(loaded.value.gallery.event_viewer);
}

test "clear_data rejects inconsistent 108-star ending with fewer stars" {
    const bad: Record = .{
        .ending = .full_108_stars,
        .stars_recruited = 107,
    };
    try std.testing.expectError(error.InconsistentEnding, bad.validate());
}

test "buildS2Carryover computes story[0x96] mask and returning cast bonuses" {
    const party = [_]CarryoverMember{
        .{ .character_id = 0, .level = 62, .weapon_level = 16 },
        .{ .character_id = 4, .level = 48, .weapon_level = 12 },
        .{ .character_id = 5, .level = 32, .weapon_level = 9 },
        .{ .character_id = 2, .level = 40, .weapon_level = 10 }, // non-returning S1 char
    };
    const full_rec: Record = .{
        .edition = "s1",
        .hero_name = "Tir",
        .castle_name = "Toran",
        .ending = .full_108_stars,
        .stars_recruited = 108,
        .party = &party,
    };
    try std.testing.expect(isSuikoden1ClearData(full_rec));
    try std.testing.expect(!isSuikoden1ClearData(.{ .edition = "s2" }));

    const carry = buildS2Carryover(full_rec);
    try std.testing.expectEqual(@as(u8, s2_flag_imported | s2_flag_gremio_alive), carry.story_96_mask);
    try std.testing.expectEqualStrings("Tir", carry.hero_name);
    try std.testing.expectEqualStrings("Toran", carry.castle_name);
    try std.testing.expectEqual(@as(usize, 3), carry.activeBonuses().len);

    const viktor = carry.bonusForProfileId("viktor").?;
    try std.testing.expectEqual(@as(u16, 3), viktor.s2_char_id);
    try std.testing.expectEqual(@as(u8, 3), viktor.level_bonus);
    try std.testing.expectEqual(@as(u8, 2), viktor.weapon_level_bonus);

    const partial = buildS2Carryover(.{
        .edition = "psp",
        .ending = .partial_roster,
        .stars_recruited = 80,
        .party = &party,
    });
    try std.testing.expectEqual(@as(u8, s2_flag_imported), partial.story_96_mask);
    try std.testing.expect(!partial.full_108_stars);
}
