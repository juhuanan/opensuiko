//! Lightweight immediate-mode raylib widgets and pixel-crisp canvas helpers for `suikoden-manager`.
const std = @import("std");
const rl = @import("raylib");

pub const bg_dark = rl.Color{ .r = 18, .g = 22, .b = 30, .a = 255 };
pub const panel_bg = rl.Color{ .r = 26, .g = 32, .b = 44, .a = 255 };
pub const panel_alt = rl.Color{ .r = 34, .g = 41, .b = 56, .a = 255 };
pub const border_col = rl.Color{ .r = 68, .g = 82, .b = 110, .a = 255 };
pub const accent_col = rl.Color{ .r = 228, .g = 182, .b = 72, .a = 255 };
pub const btn_idle = rl.Color{ .r = 44, .g = 54, .b = 74, .a = 255 };
pub const btn_hover = rl.Color{ .r = 62, .g = 78, .b = 108, .a = 255 };
pub const btn_active = rl.Color{ .r = 56, .g = 102, .b = 152, .a = 255 };
pub const btn_disabled = rl.Color{ .r = 30, .g = 35, .b = 46, .a = 255 };
pub const green_badge = rl.Color{ .r = 60, .g = 175, .b = 98, .a = 255 };
pub const red_badge = rl.Color{ .r = 195, .g = 70, .b = 70, .a = 255 };

pub const Rect = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,

    pub fn contains(self: Rect, px: f32, py: f32) bool {
        return px >= @as(f32, @floatFromInt(self.x)) and
            px < @as(f32, @floatFromInt(self.x + self.w)) and
            py >= @as(f32, @floatFromInt(self.y)) and
            py < @as(f32, @floatFromInt(self.y + self.h));
    }

    pub fn toRl(self: Rect) rl.Rectangle {
        return .{
            .x = @floatFromInt(self.x),
            .y = @floatFromInt(self.y),
            .width = @floatFromInt(self.w),
            .height = @floatFromInt(self.h),
        };
    }
};

pub const TextField = struct {
    buf: [512]u8 = @splat(0),
    len: usize = 0,

    pub fn set(self: *TextField, value: []const u8) void {
        const n = @min(value.len, self.buf.len - 1);
        @memcpy(self.buf[0..n], value[0..n]);
        self.buf[n] = 0;
        self.len = n;
    }

    pub fn slice(self: *const TextField) []const u8 {
        return self.buf[0..self.len];
    }

    pub fn sliceZ(self: *const TextField) [:0]const u8 {
        return self.buf[0..self.len :0];
    }

    pub fn pollTyping(self: *TextField) bool {
        var changed = false;
        while (true) {
            const ch = rl.getCharPressed();
            if (ch == 0) break;
            if (ch >= 32 and ch <= 126 and self.len + 1 < self.buf.len) {
                self.buf[self.len] = @intCast(ch);
                self.len += 1;
                self.buf[self.len] = 0;
                changed = true;
            }
        }
        if ((rl.isKeyPressed(.backspace) or rl.isKeyPressedRepeat(.backspace)) and self.len > 0) {
            self.len -= 1;
            self.buf[self.len] = 0;
            changed = true;
        }
        return changed;
    }
};

pub fn drawTextSlice(slice: []const u8, x: i32, y: i32, size: i32, color: rl.Color) void {
    var stack_buf: [512]u8 = undefined;
    const n = @min(slice.len, stack_buf.len - 1);
    @memcpy(stack_buf[0..n], slice[0..n]);
    for (stack_buf[0..n]) |*c| if (c.* == 0 or c.* == '\n' or c.* == '\r') {
        c.* = ' ';
    };
    stack_buf[n] = 0;
    rl.drawText(stack_buf[0..n :0], x, y, size, color);
}

pub fn fmtDraw(comptime fmt: []const u8, args: anytype, x: i32, y: i32, size: i32, color: rl.Color) void {
    var buf: [512]u8 = undefined;
    const slice = std.fmt.bufPrint(&buf, fmt, args) catch "...";
    drawTextSlice(slice, x, y, size, color);
}

pub fn panel(r: Rect, fill: rl.Color) void {
    rl.drawRectangle(r.x, r.y, r.w, r.h, fill);
    rl.drawRectangleLines(r.x, r.y, r.w, r.h, border_col);
}

pub fn button(r: Rect, label: []const u8, enabled: bool) bool {
    const mp = rl.getMousePosition();
    const hot = enabled and r.contains(mp.x, mp.y);
    const fill = if (!enabled) btn_disabled else if (hot) btn_hover else btn_idle;
    rl.drawRectangle(r.x, r.y, r.w, r.h, fill);
    rl.drawRectangleLines(r.x, r.y, r.w, r.h, if (hot) accent_col else border_col);
    drawTextSlice(label, r.x + 8, r.y + @divTrunc(@max(@as(i32, 0), r.h - 14), 2), 14, if (enabled) .ray_white else .gray);
    return hot and rl.isMouseButtonPressed(.left);
}

pub fn toggleButton(r: Rect, label: []const u8, active: bool) bool {
    const mp = rl.getMousePosition();
    const hot = r.contains(mp.x, mp.y);
    const fill = if (active) btn_active else if (hot) btn_hover else btn_idle;
    rl.drawRectangle(r.x, r.y, r.w, r.h, fill);
    rl.drawRectangleLines(r.x, r.y, r.w, r.h, if (active) accent_col else border_col);
    drawTextSlice(label, r.x + 8, r.y + @divTrunc(@max(@as(i32, 0), r.h - 14), 2), 14, if (active) accent_col else .ray_white);
    return hot and rl.isMouseButtonPressed(.left);
}

pub fn checkbox(x: i32, y: i32, w: i32, label: []const u8, checked: *bool) bool {
    const r = Rect{ .x = x, .y = y, .w = w, .h = 22 };
    const mp = rl.getMousePosition();
    const hot = r.contains(mp.x, mp.y);
    rl.drawRectangle(x + 2, y + 3, 16, 16, if (checked.*) btn_active else panel_bg);
    rl.drawRectangleLines(x + 2, y + 3, 16, 16, if (hot or checked.*) accent_col else border_col);
    if (checked.*) rl.drawText("X", x + 6, y + 4, 14, accent_col);
    drawTextSlice(label, x + 24, y + 4, 14, if (hot) accent_col else .ray_white);
    if (hot and rl.isMouseButtonPressed(.left)) {
        checked.* = !checked.*;
        return true;
    }
    return false;
}

pub fn textBox(r: Rect, title: []const u8, field: *TextField, focused: bool) bool {
    const mp = rl.getMousePosition();
    const clicked = r.contains(mp.x, mp.y) and rl.isMouseButtonPressed(.left);
    if (title.len > 0) drawTextSlice(title, r.x, r.y - 17, 13, .light_gray);
    rl.drawRectangle(r.x, r.y, r.w, r.h, .{ .r = 14, .g = 18, .b = 26, .a = 255 });
    rl.drawRectangleLines(r.x, r.y, r.w, r.h, if (focused) accent_col else border_col);
    rl.beginScissorMode(r.x + 2, r.y + 2, @max(1, r.w - 4), @max(1, r.h - 4));
    const shown = field.slice();
    const max_chars: usize = @intCast(@max(@as(i32, 8), @divTrunc(r.w - 18, 7)));
    const visible = if (shown.len > max_chars) shown[shown.len - max_chars ..] else shown;
    if (focused) {
        fmtDraw("{s}_", .{visible}, r.x + 6, r.y + @divTrunc(@max(@as(i32, 0), r.h - 14), 2), 14, .ray_white);
    } else {
        drawTextSlice(if (visible.len > 0) visible else "(empty)", r.x + 6, r.y + @divTrunc(@max(@as(i32, 0), r.h - 14), 2), 14, if (visible.len > 0) .ray_white else .gray);
    }
    rl.endScissorMode();
    return clicked;
}

pub fn drawCheckerboard(r: Rect) void {
    const cell: i32 = 16;
    rl.beginScissorMode(r.x, r.y, @max(1, r.w), @max(1, r.h));
    var y: i32 = r.y;
    var row: i32 = 0;
    while (y < r.y + r.h) : ({
        y += cell;
        row += 1;
    }) {
        var x: i32 = r.x;
        var col: i32 = 0;
        while (x < r.x + r.w) : ({
            x += cell;
            col += 1;
        }) {
            const light = @mod(row + col, 2) == 0;
            rl.drawRectangle(x, y, cell, cell, if (light) .{ .r = 44, .g = 48, .b = 58, .a = 255 } else .{ .r = 32, .g = 36, .b = 44, .a = 255 });
        }
    }
    rl.endScissorMode();
}

pub fn clampScroll(scroll: *i32, visible_rows: usize, total_rows: usize) void {
    if (total_rows <= visible_rows) {
        scroll.* = 0;
        return;
    }
    const max_scroll: i32 = @intCast(total_rows - visible_rows);
    scroll.* = std.math.clamp(scroll.*, 0, max_scroll);
}
