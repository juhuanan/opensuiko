//! Shared viewport and camera framing supporting classic 4:3 (`320x240`),
//! modern 16:9 (`426x240`), and PSP native widescreen (`480x272`).
//!
//! Mirrors PSP *Genso Suikoden I*'s widescreen camera handling:
//! - Maps larger than the viewport clamp cleanly to map boundaries.
//! - Small interior rooms smaller than the viewport center evenly instead of
//!   exposing out-of-bounds margins on one side.
//! - Classic 4:3 (`320x240`) remains the default for PS1 builds.
const std = @import("std");

pub const Mode = enum {
    classic_4_3,
    widescreen_16_9,
    psp_widescreen,

    pub fn dimensions(self: Mode) Dimensions {
        return switch (self) {
            .classic_4_3 => .{ .width = 320, .height = 240 },
            .widescreen_16_9 => .{ .width = 426, .height = 240 },
            .psp_widescreen => .{ .width = 480, .height = 272 },
        };
    }

    pub fn fromSettings(widescreen: bool, psp_native: bool) Mode {
        if (!widescreen) return .classic_4_3;
        return if (psp_native) .psp_widescreen else .widescreen_16_9;
    }
};

pub const Dimensions = struct {
    width: i32,
    height: i32,
};

pub const Rect = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,
};

pub const CameraFrame = struct {
    viewport: Dimensions,
    /// Top-left world pixel shown at screen `(0, 0)`. Negative when the room is
    /// smaller than the viewport and centered inside the frame.
    origin_x: i32,
    origin_y: i32,
    centered_x: bool,
    centered_y: bool,

    pub fn compute(mode: Mode, map_w_px: i32, map_h_px: i32, focus_x: i32, focus_y: i32) CameraFrame {
        const vp = mode.dimensions();
        const x_axis = solveAxis(vp.width, map_w_px, focus_x);
        const y_axis = solveAxis(vp.height, map_h_px, focus_y);
        return .{
            .viewport = vp,
            .origin_x = x_axis.origin,
            .origin_y = y_axis.origin,
            .centered_x = x_axis.centered,
            .centered_y = y_axis.centered,
        };
    }

    pub fn worldToScreenX(self: CameraFrame, world_x: i32) i32 {
        return world_x - self.origin_x;
    }

    pub fn worldToScreenY(self: CameraFrame, world_y: i32) i32 {
        return world_y - self.origin_y;
    }

    /// Safe centered HUD anchor inside the viewport (keeps classic 320-wide
    /// dialogue/menu frames centered in 16:9 widescreen with clean margins).
    pub fn hudRect(self: CameraFrame, desired_w: i32, desired_h: i32, bottom_margin: i32) Rect {
        const w = @min(desired_w, self.viewport.width);
        const h = @min(desired_h, self.viewport.height);
        return .{
            .x = @divTrunc(self.viewport.width - w, 2),
            .y = @max(0, self.viewport.height - h - bottom_margin),
            .width = w,
            .height = h,
        };
    }
};

const AxisResult = struct {
    origin: i32,
    centered: bool,
};

fn solveAxis(viewport_span: i32, map_span: i32, focus: i32) AxisResult {
    if (map_span <= viewport_span) {
        return .{
            .origin = -@divTrunc(viewport_span - map_span, 2),
            .centered = true,
        };
    }
    const desired = focus - @divTrunc(viewport_span, 2);
    const max_origin = map_span - viewport_span;
    return .{
        .origin = std.math.clamp(desired, 0, max_origin),
        .centered = false,
    };
}

test "classic 4:3 clamps camera to large map bounds" {
    const frame = CameraFrame.compute(.classic_4_3, 1472, 896, 100, 50);
    try std.testing.expectEqual(@as(i32, 320), frame.viewport.width);
    try std.testing.expectEqual(@as(i32, 0), frame.origin_x);
    try std.testing.expectEqual(@as(i32, 0), frame.origin_y);
    try std.testing.expect(!frame.centered_x);

    const far = CameraFrame.compute(.classic_4_3, 1472, 896, 1450, 880);
    try std.testing.expectEqual(@as(i32, 1472 - 320), far.origin_x);
    try std.testing.expectEqual(@as(i32, 896 - 240), far.origin_y);
}

test "PSP 480x272 widescreen centers small interior rooms cleanly" {
    // 20x15 tile room = 320x240 px inside a 480x272 PSP widescreen viewport.
    const frame = CameraFrame.compute(.psp_widescreen, 320, 240, 160, 120);
    try std.testing.expect(frame.centered_x);
    try std.testing.expect(frame.centered_y);
    try std.testing.expectEqual(@as(i32, -80), frame.origin_x);
    try std.testing.expectEqual(@as(i32, -16), frame.origin_y);
    try std.testing.expectEqual(@as(i32, 80), frame.worldToScreenX(0));
    try std.testing.expectEqual(@as(i32, 16), frame.worldToScreenY(0));

    const hud = frame.hudRect(304, 64, 8);
    try std.testing.expectEqual(@as(i32, 88), hud.x);
    try std.testing.expectEqual(@as(i32, 200), hud.y);
}
