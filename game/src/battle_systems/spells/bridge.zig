//! Revalidate an impact plan against the current battle before publishing its effects.
const std = @import("std");
const plan = @import("plan.zig");
const br = @import("battle_rules");

pub const max_targets = plan.max_targets;

pub const Host = struct {
    content_id: []const u8,
    actor: plan.Actor,
    /// The four resolved spell indices of the actor's rune, slot index = tier.
    rune_spells: [4]?usize,
    targets: [max_targets]plan.Target = undefined,
    count: usize = 0,
    draws: br.Draws = .{},

    pub fn find(self: *Host, id: u32) ?*plan.Target {
        for (self.targets[0..self.count]) |*target| if (target.id == id) return target;
        return null;
    }

    pub fn chargeOf(self: *const Host, tier: u2) u16 {
        return self.actor.charges[tier];
    }
};

pub fn sameTarget(a: plan.Target, b: plan.Target) bool {
    return std.meta.eql(a, b);
}

pub fn apply(host: *Host, effect: plan.EffectPlan) !void {
    if (effect.version != plan.version or effect.family_version != plan.family_version) return error.ContractMismatch;
    if (effect.boundary != .impact) return error.WrongBoundary;
    if (!std.mem.eql(u8, effect.content_id, host.content_id)) return error.ContentMismatch;
    if (effect.actor_id != host.actor.id) return error.ActorMismatch;
    if (effect.count == 0 or effect.count > host.count or effect.count > max_targets) return error.InvalidPlan;
    if (effect.tier >= 4) return error.InvalidPlan;
    if (host.rune_spells[effect.tier] == null or host.rune_spells[effect.tier].? != effect.request.spell_index) return error.TierSpellMismatch;
    if (host.actor.charges[effect.tier] != effect.expected_charge) return error.StaleCharge;
    if (effect.expected_charge == 0 or effect.charge_after != effect.expected_charge - 1) return error.InvalidPlan;
    if (effect.after.stage != .impacted) return error.InvalidContinuation;

    for (effect.changes[0..effect.count], 0..) |change, index| {
        const target = host.find(change.before.id) orelse return error.UnknownTarget;
        if (!sameTarget(target.*, change.before)) return error.StaleBeforeState;
        for (effect.changes[0..index]) |previous| {
            if (previous.before.id == change.before.id) return error.DuplicateChange;
        }
        // A plan cannot change a target's identity or its capacity.
        if (change.after.id != change.before.id or change.after.side != change.before.side or
            change.after.max_hp != change.before.max_hp) return error.InvalidPlan;
        if (change.after.hp > change.after.max_hp) return error.InvalidPlan;
    }

    // All targets and charges have passed validation.
    for (effect.changes[0..effect.count]) |change| {
        host.find(change.before.id).?.* = change.after;
    }
    host.actor.charges[effect.tier] = effect.charge_after;
    host.draws = effect.draws_after;
}
