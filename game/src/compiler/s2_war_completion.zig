//! US Suikoden II WAR overlay teardown evidence. The field's 2A selector
//! chooses an ISO extent through s2_battle_routes; it must not run this on
//! launch. Only native phase 6 follows the selector switch decoded here.
//! This describes story writes, not victory objectives or permission to
//! resume a field event. No assets, CPU emulation, or runtime state.
const std = @import("std");

pub const base: u32 = 0x8010dc50;
pub const story: u32 = 0x8006aed7;
const Invalid = error{UnsupportedWarCompletion};

pub const Extra = struct { manager_byte: u8, if_bits: u8, also_set: u8 };
pub const StoryWrite = struct { byte: u8, set: u8, extra: ?Extra = null };
pub const Completion = struct {
    // Null is a proved no-op, never an unknown/unrecognized instruction.
    write: ?StoryWrite,
    result_byte: u8,
};

/// Bounds-checked original US WAR program image, also used for formation and objective evidence.
pub const Words = struct {
    bytes: []const u8,

    pub fn word(r: Words, at: u32) Invalid!u32 {
        if (at < base or at & 3 != 0) return error.UnsupportedWarCompletion;
        const i: usize = at - base;
        if (i > r.bytes.len or r.bytes.len - i < 4) return error.UnsupportedWarCompletion;
        return std.mem.readInt(u32, r.bytes[i..][0..4], .little);
    }
    pub fn matches(r: Words, at: u32, words: []const u32) Invalid!void {
        for (words, 0..) |expected, i| if (try r.word(at + @as(u32, @intCast(i)) * 4) != expected) return error.UnsupportedWarCompletion;
    }
    pub fn imm(r: Words, at: u32, upper: u16) Invalid!u16 {
        const w = try r.word(at);
        if (w >> 16 != upper) return error.UnsupportedWarCompletion;
        return @truncate(w);
    }
    pub fn addrPair(r: Words, hi_at: u32, hi_op: u16, lo_at: u32, lo_op: u16) Invalid!u32 {
        const hi = try r.imm(hi_at, hi_op);
        const lo: i16 = @bitCast(try r.imm(lo_at, lo_op));
        return (@as(u32, hi) << 16) +% @as(u32, @bitCast(@as(i32, lo)));
    }
    pub fn target(r: Words, at: u32, op: u6) Invalid!u32 {
        const w = try r.word(at);
        if (w >> 26 != op) return error.UnsupportedWarCompletion;
        const dest = 0x80000000 | ((w & 0x03ffffff) << 2);
        _ = try r.word(dest);
        return dest;
    }
    pub fn branch(r: Words, at: u32, upper: u16) Invalid!u32 {
        const displacement: i16 = @bitCast(try r.imm(at, upper));
        const dest = at + 4 +% @as(u32, @bitCast(@as(i32, displacement) * 4));
        _ = try r.word(dest);
        return dest;
    }
    pub fn indexed(r: Words, table: u32, index: u8) Invalid!u32 {
        _ = try r.word(table);
        const to = try r.word(table + @as(u32, index) * 4);
        _ = try r.word(to);
        return to;
    }
};

fn indexByte(address: u32, start: u32) Invalid!u8 {
    if (address < start or address - start > 255) return error.UnsupportedWarCompletion;
    return @intCast(address - start);
}
fn oneBit(raw: u16) Invalid!u8 {
    if (raw == 0 or raw > 255 or raw & (raw - 1) != 0) return error.UnsupportedWarCompletion;
    return @intCast(raw);
}

fn decodeCase(r: Words, at: u32, done: u32, manager: u32) Invalid!?StoryWrite {
    if (at == done) return null;
    // Six plain OR writers use the jump delay slot for the store.
    if (try r.word(at) == 0x3c038006) {
        try r.matches(at + 4, &.{0x34639000});
        const disp = try r.imm(at + 8, 0x9062);
        try r.matches(at + 12, &.{0});
        const mask = try oneBit(try r.imm(at + 16, 0x3442));
        if (try r.target(at + 20, 2) != done or try r.imm(at + 24, 0xa062) != disp) return error.UnsupportedWarCompletion;
        return .{ .byte = try indexByte(0x80069000 + @as(u32, disp), story), .set = mask };
    }
    // Two writers first set the base bit in the BRANCH delay slot; the
    // additional bit depends on one live byte from this overlay's manager.
    try r.matches(at, &.{ 0x3c048006, 0x34849000 });
    const disp = try r.imm(at + 12, 0x9085);
    const gate = try r.addrPair(at + 8, 0x3c02, at + 16, 0x9042);
    const mask = try oneBit(try r.imm(at + 20, 0x34a3));
    const condition = try oneBit(try r.imm(at + 24, 0x3042));
    if (try r.branch(at + 28, 0x1040) != done or try r.imm(at + 32, 0xa083) != disp) return error.UnsupportedWarCompletion;
    const both = try r.imm(at + 36, 0x34a2);
    if (both & mask != mask) return error.UnsupportedWarCompletion;
    const extra = try oneBit(both ^ mask);
    const store = if (at + 44 == done) at + 40 else target: {
        if (try r.target(at + 40, 2) != done) return error.UnsupportedWarCompletion;
        break :target at + 44;
    };
    if (try r.imm(store, 0xa082) != disp) return error.UnsupportedWarCompletion;
    return .{ .byte = try indexByte(0x80069000 + @as(u32, disp), story), .set = mask, .extra = .{ .manager_byte = try indexByte(gate, manager), .if_bits = condition, .also_set = extra } };
}

/// Read a physically matched WAR_01..16 extent for its actual selector.
/// Selector 0 aliases WAR_16's *file* in SLUS, but is not a seventeenth
/// authored scenario; do not normalize a raw runtime selector to another one.
pub fn inspect(data: []const u8, selector: u8) Invalid!Completion {
    if (selector < 1 or selector > 16 or data.len > 0x200000) return error.UnsupportedWarCompletion;
    const r = Words{ .bytes = data };
    const init = try r.indexed(base, 0);
    const update = try r.indexed(base, 1);
    // Cross-check the active manager's base from the initializer. Its result
    // byte is independently cleared there and read signed by the final phase.
    const manager = try r.addrPair(init + 20, 0x3c02, init + 24, 0x2444);
    if (manager < base or manager >= 0x80200000 or try r.addrPair(init + 64, 0x3c03, init + 68, 0x2463) != manager) return error.UnsupportedWarCompletion;
    try r.matches(init + 108, &.{0xa0600043});
    try r.matches(update + 24, &.{ 0x2c620007, 0x1040005f, 0xafbf0014 });
    const phases = try r.addrPair(update + 36, 0x3c02, update + 40, 0x2442);
    try r.matches(update + 44, &.{ 0x00031880, 0x00621821, 0x8c620000, 0, 0x00400008, 0 });
    const phase = try r.indexed(phases, 6);
    const leave = try r.target(phase, 3);
    try r.matches(phase + 4, &.{0});
    const result = try indexByte(try r.addrPair(phase + 8, 0x3c03, phase + 12, 0x8064), manager);
    if (result != 67) return error.UnsupportedWarCompletion;
    try r.matches(phase + 16, &.{ 0x2403ffff, 0x10830004, 0x24020002 });
    if (try r.target(phase + 28, 2) != phase + 40) return error.UnsupportedWarCompletion;
    try r.matches(phase + 32, &.{ 0x00601021, 0x00001021, 0x8fbf0014 });
    // Native selector: field globals @ 80061000 + 1264, not a combat ID.
    try r.matches(leave, &.{ 0x3c048006, 0x90842264, 0x27bdffe8, 0xafbf0010 });
    const sw = try r.target(leave + 16, 3);
    try r.matches(leave + 20, &.{0});
    try r.matches(sw, &.{ 0x2483ffff, 0x2c620010 });
    const done = try r.branch(sw + 8, 0x1040);
    try r.matches(done, &.{ 0x03e00008, 0 });
    const cases = try r.addrPair(sw + 12, 0x3c02, sw + 16, 0x2442);
    try r.matches(sw + 20, &.{ 0x00031880, 0x00621821, 0x8c620000, 0, 0x00400008, 0 });
    return .{ .result_byte = result, .write = try decodeCase(r, try r.indexed(cases, selector - 1), done, manager) };
}

test "unknown or unlinked result code cannot become a no-op" {
    var bytes: [64]u8 = @splat(0);
    const r = Words{ .bytes = &bytes };
    try std.testing.expectError(error.UnsupportedWarCompletion, inspect(&bytes, 1));
    try std.testing.expectError(error.UnsupportedWarCompletion, inspect(&bytes, 0));
    try std.testing.expectError(error.UnsupportedWarCompletion, inspect(&bytes, 17));
    try std.testing.expectError(error.UnsupportedWarCompletion, decodeCase(r, base, base + 56, base));
    // Synthetic plain writer. Branch target and store must both belong to
    // its exact control flow. A redirected delay-slot store must not parse.
    const ops = [_]u32{ 0x3c038006, 0x34639000, 0x90621ed8, 0, 0x34420008, 0x08000000 | (((base + 56) >> 2) & 0x03ffffff), 0xa0621ed8 };
    for (ops, 0..) |w, i| std.mem.writeInt(u32, bytes[4 * i ..][0..4], w, .little);
    try std.testing.expectEqual(StoryWrite{ .byte = 1, .set = 8 }, (try decodeCase(r, base, base + 56, base)).?);
    bytes[24] ^= 1;
    try std.testing.expectError(error.UnsupportedWarCompletion, decodeCase(r, base, base + 56, base));
}

test "all sixteen physically selected WAR overlays expose the original final-phase story and result contract" {
    const a = std.testing.allocator;
    const path = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_WAR_DIR") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer a.free(path);
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer dir.close(io);
    // Independent source instruction/dataflow review, not a scenario-name or
    // story-name lookup. Null entries select exactly the common return.
    const expected = [_]?StoryWrite{
        .{ .byte = 0xa9, .set = 0x40 },                                                                      .{ .byte = 0xaa, .set = 2 },    .{ .byte = 0x0c, .set = 0x80 }, null,
        .{ .byte = 0x10, .set = 0x80 },                                                                      .{ .byte = 0x74, .set = 0x20 }, .{ .byte = 0x75, .set = 8 },    .{ .byte = 0x77, .set = 0x10, .extra = .{ .manager_byte = 12, .if_bits = 4, .also_set = 0x20 } },
        .{ .byte = 0x78, .set = 0x10, .extra = .{ .manager_byte = 13, .if_bits = 0x10, .also_set = 0x20 } }, null,                           null,                           null,
        null,                                                                                                null,                           null,                           null,
    };
    for (expected, 1..) |effect, i| {
        var name: [32]u8 = undefined;
        const bytes = try dir.readFileAlloc(io, try std.fmt.bufPrint(&name, "WAR_{d:0>2}.BIN", .{i}), a, .limited(0x200000));
        defer a.free(bytes);
        try std.testing.expectEqual(Completion{ .write = effect, .result_byte = 67 }, try inspect(bytes, @intCast(i)));
        // The raw selector load's destination is part of the proof, as is the
        // signed byte read which selects 2 vs -1 at native teardown.
        bytes[0x580] ^= 1;
        try std.testing.expectError(error.UnsupportedWarCompletion, inspect(bytes, @intCast(i)));
        bytes[0x580] ^= 1;
        bytes[0x4c8] ^= 2;
        try std.testing.expectError(error.UnsupportedWarCompletion, inspect(bytes, @intCast(i)));
    }
}
