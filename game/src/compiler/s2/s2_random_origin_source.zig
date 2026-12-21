//! The US executable's mode-8 reseed boundary, not a live title-clock or
//! field-cursor receipt. BOOT can reseed and draw before this boundary.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const profile = @import("s2_release.zig").north_america_1_0_profile;
const boot_source = @import("s2_retail_start.zig");

pub const Source = @import("s2_start_party").random.Source;

const Check = struct { usize, u32 };
const entry = 0x800d48b0;
const seed_body = 0x8006de20;
const draw = 0x800d4c2c;

const exe_checks = [_]Check{
    // PS-X entry zeros words [start,end) via store,+4,sltu,bne.
    .{ 0x800d48b0, 0x3c028011 }, .{ 0x800d48b4, 0x24429798 },
    .{ 0x800d48b8, 0x3c038011 }, .{ 0x800d48bc, 0x2463d728 },
    .{ 0x800d48c0, 0xac400000 }, .{ 0x800d48c4, 0x24420004 },
    .{ 0x800d48c8, 0x0043082b }, .{ 0x800d48cc, 0x1420fffc },
    .{ 0x800d48d0, 0 },
    // Memset called by BOOT25 writes bytes, not words or time halfwords.
             .{ 0x800d4bfc, 0x10800009 },
    .{ 0x800d4c04, 0x1cc00003 }, .{ 0x800d4c14, 0xa0850000 },
    .{ 0x800d4c18, 0x24c6ffff }, .{ 0x800d4c1c, 0x1cc0fffd },
    .{ 0x800d4c20, 0x24840001 }, .{ 0x800d4c24, 0x03e00008 },
    .{ 0x800d4c28, 0 },
    // Main callback result latch, post hook, next dispatcher and mode table.
             .{ 0x8006b058, 0x8006de10 },
    .{ 0x8006d5f4, 0xac62bde8 }, .{ 0x8006d684, 0x0c01b71b },
    .{ 0x8006d848, 0xae42af94 }, .{ 0x8006d884, 0x0c01b652 },
    .{ 0x8006d9f8, 0x0c01b687 }, .{ 0x8006da58, 0xac62d704 },
    .{ 0x8006da84, 0xac80d704 }, .{ 0x8006de14, 0x8e02af94 },
    .{ 0x8006de1c, 0x10400032 }, .{ 0x8006de80, 0x8e03af94 },
    .{ 0x8006de84, 0x24020002 }, .{ 0x8006de88, 0x14620005 },
    .{ 0x8006de94, 0xac40d614 }, .{ 0x8006de98, 0x0801b7b9 },
    .{ 0x8006de9c, 0x24020001 }, .{ 0x8006dee4, 0xac62bde8 },
    // Original field consumers (encounter, idle, presentation, P19) and
    // growth consumers use the same entry. This isn't an exhaustive census.
    .{ 0x80093ba0, 0x0c03530b }, .{ 0x800976b0, 0x0c03530b },
    .{ 0x800977cc, 0x0c03530b }, .{ 0x80098b10, 0x0c03530b },
    .{ 0x80098b34, 0x0c03530b }, .{ 0x8009d580, 0x0c03530b },
    .{ 0x800759d0, 0x0c03530b }, .{ 0x80075a68, 0x0c03530b },
};
const boot_checks = [_]Check{
    // State 25 calls the literal three-byte memset from GAME+9A52.
    // Neither this call nor the state-98 writes clear process-global phase.
    .{ 0xac, 0x8015e704 },   .{ 0xb0, 0x8015e73c },
    .{ 0xadc, 0x0c057c63 },  .{ 0xae0, 0 },
    .{ 0x1540, 0x3c02800d }, .{ 0x1544, 0x34424bfc },
    .{ 0x1548, 0x00002821 }, .{ 0x154c, 0x24060003 },
    .{ 0x1560, 0x8e036270 }, .{ 0x1564, 0x34049a52 },
    .{ 0x1588, 0x0040f809 }, .{ 0x158c, 0x00642021 },
    // State 99 selects 98 after rendering/worker completion; distinct
    // state 98 frees the retained manager and returns 2 to the dispatcher.
    .{ 0x1d0, 0x8015e860 },  .{ 0x24c, 0x8015ee10 },
    .{ 0x6e0, 0xac62002c },  .{ 0x11d4, 0x1040002b },
    .{ 0x11d8, 0x24020062 }, .{ 0x11dc, 0xa060000d },
    .{ 0x11e8, 0xac620000 }, .{ 0xc14, 0x344255e8 },
    .{ 0xc1c, 0x24050008 },  .{ 0xc24, 0x24140002 },
    .{ 0xc28, 0xa08512d8 },  .{ 0xc34, 0xa0c512d9 },
    .{ 0xc40, 0xa06512da },  .{ 0xc44, 0x8e056264 },
    .{ 0xc4c, 0x0040f809 },  .{ 0xc54, 0xae006264 },
    .{ 0xc64, 0x10400015 },  .{ 0xc68, 0x02801021 },
    .{ 0xcb8, 0x02801021 },  .{ 0xcd8, 0x03e00008 },
    .{ 0xcdc, 0 },
    // Optional random-name path: reseed from that worker's u16 timer, then
    // draw. These are indirect calls, not evidence of a fixed draw count.
              .{ 0x62b4, 0x3c02800d },
    .{ 0x62b8, 0x34424c5c }, .{ 0x62bc, 0x9624000c },
    .{ 0x62c4, 0x0040f809 }, .{ 0x62cc, 0x3c02800d },
    .{ 0x62d0, 0x34424c2c }, .{ 0x62d4, 0x0040f809 },
    // Mesh and backdrop are separate original preseed users.
    .{ 0x3664, 0x3c14800d }, .{ 0x3668, 0x36944c2c },
    .{ 0x37a4, 0x0280f809 }, .{ 0x37d0, 0x0280f809 },
    .{ 0x6798, 0x3c10800d }, .{ 0x679c, 0x36104c2c },
    .{ 0x67a4, 0x0200f809 }, .{ 0x6aac, 0x3c02800d },
    .{ 0x6ab0, 0x34424c2c }, .{ 0x6ab4, 0x0040f809 },
};

fn word(bytes: []const u8, offset: usize) !u32 {
    if (offset > bytes.len or bytes.len - offset < 4) return error.UnrecognizedS2RandomOrigin;
    return std.mem.readInt(u32, bytes[offset..][0..4], .little);
}
fn off(address: usize) usize {
    return address - profile.boot_load_addr + 0x800;
}
fn at(bytes: []const u8, address: usize) !u32 {
    return word(bytes, off(address));
}
fn pin(bytes: []const u8, address: usize, size: usize, digest: []const u8) !void {
    const start = off(address);
    if (start > bytes.len or size > bytes.len - start or
        !std.mem.eql(u8, &catalog.sha256Hex(bytes[start..][0..size]), digest))
        return error.UnrecognizedS2RandomOrigin;
}
fn imm(op: u32) u16 {
    return @truncate(op);
}
fn shifted(op: u32) u16 {
    return @as(u16, 1) << @as(u4, @truncate((op >> 6) & 31));
}
fn signedPointer(high: u32, low: u32) u32 {
    const offset: i32 = @as(i16, @bitCast(imm(low)));
    return (@as(u32, imm(high)) << 16) +% @as(u32, @bitCast(offset));
}
fn jal(address: usize, op: u32) !u32 {
    if (op >> 26 != 3) return error.UnrecognizedS2RandomOrigin;
    return @as(u32, @intCast((address + 4) & 0xf0000000)) | ((op & 0x03ffffff) << 2);
}

fn inspect(exe: []const u8, boot: []const u8) !Source {
    if (try word(exe, 0x10) != entry or try word(exe, 0x18) != profile.boot_load_addr)
        return error.UnrecognizedS2RandomOrigin;
    for (exe_checks) |c| if (try at(exe, c[0]) != c[1]) return error.UnrecognizedS2RandomOrigin;
    for (boot_checks) |c| if (try word(boot, c[0]) != c[1]) return error.UnrecognizedS2RandomOrigin;

    // Authenticate registers, shifts, additions and transition delay slots
    // before extracting operands; no copy of executable bytes goes to wire.
    try pin(exe, seed_body, 96, "132ea113c3a31a0f0d82be6cb08b7352cfbb962fe2abffd4f6762e22d19ed1fc");
    try pin(exe, draw, 48, "f21247275ad43b703707d6137e04c39a43af9fc998db891964a8f70fbfc5d11a");
    const setter = try jal(0x8006de78, try at(exe, 0x8006de78));
    if (setter != draw + 48) return error.UnrecognizedS2RandomOrigin;
    try pin(exe, setter, 12, "a595c5532c1c2ab55cf08cc468acaa3fa845c5fc32f1285e7e5633e063628583");

    const state_read = signedPointer(try at(exe, draw + 4), try at(exe, draw + 8));
    const state_draw = signedPointer(try at(exe, draw + 28), try at(exe, draw + 32));
    const state_seed = signedPointer(try at(exe, setter), try at(exe, setter + 8));
    const phase = signedPointer(try at(exe, seed_body), try at(exe, seed_body + 4));
    const clear_begin = signedPointer(try at(exe, entry), try at(exe, entry + 4));
    const clear_end = signedPointer(try at(exe, entry + 8), try at(exe, entry + 12));
    if (state_seed != state_read or state_seed != state_draw or
        state_seed < clear_begin or state_seed >= clear_end or (state_seed - clear_begin) % 4 != 0 or
        phase < clear_begin or phase >= clear_end or (phase - clear_begin) % 4 != 0)
        return error.UnrecognizedS2RandomOrigin;

    const saved_page = imm(try at(exe, 0x8006de44));
    const phase_weight = ((shifted(try at(exe, 0x8006de2c)) - 1) *
        shifted(try at(exe, 0x8006de34)) + 1) * shifted(try at(exe, 0x8006de50));
    const result: Source = .{
        .state_address = state_seed,
        .phase_address = phase,
        .clock_offsets = .{
            saved_page + imm(try at(exe, 0x8006de68)),
            saved_page + imm(try at(exe, 0x8006de64)),
            saved_page + imm(try at(exe, 0x8006de4c)),
        },
        .seed_weights = .{
            1,
            shifted(try at(exe, 0x8006de6c)) + 1,
            (shifted(try at(exe, 0x8006de54)) + 1) * shifted(try at(exe, 0x8006de5c)),
            phase_weight,
        },
        .multiplier = (@as(u32, imm(try at(exe, draw))) << 16) | imm(try at(exe, draw + 12)),
        .increment = imm(try at(exe, draw + 24)),
        .mask = imm(try at(exe, draw + 44)),
        .mode8_setter = setter,
        .named_result = @intCast(imm(try at(exe, 0x8006de84))),
    };
    if (result.clock_offsets[0] != imm(try word(boot, 0x1564)) or
        result.named_result != imm(try word(boot, 0xc24)))
        return error.UnrecognizedS2RandomOrigin;
    try result.validate();
    return result;
}

pub fn observe(exe: []const u8, boot: []const u8) !Source {
    if (exe.len != profile.boot_size or
        !std.mem.eql(u8, &catalog.sha256Hex(exe), profile.boot_sha256))
        return error.UnrecognizedS2RandomOrigin;
    _ = boot_source.decode(boot) catch return error.UnrecognizedS2RandomOrigin;
    return inspect(exe, boot);
}

fn readFixture(comptime env: []const u8) ![]u8 {
    const t = std.testing;
    const path = t.environ.getAlloc(t.allocator, env) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer t.allocator.free(path);
    return std.Io.Dir.cwd().readFileAlloc(t.io, path, t.allocator, .limited(1024 * 1024));
}

test "native RNG origin observes US CRT, named mode-8 reset and original field stream" {
    const t = std.testing;
    const exe = try readFixture("SUIKODEN_TEST_S2_SLUS");
    defer t.allocator.free(exe);
    const boot = try readFixture("SUIKODEN_TEST_S2_BOOT_BIN");
    defer t.allocator.free(boot);
    const found = try observe(exe, boot);
    try t.expectEqual(@as(u32, 0x80109960), found.state_address);
    try t.expectEqual(@as(u32, 0x8010d704), found.phase_address);
    try t.expectEqual([3]u16{ 0x9a52, 0x9a54, 0x9a56 }, found.clock_offsets);
    try t.expectEqual([4]u16{ 1, 5, 10, 1000 }, found.seed_weights);
    try t.expectEqual(@as(u32, 0x41c64e6d), found.multiplier);
    try t.expectEqual(@as(u16, 0x3039), found.increment);
    try t.expectEqual(@as(u16, 0x7fff), found.mask);
    try t.expectEqual(@as(u32, 0x800d4c5c), found.mode8_setter);
    try t.expectEqual(@as(u8, 2), found.named_result);

    // Source-structure negatives must fail even without the whole-file hash.
    for ([_]usize{ entry + 12, 0x8006de54, 0x8006de78, draw + 20, 0x800d4c64, 0x8009d580 }) |address| {
        const i = off(address);
        exe[i] ^= 1;
        try t.expectError(error.UnrecognizedS2RandomOrigin, inspect(exe, boot));
        exe[i] ^= 1;
    }
    for ([_]usize{ 0x154c, 0xc24, 0xc68, 0x62b8 }) |i| {
        boot[i] ^= 1;
        try t.expectError(error.UnrecognizedS2RandomOrigin, inspect(exe, boot));
        boot[i] ^= 1;
    }
    try t.expectError(error.UnrecognizedS2RandomOrigin, observe(exe[0 .. exe.len - 1], boot));
    try t.expectError(error.UnrecognizedS2RandomOrigin, observe(exe, boot[0 .. boot.len - 1]));
}

test "native RNG origin rejects absent source" {
    try std.testing.expectError(error.UnrecognizedS2RandomOrigin, observe(&.{}, &.{}));
}
