//! Shared battle camera pose schema and spell camera transition interpolation.
const std = @import("std");

pub const Vec3 = [3]i32;

pub const WireBlock = struct {
    position: Vec3,
    angles: Vec3,
    c: Vec3,
    d: Vec3,
};

pub const Block = struct {
    focus: Vec3,
    angles: Vec3,
    translation: Vec3,
    scale: Vec3,

    pub fn jsonStringify(self: Block, writer: anytype) !void {
        try writer.write(WireBlock{
            .position = self.focus,
            .angles = self.angles,
            .c = self.translation,
            .d = self.scale,
        });
    }

    pub fn jsonParse(allocator: std.mem.Allocator, source: anytype, options: std.json.ParseOptions) !Block {
        const wire = try std.json.innerParse(WireBlock, allocator, source, options);
        return .{ .focus = wire.position, .angles = wire.angles, .translation = wire.c, .scale = wire.d };
    }

    pub fn jsonParseFromValue(allocator: std.mem.Allocator, source: std.json.Value, options: std.json.ParseOptions) !Block {
        const wire = try std.json.innerParseFromValue(WireBlock, allocator, source, options);
        return .{ .focus = wire.position, .angles = wire.angles, .translation = wire.c, .scale = wire.d };
    }
};

pub const SpellCameraEvent = struct { at: u16, updates: u16, target: Block };

pub fn spellTransition(from: Block, target: Block, elapsed: u16, duration: u16) Block {
    if (elapsed >= duration) return target;
    var result: Block = undefined;
    inline for (.{ "focus", "angles", "translation", "scale" }) |field| for (0..3) |axis| {
        const start = @as(i64, @field(from, field)[axis]) << 12;
        const end = @as(i64, @field(target, field)[axis]) << 12;
        const step = @divTrunc(end - start, duration);
        @field(result, field)[axis] = @intCast((start + step * elapsed) >> 12);
    };
    return result;
}

pub fn spellCameraAt(events: []const SpellCameraEvent, update: u16, initial: Block) Block {
    var from = initial;
    var active: ?SpellCameraEvent = null;
    for (events) |event| {
        if (update < event.at) break;
        if (active) |prior| from = spellTransition(from, prior.target, event.at - prior.at, prior.updates);
        active = event;
    }
    // A request takes its first step on the tick that issues it.
    return if (active) |event| spellTransition(from, event.target, (update - event.at) +| 1, event.updates) else initial;
}
