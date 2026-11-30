//! The field image opens over the moving battle camera. All times start at its first pose.
const std = @import("std");

pub const camera_updates = 60;
pub const windows_at = 67;
pub const window_updates = 12;
// The menu checks the open windows, prepares the actions, then installs its cursor.
pub const cursor_at = windows_at + window_updates + 3;

pub const Point = struct { x: i32, y: i32 };
pub const center = Point{ .x = 160, .y = 120 };
pub const sector_count = 40;

pub fn wipeRadius(tick: u32) ?i32 {
    if (tick > camera_updates + 1) return null;
    return @intCast((tick -| 1) * 4);
}

// Quantize the angle first, as the original 4096-step sine lookup does.
const directions = blk: {
    var result: [sector_count]Point = undefined;
    for (&result, 0..) |*direction, i| {
        const angle = @as(f64, @floatFromInt(i * 4096 / sector_count)) * (std.math.tau / 4096.0);
        direction.* = .{ .x = @intFromFloat(@round(@sin(angle) * 4096)), .y = @intFromFloat(@round(@cos(angle) * 4096)) };
    }
    break :blk result;
};

/// The outer end stays on the field image. The inner end carries its center pixel outwards.
pub const Spoke = struct { edge: Point, inner: Point };

pub fn spoke(index: usize, radius: i32) Spoke {
    const i: i32 = @intCast(index);
    const edge: Point = switch (index) {
        0...5 => .{ .x = 160 - i * 32, .y = 0 },
        6...15 => .{ .x = 0, .y = (i - 5) * 24 },
        16...25 => .{ .x = (i - 15) * 32, .y = 240 },
        26...35 => .{ .x = 320, .y = 240 - (i - 25) * 24 },
        36...40 => .{ .x = 320 - (i - 35) * 32, .y = 0 },
        else => unreachable,
    };
    const direction = directions[index % sector_count];
    return .{ .edge = edge, .inner = .{
        .x = center.x - @divTrunc(direction.x * radius, 4096),
        .y = center.y - @divTrunc(direction.y * radius, 4096),
    } };
}
