//! Sega Saturn VDP1/VDP2 15-bit BGR555 big-endian color helpers.
//! Saturn CRAM and VDP1 RGB words share the same bit layout as PS1
//! (bits 0..4 red, 5..9 green, 10..14 blue), stored big-endian on SH-2.
const std = @import("std");
const ps1_color = @import("compiler_shared").ps1_color;
const Pixel = @import("compiler_shared").rgba_png.Pixel;

pub fn readBe16(bytes: []const u8, offset: usize) u16 {
    return std.mem.readInt(u16, bytes[offset..][0..2], .big);
}

/// Decode a Saturn VDP2 CRAM color entry (index 0 transparent when requested).
pub fn vdp2Rgba(word: u16, index: u8, transparent_zero: bool) Pixel {
    if (transparent_zero and index == 0) return .{ 0, 0, 0, 0 };
    return ps1_color.opaquePixel(word);
}

/// Decode a Saturn VDP1 RGB555 sprite/palette word.
/// On VDP1, bit 15 = 1 marks an RGB color and 0x0000 is transparent.
pub fn vdp1Rgba(word: u16) Pixel {
    if (word == 0) return .{ 0, 0, 0, 0 };
    return ps1_color.opaquePixel(word);
}

/// Decode a 256-entry big-endian BGR555 palette into RGBA8 pixels.
pub fn decodePalette256(palette_be: []const u8, transparent_zero: bool) [256]Pixel {
    std.debug.assert(palette_be.len >= 512);
    var out: [256]Pixel = undefined;
    for (0..256) |i| {
        out[i] = vdp2Rgba(readBe16(palette_be, i * 2), @intCast(i), transparent_zero);
    }
    return out;
}

test "saturn_color decodes big-endian BGR555 extremes and transparency" {
    try std.testing.expectEqual(@as(u16, 0x7FFF), readBe16(&.{ 0x7F, 0xFF }, 0));
    try std.testing.expectEqual(Pixel{ 255, 255, 255, 255 }, vdp2Rgba(0x7FFF, 1, true));
    try std.testing.expectEqual(Pixel{ 0, 0, 0, 0 }, vdp2Rgba(0x7FFF, 0, true));
    try std.testing.expectEqual(Pixel{ 255, 0, 0, 255 }, vdp1Rgba(0x801F));
    try std.testing.expectEqual(Pixel{ 0, 255, 0, 255 }, vdp1Rgba(0x83E0));
    try std.testing.expectEqual(Pixel{ 0, 0, 255, 255 }, vdp1Rgba(0xFC00));
    try std.testing.expectEqual(Pixel{ 0, 0, 0, 0 }, vdp1Rgba(0x0000));
}
