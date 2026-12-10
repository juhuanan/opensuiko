//! Production PS1 SPU synthesis primitives -- the Zig counterpart of
//! `kit/tools/seq/spu_fir.py`, `kit/tools/seq/spu.py`, `kit/tools/seq/reverb.py`
//! (`signed`, `mix_sample`), and `kit/tools/seq/render_seq.py` (`pitch_register`).
//!
//! All integer arithmetic preserves the Python oracle's exact bit-widths,
//! signed two's-complement wrapping, arithmetic right shifts (floor toward
//! -infinity), saturation, and IEEE-754 floor/fmod semantics.

const std = @import("std");
const catalog = @import("catalog.zig");
const items = @import("items.zig");

pub const Error = error{
    InvalidMasterVolume,
    PitchLookupOutsideMain,
};

pub const env_max: i32 = 0x7FFF;
pub const default_master_volume: i32 = 16383;
const pitch_table_va: isize = 0x80178424;

/// PS1 SPU 4-tap Gaussian interpolation table (256 phases x 4 taps),
/// transcribed verbatim from `kit/tools/seq/spu_fir.py` (Mednafen
/// `spu_fir_table.inc`, GPL).
pub const fir: [256][4]i16 = .{
    .{ 4807, 22963, 4871, -1 },
    .{ 4744, 22962, 4935, -1 },
    .{ 4681, 22960, 5000, -1 },
    .{ 4619, 22957, 5065, -1 },
    .{ 4557, 22953, 5131, -1 },
    .{ 4495, 22948, 5197, -1 },
    .{ 4435, 22942, 5264, -1 },
    .{ 4374, 22935, 5332, -1 },
    .{ 4315, 22927, 5399, -1 },
    .{ 4255, 22918, 5468, -1 },
    .{ 4197, 22908, 5536, -1 },
    .{ 4138, 22897, 5606, -1 },
    .{ 4081, 22885, 5676, -1 },
    .{ 4023, 22872, 5746, -1 },
    .{ 3967, 22857, 5817, -1 },
    .{ 3910, 22842, 5888, -1 },
    .{ 3855, 22826, 5959, 0 },
    .{ 3799, 22809, 6032, 0 },
    .{ 3745, 22791, 6104, 0 },
    .{ 3691, 22772, 6177, 0 },
    .{ 3637, 22752, 6251, 0 },
    .{ 3584, 22731, 6325, 0 },
    .{ 3531, 22709, 6400, 0 },
    .{ 3479, 22686, 6475, 1 },
    .{ 3427, 22662, 6550, 1 },
    .{ 3376, 22637, 6626, 1 },
    .{ 3325, 22611, 6702, 1 },
    .{ 3275, 22584, 6779, 2 },
    .{ 3225, 22556, 6856, 2 },
    .{ 3176, 22527, 6934, 2 },
    .{ 3128, 22498, 7012, 3 },
    .{ 3079, 22467, 7091, 3 },
    .{ 3032, 22435, 7170, 3 },
    .{ 2985, 22402, 7249, 4 },
    .{ 2938, 22369, 7329, 4 },
    .{ 2892, 22334, 7409, 5 },
    .{ 2846, 22299, 7490, 5 },
    .{ 2801, 22262, 7571, 6 },
    .{ 2756, 22225, 7653, 7 },
    .{ 2712, 22187, 7735, 7 },
    .{ 2668, 22148, 7817, 8 },
    .{ 2624, 22107, 7900, 9 },
    .{ 2582, 22066, 7983, 9 },
    .{ 2539, 22025, 8066, 10 },
    .{ 2497, 21982, 8150, 11 },
    .{ 2456, 21938, 8234, 12 },
    .{ 2415, 21893, 8319, 13 },
    .{ 2374, 21848, 8404, 14 },
    .{ 2334, 21801, 8489, 15 },
    .{ 2295, 21754, 8575, 16 },
    .{ 2256, 21706, 8661, 17 },
    .{ 2217, 21657, 8748, 18 },
    .{ 2179, 21607, 8834, 19 },
    .{ 2141, 21556, 8922, 21 },
    .{ 2104, 21505, 9009, 22 },
    .{ 2067, 21452, 9097, 24 },
    .{ 2031, 21399, 9185, 25 },
    .{ 1995, 21345, 9273, 27 },
    .{ 1959, 21290, 9362, 28 },
    .{ 1924, 21235, 9451, 30 },
    .{ 1890, 21178, 9541, 32 },
    .{ 1856, 21121, 9630, 33 },
    .{ 1822, 21063, 9720, 35 },
    .{ 1789, 21004, 9811, 37 },
    .{ 1756, 20944, 9901, 39 },
    .{ 1723, 20884, 9992, 41 },
    .{ 1691, 20822, 10083, 44 },
    .{ 1660, 20760, 10174, 46 },
    .{ 1628, 20698, 10266, 48 },
    .{ 1598, 20634, 10358, 51 },
    .{ 1567, 20570, 10450, 53 },
    .{ 1537, 20505, 10542, 56 },
    .{ 1508, 20439, 10635, 58 },
    .{ 1479, 20373, 10727, 61 },
    .{ 1450, 20306, 10820, 64 },
    .{ 1422, 20238, 10913, 67 },
    .{ 1394, 20169, 11007, 70 },
    .{ 1366, 20100, 11100, 73 },
    .{ 1339, 20030, 11194, 77 },
    .{ 1312, 19959, 11288, 80 },
    .{ 1286, 19888, 11382, 84 },
    .{ 1260, 19816, 11476, 87 },
    .{ 1234, 19744, 11571, 91 },
    .{ 1209, 19671, 11665, 95 },
    .{ 1184, 19597, 11760, 99 },
    .{ 1160, 19522, 11855, 103 },
    .{ 1136, 19447, 11950, 107 },
    .{ 1112, 19372, 12045, 111 },
    .{ 1089, 19295, 12140, 116 },
    .{ 1066, 19219, 12236, 120 },
    .{ 1043, 19141, 12331, 125 },
    .{ 1020, 19063, 12427, 130 },
    .{ 999, 18985, 12522, 135 },
    .{ 977, 18905, 12618, 140 },
    .{ 956, 18826, 12714, 145 },
    .{ 935, 18746, 12809, 150 },
    .{ 914, 18665, 12905, 156 },
    .{ 894, 18584, 13001, 161 },
    .{ 874, 18502, 13097, 167 },
    .{ 854, 18420, 13193, 173 },
    .{ 835, 18337, 13289, 179 },
    .{ 816, 18254, 13385, 186 },
    .{ 797, 18170, 13481, 192 },
    .{ 779, 18086, 13577, 199 },
    .{ 761, 18001, 13673, 205 },
    .{ 743, 17916, 13769, 212 },
    .{ 726, 17830, 13865, 219 },
    .{ 708, 17744, 13961, 227 },
    .{ 692, 17658, 14056, 234 },
    .{ 675, 17571, 14152, 242 },
    .{ 659, 17484, 14248, 250 },
    .{ 643, 17396, 14343, 257 },
    .{ 627, 17308, 14439, 266 },
    .{ 612, 17220, 14534, 274 },
    .{ 597, 17131, 14630, 283 },
    .{ 582, 17042, 14725, 291 },
    .{ 567, 16953, 14820, 300 },
    .{ 553, 16863, 14915, 309 },
    .{ 539, 16773, 15010, 319 },
    .{ 525, 16682, 15104, 328 },
    .{ 512, 16592, 15199, 338 },
    .{ 498, 16500, 15293, 348 },
    .{ 485, 16409, 15387, 358 },
    .{ 473, 16317, 15481, 369 },
    .{ 460, 16226, 15575, 379 },
    .{ 448, 16133, 15669, 390 },
    .{ 436, 16041, 15762, 401 },
    .{ 424, 15948, 15855, 412 },
    .{ 412, 15855, 15948, 424 },
    .{ 401, 15762, 16041, 436 },
    .{ 390, 15669, 16133, 448 },
    .{ 379, 15575, 16226, 460 },
    .{ 369, 15481, 16317, 473 },
    .{ 358, 15387, 16409, 485 },
    .{ 348, 15293, 16500, 498 },
    .{ 338, 15199, 16592, 512 },
    .{ 328, 15104, 16682, 525 },
    .{ 319, 15010, 16773, 539 },
    .{ 309, 14915, 16863, 553 },
    .{ 300, 14820, 16953, 567 },
    .{ 291, 14725, 17042, 582 },
    .{ 283, 14630, 17131, 597 },
    .{ 274, 14534, 17220, 612 },
    .{ 266, 14439, 17308, 627 },
    .{ 257, 14343, 17396, 643 },
    .{ 250, 14248, 17484, 659 },
    .{ 242, 14152, 17571, 675 },
    .{ 234, 14056, 17658, 692 },
    .{ 227, 13961, 17744, 708 },
    .{ 219, 13865, 17830, 726 },
    .{ 212, 13769, 17916, 743 },
    .{ 205, 13673, 18001, 761 },
    .{ 199, 13577, 18086, 779 },
    .{ 192, 13481, 18170, 797 },
    .{ 186, 13385, 18254, 816 },
    .{ 179, 13289, 18337, 835 },
    .{ 173, 13193, 18420, 854 },
    .{ 167, 13097, 18502, 874 },
    .{ 161, 13001, 18584, 894 },
    .{ 156, 12905, 18665, 914 },
    .{ 150, 12809, 18746, 935 },
    .{ 145, 12714, 18826, 956 },
    .{ 140, 12618, 18905, 977 },
    .{ 135, 12522, 18985, 999 },
    .{ 130, 12427, 19063, 1020 },
    .{ 125, 12331, 19141, 1043 },
    .{ 120, 12236, 19219, 1066 },
    .{ 116, 12140, 19295, 1089 },
    .{ 111, 12045, 19372, 1112 },
    .{ 107, 11950, 19447, 1136 },
    .{ 103, 11855, 19522, 1160 },
    .{ 99, 11760, 19597, 1184 },
    .{ 95, 11665, 19671, 1209 },
    .{ 91, 11571, 19744, 1234 },
    .{ 87, 11476, 19816, 1260 },
    .{ 84, 11382, 19888, 1286 },
    .{ 80, 11288, 19959, 1312 },
    .{ 77, 11194, 20030, 1339 },
    .{ 73, 11100, 20100, 1366 },
    .{ 70, 11007, 20169, 1394 },
    .{ 67, 10913, 20238, 1422 },
    .{ 64, 10820, 20306, 1450 },
    .{ 61, 10727, 20373, 1479 },
    .{ 58, 10635, 20439, 1508 },
    .{ 56, 10542, 20505, 1537 },
    .{ 53, 10450, 20570, 1567 },
    .{ 51, 10358, 20634, 1598 },
    .{ 48, 10266, 20698, 1628 },
    .{ 46, 10174, 20760, 1660 },
    .{ 44, 10083, 20822, 1691 },
    .{ 41, 9992, 20884, 1723 },
    .{ 39, 9901, 20944, 1756 },
    .{ 37, 9811, 21004, 1789 },
    .{ 35, 9720, 21063, 1822 },
    .{ 33, 9630, 21121, 1856 },
    .{ 32, 9541, 21178, 1890 },
    .{ 30, 9451, 21235, 1924 },
    .{ 28, 9362, 21290, 1959 },
    .{ 27, 9273, 21345, 1995 },
    .{ 25, 9185, 21399, 2031 },
    .{ 24, 9097, 21452, 2067 },
    .{ 22, 9009, 21505, 2104 },
    .{ 21, 8922, 21556, 2141 },
    .{ 19, 8834, 21607, 2179 },
    .{ 18, 8748, 21657, 2217 },
    .{ 17, 8661, 21706, 2256 },
    .{ 16, 8575, 21754, 2295 },
    .{ 15, 8489, 21801, 2334 },
    .{ 14, 8404, 21848, 2374 },
    .{ 13, 8319, 21893, 2415 },
    .{ 12, 8234, 21938, 2456 },
    .{ 11, 8150, 21982, 2497 },
    .{ 10, 8066, 22025, 2539 },
    .{ 9, 7983, 22066, 2582 },
    .{ 9, 7900, 22107, 2624 },
    .{ 8, 7817, 22148, 2668 },
    .{ 7, 7735, 22187, 2712 },
    .{ 7, 7653, 22225, 2756 },
    .{ 6, 7571, 22262, 2801 },
    .{ 5, 7490, 22299, 2846 },
    .{ 5, 7409, 22334, 2892 },
    .{ 4, 7329, 22369, 2938 },
    .{ 4, 7249, 22402, 2985 },
    .{ 3, 7170, 22435, 3032 },
    .{ 3, 7091, 22467, 3079 },
    .{ 3, 7012, 22498, 3128 },
    .{ 2, 6934, 22527, 3176 },
    .{ 2, 6856, 22556, 3225 },
    .{ 2, 6779, 22584, 3275 },
    .{ 1, 6702, 22611, 3325 },
    .{ 1, 6626, 22637, 3376 },
    .{ 1, 6550, 22662, 3427 },
    .{ 1, 6475, 22686, 3479 },
    .{ 0, 6400, 22709, 3531 },
    .{ 0, 6325, 22731, 3584 },
    .{ 0, 6251, 22752, 3637 },
    .{ 0, 6177, 22772, 3691 },
    .{ 0, 6104, 22791, 3745 },
    .{ 0, 6032, 22809, 3799 },
    .{ 0, 5959, 22826, 3855 },
    .{ -1, 5888, 22842, 3910 },
    .{ -1, 5817, 22857, 3967 },
    .{ -1, 5746, 22872, 4023 },
    .{ -1, 5676, 22885, 4081 },
    .{ -1, 5606, 22897, 4138 },
    .{ -1, 5536, 22908, 4197 },
    .{ -1, 5468, 22918, 4255 },
    .{ -1, 5399, 22927, 4315 },
    .{ -1, 5332, 22935, 4374 },
    .{ -1, 5264, 22942, 4435 },
    .{ -1, 5197, 22948, 4495 },
    .{ -1, 5131, 22953, 4557 },
    .{ -1, 5065, 22957, 4619 },
    .{ -1, 5000, 22960, 4681 },
    .{ -1, 4935, 22962, 4744 },
    .{ -1, 4871, 22963, 4807 },
};

pub const FIR = fir;

pub fn clamp16(v: i32) i16 {
    if (v > 32767) return 32767;
    if (v < -32768) return -32768;
    return @intCast(v);
}

fn clamp16I64(v: i64) i16 {
    if (v > 32767) return 32767;
    if (v < -32768) return -32768;
    return @intCast(v);
}

pub const VcDelta = struct {
    inc: i32,
    div: i32,
};

/// Exact transcription of `spu.calc_vc_delta` (Mednafen's `CalcVCDelta`).
pub fn calcVcDelta(
    zs: i32,
    speed: i32,
    log_mode: bool,
    dec_mode: bool,
    inv_increment: bool,
    current: i32,
) VcDelta {
    var increment: i32 = 7 - (speed & 0x3);
    if (inv_increment) {
        increment = ~increment;
    }
    var divinco: i32 = 32768;

    if (speed < 0x2C) {
        const shift: u5 = @intCast((0x2F - speed) >> 2);
        increment <<= shift;
    }
    if (speed >= 0x30) {
        const shift = (speed - 0x2C) >> 2;
        divinco = if (shift >= 31) 0 else divinco >> @as(u5, @intCast(shift));
    }

    if (log_mode) {
        if (dec_mode) {
            increment = @intCast((@as(i64, current) * @as(i64, increment)) >> 15);
        } else {
            if ((current & 0x7FFF) >= 0x6000) {
                if (speed < 0x28) {
                    increment >>= 2;
                } else if (speed >= 0x2C) {
                    divinco >>= 2;
                } else {
                    increment >>= 1;
                    divinco >>= 1;
                }
            }
        }
    }

    if (divinco == 0 and speed < zs) {
        divinco = 1;
    }

    return .{ .inc = increment, .div = divinco };
}

pub const Phase = enum {
    attack,
    decay,
    sustain,
    release,
    off,
};

/// One SPU voice's ADSR envelope state machine (`spu.Envelope`).
pub const Envelope = struct {
    attack_rate: i32,
    decay_rate: i32,
    sustain_rate: i32,
    release_rate: i32,
    sustain_level: i32,
    attack_exp: bool,
    sustain_exp: bool,
    sustain_dec: bool,
    release_exp: bool,
    level: i32,
    divider: i32,
    phase: Phase,

    pub fn init(adsr1: u16, adsr2: u16) Envelope {
        return .{
            .attack_exp = (adsr1 & 0x8000) != 0,
            .attack_rate = @intCast((adsr1 >> 8) & 0x7F),
            .decay_rate = @as(i32, @intCast((adsr1 >> 4) & 0x0F)) << 2,
            .sustain_level = (@as(i32, @intCast(adsr1 & 0x0F)) + 1) << 11,

            .sustain_exp = (adsr2 & 0x8000) != 0,
            .sustain_dec = (adsr2 & 0x4000) != 0,
            .sustain_rate = @intCast((adsr2 >> 6) & 0x7F),
            .release_exp = (adsr2 & 0x0020) != 0,
            .release_rate = @as(i32, @intCast(adsr2 & 0x1F)) << 2,

            .level = 0,
            .divider = 0,
            .phase = .attack,
        };
    }

    pub fn keyOn(self: *Envelope) void {
        self.level = 0;
        self.divider = 0;
        self.phase = .attack;
    }

    pub fn keyOff(self: *Envelope) void {
        self.divider = 0;
        self.phase = .release;
    }

    /// Advance one sample and return the current envelope level (`0..0x7FFF`).
    pub fn step(self: *Envelope) i32 {
        if (self.phase == .attack and self.level >= env_max) {
            self.phase = .decay;
        }

        const delta_and_reset: struct { delta: VcDelta, of_reset: i32 } = switch (self.phase) {
            .attack => .{
                .delta = calcVcDelta(0x7F, self.attack_rate, self.attack_exp, false, false, self.level),
                .of_reset = env_max,
            },
            .decay => .{
                .delta = calcVcDelta(0x1F << 2, self.decay_rate, true, true, true, self.level),
                .of_reset = 0,
            },
            .sustain => .{
                .delta = calcVcDelta(0x7F, self.sustain_rate, self.sustain_exp, self.sustain_dec, self.sustain_dec, self.level),
                .of_reset = if (self.sustain_dec) 0 else env_max,
            },
            .release => .{
                .delta = calcVcDelta(0x1F << 2, self.release_rate, self.release_exp, true, true, self.level),
                .of_reset = 0,
            },
            .off => return 0,
        };

        self.divider += delta_and_reset.delta.div;
        if ((self.divider & 0x8000) != 0) {
            const prev = self.level;
            self.divider = 0;
            self.level += delta_and_reset.delta.inc;

            if (self.phase == .attack) {
                if ((((prev ^ self.level) & self.level) & 0x8000) != 0) {
                    self.level = delta_and_reset.of_reset;
                }
            } else {
                if (((self.level & 0x8000) != 0) or self.level < 0) {
                    self.level = delta_and_reset.of_reset;
                }
            }

            if (self.phase == .decay and self.level < self.sustain_level) {
                self.phase = .sustain;
            }
        }

        if (self.level < 0) {
            self.level = 0;
        } else if (self.level > env_max) {
            self.level = env_max;
        }
        return self.level;
    }
};

/// `spu.voice_levels`: MAIN 0x80154F08 setup (`/63` pans) and 0x80158460
/// updates (`/64` pans).
pub fn voiceLevels(
    volumes: [4]i32,
    pans: [3]i32,
    stereo: bool,
    sequence: [2]i32,
    direct: bool,
    update: bool,
) [2]i32 {
    const header: i64 = volumes[0];
    var level: i64 = @divFloor(header * 16383 * @as(i64, volumes[1]), 16129);
    level = @divFloor(level * @as(i64, volumes[2]) * @as(i64, volumes[3]), 16129);

    var left: i64 = if (direct) level else @divFloor(level * @as(i64, sequence[0]), 127);
    var right: i64 = if (direct) level else @divFloor(level * @as(i64, sequence[1]), 127);

    const denominator: i64 = if (update) 64 else 63;
    for (pans) |pan_raw| {
        const pan: i64 = pan_raw;
        if (pan < 64) {
            right = @divFloor(right * pan, denominator);
        } else {
            left = @divFloor(left * (127 - pan), denominator);
        }
    }

    if (!stereo) {
        const m = @max(left, right);
        left = m;
        right = m;
    }

    return .{
        @intCast(@divFloor(left * left, 16383)),
        @intCast(@divFloor(right * right, 16383)),
    };
}

/// One SPU voice (`spu.Voice`).
pub const Voice = struct {
    samples: []const i16,
    loop_start: usize,
    loop_end: usize,
    loops: bool,
    pos: f64,
    looped: bool,
    step: f64,
    env: Envelope,
    vol_l: f64,
    vol_r: f64,
    active: bool,
    last: i32,
    prev: i32,

    pub fn init(
        samples: []const i16,
        loop_start: usize,
        loop_end: usize,
        loops: bool,
        step: f64,
        adsr1: u16,
        adsr2: u16,
    ) Voice {
        return .{
            .samples = samples,
            .loop_start = loop_start,
            .loop_end = loop_end,
            .loops = loops,
            .pos = 0.0,
            .looped = false,
            .step = step,
            .env = Envelope.init(adsr1, adsr2),
            .vol_l = 1.0,
            .vol_r = 1.0,
            .active = true,
            .last = 0,
            .prev = 0,
        };
    }

    fn tapIndex(
        i: isize,
        ls: isize,
        body_end: isize,
        span: isize,
        nsrc: isize,
        can_loop: bool,
        looped: bool,
    ) usize {
        if (can_loop and (i >= body_end or (looped and i < ls))) {
            return @intCast(ls + @mod(i - ls, span));
        }
        if (i < 0) return 0;
        if (i >= nsrc) return @intCast(nsrc - 1);
        return @intCast(i);
    }

    /// Render up to `n` samples into `out_l`/`out_r` starting at `start`,
    /// returning the number of frames produced.
    pub fn render(self: *Voice, out_l: []f64, out_r: []f64, start: usize, n: usize) usize {
        return self.renderWithSend(out_l, out_r, start, n, null, null);
    }

    /// Same as `render`, optionally also accumulating post-pan samples at
    /// `0..n-1` into reverb send buffers `send_l`/`send_r`.
    pub fn renderWithSend(
        self: *Voice,
        out_l: []f64,
        out_r: []f64,
        start: usize,
        n: usize,
        send_l: ?[]f64,
        send_r: ?[]f64,
    ) usize {
        if (!self.active or self.samples.len == 0) return 0;

        const s = self.samples;
        const nsrc = s.len;
        const ls = self.loop_start;
        const le = self.loop_end;
        const can_loop = self.loops and ls <= le and le < nsrc;
        // Loop body includes the loop-END block: [ls, le + 28).
        const body_end: usize = if (can_loop) @min(le + 28, nsrc) else 0;
        const span: usize = if (can_loop) body_end - ls else 0;

        const ls_s: isize = @intCast(ls);
        const body_end_s: isize = @intCast(body_end);
        const span_s: isize = @intCast(span);
        const nsrc_s: isize = @intCast(nsrc);

        const ls_f: f64 = @floatFromInt(ls);
        const body_end_f: f64 = @floatFromInt(body_end);
        const span_f: f64 = @floatFromInt(span);
        const nsrc_f: f64 = @floatFromInt(nsrc);

        var produced: usize = 0;
        for (0..n) |k| {
            const idx = start + k;
            if (idx >= out_l.len or idx >= out_r.len) break;

            if (can_loop and self.pos >= body_end_f) {
                self.pos = ls_f + @rem(self.pos - ls_f, span_f);
                self.looped = true;
            } else if (!can_loop and self.pos >= nsrc_f) {
                self.env.level = 0;
                self.env.phase = .release;
                self.active = false;
                break;
            }

            const lvl = self.env.step();
            if (lvl <= 0 and self.env.phase == .release) {
                self.active = false;
                break;
            }

            var sample_idx: usize = @intFromFloat(self.pos);
            if (sample_idx >= nsrc) sample_idx = nsrc - 1;
            const frac = self.pos - @as(f64, @floatFromInt(sample_idx));
            const ph: usize = @as(usize, @intFromFloat(frac * 256.0)) & 0xFF;
            const c = fir[ph];

            const sample_idx_s: isize = @intCast(sample_idx);
            const a: i64 = s[tapIndex(sample_idx_s - 2, ls_s, body_end_s, span_s, nsrc_s, can_loop, self.looped)];
            const b: i64 = s[tapIndex(sample_idx_s - 1, ls_s, body_end_s, span_s, nsrc_s, can_loop, self.looped)];
            const cc: i64 = s[tapIndex(sample_idx_s, ls_s, body_end_s, span_s, nsrc_s, can_loop, self.looped)];
            const d: i64 = s[tapIndex(sample_idx_s + 1, ls_s, body_end_s, span_s, nsrc_s, can_loop, self.looped)];

            var v: i64 = (a * c[0] + b * c[1] + cc * c[2] + d * c[3]) >> 15;
            self.prev = self.last;
            self.last = @intCast(v);
            v = (v * @as(i64, lvl)) >> 15;

            const v_f: f64 = @floatFromInt(v);
            const left = @floor(v_f * self.vol_l);
            const right = @floor(v_f * self.vol_r);
            out_l[idx] += left;
            out_r[idx] += right;
            if (send_l) |sl| sl[k] += left;
            if (send_r) |sr| sr[k] += right;

            self.pos += self.step;
            produced += 1;
        }
        return produced;
    }
};

/// `reverb.signed`: wrap an integer into signed 16-bit range `[-32768, 32767]`.
pub fn signed16(value: i32) i32 {
    return @intCast(((@as(i64, value) + 32768) & 65535) - 32768);
}

/// `reverb.mix_sample`: signed wet depth, sum saturation, then signed static
/// master volume (Python default `master = 16383`).
pub fn mixSample(dry: i32, wet: i32, depth: i32, master: i32) Error!i16 {
    if (master < 0 or master >= 32768) return error.InvalidMasterVolume;
    const wet_scaled: i64 = (@as(i64, wet) * @as(i64, signed16(depth))) >> 15;
    const sum = clamp16I64(@as(i64, dry) + wet_scaled);
    const mixed: i64 = (@as(i64, sum) * @as(i64, signed16(master << 1))) >> 15;
    return clamp16I64(mixed);
}

/// `render_seq.pitch_register` (MAIN 0x80155C88 / 0x80155D44): table lookup
/// in MAIN.EXE at `0x80178424`, signed quotient toward zero, and 16-bit shift.
pub fn pitchRegister(
    main_body: []const u8,
    note: i32,
    center: i32,
    shift: i32,
    adjustment: ?i32,
) Error!u16 {
    return pitchRegisterAt(main_body, @intCast(pitch_table_va), note, center, shift, adjustment);
}

pub fn pitchRegisterAt(
    main_body: []const u8,
    table_va: u32,
    note: i32,
    center: i32,
    shift: i32,
    adjustment: ?i32,
) Error!u16 {
    var fraction: i32 = if (adjustment) |adj|
        ((adj & 65535) + shift) >> 3
    else
        shift >> 3;
    const carry: i32 = if (adjustment != null and fraction >= 16) 1 else 0;
    fraction = if (adjustment == null) @min(fraction, 15) else fraction - 16 * carry;

    const n: i32 = signed16(note + 60 - center + carry);
    const octave: i32 = @divTrunc(n, 12);
    const index: i32 = 16 * (n - 12 * octave) + fraction;

    // Negative remainders read before the nominal table, matching native code.
    const main_base_s: isize = @intCast(items.main_base);
    const off: isize = (@as(isize, @intCast(table_va)) - main_base_s) + 2 * @as(isize, index);
    if (main_body.len < 2 or off < 0 or off > @as(isize, @intCast(main_body.len - 2))) {
        return error.PitchLookupOutsideMain;
    }

    const uoff: usize = @intCast(off);
    var value: u32 = std.mem.readInt(u16, main_body[uoff..][0..2], .little);
    const amount: i32 = octave - 5;
    if (amount > 0) {
        value = value << @as(u5, @intCast(amount & 31));
    } else {
        value = value >> @as(u5, @intCast((-amount) & 31));
    }
    return @intCast(value & 65535);
}

test "FIR table matches spu_fir.py checksum and palindrome symmetry" {
    var raw: [256 * 4 * 2]u8 = undefined;
    for (fir, 0..) |row, i| {
        // Mirror symmetry: row[i] == reversed(row[255 - i]).
        const mirror = fir[255 - i];
        try std.testing.expectEqual(row[0], mirror[3]);
        try std.testing.expectEqual(row[1], mirror[2]);
        try std.testing.expectEqual(row[2], mirror[1]);
        try std.testing.expectEqual(row[3], mirror[0]);

        for (row, 0..) |coeff, j| {
            std.mem.writeInt(i16, raw[(i * 4 + j) * 2 ..][0..2], coeff, .little);
        }
    }
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(&raw, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    try std.testing.expectEqualStrings(
        "8c6eae12a42efeba4cc2d46bfdc4aa82ee9a044de48144cf46d01c1ce3707ea0",
        &hex,
    );
}

test "clamp16 saturates cleanly" {
    try std.testing.expectEqual(@as(i16, 32767), clamp16(32767));
    try std.testing.expectEqual(@as(i16, 32767), clamp16(100000));
    try std.testing.expectEqual(@as(i16, -32768), clamp16(-32768));
    try std.testing.expectEqual(@as(i16, -32768), clamp16(-100000));
    try std.testing.expectEqual(@as(i16, -1234), clamp16(-1234));
    try std.testing.expectEqual(@as(i16, 0), clamp16(0));
}

test "calcVcDelta matches spu.py across all rate and mode branches" {
    const Case = struct {
        zs: i32,
        speed: i32,
        log: bool,
        dec: bool,
        inv: bool,
        cur: i32,
        inc: i32,
        div: i32,
    };
    const cases = [_]Case{
        .{ .zs = 127, .speed = 0, .log = false, .dec = false, .inv = false, .cur = 0, .inc = 14336, .div = 32768 },
        .{ .zs = 127, .speed = 36, .log = true, .dec = false, .inv = false, .cur = 24576, .inc = 7, .div = 32768 },
        .{ .zs = 127, .speed = 42, .log = true, .dec = false, .inv = false, .cur = 24576, .inc = 5, .div = 16384 },
        .{ .zs = 127, .speed = 52, .log = true, .dec = false, .inv = false, .cur = 24576, .inc = 7, .div = 2048 },
        .{ .zs = 127, .speed = 126, .log = false, .dec = false, .inv = false, .cur = 0, .inc = 5, .div = 1 },
        .{ .zs = 127, .speed = 127, .log = false, .dec = false, .inv = false, .cur = 0, .inc = 4, .div = 0 },
        .{ .zs = 124, .speed = 0, .log = true, .dec = true, .inv = true, .cur = 32767, .inc = -16384, .div = 32768 },
        .{ .zs = 124, .speed = 48, .log = true, .dec = true, .inv = true, .cur = 1, .inc = -1, .div = 16384 },
        .{ .zs = 124, .speed = 120, .log = false, .dec = true, .inv = true, .cur = 10000, .inc = -8, .div = 1 },
    };
    for (cases) |c| {
        const got = calcVcDelta(c.zs, c.speed, c.log, c.dec, c.inv, c.cur);
        try std.testing.expectEqual(c.inc, got.inc);
        try std.testing.expectEqual(c.div, got.div);
    }
}

test "Envelope ADSR transitions match spu.py" {
    // Fast exponential decay from test_spu_envelope.py.
    var decay_env = Envelope.init(0, 0);
    decay_env.level = 32767;
    decay_env.phase = .decay;
    try std.testing.expectEqual(@as(i32, 16383), decay_env.step());
    try std.testing.expectEqual(@as(i32, 8191), decay_env.step());
    try std.testing.expectEqual(@as(i32, 4095), decay_env.step());
    try std.testing.expectEqual(@as(i32, 2047), decay_env.step());
    try std.testing.expectEqual(Phase.sustain, decay_env.phase);

    // Linear vs exponential release (bit 5 of adsr2).
    var linear = Envelope.init(0, 0);
    var exp_rel = Envelope.init(0, 0x20);
    try std.testing.expect(!linear.release_exp);
    try std.testing.expect(exp_rel.release_exp);
    linear.level = 32767;
    linear.keyOff();
    exp_rel.level = 32767;
    exp_rel.keyOff();
    try std.testing.expectEqual(@as(i32, 16383), linear.step());
    try std.testing.expectEqual(@as(i32, 0), linear.step());
    try std.testing.expectEqual(@as(i32, 16383), exp_rel.step());
    try std.testing.expectEqual(@as(i32, 8191), exp_rel.step());

    // Full attack -> decay -> sustain -> release trace verified against Python.
    var env = Envelope.init(0x0413, 0xC202);
    const expected_levels = [_]i32{
        7168,  14336, 21504, 28672, 32767,
        24575, 18431, 13823, 10367, 7775,
        6803,  5952,  5208,  4557,  3987,
        3488,  3052,  2670,  2336,  2044,
    };
    const expected_phases = [_]Phase{
        .attack,  .attack,  .attack,  .attack,  .attack,
        .decay,   .decay,   .decay,   .decay,   .sustain,
        .sustain, .sustain, .sustain, .sustain, .sustain,
        .sustain, .sustain, .sustain, .sustain, .sustain,
    };
    for (expected_levels, expected_phases) |want_lvl, want_phase| {
        try std.testing.expectEqual(want_lvl, env.step());
        try std.testing.expectEqual(want_phase, env.phase);
    }
    env.keyOff();
    try std.testing.expectEqual(@as(i32, 0), env.step());
    try std.testing.expectEqual(Phase.release, env.phase);
}

test "voiceLevels matches spu.voice_levels across setup/update/direct/mono" {
    try std.testing.expectEqual([2]i32{ 16383, 16383 }, voiceLevels(.{ 127, 127, 127, 127 }, .{ 64, 64, 64 }, true, .{ 127, 127 }, false, false));
    try std.testing.expectEqual([2]i32{ 437, 391 }, voiceLevels(.{ 127, 100, 90, 80 }, .{ 32, 64, 96 }, true, .{ 120, 110 }, false, false));
    try std.testing.expectEqual([2]i32{ 410, 379 }, voiceLevels(.{ 127, 100, 90, 80 }, .{ 32, 64, 96 }, true, .{ 120, 110 }, false, true));
    try std.testing.expectEqual([2]i32{ 521, 521 }, voiceLevels(.{ 127, 100, 90, 80 }, .{ 32, 64, 96 }, false, .{ 120, 110 }, true, false));
    try std.testing.expectEqual([2]i32{ 16383, 0 }, voiceLevels(.{ 127, 127, 127, 127 }, .{ 0, 64, 64 }, true, .{ 127, 127 }, false, false));
    try std.testing.expectEqual([2]i32{ 0, 16383 }, voiceLevels(.{ 127, 127, 127, 127 }, .{ 127, 64, 64 }, true, .{ 127, 127 }, false, false));
}

test "signed16 and mixSample match reverb.py" {
    try std.testing.expectEqual(@as(i32, 32767), signed16(32767));
    try std.testing.expectEqual(@as(i32, -32768), signed16(32768));
    try std.testing.expectEqual(@as(i32, -1), signed16(65535));
    try std.testing.expectEqual(@as(i32, -32768), signed16(-32768));
    try std.testing.expectEqual(@as(i32, 32767), signed16(-32769));

    try std.testing.expectEqual(@as(i16, 1628), try mixSample(1000, 2000, @divFloor(40 * 32767, 127), 16383));
    try std.testing.expectEqual(@as(i16, -24844), try mixSample(-12345, 25000, -16384, 16383));
    try std.testing.expectEqual(@as(i16, 32765), try mixSample(30000, 30000, 32767, 16383));
    try std.testing.expectEqual(@as(i16, -32766), try mixSample(-30000, -30000, 32767, 16383));
    try std.testing.expectEqual(@as(i16, -15000), try mixSample(10000, -5000, 0x8000, 16384));

    try std.testing.expectError(error.InvalidMasterVolume, mixSample(0, 0, 0, -1));
    try std.testing.expectError(error.InvalidMasterVolume, mixSample(0, 0, 0, 32768));
}

test "pitchRegister handles positive, negative remainder, carry, and bounds" {
    const allocator = std.testing.allocator;
    const base_off: usize = @intCast(pitch_table_va - @as(isize, @intCast(items.main_base)));
    const body = try allocator.alloc(u8, base_off + 512);
    defer allocator.free(body);
    @memset(body, 0);

    // index 0 -> 0x1000 (4096): note=60, center=60, shift=0 => n=60, octave=5, index=0, amount=0.
    std.mem.writeInt(u16, body[base_off..][0..2], 4096, .little);
    try std.testing.expectEqual(@as(u16, 4096), try pitchRegister(body, 60, 60, 0, null));
    // octave=4 (amount=-1): 4096 >> 1 = 2048.
    try std.testing.expectEqual(@as(u16, 2048), try pitchRegister(body, 48, 60, 0, null));
    // octave=6 (amount=+1): 4096 << 1 = 8192.
    try std.testing.expectEqual(@as(u16, 8192), try pitchRegister(body, 72, 60, 0, null));

    // Adjustment causing carry: shift=100, adjustment=50 => fraction=18 => carry=1, fraction=2.
    // n=61 => octave=5, index=16*1+2=18.
    std.mem.writeInt(u16, body[base_off + 2 * 18 ..][0..2], 4371, .little);
    try std.testing.expectEqual(@as(u16, 4371), try pitchRegister(body, 60, 60, 100, 50));

    // Negative remainder reads before the nominal table:
    // note=10, center=80, shift=0 => n=-10, octave=0, index=-160, amount=-5.
    const neg_off: usize = base_off - 2 * 160;
    std.mem.writeInt(u16, body[neg_off..][0..2], 0x2000, .little);
    try std.testing.expectEqual(@as(u16, 0x2000 >> 5), try pitchRegister(body, 10, 80, 0, null));

    // Out-of-bounds lookup fails loudly.
    try std.testing.expectError(error.PitchLookupOutsideMain, pitchRegister(body[0..16], 60, 60, 0, null));
}

test "Voice.render matches spu.py bit-for-bit across loop wrap and negative floor" {
    var samples: [84]i16 = undefined;
    for (0..samples.len) |i| {
        samples[i] = @intCast(@as(i32, @intCast(i)) * 537 - 15000);
    }

    var v = Voice.init(&samples, 28, 56, true, 1.375, 0x0013, 0x0002);
    v.env.phase = .sustain;
    v.env.level = 24000;
    v.env.sustain_rate = 127;
    v.vol_l = 0.75;
    v.vol_r = 0.25;

    var out_l: [100]f64 = @splat(0.0);
    var out_r: [100]f64 = @splat(0.0);
    const prod = v.render(&out_l, &out_r, 0, 100);
    try std.testing.expectEqual(@as(usize, 100), prod);
    try std.testing.expectEqual(@as(f64, 81.5), v.pos);
    try std.testing.expect(v.looped);
    try std.testing.expectEqual(@as(i32, 27383), v.last);
    try std.testing.expectEqual(@as(i32, 26649), v.prev);

    try std.testing.expectEqualSlices(f64, &.{ -8208.0, -8089.0, -7694.0, -7290.0, -6885.0, -6482.0, -6078.0, -5673.0 }, out_l[0..8]);
    try std.testing.expectEqualSlices(f64, &.{ 7659.0, 8063.0, 8467.0, 8871.0, 9274.0, 9679.0, 10083.0, 10487.0 }, out_l[40..48]);
    try std.testing.expectEqualSlices(f64, &.{ 4071.0, 4205.0, 4340.0, 4475.0, 4610.0, 4744.0, 4879.0, 5013.0 }, out_r[92..100]);

    // Low-level negative samples preserve floor(-eps) == -1 and send buffer parity.
    const neg_samples: [112]i16 = @splat(-1000);
    var q = Voice.init(&neg_samples, 56, 84, true, 1.0, 0, 0);
    q.env.phase = .sustain;
    q.env.level = 32767;
    q.env.sustain_rate = 127;
    q.vol_l = 1.0 / 16384.0;
    q.vol_r = 0.5;
    var ql: [40]f64 = @splat(0.0);
    var qr: [40]f64 = @splat(0.0);
    var sl: [20]f64 = @splat(0.0);
    var sr: [20]f64 = @splat(0.0);
    _ = q.renderWithSend(&ql, &qr, 10, 20, &sl, &sr);
    try std.testing.expectEqualSlices(f64, ql[10..30], &sl);
    try std.testing.expectEqualSlices(f64, qr[10..30], &sr);
    try std.testing.expectEqual(@as(f64, -1.0), sl[0]);
}

test "Voice non-repeating end mutes envelope and stops" {
    const samples: [28]i16 = @splat(1000);
    var v = Voice.init(&samples, 0, 0, false, 1.0, 0, 0);
    v.env.phase = .sustain;
    v.env.level = 32767;
    v.env.sustain_rate = 127;
    var out_l: [40]f64 = @splat(0.0);
    var out_r: [40]f64 = @splat(0.0);
    const prod = v.render(&out_l, &out_r, 0, 40);
    try std.testing.expectEqual(@as(usize, 28), prod);
    try std.testing.expect(!v.active);
    try std.testing.expectEqual(@as(i32, 0), v.env.level);
    try std.testing.expectEqual(Phase.release, v.env.phase);
    try std.testing.expectEqual(@as(f64, 0.0), out_l[28]);
}

test "calcVcDelta rate signs and divider bounds across all 128 rates" {
    const levels = [_]i32{ 0, 1, 24575, 24576, 32767 };
    for (0..128) |rate_u| {
        const rate: i32 = @intCast(rate_u);
        for (levels) |level| {
            for ([2]bool{ false, true }) |log_mode| {
                const up = calcVcDelta(127, rate, log_mode, false, false, level);
                const down = calcVcDelta(127, rate, log_mode, true, true, level);
                try std.testing.expect(up.inc >= 0);
                try std.testing.expect(down.inc <= 0);
                try std.testing.expect(up.div >= 0 and up.div <= 32768);
                try std.testing.expect(down.div >= 0 and down.div <= 32768);
            }
        }
    }
}

test "Voice chunked render and one-block loop match spu.py" {
    var samples: [112]i16 = undefined;
    for (0..112) |i| samples[i] = @intCast(i);

    var whole = Voice.init(&samples, 56, 84, true, 1.0, 0, 0);
    whole.env.phase = .sustain;
    whole.env.level = 32767;
    whole.env.sustain_rate = 127;
    var al: [240]f64 = @splat(0.0);
    var ar: [240]f64 = @splat(0.0);
    _ = whole.render(&al, &ar, 0, 240);

    var chunked = Voice.init(&samples, 56, 84, true, 1.0, 0, 0);
    chunked.env.phase = .sustain;
    chunked.env.level = 32767;
    chunked.env.sustain_rate = 127;
    var bl: [240]f64 = @splat(0.0);
    var br: [240]f64 = @splat(0.0);
    _ = chunked.render(&bl, &br, 0, 112);
    _ = chunked.render(&bl, &br, 112, 128);
    try std.testing.expectEqualSlices(f64, &al, &bl);
    try std.testing.expectEqualSlices(f64, &ar, &br);

    // One-block loop (ls=0, le=0 -> 28-sample loop body): after 100 steps, pos == 16.0.
    const one_block: [28]i16 = @splat(1000);
    var v = Voice.init(&one_block, 0, 0, true, 1.0, 0, 0);
    v.env.phase = .sustain;
    v.env.level = 32767;
    v.env.sustain_rate = 127;
    var ol: [100]f64 = @splat(0.0);
    var or_: [100]f64 = @splat(0.0);
    _ = v.render(&ol, &or_, 0, 100);
    try std.testing.expect(v.active and v.looped);
    try std.testing.expectEqual(@as(f64, 16.0), v.pos);
}

test "pitchRegister matches render_seq.py against MAIN.EXE when disc is present" {
    const disc = @import("disc.zig");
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

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const body = (try catalog.readReferenceMain(io, arena.allocator(), &image)).body;

    try std.testing.expectEqual(@as(u16, 4096), try pitchRegister(body, 60, 60, 0, null));
    try std.testing.expectEqual(@as(u16, 4323), try pitchRegister(body, 60, 60, 124, null));
    try std.testing.expectEqual(@as(u16, 2048), try pitchRegister(body, 48, 60, 0, null));
    try std.testing.expectEqual(@as(u16, 8192), try pitchRegister(body, 72, 60, 0, null));
    try std.testing.expectEqual(@as(u16, 0), try pitchRegister(body, 10, 80, 0, null));
    try std.testing.expectEqual(@as(u16, 4371), try pitchRegister(body, 60, 60, 100, 50));
    try std.testing.expectEqual(@as(u16, 4292), try pitchRegister(body, 60, 60, 100, 10));
    try std.testing.expectEqual(@as(u16, 0), try pitchRegister(body, 120, 60, 0, null));
    try std.testing.expectEqual(@as(u16, 128), try pitchRegister(body, 0, 60, 0, null));
}
