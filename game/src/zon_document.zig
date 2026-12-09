//! Read open-ended evidence fields alongside typed fields in historical data contracts.
//!
//! Native content is typed ZON and parses through `std.zon`. Historical
//! documents (and the open-ended evidence fields of otherwise typed contracts)
//! parse through the untyped wire value tree in `wire_value.zig`; this keeps
//! `Value`-typed evidence fields and string-tagged enum literals working
//! without the retired standard-library JSON dependency.
const std = @import("std");
const wire = @import("wire_value.zig");
const Zoir = std.zig.Zoir;

pub const Value = wire.Value;
pub const Array = wire.Array;
pub const ObjectMap = wire.ObjectMap;
pub const ParseOptions = wire.ParseOptions;
pub const fromValue = wire.fromValue;
pub const parseJsonValue = wire.parseJson;
pub const valueFromAny = wire.valueFromAny;
pub const readScannerValue = wire.readScannerValue;

/// An untyped empty literal represents an empty list. Named fields identify records.
fn value(arena: std.mem.Allocator, tree: *const Zoir, index: Zoir.Node.Index, depth: usize) !Value {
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
            var array: wire.Array = .empty;
            try array.ensureTotalCapacity(arena, items.len);
            for (0..items.len) |i| array.appendAssumeCapacity(try value(arena, tree, items.at(@intCast(i)), depth + 1));
            break :blk .{ .array = array };
        },
        .struct_literal => |fields| blk: {
            var object: wire.ObjectMap = .empty;
            for (fields.names, 0..) |name, i| {
                const entry = try object.getOrPut(arena, try arena.dupe(u8, name.get(tree)));
                if (entry.found_existing) return error.DuplicateField;
                entry.value_ptr.* = try value(arena, tree, fields.vals.at(@intCast(i)), depth + 1);
            }
            break :blk .{ .object = object };
        },
        else => error.UnsupportedDocumentLiteral,
    };
}

pub fn parseLeaky(comptime T: type, arena: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !T {
    return parseWithScratch(T, arena, arena, bytes, options);
}

fn parseWithScratch(comptime T: type, arena: std.mem.Allocator, scratch_allocator: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !T {
    const source = std.mem.trimStart(u8, bytes, " \t\r\n");
    if (try @import("zon_load.zig").contentFormat(source) == .json) {
        return wire.fromValue(T, arena, try wire.parseJson(arena, source), options);
    }
    var temporary = std.heap.ArenaAllocator.init(scratch_allocator);
    defer temporary.deinit();
    const scratch = temporary.allocator();
    const ast = try std.zig.Ast.parse(scratch, try scratch.dupeSentinel(u8, source, 0), .{ .mode = .zon });
    if (ast.errors.len != 0) return error.ParseZon;
    const tree = try std.zig.ZonGen.generate(scratch, ast, .{});
    if (tree.hasCompileErrors()) return error.ParseZon;
    return wire.fromValue(T, arena, try value(arena, &tree, .root, 0), options);
}

pub fn parse(comptime T: type, gpa: std.mem.Allocator, bytes: []const u8, options: ParseOptions) !@import("zon_load.zig").Parsed(T) {
    const arena = try gpa.create(std.heap.ArenaAllocator);
    arena.* = .init(gpa);
    errdefer {
        arena.deinit();
        gpa.destroy(arena);
    }
    return .{ .arena = arena, .value = try parseWithScratch(T, arena.allocator(), gpa, bytes, options) };
}

test "document parser accepts string-tagged enums and open evidence values" {
    const Doc = struct {
        kind: enum { room, world },
        evidence: Value = .null,
    };
    const allocator = std.testing.allocator;
    const zon = try parse(Doc, allocator, ".{ .kind = \"world\", .evidence = .{ .note = \"x\", .count = 2 } }", .{});
    defer zon.deinit();
    try std.testing.expectEqual(Doc.kind.world, zon.value.kind);
    try std.testing.expectEqualStrings("x", zon.value.evidence.object.get("note").?.string);
    try std.testing.expectEqual(@as(i64, 2), zon.value.evidence.object.get("count").?.integer);

    const json = try parse(Doc, allocator, "{\"kind\":\"room\",\"evidence\":{\"note\":\"y\"}}", .{});
    defer json.deinit();
    try std.testing.expectEqual(Doc.kind.room, json.value.kind);
    try std.testing.expectEqualStrings("y", json.value.evidence.object.get("note").?.string);
}
