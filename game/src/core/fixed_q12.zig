//! Signed Q12 conversions and camera matrix arithmetic.
const std = @import("std");

pub const fraction_bits = 12;

/// Arithmetic shift, including for negative fractions and wide products.
pub fn floorToInt(raw: anytype) @TypeOf(raw) {
    return raw >> fraction_bits;
}

pub fn truncateToInt(raw: i32) i32 {
    return @divTrunc(raw, Value.one);
}

pub const Value = struct {
    raw: i32,

    pub const one: i32 = 1 << fraction_bits;

    /// The shift retains the low 32 bits.
    pub fn fromInt(value: i32) Value {
        return .{ .raw = value << fraction_bits };
    }

    pub fn toInt(self: Value) i32 {
        return floorToInt(self.raw);
    }

    pub fn toFloat(self: Value) f32 {
        return @as(f32, @floatFromInt(self.raw)) / @as(f32, @floatFromInt(Value.one));
    }
};

/// Three-axis rotation with signed Q12 sine/cosine pairs. Each product is
/// shifted at the same step as in the source matrix builder (0x8014FCB4).
pub fn rotationMatrix(x: [2]i32, y: [2]i32, z: [2]i32) [9]i32 {
    const sx, const cx = x;
    const sy, const cy = y;
    const sz, const cz = z;
    var m: [9]i32 = undefined;
    m[2] = sy;
    m[5] = (-(cy * sx)) >> 12;
    m[8] = (cy * cx) >> 12;
    m[0] = (cz * cy) >> 12;
    m[1] = (-(sz * cy)) >> 12;
    const neg_cz_sy = (cz * (-sy)) >> 12;
    m[3] = ((sz * cx) >> 12) - ((neg_cz_sy * sx) >> 12);
    m[6] = ((sz * sx) >> 12) + ((neg_cz_sy * cx) >> 12);
    const neg_sz_sy = (sz * (-sy)) >> 12;
    m[4] = ((cz * cx) >> 12) + ((neg_sz_sy * sx) >> 12);
    m[7] = ((cz * sx) >> 12) - ((neg_sz_sy * cx) >> 12);
    return m;
}

/// Apply a row-major Q12 matrix and an integer translation to a world point.
pub fn transformPoint(comptime Component: type, matrix: [9]i32, translation: [3]i32, point: [3]i32) [3]Component {
    var result: [3]Component = undefined;
    for (&result, 0..) |*component, row| {
        var sum = @as(i64, translation[row]) << fraction_bits;
        for (point, 0..) |coordinate, col| sum += @as(i64, matrix[row * 3 + col]) * coordinate;
        component.* = @intCast(floorToInt(sum));
    }
    return result;
}

test "Q12 conversions preserve signed fractions and operand width" {
    try std.testing.expectEqual(@as(i32, -2), floorToInt(@as(i32, -4097)));
    try std.testing.expectEqual(@as(i32, -1), truncateToInt(-4097));
    try std.testing.expectEqual(@as(i64, 524288), floorToInt(@as(i64, 2147483649)));
    try std.testing.expectEqual(std.math.minInt(i32), Value.fromInt(524288).raw);
    try std.testing.expectEqual(@as(f32, -0.5), (Value{ .raw = -2048 }).toFloat());
}
