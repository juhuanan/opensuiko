//! Legacy-compatible SJV1 and WAV packaging. FFmpeg is the explicit
//! psxstr/MDEC/XA presentation codec; no Python or playback is needed.
const std = @import("std");
const ps1 = @import("ps1_release.zig");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const str = @import("str_stream.zig");
const zon = @import("zon_fmt.zig");

const Allocator = std.mem.Allocator;
const Sha = std.crypto.hash.sha2.Sha256;
const video_args = [_][]const u8{ "ffmpeg", "-y", "-loglevel", "error", "-f", "psxstr", "-i", "movie.str", "-an", "%04d.png" };
const audio_args = [_][]const u8{ "ffmpeg", "-y", "-loglevel", "error", "-f", "psxstr", "-i", "movie.str", "-vn", "-acodec", "pcm_s16le", "movie.wav" };

const Movie = struct {
    id: str.Id,
    disc_path: []const u8,
    lba_start: u64,
    lba_end: u64,
    sector_count: u32,
    video_sectors: u32,
    xa_sectors: u32,
    frames: u32,
    fps: u16 = str.fps,
    sample_rate_hz: u32 = str.sample_rate,
    duration_ms: u32,
    next_stage: str.Destination,
    skip_to: str.Destination = .title,
    media_accepted: bool = false,
    width: u16 = str.width,
    height: u16 = str.height,
    video_path: []const u8,
    video_sha256: []const u8,
    audio_path: []const u8,
    audio_sha256: []const u8,
};

const MovieEvidence = struct {
    id: str.Id,
    inventory: str.Inventory,
    codec_input_sha256: []const u8,
    pcm_sample_frames: usize,
};

fn ffmpeg(allocator: Allocator, io: std.Io, dir: std.Io.Dir, args: []const []const u8) ![]const u8 {
    const result = try std.process.run(allocator, io, .{
        .argv = args,
        .cwd = .{ .dir = dir },
        .stdout_limit = .limited(64 * 1024),
        .stderr_limit = .limited(64 * 1024),
    });
    defer allocator.free(result.stderr);
    errdefer allocator.free(result.stdout);
    if (result.term != .exited or result.term.exited != 0 or result.stderr.len != 0) {
        std.log.err("FFmpeg failed: {s}", .{result.stderr});
        return error.StrCodecFailed;
    }
    return result.stdout;
}

fn frameName(buf: []u8, i: usize) ![]const u8 {
    return std.fmt.bufPrint(buf, "{d:0>4}.png", .{i});
}

fn checkedPng(bytes: []const u8) !void {
    if (bytes.len < 33 or !std.mem.eql(u8, bytes[0..16], "\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR") or
        std.mem.readInt(u32, bytes[16..20], .big) != str.width or
        std.mem.readInt(u32, bytes[20..24], .big) != str.height or
        !std.mem.endsWith(u8, bytes, "\x00\x00\x00\x00IEND\xae\x42\x60\x82"))
        return error.InvalidStrPngFrame;
}

fn writePack(io: std.Io, allocator: Allocator, scratch: std.Io.Dir, root: std.Io.Dir, output: []const u8, count: u32) ![64]u8 {
    // There must be exactly the expected sequence of numbered codec frames.
    var iter = scratch.iterate();
    var found: usize = 0;
    while (try iter.next(io)) |entry| {
        if (std.mem.endsWith(u8, entry.name, ".png")) found += 1;
    }
    if (found != count) return error.UnexpectedDecodedStrFrameCount;

    const sizes = try allocator.alloc(u32, count);
    defer allocator.free(sizes);
    var name_buf: [32]u8 = undefined;
    for (sizes, 1..) |*size, i| {
        const file = try scratch.openFile(io, try frameName(&name_buf, i), .{});
        defer file.close(io);
        const length = try file.length(io);
        if (length == 0 or length > 1024 * 1024) return error.InvalidStrPngFrameSize;
        size.* = @intCast(length);
    }
    var header: std.Io.Writer.Allocating = .init(allocator);
    defer header.deinit();
    const w = &header.writer;
    try w.writeAll("SJV1");
    try w.writeInt(u16, str.width, .little);
    try w.writeInt(u16, str.height, .little);
    try w.writeInt(u16, str.fps, .little);
    try w.writeInt(u32, count, .little);
    var offset: u32 = 14 + 8 * count;
    for (sizes) |size| {
        try w.writeInt(u32, offset, .little);
        try w.writeInt(u32, size, .little);
        offset = std.math.add(u32, offset, size) catch return error.SjvFileTooLarge;
    }

    const file = try root.createFile(io, output, .{ .exclusive = true });
    defer file.close(io);
    var sha: Sha = .init(.{});
    sha.update(header.written());
    try file.writeStreamingAll(io, header.written());
    for (sizes, 1..) |size, i| {
        const bytes = try scratch.readFileAlloc(io, try frameName(&name_buf, i), allocator, .limited(1024 * 1024));
        defer allocator.free(bytes);
        if (bytes.len != size) return error.InvalidStrPngFrameSize;
        try checkedPng(bytes);
        sha.update(bytes);
        try file.writeStreamingAll(io, bytes);
    }
    return std.fmt.bytesToHex(sha.finalResult(), .lower);
}

fn sampleFrames(wav: []const u8) !usize {
    if (wav.len < 12 or !std.mem.eql(u8, wav[0..4], "RIFF") or !std.mem.eql(u8, wav[8..12], "WAVE") or
        try catalog.readU32(wav, 4) != wav.len - 8) return error.InvalidStrWav;
    var offset: usize = 12;
    var fmt = false;
    var data: ?usize = null;
    while (offset < wav.len) {
        if (wav.len - offset < 8) return error.InvalidStrWav;
        const id = wav[offset..][0..4];
        const size: usize = try catalog.readU32(wav, offset + 4);
        offset += 8;
        const padded = size + size % 2;
        if (padded > wav.len - offset) return error.InvalidStrWav;
        const bytes = wav[offset..][0..size];
        if (std.mem.eql(u8, id, "fmt ")) {
            if (fmt or size < 16 or try catalog.readU16(bytes, 0) != 1 or try catalog.readU16(bytes, 2) != 2 or
                try catalog.readU32(bytes, 4) != str.sample_rate or try catalog.readU32(bytes, 8) != str.sample_rate * 4 or
                try catalog.readU16(bytes, 12) != 4 or try catalog.readU16(bytes, 14) != 16)
                return error.InvalidStrWav;
            fmt = true;
        } else if (std.mem.eql(u8, id, "data")) {
            if (!fmt or data != null or size == 0 or size % 4 != 0) return error.InvalidStrWav;
            data = size / 4;
        }
        offset += padded;
    }
    return data orelse error.InvalidStrWav;
}

fn writeZon(io: std.Io, allocator: Allocator, root: std.Io.Dir, name: []const u8, value: anytype) !void {
    const raw = try zon.stringifyAlloc(allocator, value);
    defer allocator.free(raw);
    const file = try root.createFile(io, name, .{ .exclusive = true });
    defer file.close(io);
    try file.writeStreamingAll(io, raw);
}

/// Writes the exact legacy movie paths to a fresh candidate root. Temporary
/// codec input and numbered PNGs are removed on both success and failure.
pub fn compile(io: std.Io, allocator: Allocator, root: std.Io.Dir, image: *disc.Image, entries: []const catalog.CatalogEntry) !void {
    if (!image.geometry.isRaw()) return error.RawImageRequired;
    try root.createDir(io, "video", .default_dir);
    const version = try ffmpeg(allocator, io, root, &.{ "ffmpeg", "-version" });
    defer allocator.free(version);
    const specs = str.movies((try ps1.identify(io, allocator, image, entries)).id);
    var movies: [specs.len]Movie = undefined;
    var source: [specs.len]MovieEvidence = undefined;
    for (specs, &movies, &source) |spec, *movie, *evidence| {
        try root.createDir(io, ".codec", .default_dir);
        defer root.deleteTree(io, ".codec") catch |err| std.log.warn("codec scratch cleanup failed: {s}", .{@errorName(err)});
        var scratch = try root.openDir(io, ".codec", .{ .iterate = true });
        defer scratch.close(io);
        const stream = try str.extract(io, allocator, image, entries, spec);
        defer allocator.free(stream.sectors);
        try scratch.writeFile(io, .{ .sub_path = "movie.str", .data = stream.sectors });
        allocator.free(try ffmpeg(allocator, io, scratch, &video_args));
        allocator.free(try ffmpeg(allocator, io, scratch, &audio_args));
        const frames = stream.inventory.last_frame.id - @as(u32, if (spec.partial_last_chunks != null) 1 else 0);
        const basename = @tagName(spec.id);
        const video_path = try std.fmt.allocPrint(allocator, "video/{s}.sjv", .{basename});
        const audio_path = try std.fmt.allocPrint(allocator, "video/{s}.wav", .{basename});
        const wav = try scratch.readFileAlloc(io, "movie.wav", allocator, .limited(32 * 1024 * 1024));
        defer allocator.free(wav);
        const samples = try sampleFrames(wav);
        if (samples != stream.inventory.xa_sectors * 2016) return error.UnexpectedDecodedStrAudioLength;
        movie.* = .{
            .id = spec.id,
            .disc_path = spec.path,
            .lba_start = stream.source.lba,
            .lba_end = stream.source.lba + spec.sectors - 1,
            .sector_count = spec.sectors,
            .video_sectors = stream.inventory.video_sectors,
            .xa_sectors = stream.inventory.xa_sectors,
            .frames = frames,
            .duration_ms = (frames * 1000 + str.fps / 2) / str.fps,
            .next_stage = spec.next,
            .video_path = video_path,
            .video_sha256 = try allocator.dupe(u8, &try writePack(io, allocator, scratch, root, video_path, frames)),
            .audio_path = audio_path,
            .audio_sha256 = try zon.sha256HexAlloc(allocator, wav),
        };
        try root.writeFile(io, .{ .sub_path = audio_path, .data = wav });
        evidence.* = .{
            .id = spec.id,
            .inventory = stream.inventory,
            .codec_input_sha256 = try zon.sha256HexAlloc(allocator, stream.sectors),
            .pcm_sample_frames = samples,
        };
    }
    try writeZon(io, allocator, root, "video/movies.zon", .{
        .schema = "suikoden-movies/1",
        .decoder = "str_package.zig",
        .media_accepted = false,
        .movies = movies,
    });
    try writeZon(io, allocator, root, "movies-source.zon", .{
        .schema = "suikoden-str-package-source/1",
        .qualification = "legacy package cuts; not full-disc movie extents",
        .codec_version = version,
        .video_args = video_args,
        .audio_args = audio_args,
        .movies = source,
    });
}

test "SJV frame validation rejects a truncated PNG and WAV parser rejects a truncated file" {
    try std.testing.expectError(error.InvalidStrPngFrame, checkedPng("\x89PNG\r\n\x1a\n"));
    try std.testing.expectError(error.InvalidStrWav, sampleFrames("RIFF\x0f\x00\x00\x00WAVE"));
}
