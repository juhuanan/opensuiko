const std = @import("std");

/// Return true when `text` is a `len`-character hexadecimal string.
pub fn isHex(text: []const u8, len: usize) bool {
    if (text.len != len) return false;
    for (text) |byte| if (!std.ascii.isHex(byte)) return false;
    return true;
}

/// Return true when `text` is a 64-character hexadecimal string.
pub fn isHex64(text: []const u8) bool {
    return isHex(text, 64);
}

/// Return true when `text` is a 64-character lowercase hexadecimal string.
pub fn isLowerHex64(text: []const u8) bool {
    if (text.len != 64) return false;
    for (text) |byte| {
        if (!std.ascii.isHex(byte) or std.ascii.isUpper(byte)) return false;
    }
    return true;
}

/// Return true when `id` has length `1..max_len` and contains only ASCII
/// alphanumeric bytes or characters present in `extra`.
pub fn isAsciiId(id: []const u8, max_len: usize, extra: []const u8) bool {
    if (id.len == 0 or id.len > max_len) return false;
    for (id) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and std.mem.indexOfScalar(u8, extra, byte) == null) {
            return false;
        }
    }
    return true;
}

/// Return true when `text` has length `min_len..max_len`, contains no NUL bytes,
/// and is valid UTF-8.
pub fn isUtf8Text(text: []const u8, min_len: usize, max_len: usize) bool {
    if (text.len < min_len or text.len > max_len) return false;
    if (std.mem.indexOfScalar(u8, text, 0) != null) return false;
    return std.unicode.utf8ValidateSlice(text);
}

/// Return true when `text` has length `1..max_len`, contains no ASCII control
/// characters (`< 32` or `127`), and is valid UTF-8.
pub fn isPrintableUtf8(text: []const u8, max_len: usize) bool {
    if (text.len == 0 or text.len > max_len or !std.unicode.utf8ValidateSlice(text)) return false;
    for (text) |byte| {
        if (byte < 32 or byte == 127) return false;
    }
    return true;
}

/// Parse a fixed-width `"scenario_NNNN"` identifier into its scenario number.
pub fn parseScenarioId(id: []const u8) ?u16 {
    if (id.len != 13 or !std.mem.startsWith(u8, id, "scenario_")) return null;
    return std.fmt.parseInt(u16, id[9..], 10) catch null;
}

/// Compute the raw 32-byte SHA-256 digest of `bytes`.
pub fn sha256(bytes: []const u8) [32]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return digest;
}

/// Compute the 64-character lowercase hexadecimal SHA-256 digest of `bytes`.
pub fn sha256Hex(bytes: []const u8) [64]u8 {
    return std.fmt.bytesToHex(sha256(bytes), .lower);
}

/// Compute the heap-allocated 64-character lowercase SHA-256 digest of `bytes`.
pub fn allocSha256Hex(allocator: std.mem.Allocator, bytes: []const u8) ![]u8 {
    const hex = sha256Hex(bytes);
    return allocator.dupe(u8, &hex);
}

/// Return true when any entry in `items` has `field_name` equal to `value`.
pub fn containsField(comptime T: type, comptime field_name: []const u8, items: []const T, value: []const u8) bool {
    for (items) |item| {
        if (std.mem.eql(u8, @field(item, field_name), value)) return true;
    }
    return false;
}

/// Return true when any entry in `items` has `.id` equal to `id`.
pub fn containsId(comptime T: type, items: []const T, id: []const u8) bool {
    return containsField(T, "id", items, id);
}

/// Return true when any two entries in `items` share the same `[]const u8` field value.
pub fn hasDuplicateField(comptime T: type, comptime field_name: []const u8, items: []const T) bool {
    for (items, 0..) |item, i| {
        if (containsField(T, field_name, items[0..i], @field(item, field_name))) return true;
    }
    return false;
}

/// Return true when any two entries in `items` share the same `.id` string.
pub fn hasDuplicateId(comptime T: type, items: []const T) bool {
    return hasDuplicateField(T, "id", items);
}

/// Return true when `value` appears in `items`.
pub fn containsString(items: []const []const u8, value: []const u8) bool {
    for (items) |item| {
        if (std.mem.eql(u8, item, value)) return true;
    }
    return false;
}

/// Return true when any string appears more than once in `items`.
pub fn hasDuplicateString(items: []const []const u8) bool {
    for (items, 0..) |item, i| {
        if (containsString(items[0..i], item)) return true;
    }
    return false;
}

/// Return true when any entry in `items` has scalar `field_name` equal to `value`.
pub fn containsScalar(comptime T: type, comptime field_name: []const u8, items: []const T, value: @FieldType(T, field_name)) bool {
    for (items) |item| {
        if (@field(item, field_name) == value) return true;
    }
    return false;
}

/// Return true when any two entries in `items` share the same scalar `field_name` value.
pub fn hasDuplicateScalar(comptime T: type, comptime field_name: []const u8, items: []const T) bool {
    for (items, 0..) |item, i| {
        if (containsScalar(T, field_name, items[0..i], @field(item, field_name))) return true;
    }
    return false;
}

fn fieldsMatch(comptime Field: type, a: Field, b: Field) bool {
    return if (Field == []const u8) std.mem.eql(u8, a, b) else a == b;
}

/// Return true when any entry in `items` matches both `field_a == a` and `field_b == b`.
pub fn containsPair(
    comptime T: type,
    comptime field_a: []const u8,
    comptime field_b: []const u8,
    items: []const T,
    a: @FieldType(T, field_a),
    b: @FieldType(T, field_b),
) bool {
    for (items) |item| {
        if (fieldsMatch(@FieldType(T, field_a), @field(item, field_a), a) and
            fieldsMatch(@FieldType(T, field_b), @field(item, field_b), b)) return true;
    }
    return false;
}

/// Return true when `items` is non-decreasing by scalar `field_name` (`items[i] >= items[i - 1]`).
pub fn isSortedField(comptime T: type, comptime field_name: []const u8, items: []const T) bool {
    for (items, 0..) |item, i| {
        if (i > 0 and @field(item, field_name) < @field(items[i - 1], field_name)) return false;
    }
    return true;
}

/// Return true when `items` is strictly increasing by scalar `field_name` (`items[i] > items[i - 1]`).
pub fn isStrictlySortedField(comptime T: type, comptime field_name: []const u8, items: []const T) bool {
    for (items, 0..) |item, i| {
        if (i > 0 and @field(item, field_name) <= @field(items[i - 1], field_name)) return false;
    }
    return true;
}

test "containsId and hasDuplicateId detect matching or repeated ids" {
    const Row = struct { id: []const u8, slot: u8 = 0, variant: u8 = 0 };
    const unique = [_]Row{ .{ .id = "viktor", .slot = 1 }, .{ .id = "flak", .slot = 2 } };
    const dup = [_]Row{ .{ .id = "viktor", .slot = 1 }, .{ .id = "flak", .slot = 2 }, .{ .id = "viktor", .slot = 1 } };
    try std.testing.expect(isHex("0a1B2c", 6));
    try std.testing.expect(!isHex("0a1B2g", 6));
    try std.testing.expect(!isHex("0a1B2c", 4));
    try std.testing.expect(containsId(Row, &unique, "flak"));
    try std.testing.expect(!containsId(Row, &unique, "gremio"));
    try std.testing.expect(!hasDuplicateId(Row, &unique));
    try std.testing.expect(hasDuplicateId(Row, &dup));
    try std.testing.expect(containsString(&.{ "a", "b" }, "b"));
    try std.testing.expect(!containsString(&.{ "a", "b" }, "c"));
    try std.testing.expect(!hasDuplicateString(&.{ "a", "b" }));
    try std.testing.expect(hasDuplicateString(&.{ "a", "b", "a" }));
    try std.testing.expect(containsScalar(Row, "slot", &unique, 2));
    try std.testing.expect(!hasDuplicateScalar(Row, "slot", &unique));
    try std.testing.expect(hasDuplicateScalar(Row, "slot", &dup));
    try std.testing.expect(containsPair(Row, "slot", "id", &unique, 2, "flak"));
    try std.testing.expect(!containsPair(Row, "slot", "id", &unique, 2, "viktor"));
    try std.testing.expect(isSortedField(Row, "slot", &[_]Row{ .{ .id = "a", .slot = 1 }, .{ .id = "b", .slot = 1 }, .{ .id = "c", .slot = 2 } }));
    try std.testing.expect(!isStrictlySortedField(Row, "slot", &[_]Row{ .{ .id = "a", .slot = 1 }, .{ .id = "b", .slot = 1 } }));
    try std.testing.expect(isStrictlySortedField(Row, "slot", &unique));
    try std.testing.expect(!isSortedField(Row, "slot", &dup));
}
