//! US resident rand/srand and the named mode-8 clock boundary. A package
//! describes the program, never a mutable word, observed play clock or seed.
const std = @import("std");

pub const Source = struct {
    state_address: u32,
    phase_address: u32,
    clock_offsets: [3]u16, // GAME, hours/minutes/seconds
    seed_weights: [4]u16, // hours/minutes/seconds/phase
    multiplier: u32,
    increment: u16,
    mask: u16,
    mode8_setter: u32,
    named_result: u8,

    pub fn validate(s: Source) !void {
        if (s.state_address != 0x80109960 or s.phase_address != 0x8010d704 or
            s.clock_offsets[0] != 0x9a52 or s.clock_offsets[1] != 0x9a54 or s.clock_offsets[2] != 0x9a56 or
            !std.mem.eql(u16, &s.seed_weights, &.{ 1, 5, 10, 1000 }) or
            s.multiplier != 0x41c64e6d or s.increment != 12345 or s.mask != 0x7fff or
            s.mode8_setter != 0x800d4c5c or s.named_result != 2)
            return error.UnrecognizedS2RandomOrigin;
    }
    /// Called at 8006DE78, not a draw. Numeric equality doesn't establish
    /// who produced this sample, nor which field callbacks have since run.
    pub fn wordAtSetter(s: Source, c: Clock) !u32 {
        try s.validate();
        if (!c.valid()) return error.InvalidS2Clock;
        var sum: u32 = 0;
        for ([_]u16{ c.hours, c.minutes, c.seconds, c.phase }, s.seed_weights) |n, w| sum += @as(u32, n) * w;
        return sum;
    }
};

pub const Clock = struct {
    hours: u16,
    minutes: u8,
    seconds: u8,
    phase: u8,
    pub fn valid(c: Clock) bool {
        return c.hours <= 999 and c.minutes < 60 and c.seconds < 60 and c.phase < 60;
    }
    /// SAVE1/BLOAD copy three halfwords. The fractional phase is separate
    /// process memory and must be observed, including an actual zero.
    pub fn fromRegisters(hms: *const [6]u8, process_phase: ?u32) !Clock {
        const c: Clock = .{ .hours = std.mem.readInt(u16, hms[0..2], .little), .minutes = std.math.cast(u8, std.mem.readInt(u16, hms[2..4], .little)) orelse return error.InvalidS2Clock, .seconds = std.math.cast(u8, std.mem.readInt(u16, hms[4..6], .little)) orelse return error.InvalidS2Clock, .phase = std.math.cast(u8, process_phase orelse return error.MissingS2ProcessPhase) orelse return error.InvalidS2Clock };
        if (!c.valid()) return error.InvalidS2Clock;
        return c;
    }
    /// BOOT+1588 clears 3 bytes beginning at +9A52, not six. For valid
    /// native minutes the untouched high byte is zero. No seconds/phase reset.
    pub fn afterNamed25(c: Clock) !Clock {
        if (!c.valid()) return error.InvalidS2Clock;
        return .{ .hours = 0, .minutes = 0, .seconds = c.seconds, .phase = c.phase };
    }
    /// A returned native main-loop post (8006DA1C); +1118 determines
    /// 1/2. Double from 59 discards excess, and hours saturate at 999.
    pub fn afterPost(c: Clock, mode_1118: u32) !Clock {
        if (!c.valid()) return error.InvalidS2Clock;
        var n = c;
        n.phase += if (mode_1118 == 0) @as(u8, 1) else 2;
        if (n.phase < 60) return n;
        n.phase = 0;
        n.seconds += 1;
        if (n.seconds < 60) return n;
        n.seconds = 0;
        n.minutes += 1;
        if (n.minutes < 60) return n;
        n.minutes = 0;
        if (n.hours < 999) n.hours += 1;
        return n;
    }
};

test "native title clock distinguishes an unobserved phase, the named reset and the last returned tick" {
    const t = std.testing;
    const hms = [_]u8{ 0xe7, 3, 59, 0, 59, 0 };
    try t.expectError(error.MissingS2ProcessPhase, Clock.fromRegisters(&hms, null));
    try t.expectError(error.InvalidS2Clock, Clock.fromRegisters(&.{ 1, 0, 0, 1, 0, 0 }, 1));
    try t.expectError(error.InvalidS2Clock, Clock.fromRegisters(&hms, 0x10000));
    const c = try Clock.fromRegisters(&hms, 59);
    try t.expectEqual(Clock{ .hours = 0, .minutes = 0, .seconds = 59, .phase = 59 }, try c.afterNamed25());
    try t.expectEqual(Clock{ .hours = 999, .minutes = 0, .seconds = 0, .phase = 0 }, try c.afterPost(1));
    const d = Clock{ .hours = 1, .minutes = 28, .seconds = 59, .phase = 58 };
    try t.expectEqual(@as(u8, 59), (try d.afterPost(0)).phase);
    try t.expectEqual(Clock{ .hours = 1, .minutes = 29, .seconds = 0, .phase = 0 }, try d.afterPost(2));
}
