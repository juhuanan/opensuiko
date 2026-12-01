//! Deterministic RGBA8 PNG serialization for native candidate atlases.
const std = @import("std");
const Writer = std.Io.Writer;
pub const Pixel = [4]u8;

fn chunk(out: *Writer, kind: *const [4]u8, data: []const u8) !void {
    var crc = std.hash.Crc32.init();
    crc.update(kind);
    crc.update(data);
    try out.writeInt(u32, @intCast(data.len), .big);
    try out.writeAll(kind);
    try out.writeAll(data);
    try out.writeInt(u32, crc.final(), .big);
}

pub fn encode(allocator: std.mem.Allocator, width: u32, height: u32, pixels: []const Pixel) ![]u8 {
    if (width == 0 or height == 0 or pixels.len != @as(u64, width) * height) return error.InvalidImageSize;
    var compressed = try Writer.Allocating.initCapacity(allocator, 4096);
    defer compressed.deinit();
    const flate = std.compress.flate;
    const window = try allocator.alloc(u8, flate.max_window_len);
    defer allocator.free(window);
    var stream = try flate.Compress.init(&compressed.writer, window, .zlib, .default);
    for (0..height) |row| {
        try stream.writer.writeByte(0); // PNG filter None.
        try stream.writer.writeAll(std.mem.sliceAsBytes(pixels[row * width ..][0..width]));
    }
    try stream.finish();

    var out: Writer.Allocating = .init(allocator);
    defer out.deinit();
    try out.writer.writeAll("\x89PNG\r\n\x1a\n");
    var header: [13]u8 = .{ 0, 0, 0, 0, 0, 0, 0, 0, 8, 6, 0, 0, 0 };
    std.mem.writeInt(u32, header[0..4], width, .big);
    std.mem.writeInt(u32, header[4..8], height, .big);
    try chunk(&out.writer, "IHDR", &header);
    try chunk(&out.writer, "IDAT", compressed.written());
    try chunk(&out.writer, "IEND", "");
    return out.toOwnedSlice();
}

/// Decode the non-interlaced RGBA8 atlas consumed by the world-layer compiler.
pub fn decode(allocator: std.mem.Allocator, bytes: []const u8, width: u32, height: u32) ![]Pixel {
    var input = std.Io.Reader.fixed(bytes);
    if (!std.mem.eql(u8, try input.take(8), "\x89PNG\r\n\x1a\n")) return error.InvalidPng;
    var compressed: std.ArrayList(u8) = .empty;
    defer compressed.deinit(allocator);
    var have_header = false;
    while (true) {
        const len = try input.takeInt(u32, .big);
        const kind = try input.take(4);
        const data = try input.take(len);
        var crc = std.hash.Crc32.init();
        crc.update(kind);
        crc.update(data);
        if (crc.final() != try input.takeInt(u32, .big)) return error.InvalidChunkChecksum;
        if (std.mem.eql(u8, kind, "IHDR")) {
            if (have_header or data.len != 13 or width == 0 or height == 0 or
                std.mem.readInt(u32, data[0..4], .big) != width or std.mem.readInt(u32, data[4..8], .big) != height) return error.InvalidImageSize;
            if (!std.mem.eql(u8, data[8..], &.{ 8, 6, 0, 0, 0 })) return error.UnsupportedPng;
            have_header = true;
        } else if (!have_header) {
            return error.InvalidPng;
        } else if (std.mem.eql(u8, kind, "IDAT")) {
            try compressed.appendSlice(allocator, data);
        } else if (std.mem.eql(u8, kind, "IEND")) {
            if (len != 0 or input.bufferedLen() != 0 or compressed.items.len == 0) return error.InvalidPng;
            break;
        } else if (!std.ascii.isLower(kind[0]) and !std.mem.eql(u8, kind, "PLTE")) return error.UnsupportedPng;
    }
    const pixels = try allocator.alloc(Pixel, try std.math.mul(usize, width, height));
    errdefer allocator.free(pixels);
    const flate = std.compress.flate;
    const window = try allocator.alloc(u8, flate.max_window_len);
    defer allocator.free(window);
    var payload = std.Io.Reader.fixed(compressed.items);
    var stream = flate.Decompress.init(&payload, .zlib, window);
    var previous: []const u8 = &.{};
    for (0..height) |y| {
        const filter = try stream.reader.takeByte();
        const row = std.mem.sliceAsBytes(pixels[y * width ..][0..width]);
        try stream.reader.readSliceAll(row);
        try unfilter(filter, row, previous);
        previous = row;
    }
    _ = stream.reader.takeByte() catch |err| switch (err) {
        error.EndOfStream => return if (payload.bufferedLen() == 0) pixels else error.InvalidPng,
        else => return err,
    };
    return error.InvalidImageSize;
}

fn unfilter(filter: u8, row: []u8, previous: []const u8) !void {
    if (filter == 0) return;
    if (filter > 4) return error.InvalidPngFilter;
    for (row, 0..) |*byte, x| {
        const left = if (x >= 4) row[x - 4] else 0;
        const above = if (previous.len != 0) previous[x] else 0;
        const upper_left = if (previous.len != 0 and x >= 4) previous[x - 4] else 0;
        byte.* +%= switch (filter) {
            1 => left,
            2 => above,
            3 => @intCast((@as(u16, left) + above) / 2),
            4 => blk: {
                const p = @as(i16, left) + above - upper_left;
                const a = @abs(p - left);
                const b = @abs(p - above);
                const c = @abs(p - upper_left);
                break :blk if (a <= b and a <= c) left else if (b <= c) above else upper_left;
            },
            else => unreachable,
        };
    }
}

test "world atlas RGBA8 PNG checks dimensions and CRC and preserves alpha" {
    const pixels = [_]Pixel{ .{ 255, 2, 3, 0 }, .{ 5, 9, 36, 127 } };
    const bytes = try encode(std.testing.allocator, 1, 2, &pixels);
    defer std.testing.allocator.free(bytes);
    const decoded = try decode(std.testing.allocator, bytes, 1, 2);
    defer std.testing.allocator.free(decoded);
    try std.testing.expectEqualSlices(Pixel, &pixels, decoded);
    try std.testing.expectError(error.InvalidImageSize, decode(std.testing.allocator, bytes, 2, 1));
    bytes[bytes.len - 1] ^= 1;
    try std.testing.expectError(error.InvalidChunkChecksum, decode(std.testing.allocator, bytes, 1, 2));
}

test "world atlas reconstructs all PNG scanline filters" {
    const above = [_]u8{ 10, 10, 10, 10, 15, 15, 15, 15 };
    for ([_][2]u8{ .{ 20, 40 }, .{ 20, 20 }, .{ 10, 25 }, .{ 15, 23 }, .{ 10, 20 } }, 0..) |residual, filter| {
        var row: [8]u8 = undefined;
        @memset(row[0..4], residual[0]);
        @memset(row[4..], residual[1]);
        try unfilter(@intCast(filter), &row, &above);
        try std.testing.expectEqualSlices(u8, &.{ 20, 20, 20, 20, 40, 40, 40, 40 }, &row);
    }
}
