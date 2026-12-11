//! Queue layout for a proven clean ordinary native graphics initializer.
//! This models addresses; it does not mark actual port VRAM or prove that a
//! renderer used the same prior.
const std = @import("std");

pub const page_count: u8 = 78;
pub const max_sheet_pages: u8 = 32;
pub const common_source: u32 = 0x800f0eb0;

pub const Sheet = struct {
    count: u8,
    flags: u8,

    fn halves(s: Sheet) !u8 {
        if (s.count == 0 or s.count > max_sheet_pages or s.flags & 31 == 0) return error.UnboundS2ActorPageLayout;
        return switch (s.flags & 0xe0) {
            0x20 => 1,
            0x40, 0x80 => 2,
            else => error.UnboundS2ActorPageLayout,
        };
    }
};

pub const common_sheet: Sheet = .{ .count = 1, .flags = 0x2f };

pub const Prefix = struct {
    terrain: Sheet,
    secondary: Sheet,
    decoration: ?Sheet = null,
    common: Sheet = common_sheet,

    /// BAD50 clears the page bitmap; C700C clears the queue and start slot.
    /// Append PLAY sheets in physical party order, then variant+4 preloads
    /// in raw order. Active/enemy render rows are not an allocation order.
    pub fn open(p: Prefix) !Allocator {
        if (p.common.count != common_sheet.count or p.common.flags != common_sheet.flags) return error.UnboundS2ActorPageLayout;
        var out: Allocator = .{};
        _ = try out.add(p.terrain);
        _ = try out.add(p.secondary);
        if (p.decoration) |d| _ = try out.add(d);
        _ = try out.add(p.common);
        return out;
    }
};

pub const Batch = struct {
    slots: [max_sheet_pages]u8 = undefined,
    count: u8,

    pub fn items(b: *const Batch) []const u8 {
        return b.slots[0..b.count];
    }
};

pub const Allocator = struct {
    occupied: u128 = 0,

    /// C8EAC: 76A34 single scans from 0 by 1; 76BE0 pair scans from 0 by
    /// 2. 7625C/762B4 claim all halves on upload. Incomplete portable
    /// projections fail without changing the caller's bitmap.
    pub fn add(a: *Allocator, sheet: Sheet) !Batch {
        const n = try sheet.halves();
        var reserved = a.occupied;
        var batch = Batch{ .count = sheet.count };
        for (batch.slots[0..sheet.count]) |*slot| {
            var first: u8 = 0;
            while (first < page_count) : (first += n) {
                const mask = @as(u128, if (n == 1) 1 else 3) << @as(u7, @intCast(first));
                if (reserved & mask != 0) continue;
                reserved |= mask;
                slot.* = first;
                break;
            } else return error.UnboundS2ActorPageLayout;
        }
        a.occupied = reserved;
        return batch;
    }
};

// The indexed 39 pairs at 800E7F7C/800E7FCC describe VRAM allocation
// bands, not generally-linear slots in a 1024-wide framebuffer. 76210
// adds 32 words for the high half of a pair.
pub fn origin(slot: u8) ![2]u16 {
    if (slot >= page_count) return error.UnboundS2ActorPageLayout;
    const pair: u16 = slot / 2;
    const band: struct { first: u16, x: u16, y: u16 } = switch (pair) {
        0...9 => .{ .first = 0, .x = 320, .y = 0 },
        10...19 => .{ .first = 10, .x = 320, .y = 128 },
        20...23 => .{ .first = 20, .x = 320, .y = 256 },
        24...27 => .{ .first = 24, .x = 320, .y = 384 },
        28...32 => .{ .first = 28, .x = 576, .y = 256 },
        33...37 => .{ .first = 33, .x = 576, .y = 384 },
        38 => .{ .first = 38, .x = 896, .y = 256 },
        else => unreachable,
    };
    return .{ band.x + 64 * (pair - band.first) + @as(u16, slot & 1) * 32, band.y };
}

/// 78584–7861C. Odd slots are valid only for one-half (4 bpp) sheets;
/// paired formats always start on a 64-word boundary.
pub fn bias(slot: u8) ![2]u8 {
    const p = try origin(slot);
    return .{ @intCast((p[0] % 64) * 4), @truncate(p[1]) };
}

test "clean prefix preserves first-free singles, even pairs and original source slots" {
    const arms = Sheet{ .count = 4, .flags = 0x21 };
    const vb = Prefix{ .terrain = .{ .count = 2, .flags = 0x81 }, .secondary = .{ .count = 2, .flags = 0x81 } };
    const vc = Prefix{ .terrain = .{ .count = 3, .flags = 0x24 }, .secondary = .{ .count = 1, .flags = 0x81 }, .decoration = .{ .count = 3, .flags = 0x2c } };
    for ([_]Prefix{ vb, vc }) |prefix| {
        var a = try prefix.open();
        try std.testing.expectEqual(@as(u128, 0x1ff), a.occupied);
        const shu = try a.add(arms);
        const joi = try a.add(arms);
        try std.testing.expectEqualSlices(u8, &.{ 9, 10, 11, 12 }, shu.items());
        try std.testing.expectEqualSlices(u8, &.{ 13, 14, 15, 16 }, joi.items());
        try std.testing.expectEqual([2]u8{ 128, 0 }, try bias(joi.items()[2]));
    }
    var a = try vb.open();
    _ = try a.add(arms);
    _ = try a.add(arms);
    const wolf = try a.add(.{ .count = 2, .flags = 0x41 });
    const other = try a.add(.{ .count = 2, .flags = 0x41 });
    try std.testing.expectEqualSlices(u8, &.{ 18, 20 }, wolf.items());
    try std.testing.expectEqualSlices(u8, &.{ 22, 24 }, other.items());
    try std.testing.expectEqual([2]u8{ 0, 128 }, try bias(other.items()[0]));
    try std.testing.expectEqual([2]u16{ 928, 256 }, try origin(77));
    try std.testing.expectError(error.UnboundS2ActorPageLayout, origin(78));
    var almost_full = Allocator{ .occupied = (@as(u128, 1) << page_count) - 2 };
    const before = almost_full;
    try std.testing.expectError(error.UnboundS2ActorPageLayout, almost_full.add(.{ .count = 2, .flags = 0x21 }));
    try std.testing.expectEqual(before.occupied, almost_full.occupied);
}

test "all page origins match the registered original graphics setup" {
    const a = std.testing.allocator;
    const root = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(root);
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{});
    defer dir.close(io);
    const exe = try dir.readFileAlloc(io, "max_slus.bin", a, .limited(3 * 1024 * 1024));
    defer a.free(exe);
    try std.testing.expect(exe.len > 2048 and std.mem.eql(u8, exe[0..8], "PS-X EXE"));
    const load = std.mem.readInt(u32, exe[24..28], .little);
    const start = [2]u32{ 0x800e7f7c, 0x800e7fcc };
    for (0..page_count) |i| {
        const actual = try origin(@intCast(i));
        for (start, 0..) |addr, axis| {
            try std.testing.expect(addr >= load);
            const off = @as(usize, addr - load) + 2048 + 2 * (i / 2);
            try std.testing.expect(off + 2 <= exe.len);
            const base = std.mem.readInt(u16, exe[off..][0..2], .little);
            try std.testing.expectEqual(base + @as(u16, if (axis == 0 and i % 2 != 0) 32 else 0), actual[axis]);
        }
    }
}
