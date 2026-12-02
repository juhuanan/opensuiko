//! Pixel policy for qualified source UI and dialogue portraits. Title art
//! uses its own five-bit expansion and must not use this conversion.
const ps1_color = @import("ps1_color.zig");
const Pixel = @import("rgba_png.zig").Pixel;

pub const Alpha = enum { binary, psx_window };

pub fn rgba(word: u16, alpha: Alpha) Pixel {
    return ps1_color.rgba(word, alpha == .psx_window);
}
