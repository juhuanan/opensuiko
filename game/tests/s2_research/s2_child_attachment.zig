//! Original ordinary contact transforms, offscreen. The actor publishes its
//! depth during its real actor pass (CFDA0); the new pose selected later in
//! BE434 supplies the signed PLAY attachment. Neither is a screen-space guess.
const std = @import("std");
pub const camera = @import("battle_camera");
const q12 = camera.q12;
/// Resident S2 rotation coefficients (signed GTE halfwords) and inverse
/// focus folded into translation, assuming the neutral local backdrop node.
pub const ViewBasis = struct { rotation: [9]i32, translation: [3]i32 };
pub fn viewBasis(view: camera.Block) ViewBasis {
    const rot = q12.rotationMatrix(sincos(view.angles[0]), sincos(view.angles[1]), sincos(view.angles[2]));
    var scaled: [9]i32 = undefined;
    for (&scaled, rot, 0..) |*m, r, i| {
        const x = r * view.scale[i % 3] >> 12;
        // Resident GTE matrix fields are signed halfwords.
        m.* = @as(i16, @truncate(x));
    }
    const inv = [3]i32{ -view.focus[0], -view.focus[1], -view.focus[2] };
    const eye = q12.transformPoint(i32, scaled, view.translation, inv);
    return .{ .rotation = scaled, .translation = eye };
}

pub const DepthInputs = struct { bias: i8, fixed: u16 };
pub const Sample = struct {
    owner: *const camera.ActorController,
    pose: camera.Block,
    world: [3]i16,
    inputs: DepthInputs,
    depth: u16,
    pass: usize,

    pub fn capture(controller: *const camera.ActorController, pos: [3]i32, input: DepthInputs, pass: usize) !Sample {
        const view = controller.sample();
        try view.validate();
        const world = worldOf(pos);
        const basis = viewBasis(view);
        const pt = q12.transformPoint(i32, basis.rotation, basis.translation, .{ world[0], world[1], world[2] });
        const depth: u16 = if (input.fixed != 0) input.fixed else @intCast(std.math.clamp((std.math.clamp(pt[2], 0, 65535) >> 3) + input.bias, 7, 498));
        return .{ .owner = controller, .pose = view, .world = world, .inputs = input, .depth = depth, .pass = pass };
    }
    pub fn live(self: Sample, controller: *const camera.ActorController, pos: [3]i32, input: DepthInputs, pass: usize) bool {
        return self.owner == controller and self.pass == pass and std.meta.eql(self.inputs, input) and std.meta.eql(self.world, worldOf(pos)) and std.meta.eql(self.pose, controller.sample());
    }
    /// CF268(mode=0): independent truncation of signed depth-scaled offsets,
    /// pitch, then negative Z rotation of the vertical component. Only the
    /// final native signed-halfword world result is passed to D2ED4.
    pub fn locate(self: Sample, pair: [2]i8) [3]i16 {
        const depth: i32 = self.depth;
        const u: i16 = @truncate(@divTrunc(@as(i32, pair[0]) * 8 * depth, 1024));
        const v: i16 = @truncate(@divTrunc(-@as(i32, pair[1]) * 8 * depth, 1024));
        const pitch = sincos(self.pose.angles[0]);
        const yaw = sincos(self.pose.angles[2] + 1024);
        const vz: i16 = @truncate((@as(i32, v) * pitch[0]) >> 12);
        const vx: i16 = @truncate((@as(i32, v) * pitch[1]) >> 12);
        const x = (vx * yaw[1] >> 12) + (u * yaw[0] >> 12);
        const y = (vx * -yaw[0] >> 12) + (u * yaw[1] >> 12);
        return .{ @truncate(@as(i32, self.world[0]) + x), @truncate(@as(i32, self.world[1]) + y), @truncate(@as(i32, self.world[2]) + vz) };
    }
};
fn worldOf(p: [3]i32) [3]i16 {
    return .{ @truncate(p[0] >> 12), @truncate(p[1] >> 12), @truncate(p[2] >> 12) };
}
/// Quantization of the measured S2 4096-position sine/cosine tables, not the
/// S1 camera's table. The strict source test compares every integer pair.
fn sine(n: i32) i32 {
    const turn: u12 = @truncate(@as(u32, @bitCast(n)));
    return @intFromFloat(@round(@sin(@as(f64, @floatFromInt(turn)) * (2.0 * std.math.pi / 4096.0)) * 4096.0));
}
pub fn sincos(n: i32) [2]i32 {
    return .{ sine(n), sine(n +% 1024) };
}
