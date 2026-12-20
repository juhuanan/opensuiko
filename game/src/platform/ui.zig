const std = @import("std");
const rl = @import("raylib");
const ui_font = @import("ui_font");
const WindowAppearance = @import("field").game_state.event_runtime.WindowAppearance;

/// Declarative vertical cursor-list helper for menu screens (`> label`).
pub const MenuList = struct {
    context: *const Context,
    x: i32,
    y: i32,
    row_step: i32,
    size: i32,

    pub fn rowY(self: MenuList, offset: usize) i32 {
        return self.y + @as(i32, @intCast(offset)) * self.row_step;
    }

    pub fn row(self: MenuList, offset: usize, selected: bool, text_label: []const u8, color: rl.Color) void {
        self.context.numberText("{s}{s}", .{ if (selected) "> " else "  ", text_label }, self.x, self.rowY(offset), self.size, color);
    }

    pub fn rowFmt(self: MenuList, offset: usize, selected: bool, comptime fmt: []const u8, args: anytype, color: rl.Color) void {
        var buf: [512]u8 = undefined;
        const formatted = std.fmt.bufPrint(&buf, fmt, args) catch "";
        self.row(offset, selected, formatted, color);
    }
};

/// Borrows the content font and the renderer's atlas for one frame.
pub const Context = struct {
    source: ?struct { font: *const ui_font.Font, atlas: rl.Texture2D } = null,
    language_atlas: ?rl.Texture2D = null,
    utf8_font: ?rl.Font = null,
    appearance: WindowAppearance = .{},

    fn hasNonAscii(bytes: []const u8) bool {
        for (bytes) |b| if (b >= 0x80) return true;
        return false;
    }

    pub fn label(self: *const Context, domain: ui_font.Domain, key: []const u8, fallback: []const u8) []const u8 {
        const source = self.source orelse return fallback;
        return source.font.label(domain, key, fallback);
    }

    pub fn memberName(self: *const Context, member: anytype) []const u8 {
        if (std.mem.eql(u8, member.id, "hero")) return member.name;
        return self.label(.character, member.id, member.name);
    }

    pub fn text(self: *const Context, bytes: []const u8, x: i32, y: i32, size: i32, color: rl.Color) void {
        if (self.source) |source| {
            if (self.language_atlas != null and source.font.field_glyphs.len != 0 and hasNonAscii(bytes)) {
                if (std.unicode.Utf8View.init(bytes)) |view| {
                    var chars = view.iterator();
                    while (chars.nextCodepointSlice()) |ch| {
                        if (ch[0] != '\n' and source.font.fieldGlyph(ch) == null) break;
                    } else return drawSourceText(source.font, source.atlas, self.language_atlas, bytes, x, y, size, color);
                } else |_| {}
            }
        }
        const use_utf8 = self.utf8_font != null and (self.source == null or self.source.?.font.isUtf8() or hasNonAscii(bytes));
        if (use_utf8) {
            var buffer: [4097]u8 = undefined;
            const length = @min(bytes.len, buffer.len - 1);
            @memcpy(buffer[0..length], bytes[0..length]);
            buffer[length] = 0;
            rl.drawTextEx(self.utf8_font.?, buffer[0..length :0], .{ .x = @floatFromInt(x), .y = @floatFromInt(y) }, @floatFromInt(size), 1.0, color);
            return;
        }
        if (self.source) |source| {
            if (!source.font.isUtf8()) return drawSourceText(source.font, source.atlas, self.language_atlas, bytes, x, y, size, color);
        }
        var buffer: [4097]u8 = undefined;
        const length = @min(bytes.len, buffer.len - 1);
        @memcpy(buffer[0..length], bytes[0..length]);
        buffer[length] = 0;
        rl.drawText(buffer[0..length :0], x, y, size, color);
    }

    pub fn multilineText(self: *const Context, bytes: []const u8, x: i32, y: i32, line_step: i32, size: i32, color: rl.Color) void {
        var lines = std.mem.splitScalar(u8, bytes, '\n');
        var row_y = y;
        while (lines.next()) |line| : (row_y += line_step) {
            self.text(line, x, row_y, size, color);
        }
    }

    pub fn numberText(self: *const Context, comptime format: []const u8, values: anytype, x: i32, y: i32, size: i32, color: rl.Color) void {
        var buffer: [8192]u8 = undefined;
        self.text(std.fmt.bufPrint(&buffer, format, values) catch return, x, y, size, color);
    }

    pub fn selectedText(self: *const Context, bytes: []const u8, x: i32, y: i32, size: i32, color: rl.Color) void {
        self.text(bytes, x, y - 1, size, color);
    }

    pub fn menuList(self: *const Context, x: i32, y: i32, row_step: i32, size: i32) MenuList {
        return .{ .context = self, .x = x, .y = y, .row_step = row_step, .size = size };
    }

    pub fn panel(self: *const Context, x: i32, y: i32, w: i32, h: i32) void {
        _ = self;
        framedRect(x, y, w, h, .{ .r = 12, .g = 26, .b = 87, .a = 255 }, .{ .r = 190, .g = 200, .b = 222, .a = 255 });
        rl.drawRectangleLines(x + 2, y + 2, w - 4, h - 4, .{ .r = 70, .g = 90, .b = 150, .a = 255 });
    }

    pub fn selection(self: *const Context, x: i32, y: i32, w: i32, h: i32) void {
        _ = self;
        framedRect(x, y, w, h, .{ .r = 32, .g = 48, .b = 64, .a = 255 }, .{ .r = 110, .g = 120, .b = 140, .a = 255 });
    }

    pub fn window(self: *const Context, x: i32, y: i32, w: i32, h: i32) void {
        if (!self.appearance.isDefault()) return drawWindowAppearance(self.appearance, x, y, w, h);
        const source = self.source orelse return self.panel(x, y, w, h);
        const font = source.font;
        const atlas = source.atlas;
        const corner = @min(12, @divTrunc(@min(w, h), 2));
        drawPiece(atlas, font.piece(.center).?.rect, x + corner, y + corner, w - corner * 2, h - corner * 2);
        drawPiece(atlas, font.piece(.top).?.rect, x + corner, y, w - corner * 2, corner);
        drawPiece(atlas, font.piece(.bottom).?.rect, x + corner, y + h - corner, w - corner * 2, corner);
        drawPiece(atlas, font.piece(.left).?.rect, x, y + corner, corner, h - corner * 2);
        drawPiece(atlas, font.piece(.right).?.rect, x + w - corner, y + corner, corner, h - corner * 2);
        drawPiece(atlas, font.piece(.top_left).?.rect, x, y, corner, corner);
        drawPiece(atlas, font.piece(.top_right).?.rect, x + w - corner, y, corner, corner);
        drawPiece(atlas, font.piece(.bottom_left).?.rect, x, y + h - corner, corner, corner);
        drawPiece(atlas, font.piece(.bottom_right).?.rect, x + w - corner, y + h - corner, corner, corner);
    }
};

pub fn drawWindowAppearance(appearance: WindowAppearance, x: i32, y: i32, w: i32, h: i32) void {
    const palette = [_]rl.Color{
        .{ .r = 15, .g = 29, .b = 73, .a = 255 }, .{ .r = 35, .g = 48, .b = 72, .a = 255 },
        .{ .r = 24, .g = 61, .b = 42, .a = 255 }, .{ .r = 16, .g = 64, .b = 73, .a = 255 },
        .{ .r = 60, .g = 36, .b = 75, .a = 255 }, .{ .r = 73, .g = 30, .b = 43, .a = 255 },
        .{ .r = 70, .g = 50, .b = 32, .a = 255 }, .{ .r = 43, .g = 44, .b = 49, .a = 255 },
    };
    const background = palette[@backingInt(appearance.color)];
    const border: rl.Color = .{ .r = 203, .g = 212, .b = 225, .a = 255 };
    const secondary: rl.Color = .{ .r = 115, .g = 131, .b = 155, .a = 255 };
    if (appearance.style == .rounded and w > 4 and h > 4) {
        rl.drawRectangleRounded(.{ .x = @floatFromInt(x), .y = @floatFromInt(y), .width = @floatFromInt(w), .height = @floatFromInt(h) }, 0.22, 8, border);
        rl.drawRectangleRounded(.{ .x = @floatFromInt(x + 2), .y = @floatFromInt(y + 2), .width = @floatFromInt(w - 4), .height = @floatFromInt(h - 4) }, 0.22, 8, background);
        return;
    }
    if (appearance.style == .corners) {
        rl.drawRectangle(x, y, w, h, background);
        const length = @min(14, @divTrunc(@min(w, h), 3));
        for ([_]i32{ 0, w - 1 }, [_]i32{ 1, -1 }) |dx, sx| {
            for ([_]i32{ 0, h - 1 }, [_]i32{ 1, -1 }) |dy, sy| {
                rl.drawLine(x + dx, y + dy, x + dx + length * sx, y + dy, border);
                rl.drawLine(x + dx, y + dy, x + dx, y + dy + length * sy, border);
            }
        }
        return;
    }
    framedRect(x, y, w, h, background, if (appearance.style == .inset) secondary else border);
    if (w > 8 and h > 8 and (appearance.style == .double or appearance.style == .inset))
        rl.drawRectangleLines(x + 3, y + 3, w - 6, h - 6, if (appearance.style == .inset) border else secondary);
}

pub fn framedRect(x: i32, y: i32, w: i32, h: i32, fill: rl.Color, border: rl.Color) void {
    rl.drawRectangle(x, y, w, h, fill);
    rl.drawRectangleLines(x, y, w, h, border);
}

fn drawSourceText(font: *const ui_font.Font, atlas: rl.Texture2D, language_atlas: ?rl.Texture2D, bytes: []const u8, x: i32, y: i32, size: i32, color: rl.Color) void {
    const scale = @as(f32, @floatFromInt(size)) / 12.0;
    const start = @as(f32, @floatFromInt(x));
    var cursor = start;
    var line_y = @as(f32, @floatFromInt(y));
    var chars = (std.unicode.Utf8View.init(bytes) catch return).iterator();
    while (chars.nextCodepointSlice()) |ch| {
        if (ch[0] == '\n') {
            cursor = start;
            line_y += @as(f32, @floatFromInt(size));
            continue;
        }
        const glyph = font.fieldGlyph(ch) orelse {
            var fallback: [5]u8 = @splat(0);
            @memcpy(fallback[0..ch.len], ch);
            const slice = fallback[0..ch.len :0];
            rl.drawText(slice, @intFromFloat(cursor), @intFromFloat(line_y), size, color);
            cursor += @floatFromInt(rl.measureText(slice, size));
            continue;
        };
        if (glyph.rect) |rect| {
            rl.drawTexturePro(if (glyph.field_font) language_atlas orelse return else atlas, .{ .x = @floatFromInt(rect.x), .y = @floatFromInt(rect.y), .width = @floatFromInt(rect.w), .height = @floatFromInt(rect.h) }, .{ .x = cursor, .y = line_y, .width = @as(f32, @floatFromInt(rect.w)) * scale, .height = @as(f32, @floatFromInt(rect.h)) * scale }, .{ .x = 0, .y = 0 }, 0, color);
        }
        cursor += @as(f32, @floatFromInt(glyph.advance)) * scale;
    }
}

fn drawPiece(atlas: rl.Texture2D, rect: @import("field").Rect, x: i32, y: i32, w: i32, h: i32) void {
    rl.drawTexturePro(atlas, .{ .x = @floatFromInt(rect.x), .y = @floatFromInt(rect.y), .width = @floatFromInt(rect.w), .height = @floatFromInt(rect.h) }, .{ .x = @floatFromInt(x), .y = @floatFromInt(y), .width = @floatFromInt(w), .height = @floatFromInt(h) }, .{ .x = 0, .y = 0 }, 0, .white);
}
