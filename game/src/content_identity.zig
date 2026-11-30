//! Stream the original save and content fingerprint projection into SHA-256.
//! Field order and the existing per-type projections are part of the save format.
const std = @import("std");
const Sha256 = std.crypto.hash.sha2.Sha256;
const Error = std.Io.Writer.Error;

pub fn hashInto(hash: *Sha256, value: anytype) Error!void {
    var buffer: [4096]u8 = undefined;
    var stream: std.Io.Writer.Hashing(Sha256) = .initHasher(hash.*, &buffer);
    var projection: Projection = .{ .out = &stream.writer };
    try projection.write(value);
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

const Projection = struct {
    out: *std.Io.Writer,
    after_value: bool = false,
    options: struct { emit_null_optional_fields: bool = true } = .{},

    fn separate(self: *Projection) Error!void {
        if (self.after_value) try self.out.writeByte(',');
    }

    fn begin(self: *Projection, delimiter: u8) Error!void {
        try self.separate();
        try self.out.writeByte(delimiter);
        self.after_value = false;
    }

    fn end(self: *Projection, delimiter: u8) Error!void {
        try self.out.writeByte(delimiter);
        self.after_value = true;
    }

    pub fn beginObject(self: *Projection) Error!void {
        try self.begin('{');
    }
    pub fn endObject(self: *Projection) Error!void {
        try self.end('}');
    }
    pub fn beginArray(self: *Projection) Error!void {
        try self.begin('[');
    }
    pub fn endArray(self: *Projection) Error!void {
        try self.end(']');
    }

    pub fn objectField(self: *Projection, name: []const u8) Error!void {
        try self.separate();
        try self.quoted(name);
        try self.out.writeByte(':');
        self.after_value = false;
    }

    fn quoted(self: *Projection, bytes: []const u8) Error!void {
        try self.out.writeByte('"');
        var start: usize = 0;
        for (bytes, 0..) |byte, index| {
            const escape: []const u8 = switch (byte) {
                '"' => "\\\"",
                '\\' => "\\\\",
                8 => "\\b",
                12 => "\\f",
                '\n' => "\\n",
                '\r' => "\\r",
                '\t' => "\\t",
                else => if (byte < 32) "" else continue,
            };
            try self.out.writeAll(bytes[start..index]);
            if (escape.len != 0) try self.out.writeAll(escape) else try self.out.print("\\u00{x:0>2}", .{byte});
            start = index + 1;
        }
        try self.out.writeAll(bytes[start..]);
        try self.out.writeByte('"');
    }

    pub fn write(self: *Projection, value: anytype) Error!void {
        const T = @TypeOf(value);
        if (comptime std.meta.hasFn(T, "jsonStringify")) return value.jsonStringify(self);
        switch (@typeInfo(T)) {
            .optional => return if (value) |payload| self.write(payload) else self.write(null),
            .array => return self.write(@as([]const std.meta.Elem(T), &value)),
            .pointer => |ptr| {
                if (ptr.size == .one) return self.write(value.*);
                if (ptr.size != .slice) @compileError("unsupported fingerprint pointer " ++ @typeName(T));
                if (ptr.child == u8 and std.unicode.utf8ValidateSlice(value)) {
                    try self.separate();
                    try self.quoted(value);
                    self.after_value = true;
                    return;
                }
                try self.beginArray();
                for (value) |item| try self.write(item);
                return self.endArray();
            },
            .@"struct" => |info| {
                if (info.is_tuple) try self.beginArray() else try self.beginObject();
                inline for (info.field_names, info.field_types) |name, Field| {
                    if (Field == void) continue;
                    if (!info.is_tuple) try self.objectField(name);
                    try self.write(@field(value, name));
                }
                return if (info.is_tuple) self.endArray() else self.endObject();
            },
            .@"union" => {
                try self.beginObject();
                switch (value) {
                    inline else => |payload, tag| {
                        try self.objectField(@tagName(tag));
                        if (@TypeOf(payload) == void) {
                            try self.beginObject();
                            try self.endObject();
                        } else try self.write(payload);
                    },
                }
                return self.endObject();
            },
            .enum_literal => return self.write(@tagName(value)),
            .@"enum" => |info| {
                if (info.mode == .nonexhaustive) {
                    const name = std.enums.tagName(T, value) orelse return self.write(@backingInt(value));
                    return self.write(name);
                }
                return self.write(@tagName(value));
            },
            else => {
                try self.separate();
                switch (@typeInfo(T)) {
                    .int, .comptime_int => try self.out.print("{d}", .{value}),
                    .float, .comptime_float => {
                        const narrowed: f64 = @floatCast(value);
                        if (narrowed == value) try self.out.print("{}", .{narrowed}) else try self.out.print("\"{}\"", .{value});
                    },
                    .bool => try self.out.writeAll(if (value) "true" else "false"),
                    .null => try self.out.writeAll("null"),
                    else => @compileError("unsupported fingerprint value " ++ @typeName(T)),
                }
                self.after_value = true;
            },
        }
    }
};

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
    const historical = try std.json.Stringify.valueAlloc(std.testing.allocator, values, .{});
    defer std.testing.allocator.free(historical);
    var expected: [32]u8 = undefined;
    Sha256.hash(historical, &expected, .{});
    try std.testing.expectEqual(expected, try digest(values));
}
