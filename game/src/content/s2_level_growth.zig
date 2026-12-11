//! Native US A73 base growth. Actor, input RNG and field scratch remain
//! caller-owned. All distinct grades used by original populated actors
//! are interpreted; unused stat grades 13 and 15 remain unknown.
const std = @import("std");

pub const schema_id = "suikoden2-level-growth/1";
pub const executable_sha256 = "7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1";
pub const kotei_sha256 = "31d9094bb0c943173915432360d5aafebe6ef45b566aeb233e04610174c62dc0";
pub const rules_sha256 = "a6443111f9e64dc4b61fb1d8c12506d5d59bdf63fe2b8ef6e7c78db362842be3";
pub const row_count = 85;
pub const row_width = 18;

pub const Actor = struct {
    level: u8,
    experience: u16,
    hp: u16,
    max_hp: u16,
    stats: [7]u8,
    current_mp: [4]u16,
    max_mp: [4]u16,
};

pub const Rules = struct {
    schema: []const u8 = schema_id,
    /// Fixed actor rows as copied by original BOOT: include the 0 and 84
    /// physical sentinel records, even though neither is a growable actor.
    kotei: [row_count][row_width]u8,
    hp_rates: [48]u32,
    stat_rates: [48]u32,
    magic_thresholds: [4][9]u16,

    /// Canonical physical byte order: KOTEI, HP, stats, MP. Hash explicit
    /// LE integers rather than host representation, padding or ZON text.
    pub fn digest(self: *const Rules) [64]u8 {
        var hash = std.crypto.hash.sha2.Sha256.init(.{});
        for (&self.kotei) |*row| hash.update(row);
        for ([_]*const [48]u32{ &self.hp_rates, &self.stat_rates }) |table| {
            for (table) |rate| {
                var bytes: [4]u8 = undefined;
                std.mem.writeInt(u32, &bytes, rate, .little);
                hash.update(&bytes);
            }
        }
        for (self.magic_thresholds) |row| for (row) |threshold| {
            var bytes: [2]u8 = undefined;
            std.mem.writeInt(u16, &bytes, threshold, .little);
            hash.update(&bytes);
        };
        return std.fmt.bytesToHex(hash.finalResult(), .lower);
    }

    pub fn validate(self: *const Rules) !void {
        if (!std.mem.eql(u8, self.schema, schema_id) or !std.mem.eql(u8, &self.digest(), rules_sha256))
            return error.InvalidS2LevelGrowthSource;
    }

    /// Authenticating a physical actor row does not claim the Journey owns
    /// its current mutable character.
    pub fn grades(self: *const Rules, cid: u8) ![8]u4 {
        if (cid == 0 or cid >= row_count - 1) return error.UnboundS2GrowthActor;
        var out: [8]u4 = undefined;
        for (self.kotei[cid][0..4], 0..) |v, i| {
            out[2 * i] = @truncate(v >> 4);
            out[2 * i + 1] = @truncate(v);
        }
        return out;
    }

    /// Atomic projection of one original field level floor: old levels at
    /// or above the floor consume no RNG and preserve XP/scratch authority.
    /// On a genuine increase, the field caller separately publishes or
    /// invalidates the 14-byte shared counter/argument scratch projection.
    pub fn raise(self: *const Rules, cid: u8, floor: u8, actor: *Actor, draws: anytype) !bool {
        try self.validate();
        const rank = try self.grades(cid);
        if (actor.level == 0 or actor.level > 99) return error.InvalidS2LevelGrowthActor;
        if (floor == 0 or floor > 99) return error.UnboundS2LevelFloor;
        if (actor.level >= floor) return false;
        if (actor.max_hp == 0 or actor.max_hp > 999 or actor.hp > actor.max_hp) return error.InvalidS2LevelGrowthActor;
        for (actor.current_mp, actor.max_mp) |current, max|
            if (current > max or max > 15) return error.InvalidS2LevelGrowthActor;
        for (rank[0..7]) |g| if (g == 13 or g == 15) return error.UnboundS2GrowthGrade;
        var next = actor.*;
        var tape = draws.*;
        while (next.level < floor) {
            next.level += 1;
            const bracket = tier(next.level);
            const hp_gain = (self.hp_rates[@as(usize, rank[7]) * 3 + bracket] + (@as(u32, try tape.next()) >> 6)) / 256;
            next.max_hp = @intCast(@min(999, @as(u32, next.max_hp) + hp_gain));
            next.hp = @intCast(std.math.clamp(@as(u32, next.hp) + hp_gain, 1, next.max_hp));
            for (rank[0..7], &next.stats) |g, *stat| {
                const gain = (self.stat_rates[try statOffset(g, next.level)] + (@as(u32, try tape.next()) >> 7)) / 256;
                stat.* = @intCast(@min(255, @as(u32, stat.*) + gain));
            }
            for (self.magic_thresholds, 0..) |thresholds, i| {
                // Native scans from the highest threshold down, using
                // permanent (not equipped/effective) base magic.
                var max: u16 = thresholds.len;
                while (max != 0 and next.stats[1] < thresholds[max - 1]) max -= 1;
                next.current_mp[i] = @min(max, next.current_mp[i] + (max -| next.max_mp[i]));
                next.max_mp[i] = max;
            }
        }
        next.experience = 0;
        actor.* = next;
        draws.* = tape;
        return true;
    }
};

fn tier(new_level: u8) usize {
    return if (new_level < 20) 0 else if (new_level < 60) 1 else 2;
}

fn statOffset(grade: u4, new_level: u8) !usize {
    const base = @as(usize, grade) * 3;
    return switch (grade) {
        0...8, 11, 12 => base + tier(new_level),
        9, 10 => base + @as(usize, if (new_level < 15) 0 else if (new_level < 60) 1 else 2),
        14 => if (new_level >= 80) 45 else base + tier(new_level),
        // These jump to the return without assigning a new table index.
        // They occur only in HP (where the policy is ordinary).
        13, 15 => error.UnboundS2GrowthGrade,
    };
}

/// Only the original class-6 path for CIDs 26..79 may replace PWR/TEC
/// values in the field scratch projection. Outside this range, no class
/// byte is required to know the seven halfwords have ordinary values.
pub fn ordinaryScratch(cid: u8, class: ?u4) bool {
    if (cid < 26 or cid >= 80) return true;
    return if (class) |c| c != 6 else false;
}

test "ordinary source tables use the post-increment level bracket" {
    try std.testing.expectEqual(@as(usize, 0), tier(19));
    try std.testing.expectEqual(@as(usize, 1), tier(20));
    try std.testing.expectEqual(@as(usize, 1), tier(59));
    try std.testing.expectEqual(@as(usize, 2), tier(60));
    try std.testing.expectEqual(@as(usize, 2), tier(99));
}

test "native stat grade dispatch and class-six scratch range boundaries" {
    const t = std.testing;
    try t.expectEqual(@as(usize, 30), try statOffset(10, 14));
    try t.expectEqual(@as(usize, 31), try statOffset(10, 15));
    try t.expectEqual(@as(usize, 32), try statOffset(10, 60));
    try t.expectEqual(@as(usize, 33), try statOffset(11, 19));
    try t.expectEqual(@as(usize, 34), try statOffset(11, 20));
    try t.expectEqual(@as(usize, 42), try statOffset(14, 19));
    try t.expectEqual(@as(usize, 43), try statOffset(14, 20));
    try t.expectEqual(@as(usize, 44), try statOffset(14, 60));
    try t.expectEqual(@as(usize, 44), try statOffset(14, 79));
    try t.expectEqual(@as(usize, 45), try statOffset(14, 80));
    try t.expectError(error.UnboundS2GrowthGrade, statOffset(13, 2));
    try t.expectError(error.UnboundS2GrowthGrade, statOffset(15, 2));
    try t.expect(ordinaryScratch(25, null));
    try t.expect(!ordinaryScratch(26, null));
    try t.expect(!ordinaryScratch(79, 6));
    try t.expect(ordinaryScratch(79, 5));
    try t.expect(ordinaryScratch(80, 6));
}
