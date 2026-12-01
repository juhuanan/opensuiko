//! The `export_common.py` identity port for the native compiler.
//!
//! `canonicalBytes` reproduces `export_common.canonical(value)`:
//! `json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n"` --
//! object keys sorted at every level, compact separators, trailing
//! newline. `identifiedHex` reproduces `export_common.identified()`: the
//! content hash is taken over the canonical form with the hash field
//! EMPTIED first (the self-referential fingerprint contract), then
//! written back. Compact insertion-ordered JSON (`emitCompact`) reproduces
//! `json.dumps(..., separators=(',', ':'))` for round-tripped subtrees.
//!
//! Both writers assert the value tree holds no floats: every identity
//! payload in this pipeline is scalars, strings, lists and objects, and a
//! float would need cross-language repr parity that has deliberately not
//! been attempted here (see the dyadic formatter for the one case where
//! floats exist and are emitted exactly). A float fails loudly instead of
//! diverging silently.

const std = @import("std");

pub const Error = error{
    ValueKindUnsupported,
    NonAsciiString,
    InvalidIntegerKey,
    OutOfMemory,
};

pub fn sha256Hex(data: []const u8) [64]u8 {
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

/// Field accessors for parsed value trees (null when the kind differs).
pub fn valueString(value: std.json.Value) ?[]const u8 {
    return switch (value) {
        .string => |s| s,
        else => null,
    };
}

pub fn valueInt(value: std.json.Value) ?i64 {
    return switch (value) {
        .integer => |i| i,
        else => null,
    };
}

/// `export_common.canonical(value)`: sorted keys, compact separators,
/// trailing newline.
pub fn canonicalBytes(allocator: std.mem.Allocator, value: std.json.Value) ![]u8 {
    return canonicalBytesImpl(allocator, value, null);
}

fn canonicalBytesImpl(allocator: std.mem.Allocator, value: std.json.Value, integer_key_object: ?std.json.ObjectMap) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try canonicalValue(allocator, &out, value, integer_key_object);
    try out.append(allocator, '\n');
    return out.toOwnedSlice(allocator);
}

/// `export_common.identified()`: the sha256 of the canonical form with
/// `hash_field` emptied first.
pub fn identifiedHex(allocator: std.mem.Allocator, object: std.json.ObjectMap, hash_field: []const u8) ![64]u8 {
    return identifiedHexImpl(allocator, object, hash_field, null);
}

/// Python sorts integer dictionary keys numerically before quoting them.
/// Mark the specific nested object carrying those keys; numeric-looking
/// string keys in other objects must still sort lexically.
pub fn identifiedHexWithIntegerKeys(allocator: std.mem.Allocator, object: std.json.ObjectMap, hash_field: []const u8, integer_key_object: std.json.ObjectMap) ![64]u8 {
    return identifiedHexImpl(allocator, object, hash_field, integer_key_object);
}

fn identifiedHexImpl(allocator: std.mem.Allocator, object: std.json.ObjectMap, hash_field: []const u8, integer_key_object: ?std.json.ObjectMap) ![64]u8 {
    var copy: std.json.ObjectMap = .{};
    defer copy.deinit(allocator);
    var it = object.iterator();
    while (it.next()) |entry| {
        const value = if (std.mem.eql(u8, entry.key_ptr.*, hash_field))
            std.json.Value{ .string = "" }
        else
            entry.value_ptr.*;
        copy.put(allocator, entry.key_ptr.*, value) catch return error.OutOfMemory;
    }
    const bytes = try canonicalBytesImpl(allocator, .{ .object = copy }, integer_key_object);
    defer allocator.free(bytes);
    return sha256Hex(bytes);
}

fn canonicalValue(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: std.json.Value, integer_key_object: ?std.json.ObjectMap) Error!void {
    switch (value) {
        .null => try out.appendSlice(allocator, "null"),
        .bool => |b| try out.appendSlice(allocator, if (b) "true" else "false"),
        .integer => |i| {
            var buf: [24]u8 = undefined;
            const text = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
            try out.appendSlice(allocator, text);
        },
        .string => |s| try canonicalString(allocator, out, s),
        .number_string => |s| try out.appendSlice(allocator, s),
        .array => |array| {
            try out.append(allocator, '[');
            for (array.items, 0..) |item, i| {
                if (i != 0) try out.append(allocator, ',');
                try canonicalValue(allocator, out, item, integer_key_object);
            }
            try out.append(allocator, ']');
        },
        .object => |object| {
            try out.append(allocator, '{');
            const integer_keys = if (integer_key_object) |marked| marked.keys().ptr == object.keys().ptr else false;
            const order = try sortedKeyOrder(allocator, object, integer_keys);
            defer allocator.free(order);
            for (order, 0..) |key_index, i| {
                if (i != 0) try out.append(allocator, ',');
                try canonicalString(allocator, out, object.keys()[key_index]);
                try out.append(allocator, ':');
                try canonicalValue(allocator, out, object.values()[key_index], integer_key_object);
            }
            try out.append(allocator, '}');
        },
        .float => return error.ValueKindUnsupported,
    }
}

fn sortedKeyOrder(allocator: std.mem.Allocator, object: std.json.ObjectMap, integer_keys: bool) Error![]u32 {
    const keys = object.keys();
    if (integer_keys) for (keys) |key| {
        const number = std.fmt.parseInt(i64, key, 10) catch return error.InvalidIntegerKey;
        var buf: [24]u8 = undefined;
        const normalized = std.fmt.bufPrint(&buf, "{d}", .{number}) catch unreachable;
        if (!std.mem.eql(u8, key, normalized)) return error.InvalidIntegerKey;
    };
    const order = allocator.alloc(u32, keys.len) catch return error.OutOfMemory;
    for (order, 0..) |*slot, i| slot.* = @intCast(i);
    const Sorter = struct {
        keys: []const []const u8,
        integer_keys: bool,
        fn lessThan(self: @This(), a: u32, b: u32) bool {
            if (self.integer_keys) {
                const lhs = std.fmt.parseInt(i64, self.keys[a], 10) catch unreachable;
                const rhs = std.fmt.parseInt(i64, self.keys[b], 10) catch unreachable;
                return lhs < rhs;
            }
            return std.mem.lessThan(u8, self.keys[a], self.keys[b]);
        }
    };
    std.mem.sort(u32, order, Sorter{ .keys = keys, .integer_keys = integer_keys }, Sorter.lessThan);
    return order;
}

fn canonicalString(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: []const u8) Error!void {
    try out.append(allocator, '"');
    for (value) |c| {
        switch (c) {
            '"' => try out.appendSlice(allocator, "\\\""),
            '\\' => try out.appendSlice(allocator, "\\\\"),
            '\n' => try out.appendSlice(allocator, "\\n"),
            '\r' => try out.appendSlice(allocator, "\\r"),
            '\t' => try out.appendSlice(allocator, "\\t"),
            else => {
                if (c < 0x20 or c >= 0x80) return error.NonAsciiString;
                try out.append(allocator, c);
            },
        }
    }
    try out.append(allocator, '"');
}

/// Canonical compatibility bytes for a typed record. The projection decides
/// which fields existed on the historical wire; the typed record never needs a DOM.
pub fn typedCanonicalBytes(allocator: std.mem.Allocator, value: anytype, comptime include: anytype) Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try appendTyped(allocator, &out, value, include, {});
    try out.append(allocator, '\n');
    return out.toOwnedSlice(allocator);
}

fn appendArray(allocator: std.mem.Allocator, out: *std.ArrayList(u8), items: anytype, comptime include: anytype) Error!void {
    try out.append(allocator, '[');
    for (items, 0..) |item, index| {
        if (index != 0) try out.append(allocator, ',');
        try appendTyped(allocator, out, item, include, {});
    }
    try out.append(allocator, ']');
}

fn appendTyped(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: anytype, comptime include: anytype, shape: anytype) Error!void {
    const T = @TypeOf(value);
    const explicit = @TypeOf(shape) != void;
    switch (@typeInfo(T)) {
        .@"struct" => |info| {
            if (@hasDecl(T, "canonicalProjection"))
                return appendTyped(allocator, out, value.value, include, value.canonicalProjection());
            const names = comptime blk: {
                @setEvalBranchQuota(100000);
                var names = info.field_names[0..info.field_names.len].*;
                const Less = struct {
                    fn than(_: void, a: [:0]const u8, b: [:0]const u8) bool {
                        return std.mem.lessThan(u8, a, b);
                    }
                };
                std.mem.sort([:0]const u8, &names, {}, Less.than);
                break :blk names;
            };
            try out.append(allocator, '{');
            var first = true;
            inline for (names) |name| {
                const field = comptime @field(std.meta.FieldEnum(T), name);
                if (if (explicit) shape.present.contains(field) else include(value, name)) {
                    if (!first) try out.append(allocator, ',');
                    first = false;
                    try canonicalString(allocator, out, name);
                    try out.append(allocator, ':');
                    const item = @field(value, name);
                    const FT = @TypeOf(item);
                    if (comptime explicit and @hasField(@TypeOf(shape.children), name)) {
                        try appendTyped(allocator, out, item, include, @field(shape.children, name));
                    } else if (comptime explicit and (FT == []const u8 or FT == ?[]const u8)) {
                        const bytes: ?[]const u8 = item;
                        if (shape.byte_arrays.contains(field) and bytes != null) {
                            try appendArray(allocator, out, bytes.?, include);
                        } else try appendTyped(allocator, out, item, include, {});
                    } else try appendTyped(allocator, out, item, include, {});
                }
            }
            try out.append(allocator, '}');
        },
        .pointer => |ptr| {
            if (ptr.size != .slice) @compileError("expected a slice");
            if (ptr.child == u8) return canonicalString(allocator, out, value);
            try appendArray(allocator, out, value, include);
        },
        .array => try appendArray(allocator, out, value, include),
        .optional => if (value) |item| try appendTyped(allocator, out, item, include, shape) else try out.appendSlice(allocator, "null"),
        .@"enum" => try canonicalString(allocator, out, @tagName(value)),
        .bool => try out.appendSlice(allocator, if (value) "true" else "false"),
        .int => {
            var buf: [24]u8 = undefined;
            try out.appendSlice(allocator, std.fmt.bufPrint(&buf, "{d}", .{value}) catch return error.ValueKindUnsupported);
        },
        else => return error.ValueKindUnsupported,
    }
}

/// `export_common.serialize` / `json_bytes` for a parsed value tree:
/// indent=2, insertion order preserved (the identity payloads contain no
/// floats; a float fails loudly rather than diverging from repr).
/// Compact insertion-ordered JSON (`json.dumps(..., separators=(',', ':'))`)
/// used by the field-event packet writer.
pub fn emitCompact(allocator: std.mem.Allocator, value: std.json.Value) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try compactValue(allocator, &out, value);
    return out.toOwnedSlice(allocator);
}

fn compactValue(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: std.json.Value) Error!void {
    switch (value) {
        .null => try out.appendSlice(allocator, "null"),
        .bool => |b| try out.appendSlice(allocator, if (b) "true" else "false"),
        .integer => |i| {
            var buf: [24]u8 = undefined;
            const text = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
            try out.appendSlice(allocator, text);
        },
        .string => |s| try canonicalString(allocator, out, s),
        .number_string => |s| try out.appendSlice(allocator, s),
        .array => |array| {
            try out.append(allocator, '[');
            for (array.items, 0..) |item, i| {
                if (i != 0) try out.append(allocator, ',');
                try compactValue(allocator, out, item);
            }
            try out.append(allocator, ']');
        },
        .object => |object| {
            try out.append(allocator, '{');
            var it = object.iterator();
            var first = true;
            while (it.next()) |entry| {
                if (!first) try out.append(allocator, ',');
                first = false;
                try canonicalString(allocator, out, entry.key_ptr.*);
                try out.append(allocator, ':');
                try compactValue(allocator, out, entry.value_ptr.*);
            }
            try out.append(allocator, '}');
        },
        .float => return error.ValueKindUnsupported,
    }
}

test "canonical bytes match python sort_keys compact form" {
    const allocator = std.testing.allocator;
    var inner = std.json.Array.init(allocator);
    defer inner.deinit();
    try inner.append(.{ .bool = true });
    try inner.append(.{ .null = {} });
    try inner.append(.{ .string = "x" });
    var object: std.json.ObjectMap = .{};
    defer object.deinit(allocator);
    try object.put(allocator, "b", .{ .integer = 1 });
    try object.put(allocator, "a", .{ .array = inner });
    const bytes = try canonicalBytes(allocator, .{ .object = object });
    defer allocator.free(bytes);
    try std.testing.expectEqualStrings("{\"a\":[true,null,\"x\"],\"b\":1}\n", bytes);
}

test "identified matches export_common's self-referential fingerprint" {
    const allocator = std.testing.allocator;
    var object: std.json.ObjectMap = .{};
    defer object.deinit(allocator);
    try object.put(allocator, "z", .{ .integer = 1 });
    try object.put(allocator, "content_sha256", .{ .string = "placeholder" });
    const digest = try identifiedHex(allocator, object, "content_sha256");
    try std.testing.expectEqualStrings("cc213ead01a9dd6d7ed778d8e94aaeac54a42723e09c3fed8a886551a909bb00", &digest);
}

test "only the marked object's original integer keys sort numerically" {
    const allocator = std.testing.allocator;
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, "{\"labels\":{\"10\":0,\"2\":1},\"states\":{\"10\":0,\"2\":1}}", .{});
    defer parsed.deinit();
    const states = parsed.value.object.get("states").?.object;
    const bytes = try canonicalBytesImpl(allocator, parsed.value, states);
    defer allocator.free(bytes);
    try std.testing.expectEqualStrings("{\"labels\":{\"10\":0,\"2\":1},\"states\":{\"2\":1,\"10\":0}}\n", bytes);
}
