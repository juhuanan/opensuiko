//! Read open-ended evidence fields alongside typed fields in historical data contracts.
const std = @import("std");
const Zoir = std.zig.Zoir;
const Value = std.json.Value;

/// An untyped empty literal represents an empty list. Named fields identify records.
fn value(arena: std.mem.Allocator, tree: *const Zoir, index: Zoir.Node.Index, depth: usize) !Value {
    if (depth > 256) return error.DocumentTooDeep;
    return switch (index.get(tree)) {
        .null => .null,
        .true => .{ .bool = true },
        .false => .{ .bool = false },
        .int_literal => |number| switch (number) {
            .small => |n| .{ .integer = n },
            .big => |n| if (n.toInt(i64)) |i| .{ .integer = i } else |_| .{ .number_string = try n.toStringAlloc(arena, 10, .lower) },
        },
        .float_literal => |n| .{ .float = @floatCast(n) },
        .string_literal => |s| .{ .string = try arena.dupe(u8, s) },
        .enum_literal => |tag| .{ .string = try arena.dupe(u8, tag.get(tree)) },
        .empty_literal => .{ .array = .init(arena) },
        .array_literal => |items| blk: {
            var array = try std.json.Array.initCapacity(arena, items.len);
            for (0..items.len) |i| array.appendAssumeCapacity(try value(arena, tree, items.at(@intCast(i)), depth + 1));
            break :blk .{ .array = array };
        },
        .struct_literal => |fields| blk: {
            var object: std.json.ObjectMap = .empty;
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

pub fn parseLeaky(comptime T: type, arena: std.mem.Allocator, bytes: []const u8, options: std.json.ParseOptions) !T {
    return parseWithScratch(T, arena, arena, bytes, options);
}

fn parseWithScratch(comptime T: type, arena: std.mem.Allocator, scratch_allocator: std.mem.Allocator, bytes: []const u8, options: std.json.ParseOptions) !T {
    const source = std.mem.trimStart(u8, bytes, " \t\r\n");
    if (try @import("zon_load.zig").contentFormat(source) == .json) return std.json.parseFromSliceLeaky(T, arena, bytes, options);
    var temporary = std.heap.ArenaAllocator.init(scratch_allocator);
    defer temporary.deinit();
    const scratch = temporary.allocator();
    const ast = try std.zig.Ast.parse(scratch, try scratch.dupeSentinel(u8, source, 0), .{ .mode = .zon });
    if (ast.errors.len != 0) return error.ParseZon;
    const tree = try std.zig.ZonGen.generate(scratch, ast, .{});
    if (tree.hasCompileErrors()) return error.ParseZon;
    return std.json.parseFromValueLeaky(T, arena, try value(arena, &tree, .root, 0), options);
}

pub fn parse(comptime T: type, gpa: std.mem.Allocator, bytes: []const u8, options: std.json.ParseOptions) !@import("zon_load.zig").Parsed(T) {
    const arena = try gpa.create(std.heap.ArenaAllocator);
    arena.* = .init(gpa);
    errdefer {
        arena.deinit();
        gpa.destroy(arena);
    }
    return .{ .arena = arena, .value = try parseWithScratch(T, arena.allocator(), gpa, bytes, options) };
}
