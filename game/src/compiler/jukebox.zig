//! Kasios's playlist order and deterministic synthesis of the three authored
//! jukebox compositions -- the native Zig counterpart of
//! `kit/tools/jukebox_music.py`.
//!
//! `playlistIndices` reads the 16 pinned music request rows from
//! `DATA/03_SHIRO/SD_TEST.BIN` at offset `0x7640` (stride 8) after verifying
//! the two code pins at `0x0864` and `0x0878`.
//!
//! `renderTrack` and `renderAll` synthesize the three authored stereo 32 kHz
//! 16-bit PCM WAV tracks (`track_17.wav` "River Lanterns", `track_21.wav`
//! "Evening at the Keep", `track_23.wav` "High Pass") byte-for-byte with
//! `jukebox_music.py`.

const std = @import("std");
const audio = @import("audio.zig");
const identity = @import("identity.zig");

pub const sample_rate: u32 = 32000;
pub const renderer_version = "jukebox_music/1";
pub const default_volume: u16 = 100;

const playlist_path_suffix = "/SD_TEST.BIN";
const playlist_rows = 16;
const playlist_table_offset = 0x7640;
const playlist_row_stride = 8;
const playlist_pins = [2]struct { offset: u32, word: u32 }{
    .{ .offset = 0x0864, .word = 0x94230000 },
    .{ .offset = 0x0878, .word = 0x0020F809 },
};

pub const Error = error{
    UnknownAuthoredTrack,
    MixOutOfBounds,
    CatalogRowMissing,
    CatalogRowAmbiguous,
    PlaylistSourceChanged,
    OutOfMemory,
};

pub const AuthoredSpec = struct {
    index: u64,
    title: []const u8,
    tempo: u32,
    overtone: f64,
    expected_frames: u64,
    expected_sha256: *const [64]u8,
};

pub const authored_specs: [3]AuthoredSpec = .{
    .{
        .index = 17,
        .title = "River Lanterns",
        .tempo = 88,
        .overtone = 0.16,
        .expected_frames = 698176,
        .expected_sha256 = "2ec7114eee1112233b527beb8d95b648bf668df6d464a52762626912f7bd0838",
    },
    .{
        .index = 21,
        .title = "Evening at the Keep",
        .tempo = 76,
        .overtone = 0.06,
        .expected_frames = 808416,
        .expected_sha256 = "23f00ca52074f829fce0e822fcd1d9e39df968a536ce2ca9101fda6ddfa56a82",
    },
    .{
        .index = 23,
        .title = "High Pass",
        .tempo = 108,
        .overtone = 0.26,
        .expected_frames = 568896,
        .expected_sha256 = "521aa6c71e00ddbaee44caa4c936fe29baf3be8acb979639a13a6671a39456a0",
    },
};

const Bar = struct {
    root: i32,
    third: i32,
    melody: [4]?i32,
};

const TrackDefinition = struct {
    spec: AuthoredSpec,
    id: []const u8,
    relative_path: []const u8,
    score: [8]Bar,
};

const authored_definitions: [3]TrackDefinition = .{
    .{
        .spec = authored_specs[0],
        .id = "track_17",
        .relative_path = "bgm/track_17.wav",
        .score = .{
            .{ .root = 50, .third = 3, .melody = .{ 74, 77, 81, 79 } },
            .{ .root = 46, .third = 4, .melody = .{ 77, null, 74, 72 } },
            .{ .root = 48, .third = 4, .melody = .{ 76, 79, 84, 81 } },
            .{ .root = 45, .third = 4, .melody = .{ 76, 73, 69, null } },
            .{ .root = 50, .third = 3, .melody = .{ 74, 77, 81, 84 } },
            .{ .root = 46, .third = 4, .melody = .{ 82, 81, 77, 74 } },
            .{ .root = 48, .third = 4, .melody = .{ 76, 79, 77, 76 } },
            .{ .root = 45, .third = 4, .melody = .{ 73, 76, 74, null } },
        },
    },
    .{
        .spec = authored_specs[1],
        .id = "track_21",
        .relative_path = "bgm/track_21.wav",
        .score = .{
            .{ .root = 53, .third = 4, .melody = .{ 69, null, 72, 77 } },
            .{ .root = 48, .third = 4, .melody = .{ 76, 74, 72, null } },
            .{ .root = 50, .third = 3, .melody = .{ 69, 72, 74, 77 } },
            .{ .root = 46, .third = 4, .melody = .{ 77, 74, 70, null } },
            .{ .root = 43, .third = 3, .melody = .{ 70, 74, 79, 77 } },
            .{ .root = 48, .third = 4, .melody = .{ 76, 72, 67, 72 } },
            .{ .root = 53, .third = 4, .melody = .{ 69, 72, 77, 74 } },
            .{ .root = 48, .third = 4, .melody = .{ 72, 67, 69, null } },
        },
    },
    .{
        .spec = authored_specs[2],
        .id = "track_23",
        .relative_path = "bgm/track_23.wav",
        .score = .{
            .{ .root = 55, .third = 4, .melody = .{ 71, 74, 79, 81 } },
            .{ .root = 50, .third = 4, .melody = .{ 81, 78, 74, null } },
            .{ .root = 52, .third = 3, .melody = .{ 76, 79, 83, 81 } },
            .{ .root = 48, .third = 4, .melody = .{ 79, 76, 72, 76 } },
            .{ .root = 55, .third = 4, .melody = .{ 74, 79, 83, 86 } },
            .{ .root = 50, .third = 4, .melody = .{ 84, 81, 78, 74 } },
            .{ .root = 48, .third = 4, .melody = .{ 76, 79, 84, 83 } },
            .{ .root = 50, .third = 4, .melody = .{ 81, 78, 79, null } },
        },
    },
};

pub const RenderedTrack = struct {
    index: u64,
    id: []const u8,
    relative_path: []const u8,
    title: []const u8,
    sample_rate: u32,
    frames: u64,
    volume: u16,
    sha256: [64]u8,
    wav_bytes: []const u8,

    pub fn deinit(self: RenderedTrack, allocator: std.mem.Allocator) void {
        allocator.free(self.wav_bytes);
    }
};

pub fn isAuthored(index: u64) bool {
    for (authored_specs) |spec| {
        if (spec.index == index) return true;
    }
    return false;
}

/// IEEE-754 round-to-nearest-even (`np.rint` / Python `round`).
fn rintF64(value: f64) f64 {
    @setFloatMode(.strict);
    if (value < 0.0) return -rintF64(-value);
    const flo = @floor(value);
    const frac = value - flo;
    if (frac > 0.5) return flo + 1.0;
    if (frac < 0.5) return flo;
    return if (@mod(flo, 2.0) == 0.0) flo else flo + 1.0;
}

fn beatFrames(tempo: u32) usize {
    @setFloatMode(.strict);
    const exact = (60.0 * @as(f64, sample_rate)) / @as(f64, @floatFromInt(tempo));
    return @intFromFloat(rintF64(exact));
}

fn addNote(
    mix: [][2]f64,
    start: usize,
    frames: usize,
    midi: i32,
    level: f64,
    pan: f64,
    upper: f64,
) void {
    @setFloatMode(.strict);
    const rate_f: f64 = @as(f64, sample_rate);
    const release_denom: f64 = rate_f * 0.12;
    const pitch: f64 = 440.0 * std.math.pow(f64, 2.0, @as(f64, @floatFromInt(midi - 69)) / 12.0);
    const omega: f64 = (2.0 * std.math.pi) * pitch;
    const left_pan: f64 = 1.0 - pan;
    const right_pan: f64 = 1.0 + pan;

    for (0..frames) |i| {
        const time: f64 = @as(f64, @floatFromInt(i)) / rate_f;
        const phase: f64 = omega * time;
        const attack: f64 = @min(time / 0.032, 1.0);
        const release: f64 = @min(@as(f64, @floatFromInt(frames - 1 - i)) / release_denom, 1.0);
        const tone: f64 = (((@sin(phase) + upper * @sin(2.0 * phase)) * attack) * release) * level;
        mix[start + i][0] += tone * left_pan;
        mix[start + i][1] += tone * right_pan;
    }
}

fn definitionByIndex(index: u64) !*const TrackDefinition {
    for (&authored_definitions) |*def| {
        if (def.spec.index == index) return def;
    }
    return error.UnknownAuthoredTrack;
}

pub fn renderTrack(allocator: std.mem.Allocator, index: u64) !RenderedTrack {
    @setFloatMode(.strict);
    const def = try definitionByIndex(index);
    const beat = beatFrames(def.spec.tempo);
    const total_frames = def.score.len * 4 * beat;

    const mix = try allocator.alloc([2]f64, total_frames);
    defer allocator.free(mix);
    @memset(mix, .{ 0.0, 0.0 });

    for (def.score, 0..) |bar, bar_idx| {
        const start = bar_idx * 4 * beat;
        addNote(mix, start, 4 * beat, bar.root - 12, 0.12, 0.0, 0.1);
        const arpeggio = [4]i32{ 0, 7, bar.third + 12, 7 };
        for (arpeggio, 0..) |interval, offset| {
            addNote(mix, start + offset * beat, beat, bar.root + interval, 0.09, -0.20, 0.11);
        }
        for (bar.melody, 0..) |maybe_note, offset| {
            if (maybe_note) |note| {
                addNote(mix, start + offset * beat, beat, note, 0.22, 0.18, def.spec.overtone);
            }
        }
    }

    if (mix.len == 0) return error.MixOutOfBounds;
    if (mix[0][0] != 0.0 or mix[0][1] != 0.0 or mix[mix.len - 1][0] != 0.0 or mix[mix.len - 1][1] != 0.0) {
        return error.MixOutOfBounds;
    }

    const pcm = try allocator.alloc(u8, total_frames * 4);
    defer allocator.free(pcm);

    for (mix, 0..) |frame, i| {
        if (@abs(frame[0]) >= 1.0 or @abs(frame[1]) >= 1.0) return error.MixOutOfBounds;
        const left: i16 = @intFromFloat(rintF64(frame[0] * 32767.0));
        const right: i16 = @intFromFloat(rintF64(frame[1] * 32767.0));
        std.mem.writeInt(i16, pcm[i * 4 ..][0..2], left, .little);
        std.mem.writeInt(i16, pcm[i * 4 + 2 ..][0..2], right, .little);
    }

    var wav: std.ArrayList(u8) = .empty;
    errdefer wav.deinit(allocator);
    try audio.writeWav(allocator, &wav, sample_rate, pcm);
    const wav_bytes = try wav.toOwnedSlice(allocator);

    return .{
        .index = def.spec.index,
        .id = def.id,
        .relative_path = def.relative_path,
        .title = def.spec.title,
        .sample_rate = sample_rate,
        .frames = total_frames,
        .volume = default_volume,
        .sha256 = identity.sha256Hex(wav_bytes),
        .wav_bytes = wav_bytes,
    };
}

pub fn renderAll(allocator: std.mem.Allocator) ![3]RenderedTrack {
    var out: [3]RenderedTrack = undefined;
    var rendered: usize = 0;
    errdefer {
        for (0..rendered) |i| out[i].deinit(allocator);
    }
    for (authored_specs, 0..) |spec, i| {
        out[i] = try renderTrack(allocator, spec.index);
        rendered += 1;
    }
    return out;
}

fn catalogRowBySuffix(catalog: []const std.json.Value, suffix: []const u8) !struct { lba: u64, size: u64 } {
    var found: ?std.json.ObjectMap = null;
    for (catalog) |row_value| {
        const row = switch (row_value) {
            .object => |object| object,
            else => return error.CatalogRowMissing,
        };
        const path = identity.valueString(row.get("path") orelse return error.CatalogRowMissing) orelse return error.CatalogRowMissing;
        if (!std.mem.endsWith(u8, path, suffix)) continue;
        if (found != null) return error.CatalogRowAmbiguous;
        found = row;
    }
    const row = found orelse return error.CatalogRowMissing;
    return .{
        .lba = @intCast(identity.valueInt(row.get("lba") orelse return error.CatalogRowMissing) orelse return error.CatalogRowMissing),
        .size = @intCast(identity.valueInt(row.get("size") orelse return error.CatalogRowMissing) orelse return error.CatalogRowMissing),
    };
}

/// `jukebox_music.playlist_indices`: 16 selector rows from `DATA/03_SHIRO/SD_TEST.BIN`.
pub fn playlistIndices(
    allocator: std.mem.Allocator,
    io: std.Io,
    image: anytype,
    catalog: []const std.json.Value,
) ![]u64 {
    const row = try catalogRowBySuffix(catalog, playlist_path_suffix);
    const overlay = try image.extract(io, allocator, row.lba, row.size);
    defer allocator.free(overlay);
    for (playlist_pins) |pin| {
        if (pin.offset + 4 > overlay.len) return error.PlaylistSourceChanged;
        if (std.mem.readInt(u32, overlay[pin.offset..][0..4], .little) != pin.word) {
            return error.PlaylistSourceChanged;
        }
    }
    var indices = try allocator.alloc(u64, playlist_rows);
    errdefer allocator.free(indices);
    var seen = std.AutoHashMap(u16, void).init(allocator);
    defer seen.deinit();
    for (0..playlist_rows) |i| {
        const offset = playlist_table_offset + playlist_row_stride * i;
        if (offset + 2 > overlay.len) return error.PlaylistSourceChanged;
        const request = std.mem.readInt(u16, overlay[offset..][0..2], .little);
        if (!(request >= 0x401 and request <= 0x445)) return error.PlaylistSourceChanged;
        if ((try seen.getOrPut(request)).found_existing) return error.PlaylistSourceChanged;
        indices[i] = request - 0x400;
    }
    return indices;
}

test "rintF64 matches IEEE-754 ties-to-even" {
    try std.testing.expectEqual(@as(f64, 0.0), rintF64(0.0));
    try std.testing.expectEqual(@as(f64, 0.0), rintF64(0.5));
    try std.testing.expectEqual(@as(f64, 2.0), rintF64(1.5));
    try std.testing.expectEqual(@as(f64, 2.0), rintF64(2.5));
    try std.testing.expectEqual(@as(f64, 4.0), rintF64(3.5));
    try std.testing.expectEqual(@as(f64, 0.0), rintF64(-0.5));
    try std.testing.expectEqual(@as(f64, -2.0), rintF64(-1.5));
    try std.testing.expectEqual(@as(f64, -2.0), rintF64(-2.5));
    try std.testing.expectEqual(@as(f64, 1.0), rintF64(0.5000001));
    try std.testing.expectEqual(@as(f64, -1.0), rintF64(-0.5000001));
}

test "isAuthored identifies only the three Kasios compositions" {
    try std.testing.expect(isAuthored(17));
    try std.testing.expect(isAuthored(21));
    try std.testing.expect(isAuthored(23));
    try std.testing.expect(!isAuthored(0));
    try std.testing.expect(!isAuthored(18));
    try std.testing.expect(!isAuthored(22));
    try std.testing.expectError(error.UnknownAuthoredTrack, renderTrack(std.testing.allocator, 18));
}

test "renderAll matches jukebox_music.py WAV bytes and SHA-256 hashes" {
    const allocator = std.testing.allocator;
    const tracks = try renderAll(allocator);
    defer for (tracks) |track| track.deinit(allocator);

    const expected_ids = [3][]const u8{ "track_17", "track_21", "track_23" };
    const expected_paths = [3][]const u8{ "bgm/track_17.wav", "bgm/track_21.wav", "bgm/track_23.wav" };
    for (authored_specs, tracks, expected_ids, expected_paths) |spec, track, want_id, want_path| {
        try std.testing.expectEqual(spec.index, track.index);
        try std.testing.expectEqualStrings(want_id, track.id);
        try std.testing.expectEqualStrings(want_path, track.relative_path);
        try std.testing.expectEqualStrings(spec.title, track.title);
        try std.testing.expectEqual(sample_rate, track.sample_rate);
        try std.testing.expectEqual(spec.expected_frames, track.frames);
        try std.testing.expectEqual(default_volume, track.volume);
        try std.testing.expectEqual(@as(usize, 44 + spec.expected_frames * 4), track.wav_bytes.len);
        try std.testing.expectEqualStrings(spec.expected_sha256, &track.sha256);
    }
}

test "playlistIndices validates SD_TEST.BIN pins and decodes 16 unique requests" {
    const allocator = std.testing.allocator;
    const FakeImage = struct {
        payload: []const u8,
        expected_lba: u64,
        expected_size: u64,

        pub fn extract(self: @This(), _: std.Io, alloc: std.mem.Allocator, lba: u64, size: u64) ![]u8 {
            try std.testing.expectEqual(self.expected_lba, lba);
            try std.testing.expectEqual(self.expected_size, size);
            return alloc.dupe(u8, self.payload);
        }
    };

    const overlay = try allocator.alloc(u8, playlist_table_offset + playlist_rows * playlist_row_stride);
    defer allocator.free(overlay);
    @memset(overlay, 0);
    std.mem.writeInt(u32, overlay[0x0864..][0..4], 0x94230000, .little);
    std.mem.writeInt(u32, overlay[0x0878..][0..4], 0x0020F809, .little);
    const sample_indices = [playlist_rows]u16{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 17, 21, 23, 25, 26, 27 };
    for (sample_indices, 0..) |idx, row| {
        const off = playlist_table_offset + playlist_row_stride * row;
        std.mem.writeInt(u16, overlay[off..][0..2], 0x400 + idx, .little);
    }

    const catalog_json = try std.fmt.allocPrint(
        allocator,
        "[{{\"path\":\"DATA/03_SHIRO/SD_TEST.BIN\",\"lba\":1234,\"size\":{d}}}]",
        .{overlay.len},
    );
    defer allocator.free(catalog_json);
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, catalog_json, .{});
    defer parsed.deinit();

    const image = FakeImage{
        .payload = overlay,
        .expected_lba = 1234,
        .expected_size = overlay.len,
    };
    const indices = try playlistIndices(allocator, undefined, image, parsed.value.array.items);
    defer allocator.free(indices);

    try std.testing.expectEqual(@as(usize, playlist_rows), indices.len);
    for (sample_indices, indices) |want, got| {
        try std.testing.expectEqual(@as(u64, want), got);
    }

    // Corrupting a pin rejects the overlay.
    overlay[0x0864] ^= 0xFF;
    try std.testing.expectError(
        error.PlaylistSourceChanged,
        playlistIndices(allocator, undefined, image, parsed.value.array.items),
    );
    overlay[0x0864] ^= 0xFF;

    // Duplicate request rejects the overlay.
    std.mem.writeInt(u16, overlay[playlist_table_offset + playlist_row_stride ..][0..2], 0x401, .little);
    try std.testing.expectError(
        error.PlaylistSourceChanged,
        playlistIndices(allocator, undefined, image, parsed.value.array.items),
    );

    // Out-of-range request (0x400 or 0x446) rejects the overlay.
    std.mem.writeInt(u16, overlay[playlist_table_offset + playlist_row_stride ..][0..2], 0x400, .little);
    try std.testing.expectError(
        error.PlaylistSourceChanged,
        playlistIndices(allocator, undefined, image, parsed.value.array.items),
    );
    std.mem.writeInt(u16, overlay[playlist_table_offset + playlist_row_stride ..][0..2], 0x446, .little);
    try std.testing.expectError(
        error.PlaylistSourceChanged,
        playlistIndices(allocator, undefined, image, parsed.value.array.items),
    );
}
