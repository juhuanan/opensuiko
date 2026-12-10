//! Sega Saturn opening FMV (`TM_GENSO.AVI`) SJV1 + WAV packager.
//!
//! Mirrors `str_package.zig`: extracts the ISO9660 `TM_GENSO.AVI` container
//! (Duck TrueMotion 1 `160x160 SAR 2:1` @ 15 fps, 1,855 frames + Duck DK4
//! IMA ADPCM 44,100 Hz stereo), invokes `ffmpeg` as the explicit presentation
//! codec to decode pixel-accurate `320x240` letterboxed PNG frames
//! (`scale=320:160,pad=320:240:0:40:black`) and 16-bit PCM WAV audio, and
//! writes an engine-compatible `SJV1` frame archive (`video/opening.sjv`),
//! `video/opening.wav`, and `video/video.zon`.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const saturn_release = @import("saturn_release.zig");
const zon = @import("zon_fmt.zig");

pub const output_width: u16 = 320;
pub const output_height: u16 = 240;
pub const output_fps: u16 = 15;
pub const expected_frames: u32 = 1855;
pub const expected_sample_rate: u32 = 44100;

pub const SjvHeader = struct {
    width: u16,
    height: u16,
    fps: u16,
    frame_count: u32,
};

pub fn parseSjvHeader(bytes: []const u8) !SjvHeader {
    if (bytes.len < 14 or !std.mem.eql(u8, bytes[0..4], "SJV1")) return error.InvalidSjvHeader;
    const width = std.mem.readInt(u16, bytes[4..6], .little);
    const height = std.mem.readInt(u16, bytes[6..8], .little);
    const fps = std.mem.readInt(u16, bytes[8..10], .little);
    const count = std.mem.readInt(u32, bytes[10..14], .little);
    if (width == 0 or height == 0 or fps == 0 or count == 0 or count > 20000) return error.InvalidSjvHeader;
    return .{ .width = width, .height = height, .fps = fps, .frame_count = count };
}

fn checkedPng(bytes: []const u8) !void {
    if (bytes.len < 33 or !std.mem.eql(u8, bytes[0..16], "\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR") or
        std.mem.readInt(u32, bytes[16..20], .big) != output_width or
        std.mem.readInt(u32, bytes[20..24], .big) != output_height or
        !std.mem.endsWith(u8, bytes, "\x00\x00\x00\x00IEND\xae\x42\x60\x82"))
        return error.InvalidSaturnVideoPngFrame;
}

fn runFfmpeg(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, args: []const []const u8) !void {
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
        return error.SaturnVideoCodecFailed;
    }
}

fn frameName(buf: []u8, i: usize) ![]const u8 {
    return std.fmt.bufPrint(buf, "{d:0>4}.png", .{i});
}

fn writeSjv(
    io: std.Io,
    allocator: std.mem.Allocator,
    scratch: std.Io.Dir,
    out_dir: std.Io.Dir,
    out_name: []const u8,
    count: u32,
) ![64]u8 {
    const sizes = try allocator.alloc(u32, count);
    defer allocator.free(sizes);
    var name_buf: [32]u8 = undefined;
    for (sizes, 1..) |*sz, i| {
        const file = try scratch.openFile(io, try frameName(&name_buf, i), .{});
        defer file.close(io);
        const len = try file.length(io);
        if (len == 0 or len > 2 * 1024 * 1024) return error.InvalidSaturnVideoFrameSize;
        sz.* = @intCast(len);
    }

    var hdr: std.ArrayList(u8) = .empty;
    defer hdr.deinit(allocator);
    try hdr.appendSlice(allocator, "SJV1");
    var tmp4: [4]u8 = undefined;
    var tmp2: [2]u8 = undefined;
    std.mem.writeInt(u16, &tmp2, output_width, .little);
    try hdr.appendSlice(allocator, &tmp2);
    std.mem.writeInt(u16, &tmp2, output_height, .little);
    try hdr.appendSlice(allocator, &tmp2);
    std.mem.writeInt(u16, &tmp2, output_fps, .little);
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
        if (bytes.len != sz) return error.InvalidSaturnVideoFrameSize;
        try checkedPng(bytes);
        sha.update(bytes);
        try file.writeStreamingAll(io, bytes);
    }
    var digest: [32]u8 = undefined;
    sha.final(&digest);
    return std.fmt.bytesToHex(digest, .lower);
}

pub const ExportedVideo = struct {
    width: u16,
    height: u16,
    fps: u16,
    frames: u32,
    sample_rate_hz: u32,
    duration_ms: u32,
    video_sha256: [64]u8,
    audio_sha256: [64]u8,
    source_sha256: [64]u8,
};

pub fn exportOpeningVideo(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) !ExportedVideo {
    const avi = try saturn_release.readFile(io, allocator, image, iso_entries, "TM_GENSO.AVI");
    defer allocator.free(avi);
    const source_sha = catalog.sha256Hex(avi);

    // Stage temporary AVI + decoded PNG frames inside a private scratch subdir, then clean up.
    try out_dir.createDirPath(io, ".tmp_tm_genso");
    defer out_dir.deleteTree(io, ".tmp_tm_genso") catch {};
    var scratch = try out_dir.openDir(io, ".tmp_tm_genso", .{ .iterate = true });
    defer scratch.close(io);

    try scratch.writeFile(io, .{ .sub_path = "tm_genso.avi", .data = avi });

    try runFfmpeg(allocator, io, scratch, &.{
        "ffmpeg",
        "-y",
        "-loglevel",
        "error",
        "-i",
        "tm_genso.avi",
        "-an",
        "-vf",
        "scale=320:160:flags=bilinear,pad=320:240:0:40:black",
        "%04d.png",
    });
    try runFfmpeg(allocator, io, scratch, &.{
        "ffmpeg",
        "-y",
        "-loglevel",
        "error",
        "-i",
        "tm_genso.avi",
        "-vn",
        "-acodec",
        "pcm_s16le",
        "opening.wav",
    });

    // Count decoded PNG frames.
    var iter = scratch.iterate();
    var count: u32 = 0;
    while (try iter.next(io)) |entry| {
        if (std.mem.endsWith(u8, entry.name, ".png")) count += 1;
    }
    if (count != expected_frames) return error.UnexpectedSaturnVideoFrameCount;

    const video_sha = try writeSjv(io, allocator, scratch, out_dir, "opening.sjv", count);

    const wav = try scratch.readFileAlloc(io, "opening.wav", allocator, .limited(64 * 1024 * 1024));
    defer allocator.free(wav);
    if (wav.len < 44 or !std.mem.eql(u8, wav[0..4], "RIFF") or !std.mem.eql(u8, wav[8..12], "WAVE")) {
        return error.InvalidSaturnVideoWav;
    }
    const wav_sr = std.mem.readInt(u32, wav[24..28], .little);
    if (wav_sr != expected_sample_rate) return error.UnexpectedSaturnVideoSampleRate;
    const audio_sha = catalog.sha256Hex(wav);
    try out_dir.writeFile(io, .{ .sub_path = "opening.wav", .data = wav });

    const duration_ms: u32 = @intCast((@as(u64, count) * 1000 + output_fps / 2) / output_fps);

    const Manifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        source_file: []const u8,
        source_sha256: []const u8,
        width: u16,
        height: u16,
        fps: u16,
        frames: u32,
        sample_rate_hz: u32,
        duration_ms: u32,
        video_path: []const u8,
        video_sha256: []const u8,
        audio_path: []const u8,
        audio_sha256: []const u8,
    };
    const manifest = try zon.stringifyAlloc(allocator, Manifest{
        .schema = "suikoden-saturn-video/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .source_file = "TM_GENSO.AVI",
        .source_sha256 = &source_sha,
        .width = output_width,
        .height = output_height,
        .fps = output_fps,
        .frames = count,
        .sample_rate_hz = wav_sr,
        .duration_ms = duration_ms,
        .video_path = "video/opening.sjv",
        .video_sha256 = &video_sha,
        .audio_path = "video/opening.wav",
        .audio_sha256 = &audio_sha,
    });
    defer allocator.free(manifest);
    try out_dir.writeFile(io, .{ .sub_path = "video.zon", .data = manifest });

    return .{
        .width = output_width,
        .height = output_height,
        .fps = output_fps,
        .frames = count,
        .sample_rate_hz = wav_sr,
        .duration_ms = duration_ms,
        .video_sha256 = video_sha,
        .audio_sha256 = audio_sha,
        .source_sha256 = source_sha,
    };
}

test "parseSjvHeader validates SJV1 magic and dimensions" {
    var hdr: [14]u8 = undefined;
    @memcpy(hdr[0..4], "SJV1");
    std.mem.writeInt(u16, hdr[4..6], 320, .little);
    std.mem.writeInt(u16, hdr[6..8], 240, .little);
    std.mem.writeInt(u16, hdr[8..10], 15, .little);
    std.mem.writeInt(u32, hdr[10..14], 1855, .little);

    const parsed = try parseSjvHeader(&hdr);
    try std.testing.expectEqual(@as(u16, 320), parsed.width);
    try std.testing.expectEqual(@as(u16, 240), parsed.height);
    try std.testing.expectEqual(@as(u16, 15), parsed.fps);
    try std.testing.expectEqual(@as(u32, 1855), parsed.frame_count);

    hdr[0] = 'X';
    try std.testing.expectError(error.InvalidSjvHeader, parseSjvHeader(&hdr));
}
