//! Screen-space secondary tile work from the 800DA33C ordinary battle lane.
const std = @import("std");

pub const Proof = struct {
    update_code: u32,
    setup_code: u32,
    submit_code: u32 = 0x800da33c,

    pub fn validate(p: Proof, width: u16, height: u16, flags: u8) !void {
        if (width != 8 or height != 4 or flags != 0x81 or p.update_code == 0 or
            (p.update_code | p.setup_code) & 3 != 0 or p.submit_code != 0x800da33c or
            (@as(u64, p.setup_code) != @as(u64, p.update_code) + 0x2a0 and
                @as(u64, p.setup_code) != @as(u64, p.update_code) + 0x2b0))
            return error.UnboundS2SecondaryProjection;
    }
};

/// Supply the retained DDB6C/DDA9C Q12 values at angle 1024-yaw.
pub fn horizonVector(cosine: i16, sine: i16) [3]i16 {
    return .{ @intCast((@as(i32, cosine) * 9) >> 5), @intCast((@as(i32, sine) * 9) >> 5), -64 };
}

pub const Inputs = struct {
    enabled: bool,
    yaw: i16,
    projected_y: i16, // actual signed SXY2.y from RTPS of horizonVector
    draw_offset: [2]i16,
    source_rgb: [3]u8,
    gain: i16,
    ot_bias: i32,
};
pub const Piece = struct {
    kind: enum { sprite, ft4_strip },
    cell: u8,
    xy: [2]i32,
    local_uv: [2]u8,
    width: u8,
    height: u8,
};

/// The native tile geometry does not imply the live enable, tint or OT.
pub const Geometry = struct {
    xy: [2]i32,
    scroll: [2]u8,
    height: u8,
    x: u16 = 0,
    y: u8 = 0,

    pub fn fromProjection(yaw: i16, projected_y: i16, draw_offset: [2]i16) Geometry {
        const horizon: u8 = @intCast(std.math.clamp(projected_y +% 120, 0, 128));
        return .{
            .xy = .{ @as(i32, draw_offset[0]) - 160, @as(i32, draw_offset[1]) + projected_y - horizon },
            .scroll = .{ @intCast(@mod(yaw +% 808, 256)), horizon % 128 },
            .height = 128 - horizon,
        };
    }

    /// DA33C constructs rows top-to-bottom, each left-to-right. An odd
    /// initial U uses a one-pixel FT4 before the even-width SPRT.
    pub fn next(p: *Geometry) ?Piece {
        if (p.y >= p.height) return null;
        const u: u8 = p.scroll[0] +% @as(u8, @truncate(p.x));
        const v: u8 = (p.scroll[1] +% p.y) & 127;
        const lu = u & 31;
        const lv = v & 31;
        const strip = p.x == 0 and lu & 1 != 0;
        const width: u8 = if (strip) 1 else @intCast(@min(320 - p.x, 32 - lu));
        const height = @min(p.height - p.y, 32 - lv);
        const out: Piece = .{
            .kind = if (strip) .ft4_strip else .sprite,
            .cell = (v >> 5) * 8 + (u >> 5),
            .xy = .{ p.xy[0] + p.x, p.xy[1] + p.y },
            .local_uv = .{ lu, lv },
            .width = width,
            .height = height,
        };
        p.x += width;
        if (p.x == 320) {
            p.x = 0;
            p.y += height;
        }
        return out;
    }
};

/// D3710 applies the live gain; the area wrapper masks low color bits.
/// No enable, geometry or ordering-table state is implied by the color.
pub fn setupTint(rgb: [3]u8, raw_gain: i16) [3]u8 {
    const gain: u16 = @intCast(std.math.clamp(raw_gain, 128, 1024));
    var tint: [3]u8 = undefined;
    for (&tint, rgb) |*d, c| d.* = @as(u8, @intCast((@as(u32, c) * gain) >> 10)) & 0xf8;
    return tint;
}

pub const Plan = struct {
    ot_bucket: i32,
    tint: [3]u8,
    geometry: Geometry,

    pub fn open(i: Inputs) !?Plan {
        if (!i.enabled) return null;
        const bias = std.math.add(i32, 510, i.ot_bias) catch return error.UnboundS2SecondaryProjection;
        if (bias < 0) return error.UnboundS2SecondaryProjection;
        return .{
            .ot_bucket = bias,
            .tint = setupTint(i.source_rgb, i.gain),
            .geometry = Geometry.fromProjection(i.yaw, i.projected_y, i.draw_offset),
        };
    }

    pub fn next(p: *Plan) ?Piece {
        return p.geometry.next();
    }
};

test "secondary band wraps native UV and emits clipped odd first strip" {
    const inputs: Inputs = .{
        .enabled = true,
        .yaw = -777, // scroll +31
        .projected_y = -119, // vertical scroll +1
        .draw_offset = .{ 160, 120 },
        .source_rgb = .{ 255, 128, 64 },
        .gain = 512,
        .ot_bias = -1,
    };
    var plan = (try Plan.open(inputs)).?;
    try std.testing.expectEqual(@as(i32, 509), plan.ot_bucket);
    try std.testing.expectEqual([3]u8{ 120, 64, 32 }, plan.tint);
    var geometry = Geometry.fromProjection(inputs.yaw, inputs.projected_y, inputs.draw_offset);
    try std.testing.expectEqual(@as(u8, 127), geometry.height);
    try std.testing.expectEqual([2]i32{ 0, 0 }, geometry.xy);
    try std.testing.expectEqual([2]u8{ 31, 1 }, geometry.scroll);
    const first = plan.next().?;
    try std.testing.expectEqual(first, geometry.next().?);
    try std.testing.expectEqual(Piece{ .kind = .ft4_strip, .cell = 0, .xy = .{ 0, 0 }, .local_uv = .{ 31, 1 }, .width = 1, .height = 31 }, first);
    try std.testing.expectEqual(Piece{ .kind = .sprite, .cell = 1, .xy = .{ 1, 0 }, .local_uv = .{ 0, 1 }, .width = 32, .height = 31 }, plan.next().?);
    var count: u32 = @as(u32, first.width) * first.height + 32 * 31;
    while (plan.next()) |piece| count += @as(u32, piece.width) * piece.height;
    try std.testing.expectEqual(@as(u32, 320 * 127), count);
    var exhausted = (try Plan.open(.{ .enabled = true, .yaw = 0, .projected_y = 8, .draw_offset = .{ 0, 0 }, .source_rgb = .{ 0, 0, 0 }, .gain = 128, .ot_bias = 0 })).?;
    try std.testing.expectEqual(@as(?Piece, null), exhausted.next());
}
