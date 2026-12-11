//! Canonical compatibility hashing for typed compiler records.
//!
//! `typedCanonicalBytes` formats typed records into the historical compact
//! sorted-key wire form (`separators=(",", ":")`, trailing newline) without
//! constructing a DOM, preserving canonical `content_sha256` digests.

const std = @import("std");

pub const Error = error{
    ValueKindUnsupported,
    NonAsciiString,
    OutOfMemory,
};

pub fn sha256Hex(data: []const u8) [64]u8 {
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

fn canonicalString(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: []const u8) Error!void {
    if (!std.unicode.utf8ValidateSlice(value)) return error.NonAsciiString;
    try out.append(allocator, '"');
    for (value) |c| {
        switch (c) {
            '"' => try out.appendSlice(allocator, "\\\""),
            '\\' => try out.appendSlice(allocator, "\\\\"),
            '\n' => try out.appendSlice(allocator, "\\n"),
            '\r' => try out.appendSlice(allocator, "\\r"),
            '\t' => try out.appendSlice(allocator, "\\t"),
            else => {
                if (c < 0x20 or c == 0x7f) return error.NonAsciiString;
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

test "typedCanonicalBytes emits sorted compact compatibility form" {
    const allocator = std.testing.allocator;
    const Record = struct {
        b: i32,
        a: []const u8,
        flag: bool,
        missing: ?i32 = null,
    };
    const all = struct {
        fn include(_: anytype, comptime _: []const u8) bool {
            return true;
        }
    }.include;
    const bytes = try typedCanonicalBytes(allocator, Record{ .b = 1, .a = "x", .flag = true }, all);
    defer allocator.free(bytes);
    try std.testing.expectEqualStrings("{\"a\":\"x\",\"b\":1,\"flag\":true,\"missing\":null}\n", bytes);
    const digest = sha256Hex("{\"content_sha256\":\"\",\"z\":1}\n");
    try std.testing.expectEqualStrings("cc213ead01a9dd6d7ed778d8e94aaeac54a42723e09c3fed8a886551a909bb00", &digest);
}
