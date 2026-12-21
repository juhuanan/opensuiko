//! Minimal CUE sheet parser and CD-DA audio track extractor for multi-track
//! raw 2352-byte Saturn disc dumps.
const std = @import("std");
const audio = @import("compiler_shared").audio;
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;

pub const cdda_sample_rate: u32 = 44100;
pub const frames_per_second: u64 = 75;

pub const TrackKind = enum { data, audio };

pub const Track = struct {
    number: u8,
    kind: TrackKind,
    index00_lba: ?u64 = null,
    index01_lba: u64 = 0,
    has_index01: bool = false,
};

pub const AudioSpan = struct {
    number: u8,
    start_lba: u64,
    sector_count: u64,
};

pub fn parseMsf(token: []const u8) !u64 {
    var parts = std.mem.splitScalar(u8, token, ':');
    const m_str = parts.next() orelse return error.InvalidCueMsf;
    const s_str = parts.next() orelse return error.InvalidCueMsf;
    const f_str = parts.next() orelse return error.InvalidCueMsf;
    if (parts.next() != null) return error.InvalidCueMsf;
    const m = try std.fmt.parseInt(u64, m_str, 10);
    const s = try std.fmt.parseInt(u64, s_str, 10);
    const f = try std.fmt.parseInt(u64, f_str, 10);
    if (s >= 60 or f >= frames_per_second) return error.InvalidCueMsf;
    return (m * 60 + s) * frames_per_second + f;
}

pub fn parseCue(allocator: std.mem.Allocator, text: []const u8) ![]Track {
    var tracks: std.ArrayList(Track) = .empty;
    errdefer tracks.deinit(allocator);

    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0) continue;
        var toks = std.mem.tokenizeAny(u8, line, " \t");
        const kw = toks.next() orelse continue;
        if (std.ascii.eqlIgnoreCase(kw, "TRACK")) {
            const num_str = toks.next() orelse return error.InvalidCueTrack;
            const kind_str = toks.next() orelse return error.InvalidCueTrack;
            const num = try std.fmt.parseInt(u8, num_str, 10);
            const kind: TrackKind = if (std.ascii.eqlIgnoreCase(kind_str, "AUDIO")) .audio else .data;
            try tracks.append(allocator, .{ .number = num, .kind = kind });
        } else if (std.ascii.eqlIgnoreCase(kw, "INDEX")) {
            if (tracks.items.len == 0) return error.InvalidCueIndex;
            const idx_str = toks.next() orelse return error.InvalidCueIndex;
            const msf_str = toks.next() orelse return error.InvalidCueIndex;
            const idx = try std.fmt.parseInt(u8, idx_str, 10);
            const lba = try parseMsf(msf_str);
            const current = &tracks.items[tracks.items.len - 1];
            if (idx == 0) {
                current.index00_lba = lba;
            } else if (idx == 1) {
                current.index01_lba = lba;
                current.has_index01 = true;
            }
        }
    }
    return tracks.toOwnedSlice(allocator);
}

/// Compute exact sector spans for every AUDIO track in a single-BIN CUE sheet.
/// Each audio track runs from its INDEX 01 to the next track's INDEX 00
/// (excluding pregap) or INDEX 01, or end-of-image for the final track.
pub fn audioSpans(allocator: std.mem.Allocator, tracks: []const Track, total_sectors: u64) ![]AudioSpan {
    var spans: std.ArrayList(AudioSpan) = .empty;
    errdefer spans.deinit(allocator);

    for (tracks, 0..) |track, i| {
        if (track.kind != .audio) continue;
        if (!track.has_index01) return error.MissingAudioIndex01;
        const end_lba = if (i + 1 < tracks.len)
            tracks[i + 1].index00_lba orelse tracks[i + 1].index01_lba
        else
            total_sectors;
        if (end_lba <= track.index01_lba or end_lba > total_sectors) return error.InvalidAudioSpan;
        try spans.append(allocator, .{
            .number = track.number,
            .start_lba = track.index01_lba,
            .sector_count = end_lba - track.index01_lba,
        });
    }
    return spans.toOwnedSlice(allocator);
}

pub const ExportedTrack = struct {
    track_number: u8,
    start_lba: u64,
    sector_count: u64,
    duration_ms: u64,
    file_name: []const u8,
    wav_sha256: [64]u8,
};

/// Rip every CD-DA audio track from a raw 2352-byte image into standard
/// 44.1 kHz 16-bit stereo WAV files inside `out_dir`.
pub fn exportAudioTracks(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    cue_text: []const u8,
    out_dir: std.Io.Dir,
) ![]ExportedTrack {
    if (!image.geometry.isRaw2352()) return error.RawImageRequired;
    const total_sectors = image.size / disc.raw_sector_bytes;
    const tracks = try parseCue(allocator, cue_text);
    defer allocator.free(tracks);
    const spans = try audioSpans(allocator, tracks, total_sectors);
    defer allocator.free(spans);

    const exported = try allocator.alloc(ExportedTrack, spans.len);
    errdefer allocator.free(exported);

    for (spans, 0..) |span, i| {
        const pcm = try image.extractRawSectors(io, allocator, span.start_lba, span.sector_count);
        defer allocator.free(pcm);
        var wav: std.ArrayList(u8) = .empty;
        defer wav.deinit(allocator);
        try audio.writeWav(allocator, &wav, cdda_sample_rate, pcm);

        const name = try std.fmt.allocPrint(allocator, "track_{d:0>2}.wav", .{span.number});
        try out_dir.writeFile(io, .{ .sub_path = name, .data = wav.items });
        const sample_frames = pcm.len / 4;
        exported[i] = .{
            .track_number = span.number,
            .start_lba = span.start_lba,
            .sector_count = span.sector_count,
            .duration_ms = @intCast((@as(u64, sample_frames) * 1000) / cdda_sample_rate),
            .file_name = name,
            .wav_sha256 = catalog.sha256Hex(wav.items),
        };
    }
    return exported;
}

test "parseCue extracts Saturn MODE1 + three CD-DA audio track spans" {
    const sample =
        \\FILE "207 GENSO SUIKODEN (J).BIN" BINARY
        \\  TRACK 01 MODE1/2352
        \\    INDEX 01 00:00:00
        \\  TRACK 02 AUDIO
        \\    PREGAP 00:02:00
        \\    INDEX 01 26:18:38
        \\  TRACK 03 AUDIO
        \\    INDEX 00 31:21:35
        \\    INDEX 01 31:23:35
        \\  TRACK 04 AUDIO
        \\    INDEX 00 38:54:11
        \\    INDEX 01 38:55:46
    ;
    const tracks = try parseCue(std.testing.allocator, sample);
    defer std.testing.allocator.free(tracks);
    try std.testing.expectEqual(@as(usize, 4), tracks.len);
    try std.testing.expectEqual(TrackKind.data, tracks[0].kind);
    try std.testing.expectEqual(@as(u64, 118388), tracks[1].index01_lba);
    try std.testing.expectEqual(@as(u64, 141110), tracks[2].index00_lba.?);
    try std.testing.expectEqual(@as(u64, 141260), tracks[2].index01_lba);
    try std.testing.expectEqual(@as(u64, 175061), tracks[3].index00_lba.?);
    try std.testing.expectEqual(@as(u64, 175171), tracks[3].index01_lba);

    const spans = try audioSpans(std.testing.allocator, tracks, 186977);
    defer std.testing.allocator.free(spans);
    try std.testing.expectEqual(@as(usize, 3), spans.len);
    try std.testing.expectEqual(@as(u64, 141110 - 118388), spans[0].sector_count);
    try std.testing.expectEqual(@as(u64, 175061 - 141260), spans[1].sector_count);
    try std.testing.expectEqual(@as(u64, 186977 - 175171), spans[2].sector_count);
}
