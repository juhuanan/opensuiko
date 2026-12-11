//! Camera-independent work for the authenticated ordinary primary terrain path.
const std = @import("std");

pub const Proof = struct {
    vertex_source: u32,
    scan_code: u32,
    submit_code: u32,

    pub fn validate(p: Proof, width: u16, height: u16, init: u32) !void {
        if (p.vertex_source == 0 or p.vertex_source & 3 != 0 or p.scan_code & 3 != 0 or
            @as(u64, p.scan_code) != @as(u64, init) + 0xb70 or @as(u64, p.submit_code) != @as(u64, init) + 0xcc or
            width == 0 or width > 32 or height == 0 or width & 1 != 0 or height & 1 != 0)
            return error.UnboundS2BackdropTopology;
    }
};

pub const WorkRect = struct {
    x: u16,
    y: u16,

    /// Two by two, emitted row-major within the surviving rectangle.
    pub fn cellIndices(r: WorkRect, width: u16) [4]u16 {
        const first = r.y * width + r.x;
        return .{ first, first + 1, first + width, first + width + 1 };
    }
};

pub fn rect(width: u16, height: u16, slot: usize) !WorkRect {
    const blocks_wide = width / 2;
    if (slot >= @as(usize, blocks_wide) * (height / 2)) return error.UnboundS2BackdropTopology;
    return .{ .x = @intCast(slot % blocks_wide * 2), .y = @intCast(slot / blocks_wide * 2) };
}

pub const Kind = enum {
    gt4,
    gt3,

    pub fn count(kind: Kind) usize {
        return if (kind == .gt4) 4 else 3;
    }
};
pub const Primitive = struct {
    kind: Kind,
    vertices: [4]u16,
    uv: [4][2]u8,
};

pub const Face = struct {
    cell: u16,
    vertices: [4]u16,
    uv: [4][2]u8,
    page: u8,
    clut: u8,

    /// The native GTE signals determine shape, not the height field's
    /// interpolation triangle. The caller owns viewport/depth/OT tests.
    pub fn select(f: Face, initial_flags: u32, first_nclip: i32, second_nclip: ?i32) !?Primitive {
        if (initial_flags & 0x80000000 != 0) return null;
        if (first_nclip > 0) return .{ .kind = .gt4, .vertices = f.vertices, .uv = f.uv };
        if ((second_nclip orelse return error.MissingS2SecondNclip) >= 0) return null;
        // RTPS on corner 3 shifts the FIFO to (1,2,3). On this path
        // native adjusts the UV bytes, even on a horizontally flipped cell.
        const right = f.uv[0][0] +% 31;
        const left = f.uv[1][0] -% 31;
        return .{
            .kind = .gt3,
            .vertices = .{ f.vertices[1], f.vertices[2], f.vertices[3], 0 },
            .uv = .{ .{ right, f.uv[0][1] }, .{ left, f.uv[2][1] }, .{ right, f.uv[3][1] }, .{ 0, 0 } },
        };
    }
};

/// Original primary initialization builds a 20-byte row per potential
/// cell. Its vertex indices point into the existing collision XYZ array.
pub fn vertices(width: u16, index: u16) [4]u16 {
    const stride = width + 1;
    const first = index + index / width;
    return .{ first, first + 1, first + stride, first + stride + 1 };
}

test "native primary block order, vertex stride, and GT4/GT3 cutover" {
    const window = try rect(20, 24, 11);
    try std.testing.expectEqual([4]u16{ 42, 43, 62, 63 }, window.cellIndices(20));
    try std.testing.expectEqual([4]u16{ 44, 45, 65, 66 }, vertices(20, 42));
    const f = Face{ .cell = 42, .vertices = vertices(20, 42), .uv = .{ .{ 0, 32 }, .{ 31, 32 }, .{ 0, 63 }, .{ 31, 63 } }, .page = 0, .clut = 1 };
    try std.testing.expectEqual(Kind.gt4, (try f.select(0, 1, null)).?.kind);
    try std.testing.expectEqual(@as(?Primitive, null), try f.select(0x80000000, 1, null));
    try std.testing.expectError(error.MissingS2SecondNclip, f.select(0, 0, null));
    try std.testing.expectEqual(@as(?Primitive, null), try f.select(0, -1, 0));
    const triangle = (try f.select(0, 0, -1)).?;
    try std.testing.expectEqual(Kind.gt3, triangle.kind);
    try std.testing.expectEqual([4]u16{ 45, 65, 66, 0 }, triangle.vertices);
    try std.testing.expectEqual([4][2]u8{ .{ 31, 32 }, .{ 0, 63 }, .{ 31, 63 }, .{ 0, 0 } }, triangle.uv);
}
