//! Shared PS1 VAB metadata and raw sample extents. No waveform decoding.
//! Kept separate from `vab.zig` so package compilers can bind VAB resources
//! without depending on the audio renderer.
const std = @import("std");

pub const prog_off = 0x20;
pub const prog_size = 16;
pub const prog_slots = 128;
pub const tone_base = prog_off + prog_slots * prog_size;
pub const tone_stride = 0x200;
pub const tone_size = 32;

pub const SplitOptions = struct { allow_empty: bool = false };
pub const Vag = struct {
    /// Byte extent in VB, aligned to the 16-byte ADPCM block.
    offset: usize,
    size: usize,
};
pub const VabHeader = struct { ps: u16, ts: u16, vs: u16, bank_vol: u8 };
pub const ProgramAttr = struct { tones: u8, mvol: u8, prior: u8, mode: u8, mpan: u8, attr: u16 };
pub const ToneAttr = struct {
    prior: u8,
    mode: u8,
    vol: u8,
    pan: u8,
    center: u8,
    shift: u8,
    min: u8,
    max: u8,
    vib_w: u8,
    vib_t: u8,
    por_w: u8,
    por_t: u8,
    pbmin: u8,
    pbmax: u8,
    adsr1: u16,
    adsr2: u16,
    prog: i16,
    vag: usize,
    bank_vol: u8,
    program_vol: u8,
    program_pan: u8,
};

fn readU16(data: []const u8, offset: usize) !u16 {
    if (offset + 2 > data.len) return error.SourceShort;
    return std.mem.readInt(u16, data[offset..][0..2], .little);
}

/// `vag_extract.split_vb`: v6 size-table extents, exact VB consumption.
pub fn splitVabWithOptions(allocator: std.mem.Allocator, va: []const u8, vb: []const u8, opts: SplitOptions) ![]Vag {
    if (va.len < 0x20 or !std.mem.eql(u8, va[0..4], "pBAV") or std.mem.readInt(u32, va[4..8], .little) != 6)
        return error.InvalidVabHeader;
    const header = try parseHeader(va);
    const table_offset = tone_base + @as(usize, header.ps) * tone_stride;
    const sample_count: usize = header.vs;
    if (table_offset + (sample_count + 1) * 2 > va.len) return error.InvalidVabSizeTable;
    if (try readU16(va, table_offset) != 0) return error.InvalidVabSizeTable;
    var units_sum: usize = 0;
    for (1..sample_count + 1) |i| units_sum += try readU16(va, table_offset + i * 2);
    if (units_sum * 8 != vb.len) return error.VabBodyMismatch;

    const extents = try allocator.alloc(Vag, sample_count);
    errdefer allocator.free(extents);
    var cursor: usize = 0;
    for (extents, 1..sample_count + 1) |*extent, i| {
        const size = @as(usize, try readU16(va, table_offset + i * 2)) * 8;
        if ((size == 0 and !opts.allow_empty) or size % 16 != 0) return error.InvalidVagExtent;
        extent.* = .{ .offset = cursor, .size = size };
        cursor += size;
    }
    if (cursor != vb.len) return error.VabBodyMismatch;
    return extents;
}

pub fn splitVab(allocator: std.mem.Allocator, va: []const u8, vb: []const u8) ![]Vag {
    return splitVabWithOptions(allocator, va, vb, .{});
}

/// `vab_tones.parse_header` plus bank volume.
pub fn parseHeader(va: []const u8) !VabHeader {
    if (va.len < 0x20 or !std.mem.eql(u8, va[0..4], "pBAV")) return error.InvalidVabHeader;
    return .{
        .ps = try readU16(va, 0x12),
        .ts = try readU16(va, 0x14),
        .vs = try readU16(va, 0x16),
        .bank_vol = va[0x18],
    };
}

/// `vab_tones.parse_programs`: 128 logical program slots.
pub fn parsePrograms(va: []const u8) ![prog_slots]ProgramAttr {
    if (tone_base > va.len) return error.SourceShort;
    var progs: [prog_slots]ProgramAttr = undefined;
    for (&progs, 0..) |*program, i| {
        const e = va[prog_off + i * prog_size ..][0..prog_size];
        program.* = .{
            .tones = e[0],
            .mvol = e[1],
            .prior = e[2],
            .mode = e[3],
            .mpan = e[4],
            .attr = std.mem.readInt(u16, e[6..8], .little),
        };
    }
    return progs;
}

/// `vab_tones.find_tone_table`: compact blocks for occupied programs.
/// Convert source 1-based VAG references to zero-based sample IDs.
pub fn parseToneTable(
    allocator: std.mem.Allocator,
    va: []const u8,
    header: VabHeader,
    progs: *const [prog_slots]ProgramAttr,
) ![prog_slots][]ToneAttr {
    var programs: [prog_slots][]ToneAttr = @splat(&.{});
    errdefer for (programs) |tones| allocator.free(tones);
    var rank: usize = 0;
    var total_tones: usize = 0;
    for (progs, &programs, 0..) |pr, *slot, pi| {
        const n: usize = pr.tones;
        if (n == 0) continue;
        if (n > 16) return error.InvalidToneTable;
        const tones = try allocator.alloc(ToneAttr, n);
        slot.* = tones;
        for (tones, 0..) |*tone, k| {
            const off = tone_base + rank * tone_stride + k * tone_size;
            if (off + tone_size > va.len) return error.SourceShort;
            const e = va[off..][0..tone_size];
            const prog = std.mem.readInt(i16, e[0x14..0x16], .little);
            const vag_raw: i32 = std.mem.readInt(i16, e[0x16..0x18], .little);
            if (prog != @as(i16, @intCast(pi)) or vag_raw < 1 or vag_raw > @as(i32, header.vs))
                return error.InvalidToneReference;
            tone.* = .{
                .prior = e[0x00],
                .mode = e[0x01],
                .vol = e[0x02],
                .pan = e[0x03],
                .center = e[0x04],
                .shift = e[0x05],
                .min = e[0x06],
                .max = e[0x07],
                .vib_w = e[0x08],
                .vib_t = e[0x09],
                .por_w = e[0x0A],
                .por_t = e[0x0B],
                .pbmin = e[0x0C],
                .pbmax = e[0x0D],
                .adsr1 = std.mem.readInt(u16, e[0x10..0x12], .little),
                .adsr2 = std.mem.readInt(u16, e[0x12..0x14], .little),
                .prog = prog,
                .vag = @intCast(vag_raw - 1),
                .bank_vol = header.bank_vol,
                .program_vol = pr.mvol,
                .program_pan = pr.mpan,
            };
        }
        rank += 1;
        total_tones += n;
    }
    if (rank != header.ps or total_tones != header.ts) return error.InvalidToneTable;
    return programs;
}
