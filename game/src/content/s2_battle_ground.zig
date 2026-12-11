//! Native terrain used by actor motion, not the displayed backdrop bitmap.
const std = @import("std");
pub const Shot = struct {
    table: u32,
    entry: u32,
    transform: u32,
    flags: u32,
    channels: [9]i16,
    pub fn validate(s: Shot) !void {
        if (s.table == 0 or s.entry == 0 or s.transform == 0 or (s.table | s.entry) & 3 != 0 or s.transform & 1 != 0) return error.InvalidS2OrdinaryShot;
    }
};
pub const Ground = struct {
    material: ?@import("s2_battle_backdrop.zig").Material = null,
    // Native backdrop camera list[0]; not necessarily the shatter initializer's camera.
    default_shot: ?Shot = null,
    source: u32,
    vertex_source: u32,
    width: u8,
    height: u8,
    origin: u16,
    vertices: []const [3]i16,
    pub fn validate(g: Ground) !void {
        if (g.material) |m| {
            try m.checkGround(g.source, g.width, g.height);
            if (m.native_topology) |proof| {
                if (proof.vertex_source != g.vertex_source) return error.UnboundS2BackdropTopology;
            }
        }
        if (g.default_shot) |shot| try shot.validate();
        if (g.source == 0 or g.vertex_source == 0 or g.width == 0 or g.height == 0 or g.width > 64 or g.height > 64 or g.vertices.len != (@as(usize, g.width) + 1) * (@as(usize, g.height) + 1) or g.origin >= g.vertices.len or g.vertices[g.origin][0] != 0 or g.vertices[g.origin][1] != 0) return error.InvalidS2Ground;
        for (g.vertices[0..g.origin]) |v| if (v[0] == 0 and v[1] == 0) return error.InvalidS2Ground;
    }
    // 800D3210: signed coordinates; negative exact multiples of 64 fall in
    // the preceding cell too. Native multiplies in 32 bits (not float).
    pub fn at(g: Ground, x: i32, y: i32) !i32 {
        if (x < -511 or x > 511 or y < -191 or y > 191) return 0;
        const cx = @divTrunc(x, 64) - @as(i32, @intFromBool(x < 0));
        const cy = @divTrunc(y, 64) - @as(i32, @intFromBool(y < 0));
        const i = @as(i32, g.origin) + cx * (@as(i32, g.width) + 1) + cy;
        if (i < 0 or @as(usize, @intCast(i)) + g.width + 1 >= g.vertices.len) return error.UnboundS2GroundCell;
        const a = g.vertices[@intCast(i)];
        const b = g.vertices[@as(usize, @intCast(i)) + g.width + 1];
        const c = g.vertices[@intCast(i + 1)];
        const ax = @as(i32, a[0]) - b[0];
        const ay = @as(i32, a[1]) - b[1];
        const az = @as(i32, a[2]) - b[2];
        const bx = @as(i32, c[0]) - b[0];
        const by = @as(i32, c[1]) - b[1];
        const bz = @as(i32, c[2]) - b[2];
        const nx = ay *% bz -% az *% by;
        const ny = az *% bx -% ax *% bz;
        const nz = ax *% by -% ay *% bx;
        if (nz == 0) return 0;
        const numerator = (@as(i32, a[0]) -% x) *% nx +% (@as(i32, a[1]) -% y) *% ny +% @as(i32, a[2]) *% nz;
        if (numerator == std.math.minInt(i32) and nz == -1) return error.UnboundS2GroundCell;
        return @divTrunc(numerator, nz);
    }
};
