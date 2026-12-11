//! Native C backdrop normal initializer. The compiler must authenticate the
//! source callback before using this arithmetic; a generic grid is not proof
//! that the original backdrop invokes this routine.
const std = @import("std");

pub const Vec = [3]i16;
const flat: Vec = .{ 0, 0, 4096 };
// Scratch normals start at +140 and end before temporary SVECTOR at +396.
const max_width = 32;
const max_height = 64;

/// C6AC8..D0 initializes XYZ to up. The active C initializer overwrites the
/// interior only (VB17 801103C4, VC02 8010F5A8), retaining the outer border.
/// Major row is world X; minor column is world Y; stride is width + 1.
pub fn build(a: std.mem.Allocator, width: u16, height: u16, vertices: []const Vec) ![]Vec {
    const w: usize = width;
    const h: usize = height;
    if (w < 2 or w > max_width or h < 2 or h > max_height or vertices.len != (w + 1) * (h + 1))
        return error.UnboundS2GroundNormals;
    const result = try a.alloc(Vec, vertices.len);
    errdefer a.free(result);
    @memset(result, flat);
    var rows: [2][max_width]Vec = undefined;
    const stride = w + 1;
    for (0..h) |x| {
        const current = &rows[x & 1];
        for (0..w) |y| {
            const i = x * stride + y;
            current[y] = try cell(vertices[i], vertices[i + stride], vertices[i + 1]);
        }
        if (x == 0) continue;
        const previous = &rows[(x - 1) & 1];
        for (1..w) |y| {
            var corner: Vec = undefined;
            for (&corner, 0..) |*n, k| {
                const sum = @as(i32, previous[y - 1][k]) + previous[y][k] + current[y - 1][k] + current[y][k];
                n.* = @intCast(sum >> 2);
            }
            result[x * stride + y] = corner;
        }
    }
    return result;
}

fn edge(a: Vec, b: Vec) ![3]i64 {
    var e: [3]i64 = undefined;
    for (&e, a, b) |*d, from, to| {
        d.* = @as(i64, to) - from;
        if (d.* < std.math.minInt(i16) or d.* > std.math.maxInt(i16)) return error.UnboundS2GroundNormals;
    }
    return e;
}

fn cell(p: Vec, across: Vec, right: Vec) !Vec {
    const a = try edge(p, across);
    const b = try edge(p, right);
    // DED88 uses the signed diagonal and IR halfwords with OP sf=0. The
    // fourth cell vertex is not a cross operand, even for a nonplanar cell.
    const cross = [3]i64{
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    };
    var maximum: u32 = 0;
    for (cross) |v| {
        if (@abs(v) > std.math.maxInt(i32)) return error.UnboundS2GroundNormals;
        maximum = @max(maximum, @as(u32, @intCast(@abs(v))));
    }
    const divisor = try magnitude(maximum);
    if (divisor == 0) return error.UnboundS2GroundNormals;
    var scaled: [3]i64 = undefined;
    var square: u64 = 0;
    for (&scaled, cross) |*s, v| {
        s.* = @divTrunc(v, @as(i64, divisor));
        if (s.* < std.math.minInt(i16) or s.* > std.math.maxInt(i16))
            return error.UnboundS2GroundNormals;
        square += @intCast(s.* * s.*);
    }
    // DDDB8→DDE2C uses signed ADD of SQR results, then a reciprocal-sqrt
    // table and GPF sf=0 before signed arithmetic shifts.
    if (square == 0 or square > std.math.maxInt(i32)) return error.UnboundS2GroundNormals;
    const m = try mantissa(@intCast(square));
    const reciprocal = inverseEntry(m.index);
    var out: Vec = undefined;
    for (&out, scaled) |*n, s| {
        const v = (s * @as(i64, reciprocal)) >> m.shift;
        n.* = std.math.cast(i16, v) orelse return error.UnboundS2GroundNormals;
    }
    return out;
}

const Mantissa = struct { index: u32, shift: u5 };
fn mantissa(value: u32) !Mantissa {
    if (value == 0 or value > std.math.maxInt(i32)) return error.UnboundS2GroundNormals;
    const leading = @as(u5, @intCast(@clz(value))) & 30;
    const index = if (leading >= 24) value << (leading - 24) else value >> (24 - leading);
    if (index < 64 or index > 255) return error.UnboundS2GroundNormals;
    return .{ .index = index, .shift = (31 - leading) >> 1 };
}

/// Resident 800DDC9C. The signed-positive input range is deliberate:
/// LZCS's negative-input behavior is not a valid divisor producer here.
/// Original 80102AE0 and 80102C74 (192 entries each) exactly match the
/// respective integer formulas; no authored bytes are embedded.
pub fn magnitude(value: u32) !u32 {
    if (value == 0) return 0;
    const m = try mantissa(value);
    const root = rootEntry(m.index);
    return (root << m.shift) >> 12;
}

fn rootEntry(index: u32) u32 {
    return isqrt(index << 18);
}
fn inverseEntry(index: u32) u32 {
    return isqrt((@as(u32, 1) << 30) / index);
}

fn isqrt(value: u32) u32 {
    var lo: u32 = 0;
    var hi: u32 = 65536;
    while (hi - lo > 1) {
        const mid = (lo + hi) >> 1;
        if (@as(u64, mid) * mid <= value) lo = mid else hi = mid;
    }
    return lo;
}

test "source normal border is flat and the interior averages native cells" {
    const t = std.testing;
    const base = [9]Vec{
        .{ 0, 0, 0 },   .{ 0, 64, 0 },   .{ 0, 128, 0 },
        .{ 64, 0, 0 },  .{ 64, 64, 0 },  .{ 64, 128, 0 },
        .{ 128, 0, 0 }, .{ 128, 64, 0 }, .{ 128, 128, 0 },
    };
    const normals = try build(t.allocator, 2, 2, &base);
    defer t.allocator.free(normals);
    for (normals) |v| try t.expectEqual(flat, v);

    var sloped = base;
    for (&sloped, 0..) |*v, i| v[2] = @intCast(16 * (i / 3));
    const slope = try build(t.allocator, 2, 2, &sloped);
    defer t.allocator.free(slope);
    for (slope, 0..) |v, i| try t.expectEqual(if (i == 4) @as(Vec, .{ -994, 0, 3973 }) else flat, v);
}

test "reject missing and degenerate grids and out-of-range packed edges" {
    const t = std.testing;
    var degenerate: [9]Vec = @splat(.{ 0, 0, 0 });
    try t.expectError(error.UnboundS2GroundNormals, build(t.allocator, 2, 2, degenerate[0..8]));
    try t.expectError(error.UnboundS2GroundNormals, build(t.allocator, 2, 2, &degenerate));
    degenerate[0][0] = std.math.minInt(i16);
    degenerate[3][0] = std.math.maxInt(i16);
    try t.expectError(error.UnboundS2GroundNormals, build(t.allocator, 2, 2, &degenerate));
    try t.expectError(error.UnboundS2GroundNormals, build(t.allocator, 33, 2, &degenerate));
    try t.expectEqual(@as(u32, 0), try magnitude(0));
    try t.expectEqual(@as(u32, 64), try magnitude(4096));
    try t.expectEqual(@as(u32, 111), try magnitude(12500));
    try t.expectError(error.UnboundS2GroundNormals, magnitude(0x80000000));
}

test "normal square-root formulae match every entry in both original resident tables" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    const path = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer a.free(path);
    var dir = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer dir.close(io);
    const data = try dir.readFileAlloc(io, "max_slus.bin", a, .limited(1024 * 1024));
    defer a.free(data);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    try std.testing.expectEqualStrings("7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1", &std.fmt.bytesToHex(digest, .lower));
    const load = std.mem.readInt(u32, data[0x18..0x1c], .little) - 0x800;
    for (64..256) |m| {
        const offset = (m - 64) * 2;
        const normal = data[0x80102ae0 - load + offset ..][0..2];
        const inverse = data[0x80102c74 - load + offset ..][0..2];
        try std.testing.expectEqual(@as(u32, std.mem.readInt(u16, normal, .little)), rootEntry(@intCast(m)));
        try std.testing.expectEqual(@as(u32, std.mem.readInt(u16, inverse, .little)), inverseEntry(@intCast(m)));
    }
}
