//! Read original SLUS consumers and the fixed rows already loaded through
//! authentic BOOT ALL.BIN. Never generate fitted rates or synthetic caps.
const std = @import("std");
const growth = @import("s2_level_growth");

fn addr(exe: []const u8, ram: u32, len: usize) ![]const u8 {
    const load = std.mem.readInt(u32, exe[24..][0..4], .little);
    if (ram < load) return error.InvalidS2LevelGrowthSource;
    const off: usize = 0x800 + @as(usize, ram - load);
    if (off > exe.len or len > exe.len - off) return error.InvalidS2LevelGrowthSource;
    return exe[off..][0..len];
}
fn sha(raw: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(raw, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}
fn word(exe: []const u8, ram: u32) !u32 {
    return std.mem.readInt(u32, (try addr(exe, ram, 4))[0..4], .little);
}
fn table(exe: []const u8, ram: u32, target: u5, len: usize) ![]const u8 {
    const hi = try word(exe, ram);
    const lo = try word(exe, ram + 4);
    if (hi >> 16 != 0x3c02 or lo >> 16 != (0x2440 | @as(u32, target)))
        return error.InvalidS2LevelGrowthSource;
    const signed_lo: i32 = @as(i16, @bitCast(@as(u16, @truncate(lo))));
    return addr(exe, (hi << 16) +% @as(u32, @bitCast(signed_lo)), len);
}

pub fn observe(exe: []const u8, cold_kotei: []const u8) !growth.Rules {
    if (exe.len != 651264 or !std.mem.eql(u8, exe[0..8], "PS-X EXE") or
        !std.mem.eql(u8, &sha(exe), growth.executable_sha256) or
        cold_kotei.len != growth.row_count * growth.row_width or !std.mem.eql(u8, &sha(cold_kotei), growth.kotei_sha256))
        return error.InvalidS2LevelGrowthSource;
    const Check = struct { u32, u32 };
    for ([_]Check{
        .{ 0x800a22f8, 0x0c01cf89 }, // A73 -> field floor mode3
        .{ 0x800a22fc, 0x24040003 },
        .{ 0x80073f74, 0x0c01c9a4 }, // floor loop
        .{ 0x80073f90, 0xa4400870 }, // XP zero after the loop
        .{ 0x800726dc, 0x0c01d6b0 },
        .{ 0x80075af0, 0xa0820000 }, // level byte before HP and all stats
        .{ 0x80075af4, 0x0c01d659 },
        .{ 0x80075b30, 0x0c01d689 },
        .{ 0x80075b50, 0x2a020007 },
        .{ 0x80075b5c, 0x0c01d6fe },
        .{ 0x800759d0, 0x0c03530b },
        .{ 0x80075a68, 0x0c03530b },
        .{ 0x80075b94, 0x9047000d }, // base magic
        .{ 0x8007599c, 0x2c820014 }, // HP bracket only uses new level, even grade 13/15
        .{ 0x800759b0, 0x2c82003c },
        .{ 0x8006b668, 0x80075814 }, // stat grade jump targets 9..15
        .{ 0x8006b66c, 0x80075814 },
        .{ 0x8006b670, 0x80075860 },
        .{ 0x8006b674, 0x80075860 },
        .{ 0x8006b678, 0x8007589c },
        .{ 0x8006b67c, 0x80075834 },
        .{ 0x8006b680, 0x8007589c },
        .{ 0x80075814, 0x2882000f },
        .{ 0x80075820, 0x2882003c },
        .{ 0x80075834, 0x28820014 },
        .{ 0x80075840, 0x2882003c },
        .{ 0x8007584c, 0x28820050 },
        .{ 0x80075854, 0x2406002d }, // grade14 at >=80 selects absolute index45
        .{ 0x80074140, 0xa4a212ca }, // stat setter overwrites argument scratch
        .{ 0x80074150, 0x908200f5 },
        .{ 0x80074154, 0x24030006 },
        .{ 0x80074158, 0x3042000f },
        .{ 0x8007415c, 0x1443007b },
        .{ 0x80074164, 0x12a00003 }, // only stat0/2
        .{ 0x8007416c, 0x16a20077 },
        .{ 0x80074174, 0x27c3ffe6 }, // and only CID26..79
        .{ 0x80074178, 0x2c620036 },
        .{ 0x8007417c, 0x10400073 },
        .{ 0x80074350, 0x2aa20007 },
    }) |p| if (try word(exe, p[0]) != p[1]) return error.InvalidS2LevelGrowthSource;

    const hp = try table(exe, 0x800759dc, 2, 48 * 4);
    const stats = try table(exe, 0x80075a74, 2, 48 * 4);
    const mp = try table(exe, 0x80075b98, 6, 4 * 9 * 2);
    var out: growth.Rules = .{ .kotei = undefined, .hp_rates = undefined, .stat_rates = undefined, .magic_thresholds = undefined };
    for (&out.kotei, 0..) |*row, i| row.* = cold_kotei[i * growth.row_width ..][0..growth.row_width].*;
    for (&out.hp_rates, &out.stat_rates, 0..) |*h, *s, i| {
        h.* = std.mem.readInt(u32, hp[4 * i ..][0..4], .little);
        s.* = std.mem.readInt(u32, stats[4 * i ..][0..4], .little);
    }
    for (&out.magic_thresholds, 0..) |*tier, i| for (tier, 0..) |*v, j| {
        v.* = std.mem.readInt(u16, mp[(i * 9 + j) * 2 ..][0..2], .little);
    };
    try out.validate();
    return out;
}

const TestDraws = struct {
    count: u16 = 0,
    limit: u16 = 0xffff,
    pub fn next(self: *@This()) !u15 {
        if (self.count == self.limit) return error.DrawUnderflow;
        const value: u15 = @truncate(@as(u32, self.count) * 2053 + 4121);
        self.count += 1;
        return value;
    }
};

fn fixture(all: []const u8, cid: u8, lvl: u8) growth.Actor {
    const r = all[0x77a + @as(usize, cid) * 36 ..][0..36];
    var a: growth.Actor = .{
        .level = lvl,
        .experience = 93,
        .hp = std.mem.readInt(u16, r[4..6], .little),
        .max_hp = std.mem.readInt(u16, r[6..8], .little),
        .stats = r[12..19].*,
        .current_mp = undefined,
        .max_mp = undefined,
    };
    for (r[8..12], &a.current_mp, &a.max_mp) |p, *now, *max| {
        now.* = p >> 4;
        max.* = p & 15;
    }
    return a;
}

test "original A73 numerics cover CID83, tier crossings, one cursor and failure holds" {
    const t = std.testing;
    const slus_file = t.environ.getAlloc(t.allocator, "SUIKODEN_TEST_S2_SLUS") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer t.allocator.free(slus_file);
    const all_file = try t.environ.getAlloc(t.allocator, "SUIKODEN_TEST_S2_GROWTH_ALL");
    defer t.allocator.free(all_file);
    const slus = try std.Io.Dir.cwd().readFileAlloc(t.io, slus_file, t.allocator, .limited(1024 * 1024));
    defer t.allocator.free(slus);
    const all = try std.Io.Dir.cwd().readFileAlloc(t.io, all_file, t.allocator, .limited(8192));
    defer t.allocator.free(all);
    try t.expectEqual(@as(usize, 4974), all.len);
    const rules = try observe(slus, all[0x100..0x6fa]);
    try t.expectEqual([8]u4{ 2, 4, 3, 6, 3, 4, 7, 3 }, try rules.grades(83));
    const Row = struct { cid: u8, from: u8, to: u8, hp: u16, stats: [7]u8, mp: u16 };
    for ([_]Row{
        .{ .cid = 1, .from = 1, .to = 2, .hp = 32, .stats = .{ 16, 16, 15, 16, 18, 16, 18 }, .mp = 2 },
        .{ .cid = 83, .from = 1, .to = 6, .hp = 53, .stats = .{ 18, 24, 22, 30, 22, 25, 32 }, .mp = 2 },
        .{ .cid = 18, .from = 18, .to = 21, .hp = 40, .stats = .{ 17, 17, 18, 20, 21, 22, 20 }, .mp = 2 },
        .{ .cid = 18, .from = 58, .to = 61, .hp = 33, .stats = .{ 14, 14, 15, 16, 17, 17, 16 }, .mp = 1 },
        .{ .cid = 80, .from = 98, .to = 99, .hp = 24, .stats = .{ 13, 15, 13, 14, 15, 14, 14 }, .mp = 2 },
        .{ .cid = 3, .from = 13, .to = 16, .hp = 57, .stats = .{ 23, 15, 26, 19, 19, 20, 21 }, .mp = 2 },
        .{ .cid = 49, .from = 18, .to = 21, .hp = 111, .stats = .{ 22, 14, 21, 14, 16, 12, 20 }, .mp = 1 },
        .{ .cid = 50, .from = 58, .to = 61, .hp = 65, .stats = .{ 16, 14, 15, 14, 17, 16, 15 }, .mp = 1 },
        .{ .cid = 72, .from = 1, .to = 3, .hp = 87, .stats = .{ 19, 19, 17, 20, 17, 16, 14 }, .mp = 2 },
        .{ .cid = 74, .from = 1, .to = 3, .hp = 115, .stats = .{ 19, 16, 19, 16, 16, 14, 17 }, .mp = 2 },
        .{ .cid = 79, .from = 78, .to = 81, .hp = 58, .stats = .{ 11, 12, 14, 12, 16, 14, 15 }, .mp = 1 },
    }) |r| {
        // Explicit controlled pre-level and legal u15 tape; not a claimed
        // native high-level save or title RNG timeline.
        var a = fixture(all, r.cid, r.from);
        var draws: TestDraws = .{};
        try t.expect(try rules.raise(r.cid, r.to, &a, &draws));
        try t.expectEqual(@as(u16, r.to - r.from) * 8, draws.count);
        try t.expectEqual(r.to, a.level);
        try t.expectEqual(@as(u16, 0), a.experience);
        try t.expectEqual(r.hp, a.hp);
        try t.expectEqual(r.hp, a.max_hp);
        try t.expectEqual(r.stats, a.stats);
        try t.expectEqual([4]u16{ r.mp, 0, 0, 0 }, a.current_mp);
        try t.expectEqual(a.current_mp, a.max_mp);
        a.experience = 51;
        const before = a;
        const before_draw = draws.count;
        try t.expect(!try rules.raise(r.cid, r.to, &a, &draws));
        try t.expectEqual(before, a);
        try t.expectEqual(before_draw, draws.count);
    }
    var draws: TestDraws = .{ .limit = 9 };
    var a = fixture(all, 1, 1);
    const before = a;
    try t.expectError(error.DrawUnderflow, rules.raise(1, 3, &a, &draws));
    try t.expectError(error.DrawUnderflow, rules.raise(3, 3, &a, &draws));
    try t.expectError(error.UnboundS2GrowthActor, rules.raise(84, 2, &a, &draws));
    try t.expectError(error.UnboundS2LevelFloor, rules.raise(1, 100, &a, &draws));
    try t.expectEqual(before, a);
    try t.expectEqual(@as(u16, 0), draws.count);
    try t.expectError(error.InvalidS2LevelGrowthSource, observe(slus, all[0x100..0x6e8]));
    all[0x100] ^= 1;
    try t.expectError(error.InvalidS2LevelGrowthSource, observe(slus, all[0x100..0x6fa]));
}
