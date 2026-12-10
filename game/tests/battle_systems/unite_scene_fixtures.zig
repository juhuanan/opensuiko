const std = @import("std");
const scene = @import("battle").spell_scene;

pub const couple_impact = scene.UniteImpact{
    .id = 6,
    .frames = &.{
        .{ .entry = 15, .ticks = 6 },
        .{ .entry = 16, .ticks = 6 },
        .{ .entry = 17, .ticks = 8 },
        .{ .entry = 18, .ticks = 10 },
    },
};

pub fn flashScene(base: scene.ParsedPacket) !scene.Spell {
    _ = base;
    const State = struct {
        var cached: ?scene.Program = null;
    };
    if (State.cached == null) {
        State.cached = try @import("zon_load").document.parseLeaky(scene.Program, std.heap.page_allocator, @embedFile("../fixtures/flash_scene_program.zon"), .{});
    }
    return .{ .id = "flash", .name = "Flash Attack", .program = State.cached.? };
}

// The base packet owns the appended arrays. Each test can still inspect its original art.
pub fn withArt(base: scene.ParsedPacket, additions: struct {
    schema: ?[]const u8 = null,
    spell: ?scene.Spell = null,
    reaction: ?scene.UniteReaction = null,
    impact: ?scene.UniteImpact = null,
}) !scene.Packet {
    _ = additions.schema;
    const arena = base.arena.allocator();
    var packet = base.value;
    if (additions.spell) |spell| {
        if (packet.uniteIndexOf(spell.id) == null) {
            packet.unite_scenes = try std.mem.concat(arena, scene.Spell, &.{ packet.unite_scenes, &.{spell} });
        }
    }
    if (additions.reaction) |reaction| {
        const exists = for (packet.unite_reactions) |r| {
            if (r.record == reaction.record and r.variant == reaction.variant) break true;
        } else false;
        if (!exists) {
            packet.unite_reactions = try std.mem.concat(arena, scene.UniteReaction, &.{ packet.unite_reactions, &.{reaction} });
        }
    }
    if (additions.impact) |impact| {
        const exists = for (packet.unite_impacts) |i| {
            if (i.id == impact.id) break true;
        } else false;
        if (!exists) {
            packet.unite_impacts = try std.mem.concat(arena, scene.UniteImpact, &.{ packet.unite_impacts, &.{impact} });
        }
    }
    return packet;
}
