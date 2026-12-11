//! Field message instructions refer to records before any language decodes their glyphs.
const std = @import("std");
const catalog = @import("catalog.zig");
const region = @import("region.zig");

const overlay_base = 0x80010000;

fn pointer(data: []const u8, slot: usize, base: u32) !usize {
    const address = try catalog.readU32(data, slot);
    return catalog.toOffset(base, address, data.len) catch error.InvalidText;
}

pub fn areaTextOffset(data: []const u8, table_index: u8, entry: u8) !usize {
    const root = try pointer(data, 0, overlay_base);
    const tables = try pointer(data, root + 20, overlay_base);
    const table = try pointer(data, tables + 4 * @as(usize, table_index), overlay_base);
    return pointer(data, table + 4 * @as(usize, entry), overlay_base);
}

pub const OverlayRef = struct {
    /// A missing area table selects the current room's table.
    table: ?u8,
    entry: u8,

    pub fn resolve(self: OverlayRef, data: []const u8, room: region.RoomRecord) !usize {
        if (self.table) |table| return areaTextOffset(data, table, self.entry);
        const bank = try pointer(data, room.record_off + 12, overlay_base);
        return pointer(data, bank + 4 * @as(usize, self.entry), overlay_base);
    }
};

pub const Record = struct { bytes: []const u8, start: usize };

pub const Reference = union(enum) {
    overlay: OverlayRef,
    common: u8,

    pub fn fromRow(row: region.EventRow) !Reference {
        const parsed = parse(row.op, row.operands) orelse return error.InvalidText;
        if (parsed.width != row.operands.len) return error.InvalidText;
        return parsed.ref;
    }

    pub fn englishRecord(self: Reference, data: []const u8, room: region.RoomRecord, main: []const u8, layout: @import("ps1_release.zig").MainLayout) !Record {
        return switch (self) {
            .overlay => |ref| .{ .bytes = data, .start = try ref.resolve(data, room) },
            .common => |index| blk: {
                const table = try catalog.toOffset(catalog.main_base, layout.lateData(0x80171c14), main.len);
                break :blk .{ .bytes = main, .start = try pointer(main, table + 4 * @as(usize, index), catalog.main_base) };
            },
        };
    }
};

fn parse(op: u8, args: []const u8) ?struct { ref: Reference, width: usize } {
    if (args.len < 2) return null;
    switch (op) {
        0x04 => {
            if (args[1] != 0xff) return .{ .ref = .{ .overlay = .{ .table = null, .entry = args[1] } }, .width = 2 };
            if (args.len < 3) return null;
            return .{ .ref = .{ .common = args[2] }, .width = 3 };
        },
        0x1c => {
            if (args.len < 3) return null;
            return .{ .ref = .{ .overlay = .{ .table = args[1], .entry = args[2] } }, .width = 3 };
        },
        else => return null,
    }
}

/// Recognizers for overlay-backed menus consume only a complete reference in their window.
pub fn readOverlay(raw: []const u8, cursor: *usize, box: u8) ?OverlayRef {
    if (cursor.* >= raw.len) return null;
    const tail = raw[cursor.*..];
    const parsed = parse(tail[0], tail[1..]) orelse return null;
    if (tail[1] != box or parsed.ref != .overlay) return null;
    cursor.* += 1 + parsed.width;
    return parsed.ref.overlay;
}

pub fn takeOverlay(raw: *[]const u8, box: u8) ?OverlayRef {
    var cursor: usize = 0;
    const ref = readOverlay(raw.*, &cursor, box) orelse return null;
    raw.* = raw.*[cursor..];
    return ref;
}

/// Some inn counters implement staying entirely in script. Identify their Save
/// option at the third switch target even when no inn service is emitted.
pub fn menuEndsInSave(a: std.mem.Allocator, data: []const u8, choice: region.EventRow) !bool {
    if (choice.op != 5 or choice.operands.len != 3 or choice.operands[1] != 3) return false;
    var pc = choice.pc + 1 + choice.operands.len;
    while (pc < data.len and (data[pc] == 0x18 or data[pc] == 0x46)) pc += 1;
    if (!std.mem.startsWith(u8, data[pc..], &.{ 0x2f, 0x83 })) return false;
    var arms: std.ArrayList(usize) = .empty;
    defer arms.deinit(a);
    _ = region.traceFieldRow(a, data, pc, &arms) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return false,
    };
    if (arms.items.len != 3) return false;
    var arm = data[arms.items[2] + 1 ..];
    if (arm.len != 0 and arm[0] == 0x46) arm = arm[1..];
    return std.mem.startsWith(u8, arm, &.{ 0x43, 7, 0xff, 0xfd });
}

test "menu projection follows the third arm to its terminal Save service" {
    var source = [_]u8{ 5, 0, 3, 1, 0x18, 0x46, 0x2f, 0x83, 0xfc, 0xfb, 0xfd, 0xfc, 0xfd, 0xfb, 0x46, 0x43, 7, 0xff, 0xfd };
    var edges: std.ArrayList(usize) = .empty;
    defer edges.deinit(std.testing.allocator);
    const menu = try region.traceFieldRow(std.testing.allocator, &source, 0, &edges);
    try std.testing.expect(try menuEndsInSave(std.testing.allocator, &source, menu));
    try std.testing.expect(!try menuEndsInSave(std.testing.allocator, source[0..13], menu));
    std.mem.swap(u8, &source[8], &source[9]);
    try std.testing.expect(!try menuEndsInSave(std.testing.allocator, &source, menu));
}

test "field message distinguishes common text from room entry 255" {
    var row = region.EventRow{ .op = 4, .operands = &.{ 1, 255, 2 }, .pc = 0, .unknown_layout = false, .null_table = false };
    const ref = try Reference.fromRow(row);
    try std.testing.expectEqual(Reference{ .common = 2 }, ref);
    // The acquisition message is the third pointer in each retail table.
    const room = region.RoomRecord{ .record_off = 0, .section = 0, .entity_off = null, .entity_count = 0 };
    const ps1 = @import("ps1_release.zig");
    for ([_]ps1.Id{ .north_america_1_1, .europe, .north_america_1_0 }, [_]u32{ 0x80171C1C, 0x80171C50, 0x80176190 }) |id, va| {
        const slot = va - catalog.main_base;
        const main = try std.testing.allocator.alloc(u8, slot + 4);
        defer std.testing.allocator.free(main);
        @memset(main, 0);
        std.mem.writeInt(u32, main[slot..][0..4], catalog.main_base + 8, .little);
        main[8] = 0x42;
        const record = try ref.englishRecord(&.{}, room, main, try ps1.MainLayout.forRelease(id));
        try std.testing.expectEqual(0x42, record.bytes[record.start]);
    }
    row.operands = &.{ 1, 255 };
    try std.testing.expectError(error.InvalidText, Reference.fromRow(row));
    var cursor: usize = 0;
    try std.testing.expect(readOverlay(&.{ 4, 1, 255, 2 }, &cursor, 1) == null);
    try std.testing.expectEqual(0, cursor);
    const stream = [_]u8{ 4, 1, 2, 0x1c, 0, 3, 255 };
    try std.testing.expectEqual(OverlayRef{ .table = null, .entry = 2 }, readOverlay(&stream, &cursor, 1).?);
    try std.testing.expect(readOverlay(&stream, &cursor, 1) == null);
    try std.testing.expectEqual(OverlayRef{ .table = 3, .entry = 255 }, readOverlay(&stream, &cursor, 0).?);
    try std.testing.expectEqual(stream.len, cursor);
}
