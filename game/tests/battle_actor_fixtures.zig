const std = @import("std");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;

pub fn copyUniteBindings(source: host.Bundle, bindings: *[32]host.UniteBinding) host.Bundle {
    @memcpy(bindings, source.unites);
    var bundle = source;
    bundle.unites = bindings;
    return bundle;
}

pub const frames = [_]host.Frame{ .{ .pose = 0, .updates = 2 }, .{ .pose = 1, .updates = 1, .attachment = .{ -4, 3 } } };

const clips = [_]host.Clip{ .{ .id = 0, .advances = true, .loop = true, .frames = frames[0..1] }, .{ .id = 1, .advances = true, .loop = false, .frames = &frames } };

pub const resource = host.Resource{ .id = "actor", .pose_count = 2, .clips = &clips };

const PhysicalFixture = struct {
    schema: []const u8,
    programs: vm.Packet,
    animations: host.Resources,
    techniques: []const struct { id: []const u8, members: []const []const u8, owner_program: []const u8, recipient_program: []const u8 },
};

pub fn physicalFixture() !std.json.Parsed(PhysicalFixture) {
    const bytes = @embedFile("fixtures/physical_actor_library.json");
    return std.json.parseFromSlice(PhysicalFixture, a, bytes, .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
}

pub const Observer = struct {
    sounds: usize = 0,
    effects: usize = 0,
    captures: usize = 0,
    screen: @import("battle").presentation.ScreenPoint = .{ .x = 10, .y = 20, .depth = 30 },
    pub fn previousScreen(ctx: *anyopaque, id: u16) !@import("battle").presentation.ScreenPoint {
        _ = id;
        const self: *Observer = @ptrCast(@alignCast(ctx));
        self.captures += 1;
        return self.screen;
    }
    pub fn command(ctx: *anyopaque, id: u16, c: vm.Command, resuming: bool) !bool {
        _ = id;
        _ = resuming;
        const self: *Observer = @ptrCast(@alignCast(ctx));
        switch (c) {
            .sound => self.sounds += 1,
            .effect => |e| {
                if (!std.mem.eql(u8, e.id, "blue_afterimages")) return error.UnboundEffect;
                self.effects += 1;
            },
            else => return error.UnboundCommand,
        }
        return true;
    }
};
