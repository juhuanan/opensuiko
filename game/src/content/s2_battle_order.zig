//! Standard S2 next-action selection, after commands and round state are
//! established. Not a once-per-round sort: each new selection rerolls every
//! still-pending enemy. Scripted results, priority actions and command changes
//! belong to their own owners and cannot fall through to this ordinary path.
const std = @import("std");

pub const Turn = struct {
    limit: u2,
    used: u2 = 0,
    stopped: bool = false, // source marks acted/stopped independently of count

    /// SLUS 800C7CE4: bit 11 takes precedence over bit 10.
    pub fn enemy(flags: u16, status: u32) Turn {
        return .{ .limit = if (flags & 0x800 != 0) 3 else if (flags & 0x400 != 0) 2 else 1, .stopped = ineligible(status) };
    }
    /// Caller supplies the result of the actual party command setup, not an
    /// assumed one-turn budget for a defend/skip/rune action.
    pub fn pending(t: Turn) !bool {
        if (t.used > t.limit) return error.InvalidS2TurnBudget;
        return !t.stopped and t.used < t.limit;
    }
    /// SLUS 800CE800. Called when an action actually begins, never when its
    /// actor is only selected or when the battle is still being validated.
    pub fn begin(t: *Turn) !void {
        if (!try t.pending()) return error.NoS2ActionRemaining;
        t.used += 1;
        if (t.used == t.limit) t.stopped = true;
    }
};

pub const Party = struct {
    turn: Turn,
    effective_speed: ?u16,
    status: u32,
    round_flags: u16,
    body_runes: [3]u8,
};
pub const Enemy = struct { turn: Turn, effective_speed: ?u16, status: u32 };
pub const Context = struct {
    // Both must be known, including "off". They can preempt or replace an
    // ordinary candidate, even one whose speed is strictly greatest.
    special_round: bool,
    prioritize_party: bool,
    /// Native signed duration at fight +2587, observed by stat refresh (not
    /// an initiative toggle). Omission isn't proof that the effect is off.
    party_defense_turns: ?i8 = null,
};
pub const Slot = union(enum) { party: u8, enemy: u8 };
pub const Next = struct { slot: Slot, score: u32 };
fn ineligible(status: u32) bool {
    return status & 0x04a00000 != 0;
}
fn consider(best: *?Next, slot: Slot, score: u32) void {
    // FST 80040244: strictly greater, so the earliest slot wins ties.
    if (best.* == null or score > best.*.?.score) best.* = .{ .slot = slot, .score = score };
}

/// FST 8003FF14 and 800400C8. Inputs are round-adjusted actor speeds, not
/// their base profile if equipment, status or a callback has changed them.
/// An empty ordinary queue has no next actor. Unknown/unsupported state uses
/// zero committed draws; it never masquerades as an ordinary queue.
pub fn next(context: Context, party: []const Party, enemies: []const Enemy, draws: anytype) !?Next {
    if (party.len > 6 or enemies.len > 6) return error.InvalidS2TurnParty;
    if (context.special_round or context.prioritize_party) return error.UnboundS2OrderOverride;
    // Recovery/counter preemption is checked before scanning any actor,
    // including the party members whose normal command is already spent.
    for (party) |p| if (p.round_flags & 0xc0 != 0) return error.UnboundS2OrderOverride;
    var tape = draws.*;
    var best: ?Next = null;
    for (party, 0..) |p, i| {
        if (!try p.turn.pending()) continue;
        if (ineligible(p.status)) return error.InconsistentS2TurnEligibility;
        const speed: u32 = p.effective_speed orelse return error.MissingS2ActionSpeed;
        const score = if (p.status & 0x10000000 != 0) speed + speed * 30 / 100 else speed;
        consider(&best, .{ .party = @intCast(i) }, score);
    }
    for (enemies, 0..) |e, i| {
        if (!try e.turn.pending()) continue;
        if (ineligible(e.status)) return error.InconsistentS2TurnEligibility;
        const speed: u32 = e.effective_speed orelse return error.MissingS2ActionSpeed;
        const spread = speed / 10;
        // Subtract the scaled draw from the HIGH end, not the low end.
        // The source calls RNG even when speed < 10 (one possible result).
        const randomized = speed + spread - (@as(u32, try tape.next()) * (2 * spread + 1) >> 15);
        const percent: u32 = switch (e.turn.used) {
            0 => 100,
            1 => 90,
            2 => 80,
            3 => unreachable,
        };
        consider(&best, .{ .enemy = @intCast(i) }, randomized * percent / 100);
    }
    if (best) |choice| switch (choice.slot) {
        .party => |i| {
            const p = party[i];
            // Rune 81 may replace its command; flag 0x10 initiates a second
            // filtered score pass. Neither is an ordinary final selection.
            if (p.round_flags & 0x10 != 0 or std.mem.indexOfScalar(u8, &p.body_runes, 81) != null)
                return error.UnboundS2OrderOverride;
        },
        .enemy => {},
    };
    draws.* = tape;
    return best;
}

const Tape = struct {
    values: []const u15,
    pos: usize = 0,
    pub fn next(t: *@This()) !u15 {
        if (t.pos == t.values.len) return error.UnexpectedExtraDraw;
        defer t.pos += 1;
        return t.values[t.pos];
    }
};
const ordinary: Context = .{ .special_round = false, .prioritize_party = false };
fn testParty(speed: u16) Party {
    return .{ .turn = .{ .limit = 1 }, .effective_speed = speed, .status = 0, .round_flags = 0, .body_runes = @splat(0) };
}
fn testEnemy(speed: u16, flags: u16, status: u32) Enemy {
    return .{ .turn = Turn.enemy(flags, status), .effective_speed = speed, .status = status };
}
test "per-selection reroll: stable party ties, a slow enemy still draws, a KO never draws" {
    var party = [_]Party{ testParty(11), testParty(11) };
    var enemies = [_]Enemy{ testEnemy(6, 0, 0), testEnemy(999, 0, 0x00800000), testEnemy(10, 0, 0), testEnemy(10, 0, 0) };
    var t: Tape = .{ .values = &.{ 12, 0, 32767, 0, 32767, 0, 0, 32767, 0, 8192, 0, 32767 } };
    try std.testing.expectEqualDeep(Next{ .slot = .{ .party = 0 }, .score = 11 }, (try next(ordinary, &party, &enemies, &t)).?);
    try std.testing.expectEqual(@as(usize, 3), t.pos);
    try party[0].turn.begin();
    try std.testing.expectEqualDeep(Next{ .slot = .{ .party = 1 }, .score = 11 }, (try next(ordinary, &party, &enemies, &t)).?);
    try std.testing.expectEqual(@as(usize, 6), t.pos);
    try party[1].turn.begin();
    try std.testing.expectEqualDeep(Next{ .slot = .{ .enemy = 3 }, .score = 11 }, (try next(ordinary, &party, &enemies, &t)).?);
    try std.testing.expectEqual(@as(usize, 9), t.pos);
    try enemies[3].turn.begin();
    try std.testing.expectEqualDeep(Next{ .slot = .{ .enemy = 2 }, .score = 11 }, (try next(ordinary, &party, &enemies, &t)).?);
    try enemies[2].turn.begin();
    try std.testing.expectEqualDeep(Next{ .slot = .{ .enemy = 0 }, .score = 6 }, (try next(ordinary, &party, &enemies, &t)).?);
    try enemies[0].turn.begin();
    try std.testing.expectEqual(@as(?Next, null), try next(ordinary, &party, &enemies, &t));
    try std.testing.expectEqual(@as(usize, 12), t.pos);
}
test "native repeat budget and 90/80 percent apply after variance; no random party tie break" {
    var enemies = [_]Enemy{testEnemy(20, 0xc00, 0)};
    try std.testing.expectEqual(@as(u2, 3), enemies[0].turn.limit);
    try std.testing.expectEqual(@as(u2, 2), Turn.enemy(0x400, 0).limit);
    var t: Tape = .{ .values = &.{ 0, 32767, 0 } };
    for ([_]u32{ 22, 16, 17 }) |score| {
        try std.testing.expectEqualDeep(Next{ .slot = .{ .enemy = 0 }, .score = score }, (try next(ordinary, &.{}, &enemies, &t)).?);
        try enemies[0].turn.begin();
    }
    try std.testing.expectEqual(@as(?Next, null), try next(ordinary, &.{}, &enemies, &t));
    try std.testing.expectError(error.NoS2ActionRemaining, enemies[0].turn.begin());
    var party = [_]Party{ testParty(19), testParty(23) };
    party[0].status = 0x10000000; // 19 + floor(19*30 / 100) = 24
    try std.testing.expectEqualDeep(Next{ .slot = .{ .party = 0 }, .score = 24 }, (try next(ordinary, &party, &.{}, &t)).?);
    try std.testing.expectEqual(@as(usize, 3), t.pos);
}
test "order holds preemption, invalid eligibility and missing speeds without consuming native draws" {
    var p = [_]Party{testParty(20)};
    var e = [_]Enemy{ testEnemy(10, 0, 0), testEnemy(11, 0, 0) };
    var t: Tape = .{ .values = &.{ 0, 0 } };
    p[0].round_flags = 0x40;
    try std.testing.expectError(error.UnboundS2OrderOverride, next(ordinary, &p, &e, &t));
    p[0].round_flags = 0x10;
    try std.testing.expectError(error.UnboundS2OrderOverride, next(ordinary, &p, &e, &t));
    p[0].round_flags = 0;
    p[0].body_runes[2] = 81;
    try std.testing.expectError(error.UnboundS2OrderOverride, next(ordinary, &p, &e, &t));
    p[0].body_runes[2] = 0;
    e[1].effective_speed = null;
    try std.testing.expectError(error.MissingS2ActionSpeed, next(ordinary, &p, &e, &t));
    e[1].status = 0x00800000;
    try std.testing.expectError(error.InconsistentS2TurnEligibility, next(ordinary, &p, &e, &t));
    try std.testing.expectError(error.UnboundS2OrderOverride, next(.{ .special_round = false, .prioritize_party = true }, &p, &e, &t));
    try std.testing.expectEqual(@as(usize, 0), t.pos);
}
