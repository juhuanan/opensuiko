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
const frames = @import("compiler_shared").avi_frames;
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const saturn_release = @import("saturn_release.zig");
const zon = @import("compiler_shared").zon_fmt;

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
    try out_dir.createDir(io, ".tmp_tm_genso", .default_dir);
    defer out_dir.deleteTree(io, ".tmp_tm_genso") catch {};
    var scratch = try out_dir.openDir(io, ".tmp_tm_genso", .{ .iterate = true });
    defer scratch.close(io);

    try scratch.writeFile(io, .{ .sub_path = "tm_genso.avi", .data = avi });

    try frames.runFfmpeg(allocator, io, scratch, &.{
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
    try frames.runFfmpeg(allocator, io, scratch, &.{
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

    const count = expected_frames;
    const video_sha = try frames.writeSjv(io, allocator, scratch, out_dir, "opening.sjv", output_width, output_height, output_fps, count);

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
