//! Native defeat-audio compiler -- the Zig counterpart of
//! `kit/tools/export_defeat_audio.py` over `xa_decode.py`'s strict
//! stereo 4-bit CD-XA decoder. The Python exporter stays the reference
//! oracle; `make test-defeat-audio-compiler` regenerates the reference
//! from the same disc and `cmp`s the WAV (pure decoded PCM) plus both
//! JSON documents byte-for-byte.
//!
//! This is the pipeline's Form 2 consumer, and the only path that needs
//! the RAW MODE2/2352 image (`disc.resolveRaw`, ported at P0): CD-XA
//! audio lives in Form 2 sectors whose 2324-byte user field the logical
//! stream cannot express. The binding is pinned like every other
//! semantic exporter: GAMEOVER.BIN's initializer words, the MAIN.EXE
//! consumer words, the CD-XA descriptor at 0x80164E48, and the LBA table
//! at 0x801655F8.
//!
//! The XA decode is strict: parameter copies must agree, predictor
//! filters and shifts are range-checked, the per-channel history
//! continues across columns, groups and sectors, and a failing sector
//! restores the history it had before that sector.

const std = @import("std");
const iso = @import("catalog.zig");
const audio = @import("audio.zig");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const items = @import("items.zig");
const ps1 = @import("ps1_release.zig");
const zon = @import("zon_fmt.zig");

pub const raw_sector_bytes = 2352;
pub const xa_payload_bytes = 2324;
pub const xa_group_bytes = 128;
pub const xa_groups_per_sector = 18;
const decoder_version = "xa-stereo-4bit-v2";
pub const xa_decoder_version = decoder_version;
const gameover_path_suffix = "/GAMEOVER.BIN";
const xa_path_suffix = "/XA1.";

/// `xa_decode.FILTERS` (same coefficient pairs as the SPU path).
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
    CatalogRowMissing,
    CatalogRowInvalid,
    InitializerChanged,
    ConsumerChanged,
    DescriptorChanged,
    BindingChanged,
    RawImageRequired,
    IncompleteXaSource,
    InvalidXaSector,
    InvalidXaGroup,
    UnsupportedXaPredictor,
    ChannelWithoutBoundary,
    ValueKindUnsupported,
    OutOfMemory,
};

const consumer_words = [18]struct { addr: u32, word: u32 }{
    .{ .addr = 0x800C080C, .word = 0x800C5044 },
    .{ .addr = 0x800C5048, .word = 0x0C0318DD },
    .{ .addr = 0x800C6390, .word = 0x000210C0 },
    .{ .addr = 0x800C6398, .word = 0x24214E31 },
    .{ .addr = 0x800C63A0, .word = 0x90220000 },
    .{ .addr = 0x800C63B4, .word = 0x34020303 },
    .{ .addr = 0x800C63C4, .word = 0xA0209C90 },
    .{ .addr = 0x800C642C, .word = 0x34040002 },
    .{ .addr = 0x800C6510, .word = 0xA0239120 },
    .{ .addr = 0x800C6534, .word = 0x3042000F },
    .{ .addr = 0x800C65A8, .word = 0x242155F8 },
    .{ .addr = 0x800C65C0, .word = 0x8C230000 },
    .{ .addr = 0x800C65D0, .word = 0x3C021000 },
    .{ .addr = 0x800C6610, .word = 0xA0209BED },
    .{ .addr = 0x800C8CDC, .word = 0x0082202B },
    .{ .addr = 0x800C8CF4, .word = 0x14400021 },
    .{ .addr = 0x800C8D6C, .word = 0x0C031C29 },
    .{ .addr = 0x800C8D70, .word = 0x34040005 },
};

// The pinned CD-XA descriptor at MAIN 0x80164E48.
const descriptor_packed: u8 = 0x12;
const descriptor_volume: u8 = 80;
const descriptor_duration: u32 = 0x10000300;

const Binding = struct {
    command: u32,
    file: []const u8,
    lba: u32,
    source_bytes: u64,
    file_number: u8,
    channel: u8,
    volume: u8,
    timeout_ticks: u32,
    initializer: struct {
        file: []const u8,
        lba: u64,
        size: u64,
        sha256: [64]u8,
    },
};

fn catalogRow(entries: []const iso.CatalogEntry, suffix: []const u8, lba: ?u64) !iso.CatalogEntry {
    for (entries) |entry| {
        if (entry.dir or !std.mem.endsWith(u8, entry.path, suffix)) continue;
        if (lba == null or entry.lba == lba.?) return entry;
    }
    return error.CatalogRowMissing;
}

/// `export_defeat_audio.contract`: the pinned game-over XA request.
fn contract(io: std.Io, allocator: std.mem.Allocator, image: anytype, body: []const u8, layout: ps1.MainLayout, catalog: []const iso.CatalogEntry) !Binding {
    const gameover = try catalogRow(catalog, gameover_path_suffix, null);
    const raw = try image.extract(io, allocator, gameover.lba, gameover.size);
    if (layout.id == .north_america_1_1) {
        const pinned = [_]struct { offset: u32, word: u32 }{
            .{ .offset = 0x0000, .word = 0x800100B0 },
            .{ .offset = 0x0004, .word = 0x800100D8 },
            .{ .offset = 0x00C0, .word = 0x0C004530 },
            .{ .offset = 0x14D4, .word = 0x3C02800C },
            .{ .offset = 0x14D8, .word = 0x34424FE0 },
            .{ .offset = 0x14E4, .word = 0x0040F809 },
            .{ .offset = 0x14E8, .word = 0x34040303 },
        };
        for (pinned) |pin| {
            if (pin.offset + 4 > raw.len) return error.SourceShort;
            if (std.mem.readInt(u32, raw[pin.offset..][0..4], .little) != pin.word) return error.InitializerChanged;
        }
        for (consumer_words) |pin| {
            if (pin.addr < items.main_base) return error.PointerOutsideSource;
            const offset: usize = @intCast(pin.addr - items.main_base);
            if (offset + 4 > body.len) return error.SourceShort;
            if (std.mem.readInt(u32, body[offset..][0..4], .little) != pin.word) return error.ConsumerChanged;
        }
    } else {
        const req = layout.gameover_request_offset;
        const dispatch_back: u32 = if (layout.id == .japan_original) 0x24 else 0x14;
        if (req < dispatch_back or req + 4 > raw.len) return error.SourceShort;
        const dispatch_word = @as(u32, 0x34420000) | layout.gameover_dispatch_lo;
        if (std.mem.readInt(u32, raw[req - dispatch_back ..][0..4], .little) != 0x3C02800C or
            std.mem.readInt(u32, raw[req - (dispatch_back - 4) ..][0..4], .little) != dispatch_word or
            std.mem.readInt(u32, raw[req - 0x04 ..][0..4], .little) != 0x0040F809 or
            std.mem.readInt(u32, raw[req..][0..4], .little) != 0x34040303)
        {
            return error.InitializerChanged;
        }
    }
    // The CD-XA descriptor: packed, volume, a reserved halfword, duration.
    const descriptor_offset: usize = @intCast(layout.data(0x80164E48) - items.main_base);
    if (descriptor_offset + 8 > body.len) return error.SourceShort;
    const packed_byte = body[descriptor_offset];
    const volume_byte = body[descriptor_offset + 1];
    const duration = std.mem.readInt(u32, body[descriptor_offset + 4 ..][0..4], .little);
    if (packed_byte != descriptor_packed or volume_byte != descriptor_volume or duration != descriptor_duration) {
        return error.DescriptorChanged;
    }
    const lba_table_addr: u32 = layout.data(0x801655F8) + 4 * @as(u32, packed_byte >> 4);
    if (lba_table_addr < items.main_base) return error.PointerOutsideSource;
    const lba_offset: usize = @intCast(lba_table_addr - items.main_base);
    const lba = std.mem.readInt(u32, body[lba_offset..][0..4], .little);
    const entry = try catalogRow(catalog, xa_path_suffix, lba);
    return .{
        .command = 0x303,
        .file = entry.path,
        .lba = lba,
        .source_bytes = entry.size,
        .file_number = 1,
        .channel = packed_byte & 15,
        .volume = volume_byte,
        .timeout_ticks = duration & 0x0FFFFFFF,
        .initializer = .{
            .file = gameover.path,
            .lba = gameover.lba,
            .size = gameover.size,
            .sha256 = identity.sha256Hex(raw),
        },
    };
}

/// `xa_decode.XADecoder`: strict stereo 4-bit sound groups, history kept
/// across columns, groups and sectors of one stream.
pub const XaDecoder = struct {
    /// latest/previous for channels 0 and 1.
    s: [4]i32 = .{ 0, 0, 0, 0 },

    pub fn decodeGroup(self: *XaDecoder, allocator: std.mem.Allocator, group: []const u8, left: *std.ArrayList(i16), right: *std.ArrayList(i16)) !void {
        if (group.len != xa_group_bytes) return error.InvalidXaGroup;
        if (!std.mem.eql(u8, group[0..4], group[4..8]) or !std.mem.eql(u8, group[8..12], group[12..16])) {
            return error.InvalidXaGroup;
        }
        const params = group[4..12];
        for (params) |param| {
            if (param >> 4 >= filters.len or param & 15 > 12) return error.UnsupportedXaPredictor;
        }
        const before = self.s;
        errdefer self.s = before;
        for (0..4) |column| {
            for (0..2) |channel| {
                const param = params[column * 2 + channel];
                const filter = filters[param >> 4];
                const shift: u5 = @intCast(12 - (param & 15));
                var latest = self.s[channel * 2];
                var previous = self.s[channel * 2 + 1];
                var byte_index: usize = 16 + column;
                while (byte_index < xa_group_bytes) : (byte_index += 4) {
                    const nibble = (group[byte_index] >> @intCast(channel * 4)) & 15;
                    const signed: i32 = if (nibble & 8 != 0) @as(i32, nibble) - 16 else @as(i32, nibble);
                    var sample: i32 = (signed << shift) + ((latest * filter[0] + previous * filter[1] + 32) >> 6);
                    if (sample > 32767) {
                        sample = 32767;
                    } else if (sample < -32768) {
                        sample = -32768;
                    }
                    (if (channel == 0) left else right).append(allocator, @intCast(sample)) catch return error.OutOfMemory;
                    previous = latest;
                    latest = sample;
                }
                self.s[channel * 2] = latest;
                self.s[channel * 2 + 1] = previous;
            }
        }
    }

    pub fn decodeSector(self: *XaDecoder, allocator: std.mem.Allocator, payload: []const u8) !struct { left: []i16, right: []i16 } {
        if (payload.len != xa_payload_bytes) return error.InvalidXaSector;
        const before = self.s;
        var left: std.ArrayList(i16) = .empty;
        errdefer left.deinit(allocator);
        var right: std.ArrayList(i16) = .empty;
        errdefer right.deinit(allocator);
        for (0..xa_groups_per_sector) |group| {
            self.decodeGroup(allocator, payload[group * xa_group_bytes ..][0..xa_group_bytes], &left, &right) catch |err| {
                self.s = before;
                return err;
            };
        }
        return .{ .left = try left.toOwnedSlice(allocator), .right = try right.toOwnedSlice(allocator) };
    }
};

pub const XaChannelSpec = struct {
    lba: u32,
    source_bytes: u64,
    file_number: u8,
    channel: u8,
};

pub const DecodedXa = struct {
    pcm: []u8,
    selected: []u64,
    compressed: []u8,
};

/// `export_defeat_audio.decode_channel`: the Form 2 raw-sector walk, shared
/// across CD-XA streams (defeat and founding).
pub fn decodeXaChannel(io: std.Io, allocator: std.mem.Allocator, raw_image: *disc.Image, spec: XaChannelSpec) !DecodedXa {
    if (raw_image.geometry.sector_bytes != raw_sector_bytes) return error.RawImageRequired;
    const sectors = spec.source_bytes / 2048;
    if (sectors == 0) return error.IncompleteXaSource;
    const raw = try allocator.alloc(u8, sectors * raw_sector_bytes);
    defer allocator.free(raw);
    const read = raw_image.file.readPositionalAll(io, raw, @as(u64, spec.lba) * raw_sector_bytes) catch return error.IncompleteXaSource;
    if (read != raw.len) return error.IncompleteXaSource;

    var decoder = XaDecoder{};
    var samples: std.ArrayList(u8) = .empty;
    errdefer samples.deinit(allocator);
    var selected: std.ArrayList(u64) = .empty;
    errdefer selected.deinit(allocator);
    var compressed: std.ArrayList(u8) = .empty;
    errdefer compressed.deinit(allocator);
    var ended = false;
    for (0..sectors) |sector| {
        const data = raw[sector * raw_sector_bytes ..][0..raw_sector_bytes];
        if (data[16] != spec.file_number or data[17] != spec.channel or data[18] & 4 == 0) {
            continue;
        }
        if (ended or
            !std.mem.eql(u8, data[0..12], &disc.mode2_sync) or data[15] != 2 or
            !std.mem.eql(u8, data[16..20], data[20..24]) or data[18] & 0x64 != 0x64 or data[19] != 1)
        {
            return error.InvalidXaSector;
        }
        try selected.append(allocator, sector);
        try compressed.appendSlice(allocator, data);
        const decoded = try decoder.decodeSector(allocator, data[24 .. 24 + xa_payload_bytes]);
        defer allocator.free(decoded.left);
        defer allocator.free(decoded.right);
        if (decoded.left.len != decoded.right.len) return error.InvalidXaSector;
        for (decoded.left, decoded.right) |left_sample, right_sample| {
            var pair: [4]u8 = undefined;
            std.mem.writeInt(i16, pair[0..2], left_sample, .little);
            std.mem.writeInt(i16, pair[2..4], right_sample, .little);
            try samples.appendSlice(allocator, &pair);
        }
        ended = data[18] & 0x80 != 0;
    }
    if (selected.items.len == 0 or !ended) return error.ChannelWithoutBoundary;
    return .{
        .pcm = try samples.toOwnedSlice(allocator),
        .selected = try selected.toOwnedSlice(allocator),
        .compressed = try compressed.toOwnedSlice(allocator),
    };
}

fn decodeChannel(io: std.Io, allocator: std.mem.Allocator, raw_image: *disc.Image, binding: *const Binding) !DecodedXa {
    return decodeXaChannel(io, allocator, raw_image, .{
        .lba = binding.lba,
        .source_bytes = binding.source_bytes,
        .file_number = binding.file_number,
        .channel = binding.channel,
    });
}

pub const Output = struct {
    wav: []const u8,
    packet: []const u8,
    provenance: []const u8,
};

/// Compile the game-over candidate straight off the disc: the logical
/// image supplies GAMEOVER.BIN and MAIN.EXE; the raw MODE2/2352 image
/// (already resolved by the caller through `disc.resolveRaw`) supplies the
/// XA Form 2 sectors.
pub fn compile(io: std.Io, allocator: std.mem.Allocator, image: anytype, raw_image: *disc.Image, catalog: []const iso.CatalogEntry) !Output {
    const exe = try ps1.executables(io, allocator, image, catalog);
    defer exe.deinit(allocator);
    const layout = try ps1.MainLayout.forRelease(exe.profile.id);
    const binding = try contract(io, allocator, image, exe.main.body, layout, catalog);
    const decoded = try decodeChannel(io, allocator, raw_image, &binding);

    var wav: std.ArrayList(u8) = .empty;
    defer wav.deinit(allocator);
    try audio.writeWav(allocator, &wav, 37800, decoded.pcm);
    const wav_bytes = try wav.toOwnedSlice(allocator);

    const wav_hex = identity.sha256Hex(wav_bytes);
    const packet = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-defeat-audio/1",
        .id = @as(enum { defeat }, .defeat),
        .path = "defeat.wav",
        .sample_rate = 37800,
        .frames = decoded.pcm.len / 4,
        .volume = binding.volume,
        .repeat = false,
        .sha256 = try allocator.dupe(u8, &wav_hex),
    });

    const compressed_hex = identity.sha256Hex(decoded.compressed);
    const pcm_hex = identity.sha256Hex(decoded.pcm);
    const provenance = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-defeat-audio-proof/1",
        .status = "candidate; listening and promotion pending",
        .binding = .{
            .command = binding.command,
            .file = binding.file,
            .lba = binding.lba,
            .source_bytes = binding.source_bytes,
            .file_number = binding.file_number,
            .channel = binding.channel,
            .volume = binding.volume,
            .repeat = false,
            .timeout_ticks = binding.timeout_ticks,
            .initializer = .{
                .file = binding.initializer.file,
                .lba = binding.initializer.lba,
                .size = binding.initializer.size,
                .sha256 = try allocator.dupe(u8, &binding.initializer.sha256),
            },
        },
        .source_sectors = decoded.selected,
        .raw_sector_sha256 = try allocator.dupe(u8, &compressed_hex),
        .decoder = decoder_version,
        .pcm_sha256 = try allocator.dupe(u8, &pcm_hex),
        .scope = "Source selection and PCM; exact CD/device/fade timing remains open.",
    });

    return .{
        .wav = wav_bytes,
        .packet = packet,
        .provenance = provenance,
    };
}

test "xa group decodes signed nibbles with filter history" {
    const allocator = std.testing.allocator;
    var group: [xa_group_bytes]u8 = @splat(0);
    // params: filter 0, shift 12 for every column/channel; copies agree.
    for (0..4) |i| group[i] = 0x0C;
    for (0..8) |i| group[4 + i] = 0x0C;
    for (0..4) |i| group[12 + i] = 0x0C;
    // Column 0, both channels: low nibble 5 -> 5; high nibble 8 -> -8.
    group[16] = 0x85;
    var decoder = XaDecoder{};
    var left: std.ArrayList(i16) = .empty;
    defer left.deinit(allocator);
    var right: std.ArrayList(i16) = .empty;
    defer right.deinit(allocator);
    try decoder.decodeGroup(allocator, &group, &left, &right);
    try std.testing.expectEqual(@as(i16, 5), left.items[0]);
    try std.testing.expectEqual(@as(i16, -8), right.items[0]);
    // The remaining bytes of the four columns decode their own nibbles:
    // 4 columns x 28 bytes = 112 samples per channel per group.
    try std.testing.expectEqual(@as(usize, 112), left.items.len);
    try std.testing.expectEqual(@as(usize, 112), right.items.len);
}

test "xa predictor applies coefficients with pre-shift rounding" {
    const allocator = std.testing.allocator;
    var group: [xa_group_bytes]u8 = @splat(0);
    // Filter 1 (60, 0), shift 12: sample = nibble + ((latest*60 + 32) >> 6).
    for (0..4) |i| group[i] = 0x1C;
    for (0..8) |i| group[4 + i] = 0x1C;
    for (0..4) |i| group[12 + i] = 0x1C;
    group[16] = 0x02; // channel 0 nibble 2; channel 1 nibble 0
    var decoder = XaDecoder{};
    var left: std.ArrayList(i16) = .empty;
    defer left.deinit(allocator);
    var right: std.ArrayList(i16) = .empty;
    defer right.deinit(allocator);
    try decoder.decodeGroup(allocator, &group, &left, &right);
    // First sample: 2. Second byte 0x03: nibble 3 + (2*60+32)>>6 = 3+2 = 5.
    group[20] = 0x03;
    var decoder2 = XaDecoder{};
    var left2: std.ArrayList(i16) = .empty;
    defer left2.deinit(allocator);
    var right2: std.ArrayList(i16) = .empty;
    defer right2.deinit(allocator);
    try decoder2.decodeGroup(allocator, &group, &left2, &right2);
    try std.testing.expectEqual(@as(i16, 2), left2.items[0]);
    try std.testing.expectEqual(@as(i16, 5), left2.items[1]);
}

test "xa group rejects disagreeing parameter copies" {
    const allocator = std.testing.allocator;
    var group: [xa_group_bytes]u8 = @splat(0);
    for (0..4) |i| group[i] = 0x0C;
    for (0..8) |i| group[4 + i] = 0x0D;
    var decoder = XaDecoder{};
    var left: std.ArrayList(i16) = .empty;
    defer left.deinit(allocator);
    var right: std.ArrayList(i16) = .empty;
    defer right.deinit(allocator);
    try std.testing.expectError(error.InvalidXaGroup, decoder.decodeGroup(allocator, &group, &left, &right));
}

test "xa sector restores predictor history when a later sound group fails" {
    const allocator = std.testing.allocator;
    const initial: [4]i32 = .{ 123, -45, 678, -90 };

    // Build a sector payload whose first two groups are valid and carry non-zero
    // samples so they mutate decoder.s away from `initial`.
    var payload: [xa_payload_bytes]u8 = @splat(0);
    for (0..xa_groups_per_sector) |g| {
        const grp = payload[g * xa_group_bytes ..][0..xa_group_bytes];
        @memset(grp[0..16], 0x1C); // filter 1, shift 12, matching copies
        grp[16] = 0x73; // non-zero left/right nibbles
        grp[20] = 0x95;
    }

    // Corrupt group 3 with disagreeing parameter copies -> InvalidXaGroup.
    var bad_copy = payload;
    bad_copy[3 * xa_group_bytes] = 0x0C;
    var dec_copy = XaDecoder{ .s = initial };
    try std.testing.expectError(error.InvalidXaGroup, dec_copy.decodeSector(allocator, &bad_copy));
    try std.testing.expectEqual(initial, dec_copy.s);

    // Corrupt group 5 with unsupported filter (5 >= filters.len) -> UnsupportedXaPredictor.
    var bad_filter = payload;
    @memset(bad_filter[5 * xa_group_bytes ..][0..16], 0x5C);
    var dec_filter = XaDecoder{ .s = initial };
    try std.testing.expectError(error.UnsupportedXaPredictor, dec_filter.decodeSector(allocator, &bad_filter));
    try std.testing.expectEqual(initial, dec_filter.s);

    // Corrupt group 7 with unsupported shift (13 > 12) -> UnsupportedXaPredictor.
    var bad_shift = payload;
    @memset(bad_shift[7 * xa_group_bytes ..][0..16], 0x0D);
    var dec_shift = XaDecoder{ .s = initial };
    try std.testing.expectError(error.UnsupportedXaPredictor, dec_shift.decodeSector(allocator, &bad_shift));
    try std.testing.expectEqual(initial, dec_shift.s);

    // Sanity check: the uncorrupted payload succeeds and actually changes decoder.s.
    var dec_ok = XaDecoder{ .s = initial };
    const ok = try dec_ok.decodeSector(allocator, &payload);
    defer allocator.free(ok.left);
    defer allocator.free(ok.right);
    try std.testing.expect(!std.mem.eql(i32, &initial, &dec_ok.s));
}
