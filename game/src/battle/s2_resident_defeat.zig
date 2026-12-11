//! Resident after-list routing, not the battle result or a retry screen.
//! The numerical SEC disposition, list/actor release, native loss phase,
//! and post-cleanup field disposition are separate receipts.
const std = @import("std");

pub const Flags = struct {
    no_enemy_control: u8, // fight +8567
    party_loss: u8, // fight +8562; 3EF3C computes this from working control
    alternate_exit: u8, // fight +8561; not ordinary party loss

    fn validate(f: Flags) !void {
        if (f.no_enemy_control > 1 or f.party_loss > 1 or f.alternate_exit > 1)
            return error.UnboundS2ResidentResultFlags;
    }
};

pub const Hooks = struct {
    ending: ?u32, // +8588, called only on the otherwise nonterminal path
    outcome: ?u32, // +8592, called for terminal paths; null is not known zero
};

pub const Route = enum {
    normal_victory,
    normal_defeat,
    normal_alternate_exit,
    outcome_hook,
    ending_hook,
    next_commands,

    /// Address of the original next main callback, not callable port code.
    pub fn callback(r: Route) u32 {
        return switch (r) {
            .normal_victory => 0x800bc1cc,
            .normal_defeat, .normal_alternate_exit => 0x800bc118,
            .outcome_hook => 0x800bc268,
            .ending_hook => 0x800bc214,
            .next_commands => 0x800bbcfc,
        };
    }
};

/// BBFC4..BC0FC, after all recorded effects and nodes have been disposed.
/// Preserve the source branch priority even when multiple raw flags are
/// set. Irrelevant callback pointers are not prerequisites to that branch.
pub fn classify(flags: Flags, hooks: Hooks) !Route {
    try flags.validate();
    const routed: ?Route = if (flags.no_enemy_control == 1)
        .normal_victory
    else if (flags.party_loss == 1)
        .normal_defeat
    else if (flags.alternate_exit == 1)
        .normal_alternate_exit
    else
        null;
    if (routed) |selected|
        return if ((hooks.outcome orelse return error.UnboundS2ResidentOutcomeHook) == 0) selected else .outcome_hook;
    return if ((hooks.ending orelse return error.UnboundS2ResidentEndingHook) == 0) .next_commands else .ending_hook;
}

pub const Disposal = struct {
    round: u8,
    records: u8,
    freed_effects: u8,
    freed_nodes: u8,
    list_head_clear: bool, // BBFCC: native +9032
    list_cursor_clear: bool, // BBFD4: native +9036
};

pub const FadeRequest = struct {
    /// BC038 -> AF704(10), not an inferred filename, music restart or
    /// audio sample. BC044 -> 8F074(0,70), resident screen fade.
    sound_command: u16 = 10,
    fade_parameter: u16 = 0,
    fade_duration: u16 = 70,
    /// BC05C -> 92C24, using the live byte at fight +10176. This is a
    /// separate field transition argument; do not substitute a sound ID.
    field_transition_argument: u8,
    phase7_countdown: i16 = 70,
    next_callback: u32 = 0x800bc118,
};

/// Only an already disposed second SEC list in the flags-zero package may
/// issue this request. Mere numerical no-party-control is not disposal.
/// No part of BC038 is acknowledged here: a missing external fade, audio,
/// field transition callback, or native teardown owner leaves the result held.
pub fn afterDisposed(d: Disposal, flags: Flags, hooks: Hooks, formation_flags: ?u32, field_transition_argument: ?u8) !FadeRequest {
    if (d.round != 2 or d.records == 0 or d.records > 30 or d.freed_nodes != d.records or
        d.freed_effects != d.records or !d.list_head_clear or !d.list_cursor_clear or
        (formation_flags orelse return error.UnboundS2DefeatFormation) != 0)
        return error.UnboundS2DefeatDisposal;
    if (try classify(flags, hooks) != .normal_defeat or flags.alternate_exit != 0)
        return error.UnboundS2ResidentDefeat;
    const field_argument = field_transition_argument orelse return error.UnboundS2DefeatFieldTransition;
    // BABE8..BAC20 stores bool(formation +16 & 0x14000000). This
    // scoped flags-zero formation cannot have a nonzero carried byte.
    if (field_argument != 0) return error.UnboundS2DefeatFieldTransition;
    return .{ .field_transition_argument = field_argument };
}

// If the actual pending requests complete, each genuine BC118 callback
// decrements the signed countdown; at post-decrement 1 it clears present
// display rows, and only below zero can the battle teardown begin.
// Native teardown annotation only: BBA30..BBA64 snapshots +8562 and the
// selected physical formation's +16 bit 29. BBB04..BBB38 checks its outer
// fade gate; 6DD78..6DE00 consumes result 2. Neither 0x8000 nor 0x80000000
// selects a loss return. No field-return API is admitted here.

test "resident branch priority and outcome hooks precede normal defeat" {
    const done: Flags = .{ .no_enemy_control = 0, .party_loss = 1, .alternate_exit = 0 };
    try std.testing.expectEqual(Route.normal_defeat, try classify(done, .{ .ending = null, .outcome = 0 }));
    try std.testing.expectEqual(Route.outcome_hook, try classify(done, .{ .ending = 0, .outcome = 0x80100000 }));
    try std.testing.expectError(error.UnboundS2ResidentOutcomeHook, classify(done, .{ .ending = 0, .outcome = null }));
    try std.testing.expectEqual(Route.normal_victory, try classify(.{ .no_enemy_control = 1, .party_loss = 1, .alternate_exit = 1 }, .{ .ending = 0, .outcome = 0 }));
    const one: Disposal = .{ .round = 2, .records = 1, .freed_effects = 1, .freed_nodes = 1, .list_head_clear = true, .list_cursor_clear = true };
    const h: Hooks = .{ .ending = 0, .outcome = 0 };
    var early = one;
    early.freed_effects = 0;
    try std.testing.expectError(error.UnboundS2DefeatDisposal, afterDisposed(early, done, h, 0, 0));
    try std.testing.expectError(error.UnboundS2DefeatFieldTransition, afterDisposed(one, done, h, 0, null));
    try std.testing.expectError(error.UnboundS2DefeatFieldTransition, afterDisposed(one, done, h, 0, 1));
    try std.testing.expectEqual(Route.next_commands, try classify(.{ .no_enemy_control = 0, .party_loss = 0, .alternate_exit = 0 }, h));
    try std.testing.expectEqual(Route.normal_alternate_exit, try classify(.{ .no_enemy_control = 0, .party_loss = 0, .alternate_exit = 1 }, h));
}
