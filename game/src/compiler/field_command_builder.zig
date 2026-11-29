//! Typed command builder with insertion order.
//!
//! The field compiler historically wrote commands into `std.json.ObjectMap`,
//! so byte order follows the order of `put` calls. The builder assigns the
//! same values to the runtime `Command` struct and records the key order;
//! projection reproduces the legacy object exactly.
const std = @import("std");
const field_ast = @import("field_ast.zig");
const identity = @import("identity.zig");

pub const Builder = struct {
    node: field_ast.Node,
    order: std.ArrayList([]const u8) = .empty,
    array_keys: std.ArrayList([]const u8) = .empty,

    pub fn deinit(self: *Builder, allocator: std.mem.Allocator) void {
        self.order.deinit(allocator);
        self.array_keys.deinit(allocator);
    }

    pub fn set(self: *Builder, allocator: std.mem.Allocator, comptime key: []const u8, value: anytype) !void {
        if (!field_ast.hasField(self.node, key)) return error.UnknownCommandField;
        var present = false;
        for (self.order.items) |existing| {
            if (std.mem.eql(u8, existing, key)) {
                present = true;
                break;
            }
        }
        if (!present) try self.order.append(allocator, key);
        if (comptime @typeInfo(@TypeOf(value)) == .@"struct") {
            const is_array = @hasField(@TypeOf(value), "array");
            var recorded = false;
            for (self.array_keys.items, 0..) |existing, index| {
                if (!std.mem.eql(u8, existing, key)) continue;
                if (!is_array) _ = self.array_keys.orderedRemove(index);
                recorded = true;
                break;
            }
            if (is_array and !recorded) try self.array_keys.append(allocator, key);
        }
        try field_ast.set(&self.node, key, allocator, value);
    }

    pub fn kindName(self: Builder) []const u8 {
        return self.node.kindName();
    }
};

pub fn initWait(allocator: std.mem.Allocator, kind: []const u8) !Builder {
    var order: std.ArrayList([]const u8) = .empty;
    try order.append(allocator, "kind");
    return .{ .node = try field_ast.waitNode(kind), .order = order };
}

pub fn init(allocator: std.mem.Allocator, kind: []const u8) !Builder {
    var order: std.ArrayList([]const u8) = .empty;
    try order.append(allocator, "kind");
    return .{ .node = try field_ast.node(kind), .order = order };
}

pub fn builderValue(allocator: std.mem.Allocator, builder: Builder) !std.json.Value {
    var object: std.json.ObjectMap = .{};
    switch (builder.node) {
        inline else => |payload| {
            const T = @TypeOf(payload);
            for (builder.order.items) |key| {
                inline for (@typeInfo(T).@"struct".field_names) |name| {
                    if (std.mem.eql(u8, name, key)) {
                        const field_value = @field(payload, name);
                        const FT = @FieldType(T, name);
                        const Inner = if (@typeInfo(FT) == .optional) @typeInfo(FT).optional.child else FT;
                        var as_array = false;
                        for (builder.array_keys.items) |array_key| {
                            if (std.mem.eql(u8, array_key, name)) {
                                as_array = true;
                                break;
                            }
                        }
                        if (as_array and comptime @typeInfo(Inner) == .pointer and @typeInfo(Inner).pointer.child == u8) {
                            var bytes = std.json.Array.init(allocator);
                            if (@typeInfo(FT) == .optional) {
                                if (field_value) |text_bytes| for (text_bytes) |byte| try bytes.append(.{ .integer = byte });
                            } else for (field_value) |byte| try bytes.append(.{ .integer = byte });
                            try object.put(allocator, name, .{ .array = bytes });
                        } else {
                            try object.put(allocator, name, try typedValue(allocator, FT, field_value));
                        }
                    }
                }
            }
        },
    }
    return .{ .object = object };
}

pub fn typedValue(allocator: std.mem.Allocator, comptime T: type, value: T) !std.json.Value {
    return switch (@typeInfo(T)) {
        .int => .{ .integer = @intCast(value) },
        .bool => .{ .bool = value },
        .@"enum" => .{ .string = try allocator.dupe(u8, @tagName(value)) },
        .optional => if (value) |present| try typedValue(allocator, @typeInfo(T).optional.child, present) else .{ .null = {} },
        .pointer => |pointer| switch (pointer.size) {
            .slice => if (pointer.child == u8)
                .{ .string = try allocator.dupe(u8, value) }
            else blk: {
                var array = std.json.Array.init(allocator);
                for (value) |item| try array.append(try typedValue(allocator, pointer.child, item));
                break :blk .{ .array = array };
            },
            else => .{ .string = try allocator.dupe(u8, value) },
        },
        .@"struct" => blk: {
            var object: std.json.ObjectMap = .{};
            inline for (@typeInfo(T).@"struct".field_names, 0..) |name, index| {
                const FT = @FieldType(T, name);
                const skip = if (@typeInfo(T).@"struct".field_attrs[index].defaultValue(FT)) |default|
                    std.meta.eql(@field(value, name), default)
                else
                    false;
                if (!skip) try object.put(allocator, name, try typedValue(allocator, FT, @field(value, name)));
            }
            break :blk .{ .object = object };
        },
        else => error.UnsupportedCommandValue,
    };
}

test "typed command projection matches legacy JSON byte order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var typed = try init(allocator, "text");
    try typed.set(allocator, "box", 0);
    try typed.set(allocator, "text", "vaa_room_0_txt_0");
    var wait = try initWait(allocator, "text");
    try wait.set(allocator, "id", "vaa_room_0_txt_0");
    try typed.set(allocator, "wait", wait.node);

    var legacy = std.json.ObjectMap{};
    try legacy.put(allocator, "kind", .{ .string = "text" });
    try legacy.put(allocator, "box", .{ .integer = 0 });
    try legacy.put(allocator, "text", .{ .string = "vaa_room_0_txt_0" });
    var wait_obj = std.json.ObjectMap{};
    try wait_obj.put(allocator, "kind", .{ .string = "text" });
    try wait_obj.put(allocator, "id", .{ .string = "vaa_room_0_txt_0" });
    try legacy.put(allocator, "wait", .{ .object = wait_obj });

    const typed_bytes = try identity.emitCompact(allocator, try builderValue(allocator, typed));
    const legacy_bytes = try identity.emitCompact(allocator, .{ .object = legacy });
    try std.testing.expectEqualStrings(legacy_bytes, typed_bytes);
}
