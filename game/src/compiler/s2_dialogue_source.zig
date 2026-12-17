//! SLUS_009.58 800A3380..33B0 indexes area-root[1][bank][line].
//! Do not infer either table from the characters found at an in-file address:
//! a following geometry or callback table also contains valid RAM pointers.
const std = @import("std");
const text = @import("s2_text.zig");

const Reader = struct {
    raw: []const u8,
    base: u32,

    fn ptr(self: Reader, at: usize) ?usize {
        if (at > self.raw.len or self.raw.len - at < 4) return null;
        const address = std.mem.readInt(u32, self.raw[at..][0..4], .little);
        if (address < self.base or address - self.base >= self.raw.len) return null;
        return address - self.base;
    }
};

// First named object strictly after p. Repeated pointers alias the same object.
fn next(sorted: []const usize, p: usize) usize {
    var lo: usize = 0;
    var hi = sorted.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (sorted[mid] <= p) lo = mid + 1 else hi = mid;
    }
    return sorted[lo]; // raw.len is always included; p is inside the file
}

fn textEnd(raw: []const u8, is_japanese: bool) ?usize {
    var i: usize = 0;
    while (i < raw.len) {
        switch (raw[i]) {
            0 => return i,
            1, 2, 3 => i += if (is_japanese) @as(usize, 2) else 1,
            4, 6 => i += if (is_japanese) @as(usize, 2) else 1,
            5 => i += if (text.auxCommand(raw[i..])) @as(usize, 3) else 2,
            7 => i += 2, // a pause can have a zero operand
            else => i += 1,
        }
    }
    return null;
}

pub const Lines = []const ?[]const u8;
const Bank = struct { table: usize, starts: []const usize = &.{}, lines: Lines = &.{} };

/// The arena owns the tables; their strings borrow the input. A missing bank
/// stays an empty slot; a blank message still has its original address.
/// Keep both kinds of holes in place. Both indices are byte-sized.
pub fn read(alloc: std.mem.Allocator, raw: []const u8, base: u32) ![]const Lines {
    return readWithEncoding(alloc, raw, base, false);
}

pub fn readWithEncoding(alloc: std.mem.Allocator, raw: []const u8, base: u32, is_japanese: bool) ![]const Lines {
    const r = Reader{ .raw = raw, .base = base };
    const h = r.ptr(0) orelse return &.{};
    if (raw.len - h < 36) return &.{};
    const pair = r.ptr(h) orelse return &.{};
    const outer = r.ptr(pair + 4) orelse return &.{};
    const geometry = r.ptr(h + 8) orelse return &.{};
    // In the retail field layout the geometry index is the next object.
    // In e.g. VB01 its first entry looks like another valid bank pointer.
    if (outer % 4 != 0 or geometry % 4 != 0 or outer >= geometry or geometry > h or geometry - outer > 256 * 4) return &.{};
    const count = (geometry - outer) / 4;
    var which: [256]?usize = @splat(null);
    var banks: std.ArrayList(Bank) = .empty;
    defer banks.deinit(alloc);
    var bounds: std.ArrayList(usize) = .empty;
    defer bounds.deinit(alloc);
    try bounds.appendSlice(alloc, &.{ h, h + 36, raw.len });
    // Independent overlay header objects, including the native 1E callback
    // list (+12). Do not read its function pointers as further dialogue lines.
    for ([_]usize{ 12, 20, 24, 28, 32 }) |field| {
        if (r.ptr(h + field)) |p| try bounds.append(alloc, p);
    }
    for (0..count) |i| {
        const t = r.ptr(outer + i * 4) orelse continue;
        if (t < h + 36 or t % 4 != 0) continue;
        try bounds.append(alloc, t);
        const first = r.ptr(t) orelse continue;
        if (first < h + 36 or first >= t or first % 4 != 0) continue;
        try bounds.append(alloc, first);
        for (banks.items, 0..) |bank, k| {
            if (bank.table == t) {
                which[i] = k;
                break;
            }
        } else {
            which[i] = banks.items.len;
            try banks.append(alloc, .{ .table = t });
        }
    }
    std.mem.sort(usize, bounds.items, {}, std.sort.asc(usize));
    var strings: std.ArrayList(usize) = .empty;
    defer strings.deinit(alloc);
    defer for (banks.items) |b| alloc.free(b.starts);
    for (banks.items) |*b| {
        const stop = next(bounds.items, b.table);
        var starts: std.ArrayList(usize) = .empty;
        defer starts.deinit(alloc);
        for (0..@min(256, (stop - b.table) / 4)) |i| {
            const s = r.ptr(b.table + i * 4) orelse break;
            // Message pool objects precede their line index and follow the
            // field header, but need not be in index order or distinct.
            if (s < h + 36 or s >= b.table or s % 4 != 0) break;
            try starts.append(alloc, s);
            try strings.append(alloc, s);
        }
        b.starts = try starts.toOwnedSlice(alloc);
    }
    try bounds.appendSlice(alloc, strings.items);
    std.mem.sort(usize, bounds.items, {}, std.sort.asc(usize));
    const out = try alloc.alloc(Lines, count);
    for (banks.items) |*b| {
        const lines = try alloc.alloc(?[]const u8, b.starts.len);
        for (b.starts, lines) |s, *line| {
            // A pointer into another index is not a message, even if some of
            // its machine words happen to contain a zero byte.
            const inside_index = for (banks.items) |other| {
                if (s >= other.table and s - other.table < other.starts.len * 4) break true;
            } else false;
            line.* = null;
            if (inside_index) continue;
            const extent = raw[s..next(bounds.items, s)];
            if (textEnd(extent, is_japanese)) |n| line.* = extent[0..n];
        }
        b.lines = lines;
    }
    for (which[0..count], out) |k, *p| p.* = if (k) |i| banks.items[i].lines else &.{};
    return out;
}

test "physical directory, aliased banks, shared lines, control operands and foreign objects" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var raw: [512]u8 = @splat(0);
    const base: u32 = 0x8010dc50;
    const fixture = struct {
        fn write(b: []u8, at: usize, offset: u32) void {
            std.mem.writeInt(u32, b[at..][0..4], base + offset, .little);
        }
    };
    const w = fixture.write;
    w(&raw, 0, 160);
    w(&raw, 160, 144); // scene/dialogue pair
    w(&raw, 148, 4);
    w(&raw, 168, 76); // bank 18 would be geometry, not a message bank
    w(&raw, 172, 380); // 1E callback table occupies would-be bank16 line3
    for ([_]usize{ 4, 12, 76 }) |at| w(&raw, at, 288);
    w(&raw, 4 + 16 * 4, 368);
    w(&raw, 4 + 17 * 4, 432);
    w(&raw, 288, 208);
    raw[208] = 0x25;
    w(&raw, 368, 320);
    w(&raw, 372, 320);
    w(&raw, 376, 332);
    w(&raw, 380, 208); // looks like a perfectly valid string if the boundary is ignored
    @memcpy(raw[320..327], &[_]u8{ 0x11, 0x05, 0, 0x07, 0, 0x12, 0 });
    w(&raw, 432, 392);
    w(&raw, 436, 396);
    w(&raw, 440, 400);
    w(&raw, 444, 288); // points into a different line index
    @memcpy(raw[396..400], &[_]u8{ 0x11, 0x11, 0x11, 0x05 });
    const bs = try read(a, &raw, base);
    try std.testing.expectEqual(18, bs.len);
    try std.testing.expectEqual(0, bs[1].len);
    try std.testing.expect(bs[0].ptr == bs[2].ptr);
    try std.testing.expectEqual(3, bs[16].len);
    try std.testing.expectEqualSlices(u8, raw[320..326], bs[16][0].?);
    try std.testing.expect(bs[16][0].?.ptr == bs[16][1].?.ptr);
    try std.testing.expectEqual(0, bs[16][2].?.len);
    try std.testing.expectEqual(@as(?[]const u8, null), bs[17][1]);
    try std.testing.expectEqual(@as(?[]const u8, null), bs[17][3]);
    // Never follow an unaligned/reversed outer/geometry table pair.
    w(&raw, 168, 3);
    try std.testing.expectEqual(0, (try read(a, &raw, base)).len);
}

test "original physical high dialogue banks, line aliases and callback lookalikes" {
    const root = std.testing.environ.getAlloc(std.testing.allocator, "SUIKODEN_TEST_S2_NATIVE_FIELD_DIR") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer std.testing.allocator.free(root);
    const io = std.testing.io;
    var d = try std.Io.Dir.cwd().openDir(io, root, .{});
    defer d.close(io);
    const Case = struct { name: []const u8, bank_count: usize, bank: u8, line: u8, offset: usize, len: usize };
    for ([_]Case{
        .{ .name = "VC21.BIN", .bank_count = 23, .bank = 16, .line = 23, .offset = 76292, .len = 54 },
        .{ .name = "VC01.BIN", .bank_count = 22, .bank = 16, .line = 0, .offset = 51220, .len = 100 },
        .{ .name = "VK07.BIN", .bank_count = 42, .bank = 16, .line = 0, .offset = 69588, .len = 287 },
        .{ .name = "VK10.BIN", .bank_count = 31, .bank = 21, .line = 132, .offset = 94748, .len = 35 },
        .{ .name = "VD17.BIN", .bank_count = 25, .bank = 18, .line = 13, .offset = 59988, .len = 119 },
    }) |c| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const raw = try d.readFileAlloc(io, c.name, a, .limited(1024 * 1024));
        const hdr = std.mem.readInt(u32, raw[0..4], .little);
        const base: u32 = if (hdr >= 0x8010dc50 and hdr - 0x8010dc50 < raw.len) 0x8010dc50 else 0x8015dc50;
        const bs = try read(a, raw, base);
        try std.testing.expectEqual(c.bank_count, bs.len);
        const line = bs[c.bank][c.line].?;
        try std.testing.expectEqual(c.len, line.len);
        try std.testing.expect(line.ptr == raw[c.offset..].ptr);
        if (std.mem.eql(u8, c.name, "VC21.BIN")) {
            try std.testing.expect(bs[12].ptr == bs[15].ptr);
            try std.testing.expectEqual(0, bs[20][0].?.len);
            try std.testing.expectEqual(68, bs[20].len); // indices 68..71 address real MIPS code
        }
    }
}

test "original VA01 raid F0 zero operand keeps the second page" {
    const a = std.testing.allocator;
    const path = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_VA01_DIALOGUE_SOURCE") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    const raw = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, a, .limited(282505));
    defer a.free(raw);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(raw, &digest, .{});
    try std.testing.expectEqualStrings("ce93b626e0c55e95aee4269cb6f11e8dd362283b205e9b1c4b0becd075ccb1ab", &std.fmt.bytesToHex(digest, .lower));
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const line = (try read(arena.allocator(), raw, 0x8010dc50))[1][13].?;
    try std.testing.expectEqual(@as(usize, 0x7984), @intFromPtr(line.ptr) - @intFromPtr(raw.ptr));
    const at = std.mem.indexOf(u8, line, &.{ 0x0d, 5, 0xf0, 0 }) orelse return error.MissingOriginalAuxControl;
    try std.testing.expect(at > 0 and at + 4 < line.len);
    const decoded = try text.decodeAlloc(arena.allocator(), line, .{ .dialogue_controls = true });
    const split = std.mem.indexOf(u8, decoded, "\n---\n") orelse return error.MissingOriginalSecondPage;
    try std.testing.expect(decoded[split + 5 ..].len >= 64);
    try std.testing.expect(std.mem.indexOf(u8, decoded, "{name:240}") == null);
    try std.testing.expectEqual(@as(?usize, null), textEnd(&.{ 0x11, 5, 0xf0, 0 }, false));
    try std.testing.expectEqual(@as(?usize, 5), textEnd(&.{ 0x11, 5, 0xf1, 0, 0x12, 0 }, false));
    try std.testing.expectEqual(@as(?usize, 4), textEnd(&.{ 0x01, 0x00, 0x4a, 0x00 }, true));
}
