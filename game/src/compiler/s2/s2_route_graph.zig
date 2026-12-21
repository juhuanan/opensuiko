//! Project only instruction starts certified by the existing bounded native
//! field walker. No table byte search, state-machine simulation or per-area
//! fallback. All stage writers remain resource requests, not transfers.
const std = @import("std");
const wire = @import("s2_campaign_graph");
const opcode = @import("s2_opcode_coverage.zig");
const defaults = @import("s2_route_defaults.zig");
const zon = @import("compiler_shared").zon_fmt;
const identity = @import("compiler_shared").identity;
pub const Mark = opcode.RouteMark;
pub const Collector = struct {
    areas: std.ArrayList(wire.Area) = .empty,
    pub fn observe(c: *Collector, a: std.mem.Allocator, scratch: std.mem.Allocator, exe: []const u8, o: anytype, scenes: anytype, marks: []const Mark) !void {
        return c.observeForProfile(a, scratch, &@import("s2_release.zig").north_america_1_0_profile, exe, o, scenes, marks);
    }
    pub fn observeForProfile(c: *Collector, a: std.mem.Allocator, scratch: std.mem.Allocator, profile: *const @import("s2_release.zig").Profile, exe: []const u8, o: anytype, scenes: anytype, marks: []const Mark) !void {
        const list = try a.alloc(wire.Scene, scenes.len);
        var idx: usize = 0;
        for (o.scenes, scenes, list) |sc, source, *out| {
            var groups: std.ArrayList(wire.Event) = .empty;
            if (sc.logical != source.scene_index) return error.S2RouteOwnerMismatch;
            for (source.events, 0..) |event, eidx| {
                const first = idx;
                while (idx < marks.len and marks[idx].scene == sc.logical and marks[idx].event == eidx) : (idx += 1) {}
                const row = marks[first..idx];
                var num: usize = 0;
                for (row) |m| num += @intFromBool(!m.branch);
                if (num == 0) continue;
                const branches = try a.alloc(wire.Branch, row.len - num);
                const actions = try a.alloc(wire.Action, num);
                var nb: usize = 0;
                var ns: usize = 0;
                for (row) |m| {
                    const pos = @as(usize, m.pc) * 2;
                    const width = @as(usize, m.bytes) * 2;
                    if (m.script_offset != event.script_offset or pos > event.script_hex.len or width > event.script_hex.len - pos) return error.S2RouteOwnerMismatch;
                    const hex = try a.dupe(u8, event.script_hex[pos..][0..width]);
                    if (m.branch) {
                        branches[nb] = .{ .pc = m.pc, .instruction_hex = hex };
                        nb += 1;
                    } else {
                        actions[ns] = .{ .pc = m.pc, .instruction_hex = hex };
                        ns += 1;
                    }
                }
                const raw = try scratch.alloc(u8, event.script_hex.len / 2);
                defer scratch.free(raw);
                _ = try std.fmt.hexToBytes(raw, event.script_hex);
                try groups.append(a, .{ .event = @intCast(eidx), .script_offset = @intCast(event.script_offset), .trigger_mask = event.trigger_mask, .predicate_hex = try a.dupe(u8, event.predicate_hex), .script_bytes = @intCast(raw.len), .script_sha256 = try a.dupe(u8, &identity.sha256Hex(raw)), .branches = branches, .actions = actions });
            }
            out.* = .{ .logical = sc.logical, .room_id = sc.room_id, .events = try groups.toOwnedSlice(a) };
        }
        if (idx != marks.len) return error.S2RouteOwnerMismatch;
        const addr = wire.Address{ .region = o.region, .area = o.area };
        try c.areas.append(a, .{ .id = o.id, .region = o.region, .area = o.area, .lba = @intCast(o.lba), .bytes = @intCast(o.bytes), .sha256 = o.sha256, .registered = o.registered, .native_default = if (o.registered) try defaults.readForProfile(exe, profile, addr) else null, .scenes = list });
    }
    pub fn write(c: Collector, io: std.Io, gpa: std.mem.Allocator, dir: std.Io.Dir, scope: []const u8, exe: []const u8, ev_hash: []const u8, scene_hash: []const u8, rooms: anytype, scene_ledger: anytype) ![64]u8 {
        return c.writeWithMode(io, gpa, dir, scope, exe, ev_hash, scene_hash, rooms, scene_ledger, false);
    }
    pub fn writeWithMode(c: Collector, io: std.Io, gpa: std.mem.Allocator, dir: std.Io.Dir, scope: []const u8, exe: []const u8, ev_hash: []const u8, scene_hash: []const u8, rooms: anytype, scene_ledger: anytype, regional: bool) ![64]u8 {
        var p = wire.Packet{ .schema = wire.schema, .scope = scope, .executable_sha256 = exe, .event_packet_sha256 = ev_hash, .scene_sources_sha256 = scene_hash, .semantics = .source_evidence_not_reachability, .areas = c.areas.items, .coverage = .{} };
        if (regional) try wire.verifySourcesRegional(&p) else try wire.verifySources(&p);
        p.coverage = try wire.classifyAll(&p, rooms, true);
        p.stage_paths = try wire.paths.collect(gpa, &p, scene_ledger);
        defer gpa.free(p.stage_paths.?.pairs);
        const data = try zon.stringifyAlloc(gpa, p);
        defer gpa.free(data);
        if (data.len > wire.max_bytes) return error.S2RoutePacketTooLarge;
        try dir.writeFile(io, .{ .sub_path = "s2_route_graph.zon", .data = data });
        return identity.sha256Hex(data);
    }
};
