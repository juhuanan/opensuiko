const std = @import("std");
const hq_host = @import("../host.zig");
const roster_mod = @import("../roster/root.zig");
const tablet_mod = @import("../tablet/root.zig");
const mode_results = @import("campaign_policies").mode_result_host;

const Host = hq_host.Host;

pub fn capture(self: *Host, allocator: std.mem.Allocator) !hq_host.Snapshot {
    const roster_bytes = try self.roster.save(allocator);
    return .{
        .content_sha256 = &self.content_hex,
        .recruit = self.recruit,
        .roster_json = roster_bytes,
        .tablet = if (self.tablet) |*view| view.snapshot() else null,
        .mode = self.mode_facts,
        .screen = self.screen,
        .room = self.room,
        .cursor = self.cursor,
        .revision = self.revision,
    };
}

/// Restore a sidecar into this host.  Every component validates itself: a
/// different content identity, a different roster packet, a stale tablet
/// roster digest or a tampered recruit byte is a typed refusal, never a
/// silent reset to a default state.
pub fn restore(self: *Host, snapshot: hq_host.Snapshot) !void {
    if (!std.mem.eql(u8, snapshot.schema, hq_host.sidecar_schema)) return error.UnsupportedHqSidecar;
    if (snapshot.version != hq_host.sidecar_version) return error.UnsupportedHqSidecar;
    if (!std.mem.eql(u8, snapshot.content_sha256, &self.content_hex)) return error.HqContentMismatch;
    for (snapshot.recruit) |byte| if (byte & 0xFC != 0) return error.InvalidRecruitByte;
    var next = self.*;
    next.restore_arena = std.heap.ArenaAllocator.init(self.allocator);
    errdefer next.restore_arena.deinit();
    next.roster = try roster_mod.roster.Roster.restore(next.restore_arena.allocator(), next.roster_packet.value, snapshot.roster_json);
    next.recruit = snapshot.recruit;
    next.mode_facts = snapshot.mode;
    next.result_host = try mode_results.Host.init(next.modeProjection(), next.content_sha);
    next.revision = snapshot.revision;
    next.room = snapshot.room;
    next.screen = snapshot.screen;
    next.tablet = null;
    if (snapshot.tablet) |stored| {
        next.tablet = try tablet_mod.View.restore(stored, next.recruit);
    } else if (snapshot.screen == .tablet) return error.InvalidHqSidecar;
    try next.validateInitial();
    try next.rebuild();
    if (snapshot.cursor < next.interaction_count) next.cursor = snapshot.cursor;
    self.restore_arena.deinit();
    self.* = next;
}
