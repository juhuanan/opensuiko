//! Shared ZON serialization and runtime loading helpers.
const std = @import("std");
pub const document = @import("zon_document.zig");
const root = @import("root");

pub fn Parsed(comptime T: type) type {
    return struct {
        arena: *std.heap.ArenaAllocator,
        value: T,

        pub fn deinit(self: @This()) void {
            const allocator = self.arena.child_allocator;
            self.arena.deinit();
            allocator.destroy(self.arena);
        }
    };
}

pub const ParseOptions = struct {
    ignore_unknown_fields: bool = false,
    log_errors: bool = false,
};

pub fn parseFromSlice(comptime T: type, allocator: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !Parsed(T) {
    const arena = try allocator.create(std.heap.ArenaAllocator);
    arena.* = .init(allocator);
    errdefer {
        arena.deinit();
        allocator.destroy(arena);
    }
    const value = try parseFromSliceLeakyWithGpa(T, allocator, arena.allocator(), bytes, options);
    return .{ .arena = arena, .value = value };
}

pub fn parseFromSliceLeaky(comptime T: type, arena: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !T {
    return parseFromSliceLeakyWithGpa(T, arena, arena, bytes, options);
}

fn canParseWireType(comptime T: type) bool {
    @setEvalBranchQuota(1_000_000);
    return canParseWireTypeInner(T, &.{}, false);
}

fn canParseWireTypeInner(comptime T: type, comptime visited: []const type, comptime parent_optional: bool) bool {
    return switch (@typeInfo(T)) {
        .bool, .int, .float, .null, .@"enum" => true,
        .noreturn, .void, .type, .undefined, .error_union, .error_set, .@"fn", .frame, .@"anyframe", .@"opaque", .spirv, .comptime_int, .comptime_float, .enum_literal => false,
        .pointer => |p| switch (p.size) {
            .one => canParseWireTypeInner(p.child, visited, parent_optional),
            .slice => canParseWireTypeInner(p.child, visited, false),
            .many, .c => false,
        },
        .optional => |o| if (parent_optional) false else canParseWireTypeInner(o.child, visited, true),
        .array => |a| canParseWireTypeInner(a.child, visited, false),
        .vector => |v| canParseWireTypeInner(v.child, visited, false),
        .@"struct" => |st| blk: {
            for (visited) |v| if (T == v) break :blk true;
            const next = visited ++ .{T};
            for (st.field_types) |ft| if (!canParseWireTypeInner(ft, next, false)) break :blk false;
            break :blk true;
        },
        .@"union" => |un| blk: {
            for (visited) |v| if (T == v) break :blk true;
            const next = visited ++ .{T};
            for (un.field_types) |ft| if (ft != void and !canParseWireTypeInner(ft, next, false)) break :blk false;
            break :blk true;
        },
    };
}

fn parseFromSliceLeakyWithGpa(comptime T: type, gpa: std.mem.Allocator, arena: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !T {
    if (!comptime canParseWireType(T)) return error.UnsupportedZonType;
    @setEvalBranchQuota(1_000_000);
    const source = try gpa.dupeSentinel(u8, bytes, 0);
    defer gpa.free(source);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    return std.zon.parse.fromSlice(T, .{
        .gpa = gpa,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = options.ignore_unknown_fields,
    }) catch |err| {
        if (err == error.ParseZon and options.log_errors) diagnostics.log("ZON document");
        return err;
    };
}

pub fn stringifyAlloc(allocator: std.mem.Allocator, value: anytype) ![]u8 {
    return stringifyAllocOptions(allocator, value, .{});
}

pub fn stringifyAllocOptions(allocator: std.mem.Allocator, value: anytype, options: std.zon.stringify.SerializeOptions) ![]u8 {
    @setEvalBranchQuota(1_000_000);
    var aw: std.Io.Writer.Allocating = .init(allocator);
    errdefer aw.deinit();
    try std.zon.stringify.serializeArbitraryDepth(value, options, &aw.writer);
    try aw.writer.writeByte('\n');
    return aw.toOwnedSlice();
}

/// Serializes any ZON-compatible value, including fixed byte arrays like `[3]u8`
/// that `std.zon.stringify` misclassifies as strings.
pub fn stringifyExactAlloc(allocator: std.mem.Allocator, value: anytype) ![]u8 {
    @setEvalBranchQuota(1_000_000);
    var aw: std.Io.Writer.Allocating = .init(allocator);
    errdefer aw.deinit();
    try writeZon(&aw.writer, value);
    try aw.writer.writeByte('\n');
    return aw.toOwnedSlice();
}

pub fn writeZon(out: *std.Io.Writer, value: anytype) std.Io.Writer.Error!void {
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .optional => if (value) |payload| try writeZon(out, payload) else try out.writeAll("null"),
        .pointer => |p| switch (p.size) {
            .one => try writeZon(out, value.*),
            .many => {
                if (p.sentinel() == null) @compileError("unsupported ZON pointer " ++ @typeName(T));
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
            else => @compileError("unsupported ZON pointer " ++ @typeName(T)),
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
            inline for (st.field_names, st.field_types, st.field_attrs) |name, Field, attrs| {
                if (Field == void) continue;
                const field_value = @field(value, name);
                const skip = comptime (@typeInfo(Field) == .optional and blk: {
                    if (attrs.defaultValue(Field)) |default| break :blk default == null;
                    break :blk false;
                });
                if (!skip or field_value != null) {
                    if (!first) try out.writeByte(',');
                    first = false;
                    if (!st.is_tuple) try out.print(".{f}=", .{std.zig.fmtId(name)});
                    try writeZon(out, field_value);
                }
            }
            try out.writeByte('}');
        },
        .@"union" => switch (value) {
            inline else => |payload, tag| {
                if (@TypeOf(payload) == void) {
                    try out.print(".{f}", .{std.zig.fmtId(@tagName(tag))});
                } else {
                    try out.print(".{{.{f}=", .{std.zig.fmtId(@tagName(tag))});
                    try writeZon(out, payload);
                    try out.writeByte('}');
                }
            },
        },
        .enum_literal => try out.print(".{f}", .{std.zig.fmtId(@tagName(value))}),
        .@"enum" => try out.print(".{f}", .{std.zig.fmtId(@tagName(value))}),
        .int, .comptime_int => try out.print("{d}", .{value}),
        .float, .comptime_float => try out.print("{}", .{@as(f64, @floatCast(value))}),
        .bool => try out.writeAll(if (value) "true" else "false"),
        .null => try out.writeAll("null"),
        else => @compileError("unsupported ZON value " ++ @typeName(T)),
    }
}

pub fn sha256HexAlloc(allocator: std.mem.Allocator, data: []const u8) ![]const u8 {
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    return allocator.dupe(u8, &hex);
}

pub const WireFormat = enum { zon };

/// Detects that a document begins with a ZON literal (`.`). Non-ZON payloads
/// (including legacy JSON starting with `{` or `[`) are rejected.
pub fn wireFormat(bytes: []const u8) !WireFormat {
    const trimmed = std.mem.trimStart(u8, bytes, " \t\r\n");
    if (trimmed.len == 0) return error.EmptyWireDocument;
    return switch (trimmed[0]) {
        '.' => .zon,
        else => error.InvalidWireDocumentPrefix,
    };
}

pub fn contentFormat(bytes: []const u8) !WireFormat {
    _ = root;
    return wireFormat(bytes);
}

pub fn parseWire(comptime T: type, allocator: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !Parsed(T) {
    return parseWireWithScratch(T, allocator, allocator, bytes, options);
}

pub fn parseWireWithScratch(comptime T: type, allocator: std.mem.Allocator, scratch: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !Parsed(T) {
    _ = try wireFormat(bytes);
    const arena = try allocator.create(std.heap.ArenaAllocator);
    arena.* = .init(allocator);
    errdefer {
        arena.deinit();
        allocator.destroy(arena);
    }
    const value = try parseFromSliceLeakyWithGpa(T, scratch, arena.allocator(), bytes, options);
    return .{ .arena = arena, .value = value };
}

pub fn parseAnyWire(comptime T: type, allocator: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !Parsed(T) {
    return parseWire(T, allocator, bytes, options);
}

pub fn parseWireLeaky(comptime T: type, gpa: std.mem.Allocator, arena: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !T {
    _ = try wireFormat(bytes);
    return parseFromSliceLeakyWithGpa(T, gpa, arena, bytes, options);
}

pub fn parseAnyWireLeaky(comptime T: type, gpa: std.mem.Allocator, arena: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !T {
    return parseWireLeaky(T, gpa, arena, bytes, options);
}

test "parseWire accepts ZON and rejects JSON or malformed prefixes" {
    const Doc = struct { schema: []const u8, values: []const u32, rgb: [3]u8 = .{ 1, 2, 3 } };
    const allocator = std.testing.allocator;
    const zon_doc = try parseWire(Doc, allocator, ".{ .schema = \"test/1\", .values = .{ 1, 2 } }", .{});
    defer zon_doc.deinit();
    try std.testing.expectEqualStrings("test/1", zon_doc.value.schema);
    try std.testing.expectEqualSlices(u32, &.{ 1, 2 }, zon_doc.value.values);

    const encoded = try stringifyExactAlloc(allocator, zon_doc.value);
    defer allocator.free(encoded);
    const roundtrip = try parseFromSlice(Doc, allocator, encoded, .{});
    defer roundtrip.deinit();
    try std.testing.expectEqualDeep(zon_doc.value, roundtrip.value);

    try std.testing.expectError(error.InvalidWireDocumentPrefix, parseWire(Doc, allocator, "{\"schema\":\"test/1\",\"values\":[3,4]}", .{}));
    try std.testing.expectError(error.EmptyWireDocument, parseWire(Doc, allocator, "  \n", .{}));
    try std.testing.expectError(error.InvalidWireDocumentPrefix, parseWire(Doc, allocator, "schema", .{}));
}
