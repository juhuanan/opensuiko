//! Pixel policy for qualified source UI and dialogue portraits. Title art
//! uses its own five-bit expansion and must not use this conversion.
const Pixel = @import("rgba_png.zig").Pixel;

pub const Alpha = enum { binary, psx_window };

pub fn rgba(word: u16, alpha: Alpha) Pixel {
    return .{
        @intCast((word & 31) * 255 / 31),
        @intCast(((word >> 5) & 31) * 255 / 31),
        @intCast(((word >> 10) & 31) * 255 / 31),
        if (word == 0) 0 else if (alpha == .psx_window and word & 0x8000 != 0) 128 else 255,
    };
}
