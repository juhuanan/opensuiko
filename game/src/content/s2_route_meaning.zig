//! Native US field-transfer operands. A decoded target is not a traversable
//! portal: the source site, loader extent, predicates, staged bank and
//! destination geometry are independently owned by the package.
const std = @import("std");

pub const Address = struct {
    region: u8,
    area: u8,

    pub fn kind(self: Address) enum { field, world, other } {
        return if (self.region < 11) .field else if (self.worldSection() != null) .world else .other;
    }

    /// SLUS 800EB7E0 region 12 has eleven loader entries for WA..WK.
    /// This native section index is NOT the source field's region number
    /// nor a separate world event scene index.
    pub fn worldSection(self: Address) ?u8 {
        return if (self.region == 12 and self.area < 11) self.area else null;
    }
};

pub const Target = union(enum) { current: Address, explicit: Address, stage_bank: u1 };
pub const Literal = struct { scene: u8, x: i16, y: i16 };
pub const Arrival = union(enum) { area_default, literal: Literal };
pub const Reset = enum { keep, clear, group_change };
pub const Transfer = struct {
    target: Target,
    arrival: Arrival,
    reset: Reset,
};
/// Raw resource address; a staged bank does not imply a field or a valid transfer.
pub const Stage = struct { target: Address, bank: u1 };
pub const Hold = enum { wrong_operand_length, unrecognized_mode, unsupported_address, missing_world_default };
pub const Meaning = union(enum) { transfer: Transfer, stage: Stage, held: Hold, not_route };

/// Source 800EBA70 table row, only after the caller authenticates both
/// that field registry entry and its original loader extent. World has no
/// row in this table; the native table's region 12 pointer is NULL.
pub const Default = struct {
    scene: u8,
    x: i16,
    y: i16,
    group: u8,

    pub fn fromRow(row: []const u8) error{InvalidAreaDefault}!Default {
        if (row.len != 16) return error.InvalidAreaDefault;
        return .{
            .scene = row[3],
            .x = pixels(std.mem.readInt(u16, row[4..6], .little)),
            .y = pixels(std.mem.readInt(u16, row[6..8], .little)),
            .group = row[1],
        };
    }
};

fn pixels(halfcells: u32) i16 {
    // Native sh stores the low 16 bits of the multiplied coordinates.
    return @bitCast(@as(u16, @truncate(halfcells * 8)));
}
fn literal(scene: u8, hx: u32, hy: u32) Arrival {
    return .{ .literal = .{ .scene = scene, .x = pixels(hx), .y = pixels(hy) } };
}
fn combine(high: u8, low: u8) u16 {
    // Native lbu does not require the low byte to be <100.
    return @as(u16, high) * 100 + low;
}

/// The supplied slice is the verified instruction's operands ONLY. Never
/// consume an unreviewed variant, conditional-width arm or trailing bytes.
pub fn decode(origin: Address, op: u8, operands: []const u8) Meaning {
    switch (op) {
        // 8009EAF4..EBD0: same area, unsigned bytes and literal scene.
        0x0c => {
            if (operands.len != 3) return .{ .held = .wrong_operand_length };
            if (origin.kind() == .other) return .{ .held = .unsupported_address };
            return .{ .transfer = .{
                .target = .{ .current = origin },
                .arrival = literal(operands[0], operands[1], operands[2]),
                .reset = .keep,
            } };
        },
        // Both dispatch at 8009F19C. Modes 5/7/8 fill explicit 1/2/3;
        // modes outside that set do not establish a direct area identity.
        0x0d, 0x23 => {
            if (operands.len < 1) return .{ .held = .wrong_operand_length };
            switch (operands[0]) {
                5, 7, 8 => {},
                else => return .{ .held = .unrecognized_mode },
            }
            if (operands.len != 6) return .{ .held = .wrong_operand_length };
            const to: Address = .{ .region = operands[1], .area = operands[2] };
            const scene = operands[3];
            if (to.kind() == .other) return .{ .held = .unsupported_address };
            if (scene == 0xfa and to.kind() == .world) return .{ .held = .missing_world_default };
            return .{ .transfer = .{
                .target = .{ .explicit = to },
                .arrival = if (scene == 0xfa) .area_default else literal(scene, operands[4], operands[5]),
                .reset = .group_change,
            } };
        },
        // 800A0C20: 0 fills address bytes +5/+6 (lower bank), 1/2
        // fill +7/+8 (upper bank); this does not change the current area.
        0x1f => {
            if (operands.len != 3) return .{ .held = .wrong_operand_length };
            const mode = operands[0];
            if (mode > 2) return .{ .held = .unrecognized_mode };
            const to: Address = .{ .region = operands[1], .area = operands[2] };
            return .{ .stage = .{ .target = to, .bank = @intFromBool(mode != 0) } };
        },
        // 8009EC18, table 8006BB8C, then EFAC..F13C. Mode 9's
        // literal coordinates are two base-100 values, not u16 LE or
        // four coordinates. FA uses two unused placeholder bytes.
        0x20 => {
            if (operands.len < 2) return .{ .held = .wrong_operand_length };
            const mode = operands[0];
            if (mode > 9) return .{ .held = .unrecognized_mode };
            const scene = operands[1];
            const expanded = mode == 9 and scene != 0xfa;
            if (operands.len != @as(usize, if (expanded) 6 else 4)) return .{ .held = .wrong_operand_length };
            const target: Target = switch (mode) {
                0, 2, 9 => .{ .stage_bank = 1 },
                1, 3 => .{ .stage_bank = 0 },
                4...8 => .{ .current = origin },
                else => unreachable,
            };
            if (target == .current and origin.kind() == .other) return .{ .held = .unsupported_address };
            if (target == .current and scene == 0xfa and origin.kind() == .world) return .{ .held = .missing_world_default };
            const arrival: Arrival = if (scene == 0xfa)
                .area_default
            else if (expanded)
                literal(scene, combine(operands[2], operands[3]), combine(operands[4], operands[5]))
            else
                literal(scene, operands[2], operands[3]);
            return .{ .transfer = .{
                .target = target,
                .arrival = arrival,
                .reset = switch (mode) {
                    0, 1, 9 => .clear,
                    2, 3 => .group_change,
                    else => .keep,
                },
            } };
        },
        else => return .not_route,
    }
}

pub const Facing = enum(u8) { down = 0, up = 1, left = 2, right = 3 };

/// Portable cardinal display label for P09. The expected predicate byte
/// itself is never masked and never encodes arrival direction.
pub fn predicateFacing(raw: u8) ?Facing {
    return if (raw <= 3) @fromBackingInt(@intCast(raw)) else null;
}

/// 8009D1E0..D20C compares current actor+6. In a loaded world section it
/// reads the full observed byte; only the ordinary field path masks the
/// observed byte. The original expected (predicate) byte remains exact.
pub fn matchesPredicateFacing(origin: Address, observed_raw: u8, expected_raw: u8) bool {
    return switch (origin.kind()) {
        .field => observed_raw & 3 == expected_raw,
        .world => observed_raw == expected_raw,
        .other => false,
    };
}

pub const Bounds = struct { axis: enum { x, y }, min_h: u16, max_h: u16 };

/// P01/02 and P1F/20 check inclusive bounds against native signed hero
/// half coordinates. P1F/20 concatenate pairs in base 100, without the
/// signed pixel narrowing performed by the separate action writers.
pub fn predicateBounds(op: u8, args: []const u8) ?Bounds {
    const axis: @FieldType(Bounds, "axis") = switch (op) {
        0x01, 0x1f => .x,
        0x02, 0x20 => .y,
        else => return null,
    };
    const extended = op == 0x1f or op == 0x20;
    if (args.len != @as(usize, if (extended) 4 else 2)) return null;
    const min = if (extended) combine(args[0], args[1]) else @as(u16, args[0]);
    const max = if (extended) combine(args[2], args[3]) else @as(u16, args[1]);
    return if (min <= max) .{ .axis = axis, .min_h = min, .max_h = max } else null;
}

test "direct, default and staged arrival keep original address roles" {
    const t = std.testing;
    const area: Address = .{ .region = 0, .area = 0 };
    const world: Address = .{ .region = 12, .area = 5 };
    try t.expectEqual(@as(?u8, 5), world.worldSection());
    try t.expectEqual(@as(?u8, null), (Address{ .region = 12, .area = 11 }).worldSection());
    const within = decode(area, 0x0c, &.{ 0xfa, 0x80, 0xff });
    try t.expectEqual(Literal{ .scene = 0xfa, .x = 1024, .y = 2040 }, within.transfer.arrival.literal);
    try t.expectEqual(area, within.transfer.target.current);
    try t.expectEqual(Reset.keep, within.transfer.reset);

    const cross = decode(area, 0x23, &.{ 7, 1, 4, 0xfa, 0, 0 });
    try t.expect(cross.transfer.arrival == .area_default);
    try t.expectEqual(Address{ .region = 1, .area = 4 }, cross.transfer.target.explicit);
    try t.expectEqual(Reset.group_change, cross.transfer.reset);
    try t.expectEqual(Hold.missing_world_default, decode(area, 0x0d, &.{ 5, 12, 0, 0xfa, 0, 0 }).held);
    try t.expectEqual(Hold.unrecognized_mode, decode(area, 0x0d, &.{ 1, 1, 1, 1, 1, 1 }).held);
    try t.expectEqual(Hold.wrong_operand_length, decode(area, 0x23, &.{ 5, 1, 1 }).held);
    try t.expectEqual(Hold.wrong_operand_length, decode(area, 0x23, &.{ 5, 1, 1, 1, 0, 0, 0 }).held);
    try t.expectEqual(Stage{ .target = world, .bank = 1 }, decode(area, 0x1f, &.{ 2, 12, 5 }).stage);
    try t.expectEqual(@as(u1, 0), decode(world, 0x1f, &.{ 0, 1, 2 }).stage.bank);
    try t.expectEqual(Stage{ .target = .{ .region = 13, .area = 7 }, .bank = 0 }, decode(world, 0x1f, &.{ 0, 13, 7 }).stage);
    try t.expectEqual(Stage{ .target = .{ .region = 15, .area = 0 }, .bank = 1 }, decode(world, 0x1f, &.{ 1, 15, 0 }).stage);
    try t.expectEqual(Hold.unrecognized_mode, decode(world, 0x1f, &.{ 3, 13, 7 }).held);
    try t.expectEqual(Hold.wrong_operand_length, decode(world, 0x1f, &.{ 1, 13 }).held);
}

test "base-100 branch and signed halfword projection never clamp or guess" {
    const t = std.testing;
    const field: Address = .{ .region = 1, .area = 2 };
    const to_world = decode(field, 0x20, &.{ 9, 0, 2, 87, 1, 71 }).transfer;
    try t.expectEqual(@as(u1, 1), to_world.target.stage_bank);
    try t.expectEqual(Literal{ .scene = 0, .x = 2296, .y = 1368 }, to_world.arrival.literal);
    const wrapped = decode(field, 0x20, &.{ 9, 0, 40, 96, 0, 200 }).transfer.arrival.literal;
    try t.expectEqual(Literal{ .scene = 0, .x = -32768, .y = 1600 }, wrapped);
    try t.expectEqual(Hold.wrong_operand_length, decode(field, 0x20, &.{ 9, 0xfa, 0, 0, 0, 0 }).held);
    try t.expect(decode(field, 0x20, &.{ 9, 0xfa, 0, 0 }).transfer.arrival == .area_default);
    const row: [16]u8 = .{ 0, 0xff, 1, 7, 0, 16, 0xff, 0xff, 0, 0, 0, 0, 0, 0, 0, 0 };
    try t.expectEqual(Default{ .scene = 7, .x = -32768, .y = -8, .group = 0xff }, try Default.fromRow(&row));
    try t.expectError(error.InvalidAreaDefault, Default.fromRow(row[0..8]));
}

test "world rectangle and trigger facing stay separate from arrival" {
    const t = std.testing;
    try t.expectEqual(@as(?Facing, .right), predicateFacing(3));
    try t.expect(predicateFacing(7) == null);
    try t.expect(matchesPredicateFacing(.{ .region = 0, .area = 0 }, 7, 3));
    try t.expect(!matchesPredicateFacing(.{ .region = 12, .area = 0 }, 7, 3));
    try t.expect(matchesPredicateFacing(.{ .region = 12, .area = 0 }, 7, 7));
    try t.expectEqual(Bounds{ .axis = .x, .min_h = 103, .max_h = 287 }, predicateBounds(0x1f, &.{ 1, 3, 2, 87 }).?);
    try t.expect(predicateBounds(0x02, &.{ 10, 9 }) == null);
}
