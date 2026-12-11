//! Ordinary S2 enemy single-target selection (BP0_FST 800430F8).
//! Values are S2-native: a caller must supply the actual party-slot order,
//! formation labels, status masks, runes and gear. S1 row/gear aliases are
//! not substitutes. Non-default source strategies remain explicit holds.
const std = @import("std");

pub const Policy = struct { selector: u8, rate: u8 };
pub const Accessory = struct { item: u8, item_type: u8 };
pub const Actor = struct {
    formation_slot: u8,
    status: u32,
    runes: [3]u8,
    armor: [3]u8,
    accessories: [3]Accessory,

    pub fn hasRune(a: Actor, id: u8) bool {
        // SLUS 800CE43C: a disabled rune has bit 7 set and does not match.
        return std.mem.indexOfScalar(u8, &a.runes, id) != null;
    }
    pub fn hasArmor(a: Actor, id: u8) bool {
        // FST 8004CA60: three armor slots plus armor-class accessories.
        if (std.mem.indexOfScalar(u8, &a.armor, id) != null) return true;
        for (a.accessories) |g| if (g.item == id and (g.item_type & 0x70) == 0x10) return true;
        return false;
    }
    fn avoided(a: Actor) bool {
        return a.hasRune(79) or a.hasArmor(71) or a.hasArmor(86);
    }
};
fn scaled(draw: u15, n: usize) usize {
    return @as(usize, draw) * n >> 15;
}

pub const Round = struct {
    // FST 8003F5E0 resets these per round; 8003B1DC increments once when
    // the target for an ordinary physical action has been chosen, before hit.
    times_targeted: [6]u8 = @splat(0),

    /// Owns only the target-selection stage, not move selection or hit/damage.
    /// A genuine empty candidate set returns null with no draw. A missing
    /// implementation/input returns an error without committing counts or RNG.
    pub fn choose(self: *Round, policy: Policy, target_flags: u16, party: []const Actor, draws: anytype) !?u8 {
        if (party.len > 6) return error.InvalidS2TargetParty;
        var pending_draws = draws.*;
        const result = try self.select(policy, target_flags, party, &pending_draws);
        draws.* = pending_draws;
        if (result) |slot| self.times_targeted[slot] +%= 1;
        return result;
    }

    fn select(self: *const Round, policy: Policy, target_flags: u16, party: []const Actor, draws: anytype) !?u8 {
        var pool: [6]u8 = undefined;
        var count: usize = 0;
        const reach = target_flags & 0xf0;
        for (party, 0..) |a, slot| {
            if (a.formation_slot > 6) return error.InvalidS2TargetParty;
            // SLUS 800C93B0. HP or a guessed S1 ailment is not this mask.
            if (a.status & 0x04a00000 != 0) continue;
            switch (reach) {
                0x10, 0x20 => if (a.formation_slot >= 4) continue,
                0x40 => {},
                else => continue,
            }
            pool[count] = @intCast(slot);
            count += 1;
        }
        if (count == 0) return null;
        // The source overwrites its temporary for every forced candidate:
        // last *actor index* wins, not first formation position.
        var forced: ?u8 = null;
        for (pool[0..count]) |slot| if (party[slot].status & 0x400 != 0) {
            forced = slot;
        };
        if (forced) |slot| return slot;
        var attracted: [6]u8 = undefined;
        var attract_count: usize = 0;
        for (pool[0..count]) |slot| if (party[slot].hasRune(80)) {
            attracted[attract_count] = slot;
            attract_count += 1;
        };
        if (attract_count != 0) return attracted[scaled(try draws.next(), attract_count)];
        // Remove avoided members only if an alternative exists. Preserve the
        // order used for tie draws; if all are avoided use the original pool.
        var keep: [6]u8 = undefined;
        var kept: usize = 0;
        for (pool[0..count]) |slot| if (!party[slot].avoided()) {
            keep[kept] = slot;
            kept += 1;
        };
        const candidates = if (kept != 0) keep[0..kept] else pool[0..count];
        // The rate draw is unconditional, even when selector=0 or rate=100.
        // A failed rate selects strategy zero. An unimplemented selected
        // strategy is NOT replaced with the ordinary least-targeted rule.
        if (scaled(try draws.next(), 100) < policy.rate and policy.selector != 0) return error.UnsupportedS2TargetStrategy;
        var winner = candidates[0];
        for (candidates[1..]) |slot| {
            if (self.times_targeted[slot] < self.times_targeted[winner]) {
                winner = slot;
            } else if (self.times_targeted[slot] == self.times_targeted[winner] and scaled(try draws.next(), 100) < 50) {
                winner = slot;
            }
        }
        return winner;
    }
};

const Tape = struct {
    values: []const u15,
    at: usize = 0,
    pub fn next(t: *Tape) !u15 {
        if (t.at == t.values.len) return error.NoInput;
        defer t.at += 1;
        return t.values[t.at];
    }
};
fn member(position: u8) Actor {
    return .{ .formation_slot = position, .status = 0, .runes = @splat(0), .armor = @splat(0), .accessories = @splat(.{ .item = 0, .item_type = 0 }) };
}
const ordinary = Policy{ .selector = 0, .rate = 100 };

test "default targets use exact rate draw, actor order and sequential ties" {
    const p = [_]Actor{ member(3), member(2), member(1) };
    var r: Round = .{ .times_targeted = .{ 4, 1, 2, 0, 0, 0 } };
    var tape: Tape = .{ .values = &.{32767} };
    try std.testing.expectEqual(@as(?u8, 1), try r.choose(ordinary, 0x0121, &p, &tape));
    try std.testing.expectEqual(@as(usize, 1), tape.at);
    try std.testing.expectEqual([6]u8{ 4, 2, 2, 0, 0, 0 }, r.times_targeted);
    r = .{};
    tape = .{ .values = &.{ 32767, 16384, 16383 } };
    // Rate; equal candidate 1 isn't chosen at 50%; candidate 2 is at 49%.
    try std.testing.expectEqual(@as(?u8, 2), try r.choose(ordinary, 0x40, &p, &tape));
    try std.testing.expectEqual(@as(usize, 3), tape.at);
    try std.testing.expectEqual([6]u8{ 0, 0, 1, 0, 0, 0 }, r.times_targeted);
    const before = r;
    tape = .{ .values = &.{32767} };
    try std.testing.expectError(error.NoInput, r.choose(ordinary, 0x40, &p, &tape));
    try std.testing.expectEqual(@as(usize, 0), tape.at);
    try std.testing.expectEqualDeep(before, r);
}

test "native reach and status gate before forced or attraction priority" {
    var p = [_]Actor{ member(1), member(4), member(2), member(3) };
    p[0].runes[0] = 80;
    p[1].status = 0x400;
    p[2].status = 0x400;
    p[3].status = 0x400;
    var r: Round = .{};
    var tape: Tape = .{ .values = &.{} };
    try std.testing.expectEqual(@as(?u8, 3), try r.choose(ordinary, 0x10, &p, &tape));
    p[3].status |= 0x04000000;
    try std.testing.expectEqual(@as(?u8, 2), try r.choose(ordinary, 0x20, &p, &tape));
    p[2].status = 0x00200000;
    tape = .{ .values = &.{32767} };
    // Rear forced slot is out of range. Even one attracted candidate draws.
    try std.testing.expectEqual(@as(?u8, 0), try r.choose(ordinary, 0x20, &p, &tape));
    try std.testing.expectEqual(@as(usize, 1), tape.at);
    p[0].status = 0x00800000;
    try std.testing.expectEqual(null, try r.choose(ordinary, 0x20, &p, &tape));
    try std.testing.expectEqual(@as(usize, 1), tape.at); // no fallback to rear
    try std.testing.expectEqual(@as(?u8, 1), try r.choose(ordinary, 0x40, &p, &tape));
}

test "avoidance, disabled runes, rate fallback and unsupported strategies are explicit" {
    var p = [_]Actor{ member(1), member(2), member(3) };
    p[0].runes[0] = 79;
    p[1].accessories[0] = .{ .item = 71, .item_type = 0x90 };
    p[2].accessories[0] = .{ .item = 86, .item_type = 0x20 }; // not armor
    p[2].runes[0] = 0x80 | 80; // disabled attraction
    var r: Round = .{};
    var tape: Tape = .{ .values = &.{32767} };
    const alt = Policy{ .selector = 3, .rate = 20 };
    try std.testing.expectEqual(@as(?u8, 2), try r.choose(alt, 0x20, &p, &tape));
    try std.testing.expectEqual(@as(usize, 1), tape.at); // rate fell back to 0
    tape = .{ .values = &.{0} };
    const before = r;
    try std.testing.expectError(error.UnsupportedS2TargetStrategy, r.choose(alt, 0x20, &p, &tape));
    try std.testing.expectEqualDeep(before, r);
    try std.testing.expectEqual(@as(usize, 0), tape.at);
    p[2].armor[0] = 86; // now all avoided: preserve the whole pool
    tape = .{ .values = &.{ 0, 0 } };
    try std.testing.expectEqual(@as(?u8, 1), try r.choose(ordinary, 0x20, &p, &tape));
    try std.testing.expectEqual(@as(usize, 2), tape.at);
    p[0].runes[0] = 80;
    p[2].runes[0] = 80;
    tape = .{ .values = &.{32767} };
    try std.testing.expectEqual(@as(?u8, 2), try r.choose(alt, 0x20, &p, &tape));
    try std.testing.expectEqual(@as(usize, 1), tape.at); // before alternate strategy gate
}
