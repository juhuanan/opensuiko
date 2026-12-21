//! Coverage of original overlay descriptors. Bound event bodies live in
//! s2_events.zon; if no qualified physical field room can own an ordinal,
//! its original bytes are retained here instead, never attached to another room.
const std = @import("std");
const source = @import("s2_campaign_compiler.zig");
const catalog = @import("compiler_shared").catalog;

pub const Reason = enum { unregistered_area, invalid_graphics, unbound_world_geometry };
pub const Withheld = struct {
    ordinal: u16,
    offset: usize,
    predicate_offset: usize,
    script_offset: usize,
    trigger_mask: u8,
    predicate_hex: []const u8,
    script_hex: []const u8,
};
pub const Scene = struct {
    logical: u8,
    graphics: u8,
    offset: usize,
    event_count: usize,
    room_id: ?[]const u8,
    reason: ?Reason,
    withheld: []const Withheld,
    random_binding: ?[64]u8 = null,
};
pub const Overlay = struct {
    id: []const u8,
    path: []const u8,
    region: u8,
    area: u8,
    lba: u64,
    bytes: usize,
    sha256: []const u8,
    registered: bool,
    declared_slots: u8,
    /// May be shorter than declared_slots: a slot is not a descriptor.
    scenes: []Scene,
    /// World hero anchors whose western probe lies before the native map.
    unresolved_west_rows: u8 = 0,
};

pub fn overlay(a: std.mem.Allocator, id: []const u8, item: catalog.CatalogEntry, raw: []const u8, region: u8, area: u8, registered: bool, scenes: []const source.ExtractedScene) !Overlay {
    return .{ .id = id, .path = try a.dupe(u8, item.path), .region = region, .area = area, .lba = item.lba, .bytes = raw.len, .sha256 = try a.dupe(u8, &catalog.sha256Hex(raw)), .registered = registered, .declared_slots = if (scenes.len == 0) 0 else scenes[0].declared_scene_count, .scenes = try a.alloc(Scene, scenes.len) };
}

pub fn row(a: std.mem.Allocator, sc: source.ExtractedScene, room: ?[]const u8, reason: ?Reason) !Scene {
    if ((room == null) == (reason == null)) return error.InvalidSceneCoverage;
    const held = try a.alloc(Withheld, if (room == null) sc.events.len else 0);
    for (sc.events, 0..) |e, index| {
        if (e.source_index != index) return error.InvalidSceneCoverage;
        if (room == null) held[index] = .{ .ordinal = e.source_index, .offset = e.source_offset, .predicate_offset = e.predicate_offset, .script_offset = e.script_offset, .trigger_mask = e.trigger_mask, .predicate_hex = try a.dupe(u8, e.predicate_hex), .script_hex = try a.dupe(u8, e.script_hex) };
    }
    return .{ .logical = sc.scene_index, .graphics = sc.room_idx, .offset = sc.source_offset, .event_count = sc.events.len, .room_id = room, .reason = reason, .withheld = held };
}

pub const Counts = struct { descriptors: usize = 0, declared_slots: usize = 0, source_events: usize = 0, bound_events: usize = 0, withheld_events: usize = 0 };
pub fn count(overlays: []const Overlay) Counts {
    var out = Counts{};
    for (overlays) |src| {
        out.declared_slots += src.declared_slots;
        out.descriptors += src.scenes.len;
        for (src.scenes) |sc| {
            out.source_events += sc.event_count;
            if (sc.room_id != null) out.bound_events += sc.event_count else out.withheld_events += sc.withheld.len;
        }
    }
    return out;
}
