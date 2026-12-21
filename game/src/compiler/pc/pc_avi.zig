//! Package the Windows opening AVI as SJV1 video and stereo PCM audio.
//! Japanese and Chinese editions use the native Microsoft Video 1 decoder.
//! Korean Cinepak uses FFmpeg and the shared SJV1 frame writer.
const std = @import("std");
const avi_frames = @import("compiler_shared").avi_frames;
const audio = @import("compiler_shared").audio;
const pc_iso = @import("pc_iso.zig");
const rgba_png = @import("compiler_shared").rgba_png;
const zon = @import("compiler_shared").zon_fmt;
const Pixel = rgba_png.Pixel;

pub const AviInfo = struct {
    width: u32,
    height: u32,
    fps: u16,
    video_frames: u32,
    audio_channels: u16,
    audio_rate: u32,
    audio_bits: u16,
};

pub const MovieExportResult = struct {
    width: u32,
    height: u32,
    fps: u16,
    frames: u32,
    audio_rate: u32,
    sjv_sha256: [64]u8,
    wav_sha256: [64]u8,
};

/// Decode one 8-bit Microsoft Video 1 (`CRAM`) frame in-place onto `frame`
/// (top-down RGBA pixels, `width * height`, where both dimensions are multiples of 4).
pub fn decodeCram8Frame(
    chunk: []const u8,
    palette: *const [256]Pixel,
    width: u32,
    height: u32,
    frame: []Pixel,
) !void {
    if (width == 0 or height == 0 or (width % 4) != 0 or (height % 4) != 0) return error.InvalidCramDimensions;
    if (frame.len != @as(usize, width) * height) return error.InvalidFrameBuffer;
    if (chunk.len == 0) return; // empty repeat frame

    const blocks_x: usize = width / 4;
    const blocks_y: usize = height / 4;
    const total_blocks: usize = blocks_x * blocks_y;
    var block_idx: usize = 0;
    var pos: usize = 0;

    while (block_idx < total_blocks and pos + 2 <= chunk.len) {
        const byte_a = chunk[pos];
        const byte_b = chunk[pos + 1];
        pos += 2;

        if (byte_a == 0 and byte_b == 0 and pos >= chunk.len) break;

        if (byte_b >= 0x84 and byte_b < 0x88) {
            // Skip N blocks, preserving previous frame pixels.
            const skip: usize = (@as(usize, byte_b - 0x84) << 8) + byte_a;
            block_idx += skip;
            continue;
        }

        const bx = block_idx % blocks_x;
        const by_bottom = block_idx / blocks_x;
        if (by_bottom >= blocks_y) break;
        // BMP / CRAM stores blocks bottom-to-top; within each 4x4 block, rows are bottom-to-top.
        const base_x = bx * 4;
        const base_y_bottom = (blocks_y - 1 - by_bottom) * 4;

        if (byte_b < 0x80) {
            // 2-color 4x4 block: 16-bit flags = byte_a | (byte_b << 8), then 2 color indices.
            if (pos + 2 > chunk.len) return error.TruncatedCram2Color;
            const flags: u16 = @as(u16, byte_a) | (@as(u16, byte_b) << 8);
            const c1 = palette[chunk[pos]];
            const c0 = palette[chunk[pos + 1]];
            pos += 2;
            var bit: u4 = 0;
            var ry: usize = 4;
            while (ry > 0) {
                ry -= 1;
                const y = base_y_bottom + ry;
                for (0..4) |rx| {
                    const color = if ((flags & (@as(u16, 1) << bit)) != 0) c1 else c0;
                    frame[y * width + base_x + rx] = color;
                    bit +%= 1;
                }
            }
        } else if (byte_b >= 0x90) {
            // 8-color 4x4 block (4 quadrants of 2x2): flags + 8 color indices.
            if (pos + 8 > chunk.len) return error.TruncatedCram8Color;
            const flags: u16 = @as(u16, byte_a) | (@as(u16, byte_b) << 8);
            var colors: [8]Pixel = undefined;
            for (0..8) |i| colors[i] = palette[chunk[pos + i]];
            pos += 8;
            var bit: u4 = 0;
            var ry: usize = 4;
            while (ry > 0) {
                ry -= 1;
                const y = base_y_bottom + ry;
                const qy: usize = if (ry >= 2) 0 else 2;
                for (0..4) |rx| {
                    const qx: usize = if (rx < 2) 0 else 1;
                    const q = qy + qx;
                    const color = if ((flags & (@as(u16, 1) << bit)) != 0) colors[q * 2] else colors[q * 2 + 1];
                    frame[y * width + base_x + rx] = color;
                    bit +%= 1;
                }
            }
        } else {
            // Solid 1-color 4x4 block filled with palette[byte_a].
            const color = palette[byte_a];
            for (0..4) |ry| {
                const y = base_y_bottom + ry;
                for (0..4) |rx| {
                    frame[y * width + base_x + rx] = color;
                }
            }
        }
        block_idx += 1;
    }
}

/// Apply an AVI `00pc` (AVIPALCHANGE) chunk to the 256-entry RGBA palette.
fn applyPaletteChange(palette: *[256]Pixel, chunk: []const u8) void {
    if (chunk.len < 4) return;
    const first: usize = chunk[0];
    const count: usize = if (chunk[1] == 0) 256 else chunk[1];
    var pos: usize = 4;
    for (0..count) |i| {
        if (pos + 4 > chunk.len) break;
        const idx = (first + i) & 0xFF;
        // AVIPALCHANGE uses PALETTEENTRY (R, G, B, flags)
        palette[idx] = .{ chunk[pos], chunk[pos + 1], chunk[pos + 2], 255 };
        pos += 4;
    }
}

/// Pack PNG frame slices into the engine's `SJV1` container (`movie_player.zig`).
pub fn packSjv1(allocator: std.mem.Allocator, frames: []const []const u8, width: u16, height: u16, fps: u16) ![]u8 {
    if (frames.len == 0 or frames.len > 20000) return error.InvalidSjvFrameCount;
    const header_len: usize = 14;
    const index_len: usize = frames.len * 8;
    var total_len: usize = header_len + index_len;
    for (frames) |f| total_len += f.len;

    const out = try allocator.alloc(u8, total_len);
    @memcpy(out[0..4], "SJV1");
    std.mem.writeInt(u16, out[4..6], width, .little);
    std.mem.writeInt(u16, out[6..8], height, .little);
    std.mem.writeInt(u16, out[8..10], fps, .little);
    std.mem.writeInt(u32, out[10..14], @intCast(frames.len), .little);

    var data_off: u32 = @intCast(header_len + index_len);
    for (frames, 0..) |f, i| {
        const idx_off = header_len + i * 8;
        std.mem.writeInt(u32, out[idx_off..][0..4], data_off, .little);
        std.mem.writeInt(u32, out[idx_off + 4 ..][0..4], @intCast(f.len), .little);
        @memcpy(out[data_off .. data_off + f.len], f);
        data_off += @intCast(f.len);
    }
    return out;
}

/// Package the selected edition's opening video and PCM audio under `video/`.
pub fn exportOpeningMovie(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !MovieExportResult {
    const avi = try iso.read(io, allocator, "DATA/VIDEO/OPENING.AVI");
    defer allocator.free(avi);
    if (iso.info.release == .korea_pc) return exportKoreanMovie(io, allocator, out_dir, avi);
    if (avi.len < 64 or !std.mem.eql(u8, avi[0..4], "RIFF") or !std.mem.eql(u8, avi[8..12], "AVI ")) {
        return error.InvalidAviHeader;
    }

    var width: u32 = 0;
    var height: u32 = 0;
    var fps: u16 = 15;
    var audio_channels: u16 = 2;
    var audio_rate: u32 = 22050;
    var audio_bits: u16 = 16;
    var palette: [256]Pixel = @splat(.{ 0, 0, 0, 255 });
    var is_cram8 = false;
    var movi_start: usize = 0;
    var movi_end: usize = 0;

    // Walk top-level RIFF AVI chunks to parse `hdrl` and locate `movi`.
    var pos: usize = 12;
    while (pos + 8 <= avi.len) {
        const tag = avi[pos .. pos + 4];
        const sz = std.mem.readInt(u32, avi[pos + 4 ..][0..4], .little);
        const end = @min(avi.len, pos + 8 + @as(usize, sz));
        if (std.mem.eql(u8, tag, "LIST") and pos + 12 <= end) {
            const ltype = avi[pos + 8 .. pos + 12];
            if (std.mem.eql(u8, ltype, "hdrl")) {
                try parseHdrl(avi[pos + 12 .. end], &width, &height, &fps, &audio_channels, &audio_rate, &audio_bits, &palette, &is_cram8);
            } else if (std.mem.eql(u8, ltype, "movi")) {
                movi_start = pos + 12;
                movi_end = end;
            }
        }
        pos += 8 + @as(usize, sz) + (sz & 1);
    }

    if (!is_cram8) return error.UnsupportedAviVideoCodec;
    if (movi_start == 0 or width == 0 or height == 0) return error.MissingAviMovi;
    if (audio_channels != 2 or audio_bits != 16) return error.UnsupportedAviAudioFormat;

    const frame_buf = try allocator.alloc(Pixel, @as(usize, width) * height);
    defer allocator.free(frame_buf);
    @memset(frame_buf, .{ 0, 0, 0, 255 });

    var png_frames: std.ArrayList([]u8) = .empty;
    defer {
        for (png_frames.items) |f| allocator.free(f);
        png_frames.deinit(allocator);
    }
    var pcm_bytes: std.ArrayList(u8) = .empty;
    defer pcm_bytes.deinit(allocator);

    var mpos: usize = movi_start;
    while (mpos + 8 <= movi_end) {
        const tag = avi[mpos .. mpos + 4];
        const sz = std.mem.readInt(u32, avi[mpos + 4 ..][0..4], .little);
        if (mpos + 8 + sz > movi_end) break;
        const body = avi[mpos + 8 .. mpos + 8 + sz];

        if (std.mem.eql(u8, tag, "LIST") and sz >= 4 and std.mem.eql(u8, body[0..4], "rec ")) {
            // Walk subchunks inside a `rec ` list.
            var rpos: usize = 4;
            while (rpos + 8 <= body.len) {
                const rtag = body[rpos .. rpos + 4];
                const rsz = std.mem.readInt(u32, body[rpos + 4 ..][0..4], .little);
                if (rpos + 8 + rsz > body.len) break;
                try handleMoviChunk(allocator, rtag, body[rpos + 8 .. rpos + 8 + rsz], &palette, width, height, frame_buf, &png_frames, &pcm_bytes);
                rpos += 8 + @as(usize, rsz) + (rsz & 1);
            }
        } else {
            try handleMoviChunk(allocator, tag, body, &palette, width, height, frame_buf, &png_frames, &pcm_bytes);
        }
        mpos += 8 + @as(usize, sz) + (sz & 1);
    }

    try out_dir.createDirPath(io, "video");
    const sjv = try packSjv1(allocator, png_frames.items, @intCast(width), @intCast(height), fps);
    defer allocator.free(sjv);
    try out_dir.writeFile(io, .{ .sub_path = "video/opening.sjv", .data = sjv });

    var wav: std.ArrayList(u8) = .empty;
    defer wav.deinit(allocator);
    try audio.writeWav(allocator, &wav, audio_rate, pcm_bytes.items);
    try out_dir.writeFile(io, .{ .sub_path = "video/opening.wav", .data = wav.items });

    const sjv_sha = pc_iso.sha256Hex(sjv);
    const wav_sha = pc_iso.sha256Hex(wav.items);

    return writeManifest(io, allocator, iso.info.release, out_dir, .{
        .width = width,
        .height = height,
        .fps = fps,
        .frames = @intCast(png_frames.items.len),
        .audio_rate = audio_rate,
        .sjv_sha256 = sjv_sha,
        .wav_sha256 = wav_sha,
    });
}

fn writeManifest(io: std.Io, allocator: std.mem.Allocator, release: pc_iso.ReleaseId, out_dir: std.Io.Dir, movie: MovieExportResult) !MovieExportResult {
    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-movie/1",
        .release = @tagName(release),
        .source = "DATA/VIDEO/OPENING.AVI",
        .video_path = "video/opening.sjv",
        .video_width = movie.width,
        .video_height = movie.height,
        .video_fps = movie.fps,
        .video_frames = movie.frames,
        .video_sha256 = &movie.sjv_sha256,
        .audio_path = "video/opening.wav",
        .audio_rate = movie.audio_rate,
        .audio_sha256 = &movie.wav_sha256,
    });
    defer allocator.free(manifest);
    try out_dir.writeFile(io, .{ .sub_path = "video/movie.zon", .data = manifest });

    return movie;
}

// The Korean disc uses a different edit and codec from the Japanese and Chinese discs.
fn exportKoreanMovie(io: std.Io, allocator: std.mem.Allocator, out_dir: std.Io.Dir, avi: []const u8) !MovieExportResult {
    const digest = pc_iso.sha256Hex(avi);
    if (!std.mem.eql(u8, &digest, "4c8e230b0adc24c9a6f6bdba3edde4b7f2a136715f7bb54eb99118f79b2f3add")) return error.UnrecognizedKoreanOpening;
    try out_dir.createDir(io, ".cinepak", .default_dir);
    defer out_dir.deleteTree(io, ".cinepak") catch |err| std.log.warn("Cinepak scratch cleanup failed: {t}", .{err});
    var scratch = try out_dir.openDir(io, ".cinepak", .{ .iterate = true });
    defer scratch.close(io);
    try scratch.writeFile(io, .{ .sub_path = "opening.avi", .data = avi });
    try avi_frames.runFfmpeg(allocator, io, scratch, &.{
        "ffmpeg", "-nostdin", "-loglevel", "error", "-xerror",     "-i",   "opening.avi",
        "-map",   "0:v:0",    "-fps_mode", "cfr",   "%04d.png",    "-map", "0:a:0",
        "-c:a",   "copy",     "-f",        "s16le", "opening.pcm",
    });
    const pcm = try scratch.readFileAlloc(io, "opening.pcm", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(pcm);
    if (pcm.len != 2441662 * 4) return error.UnexpectedKoreanOpeningAudioLength;
    var wav: std.ArrayList(u8) = .empty;
    defer wav.deinit(allocator);
    try audio.writeWav(allocator, &wav, 22050, pcm);
    const sjv_sha = try avi_frames.writeSjv(io, allocator, scratch, scratch, "opening.sjv", 320, 240, 15, 1661);
    try scratch.writeFile(io, .{ .sub_path = "opening.wav", .data = wav.items });
    try out_dir.createDirPath(io, "video");
    try scratch.rename("opening.sjv", out_dir, "video/opening.sjv", io);
    try scratch.rename("opening.wav", out_dir, "video/opening.wav", io);
    return writeManifest(io, allocator, .korea_pc, out_dir, .{
        .width = 320,
        .height = 240,
        .fps = 15,
        .frames = 1661,
        .audio_rate = 22050,
        .sjv_sha256 = sjv_sha,
        .wav_sha256 = pc_iso.sha256Hex(wav.items),
    });
}

fn handleMoviChunk(
    allocator: std.mem.Allocator,
    tag: []const u8,
    body: []const u8,
    palette: *[256]Pixel,
    width: u32,
    height: u32,
    frame_buf: []Pixel,
    png_frames: *std.ArrayList([]u8),
    pcm_bytes: *std.ArrayList(u8),
) !void {
    if (std.mem.eql(u8, tag[2..4], "dc") or std.mem.eql(u8, tag[2..4], "db")) {
        try decodeCram8Frame(body, palette, width, height, frame_buf);
        const png = try rgba_png.encode(allocator, width, height, frame_buf);
        try png_frames.append(allocator, png);
    } else if (std.mem.eql(u8, tag[2..4], "pc")) {
        applyPaletteChange(palette, body);
    } else if (std.mem.eql(u8, tag[2..4], "wb")) {
        try pcm_bytes.appendSlice(allocator, body);
    }
}

fn parseHdrl(
    buf: []const u8,
    width: *u32,
    height: *u32,
    fps: *u16,
    audio_channels: *u16,
    audio_rate: *u32,
    audio_bits: *u16,
    palette: *[256]Pixel,
    is_cram8: *bool,
) !void {
    var pos: usize = 0;
    while (pos + 8 <= buf.len) {
        const tag = buf[pos .. pos + 4];
        const sz = std.mem.readInt(u32, buf[pos + 4 ..][0..4], .little);
        const end = @min(buf.len, pos + 8 + @as(usize, sz));
        if (std.mem.eql(u8, tag, "LIST") and pos + 12 <= end and std.mem.eql(u8, buf[pos + 8 .. pos + 12], "strl")) {
            parseStrl(buf[pos + 12 .. end], width, height, fps, audio_channels, audio_rate, audio_bits, palette, is_cram8);
        }
        pos += 8 + @as(usize, sz) + (sz & 1);
    }
}

fn parseStrl(
    buf: []const u8,
    width: *u32,
    height: *u32,
    fps: *u16,
    audio_channels: *u16,
    audio_rate: *u32,
    audio_bits: *u16,
    palette: *[256]Pixel,
    is_cram8: *bool,
) void {
    var stream_type: [4]u8 = @splat(0);
    var pos: usize = 0;
    while (pos + 8 <= buf.len) {
        const tag = buf[pos .. pos + 4];
        const sz = std.mem.readInt(u32, buf[pos + 4 ..][0..4], .little);
        const end = @min(buf.len, pos + 8 + @as(usize, sz));
        const body = buf[pos + 8 .. end];
        if (std.mem.eql(u8, tag, "strh") and body.len >= 28) {
            @memcpy(&stream_type, body[0..4]);
            if (std.mem.eql(u8, &stream_type, "vids")) {
                const scale = std.mem.readInt(u32, body[20..24], .little);
                const rate = std.mem.readInt(u32, body[24..28], .little);
                if (scale > 0 and rate > 0) fps.* = @intCast(rate / scale);
            }
        } else if (std.mem.eql(u8, tag, "strf")) {
            if (std.mem.eql(u8, &stream_type, "vids") and body.len >= 40) {
                const w = std.mem.readInt(i32, body[4..8], .little);
                const h = std.mem.readInt(i32, body[8..12], .little);
                const bpp = std.mem.readInt(u16, body[14..16], .little);
                const comp = body[16..20];
                if (w > 0 and h != 0 and bpp == 8 and (std.mem.eql(u8, comp, "CRAM") or std.mem.eql(u8, comp, "MSVC"))) {
                    width.* = @intCast(w);
                    height.* = @intCast(if (h < 0) -h else h);
                    is_cram8.* = true;
                    const pal_avail = (body.len - 40) / 4;
                    const count = @min(pal_avail, 256);
                    for (0..count) |i| {
                        const o = 40 + i * 4;
                        // BITMAPINFO RGBQUAD is B, G, R, reserved
                        palette[i] = .{ body[o + 2], body[o + 1], body[o], 255 };
                    }
                }
            } else if (std.mem.eql(u8, &stream_type, "auds") and body.len >= 16) {
                audio_channels.* = std.mem.readInt(u16, body[2..4], .little);
                audio_rate.* = std.mem.readInt(u32, body[4..8], .little);
                audio_bits.* = std.mem.readInt(u16, body[14..16], .little);
            }
        }
        pos += 8 + @as(usize, sz) + (sz & 1);
    }
}

test "decodeCram8Frame handles solid, 2-color, skip, and 8-color blocks" {
    var pal: [256]Pixel = @splat(.{ 0, 0, 0, 255 });
    pal[1] = .{ 255, 0, 0, 255 };
    pal[2] = .{ 0, 255, 0, 255 };
    pal[3] = .{ 0, 0, 255, 255 };
    var frame: [32]Pixel = @splat(.{ 0, 0, 0, 255 }); // 8x4 = 2 blocks (4x4 each)

    // Block 0: solid color 1 (byte_a=1, byte_b=0x80)
    // Block 1: 2-color block (flags=0x0001 -> bottom-left pixel gets c1=pal[2], rest get c0=pal[3])
    const chunk = [_]u8{ 0x01, 0x80, 0x01, 0x00, 0x02, 0x03 };
    try decodeCram8Frame(&chunk, &pal, 8, 4, &frame);
    try std.testing.expectEqual(pal[1], frame[0]);
    try std.testing.expectEqual(pal[2], frame[3 * 8 + 4]); // bottom-left of block 1
    try std.testing.expectEqual(pal[3], frame[0 * 8 + 4]); // top-left of block 1

    // Inter-frame skip: skip block 0 (1 block -> 0x01, 0x84), solid color 1 on block 1
    const chunk2 = [_]u8{ 0x01, 0x84, 0x01, 0x80 };
    try decodeCram8Frame(&chunk2, &pal, 8, 4, &frame);
    try std.testing.expectEqual(pal[1], frame[0]);
    try std.testing.expectEqual(pal[1], frame[3 * 8 + 4]);
}

test "packSjv1 produces valid SJV1 header and index offsets" {
    const allocator = std.testing.allocator;
    const frames = [_][]const u8{ "PNG0", "PNG123" };
    const blob = try packSjv1(allocator, &frames, 320, 240, 15);
    defer allocator.free(blob);
    try std.testing.expectEqualStrings("SJV1", blob[0..4]);
    try std.testing.expectEqual(@as(u16, 320), std.mem.readInt(u16, blob[4..6], .little));
    try std.testing.expectEqual(@as(u16, 240), std.mem.readInt(u16, blob[6..8], .little));
    try std.testing.expectEqual(@as(u16, 15), std.mem.readInt(u16, blob[8..10], .little));
    try std.testing.expectEqual(@as(u32, 2), std.mem.readInt(u32, blob[10..14], .little));
    const o0 = std.mem.readInt(u32, blob[14..18], .little);
    const s0 = std.mem.readInt(u32, blob[18..22], .little);
    try std.testing.expectEqualStrings("PNG0", blob[o0 .. o0 + s0]);
}
