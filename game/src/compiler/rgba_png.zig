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
