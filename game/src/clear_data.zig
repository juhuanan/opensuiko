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
