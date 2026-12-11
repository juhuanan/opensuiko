//! Package a numbered FFmpeg PNG sequence with its declared dimensions and frame rate.
const std = @import("std");

fn checkedPng(bytes: []const u8, width: u16, height: u16) !void {
    if (bytes.len < 33 or !std.mem.eql(u8, bytes[0..16], "\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR") or
        std.mem.readInt(u32, bytes[16..20], .big) != width or
        std.mem.readInt(u32, bytes[20..24], .big) != height or
        !std.mem.endsWith(u8, bytes, "\x00\x00\x00\x00IEND\xae\x42\x60\x82"))
        return error.InvalidAviPngFrame;
}

pub fn runFfmpeg(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, args: []const []const u8) !void {
    const result = try std.process.run(allocator, io, .{
        .argv = args,
        .cwd = .{ .dir = dir },
        .stdout_limit = .limited(64 * 1024),
        .stderr_limit = .limited(64 * 1024),
    });
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);
    if (result.term != .exited or result.term.exited != 0) {
        std.log.err("ffmpeg failed: {s}", .{result.stderr});
        return error.AviCodecFailed;
    }
}

fn frameName(buf: []u8, i: usize) ![]const u8 {
    return std.fmt.bufPrint(buf, "{d:0>4}.png", .{i});
}

pub fn writeSjv(
    io: std.Io,
    allocator: std.mem.Allocator,
    scratch: std.Io.Dir,
    out_dir: std.Io.Dir,
    out_name: []const u8,
    width: u16,
    height: u16,
    fps: u16,
    count: u32,
) ![64]u8 {
    var iter = scratch.iterate();
    var found: usize = 0;
    while (try iter.next(io)) |entry| {
        if (std.mem.endsWith(u8, entry.name, ".png")) found += 1;
    }
    if (found != count) return error.UnexpectedAviFrameCount;
    const sizes = try allocator.alloc(u32, count);
    defer allocator.free(sizes);
    var name_buf: [32]u8 = undefined;
    for (sizes, 1..) |*sz, i| {
        const file = try scratch.openFile(io, try frameName(&name_buf, i), .{});
        defer file.close(io);
        const len = try file.length(io);
        if (len == 0 or len > 2 * 1024 * 1024) return error.InvalidAviFrameSize;
        sz.* = @intCast(len);
    }

    var hdr: std.ArrayList(u8) = .empty;
    defer hdr.deinit(allocator);
    try hdr.appendSlice(allocator, "SJV1");
    var tmp4: [4]u8 = undefined;
    var tmp2: [2]u8 = undefined;
    std.mem.writeInt(u16, &tmp2, width, .little);
    try hdr.appendSlice(allocator, &tmp2);
    std.mem.writeInt(u16, &tmp2, height, .little);
    try hdr.appendSlice(allocator, &tmp2);
    std.mem.writeInt(u16, &tmp2, fps, .little);
    try hdr.appendSlice(allocator, &tmp2);
    std.mem.writeInt(u32, &tmp4, count, .little);
    try hdr.appendSlice(allocator, &tmp4);

    var offset: u32 = 14 + 8 * count;
    for (sizes) |sz| {
        std.mem.writeInt(u32, &tmp4, offset, .little);
        try hdr.appendSlice(allocator, &tmp4);
        std.mem.writeInt(u32, &tmp4, sz, .little);
        try hdr.appendSlice(allocator, &tmp4);
        offset = std.math.add(u32, offset, sz) catch return error.SjvFileTooLarge;
    }

    const file = try out_dir.createFile(io, out_name, .{ .truncate = true });
    defer file.close(io);
    var sha = std.crypto.hash.sha2.Sha256.init(.{});
    sha.update(hdr.items);
    try file.writeStreamingAll(io, hdr.items);

    for (sizes, 1..) |sz, i| {
        const bytes = try scratch.readFileAlloc(io, try frameName(&name_buf, i), allocator, .limited(2 * 1024 * 1024));
        defer allocator.free(bytes);
        if (bytes.len != sz) return error.InvalidAviFrameSize;
        try checkedPng(bytes, width, height);
        sha.update(bytes);
        try file.writeStreamingAll(io, bytes);
    }
    var digest: [32]u8 = undefined;
    sha.final(&digest);
    return std.fmt.bytesToHex(digest, .lower);
}
