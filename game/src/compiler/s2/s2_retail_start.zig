//! Compiler input only: the field tuple written by New Game in the North
//! American S2 BOOT overlay. This does not select a room, seed a save, or
//! admit a package. The caller still identifies the disc via s2_release.
const std = @import("std");

pub const Start = struct { region: u8, area: u8, scene: u8, x: i32, y: i32, potch: u32 };
pub const Error = error{ UnsupportedBootSource, UnsupportedNewGamePath };

// CDROM/270_BOOT/BOOT.BIN, not the SLUS_009.58 executable that loads it.
const boot_size = 296484;
const boot_sha = "1cb9f738514f628277110668093d8126387342af72dcf2cfff29f58e986af870";
const values = [3]usize{ 0x1684, 0x1698, 0x16d4 }; // addiu v0,zero: X, Y, potch

fn digest(bytes: []const u8) [64]u8 {
    var result: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &result, .{});
    return std.fmt.bytesToHex(result, .lower);
}

fn word(bytes: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, bytes[at..][0..4], .little);
}

/// Different code, incomplete source, or an otherwise plausible edited
/// operand cannot confer the original release's starting position.
pub fn decode(boot: []const u8) Error!Start {
    if (boot.len != boot_size) return error.UnsupportedBootSource;
    const start = try readPath(boot);
    if (!std.mem.eql(u8, &digest(boot), boot_sha)) return error.UnsupportedBootSource;
    return start;
}

// Private so a valid instruction layout alone cannot certify a retail start.
fn readPath(boot: []const u8) Error!Start {
    const lo = 0x153c;
    const end = 0x16e4;
    if (boot.len < end or word(boot, 4) != 0x8015e2e4 or
        word(boot, 0x48 + 25 * 4) != 0x8015e704 or word(boot, 0x48 + 26 * 4) != 0x8015e73c)
        return error.UnsupportedNewGamePath;

    // At overlay base 8015DC50, state 25 points to +0AB4, not Continue.
    // Authenticate its entire entry through the +0ADC JAL and +0AE0 delay.
    if (!std.mem.eql(u8, &digest(boot[0x0ab4..0x0ae4]), "463e4cbfe88c1d9d36f46b07e4b50e5b0e5f527b3f38f7d985b6fc360e6c810b"))
        return error.UnsupportedNewGamePath;

    // All 106 instructions from the callee entry through the potch store.
    // Mask only the three little-endian literal operands, not their opcodes.
    // This authenticates branches/delays, mode/region/area/scene's zero
    // stores and the +1688 ADDU that makes X/Y address the saved +8000 page.
    var path = boot[lo..end].*;
    for (values) |at| @memset(path[at - lo ..][0..2], 0);
    if (!std.mem.eql(u8, &digest(&path), "89b5b52058028195e188dd003759c8c37ebaa74fdc8208e2e4c396e1bbe5461c"))
        return error.UnsupportedNewGamePath;

    // X/Y are stored as halfwords and loaded unsigned by the field. Potch
    // is a full word, so the ADDIU's sign extension is retained by the SW.
    const x: u16 = @truncate(word(boot, values[0]));
    const y: u16 = @truncate(word(boot, values[1]));
    const cash: i16 = @bitCast(@as(u16, @truncate(word(boot, values[2]))));
    return .{ .region = 0, .area = 0, .scene = 0, .x = x, .y = y, .potch = @bitCast(@as(i32, cash)) };
}

fn original(comptime key: []const u8) ![]u8 {
    const a = std.testing.allocator;
    const path = std.testing.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    return std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, a, .limited(1024 * 1024));
}

test "S2 retail start rejects truncation without an original" {
    try std.testing.expectError(error.UnsupportedBootSource, decode(&.{}));
    const prefix: [0x16e3]u8 = @splat(0);
    try std.testing.expectError(error.UnsupportedNewGamePath, readPath(&prefix));
}

test "S2 retail start authenticates the original and reads its pixel and potch operands" {
    const boot = try original("SUIKODEN_TEST_S2_BOOT_BIN");
    defer std.testing.allocator.free(boot);
    const expected: Start = .{ .region = 0, .area = 0, .scene = 0, .x = 392, .y = 304, .potch = 200 };
    try std.testing.expectEqual(expected, try decode(boot));
    try std.testing.expectError(error.UnsupportedBootSource, decode(boot[0 .. boot.len - 1]));
    const sparse = try std.testing.allocator.alloc(u8, boot_size);
    defer std.testing.allocator.free(sparse);
    @memset(sparse, 0);
    @memcpy(sparse[0..0xb4], boot[0..0xb4]);
    @memcpy(sparse[0x0ab4..0x0ae4], boot[0x0ab4..0x0ae4]);
    @memcpy(sparse[0x153c..0x16e4], boot[0x153c..0x16e4]);
    try std.testing.expectEqual(expected, try readPath(sparse));
    try std.testing.expectError(error.UnsupportedBootSource, decode(sparse));

    for ([_]struct { at: usize, instruction: u32 }{
        .{ .at = 0xac, .instruction = 0x8015e73c }, // Continue instead of New Game
        .{ .at = 0x0ae0, .instruction = 0xae006270 }, // saved pointer destroyed in call delay
        .{ .at = 0x1560, .instruction = 0x08057ccd }, // jump to +16E4 past every requested write
        .{ .at = 0x1618, .instruction = 0x00002821 }, // index reset in the preceding loop's delay
        .{ .at = 0x1688, .instruction = 0x00001821 }, // X and Y no longer write to the save page
        .{ .at = 0x16e0, .instruction = 0xac6214fc }, // right potch, wrong saved word
    }) |mutation| {
        const where = boot[mutation.at..][0..4];
        const saved = where.*;
        std.mem.writeInt(u32, where, mutation.instruction, .little);
        try std.testing.expectError(error.UnsupportedNewGamePath, decode(boot));
        where.* = saved;
    }
    // Source operands, not constants in the decoder. Only the real, complete
    // overlay is authorized: a successfully parsed alteration is not retail.
    std.mem.writeInt(u16, boot[values[0]..][0..2], 160, .little);
    std.mem.writeInt(u16, boot[values[1]..][0..2], 280, .little);
    std.mem.writeInt(u16, boot[values[2]..][0..2], 777, .little);
    try std.testing.expectEqual(Start{ .region = 0, .area = 0, .scene = 0, .x = 160, .y = 280, .potch = 777 }, try readPath(boot));
    try std.testing.expectError(error.UnsupportedBootSource, decode(boot));
}

test "S2 retail start field consumer reads these exact saved coordinates" {
    const slus = try original("SUIKODEN_TEST_S2_SLUS");
    defer std.testing.allocator.free(slus);
    try std.testing.expectEqual(@as(usize, 651264), slus.len);
    try std.testing.expectEqualSlices(u8, "PS-X EXE", slus[0..8]);
    try std.testing.expectEqual(@as(u32, 0x8006b000), word(slus, 0x18));
    // SLUS 80090574..800905F4: mode, region, area, scene -> manager+4,1,2,3;
    // saved +9A46/+9A48 -> manager+20h/+22h via unsigned halfword loads.
    const at = 2048 + 0x80090574 - 0x8006b000;
    try std.testing.expectEqualSlices(u8, "3c022e48f47006a64a9c0255316c85a8a61c11070384cd6cc01785e0dc777c4e", &digest(slus[at..][0..0x84]));
}
