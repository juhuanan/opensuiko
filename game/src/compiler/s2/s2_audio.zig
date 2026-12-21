//! Suikoden II audio extractor & inventory:
//! - `CDROM/BGM.XA`: 8 interleaved Form-2 stereo 37.8 kHz 4-bit CD-XA ADPCM
//!   channels (`file = 1, ch = 0..7`), decoded via `defeat.decodeXaChannel` ->
//!   16-bit stereo WAVs.
//! - `CDROM/*/*.VAB` (44 files): `[4-byte bank tag][pBAV v7]` single-file VAB
//!   banks (19 of which chain a second 74,224 B `pBAV` bank right after
//!   `4 + fsize`), with every VAG sample decoded via `audio.decodeAdpcm`.
//! - `CDROM/*/*.SDD` / `*.TKD` (180 files): Konami KCET `TSDB`/`KDT2` sequence
//!   containers (`[optional 4B tag][KCET][kcet_size][TSDB][tsdb_size][n_seq]`)
//!   optionally followed by a trailing `pBAV` v7 instrument sample bank.

const std = @import("std");
const audio = @import("compiler_shared").audio;
const catalog = @import("compiler_shared").catalog;
const defeat = @import("compiler_shared").defeat;
const disc = @import("compiler_shared").disc;
const zon_fmt = @import("compiler_shared").zon_fmt;

pub const Error = error{
    InvalidVabBank,
    InvalidKcetContainer,
};

pub const VabBankInfo = struct {
    offset: usize,
    version: u32,
    vab_id: u32,
    fsize: u32,
    programs: u16,
    tones: u16,
    vags: u16,
    vag_body_offset: usize,
    vag_body_bytes: usize,
};

pub const VabFileRecord = struct {
    path: []const u8,
    tag_hex: []const u8,
    banks: []const VabBankInfo,
    total_vags: usize,
};

pub const KcetFileRecord = struct {
    path: []const u8,
    kcet_offset: usize,
    kcet_size: u32,
    tsdb_size: u32,
    seq_count: u32,
    has_trailing_vab: bool,
    trailing_vags: u16,
};

pub const XaTrackRecord = struct {
    channel: u8,
    wav_file: []const u8,
    sectors: usize,
    pcm_bytes: usize,
    wav_sha256: []const u8,
};

pub const AudioManifest = struct {
    schema: []const u8 = "suikoden2-audio/1",
    origin: []const u8 = "s2-extracted-audio/1",
    vab_files: usize,
    vab_banks_total: usize,
    vab_vags_total: usize,
    kcet_files: usize,
    kcet_with_vab: usize,
    xa_tracks: []const XaTrackRecord,
    vabs: []const VabFileRecord,
    kcets: []const KcetFileRecord,
};

/// Parse one single-file Sony `pBAV` v7 bank starting at `off`.
pub fn parseSingleVab7(data: []const u8, off: usize) Error!VabBankInfo {
    if (off + 32 > data.len or !std.mem.eql(u8, data[off..][0..4], "pBAV")) {
        return error.InvalidVabBank;
    }
    const ver = std.mem.readInt(u32, data[off + 4 ..][0..4], .little);
    const vid = std.mem.readInt(u32, data[off + 8 ..][0..4], .little);
    const fsize = std.mem.readInt(u32, data[off + 12 ..][0..4], .little);
    const ps = std.mem.readInt(u16, data[off + 18 ..][0..2], .little);
    const ts = std.mem.readInt(u16, data[off + 20 ..][0..2], .little);
    const vs = std.mem.readInt(u16, data[off + 22 ..][0..2], .little);
    if (ver != 7 or vs > 254) return error.InvalidVabBank;

    const size_tbl_off = off + 32 + 2048 + @as(usize, ps) * 512;
    const vb_off = size_tbl_off + 512;
    if (vb_off > data.len) return error.InvalidVabBank;

    var vb_sum: usize = 0;
    for (1..@as(usize, vs) + 1) |vi| {
        const units: usize = std.mem.readInt(u16, data[size_tbl_off + vi * 2 ..][0..2], .little);
        vb_sum += units * 8;
    }
    // Some trailing KCET pBAV banks round the final VAG table entry up by 8 bytes.
    if (vb_off + vb_sum > data.len + 16) return error.InvalidVabBank;
    const effective_vb_bytes = @min(vb_sum, data.len - vb_off);

    return .{
        .offset = off,
        .version = ver,
        .vab_id = vid,
        .fsize = fsize,
        .programs = ps,
        .tones = ts,
        .vags = vs,
        .vag_body_offset = vb_off,
        .vag_body_bytes = effective_vb_bytes,
    };
}

/// Parse all chained `pBAV` v7 banks in a Suikoden II `.VAB` file
/// (`[4-byte bank tag][pBAV v7][optional second pBAV v7]`).
pub fn parseVabChain(allocator: std.mem.Allocator, data: []const u8) ![]VabBankInfo {
    var out: std.ArrayList(VabBankInfo) = .empty;
    errdefer out.deinit(allocator);
    var cur: usize = if (data.len >= 8 and std.mem.eql(u8, data[4..8], "pBAV"))
        4
    else if (data.len >= 4 and std.mem.eql(u8, data[0..4], "pBAV"))
        0
    else
        return error.InvalidVabBank;

    while (cur + 32 <= data.len and std.mem.eql(u8, data[cur..][0..4], "pBAV")) {
        const bank = try parseSingleVab7(data, cur);
        try out.append(allocator, bank);
        if (bank.fsize == 0) break;
        const next_off = cur + @as(usize, bank.fsize);
        if (next_off <= cur or next_off >= data.len) break;
        cur = next_off;
    }
    if (out.items.len == 0) return error.InvalidVabBank;
    return out.toOwnedSlice(allocator);
}

/// Parse a Konami KCET `.SDD` / `.TKD` container and detect any trailing
/// `pBAV` v7 instrument bank.
pub fn parseKcet(path: []const u8, data: []const u8) Error!KcetFileRecord {
    const base: usize = if (data.len >= 24 and std.mem.eql(u8, data[4..8], "KCET"))
        4
    else if (data.len >= 20 and std.mem.eql(u8, data[0..4], "KCET"))
        0
    else
        return error.InvalidKcetContainer;

    const kcet_size = std.mem.readInt(u32, data[base + 4 ..][0..4], .little);
    if (!std.mem.eql(u8, data[base + 8 ..][0..4], "TSDB")) return error.InvalidKcetContainer;
    const tsdb_size = std.mem.readInt(u32, data[base + 12 ..][0..4], .little);
    const seq_count = std.mem.readInt(u32, data[base + 16 ..][0..4], .little);

    const tail_off = base + 8 + @as(usize, kcet_size);
    var has_vab = false;
    var trailing_vags: u16 = 0;
    if (tail_off + 32 <= data.len and std.mem.eql(u8, data[tail_off..][0..4], "pBAV")) {
        const bank = try parseSingleVab7(data, tail_off);
        has_vab = true;
        trailing_vags = bank.vags;
    }
    return .{
        .path = path,
        .kcet_offset = base,
        .kcet_size = kcet_size,
        .tsdb_size = tsdb_size,
        .seq_count = seq_count,
        .has_trailing_vab = has_vab,
        .trailing_vags = trailing_vags,
    };
}

/// Decode one VAG sample (1-based `vag_index`) from a parsed `pBAV` v7 bank
/// into a mono 16-bit PCM WAV using `audio.decodeAdpcm`.
pub fn decodeVagToWav(allocator: std.mem.Allocator, data: []const u8, bank: VabBankInfo, vag_index: usize, rate: u32) ![]u8 {
    if (vag_index == 0 or vag_index > bank.vags) return error.InvalidVabBank;
    const size_tbl_off = bank.offset + 32 + 2048 + @as(usize, bank.programs) * 512;
    var rel_off: usize = 0;
    for (1..vag_index) |vi| {
        rel_off += @as(usize, std.mem.readInt(u16, data[size_tbl_off + vi * 2 ..][0..2], .little)) * 8;
    }
    const len_bytes = @as(usize, std.mem.readInt(u16, data[size_tbl_off + vag_index * 2 ..][0..2], .little)) * 8;
    const start = bank.vag_body_offset + rel_off;
    if (start + len_bytes > data.len) return error.InvalidVabBank;

    const pcm_samples = try audio.decodeAdpcm(allocator, data[start .. start + len_bytes]);
    defer allocator.free(pcm_samples);
    var wav: std.ArrayList(u8) = .empty;
    errdefer wav.deinit(allocator);
    try audio.writeWavChannels(allocator, &wav, rate, 1, std.mem.sliceAsBytes(pcm_samples));
    return wav.toOwnedSlice(allocator);
}

/// Decode one VAG sample (1-based `vag_id_1based`) from a parsed `pBAV` v7 bank,
/// 2x linear-upsample from 22050 Hz mono -> 44100 Hz stereo 16-bit PCM WAV
/// (exact wire format required by `audio_route.SoundCue.matches()`).
pub fn decodeVagToStereo44kWav(
    allocator: std.mem.Allocator,
    data: []const u8,
    bank: VabBankInfo,
    vag_id_1based: u16,
    max_seconds: u32,
) ![]u8 {
    if (vag_id_1based == 0 or vag_id_1based > bank.vags) return error.InvalidVabBank;
    const vag_index: usize = vag_id_1based;
    const size_tbl_off = bank.offset + 32 + 2048 + @as(usize, bank.programs) * 512;
    if (size_tbl_off + vag_index * 2 + 2 > data.len) return error.InvalidVabBank;
    var rel_off: usize = 0;
    for (1..vag_index) |vi| {
        rel_off += @as(usize, std.mem.readInt(u16, data[size_tbl_off + vi * 2 ..][0..2], .little)) * 8;
    }
    const len_bytes = @as(usize, std.mem.readInt(u16, data[size_tbl_off + vag_index * 2 ..][0..2], .little)) * 8;
    const start = bank.vag_body_offset + rel_off;
    const end = @min(data.len, start + len_bytes);
    if (start > data.len) return error.InvalidVabBank;

    const mono = if (end > start) try audio.decodeAdpcm(allocator, data[start..end]) else try allocator.alloc(i16, 0);
    defer allocator.free(mono);

    const max_frames: usize = @as(usize, @max(max_seconds, 1)) * 44100;
    var stereo: std.ArrayList(i16) = .empty;
    defer stereo.deinit(allocator);

    if (mono.len == 0) {
        try stereo.append(allocator, 0);
        try stereo.append(allocator, 0);
    } else {
        var frames: usize = 0;
        for (mono, 0..) |s0, i| {
            if (frames >= max_frames) break;
            try stereo.append(allocator, s0);
            try stereo.append(allocator, s0);
            frames += 1;
            if (frames >= max_frames) break;
            const s1 = if (i + 1 < mono.len) mono[i + 1] else s0;
            const mid: i16 = @intCast(@divTrunc(@as(i32, s0) + @as(i32, s1), 2));
            try stereo.append(allocator, mid);
            try stereo.append(allocator, mid);
            frames += 1;
        }
    }

    var wav: std.ArrayList(u8) = .empty;
    errdefer wav.deinit(allocator);
    try audio.writeWav(allocator, &wav, 44100, std.mem.sliceAsBytes(stereo.items));
    return wav.toOwnedSlice(allocator);
}

/// Decode all 8 interleaved stereo 37.8 kHz CD-XA channels from `CDROM/BGM.XA`
/// (up to `max_raw_sectors` sectors) into 16-bit stereo 37800 Hz WAV buffers.
pub fn decodeBgmXaChannels(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    bgm_entry: catalog.CatalogEntry,
    max_raw_sectors: u32,
) ![8][]u8 {
    if (!image.geometry.isRaw2352()) return error.UnsupportedDiscGeometry;
    const total_sectors: u32 = @intCast(bgm_entry.size / 2048);
    const read_sectors = @min(total_sectors, max_raw_sectors);
    if (read_sectors == 0) return error.IncompleteXaSource;

    const raw = try image.extractRawSectors(io, allocator, bgm_entry.lba, read_sectors);
    defer allocator.free(raw);

    var decoders: [8]defeat.XaDecoder = @splat(.{});
    var pcm_bufs: [8]std.ArrayList(u8) = @splat(.empty);
    defer for (&pcm_bufs) |*buf| buf.deinit(allocator);

    for (0..read_sectors) |sec_idx| {
        const sec = raw[sec_idx * disc.raw_sector_bytes ..][0..disc.raw_sector_bytes];
        const fil = sec[16];
        const ch = sec[17];
        const submode = sec[18];
        if (fil != 1 or ch >= 8 or (submode & 0x04) == 0) continue;
        const decoded = try decoders[ch].decodeSector(allocator, sec[24 .. 24 + 2324]);
        defer allocator.free(decoded.left);
        defer allocator.free(decoded.right);
        for (decoded.left, decoded.right) |l, r| {
            var pair: [4]u8 = undefined;
            std.mem.writeInt(i16, pair[0..2], l, .little);
            std.mem.writeInt(i16, pair[2..4], r, .little);
            try pcm_bufs[ch].appendSlice(allocator, &pair);
        }
    }

    var out: [8][]u8 = undefined;
    var out_init: usize = 0;
    errdefer for (out[0..out_init]) |wav| allocator.free(wav);

    for (0..8) |ch| {
        if (pcm_bufs[ch].items.len == 0) {
            try pcm_bufs[ch].appendSlice(allocator, &[_]u8{ 0, 0, 0, 0 });
        }
        var wav: std.ArrayList(u8) = .empty;
        errdefer wav.deinit(allocator);
        try audio.writeWav(allocator, &wav, 37800, pcm_bufs[ch].items);
        out[ch] = try wav.toOwnedSlice(allocator);
        out_init += 1;
    }
    return out;
}

fn hex4Alloc(allocator: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const alphabet = "0123456789abcdef";
    const out = try allocator.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |b, i| {
        out[i * 2] = alphabet[b >> 4];
        out[i * 2 + 1] = alphabet[b & 0x0F];
    }
    return out;
}

fn entryPathLessThan(_: void, a: catalog.CatalogEntry, b: catalog.CatalogEntry) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

/// Inventory all 44 `.VAB` banks + all 180 `.SDD`/`.TKD` containers, decode a
/// representative VAG sample sanity-check, and (when `raw_image` is available)
/// extract all 8 stereo 37.8 kHz CD-XA tracks from `CDROM/BGM.XA` -> WAVs.
pub fn extractToDir(
    io: std.Io,
    arena: std.mem.Allocator,
    image: *disc.Image,
    raw_image: ?*disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir: std.Io.Dir,
    extract_xa_wavs: bool,
) !AudioManifest {
    var vab_entries: std.ArrayList(catalog.CatalogEntry) = .empty;
    var kcet_entries: std.ArrayList(catalog.CatalogEntry) = .empty;
    for (entries) |entry| {
        if (entry.dir) continue;
        if (std.mem.endsWith(u8, entry.path, ".VAB")) {
            try vab_entries.append(arena, entry);
        } else if (std.mem.endsWith(u8, entry.path, ".SDD") or std.mem.endsWith(u8, entry.path, ".TKD")) {
            try kcet_entries.append(arena, entry);
        }
    }
    std.mem.sort(catalog.CatalogEntry, vab_entries.items, {}, entryPathLessThan);
    std.mem.sort(catalog.CatalogEntry, kcet_entries.items, {}, entryPathLessThan);

    const vabs = try arena.alloc(VabFileRecord, vab_entries.items.len);
    var vab_banks_total: usize = 0;
    var vab_vags_total: usize = 0;
    for (vab_entries.items, 0..) |entry, i| {
        const data = try image.extract(io, arena, entry.lba, entry.size);
        const banks = try parseVabChain(arena, data);
        var file_vags: usize = 0;
        for (banks) |b| file_vags += b.vags;
        vab_banks_total += banks.len;
        vab_vags_total += file_vags;
        vabs[i] = .{
            .path = entry.path,
            .tag_hex = try hex4Alloc(arena, data[0..@min(4, data.len)]),
            .banks = banks,
            .total_vags = file_vags,
        };
    }

    const kcets = try arena.alloc(KcetFileRecord, kcet_entries.items.len);
    var kcet_with_vab: usize = 0;
    for (kcet_entries.items, 0..) |entry, i| {
        const data = try image.extract(io, arena, entry.lba, entry.size);
        const rec = try parseKcet(entry.path, data);
        if (rec.has_trailing_vab) kcet_with_vab += 1;
        kcets[i] = rec;
    }

    var xa_tracks: std.ArrayList(XaTrackRecord) = .empty;
    if (extract_xa_wavs) {
        if (raw_image) |raw| {
            const bgm_entry = try catalog.findEntry(entries, "CDROM/BGM.XA");
            var xa_dir = try out_dir.createDirPathOpen(io, "xa", .{});
            defer xa_dir.close(io);
            for (0..8) |ch_usize| {
                const ch: u8 = @intCast(ch_usize);
                const decoded = try defeat.decodeXaChannel(io, arena, raw, .{
                    .lba = @intCast(bgm_entry.lba),
                    .source_bytes = bgm_entry.size,
                    .file_number = 1,
                    .channel = ch,
                });
                var wav: std.ArrayList(u8) = .empty;
                try audio.writeWav(arena, &wav, 37800, decoded.pcm);
                const wav_bytes = try wav.toOwnedSlice(arena);
                const wav_name = try std.fmt.allocPrint(arena, "bgm_ch{d}.wav", .{ch});
                try xa_dir.writeFile(io, .{ .sub_path = wav_name, .data = wav_bytes });
                try xa_tracks.append(arena, .{
                    .channel = ch,
                    .wav_file = try std.fmt.allocPrint(arena, "xa/{s}", .{wav_name}),
                    .sectors = decoded.selected.len,
                    .pcm_bytes = decoded.pcm.len,
                    .wav_sha256 = try arena.dupe(u8, &catalog.sha256Hex(wav_bytes)),
                });
            }
        }
    }

    const manifest = AudioManifest{
        .vab_files = vabs.len,
        .vab_banks_total = vab_banks_total,
        .vab_vags_total = vab_vags_total,
        .kcet_files = kcets.len,
        .kcet_with_vab = kcet_with_vab,
        .xa_tracks = try xa_tracks.toOwnedSlice(arena),
        .vabs = vabs,
        .kcets = kcets,
    };

    const zon_bytes = try zon_fmt.stringifyAlloc(arena, manifest);
    try out_dir.writeFile(io, .{ .sub_path = "audio.zon", .data = zon_bytes });
    return manifest;
}

test "parseVabChain handles chained pBAV v7 banks and decodes VAG to WAV" {
    const allocator = std.testing.allocator;
    // Build a minimal 4-byte-prefixed pBAV v7 bank with ps=1, vs=1, 16-byte silent ADPCM frame.
    const bank_len = 32 + 2048 + 512 + 512 + 16;
    const raw = try allocator.alloc(u8, 4 + bank_len);
    defer allocator.free(raw);
    @memset(raw, 0);
    @memcpy(raw[0..4], &[_]u8{ 0x12, 0x12, 0x12, 0x12 });
    @memcpy(raw[4..8], "pBAV");
    std.mem.writeInt(u32, raw[8..12], 7, .little);
    std.mem.writeInt(u32, raw[16..20], bank_len, .little);
    std.mem.writeInt(u16, raw[22..24], 1, .little); // ps
    std.mem.writeInt(u16, raw[26..28], 1, .little); // vs
    const size_tbl = 4 + 32 + 2048 + 512;
    std.mem.writeInt(u16, raw[size_tbl + 2 ..][0..2], 2, .little); // 2 * 8 = 16 bytes
    raw[size_tbl + 512 + 1] = 0x01; // end-of-sample ADPCM flag

    const banks = try parseVabChain(allocator, raw);
    defer allocator.free(banks);
    try std.testing.expectEqual(@as(usize, 1), banks.len);
    try std.testing.expectEqual(@as(u16, 1), banks[0].vags);
    try std.testing.expectEqual(@as(usize, 16), banks[0].vag_body_bytes);

    const wav = try decodeVagToWav(allocator, raw, banks[0], 1, 22050);
    defer allocator.free(wav);
    try std.testing.expectEqualStrings("RIFF", wav[0..4]);
    try std.testing.expectEqualStrings("WAVE", wav[8..12]);

    const sfx_wav = try decodeVagToStereo44kWav(allocator, raw, banks[0], 1, 3);
    defer allocator.free(sfx_wav);
    try std.testing.expectEqualStrings("RIFF", sfx_wav[0..4]);
    try std.testing.expectEqualStrings("WAVEfmt ", sfx_wav[8..16]);
    try std.testing.expectEqual(@as(u16, 2), std.mem.readInt(u16, sfx_wav[22..24], .little));
    try std.testing.expectEqual(@as(u32, 44100), std.mem.readInt(u32, sfx_wav[24..28], .little));
    const data_len = std.mem.readInt(u32, sfx_wav[40..44], .little);
    try std.testing.expectEqual(44 + data_len, sfx_wav.len);
    try std.testing.expect(data_len > 0 and data_len % 4 == 0);
}

test "parseKcet validates KCET/TSDB headers with and without 4-byte tag" {
    var sdd: [32]u8 = @splat(0);
    @memcpy(sdd[4..8], "KCET");
    std.mem.writeInt(u32, sdd[8..12], 20, .little);
    @memcpy(sdd[12..16], "TSDB");
    std.mem.writeInt(u32, sdd[16..20], 8, .little);
    std.mem.writeInt(u32, sdd[20..24], 3, .little);

    const rec = try parseKcet("CDROM/010_ARA/SEQ.SDD", &sdd);
    try std.testing.expectEqual(@as(usize, 4), rec.kcet_offset);
    try std.testing.expectEqual(@as(u32, 3), rec.seq_count);
    try std.testing.expect(!rec.has_trailing_vab);
}
