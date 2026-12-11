//! Which current party members react to a newly KO'd teammate. This is the
//! input to a forced status action, not a free attack, resurrection or loss.
const std = @import("std");

pub const Relations = struct {
    pub const Pair = struct { victim: u8, observer: u8 };
    pub const Member = struct { cid: u8, status: u32 };
    pub const Targets = struct {
        victim: u8, // compact issuer of original forced command 9 when nonempty
        len: u8 = 0,
        compact: [6]u8 = @splat(0),
        pub fn items(self: *const Targets) []const u8 {
            return self.compact[0..self.len];
        }
    };
    pub const source_count = 17;
    pairs: []const Pair,

    /// Frozen ordered US FST projection, independently present in SEC. A
    /// truncated/reordered or cross-release table must never silently turn
    /// a real preemption into an ordinary turn. Older files omit this type.
    pub fn validate(self: Relations) !void {
        if (self.pairs.len != source_count) return error.InvalidS2KoObservers;
        var data: [2 * source_count]u8 = undefined;
        for (self.pairs, 0..) |p, i| data[2 * i ..][0..2].* = .{ p.victim, p.observer };
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(&data, &digest, .{});
        if (!std.mem.eql(u8, &std.fmt.bytesToHex(digest, .lower), "0b3586dea711b89b11bea5f5f2657a1a9b3a482e5783705b0bd65ba4ce2bbf18"))
            return error.InvalidS2KoObservers;
    }

    /// FST 3D3D4: relation-major, then compact active-party order. Resident
    /// C93B0 tests the three native status bits, not HP, speed, turn budget,
    /// recruitment, physical formation position, or a generic alive Boolean.
    pub fn afterKnockout(self: Relations, victim: u8, current: []const Member) !Targets {
        try self.validate();
        if (current.len > 6 or victim >= current.len or current[victim].status & 0x00800000 == 0)
            return error.StaleS2Knockout;
        var seen: std.StaticBitSet(85) = .empty;
        for (current) |p| {
            if (p.cid == 0 or p.cid >= 85 or seen.isSet(p.cid)) return error.InvalidS2TargetParty;
            seen.set(p.cid);
        }
        var out = Targets{ .victim = victim };
        for (self.pairs) |pair| {
            if (pair.victim != current[victim].cid) continue;
            for (current, 0..) |p, i| if (p.cid == pair.observer and p.status & 0x04a00000 == 0) {
                out.compact[out.len] = @intCast(i);
                out.len += 1;
            };
        }
        return out;
    }
};
