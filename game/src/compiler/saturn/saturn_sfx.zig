//! Standalone Sega Saturn SCSP Sound Effect Extractor (`INTERNAL.BIN` `.TON`
//! tone banks — parity with PS1 `battle_sfx.zig`).
//!
//! Hardware-proven from boot executable `0` sound bank directory:
//!   - `0x0605DB34`: points to `INTERNAL.BIN` sub-bank table at `0x0605D754..0x0605D90C`
//!     (55 entries x 8 B: `sector_offset u32 BE`, `byte_size u32 BE`):
//!       * `INT[0]`:     68000 SCSP sound driver (25,488 B)
//!       * `INT[1]`:     SCSP sound area map (1,572 B)
//!       * `INT[2..5]`:  SCSP sequence/trigger tables
//!       * `INT[6..54]`: Sega Saturn standard `.TON` tone banks (47 active banks,
//!         92 voices, 249 unique 8-bit/16-bit PCM sound effect waveforms!)
//!
//! Official Sega Saturn `.TON` binary structure:
//!   - Header: `mixer_off (u16 BE)`, `vl_off`, `peg_off`, `plfo_off`, followed by
//!     `(mixer_off - 8) / 2` voice offsets (`u16 BE`).
//!   - Voice (4 B header + `((byte[2] & 0x7F) + 1)` x 32 B layers):
//!     * Layer `+0..+1`: key range (`start_note`, `end_note`)
//!     * Layer `+3..+5`: `pcm8b = (byte[3] & 0x10) != 0`, `start_addr = 20-bit BE`
//!     * Layer `+6..+7`: `loop_start` (`u16 BE`, sample frames)
//!     * Layer `+8..+9`: `loop_end` (`u16 BE`, sample frames)
//!     * Layer `+28..+29`: `fine_tune` (i8), `base_note` (u8)
const std = @import("std");
const audio = @import("compiler_shared").audio;
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const saturn_release = @import("saturn_release.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const internal_table_start_va: u32 = 0x0605D754;
pub const internal_table_end_va: u32 = 0x0605D90C;
pub const default_sample_rate: u32 = 22050;

pub const BankEntry = struct {
    index: u16,
    sector_offset: u32,
    byte_size: u32,
};

pub fn parseInternalTable(allocator: std.mem.Allocator, boot: []const u8) ![]BankEntry {
    const base = saturn_release.japan_1_006_profile.boot_load_addr;
    const start_off: usize = @intCast(internal_table_start_va - base);
    const end_off: usize = @intCast(internal_table_end_va - base);
    if (end_off > boot.len) return error.BootBinaryTooShort;
    const count = (end_off - start_off) / 8;
    const out = try allocator.alloc(BankEntry, count);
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

pub const ExportedSfx = struct {
    bank_index: u16,
    voice_index: u16,
    layer_index: u8,
    start_addr: u32,
    frames: u16,
    loop_start: u16,
    pcm8b: bool,
    base_note: u8,
    peak_abs: u16,
    file: []const u8,
    wav_sha256: []const u8,
};

pub const SfxSummary = struct {
    ton_banks: usize,
    voices: usize,
    waveforms: usize,
};

/// Convert raw SCSP mono PCM (8-bit signed or 16-bit big-endian signed) into
/// stereo interleaved 16-bit little-endian PCM suitable for `audio.writeWav`.
pub fn decodeScspPcmStereo(
    allocator: std.mem.Allocator,
    raw: []const u8,
    pcm8b: bool,
    frames: usize,
) !struct { pcm: []u8, peak_abs: u16 } {
    const needed = frames * @as(usize, if (pcm8b) 1 else 2);
    if (needed > raw.len) return error.ScspSampleTruncated;
    const out = try allocator.alloc(u8, frames * 4);
    var peak: u16 = 0;
    for (0..frames) |i| {
        const s: i16 = if (pcm8b)
            @as(i16, @as(i8, @bitCast(raw[i]))) << 8
        else
            std.mem.readInt(i16, raw[i * 2 ..][0..2], .big);
        const mag: u16 = if (s == std.math.minInt(i16)) 32768 else @intCast(@abs(s));
        if (mag > peak) peak = mag;
        std.mem.writeInt(i16, out[i * 4 ..][0..2], s, .little);
        std.mem.writeInt(i16, out[i * 4 + 2 ..][0..2], s, .little);
    }
    return .{ .pcm = out, .peak_abs = peak };
}

pub fn exportAll(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    boot: []const u8,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) !SfxSummary {
    const entries = try parseInternalTable(allocator, boot);
    defer allocator.free(entries);
    const int_file = try catalog.findEntry(iso_entries, "INTERNAL.BIN");

    var exported: std.ArrayList(ExportedSfx) = .empty;
    var ton_banks: usize = 0;
    var total_voices: usize = 0;

    // Entries 0..5 are 68K driver + map + SEQ; 6..54 are SCSP .TON banks.
    for (entries[6..]) |be| {
        if (be.byte_size < 16) continue;
        const ton = try image.extract(io, allocator, int_file.lba + be.sector_offset, be.byte_size);
        defer allocator.free(ton);

        const mixer_off = std.mem.readInt(u16, ton[0..2], .big);
        if (mixer_off < 10 or mixer_off > ton.len) continue;
        const n_voices = (mixer_off - 8) / 2;
        ton_banks += 1;

        var seen = std.AutoHashMap(u64, void).init(allocator);
        defer seen.deinit();

        for (0..n_voices) |vi| {
            const voff = std.mem.readInt(u16, ton[8 + vi * 2 ..][0..2], .big);
            if (voff + 4 > ton.len) continue;
            total_voices += 1;
            const nlayers: usize = @as(usize, ton[voff + 2] & 0x7F) + 1;
            for (0..nlayers) |li| {
                const lo = voff + 4 + li * 32;
                if (lo + 32 > ton.len) break;
                const b3 = ton[lo + 3];
                const pcm8b = (b3 & 0x10) != 0;
                const sa: u32 = (@as(u32, b3 & 0x0F) << 16) | (@as(u32, ton[lo + 4]) << 8) | ton[lo + 5];
                const lsa = std.mem.readInt(u16, ton[lo + 6 ..][0..2], .big);
                const lea = std.mem.readInt(u16, ton[lo + 8 ..][0..2], .big);
                const base_note = ton[lo + 29];
                if (sa == 0 or lea == 0) continue;
                const sample_bytes: usize = @as(usize, lea) * @as(usize, if (pcm8b) 1 else 2);
                if (@as(usize, sa) + sample_bytes > ton.len) continue;

                const key: u64 = (@as(u64, sa) << 24) | (@as(u64, lea) << 1) | @as(u64, if (pcm8b) 1 else 0);
                if (seen.contains(key)) continue;
                try seen.put(key, {});

                const decoded = try decodeScspPcmStereo(allocator, ton[sa..], pcm8b, lea);
                defer allocator.free(decoded.pcm);

                var wav: std.ArrayList(u8) = .empty;
                defer wav.deinit(allocator);
                try audio.writeWav(allocator, &wav, default_sample_rate, decoded.pcm);

                const fname = try std.fmt.allocPrint(allocator, "ton_{d:0>2}_v{d:0>2}_l{d:0>2}.wav", .{ be.index, vi, li });
                try out_dir.writeFile(io, .{ .sub_path = fname, .data = wav.items });
                const sha = try allocator.dupe(u8, &catalog.sha256Hex(wav.items));

                try exported.append(allocator, .{
                    .bank_index = be.index,
                    .voice_index = @intCast(vi),
                    .layer_index = @intCast(li),
                    .start_addr = sa,
                    .frames = lea,
                    .loop_start = lsa,
                    .pcm8b = pcm8b,
                    .base_note = base_note,
                    .peak_abs = decoded.peak_abs,
                    .file = fname,
                    .wav_sha256 = sha,
                });
            }
        }
    }

    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-sfx/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .source_file = "INTERNAL.BIN",
        .sample_rate = default_sample_rate,
        .ton_banks = ton_banks,
        .voices = total_voices,
        .waveforms = exported.items.len,
        .sfx = exported.items,
    });
    defer allocator.free(manifest);
    try out_dir.writeFile(io, .{ .sub_path = "sfx.zon", .data = manifest });

    return .{
        .ton_banks = ton_banks,
        .voices = total_voices,
        .waveforms = exported.items.len,
    };
}

test "decodeScspPcmStereo converts both 8-bit signed and 16-bit big-endian PCM" {
    const a = std.testing.allocator;
    const raw8 = [_]u8{ 0x40, 0xC0 }; // +64, -64 -> +16384, -16384
    const d8 = try decodeScspPcmStereo(a, &raw8, true, 2);
    defer a.free(d8.pcm);
    try std.testing.expectEqual(@as(u16, 16384), d8.peak_abs);
    try std.testing.expectEqual(@as(i16, 16384), std.mem.readInt(i16, d8.pcm[0..2], .little));
    try std.testing.expectEqual(@as(i16, -16384), std.mem.readInt(i16, d8.pcm[4..6], .little));

    const raw16 = [_]u8{ 0x12, 0x34, 0xFF, 0x00 }; // +0x1234, -256
    const d16 = try decodeScspPcmStereo(a, &raw16, false, 2);
    defer a.free(d16.pcm);
    try std.testing.expectEqual(@as(u16, 0x1234), d16.peak_abs);
    try std.testing.expectEqual(@as(i16, 0x1234), std.mem.readInt(i16, d16.pcm[0..2], .little));
    try std.testing.expectEqual(@as(i16, -256), std.mem.readInt(i16, d16.pcm[4..6], .little));
}
