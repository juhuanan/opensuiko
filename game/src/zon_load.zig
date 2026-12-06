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
        .json => std.json.parseFromSliceLeaky(T, arena, bytes, .{
            .allocate = .alloc_always,
            .ignore_unknown_fields = options.ignore_unknown_fields,
        }),
    };
}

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
    const defaults_only = try std.json.Stringify.valueAlloc(allocator, Sample{ .id = "hero" }, .{ .emit_null_optional_fields = false });
    defer allocator.free(defaults_only);
    try std.testing.expectEqualStrings("{\"id\":\"hero\"}", defaults_only);

    const explicit_null = try std.json.Stringify.valueAlloc(allocator, Sample{ .id = "hero" }, .{ .emit_null_optional_fields = true });
    defer allocator.free(explicit_null);
    try std.testing.expectEqualStrings("{\"id\":\"hero\",\"legacy_flag\":null}", explicit_null);

    const non_defaults = try std.json.Stringify.valueAlloc(allocator, Sample{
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
    }, .{});
    defer allocator.free(non_defaults);
    try std.testing.expectEqualStrings(
        "{\"id\":\"hero\",\"opt\":9,\"items\":[1],\"flag\":true,\"enabled\":false,\"threshold\":4,\"mode\":\"beta\",\"counts\":[0,1,0,0],\"legacy_flag\":false}",
        non_defaults,
    );
}
