//! US BOOT24's authored name keys. This authenticates layout and input
//! rules, not controller timing, the random fallback or a title return.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const release = @import("s2_release.zig").north_america_1_0_profile;
const retail = @import("s2_retail_start.zig");
const s2_text = @import("s2_text.zig");
pub const Profile = @import("s2_start_party").name_input.Profile;

const base = 0x8015dc50;
const glyph_offset = 0x8544;
const glyph_bytes = 178;
const Check = struct { usize, u32 };

const boot_checks = [_]Check{
    // Case 24, constructor, pump and the named (case 25) return selector.
    .{ 0xa8, 0x8015e6b4 },   .{ 0xa88, 0x0c0589ab },  .{ 0xaa0, 0x0c058a44 },
    .{ 0xfe4, 0x10620007 },  .{ 0x1020, 0x24020019 },
    // Mode-2 nine-byte copy to +9840 and aliases +7921/+7E79.
    .{ 0x410, 0x8016374c },
    .{ 0x5ad8, 0x24060009 },
    // GAME+1120 edges: erase, confirm, START. Only directions OR
    // the native separate GAME+1128 repeat state.
    .{ 0x5d90, 0x8c831120 }, .{ 0x5d98, 0x30620011 },
    .{ 0x5da0, 0x30620044 }, .{ 0x5f38, 0x30620800 }, .{ 0x6038, 0x8c821128 },
    .{ 0x6040, 0x00621825 }, .{ 0x6044, 0x30621000 }, .{ 0x60e0, 0x30624000 },
    .{ 0x6194, 0x30622000 }, .{ 0x6208, 0x30628000 },
    // Row 8: Delete x0, END x1. Appending the eighth glyph moves to
    // END, while choosing END with no glyphs starts the random path.
    .{ 0x5e20, 0x24100008 },
    .{ 0x5e3c, 0x12000005 }, .{ 0x5e44, 0x12020047 }, .{ 0x5e98, 0x2c420008 },
    .{ 0x5f28, 0x24020001 }, .{ 0x5f34, 0xa2230004 }, .{ 0x5f80, 0x14400005 },
    .{ 0x613c, 0x2c420007 },
};
const exe_checks = [_]Check{
    // new & (new XOR old), not the held state; then separate repeat.
    .{ 0x80075208, 0x00822026 }, .{ 0x8007520c, 0x00441024 },
    .{ 0x80075214, 0xaca21120 }, .{ 0x80075460, 0xac621128 },
};

fn word(raw: []const u8, offset: usize) !u32 {
    if (offset > raw.len or raw.len - offset < 4) return error.UnrecognizedS2TitleNameKeys;
    return std.mem.readInt(u32, raw[offset..][0..4], .little);
}
fn pin(raw: []const u8, offset: usize, count: usize, sha: []const u8) !void {
    if (offset > raw.len or count > raw.len - offset or
        !std.mem.eql(u8, &catalog.sha256Hex(raw[offset..][0..count]), sha))
        return error.UnrecognizedS2TitleNameKeys;
}

fn inspect(boot: []const u8, exe: []const u8) !Profile {
    if (try word(exe, 0x18) != release.boot_load_addr) return error.UnrecognizedS2TitleNameKeys;
    for (exe_checks) |c| if (try word(exe, c[0] - release.boot_load_addr + 0x800) != c[1])
        return error.UnrecognizedS2TitleNameKeys;
    for (boot_checks) |c| if (try word(boot, c[0]) != c[1])
        return error.UnrecognizedS2TitleNameKeys;

    // Constructor zeros x/y (+3/4), selector (+5), length (+8), and all
    // nine name bytes. The title worker never changes selector after init.
    try pin(boot, 0x4ad8, 0x64, "f04324e0f21a491894f0ba1da495cd27fd3ebc7fc9cddc1165c2d9cb1fbe0967");
    // Full keyboard dispatch, wrapping/jagged rows, and the alternate
    // table branch (unreachable here with the constructor's selector).
    try pin(boot, 0x5d70, 0x518, "13248f3faa9bd754fbfa9f92f93c37916fbf27b9d94ea793a13f3d4aeccc9e0a");
    try pin(boot, 0x5afc, 0x40, "b80ecc74a2ec34fa431cad1809d2da443f4dfcc776b6829af98c257dbc2b82c1");
    const high = (try word(boot, 0x5eec) & 0xffff) << 16;
    const low: i32 = @as(i16, @bitCast(@as(u16, @truncate(try word(boot, 0x5ef0)))));
    const table = high +% @as(u32, @bitCast(low));
    if (table != base + glyph_offset) return error.UnrecognizedS2TitleNameKeys;

    // 5EC0..5EE4 uses 27*y + 2*x + 1. Six full rows of BE advance
    // then glyph and trailing 0E, plus a short seven-glyph row 6.
    // Row 8's commands come from the handler, not the next text bytes.
    try pin(boot, glyph_offset, glyph_bytes, "964b660d0cf29935a8fed3e58ff45abda248a89c5c69034db9f9c3626de0b131");
    const raw = boot[glyph_offset..][0..glyph_bytes];
    var result: Profile = .{ .rows = @splat(@splat(0)), .widths = @splat(0) };
    var pos: usize = 0;
    for (&result.rows, &result.widths, 0..) |*row, *width, i| {
        if (pos != 27 * i) return error.UnrecognizedS2TitleNameKeys;
        while (pos < raw.len and raw[pos] != 0x0e) : (pos += 2) {
            if (raw.len - pos < 2 or raw[pos] != 0xbe or width.* >= row.len)
                return error.UnrecognizedS2TitleNameKeys;
            const glyph = raw[pos + 1];
            if (glyph < 0x10 or glyph == 0xbe) return error.UnrecognizedS2TitleNameKeys;
            row[width.*] = glyph;
            width.* += 1;
        }
        if (pos == raw.len or width.* == 0) return error.UnrecognizedS2TitleNameKeys;
        pos += 1;
    }
    if (pos + 1 != raw.len or raw[pos] != 0x0e) return error.UnrecognizedS2TitleNameKeys;
    try result.validate();
    return result;
}

pub fn observe(boot: []const u8, slus: []const u8) !Profile {
    if (slus.len != release.boot_size or
        !std.mem.eql(u8, &catalog.sha256Hex(slus), release.boot_sha256))
        return error.UnrecognizedS2TitleNameKeys;
    _ = retail.decode(boot) catch return error.UnrecognizedS2TitleNameKeys;
    return inspect(boot, slus);
}

fn fixture(comptime key: []const u8) ![]u8 {
    const t = std.testing;
    const path = t.environ.getAlloc(t.allocator, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer t.allocator.free(path);
    return std.Io.Dir.cwd().readFileAlloc(t.io, path, t.allocator, .limited(1024 * 1024));
}

test "BOOT24 keyboard preserves punctuation, held symbols and the nine-byte representation" {
    const t = std.testing;
    const boot = try fixture("SUIKODEN_TEST_S2_BOOT_BIN");
    defer t.allocator.free(boot);
    const slus = try fixture("SUIKODEN_TEST_S2_SLUS");
    defer t.allocator.free(slus);
    const p = try observe(boot, slus);
    try t.expectEqual([7]u8{ 13, 13, 13, 13, 13, 13, 7 }, p.widths);
    try t.expectEqual([13]u8{ 0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0, 0, 0, 0, 0, 0 }, p.rows[6]);
    try t.expectEqual(@as(u8, 0x6f), p.rows[4][12]);
    try t.expectEqual(@as(u8, 0x78), p.rows[5][0]);
    const named = [9]u8{
        p.rows[0][0],  p.rows[5][1],  p.rows[5][12], p.rows[5][2], p.rows[5][7],
        p.rows[4][10], p.rows[4][11], p.rows[1][12], 0,
    };
    try t.expectEqual([9]u8{ 0x3b, 0x67, 0x68, 0xa4, 0xa6, 0x6b, 0x6c, 0x54, 0 }, named);
    const ascii = (try s2_text.decodeFixedName(t.allocator, &named)) orelse return error.UnrecognizedS2TitleNameKeys;
    defer t.allocator.free(ascii);
    try t.expectEqualStrings("A!?\"'+-Z", ascii);
    try t.expect((try s2_text.decodeFixedName(t.allocator, &.{ p.rows[6][0], 0 })) == null);
    try t.expect(!p.cell(5, 0).?.glyph.portable);
    try t.expect(p.cell(4, 12).?.glyph.portable);

    // Trust neither a changed glyph nor a command/mask variation, even
    // before the complete image hash is checked.
    for ([_]usize{ glyph_offset + 1, glyph_offset + 176, 0x4af0, 0x5d98, 0x5e44, 0x6038, 0x613c }) |i| {
        boot[i] ^= 1;
        try t.expectError(error.UnrecognizedS2TitleNameKeys, inspect(boot, slus));
        boot[i] ^= 1;
    }
    const edge = 0x80075214 - release.boot_load_addr + 0x800;
    slus[edge] ^= 1;
    try t.expectError(error.UnrecognizedS2TitleNameKeys, inspect(boot, slus));
    slus[edge] ^= 1;
    try t.expectError(error.UnrecognizedS2TitleNameKeys, observe(boot[0 .. boot.len - 1], slus));
}

test "unbound input cannot certify a title keyboard" {
    try std.testing.expectError(error.UnrecognizedS2TitleNameKeys, observe(&.{}, &.{}));
}
