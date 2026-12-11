//! Initial primary stock copied by the ordinary item and rune stores. A
//! catalog line isn't an offer to buy: secondary availability, money and bag
//! operations have different state machines and are deliberately not inferred.
const std = @import("std");
const res = @import("s2_service_resource.zig");
const area = @import("s2_area.zig");

pub const Line = struct { category: u8, index: u8 };
pub const Shelf = struct { table_offset: ?u32, primary: []const Line, secondary_count_byte: u8 };
const Word = struct { at: usize, word: u32 };
fn check(b: []const u8, p: usize, w: u32) bool {
    return p <= b.len and b.len - p >= 4 and std.mem.readInt(u32, b[p..][0..4], .little) == w;
}
fn all(b: []const u8, start: usize, words: []const Word) bool {
    for (words) |w| if (!check(b, start + w.at, w.word)) return false;
    return true;
}
/// The global lookup called by both menus uses a1 as the seven-bank selector
/// and a2 as the record index. Do not exchange them or infer a default price.
pub fn hasCategoryLookup(exe: []const u8) bool {
    if (exe.len < 2048) return false;
    const load = std.mem.readInt(u32, exe[0x18..][0..4], .little);
    const pc: u32 = 0x80070348;
    if (pc < load) return false;
    return all(exe, 2048 + @as(usize, pc - load), &.{
        .{ .at = 0x10, .word = 0x00a09821 }, // s3 = a1
        .{ .at = 0x18, .word = 0x00c08821 }, // s1 = a2
        .{ .at = 0x3c, .word = 0x2e620007 }, // unsigned category < 7
        .{ .at = 0x44, .word = 0x3c028007 },
        .{ .at = 0x48, .word = 0x2442b19c },
        .{ .at = 0x4c, .word = 0x00131880 },
        .{ .at = 0x50, .word = 0x00621821 },
        .{ .at = 0x54, .word = 0x8c620000 },
        .{ .at = 0x5c, .word = 0x00400008 },
        .{ .at = 0x68, .word = 0x00111180 }, // category zero: a2 indexes 64-byte records
    });
}
/// Follow the executable verified by the resource reader. Check the count,
/// two-byte input stride, four-byte private row, zero-count and loop edges,
/// then follow the selected primary list to the actual category lookup.
pub fn hasInitializer(b: res.Binding, raw: []const u8) bool {
    if (b.family != .items and b.family != .runes) return false;
    const items = b.family == .items;
    const start: usize = b.entry_offset + @as(u32, if (items) 0x388 else 0x340);
    if (!all(raw, start, &.{
        .{ .at = 0, .word = 0x8e820364 },    .{ .at = 8, .word = 0x90420000 },                               .{ .at = 0x10, .word = 0xa2820013 }, .{ .at = 0x14, .word = 0x92820013 },
        .{ .at = 0x1c, .word = 0x10400018 }, .{ .at = 0x20, .word = if (items) 0x00008021 else 0x00009021 }, .{ .at = 0x24, .word = 0x02802021 }, .{ .at = 0x28, .word = 0x8e820364 },
        .{ .at = 0x30, .word = 0x8c420004 }, .{ .at = 0x34, .word = if (items) 0x00101840 else 0x00121840 }, .{ .at = 0x38, .word = 0x00621021 }, .{ .at = 0x3c, .word = 0x90420000 },
        .{ .at = 0x44, .word = 0xa08201ec }, .{ .at = 0x48, .word = 0x8e820364 },                            .{ .at = 0x50, .word = 0x8c420004 }, .{ .at = 0x58, .word = 0x00621821 },
        .{ .at = 0x5c, .word = 0x90620001 }, .{ .at = 0x60, .word = if (items) 0x26100001 else 0x26520001 }, .{ .at = 0x64, .word = 0xa08001ee }, .{ .at = 0x68, .word = 0xa08201ed },
        .{ .at = 0x6c, .word = 0x92820013 }, .{ .at = 0x74, .word = if (items) 0x0202102a else 0x0242102a }, .{ .at = 0x78, .word = 0x1440ffeb }, .{ .at = 0x7c, .word = 0x24840004 },
    })) return false;
    const pick: usize = if (items) 0x33a8 else 0x3054;
    const base = if (b.bank == 0) area.buffer1_base else area.buffer2_base;
    const store = pick + @as(usize, if (items) 12 else 8);
    if (!check(raw, pick - 8, 0x92030013) or !check(raw, pick - 4, 0x08000000 | (((base + @as(u32, @intCast(store))) >> 2) & 0x03ffffff)) or
        !check(raw, pick, 0x260201ec) or !check(raw, pick + 4, 0x92030014) or !check(raw, store, 0xae0201d8) or !check(raw, store + 4, 0xa2030015)) return false;
    const call: usize = if (items) 0x262c else 0x2470;
    return all(raw, call, &.{
        .{ .at = 0, .word = 0x3c1e8007 },    .{ .at = 4, .word = 0x37de0348 }, // 80070348
        .{ .at = 0x48, .word = 0x8e4201d8 }, .{ .at = 0x4c, .word = if (items) 0x00138080 else 0x00118080 },
        .{ .at = 0x54, .word = 0x02021021 }, .{ .at = 0x58, .word = 0x90450000 },
        .{ .at = 0x5c, .word = 0x90460001 }, .{ .at = 0x68, .word = 0x03c0f809 },
    });
}
pub fn read(a: std.mem.Allocator, b: []const u8, source: res.Receipt) !?Shelf {
    if (source.family != .items and source.family != .runes) return null;
    const row: usize = source.row_offset;
    if (row > b.len or b.len - row < 16) return null;
    const count = b[row];
    const secondary = b[row + 1];
    if (count == 0) return .{ .table_offset = null, .primary = &.{}, .secondary_count_byte = secondary };
    const start = res.pointer(b, source.area_base, row + 4, @as(usize, count) * 2) orelse return null;
    const end = start + @as(usize, count) * 2;
    if (start < row + 16 and end > row) return null;
    var limit = b.len;
    for ([_]usize{ row, source.resource_table_offset }) |p| if (p > start) {
        limit = @min(limit, p);
    };
    for ([_]usize{ 8, 12 }) |off| {
        // A zero-count secondary list has no extent. Two original stores
        // legitimately leave its unused pointer equal to the primary pointer.
        if (off == 8 and secondary == 0) continue;
        if (res.pointer(b, source.area_base, row + off, 1)) |other| {
            if (other == start) return null;
            if (other > start) limit = @min(limit, other);
        }
    }
    if (end > limit) return null;
    for (0..count) |j| if (b[start + j * 2] >= 7) return null;
    const primary = try a.alloc(Line, count);
    for (primary, 0..) |*line, j| line.* = .{ .category = b[start + j * 2], .index = b[start + j * 2 + 1] };
    return .{ .table_offset = @intCast(start), .primary = primary, .secondary_count_byte = secondary };
}
test "primary entries read the source count and preserve order; secondary bytes never become ordinary stock" {
    const a = std.testing.allocator;
    var b: [112]u8 = @splat(0);
    const base = area.buffer1_base;
    const source = res.Receipt{ .family = .items, .physical_selector = 7, .module = "fixture", .module_lba = 1, .module_bytes = 2, .module_entry_offset = 0, .area_base = base, .resource_argument = 1, .resource_index = 9, .resource_table_offset = 76, .row_offset = 32 };
    b[32] = 2;
    b[33] = 3;
    std.mem.writeInt(u32, b[36..40], base + 88, .little);
    std.mem.writeInt(u32, b[40..44], base + 92, .little);
    @memcpy(b[88..96], &[_]u8{ 0, 2, 6, 1, 1, 70, 2, 3 });
    const shelf = (try read(a, &b, source)).?;
    defer a.free(shelf.primary);
    try std.testing.expectEqualDeep(&[_]Line{ .{ .category = 0, .index = 2 }, .{ .category = 6, .index = 1 } }, shelf.primary);
    try std.testing.expectEqual(@as(u8, 3), shelf.secondary_count_byte);
    std.mem.writeInt(u32, b[40..44], base + 88, .little);
    try std.testing.expect(try read(a, &b, source) == null);
    b[33] = 0;
    const aliased = (try read(a, &b, source)).?;
    defer a.free(aliased.primary);
    try std.testing.expectEqualDeep(shelf.primary, aliased.primary);
    b[33] = 3;
    std.mem.writeInt(u32, b[40..44], base + 92, .little);
    b[32] = 3;
    try std.testing.expect(try read(a, &b, source) == null);
    b[32] = 2;
    b[88] = 7;
    try std.testing.expect(try read(a, &b, source) == null);
    b[32] = 0;
    std.mem.writeInt(u32, b[36..40], 0, .little);
    try std.testing.expectEqual(@as(usize, 0), (try read(a, &b, source)).?.primary.len);
}
