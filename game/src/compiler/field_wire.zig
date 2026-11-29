//! Shared JSON wire helpers for the field compiler.
const std = @import("std");

pub fn object(allocator: std.mem.Allocator) std.json.ObjectMap {
    _ = allocator;
    return .{};
}
pub fn put(allocator: std.mem.Allocator, map: *std.json.ObjectMap, key: []const u8, value: std.json.Value) !void {
    map.put(allocator, key, value) catch return error.OutOfMemory;
}
pub fn array(allocator: std.mem.Allocator) std.json.Array {
    return std.json.Array.init(allocator);
}
pub fn add(allocator: std.mem.Allocator, values: *std.json.Array, value: std.json.Value) !void {
    _ = allocator;
    values.append(value) catch return error.OutOfMemory;
}
pub fn str(allocator: std.mem.Allocator, value: []const u8) !std.json.Value {
    return .{ .string = try allocator.dupe(u8, value) };
}
pub fn integer(value: i64) std.json.Value {
    return .{ .integer = value };
}
pub fn boolean(value: bool) std.json.Value {
    return .{ .bool = value };
}
pub fn storyFlag(allocator: std.mem.Allocator, index: u8, mask: u8) !std.json.Value {
    var flag = object(allocator);
    try put(allocator, &flag, "id", try str(allocator, try std.fmt.allocPrint(allocator, "scenario_{d:0>4}", .{index})));
    try put(allocator, &flag, "mask", integer(mask));
    return .{ .object = flag };
}
