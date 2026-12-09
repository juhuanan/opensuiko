//! Read open-ended evidence fields and string-tagged enums in ZON data contracts.
//!
//! Native content parses directly through `std.zon`. Contracts that still carry
//! open-ended `Value` fields or string-tagged enum literals parse the ZON AST
//! into an untyped `Value` tree and convert it into typed runtime structs.
const std = @import("std");
const Zoir = std.zig.Zoir;

pub const Array = std.ArrayList(Value);
pub const ObjectMap = std.StringArrayHashMapUnmanaged(Value);

pub const Value = union(enum) {
    null,
    bool: bool,
    integer: i64,
    float: f64,
    number_string: []const u8,
    string: []const u8,
    array: Array,
    object: ObjectMap,
};

pub const ParseOptions = struct {
    allocate: enum { alloc_if_needed, alloc_always } = .alloc_if_needed,
    ignore_unknown_fields: bool = false,
};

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

/// An untyped empty literal represents an empty list (or empty struct when
/// converted to a struct type). Named fields identify records.
fn nodeToValue(arena: std.mem.Allocator, tree: *const Zoir, index: Zoir.Node.Index, depth: usize) !Value {
    if (depth > 256) return error.DocumentTooDeep;
    return switch (index.get(tree)) {
        .null => .null,
        .true => .{ .bool = true },
        .false => .{ .bool = false },
        .pos_inf => .{ .float = std.math.inf(f64) },
        .neg_inf => .{ .float = -std.math.inf(f64) },
        .nan => .{ .float = std.math.nan(f64) },
        .int_literal => |number| switch (number) {
            .small => |n| .{ .integer = n },
            .big => |n| if (n.toInt(i64)) |i| .{ .integer = i } else |_| .{ .number_string = try n.toStringAlloc(arena, 10, .lower) },
        },
        .float_literal => |n| .{ .float = @floatCast(n) },
        .string_literal => |s| .{ .string = try arena.dupe(u8, s) },
        .enum_literal => |tag| .{ .string = try arena.dupe(u8, tag.get(tree)) },
        .empty_literal => .{ .array = .empty },
        .array_literal => |items| blk: {
            var array: Array = .empty;
            try array.ensureTotalCapacity(arena, items.len);
            for (0..items.len) |i| array.appendAssumeCapacity(try nodeToValue(arena, tree, items.at(@intCast(i)), depth + 1));
            break :blk .{ .array = array };
        },
        .struct_literal => |fields| blk: {
            var object: ObjectMap = .empty;
            for (fields.names, 0..) |name, i| {
                const entry = try object.getOrPut(arena, try arena.dupe(u8, name.get(tree)));
                if (entry.found_existing) return error.DuplicateField;
                entry.value_ptr.* = try nodeToValue(arena, tree, fields.vals.at(@intCast(i)), depth + 1);
            }
            break :blk .{ .object = object };
        },
        else => error.UnsupportedDocumentLiteral,
    };
}

pub fn parseValue(arena: std.mem.Allocator, scratch_allocator: std.mem.Allocator, bytes: []const u8) !Value {
    const source = std.mem.trimStart(u8, bytes, " \t\r\n");
    if (source.len == 0) return error.EmptyWireDocument;
    var temporary = std.heap.ArenaAllocator.init(scratch_allocator);
    defer temporary.deinit();
    const scratch = temporary.allocator();
    const ast = try std.zig.Ast.parse(scratch, try scratch.dupeSentinel(u8, source, 0), .{ .mode = .zon });
    if (ast.errors.len != 0) return error.ParseZon;
    const tree = try std.zig.ZonGen.generate(scratch, ast, .{});
    if (tree.hasCompileErrors()) return error.ParseZon;
    return nodeToValue(arena, &tree, .root, 0);
}

pub fn fromValue(comptime T: type, arena: std.mem.Allocator, source: Value, options: ParseOptions) ConvertError!T {
    if (T == Value) return source;
    switch (@typeInfo(T)) {
        .bool => return switch (source) {
            .bool => |v| v,
            else => error.UnexpectedToken,
        },
        .float => return switch (source) {
            .float => |v| @as(T, @floatCast(v)),
            .integer => |v| @as(T, @floatFromInt(v)),
            .number_string, .string => |text| std.fmt.parseFloat(T, text),
            else => error.UnexpectedToken,
        },
        .int => return switch (source) {
            .float => |v| blk: {
                if (@round(v) != v) return error.InvalidNumber;
                if (v > @as(f64, @floatFromInt(std.math.maxInt(T)))) return error.Overflow;
                if (v < @as(f64, @floatFromInt(std.math.minInt(T)))) return error.Overflow;
                break :blk @intFromFloat(v);
            },
            .integer => |v| blk: {
                if (v > std.math.maxInt(T)) return error.Overflow;
                if (v < std.math.minInt(T)) return error.Overflow;
                break :blk @intCast(v);
            },
            .number_string, .string => |text| sliceToInt(T, text),
            else => error.UnexpectedToken,
        },
        .optional => |info| return switch (source) {
            .null => null,
            else => try fromValue(info.child, arena, source, options),
        },
        .@"enum" => return switch (source) {
            .float => error.InvalidEnumTag,
            .integer => |v| std.enums.fromInt(T, v) orelse return error.InvalidEnumTag,
            .number_string, .string => |text| sliceToEnum(T, text),
            else => error.UnexpectedToken,
        },
        .@"union" => |info| {
            if (info.tag_type == null) @compileError("Unable to parse into untagged union '" ++ @typeName(T) ++ "'");
            if (source == .string) {
                inline for (info.field_names, info.field_types) |field_name, Field| {
                    if (Field == void and std.mem.eql(u8, field_name, source.string)) {
                        return @unionInit(T, field_name, {});
                    }
                }
                return error.UnknownField;
            }
            if (source != .object or source.object.count() != 1) return error.UnexpectedToken;
            var iterator = source.object.iterator();
            const entry = iterator.next().?;
            inline for (info.field_names, info.field_types) |field_name, Field| {
                if (std.mem.eql(u8, field_name, entry.key_ptr.*)) {
                    if (Field == void) {
                        const empty = (entry.value_ptr.* == .object and entry.value_ptr.*.object.count() == 0) or
                            (entry.value_ptr.* == .array and entry.value_ptr.*.array.items.len == 0);
                        if (!empty) return error.UnexpectedToken;
                        return @unionInit(T, field_name, {});
                    }
                    return @unionInit(T, field_name, try fromValue(Field, arena, entry.value_ptr.*, options));
                }
            }
            return error.UnknownField;
        },
        .@"struct" => |info| {
            if (info.is_tuple) {
                if (source != .array or source.array.items.len != info.field_names.len) return error.UnexpectedToken;
                var result: T = undefined;
                inline for (0..info.field_names.len, source.array.items) |index, item| {
                    result[index] = try fromValue(info.field_types[index], arena, item, options);
                }
                return result;
            }
            if (comptime @hasDecl(T, "wireParse")) return T.wireParse(arena, source, options);
            var result: T = undefined;
            var fields_seen: [info.field_names.len]bool = @splat(false);
            if (source == .object) {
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
            } else if (!(source == .array and source.array.items.len == 0)) {
                return error.UnexpectedToken;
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

fn isNumberFormattedLikeAnInteger(text: []const u8) bool {
    if (text.len == 0) return false;
    var index: usize = if (text[0] == '-') 1 else 0;
    if (index == text.len) return false;
    while (index < text.len) : (index += 1) {
        if (!std.ascii.isDigit(text[index])) return false;
    }
    return true;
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
    if (std.meta.stringToEnum(T, text)) |v| return v;
    if (!isNumberFormattedLikeAnInteger(text)) return error.InvalidEnumTag;
    const number = std.fmt.parseInt(@typeInfo(T).@"enum".tag_type, text, 10) catch return error.InvalidEnumTag;
    return std.enums.fromInt(T, number) orelse return error.InvalidEnumTag;
}

pub fn parseLeaky(comptime T: type, arena: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !T {
    return fromValue(T, arena, try parseValue(arena, arena, bytes), options);
}

pub fn parse(comptime T: type, gpa: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !@import("zon_load.zig").Parsed(T) {
    const arena = try gpa.create(std.heap.ArenaAllocator);
    arena.* = .init(gpa);
    errdefer {
        arena.deinit();
        gpa.destroy(arena);
    }
    return .{ .arena = arena, .value = try fromValue(T, arena.allocator(), try parseValue(arena.allocator(), gpa, bytes), options) };
}

test "document parser accepts string-tagged enums and open evidence values in ZON" {
    const Doc = struct {
        kind: enum { room, world },
        evidence: Value = .null,
    };
    const allocator = std.testing.allocator;
    const zon = try parse(Doc, allocator, ".{ .kind = \"world\", .evidence = .{ .note = \"x\", .count = 2 } }", .{});
    defer zon.deinit();
    try std.testing.expectEqual(@as(@FieldType(Doc, "kind"), .world), zon.value.kind);
    try std.testing.expectEqualStrings("x", zon.value.evidence.object.get("note").?.string);
    try std.testing.expectEqual(@as(i64, 2), zon.value.evidence.object.get("count").?.integer);
    try std.testing.expectError(error.ParseZon, parse(Doc, allocator, "{\"kind\":\"room\"}", .{}));
}
