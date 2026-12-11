//! Independent original-US resident-code guard for the ordinary position
//! workers. Only digests/addresses are checked in, never executable bytes.
const std = @import("std");

fn slice(exe: []const u8, address: u32, length: usize) ![]const u8 {
    const load: u32 = 0x8006b000;
    if (address < load) return error.InvalidS2ResidentAddress;
    const start = @as(usize, address - load) + 0x800;
    if (start > exe.len or length > exe.len - start) return error.InvalidS2ResidentAddress;
    return exe[start..][0..length];
}

fn digest(bytes: []const u8, expected: *const [64]u8) !void {
    var result: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &result, .{});
    const hex = std.fmt.bytesToHex(result, .lower);
    try std.testing.expectEqualSlices(u8, expected, &hex);
}

test "US actions 04 and 30 dispatch to the same resident cardinal controller" {
    const t = std.testing;
    const env = t.environ.getAlloc(t.allocator, "SUIKODEN_TEST_S2_SLUS") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer t.allocator.free(env);
    const exe = try std.Io.Dir.cwd().readFileAlloc(t.io, env, t.allocator, .limited(1024 * 1024));
    defer t.allocator.free(exe);
    try digest(exe, "7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1");
    try t.expectEqual(@as(u32, 0x8006b000), std.mem.readInt(u32, exe[0x18..0x1c], .little));
    const table = 0x800ecbb0;
    const cases = [_]struct {
        op: u8,
        entry: u32,
    }{
        .{ .op = 0x04, .entry = 0x800a5de0 },
        .{ .op = 0x30, .entry = 0x800a611c },
        .{ .op = 0x2b, .entry = 0x800a4f64 },
    };
    for (cases) |case| try t.expectEqual(case.entry, std.mem.readInt(u32, (try slice(exe, table + @as(u32, case.op) * 4, 4))[0..4], .little));

    // Pin phase-zero operand capture, reserved/kind checks, phase-one wait,
    // PC rewind and release. Both workers pass a2=0 to the shared controller.
    try digest(try slice(exe, 0x800a5de0, 0x800a5f78 - 0x800a5de0), "93c146356ca60638065ff45836a53d35cf403795f621f56a580a6c4ebd65112f");
    try digest(try slice(exe, 0x800a611c, 0x800a6380 - 0x800a611c), "32996458797fc8adcf8bf8833f93beeadf8ce299686197041eba5f6ac4c4b988");
    try digest(try slice(exe, 0x800a57ec, 0x800a590c - 0x800a57ec), "52280ed871d159415e7e25e36ff6ced351fbcd98ae3d392beac22e3c7dafdba5");
    // Live actor+3 sample, sibling axis helpers and ordinary terrain hook.
    try digest(try slice(exe, 0x800a4fcc, 0x800a51cc - 0x800a4fcc), "784c7f721ea45e7609d46dda67e06c652ba0b0aa3aff757c5f805cf77293a765");
    try digest(try slice(exe, 0x80096fbc, 0x80097024 - 0x80096fbc), "ad5a5515b7ec17c4002f6cf757acc7d5e8502a50f9ac81696845fe11da98704c");
    try digest(try slice(exe, 0x800a4f64, 0x800a4fcc - 0x800a4f64), "fa331710de5b66f75b11653b36939a5e7735eaf30e638d8526e26e823bc88bdb");
    try t.expectError(error.InvalidS2ResidentAddress, slice(exe, 0x8006afff, 4));
    try t.expectError(error.InvalidS2ResidentAddress, slice(exe[0..0x800], 0x8006b000, 1));
}
