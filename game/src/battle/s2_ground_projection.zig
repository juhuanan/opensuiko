//! Centered geometry for the observed, stationary native shot zero of the
//! authenticated ordinary backdrop layout. This isn't a captured display: draw
//! offset, other area passes and last submitted frame belong to their owners.
//! 6E000 initializes 320×240 mode 4; DC79C sets buffer Y=0/240.
//! DC83C/DC18C use DRAWENV center (160,120+buffer Y) via D756C→GP0 E5,
//! not GTE OFX/OFY (C6388 zeroes those). Clip bounds are the actual page's
//! inclusive pixel rectangle, conceptually x=-160..159, y=-120..119.
//! The source terrain rejects coarse patches outside inclusive ±160/±120;
//! the primary packet pass also rejects disjoint X bounds.
//! DDC48/54 program ZSF3=341 and ZSF4=256. Primary AVSZ3/4 derive
//! OTZ from the respective depth FIFO and use clamp(OTZ >> 3, 0, 127).
//! DCF2C→D73F4→D83D8 clears the local OT using reverse DMA6; DCF8C
//! splices head 127 into main slot 505 and chain tail to the previous link.
//! Ascending native packet emission prepends to each bucket; the GPU
//! consumes buckets 127 to 0, newest packet first within the bucket.
const std = @import("std");
const camera = @import("battle_camera");
const forms = @import("s2_ordinary_formations");
const attachment = @import("s2_child_attachment.zig");

pub const Vertex = struct { xy: [2]i16, sz: u16, geometry_flags: u32 };
pub const Triangle = struct { vertices: [3]Vertex, geometry_flags: u32 };

const settled: camera.Block = .{
    .angles = .{ 1120, 0, -808 },
    .scale = @splat(4096),
    .focus = .{ 0, 0, 50 },
    .translation = .{ 0, 0, 1024 },
};
const raw_channels: [9]i16 = .{ 1120, 0, -808, 4096, 4096, 4096, 0, 0, 50 };

pub const Projection = struct {
    owner: *const camera.ActorController,
    ground: *const forms.Ground,
    ready: *const forms.backdrop.Ready,
    basis: attachment.ViewBasis, // neutral +192; inverse +112 is folded

    /// Not a reset request. Accept the borrowing runtime's already-settled
    /// source pose, including its exact fixed-point position. A zero-motion
    /// 30-tick D40E4 reissue is safe even while its counters are nonzero.
    /// The selected ground descriptor and shot must come from the same owner.
    pub fn fromSettledDefault(owner: *const camera.ActorController, ground: *const forms.Ground, ready: *const forms.backdrop.Ready) !Projection {
        const material = if (ground.material) |*m| m else return error.UnboundS2GroundCamera;
        // An identical-looking manifest from another Ground is not a borrow
        // of this area's resident backdrop. Native topology qualifies the
        // original C/D normal resolver, not an arbitrary height mesh.
        if (ready.manifest != material or material.native_topology == null) return error.UnboundS2GroundCamera;
        try ground.validate();
        const shot = ground.default_shot orelse return error.UnboundS2GroundCamera;
        if (shot.flags != 4 or !std.meta.eql(shot.channels, raw_channels)) return error.UnboundS2GroundCamera;
        try checkPose(owner);
        return .{ .owner = owner, .ground = ground, .ready = ready, .basis = attachment.viewBasis(owner.sample()) };
    }

    pub fn ensureLive(p: Projection, owner: *const camera.ActorController) !void {
        if (p.owner != owner) return error.UnboundS2GroundCamera;
        const now = try fromSettledDefault(owner, p.ground, p.ready);
        if (!std.meta.eql(p.basis, now.basis)) return error.UnboundS2GroundCamera;
    }

    fn checkPose(owner: *const camera.ActorController) !void {
        const anchor = try camera.ActorController.init(settled);
        if (!std.meta.eql(owner.current, anchor.current) or !std.meta.eql(owner.target, anchor.target) or
            !std.meta.eql(owner.velocity, anchor.velocity)) return error.UnboundS2GroundCamera;
    }

    /// Geometry of centered RTPS. c26=1024 (C6390->DC8BC->DE9FC).
    /// The 682 passed to DC78C is a separate software value, not c26.
    /// Excludes depth-cue MAC0/IR0 writes, which don't affect SXY/SZ.
    /// DDC68–78 fix DQA=-4194,DQB=0x01400000 and the reciprocal is
    /// ≤0x1ffff, so depth cue cannot set overflow/FLAG sign; IR0 clamp
    /// bit 12 is outside the summary mask. Thus the primary RTPT c31
    /// sign test (VB17 80111300..14) is valid with geometry flags.
    pub fn vertex(p: Projection, world: [3]i16) Vertex {
        return project(p.basis, world);
    }

    /// RTPT emits all three FIFO results; projection flags accumulate over
    /// vertices and are not merely the third RTPS's flags. The room's fourth
    /// vertex uses a fresh RTPS (VB17 80111A14/80111A50).
    pub fn triangle(p: Projection, world: [3][3]i16) Triangle {
        const v = [3]Vertex{ p.vertex(world[0]), p.vertex(world[1]), p.vertex(world[2]) };
        return .{ .vertices = v, .geometry_flags = v[0].geometry_flags | v[1].geometry_flags | v[2].geometry_flags };
    }

    fn project(basis: attachment.ViewBasis, world: [3]i16) Vertex {
        var flags: u32 = 0;
        var ir: [3]i32 = undefined;
        var mac: [3]i32 = undefined;
        for (0..3) |i| {
            var m = @as(i64, basis.translation[i]) << 12;
            for (0..3) |j| m += @as(i64, basis.rotation[i * 3 + j]) * world[j];
            // For this matrix and signed V registers, 44-bit cannot overflow.
            mac[i] = @intCast(m >> 12);
            ir[i] = std.math.clamp(mac[i], -32768, 32767);
            if (ir[i] != mac[i]) flags |= @as(u32, 1) << @as(u5, @intCast(24 - i));
        }
        const depth = std.math.clamp(mac[2], 0, 65535);
        if (depth != mac[2]) flags |= 1 << 18;
        if (depth <= 512) flags |= 1 << 17;
        const q = quotient(@intCast(depth));
        var xy: [2]i16 = undefined;
        for (&xy, 0..) |*v, i| {
            const accumulator = @as(i64, q) * ir[i];
            if (accumulator > std.math.maxInt(i32)) flags |= 1 << 16;
            if (accumulator < std.math.minInt(i32)) flags |= 1 << 15;
            const screen = accumulator >> 16;
            const clamped = std.math.clamp(screen, -1024, 1023);
            if (screen != clamped) flags |= @as(u32, 1) << @as(u5, @intCast(14 - i));
            v.* = @intCast(clamped);
        }
        if (flags & 0x7f87e000 != 0) flags |= 0x80000000;
        return .{ .xy = xy, .sz = @intCast(depth), .geometry_flags = flags };
    }
};

/// GTE's unsigned reciprocal refinement, not a floating divide or flooring H/z.
fn quotient(z: u16) u32 {
    if (z <= 512) return 0x1ffff;
    const shift: u5 = @intCast(@clz(z));
    const d: i64 = @as(i64, z) << @as(u6, shift);
    const n: i64 = @as(i64, 1024) << @as(u6, shift);
    const index = (d - 0x7fc0) >> 7;
    const u = @max(0, ((@divTrunc(0x40000, index + 0x100) + 1) >> 1) - 0x101) + 0x101;
    const corrected = (0x2000080 - d * u) >> 8;
    const reciprocal = (0x80 + corrected * u) >> 8;
    return @intCast(@min(0x1ffff, (n * reciprocal + 0x8000) >> 16));
}

test "selected backdrop shot is neither a guessed pose nor permission to advance it" {
    const t = std.testing;
    var cam = try camera.ActorController.init(settled);
    try Projection.checkPose(&cam);
    const basis = attachment.viewBasis(cam.sample());
    // DF05C source pairs: (4052,-601), (0,4096), (-3873,1332).
    try t.expectEqual([9]i32{ 1332, 3873, 0, 568, -196, -4052, -3832, 1317, -601 }, basis.rotation);
    try t.expectEqual([3]i32{ 0, 49, 1031 }, basis.translation);
    try t.expectEqualDeep(Vertex{ .xy = .{ 0, 48 }, .sz = 1031, .geometry_flags = 0 }, Projection.project(basis, .{ 0, 0, 0 }));
    try t.expectEqualDeep(Vertex{ .xy = .{ 0, -2 }, .sz = 1023, .geometry_flags = 0 }, Projection.project(basis, .{ 0, 0, 50 }));
    try t.expect(Projection.project(basis, .{ 2000, 0, 0 }).geometry_flags & (1 << 17) != 0);
    cam.current[0][2] += 1; // still floors to the same authored command pose
    try t.expectError(error.UnboundS2GroundCamera, Projection.checkPose(&cam));
}
