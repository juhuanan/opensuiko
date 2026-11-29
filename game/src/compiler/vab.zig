//! Native VAB/VAG sample compiler -- the Zig counterpart of
//! `kit/tools/vag_extract.py`'s version-6 size-table splitter, using the
//! already-native SPU ADPCM decoder from `audio.zig`. The Python test
//! oracle regenerates the three reference banks from the disc and cmp's
//! every mono WAV (`make test-vab-compiler`).
//!
//! VAB sample extents come from the version-6 `pBAV` size table, never
//! from ADPCM loop flags: 128 program slots, `ps` occupied 512-byte tone
//! blocks, then `vs + 1` halfword units (sentinel 0 followed by VAG sizes
//! in 8-byte units). The units must consume the VB body exactly.

const std = @import("std");
const audio = @import("audio.zig");
const identity = @import("identity.zig");
const metadata = @import("vab_metadata.zig");

const Bank = struct {
    name: []const u8,
    va_path: []const u8,
    vb_path: []const u8,
};

const banks = [_]Bank{
    .{ .name = "orch", .va_path = "DATA/00_INIT/ORCH.VA", .vb_path = "DATA/00_INIT/ORCH.VB" },
    .{ .name = "hnk1", .va_path = "DATA/03_SHIRO/HNK1.VA", .vb_path = "DATA/03_SHIRO/HNK1.VB" },
    .{ .name = "hnk2", .va_path = "DATA/03_SHIRO/HNK2.VA", .vb_path = "DATA/03_SHIRO/HNK2.VB" },
};

const prog_off = metadata.prog_off;
const prog_size = metadata.prog_size;
const prog_slots = metadata.prog_slots;
const tone_base = metadata.tone_base;
const tone_stride = metadata.tone_stride;
const tone_size = metadata.tone_size;

pub const Error = error{
    SourceShort,
    CatalogRowMissing,
    CatalogRowAmbiguous,
    InvalidVabHeader,
    InvalidVabSizeTable,
    InvalidVagExtent,
    VabBodyMismatch,
    InvalidToneTable,
    InvalidToneReference,
    OutOfMemory,
};

pub const WavFile = struct {
    relative_path: []const u8,
    bytes: []const u8,
};

pub const Output = struct { wavs: []WavFile };

fn catalogEntry(catalog: []const std.json.Value, path: []const u8) !struct { lba: u64, size: u64 } {
    var found: ?std.json.ObjectMap = null;
    for (catalog) |value| {
        const row = switch (value) {
            .object => |object| object,
            else => return error.CatalogRowMissing,
        };
        const candidate = identity.valueString(row.get("path") orelse return error.CatalogRowMissing) orelse return error.CatalogRowMissing;
        if (!std.mem.eql(u8, candidate, path)) continue;
        if (found != null) return error.CatalogRowAmbiguous;
        found = row;
    }
    const row = found orelse return error.CatalogRowMissing;
    return .{
        .lba = @intCast(identity.valueInt(row.get("lba") orelse return error.CatalogRowMissing) orelse return error.CatalogRowMissing),
        .size = @intCast(identity.valueInt(row.get("size") orelse return error.CatalogRowMissing) orelse return error.CatalogRowMissing),
    };
}

pub const SplitOptions = metadata.SplitOptions;
pub const Vag = metadata.Vag;
pub const VabHeader = metadata.VabHeader;
pub const ProgramAttr = metadata.ProgramAttr;
pub const ToneAttr = metadata.ToneAttr;
pub const splitVabWithOptions = metadata.splitVabWithOptions;
pub const splitVab = metadata.splitVab;
pub const parseHeader = metadata.parseHeader;
pub const parsePrograms = metadata.parsePrograms;
pub const parseToneTable = metadata.parseToneTable;

pub const ParsedVab = struct {
    header: VabHeader,
    samples: [][]i16,
    loops: []audio.AdpcmLoop,
    raw_vags: [][]const u8,
    programs: [prog_slots][]ToneAttr,

    pub fn deinit(self: *ParsedVab, allocator: std.mem.Allocator) void {
        for (self.samples) |sample| allocator.free(sample);
        allocator.free(self.samples);
        allocator.free(self.loops);
        allocator.free(self.raw_vags);
        for (self.programs) |tones| {
            if (tones.len > 0) allocator.free(tones);
        }
    }
};

/// `render_seq.parse_vab_bytes` + `vag_extract.split_vb(..., allow_empty=...)`:
/// validate the VAB header, size table, programs, and tones, slice each raw
/// VAG extent, and decode ADPCM up to the first end-flag block alongside its
/// loop metadata.
pub fn parseVab(allocator: std.mem.Allocator, va: []const u8, vb: []const u8, opts: SplitOptions) !ParsedVab {
    const header = try parseHeader(va);
    const extents = try splitVabWithOptions(allocator, va, vb, opts);
    defer allocator.free(extents);
    const progs = try parsePrograms(va);
    const programs = try parseToneTable(allocator, va, header, &progs);
    errdefer {
        for (programs) |tones| {
            if (tones.len > 0) allocator.free(tones);
        }
    }

    const samples = try allocator.alloc([]i16, extents.len);
    var decoded_count: usize = 0;
    errdefer {
        for (samples[0..decoded_count]) |sample| allocator.free(sample);
        allocator.free(samples);
    }
    const loops = try allocator.alloc(audio.AdpcmLoop, extents.len);
    errdefer allocator.free(loops);
    const raw_vags = try allocator.alloc([]const u8, extents.len);
    errdefer allocator.free(raw_vags);

    for (extents, 0..) |extent, i| {
        const data = vb[extent.offset .. extent.offset + extent.size];
        raw_vags[i] = data;
        const end = audio.adpcmEndOffset(data);
        const decoded = try audio.decodeAdpcmWithLoop(allocator, data[0..end]);
        samples[i] = decoded.samples;
        loops[i] = decoded.loop;
        decoded_count += 1;
    }

    return .{
        .header = header,
        .samples = samples,
        .loops = loops,
        .raw_vags = raw_vags,
        .programs = programs,
    };
}

/// Compile the three VAB banks straight off the disc. Each VAG becomes a
/// mono 44.1 kHz 16-bit WAV, matching `vag_extract.py`.
pub fn compile(io: std.Io, allocator: std.mem.Allocator, image: anytype, catalog_bytes: []const u8) !Output {
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, catalog_bytes, .{});
    const catalog = switch (parsed.value) {
        .array => |array| array.items,
        else => return error.CatalogRowMissing,
    };
    var wavs: std.ArrayList(WavFile) = .empty;
    errdefer wavs.deinit(allocator);
    for (banks) |bank| {
        const va_row = try catalogEntry(catalog, bank.va_path);
        const vb_row = try catalogEntry(catalog, bank.vb_path);
        const va = try image.extract(io, allocator, va_row.lba, va_row.size);
        const vb = try image.extract(io, allocator, vb_row.lba, vb_row.size);
        const extents = try splitVab(allocator, va, vb);
        defer allocator.free(extents);
        for (extents, 0..) |extent, index| {
            const samples = try audio.decodeAdpcm(allocator, vb[extent.offset .. extent.offset + extent.size]);
            defer allocator.free(samples);
            const pcm = try allocator.alloc(u8, samples.len * 2);
            for (samples, 0..) |sample, i| std.mem.writeInt(i16, pcm[i * 2 ..][0..2], sample, .little);
            var wav: std.ArrayList(u8) = .empty;
            defer wav.deinit(allocator);
            try audio.writeWavChannels(allocator, &wav, 44100, 1, pcm);
            try wavs.append(allocator, .{
                .relative_path = try std.fmt.allocPrint(allocator, "samples/{s}/sample{d:0>2}.wav", .{ bank.name, index }),
                .bytes = try wav.toOwnedSlice(allocator),
            });
        }
    }
    return .{ .wavs = try wavs.toOwnedSlice(allocator) };
}

fn syntheticVab() !struct { va: []u8, vb: []u8 } {
    // No programs, two VAGs of 16 bytes each (2 + 2 units).
    const table = 0x20 + 128 * 16;
    const va = try std.testing.allocator.alloc(u8, table + 3 * 2);
    const vb = try std.testing.allocator.alloc(u8, 32);
    @memset(va, 0);
    @memset(vb, 0);
    va[0] = 'p';
    va[1] = 'B';
    va[2] = 'A';
    va[3] = 'V';
    std.mem.writeInt(u32, va[4..8], 6, .little);
    std.mem.writeInt(u16, va[0x16..0x18], 2, .little);
    std.mem.writeInt(u16, va[table..][0..2], 0, .little);
    std.mem.writeInt(u16, va[table + 2 ..][0..2], 2, .little);
    std.mem.writeInt(u16, va[table + 4 ..][0..2], 2, .little);
    return .{ .va = va, .vb = vb };
}

test "version-6 VAB size table splits exact ADPCM-aligned extents" {
    const fixture = try syntheticVab();
    defer std.testing.allocator.free(fixture.va);
    defer std.testing.allocator.free(fixture.vb);
    const extents = try splitVab(std.testing.allocator, fixture.va, fixture.vb);
    defer std.testing.allocator.free(extents);
    try std.testing.expectEqual(@as(usize, 2), extents.len);
    try std.testing.expectEqual(@as(usize, 0), extents[0].offset);
    try std.testing.expectEqual(@as(usize, 16), extents[0].size);
    try std.testing.expectEqual(@as(usize, 16), extents[1].offset);
    try std.testing.expectEqual(@as(usize, 16), extents[1].size);
}

test "VAB splitter rejects incomplete or unaligned bodies" {
    const fixture = try syntheticVab();
    defer std.testing.allocator.free(fixture.va);
    defer std.testing.allocator.free(fixture.vb);
    try std.testing.expectError(error.VabBodyMismatch, splitVab(std.testing.allocator, fixture.va, fixture.vb[0..23]));
    const short = try std.testing.allocator.alloc(u8, fixture.vb.len + 1);
    defer std.testing.allocator.free(short);
    @memcpy(short[0..fixture.vb.len], fixture.vb);
    short[fixture.vb.len] = 0;
    try std.testing.expectError(error.VabBodyMismatch, splitVab(std.testing.allocator, fixture.va, short));
}

fn buildSyntheticBank(
    allocator: std.mem.Allocator,
    ps: u16,
    ts: u16,
    vs: u16,
    bank_vol: u8,
    vag_units: []const u16,
) !struct { va: []u8, vb: []u8, table_off: usize } {
    const table_off = tone_base + @as(usize, ps) * tone_stride;
    const va = try allocator.alloc(u8, table_off + (@as(usize, vs) + 1) * 2);
    errdefer allocator.free(va);
    @memset(va, 0);
    @memcpy(va[0..4], "pBAV");
    std.mem.writeInt(u32, va[4..8], 6, .little);
    std.mem.writeInt(u16, va[0x12..0x14], ps, .little);
    std.mem.writeInt(u16, va[0x14..0x16], ts, .little);
    std.mem.writeInt(u16, va[0x16..0x18], vs, .little);
    va[0x18] = bank_vol;
    std.mem.writeInt(u16, va[table_off..][0..2], 0, .little);
    var total_bytes: usize = 0;
    for (vag_units, 0..) |units, i| {
        std.mem.writeInt(u16, va[table_off + (i + 1) * 2 ..][0..2], units, .little);
        total_bytes += @as(usize, units) * 8;
    }
    const vb = try allocator.alloc(u8, total_bytes);
    @memset(vb, 0);
    return .{ .va = va, .vb = vb, .table_off = table_off };
}

test "VAB splitter allow_empty option accepts zero-length extents only when enabled" {
    const allocator = std.testing.allocator;
    const bank = try buildSyntheticBank(allocator, 0, 0, 3, 127, &.{ 2, 0, 4 });
    defer allocator.free(bank.va);
    defer allocator.free(bank.vb);

    try std.testing.expectError(error.InvalidVagExtent, splitVab(allocator, bank.va, bank.vb));

    const extents = try splitVabWithOptions(allocator, bank.va, bank.vb, .{ .allow_empty = true });
    defer allocator.free(extents);
    try std.testing.expectEqual(@as(usize, 3), extents.len);
    try std.testing.expectEqual(Vag{ .offset = 0, .size = 16 }, extents[0]);
    try std.testing.expectEqual(Vag{ .offset = 16, .size = 0 }, extents[1]);
    try std.testing.expectEqual(Vag{ .offset = 16, .size = 32 }, extents[2]);

    // Odd 8-byte unit (not 16-byte aligned) is still rejected even with allow_empty.
    const unaligned = try buildSyntheticBank(allocator, 0, 0, 1, 127, &.{1});
    defer allocator.free(unaligned.va);
    defer allocator.free(unaligned.vb);
    try std.testing.expectError(error.InvalidVagExtent, splitVabWithOptions(allocator, unaligned.va, unaligned.vb, .{ .allow_empty = true }));
}

test "VAB program and tone parsing maps compact ranks and converts 1-based VAG indices" {
    const allocator = std.testing.allocator;
    // Two occupied logical programs: slot 3 (1 tone -> vag 2) and slot 10 (2 tones -> vag 1, vag 3).
    const bank = try buildSyntheticBank(allocator, 2, 3, 3, 111, &.{ 2, 0, 2 });
    defer allocator.free(bank.va);
    defer allocator.free(bank.vb);

    // Program 3 (rank 0).
    const p3 = bank.va[prog_off + 3 * prog_size ..][0..prog_size];
    p3[0] = 1; // tones
    p3[1] = 100; // mvol
    p3[2] = 5; // prior
    p3[3] = 4; // mode
    p3[4] = 64; // mpan
    std.mem.writeInt(u16, p3[6..8], 0x1234, .little);

    // Program 10 (rank 1).
    const p10 = bank.va[prog_off + 10 * prog_size ..][0..prog_size];
    p10[0] = 2;
    p10[1] = 90;
    p10[2] = 7;
    p10[3] = 0;
    p10[4] = 80;
    std.mem.writeInt(u16, p10[6..8], 0x5678, .little);

    // Rank 0, tone 0 (prog=3, 1-based vag=2 -> 0-based 1).
    const t0 = bank.va[tone_base..][0..tone_size];
    t0[0x00] = 9; // prior
    t0[0x01] = 4; // mode
    t0[0x02] = 120; // vol
    t0[0x03] = 60; // pan
    t0[0x04] = 48; // center
    t0[0x05] = 12; // shift
    t0[0x06] = 24; // min
    t0[0x07] = 72; // max
    t0[0x08] = 1; // vib_w
    t0[0x09] = 2; // vib_t
    t0[0x0A] = 3; // por_w
    t0[0x0B] = 4; // por_t
    t0[0x0C] = 5; // pbmin
    t0[0x0D] = 6; // pbmax
    std.mem.writeInt(u16, t0[0x10..0x12], 0x80FF, .little);
    std.mem.writeInt(u16, t0[0x12..0x14], 0x401F, .little);
    std.mem.writeInt(i16, t0[0x14..0x16], 3, .little);
    std.mem.writeInt(i16, t0[0x16..0x18], 2, .little);

    // Rank 1, tone 0 (prog=10, 1-based vag=1 -> 0-based 0) and tone 1 (prog=10, vag=3 -> 2).
    const t1 = bank.va[tone_base + tone_stride ..][0..tone_size];
    std.mem.writeInt(i16, t1[0x14..0x16], 10, .little);
    std.mem.writeInt(i16, t1[0x16..0x18], 1, .little);
    const t2 = bank.va[tone_base + tone_stride + tone_size ..][0..tone_size];
    std.mem.writeInt(i16, t2[0x14..0x16], 10, .little);
    std.mem.writeInt(i16, t2[0x16..0x18], 3, .little);

    const header = try parseHeader(bank.va);
    try std.testing.expectEqual(VabHeader{ .ps = 2, .ts = 3, .vs = 3, .bank_vol = 111 }, header);

    const progs = try parsePrograms(bank.va);
    try std.testing.expectEqual(ProgramAttr{ .tones = 1, .mvol = 100, .prior = 5, .mode = 4, .mpan = 64, .attr = 0x1234 }, progs[3]);
    try std.testing.expectEqual(ProgramAttr{ .tones = 2, .mvol = 90, .prior = 7, .mode = 0, .mpan = 80, .attr = 0x5678 }, progs[10]);

    var parsed = try parseVab(allocator, bank.va, bank.vb, .{ .allow_empty = true });
    defer parsed.deinit(allocator);

    try std.testing.expectEqual(@as(usize, 1), parsed.programs[3].len);
    const tone = parsed.programs[3][0];
    try std.testing.expectEqual(@as(u8, 9), tone.prior);
    try std.testing.expectEqual(@as(u8, 4), tone.mode);
    try std.testing.expectEqual(@as(u8, 120), tone.vol);
    try std.testing.expectEqual(@as(u8, 60), tone.pan);
    try std.testing.expectEqual(@as(u8, 48), tone.center);
    try std.testing.expectEqual(@as(u8, 12), tone.shift);
    try std.testing.expectEqual(@as(u8, 24), tone.min);
    try std.testing.expectEqual(@as(u8, 72), tone.max);
    try std.testing.expectEqual(@as(u8, 1), tone.vib_w);
    try std.testing.expectEqual(@as(u8, 2), tone.vib_t);
    try std.testing.expectEqual(@as(u8, 3), tone.por_w);
    try std.testing.expectEqual(@as(u8, 4), tone.por_t);
    try std.testing.expectEqual(@as(u8, 5), tone.pbmin);
    try std.testing.expectEqual(@as(u8, 6), tone.pbmax);
    try std.testing.expectEqual(@as(u16, 0x80FF), tone.adsr1);
    try std.testing.expectEqual(@as(u16, 0x401F), tone.adsr2);
    try std.testing.expectEqual(@as(i16, 3), tone.prog);
    try std.testing.expectEqual(@as(usize, 1), tone.vag);
    try std.testing.expectEqual(@as(u8, 111), tone.bank_vol);
    try std.testing.expectEqual(@as(u8, 100), tone.program_vol);
    try std.testing.expectEqual(@as(u8, 64), tone.program_pan);

    try std.testing.expectEqual(@as(usize, 2), parsed.programs[10].len);
    try std.testing.expectEqual(@as(usize, 0), parsed.programs[10][0].vag);
    try std.testing.expectEqual(@as(usize, 2), parsed.programs[10][1].vag);
    try std.testing.expectEqual(@as(u8, 90), parsed.programs[10][0].program_vol);
    try std.testing.expectEqual(@as(u8, 80), parsed.programs[10][0].program_pan);

    // Empty middle VAG yields 0 raw bytes and 0 decoded samples.
    try std.testing.expectEqual(@as(usize, 0), parsed.raw_vags[1].len);
    try std.testing.expectEqual(@as(usize, 0), parsed.samples[1].len);
}

test "VAB tone table rejects invalid owner, out-of-range VAG, and count mismatches" {
    const allocator = std.testing.allocator;
    const bank = try buildSyntheticBank(allocator, 1, 1, 2, 127, &.{ 2, 2 });
    defer allocator.free(bank.va);
    defer allocator.free(bank.vb);
    bank.va[prog_off] = 1; // program 0 has 1 tone
    const t0 = bank.va[tone_base..][0..tone_size];
    const header = try parseHeader(bank.va);
    const progs = try parsePrograms(bank.va);

    // Wrong owner (prog=1 != 0).
    std.mem.writeInt(i16, t0[0x14..0x16], 1, .little);
    std.mem.writeInt(i16, t0[0x16..0x18], 1, .little);
    try std.testing.expectError(error.InvalidToneReference, parseToneTable(allocator, bank.va, header, &progs));

    // VAG index 0 (must be 1-based).
    std.mem.writeInt(i16, t0[0x14..0x16], 0, .little);
    std.mem.writeInt(i16, t0[0x16..0x18], 0, .little);
    try std.testing.expectError(error.InvalidToneReference, parseToneTable(allocator, bank.va, header, &progs));

    // Negative VAG index.
    std.mem.writeInt(i16, t0[0x16..0x18], -1, .little);
    try std.testing.expectError(error.InvalidToneReference, parseToneTable(allocator, bank.va, header, &progs));

    // VAG index > vs (3 > 2).
    std.mem.writeInt(i16, t0[0x16..0x18], 3, .little);
    try std.testing.expectError(error.InvalidToneReference, parseToneTable(allocator, bank.va, header, &progs));

    // Valid tone, but header.ts disagrees (ts=2 != 1).
    std.mem.writeInt(i16, t0[0x16..0x18], 2, .little);
    var bad_ts = header;
    bad_ts.ts = 2;
    try std.testing.expectError(error.InvalidToneTable, parseToneTable(allocator, bank.va, bad_ts, &progs));

    // Program claiming > 16 tones exceeds its 512-byte block.
    var bad_progs = progs;
    bad_progs[0].tones = 17;
    try std.testing.expectError(error.InvalidToneTable, parseToneTable(allocator, bank.va, header, &bad_progs));
}

test "parseVab truncates ADPCM decode at first end-flag block while keeping full raw extent" {
    const allocator = std.testing.allocator;
    // Two VAGs: VAG 0 has 3 blocks (6 units), VAG 1 has 2 blocks (4 units).
    const bank = try buildSyntheticBank(allocator, 0, 0, 2, 127, &.{ 6, 4 });
    defer allocator.free(bank.va);
    defer allocator.free(bank.vb);

    // VAG 0 (bytes 0..48): block 0 plain with sample 1, block 1 ends (0x01),
    // block 2 carries trailing bytes that must not be decoded.
    bank.vb[0] = 0x0C;
    bank.vb[2] = 0x01;
    bank.vb[16] = 0x0C;
    bank.vb[17] = 0x01;
    bank.vb[32] = 0x0C;
    bank.vb[34] = 0x77;

    // VAG 1 (bytes 48..80): block 0 loop start (0x06), block 1 repeating end (0x03).
    bank.vb[48] = 0x0C;
    bank.vb[49] = 0x06;
    bank.vb[64] = 0x0C;
    bank.vb[65] = 0x03;

    var parsed = try parseVab(allocator, bank.va, bank.vb, .{});
    defer parsed.deinit(allocator);

    // VAG 0 raw slice keeps all 48 bytes; decoded PCM stops after block 1 (56 samples).
    try std.testing.expectEqual(@as(usize, 48), parsed.raw_vags[0].len);
    try std.testing.expectEqualSlices(u8, bank.vb[0..48], parsed.raw_vags[0]);
    try std.testing.expectEqual(@as(usize, 56), parsed.samples[0].len);
    try std.testing.expectEqual(@as(i16, 1), parsed.samples[0][0]);
    try std.testing.expectEqual(audio.AdpcmLoop{ .loop_start = null, .loop_end = 28, .loop_repeats = false }, parsed.loops[0]);

    // VAG 1 decodes both blocks and records loop_start=0, loop_end=28, loop_repeats=true.
    try std.testing.expectEqual(@as(usize, 32), parsed.raw_vags[1].len);
    try std.testing.expectEqual(@as(usize, 56), parsed.samples[1].len);
    try std.testing.expectEqual(audio.AdpcmLoop{ .loop_start = 0, .loop_end = 28, .loop_repeats = true }, parsed.loops[1]);
}
