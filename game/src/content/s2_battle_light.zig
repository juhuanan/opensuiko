//! Original ordinary-area light inputs and the GTE's NCCT/NCCS color
//! reduction. A descriptor is not a live graphics register snapshot.
const std = @import("std");
pub const normals = @import("s2_ground_normals.zig");
pub const Vec = normals.Vec;
pub const RGB = [3]u8;

pub const Source = struct {
    wrapper: u32,
    builder: u32,
    max_abs: u32,
    light_table: u32, // area-relative bg+20
    descriptor: u32, // area-relative light_table[3]
    ambient_rg: [2]i16, // C66D4..E0 uses +0 for R and +4 for BOTH G/B
    tilt: i16, // +10 -> work+14
    azimuth: i16, // +12 -> work+16
    color1: RGB, // +16, D3460 pending first-area tint
    direction0: [3]i32, // +20..28, DC8DC(0)
    color0: RGB, // +32, direction structure's +12

    pub fn validate(s: Source, init: u32) !void {
        if (init == 0 or @as(u64, s.wrapper) + 0x128 != init or
            @as(u64, s.builder) + 0xbb0 != s.wrapper or @as(u64, s.max_abs) + 0x7c != s.builder or
            s.light_table == 0 or s.descriptor == 0 or (s.light_table | s.descriptor) & 3 != 0)
            return error.UnboundS2TerrainLighting;
        _ = try direction(s.direction0);
    }
};

// The original mode-0/mode-1 installers do NOT clear the third lamp.
// A fresh graphics reset (DBC2C → DBE24) does; an established port
// renderer must lend its retained row/column, not invent a zero default.
pub const ThirdLamp = struct {
    row: Vec,
    column: Vec,
    pub fn afterGraphicsReset() ThirdLamp {
        return .{ .row = @splat(0), .column = @splat(0) };
    }
};

pub const Registers = struct {
    light: [3]Vec, // GTE control regs 8..12, current direction rows
    color: [3]Vec, // 16..20, coefficients laid out by RGB channel
    background: [3]i16, // signed range supplied to the GTE BK registers by this source initializer

    /// The source area's initialization and first stable identity-root
    /// setup, not the arbitrary current view or an acknowledgement of a
    /// render callback. DC494 multiplies by the stage root, NOT camera yaw.
    pub fn initial(s: Source, sin_cos_azimuth: [2]i32, prior: ?ThirdLamp) !Registers {
        const third = prior orelse return error.UnboundS2PreviousLight;
        const tilt: i32 = std.math.clamp(s.tilt, 128, 1024);
        for (sin_cos_azimuth) |v| if (@abs(v) > 4096) return error.UnboundS2TerrainLighting;
        const dir1 = [3]i32{ -sin_cos_azimuth[0], sin_cos_azimuth[1], -8 * tilt };
        const red = (s.ambient_rg[0] >> 4) << 4;
        const green = (s.ambient_rg[1] >> 4) << 4;
        var out = Registers{ .light = .{ try direction(s.direction0), try direction(dir1), third.row }, .color = undefined, .background = .{ red, green, green } };
        for (&out.color, s.color0, s.color1, third.column) |*row, a, b, c| row.* = .{ coefficient(a), coefficient(b), c };
        return out;
    }

    pub fn shade(r: Registers, n: Vec, input: RGB) RGB {
        // GTE light and color stages use signed 44-bit MACs, sf=1,
        // lm=1. These inputs cannot overflow the native MAC range.
        var lit: [3]i32 = undefined;
        for (&lit, r.light) |*v, row| v.* = ir(dot(row, n) >> 12);
        var rgb: RGB = undefined;
        for (&rgb, r.color, r.background, input) |*v, row, bg, channel| {
            const color = ir(((@as(i64, bg) << 12) + dot(row, lit)) >> 12);
            // (RGBC byte << 4) * IR, sf=1, then RGB FIFO MAC >> 4.
            const mac = (@as(i64, channel) * 16 * color) >> 12;
            v.* = @intCast(std.math.clamp(mac >> 4, 0, 255));
        }
        return rgb;
    }
    fn ir(x: i64) i32 {
        return @intCast(std.math.clamp(x, 0, 32767));
    }
    fn dot(a: Vec, b: anytype) i64 {
        var acc: i64 = 0;
        for (a, b) |x, y| acc += @as(i64, x) * y;
        return acc;
    }
};

fn coefficient(u: u8) i16 {
    // DC8DC signed 0x80808081 multiply-high, add x, >>7, x=u<<12.
    return @intCast((@as(u32, u) << 12) / 255);
}
fn direction(v: [3]i32) !Vec {
    var acc: u64 = 0;
    for (v) |x| {
        // A descriptor requiring wrapped multiply, shift or sum is not
        // in the qualified direction family. Never silently use row zero.
        if (@abs(x) > 46340) return error.UnboundS2TerrainLighting;
        acc += @intCast(@as(i64, x) * x);
    }
    if (acc == 0 or acc > std.math.maxInt(i32)) return error.UnboundS2TerrainLighting;
    const length = try normals.magnitude(@intCast(acc));
    if (length == 0) return error.UnboundS2TerrainLighting;
    var result: Vec = undefined;
    for (&result, v) |*n, x| n.* = @intCast(@divTrunc(-@as(i64, x) * 4096, @as(i64, length)));
    return result;
}

test "both original light directions color matrix and positive/negative NCCT" {
    const s = Source{ .wrapper = 0x80110f74, .builder = 0x801103c4, .max_abs = 0x80110348, .light_table = 4, .descriptor = 8, .ambient_rg = .{ 128, 128 }, .tilt = 512, .azimuth = 512, .color1 = @splat(255), .direction0 = .{ 0, 50, -100 }, .color0 = @splat(64) };
    try s.validate(0x8011109c);
    try std.testing.expectError(error.UnboundS2PreviousLight, Registers.initial(s, .{ 2896, 2896 }, null));
    const r = try Registers.initial(s, .{ 2896, 2896 }, ThirdLamp.afterGraphicsReset());
    try std.testing.expectEqual([3]Vec{ .{ 0, -1845, 3690 }, .{ 2056, -2056, 2908 }, @splat(0) }, r.light);
    try std.testing.expectEqual(Vec{ 1028, 4096, 0 }, r.color[0]);
    for ([_]Vec{ .{ 4096, 0, 0 }, .{ -4096, 0, 0 }, .{ 0, 4096, 0 }, .{ 0, -4096, 0 }, .{ 0, 0, 4096 }, .{ 0, 0, -4096 } }, [_]u8{ 68, 4, 4, 82, 123, 4 }) |n, w| try std.testing.expectEqual(@as(RGB, @splat(w)), r.shade(n, @splat(128)));
    const retained = try Registers.initial(s, .{ 2896, 2896 }, .{ .row = .{ 0, 0, 4096 }, .column = .{ 4096, 0, 1024 } });
    try std.testing.expectEqual(RGB{ 251, 123, 155 }, retained.shade(.{ 0, 0, 4096 }, @splat(128)));
    var invalid = s;
    invalid.direction0 = @splat(0);
    try std.testing.expectError(error.UnboundS2TerrainLighting, invalid.validate(0x8011109c));
}
