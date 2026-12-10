const std = @import("std");
const battle = @import("battle");
const vm = battle.actor_program;

pub fn scenesWithOrdinaryDust(alloc: std.mem.Allocator, base: battle.spell_scene.Packet) !battle.spell_scene.Packet {
    _ = alloc;
    for (base.unite_impacts) |clip| if (clip.id == 13) return base;
    return error.MissingOrdinaryDustImpact;
}

pub const Sounds = struct {
    count: u16 = 0,
    status_actor: ?u16 = null,
    status_count: usize = 0,
    pub fn command(raw: *anyopaque, actor: u16, request: vm.Command, _: bool) !bool {
        const self: *Sounds = @ptrCast(@alignCast(raw));
        if (request == .status) {
            if (request.status.kind != .poison or request.status.threshold_percent != 20) return error.UnboundCounterCommand;
            self.status_actor = actor;
            self.status_count += 1;
        } else if (request == .sound) self.count += 1 else return error.UnboundCounterCommand;
        return true;
    }
    pub fn previous(_: *anyopaque, _: u16) !battle.presentation.ScreenPoint {
        return .{ .x = 0, .y = 0, .depth = 100 };
    }
};
