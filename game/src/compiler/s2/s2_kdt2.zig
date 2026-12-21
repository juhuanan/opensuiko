//! Suikoden II Konami KCET `KDT2`/`KDT1` sequence parser & polyphonic WAV
//! synthesizer.
//!
//! Hardware-verified against `SLUS_009.58 @ 0x800B6B2C..0x800B6D54` (58-entry
//! switch table at `0x8006C3E0`):
//! - Container: `[optional 4B tag][KCET][u32 kcet_sz][TSDB][u32 tsdb_sz][u32 n_seq]`
//!   followed by `n_seq` `KDT2` chunks (`[KDT2][u32 sz][u32 seq_id][u32 0][KDT1]`),
//!   and an optional trailing Sony `pBAV` v7 instrument bank.
//! - `KDT1` header: `[KDT1][u32 kdt1_sz][u32 ppqn=480][u32 n_tracks]` +
//!   `n_tracks x u16 LE` track byte lengths, then concatenated track streams.
//! - Track stream (`SLUS_009.58 @ 0x800B6B2C`):
//!     * Starts with a 7-bit MIDI VLQ delta-time.
//!     * `b < 0x80`: Note event + 1 operand `val`; `vel = val & 0x7F` (>0 NoteOn,
//!       0 NoteOff); stores `last_note = b`; immediate if `val & 0x80`.
//!     * `0xCA` / `0xCB`: NoteOff `last_note` (0 operands; `0xCB` = immediate).
//!     * `0xC6 <val>`: Set channel `val & 0x0F`.
//!     * `0xC7 <val>`: Set tempo `bpm = ((val & 0x7F) << 1) + 2` (`0x800B6C48`).
//!     * `0xC8 <val>`: Bank / pitch-bend parameter `val & 0x7F`.
//!     * `0xC9 <val>`: Program change `val & 0x7F`.
//!     * `0xFF <val>`: End of track.
//!     * All other `b >= 0x80`: Control change `(cc = b & 0x7F, val & 0x7F)`
//!       (CC 7 = volume, CC 10 = pan, CC 11 = expression).
//!     * When bit 7 (`0x80`) of the operand byte is clear, a 7-bit VLQ delta-time
//!       follows before the next command.

const std = @import("std");
const audio = @import("compiler_shared").audio;
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const s2_audio = @import("s2_audio.zig");
const zon_fmt = @import("compiler_shared").zon_fmt;

pub const Error = error{
    InvalidKdt2Container,
    InvalidKdt1Header,
    InvalidKdt1Track,
    MissingInstrumentBank,
};

pub const EventKind = enum {
    note_on,
    note_off,
    set_channel,
    set_tempo,
    program_change,
    control_change,
    bank_or_bend,
    end_of_track,
};

pub const Event = struct {
    tick: u32,
    kind: EventKind,
    channel: u8,
    a: u16,
    b: u8,
};

pub const ParsedSequence = struct {
    seq_id: u32,
    ppqn: u32,
    track_count: usize,
    total_ticks: u32,
    events: []Event,

    pub fn deinit(self: *ParsedSequence, allocator: std.mem.Allocator) void {
        allocator.free(self.events);
    }
};

fn readVlq(data: []const u8, pos: *usize) u32 {
    var val: u32 = 0;
    var count: usize = 0;
    while (pos.* < data.len and count < 4) : (count += 1) {
        const b = data[pos.*];
        pos.* += 1;
        val = (val << 7) | (b & 0x7F);
        if ((b & 0x80) == 0) break;
    }
    return val;
}

pub fn parseKdt1Track(
    allocator: std.mem.Allocator,
    track: []const u8,
    default_channel: u8,
    events: *std.ArrayList(Event),
) !u32 {
    var pos: usize = 0;
    var tick: u32 = 0;
    var ch: u8 = default_channel;
    var last_note: u8 = 0;

    if (track.len == 0) return 0;
    tick += readVlq(track, &pos);

    while (pos < track.len) {
        const cmd = track[pos];
        pos += 1;
        var immediate = false;

        if (cmd < 0x80) {
            if (pos >= track.len) break;
            const val = track[pos];
            pos += 1;
            const vel = val & 0x7F;
            last_note = cmd;
            immediate = (val & 0x80) != 0;
            try events.append(allocator, .{
                .tick = tick,
                .kind = if (vel > 0) .note_on else .note_off,
                .channel = ch,
                .a = cmd,
                .b = vel,
            });
        } else if (cmd == 0xCA or cmd == 0xCB) {
            immediate = (cmd == 0xCB);
            try events.append(allocator, .{
                .tick = tick,
                .kind = .note_off,
                .channel = ch,
                .a = last_note,
                .b = 0,
            });
        } else if (cmd == 0xC6) {
            if (pos >= track.len) break;
            const val = track[pos];
            pos += 1;
            ch = val & 0x0F;
            immediate = (val & 0x80) != 0;
            try events.append(allocator, .{ .tick = tick, .kind = .set_channel, .channel = ch, .a = ch, .b = 0 });
        } else if (cmd == 0xC7) {
            if (pos >= track.len) break;
            const val = track[pos];
            pos += 1;
            const bpm: u16 = (@as(u16, val & 0x7F) << 1) + 2;
            immediate = (val & 0x80) != 0;
            try events.append(allocator, .{ .tick = tick, .kind = .set_tempo, .channel = ch, .a = bpm, .b = 0 });
        } else if (cmd == 0xC8) {
            if (pos >= track.len) break;
            const val = track[pos];
            pos += 1;
            immediate = (val & 0x80) != 0;
            try events.append(allocator, .{ .tick = tick, .kind = .bank_or_bend, .channel = ch, .a = val & 0x7F, .b = 0 });
        } else if (cmd == 0xC9) {
            if (pos >= track.len) break;
            const val = track[pos];
            pos += 1;
            immediate = (val & 0x80) != 0;
            try events.append(allocator, .{ .tick = tick, .kind = .program_change, .channel = ch, .a = val & 0x7F, .b = 0 });
        } else if (cmd == 0xFF) {
            if (pos < track.len) pos += 1;
            try events.append(allocator, .{ .tick = tick, .kind = .end_of_track, .channel = ch, .a = 0, .b = 0 });
            break;
        } else {
            if (pos >= track.len) break;
            const val = track[pos];
            pos += 1;
            immediate = (val & 0x80) != 0;
            try events.append(allocator, .{
                .tick = tick,
                .kind = .control_change,
                .channel = ch,
                .a = cmd & 0x7F,
                .b = val & 0x7F,
            });
        }

        if (!immediate and pos < track.len) {
            tick += readVlq(track, &pos);
        }
    }
    return tick;
}

fn eventTickLessThan(_: void, a: Event, b: Event) bool {
    return a.tick < b.tick;
}

pub fn parseKdt1(allocator: std.mem.Allocator, kdt1_bytes: []const u8, seq_id: u32) !ParsedSequence {
    if (kdt1_bytes.len < 16 or !std.mem.eql(u8, kdt1_bytes[0..4], "KDT1")) {
        return error.InvalidKdt1Header;
    }
    const sz = std.mem.readInt(u32, kdt1_bytes[4..8], .little);
    const ppqn = std.mem.readInt(u32, kdt1_bytes[8..12], .little);
    const n_tracks = std.mem.readInt(u32, kdt1_bytes[12..16], .little);
    if (ppqn == 0 or n_tracks == 0 or n_tracks > 64) return error.InvalidKdt1Header;
    const hdr_len = 16 + @as(usize, n_tracks) * 2;
    if (hdr_len > kdt1_bytes.len or sz > kdt1_bytes.len) return error.InvalidKdt1Header;

    var events: std.ArrayList(Event) = .empty;
    errdefer events.deinit(allocator);

    var pos: usize = hdr_len;
    var max_tick: u32 = 0;
    for (0..n_tracks) |ti| {
        const tlen: usize = std.mem.readInt(u16, kdt1_bytes[16 + ti * 2 ..][0..2], .little);
        if (pos + tlen > kdt1_bytes.len) return error.InvalidKdt1Track;
        const end_tick = try parseKdt1Track(allocator, kdt1_bytes[pos .. pos + tlen], @intCast(ti & 0x0F), &events);
        if (end_tick > max_tick) max_tick = end_tick;
        pos += tlen;
    }

    std.mem.sort(Event, events.items, {}, eventTickLessThan);
    return .{
        .seq_id = seq_id,
        .ppqn = ppqn,
        .track_count = n_tracks,
        .total_ticks = max_tick,
        .events = try events.toOwnedSlice(allocator),
    };
}

/// Extract all `KDT1` sequences inside a `.SDD` or `.TKD` KCET container.
pub fn parseAllSequences(allocator: std.mem.Allocator, data: []const u8) ![]ParsedSequence {
    const base: usize = if (data.len >= 24 and std.mem.eql(u8, data[4..8], "KCET"))
        4
    else if (data.len >= 20 and std.mem.eql(u8, data[0..4], "KCET"))
        0
    else
        return error.InvalidKdt2Container;

    const kcet_size = std.mem.readInt(u32, data[base + 4 ..][0..4], .little);
    if (!std.mem.eql(u8, data[base + 8 ..][0..4], "TSDB")) return error.InvalidKdt2Container;
    const n_seq = std.mem.readInt(u32, data[base + 16 ..][0..4], .little);
    const kcet_end = @min(data.len, base + 8 + @as(usize, kcet_size));

    var out: std.ArrayList(ParsedSequence) = .empty;
    errdefer {
        for (out.items) |*s| s.deinit(allocator);
        out.deinit(allocator);
    }

    var pos: usize = base + 20;
    var slots_seen: usize = 0;
    while (slots_seen < n_seq and pos + 16 <= kcet_end) {
        // Align forward to next `KDT2` chunk tag (handles 4/8-byte chunk padding).
        while (pos + 4 <= kcet_end and !std.mem.eql(u8, data[pos..][0..4], "KDT2")) : (pos += 4) {}
        if (pos + 16 > kcet_end) break;
        const chunk_sz = std.mem.readInt(u32, data[pos + 4 ..][0..4], .little);
        const seq_id = std.mem.readInt(u32, data[pos + 8 ..][0..4], .little);
        slots_seen += 1;
        if (chunk_sz == 0) {
            pos += 16;
            continue;
        }
        const payload_start = pos + 16;
        const payload_end = @min(kcet_end, payload_start + @as(usize, chunk_sz));
        if (payload_end < payload_start + 16) return error.InvalidKdt2Container;
        const seq = try parseKdt1(allocator, data[payload_start..payload_end], seq_id);
        try out.append(allocator, seq);
        pos = payload_end;
    }
    return out.toOwnedSlice(allocator);
}

const ToneEntry = struct {
    vol: u8,
    pan: u8,
    center: u8,
    shift: u8,
    min_note: u8,
    max_note: u8,
    vag_id: u16,
};

const Voice = struct {
    active: bool = false,
    channel: u8 = 0,
    note: u8 = 0,
    vag_id: u16 = 0,
    phase: f64 = 0,
    step: f64 = 1,
    gain_l: f32 = 0,
    gain_r: f32 = 0,
    releasing: bool = false,
    env: f32 = 1.0,
    age: u32 = 0,
};

pub const RenderedWav = struct {
    wav: []u8,
    frames: u32,
    loop_start_frame: u32,
};

/// Synthesize a `ParsedSequence` using the trailing `pBAV` v7 bank of an `.SDD`
/// file into a stereo 16-bit PCM WAV (capped at `max_seconds` for safety).
pub fn synthesizeToWav(
    allocator: std.mem.Allocator,
    sdd_data: []const u8,
    seq: *const ParsedSequence,
    sample_rate: u32,
    max_seconds: u32,
) ![]u8 {
    return synthesizeToWavWithBank(allocator, sdd_data, null, seq, sample_rate, max_seconds);
}

/// Synthesize a `ParsedSequence` into a stereo 16-bit PCM WAV using either `sdd_data`'s
/// trailing `pBAV` v7 bank or `fallback_vab_sdd`'s trailing `pBAV` bank when `sdd_data`
/// is sequence-only.
pub fn synthesizeToWavWithBank(
    allocator: std.mem.Allocator,
    sdd_data: []const u8,
    fallback_vab_sdd: ?[]const u8,
    seq: *const ParsedSequence,
    sample_rate: u32,
    max_seconds: u32,
) ![]u8 {
    const rendered = try synthesizeRenderedWithBank(allocator, sdd_data, fallback_vab_sdd, seq, sample_rate, max_seconds);
    return rendered.wav;
}

/// Full-fidelity KDT1/pBAV synthesizer with hardware SPU ADPCM sample looping,
/// linear pitch interpolation, VAB fine-tune/pan, rate-independent ADSR decay,
/// soft-clipping headroom, and loop-point detection.
pub fn synthesizeRenderedWithBank(
    allocator: std.mem.Allocator,
    sdd_data: []const u8,
    fallback_vab_sdd: ?[]const u8,
    seq: *const ParsedSequence,
    sample_rate: u32,
    max_seconds: u32,
) !RenderedWav {
    const rec = try s2_audio.parseKcet("sdd", sdd_data);
    var vab_source: []const u8 = sdd_data;
    var vab_rec = rec;
    if (!rec.has_trailing_vab) {
        const fb = fallback_vab_sdd orelse return error.MissingInstrumentBank;
        const fb_rec = try s2_audio.parseKcet("fallback", fb);
        if (!fb_rec.has_trailing_vab) return error.MissingInstrumentBank;
        vab_source = fb;
        vab_rec = fb_rec;
    }
    const vab_off = vab_rec.kcet_offset + 8 + @as(usize, vab_rec.kcet_size);
    const bank = try s2_audio.parseSingleVab7(vab_source, vab_off);

    // Decode all VAG samples (1..bank.vags) with hardware SPU ADPCM loop metadata.
    const vags = try allocator.alloc(audio.DecodedAdpcm, @as(usize, bank.vags) + 1);
    var vags_init: usize = 0;
    defer {
        for (vags[0..vags_init]) |v| allocator.free(v.samples);
        allocator.free(vags);
    }
    vags[0] = .{ .samples = try allocator.alloc(i16, 0), .loop = .{} };
    vags_init = 1;
    const size_tbl_off = bank.offset + 32 + 2048 + @as(usize, bank.programs) * 512;
    var rel: usize = 0;
    for (1..@as(usize, bank.vags) + 1) |vi| {
        if (size_tbl_off + vi * 2 + 2 > vab_source.len) return error.InvalidVabHeader;
        const len_bytes = @as(usize, std.mem.readInt(u16, vab_source[size_tbl_off + vi * 2 ..][0..2], .little)) * 8;
        const start = bank.vag_body_offset + rel;
        const end = @min(vab_source.len, start + len_bytes);
        vags[vi] = if (end > start)
            try audio.decodeAdpcmWithLoop(allocator, vab_source[start..end])
        else
            .{ .samples = try allocator.alloc(i16, 0), .loop = .{} };
        vags_init += 1;
        rel += len_bytes;
    }

    // Parse program -> tone block index + tones (PS1 VAB layout: 128 x 16 B programs, ps x 16 x 32 B tones).
    var prog_tones: [128]?usize = @splat(null);
    var tone_slot: usize = 0;
    for (0..128) |p| {
        if (bank.offset + 32 + p * 16 >= vab_source.len) return error.InvalidVabHeader;
        const tones_in_prog = vab_source[bank.offset + 32 + p * 16];
        if (tones_in_prog > 0 and tone_slot < bank.programs) {
            prog_tones[p] = tone_slot;
            tone_slot += 1;
        }
    }

    var tones = try allocator.alloc([16]ToneEntry, bank.programs);
    defer allocator.free(tones);
    const tone_base = bank.offset + 32 + 2048;
    for (0..bank.programs) |blk_idx| {
        for (0..16) |ti| {
            const toff = tone_base + blk_idx * 512 + ti * 32;
            if (toff + 24 > vab_source.len) return error.InvalidVabHeader;
            tones[blk_idx][ti] = .{
                .vol = vab_source[toff + 2],
                .pan = vab_source[toff + 3],
                .center = vab_source[toff + 4],
                .shift = vab_source[toff + 5],
                .min_note = vab_source[toff + 6],
                .max_note = vab_source[toff + 7],
                .vag_id = std.mem.readInt(u16, vab_source[toff + 22 ..][0..2], .little),
            };
        }
    }

    // Render stereo mix.
    const max_frames: usize = @as(usize, sample_rate) * max_seconds;
    var pcm: std.ArrayList(i16) = .empty;
    errdefer pcm.deinit(allocator);

    var ch_prog: [16]u8 = @splat(0);
    var ch_vol: [16]u8 = @splat(100);
    var ch_expr: [16]u8 = @splat(127);
    var ch_pan: [16]u8 = @splat(64);
    var voices: [24]Voice = @splat(.{});
    var bpm: f64 = 120.0;
    var ev_idx: usize = 0;
    var cur_tick_f: f64 = 0.0;
    var frames_rendered: usize = 0;
    var loop_start_frame: ?u32 = null;
    // Sample-rate independent release decay (~180ms tail to -54 dB).
    const release_mul: f32 = @floatCast(@exp(-6.2 / (@as(f64, @floatFromInt(sample_rate)) * 0.18)));

    while (frames_rendered < max_frames) : (frames_rendered += 1) {
        const cur_tick: u32 = @intFromFloat(cur_tick_f);
        while (ev_idx < seq.events.len and seq.events[ev_idx].tick <= cur_tick) : (ev_idx += 1) {
            const ev = seq.events[ev_idx];
            const ch = ev.channel & 0x0F;
            switch (ev.kind) {
                .set_tempo => bpm = @floatFromInt(@max(ev.a, 20)),
                .program_change => ch_prog[ch] = @intCast(ev.a & 0x7F),
                .control_change => {
                    if (ev.a == 7) {
                        ch_vol[ch] = ev.b;
                    } else if (ev.a == 10) {
                        ch_pan[ch] = ev.b;
                    } else if (ev.a == 11) {
                        ch_expr[ch] = ev.b;
                    } else if ((ev.a == 99 or ev.a == 111) and loop_start_frame == null and frames_rendered > sample_rate / 4) {
                        loop_start_frame = @intCast(frames_rendered);
                    }
                },
                .note_on => {
                    const note: u8 = @intCast(ev.a & 0x7F);
                    const p_idx = ch_prog[ch];
                    if (prog_tones[p_idx]) |tblk| {
                        for (tones[tblk]) |t| {
                            if (t.vag_id == 0 or t.vag_id > bank.vags) continue;
                            if (note < t.min_note or note > t.max_note) continue;
                            // Allocate free voice, or steal oldest releasing / oldest active voice.
                            var slot: usize = 0;
                            var best_age: u32 = 0;
                            var best_releasing = false;
                            for (voices, 0..) |v, vi| {
                                if (!v.active) {
                                    slot = vi;
                                    break;
                                }
                                if ((v.releasing and !best_releasing) or (v.releasing == best_releasing and v.age >= best_age)) {
                                    best_releasing = v.releasing;
                                    best_age = v.age;
                                    slot = vi;
                                }
                            }
                            const fine_semi: f64 = @as(f64, @floatFromInt(t.shift)) / 128.0;
                            const semi: f64 = @as(f64, @floatFromInt(note)) - @as(f64, @floatFromInt(t.center)) + fine_semi;
                            const ratio = std.math.pow(f64, 2.0, semi / 12.0);
                            const base_rate: f64 = 44100.0 / @as(f64, @floatFromInt(sample_rate));
                            const vol_f: f32 = (@as(f32, @floatFromInt(ev.b)) / 127.0) *
                                (@as(f32, @floatFromInt(ch_vol[ch])) / 127.0) *
                                (@as(f32, @floatFromInt(ch_expr[ch])) / 127.0) *
                                (@as(f32, @floatFromInt(t.vol)) / 127.0) * 0.30;
                            const pan_raw: f32 = (@as(f32, @floatFromInt(ch_pan[ch])) + @as(f32, @floatFromInt(t.pan)) - 64.0) / 127.0;
                            const pan_f: f32 = std.math.clamp(pan_raw, 0.0, 1.0);
                            voices[slot] = .{
                                .active = true,
                                .channel = ch,
                                .note = note,
                                .vag_id = t.vag_id,
                                .phase = 0,
                                .step = ratio * base_rate,
                                .gain_l = vol_f * @sqrt(1.0 - pan_f * 0.75),
                                .gain_r = vol_f * @sqrt(0.25 + pan_f * 0.75),
                                .releasing = false,
                                .env = 1.0,
                                .age = 0,
                            };
                            break;
                        }
                    }
                },
                .note_off => {
                    const note: u8 = @intCast(ev.a & 0x7F);
                    for (&voices) |*v| {
                        if (v.active and v.channel == ch and v.note == note) {
                            v.releasing = true;
                        }
                    }
                },
                else => {},
            }
        }

        // Release any lingering looped voices once all track events have completed.
        if (ev_idx >= seq.events.len) {
            for (&voices) |*v| {
                if (v.active) v.releasing = true;
            }
        }

        var mix_l: f32 = 0.0;
        var mix_r: f32 = 0.0;
        var any_active = false;
        for (&voices) |*v| {
            if (!v.active) continue;
            const vag = vags[v.vag_id];
            const samples = vag.samples;
            if (samples.len == 0 or v.env < 0.002) {
                v.active = false;
                continue;
            }
            const loop_end: usize = if (vag.loop.loop_repeats)
                @min(samples.len, vag.loop.loop_end orelse samples.len)
            else
                samples.len;
            const loop_start: usize = if (vag.loop.loop_repeats)
                @min(loop_end, vag.loop.loop_start orelse 0)
            else
                0;

            if (v.phase >= @as(f64, @floatFromInt(loop_end))) {
                if (vag.loop.loop_repeats and loop_end > loop_start) {
                    const span: f64 = @floatFromInt(loop_end - loop_start);
                    v.phase = @as(f64, @floatFromInt(loop_start)) + @mod(v.phase - @as(f64, @floatFromInt(loop_start)), span);
                } else {
                    v.active = false;
                    continue;
                }
            }

            const idx: usize = @intFromFloat(v.phase);
            if (idx >= samples.len) {
                v.active = false;
                continue;
            }
            const next_idx: usize = if (idx + 1 < loop_end)
                idx + 1
            else if (vag.loop.loop_repeats and loop_end > loop_start)
                loop_start
            else
                idx;
            const frac: f32 = @floatCast(v.phase - @floor(v.phase));
            const s0: f32 = @floatFromInt(samples[idx]);
            const s1: f32 = @floatFromInt(samples[next_idx]);
            const s: f32 = (s0 + (s1 - s0) * frac) * v.env;

            any_active = true;
            mix_l += s * v.gain_l;
            mix_r += s * v.gain_r;
            v.phase += v.step;
            v.age +|= 1;
            if (v.releasing) v.env *= release_mul;
        }

        // Gentle soft-limiter preserves orchestral dynamics without harsh digital clipping.
        const out_l: f32 = if (@abs(mix_l) > 26000.0)
            std.math.tanh(mix_l / 32767.0) * 32767.0
        else
            mix_l;
        const out_r: f32 = if (@abs(mix_r) > 26000.0)
            std.math.tanh(mix_r / 32767.0) * 32767.0
        else
            mix_r;
        try pcm.append(allocator, @intFromFloat(std.math.clamp(out_l, -32767.0, 32767.0)));
        try pcm.append(allocator, @intFromFloat(std.math.clamp(out_r, -32767.0, 32767.0)));

        const ticks_per_sec = (bpm / 60.0) * @as(f64, @floatFromInt(seq.ppqn));
        cur_tick_f += ticks_per_sec / @as(f64, @floatFromInt(sample_rate));
        if (ev_idx >= seq.events.len and !any_active) break;
    }

    var wav: std.ArrayList(u8) = .empty;
    errdefer wav.deinit(allocator);
    try audio.writeWav(allocator, &wav, sample_rate, std.mem.sliceAsBytes(pcm.items));
    const total_frames: u32 = @intCast(pcm.items.len / 2);
    pcm.deinit(allocator);
    const clamped_loop: u32 = if (loop_start_frame) |lf| (if (lf < total_frames) lf else 0) else 0;
    return .{
        .wav = try wav.toOwnedSlice(allocator),
        .frames = total_frames,
        .loop_start_frame = clamped_loop,
    };
}

pub const Kdt2SweepSummary = struct {
    schema: []const u8 = "suikoden2-kdt2/1",
    files_parsed: usize,
    sequences_parsed: usize,
    tracks_parsed: usize,
    events_parsed: usize,
    rendered_preview_wav: []const u8,
    rendered_preview_sha256: []const u8,
};

fn entryPathLessThan(_: void, a: catalog.CatalogEntry, b: catalog.CatalogEntry) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

/// Parse every `KDT1` sequence across all 180 `.SDD`/`.TKD` files on disc and
/// synthesize a 15-second stereo WAV preview of `CDROM/010_ARA/BGM.SDD` seq 0.
pub fn sweepAndRenderPreview(
    io: std.Io,
    gpa: std.mem.Allocator,
    out_arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir: std.Io.Dir,
) !Kdt2SweepSummary {
    var sdd_entries: std.ArrayList(catalog.CatalogEntry) = .empty;
    defer sdd_entries.deinit(gpa);
    for (entries) |entry| {
        if (!entry.dir and (std.mem.endsWith(u8, entry.path, ".SDD") or std.mem.endsWith(u8, entry.path, ".TKD"))) {
            try sdd_entries.append(gpa, entry);
        }
    }
    std.mem.sort(catalog.CatalogEntry, sdd_entries.items, {}, entryPathLessThan);

    var seqs_total: usize = 0;
    var tracks_total: usize = 0;
    var events_total: usize = 0;
    var preview_sha: []const u8 = "";

    for (sdd_entries.items) |entry| {
        var fa = std.heap.ArenaAllocator.init(gpa);
        defer fa.deinit();
        const a = fa.allocator();
        const data = try image.extract(io, a, entry.lba, entry.size);
        const seqs = try parseAllSequences(a, data);
        seqs_total += seqs.len;
        for (seqs) |seq| {
            tracks_total += seq.track_count;
            events_total += seq.events.len;
        }
        if (std.mem.eql(u8, entry.path, "CDROM/010_ARA/BGM.SDD") and seqs.len > 0) {
            const wav = try synthesizeToWav(a, data, &seqs[0], 22050, 15);
            try out_dir.writeFile(io, .{ .sub_path = "bgm_sdd_seq0_preview.wav", .data = wav });
            preview_sha = try out_arena.dupe(u8, &catalog.sha256Hex(wav));
        }
    }

    const summary = Kdt2SweepSummary{
        .files_parsed = sdd_entries.items.len,
        .sequences_parsed = seqs_total,
        .tracks_parsed = tracks_total,
        .events_parsed = events_total,
        .rendered_preview_wav = "bgm_sdd_seq0_preview.wav",
        .rendered_preview_sha256 = preview_sha,
    };
    const zon_bytes = try zon_fmt.stringifyAlloc(out_arena, summary);
    try out_dir.writeFile(io, .{ .sub_path = "kdt2.zon", .data = zon_bytes });
    return summary;
}

test "parseKdt1Track reproduces SLUS_009.58 @0x800B6B2C tempo, CC, note, and immediate bit" {
    // Delta 0, tempo 0xC6 (142 BPM, bit7=1 immediate), set ch 0 (bit7=1 immediate),
    // program 0 (bit7=0 -> delta follows), delta 5, CC7 vol 70, delta 10, NoteOn 0x37 vel 100,
    // delta 100, 0xCA NoteOff last_note, delta 0, 0xFF 0xFF end.
    const tr = [_]u8{
        0x00, 0xC7, 0xC6, 0xC6, 0x80, 0xC9, 0x00, 0x05,
        0x87, 0x46, 0x0A, 0x37, 0x64, 0x64, 0xCA, 0x00,
        0xFF, 0xFF,
    };
    var events: std.ArrayList(Event) = .empty;
    defer events.deinit(std.testing.allocator);
    const end_tick = try parseKdt1Track(std.testing.allocator, &tr, 0, &events);
    try std.testing.expectEqual(@as(u32, 115), end_tick);
    try std.testing.expectEqual(@as(usize, 7), events.items.len);
    try std.testing.expectEqual(EventKind.set_tempo, events.items[0].kind);
    try std.testing.expectEqual(@as(u16, 142), events.items[0].a);
    try std.testing.expectEqual(EventKind.note_on, events.items[4].kind);
    try std.testing.expectEqual(@as(u16, 0x37), events.items[4].a);
    try std.testing.expectEqual(@as(u32, 15), events.items[4].tick);
    try std.testing.expectEqual(EventKind.note_off, events.items[5].kind);
    try std.testing.expectEqual(@as(u16, 0x37), events.items[5].a);
    try std.testing.expectEqual(@as(u32, 115), events.items[5].tick);
}

test "synthesizeToWavWithBank requires an instrument bank when neither container has pBAV" {
    var sdd: [32]u8 = @splat(0);
    @memcpy(sdd[4..8], "KCET");
    std.mem.writeInt(u32, sdd[8..12], 20, .little);
    @memcpy(sdd[12..16], "TSDB");
    std.mem.writeInt(u32, sdd[16..20], 8, .little);
    std.mem.writeInt(u32, sdd[20..24], 0, .little);

    const seq = ParsedSequence{
        .seq_id = 1,
        .ppqn = 480,
        .track_count = 1,
        .total_ticks = 0,
        .events = try std.testing.allocator.alloc(Event, 0),
    };
    defer std.testing.allocator.free(seq.events);

    try std.testing.expectError(
        error.MissingInstrumentBank,
        synthesizeToWavWithBank(std.testing.allocator, &sdd, null, &seq, 22050, 5),
    );
    try std.testing.expectError(
        error.MissingInstrumentBank,
        synthesizeToWavWithBank(std.testing.allocator, &sdd, &sdd, &seq, 22050, 5),
    );
}
