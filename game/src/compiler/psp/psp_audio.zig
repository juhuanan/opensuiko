//! Pure-Zig BGM (RIFF/WAVE ATRAC3+), SFX (`PPHD`/`PPVA` Sony 4-bit ADPCM -> WAV),
//! and movie (`PSMF0014` `.pmf`) extractor for PSP *Genso Suikoden I & II* (`ULJM-05086`).
//!
//! Container provenance (verified statically against `ULJM-05086` v2.00):
//! - BGM (`bgm1.bin` = 79 S1, `bgm.bin` = 148 S2, `bgmOmake.bin` = 163 Omake):
//!   2-byte `u16` track count followed by `count` 7-byte records:
//!   `u32_le offset_units` (* 256) + `u24_le padded_size_units` (* 256).
//!   Every offset begins with a valid `RIFF....WAVE` ATRAC3+ (`0xFFFE`) file.
//! - SFX (`seMenu.bin` = 1 bank / 3 VAGs, `se1.bin` = 46 banks / 303 VAGs,
//!   `se.bin` = 315 banks / 2,616 VAGs):
//!   `0x4000`-byte table of `(offset: u32, length: u32)` pairs (terminated by
//!   `0xFFFFFFFF` or `0`), alternating `PPHD` header blobs and Sony SPU ADPCM
//!   sample bodies. Inside `PPHD`, offset `+0x18` points to the `PPVA` chunk
//!   (`+0x14` = slot count, `+0x20 + i*16` = `{offset: u32, rate: u16, attr: u16, size: u32}`).
//! - Movies (`PSP_GAME/USRDIR/bin/movie/*.pmf`, 17 files): standard `PSMF0014` streams.
const std = @import("std");
const audio = @import("compiler_shared").audio;
const avi_frames = @import("compiler_shared").avi_frames;
const disc = @import("compiler_shared").disc;
const psp_iso = @import("psp_iso.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const BgmBank = enum {
    s1,
    s2,
    omake,
    all,
};

pub const SfxBank = enum {
    menu,
    s1,
    s1_menu,
    s2,
    all,
};

pub const BgmEntry = struct {
    index: u16,
    offset: u64,
    padded_size: u32,
};

pub const ExportedBgm = struct {
    bank: []const u8,
    index: u16,
    offset: u64,
    bytes: u32,
    file: []const u8,
    sha256: [64]u8,
    wav_file: ?[]const u8 = null,
};

pub const ExportedSfx = struct {
    bank: []const u8,
    subbank: u16,
    slot: u16,
    sample_rate: u16,
    adpcm_bytes: u32,
    frames: u32,
    peak_abs: u16,
    file: []const u8,
    wav_sha256: [64]u8,
};

pub const ExportedMovie = struct {
    name: []const u8,
    bytes: u64,
    stream_offset: u32,
    stream_size: u32,
    file: []const u8,
    sha256: [64]u8,
    sjv_file: ?[]const u8 = null,
    sjv_frames: u32 = 0,
    sjv_sha256: ?[64]u8 = null,
};

pub const BgmOptions = struct {
    transcode_wav: bool = false,
};

pub const MovieOptions = struct {
    decode_frames: bool = false,
    movie_filter: ?[]const u8 = null,
    fps: u16 = 15,
};

pub const BgmSummary = struct {
    tracks_written: usize,
    total_bytes: u64,
};

pub const SfxSummary = struct {
    banks_processed: usize,
    wavs_written: usize,
};

pub const MovieSummary = struct {
    movies_written: usize,
    total_bytes: u64,
};

pub const PphdVag = struct {
    slot: u16,
    offset: u32,
    sample_rate: u16,
    attr: u16,
    size: u32,
};

pub fn parseBgmTable(allocator: std.mem.Allocator, hdr: []const u8, file_size: u64) ![]BgmEntry {
    if (hdr.len < 2) return error.InvalidBgmHeader;
    const count = std.mem.readInt(u16, hdr[0..2], .little);
    const needed = 2 + @as(usize, count) * 7;
    if (hdr.len < needed) return error.InvalidBgmTable;
    const out = try allocator.alloc(BgmEntry, count);
    errdefer allocator.free(out);
    for (0..count) |i| {
        const rec = hdr[2 + i * 7 ..][0..7];
        const off_units = std.mem.readInt(u32, rec[0..4], .little);
        const sz_units: u32 = @as(u32, rec[4]) | (@as(u32, rec[5]) << 8) | (@as(u32, rec[6]) << 16);
        const off: u64 = @as(u64, off_units) * 256;
        const pad_sz: u32 = sz_units * 256;
        if (off + pad_sz > file_size) return error.BgmTrackOutOfBounds;
        out[i] = .{ .index = @intCast(i), .offset = off, .padded_size = pad_sz };
    }
    return out;
}

pub fn parsePphdVags(allocator: std.mem.Allocator, hd: []const u8, bd_len: usize) ![]PphdVag {
    if (hd.len < 0x20 or !std.mem.eql(u8, hd[0..4], "PPHD")) return error.InvalidPphdMagic;
    const va_off = std.mem.readInt(u32, hd[24..28], .little);
    if (va_off == 0xFFFF_FFFF) return try allocator.alloc(PphdVag, 0);
    if (va_off + 32 > hd.len or !std.mem.eql(u8, hd[va_off .. va_off + 4], "PPVA")) return error.InvalidPpvaChunk;
    const va_size = std.mem.readInt(u32, hd[va_off + 4 ..][0..4], .little);
    const stride = std.mem.readInt(u32, hd[va_off + 8 ..][0..4], .little);
    const slot_count = std.mem.readInt(u32, hd[va_off + 20 ..][0..4], .little);
    if (stride != 16) return error.UnsupportedPpvaStride;
    const va_end = @min(hd.len, @as(usize, va_off) + @as(usize, va_size));

    var out: std.ArrayList(PphdVag) = .empty;
    errdefer out.deinit(allocator);
    for (0..slot_count) |i| {
        const eo = @as(usize, va_off) + 32 + i * 16;
        if (eo + 16 > va_end) break;
        const vo = std.mem.readInt(u32, hd[eo..][0..4], .little);
        const sr = std.mem.readInt(u16, hd[eo + 4 ..][0..2], .little);
        const attr = std.mem.readInt(u16, hd[eo + 6 ..][0..2], .little);
        const vsz = std.mem.readInt(u32, hd[eo + 8 ..][0..4], .little);
        if (vo == 0xFFFF_FFFF or vsz == 0 or vsz == 0xFFFF_FFFF) continue;
        if (@as(usize, vo) + @as(usize, vsz) > bd_len) return error.PpvaSampleOutOfBounds;
        try out.append(allocator, .{
            .slot = @intCast(i),
            .offset = vo,
            .sample_rate = if (sr == 0) 44100 else sr,
            .attr = attr,
            .size = vsz,
        });
    }
    return try out.toOwnedSlice(allocator);
}

fn readSliceFromIsoFile(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entry: psp_iso.IsoEntry,
    rel_offset: u64,
    byte_len: usize,
) ![]u8 {
    if (rel_offset + byte_len > entry.size) return error.IsoSliceOutOfBounds;
    const abs_off = entry.lba * disc.logical_payload_bytes + rel_offset;
    const start_lba = abs_off / disc.logical_payload_bytes;
    const skip: usize = @intCast(abs_off % disc.logical_payload_bytes);
    const raw = try image.extract(io, allocator, start_lba, skip + byte_len);
    defer allocator.free(raw);
    return try allocator.dupe(u8, raw[skip .. skip + byte_len]);
}

pub fn verifyBgmFile(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, path: []const u8) !usize {
    const entry = iso.find(path) orelse return error.IsoFileNotFound;
    const hdr = try readSliceFromIsoFile(io, allocator, &iso.image, entry, 0, @intCast(@min(entry.size, 2048)));
    defer allocator.free(hdr);
    const tracks = try parseBgmTable(allocator, hdr, entry.size);
    defer allocator.free(tracks);
    for (tracks) |tr| {
        const probe = try readSliceFromIsoFile(io, allocator, &iso.image, entry, tr.offset, 12);
        defer allocator.free(probe);
        if (!std.mem.eql(u8, probe[0..4], "RIFF") or !std.mem.eql(u8, probe[8..12], "WAVE")) {
            return error.InvalidBgmRiffHeader;
        }
        const riff_len = std.mem.readInt(u32, probe[4..8], .little) + 8;
        if (riff_len > tr.padded_size) return error.BgmRiffExceedsSlot;
    }
    return tracks.len;
}

pub fn verifySfxFile(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, path: []const u8) !struct { banks: usize, vags: usize } {
    const entry = iso.find(path) orelse return error.IsoFileNotFound;
    const tbl_len: usize = @intCast(@min(entry.size, 0x4000));
    const tbl = try readSliceFromIsoFile(io, allocator, &iso.image, entry, 0, tbl_len);
    defer allocator.free(tbl);

    var banks: usize = 0;
    var vags: usize = 0;
    var i: usize = 0;
    while (i + 16 <= tbl.len) : (i += 16) {
        const ho = std.mem.readInt(u32, tbl[i..][0..4], .little);
        const hl = std.mem.readInt(u32, tbl[i + 4 ..][0..4], .little);
        const bo = std.mem.readInt(u32, tbl[i + 8 ..][0..4], .little);
        const bl = std.mem.readInt(u32, tbl[i + 12 ..][0..4], .little);
        if (ho == 0xFFFF_FFFF or (ho == 0 and hl == 0)) break;
        if (bo == 0xFFFF_FFFF) break;
        const hd = try readSliceFromIsoFile(io, allocator, &iso.image, entry, ho, hl);
        defer allocator.free(hd);
        const parsed = try parsePphdVags(allocator, hd, bl);
        defer allocator.free(parsed);
        banks += 1;
        vags += parsed.len;
    }
    return .{ .banks = banks, .vags = vags };
}

pub fn exportBgm(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, bank: BgmBank, out_dir: []const u8) !BgmSummary {
    return exportBgmWithOptions(io, allocator, iso, bank, out_dir, .{});
}

pub fn exportBgmWithOptions(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    bank: BgmBank,
    out_dir: []const u8,
    opts: BgmOptions,
) !BgmSummary {
    const specs = [_]struct { kind: BgmBank, label: []const u8, path: []const u8 }{
        .{ .kind = .s1, .label = "bgm1", .path = "PSP_GAME/USRDIR/bin/sound/bgm1.bin" },
        .{ .kind = .s2, .label = "bgm2", .path = "PSP_GAME/USRDIR/bin/sound/bgm.bin" },
        .{ .kind = .omake, .label = "omake", .path = "PSP_GAME/USRDIR/bin/sound/bgmOmake.bin" },
    };

    const cwd = std.Io.Dir.cwd();
    var manifest: std.ArrayList(ExportedBgm) = .empty;
    defer {
        for (manifest.items) |m| {
            allocator.free(m.file);
            if (m.wav_file) |wf| allocator.free(wf);
        }
        manifest.deinit(allocator);
    }
    var total_bytes: u64 = 0;

    for (specs) |spec| {
        if (bank != .all and bank != spec.kind) continue;
        const entry = iso.find(spec.path) orelse return error.IsoFileNotFound;
        const sub = try std.fmt.allocPrint(allocator, "{s}/bgm/{s}", .{ out_dir, spec.label });
        defer allocator.free(sub);
        try cwd.createDirPath(io, sub);

        var sub_dir = if (opts.transcode_wav) try cwd.openDir(io, sub, .{}) else null;
        defer if (sub_dir) |*d| d.close(io);

        const hdr = try readSliceFromIsoFile(io, allocator, &iso.image, entry, 0, @intCast(@min(entry.size, 2048)));
        defer allocator.free(hdr);
        const tracks = try parseBgmTable(allocator, hdr, entry.size);
        defer allocator.free(tracks);

        for (tracks) |tr| {
            const probe = try readSliceFromIsoFile(io, allocator, &iso.image, entry, tr.offset, 12);
            defer allocator.free(probe);
            if (!std.mem.eql(u8, probe[0..4], "RIFF") or !std.mem.eql(u8, probe[8..12], "WAVE")) {
                return error.InvalidBgmRiffHeader;
            }
            const exact_len: usize = std.mem.readInt(u32, probe[4..8], .little) + 8;
            if (exact_len > tr.padded_size) return error.BgmRiffExceedsSlot;

            const data = try readSliceFromIsoFile(io, allocator, &iso.image, entry, tr.offset, exact_len);
            defer allocator.free(data);

            const base_name = try std.fmt.allocPrint(allocator, "track_{d:0>3}", .{tr.index});
            defer allocator.free(base_name);
            const rel = try std.fmt.allocPrint(allocator, "bgm/{s}/{s}.at3", .{ spec.label, base_name });
            const full = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel });
            defer allocator.free(full);
            try cwd.writeFile(io, .{ .sub_path = full, .data = data });

            var wav_rel: ?[]const u8 = null;
            if (opts.transcode_wav) {
                const in_at3 = try std.fmt.allocPrint(allocator, "{s}.at3", .{base_name});
                defer allocator.free(in_at3);
                const out_wav = try std.fmt.allocPrint(allocator, "{s}.wav", .{base_name});
                defer allocator.free(out_wav);
                try avi_frames.runFfmpeg(allocator, io, sub_dir.?, &.{
                    "ffmpeg",
                    "-y",
                    "-loglevel",
                    "error",
                    "-i",
                    in_at3,
                    "-ar",
                    "44100",
                    "-ac",
                    "2",
                    "-acodec",
                    "pcm_s16le",
                    out_wav,
                });
                wav_rel = try std.fmt.allocPrint(allocator, "bgm/{s}/{s}.wav", .{ spec.label, base_name });
            }

            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
            total_bytes += data.len;
            try manifest.append(allocator, .{
                .bank = spec.label,
                .index = tr.index,
                .offset = tr.offset,
                .bytes = @intCast(data.len),
                .file = rel,
                .sha256 = std.fmt.bytesToHex(digest, .lower),
                .wav_file = wav_rel,
            });
        }
    }

    const mpath = try std.fmt.allocPrint(allocator, "{s}/bgm/manifest.zon", .{out_dir});
    defer allocator.free(mpath);
    const mbytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-bgm/1",
        .format = "riff-wave-atrac3plus",
        .tracks = manifest.items,
    });
    defer allocator.free(mbytes);
    try cwd.writeFile(io, .{ .sub_path = mpath, .data = mbytes });

    return .{ .tracks_written = manifest.items.len, .total_bytes = total_bytes };
}

pub fn exportSfx(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, bank: SfxBank, out_dir: []const u8) !SfxSummary {
    const specs = [_]struct { kind: SfxBank, label: []const u8, path: []const u8 }{
        .{ .kind = .menu, .label = "menu", .path = "PSP_GAME/USRDIR/bin/sound/seMenu.bin" },
        .{ .kind = .s1, .label = "se1", .path = "PSP_GAME/USRDIR/bin/sound/se1.bin" },
        .{ .kind = .s2, .label = "se2", .path = "PSP_GAME/USRDIR/bin/sound/se.bin" },
    };

    const cwd = std.Io.Dir.cwd();
    var manifest: std.ArrayList(ExportedSfx) = .empty;
    defer {
        for (manifest.items) |m| allocator.free(m.file);
        manifest.deinit(allocator);
    }
    var banks_processed: usize = 0;

    for (specs) |spec| {
        const wanted = switch (bank) {
            .all => true,
            .s1_menu => spec.kind == .menu or spec.kind == .s1,
            else => bank == spec.kind,
        };
        if (!wanted) continue;
        const entry = iso.find(spec.path) orelse return error.IsoFileNotFound;
        const sub = try std.fmt.allocPrint(allocator, "{s}/sfx/{s}", .{ out_dir, spec.label });
        defer allocator.free(sub);
        try cwd.createDirPath(io, sub);

        const tbl_len: usize = @intCast(@min(entry.size, 0x4000));
        const tbl = try readSliceFromIsoFile(io, allocator, &iso.image, entry, 0, tbl_len);
        defer allocator.free(tbl);

        var subbank_idx: u16 = 0;
        var i: usize = 0;
        while (i + 16 <= tbl.len) : (i += 16) {
            const ho = std.mem.readInt(u32, tbl[i..][0..4], .little);
            const hl = std.mem.readInt(u32, tbl[i + 4 ..][0..4], .little);
            const bo = std.mem.readInt(u32, tbl[i + 8 ..][0..4], .little);
            const bl = std.mem.readInt(u32, tbl[i + 12 ..][0..4], .little);
            if (ho == 0xFFFF_FFFF or (ho == 0 and hl == 0)) break;
            if (bo == 0xFFFF_FFFF) break;

            const hd = try readSliceFromIsoFile(io, allocator, &iso.image, entry, ho, hl);
            defer allocator.free(hd);
            const bd = try readSliceFromIsoFile(io, allocator, &iso.image, entry, bo, bl);
            defer allocator.free(bd);

            const vags = try parsePphdVags(allocator, hd, bd.len);
            defer allocator.free(vags);

            for (vags) |v| {
                const raw_adpcm = bd[v.offset .. v.offset + v.size];
                const samples = try audio.decodeAdpcm(allocator, raw_adpcm);
                defer allocator.free(samples);
                if (samples.len == 0) continue;

                var peak: u16 = 0;
                const pcm = try allocator.alloc(u8, samples.len * 2);
                defer allocator.free(pcm);
                for (samples, 0..) |s, si| {
                    const mag: u16 = if (s == std.math.minInt(i16)) 32768 else @intCast(@abs(s));
                    if (mag > peak) peak = mag;
                    std.mem.writeInt(i16, pcm[si * 2 ..][0..2], s, .little);
                }

                var wav: std.ArrayList(u8) = .empty;
                defer wav.deinit(allocator);
                try audio.writeWavChannels(allocator, &wav, v.sample_rate, 1, pcm);

                const rel = try std.fmt.allocPrint(allocator, "sfx/{s}/bank_{d:0>3}_slot_{d:0>2}.wav", .{ spec.label, subbank_idx, v.slot });
                const full = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel });
                defer allocator.free(full);
                try cwd.writeFile(io, .{ .sub_path = full, .data = wav.items });

                var digest: [32]u8 = undefined;
                std.crypto.hash.sha2.Sha256.hash(wav.items, &digest, .{});
                try manifest.append(allocator, .{
                    .bank = spec.label,
                    .subbank = subbank_idx,
                    .slot = v.slot,
                    .sample_rate = v.sample_rate,
                    .adpcm_bytes = v.size,
                    .frames = @intCast(samples.len),
                    .peak_abs = peak,
                    .file = rel,
                    .wav_sha256 = std.fmt.bytesToHex(digest, .lower),
                });
            }
            subbank_idx += 1;
            banks_processed += 1;
        }
    }

    const mpath = try std.fmt.allocPrint(allocator, "{s}/sfx/manifest.zon", .{out_dir});
    defer allocator.free(mpath);
    const mbytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-sfx/1",
        .codec = "pphd-sony-spu-adpcm",
        .wavs = manifest.items,
    });
    defer allocator.free(mbytes);
    try cwd.writeFile(io, .{ .sub_path = mpath, .data = mbytes });

    return .{ .banks_processed = banks_processed, .wavs_written = manifest.items.len };
}

pub fn verifyMovies(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso) !usize {
    var count: usize = 0;
    for (iso.entries) |entry| {
        if (!std.mem.startsWith(u8, entry.path, "PSP_GAME/USRDIR/bin/movie/") or !std.mem.endsWith(u8, entry.path, ".pmf")) continue;
        const hdr = try readSliceFromIsoFile(io, allocator, &iso.image, entry, 0, 16);
        defer allocator.free(hdr);
        if (!std.mem.eql(u8, hdr[0..4], "PSMF")) return error.InvalidPsmfMagic;
        count += 1;
    }
    return count;
}

pub fn exportMovies(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, out_dir: []const u8) !MovieSummary {
    return exportMoviesWithOptions(io, allocator, iso, out_dir, .{});
}

pub fn exportMoviesWithOptions(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_dir: []const u8,
    opts: MovieOptions,
) !MovieSummary {
    const cwd = std.Io.Dir.cwd();
    const sub = try std.fmt.allocPrint(allocator, "{s}/movies", .{out_dir});
    defer allocator.free(sub);
    try cwd.createDirPath(io, sub);

    var movies_dir = if (opts.decode_frames) try cwd.openDir(io, sub, .{ .iterate = true }) else null;
    defer if (movies_dir) |*d| d.close(io);

    var manifest: std.ArrayList(ExportedMovie) = .empty;
    defer {
        for (manifest.items) |m| {
            allocator.free(m.file);
            if (m.sjv_file) |sf| allocator.free(sf);
        }
        manifest.deinit(allocator);
    }
    var total_bytes: u64 = 0;

    for (iso.entries) |entry| {
        if (!std.mem.startsWith(u8, entry.path, "PSP_GAME/USRDIR/bin/movie/") or !std.mem.endsWith(u8, entry.path, ".pmf")) continue;
        const name = entry.path["PSP_GAME/USRDIR/bin/movie/".len..];
        if (opts.movie_filter) |want| {
            if (!std.mem.eql(u8, name, want)) continue;
        }
        const data = try iso.image.extract(io, allocator, entry.lba, entry.size);
        defer allocator.free(data);
        if (data.len < 16 or !std.mem.eql(u8, data[0..4], "PSMF")) return error.InvalidPsmfMagic;

        const stream_off = std.mem.readInt(u32, data[8..12], .big);
        const stream_sz = std.mem.readInt(u32, data[12..16], .big);
        const rel = try std.fmt.allocPrint(allocator, "movies/{s}", .{name});
        const full = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel });
        defer allocator.free(full);
        try cwd.writeFile(io, .{ .sub_path = full, .data = data });

        var sjv_rel: ?[]const u8 = null;
        var sjv_frames: u32 = 0;
        var sjv_sha: ?[64]u8 = null;
        if (opts.decode_frames) {
            const stem = name[0 .. name.len - 4];
            const tmp_name = try std.fmt.allocPrint(allocator, ".tmp_{s}", .{stem});
            defer allocator.free(tmp_name);
            movies_dir.?.deleteTree(io, tmp_name) catch {};
            try movies_dir.?.createDir(io, tmp_name, .default_dir);
            defer movies_dir.?.deleteTree(io, tmp_name) catch {};
            var scratch = try movies_dir.?.openDir(io, tmp_name, .{ .iterate = true });
            defer scratch.close(io);

            const pmf_rel_up = try std.fmt.allocPrint(allocator, "../{s}", .{name});
            defer allocator.free(pmf_rel_up);
            const vf_arg = try std.fmt.allocPrint(allocator, "fps={d},scale=480:272:flags=bilinear", .{opts.fps});
            defer allocator.free(vf_arg);

            try avi_frames.runFfmpeg(allocator, io, scratch, &.{
                "ffmpeg",
                "-y",
                "-loglevel",
                "error",
                "-i",
                pmf_rel_up,
                "-an",
                "-vf",
                vf_arg,
                "%04d.png",
            });

            var iter = scratch.iterate();
            var frame_cnt: u32 = 0;
            while (try iter.next(io)) |fe| {
                if (std.mem.endsWith(u8, fe.name, ".png")) frame_cnt += 1;
            }
            if (frame_cnt > 0) {
                const sjv_name = try std.fmt.allocPrint(allocator, "{s}.sjv", .{stem});
                defer allocator.free(sjv_name);
                sjv_sha = try avi_frames.writeSjv(io, allocator, scratch, movies_dir.?, sjv_name, 480, 272, opts.fps, frame_cnt);
                sjv_frames = frame_cnt;
                sjv_rel = try std.fmt.allocPrint(allocator, "movies/{s}.sjv", .{stem});
            }
        }

        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
        total_bytes += data.len;
        try manifest.append(allocator, .{
            .name = name,
            .bytes = data.len,
            .stream_offset = stream_off,
            .stream_size = stream_sz,
            .file = rel,
            .sha256 = std.fmt.bytesToHex(digest, .lower),
            .sjv_file = sjv_rel,
            .sjv_frames = sjv_frames,
            .sjv_sha256 = sjv_sha,
        });
    }

    const mpath = try std.fmt.allocPrint(allocator, "{s}/movies/manifest.zon", .{out_dir});
    defer allocator.free(mpath);
    const mbytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-movies/1",
        .container = "psmf0014",
        .movies = manifest.items,
    });
    defer allocator.free(mbytes);
    try cwd.writeFile(io, .{ .sub_path = mpath, .data = mbytes });

    return .{ .movies_written = manifest.items.len, .total_bytes = total_bytes };
}

test "parseBgmTable decodes 7-byte offset and size units" {
    const allocator = std.testing.allocator;
    // count = 2: [0] off=0x08 (*256 = 0x800), pad=0x630 (*256 = 0x63000)
    //            [1] off=0x638 (*256 = 0x63800), pad=0x6A8 (*256 = 0x6A800)
    const hdr = [_]u8{
        0x02, 0x00,
        0x08, 0x00,
        0x00, 0x00,
        0x30, 0x06,
        0x00, 0x38,
        0x06, 0x00,
        0x00, 0xA8,
        0x06, 0x00,
    };
    const entries = try parseBgmTable(allocator, &hdr, 0x0010_0000);
    defer allocator.free(entries);
    try std.testing.expectEqual(@as(usize, 2), entries.len);
    try std.testing.expectEqual(@as(u64, 0x800), entries[0].offset);
    try std.testing.expectEqual(@as(u32, 0x63000), entries[0].padded_size);
    try std.testing.expectEqual(@as(u64, 0x63800), entries[1].offset);
    try std.testing.expectEqual(@as(u32, 0x6A800), entries[1].padded_size);
}

test "parsePphdVags extracts valid slots and skips empty sentinels" {
    const allocator = std.testing.allocator;
    var hd: [0x80]u8 = @splat(0xFF);
    hd[0..4].* = "PPHD".*;
    std.mem.writeInt(u32, hd[24..28], 0x20, .little); // PPVA at 0x20
    hd[0x20..0x24].* = "PPVA".*;
    std.mem.writeInt(u32, hd[0x24..0x28], 0x48, .little); // va_size
    std.mem.writeInt(u32, hd[0x28..0x2C], 0x10, .little); // stride
    std.mem.writeInt(u32, hd[0x34..0x38], 2, .little); // 2 slots
    // Slot 0 at 0x40: empty sentinel (all 0xFF)
    // Slot 1 at 0x50: valid sample at offset 0x0, rate 44100, size 0x340
    std.mem.writeInt(u32, hd[0x50..0x54], 0x0, .little);
    std.mem.writeInt(u16, hd[0x54..0x56], 44100, .little);
    std.mem.writeInt(u16, hd[0x56..0x58], 0, .little);
    std.mem.writeInt(u32, hd[0x58..0x5C], 0x340, .little);

    const vags = try parsePphdVags(allocator, &hd, 0x400);
    defer allocator.free(vags);
    try std.testing.expectEqual(@as(usize, 1), vags.len);
    try std.testing.expectEqual(@as(u16, 1), vags[0].slot);
    try std.testing.expectEqual(@as(u16, 44100), vags[0].sample_rate);
    try std.testing.expectEqual(@as(u32, 0x340), vags[0].size);
}
