//! Sound requests issued by the playable war session. The two CD streams and
//! the sampled voices have independent lifetimes.
const std = @import("std");

pub const Score = enum(u16) { battle = 0x305, advantage = 0x306 };
pub const Cue = enum(u16) {
    cursor = 0x502,
    cancel = 0x503,
    confirm = 0x504,
    invalid = 0x505,
    ranged = 0x50c,
    impact = 0x510,
    remove_unit = 0x517,
    casualty = 0x518,
    melee_a = 0x59a,
    melee_b = 0x59b,
    melee_c = 0x59c,
    retire = 0x5a0,
};

pub const Batch = struct {
    items: [std.enums.values(Cue).len]Cue = undefined,
    len: usize = 0,

    pub fn add(self: *Batch, cue: Cue) void {
        // These voices key off their previous instance on retrigger. A group of
        // identical requests on one simulation tick has one audible onset.
        for (self.slice()) |other| if (other == cue) return;
        self.items[self.len] = cue;
        self.len += 1;
    }

    pub fn slice(self: *const Batch) []const Cue {
        return self.items[0..self.len];
    }
};

pub const File = struct {
    frames: u32,
    sha256: []const u8,

    pub fn check(self: File, bytes: []const u8, rate: u32) !void {
        if (self.frames == 0 or bytes.len != 44 + @as(u64, self.frames) * 4 or
            !std.mem.eql(u8, bytes[0..4], "RIFF") or !std.mem.eql(u8, bytes[8..16], "WAVEfmt ") or
            std.mem.readInt(u16, bytes[20..22], .little) != 1 or std.mem.readInt(u16, bytes[22..24], .little) != 2 or
            std.mem.readInt(u32, bytes[24..28], .little) != rate or std.mem.readInt(u16, bytes[34..36], .little) != 16 or
            !std.mem.eql(u8, bytes[36..40], "data") or std.mem.readInt(u32, bytes[40..44], .little) != bytes.len - 44) return error.InvalidWarWav;
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
        if (!std.mem.eql(u8, self.sha256, &std.fmt.bytesToHex(digest, .lower))) return error.WarWavDigestMismatch;
    }
};

pub const Track = struct { score: Score, channel: u8, volume: u8, restart_ticks: u32, file: File };
pub const Request = struct { selector: u8, attempt: u64, score: Score };
pub const Transport = struct {
    active: ?Request = null,
    elapsed: u32 = 0,

    pub fn advance(self: *Transport, next: Request, restart_ticks: u32) enum { start, change_score, repeat, playing } {
        const previous = self.active;
        self.active = next;
        if (previous == null or previous.?.attempt != next.attempt or previous.?.selector != next.selector) {
            self.elapsed = 0;
            return .start;
        }
        if (previous.?.score != next.score) {
            self.elapsed = 0;
            return .change_score;
        }
        self.elapsed += 1;
        if (self.elapsed > restart_ticks) {
            self.elapsed = 0;
            return .repeat;
        }
        return .playing;
    }
};
pub const Effect = struct { cue: Cue, bank: u16, program: u8, note: u8, sample: usize, file: File };
pub const Manifest = struct {
    schema: []const u8 = "suikoden-war-audio/1",
    xa_lba: u32,
    tracks: [std.enums.values(Score).len]Track,
    effects: [std.enums.values(Cue).len]Effect,

    pub fn validate(self: Manifest) !void {
        if (!std.mem.eql(u8, self.schema, "suikoden-war-audio/1")) return error.InvalidWarAudio;
        for (std.enums.values(Score), self.tracks, 0..) |score, track, i| {
            if (track.score != score or track.channel != i + 1 or track.restart_ticks == 0 or track.volume > 127 or
                track.file.frames == 0 or track.file.frames > 37800 * 600) return error.InvalidWarAudio;
        }
        for (std.enums.values(Cue), self.effects) |cue, effect| {
            if (effect.cue != cue or effect.file.frames == 0 or effect.file.frames > 44100 * 10) return error.InvalidWarAudio;
        }
    }
};

pub fn filename(id: u16) [8]u8 {
    var path: [8]u8 = undefined;
    const digits = "0123456789abcdef";
    const value: usize = id;
    path[0] = digits[(value >> 12) & 0xf];
    path[1] = digits[(value >> 8) & 0xf];
    path[2] = digits[(value >> 4) & 0xf];
    path[3] = digits[value & 0xf];
    path[4] = '.';
    path[5] = 'w';
    path[6] = 'a';
    path[7] = 'v';
    return path;
}
