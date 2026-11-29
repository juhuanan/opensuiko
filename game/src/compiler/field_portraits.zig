//! Portrait packet projection for the field compiler.
const std = @import("std");
const identity = @import("identity.zig");
const wire = @import("field_wire.zig");
const object = wire.object;
const put = wire.put;
const integer = wire.integer;
const str = wire.str;

pub fn portraitValue(allocator: std.mem.Allocator, portraits: std.json.ObjectMap, code: u8) !?std.json.Value {
    const key = try std.fmt.allocPrint(allocator, "{d}", .{code});
    const source = portraits.get(key) orelse return null;
    const source_object = switch (source) {
        .object => |value| value,
        else => return error.PortraitMissing,
    };
    const character = identity.valueInt(source_object.get("character") orelse return error.PortraitMissing) orelse return error.PortraitMissing;
    if (character != code) return error.PortraitMissing;
    const rect = switch (source_object.get("rect") orelse return error.PortraitMissing) {
        .object => |value| value,
        else => return error.PortraitMissing,
    };
    var atlas_rect = object(allocator);
    for (rect.keys(), rect.values()) |rect_key, rect_value| atlas_rect.put(allocator, rect_key, rect_value) catch return error.OutOfMemory;

    var image = object(allocator);
    try put(allocator, &image, "id", source_object.get("id") orelse return error.PortraitMissing);
    try put(allocator, &image, "character", integer(character));
    try put(allocator, &image, "width", source_object.get("width") orelse return error.PortraitMissing);
    try put(allocator, &image, "height", source_object.get("height") orelse return error.PortraitMissing);
    try put(allocator, &image, "plane_sha256", source_object.get("plane_sha256") orelse return error.PortraitMissing);
    try put(allocator, &image, "palette_sha256", source_object.get("palette_sha256") orelse return error.PortraitMissing);
    try put(allocator, &image, "domain", try str(allocator, "room"));
    try put(allocator, &image, "resource", .{ .null = {} });
    try put(allocator, &image, "atlas_rect", .{ .object = atlas_rect });
    return .{ .object = image };
}
