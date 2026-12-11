//! Authored S2 sprite sequence, shared by battle graphics consumers.
const std = @import("std");

pub const Frame = extern struct { piece: u8, duration: u8, params: [2]u8 };
pub const Sequence = struct {
    id: u8,
    loops: bool,
    frames: []const Frame,

    pub fn validate(self: Sequence) !void {
        if (self.frames.len == 0 or self.frames.len > std.math.maxInt(u8)) return error.InvalidFieldSequence;
    }
};

pub const Cursor = struct {
    sequence: Sequence,
    index: u8 = 0,
    remaining: u8,
    playing: bool = true,

    /// 80078DDC resets the frame and timer and sets playing when the shared
    /// field updater actually changes/restarts the selected animation. The
    /// script writer alone never does that, even on repeated literal sets.
    pub fn start(bound: Sequence) !Cursor {
        try bound.validate();
        return .{ .sequence = bound, .remaining = bound.frames[0].duration };
    }

    pub fn frame(self: Cursor) Frame {
        return self.sequence.frames[self.index];
    }

    /// One original graphics-object tick (80077598..80077684), not one VM
    /// opcode. Eligibility, movement overrides and actual render cadence are
    /// owned by the caller, not a fabricated field clock. A raw duration of
    /// zero uses the original byte decrement and is not normalized to one.
    pub fn tick(self: *Cursor) void {
        if (!self.playing) return;
        if (self.remaining == 0) {
            if (@as(usize, self.index) + 1 < self.sequence.frames.len) {
                self.index += 1;
            } else if (self.sequence.loops) {
                self.index = 0;
            } else {
                self.playing = false;
            }
            self.remaining = self.frame().duration;
        }
        self.remaining -%= 1;
        if (self.remaining == 0 and @as(usize, self.index) + 1 == self.sequence.frames.len and !self.sequence.loops) self.playing = false;
    }
};
