//! Pure-Zig decoder for PS1 15-bit BGR555 / PSX15 raw textures (`battle/*.bgr555`, `startup_logo.psx15`).
const std = @import("std");

pub const width_presets = [_]u32{ 64, 128, 256, 320, 512 };

pub const DecodedImage = struct {
    width: u32,
    height: u32,
    pixels: []u8,

    pub fn deinit(self: *DecodedImage, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
        self.* = undefined;
    }
};

fn expand5(v: u5) u8 {
    const n: u8 = v;
    return (n << 3) | (n >> 2);
}

pub fn inferWidth(byte_len: usize, is_psx15_logo: bool) u32 {
    if (is_psx15_logo or byte_len == 320 * 240 * 2) return 320;
    const texels = byte_len / 2;
    if (texels == 0) return 64;
    if (texels % 256 == 0 and texels >= 256 * 16) return 256;
    if (texels % 128 == 0 and texels >= 128 * 16) return 128;
    if (texels % 64 == 0) return 64;
    return 128;
}

pub fn decodeRgba(
    allocator: std.mem.Allocator,
    raw: []const u8,
    requested_width: ?u32,
    opaque_zero: bool,
) !DecodedImage {
    const texel_count = raw.len / 2;
    if (texel_count == 0) return error.EmptyBgr555Image;
    const width: u32 = @max(@as(u32, 1), requested_width orelse inferWidth(raw.len, opaque_zero));
    const height: u32 = @intCast(@max(@as(usize, 1), (texel_count + width - 1) / width));
    const pixels = try allocator.alloc(u8, @as(usize, width) * height * 4);
    errdefer allocator.free(pixels);
    @memset(pixels, 0);

    for (0..texel_count) |i| {
        const word = std.mem.readInt(u16, raw[2 * i ..][0..2], .little);
        if (word == 0 and !opaque_zero) {
            pixels[4 * i ..][0..4].* = .{ 0, 0, 0, 0 };
        } else {
            pixels[4 * i ..][0..4].* = .{
                expand5(@truncate(word)),
                expand5(@truncate(word >> 5)),
                expand5(@truncate(word >> 10)),
                255,
            };
        }
    }
    return .{ .width = width, .height = height, .pixels = pixels };
}

test "inferWidth picks 320 for startup_logo and 256/128/64 for battle sheets" {
    try std.testing.expectEqual(@as(u32, 320), inferWidth(320 * 240 * 2, true));
    try std.testing.expectEqual(@as(u32, 256), inferWidth(256 * 128 * 2, false));
    try std.testing.expectEqual(@as(u32, 64), inferWidth(49280, false));
    try std.testing.expectEqual(@as(u32, 64), inferWidth(64 * 8 * 2, false));
}

test "decodeRgba handles transparency, 5-bit expansion, and opaque psx15 black" {
    const raw = [_]u8{
        0x00, 0x00, // 0x0000 transparent (or opaque black when opaque_zero)
        0x1F, 0x00, // pure red (31, 0, 0)
        0xE0, 0x03, // pure green (0, 31, 0)
        0x00, 0x7C, // pure blue (0, 0, 31)
    };
    var sprite = try decodeRgba(std.testing.allocator, &raw, 2, false);
    defer sprite.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u32, 2), sprite.width);
    try std.testing.expectEqual(@as(u32, 2), sprite.height);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0, 0 }, sprite.pixels[0..4]);
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, sprite.pixels[4..8]);
    try std.testing.expectEqualSlices(u8, &.{ 0, 255, 0, 255 }, sprite.pixels[8..12]);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 255, 255 }, sprite.pixels[12..16]);

    var logo = try decodeRgba(std.testing.allocator, &raw, 4, true);
    defer logo.deinit(std.testing.allocator);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0, 255 }, logo.pixels[0..4]);
}
