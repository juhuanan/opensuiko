//! Unbound audio planner stub: every modeled request returns
//! `error.PlannerUnbound`, recording it as pending without advancing scene state.

const events = @import("events.zig");

pub const Unbound = struct {
    pub const Snapshot = void;

    pub fn requestBank(self: *Unbound, request: u8, effects: *events.PlanEffects) !events.Outcome {
        _ = self;
        _ = request;
        _ = effects;
        return error.PlannerUnbound;
    }

    pub fn requestScore(self: *Unbound, cue: u8, effects: *events.PlanEffects) !void {
        _ = self;
        _ = cue;
        _ = effects;
        return error.PlannerUnbound;
    }

    pub fn requestVolume(self: *Unbound, command: u16, configured: u16, effects: *events.PlanEffects) !void {
        _ = self;
        _ = command;
        _ = configured;
        _ = effects;
        return error.PlannerUnbound;
    }

    pub fn requestCue(self: *Unbound, operand: u16, effects: *events.PlanEffects) !void {
        _ = self;
        _ = operand;
        _ = effects;
        return error.PlannerUnbound;
    }

    pub fn requestSequenceOpen(self: *Unbound, effects: *events.PlanEffects) !void {
        _ = self;
        _ = effects;
        return error.PlannerUnbound;
    }

    pub fn service(self: *Unbound, effects: *events.PlanEffects) !void {
        _ = self;
        _ = effects;
        return error.PlannerUnbound;
    }

    pub fn pending(self: *const Unbound) ?events.Pending {
        _ = self;
        return null;
    }

    pub fn pendingSequence(self: *const Unbound) ?events.Pending {
        _ = self;
        return null;
    }

    pub fn complete(self: *Unbound, token: events.Token, effects: *events.PlanEffects) !void {
        _ = self;
        _ = token;
        _ = effects;
        return error.PlannerUnbound;
    }

    pub fn completeSequence(self: *Unbound, token: events.Token, effects: *events.PlanEffects) !void {
        _ = self;
        _ = token;
        _ = effects;
        return error.PlannerUnbound;
    }

    pub fn stopCueContext(self: *Unbound, effects: *events.PlanEffects) !void {
        _ = self;
        _ = effects;
    }

    pub fn voiceActive(self: *const Unbound, index: usize) bool {
        _ = self;
        _ = index;
        return false;
    }

    pub fn activeVoices(self: *const Unbound) usize {
        _ = self;
        return 0;
    }

    pub fn activeSequenceVoices(self: *const Unbound) usize {
        _ = self;
        return 0;
    }

    pub fn generationValue(self: *const Unbound) u32 {
        _ = self;
        return 0;
    }

    pub fn snapshot(self: *const Unbound) Snapshot {
        _ = self;
        return {};
    }

    pub fn restore(self: *Unbound, state: Snapshot) !void {
        _ = self;
        _ = state;
    }
};
