//! Stream the original save and content fingerprint projection into SHA-256.
//! Field order and the existing per-type projections are part of the save format.
//!
//! The projection is the historical compact JSON byte stream of each value; it
//! is written here directly so the runtime keeps the frozen fingerprint bytes
//! without a standard-library JSON dependency.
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

/// Compact JSON projection writer. Its byte stream is the save-facing content
/// identity: field order, escaping, numeric formatting and the custom
/// `jsonStringify` projections below must not change.
pub const Projection = struct {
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
            .vector => |info| {
                const array: [info.len]info.child = value;
                return self.write(&array);
            },
            .error_set => return self.write(@errorName(value)),
            .pointer => |ptr| {
                if (ptr.size == .one) return self.write(value.*);
                if (ptr.size == .many) {
                    if (ptr.sentinel() == null) @compileError("unsupported fingerprint pointer " ++ @typeName(T));
                    return self.write(std.mem.span(value));
                }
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

pub const JsonObjectOptions = struct {
    /// Historical field order for byte-stable save and content identities.
    fields: ?[]const [:0]const u8 = null,
    respect_null_option: bool = false,
    omit_default: []const []const u8 = &.{},
    skip: []const []const u8 = &.{},
};

fn containsFieldName(comptime list: []const []const u8, comptime target: []const u8) bool {
    for (list) |item| if (std.mem.eql(u8, item, target)) return true;
    return false;
}

fn isDefaultFieldValue(comptime FieldType: type, comptime attrs: std.builtin.Type.Struct.FieldAttributes, value: FieldType) bool {
    const info = @typeInfo(FieldType);
    if (attrs.defaultValue(FieldType)) |default| {
        if (info == .pointer and info.pointer.size == .slice) {
            return if (default.len == 0) value.len == 0 else std.mem.eql(info.pointer.child, value, default);
        }
        return std.meta.eql(value, default);
    }
    return switch (info) {
        .optional => value == null,
        .pointer => |ptr| ptr.size == .slice and value.len == 0,
        .bool => !value,
        .int => value == 0,
        .array => |arr| arr.child == u8 and std.mem.allEqual(u8, &value, 0),
        else => false,
    };
}

/// Shared jsonStringify hook for types with a historical JSON field projection.
pub fn JsonObject(comptime T: type, comptime options: JsonObjectOptions) type {
    return struct {
        pub fn write(value: T, writer: anytype) !void {
            return writeJsonObject(value, writer, options);
        }
    };
}

/// Emit struct fields in the requested order (declaration order by default), omitting listed
/// fields that match their default/empty value and skipping internal-only fields.
pub fn writeJsonObject(self: anytype, writer: anytype, comptime opts: JsonObjectOptions) !void {
    const T = @TypeOf(self);
    const st = @typeInfo(T).@"struct";
    comptime {
        for (opts.omit_default) |name| {
            if (!@hasField(T, name)) @compileError("writeJsonObject: unknown omit_default field '" ++ name ++ "' on " ++ @typeName(T));
        }
        for (opts.skip) |name| {
            if (!@hasField(T, name)) @compileError("writeJsonObject: unknown skip field '" ++ name ++ "' on " ++ @typeName(T));
        }
    }
    try writer.beginObject();
    inline for (opts.fields orelse st.field_names, 0..) |name, i| {
        const index = comptime if (opts.fields == null) i else std.meta.fieldIndex(T, name).?;
        const FieldType = st.field_types[index];
        const attrs = comptime st.field_attrs[index];
        if (comptime containsFieldName(opts.skip, name)) continue;
        const value = @field(self, name);
        const emit = if (comptime containsFieldName(opts.omit_default, name))
            !isDefaultFieldValue(FieldType, attrs, value)
        else if (comptime opts.respect_null_option and @typeInfo(FieldType) == .optional)
            writer.options.emit_null_optional_fields or value != null
        else
            true;
        if (emit) {
            try writer.objectField(name);
            try writer.write(value);
        }
    }
    try writer.endObject();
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

test "writeJsonObject omits defaults, slices, and skipped fields while preserving order" {
    const Mode = enum { alpha, beta };
    const Sample = struct {
        opt: ?u16 = null,
        items: []const u16 = &.{},
        flag: bool = false,
        enabled: bool = true,
        threshold: u16 = 2,
        mode: Mode = .alpha,
        counts: [4]u16 = @splat(0),
        internal: u8 = 7,
        legacy_flag: ?bool = null,
        id: []const u8,

        pub const jsonStringify = JsonObject(@This(), .{
            .fields = &.{ "id", "opt", "items", "flag", "enabled", "threshold", "mode", "counts", "internal", "legacy_flag" },
            .omit_default = &.{ "opt", "items", "flag", "enabled", "threshold", "mode", "counts" },
            .skip = &.{"internal"},
            .respect_null_option = true,
        }).write;
    };
    const allocator = std.testing.allocator;
    {
        var projection: Projection = .{ .out = undefined };
        _ = &projection;
        var aw: std.Io.Writer.Allocating = .init(allocator);
        defer aw.deinit();
        projection.out = &aw.writer;
        projection.options.emit_null_optional_fields = false;
        try projection.write(Sample{ .id = "hero" });
        try std.testing.expectEqualStrings("{\"id\":\"hero\"}", aw.written());
    }
    {
        var aw: std.Io.Writer.Allocating = .init(allocator);
        defer aw.deinit();
        var projection: Projection = .{ .out = &aw.writer };
        try projection.write(Sample{ .id = "hero" });
        try std.testing.expectEqualStrings("{\"id\":\"hero\",\"legacy_flag\":null}", aw.written());
    }
    {
        var aw: std.Io.Writer.Allocating = .init(allocator);
        defer aw.deinit();
        var projection: Projection = .{ .out = &aw.writer };
        try projection.write(Sample{
            .id = "hero",
            .opt = 9,
            .items = &.{1},
            .flag = true,
            .enabled = false,
            .threshold = 4,
            .mode = .beta,
            .counts = .{ 0, 1, 0, 0 },
            .internal = 99,
            .legacy_flag = false,
        });
        try std.testing.expectEqualStrings(
            "{\"id\":\"hero\",\"opt\":9,\"items\":[1],\"flag\":true,\"enabled\":false,\"threshold\":4,\"mode\":\"beta\",\"counts\":[0,1,0,0],\"legacy_flag\":false}",
            aw.written(),
        );
    }
}
