//! Microsoft SZDD (COMPRESS.EXE) decompressor and Windows BMP (4/8/24bpp BI_RGB)
//! decoder for Suikoden PC `.CBM` assets.
const std = @import("std");
const Pixel = @import("compiler_shared").rgba_png.Pixel;

pub const szdd_magic = "SZDD\x88\xf0\x27\x33";

pub const BmpImage = struct {
    width: u32,
    height: u32,
    bpp: u16,
    pixels: []Pixel,

    pub fn deinit(self: BmpImage, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }
};

/// Decompress a Microsoft SZDD (mode 'A') stream, asserting exact unpacked size.
pub fn decodeSzdd(allocator: std.mem.Allocator, data: []const u8) ![]u8 {
    if (data.len < 14 or !std.mem.eql(u8, data[0..8], szdd_magic)) return error.InvalidSzddMagic;
    if (data[8] != 0x41) return error.UnsupportedSzddMode;
    const unpacked_size = std.mem.readInt(u32, data[10..14], .little);
    if (unpacked_size > 32 * 1024 * 1024) return error.SzddOutputTooLarge;

    var ring: [4096]u8 = @splat(' ');
    var r: usize = 4096 - 16;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, unpacked_size);

    var pos: usize = 14;
    while (pos < data.len) {
        const flags = data[pos];
        pos += 1;
        var bit: u3 = 0;
        while (true) : (bit += 1) {
            if (pos >= data.len) break;
            if ((flags & (@as(u8, 1) << bit)) != 0) {
                const b = data[pos];
                pos += 1;
                try out.append(allocator, b);
                ring[r] = b;
                r = (r + 1) & 4095;
            } else {
                if (pos + 1 >= data.len) return error.TruncatedSzddStream;
                const lo: usize = data[pos];
                const hi: usize = data[pos + 1];
                pos += 2;
                var offset: usize = lo | ((hi & 0xF0) << 4);
                const length: usize = (hi & 0x0F) + 3;
                for (0..length) |_| {
                    const b = ring[offset];
                    try out.append(allocator, b);
                    ring[r] = b;
                    offset = (offset + 1) & 4095;
                    r = (r + 1) & 4095;
                }
            }
            if (bit == 7) break;
        }
    }
    if (out.items.len != unpacked_size) return error.SzddSizeMismatch;
    return out.toOwnedSlice(allocator);
}

/// Decode a `.CBM` blob (SZDD-compressed BMP or raw BMP) into BMP bytes.
pub fn decodeCbmToBmp(allocator: std.mem.Allocator, data: []const u8) ![]u8 {
    if (data.len >= 2 and std.mem.eql(u8, data[0..2], "BM")) {
        return allocator.dupe(u8, data);
    }
    if (data.len >= 8 and std.mem.eql(u8, data[0..8], szdd_magic)) {
        const bmp = try decodeSzdd(allocator, data);
        errdefer allocator.free(bmp);
        if (bmp.len < 54 or !std.mem.eql(u8, bmp[0..2], "BM")) return error.InvalidBmpMagic;
        return bmp;
    }
    return error.InvalidCbmHeader;
}

/// Decode an uncompressed 4bpp, 8bpp, or 24bpp Windows BMP into RGBA pixels.
pub fn decodeBmp(allocator: std.mem.Allocator, bmp: []const u8) !BmpImage {
    if (bmp.len < 54 or !std.mem.eql(u8, bmp[0..2], "BM")) return error.InvalidBmpMagic;
    const pixel_offset = std.mem.readInt(u32, bmp[10..14], .little);
    const dib_size = std.mem.readInt(u32, bmp[14..18], .little);
    const w_signed = std.mem.readInt(i32, bmp[18..22], .little);
    const h_signed = std.mem.readInt(i32, bmp[22..26], .little);
    const planes = std.mem.readInt(u16, bmp[26..28], .little);
    const bpp = std.mem.readInt(u16, bmp[28..30], .little);
    const comp = std.mem.readInt(u32, bmp[30..34], .little);
    if (planes != 1 or comp != 0 or w_signed <= 0 or h_signed == 0) return error.UnsupportedBmp;
    if (bpp != 4 and bpp != 8 and bpp != 24) return error.UnsupportedBmpDepth;

    const w: u32 = @intCast(w_signed);
    const top_down = h_signed < 0;
    const h: u32 = @intCast(if (top_down) -h_signed else h_signed);

    var palette: [256]Pixel = @splat(.{ 0, 0, 0, 255 });
    if (bpp == 4 or bpp == 8) {
        const colors_used = std.mem.readInt(u32, bmp[46..50], .little);
        const pal_count: usize = if (colors_used != 0) @min(colors_used, 256) else (@as(usize, 1) << @intCast(bpp));
        const pal_off: usize = 14 + dib_size;
        if (pal_off + pal_count * 4 > bmp.len) return error.TruncatedBmpPalette;
        for (0..pal_count) |i| {
            const o = pal_off + i * 4;
            palette[i] = .{ bmp[o + 2], bmp[o + 1], bmp[o], 255 };
        }
    }

    const row_bytes: usize = ((@as(usize, w) * bpp + 31) / 32) * 4;
    if (@as(usize, pixel_offset) + row_bytes * h > bmp.len) return error.TruncatedBmpPixels;

    const pixels = try allocator.alloc(Pixel, @as(usize, w) * h);
    errdefer allocator.free(pixels);

    for (0..h) |dst_y| {
        const src_y = if (top_down) dst_y else (h - 1 - dst_y);
        const row_start = @as(usize, pixel_offset) + src_y * row_bytes;
        const dst_row = dst_y * w;
        if (bpp == 24) {
            for (0..w) |x| {
                const si = row_start + x * 3;
                pixels[dst_row + x] = .{ bmp[si + 2], bmp[si + 1], bmp[si], 255 };
            }
        } else if (bpp == 8) {
            for (0..w) |x| {
                pixels[dst_row + x] = palette[bmp[row_start + x]];
            }
        } else {
            for (0..w) |x| {
                const byte = bmp[row_start + (x >> 1)];
                const idx = if ((x & 1) == 0) (byte >> 4) else (byte & 0x0F);
                pixels[dst_row + x] = palette[idx];
            }
        }
    }
    return .{ .width = w, .height = h, .bpp = bpp, .pixels = pixels };
}

pub fn decodeCbm(allocator: std.mem.Allocator, data: []const u8) !BmpImage {
    const bmp = try decodeCbmToBmp(allocator, data);
    defer allocator.free(bmp);
    return decodeBmp(allocator, bmp);
}

test "decodeSzdd handles literals, backreferences, and size-mismatch errors" {
    const allocator = std.testing.allocator;
    var stream: [21]u8 = undefined;
    @memcpy(stream[0..8], szdd_magic);
    stream[8] = 0x41;
    stream[9] = 0x00;
    std.mem.writeInt(u32, stream[10..14], 8, .little);
    stream[14] = 0x0F; // 4 literals then 1 backref
    @memcpy(stream[15..19], "ABCD");
    stream[19] = 0xF0; // ring offset 0xFF0 (4096 - 16), len = 1 + 3 = 4
    stream[20] = 0xF1;

    const decoded = try decodeSzdd(allocator, &stream);
    defer allocator.free(decoded);
    try std.testing.expectEqualStrings("ABCDABCD", decoded);

    std.mem.writeInt(u32, stream[10..14], 99, .little);
    try std.testing.expectError(error.SzddSizeMismatch, decodeSzdd(allocator, &stream));
}

test "decodeBmp handles 24bpp bottom-up and top-down images" {
    const allocator = std.testing.allocator;
    var bmp: [54 + 16]u8 = @splat(0);
    bmp[0] = 'B';
    bmp[1] = 'M';
    std.mem.writeInt(u32, bmp[2..6], bmp.len, .little);
    std.mem.writeInt(u32, bmp[10..14], 54, .little);
    std.mem.writeInt(u32, bmp[14..18], 40, .little);
    std.mem.writeInt(i32, bmp[18..22], 2, .little);
    std.mem.writeInt(i32, bmp[22..26], 2, .little);
    std.mem.writeInt(u16, bmp[26..28], 1, .little);
    std.mem.writeInt(u16, bmp[28..30], 24, .little);
    // Row 0 (bottom): blue (0,0,255), green (0,255,0) -> BGR
    @memcpy(bmp[54..60], &[_]u8{ 255, 0, 0, 0, 255, 0 });
    // Row 1 (top): red (255,0,0), white (255,255,255) -> BGR
    @memcpy(bmp[62..68], &[_]u8{ 0, 0, 255, 255, 255, 255 });

    const img = try decodeBmp(allocator, &bmp);
    defer img.deinit(allocator);
    try std.testing.expectEqual(@as(u32, 2), img.width);
    try std.testing.expectEqual(@as(u32, 2), img.height);
    try std.testing.expectEqual(Pixel{ 255, 0, 0, 255 }, img.pixels[0]);
    try std.testing.expectEqual(Pixel{ 255, 255, 255, 255 }, img.pixels[1]);
    try std.testing.expectEqual(Pixel{ 0, 0, 255, 255 }, img.pixels[2]);
    try std.testing.expectEqual(Pixel{ 0, 255, 0, 255 }, img.pixels[3]);
}
