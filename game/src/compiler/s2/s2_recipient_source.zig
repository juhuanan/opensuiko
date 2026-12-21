//! Decode the ORIGINAL action boundaries. Op46 is nine words; a following
//! op48 uses a different pool and a different pair of random ranges.
const std = @import("std");
const ty = @import("s2_ordinary_formations").feedback.recipient;
fn half(d: []const u8, i: usize) !u16 {
    if (i > d.len or d.len - i < 2) return error.InvalidS2RecipientSource;
    return std.mem.readInt(u16, d[i..][0..2], .little);
}
fn word(d: []const u8, i: usize) !u32 {
    if (i > d.len or d.len - i < 4) return error.InvalidS2RecipientSource;
    return std.mem.readInt(u32, d[i..][0..4], .little);
}
fn small(d: []const u8, i: usize) !u8 {
    return std.math.cast(u8, try half(d, i)) orelse error.InvalidS2RecipientSource;
}
fn signed(d: []const u8, i: usize) !i16 {
    return @bitCast(try half(d, i));
}
fn array(comptime n: usize, d: []const u8, i: usize) ![n]i16 {
    var v: [n]i16 = undefined;
    for (&v, 0..) |*x, k| x.* = try signed(d, i + k * 2);
    return v;
}
fn mask(d: []const u8, p: usize) !ty.Mask {
    const set = try half(d, p + 2);
    const other = try half(d, p + 4);
    if (set > 1 or other > 1) return error.InvalidS2RecipientSource;
    return .{ .set = set == 1, .other = other == 1, .bits = try half(d, p + 6) };
}
pub fn indexedBefore(a: std.mem.Allocator, raw: []const u8, base: u32, table: usize, count: usize, id: u8, following: ?usize) !?ty.Plan {
    if (count <= id or count > 256) return null;
    const ptr = try word(raw, table + 4 * @as(usize, id));
    if (ptr < base or ptr & 1 != 0) return error.InvalidS2RecipientSource;
    const start = ptr - base;
    if (start >= raw.len) return error.InvalidS2RecipientSource;
    var end = raw.len;
    if (following) |limit| if (limit > start) {
        end = @min(end, limit);
    };
    if (table > start) end = @min(end, table);
    for (0..count) |ix| {
        const p = try word(raw, table + ix * 4);
        if (p < base or p & 1 != 0 or p - base >= raw.len) return error.InvalidS2RecipientSource;
        if (p > ptr) end = @min(end, p - base);
    }
    const d = raw[0..end];
    var at: usize = start;
    var steps: std.ArrayList(ty.Step) = .empty;
    while (steps.items.len < 256) {
        const op = try half(d, at);
        const width: usize = switch (op) {
            0, 1, 2, 9, 13, 18, 27 => 1,
            3, 12, 14, 16, 23, 24, 25, 26, 43, 44, 45 => 2,
            21, 33, 42 => 3,
            17, 34, 38, 40 => 4,
            48 => 6,
            32 => 7,
            10, 46 => 9,
            else => return null,
        };
        if (width * 2 > d.len - at) return error.InvalidS2RecipientSource;
        const arg: ty.Op = switch (op) {
            0, 1 => .{ .halt = @intCast(op) },
            2 => .retire_object,
            14 => .{ .drawable_14 = try half(d, at + 2) },
            16 => .{ .drawable_16 = try half(d, at + 2) },
            17 => .{ .rgb = .{ try small(d, at + 2), try small(d, at + 4), try small(d, at + 6) } },
            18 => .reset_rgb,
            23 => .{ .material_23 = try half(d, at + 2) },
            24 => .{ .material_24 = try half(d, at + 2) },
            25 => .{ .visibility_25 = try half(d, at + 2) },
            40 => .{ .actor_flags = try mask(d, at) },
            3 => .{ .delay = try half(d, at + 2) },
            9 => .wait_motion,
            10 => .{ .motion = .{ .mode = try small(d, at + 2), .ticks = try half(d, at + 4), .parameters = try array(6, d, at + 6) } },
            12 => .{ .sequence = try small(d, at + 2) },
            13 => .wait_sequence,
            21 => .{ .object_offset = try array(2, d, at + 2) },
            26 => .{ .tint = try half(d, at + 2) },
            27 => .reset_tint,
            32 => .{ .child = .{ .group = try small(d, at + 2), .selector_word = try half(d, at + 4), .resource = try half(d, at + 6), .offset = try array(2, d, at + 8), .delay = try small(d, at + 12) } },
            33 => .{ .queue_number = .{ try half(d, at + 2), try half(d, at + 4) } },
            34 => .{ .signal = try mask(d, at) },
            38 => .{ .busy = try mask(d, at) },
            42 => if (try half(d, at + 2) == 1 and try half(d, at + 4) == 8) .bind_number else return null,
            43 => .{ .phase = try half(d, at + 2) },
            44 => .{ .wait_phase = try half(d, at + 2) },
            45 => .{ .sound = try half(d, at + 2) },
            46 => .{ .spray = .{ .count = try small(d, at + 2), .profile = try small(d, at + 4), .shape = try small(d, at + 6), .magnitude = try array(2, d, at + 8), .offset = try array(3, d, at + 12) } },
            48 => .{ .plume = .{ .count = try small(d, at + 2), .angles = try small(d, at + 4), .palette = try small(d, at + 6), .radius = try signed(d, at + 8), .parameter = try signed(d, at + 10) } },
            else => unreachable,
        };
        try steps.append(a, .{ .word = @intCast((at - start) / 2), .op = arg });
        at += width * 2;
        if (arg == .halt) {
            const out: ty.Plan = .{ .program = start, .steps = try steps.toOwnedSlice(a) };
            out.validate(raw.len) catch |err| switch (err) {
                error.InvalidS2RecipientPlan => return err,
                else => return null,
            };
            return out;
        }
    }
    return error.InvalidS2RecipientSource;
}
