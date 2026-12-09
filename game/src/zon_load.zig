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
    log_errors: bool = true,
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

pub fn sha256HexAlloc(allocator: std.mem.Allocator, data: []const u8) ![]const u8 {
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    return allocator.dupe(u8, &hex);
}

pub const WireFormat = enum { zon, json };

/// Detects the document format from its first non-whitespace byte. ZON
/// documents start with `.`; JSON objects/arrays start with `{`/`[`.
pub fn wireFormat(bytes: []const u8) !WireFormat {
    const trimmed = std.mem.trimStart(u8, bytes, " \t\r\n");
    if (trimmed.len == 0) return error.EmptyWireDocument;
    return switch (trimmed[0]) {
        '.' => .zon,
        '{', '[' => .json,
        else => error.InvalidWireDocumentPrefix,
    };
}

/// The player accepts native content only. Tool and fixture roots also read
/// historical JSON documents using the same typed validators.
pub fn contentFormat(bytes: []const u8) !WireFormat {
    if (@hasDecl(root, "native_content_only") and root.native_content_only) return .zon;
    return wireFormat(bytes);
}

pub fn parseWire(comptime T: type, allocator: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !Parsed(T) {
    return parseWireWithScratch(T, allocator, allocator, bytes, options);
}

pub fn parseWireWithScratch(comptime T: type, allocator: std.mem.Allocator, scratch: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !Parsed(T) {
    return parseWithFormat(T, allocator, scratch, bytes, options, try contentFormat(bytes));
}

/// Parses a typed runtime wire document (snapshot, settings, or envelope) in
/// either ZON or JSON regardless of `root.native_content_only`.
pub fn parseAnyWire(comptime T: type, allocator: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !Parsed(T) {
    return parseWithFormat(T, allocator, allocator, bytes, options, try wireFormat(bytes));
}

pub fn parseWireLeaky(comptime T: type, gpa: std.mem.Allocator, arena: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !T {
    return parseLeakyWithFormat(T, gpa, arena, bytes, options, try contentFormat(bytes));
}

pub fn parseAnyWireLeaky(comptime T: type, gpa: std.mem.Allocator, arena: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !T {
    return parseLeakyWithFormat(T, gpa, arena, bytes, options, try wireFormat(bytes));
}

fn parseWithFormat(comptime T: type, allocator: std.mem.Allocator, scratch: std.mem.Allocator, bytes: []const u8, options: ParseOptions, format: WireFormat) !Parsed(T) {
    const arena = try allocator.create(std.heap.ArenaAllocator);
    arena.* = .init(allocator);
    errdefer {
        arena.deinit();
        allocator.destroy(arena);
    }
    const value = try parseLeakyWithFormat(T, scratch, arena.allocator(), bytes, options, format);
    return .{ .arena = arena, .value = value };
}

fn parseLeakyWithFormat(comptime T: type, gpa: std.mem.Allocator, arena: std.mem.Allocator, bytes: []const u8, options: ParseOptions, format: WireFormat) !T {
    return switch (format) {
        .zon => parseFromSliceLeakyWithGpa(T, gpa, arena, bytes, options),
        .json => document.fromValue(T, arena, try document.parseJsonValue(arena, bytes), .{
            .ignore_unknown_fields = options.ignore_unknown_fields,
        }),
    };
}

/// Historical content-identity projections are shared with `content_identity`.
pub const JsonObjectOptions = @import("content_identity").JsonObjectOptions;
pub const JsonObject = @import("content_identity").JsonObject;
pub const writeJsonObject = @import("content_identity").writeJsonObject;

test "parseWire accepts ZON and JSON into the same typed document" {
    const Doc = struct { schema: []const u8, values: []const u32 };
    const allocator = std.testing.allocator;
    const zon_doc = try parseWire(Doc, allocator, ".{ .schema = \"test/1\", .values = .{ 1, 2 } }", .{});
    defer zon_doc.deinit();
    try std.testing.expectEqualStrings("test/1", zon_doc.value.schema);
    try std.testing.expectEqualSlices(u32, &.{ 1, 2 }, zon_doc.value.values);

    const json_doc = try parseWire(Doc, allocator, "{\"schema\":\"test/1\",\"values\":[3,4]}", .{});
    defer json_doc.deinit();
    try std.testing.expectEqualSlices(u32, &.{ 3, 4 }, json_doc.value.values);

    try std.testing.expectError(error.EmptyWireDocument, parseWire(Doc, allocator, "  \n", .{}));
    try std.testing.expectError(error.InvalidWireDocumentPrefix, parseWire(Doc, allocator, "schema", .{}));

    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const any_json = try parseAnyWire(Doc, allocator, "{\"schema\":\"json\",\"values\":[9]}", .{});
    defer any_json.deinit();
    try std.testing.expectEqualSlices(u32, &.{9}, any_json.value.values);
    const any_zon = try parseAnyWireLeaky(Doc, allocator, arena.allocator(), ".{ .schema = \"zon\", .values = .{ 11 } }", .{});
    try std.testing.expectEqualStrings("zon", any_zon.schema);
    try std.testing.expectEqualSlices(u32, &.{11}, any_zon.values);
}
