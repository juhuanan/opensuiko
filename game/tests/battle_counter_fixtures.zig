const std = @import("std");
const battle = @import("battle");
const vm = battle.actor_program;

pub fn scenesWithOrdinaryDust(alloc: std.mem.Allocator, base: battle.spell_scene.Packet) !battle.spell_scene.Packet {
    const Dust = struct { entries: @TypeOf(base.entries), frames: @TypeOf(base.unite_impacts[0].frames) };
    const dust = try @import("zon_load").parseFromSlice(Dust, alloc, @embedFile("fixtures/ordinary_dust.zon"), .{ .ignore_unknown_fields = true });
    defer dust.deinit();
    var packet = base;
    const entries = try alloc.alloc(@TypeOf(base.entries[0]), base.entries.len + dust.value.entries.len);
    errdefer alloc.free(entries);
    @memcpy(entries[0..base.entries.len], base.entries);
    @memcpy(entries[base.entries.len..], dust.value.entries);
    const frames = try alloc.dupe(@TypeOf(dust.value.frames[0]), dust.value.frames);
    errdefer alloc.free(frames);
    for (frames) |*frame| frame.entry += @intCast(base.entries.len);
    const impacts = try alloc.alloc(@TypeOf(base.unite_impacts[0]), base.unite_impacts.len + 1);
    errdefer alloc.free(impacts);
    @memcpy(impacts[0..base.unite_impacts.len], base.unite_impacts);
    impacts[base.unite_impacts.len] = .{ .id = 13, .frames = frames };
    packet.entries = entries;
    packet.unite_impacts = impacts;
    packet.schema = "suikoden-spell-scenes/51";
    try packet.validate(4096, 4096);
    return packet;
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
