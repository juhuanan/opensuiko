//! Minimal untyped wire value tree, JSON parser, and reflective value -> T
//! conversion for historical content documents.
//!
//! The player accepts native ZON only. Tool and fixture roots also read the
//! historical JSON documents produced by the extraction pipeline; this module
//! keeps that compatibility path inside the runtime without the standard
//! library JSON dependency. The observable behavior (accepted documents,
//! defaults, unknown-field handling and error classes) follows the retired
//! standard-library JSON value parser.
const std = @import("std");

pub const ParseOptions = struct {
    ignore_unknown_fields: bool = false,
    /// Accepted for call-site compatibility with the retired parser options.
    /// The value tree is always allocated in the caller's arena.
    allocate: enum { alloc_always, alloc_if_needed } = .alloc_always,
    max_value_len: ?usize = null,
};

pub const ObjectMap = std.StringArrayHashMapUnmanaged(Value);
pub const Array = std.ArrayList(Value);

/// Untyped wire value. The layout mirrors the historical standard-library
/// JSON value so existing evidence readers keep working unchanged.
pub const Value = union(enum) {
    null,
    bool: bool,
    integer: i64,
    float: f64,
    number_string: []const u8,
    string: []const u8,
    array: Array,
    object: ObjectMap,

    pub fn parseFromNumberSlice(text: []const u8) Value {
        if (!isNumberFormattedLikeAnInteger(text)) {
            const number = std.fmt.parseFloat(f64, text) catch return Value{ .number_string = text };
            if (std.math.isFinite(number)) return Value{ .float = number };
            return Value{ .number_string = text };
        }
        const integer = std.fmt.parseInt(i64, text, 10) catch return Value{ .number_string = text };
        return Value{ .integer = integer };
    }
};

fn isNumberFormattedLikeAnInteger(text: []const u8) bool {
    for (text) |byte| switch (byte) {
        '.', 'e', 'E' => return false,
        else => {},
    };
    return true;
}

pub const ParseError = error{ OutOfMemory, UnexpectedEndOfInput, SyntaxError };

/// Errors a standard-library JSON scanner may report while reading one value.
pub const ScannerReadError = error{ OutOfMemory, UnexpectedEndOfInput, SyntaxError, ValueTooLong, BufferUnderrun };

const JsonParser = struct {
    arena: std.mem.Allocator,
    bytes: []const u8,
    pos: usize = 0,
    depth: usize = 0,

    fn parseValue(self: *JsonParser) ParseError!Value {
        self.skipWhitespace();
        if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
        if (self.depth > 256) return error.SyntaxError;
        return switch (self.bytes[self.pos]) {
            '{' => self.parseObject(),
            '[' => self.parseArray(),
            '"' => .{ .string = try self.parseString() },
            't' => blk: {
                try self.expectLiteral("true");
                break :blk .{ .bool = true };
            },
            'f' => blk: {
                try self.expectLiteral("false");
                break :blk .{ .bool = false };
            },
            'n' => blk: {
                try self.expectLiteral("null");
                break :blk .null;
            },
            '-', '0'...'9' => self.parseNumber(),
            else => error.SyntaxError,
        };
    }

    fn parseObject(self: *JsonParser) ParseError!Value {
        self.pos += 1;
        self.depth += 1;
        defer self.depth -= 1;
        var object: ObjectMap = .empty;
        self.skipWhitespace();
        if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
        if (self.bytes[self.pos] == '}') {
            self.pos += 1;
            return .{ .object = object };
        }
        while (true) {
            self.skipWhitespace();
            if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
            if (self.bytes[self.pos] != '"') return error.SyntaxError;
            const key = try self.parseString();
            self.skipWhitespace();
            if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
            if (self.bytes[self.pos] != ':') return error.SyntaxError;
            self.pos += 1;
            const value = try self.parseValue();
            const entry = try object.getOrPut(self.arena, key);
            entry.value_ptr.* = value;
            self.skipWhitespace();
            if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
            switch (self.bytes[self.pos]) {
                ',' => self.pos += 1,
                '}' => {
                    self.pos += 1;
                    return .{ .object = object };
                },
                else => return error.SyntaxError,
            }
        }
    }

    fn parseArray(self: *JsonParser) ParseError!Value {
        self.pos += 1;
        self.depth += 1;
        defer self.depth -= 1;
        var array: Array = .empty;
        self.skipWhitespace();
        if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
        if (self.bytes[self.pos] == ']') {
            self.pos += 1;
            return .{ .array = array };
        }
        while (true) {
            try array.append(self.arena, try self.parseValue());
            self.skipWhitespace();
            if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
            switch (self.bytes[self.pos]) {
                ',' => self.pos += 1,
                ']' => {
                    self.pos += 1;
                    return .{ .array = array };
                },
                else => return error.SyntaxError,
            }
        }
    }

    fn parseString(self: *JsonParser) ParseError![]const u8 {
        self.pos += 1;
        var decoded: std.ArrayList(u8) = .empty;
        var start = self.pos;
        while (true) {
            if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
            const byte = self.bytes[self.pos];
            switch (byte) {
                '"' => {
                    try decoded.appendSlice(self.arena, self.bytes[start..self.pos]);
                    self.pos += 1;
                    const text = decoded.items;
                    if (!std.unicode.utf8ValidateSlice(text)) return error.SyntaxError;
                    return text;
                },
                '\\' => {
                    try decoded.appendSlice(self.arena, self.bytes[start..self.pos]);
                    self.pos += 1;
                    if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
                    const escape = self.bytes[self.pos];
                    self.pos += 1;
                    switch (escape) {
                        '"' => try decoded.append(self.arena, '"'),
                        '\\' => try decoded.append(self.arena, '\\'),
                        '/' => try decoded.append(self.arena, '/'),
                        'b' => try decoded.append(self.arena, 8),
                        'f' => try decoded.append(self.arena, 12),
                        'n' => try decoded.append(self.arena, '\n'),
                        'r' => try decoded.append(self.arena, '\r'),
                        't' => try decoded.append(self.arena, '\t'),
                        'u' => try decodeUnicodeEscape(self, &decoded),
                        else => return error.SyntaxError,
                    }
                    start = self.pos;
                },
                0...0x1f => return error.SyntaxError,
                else => self.pos += 1,
            }
        }
    }

    fn decodeUnicodeEscape(self: *JsonParser, decoded: *std.ArrayList(u8)) ParseError!void {
        var code_unit = try self.parseHexCodeUnit();
        if (code_unit >= 0xd800 and code_unit <= 0xdbff) {
            // A high surrogate must be followed by a low surrogate in \u form.
            if (self.pos + 1 >= self.bytes.len or self.bytes[self.pos] != '\\' or self.bytes[self.pos + 1] != 'u')
                return error.SyntaxError;
            self.pos += 2;
            const low = try self.parseHexCodeUnit();
            if (low < 0xdc00 or low > 0xdfff) return error.SyntaxError;
            code_unit = 0x10000 + ((code_unit - 0xd800) << 10) + (low - 0xdc00);
        } else if (code_unit >= 0xdc00 and code_unit <= 0xdfff) {
            return error.SyntaxError;
        }
        var buffer: [4]u8 = undefined;
        const encoded = std.unicode.utf8Encode(code_unit, &buffer) catch return error.SyntaxError;
        try decoded.appendSlice(self.arena, buffer[0..encoded]);
    }

    fn parseHexCodeUnit(self: *JsonParser) ParseError!u21 {
        if (self.pos + 4 > self.bytes.len) return error.UnexpectedEndOfInput;
        var code_unit: u21 = 0;
        for (self.bytes[self.pos..][0..4]) |byte| {
            const digit = std.fmt.charToDigit(byte, 16) catch return error.SyntaxError;
            code_unit = code_unit * 16 + digit;
        }
        self.pos += 4;
        return code_unit;
    }

    fn parseNumber(self: *JsonParser) ParseError!Value {
        const start = self.pos;
        if (self.pos < self.bytes.len and self.bytes[self.pos] == '-') self.pos += 1;
        if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
        switch (self.bytes[self.pos]) {
            '0' => self.pos += 1,
            '1'...'9' => {
                while (self.pos < self.bytes.len and self.bytes[self.pos] >= '0' and self.bytes[self.pos] <= '9') self.pos += 1;
            },
            else => return error.SyntaxError,
        }
        if (self.pos < self.bytes.len and self.bytes[self.pos] == '.') {
            self.pos += 1;
            if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
            if (self.bytes[self.pos] < '0' or self.bytes[self.pos] > '9') return error.SyntaxError;
            while (self.pos < self.bytes.len and self.bytes[self.pos] >= '0' and self.bytes[self.pos] <= '9') self.pos += 1;
        }
        if (self.pos < self.bytes.len and (self.bytes[self.pos] == 'e' or self.bytes[self.pos] == 'E')) {
            self.pos += 1;
            if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
            if (self.bytes[self.pos] == '+' or self.bytes[self.pos] == '-') self.pos += 1;
            if (self.pos == self.bytes.len) return error.UnexpectedEndOfInput;
            if (self.bytes[self.pos] < '0' or self.bytes[self.pos] > '9') return error.SyntaxError;
            while (self.pos < self.bytes.len and self.bytes[self.pos] >= '0' and self.bytes[self.pos] <= '9') self.pos += 1;
        }
        return Value.parseFromNumberSlice(self.bytes[start..self.pos]);
    }

    fn expectLiteral(self: *JsonParser, literal: []const u8) ParseError!void {
        if (self.pos + literal.len > self.bytes.len) return error.UnexpectedEndOfInput;
        if (!std.mem.eql(u8, self.bytes[self.pos..][0..literal.len], literal)) return error.SyntaxError;
        self.pos += literal.len;
    }

    fn skipWhitespace(self: *JsonParser) void {
        while (self.pos < self.bytes.len) : (self.pos += 1) {
            switch (self.bytes[self.pos]) {
                ' ', '\t', '\r', '\n' => {},
                else => return,
            }
        }
    }
};

/// Parse a JSON document into the untyped value tree. All allocations come
/// from `arena`; the returned tree is immutable for the caller's purposes.
pub fn parseJson(arena: std.mem.Allocator, bytes: []const u8) ParseError!Value {
    var parser: JsonParser = .{ .arena = arena, .bytes = bytes };
    const value = try parser.parseValue();
    parser.skipWhitespace();
    if (parser.pos != parser.bytes.len) return error.SyntaxError;
    return value;
}

/// Convert any compatible untyped value tree (the runtime's own or a
/// standard-library JSON value) into the runtime tree. Tool and fixture roots
/// that still parse historical JSON themselves pass their tree here.
pub fn valueFromAny(arena: std.mem.Allocator, source: anytype) ConvertError!Value {
    return switch (source) {
        .null => .null,
        .bool => |value| .{ .bool = value },
        .integer => |value| .{ .integer = value },
        .float => |value| .{ .float = value },
        .number_string => |text| .{ .number_string = try arena.dupe(u8, text) },
        .string => |text| .{ .string = try arena.dupe(u8, text) },
        .array => |array| blk: {
            var out: Array = .empty;
            for (array.items) |item| try out.append(arena, try valueFromAny(arena, item));
            break :blk .{ .array = out };
        },
        .object => |object| blk: {
            var out: ObjectMap = .empty;
            var iterator = object.iterator();
            while (iterator.next()) |entry| {
                const slot = try out.getOrPut(arena, try arena.dupe(u8, entry.key_ptr.*));
                slot.value_ptr.* = try valueFromAny(arena, entry.value_ptr.*);
            }
            break :blk .{ .object = out };
        },
    };
}

/// Read one complete JSON value from a standard-library scanner into the
/// runtime tree. This is the streaming compatibility path for tool and fixture
/// roots that parse historical JSON themselves.
pub fn readScannerValue(allocator: std.mem.Allocator, scanner: anytype, options: anytype) ScannerReadError!Value {
    const token = try scanner.nextAllocMax(allocator, .alloc_always, options.max_value_len.?);
    switch (token) {
        .null => return .null,
        .true => return .{ .bool = true },
        .false => return .{ .bool = false },
        .number => |text| return Value.parseFromNumberSlice(text),
        .allocated_number => |text| return Value.parseFromNumberSlice(text),
        .string => |text| return .{ .string = try allocator.dupe(u8, text) },
        .allocated_string => |text| return .{ .string = try allocator.dupe(u8, text) },
        .partial_string => |text| {
            var decoded: std.ArrayList(u8) = .empty;
            try decoded.appendSlice(allocator, text);
            return .{ .string = try readScannerStringRest(allocator, scanner, options, &decoded) };
        },
        .partial_string_escaped_1 => |escaped| {
            var decoded: std.ArrayList(u8) = .empty;
            try decoded.appendSlice(allocator, &escaped);
            return .{ .string = try readScannerStringRest(allocator, scanner, options, &decoded) };
        },
        .partial_string_escaped_2 => |escaped| {
            var decoded: std.ArrayList(u8) = .empty;
            try decoded.appendSlice(allocator, &escaped);
            return .{ .string = try readScannerStringRest(allocator, scanner, options, &decoded) };
        },
        .partial_string_escaped_3 => |escaped| {
            var decoded: std.ArrayList(u8) = .empty;
            try decoded.appendSlice(allocator, &escaped);
            return .{ .string = try readScannerStringRest(allocator, scanner, options, &decoded) };
        },
        .partial_string_escaped_4 => |escaped| {
            var decoded: std.ArrayList(u8) = .empty;
            try decoded.appendSlice(allocator, &escaped);
            return .{ .string = try readScannerStringRest(allocator, scanner, options, &decoded) };
        },
        .array_begin => {
            var array: Array = .empty;
            while (true) {
                switch (try scanner.peekNextTokenType()) {
                    .array_end => {
                        _ = try scanner.next();
                        return .{ .array = array };
                    },
                    else => {},
                }
                try array.append(allocator, try readScannerValue(allocator, scanner, options));
            }
        },
        .object_begin => {
            var object: ObjectMap = .empty;
            while (true) {
                const key_token = try scanner.nextAllocMax(allocator, .alloc_always, options.max_value_len.?);
                const key = switch (key_token) {
                    .object_end => return .{ .object = object },
                    .string => |text| text,
                    .allocated_string => |text| text,
                    else => return error.SyntaxError,
                };
                const slot = try object.getOrPut(allocator, try allocator.dupe(u8, key));
                slot.value_ptr.* = try readScannerValue(allocator, scanner, options);
            }
        },
        else => return error.SyntaxError,
    }
}

fn readScannerStringRest(allocator: std.mem.Allocator, scanner: anytype, options: anytype, decoded: *std.ArrayList(u8)) ScannerReadError![]const u8 {
    while (true) {
        const token = try scanner.nextAllocMax(allocator, .alloc_always, options.max_value_len.?);
        switch (token) {
            .string => |text| {
                try decoded.appendSlice(allocator, text);
                return decoded.items;
            },
            .allocated_string => |text| {
                try decoded.appendSlice(allocator, text);
                return decoded.items;
            },
            .partial_string => |text| try decoded.appendSlice(allocator, text),
            .partial_string_escaped_1 => |escaped| try decoded.appendSlice(allocator, &escaped),
            .partial_string_escaped_2 => |escaped| try decoded.appendSlice(allocator, &escaped),
            .partial_string_escaped_3 => |escaped| try decoded.appendSlice(allocator, &escaped),
            .partial_string_escaped_4 => |escaped| try decoded.appendSlice(allocator, &escaped),
            else => return error.SyntaxError,
        }
    }
}

pub const ConvertError = error{
    OutOfMemory,
    UnexpectedToken,
    InvalidNumber,
    Overflow,
    InvalidEnumTag,
    DuplicateField,
    UnknownField,
    MissingField,
    LengthMismatch,
    InvalidCharacter,
};

/// Convert an untyped wire value into a typed runtime value. Types may declare
/// `pub fn wireParse(arena, source, options) !T` to take over conversion; the
/// hook can call back into `fromValue` for nested values.
pub fn fromValue(comptime T: type, arena: std.mem.Allocator, source: Value, options: ParseOptions) ConvertError!T {
    if (T == Value) return source;
    switch (@typeInfo(T)) {
        .bool => return switch (source) {
            .bool => |value| value,
            else => error.UnexpectedToken,
        },
        .float => return switch (source) {
            .float => |value| @as(T, @floatCast(value)),
            .integer => |value| @as(T, @floatFromInt(value)),
            .number_string, .string => |text| std.fmt.parseFloat(T, text),
            else => error.UnexpectedToken,
        },
        .int => return switch (source) {
            .float => |value| blk: {
                if (@round(value) != value) return error.InvalidNumber;
                if (value > @as(f64, @floatFromInt(std.math.maxInt(T)))) return error.Overflow;
                if (value < @as(f64, @floatFromInt(std.math.minInt(T)))) return error.Overflow;
                break :blk @intFromFloat(value);
            },
            .integer => |value| blk: {
                if (value > std.math.maxInt(T)) return error.Overflow;
                if (value < std.math.minInt(T)) return error.Overflow;
                break :blk @intCast(value);
            },
            .number_string, .string => |text| sliceToInt(T, text),
            else => error.UnexpectedToken,
        },
        .optional => |info| return switch (source) {
            .null => null,
            else => try fromValue(info.child, arena, source, options),
        },
        .@"enum" => {
            if (comptime @hasDecl(T, "wireParse")) return T.wireParse(arena, source, options);
            return switch (source) {
                .float => error.InvalidEnumTag,
                .integer => |value| std.enums.fromInt(T, value) orelse return error.InvalidEnumTag,
                .number_string, .string => |text| sliceToEnum(T, text),
                else => error.UnexpectedToken,
            };
        },
        .@"union" => |info| {
            if (comptime @hasDecl(T, "wireParse")) return T.wireParse(arena, source, options);
            if (info.tag_type == null) @compileError("Unable to parse into untagged union '" ++ @typeName(T) ++ "'");
            if (source != .object) return error.UnexpectedToken;
            if (source.object.count() != 1) return error.UnexpectedToken;
            var iterator = source.object.iterator();
            const entry = iterator.next().?;
            inline for (info.field_names, info.field_types) |field_name, Field| {
                if (std.mem.eql(u8, field_name, entry.key_ptr.*)) {
                    if (Field == void) {
                        if (entry.value_ptr.* != .object or entry.value_ptr.*.object.count() != 0) return error.UnexpectedToken;
                        return @unionInit(T, field_name, {});
                    }
                    return @unionInit(T, field_name, try fromValue(Field, arena, entry.value_ptr.*, options));
                }
            }
            return error.UnknownField;
        },
        .@"struct" => |info| {
            if (info.is_tuple) {
                if (source != .array) return error.UnexpectedToken;
                if (source.array.items.len != info.field_names.len) return error.UnexpectedToken;
                var result: T = undefined;
                inline for (0..info.field_names.len, source.array.items) |index, item| {
                    result[index] = try fromValue(info.field_types[index], arena, item, options);
                }
                return result;
            }
            if (comptime @hasDecl(T, "wireParse")) return T.wireParse(arena, source, options);
            if (source != .object) return error.UnexpectedToken;
            var result: T = undefined;
            var fields_seen: [info.field_names.len]bool = @splat(false);
            var iterator = source.object.iterator();
            while (iterator.next()) |entry| {
                const field_name = entry.key_ptr.*;
                var matched = false;
                inline for (info.field_names, info.field_types, 0..) |name, Field, index| {
                    if (std.mem.eql(u8, name, field_name)) {
                        if (fields_seen[index]) return error.DuplicateField;
                        @field(result, name) = try fromValue(Field, arena, entry.value_ptr.*, options);
                        fields_seen[index] = true;
                        matched = true;
                    }
                }
                if (!matched and !options.ignore_unknown_fields) return error.UnknownField;
            }
            inline for (info.field_names, info.field_types, info.field_attrs, 0..) |name, Field, attrs, index| {
                if (!fields_seen[index]) {
                    if (attrs.defaultValue(Field)) |default| {
                        @field(result, name) = default;
                    } else return error.MissingField;
                }
            }
            return result;
        },
        .array => |info| return switch (source) {
            .array => |array| blk: {
                if (array.items.len != info.len) return error.LengthMismatch;
                var result: T = undefined;
                for (array.items, 0..) |item, index| result[index] = try fromValue(info.child, arena, item, options);
                break :blk result;
            },
            .string => |text| blk: {
                if (info.child != u8) return error.UnexpectedToken;
                if (text.len != info.len) return error.LengthMismatch;
                var result: T = undefined;
                @memcpy(&result, text);
                break :blk result;
            },
            else => error.UnexpectedToken,
        },
        .vector => |info| return switch (source) {
            .array => |array| blk: {
                if (array.items.len != info.len) return error.LengthMismatch;
                var result: T = undefined;
                for (array.items, 0..) |item, index| result[index] = try fromValue(info.child, arena, item, options);
                break :blk result;
            },
            else => error.UnexpectedToken,
        },
        .pointer => |info| switch (info.size) {
            .one => {
                const result = try arena.create(info.child);
                result.* = try fromValue(info.child, arena, source, options);
                return result;
            },
            .slice => return switch (source) {
                .array => |array| blk: {
                    const result = if (info.sentinel()) |sentinel|
                        try arena.allocSentinel(info.child, array.items.len, sentinel)
                    else
                        try arena.alloc(info.child, array.items.len);
                    for (array.items, result) |item, *destination| destination.* = try fromValue(info.child, arena, item, options);
                    break :blk result;
                },
                .string => |text| blk: {
                    if (info.child != u8) return error.UnexpectedToken;
                    const result = if (info.sentinel()) |sentinel|
                        try arena.allocSentinel(u8, text.len, sentinel)
                    else
                        try arena.alloc(u8, text.len);
                    @memcpy(result[0..text.len], text);
                    break :blk result;
                },
                else => error.UnexpectedToken,
            },
            else => @compileError("Unable to parse into type '" ++ @typeName(T) ++ "'"),
        },
        else => @compileError("Unable to parse into type '" ++ @typeName(T) ++ "'"),
    }
}

fn sliceToInt(comptime T: type, text: []const u8) ConvertError!T {
    if (isNumberFormattedLikeAnInteger(text)) return std.fmt.parseInt(T, text, 10);
    const number = try std.fmt.parseFloat(f128, text);
    if (@round(number) != number) return error.InvalidNumber;
    if (number > @as(f128, @floatFromInt(std.math.maxInt(T)))) return error.Overflow;
    if (number < @as(f128, @floatFromInt(std.math.minInt(T)))) return error.Overflow;
    return @as(T, @intCast(@as(i128, @intFromFloat(number))));
}

fn sliceToEnum(comptime T: type, text: []const u8) ConvertError!T {
    if (std.meta.stringToEnum(T, text)) |value| return value;
    if (!isNumberFormattedLikeAnInteger(text)) return error.InvalidEnumTag;
    const number = std.fmt.parseInt(@typeInfo(T).@"enum".tag_type, text, 10) catch return error.InvalidEnumTag;
    return std.enums.fromInt(T, number) orelse return error.InvalidEnumTag;
}

test "JSON parser preserves the historical value classes" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const value = try parseJson(arena.allocator(), " {\"a\":1,\"b\":-2.5,\"c\":true,\"d\":null,\"e\":[1,\"x\"],\"f\":{}} ");
    try std.testing.expectEqual(@as(i64, 1), value.object.get("a").?.integer);
    try std.testing.expectEqual(@as(f64, -2.5), value.object.get("b").?.float);
    try std.testing.expect(value.object.get("c").?.bool);
    try std.testing.expectEqual(std.meta.Tag(Value).null, std.meta.activeTag(value.object.get("d").?));
    try std.testing.expectEqual(@as(usize, 2), value.object.get("e").?.array.items.len);
    try std.testing.expectEqual(@as(usize, 0), value.object.get("f").?.object.count());
}

test "JSON parser reports malformed and truncated documents" {
    try std.testing.expectError(error.UnexpectedEndOfInput, parseJson(std.testing.allocator, "{"));
    try std.testing.expectError(error.UnexpectedEndOfInput, parseJson(std.testing.allocator, "{\"a\":"));
    try std.testing.expectError(error.SyntaxError, parseJson(std.testing.allocator, "{not json"));
    try std.testing.expectError(error.SyntaxError, parseJson(std.testing.allocator, "[1,]"));
    try std.testing.expectError(error.SyntaxError, parseJson(std.testing.allocator, "1 2"));
}

test "fromValue converts typed documents with defaults and unknown fields" {
    const Doc = struct {
        schema: []const u8,
        count: u32 = 7,
        tags: []const []const u8 = &.{},
        maybe: ?i64 = null,
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const source = try parseJson(allocator, "{\"schema\":\"test/1\",\"tags\":[\"a\",\"b\"],\"count\":3}");
    const doc = try fromValue(Doc, allocator, source, .{});
    try std.testing.expectEqualStrings("test/1", doc.schema);
    try std.testing.expectEqual(@as(u32, 3), doc.count);
    try std.testing.expectEqual(@as(usize, 2), doc.tags.len);
    try std.testing.expectEqual(@as(?i64, null), doc.maybe);
    try std.testing.expectError(error.UnknownField, fromValue(Doc, allocator, try parseJson(allocator, "{\"schema\":\"s\",\"extra\":1}"), .{}));
    try std.testing.expectEqual(@as(u32, 7), (try fromValue(Doc, allocator, try parseJson(allocator, "{\"schema\":\"s\",\"extra\":1}"), .{ .ignore_unknown_fields = true })).count);
    try std.testing.expectError(error.MissingField, fromValue(Doc, allocator, try parseJson(allocator, "{\"count\":1}"), .{}));
}
