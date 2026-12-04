//! Stream the original save and content fingerprint projection into SHA-256.
//! Field order and the existing per-type projections are part of the save format.
const std = @import("std");
const Sha256 = std.crypto.hash.sha2.Sha256;
const Error = std.Io.Writer.Error;

pub fn hashInto(hash: *Sha256, value: anytype) Error!void {
    var buffer: [4096]u8 = undefined;
    var stream: std.Io.Writer.Hashing(Sha256) = .initHasher(hash.*, &buffer);
    try std.json.Stringify.value(value, .{}, &stream.writer);
    try stream.writer.flush();
    hash.* = stream.hasher;
}

pub fn digest(value: anytype) Error![32]u8 {
    var hash = Sha256.init(.{});
    try hashInto(&hash, value);
    return hash.finalResult();
}

pub fn eql(left: anytype, right: @TypeOf(left)) Error!bool {
    return std.mem.eql(u8, &try digest(left), &try digest(right));
}

test "fingerprint preserves escaped text, binary arrays, absent custom fields and declaration order" {
    const Custom = struct {
        hidden: usize = 6,
        pub fn jsonStringify(_: @This(), writer: anytype) !void {
            try writer.beginObject();
            try writer.objectField("enabled");
            try writer.write(false);
            try writer.endObject();
        }
    };
    const value = .{ .z = "\"\x01\x08\x0c\n\r\t\\é/", .a = [2]u8{ 255, 0 }, .empty = [_]u8{}, .maybe = @as(?u32, null), .custom = Custom{} };
    const original = "{\"z\":\"\\\"\\u0001\\b\\f\\n\\r\\t\\\\é/\",\"a\":[255,0],\"empty\":\"\",\"maybe\":null,\"custom\":{\"enabled\":false}}";
    var expected: [32]u8 = undefined;
    Sha256.hash(original, &expected, .{});
    try std.testing.expectEqual(expected, try digest(value));
}

test "fingerprint preserves unnamed enum tags and historical float encoding" {
    const Tag = enum(u8) { known = 1, _ };
    const values = .{ Tag.known, @as(Tag, @fromBackingInt(@as(u8, 9))), @as(f32, 0.25), std.math.nan(f64) };
    const historical = "[\"known\",9,0.25,\"nan\"]";
    var expected: [32]u8 = undefined;
    Sha256.hash(historical, &expected, .{});
    try std.testing.expectEqual(expected, try digest(values));
}
