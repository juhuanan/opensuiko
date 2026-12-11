//! Normal packages only: do not install a field exit from a source-route assertion.
const std = @import("std");
const content = @import("journey_content");
const graph = @import("s2_campaign_graph");
const t = std.testing;
const a = t.allocator;
const io = t.io;
fn input(key: []const u8) !std.Io.Dir {
    const path = std.testing.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    return std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
}
fn load(dir: std.Io.Dir) !content.Bundle {
    var d: content.Diagnostic = .{};
    return content.Bundle.loadNative(a, io, dir, &d) catch |err| {
        std.debug.print("native campaign route {s}: {s}\n", .{ d.path, @errorName(err) });
        return err;
    };
}
fn reject(dir: std.Io.Dir, cause: anyerror, path: []const u8) !void {
    var d: content.Diagnostic = .{};
    if (content.Bundle.loadNative(a, io, dir, &d)) |bundle| {
        var bad = bundle;
        defer bad.deinit();
        return error.AcceptedInvalidS2RouteGraph;
    } else |err| {
        try t.expectEqual(cause, err);
        try t.expectEqualStrings(path, d.path);
    }
}
fn row(p: *const graph.Packet, r: u8, area: u8, s: u8, e: u16, pc: u32) !*const graph.Action {
    return p.entry(.{ .region = r, .area = area }, s, e, pc) orelse error.MissingOriginalRoute;
}
test "normal scoped route bundle keeps logical destinations, native defaults and conditional world staging distinct" {
    var d = try input("SUIKODEN_TEST_S2_ROUTE_GRAPH");
    defer d.close(io);
    var b = try load(d);
    defer b.deinit();
    try t.expect(b.data.isSuikoden2() and b.s2_retail_start_origin);
    const p = b.s2_route_graph orelse return error.MissingRouteGraph;
    try t.expect(p.semantics == .source_evidence_not_reachability);
    const outside = try row(p, 0, 2, 0, 106, 206);
    try t.expectEqualStrings("0d050019fa0000", outside.instruction_hex);
    try t.expect(outside.binding.state == .outside_room and outside.binding.exit_slot == null);
    try t.expectEqualStrings("va26_room_0", outside.binding.room_id.?);
    try t.expectEqual(graph.meaning.Literal{ .scene = 0, .x = 128, .y = 480 }, outside.binding.arrival.?); // not relocated
    const pad = try row(p, 0, 16, 0, 8, 77);
    try t.expectEqualStrings("vk08_room_1", pad.binding.room_id.?); // not the reused graphics index
    try t.expect(pad.binding.state == .mapped_event and pad.binding.exit_slot == null);
    const writer = try row(p, 1, 2, 0, 5, 3);
    try t.expect(writer.binding.state == .stage_only and writer.binding.address.?.worldSection() == 2);
    const late = try row(p, 1, 2, 0, 5, 7);
    try t.expect(late.binding.state == .staged_bank and late.binding.room_id == null and late.binding.address == null);
    const wc = late.stage_hint.?;
    try t.expect(wc.adjacent and wc.pc == writer.pc and wc.if_still_loaded.state == .mapped_event and wc.if_still_loaded.exit_slot == null);
    try t.expectEqual(graph.meaning.Literal{ .scene = 0, .x = 2296, .y = 1368 }, wc.if_still_loaded.arrival.?);
    try t.expectEqualStrings("s2_world_c", wc.if_still_loaded.room_id.?);
    const separated = try row(p, 0, 2, 0, 6, 7);
    try t.expect(separated.binding.state == .staged_bank and separated.stage_hint.?.pc == 0 and !separated.stage_hint.?.adjacent);
    try t.expect(p.find(.{ .region = 12, .area = 2 }).?.native_default == null);
    try t.expect((try row(p, 2, 11, 6, 9, 0)).binding.state == .withheld_geometry);
    try t.expect((try row(p, 4, 13, 5, 1, 0)).binding.state == .no_physical_scene);
    try t.expect((try row(p, 9, 11, 0, 2, 0)).binding.state == .no_physical_scene);
}
test "whole route graph matches native event and branch owners and only the preexisting qualified field portals" {
    var d = try input("SUIKODEN_TEST_S2_ROUTE_GRAPH_ALL");
    defer d.close(io);
    var b = try load(d);
    defer b.deinit();
    const p = b.s2_route_graph orelse return error.MissingRouteGraph;
    try t.expectEqualStrings("all", p.scope);
    try t.expectEqual(graph.Counts{ .overlays = 244, .source_events_with_sites = 4021, .stages = 1421, .stage_nonfield = 328, .transfers = 3148, .published_transfers = 3032, .withheld_transfers = 116, .staged_transfers = 1085, .world_origin_transfers = 68, .local_stage_candidates = 365, .candidate_world_targets = 86, .static_exits = 17, .missing_scenes = 2 }, p.coverage);
    var ops: [256]u32 = @splat(0);
    var branches: u32 = 0;
    var qualified: u32 = 0;
    var blocked: u32 = 0;
    for (p.areas) |o| for (o.scenes) |s| for (s.events) |e| {
        branches += @intCast(e.branches.len);
        for (e.actions) |r| {
            ops[try graph.rawOpcode(r.instruction_hex)] += 1;
            if (r.binding.state == .blocked_arrival) blocked += 1;
            if (o.region == 12 and r.binding.state != .stage_only) try t.expect(r.binding.state == .staged_bank and r.binding.room_id == null);
            if (r.binding.state != .static_exit) continue;
            try t.expect(r.stage_hint == null and e.branches.len == 0 and r.pc == 0);
            const orig = b.package.rooms[b.package.roomIndex(s.room_id.?).?].exits[r.binding.exit_slot.?];
            try t.expect(orig.source_arrival and orig.arrival_facing == null and orig.direction == null);
            try t.expectEqualStrings(orig.room, r.binding.room_id.?);
            try t.expect(orig.spawn_x == r.binding.arrival.?.x and orig.spawn_y == r.binding.arrival.?.y);
            qualified += 1;
        }
    };
    var existing: usize = 0;
    for (b.package.rooms) |room| existing += room.exits.len;
    try t.expect(existing == 17 and qualified == 17 and blocked == 27 and branches == 2163);
    try t.expect(ops[0x0c] == 1570 and ops[0x0d] == 493 and ops[0x20] == 1085 and ops[0x23] == 0);
}
test "an original S1 bundle, a pre-route retail S2 package and selected-area preview keep existing routes only" {
    inline for (.{ .{ "SUIKODEN_TEST_S1_ITEM_CAMPAIGN", false, false }, .{ "SUIKODEN_TEST_S2_ROUTE_GRAPH_LEGACY", true, true }, .{ "SUIKODEN_TEST_S2_ITEM_PREVIEW", true, false } }) |tc| {
        var d = try input(tc[0]);
        defer d.close(io);
        var b = try load(d);
        defer b.deinit();
        try t.expect(b.s2_route_graph == null and b.data.isSuikoden2() == tc[1] and b.s2_retail_start_origin == tc[2]);
        if (!tc[1]) try t.expect(b.package.worldEntryIndex("world_a_point_0") != null and b.package.rooms.len > 1);
    }
}
test "strict bundle rejects missing, crossed and locally restamped route source as well as promoted staged hints" {
    var source = try input("SUIKODEN_TEST_S2_ROUTE_GRAPH");
    defer source.close(io);
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const name = "s2_route_graph.zon";
    const prov_name = "s2_provenance.zon";
    var it = source.iterate();
    while (try it.next(io)) |e| {
        if (std.mem.eql(u8, e.name, name) or std.mem.eql(u8, e.name, prov_name)) continue;
        const path = try source.realPathFileAlloc(io, e.name, a);
        defer a.free(path);
        try tmp.dir.symLink(io, path, e.name, .{ .is_directory = e.kind == .directory });
    }
    const prov = try source.readFileAlloc(io, prov_name, a, .limited(32768));
    defer a.free(prov);
    const raw = try source.readFileAlloc(io, name, a, .limited(graph.max_bytes + 1));
    defer a.free(raw);
    const hash = graph.sha(raw);
    try tmp.dir.writeFile(io, .{ .sub_path = prov_name, .data = prov });
    try reject(tmp.dir, error.FileNotFound, name);
    const bad_stamp = try std.mem.replaceOwned(u8, a, prov, &hash, "0");
    defer a.free(bad_stamp);
    try tmp.dir.writeFile(io, .{ .sub_path = prov_name, .data = bad_stamp });
    try reject(tmp.dir, error.InvalidS2RouteHash, prov_name);
    inline for (.{
        .{ "0d050019fa0000", "0d050018fa0000", error.S2RouteOriginalMismatch },
        .{ ".instruction_hex = \"3102\"", ".instruction_hex = \"3103\"", error.S2RouteOriginalMismatch },
        .{ ".state = .staged_bank", ".state = .mapped_event", error.S2RouteBindingMismatch },
        .{ ".adjacent = false", ".adjacent = true", error.S2RouteBindingMismatch },
        .{ ".group = 0,", ".group = 251,", error.S2RouteOriginalMismatch },
        .{ "VA26,VB01,VB03", "VA26,VB03", error.InvalidS2PhysicalScope },
    }) |c| {
        const bad = try std.mem.replaceOwned(u8, a, raw, c[0], c[1]);
        defer a.free(bad);
        try t.expect(!std.mem.eql(u8, bad, raw));
        try tmp.dir.writeFile(io, .{ .sub_path = name, .data = bad });
        try tmp.dir.writeFile(io, .{ .sub_path = prov_name, .data = prov });
        try reject(tmp.dir, error.S2RoutePackageMismatch, name);
        const stamp = try std.mem.replaceOwned(u8, a, prov, &hash, &graph.sha(bad));
        defer a.free(stamp);
        try tmp.dir.writeFile(io, .{ .sub_path = prov_name, .data = stamp });
        try reject(tmp.dir, c[2], name);
    }
    const drop = try std.mem.replaceOwned(u8, a, prov, "route_graph_sha256", "unclaimed_route_graph");
    defer a.free(drop);
    try tmp.dir.writeFile(io, .{ .sub_path = prov_name, .data = drop });
    var b = try load(tmp.dir);
    defer b.deinit();
    try t.expect(b.s2_route_graph == null and b.s2_roster != null);
}
