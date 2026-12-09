//! Stream a canonical ZON representation of runtime content into SHA-256.
const std = @import("std");
const Sha256 = std.crypto.hash.sha2.Sha256;
const Error = std.Io.Writer.Error;

pub fn hashInto(hash: *Sha256, value: anytype) Error!void {
    @setEvalBranchQuota(1_000_000);
    var buffer: [4096]u8 = undefined;
    var stream: std.Io.Writer.Hashing(Sha256) = .initHasher(hash.*, &buffer);
    try writeZon(&stream.writer, value);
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

fn isSkippedField(comptime T: type, comptime field_name: []const u8) bool {
    if (!@hasDecl(T, "identity_skip")) return false;
    for (T.identity_skip) |name| {
        if (std.mem.eql(u8, name, field_name)) return true;
    }
    return false;
}

pub fn writeZon(out: *std.Io.Writer, value: anytype) Error!void {
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .optional => if (value) |payload| try writeZon(out, payload) else try out.writeAll("null"),
        .pointer => |p| switch (p.size) {
            .one => try writeZon(out, value.*),
            .many => {
                if (p.sentinel() == null) @compileError("unsupported identity pointer " ++ @typeName(T));
                try writeZon(out, std.mem.span(value));
            },
            .slice => {
                if (p.child == u8) {
                    try out.print("\"{f}\"", .{std.zig.fmtString(value)});
                    return;
                }
                try out.writeAll(".{");
                for (value, 0..) |item, i| {
                    if (i > 0) try out.writeByte(',');
                    try writeZon(out, item);
                }
                try out.writeByte('}');
            },
            else => @compileError("unsupported identity pointer " ++ @typeName(T)),
        },
        .array => {
            try out.writeAll(".{");
            for (value, 0..) |item, i| {
                if (i > 0) try out.writeByte(',');
                try writeZon(out, item);
            }
            try out.writeByte('}');
        },
        .vector => |info| {
            const array: [info.len]info.child = value;
            try writeZon(out, array);
        },
        .@"struct" => |st| {
            try out.writeAll(".{");
            var first = true;
            inline for (st.field_names, st.field_types) |name, Field| {
                if (Field == void or comptime isSkippedField(T, name)) continue;
                if (!first) try out.writeByte(',');
                first = false;
                if (!st.is_tuple) {
                    try out.writeByte('.');
                    try out.writeAll(name);
                    try out.writeByte('=');
                }
                try writeZon(out, @field(value, name));
            }
            try out.writeByte('}');
        },
        .@"union" => {
            try out.writeAll(".{");
            switch (value) {
                inline else => |payload, tag| {
                    try out.writeByte('.');
                    try out.writeAll(@tagName(tag));
                    try out.writeByte('=');
                    if (@TypeOf(payload) == void) try out.writeAll(".{}") else try writeZon(out, payload);
                },
            }
            try out.writeByte('}');
        },
        .enum_literal => {
            try out.writeByte('.');
            try out.writeAll(@tagName(value));
        },
        .@"enum" => |info| {
            if (info.mode == .nonexhaustive) {
                if (std.enums.tagName(T, value)) |name| {
                    try out.writeByte('.');
                    try out.writeAll(name);
                } else {
                    try out.print("{d}", .{@backingInt(value)});
                }
            } else {
                try out.writeByte('.');
                try out.writeAll(@tagName(value));
            }
        },
        .error_set => try out.print("\"{s}\"", .{@errorName(value)}),
        .int, .comptime_int => try out.print("{d}", .{value}),
        .float, .comptime_float => try out.print("{}", .{@as(f64, @floatCast(value))}),
        .bool => try out.writeAll(if (value) "true" else "false"),
        .null => try out.writeAll("null"),
        else => @compileError("unsupported identity value " ++ @typeName(T)),
    }
}

test "content_identity hashes canonical ZON and ignores identity_skip fields" {
    const Inner = struct {
        id: []const u8,
        cached: ?u32 = null,
        pub const identity_skip: []const []const u8 = &.{"cached"};
    };
    const Outer = struct { items: []const Inner, rgb: []const [3]u8 = &.{.{ 1, 2, 3 }} };
    const a = Outer{ .items = &.{.{ .id = "hero", .cached = null }} };
    const b = Outer{ .items = &.{.{ .id = "hero", .cached = 99 }} };
    const c = Outer{ .items = &.{.{ .id = "ted", .cached = null }} };
    try std.testing.expect(try eql(a, b));
    try std.testing.expect(!try eql(a, c));
}
