//! Additive physical PARTYIN worker analysis for the normal campaign export.
//! Retains original data signatures and a bounded branch, not overlay code.
const std = @import("std");
const calls = @import("s2_program_args").calls;

const projection = calls.party_in;
fn word(raw: []const u8, off: usize) !u32 {
    if (off > raw.len or raw.len - off < 4) return error.UnrecognizedS2PartyWorker;
    return std.mem.readInt(u32, raw[off..][0..4], .little);
}

fn immediate(raw: []const u8, off: usize, prefix: u16) !u16 {
    const full = try word(raw, off);
    if (full >> 16 != prefix) return error.UnrecognizedS2PartyWorker;
    return @truncate(full);
}

pub fn project(a: std.mem.Allocator, resource: calls.Resource, raw: []const u8) !projection.Worker {
    if (resource.selector != 27 and resource.selector != 28) return error.UnrecognizedS2PartyWorker;
    const w = projection.canonical.workers[resource.selector - 27];
    const base: u32 = if (w.bank == 0) 0x8010dc50 else 0x8015dc50;
    if (!w.matches(resource) or !resource.verifiedBytes(w.lba, raw))
        return error.UnrecognizedS2PartyWorker;
    // The real state jump table relinks in each original bank. The handlers
    // below use identical opcode words at identical relative offsets.
    const Check = struct { usize, u32 };
    for ([_]Check{
        .{ 0, base + 0x2c8 },
        // Both callbacks use the independently sourced 172-byte work owner.
        .{ 0x320, 0x240500ac },
        .{ 0x12d8, 0x27bdffb0 },
        // Style zero selects 8x12 cells in resident 8006B7A8[0] -> 8008B590.
        .{ 0x6f8, 0x3610b51c },
        .{ 0x734, 0xafa00010 },
        .{ 0x748, 0xae820094 },
        .{ 0x1358, 0x3442b4e0 },
        .{ 0x1378, 0x3442b4b4 },
        .{ 0x13a8, 0x3442b824 },
        .{ 0x1464, 0x24020001 },
        .{ 0x1474, 0x14620004 },
        .{ 0x147c, 0x3c050000 | ((base + 0x4c9c) >> 16) },
        .{ 0x1484, 0x24a50000 | ((base + 0x4c9c) & 0xffff) },
        // Actual window readiness, state3 notice, confirm+full-list branch.
        .{ 0x13dc, 0x30420002 },
        .{ 0x13e0, 0x14400864 },
        .{ 0x1540, 0xa2a30088 },
        .{ 0x1564, 0x14600072 },
        .{ 0x1630, 0x16020018 },
        .{ 0x166c, 0x24020014 },
        .{ 0x1730, 0x2462ffff },
        .{ 0x1734, 0xa2a20088 },
        // The font/asset and window callbacks gate the post-confirm work.
        .{ 0x179c, 0x14430775 },
        // Actual membership mutation not the earlier state3 queue.
        .{ 0x2ffc, 0x92450010 },
        .{ 0x3000, 0x0040f809 },
        .{ 0x30f0, 0x92a30005 },
        // Original destructor consumes four children, graphic and work.
        .{ 0x34dc, 0x3610beb4 },
        .{ 0x3534, 0x3442a994 },
        .{ 0x3544, 0x344255e8 },
        .{ 0x3558, 0x0000a821 },
    }) |k| if (try word(raw, k[0]) != k[1]) return error.UnrecognizedS2PartyWorker;
    for ([_]Check{
        .{ 0, 0x133c },  .{ 1, 0x1354 },  .{ 2, 0x13cc },  .{ 3, 0x1544 },  .{ 4, 0x176c },
        .{ 5, 0x17b0 },  .{ 20, 0x2bf0 }, .{ 21, 0x2e4c }, .{ 22, 0x2eec }, .{ 23, 0x2f90 },
        .{ 24, 0x3068 }, .{ 25, 0x312c }, .{ 99, 0x34d8 },
    }) |k| if (try word(raw, 0x84 + k[0] * 4) != base + k[1]) return error.UnrecognizedS2PartyWorker;
    var actual = w;
    actual.window.x = @bitCast(try immediate(raw, 0x135c, 0x2405));
    actual.window.y = @bitCast(try immediate(raw, 0x1360, 0x2406));
    actual.window.initial_cols = @intCast(try immediate(raw, 0x700, 0x2406));
    actual.window.cols = @intCast(try immediate(raw, 0x137c, 0x2405));
    actual.window.rows = @intCast(try immediate(raw, 0x1384, 0x2406));
    actual.window.open_updates = @intCast(try immediate(raw, 0x13b0, 0x2405));
    if (try immediate(raw, 0x6f0, 0x2404) != @as(u16, @bitCast(actual.window.x)) or
        try immediate(raw, 0x6fc, 0x2405) != @as(u16, @bitCast(actual.window.y)) or
        try immediate(raw, 0x704, 0x2407) != actual.window.rows)
        return error.UnrecognizedS2PartyWorker;
    const role_text = (try @import("s2_text.zig").decodeFixedName(a, raw[0x4c9c..0x4ca8])) orelse
        return error.UnrecognizedS2PartyWorker;
    defer a.free(role_text);
    if (role_text.len != actual.role_text.len) return error.UnrecognizedS2PartyWorker;
    actual.role_text = role_text[0..11].*;
    actual.notice_ticks = @intCast(try immediate(raw, 0x1538, 0x2403));
    actual.confirm_mask = @intCast(try immediate(raw, 0x1578, 0x3062));
    actual.active_slots = @intCast(try immediate(raw, 0x1640, 0x2842));
    actual.free_slot_request = @intCast(try immediate(raw, 0x2ff0, 0x2404));
    actual.commit_entry = 0x80070000 | @as(u32, try immediate(raw, 0x2fec, 0x3442));
    actual.role = @intCast(try immediate(raw, 0x3004, 0x2406));
    actual.add_mode = @intCast(try immediate(raw, 0x30f4, 0x2402));
    actual.release_state = @intCast(try immediate(raw, 0x310c, 0x2402));
    if (!std.meta.eql(w, actual)) return error.UnrecognizedS2PartyWorker;
    return actual;
}

test "both real PARTYIN workers preserve stage, armed notice, commitment and destructor" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_PARTYIN_DIR") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    const slus_path = try t.environ.getAlloc(a, "SUIKODEN_TEST_S2_SLUS");
    const slus = try std.Io.Dir.cwd().readFileAlloc(t.io, slus_path, a, .limited(1024 * 1024));
    const load = try word(slus, 0x18);
    try t.expectEqual(@as(u32, 0x8006b000), load);
    const Check = struct { u32, u32 };
    for ([_]Check{
        // A70 and A86 both dereference the same global base, then write
        // beginning at +12CA. A70 strides bytes, A86 zero-extends and
        // stores halfwords (including the zero high byte).
        .{ 0x800a0194, 0x8c63bde0 },
        .{ 0x800a01a0, 0x246812ca },
        .{ 0x800a01c4, 0xa0830000 },
        .{ 0x800a014c, 0x8c45bde0 },
        .{ 0x800a0158, 0x90430000 },
        .{ 0x800a0160, 0xa4a312ca },
        .{ 0x800a0170, 0x24a50002 },
        // A46 checks +0B, records the selected registered entry at +5C,
        // then latches phase38 for ordinary mode (mode1 selects phase32).
        .{ 0x800a0ad0, 0x90c2000b },
        .{ 0x800a0b38, 0x8ce7dc50 },
        .{ 0x800a0b40, 0xacc7005c },
        .{ 0x800a0b54, 0x3c078016 },
        .{ 0x800a0b58, 0x8ce7dc50 },
        .{ 0x800a0b60, 0xacc7005c },
        .{ 0x800a0b6c, 0x24020038 },
        .{ 0x800a0b70, 0x24020032 },
        .{ 0x800a0b74, 0xa0c20000 },
        // The normal phase14 epilogue does not overwrite the selected
        // phase when its encounter-request mask is zero.
        .{ 0x80090ec8, 0x8c42111c },
        .{ 0x80090ed0, 0x30420180 },
        .{ 0x80090ed4, 0x104002f1 },
        .{ 0x80090674, 0x2442b82c },
        .{ 0x8006b90c, 0x800917a4 },
        .{ 0x8006b910, 0x800917ac },
        .{ 0x8006b914, 0x800917d8 },
        // Distinct phase38 pass invokes prehook, sets phase39. Its
        // presentation writes target +121C/+121E, not the arg scratch.
        .{ 0x800917a4, 0x08024600 },
        .{ 0x800917a8, 0x24020039 },
        .{ 0x80091800, 0x0c02485b },
        .{ 0x80091804, 0xa2220000 },
        .{ 0x80092194, 0xa443121c },
        .{ 0x800921a0, 0xa043121e },
        // No branch or wait interposed in phase39 from teardown to call.
        .{ 0x800917ac, 0x02202021 },
        .{ 0x800917b0, 0x0c024998 },
        .{ 0x800917b4, 0x24050001 },
        .{ 0x800917b8, 0x8e22005c },
        .{ 0x800917bc, 0x00000000 },
        .{ 0x800917c0, 0x0040f809 },
        .{ 0x800917c4, 0x02202021 },
        .{ 0x800917c8, 0xae220058 },
        .{ 0x800917cc, 0x2402003a },
        .{ 0x800917d4, 0xa2220000 },
        .{ 0x800926a8, 0x0c024dfa },
        .{ 0x8009382c, 0xa040000b },
    }) |check| try t.expectEqual(check[1], try word(slus, check[0] - load + 0x800));
    const dir = try std.Io.Dir.cwd().openDir(t.io, path, .{});
    defer dir.close(t.io);
    for (projection.canonical.workers, 0..) |w, i| {
        const name = if (i == 0) "PARTYIN1.BIN" else "PARTYIN2.BIN";
        const disc_name = if (i == 0) "CDROM/130_SHOP/PARTYIN1.BIN" else "CDROM/130_SHOP/PARTYIN2.BIN";
        const bytes = try dir.readFileAlloc(t.io, name, a, .limited(@as(usize, w.size) + 1));
        // The same two constructor relocations bind a fixed arg address
        // and copy it into the 172-byte work before the polling states.
        try t.expectEqual(@as(u32, 0x3c058006), try word(bytes, 0x2d4));
        try t.expectEqual(@as(u32, 0x34a522ca), try word(bytes, 0x2e0));
        try t.expectEqual(@as(u32, 0x91030000), try word(bytes, 0x36c));
        try t.expectEqual(@as(u32, 0x91030001), try word(bytes, 0x390));
        const source: calls.Resource = .{
            .selector = w.selector,
            .file = disc_name,
            .lba = w.lba,
            .size = w.size,
            .sha256 = w.source_sha256,
            .first_word = try word(bytes, 0),
            .family = .{
                .bank = w.bank,
                .constructor = w.entry_offset,
                .update = w.worker_offset,
                .handle_bytes = w.work_size,
            },
        };
        try t.expectEqual(w, try project(a, source, bytes));
        var forged = source;
        forged.file = name;
        try t.expectError(error.UnrecognizedS2PartyWorker, project(a, forged, bytes));
        bytes[0x1578] ^= 1;
        try t.expectError(error.UnrecognizedS2PartyWorker, project(a, source, bytes));
    }
}
