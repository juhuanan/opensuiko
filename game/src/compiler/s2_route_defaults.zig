//! Read only native field defaults from an already authenticated US 1.0 EXE.
//! The caller owns loaderMatchesFile on the actual registered source extent.
const std = @import("std");
const meaning = @import("s2_campaign_graph").meaning;

const table = 0x800eba70;
const load = 0x8006b000;
const exe_size = 0x9f000;
const row_width = 16;

// The original default lists are contiguous within A–J, but K is resident
// after the separate area loader tables. Never use K's pointer as J's limit.
const spans = [_]struct { first: u32, past: u32 }{
    .{ .first = 0x800ea5cc, .past = 0x800ea76c },
    .{ .first = 0x800ea76c, .past = 0x800ea8bc },
    .{ .first = 0x800ea8bc, .past = 0x800eaaac },
    .{ .first = 0x800eaaac, .past = 0x800eabec },
    .{ .first = 0x800eabec, .past = 0x800eacfc },
    .{ .first = 0x800eacfc, .past = 0x800ead6c },
    .{ .first = 0x800ead6c, .past = 0x800eae8c },
    .{ .first = 0x800eae8c, .past = 0x800eaf4c },
    .{ .first = 0x800eaf4c, .past = 0x800eb03c },
    .{ .first = 0x800eb03c, .past = 0x800eb1bc },
    .{ .first = 0x800eb820, .past = table },
};

const TableError = error{InvalidS2RouteDefaultTable};

fn at(exe: []const u8, address: u32, size: usize) TableError![]const u8 {
    if (address < load or address % 4 != 0) return error.InvalidS2RouteDefaultTable;
    const start = 2048 + @as(usize, address - load);
    if (start > exe.len or size > exe.len - start) return error.InvalidS2RouteDefaultTable;
    return exe[start..][0..size];
}

fn sourceRow(exe: []const u8, a: meaning.Address) TableError!?[]const u8 {
    if (a.region >= spans.len) return null;
    const span = spans[a.region];
    const delta = @as(u32, a.area) * row_width;
    if (delta + row_width > span.past - span.first) return null;
    if (exe.len != exe_size or !std.mem.eql(u8, exe[0..8], "PS-X EXE") or
        std.mem.readInt(u32, exe[0x18..0x1c], .little) != load or
        std.mem.readInt(u32, exe[0x1c..0x20], .little) != exe_size - 2048)
        return error.InvalidS2RouteDefaultTable;
    const slot = try at(exe, table + @as(u32, a.region) * 4, 4);
    const first = std.mem.readInt(u32, slot[0..4], .little);
    if (first != span.first) return error.InvalidS2RouteDefaultTable;
    return try at(exe, first + delta, row_width);
}

pub fn read(exe: []const u8, a: meaning.Address) !?meaning.Default {
    const row = (try sourceRow(exe, a)) orelse return null;
    return try meaning.Default.fromRow(row);
}

/// Regional S2 default reader driven by `s2_release.Profile.area_table_ram`.
pub fn readForProfile(exe: []const u8, profile: *const @import("s2_release.zig").Profile, a: meaning.Address) !?meaning.Default {
    if (profile.id == .north_america_1_0) return read(exe, a);
    if (a.region >= 11) return null;
    if (exe.len != profile.boot_size or !std.mem.eql(u8, exe[0..8], "PS-X EXE") or
        std.mem.readInt(u32, exe[0x18..0x1c], .little) != profile.boot_load_addr)
        return error.InvalidS2RouteDefaultTable;
    const base = profile.boot_load_addr;
    const area_tbl = profile.area_table_ram;
    const slot_off = 2048 + @as(usize, area_tbl - base) + @as(usize, a.region) * 4;
    if (slot_off + 4 > exe.len) return error.InvalidS2RouteDefaultTable;
    const first = std.mem.readInt(u32, exe[slot_off..][0..4], .little);
    const past: u32 = if (a.region < 9) blk: {
        const next_off = 2048 + @as(usize, area_tbl - base) + @as(usize, a.region + 1) * 4;
        break :blk std.mem.readInt(u32, exe[next_off..][0..4], .little);
    } else if (a.region == 9) blk: {
        // Region J (9) has 24 rows (0x180 bytes) contiguous after Region I.
        break :blk first + 24 * row_width;
    } else area_tbl;
    if (first < base or past <= first) return error.InvalidS2RouteDefaultTable;
    const delta = @as(u32, a.area) * row_width;
    if (delta + row_width > past - first) return null;
    const row_off = 2048 + @as(usize, (first - base) + delta);
    if (row_off + row_width > exe.len) return error.InvalidS2RouteDefaultTable;
    return try meaning.Default.fromRow(exe[row_off..][0..row_width]);
}

test "native route default refuses forged and crossing pointers" {
    const t = std.testing;
    const a: meaning.Address = .{ .region = 7, .area = 11 };
    const exe = try t.allocator.alloc(u8, exe_size);
    defer t.allocator.free(exe);
    @memset(exe, 0);
    @memcpy(exe[0..8], "PS-X EXE");
    std.mem.writeInt(u32, exe[0x18..0x1c], load, .little);
    std.mem.writeInt(u32, exe[0x1c..0x20], exe_size - 2048, .little);
    const slot = exe[2048 + table - load + 7 * 4 ..][0..4];
    for ([_]u32{ 0, 0xfffffff0, spans[7].first + 1, spans[8].first, spans[7].first + 16 }) |invalid| {
        std.mem.writeInt(u32, slot, invalid, .little);
        try t.expectError(error.InvalidS2RouteDefaultTable, read(exe, a));
    }
    std.mem.writeInt(u32, slot, spans[7].first, .little);
    try t.expect((try read(exe, a)) != null);
    try t.expectError(error.InvalidS2RouteDefaultTable, read(exe[0 .. exe_size - 1], a));
    try t.expect((try read(exe, .{ .region = 7, .area = 12 })) == null);
    try t.expect((try read(exe, .{ .region = 9, .area = 24 })) == null);
    try t.expect((try read(exe, .{ .region = 12, .area = 0 })) == null);
}

test "native route defaults agree with original descriptor digests" {
    const t = std.testing;
    const a = t.allocator;
    const path = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_SLUS") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    const exe = try std.Io.Dir.cwd().readFileAlloc(t.io, path, a, .limited(1024 * 1024));
    defer a.free(exe);
    try expectDigest(exe, "7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1");
    const cases = [_]struct { a: meaning.Address, default: meaning.Default, sha: []const u8 }{
        .{ .a = .{ .region = 0, .area = 0 }, .default = .{ .scene = 1, .x = 112, .y = 160, .group = 0 }, .sha = "796da2455f29eb7f59fb53d466678690c7764bbef6c1ec49e45a37bec5e80165" },
        .{ .a = .{ .region = 1, .area = 16 }, .default = .{ .scene = 0, .x = 48, .y = 696, .group = 28 }, .sha = "9ffa789452394c7c27ffce1c24fd1d7297381fe5f7883f02c2a1107617561013" },
        .{ .a = .{ .region = 7, .area = 11 }, .default = .{ .scene = 0, .x = 1112, .y = 536, .group = 30 }, .sha = "9ad7d2bd01a1442b205c8f715c6134eff9904398b8c7e6b92baa9c8d0d63ba01" },
        .{ .a = .{ .region = 10, .area = 0 }, .default = .{ .scene = 0, .x = 672, .y = 1208, .group = 41 }, .sha = "36fbd0cd4d952212e3e131e3576d0c5736605b7b3d184303a89716d6cca1e3f5" },
    };
    for (cases) |case| {
        try expectDigest((try sourceRow(exe, case.a)) orelse return error.MissingS2RouteDefault, case.sha);
        try t.expectEqual(case.default, (try read(exe, case.a)).?);
    }
}

fn expectDigest(bytes: []const u8, expected: []const u8) !void {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    try std.testing.expectEqualStrings(expected, &hex);
}
