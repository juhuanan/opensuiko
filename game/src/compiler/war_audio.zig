//! Bind the raw WAR VAB banks and XA2 channel identities. Playback and
//! waveform decoding belong to the shared audio compiler/platform adapter.
const std = @import("std");
const source = @import("war_source.zig");
const vab = @import("vab_metadata.zig");
const identity = @import("identity.zig");
const Allocator = std.mem.Allocator;

pub const Bank = struct { data: []const u8, provenance: source.Provenance };
const header_pin: source.Provenance = .{
    .file = "DATA/16_WAR/WAR.VA",
    .lba = 180748,
    .size = 3104,
    .sha256 = "7d4a456b0b998850561166572819e66ef4e0d81ead798d246c508a5ceda1959d",
};
const body_pin: source.Provenance = .{
    .file = "DATA/16_WAR/WAR.VB",
    .lba = 180750,
    .size = 110176,
    .sha256 = "8202ef1650a9da5ebf1700826eca227c7fe95a1ca7da741dfb18e5770fd11ff8",
};
const xa2 = .{
    .file = "DATA/16_WAR/XA2.",
    .format = "CD-XA Form2 stereo; source stream identity required by platform adapter; no playback in exporter",
    .channels = .{
        .{ .index = 0, .path = "xa/xa2_ch0.wav" },
        .{ .index = 1, .path = "xa/xa2_ch1.wav" },
        .{ .index = 2, .path = "xa/xa2_ch2.wav" },
    },
};

const Tone = struct {
    prior: u8,
    mode: u8,
    vol: u8,
    pan: u8,
    center: u8,
    shift: u8,
    min: u8,
    max: u8,
    vibW: u8,
    vibT: u8,
    porW: u8,
    porT: u8,
    pbmin: u8,
    pbmax: u8,
    adsr1: u16,
    adsr2: u16,
    prog: i16,
    vag: usize,

    fn project(tone: vab.ToneAttr) Tone {
        return .{
            .prior = tone.prior,
            .mode = tone.mode,
            .vol = tone.vol,
            .pan = tone.pan,
            .center = tone.center,
            .shift = tone.shift,
            .min = tone.min,
            .max = tone.max,
            .vibW = tone.vib_w,
            .vibT = tone.vib_t,
            .porW = tone.por_w,
            .porT = tone.por_t,
            .pbmin = tone.pbmin,
            .pbmax = tone.pbmax,
            .adsr1 = tone.adsr1,
            .adsr2 = tone.adsr2,
            .prog = tone.prog,
            .vag = tone.vag,
        };
    }
};
const Program = struct { program: usize, tones: []const Tone };
const Sample = struct { index: usize, blocks: usize, bytes: usize, sha256: []const u8 };

pub const Binding = struct {
    header: []const u8,
    body: []const u8,
    program_count: u16,
    tone_count: u16,
    sample_count: u16,
    tone_table: struct { offset: usize, stride: usize, programs: []const Program },
    samples: []const Sample,
    xa2: @TypeOf(xa2) = xa2,
};

pub const Audio = struct {
    va: Bank,
    vb: Bank,
    binding: Binding,
};

fn readBank(io: std.Io, allocator: Allocator, image: anytype, pin: source.Provenance) !Bank {
    const data = try image.extract(io, allocator, pin.lba, pin.size);
    const hash = identity.sha256Hex(data);
    if (!std.mem.eql(u8, &hash, pin.sha256)) return error.WarAudioDigestMismatch;
    return .{ .data = data, .provenance = pin };
}

pub fn load(io: std.Io, allocator: Allocator, image: anytype) !Audio {
    const va = try readBank(io, allocator, image, header_pin);
    const vb = try readBank(io, allocator, image, body_pin);
    const header = try vab.parseHeader(va.data);
    const attrs = try vab.parsePrograms(va.data);
    const tone_rows = try vab.parseToneTable(allocator, va.data, header, &attrs);
    defer for (tone_rows) |tones| allocator.free(tones);
    const spans = try vab.splitVab(allocator, va.data, vb.data);
    defer allocator.free(spans);
    if (spans.len != header.vs) return error.WarVabSampleCountMismatch;

    var programs: std.ArrayList(Program) = .empty;
    for (tone_rows, 0..) |tones, program| {
        if (tones.len == 0) continue;
        const projected = try allocator.alloc(Tone, tones.len);
        for (tones, projected) |tone, *row| row.* = Tone.project(tone);
        try programs.append(allocator, .{ .program = program, .tones = projected });
    }
    const samples = try allocator.alloc(Sample, spans.len);
    for (spans, samples, 0..) |span, *sample, index| {
        const sha = identity.sha256Hex(vb.data[span.offset..][0..span.size]);
        sample.* = .{
            .index = index,
            .blocks = span.size / 16,
            .bytes = span.size,
            .sha256 = try allocator.dupe(u8, &sha),
        };
    }
    return .{
        .va = va,
        .vb = vb,
        .binding = .{
            // Assigned in resource-table order by the package assembler.
            .header = "",
            .body = "",
            .program_count = header.ps,
            .tone_count = header.ts,
            .sample_count = header.vs,
            .tone_table = .{
                .offset = vab.tone_base,
                .stride = vab.tone_stride,
                .programs = try programs.toOwnedSlice(allocator),
            },
            .samples = samples,
        },
    };
}
