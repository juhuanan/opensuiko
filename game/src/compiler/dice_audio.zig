//! Native dice & canonical field audio compiler -- the Zig counterpart of
//! `kit/tools/export_dice_audio.py` plus the canonical field audio bundle
//! (`audio/field.json` `suikoden-field-audio/6`, `founding.wav`, and seven
//! `.8` SPU ADPCM streams) from `kit/tools/compose_canonical_art.py`.
//!
//! Reuses `audio.zig` (`.8` SPU ADPCM stream decode + WAV writer),
//! `defeat.zig` (`decodeXaChannel` Form 2 CD-XA decode), and
//! `battle_sfx.zig` (VAB bank loading, cue resolution, SPU voice rendering,
//! and JSON cue/bank emission) with zero codec duplication.

const std = @import("std");
const audio = @import("audio.zig");
const battle_sfx = @import("battle_sfx.zig");
const defeat = @import("defeat.zig");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const items = @import("items.zig");
const zon = @import("zon_fmt.zig");

pub const vb2_sha256 = "cff3f996221e90b6b2571570e8ecda957ed24f4153e438bd255dcf879db0d442";
pub const main_sha256 = "439a166609dab8cde26249bd7661a835e4d55e79bb37a964761c981524e89d95";

const dot8_decoder_version = "dot8-spu-v1/low-first";
const dot8_table_va: u32 = 0x80164e68;
const selector_table_va: u32 = 0x80171c2c;
const main_header_bytes: usize = 2048;

const founding_xa_lba: u32 = 183804;
const founding_xa_size: u64 = 97632256;
const founding_xa_sectors: usize = 2298;
const founding_xa_stride: u64 = 8;
const founding_xa_frames: u64 = 2298 * 2016;
const founding_xa_rate: u32 = 37800;

const dice_bank_request: u16 = 0x4b;

pub const Error = error{
    SourceShort,
    PointerOutsideSource,
    CatalogInvalid,
    CatalogRowMissing,
    CatalogRowAmbiguous,
    FoundingXaExtentChanged,
    UnqualifiedCommonSoundInventory,
    SourceIdentityMismatch,
    DiceSoundCallerChanged,
    DiceBankDescriptorMismatch,
    DiceBankCatalogMismatch,
    DiceCueDescriptorChanged,
    DiceSoundLevelConsumerChanged,
    DiceSoundUnsupported,
    DiceSoundDecoderMismatch,
    DiceAudioCallerChanged,
    DiceAudioConsumerChanged,
    StreamDescriptorMismatch,
    FieldMusicSelectorChanged,
    OutOfMemory,
};

pub const WavFile = struct {
    relative_path: []const u8,
    bytes: []const u8,
};

pub const SourceBankMeta = struct {
    request: u16,
    va_lba: u32,
    va_size: u32,
    vb_lba: u32,
    vb_size: u32,
    va_sha256: [64]u8,
    vb_sha256: [64]u8,
    va_file: []const u8,
    vb_file: []const u8,
};

pub const SoundsOutput = struct {
    manifest: []const u8,
    wavs: []WavFile,
    schema: []const u8,
    cues: []battle_sfx.CueEntry,
    sources: []SourceBankMeta,

    pub fn deinit(self: *SoundsOutput, allocator: std.mem.Allocator) void {
        allocator.free(self.manifest);
        for (self.wavs) |w| {
            allocator.free(w.relative_path);
            allocator.free(w.bytes);
        }
        allocator.free(self.wavs);
        for (self.cues) |cue| {
            if (cue.path.len > 0) allocator.free(cue.path);
        }
        allocator.free(self.cues);
        for (self.sources) |s| {
            allocator.free(s.va_file);
            allocator.free(s.vb_file);
        }
        allocator.free(self.sources);
    }
};

pub const DiceOutput = struct {
    dice_zon: []const u8,
    provenance_zon: []const u8,
    sfx_zon: []const u8,
    wavs: []WavFile,

    pub fn deinit(self: *DiceOutput, allocator: std.mem.Allocator) void {
        allocator.free(self.dice_zon);
        allocator.free(self.provenance_zon);
        allocator.free(self.sfx_zon);
        for (self.wavs) |w| {
            allocator.free(w.relative_path);
            allocator.free(w.bytes);
        }
        allocator.free(self.wavs);
    }
};

pub const FoundingXaOutput = struct {
    wav_bytes: []const u8,
    frames: u64,
    sha256: [64]u8,
    pcm_sha256: [64]u8,
    raw_sector_sha256: [64]u8,
    first_sector: u64,
    last_sector: u64,
    sector_count: usize,

    pub fn deinit(self: *FoundingXaOutput, allocator: std.mem.Allocator) void {
        allocator.free(self.wav_bytes);
    }
};

pub const FieldAudioOutput = struct {
    field_zon: []const u8,
    wavs: []WavFile,

    pub fn deinit(self: *FieldAudioOutput, allocator: std.mem.Allocator) void {
        allocator.free(self.field_zon);
        for (self.wavs) |w| {
            allocator.free(w.relative_path);
            allocator.free(w.bytes);
        }
        allocator.free(self.wavs);
    }
};

const WordPin = struct { offset: u32, word: u32 };
const AddrPin = struct { addr: u32, word: u32 };

const sounds_vb2_pins = [_]WordPin{
    .{ .offset = 0x3438, .word = 0x8c4200ac },
    .{ .offset = 0x3440, .word = 0x0040f809 },
    .{ .offset = 0x3444, .word = 0x3404004b },
    .{ .offset = 0x6830, .word = 0x0040f809 },
    .{ .offset = 0x6834, .word = 0x340405a1 },
    .{ .offset = 0x788c, .word = 0x0040f809 },
    .{ .offset = 0x7890, .word = 0x34040501 },
    .{ .offset = 0x80d4, .word = 0x3404052a },
    .{ .offset = 0x8118, .word = 0x34040505 },
};

const sounds_main_pins = [_]AddrPin{
    .{ .addr = 0x800c58f0, .word = 0xa4229068 },
    .{ .addr = 0x801577b0, .word = 0xa032c148 },
    .{ .addr = 0x80154f1c, .word = 0x9084c148 },
    .{ .addr = 0x800c5874, .word = 0xa4209c0c },
    .{ .addr = 0x800c50cc, .word = 0x0c031a80 },
    .{ .addr = 0x800c6a0c, .word = 0xa0249bf5 },
    .{ .addr = 0x800c6a14, .word = 0xa0259bf7 },
    .{ .addr = 0x800c6a1c, .word = 0xa0269bf8 },
    .{ .addr = 0x800c6b18, .word = 0xa6820000 },
    .{ .addr = 0x800c8c4c, .word = 0x0c031a8e },
    .{ .addr = 0x800c295c, .word = 0x0c030c31 },
    .{ .addr = 0x800c30cc, .word = 0x0c0322dc },
};

const dice_vb2_pins = [_]WordPin{
    .{ .offset = 0x2f74, .word = 0x34160003 },
    .{ .offset = 0x2f88, .word = 0xa0760001 },
    .{ .offset = 0x3458, .word = 0x8c42022c },
    .{ .offset = 0x3484, .word = 0x3404042b },
    .{ .offset = 0x3490, .word = 0x34020001 },
    .{ .offset = 0x48c0, .word = 0x8c42022c },
    .{ .offset = 0x48d0, .word = 0x1440004c },
    .{ .offset = 0x48ec, .word = 0x3404042b },
    .{ .offset = 0x4988, .word = 0x3404040c },
};

const dice_main_pins = [_]AddrPin{
    .{ .addr = 0x80165834, .word = 0x800c30e4 },
    .{ .addr = 0x800c30ec, .word = 0x0c031439 },
    .{ .addr = 0x800c0810, .word = 0x800c5058 },
    .{ .addr = 0x800c505c, .word = 0x0c031e52 },
    .{ .addr = 0x800c50e8, .word = 0x90429beb },
    .{ .addr = 0x800c50fc, .word = 0x90429c00 },
    .{ .addr = 0x800c5110, .word = 0x90429bf3 },
    .{ .addr = 0x800c7960, .word = 0xa0500000 },
    .{ .addr = 0x800c7974, .word = 0x00021080 },
    .{ .addr = 0x800c797c, .word = 0x24214e72 },
};

const allowed_common_cues = [_]u16{ 0x501, 0x508, 0x50b, 0x52a, 0x813 };

const SourceOrigin = struct {
    file: []const u8,
    lba: u64,
    size: u64,
    sha256: [64]u8,
};

const ExtractedSource = struct {
    bytes: []u8,
    origin: SourceOrigin,
};

fn readU16(data: []const u8, offset: usize) !u16 {
    if (offset + 2 > data.len) return error.SourceShort;
    return std.mem.readInt(u16, data[offset..][0..2], .little);
}

fn readU32(data: []const u8, offset: usize) !u32 {
    if (offset + 4 > data.len) return error.SourceShort;
    return std.mem.readInt(u32, data[offset..][0..4], .little);
}

fn mainOffset(main_bytes: []const u8, base: u32, va: u32, size: usize) !usize {
    if (va < base) return error.PointerOutsideSource;
    const rel: usize = @intCast(va - base);
    const offset = main_header_bytes + rel;
    if (offset > main_bytes.len or size > main_bytes.len - offset) return error.SourceShort;
    return offset;
}

fn mainWord(main_bytes: []const u8, base: u32, va: u32) !u32 {
    const offset = try mainOffset(main_bytes, base, va, 4);
    return readU32(main_bytes, offset);
}

fn mainHalf(main_bytes: []const u8, base: u32, va: u32) !u16 {
    const offset = try mainOffset(main_bytes, base, va, 2);
    return readU16(main_bytes, offset);
}

fn containsCue(cues: []const u16, target: u16) bool {
    for (cues) |c| {
        if (c == target) return true;
    }
    return false;
}

fn validateCommonCues(common_cues: []const u16) !void {
    if (common_cues.len == 0) return error.UnqualifiedCommonSoundInventory;
    for (common_cues, 0..) |cue, i| {
        if (!containsCue(&allowed_common_cues, cue)) {
            return error.UnqualifiedCommonSoundInventory;
        }
        for (common_cues[i + 1 ..]) |other| {
            if (other == cue) return error.UnqualifiedCommonSoundInventory;
        }
    }
}

const CatalogEntry = struct {
    path: []const u8,
    lba: u64,
    size: u64,
};

fn parseCatalog(allocator: std.mem.Allocator, catalog_bytes: []const u8) ![]const std.json.Value {
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, catalog_bytes, .{});
    return switch (parsed.value) {
        .array => |arr| arr.items,
        else => error.CatalogInvalid,
    };
}

fn lookupCatalogSuffix(catalog: []const std.json.Value, suffix: []const u8) !CatalogEntry {
    var found: ?CatalogEntry = null;
    for (catalog) |value| {
        const obj = switch (value) {
            .object => |o| o,
            else => return error.CatalogInvalid,
        };
        const path = identity.valueString(obj.get("path") orelse return error.CatalogInvalid) orelse return error.CatalogInvalid;
        if (!std.mem.endsWith(u8, path, suffix)) continue;
        if (found != null) return error.CatalogRowAmbiguous;
        const lba_i = identity.valueInt(obj.get("lba") orelse return error.CatalogInvalid) orelse return error.CatalogInvalid;
        const size_i = identity.valueInt(obj.get("size") orelse return error.CatalogInvalid) orelse return error.CatalogInvalid;
        if (lba_i < 0 or size_i < 0) return error.CatalogInvalid;
        found = .{
            .path = path,
            .lba = @intCast(lba_i),
            .size = @intCast(size_i),
        };
    }
    return found orelse error.CatalogRowMissing;
}

fn lookupCatalogByExtent(catalog: []const std.json.Value, lba: u64, size: u64) ![]const u8 {
    var found: ?[]const u8 = null;
    for (catalog) |value| {
        const obj = switch (value) {
            .object => |o| o,
            else => return error.CatalogInvalid,
        };
        const lba_i = identity.valueInt(obj.get("lba") orelse return error.CatalogInvalid) orelse return error.CatalogInvalid;
        const size_i = identity.valueInt(obj.get("size") orelse return error.CatalogInvalid) orelse return error.CatalogInvalid;
        if (lba_i < 0 or size_i < 0) return error.CatalogInvalid;
        if (@as(u64, @intCast(lba_i)) != lba or @as(u64, @intCast(size_i)) != size) continue;
        const path = identity.valueString(obj.get("path") orelse return error.CatalogInvalid) orelse return error.CatalogInvalid;
        if (found != null) return error.CatalogRowAmbiguous;
        found = path;
    }
    return found orelse error.CatalogRowMissing;
}

fn extractSource(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    catalog: []const std.json.Value,
    suffix: []const u8,
) !ExtractedSource {
    const row = try lookupCatalogSuffix(catalog, suffix);
    const bytes = try image.extract(io, allocator, row.lba, row.size);
    return .{
        .bytes = bytes,
        .origin = .{
            .file = row.path,
            .lba = row.lba,
            .size = bytes.len,
            .sha256 = identity.sha256Hex(bytes),
        },
    };
}

fn verifyDot8Descriptor(main_bytes: []const u8, base: u32, row: audio.ResourceRow) !void {
    const va = dot8_table_va + @as(u32, @intCast(row.index)) * 12;
    const offset = try mainOffset(main_bytes, base, va, 12);
    const lba = try readU32(main_bytes, offset);
    const rate = try readU16(main_bytes, offset + 4);
    const loop_sector = try readU16(main_bytes, offset + 6);
    const end_sector = try readU16(main_bytes, offset + 8);
    const volume = try readU16(main_bytes, offset + 10);
    if (lba != row.lba or rate != row.rate or loop_sector != row.loop_sector or
        end_sector != row.end_sector or volume != row.volume)
    {
        return error.StreamDescriptorMismatch;
    }
}

pub const ZonOrigin = struct {
    file: []const u8,
    lba: u64,
    size: u64,
    sha256: []const u8,
};

pub fn originZon(allocator: std.mem.Allocator, origin: SourceOrigin) !ZonOrigin {
    return .{
        .file = origin.file,
        .lba = origin.lba,
        .size = origin.size,
        .sha256 = try allocator.dupe(u8, &origin.sha256),
    };
}

pub const ZonSourceBankMeta = struct {
    request: u16,
    va_lba: u32,
    va_size: u32,
    vb_lba: u32,
    vb_size: u32,
    va_sha256: []const u8,
    vb_sha256: []const u8,
    va_file: []const u8,
    vb_file: []const u8,
};

pub fn sourceBankMetaZon(allocator: std.mem.Allocator, bank: SourceBankMeta) !ZonSourceBankMeta {
    return .{
        .request = bank.request,
        .va_lba = bank.va_lba,
        .va_size = bank.va_size,
        .vb_lba = bank.vb_lba,
        .vb_size = bank.vb_size,
        .va_sha256 = try allocator.dupe(u8, &bank.va_sha256),
        .vb_sha256 = try allocator.dupe(u8, &bank.vb_sha256),
        .va_file = bank.va_file,
        .vb_file = bank.vb_file,
    };
}

fn emitSoundsZon(
    allocator: std.mem.Allocator,
    schema: []const u8,
    cues: []const battle_sfx.CueEntry,
    sources: []const SourceBankMeta,
    overlay_origin: SourceOrigin,
) ![]u8 {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    const zon_cues = try a.alloc(battle_sfx.ZonCue, cues.len);
    for (cues, zon_cues) |cue, *dst| dst.* = try battle_sfx.cueZon(a, cue);
    const zon_sources = try a.alloc(ZonSourceBankMeta, sources.len);
    for (sources, zon_sources) |bank, *dst| dst.* = try sourceBankMetaZon(a, bank);

    return zon.stringifyAlloc(allocator, try soundsZonPayload(a, schema, zon_cues, zon_sources, overlay_origin));
}

fn soundsZonPayload(
    a: std.mem.Allocator,
    schema: []const u8,
    zon_cues: []const battle_sfx.ZonCue,
    zon_sources: []const ZonSourceBankMeta,
    overlay_origin: SourceOrigin,
) !struct {
    schema: []const u8,
    sample_rate: u32,
    cues: []const battle_sfx.ZonCue,
    status: []const u8,
    unsupported: [1]struct { id: u16, reason: []const u8 },
    sources: []const ZonSourceBankMeta,
    overlay: ZonOrigin,
    timing: []const u8,
    box_level: []const u8,
    win_stream_restore: struct {
        start: u32,
        step: u32,
        updates_per_poll: u32,
        target: []const u8,
        source: []const u8,
        scope: []const u8,
    },
    poll_order: struct {
        mode_callback: []const u8,
        draw_submission: []const u8,
        audio_queue: []const u8,
        scope: []const u8,
    },
    bank: []const u8,
    independent_verification: []const u8,
} {
    return .{
        .schema = schema,
        .sample_rate = battle_sfx.sample_rate,
        .cues = zon_cues,
        .status = "candidate; dry; user listening and promotion pending",
        .unsupported = .{.{ .id = 0x505, .reason = "active common bank context remains unbound" }},
        .sources = zon_sources,
        .overlay = try originZon(a, overlay_origin),
        .timing = "VB2 8001788C: text-box allocation; 80016830: each flight landing; loss caller 80018114 remains unbound",
        .box_level = "MAIN 800C58F0 retains 226+55=281 in halfword; 801577B0 stores low byte 25; 80154F1C reads unsigned byte 25 for voice setup",
        .win_stream_restore = .{
            .start = 0,
            .step = 1,
            .updates_per_poll = 1,
            .target = "current stream descriptor volume",
            .source = "MAIN 800C5868..800C587C -> class 20 800C50C0 -> 800C6A00; queued state 10 -> 800C6A38",
            .scope = "native simulation-step ramp; original cross-system polling cadence remains open",
        },
        .poll_order = .{
            .mode_callback = "MAIN 800C2870",
            .draw_submission = "MAIN 800C2940",
            .audio_queue = "MAIN 800C295C -> 800C30C4 -> 800C8B70",
            .scope = "one queue poll after the mode callback per normal main-loop iteration; blocking loader loops also poll independently",
        },
        .bank = "VB2 80013440 requests 4B before entry readiness; MAIN 80164834 descriptor selects slot 2",
        .independent_verification = "direct bank descriptor agrees; selected ADPCM PCM agrees between render_seq and vab_to_wav",
    };
}

const DiceTrackId = enum { area_b, dice };

const ZonDot8Track = struct {
    id: DiceTrackId,
    path: []const u8,
    sample_rate: u32,
    frames: u64,
    loop_start_frame: u64,
    volume: u16,
    sha256: ?[]const u8 = null,
};

fn dot8TrackZon(track: audio.Track) !ZonDot8Track {
    return .{
        .id = std.meta.stringToEnum(DiceTrackId, track.id) orelse return error.InvalidDiceTrackId,
        .path = track.path,
        .sample_rate = track.sample_rate,
        .frames = track.frames,
        .loop_start_frame = track.loop_start_frame,
        .volume = track.volume,
        .sha256 = track.file_sha256,
    };
}

const ZonDot8Source = struct {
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

fn dot8SourceZon(allocator: std.mem.Allocator, track: audio.Track) !ZonDot8Source {
    return .{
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
        .decoder = dot8_decoder_version,
        .pcm_sha256 = try allocator.dupe(u8, &track.pcm_sha256),
    };
}

/// `export_dice_audio.export_founding_xa`: decode the Form 2 CD-XA founding
/// stream from `DATA/16_WAR/XA2.` (LBA 183804, 97,632,256 bytes, file 1,
/// channel 0) and wrap it in a stereo 16-bit 37,800 Hz WAV.
pub fn exportFoundingXa(
    io: std.Io,
    allocator: std.mem.Allocator,
    raw_image: *disc.Image,
    catalog: []const std.json.Value,
) !FoundingXaOutput {
    const xa_row = try lookupCatalogSuffix(catalog, "/XA2.");
    if (xa_row.lba != founding_xa_lba or xa_row.size != founding_xa_size) {
        return error.FoundingXaExtentChanged;
    }

    const decoded = try defeat.decodeXaChannel(io, allocator, raw_image, .{
        .lba = founding_xa_lba,
        .source_bytes = founding_xa_size,
        .file_number = 1,
        .channel = 0,
    });
    defer allocator.free(decoded.pcm);
    defer allocator.free(decoded.selected);
    defer allocator.free(decoded.compressed);

    if (decoded.selected.len != founding_xa_sectors or decoded.pcm.len != founding_xa_frames * 4) {
        return error.FoundingXaExtentChanged;
    }
    for (decoded.selected, 0..) |sector, i| {
        if (sector != @as(u64, i) * founding_xa_stride) {
            return error.FoundingXaExtentChanged;
        }
    }

    var wav: std.ArrayList(u8) = .empty;
    errdefer wav.deinit(allocator);
    try audio.writeWav(allocator, &wav, founding_xa_rate, decoded.pcm);
    const wav_bytes = try wav.toOwnedSlice(allocator);

    return .{
        .wav_bytes = wav_bytes,
        .frames = decoded.pcm.len / 4,
        .sha256 = identity.sha256Hex(wav_bytes),
        .pcm_sha256 = identity.sha256Hex(decoded.pcm),
        .raw_sector_sha256 = identity.sha256Hex(decoded.compressed),
        .first_sector = decoded.selected[0],
        .last_sector = decoded.selected[decoded.selected.len - 1],
        .sector_count = decoded.selected.len,
    };
}

/// `export_dice_audio.export_sounds`: validate VB2/MAIN sound pins and bank
/// descriptors, render the requested common cues (preserving caller order)
/// plus the slot-2 dice landing cue (`0x5a1`), and emit `battle_sfx.json`.
pub fn exportSounds(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    catalog_bytes: []const u8,
    common_cues: []const u16,
) !SoundsOutput {
    try validateCommonCues(common_cues);

    var scratch_arena = std.heap.ArenaAllocator.init(allocator);
    defer scratch_arena.deinit();
    const scratch = scratch_arena.allocator();

    const catalog = try parseCatalog(scratch, catalog_bytes);

    const vb2 = try extractSource(io, scratch, image, catalog, "/VB2.BIN");
    if (!std.mem.eql(u8, &vb2.origin.sha256, vb2_sha256)) {
        return error.SourceIdentityMismatch;
    }
    for (sounds_vb2_pins) |pin| {
        if (try readU32(vb2.bytes, pin.offset) != pin.word) {
            return error.DiceSoundCallerChanged;
        }
    }

    const main = try extractSource(io, scratch, image, catalog, "MAIN.EXE");
    if (!std.mem.eql(u8, &main.origin.sha256, main_sha256)) {
        return error.SourceIdentityMismatch;
    }
    if (main.bytes.len <= main_header_bytes) return error.SourceShort;
    const base = try readU32(main.bytes, 0x18);
    if (base != items.main_base) return error.SourceIdentityMismatch;
    const main_body = main.bytes[main_header_bytes..];

    var mode = try battle_sfx.loadBank(io, scratch, image, main_body, dice_bank_request, .{});
    var common = try battle_sfx.commonBanks(io, scratch, image, main_body);

    // Cross-check bank 0x4b descriptor directly in MAIN.EXE.
    const desc_va = battle_sfx.bank_table_va + 32 * @as(u32, dice_bank_request - 0x21);
    const desc_off = try mainOffset(main.bytes, base, desc_va, 32);
    const desc0 = try readU32(main.bytes, desc_off + 0);
    const desc2 = try readU32(main.bytes, desc_off + 8);
    const desc3 = try readU32(main.bytes, desc_off + 12);
    const desc4 = try readU32(main.bytes, desc_off + 16);
    const desc6 = try readU32(main.bytes, desc_off + 24);
    const desc7 = try readU32(main.bytes, desc_off + 28);
    if (desc0 != 0x201 or desc4 != 0x202 or
        desc2 != mode.va_size or desc3 != mode.va_lba or
        desc6 != mode.vb_size or desc7 != mode.vb_lba)
    {
        return error.DiceBankDescriptorMismatch;
    }

    // Verify /CHIN.VA and /CHIN.VB catalog & disc contents match bank 0x4b.
    const chin_va = try extractSource(io, scratch, image, catalog, "/CHIN.VA");
    if (chin_va.origin.lba != mode.va_lba or chin_va.origin.size != mode.va_size or
        !std.mem.eql(u8, &chin_va.origin.sha256, &mode.va_sha256))
    {
        return error.DiceBankCatalogMismatch;
    }
    mode.va_file = chin_va.origin.file;

    const chin_vb = try extractSource(io, scratch, image, catalog, "/CHIN.VB");
    if (chin_vb.origin.lba != mode.vb_lba or chin_vb.origin.size != mode.vb_size or
        !std.mem.eql(u8, &chin_vb.origin.sha256, &mode.vb_sha256))
    {
        return error.DiceBankCatalogMismatch;
    }
    mode.vb_file = chin_vb.origin.file;

    // Attach catalog paths to all 5 common banks.
    for (&common) |*bank| {
        bank.va_file = try lookupCatalogByExtent(catalog, bank.va_lba, bank.va_size);
        bank.vb_file = try lookupCatalogByExtent(catalog, bank.vb_lba, bank.vb_size);
    }

    // Verify direct cue descriptors in MAIN.EXE sound table.
    const cue_5a1_off = try mainOffset(main.bytes, base, battle_sfx.sound_table_va + 4 * (0x5a1 - 0x500), 4);
    if (try readU16(main.bytes, cue_5a1_off) != 0x200 or main.bytes[cue_5a1_off + 2] != 24 or main.bytes[cue_5a1_off + 3] != 30) {
        return error.DiceCueDescriptorChanged;
    }
    const cue_501_off = try mainOffset(main.bytes, base, battle_sfx.sound_table_va + 4, 4);
    if (try readU16(main.bytes, cue_501_off) != 0 or main.bytes[cue_501_off + 2] != 24 or main.bytes[cue_501_off + 3] != 226) {
        return error.DiceCueDescriptorChanged;
    }
    if (containsCue(common_cues, 0x508)) {
        const cue_508_off = try mainOffset(main.bytes, base, battle_sfx.sound_table_va + 32, 4);
        if (try readU16(main.bytes, cue_508_off) != 0 or main.bytes[cue_508_off + 2] != 32 or main.bytes[cue_508_off + 3] != 20) {
            return error.DiceCueDescriptorChanged;
        }
    }
    if (containsCue(common_cues, 0x50b)) {
        const cue_50b_off = try mainOffset(main.bytes, base, battle_sfx.sound_table_va + 44, 4);
        if (try readU16(main.bytes, cue_50b_off) != 1 or main.bytes[cue_50b_off + 2] != 39 or main.bytes[cue_50b_off + 3] != 20) {
            return error.DiceCueDescriptorChanged;
        }
    }

    // Verify all 12 MAIN.EXE sound-level consumer word pins.
    for (sounds_main_pins) |pin| {
        if (try mainWord(main.bytes, base, pin.addr) != pin.word) {
            return error.DiceSoundLevelConsumerChanged;
        }
    }

    var cues_list: std.ArrayList(battle_sfx.CueEntry) = .empty;
    errdefer {
        for (cues_list.items) |cue| {
            if (cue.path.len > 0) allocator.free(cue.path);
        }
        cues_list.deinit(allocator);
    }
    var wavs_list: std.ArrayList(WavFile) = .empty;
    errdefer {
        for (wavs_list.items) |w| {
            allocator.free(w.relative_path);
            allocator.free(w.bytes);
        }
        wavs_list.deinit(allocator);
    }

    // Render requested common cues in caller order (slot 0), then 0x5a1 (slot 2).
    const total_cues = common_cues.len + 1;
    for (0..total_cues) |idx| {
        const is_landing = idx == common_cues.len;
        const cue_id: u16 = if (is_landing) battle_sfx.dice_landing else common_cues[idx];
        const cue_banks: []const battle_sfx.LoadedBank = if (is_landing) (&mode)[0..1] else &common;
        const slot: u8 = if (is_landing) 2 else 0;
        const restore_stream = !is_landing and cue_id == 0x52a;

        const resolved = try battle_sfx.resolve(main_body, cue_id, cue_banks, slot, restore_stream);
        var entry = switch (resolved) {
            .ok => |e| e,
            .unsupported => return error.DiceSoundUnsupported,
        };

        // Cross-check selected ADPCM sample decode from raw VAG blocks.
        const raw = cue_banks[0].parsed.raw_vags[entry.sample];
        const end = audio.adpcmEndOffset(raw);
        const independent = try audio.decodeAdpcm(scratch, raw[0..end]);
        if (!std.mem.eql(i16, independent, cue_banks[0].parsed.samples[entry.sample])) {
            return error.DiceSoundDecoderMismatch;
        }

        const wav_bytes = try battle_sfx.renderCueWav(allocator, &entry, cue_banks);
        errdefer {
            allocator.free(wav_bytes);
            if (entry.path.len > 0) allocator.free(entry.path);
        }
        const rel_path = try allocator.dupe(u8, entry.path);
        errdefer allocator.free(rel_path);

        try wavs_list.append(allocator, .{
            .relative_path = rel_path,
            .bytes = wav_bytes,
        });
        try cues_list.append(allocator, entry);
    }

    // Build owned source bank metadata array (5 common + mode 0x4b).
    var sources_list: std.ArrayList(SourceBankMeta) = .empty;
    errdefer {
        for (sources_list.items) |s| {
            allocator.free(s.va_file);
            allocator.free(s.vb_file);
        }
        sources_list.deinit(allocator);
    }
    for (common) |bank| {
        const va_file = try allocator.dupe(u8, bank.va_file.?);
        errdefer allocator.free(va_file);
        const vb_file = try allocator.dupe(u8, bank.vb_file.?);
        errdefer allocator.free(vb_file);
        try sources_list.append(allocator, .{
            .request = bank.request,
            .va_lba = bank.va_lba,
            .va_size = bank.va_size,
            .vb_lba = bank.vb_lba,
            .vb_size = bank.vb_size,
            .va_sha256 = bank.va_sha256,
            .vb_sha256 = bank.vb_sha256,
            .va_file = va_file,
            .vb_file = vb_file,
        });
    }
    {
        const va_file = try allocator.dupe(u8, mode.va_file.?);
        errdefer allocator.free(va_file);
        const vb_file = try allocator.dupe(u8, mode.vb_file.?);
        errdefer allocator.free(vb_file);
        try sources_list.append(allocator, .{
            .request = mode.request,
            .va_lba = mode.va_lba,
            .va_size = mode.va_size,
            .vb_lba = mode.vb_lba,
            .vb_size = mode.vb_size,
            .va_sha256 = mode.va_sha256,
            .vb_sha256 = mode.vb_sha256,
            .va_file = va_file,
            .vb_file = vb_file,
        });
    }

    const schema: []const u8 = if (containsCue(common_cues, 0x813))
        "suikoden-battle-sfx/5"
    else
        "suikoden-battle-sfx/4";

    const manifest = try emitSoundsZon(allocator, schema, cues_list.items, sources_list.items, vb2.origin);

    return .{
        .manifest = manifest,
        .wavs = try wavs_list.toOwnedSlice(allocator),
        .schema = schema,
        .cues = try cues_list.toOwnedSlice(allocator),
        .sources = try sources_list.toOwnedSlice(allocator),
    };
}

/// `export_dice_audio.export`: compile the fixed-dice stream candidates
/// (`area_b`, `dice`), dice SFX (`0x501`, `0x52a`, `0x5a1`), `dice.json`,
/// `sfx/battle_sfx.json`, and `dice_provenance.json`.
pub fn compileDice(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    catalog_bytes: []const u8,
) !DiceOutput {
    var scratch_arena = std.heap.ArenaAllocator.init(allocator);
    defer scratch_arena.deinit();
    const scratch = scratch_arena.allocator();

    const catalog = try parseCatalog(scratch, catalog_bytes);

    const vb2 = try extractSource(io, scratch, image, catalog, "/VB2.BIN");
    const main = try extractSource(io, scratch, image, catalog, "MAIN.EXE");
    if (!std.mem.eql(u8, &vb2.origin.sha256, vb2_sha256) or
        !std.mem.eql(u8, &main.origin.sha256, main_sha256))
    {
        return error.SourceIdentityMismatch;
    }
    if (main.bytes.len <= main_header_bytes) return error.SourceShort;
    const base = try readU32(main.bytes, 0x18);
    if (base != items.main_base) return error.SourceIdentityMismatch;
    const main_body = main.bytes[main_header_bytes..];

    for (dice_vb2_pins) |pin| {
        if (try readU32(vb2.bytes, pin.offset) != pin.word) {
            return error.DiceAudioCallerChanged;
        }
    }
    for (dice_main_pins) |pin| {
        if (try mainWord(main.bytes, base, pin.addr) != pin.word) {
            return error.DiceAudioConsumerChanged;
        }
    }

    const rows = try audio.resources(scratch, main_body, catalog_bytes);
    const dice_specs = [_]struct { name: []const u8, index: u64 }{
        .{ .name = "area_b", .index = 12 },
        .{ .name = "dice", .index = 43 },
    };

    var exported_tracks: [dice_specs.len]audio.ExportedTrack = undefined;
    for (dice_specs, 0..) |spec, i| {
        const row = try audio.rowByIndex(rows, spec.index);
        try verifyDot8Descriptor(main.bytes, base, row);
        var exp = try audio.exportResource(io, scratch, image, spec.name, row);
        const wav_hex = identity.sha256Hex(exp.wav_bytes);
        exp.track.file_sha256 = try scratch.dupe(u8, &wav_hex);
        exported_tracks[i] = exp;
    }

    // Emit dice.zon (`suikoden-dice-audio/1`).
    var tracks_out: [exported_tracks.len]ZonDot8Track = undefined;
    for (exported_tracks, &tracks_out) |exp, *dst| dst.* = try dot8TrackZon(exp.track);
    const dice_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-dice-audio/1",
        .tracks = &tracks_out,
    });
    errdefer allocator.free(dice_zon);

    // Export dice SFX (`0x501`, `0x52a`, plus slot-2 `0x5a1`).
    var sounds = try exportSounds(io, allocator, image, catalog_bytes, &.{ 0x501, 0x52a });
    errdefer sounds.deinit(allocator);

    // Emit dice_provenance.zon (`suikoden-dice-audio-proof/1`).
    var dot8_sources: [exported_tracks.len]ZonDot8Source = undefined;
    for (exported_tracks, &dot8_sources) |exp, *dst| dst.* = try dot8SourceZon(scratch, exp.track);
    const sfx_cues = try scratch.alloc(battle_sfx.ZonCue, sounds.cues.len);
    for (sounds.cues, sfx_cues) |cue, *dst| dst.* = try battle_sfx.cueZon(scratch, cue);
    const sfx_sources = try scratch.alloc(ZonSourceBankMeta, sounds.sources.len);
    for (sounds.sources, sfx_sources) |bank, *dst| dst.* = try sourceBankMetaZon(scratch, bank);
    const provenance_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-dice-audio-proof/1",
        .overlay = try originZon(scratch, vb2.origin),
        .main = try originZon(scratch, main.origin),
        .entry = "VB2 0x80012F74/0x80012F88 -> major 3 0x80013450..0x80013498: idle wait, stream request 0x42B",
        .exit = "VB2 0x800148B8..0x80014900: busy query, stream request 0x42B, major 4",
        .cleanup = "VB2 0x80014904..0x800149EC: fixed mode requests 0x40C before freeing UI and publishing balance",
        .consumer = "MAIN 0x800C4FE0/0x800C7948; descriptor table 0x80164E68",
        .readiness = "MAIN 0x800C50E4: bank/XA/SPU-stream loader busy state; not playing-voice completion",
        .sources = &dot8_sources,
        .tracks = &tracks_out,
        .sounds = try soundsZonPayload(scratch, sounds.schema, sfx_cues, sfx_sources, vb2.origin),
        .status = "candidate; user listening and promotion pending",
        .independent_verification = "full stereo PCM agrees between render_seq and vab_to_wav with separate per-channel predictor histories",
        .scope = "fixed entry and pre-exit EV8 requests, cleanup AREAB_1 request, stream identity/rate/volume/loop and load-readiness barrier; box, win/stream-restoration and slot2 landing cues; loss cue, full scene scheduling and hardware pitch/faders remain separate",
    });
    errdefer allocator.free(provenance_zon);

    // Collect all 5 WAV files (2 streams + 3 sfx).
    var wavs: std.ArrayList(WavFile) = .empty;
    errdefer {
        for (wavs.items) |w| {
            allocator.free(w.relative_path);
            allocator.free(w.bytes);
        }
        wavs.deinit(allocator);
    }
    for (exported_tracks) |exp| {
        const path = try allocator.dupe(u8, exp.track.path);
        errdefer allocator.free(path);
        const bytes = try allocator.dupe(u8, exp.wav_bytes);
        errdefer allocator.free(bytes);
        try wavs.append(allocator, .{ .relative_path = path, .bytes = bytes });
    }
    for (sounds.wavs) |w| {
        const path = try std.fmt.allocPrint(allocator, "sfx/{s}", .{w.relative_path});
        errdefer allocator.free(path);
        const bytes = try allocator.dupe(u8, w.bytes);
        errdefer allocator.free(bytes);
        try wavs.append(allocator, .{ .relative_path = path, .bytes = bytes });
    }

    const sfx_zon = try allocator.dupe(u8, sounds.manifest);
    errdefer allocator.free(sfx_zon);
    sounds.deinit(allocator);

    return .{
        .dice_zon = dice_zon,
        .provenance_zon = provenance_zon,
        .sfx_zon = sfx_zon,
        .wavs = try wavs.toOwnedSlice(allocator),
    };
}

/// Canonical field audio bundle (`audio/field.json` `suikoden-field-audio/6`,
/// `founding.wav`, and seven `.8` streams) matching `compose_crossing_audio`
/// in `kit/tools/compose_canonical_art.py`.
pub fn compileFieldAudio(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    raw_image: *disc.Image,
    catalog_bytes: []const u8,
) !FieldAudioOutput {
    var scratch_arena = std.heap.ArenaAllocator.init(allocator);
    defer scratch_arena.deinit();
    const scratch = scratch_arena.allocator();

    const catalog = try parseCatalog(scratch, catalog_bytes);
    const main = try extractSource(io, scratch, image, catalog, "MAIN.EXE");
    if (!std.mem.eql(u8, &main.origin.sha256, main_sha256)) {
        return error.SourceIdentityMismatch;
    }
    if (main.bytes.len <= main_header_bytes) return error.SourceShort;
    const base = try readU32(main.bytes, 0x18);
    if (base != items.main_base) return error.SourceIdentityMismatch;
    const main_body = main.bytes[main_header_bytes..];

    // Validate MAIN selector table entries at 0x80171c2c.
    const selector_pins = [_]struct { selector: u32, expected: u16 }{
        .{ .selector = 100, .expected = 0x43d },
        .{ .selector = 52, .expected = 0x40d },
        .{ .selector = 84, .expected = 0x42d },
    };
    for (selector_pins) |pin| {
        const req = try mainHalf(main.bytes, base, selector_table_va + pin.selector * 2);
        if (req != pin.expected) return error.FieldMusicSelectorChanged;
    }

    const rows = try audio.resources(scratch, main_body, catalog_bytes);

    const before_xa = [_]struct { name: []const u8, index: u64 }{
        .{ .name = "area_b", .index = 12 },
        .{ .name = "ruins", .index = 14 },
        .{ .name = "lakeshore", .index = 57 },
        .{ .name = "headquarters", .index = 3 },
    };
    const after_xa = [_]struct { name: []const u8, index: u64 }{
        .{ .name = "infiltration", .index = 61 },
        .{ .name = "mansion", .index = 13 },
        .{ .name = "wheel", .index = 45 },
    };

    var wavs: std.ArrayList(WavFile) = .empty;
    errdefer {
        for (wavs.items) |w| {
            allocator.free(w.relative_path);
            allocator.free(w.bytes);
        }
        wavs.deinit(allocator);
    }

    const FieldTrackId = enum { area_b, ruins, lakeshore, headquarters, founding, infiltration, mansion, wheel };
    const FieldTrackOut = struct {
        id: FieldTrackId,
        path: []const u8,
        sample_rate: u32,
        frames: u64,
        loop_start_frame: u64,
        volume: u16,
        restart_after_ticks: ?u32 = null,
        sha256: []const u8,
    };
    var field_tracks: std.ArrayList(FieldTrackOut) = .empty;

    for (before_xa) |spec| {
        const row = try audio.rowByIndex(rows, spec.index);
        try verifyDot8Descriptor(main.bytes, base, row);
        const exp = try audio.exportResource(io, scratch, image, spec.name, row);
        const wav_hex = identity.sha256Hex(exp.wav_bytes);
        try field_tracks.append(scratch, .{
            .id = std.meta.stringToEnum(FieldTrackId, exp.track.id) orelse return error.InvalidFieldTrackId,
            .path = exp.track.path,
            .sample_rate = exp.track.sample_rate,
            .frames = exp.track.frames,
            .loop_start_frame = exp.track.loop_start_frame,
            .volume = exp.track.volume,
            .sha256 = try scratch.dupe(u8, &wav_hex),
        });

        const path = try allocator.dupe(u8, exp.track.path);
        errdefer allocator.free(path);
        const bytes = try allocator.dupe(u8, exp.wav_bytes);
        errdefer allocator.free(bytes);
        try wavs.append(allocator, .{ .relative_path = path, .bytes = bytes });
    }

    {
        var xa = try exportFoundingXa(io, allocator, raw_image, catalog);
        errdefer xa.deinit(allocator);

        try field_tracks.append(scratch, .{
            .id = .founding,
            .path = "founding.wav",
            .sample_rate = founding_xa_rate,
            .frames = xa.frames,
            .loop_start_frame = 0,
            .volume = 127,
            .restart_after_ticks = 7249,
            .sha256 = try scratch.dupe(u8, &xa.sha256),
        });

        const path = try allocator.dupe(u8, "founding.wav");
        errdefer allocator.free(path);
        const wav_bytes = xa.wav_bytes;
        xa.wav_bytes = &.{};
        errdefer allocator.free(wav_bytes);
        try wavs.append(allocator, .{ .relative_path = path, .bytes = wav_bytes });
    }

    for (after_xa) |spec| {
        const row = try audio.rowByIndex(rows, spec.index);
        try verifyDot8Descriptor(main.bytes, base, row);
        const exp = try audio.exportResource(io, scratch, image, spec.name, row);
        const wav_hex = identity.sha256Hex(exp.wav_bytes);
        try field_tracks.append(scratch, .{
            .id = std.meta.stringToEnum(FieldTrackId, exp.track.id) orelse return error.InvalidFieldTrackId,
            .path = exp.track.path,
            .sample_rate = exp.track.sample_rate,
            .frames = exp.track.frames,
            .loop_start_frame = exp.track.loop_start_frame,
            .volume = exp.track.volume,
            .sha256 = try scratch.dupe(u8, &wav_hex),
        });

        const path = try allocator.dupe(u8, exp.track.path);
        errdefer allocator.free(path);
        const bytes = try allocator.dupe(u8, exp.wav_bytes);
        errdefer allocator.free(bytes);
        try wavs.append(allocator, .{ .relative_path = path, .bytes = bytes });
    }

    return .{
        .field_zon = try zon.stringifyAlloc(allocator, .{
            .schema = "suikoden-field-audio/6",
            .tracks = field_tracks.items,
        }),
        .wavs = try wavs.toOwnedSlice(allocator),
    };
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

test "validateCommonCues rejects empty, duplicate, and unknown cues" {
    try std.testing.expectError(error.UnqualifiedCommonSoundInventory, validateCommonCues(&.{}));
    try std.testing.expectError(error.UnqualifiedCommonSoundInventory, validateCommonCues(&.{ 0x501, 0x501 }));
    try std.testing.expectError(error.UnqualifiedCommonSoundInventory, validateCommonCues(&.{ 0x501, 0x505 }));
    try std.testing.expectError(error.UnqualifiedCommonSoundInventory, validateCommonCues(&.{0x5a1}));

    try validateCommonCues(&.{0x501});
    try validateCommonCues(&.{ 0x501, 0x52a });
    try validateCommonCues(&.{ 0x52a, 0x501 });
    try validateCommonCues(&.{ 0x501, 0x508, 0x50b, 0x52a, 0x813 });
}

fn readRepoFileForTest(io: std.Io, allocator: std.mem.Allocator, rel_path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(
        io,
        rel_path,
        allocator,
        .limited(4 * 1024 * 1024),
    ) catch blk: {
        const parent_path = try std.fmt.allocPrint(allocator, "../{s}", .{rel_path});
        defer allocator.free(parent_path);
        break :blk std.Io.Dir.cwd().readFileAlloc(
            io,
            parent_path,
            allocator,
            .limited(4 * 1024 * 1024),
        );
    };
}

test "catalog lookup helpers reject missing and ambiguous rows" {
    const allocator = std.testing.allocator;
    const sample =
        \\[
        \\  {"path": "DATA/00_INIT/A.VA", "lba": 100, "size": 512},
        \\  {"path": "DATA/01_AREA/A.VA", "lba": 100, "size": 512},
        \\  {"path": "DATA/02_AREA/B.VB", "lba": 200, "size": 1024}
        \\]
    ;
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, sample, .{});
    defer parsed.deinit();
    const rows = parsed.value.array.items;

    try std.testing.expectError(error.CatalogRowMissing, lookupCatalogSuffix(rows, "/MISSING.BIN"));
    try std.testing.expectError(error.CatalogRowAmbiguous, lookupCatalogSuffix(rows, "/A.VA"));
    const b_row = try lookupCatalogSuffix(rows, "/B.VB");
    try std.testing.expectEqual(@as(u64, 200), b_row.lba);
    try std.testing.expectEqual(@as(u64, 1024), b_row.size);

    try std.testing.expectError(error.CatalogRowMissing, lookupCatalogByExtent(rows, 999, 512));
    try std.testing.expectError(error.CatalogRowAmbiguous, lookupCatalogByExtent(rows, 100, 512));
    const b_path = try lookupCatalogByExtent(rows, 200, 1024);
    try std.testing.expectEqualStrings("DATA/02_AREA/B.VB", b_path);
}

test "exportSounds matches export_dice_audio.py byte-for-byte for all 5 common cues" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var empty_env = std.process.Environ.Map.init(allocator);
    defer empty_env.deinit();

    var image = disc.resolve(.{
        .io = io,
        .allocator = allocator,
        .environ = &empty_env,
    }, null) catch return;
    defer {
        image.close(io);
        allocator.free(image.path);
    }

    const catalog_bytes = readRepoFileForTest(io, allocator, "kit/data/catalogs/extracted/iso_files.json") catch return;
    defer allocator.free(catalog_bytes);

    var out5 = try exportSounds(io, allocator, &image, catalog_bytes, &.{ 0x501, 0x508, 0x50b, 0x52a, 0x813 });
    defer out5.deinit(allocator);

    try std.testing.expectEqualStrings("suikoden-battle-sfx/5", out5.schema);
    try std.testing.expect(std.mem.indexOf(u8, out5.manifest, ".schema = \"suikoden-battle-sfx/5\"") != null);
    try std.testing.expectEqual(@as(usize, 6), out5.sources.len);
    try std.testing.expectEqual(@as(u16, 0x4b), out5.sources[5].request);
    try std.testing.expectEqualStrings("DATA/03_SHIRO/CHIN.VA", out5.sources[5].va_file);
    try std.testing.expectEqualStrings("DATA/03_SHIRO/CHIN.VB", out5.sources[5].vb_file);

    const ExpectedWav = struct { id: u16, path: []const u8, len: usize, sha256: []const u8 };
    const expected = [_]ExpectedWav{
        .{ .id = 0x501, .path = "0501.wav", .len = 12364, .sha256 = "b0327141dc04cd27ac1e3600f5e79e5cf6fcbbad663354ddf3b52e1d6dcad8fb" },
        .{ .id = 0x508, .path = "0508.wav", .len = 154128, .sha256 = "badc1a4d73f1f1cf4251a11f11d97d25518b4ad5a76d65d0c5a398654615af5e" },
        .{ .id = 0x50b, .path = "050b.wav", .len = 190444, .sha256 = "67e0246058eec8030a39ad46fa91b15b7477a3db365452f908acacc248fd2481" },
        .{ .id = 0x52a, .path = "052a.wav", .len = 304236, .sha256 = "f88bf64a7d6aebb4e9a5bf923bf7dcdea50de72d55566ac2eaf3b9dbe578bd0e" },
        .{ .id = 0x813, .path = "0813.wav", .len = 35324, .sha256 = "226b220a4510040aceca67a92bae74cdd6980c31f132e27dcb1a525062f560c2" },
        .{ .id = 0x5a1, .path = "05a1.wav", .len = 131220, .sha256 = "bd6644840811f20f58307720b203144a8eb7e48ef53ff3e121daa7e18e918be5" },
    };
    try std.testing.expectEqual(expected.len, out5.cues.len);
    try std.testing.expectEqual(expected.len, out5.wavs.len);
    for (expected, out5.cues, out5.wavs) |exp, cue, wav| {
        try std.testing.expectEqual(exp.id, cue.id);
        try std.testing.expectEqualStrings(exp.path, cue.path);
        try std.testing.expectEqualStrings(exp.path, wav.relative_path);
        try std.testing.expectEqual(exp.len, wav.bytes.len);
        try std.testing.expectEqualStrings(exp.sha256, &cue.sha256);
        try std.testing.expectEqualStrings(exp.sha256, &identity.sha256Hex(wav.bytes));
    }

    // Verify caller order is preserved rather than sorted.
    var reversed = try exportSounds(io, allocator, &image, catalog_bytes, &.{ 0x52a, 0x501 });
    defer reversed.deinit(allocator);
    try std.testing.expectEqualStrings("suikoden-battle-sfx/4", reversed.schema);
    try std.testing.expectEqual(@as(usize, 3), reversed.cues.len);
    try std.testing.expectEqual(@as(u16, 0x52a), reversed.cues[0].id);
    try std.testing.expectEqual(@as(u16, 0x501), reversed.cues[1].id);
    try std.testing.expectEqual(@as(u16, 0x5a1), reversed.cues[2].id);
}

test "compileDice matches export_dice_audio.py byte-for-byte on live disc" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var empty_env = std.process.Environ.Map.init(allocator);
    defer empty_env.deinit();

    var image = disc.resolve(.{
        .io = io,
        .allocator = allocator,
        .environ = &empty_env,
    }, null) catch return;
    defer {
        image.close(io);
        allocator.free(image.path);
    }

    const catalog_bytes = readRepoFileForTest(io, allocator, "kit/data/catalogs/extracted/iso_files.json") catch return;
    defer allocator.free(catalog_bytes);

    var out = try compileDice(io, allocator, &image, catalog_bytes);
    defer out.deinit(allocator);

    try std.testing.expect(std.mem.indexOf(u8, out.dice_zon, ".schema = \"suikoden-dice-audio/1\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.dice_zon, ".id = .area_b") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.dice_zon, ".id = .dice") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.sfx_zon, ".schema = \"suikoden-battle-sfx/4\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.provenance_zon, ".schema = \"suikoden-dice-audio-proof/1\"") != null);

    const ExpectedWav = struct { path: []const u8, len: usize, sha256: []const u8 };
    const expected_wavs = [_]ExpectedWav{
        .{ .path = "area_b.wav", .len = 14680108, .sha256 = "167a116c16b315256c4135497a7d346854643ca5405bd24bef4409cf454cbbad" },
        .{ .path = "dice.wav", .len = 13074476, .sha256 = "aed620cf2b571cc9967aaa64d7f49219647cf489152ef7b3390466239028295b" },
        .{ .path = "sfx/0501.wav", .len = 12364, .sha256 = "b0327141dc04cd27ac1e3600f5e79e5cf6fcbbad663354ddf3b52e1d6dcad8fb" },
        .{ .path = "sfx/052a.wav", .len = 304236, .sha256 = "f88bf64a7d6aebb4e9a5bf923bf7dcdea50de72d55566ac2eaf3b9dbe578bd0e" },
        .{ .path = "sfx/05a1.wav", .len = 131220, .sha256 = "bd6644840811f20f58307720b203144a8eb7e48ef53ff3e121daa7e18e918be5" },
    };
    try std.testing.expectEqual(expected_wavs.len, out.wavs.len);
    for (expected_wavs, out.wavs) |exp, wav| {
        try std.testing.expectEqualStrings(exp.path, wav.relative_path);
        try std.testing.expectEqual(exp.len, wav.bytes.len);
        try std.testing.expectEqualStrings(exp.sha256, &identity.sha256Hex(wav.bytes));
    }
}

test "exportFoundingXa and compileFieldAudio match Python oracle byte-for-byte on live disc" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var empty_env = std.process.Environ.Map.init(allocator);
    defer empty_env.deinit();

    var image = disc.resolve(.{
        .io = io,
        .allocator = allocator,
        .environ = &empty_env,
    }, null) catch return;
    defer {
        image.close(io);
        allocator.free(image.path);
    }

    var disc_arena = std.heap.ArenaAllocator.init(allocator);
    defer disc_arena.deinit();

    var raw_image = disc.resolveRaw(.{
        .io = io,
        .allocator = disc_arena.allocator(),
        .environ = &empty_env,
    }, null) catch return;
    defer raw_image.close(io);

    const catalog_bytes = readRepoFileForTest(io, allocator, "kit/data/catalogs/extracted/iso_files.json") catch return;
    defer allocator.free(catalog_bytes);

    // Direct exportFoundingXa check.
    {
        const parsed = try std.json.parseFromSlice(std.json.Value, allocator, catalog_bytes, .{});
        defer parsed.deinit();
        var xa = try exportFoundingXa(io, allocator, &raw_image, parsed.value.array.items);
        defer xa.deinit(allocator);

        try std.testing.expectEqual(@as(u64, 4632768), xa.frames);
        try std.testing.expectEqual(@as(usize, 44 + 4632768 * 4), xa.wav_bytes.len);
        try std.testing.expectEqual(@as(u64, 0), xa.first_sector);
        try std.testing.expectEqual(@as(u64, 18376), xa.last_sector);
        try std.testing.expectEqual(@as(usize, 2298), xa.sector_count);
        try std.testing.expectEqualStrings(
            "cd6f6c04f6ec1d436235e7a2cae795960d67b318eecaa22856d56ed552c6ddda",
            &xa.sha256,
        );
        try std.testing.expectEqualStrings(
            "68c244fe9733abf82259cd59e74388200b50a72dff98a6f73c056f793b406f14",
            &xa.pcm_sha256,
        );
        try std.testing.expectEqualStrings(
            "bee3ee7d3d19a806fd29ed2d7de9389682becd0262d72e98bb72d3a432fe28a5",
            &xa.raw_sector_sha256,
        );
    }

    // Full compileFieldAudio check (`audio/field.zon` suikoden-field-audio/6 + 8 WAVs).
    var field = try compileFieldAudio(io, allocator, &image, &raw_image, catalog_bytes);
    defer field.deinit(allocator);

    try std.testing.expect(std.mem.indexOf(u8, field.field_zon, ".schema = \"suikoden-field-audio/6\"") != null);

    const ExpectedFieldWav = struct { path: []const u8, frames: u64, sha256: []const u8 };
    const expected_field = [_]ExpectedFieldWav{
        .{ .path = "area_b.wav", .frames = 3670016, .sha256 = "167a116c16b315256c4135497a7d346854643ca5405bd24bef4409cf454cbbad" },
        .{ .path = "ruins.wav", .frames = 4128768, .sha256 = "6aea3edd0b000e698cc0aab26c5472223f152d97343ebb48472848962a61672e" },
        .{ .path = "lakeshore.wav", .frames = 2523136, .sha256 = "89cd652044d469e80e8e98480dc1d9cfe96e69258caf8188f828ac79814f4da7" },
        .{ .path = "headquarters.wav", .frames = 6365184, .sha256 = "1e5b3d2c3f23f023cd0217278041f1d24f5d14c58fc744f7b3fb31eb04faec04" },
        .{ .path = "founding.wav", .frames = 4632768, .sha256 = "cd6f6c04f6ec1d436235e7a2cae795960d67b318eecaa22856d56ed552c6ddda" },
        .{ .path = "infiltration.wav", .frames = 1204224, .sha256 = "5fa758611f7c0adefadea8bbed627bbbbba57ec2e15b87d05512d64d5abb7e57" },
        .{ .path = "mansion.wav", .frames = 5218304, .sha256 = "717c0acdc7bebbafd61fd376bee28a136f8642f9d77327cfdef5c703ad45c622" },
        .{ .path = "wheel.wav", .frames = 1892352, .sha256 = "605b43026bd7c6e9445154766e9906aee965708fc47d462f93dd6590fc7a6416" },
    };
    try std.testing.expectEqual(expected_field.len, field.wavs.len);
    for (expected_field, field.wavs) |exp, wav| {
        try std.testing.expectEqualStrings(exp.path, wav.relative_path);
        try std.testing.expectEqual(@as(usize, 44 + exp.frames * 4), wav.bytes.len);
        try std.testing.expectEqualStrings(exp.sha256, &identity.sha256Hex(wav.bytes));
    }
}
