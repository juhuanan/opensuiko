//! Runtime command fields plus the field presence needed by the historical digest.
const std = @import("std");
const ast = @import("field_ast.zig");
const identity = @import("identity.zig");

pub const Builder = Record(ast.Command);

pub fn command(kind: ast.CommandKind) Builder {
    return .from(.{ .kind = kind });
}

fn Payload(comptime T: type, comptime name: []const u8) type {
    return @typeInfo(@FieldType(T, name)).optional.child;
}

fn Presence(comptime T: type) type {
    const Field = std.meta.FieldEnum(T);
    return struct {
        present: std.EnumSet(Field) = .empty,
        byte_arrays: std.EnumSet(Field) = .empty,
        children: if (T == ast.Command) struct {
            wait: Presence(ast.Wait) = .{},
            requires: Presence(ast.Wait) = .{},
            area: Presence(Payload(T, "area")) = .{},
            inventory: Presence(ast.InventoryEdit) = .{},
            flag: Presence(ast.Flag) = .{},
            push: Presence(Payload(T, "push")) = .{},
        } else struct {} = .{},
    };
}

pub fn Record(comptime T: type) type {
    return struct {
        const Self = @This();
        const Field = std.meta.FieldEnum(T);

        value: T,
        presence: Presence(T) = .{},

        /// The initializer's field names survive coercion to the runtime type.
        pub fn from(fields: anytype) Self {
            var record: Self = .{ .value = undefined };
            inline for (@typeInfo(T).@"struct".field_names, 0..) |name, i| {
                if (@hasField(@TypeOf(fields), name)) {
                    record.set(@field(Field, name), @field(fields, name));
                } else {
                    @field(record.value, name) = @typeInfo(T).@"struct".field_attrs[i].defaultValue(@FieldType(T, name)) orelse
                        @compileError("missing payload field " ++ name);
                }
            }
            inline for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |name| {
                if (!@hasField(T, name)) @compileError("unknown payload field " ++ name);
            }
            return record;
        }

        pub fn set(self: *Self, comptime field: Field, value: @FieldType(T, @tagName(field))) void {
            const name = @tagName(field);
            @field(self.value, name) = value;
            self.presence.present.insert(field);
            self.presence.byte_arrays.remove(field);
            if (comptime @hasField(@TypeOf(self.presence.children), name)) {
                // A complete typed payload writes all of its fields. A sparse
                // payload supplies its own presence through setRecord.
                @field(self.presence.children, name) = .{ .present = .full };
            }
        }

        pub fn setRecord(self: *Self, comptime field: Field, child: Record(Payload(T, @tagName(field)))) void {
            self.set(field, child.value);
            @field(self.presence.children, @tagName(field)) = child.presence;
        }

        /// Byte slices can represent either text or an array of byte values.
        pub fn setBytes(self: *Self, comptime field: Field, bytes: []const u8) void {
            self.set(field, bytes);
            self.presence.byte_arrays.insert(field);
        }

        pub fn canonicalProjection(self: *const Self) Presence(T) {
            return self.presence;
        }
    };
}

test "typed command identity preserves explicit defaults and nested and array presence" {
    const a = std.testing.allocator;
    var cmd = Builder.from(.{ .kind = .party_select });
    cmd.set(.origin, 0);
    cmd.set(.hp_only, false);
    cmd.set(.target, null);
    cmd.setBytes(.required_party, &.{});
    cmd.setRecord(.wait, .from(.{ .kind = .delay, .command_index = 0 }));
    cmd.setRecord(.inventory, .from(.{ .give = null, .failure_target = 0 }));
    const area_kind = Payload(ast.Command, "area");
    var area = Record(area_kind).from(.{ .kind = .sprite_upload, .id = 0 });
    area.setBytes(.upload, &.{ 0, 255 });
    cmd.setRecord(.area, area);
    const include = struct {
        fn all(_: anytype, comptime _: []const u8) bool {
            return true;
        }
    }.all;
    const bytes = try identity.typedCanonicalBytes(a, cmd, include);
    defer a.free(bytes);
    try std.testing.expectEqualStrings(
        \\{"area":{"id":0,"kind":"sprite_upload","upload":[0,255]},"hp_only":false,"inventory":{"failure_target":0,"give":null},"kind":"party_select","origin":0,"required_party":[],"target":null,"wait":{"command_index":0,"kind":"delay"}}
        \\
    , bytes);

    var other = Builder.from(.{ .kind = .party_select });
    other.setBytes(.required_party, &.{1});
    other.set(.required_party, "");
    other.setRecord(.wait, .from(.{ .kind = .delay }));
    const replaced = try identity.typedCanonicalBytes(a, other, include);
    defer a.free(replaced);
    try std.testing.expectEqualStrings("{\"kind\":\"party_select\",\"required_party\":\"\",\"wait\":{\"kind\":\"delay\"}}\n", replaced);
}
