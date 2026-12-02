//! Shared PS1 BGR555 -> RGBA8888 / RGB888 color conversion helpers.
const std = @import("std");
const Pixel = @import("rgba_png.zig").Pixel;

pub fn channel5(word: u16, shift: u4) u8 {
    return @intCast(((word >> shift) & 0x1F) * 255 / 31);
}

pub fn rgb(word: u16) [3]u8 {
    return .{ channel5(word, 0), channel5(word, 5), channel5(word, 10) };
}

pub fn opaquePixel(word: u16) Pixel {
    const c = rgb(word);
    return .{ c[0], c[1], c[2], 255 };
}

pub fn rgba(word: u16, semi_transparent: bool) Pixel {
    if (word == 0) return .{ 0, 0, 0, 0 };
    const c = rgb(word);
    const a: u8 = if (semi_transparent and (word & 0x8000 != 0)) 128 else 255;
    return .{ c[0], c[1], c[2], a };
}

pub fn pixelWithZero(word: u16, draw_zero_black: bool) Pixel {
    const c = rgb(word);
    return .{ c[0], c[1], c[2], if (word == 0 and !draw_zero_black) 0 else 255 };
}

test "ps1_color preserves channel extremes, STP semi-transparency, and zero policies" {
    try std.testing.expectEqual([3]u8{ 0, 0, 0 }, rgb(0x0000));
    try std.testing.expectEqual([3]u8{ 255, 0, 0 }, rgb(0x001F));
    try std.testing.expectEqual([3]u8{ 0, 255, 0 }, rgb(0x03E0));
    try std.testing.expectEqual([3]u8{ 0, 0, 255 }, rgb(0x7C00));
    try std.testing.expectEqual([3]u8{ 255, 255, 255 }, rgb(0x7FFF));

    try std.testing.expectEqual(Pixel{ 0, 0, 0, 0 }, rgba(0x0000, true));
    try std.testing.expectEqual(Pixel{ 0, 0, 0, 255 }, rgba(0x8000, false));
    try std.testing.expectEqual(Pixel{ 0, 0, 0, 128 }, rgba(0x8000, true));
    try std.testing.expectEqual(Pixel{ 255, 0, 0, 128 }, rgba(0x801F, true));

    try std.testing.expectEqual(Pixel{ 0, 0, 0, 255 }, opaquePixel(0x0000));
    try std.testing.expectEqual(Pixel{ 0, 0, 0, 0 }, pixelWithZero(0x0000, false));
    try std.testing.expectEqual(Pixel{ 0, 0, 0, 255 }, pixelWithZero(0x0000, true));
}
