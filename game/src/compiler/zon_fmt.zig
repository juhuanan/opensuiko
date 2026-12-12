//! Shared ZON serialization and parsing helpers for compiler tools.
const std = @import("std");
const identity = @import("identity.zig");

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

fn parseFromSliceLeakyWithGpa(comptime T: type, gpa: std.mem.Allocator, arena: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !T {
    @setEvalBranchQuota(1_000_000);
    const source = try arena.dupeSentinel(u8, bytes, 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    return std.zon.parse.fromSlice(T, .{
        .gpa = gpa,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = options.ignore_unknown_fields,
    });
}

pub fn stringifyAlloc(allocator: std.mem.Allocator, value: anytype) ![]u8 {
    return stringifyAllocOptions(allocator, value, .{});
}

/// Omitting whitespace and omitting defaulted fields are separate choices:
/// anonymous producer literals can be required fields on the runtime wire.
pub fn stringifyAllocOptions(allocator: std.mem.Allocator, value: anytype, options: std.zon.stringify.SerializeOptions) ![]u8 {
    @setEvalBranchQuota(1_000_000);
    var aw: std.Io.Writer.Allocating = .init(allocator);
    errdefer aw.deinit();
    try std.zon.stringify.serializeArbitraryDepth(value, options, &aw.writer);
    try aw.writer.writeByte('\n');
    return aw.toOwnedSlice();
}

/// Serializes a value while omitting fields that still hold their declared
/// default. Compiler payload structs use `null`/zero defaults for fields that
/// the runtime type also defaults, so omitting them keeps the emitted ZON
/// compact and lets a runtime `std.zon.parse` fill the same default.
pub fn stringifyCompactAlloc(allocator: std.mem.Allocator, value: anytype) ![]u8 {
    return stringifyOmittingDefaults(allocator, value, true);
}

/// Runtime packages with large repeated tables do not need source formatting.
pub fn stringifyDenseAlloc(allocator: std.mem.Allocator, value: anytype) ![]u8 {
    return stringifyOmittingDefaults(allocator, value, false);
}

fn stringifyOmittingDefaults(allocator: std.mem.Allocator, value: anytype, whitespace: bool) ![]u8 {
    return stringifyAllocOptions(allocator, value, .{ .emit_default_optional_fields = false, .whitespace = whitespace });
}

pub fn sha256HexAlloc(allocator: std.mem.Allocator, data: []const u8) ![]const u8 {
    const hex = identity.sha256Hex(data);
    return allocator.dupe(u8, &hex);
}

test "compact serializer omits defaulted fields but keeps required ones" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const allocator = arena_state.allocator();
    const Document = struct {
        schema: []const u8,
        count: u32,
        optional: ?u32 = null,
        zero: u32 = 0,
    };
    const bytes = try stringifyCompactAlloc(allocator, Document{ .schema = "test/1", .count = 2 });
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".schema = \"test/1\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".count = 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".optional") == null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".zero") == null);
}

test "parser accepts ZON arrays and integer literals for floats" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const allocator = arena_state.allocator();
    const Value = struct { points: []const struct { x: f32 } };
    const parsed = try parseFromSlice(Value, allocator, ".{ .points = .{ .{ .x = 1 }, .{ .x = -2 } } }", .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 2), parsed.value.points.len);
    try std.testing.expectEqual(@as(f32, -2), parsed.value.points[1].x);
}

test "dense explicit literals keep fields required by a different reader type" {
    const a = std.testing.allocator;
    const bytes = try stringifyAllocOptions(a, .{ .cid = @as(u8, 80), .member = .{ .id = "jowy" } }, .{
        .whitespace = false,
        .emit_default_optional_fields = true,
    });
    defer a.free(bytes);
    const Reader = struct { cid: u8, member: struct { id: []const u8 } };
    const result = try parseFromSlice(Reader, a, bytes, .{});
    defer result.deinit();
    try std.testing.expectEqual(@as(u8, 80), result.value.cid);
    try std.testing.expectEqualStrings("jowy", result.value.member.id);
}
