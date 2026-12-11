//! Native disc audio compiler -- the Zig counterpart of
//! `kit/tools/export_opening_audio.py` and `kit/tools/export_battle_audio.py`
//! over the `dot8_audio.py` SPU ADPCM decode (`seq/render_seq.decode_adpcm`).
//! The Python exporters stay the reference oracle; `make
//! test-audio-compiler` regenerates both reference sets from the same disc
//! and `cmp`s every file -- the WAVs are pure decoded PCM, so byte parity
//! here has no formatting ambiguity at all.
//!
//! The resource table is MAIN.EXE's `.8` stream directory at 0x80164E68
//! (index * 12: LBA, rate, loop sector, end sector, volume), joined against
//! the disc catalog by LBA. Streams are 32 KiB stereo chunks: 16 KiB
//! left, then 16 KiB right, each 16-byte SPU ADPCM block decoding to 28
//! samples low-nibble-first with the predictor history preserved across
//! CD chunks (the `dot8-spu-v1/low-first` contract).
//!
//! The ADPCM decode reproduces the hardware's int16 masking exactly: the
//! nibble shifts into 16 bits BEFORE the arithmetic shift, so a large
//! shift discards bits instead of scaling them (render_seq's documented
//! trap). The WAV files reproduce Python's `wave` module header byte for
//! byte.

const std = @import("std");
const iso = @import("catalog.zig");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const items = @import("items.zig");
const ps1 = @import("ps1_release.zig");
const zon = @import("zon_fmt.zig");

const chunk_bytes = 0x4000;
const stereo_chunk_bytes = 2 * chunk_bytes;
const samples_per_channel_chunk = (chunk_bytes / 16) * 28;
const decoder_version = "dot8-spu-v1/low-first";
const dot8_table_stride = 12;
const dot8_index_first = 1;
const dot8_index_last = 70;

/// SPU ADPCM predictor filter pairs (`render_seq.FILTERS`).
const filters = [5][2]i32{
    .{ 0, 0 },
    .{ 60, 0 },
    .{ 115, -52 },
    .{ 98, -55 },
    .{ 122, -60 },
};

pub const Error = error{
    SourceShort,
    PointerOutsideSource,
    IncompleteStereoChunk,
    InvalidLoopWindow,
    InvalidStreamRate,
    TableCountMismatch,
    ResourceMissing,
    StreamSizeMismatch,
    BattleAudioSourceChanged,
    CatalogRowInvalid,
    ValueKindUnsupported,
    OutOfMemory,
};

pub const AdpcmLoop = struct {
    loop_start: ?usize = null,
    loop_end: ?usize = null,
    loop_repeats: bool = false,
};

pub const DecodedAdpcm = struct {
    samples: []i16,
    loop: AdpcmLoop,
};

/// Scan 16-byte SPU ADPCM blocks for the first block carrying the end flag
/// (`flags & 1`), returning the byte offset immediately after that block, or
/// `data.len` if no block carries the end flag (`render_seq.parse_vab_bytes`).
pub fn adpcmEndOffset(data: []const u8) usize {
    var i: usize = 0;
    while (i + 16 <= data.len) : (i += 16) {
        if ((data[i + 1] & 1) != 0) return i + 16;
    }
    return data.len;
}

/// One 16-byte SPU ADPCM block stream to 28 signed 16-bit samples plus its
/// recorded loop metadata (`render_seq.decode_adpcm`), preserving predictor
/// history with hardware-int16 semantics (see the module docstring).
pub fn decodeAdpcmWithLoop(allocator: std.mem.Allocator, data: []const u8) !DecodedAdpcm {
    const blocks = data.len / 16;
    const out = try allocator.alloc(i16, blocks * 28);
    var history_1: i32 = 0;
    var history_2: i32 = 0;
    var loop = AdpcmLoop{};
    for (0..blocks) |block| {
        const blk = data[block * 16 ..][0..16];
        var shift: u5 = @intCast(blk[0] & 0x0F);
        var weight: u8 = @intCast((blk[0] >> 4) & 0x0F);
        const flags = blk[1];
        const out_len = block * 28;
        if ((flags & 0x04) != 0) {
            loop.loop_start = out_len;
        }
        if ((flags & 0x01) != 0) {
            loop.loop_end = out_len;
            loop.loop_repeats = (flags & 0x02) != 0;
        }
        if (weight > 4) weight = 0;
        const illegal_shift = shift > 12;
        if (illegal_shift) shift = 8;
        const filter = filters[weight];
        for (2..16) |byte_index| {
            const byte = blk[byte_index];
            for ([2]u8{ byte & 0x0F, byte >> 4 }, 0..) |raw_nib, nib_index| {
                var nib = raw_nib;
                if (illegal_shift) nib &= 8;
                var sample: i32 = @as(i32, nib) << 12;
                if (sample & 0x8000 != 0) sample -= 0x10000;
                sample >>= @intCast(shift);
                sample += (history_1 * filter[0]) >> 6;
                sample += (history_2 * filter[1]) >> 6;
                if (sample > 32767) {
                    sample = 32767;
                } else if (sample < -32768) {
                    sample = -32768;
                }
                out[block * 28 + (byte_index - 2) * 2 + nib_index] = @intCast(sample);
                history_2 = history_1;
                history_1 = sample;
            }
        }
    }
    return .{ .samples = out, .loop = loop };
}

/// One 16-byte SPU ADPCM block stream to 28 signed 16-bit samples,
/// preserving the predictor history (hardware-int16 semantics; see the
/// module docstring).
pub fn decodeAdpcm(allocator: std.mem.Allocator, data: []const u8) ![]i16 {
    return (try decodeAdpcmWithLoop(allocator, data)).samples;
}

/// `dot8_audio.pcm`: deinterleave the 32 KiB stereo chunks, decode both
/// channels, and interleave the signed 16-bit LE frames.
pub fn decodeStereo(allocator: std.mem.Allocator, data: []const u8) ![]u8 {
    if (data.len == 0 or data.len % stereo_chunk_bytes != 0) return error.IncompleteStereoChunk;
    const chunks = data.len / stereo_chunk_bytes;
    const left = try allocator.alloc(u8, chunks * chunk_bytes);
    defer allocator.free(left);
    const right = try allocator.alloc(u8, chunks * chunk_bytes);
    defer allocator.free(right);
    for (0..chunks) |chunk| {
        const base = chunk * stereo_chunk_bytes;
        @memcpy(left[chunk * chunk_bytes ..][0..chunk_bytes], data[base..][0..chunk_bytes]);
        @memcpy(right[chunk * chunk_bytes ..][0..chunk_bytes], data[base + chunk_bytes ..][0..chunk_bytes]);
    }
    const left_pcm = try decodeAdpcm(allocator, left);
    defer allocator.free(left_pcm);
    const right_pcm = try decodeAdpcm(allocator, right);
    defer allocator.free(right_pcm);
    const frames = left_pcm.len;
    if (right_pcm.len != frames) return error.SourceShort;
    const out = try allocator.alloc(u8, frames * 4);
    for (0..frames) |frame| {
        std.mem.writeInt(i16, out[frame * 4 ..][0..2], left_pcm[frame], .little);
        std.mem.writeInt(i16, out[frame * 4 + 2 ..][0..2], right_pcm[frame], .little);
    }
    return out;
}

pub const ResourceRow = struct {
    path: []const u8,
    lba: u64,
    size: u64,
    index: u64,
    rate: u16,
    loop_sector: u16,
    end_sector: u16,
    volume: u16,
};

/// `dot8_audio.resources()`: MAIN.EXE's stream directory joined against
/// the disc catalog by LBA.
pub fn resources(allocator: std.mem.Allocator, body: []const u8, entries: []const iso.CatalogEntry) ![]ResourceRow {
    // The stream player multiplies the request index by 12 and reads the
    // volume byte at descriptor +10. The other fields and catalog extents
    // independently check the table reached through that pointer.
    const volume = @import("mips_reference.zig").findAddress(body, 1, &.{ 0x00031040, 0x00431021, 0x00021080 }, &.{ 0x00220821, 0x90220000 }) catch |err| switch (err) {
        error.AmbiguousAddressReference => try @import("mips_reference.zig").findAddress(body, 1, &.{ 0x90430000, 0x00000000, 0x00031040, 0x00431021, 0x00021080 }, &.{ 0x00220821, 0x90220000 }),
        else => return err,
    };
    const start = try iso.toOffset(items.main_base, volume.address, body.len);
    if (start < 10 or body.len - (start - 10) < (dot8_index_last + 1) * dot8_table_stride) return error.SourceShort;
    const table = body[start - 10 ..];
    var by_lba = std.AutoHashMap(u64, usize).init(allocator);
    defer by_lba.deinit();
    var dot8_total: usize = 0;
    for (entries, 0..) |entry, row_index| {
        if (entry.dir or !std.mem.endsWith(u8, entry.path, ".8")) continue;
        dot8_total += 1;
        try by_lba.put(entry.lba, row_index);
    }
    var rows: std.ArrayList(ResourceRow) = .empty;
    errdefer rows.deinit(allocator);
    for (dot8_index_first..dot8_index_last + 1) |index| {
        const at = dot8_table_stride * index;
        const lba = try iso.readU32(table, at);
        if (lba == 0) continue;
        const rate = try iso.readU16(table, at + 4);
        const loop = try iso.readU16(table, at + 6);
        const end = try iso.readU16(table, at + 8);
        const stream_volume = try iso.readU16(table, at + 10);
        const catalog_index = by_lba.get(lba) orelse return error.ResourceMissing;
        const entry = entries[catalog_index];
        if (!(loop < end and end <= entry.size / 2048)) return error.InvalidLoopWindow;
        if (loop % 16 != 0 or end % 16 != 0) return error.InvalidLoopWindow;
        if (!(rate > 0 and rate <= 44100) or stream_volume > 127) return error.InvalidStreamRate;
        try rows.append(allocator, .{
            .path = entry.path,
            .lba = lba,
            .size = entry.size,
            .index = index,
            .rate = rate,
            .loop_sector = loop,
            .end_sector = end,
            .volume = stream_volume,
        });
    }
    // Two table rows are duplicate requests for the same stream: the
    // reference asserts on DISTINCT paths (67 == the catalog's .8 count),
    // not on the row count.
    var seen_paths = std.StringHashMap(void).init(allocator);
    defer seen_paths.deinit();
    for (rows.items) |row| {
        const entry = try seen_paths.getOrPut(row.path);
        if (!entry.found_existing) entry.value_ptr.* = {};
    }
    if (seen_paths.count() != dot8_total or dot8_total != 67) return error.TableCountMismatch;
    return rows.toOwnedSlice(allocator);
}

pub fn rowByIndex(rows: []const ResourceRow, index: u64) !ResourceRow {
    for (rows) |row| {
        if (row.index == index) return row;
    }
    return error.ResourceMissing;
}

/// The standard RIFF/WAVE header Python's `wave` module writes for 16-bit
/// PCM with an explicit channel count.
fn appendU32(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: u32) !void {
    var buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &buf, value, .little);
    try out.appendSlice(allocator, &buf);
}

fn appendU16(allocator: std.mem.Allocator, out: *std.ArrayList(u8), value: u16) !void {
    var buf: [2]u8 = undefined;
    std.mem.writeInt(u16, &buf, value, .little);
    try out.appendSlice(allocator, &buf);
}

pub fn writeWav(allocator: std.mem.Allocator, out: *std.ArrayList(u8), rate: u32, pcm_bytes: []const u8) !void {
    try writeWavChannels(allocator, out, rate, 2, pcm_bytes);
}

/// Mono/stereo 16-bit PCM WAV writer; VAG samples use one channel.
pub fn writeWavChannels(allocator: std.mem.Allocator, out: *std.ArrayList(u8), rate: u32, channels: u16, pcm_bytes: []const u8) !void {
    const data_len: u32 = @intCast(pcm_bytes.len);
    const block_align: u16 = channels * 2;
    try out.appendSlice(allocator, "RIFF");
    try appendU32(allocator, out, 36 + data_len);
    try out.appendSlice(allocator, "WAVE");
    try out.appendSlice(allocator, "fmt ");
    try appendU32(allocator, out, 16);
    try appendU16(allocator, out, 1);
    try appendU16(allocator, out, channels);
    try appendU32(allocator, out, rate);
    try appendU32(allocator, out, rate * @as(u32, block_align));
    try appendU16(allocator, out, block_align);
    try appendU16(allocator, out, 16);
    try out.appendSlice(allocator, "data");
    try appendU32(allocator, out, data_len);
    try out.appendSlice(allocator, pcm_bytes);
}

pub const Track = struct {
    id: []const u8,
    path: []const u8,
    sample_rate: u32,
    frames: u64,
    loop_start_frame: u64,
    volume: u16,
    /// Battle tracks carry the written WAV's hash (export_battle_audio).
    file_sha256: ?[]const u8 = null,
    pcm_sha256: [64]u8,
    source_bytes: u64,
    row: ResourceRow,
};

pub const ExportedTrack = struct {
    track: Track,
    wav_bytes: []const u8,
};

/// `export_opening_audio.export_resource`: one source stream to WAV bytes.
pub fn exportResource(io: std.Io, allocator: std.mem.Allocator, image: anytype, name: []const u8, row: ResourceRow) !ExportedTrack {
    const size = @as(u64, row.end_sector) * 2048;
    const data = try image.extract(io, allocator, row.lba, size);
    const decoded = try decodeStereo(allocator, data);
    const frames = size / stereo_chunk_bytes * samples_per_channel_chunk;
    const loop = @as(u64, row.loop_sector) / 16 * samples_per_channel_chunk;
    if (decoded.len != frames * 4 or loop >= frames) return error.StreamSizeMismatch;
    var wav: std.ArrayList(u8) = .empty;
    defer wav.deinit(allocator);
    try writeWav(allocator, &wav, row.rate, decoded);
    const bytes = try wav.toOwnedSlice(allocator);
    const filename = try std.fmt.allocPrint(allocator, "{s}.wav", .{name});
    return .{
        .track = .{
            .id = name,
            .path = filename,
            .sample_rate = row.rate,
            .frames = frames,
            .loop_start_frame = loop,
            .volume = row.volume,
            .pcm_sha256 = identity.sha256Hex(decoded),
            .source_bytes = size,
            .row = row,
        },
        .wav_bytes = bytes,
    };
}

pub const Output = struct {
    opening_zon: []const u8,
    opening_provenance: []const u8,
    battle_zon: []const u8,
    battle_provenance: []const u8,
    wavs: []WavFile,
};

pub const WavFile = struct {
    /// Path relative to the output root, e.g. "opening/palace.wav".
    relative_path: []const u8,
    bytes: []const u8,
};

const opening_tracks = [2]struct { name: []const u8, index: u64 }{
    .{ .name = "palace", .index = 4 },
    .{ .name = "audience", .index = 34 },
};

const battle_tracks = [3]struct { name: []const u8, index: u64 }{
    .{ .name = "battle", .index = 29 },
    .{ .name = "boss", .index = 30 },
    .{ .name = "victory", .index = 31 },
};

/// Battle audio's source pins: the request sites that select these
/// streams (validated like every other pinned word table).
const battle_word_pins = [12]struct { addr: u32, word: u32 }{
    .{ .addr = 0x800DE084, .word = 0x0C030C41 },
    .{ .addr = 0x800DE088, .word = 0x34040071 },
    .{ .addr = 0x800DE094, .word = 0x0C030C41 },
    .{ .addr = 0x800DE098, .word = 0x34040070 },
    .{ .addr = 0x800C52BC, .word = 0x0C031BC1 },
    .{ .addr = 0x800C52C0, .word = 0x34040001 },
    .{ .addr = 0x800C52CC, .word = 0x0C031BC1 },
    .{ .addr = 0x800C52D0, .word = 0x34040002 },
    .{ .addr = 0x800E81BC, .word = 0x0C030C41 },
    .{ .addr = 0x800E81C0, .word = 0x3404041F },
    .{ .addr = 0x800C6F40, .word = 0x3404041D },
    .{ .addr = 0x800C6F50, .word = 0x3404041E },
};

/// Compile both audio reference sets straight off the disc and the
/// disc catalog.
pub fn compile(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const iso.CatalogEntry) !Output {
    const exe = try ps1.executables(io, allocator, image, entries);
    defer exe.deinit(allocator);
    const layout = try ps1.MainLayout.forRelease(exe.profile.id);
    const body = exe.main.body;
    for (battle_word_pins) |pin| {
        const addr: u32 = if (layout.id == .japan_original) switch (pin.addr) {
            0x800DE084, 0x800DE094 => 0x800E3238,
            0x800DE088 => 0x800E3234,
            0x800DE098 => 0x800E3230,
            0x800C52BC...0x800C52D0 => pin.addr + 0x32C4,
            0x800E81BC, 0x800E81C0 => pin.addr + 0x507C,
            0x800C6F40 => 0x800CA21C,
            0x800C6F50 => 0x800CA210,
            else => pin.addr + layout.mid_battle_code_shift,
        } else pin.addr + (if (layout.id == .japan_1_1) switch (pin.addr) {
            0x800C52BC...0x800C52D0 => @as(u32, 0x332C),
            0x800C6F40...0x800C6F50 => 0x33A0,
            0x800DE084...0x800DE098 => 0x5840,
            else => 0x5844,
        } else if (pin.addr < 0x800C6800) layout.sound_code_shift else if (pin.addr < 0x800D0000) layout.sound_loader_shift else layout.mid_battle_code_shift);
        const got = try iso.vword(body, items.main_base, addr);
        if (layout.id == .north_america_1_1) {
            if (got != pin.word) return error.BattleAudioSourceChanged;
        } else if (pin.word >> 26 == 3) {
            if (got >> 26 != 3) return error.BattleAudioSourceChanged;
        } else if (got != pin.word) return error.BattleAudioSourceChanged;
    }
    const rows = try resources(allocator, body, entries);

    var opening: std.ArrayList(ExportedTrack) = .empty;
    for (opening_tracks) |spec| {
        const exported = try exportResource(io, allocator, image, spec.name, try rowByIndex(rows, spec.index));
        try opening.append(allocator, exported);
    }
    var battle: std.ArrayList(ExportedTrack) = .empty;
    for (battle_tracks) |spec| {
        var exported = try exportResource(io, allocator, image, spec.name, try rowByIndex(rows, spec.index));
        // export_battle_audio pins the written WAV's hash into the track.
        exported.track.file_sha256 = try allocator.dupe(u8, &identity.sha256Hex(exported.wav_bytes));
        try battle.append(allocator, exported);
    }

    const opening_zon = try emitTracks(enum { palace, audience }, allocator, "suikoden-opening-audio/1", opening.items);
    const battle_zon = try emitTracks(enum { battle, boss, victory }, allocator, "suikoden-battle-audio/1", battle.items);
    const opening_provenance = try emitProvenance(
        allocator,
        "suikoden-opening-audio-proof/1",
        "candidate; listening acceptance and promotion pending",
        opening.items,
        &.{ "audio.zon", "palace.wav", "audience.wav" },
        &.{ &identity.sha256Hex(opening_zon), &identity.sha256Hex(opening.items[0].wav_bytes), &identity.sha256Hex(opening.items[1].wav_bytes) },
        "Stream selection, nominal sample rate, source volume and CD loop boundary. UI/exit SFX, exact device/fader timing and SPU pitch quantization remain outside this candidate.",
    );
    const battle_provenance = try emitProvenance(
        allocator,
        "suikoden-battle-audio-proof/1",
        "candidate; listening and promotion pending",
        battle.items,
        &.{ "battle.zon", "battle.wav", "boss.wav", "victory.wav" },
        &.{ &identity.sha256Hex(battle_zon), &identity.sha256Hex(battle.items[0].wav_bytes), &identity.sha256Hex(battle.items[1].wav_bytes), &identity.sha256Hex(battle.items[2].wav_bytes) },
        "Normal, boss and result stream identity, rates, volume and loop boundaries; SFX, defeat music and exact source transitions remain separate.",
    );

    var wavs: std.ArrayList(WavFile) = .empty;
    for (opening_tracks, opening.items) |spec, exported| {
        try wavs.append(allocator, .{
            .relative_path = try std.fmt.allocPrint(allocator, "opening/{s}.wav", .{spec.name}),
            .bytes = exported.wav_bytes,
        });
    }
    for (battle_tracks, battle.items) |spec, exported| {
        try wavs.append(allocator, .{
            .relative_path = try std.fmt.allocPrint(allocator, "battle/{s}.wav", .{spec.name}),
            .bytes = exported.wav_bytes,
        });
    }

    return .{
        .opening_zon = opening_zon,
        .opening_provenance = opening_provenance,
        .battle_zon = battle_zon,
        .battle_provenance = battle_provenance,
        .wavs = try wavs.toOwnedSlice(allocator),
    };
}

fn emitTracks(comptime Id: type, allocator: std.mem.Allocator, schema: []const u8, tracks: []const ExportedTrack) ![]const u8 {
    const TrackOut = struct {
        id: Id,
        path: []const u8,
        sample_rate: u32,
        frames: u64,
        loop_start_frame: u64,
        volume: u16,
        sha256: ?[]const u8 = null,
    };
    const out_tracks = try allocator.alloc(TrackOut, tracks.len);
    for (tracks, out_tracks) |exported, *dst| {
        const track = &exported.track;
        dst.* = .{
            .id = std.meta.stringToEnum(Id, track.id) orelse return error.InvalidAudioTrackId,
            .path = track.path,
            .sample_rate = track.sample_rate,
            .frames = track.frames,
            .loop_start_frame = track.loop_start_frame,
            .volume = track.volume,
            .sha256 = track.file_sha256,
        };
    }
    return zon.stringifyAlloc(allocator, .{ .schema = schema, .tracks = out_tracks });
}

fn emitProvenance(allocator: std.mem.Allocator, schema: []const u8, status: []const u8, tracks: []const ExportedTrack, file_names: []const []const u8, file_hashes: []const []const u8, scope: []const u8) ![]const u8 {
    const SourceOut = struct {
        id: []const u8,
        path: []const u8,
        lba: u64,
        size: u64,
        index: u64,
        rate: u16,
        loop_sector: u16,
        end_sector: u16,
        volume: u16,
        source_offset: u32 = 0,
        source_bytes: u64,
        decoder: []const u8,
        pcm_sha256: []const u8,
    };
    const FileHash = struct { name: []const u8, sha256: []const u8 };
    const sources_out = try allocator.alloc(SourceOut, tracks.len);
    for (tracks, sources_out) |exported, *dst| {
        const track = &exported.track;
        dst.* = .{
            .id = track.id,
            .path = track.row.path,
            .lba = track.row.lba,
            .size = track.row.size,
            .index = track.row.index,
            .rate = track.row.rate,
            .loop_sector = track.row.loop_sector,
            .end_sector = track.row.end_sector,
            .volume = track.row.volume,
            .source_bytes = track.source_bytes,
            .decoder = decoder_version,
            .pcm_sha256 = try allocator.dupe(u8, &track.pcm_sha256),
        };
    }
    const files_out = try allocator.alloc(FileHash, file_names.len);
    for (file_names, file_hashes, files_out) |name, hash, *dst| {
        dst.* = .{ .name = name, .sha256 = hash };
    }
    return zon.stringifyAlloc(allocator, .{
        .schema = schema,
        .status = status,
        .sources = sources_out,
        .files = files_out,
        .scope = scope,
    });
}

test "adpcm decode matches the render_seq semantics" {
    const allocator = std.testing.allocator;
    // One block, filter 0, shift 12: the nibble shifts up into 16 bits and
    // back down, so each nibble decodes to itself.
    var data: [16]u8 = @splat(0);
    data[0] = 0x0C; // shift 12, filter 0
    data[2] = 0x21; // low nibble first: 1 then 2
    const out = try decodeAdpcm(allocator, &data);
    defer allocator.free(out);
    try std.testing.expectEqual(@as(i16, 1), out[0]);
    try std.testing.expectEqual(@as(i16, 2), out[1]);
    // The remaining 26 samples of the block are zero.
    for (out[2..]) |sample| try std.testing.expectEqual(@as(i16, 0), sample);
}

test "adpcm illegal shift keeps only bit 3 of each nibble" {
    const allocator = std.testing.allocator;
    var data: [16]u8 = @splat(0);
    data[0] = 0x0D; // shift 13 -> illegal, treated as 8; filter 0
    data[2] = 0xF8; // nib 8 (kept; 0x8000 sign-extends negative) then nib F (masked to 8)
    const out = try decodeAdpcm(allocator, &data);
    defer allocator.free(out);
    // 0x8000 as int16 is -32768; the arithmetic shift by 8 gives -128.
    try std.testing.expectEqual(@as(i16, -128), out[0]);
    try std.testing.expectEqual(@as(i16, -128), out[1]);
}

test "adpcm predictor applies the filter pair with floor shifts" {
    const allocator = std.testing.allocator;
    // Filter 1 (60, 0), shift 0: first nibble 2 -> 2<<12 = 8192; the
    // predictor then contributes (8192 * 60) >> 6 = 7680 to the second
    // sample: nib 0 -> 0 + 7680.
    var data: [16]u8 = @splat(0);
    data[0] = 0x10; // shift 0, filter 1
    data[2] = 0x02; // nib 2 then nib 0
    const out = try decodeAdpcm(allocator, &data);
    defer allocator.free(out);
    try std.testing.expectEqual(@as(i16, 8192), out[0]);
    try std.testing.expectEqual(@as(i16, 7680), out[1]);
}

test "stereo decode deinterleaves chunks and interleaves frames" {
    const allocator = std.testing.allocator;
    // Two 16-byte blocks: left channel data and right channel data in one
    // 32 KiB chunk would be enormous; build the minimal legal chunk pair
    // with a single stereo chunk of zeros plus one low nibble in each.
    const data = try allocator.alloc(u8, stereo_chunk_bytes);
    defer allocator.free(data);
    @memset(data, 0);
    data[0] = 0x0C;
    data[chunk_bytes] = 0x0C;
    data[2] = 0x21; // left: 1, 2
    data[chunk_bytes + 2] = 0x43; // right: 3, 4
    const pcm = try decodeStereo(allocator, data);
    defer allocator.free(pcm);
    try std.testing.expectEqual(@as(usize, samples_per_channel_chunk * 4), pcm.len);
    // Frames interleave (L, R): (1, 3) then (2, 4).
    try std.testing.expectEqual(@as(i16, 1), std.mem.readInt(i16, pcm[0..2], .little));
    try std.testing.expectEqual(@as(i16, 3), std.mem.readInt(i16, pcm[2..4], .little));
    try std.testing.expectEqual(@as(i16, 2), std.mem.readInt(i16, pcm[4..6], .little));
    try std.testing.expectEqual(@as(i16, 4), std.mem.readInt(i16, pcm[6..8], .little));
}

test "wav header matches python's wave module layout" {
    const allocator = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(allocator);
    try writeWav(allocator, &out, 44041, &[_]u8{ 0, 0, 0, 0 });
    // Byte-for-byte with Python's wave module at rate 44041 (0xAC09) --
    // cross-checked against the reference palace.wav header.
    const expected_prefix = [_]u8{
        'R',  'I',  'F',  'F',  40,   0,    0,    0,    'W', 'A', 'V', 'E',
        'f',  'm',  't',  ' ',  16,   0,    0,    0,    1,   0,   2,   0,
        0x09, 0xAC, 0x00, 0x00, 0x24, 0xB0, 0x02, 0x00, 4,   0,   16,  0,
        'd',  'a',  't',  'a',  4,    0,    0,    0,
    };
    try std.testing.expectEqualSlices(u8, &expected_prefix, out.items[0..expected_prefix.len]);
    try std.testing.expectEqual(@as(usize, expected_prefix.len + 4), out.items.len);
}

test "adpcm loop metadata records loop start, non-repeating end, and repeating end" {
    const allocator = std.testing.allocator;

    // 3 blocks: block 0 plain, block 1 loop-start (0x04), block 2 non-repeating end (0x01).
    var one_shot: [48]u8 = @splat(0);
    one_shot[0] = 0x0C;
    one_shot[16] = 0x0C;
    one_shot[17] = 0x04;
    one_shot[32] = 0x0C;
    one_shot[33] = 0x01;
    const d1 = try decodeAdpcmWithLoop(allocator, &one_shot);
    defer allocator.free(d1.samples);
    try std.testing.expectEqual(@as(usize, 84), d1.samples.len);
    try std.testing.expectEqual(@as(?usize, 28), d1.loop.loop_start);
    try std.testing.expectEqual(@as(?usize, 56), d1.loop.loop_end);
    try std.testing.expect(!d1.loop.loop_repeats);

    // 2 blocks: block 0 loop-start with repeat bit (0x06), block 1 repeating end (0x03).
    var repeating: [32]u8 = @splat(0);
    repeating[0] = 0x0C;
    repeating[1] = 0x06;
    repeating[16] = 0x0C;
    repeating[17] = 0x03;
    const d2 = try decodeAdpcmWithLoop(allocator, &repeating);
    defer allocator.free(d2.samples);
    try std.testing.expectEqual(@as(usize, 56), d2.samples.len);
    try std.testing.expectEqual(@as(?usize, 0), d2.loop.loop_start);
    try std.testing.expectEqual(@as(?usize, 28), d2.loop.loop_end);
    try std.testing.expect(d2.loop.loop_repeats);

    // Block carrying both start and repeating-end flags (0x07).
    var combined: [16]u8 = @splat(0);
    combined[0] = 0x0C;
    combined[1] = 0x07;
    const d3 = try decodeAdpcmWithLoop(allocator, &combined);
    defer allocator.free(d3.samples);
    try std.testing.expectEqual(@as(?usize, 0), d3.loop.loop_start);
    try std.testing.expectEqual(@as(?usize, 0), d3.loop.loop_end);
    try std.testing.expect(d3.loop.loop_repeats);

    // No flags and empty input.
    const d4 = try decodeAdpcmWithLoop(allocator, &.{});
    defer allocator.free(d4.samples);
    try std.testing.expectEqual(@as(usize, 0), d4.samples.len);
    try std.testing.expectEqual(@as(?usize, null), d4.loop.loop_start);
    try std.testing.expectEqual(@as(?usize, null), d4.loop.loop_end);
    try std.testing.expect(!d4.loop.loop_repeats);
}

test "adpcmEndOffset stops at first end-flag block or returns full length" {
    var data: [48]u8 = @splat(0);
    data[1] = 0x06; // loop start + repeat bit, NOT end
    data[17] = 0x01; // first end flag -> byte offset 32
    data[33] = 0x03; // later end flag ignored
    try std.testing.expectEqual(@as(usize, 32), adpcmEndOffset(&data));

    // Without any end flag, returns full slice length.
    data[17] = 0x04;
    data[33] = 0x02;
    try std.testing.expectEqual(@as(usize, 48), adpcmEndOffset(&data));

    // Empty input returns 0.
    try std.testing.expectEqual(@as(usize, 0), adpcmEndOffset(&.{}));
}
