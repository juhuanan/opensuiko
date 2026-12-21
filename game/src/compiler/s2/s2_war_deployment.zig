//! Read-only S2 deployment projection, not an S1 army, command session, save,
//! or permission to launch a war. Each pass returns only the native position,
//! status and three occupied member cells. The original 20-byte records have
//! additional per-scenario fields not represented here.
const std = @import("std");
const units = @import("s2_war_units.zig");
const model = @import("s2_war_plan");
const original = @import("s2_war_completion.zig");
const Words = original.Words;
const base = original.base;
const invalid = error.UnverifiedWarDeployment;
const none: u8 = 0xff;

pub const Inputs = model.Inputs;
pub const Assignments = model.Assignments;
const Pool = model.Pool;
const Plan = model.Plan;
const Selection = model.Selection;
/// Evidence in a fresh-start package, not a writable formation. A preview,
/// an older package, or a continued game must not synthesize this reset.
pub const OpeningAssignmentOrigin = enum { boot_unassigned };

pub fn openingAssignmentOrigin(boot: []const u8) error{UnverifiedS2WarAssignmentReset}!OpeningAssignmentOrigin {
    checkAssignmentReset(boot) catch return error.UnverifiedS2WarAssignmentReset;
    return .boot_unassigned;
}

fn checkAssignmentReset(boot: []const u8) !void {
    // BOOT's native state table selects state 25 (not Continue), whose
    // entry at +0x0AB4 calls +0x153C. Verify through the JAL's delay slot.
    try requireWords(boot, 0x04, &.{0x8015e2e4});
    try requireWords(boot, 0x48 + 25 * 4, &.{0x8015e704});
    try requireBootBlock(boot, 0x0ab4, 0x0ae4, "463e4cbfe88c1d9d36f46b07e4b50e5b0e5f527b3f38f7d985b6fc360e6c810b");

    // The original initializer puts 0xff in saved +0x80D8+i, i = 0..27.
    // A jump anywhere on the way in can bypass the store. The delay slot
    // at +0x1618 (lui s5,0x8006) also executes on every loop iteration.
    try requireBootBlock(boot, 0x153c, 0x161c, "97fbe94546833d17a46874f5f01d892eafcf44a208c8baabd89a623b545f1897");
}

fn requireBootBlock(boot: []const u8, start: usize, end: usize, expected: *const [64]u8) !void {
    if (start > end or end > boot.len) return error.UnsupportedResetPath;
    var sha: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(boot[start..end], &sha, .{});
    if (!std.mem.eql(u8, &std.fmt.bytesToHex(sha, .lower), expected)) return error.UnsupportedResetPath;
}

/// Fail closed if the original field-resolved overlay does not exhibit the
/// exact two-pass writer, saved source, selection and availability contracts.
pub fn inspect(bytes: []const u8) error{UnverifiedWarDeployment}!Plan {
    const p = read(bytes) catch return invalid;
    return if (p.valid()) p else invalid;
}

/// Regional S2 tactics deployment inspector for non-US PS1 editions (PAL/JP),
/// tolerating shifted executable helper addresses (`SLES`/`SLPM`) while still
/// extracting the overlay's own 30-unit table and 44-member character ID map.
pub fn inspectRegional(bytes: []const u8) error{UnverifiedWarDeployment}!Plan {
    const p = readRegional(bytes) catch return invalid;
    return if (p.valid()) p else invalid;
}

fn readMembersRegional(r: Words, p: u32) !struct { address: u32, ids: [44]u8 } {
    try r.matches(p + 0x18, &.{ 0xafb10014, 0x10620026, 0xafb00010, 0x2862002c, 0x14400003 });
    const mapping = try r.addrPair(p + 0x40, 0x3c02, p + 0x44, 0x2442);
    var ids: [44]u8 = undefined;
    for (&ids, 0..) |*id, i| {
        const v = try r.word(mapping + 4 * @as(u32, @intCast(i)));
        if (v >= 128) return invalid;
        id.* = @intCast(v);
    }
    return .{ .address = mapping, .ids = ids };
}

fn readRegional(data: []const u8) !Plan {
    const source = try units.inspect(data);
    const r = Words{ .bytes = data };
    const tick = try r.indexed(base, 1);
    const phases = try r.addrPair(tick + 36, 0x3c02, tick + 40, 0x2442);
    const path = try units.setupPath(r, phases);
    const p = path.prepare;
    const assign = try r.target(p + 32, 3);
    const mapping = try readMembersRegional(r, try r.target(assign + 0x88, 3));
    for (source.rows) |side| for (side) |row| for (row.source_ids) |id| {
        if (id >= 128 and id != none) return invalid;
    };
    for (source.after_rows) |maybe| if (maybe) |a| {
        if (a.side >= 2 or a.slot >= 15 or (a.field != 7 and a.field != 3 and a.field != 4)) return invalid;
    };
    var select: ?Selection = null;
    if (source.init_kind == .overlay_rows_with_save_inputs) {
        const sel_fn = try r.target(assign + 0xa4, 3);
        const pref1 = try r.addrPair(sel_fn + 0x44, 0x3c02, sel_fn + 0x48, 0x2442);
        const pref2 = try r.addrPair(sel_fn + 0x10c, 0x3c03, sel_fn + 0x110, 0x2463);
        try same(pref2, pref1 + 28);
        const attr = try r.target(sel_fn + 0x1c0, 3);
        const records = try r.addrPair(attr + 0x24, 0x3c03, attr + 0x28, 0x2463);
        var out: Selection = undefined;
        const first = try checkedRange(r.bytes, pref1 + 16, 28);
        const second = try checkedRange(r.bytes, pref2 + 16, 28);
        for (&out.preferred, first, second) |*v, a, b| {
            if (a >= 16 or b >= 16) return invalid;
            v.* = .{ a, b };
        }
        const attr_bytes = try checkedRange(r.bytes, records, 44 * 40);
        for (&out.attribute_one, 0..) |*v, id|
            v.* = std.mem.indexOfScalar(u8, attr_bytes[id * 40 + 1 ..][0..3], 1) != null;
        select = out;
    }
    return .{ .units = .{
        .init_kind = source.init_kind,
        .deployment_offset = source.deployment_offset,
        .rows = source.rows,
        .after_rows = source.after_rows,
    }, .character_ids = mapping.ids, .selection = select };
}

fn same(actual: u32, expected: u32) !void {
    if (actual != expected) return invalid;
}
fn checkedRange(data: []const u8, at: u32, n: usize) ![]const u8 {
    if (at < base or at - base > data.len or n > data.len - (at - base)) return invalid;
    return data[at - base ..][0..n];
}

// WAR01 8011871C and its relocated peers: a war member is NOT a saved
// character ID. Original 80072844 modes 2,3,5,7 read bits 4,8,20h,80h at
// save+9E10. Support/leader selectors >=44 skip that table.
fn readMembers(r: Words, p: u32) !struct { address: u32, ids: [44]u8 } {
    try r.matches(p + 0x18, &.{ 0xafb10014, 0x10620026, 0xafb00010, 0x2862002c, 0x14400003, 0x3c108007 });
    try same(try r.target(p + 0x30, 2), p + 0xbc);
    try r.matches(p + 0x34, &.{ 0x2402ffff, 0x36102844, 0x24040002 });
    const mapping = try r.addrPair(p + 0x40, 0x3c02, p + 0x44, 0x2442);
    try r.matches(p + 0x48, &.{ 0x00031880, 0x00621821, 0x8c710000 });
    try r.matches(p + 0x5c, &.{ 0x0200f809, 0x02202821, 0x24030001, 0x14430014, 0x00001021 });
    try r.matches(p + 0x74, &.{ 0x24040003, 0x0200f809, 0x02202821, 0x1440000e, 0x00001021 });
    try r.matches(p + 0x8c, &.{ 0x24040005, 0x0200f809, 0x02202821, 0x14400007, 0x24040007 });
    try r.matches(p + 0xa4, &.{ 0x0200f809, 0x02202821, 0x00401821, 0x10600002, 0x2402ffff, 0x00001021 });
    var ids: [44]u8 = undefined;
    for (&ids, 0..) |*id, i| {
        const v = try r.word(mapping + 4 * @as(u32, @intCast(i)));
        if (v >= 128) return invalid;
        id.* = @intCast(v);
    }
    return .{ .address = mapping, .ids = ids };
}

// Check the deployment writer’s four inline calls as well as the shared
// helper above. All branches go to the same result, in order 2 / !3 / !5
// / !7. Register allocation differs, not the availability contract.
const QueryLayout = enum { ordinary, spilled, compare_s5 };
fn inlineAvailability(r: Words, first: u32, mode_at: u32, mode: u32, layout: QueryLayout) !void {
    try r.matches(mode_at, &.{mode});
    const offsets: [4]u32 = switch (layout) {
        .ordinary => .{ 0, 0x24, 0x44, 0x64 },
        .compare_s5 => .{ 0, 0x20, 0x40, 0x60 },
        .spilled => .{ 0, 0x2c, 0x54, 0x7c },
    };
    const end = first + offsets[3] + (if (layout == .spilled) @as(u32, 24) else 20);
    for (offsets, [_]u8{ 2, 3, 5, 7 }, 0..) |offset, expected, i| {
        const at = first + offset;
        try r.matches(at - 8, &.{ 0x3c018007, 0x34212844, 0x0020f809 });
        if (layout != .spilled or i == 0) try r.matches(at + 4, &.{0x02002821}) else try r.matches(at - 16, &.{0x02002821});
        if (i != 0) try r.matches(at - (if (layout == .spilled) @as(u32, 20) else 12), &.{0x24040000 | @as(u32, expected)});
        const branch: u32 = if (layout == .spilled) (if (i == 0) @as(u32, 16) else 12) else if (layout == .ordinary and i == 0) 12 else 8;
        const upper: u16 = if (i == 0) (if (layout == .compare_s5) @as(u16, 0x1455) else 0x1443) else if (i == 3) 0x1040 else 0x1440;
        try same(try r.branch(at + branch, upper), end);
        try r.matches(at + branch + 4, &.{if (i == 3) @as(u32, 0x2403ffff) else 0x00001821});
    }
    try r.matches(end - 4, &.{0x00001821});
}

fn readSelection(r: Words, p: u32, scratch: u32) !Selection {
    const pref1 = try r.addrPair(p + 0x44, 0x3c02, p + 0x48, 0x2442);
    const pref2 = try r.addrPair(p + 0x10c, 0x3c03, p + 0x110, 0x2463);
    try same(pref2, pref1 + 28);
    for ([_]u32{ 0x4c, 0x114 }) |o| try r.matches(p + o, &.{ if (o == 0x4c) @as(u32, 0x00821021) else 0x00431021, 0x90450000 });
    try same(try r.addrPair(p + 0x54, 0x3c02, p + 0x58, 0x8c44), scratch);
    try same(try r.addrPair(p + 0x11c, 0x3c02, p + 0x120, 0x8c43), scratch);
    try r.matches(p + 0x60, &.{ 0x80820000, 0, 0x1045fff3, 0, 0x24630001, 0x2862000e, 0x1440fff8, 0x24840003 });
    try r.matches(p + 0x128, &.{ 0x80620000, 0, 0x1045fff1, 0, 0x24840001, 0x2882000e, 0x1440fff8, 0x24630003 });
    // Both comparisons and the fallback test the SAME physical triplet.
    try same(try r.addrPair(p + 0x94, 0x3c04, p + 0x9c, 0x8c84), scratch);
    try same(try r.addrPair(p + 0x15c, 0x3c04, p + 0x164, 0x8c84), scratch);
    for ([_]u32{ 0xa8, 0x170 }) |off| try r.matches(p + off, &.{ 0x80620000, 0, 0x1046000b, 0, 0x80620001, 0, 0x10460005, 0, 0x80620002, 0, 0x14460004, 0x00001821 });
    const attr = try r.target(p + 0x1c0, 3);
    try same(try r.target(p + 0x204, 3), attr);
    try r.matches(p + 0x1c4, &.{ 0x24050001, 0x2403ffff, 0x14430032 });
    try r.matches(p + 0x208, &.{ 0x24050001, 0x10530011, 0x26100001, 0x2a020003, 0x1440fff5 });
    try r.matches(p + 0x280, &.{ 0x1053002c, 0x02401021, 0x26520001, 0x2a42000e, 0x1440ffd3, 0x00008021 });
    const records = try r.addrPair(attr + 0x24, 0x3c03, attr + 0x28, 0x2463);
    try r.matches(attr + 0x2c, &.{ 0x00041080, 0x00441021, 0x000210c0, 0x00431821, 0x00661021, 0x90420001, 0, 0x1045fff4, 0x24c60001, 0x28c20003, 0x1440fffa });
    const open = try r.target(p + 0x298, 3);
    try same(try r.addrPair(open + 4, 0x3c02, open + 8, 0x8c46), scratch);
    try r.matches(open + 0x60, &.{ 0x24840001, 0x2882000e, 0x1440ffea, 0x00041600, 0x00001021, 0x03e00008, 0 });
    var out: Selection = undefined;
    const first = try checkedRange(r.bytes, pref1 + 16, 28);
    const second = try checkedRange(r.bytes, pref2 + 16, 28);
    for (&out.preferred, first, second) |*v, a, b| {
        if (a >= 16 or b >= 16) return invalid;
        v.* = .{ a, b };
    }
    const attr_bytes = try checkedRange(r.bytes, records, 44 * 40);
    for (&out.attribute_one, 0..) |*v, id|
        v.* = std.mem.indexOfScalar(u8, attr_bytes[id * 40 + 1 ..][0..3], 1) != null;
    // BIOS rand() is called *again* on a full row. Do not roll if none
    // have capacity; don't modulo-reduce or count failed draws as unused.
    try r.matches(p + 0x29c, &.{ 0, 0x2403ffff, 0x14430023, 0x2402ffff, 0x3c02800d, 0x34424c2c });
    try r.matches(p + 0x2b8, &.{0x0040f809});
    try r.matches(p + 0x2c0, &.{ 0x000218c0, 0x00621823, 0x00031040, 0x04410003, 0x00022bc3, 0x24427fff, 0x00022bc3 });
    try same(try r.branch(p + 0x32c, 0x1040), p + 0x2ac);
    return out;
}

fn read(data: []const u8) !Plan {
    const source = try units.inspect(data);
    const r = Words{ .bytes = data };
    const tick = try r.indexed(base, 1);
    const phases = try r.addrPair(tick + 36, 0x3c02, tick + 40, 0x2442);
    const path = try units.setupPath(r, phases);
    const p = path.prepare;
    const f = path.deploy;
    const scratch_init = try r.target(p + 16, 3);
    const populate = try r.target(p + 24, 3);
    const assign = try r.target(p + 32, 3);
    const release = try r.target(p + 40, 3);
    for ([_]u32{ 12, 20, 28, 36, 44, 52 }) |o| try r.matches(p + o, &.{0});
    // Original scratch allocator, FF fill, 42 and 28; two distinct owners.
    try r.matches(scratch_init + 8, &.{ 0x3c108007, 0x3610549c, 0x00002021, 0x2405002a });
    try r.matches(scratch_init + 0x30, &.{ 0x00002021, 0x2405001c });
    const teams = try r.addrPair(scratch_init + 0x38, 0x3c11, scratch_init + 0x3c, 0xae22);
    const unassigned = try r.addrPair(scratch_init + 0x50, 0x3c03, scratch_init + 0x54, 0xac62);
    if (teams == unassigned) return invalid;
    try r.matches(scratch_init + 0x68, &.{ 0xa0450000, 0x2882002a, 0x1440fff9, 0x2403ffff });
    try r.matches(scratch_init + 0x90, &.{ 0xa0430000, 0x2882001c, 0x1440fff9, 0 });
    try r.matches(release + 8, &.{ 0x3c108007, 0x361055e8 });
    try same(try r.addrPair(release + 0x10, 0x3c02, release + 0x14, 0x8c45), teams);
    try same(try r.addrPair(release + 0x30, 0x3c02, release + 0x34, 0x8c45), unassigned);
    try same(try r.addrPair(assign + 0x38, 0x3c02, assign + 0x3c, 0x8c42), unassigned);
    try r.matches(assign + 0x48, &.{ 0x80500000, 0, 0x1212002a, 0x3c028006, 0x34421000, 0x02021021, 0x00541821, 0x80640000 });
    try r.matches(assign + 0x24, &.{0x341480c8}); // indexed by raw ID=16..43: same saved 80D8 + i
    try r.matches(assign + 0x80, &.{ 0x10920006, 0x00001821 });
    const mapping = try readMembers(r, try r.target(assign + 0x88, 3));
    const compact = source.init_kind == .overlay_rows;
    var select: ?Selection = null;
    if (source.init_kind != .overlay_rows_with_save_inputs) {
        try r.matches(populate, &.{ 0x03e00008, 0 }); // exact genuine empty intermediate
        if (compact) {
            try inlineAvailability(r, f + 0x100, f + 0xd4, 0x24040002, .spilled);
        } else {
            try inlineAvailability(r, f + 0xdc, f + 0xc0, 0x24040002, .ordinary);
            try inlineAvailability(r, f + 0x1cc, f + 0x1a4, 0x24040002, .ordinary);
        }
        const o: u32 = if (compact) 0xd8 else 0x1a8;
        try same(try r.addrPair(f + o, 0x3c02, f + o + 4, 0x2442), mapping.address);
        try r.matches(f + o - 8, &.{ 0x36312844, 0x24040002 });
        try r.matches(f + o + 8, &.{ 0x00031880, 0x00621821, 0x8c700000 });
        const k: u32 = if (compact) 0x1cc else 0x28c;
        try r.matches(f + k, &.{ 0x26940001, 0x2a820003 });
        if (!compact) {
            try same(try r.addrPair(f + 0xc4, 0x3c02, f + 0xc8, 0x8c50), mapping.address + 8 * 4);
            try r.matches(f + 0xb0, &.{ 0x24020008, 0x1462002e, 0x3c118007, 0x36312844, 0x24040002 });
        }
    } else {
        try inlineAvailability(r, f + 0x11c, f + 0xfc, 0x24040002, .compare_s5);
        try inlineAvailability(r, f + 0x1d0, f + 0x1b0, 0x00402021, .ordinary); // v0=2 at f+198
        try inlineAvailability(r, f + 0x2a4, f + 0x27c, 0x24040002, .ordinary);
        try inlineAvailability(r, f + 0x3a0, f + 0x390, 0x24040002, .ordinary);
        for ([_]u32{ 0x100, 0x1b4, 0x284, 0x380 }) |o| try same(try r.addrPair(f + o, 0x3c06, f + o + 4, 0x24c6), mapping.address);
        try r.matches(f + 0xb4, &.{ 0x14c000f0, 0x24150001 });
        try r.matches(f + 0xc4, &.{ 0x80c20003, 0x2403ffff, 0x104300ea, 0x28420010, 0x104000e8, 0x24020003 });
        try r.matches(f + 0x194, &.{ 0x10620002, 0x24020002, 0x2413000c, 0x1662002e });
        try r.matches(f + 0x24c, &.{ 0x10620004, 0x02601821, 0x2413000d });
        try r.matches(f + 0x358, &.{0x24110010});
        try r.matches(f + 0x498, &.{ 0x90620003, 0x02c62021, 0xa0820002, 0x90620004, 0, 0xa0820003, 0x90620005, 0, 0xa0820004 });
        try r.matches(populate + 0x3c, &.{ 0x80460002, 0x2402ffff, 0x10c20005, 0x28c2002c, 0x10400003, 0x02202021 });
        const put = try r.target(populate + 0x54, 3);
        try same(try r.addrPair(put + 0x10, 0x3c03, put + 0x18, 0x8c63), teams);
        try r.matches(put + 0x1c, &.{ 0x00441021, 0x00431021, 0x00451021, 0x03e00008, 0xa0460000 });
        try r.matches(populate + 0x6c, &.{ 0x26310001, 0x2a22000f, 0x1440ffee, 0x26730014 });
        try r.matches(populate + 0x84, &.{ 0x341380d8, 0x2412ffff, 0x02911021, 0x00531021, 0x80420000, 0, 0x14520004 });
        const queue = try r.target(populate + 0xa4, 3);
        try same(try r.addrPair(queue + 4, 0x3c02, queue + 8, 0x8c42), unassigned);
        try r.matches(queue + 12, &.{ 0x00042603, 0x00441021, 0x03e00008, 0xa0450000 });
        try r.matches(populate + 0xa8, &.{ 0x26250010, 0x26100001, 0x26310001, 0x2a22001c, 0x1440fff5 });
        try same(try r.addrPair(assign + 0x2c, 0x3c13, assign + 0xbc, 0x8e62), teams);
        try r.matches(assign + 0xc0, &.{ 0x00651821, 0x00621021, 0x90420000, 0x00942021, 0xa0820000 });
        try r.matches(assign + 0xf4, &.{ 0xa0700001, 0xa0700002, 0x26310001, 0x2a22001c, 0x1440ffcc });
        select = try readSelection(r, try r.target(assign + 0xa4, 3), teams);
    }
    for (source.rows) |side| for (side) |row| for (row.source_ids) |id| {
        if (id >= 128 and id != none) return invalid; // signed native table index before its beginning
    };
    for (source.after_rows) |maybe| if (maybe) |a| {
        if (a.side >= 2 or a.slot >= 15 or (a.field != 7 and a.field != 3 and a.field != 4)) return invalid;
    };
    return .{ .units = .{
        .init_kind = source.init_kind,
        .deployment_offset = source.deployment_offset,
        .rows = source.rows,
        .after_rows = source.after_rows,
    }, .character_ids = mapping.ids, .selection = select };
}

fn env(key: []const u8) ![]u8 {
    return std.testing.environ.getAlloc(std.testing.allocator, key) catch |e| switch (e) {
        error.EnvironmentVariableMissing => error.SkipZigTest,
        else => e,
    };
}

fn poolHash(pool: Pool) u64 {
    var h = std.crypto.hash.sha2.Sha256.init(.{});
    for (pool) |side| for (side) |r| {
        h.update(&.{ r.x, r.y, r.status });
        h.update(&r.members);
    };
    return std.mem.readInt(u64, h.finalResult()[0..8], .big);
}

test "original deployment sees both passes, not just raw units copied twice" {
    const a = std.testing.allocator;
    const path = try env("SUIKODEN_TEST_S2_WAR_DIR");
    defer a.free(path);
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer dir.close(io);
    // Independent translation of the original instructions, not this typed
    // parser. Fixtures below control save inputs; they are NOT campaign
    // formations. Projection includes all six bytes of each of 480 cells.
    const final_hashes = [_]u64{ 0xad8673f9a7f6dbc3, 0xc681017abf8d2790, 0xc17c44fd7278c8da, 0x120a260e47d9e8a1, 0x1e3d477203089d19, 0xad6ccb43f8d48534, 0xb7f15d008c464650, 0xd20f3941d7eb0b09, 0x94f0e92f06088c6b, 0xf24b73b396dddc75, 0x3008eac5dac6ed80, 0xcdc593dd777cff78, 0x2fdde7ab2056ce21, 0x9595ea27c756dd12, 0xe8c6eeec97a0195a, 0xb2451c422fd7f791 };
    const first_late = [_]u64{ 0x3adaf61951361523, 0x7a20ab327424fb32, 0xf8201f76c6323172, 0x798e079039c8d895, 0xdf1a79898baeab16, 0x4480add4f6a24071, 0x26fb2c724c1423b3, 0xeed54d24bf93cf18, 0x2551323d501fde2b, 0x6601bb9cba971cf1, 0xcf9e4c1d8340a0db };
    var assigned: Assignments = undefined;
    for (&assigned, 0..) |*v, i| v.* = @intCast(i / 2);
    assigned[0] = none;
    const flags: [128]u8 = @splat(4);
    var story: [17]u8 = @splat(0);
    story[16] = 0x40;
    for (final_hashes, 1..) |final_hash, i| {
        var name: [16]u8 = undefined;
        const b = try dir.readFileAlloc(io, try std.fmt.bufPrint(&name, "WAR_{d:0>2}.BIN", .{i}), a, .limited(1024 * 1024));
        defer a.free(b);
        const plan = try inspect(b);
        const r = plan.project(.{ .status = &flags, .assignments = &assigned, .story = &story });
        try std.testing.expect(r == .ready);
        try std.testing.expectEqual(final_hash, poolHash(r.ready.second));
        try std.testing.expectEqual(if (i < 6) final_hash else first_late[i - 6], poolHash(r.ready.first));
        try std.testing.expectEqual(@as(usize, 0), r.ready.draws_used);
        try std.testing.expectEqual(@as(?u8, if (i < 6) null else 0), r.ready.assignment_writes[0]);
        for (r.ready.assignment_writes[1..]) |w| try std.testing.expectEqual(@as(?u8, null), w);
        try std.testing.expectEqual(none, assigned[0]);
        try std.testing.expect(plan.project(.{}) == .missing_character_status);
        const old = plan.project(.{ .status = &flags, .story = &story });
        if (i >= 6) {
            try std.testing.expect(old == .missing_saved_assignments);
            // Distinct authored rosters exercise all 28 unassigned
            // candidates, ranked rules, no-room cases and retrying draws.
            // This controlled trajectory is intentionally not a retail run.
            const late_hashes = [_]u64{ 0xa8bd3eb1a0f3e96c, 0x127d85a87b774ea2, 0x9948261062638d8b, 0x925ad60d473e4d60, 0x3df72c3d6ff40403, 0x1d251d432d9b22cf, 0x57f287ef9a1f8832, 0xba872774c4f4fc7d, 0x7c7dc36f12fb418f, 0x31a3ab4c50e32e1b, 0xf186795a36ba1669 };
            const draw_counts = [_]usize{ 22, 22, 10, 10, 20, 22, 0, 12, 12, 28, 12 };
            const change_counts = [_]usize{ 16, 16, 20, 20, 14, 14, 28, 26, 26, 28, 26 };
            const unassigned: Assignments = @splat(none);
            var draws: [28]u15 = undefined;
            for (&draws, 0..) |*v, j| v.* = @intCast(j * 2341 % 32768);
            const generated = plan.project(.{ .status = &flags, .assignments = &unassigned, .draws = &draws }).ready;
            try std.testing.expectEqual(late_hashes[i - 6], poolHash(generated.second));
            try std.testing.expectEqual(draw_counts[i - 6], generated.draws_used);
            try std.testing.expectEqual(change_counts[i - 6], 28 - std.mem.countScalar(?u8, &generated.assignment_writes, null));
            // Negative status bit(s), even with recruitment bit 4 set.
            var unavailable = flags;
            for ([_]u8{ 8, 0x20, 0x80 }) |blocked| {
                unavailable[plan.character_ids[0]] = blocked | 4;
                const without = plan.project(.{ .status = &unavailable, .assignments = &assigned, .story = &story });
                const result = switch (without) {
                    .ready => |v| v.first[0][0],
                    // First member is absent; the support reassigner can
                    // legitimately need a new draw. Check the first pass
                    // directly; no partial final state should be returned.
                    .needs_shared_draw => held: {
                        var no_new_assignment = assigned;
                        no_new_assignment[0] = 0xfe; // not queued; does not match any leader
                        break :held plan.project(.{ .status = &unavailable, .assignments = &no_new_assignment, .story = &story }).ready.first[0][0];
                    },
                    else => return error.UnexpectedDeploymentResult,
                };
                try std.testing.expectEqual([3]u8{ none, none, none }, result.members);
                try std.testing.expectEqual(@as(u8, 0), result.status);
            }
        } else try std.testing.expect(old == .ready);
        if (i == 4) {
            const k = for (plan.units.rows[0], 0..) |row, slot| {
                if (row.source_ids[0] == 8) break slot;
            } else return error.ExpectedNativeId8;
            var unavailable = flags;
            unavailable[plan.character_ids[8]] = 0x84;
            const cold = plan.project(.{ .status = &unavailable }).ready;
            try std.testing.expectEqual(@as(u8, 8), r.ready.second[0][k].members[0]);
            try std.testing.expectEqual(none, cold.second[0][k].members[0]);
            try std.testing.expectEqual(@as(u8, 0), cold.second[0][k].status);
        }
        if (i == 5) {
            try std.testing.expectEqual(@as(u8, 16), plan.project(.{ .status = &flags }).missing_story_byte);
            const clear: [17]u8 = @splat(0);
            try std.testing.expectEqual(@as(u8, 1), r.ready.second[0][0].status);
            const filtered = plan.project(.{ .status = &flags, .story = &clear }).ready;
            try std.testing.expectEqual(@as(u8, 0), filtered.first[0][0].status);
            try std.testing.expectEqualDeep(filtered.first, filtered.second);
        }
        if (i == 6) {
            const at = plan.units.deployment_offset + 14 * 7 + 3;
            const keep = b[at];
            b[at] = 16; // direct fixed member in the original visit's 15th row; native scratch only has 14
            try std.testing.expectEqual(@as(u8, 14), (try inspect(b)).project(.{ .status = &flags, .assignments = &assigned }).unsupported_scratch_slot);
            b[at] = keep;
        }
        if (i == 8) {
            var alternate = flags;
            alternate[plan.character_ids[3]] = 0x24;
            alternate[plan.character_ids[2]] = 0x0c;
            var keep_assignments = assigned;
            keep_assignments[0] = 0xfe;
            const switched = plan.project(.{ .status = &alternate, .assignments = &keep_assignments, .story = &story }).ready.first;
            try std.testing.expectEqual(@as(u8, 3), plan.units.rows[0][9].source_ids[0]);
            try std.testing.expectEqual(@as(u8, 12), switched[0][9].members[0]);
            try std.testing.expectEqual(@as(u8, 13), switched[0][5].members[0]);
            try std.testing.expectEqual([3]u8{ 2, 21, 22 }, plan.units.rows[0][5].source_ids);
            try std.testing.expectEqual([3]u8{ 2, none, none }, r.ready.first[0][5].members);
            try std.testing.expectEqual([3]u8{ 2, none, none }, r.ready.second[0][5].members);
        }
        // Reject changed control/ownership, not only truncated data.
        const rr = Words{ .bytes = b };
        const one = try rr.target(base + 0x37b4, 3) - base;
        const pop = try rr.target(base + 0x37c4, 3) - base;
        const mid = try rr.target(base + 0x37cc, 3);
        const avail = try rr.target(mid + 0x88, 3) - base;
        const pick = try rr.target(mid + 0xa4, 3) - base;
        for ([_]usize{
            avail + 0x9c,
            one + (if (i >= 6) @as(usize, 0x3f8) else if (i == 4) @as(usize, 0x224) else 0x168),
            if (i >= 6) pop + 0x84 else pop,
            if (i >= 6) pick + 0x2b0 else one + (if (i == 4) @as(usize, 0x290) else 0x1d0),
        }) |site| {
            b[site] ^= 1;
            try std.testing.expectError(invalid, inspect(b));
            b[site] ^= 1;
        }
    }
}

test "saved formation, character status and story are borrowed from distinct full payload ranges" {
    var blob: [0x1f50]u8 = @splat(0xcd);
    try std.testing.expect(Inputs.fromNativePayload(blob[1..]) == null);
    const owned = Inputs.fromNativePayload(&blob).?;
    blob[0x2a] = 16; // a valid WAR15 write is not equivalent to FF
    blob[0x1d62 + 1] = 6;
    blob[0x1e29 + 16] = 0x40;
    try std.testing.expectEqual(@as(u8, 16), owned.assignments.?[0]);
    try std.testing.expectEqual(@as(u8, 6), owned.status.?[1]);
    try std.testing.expectEqual(@as(u8, 0x40), owned.story.?[16]);
    try std.testing.expect(Inputs.fromNativePayload(&.{}) == null);
}

fn requireWords(bytes: []const u8, off: usize, words: []const u32) !void {
    for (words, 0..) |expected, i| {
        const k = off + 4 * i;
        if (k > bytes.len or bytes.len - k < 4 or std.mem.readInt(u32, bytes[k..][0..4], .little) != expected) return error.WrongNativeFixture;
    }
}

// Test evidence ONLY for the BOOT state-25 boundary; never use cold input
// as the player's later war state. No card, emulator or original save.
fn coldFixture(boot: []const u8, exe: []const u8) !struct { flags: [128]u8, assignments: Assignments } {
    _ = try openingAssignmentOrigin(boot);
    try requireWords(boot, 0x1644, &.{0x3c16800d});
    try requireWords(boot, 0x1654, &.{0x36d64bfc}); // memset
    try requireWords(boot, 0x1664, &.{0x3c178007});
    try requireWords(boot, 0x1674, &.{0x36f72844});
    try requireWords(boot, 0x179c, &.{ 0x00002821, 0x24060080, 0x8e026270, 0x34049e10, 0xae56626c, 0x02c0f809, 0x00442021, 0x2404001f, 0x24050001, 0x02e0f809, 0xae57626c, 0x24040025, 0x24050001, 0x02e0f809, 0xae57626c });
    // EXE text base from the physical PS-X EXE header, with 0x800 header.
    const addresses = 0x8006a800;
    try requireWords(exe, 0x18, &.{addresses + 0x800});
    for ([_]usize{ 2, 3, 5, 7 }, [_]u32{ 0x80072884, 0x8007288c, 0x8007289c, 0x800728a4 }, [_]u32{ 4, 8, 32, 128 }) |mode, pc, mask| {
        try requireWords(exe, 0x8006b394 - addresses + 4 * mode, &.{pc});
        try requireWords(exe, pc - addresses, &.{ 0x0801ca3f, 0x24060000 | mask });
        try requireWords(exe, 0x8006b43c - addresses + 4 * mode, &.{0x80072928});
    }
    try requireWords(exe, 0x80072930 - addresses, &.{ 0x34039e10, 0x00a71021, 0x00431021, 0x90420000, 0, 0x00464024 });
    try requireWords(exe, 0x8006b43c - addresses + 4 * 31, &.{0x80072ac4});
    try requireWords(exe, 0x80072ae0 - addresses, &.{ 0x34420004, 0xa0620000 });
    try requireWords(exe, 0x80072b00 - addresses, &.{ 0x34420002, 0xa0620000 });
    try requireWords(exe, 0x80072b20 - addresses, &.{ 0x304200f7, 0xa0620000 });
    // Separate receipt, not a production seed: earlier BOOT sets both
    // the active-slot mask and slot zero's CID to one. Mode 37 indexes
    // those eight slots; it does not add another status bit to CID 1.
    try requireWords(boot, 0x16b0, &.{ 0x8e026270, 0x24030001, 0x00511021, 0xa0431464, 0x8e026270, 0x24130001, 0x00511021, 0xa0431465 });
    try requireWords(exe, 0x8006b394 - addresses + 4 * 37, &.{0x800728ac});
    try requireWords(exe, 0x800728bc - addresses, &.{ 0x34099465, 0x00a31021, 0x00491021, 0x90420000 });
    try requireWords(exe, 0x800728d8 - addresses, &.{ 0x24630001, 0x28620008, 0x1440fff8 });
    try requireWords(exe, 0x8006b43c - addresses + 4 * 37, &.{0x80072d2c});
    try requireWords(exe, 0x80072d40 - addresses, &.{ 0, 0x00461025, 0x0801cb78, 0xa0621464 }); // slot mask; not flags
    var flags: [128]u8 = @splat(0);
    flags[1] = 6;
    return .{ .flags = flags, .assignments = @splat(none) };
}

test "retail BOOT supplies real initial availability; it is not a substitute for later saved formations or draws" {
    const a = std.testing.allocator;
    const path = try env("SUIKODEN_TEST_S2_WAR_DIR");
    defer a.free(path);
    const boot_file = try env("SUIKODEN_TEST_S2_BOOT_BIN");
    defer a.free(boot_file);
    const slus_file = try env("SUIKODEN_TEST_S2_SLUS");
    defer a.free(slus_file);
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer dir.close(io);
    const boot = try std.Io.Dir.cwd().readFileAlloc(io, boot_file, a, .limited(2 * 1024 * 1024));
    defer a.free(boot);
    const exe = try std.Io.Dir.cwd().readFileAlloc(io, slus_file, a, .limited(2 * 1024 * 1024));
    defer a.free(exe);
    const cold = try coldFixture(boot, exe);
    // Blank/cold is NOT 28 zero bytes: 0 assigns to the WAR unit 0 leader.
    try std.testing.expectEqual(@as(u8, none), cold.assignments[0]);
    boot[0x15e8] ^= 1;
    try std.testing.expectError(error.UnverifiedS2WarAssignmentReset, coldFixture(boot, exe));
    boot[0x15e8] ^= 1;
    boot[0x17bc] ^= 1; // change the character ID at the status-mode call, not the war reset
    try std.testing.expectError(error.WrongNativeFixture, coldFixture(boot, exe));
    try std.testing.expectEqual(OpeningAssignmentOrigin.boot_unassigned, try openingAssignmentOrigin(boot));
    boot[0x17bc] ^= 1;
    // An observed zero draw is different from no observation. Also provide
    // two deliberately chosen samples for a retry; never claim native RNG
    // input was actually reached on a cold frame.
    const early = [_]u64{ 0x4780ba4eb9e55bcf, 0x5893fce002cdf640, 0xeea6799ad66fb3d5, 0xe231a4a4f1a64438 };
    for (1..17) |i| {
        var name: [16]u8 = undefined;
        const b = try dir.readFileAlloc(io, try std.fmt.bufPrint(&name, "WAR_{d:0>2}.BIN", .{i}), a, .limited(1024 * 1024));
        defer a.free(b);
        const p = try inspect(b);
        const borrowed: Inputs = .{ .status = &cold.flags, .assignments = &cold.assignments };
        const result = p.project(borrowed);
        if (i <= 4) {
            try std.testing.expectEqual(early[i - 1], poolHash(result.ready.first));
            try std.testing.expectEqualDeep(result.ready.first, result.ready.second);
        } else if (i == 5) {
            try std.testing.expectEqual(@as(u8, 0x10), result.missing_story_byte);
        } else {
            try std.testing.expectEqual(@as(u8, 17), result.needs_shared_draw.support);
            try std.testing.expectEqual(@as(usize, 0), result.needs_shared_draw.draws_used);
            if (i == 6) {
                var sample = borrowed;
                sample.draws = &.{32767}; // points at unoccupied group 13
                try std.testing.expectEqual(@as(u8, 17), p.project(sample).needs_shared_draw.support);
                try std.testing.expectEqual(@as(usize, 1), p.project(sample).needs_shared_draw.draws_used);
                sample.draws = &.{ 32767, 0 };
                const resolved = p.project(sample).ready;
                try std.testing.expectEqual(@as(usize, 2), resolved.draws_used);
                try std.testing.expectEqual(@as(?u8, 0), resolved.assignment_writes[0]);
                try std.testing.expectEqual(@as(?u8, 0), resolved.assignment_writes[1]);
                // The two staged assignments do NOT make unavailable
                // native characters appear in the real second pass.
                try std.testing.expectEqual([3]u8{ 0, none, none }, resolved.second[0][0].members);
                try std.testing.expectEqual(@as(u64, 0xad30a9455488fb50), poolHash(resolved.second));
            }
            if (i == 15) {
                // A fixed selector 16 is legitimately a workspace leader.
                var draws: [56]u15 = undefined;
                for (&draws, 0..) |*n, d| n.* = @intCast(d * 2341 % 32768);
                var sample = borrowed;
                sample.draws = &draws;
                const resolved = p.project(sample).ready;
                try std.testing.expectEqual(@as(?u8, 16), resolved.assignment_writes[2]);
                try std.testing.expectEqual(@as(usize, 14), resolved.draws_used);
                try std.testing.expectEqual(@as(u64, 0x65161d7a768527d3), poolHash(resolved.second));
            }
        }
    }
}

/// Both card overlays call the same source-first byte-copy implementation
/// in their own relocated code. BLOAD calls its own independently linked
/// copy with card and game-state pointers reversed.
fn verifyCardTransfer(bytes: []const u8, mode: enum { save1, save2, load }) !void {
    const copy_bytes = [_]u32{ 0x10c00008, 0x24c3ffff, 0x2406ffff, 0x90820000, 0x24840001, 0x2463ffff, 0xa0a20000, 0x1466fffb, 0x24a50001, 0x03e00008, 0 };
    switch (mode) {
        .save1, .save2 => {
            // GAME + 80AE -> card image +0280, 1F50 bytes.
            try requireWords(bytes, 0x4030, &.{ 0x24061f50, if (mode == .save1) 0x3c028012 else 0x3c028017, 0x340380ae, 0x8c4475a0, 0x8e650614, 0x00832021, if (mode == .save1) 0x0c043b7f else 0x0c057b7f, 0x24a50280 });
            try requireWords(bytes, 0x11ac, &copy_bytes);
        },
        .load => {
            // Successful card read: card image +0280 -> GAME +80AE.
            try requireWords(bytes, 0x1d70, &.{ 0x24020001, 0x14620039, 0x24061f50, 0x3c108013, 0x340580ae, 0x8e640614, 0x8e029f1c, 0x24840280, 0x0c0444b9, 0x00452821 });
            try requireWords(bytes, 0x3694, &copy_bytes);
        },
    }
}

test "fresh assignments need the exact original loop, independent of the character-status initializer" {
    const a = std.testing.allocator;
    const file = try env("SUIKODEN_TEST_S2_BOOT_BIN");
    defer a.free(file);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, file, a, .limited(2 * 1024 * 1024));
    defer a.free(bytes);
    try std.testing.expectEqual(OpeningAssignmentOrigin.boot_unassigned, try openingAssignmentOrigin(bytes));
    for ([_]usize{ 0xac, 0xadc, 0x1558, 0x15a8, 0x15c8, 0x15e8, 0x15f8, 0x160c, 0x1610, 0x1614 }) |k| {
        bytes[k] ^= 1;
        try std.testing.expectError(error.UnverifiedS2WarAssignmentReset, openingAssignmentOrigin(bytes));
        bytes[k] ^= 1;
    }
    // A later clobber (move a1,zero) or branch can keep all the recognizable
    // loop words but change the result. Neither proves an original reset.
    const prev = bytes[0x15ec..][0..4].*;
    for ([_]u32{ 0x00002821, 0x10000018 }) |w| {
        std.mem.writeInt(u32, bytes[0x15ec..][0..4], w, .little);
        try std.testing.expectError(error.UnverifiedS2WarAssignmentReset, openingAssignmentOrigin(bytes));
    }
    bytes[0x15ec..][0..4].* = prev;
    for ([_]struct { at: usize, word: u32 }{
        .{ .at = 0x0ae0, .word = 0xae006270 }, // JAL delay: clear the saved-state pointer
        .{ .at = 0x1560, .word = 0x08057c9b }, // jump to BOOT +0x161C, skipping the entire reset
        .{ .at = 0x1618, .word = 0x00002821 }, // back-edge delay: move a1,zero; the index never advances
    }) |edit| {
        const original_word = bytes[edit.at..][0..4].*;
        std.mem.writeInt(u32, bytes[edit.at..][0..4], edit.word, .little);
        try std.testing.expectError(error.UnverifiedS2WarAssignmentReset, openingAssignmentOrigin(bytes));
        bytes[edit.at..][0..4].* = original_word;
    }
    try std.testing.expectError(error.UnverifiedS2WarAssignmentReset, openingAssignmentOrigin(bytes[0..0x1618]));
    bytes[0x17bc] ^= 1; // later CID1 call; not evidence of the WAR reset and vice versa
    try std.testing.expectEqual(OpeningAssignmentOrigin.boot_unassigned, try openingAssignmentOrigin(bytes));
}

test "original SAVE1 SAVE2 and BLOAD copy the complete war assignments in both directions" {
    const a = std.testing.allocator;
    inline for (.{ "SUIKODEN_TEST_S2_SAVE1_BIN", "SUIKODEN_TEST_S2_SAVE2_BIN", "SUIKODEN_TEST_S2_BLOAD_BIN" }, .{ .save1, .save2, .load }) |name, mode| {
        const file = try env(name);
        defer a.free(file);
        const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, file, a, .limited(2 * 1024 * 1024));
        defer a.free(bytes);
        try verifyCardTransfer(bytes, mode);
        for (if (mode == .load) [3]usize{ 0x1d78, 0x1d8c, 0x36ac } else [3]usize{ 0x4030, 0x404c, 0x11c4 }) |off| {
            bytes[off] ^= 1; // length, pointer, copy direction/store
            try std.testing.expectError(error.WrongNativeFixture, verifyCardTransfer(bytes, mode));
            bytes[off] ^= 1;
        }
    }
}
