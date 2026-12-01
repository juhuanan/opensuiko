//! Shared deterministic sorting helpers for native compilers.
const std = @import("std");

pub fn strings(items: [][]const u8) void {
    std.mem.sort([]const u8, items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);
}

pub fn byField(comptime T: type, comptime field_name: []const u8, items: []T) void {
    const Field = @FieldType(T, field_name);
    std.mem.sort(T, items, {}, struct {
        fn less(_: void, a: T, b: T) bool {
            const left = @field(a, field_name);
            const right = @field(b, field_name);
            return if (Field == []const u8) std.mem.lessThan(u8, left, right) else left < right;
        }
    }.less);
}

test "strings and byField sort deterministically" {
    var names = [_][]const u8{ "viktor", "flak", "cleio" };
    strings(&names);
    try std.testing.expectEqualStrings("cleio", names[0]);
    try std.testing.expectEqualStrings("flak", names[1]);
    try std.testing.expectEqualStrings("viktor", names[2]);

    const Row = struct { id: []const u8, order: u16 };
    var rows = [_]Row{ .{ .id = "b", .order = 20 }, .{ .id = "a", .order = 10 } };
    byField(Row, "id", &rows);
    try std.testing.expectEqualStrings("a", rows[0].id);
    rows = .{ .{ .id = "a", .order = 20 }, .{ .id = "b", .order = 10 } };
    byField(Row, "order", &rows);
    try std.testing.expectEqual(@as(u16, 10), rows[0].order);
}
