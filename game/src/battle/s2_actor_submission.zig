//! Neutral ordinary actor packet arithmetic. No clock or framebuffer claim.
const std = @import("std");
const frames = @import("s2_loss_frame.zig");
const light = @import("s2_loss_lighting.zig");
const attachment = @import("s2_child_attachment.zig");

pub const Sampling = enum { tight, unbound };
pub const Quad = struct {
    xy: [4][2]i16,
    uv: [4][2]u8,
    sampling: Sampling,
};

/// C5D7C..A8 uses RTPS of the focus-height reference rather than per-actor
/// depth. CFEC4..CFFA0 uses camera X scale for both distinct base axes.
pub fn scale(reference_sz: u16, camera_x: i32, base: [2]u16, zoom_q12: i32) ![2]u16 {
    const z: u32 = if (reference_sz >= 1022 and reference_sz <= 1026) 1024 else reference_sz;
    const divisor = z >> 2;
    const zoom = zoom_q12 >> 12;
    if (camera_x <= 0 or zoom <= 0) return error.UnboundS2ActorScale;
    var out: [2]u16 = undefined;
    for (&out, base) |*dst, b| {
        const product = @as(i64, b) * camera_x;
        if (product > std.math.maxInt(i32)) return error.UnboundS2ActorScale;
        const axis = if (divisor == 0) 4096 else @divTrunc(product, @as(i64, divisor));
        const scaled = axis * zoom;
        if (scaled > std.math.maxInt(u32)) return error.UnboundS2ActorScale;
        dst.* = std.math.cast(u16, scaled >> 16) orelse return error.UnboundS2ActorScale;
        if (dst.* == 0) return error.UnboundS2ActorScale;
    }
    return out;
}

const Axis = struct { xy: [2]i16, uv: [2]u8, tight: bool };

fn partAxis(anchor: i16, origin: i16, extent: u16, tex: u8, bias: u8, axis: u16, unit_extent_uv: bool, whole_flip: bool, part_flip: bool) !Axis {
    if (extent == 0 or extent > 128 or @as(u16, tex) + extent > 128 or (bias != 0 and bias != 128) or axis == 0)
        return error.UnboundS2ActorPart;
    // 78764..78858 floors each signed edge separately, then mirrors.
    const first = @as(i64, origin) * axis;
    const last = (@as(i64, origin) + extent) * axis;
    // Native uses signed 32-bit product low words; reject wrap.
    if (std.math.cast(i32, first) == null or std.math.cast(i32, last) == null) return error.UnboundS2ActorPart;
    var near: i32 = @intCast(first >> 12);
    var far: i32 = @intCast(last >> 12);
    if (whole_flip) {
        near = -near;
        far = -far;
    }
    if (part_flip) std.mem.swap(i32, &near, &far);
    near += anchor;
    far += anchor;

    var u: i32 = @as(i32, tex) + bias;
    var span: i32 = if (unit_extent_uv) extent else extent - 1;
    const reversed = far < near;
    // 78AE4/78B48 adjust the author near UV for a negative screen span.
    if (reversed) {
        u -= 1;
        if (u < 0) {
            u = 0;
            near -= 1;
            far -= 1;
        }
    }
    // 78BAC..C6C shrink the author far edge to avoid GPU page wrap.
    if (u + span >= 256) {
        span -= 1;
        far += if (reversed) @as(i32, 1) else -1;
    }
    span = std.math.clamp(span, 0, 127); // 78C70..CC
    if (near < -1024 or near > 1023 or far < -1024 or far > 1023 or
        near == far or u < 0 or u + span > 255) return error.UnboundS2ActorPart;
    return .{
        .xy = .{ @intCast(near), @intCast(far) },
        .uv = .{ @intCast(u), @intCast(u + span) },
        .tight = axis == 4096 and !whole_flip and !part_flip and far - near == span,
    };
}

/// Zero-angle 78270, vertices in author TL/TR/BL/BR packet order. A tight
/// result only borrows source-local pixels in positive unit orientation:
/// the original high UV clamp can cut its last row or column. Other valid
/// packet geometry is reported but does not authorize sampling tight art.
pub fn quad(anchor: [2]i16, part: anytype, uv_bias: [2]u8, axes: [2]u16, flip: [2]bool) !Quad {
    if (part.flags & ~@as(u8, 3) != 0) return error.UnboundS2ActorPart;
    const source = part.native orelse return error.UnboundS2ActorPart;
    const unit_extent_uv = axes[0] < 8192; // X selects both UV spans.
    const x = try partAxis(anchor[0], part.origin[0], part.size[0], source.uv[0], uv_bias[0], axes[0], unit_extent_uv, flip[0], part.flags & 2 != 0);
    const y = try partAxis(anchor[1], part.origin[1], part.size[1], source.uv[1], uv_bias[1], axes[1], unit_extent_uv, flip[1], part.flags & 1 != 0);
    return .{
        .xy = .{ .{ x.xy[0], y.xy[0] }, .{ x.xy[1], y.xy[0] }, .{ x.xy[0], y.xy[1] }, .{ x.xy[1], y.xy[1] } },
        .uv = .{ .{ x.uv[0], y.uv[0] }, .{ x.uv[1], y.uv[0] }, .{ x.uv[0], y.uv[1] }, .{ x.uv[1], y.uv[1] } },
        .sampling = if (x.tight and y.tight) .tight else .unbound,
    };
}

pub const Neutral = struct {
    sprite: light.Sprite,
    world: [3]i16,
    base: [2]u16,
    zoom_q12: i32,
    flip: [2]bool,
    rgb: [3]u8,
    depth: attachment.DepthInputs,
};

/// Existing bounded loss route only. CFBCC/773BC defaults are preserved by
/// the admitted tracks, P8 explicitly clears override/offsets, and the
/// publication excludes the enemy P7 path that changes mode and RGB.
pub fn selectNeutral(h: anytype, q: anytype, request: frames.Request, compact: u8) !Neutral {
    if (!std.meta.eql(request, try h.pendingFrame(q, request.callback))) return error.StaleS2ActorSubmission;
    const published = try h.lighting.published(q);
    if (compact >= published.len or h.lighting.cleared_at.? >= request.previous_submission)
        return error.UnboundS2ActorSubmission;
    const live = published[compact];
    const prior = live.row.depth_inputs orelse return error.UnboundS2ActorSubmission;
    // Compact bit4 can contribute nested semitransparency at BF9AC..B4.
    if (live.row.flags & 7 != 3 or live.row.tint != null or live.control0 != 0 or
        prior.bias != 0 or prior.fixed != 0 or !std.meta.eql(live.row.object_offset, [2]i16{ 0, 0 }) or
        !std.meta.eql(live.rgb, [3]u8{ 128, 128, 128 }))
        return error.UnboundS2ActorSubmission;
    const g = q.source.b.area.ground(q.source.b.encounter.*) orelse return error.UnboundS2ActorSubmission;
    var world: [3]i16 = undefined;
    for (&world, live.sprite.position_q12) |*p, v| p.* = std.math.cast(i16, v >> 12) orelse return error.UnboundS2ActorSubmission;
    // Qualify the actual BF958/BF978 publication, not a renderer-side terrain
    // correction or a lifted/flying prior.
    if (world[2] != try g.at(world[0], world[1])) return error.UnboundS2ActorSubmission;
    return .{
        .sprite = live.sprite,
        .world = world,
        .base = @splat(4096),
        .zoom_q12 = 4096 << 12,
        .flip = @splat(false),
        .rgb = live.rgb,
        .depth = prior,
    };
}

const TestPart = struct { origin: [2]i16, size: [2]u16, flags: u8 = 0, native: ?struct { uv: [2]u8 } };

test "positive unit packet trims source page edges before sampling" {
    const t = std.testing;
    const p = TestPart{ .origin = .{ -36, -26 }, .size = .{ 56, 48 }, .native = .{ .uv = .{ 72, 80 } } };
    const z = try scale(1023, 4096, .{ 4096, 4096 }, 4096 << 12);
    try t.expectEqual([2]u16{ 4096, 4096 }, z);
    const a = try quad(.{ 0, 0 }, p, .{ 128, 0 }, z, .{ false, false });
    try t.expectEqual([4][2]i16{ .{ -36, -26 }, .{ 19, -26 }, .{ -36, 22 }, .{ 19, 22 } }, a.xy);
    try t.expectEqual([4][2]u8{ .{ 200, 80 }, .{ 255, 80 }, .{ 200, 128 }, .{ 255, 128 } }, a.uv);
    try t.expectEqual(Sampling.tight, a.sampling);
    const b = try quad(.{ 0, 0 }, p, .{ 0, 128 }, z, .{ false, false });
    try t.expectEqual([2]i16{ 20, 21 }, b.xy[3]);
    try t.expectEqual([2]u8{ 128, 255 }, b.uv[3]);
}

test "mirror and large scale retain packet geometry but hold tight sampling" {
    const t = std.testing;
    const p = TestPart{ .origin = .{ -4, 0 }, .size = .{ 8, 4 }, .native = .{ .uv = .{ 0, 0 } } };
    const r = try quad(.{ 0, 0 }, p, .{ 0, 0 }, .{ 4096, 4096 }, .{ true, false });
    try t.expectEqual([2]i16{ 3, 0 }, r.xy[0]);
    try t.expectEqual([2]i16{ -5, 0 }, r.xy[1]);
    try t.expectEqual([2]u8{ 0, 0 }, r.uv[0]);
    try t.expectEqual(Sampling.unbound, r.sampling);
    const wide = try quad(.{ 0, 0 }, p, .{ 0, 0 }, .{ 8192, 4096 }, .{ false, false });
    try t.expectEqual([2]i16{ 8, 4 }, wide.xy[3]);
    try t.expectEqual([2]u8{ 7, 3 }, wide.uv[3]);
    try t.expectEqual(Sampling.unbound, wide.sampling);
    var unknown = p;
    unknown.native = null;
    try t.expectError(error.UnboundS2ActorPart, quad(.{ 0, 0 }, unknown, .{ 0, 0 }, .{ 4096, 4096 }, .{ false, false }));
}
