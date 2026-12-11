//! Ordinary S2 group-1 child resource. These are sprite sequences and resident
//! occupancy rules, not copied textures or a grant of BF program readiness.
const std = @import("std");
const sprite = @import("s2_sprite_sequence.zig");

pub const Anchor = struct { piece: u8, row: u32, attachment: u32, xy: [2]i8 };
pub const Visual = struct { row: u32, clip: sprite.Sequence };
pub const Script = struct { source: u32, active_ticks: u8, random_angle: bool };
pub const AngleRange = struct {
    low: i16,
    high: i16,
    pub fn sample(r: AngleRange, u: u15) i32 {
        return r.low + ((@as(i32, u) * (@as(i32, r.high) - r.low + 1)) >> 15);
    }
};
pub const SprayProfile = struct { radius: u8, ticks: u8, scales: [2]i16, angles: AngleRange };
/// The resident SLUS tables used by op46/op48 and the ten decimal sequences
/// from the separate common sprite bank (work+3500, not the BF child bank).
pub const Resident = struct {
    sprays: [5]SprayProfile,
    fast_strip_end: [5]bool,
    plumes: [4][2]AngleRange,
    digits: [10]Visual,
    pub fn validate(r: *const Resident) !void {
        for (r.sprays) |s| if (s.ticks == 0 or s.ticks > 127 or s.radius == 0 or s.scales[0] <= 0 or s.scales[1] <= 0 or !rangeValid(s.angles)) return error.UnboundS2ResidentEffects;
        for (r.plumes) |pair| for (pair) |v| if (!rangeValid(v)) return error.UnboundS2ResidentEffects;
        // Stable digest of the reduced US resident rules (little-endian),
        // so a corrupt but in-range endpoint cannot change the shared stream.
        var h = std.crypto.hash.sha2.Sha256.init(.{});
        for (r.sprays) |s| {
            h.update(&.{ s.radius, s.ticks });
            for ([_]i16{ s.scales[0], s.scales[1], s.angles.low, s.angles.high }) |n| hashHalf(&h, n);
        }
        for (r.fast_strip_end) |v| h.update(&.{@intFromBool(v)});
        for (r.plumes) |pair| for (pair) |v| {
            hashHalf(&h, v.low);
            hashHalf(&h, v.high);
        };
        var digest: [32]u8 = undefined;
        h.final(&digest);
        if (!std.mem.eql(u8, &std.fmt.bytesToHex(digest, .lower), "25c218f0d0310cddf0a7330bf3a739a2f23e900957db528a12d0f6431023497a")) return error.UnboundS2ResidentEffects;
        for (r.digits, 0..) |v, i| {
            try v.clip.validate();
            if (v.row != 0x800f0cec + @as(u32, @intCast(i)) * 8 or v.clip.id != i or v.clip.loops or v.clip.frames.len != 1 or v.clip.frames[0].piece != i or v.clip.frames[0].duration != 1 or !std.meta.eql(v.clip.frames[0].params, [2]u8{ 0, 0 })) return error.UnboundS2ResidentEffects;
        }
    }
    fn hashHalf(h: *std.crypto.hash.sha2.Sha256, n: i16) void {
        var bytes: [2]u8 = undefined;
        std.mem.writeInt(i16, &bytes, n, .little);
        h.update(&bytes);
    }
    fn rangeValid(r: AngleRange) bool {
        return r.low >= -4096 and r.high <= 4096 and r.low <= r.high;
    }
};
pub const Packet = struct {
    lba: u32,
    extent: u32,
    descriptor: u32,
    effects: u32,
    section: u32,
    sequences: u32,
    scripts: [6]Script,
    visuals: []const Visual,
    resident: ?Resident = null,
    pub fn validate(p: Packet) !void {
        // The registered BF root comes from FST table[12]. Other disc
        // revisions/sections aren't interchangeable, even at the same index.
        if (p.lba != 97031 or p.extent != 47560 or p.descriptor != 0x6f7c or p.effects != 0x6f38 or p.section != 0x9ffc or p.sequences != 0x9ec4 or p.visuals.len == 0 or p.visuals.len > 37) return error.UnboundS2ChildBank;
        const starts = [_]u32{ 0x800edf38, 0x800edf7c, 0x800edfc8, 0x800ee010, 0x800ee064, 0x800ee0b0 };
        const spans = [_]u8{ 16, 16, 17, 23, 25, 15 };
        for (p.scripts, 0..) |s, i| if (s.source != starts[i] or s.active_ticks != spans[i] or s.random_angle != (i == 1 or i == 3 or i == 4)) return error.UnboundS2ChildBank;
        if (p.resident) |*r| try r.validate();
        for (p.visuals, 0..) |v, i| {
            try v.clip.validate();
            if (v.clip.id >= 37 or v.row != p.sequences + 8 * @as(u32, v.clip.id) or (i > 0 and p.visuals[i - 1].clip.id >= v.clip.id)) return error.UnboundS2ChildBank;
            for (v.clip.frames) |frame| if (frame.piece >= 36) return error.UnboundS2ChildBank;
        }
    }
    pub fn visual(p: Packet, id: u16) !*const Visual {
        for (p.visuals) |*v| if (v.clip.id == id) return v;
        return error.UnboundS2ChildVisual;
    }
};
