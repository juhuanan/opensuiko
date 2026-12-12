const std = @import("std");

pub const Frame = struct { offset: u32, size: u32 };
pub const Format = struct {
    width: u16,
    height: u16,
    fps: u16,
    count: u32,
};
pub const s2_opening: Format = .{ .width = 320, .height = 224, .fps = 15, .count = 2382 };

pub const Index = struct {
    format: Format,
    frames: []Frame,
    max_frame: u32,

    pub fn load(a: std.mem.Allocator, io: std.Io, file: std.Io.File, exact: ?Format) !Index {
        const file_size = try file.length(io);
        var hdr: [14]u8 = undefined;
        if (try file.readPositionalAll(io, &hdr, 0) != hdr.len) return error.InvalidMovieFile;
        if (!std.mem.eql(u8, hdr[0..4], "SJV1")) return error.InvalidMovieHeader;
        const format: Format = .{
            .width = std.mem.readInt(u16, hdr[4..6], .little),
            .height = std.mem.readInt(u16, hdr[6..8], .little),
            .fps = std.mem.readInt(u16, hdr[8..10], .little),
            .count = std.mem.readInt(u32, hdr[10..14], .little),
        };
        if (format.width == 0 or format.height == 0 or format.fps == 0 or format.count == 0 or format.count > 20000)
            return error.InvalidMovieHeader;
        if (exact) |expect| if (!std.meta.eql(format, expect)) return error.UnexpectedMovieFormat;
        const bytes = try a.alloc(u8, @as(usize, format.count) * 8);
        defer a.free(bytes);
        if (try file.readPositionalAll(io, bytes, hdr.len) != bytes.len) return error.InvalidMovieIndex;
        const frames = try a.alloc(Frame, format.count);
        errdefer a.free(frames);
        var last_end: u64 = hdr.len + bytes.len;
        var max_frame: u32 = 0;
        for (frames, 0..) |*frame, i| {
            frame.* = .{
                .offset = std.mem.readInt(u32, bytes[i * 8 ..][0..4], .little),
                .size = std.mem.readInt(u32, bytes[i * 8 + 4 ..][0..4], .little),
            };
            const end: u64 = @as(u64, frame.offset) + frame.size;
            if (frame.size == 0 or frame.size > 4 * 1024 * 1024 or frame.offset < last_end or end > file_size or
                (exact != null and frame.offset != last_end)) return error.InvalidMovieIndex;
            last_end = end;
            max_frame = @max(max_frame, frame.size);
        }
        if (exact != null and last_end != file_size) return error.InvalidMovieIndex;
        return .{ .format = format, .frames = frames, .max_frame = max_frame };
    }
};

test "movie frame index holds reordered, empty, and truncated payloads" {
    const t = std.testing;
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    var data = "SJV1\x40\x01\xf0\x00\x0f\x00\x02\x00\x00\x00\x1e\x00\x00\x00\x01\x00\x00\x00\x1f\x00\x00\x00\x01\x00\x00\x00ab".*;
    try temp.dir.writeFile(t.io, .{ .sub_path = "movie", .data = &data });
    {
        const f = try temp.dir.openFile(t.io, "movie", .{});
        defer f.close(t.io);
        const p = try Index.load(t.allocator, t.io, f, null);
        defer t.allocator.free(p.frames);
        try t.expectEqual(@as(usize, 2), p.frames.len);
        try t.expectError(error.UnexpectedMovieFormat, Index.load(t.allocator, t.io, f, s2_opening));
    }
    for ([_][2]u8{ .{ 22, 30 }, .{ 26, 0 }, .{ 26, 2 } }) |mut| {
        const v = data[mut[0]];
        data[mut[0]] = mut[1];
        try temp.dir.writeFile(t.io, .{ .sub_path = "movie", .data = &data });
        data[mut[0]] = v;
        const f = try temp.dir.openFile(t.io, "movie", .{});
        defer f.close(t.io);
        try t.expectError(error.InvalidMovieIndex, Index.load(t.allocator, t.io, f, null));
    }
}

test "shared player index resolves the original Suikoden II terminal frame" {
    const t = std.testing;
    const path = t.environ.getAlloc(t.allocator, "SUIKODEN_TEST_S2_MOVIE_ARCHIVE") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer t.allocator.free(path);
    const file = try std.Io.Dir.cwd().openFile(t.io, path, .{});
    defer file.close(t.io);
    const index = try Index.load(t.allocator, t.io, file, s2_opening);
    defer t.allocator.free(index.frames);
    // Frames are one-based on the disc and zero-based in SJV. The five
    // physically complete chunks after 2377 remain addressable evidence.
    for ([_]usize{ 0, 2376, 2381 }) |i| {
        const frame = index.frames[i];
        var png: [24]u8 = undefined;
        try t.expectEqual(png.len, try file.readPositionalAll(t.io, &png, frame.offset));
        try t.expectEqualStrings("\x89PNG\r\n\x1a\n", png[0..8]);
        try t.expectEqual(@as(u32, 320), std.mem.readInt(u32, png[16..20], .big));
        try t.expectEqual(@as(u32, 224), std.mem.readInt(u32, png[20..24], .big));
    }
}
