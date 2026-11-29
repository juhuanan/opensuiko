//! Typed field-event AST shared by the field compiler.
//!
//! The lowering code builds `Node` values instead of string-keyed JSON
//! objects. A node is one of the four runtime packet shapes; the factory
//! classifies a wire kind by the schema that owns it, and `set` writes a
//! typed field. Program assembly partitions nodes into commands, conditions
//! and selections, so the emitted ZON is produced from runtime types.
const std = @import("std");
const runtime = @import("event_runtime");
const population = @import("scene_population");

pub const Command = runtime.Command;
pub const Condition = runtime.Condition;
pub const Selection = runtime.Selection;
pub const Wait = runtime.Wait;
pub const Term = population.Term;
pub const PopulationPredicate = population.Predicate;
pub const Flag = runtime.Flag;
pub const Token = runtime.Token;
pub const InventoryEdit = runtime.InventoryEdit;

pub const CommandKind = @FieldType(Command, "kind");
pub const ConditionKind = @FieldType(Condition, "kind");
pub const SelectionKind = @FieldType(Selection, "kind");
pub const WaitKind = @FieldType(Wait, "kind");

pub const Node = union(enum) {
    command: Command,
    condition: Condition,
    selection: Selection,
    wait: Wait,
    term: Term,
    token: Token,
    track: runtime.TrackCommand,
    area_action: runtime.AreaAction,

    pub fn kindName(self: Node) []const u8 {
        return switch (self) {
            .command => |value| @tagName(value.kind),
            .condition => |value| @tagName(value.kind),
            .selection => |value| @tagName(value.kind),
            .wait => |value| @tagName(value.kind),
            .term => |value| @tagName(value.kind),
            .token => |value| @tagName(value.kind),
            .track => |value| @tagName(value.kind),
            .area_action => |value| @tagName(value.kind),
        };
    }
};

const TermKind = @FieldType(Term, "kind");
const TokenKind = @FieldType(Token, "kind");
const TrackKind = @FieldType(runtime.TrackCommand, "kind");
const AreaActionKind = @FieldType(runtime.AreaAction, "kind");

pub const NodeList = std.ArrayList(Node);

fn isCommand(kind: []const u8) bool {
    return std.meta.stringToEnum(CommandKind, kind) != null;
}
fn isCondition(kind: []const u8) bool {
    return std.meta.stringToEnum(ConditionKind, kind) != null;
}
fn isSelection(kind: []const u8) bool {
    return std.meta.stringToEnum(SelectionKind, kind) != null;
}
fn isWait(kind: []const u8) bool {
    return std.meta.stringToEnum(WaitKind, kind) != null;
}

/// Classifies a wire kind. Command wins when a kind is shared (for example
/// `text` and `delay`), because instructions are the primary wire shape;
/// `asWait` reinterprets the shared subset when a wait is required.
pub fn node(kind: []const u8) !Node {
    if (isCommand(kind)) return .{ .command = .{ .kind = std.meta.stringToEnum(CommandKind, kind).? } };
    if (isCondition(kind)) return .{ .condition = .{ .kind = std.meta.stringToEnum(ConditionKind, kind).?, .flag = .{ .id = "", .mask = 0 } } };
    if (isSelection(kind)) return .{ .selection = .{ .kind = std.meta.stringToEnum(SelectionKind, kind).? } };
    if (isWait(kind)) return .{ .wait = .{ .kind = std.meta.stringToEnum(WaitKind, kind).? } };
    if (std.meta.stringToEnum(TermKind, kind)) |tag| return .{ .term = .{ .kind = tag } };
    if (std.meta.stringToEnum(TokenKind, kind)) |tag| return .{ .token = .{ .kind = tag } };
    if (std.meta.stringToEnum(TrackKind, kind)) |tag| return .{ .track = .{ .kind = tag } };
    if (std.meta.stringToEnum(AreaActionKind, kind)) |tag| return .{ .area_action = .{ .kind = tag } };
    return error.UnknownFieldNodeKind;
}

fn coerceArray(comptime T: type, allocator: std.mem.Allocator, array: std.json.Array) !T {
    switch (@typeInfo(T)) {
        .pointer => |pointer| {
            if (pointer.size != .slice) return error.UnsupportedFieldValue;
            const out = try allocator.alloc(pointer.child, array.items.len);
            for (array.items, out) |item, *slot| slot.* = try coerce(pointer.child, allocator, item);
            return out;
        },
        .array => |info| {
            if (array.items.len != info.len) return error.InvalidArrayLength;
            var out: T = undefined;
            for (array.items, 0..) |item, index| out[index] = try coerce(info.child, allocator, item);
            return out;
        },
        else => {
            std.debug.print("lower array -> {s}\n", .{@typeName(T)});
            return error.UnsupportedFieldValue;
        },
    }
}

fn coerceObject(comptime T: type, allocator: std.mem.Allocator, object: std.json.ObjectMap) !T {
    if (@typeInfo(T) == .@"union") {
        const tag_type = @typeInfo(T).@"union".tag_type orelse return error.UntaggedUnion;
        const kind_value = object.get("kind") orelse return error.MissingFieldValue;
        const kind_text = switch (kind_value) {
            .string => |text| text,
            else => return error.UnsupportedFieldValue,
        };
        const tag = std.meta.stringToEnum(tag_type, kind_text) orelse return error.UnknownEnumFieldValue;
        inline for (@typeInfo(tag_type).@"enum".field_names) |field_name| {
            if (tag == @field(tag_type, field_name)) {
                const Payload = @FieldType(T, field_name);
                if (Payload == void) return @unionInit(T, field_name, {});
                return @unionInit(T, field_name, try coerceObject(Payload, allocator, object));
            }
        }
        return error.UnknownEnumFieldValue;
    }
    if (@typeInfo(T) != .@"struct") {
        std.debug.print("lower unsupported object -> {s}\n", .{@typeName(T)});
        return error.UnsupportedFieldValue;
    }
    var out: T = undefined;
    inline for (@typeInfo(T).@"struct".field_names, 0..) |name, index| {
        if (object.get(name)) |value| {
            @field(out, name) = try coerce(@FieldType(T, name), allocator, value);
        } else if (@typeInfo(T).@"struct".field_attrs[index].defaultValue(@FieldType(T, name))) |default| {
            @field(out, name) = default;
        } else return error.MissingFieldValue;
    }
    return out;
}

fn isStringLike(comptime T: type) bool {
    if (@typeInfo(T) != .pointer) return false;
    const child = @typeInfo(T).pointer.child;
    if (child == u8) return true;
    return @typeInfo(child) == .array and @typeInfo(child).array.child == u8;
}

fn isIntLike(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .int, .comptime_int => true,
        else => false,
    };
}

fn hasAllFields(comptime T: type, comptime V: type) bool {
    if (@typeInfo(V) != .@"struct") return false;
    for (@typeInfo(T).@"struct".field_names) |name| if (!@hasField(V, name)) return false;
    return true;
}

fn coerceText(comptime T: type, allocator: std.mem.Allocator, text: []const u8) !T {
    return switch (@typeInfo(T)) {
        .pointer => if (comptime isStringLike(T)) try allocator.dupe(u8, text) else error.UnsupportedFieldValue,
        .@"enum" => std.meta.stringToEnum(T, text) orelse error.UnknownEnumFieldValue,
        else => {
            std.debug.print("lower text -> {s}\n", .{@typeName(T)});
            return error.UnsupportedFieldValue;
        },
    };
}

fn coerceInt(comptime T: type, number: i64) !T {
    return switch (@typeInfo(T)) {
        .int => @intCast(number),
        .float => @floatFromInt(number),
        else => {
            std.debug.print("lower int -> {s}\n", .{@typeName(T)});
            return error.UnsupportedFieldValue;
        },
    };
}

fn coerceFloat(comptime T: type, number: f64) !T {
    return switch (@typeInfo(T)) {
        .int => @intFromFloat(number),
        .float => @floatCast(number),
        else => error.UnsupportedFieldValue,
    };
}

fn coerceBool(comptime T: type, flag: bool) !T {
    return switch (@typeInfo(T)) {
        .bool => flag,
        else => error.UnsupportedFieldValue,
    };
}

fn coerce(comptime T: type, allocator: std.mem.Allocator, value: anytype) !T {
    if (comptime @TypeOf(value) == @TypeOf(null)) {
        if (@typeInfo(T) == .optional) return null;
        return error.UnexpectedNullField;
    } else {
        if (T == std.json.Value) return value;
        if (@typeInfo(T) == .optional) {
            if (comptime @TypeOf(value) == @TypeOf(null)) {
                return null;
            } else {
                if (@TypeOf(value) == std.json.Value and value == .null) return null;
                return try coerce(@typeInfo(T).optional.child, allocator, value);
            }
        }
        if (@TypeOf(value) != std.json.Value and @typeInfo(@TypeOf(value)) == .@"struct") {
            if (comptime @hasField(@TypeOf(value), "array")) return coerceArray(T, allocator, value.array);
            if (comptime @hasField(@TypeOf(value), "string")) return coerce(T, allocator, std.json.Value{ .string = value.string });
        }
        if (@TypeOf(value) == std.json.Value) {
            return switch (value) {
                .string => |text| try coerceText(T, allocator, text),
                .integer => |number| try coerceInt(T, number),
                .float => |number| try coerceFloat(T, number),
                .bool => |flag| try coerceBool(T, flag),
                .null => error.UnexpectedNullField,
                .object => |object| try coerceObject(T, allocator, object),
                .array => |items| try coerceArray(T, allocator, items),
                else => {
                    std.debug.print("lower unsupported value tag {s} -> {s}\n", .{ @tagName(value), @typeName(T) });
                    return error.UnsupportedFieldValue;
                },
            };
        }
        if (@TypeOf(value) == Node) {
            if (T == Wait) return asWait(value);
            if (T == Command) return asCommand(value);
            if (T == runtime.AreaAction) return switch (value) {
                .area_action => |payload| payload,
                else => error.NotAnAreaAction,
            };
            if (T == runtime.TrackCommand) return switch (value) {
                .track => |payload| payload,
                else => error.NotATrackCommand,
            };
            if (T == Token) return switch (value) {
                .token => |payload| payload,
                else => error.NotAToken,
            };
            if (T == Term) return switch (value) {
                .term => |payload| payload,
                else => error.NotATerm,
            };
            if (T == Selection) return asSelection(value);
            if (T == Condition) return asCondition(value);
            return error.UnsupportedFieldValue;
        }
        return switch (@typeInfo(T)) {
            .int => if (comptime isIntLike(@TypeOf(value))) @intCast(value) else error.UnsupportedFieldValue,
            .bool => if (comptime @TypeOf(value) == bool) value else error.UnsupportedFieldValue,
            .@"enum" => if (comptime @TypeOf(value) == T)
                value
            else if (comptime isStringLike(@TypeOf(value)))
                std.meta.stringToEnum(T, value) orelse error.UnknownEnumFieldValue
            else
                error.UnsupportedFieldValue,
            .pointer => if (comptime isStringLike(@TypeOf(value))) try allocator.dupe(u8, value) else error.UnsupportedFieldValue,
            .array => if (comptime @TypeOf(value) == T) value else error.UnsupportedFieldValue,
            .@"struct" => if (comptime @TypeOf(value) == T)
                value
            else if (comptime hasAllFields(T, @TypeOf(value))) blk: {
                var out: T = undefined;
                inline for (@typeInfo(T).@"struct".field_names) |name| @field(out, name) = @field(value, name);
                break :blk out;
            } else error.UnsupportedFieldValue,
            .@"union" => if (comptime @TypeOf(value) == T) value else error.UnsupportedFieldValue,
            else => {
                std.debug.print("lower final -> {s}\n", .{@typeName(T)});
                return error.UnsupportedFieldValue;
            },
        };
    }
}
/// Lowers one schema-typed JSON document into its runtime representation.
/// Tagged unions are selected by their `kind` field; payloads are lowered
/// recursively, so a packet built from typed builders can be validated and
/// serialized as ZON at the compiler boundary.
pub fn lower(comptime T: type, allocator: std.mem.Allocator, value: std.json.Value) !T {
    return switch (value) {
        .object => |object| coerceObject(T, allocator, object),
        else => error.InvalidTypedDocument,
    };
}

/// Writes one typed field by wire name. Keys not present on the active
/// payload are ignored.
pub fn set(target: anytype, comptime key: []const u8, allocator: std.mem.Allocator, value: anytype) !void {
    switch (target.*) {
        inline else => |*payload| {
            if (comptime @hasField(@TypeOf(payload.*), key)) {
                @field(payload, key) = try coerce(@FieldType(@TypeOf(payload.*), key), allocator, value);
            }
        },
    }
}

pub fn hasField(value: Node, comptime key: []const u8) bool {
    return switch (value) {
        inline else => |payload| @hasField(@TypeOf(payload), key),
    };
}

pub fn waitNode(kind: []const u8) !Node {
    return .{ .wait = .{ .kind = std.meta.stringToEnum(WaitKind, kind) orelse return error.UnknownFieldNodeKind } };
}

pub fn commandNode(kind: []const u8) !Node {
    return node(kind);
}

pub fn asCommand(value: Node) !Command {
    return switch (value) {
        .command => |command| command,
        .wait => |wait| .{ .kind = std.meta.stringToEnum(CommandKind, @tagName(wait.kind)) orelse return error.NotACommand },
        else => error.NotACommand,
    };
}

pub fn asWait(value: Node) !Wait {
    return switch (value) {
        .wait => |wait| wait,
        .command => |command| .{ .kind = std.meta.stringToEnum(WaitKind, @tagName(command.kind)) orelse return error.NotAWait },
        else => error.NotAWait,
    };
}

pub fn asCondition(value: Node) !Condition {
    return switch (value) {
        .condition => |condition| condition,
        else => error.NotACondition,
    };
}

pub fn asSelection(value: Node) !Selection {
    return switch (value) {
        .selection => |selection| selection,
        else => error.NotASelection,
    };
}

/// Serializes a typed value as the compiler's canonical ZON text.
pub fn stringifyAlloc(allocator: std.mem.Allocator, value: anytype) ![]u8 {
    @setEvalBranchQuota(1_000_000);
    var aw: std.Io.Writer.Allocating = .init(allocator);
    errdefer aw.deinit();
    try std.zon.stringify.serializeArbitraryDepth(value, .{ .emit_default_optional_fields = false }, &aw.writer);
    try aw.writer.writeByte('\n');
    return aw.toOwnedSlice();
}

test "typed nodes classify and serialize as ZON" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var text = try commandNode("text");
    try set(&text, "box", allocator, 0);
    try set(&text, "text", allocator, "vaa_room_0_txt_0");
    const command = try asCommand(text);
    try std.testing.expectEqual(CommandKind.text, command.kind);
    try std.testing.expectEqual(@as(u8, 0), command.box.?);
    const bytes = try stringifyAlloc(allocator, command);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".kind = .text") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".text = \"vaa_room_0_txt_0\"") != null);
}

test "conditions and selections are distinct typed nodes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var condition = try node("story_mask_set");
    try set(&condition, "flag", allocator, .{ .id = "scenario_0002", .mask = 4 });
    try std.testing.expectEqual(ConditionKind.story_mask_set, (try asCondition(condition)).kind);
    var selection = try node("hero_x_inclusive");
    try set(&selection, "min", allocator, 10);
    try set(&selection, "max", allocator, 20);
    const sel = try asSelection(selection);
    try std.testing.expectEqual(SelectionKind.hero_x_inclusive, sel.kind);
    try std.testing.expectEqual(@as(u8, 10), sel.min);
}
