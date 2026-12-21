//! Sega Saturn streamed 4-bit IMA ADPCM audio extractor (`CDBGM_LP.BIN`,
//! `CDBGM_1S.BIN`, `CDSE_LP.BIN`).
//!
//! Hardware-proven from boot executable `0` (load base 0x06004000):
//! - Directory tables referenced from 0x0605DB34..0x0605DB50:
//!     * CDBGM_1S.BIN:  7 entries at 0x0605D90C..0x0605D944 (8 B: sector_off u32 BE, byte_size u32 BE)
//!     * CDBGM_LP.BIN: 51 entries at 0x0605D944..0x0605DADC
//!     * CDSE_LP.BIN:  11 entries at 0x0605DADC..0x0605DB34
//! - SH-2 decoder loop (0x060207B0..0x06020B26):
//!     * Stereo 512-byte interleaved blocks: bytes [0..256) = Left, [256..512) = Right.
//!     * Within each byte, low nibble (b & 0x0F) decodes first, high nibble (b >> 4) second.
//!     * Delta table at 0x0601D22C (89 active rows x 16 i32 BE deltas) and index adjustment
//!       table at 0x0601EE6C (16 i16 BE: -1,-1,-1,-1,2,4,6,8 repeated).
//!     * Predictor initializes to 0 and clamps to [-32768, 32767]; step index initializes
//!       to 0 and clamps to [0, 88].
//! - SCSP PCM stream parameters (0x0601FF94..0x0601FFC8):
//!     * Stereo 16-bit PCM, per-track 8-byte metadata tables via pointer table 0x0605DD7C:
//!         - CDBGM_1S.BIN:  7 x 8 B at 0x0605DB54
//!         - CDBGM_LP.BIN: 51 x 8 B at 0x0605DB8C
//!         - CDSE_LP.BIN:  11 x 8 B at 0x0605DD24
//!       Each 8-byte record: `+0` volume (u8), `+2..+3` SCSP OCT/FNS pitch (u16 BE),
//!       `+4..+5` loop sector span (u16 BE).
//!       Default fallback rate is 0x7800 (OCT = -1, FNS = 0) = 22,050 Hz; actual tracks
//!       typically run at ~28,000..30,000 Hz (e.g. 0x7967 -> 29,780 Hz).
const std = @import("std");
const audio = @import("compiler_shared").audio;
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const saturn_release = @import("saturn_release.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const sample_rate: u32 = 22050;
pub const block_channel_bytes: usize = 256;
pub const stereo_block_bytes: usize = block_channel_bytes * 2;
pub const step_count: usize = 89;
pub const delta_table_va: u32 = 0x0601D22C;
pub const index_table_va: u32 = 0x0601EE6C;

pub const BankKind = enum {
    bgm_oneshot,
    bgm_loop,
    se_loop,

    pub fn filename(self: BankKind) []const u8 {
        return switch (self) {
            .bgm_oneshot => "CDBGM_1S.BIN",
            .bgm_loop => "CDBGM_LP.BIN",
            .se_loop => "CDSE_LP.BIN",
        };
    }

    pub fn prefix(self: BankKind) []const u8 {
        return switch (self) {
            .bgm_oneshot => "bgm_1s",
            .bgm_loop => "bgm_lp",
            .se_loop => "se_lp",
        };
    }

    pub fn tableRange(self: BankKind) struct { start_va: u32, end_va: u32 } {
        return switch (self) {
            .bgm_oneshot => .{ .start_va = 0x0605D90C, .end_va = 0x0605D944 },
            .bgm_loop => .{ .start_va = 0x0605D944, .end_va = 0x0605DADC },
            .se_loop => .{ .start_va = 0x0605DADC, .end_va = 0x0605DB34 },
        };
    }

    pub fn metaTableVa(self: BankKind) u32 {
        return switch (self) {
            .bgm_oneshot => 0x0605DB54,
            .bgm_loop => 0x0605DB8C,
            .se_loop => 0x0605DD24,
        };
    }
};

pub const TrackEntry = struct {
    index: u16,
    sector_offset: u32,
    byte_size: u32,
};

pub const TrackMeta = struct {
    volume: u8,
    pitch_word: u16,
    sample_rate: u32,
    loop_sectors: u16,
};

/// Convert a Sega Saturn SCSP `OCT/FNS` pitch register word (bits 14..11 signed
/// 4-bit octave, bits 9..0 fractional step `FNS`) to exact PCM sample rate in Hz:
/// `44100 * 2^oct * (1024 + fns) / 1024`.
pub fn scspPitchToSampleRate(pitch: u16) u32 {
    const oct_u4: u4 = @truncate(pitch >> 11);
    const oct: i4 = @bitCast(oct_u4);
    const fns: u32 = pitch & 0x03FF;
    const scale = std.math.pow(f64, 2.0, @as(f64, @floatFromInt(oct)));
    const rate = 44100.0 * scale * (@as(f64, @floatFromInt(1024 + fns)) / 1024.0);
    return @intFromFloat(@round(std.math.clamp(rate, 8000.0, 48000.0)));
}

pub fn parseTrackMeta(boot: []const u8, bank: BankKind, index: usize) !TrackMeta {
    const base = saturn_release.japan_1_006_profile.boot_load_addr;
    const range = bank.tableRange();
    const count = (range.end_va - range.start_va) / 8;
    if (index >= count) return error.InvalidSaturnTrackIndex;
    const off: usize = @intCast(bank.metaTableVa() - base + index * 8);
    if (off + 8 > boot.len) return error.BootBinaryTooShort;
    const rec = boot[off..][0..8];
    const pitch = std.mem.readInt(u16, rec[2..4], .big);
    return .{
        .volume = rec[0],
        .pitch_word = pitch,
        .sample_rate = scspPitchToSampleRate(pitch),
        .loop_sectors = std.mem.readInt(u16, rec[4..6], .big),
    };
}

/// Compute the PCM loop-start frame from Saturn's per-track sector loop span.
/// Each 2048-byte sector holds 4 stereo 512-byte IMA blocks = 2048 stereo PCM frames.
pub fn loopStartFrame(entry: TrackEntry, meta: TrackMeta) u32 {
    const total_sectors = entry.byte_size / 2048;
    if (meta.loop_sectors == 0 or meta.loop_sectors >= total_sectors) return 0;
    return (total_sectors - meta.loop_sectors) * 2048;
}

pub const DecoderTables = struct {
    deltas: [step_count][16]i32,
    index_adj: [16]i16,

    pub fn fromBoot(boot: []const u8) !DecoderTables {
        const base = saturn_release.japan_1_006_profile.boot_load_addr;
        const d_off: usize = @intCast(delta_table_va - base);
        const i_off: usize = @intCast(index_table_va - base);
        if (d_off + step_count * 16 * 4 > boot.len or i_off + 16 * 2 > boot.len) {
            return error.BootBinaryTooShort;
        }
        var out: DecoderTables = undefined;
        for (0..step_count) |s| {
            for (0..16) |n| {
                out.deltas[s][n] = std.mem.readInt(i32, boot[d_off + (s * 16 + n) * 4 ..][0..4], .big);
            }
        }
        for (0..16) |n| {
            out.index_adj[n] = std.mem.readInt(i16, boot[i_off + n * 2 ..][0..2], .big);
        }
        return out;
    }
};

pub fn parseBankTable(allocator: std.mem.Allocator, boot: []const u8, bank: BankKind) ![]TrackEntry {
    const base = saturn_release.japan_1_006_profile.boot_load_addr;
    const range = bank.tableRange();
    const start_off: usize = @intCast(range.start_va - base);
    const end_off: usize = @intCast(range.end_va - base);
    if (end_off > boot.len) return error.BootBinaryTooShort;
    const count = (end_off - start_off) / 8;
    const out = try allocator.alloc(TrackEntry, count);
    for (0..count) |i| {
        const rec = boot[start_off + i * 8 ..][0..8];
        out[i] = .{
            .index = @intCast(i),
            .sector_offset = std.mem.readInt(u32, rec[0..4], .big),
            .byte_size = std.mem.readInt(u32, rec[4..8], .big),
        };
    }
    return out;
}

const ChannelState = struct {
    predictor: i32 = 0,
    step_index: i32 = 0,

    inline fn decodeNibble(self: *ChannelState, tables: *const DecoderTables, nib: u4) i16 {
        const idx: usize = @intCast(self.step_index);
        self.predictor = std.math.clamp(self.predictor + tables.deltas[idx][nib], -32768, 32767);
        self.step_index = std.math.clamp(self.step_index + tables.index_adj[nib], 0, @as(i32, step_count - 1));
        return @intCast(self.predictor);
    }
};

/// Decode a Saturn stereo 4-bit IMA ADPCM stream (512-byte stereo blocks:
/// 256 B Left + 256 B Right, low nibble first) into interleaved little-endian
/// 16-bit stereo PCM bytes ready for `audio.writeWav`.
pub fn decodeStereoIma(allocator: std.mem.Allocator, tables: *const DecoderTables, data: []const u8) ![]u8 {
    if (data.len % stereo_block_bytes != 0) return error.InvalidSaturnAudioBlockSize;
    const blocks = data.len / stereo_block_bytes;
    const sample_frames = blocks * block_channel_bytes * 2;
    const pcm = try allocator.alloc(u8, sample_frames * 4);
    errdefer allocator.free(pcm);

    var left: ChannelState = .{};
    var right: ChannelState = .{};
    var out_pos: usize = 0;

    for (0..blocks) |blk| {
        const base_off = blk * stereo_block_bytes;
        const left_bytes = data[base_off..][0..block_channel_bytes];
        const right_bytes = data[base_off + block_channel_bytes ..][0..block_channel_bytes];
        for (left_bytes, right_bytes) |lb, rb| {
            // Low nibble first (matching SH-2 0x0602080A..0x06020894)
            const l0 = left.decodeNibble(tables, @truncate(lb & 0x0F));
            const r0 = right.decodeNibble(tables, @truncate(rb & 0x0F));
            std.mem.writeInt(i16, pcm[out_pos..][0..2], l0, .little);
            std.mem.writeInt(i16, pcm[out_pos + 2 ..][0..2], r0, .little);
            out_pos += 4;
            // High nibble second (matching SH-2 0x060208A6..0x06020974)
            const l1 = left.decodeNibble(tables, @truncate(lb >> 4));
            const r1 = right.decodeNibble(tables, @truncate(rb >> 4));
            std.mem.writeInt(i16, pcm[out_pos..][0..2], l1, .little);
            std.mem.writeInt(i16, pcm[out_pos + 2 ..][0..2], r1, .little);
            out_pos += 4;
        }
    }
    return pcm;
}

pub const ExportedStream = struct {
    bank: []const u8,
    index: u16,
    sector_offset: u32,
    source_bytes: u32,
    sample_rate: u32,
    loop_start_frame: u32,
    duration_ms: u64,
    peak_abs: u16,
    file: []const u8,
    wav_sha256: [64]u8,
};

pub fn exportBanks(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    boot: []const u8,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    banks: []const BankKind,
    out_dir: std.Io.Dir,
) ![]ExportedStream {
    const tables = try DecoderTables.fromBoot(boot);
    var results: std.ArrayList(ExportedStream) = .empty;
    errdefer results.deinit(allocator);

    for (banks) |bank| {
        const container = try catalog.findEntry(iso_entries, bank.filename());
        const tracks = try parseBankTable(allocator, boot, bank);
        defer allocator.free(tracks);

        for (tracks) |track| {
            const meta = try parseTrackMeta(boot, bank, track.index);
            const rate = meta.sample_rate;
            const raw = try image.extract(io, allocator, container.lba + track.sector_offset, track.byte_size);
            defer allocator.free(raw);
            const pcm = try decodeStereoIma(allocator, &tables, raw);
            defer allocator.free(pcm);

            var peak: u16 = 0;
            var p: usize = 0;
            while (p + 2 <= pcm.len) : (p += 2) {
                const s = std.mem.readInt(i16, pcm[p..][0..2], .little);
                const mag: u16 = @intCast(@abs(s));
                if (mag > peak) peak = mag;
            }

            var wav: std.ArrayList(u8) = .empty;
            defer wav.deinit(allocator);
            try audio.writeWav(allocator, &wav, rate, pcm);

            const fname = try std.fmt.allocPrint(allocator, "{s}_{d:0>2}.wav", .{ bank.prefix(), track.index });
            try out_dir.writeFile(io, .{ .sub_path = fname, .data = wav.items });

            const frames: u32 = @intCast(pcm.len / 4);
            const loop_start = @min(loopStartFrame(track, meta), if (frames > 0) frames - 1 else 0);
            try results.append(allocator, .{
                .bank = bank.filename(),
                .index = track.index,
                .sector_offset = track.sector_offset,
                .source_bytes = track.byte_size,
                .sample_rate = rate,
                .loop_start_frame = loop_start,
                .duration_ms = @intCast((@as(u64, frames) * 1000) / rate),
                .peak_abs = peak,
                .file = fname,
                .wav_sha256 = catalog.sha256Hex(wav.items),
            });
        }
    }

    const ManifestTrack = struct {
        bank: []const u8,
        index: u16,
        sector_offset: u32,
        source_bytes: u32,
        sample_rate: u32,
        loop_start_frame: u32,
        duration_ms: u64,
        peak_abs: u16,
        file: []const u8,
        wav_sha256: []const u8,
    };
    const Manifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        codec: []const u8,
        tracks: []const ManifestTrack,
    };
    const mtracks = try allocator.alloc(ManifestTrack, results.items.len);
    defer allocator.free(mtracks);
    for (results.items, mtracks) |*r, *m| {
        m.* = .{
            .bank = r.bank,
            .index = r.index,
            .sector_offset = r.sector_offset,
            .source_bytes = r.source_bytes,
            .sample_rate = r.sample_rate,
            .loop_start_frame = r.loop_start_frame,
            .duration_ms = r.duration_ms,
            .peak_abs = r.peak_abs,
            .file = r.file,
            .wav_sha256 = &r.wav_sha256,
        };
    }
    const manifest_bytes = try zon.stringifyAlloc(allocator, Manifest{
        .schema = "suikoden-saturn-stream-audio/2",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .codec = "saturn-ima-4bit-stereo-256b/low-first",
        .tracks = mtracks,
    });
    defer allocator.free(manifest_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "streams.zon", .data = manifest_bytes });

    return results.toOwnedSlice(allocator);
}

test "scspPitchToSampleRate and loopStartFrame match Saturn boot0 metadata" {
    try std.testing.expectEqual(@as(u32, 22050), scspPitchToSampleRate(0x7800));
    try std.testing.expectEqual(@as(u32, 29780), scspPitchToSampleRate(0x7967));
    try std.testing.expectEqual(@as(u32, 29996), scspPitchToSampleRate(0x7971));
    try std.testing.expectEqual(@as(u32, 36047), scspPitchToSampleRate(0x7A8A));

    const entry_full: TrackEntry = .{ .index = 3, .sector_offset = 2736, .byte_size = 1232 * 2048 };
    try std.testing.expectEqual(@as(u32, 0), loopStartFrame(entry_full, .{
        .volume = 6,
        .pitch_word = 0x7967,
        .sample_rate = 29780,
        .loop_sectors = 1232,
    }));

    const entry_intro: TrackEntry = .{ .index = 19, .sector_offset = 27440, .byte_size = 1120 * 2048 };
    try std.testing.expectEqual(@as(u32, 240 * 2048), loopStartFrame(entry_intro, .{
        .volume = 6,
        .pitch_word = 0x7967,
        .sample_rate = 29780,
        .loop_sectors = 880,
    }));
}

test "decodeStereoIma decodes 512-byte stereo block low-nibble-first with predictor clamp" {
    var tables: DecoderTables = .{
        .deltas = @splat(@splat(0)),
        .index_adj = .{ -1, -1, -1, -1, 2, 4, 6, 8, -1, -1, -1, -1, 2, 4, 6, 8 },
    };
    tables.deltas[0][1] = 100;
    tables.deltas[0][2] = 250;
    tables.deltas[0][8] = -50;
    tables.deltas[0][9] = -120;

    var block: [stereo_block_bytes]u8 = @splat(0);
    block[0] = 0x21; // L: low=1 (+100), high=2 (+250 -> 350)
    block[256] = 0x98; // R: low=8 (-50), high=9 (-120 -> -170)

    const pcm = try decodeStereoIma(std.testing.allocator, &tables, &block);
    defer std.testing.allocator.free(pcm);
    try std.testing.expectEqual(@as(usize, 512 * 4), pcm.len);
    try std.testing.expectEqual(@as(i16, 100), std.mem.readInt(i16, pcm[0..2], .little));
    try std.testing.expectEqual(@as(i16, -50), std.mem.readInt(i16, pcm[2..4], .little));
    try std.testing.expectEqual(@as(i16, 350), std.mem.readInt(i16, pcm[4..6], .little));
    try std.testing.expectEqual(@as(i16, -170), std.mem.readInt(i16, pcm[6..8], .little));
}
