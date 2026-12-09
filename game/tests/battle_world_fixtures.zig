//! Journey B battle content viewed through the world-B overlay tables.
//!
//! Only roots that import the `world` and `world_battle` modules may use this
//! helper; it exists so the Commander and Rabbit actor tests do not each reload
//! and re-view the same three data files.

const std = @import("std");
const battle = @import("battle");
const world = @import("world");
const world_battle = @import("world_battle");

/// The shared source battle viewed through the overlay for the current region.
/// The caller owns the arena that holds the three loaded packets.
pub fn journeyView(allocator: std.mem.Allocator) !battle.Content {
    const base = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    const map = try world.load(allocator, world.zon);
    const data = try world_battle.load(allocator, world_battle.zon);
    return data.value.view(map.value, base.value);
}
