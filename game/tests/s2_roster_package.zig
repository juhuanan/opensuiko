//! The real normal compiler, not a manual list of recruitable characters.
const std = @import("std");
const content = @import("journey_content");
const native = @import("s2_roster");
const a = std.testing.allocator;
const io = std.testing.io;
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
        std.debug.print("native roster {s}: {s}\n", .{ d.path, @errorName(err) });
        return err;
    };
}
fn at(p: *const native.Packet, zone: []const u8, scene: u8, event: u16, pc: u32) !*const native.sites.Site {
    const area = p.area(zone) orelse return error.MissingRetailArea;
    for (area.sites) |*s| if (s.scene == scene and s.event == event and s.pc == pc) return s;
    return error.MissingRetailRequest;
}
fn identities(p: *const native.Packet) !void {
    try std.testing.expect(p.semantics == .source_only and p.recruitment_conditions == .unbound);
    try std.testing.expectEqual(@as(usize, 180), p.identities.names.len);
    try std.testing.expect(p.nameRow(179).?.len == 0 and p.nameRow(180) == null);
    try std.testing.expectEqualStrings("Suikoden", p.nameRow(1).?); // original NAME row, not the player's saved name
    for ([_]u8{ 80, 81, 146, 155, 174 }) |cid| try std.testing.expectEqualStrings("Jowy", p.nameRow(cid).?);
    try std.testing.expect(p.bank(.active, 80) != null and p.bank(.active, 146) == null);
    try std.testing.expectEqualStrings("CDROM/120_PLAY/FRI.BIN", p.bank(.active, 2).?.path);
    try std.testing.expectEqualStrings("CDROM/120_PLAY/FRI_D.BIN", p.bank(.guest, 2).?.path);
    try std.testing.expect(p.bank(.active, 2).?.lba == 90631 and p.bank(.guest, 2).?.lba == 90641);
    try std.testing.expect(p.bank(.active, 1) != null and p.bank(.guest, 1) == null);
    try std.testing.expect(p.bank(.guest, 143) != null and p.bank(.guest, 172) != null);
    try std.testing.expect(p.star(0) == null and p.star(109) == null and p.star(108) != null);
    try std.testing.expect(p.star(12).?.cid == 49 and p.star(12).?.display_rule == .selector_588);
    try std.testing.expect(p.star(25).?.cid == 50 and p.star(25).?.display_rule == .selector_589);
    try std.testing.expect(p.star(14).?.cid == 12 and p.star(59).?.cid == 73 and p.star(14).?.display_rule == .alternate_if_other);
    try std.testing.expect(p.star(2).?.cid == 117 and p.star(2).?.display_rule == .alternate_if_both);
    try std.testing.expect(p.hint(0) == null and p.hint(123) == null);
    try std.testing.expect(p.hint(1).?.text == null and p.hint(1).?.text_offset == 0x10bb4);
    try std.testing.expect(p.hint(49).?.text != null and p.hint(49).?.text_offset == 0x11734);
    var meaningful: usize = 0;
    var among_defaults: usize = 0;
    var five: usize = 0;
    for (p.identities.hints) |h| meaningful += @intFromBool(h.text != null);
    for (p.identities.stars) |s| {
        among_defaults += @intFromBool(p.hint(s.cid).?.text != null);
        five += @intFromBool(s.display_rule != .fixed);
    }
    try std.testing.expect(meaningful == 76 and among_defaults == 69 and five == 5);
}
test "fresh S2 roster exposes original identity spaces, never eleven dozen recruited characters" {
    var dir = try input("SUIKODEN_TEST_S2_ROSTER");
    defer dir.close(io);
    var b = try load(dir);
    defer b.deinit();
    try std.testing.expect(b.s2_retail_start_origin and b.data.isSuikoden2());
    const p = b.s2_roster orelse return error.MissingRetailRosterData;
    try identities(p);
    var pair: [2]?*const native.sites.Site = @splat(null);
    for (p.area("VA01").?.sites) |*s| {
        if (s.scene == 1 and (s.event == 14 or s.event == 40) and std.mem.eql(u8, s.instruction_hex, "700401015001460200")) pair[@intFromBool(s.event == 40)] = s;
    }
    try std.testing.expect(pair[0] != null and pair[1] != null and pair[0].? != pair[1].?);
    const r = try native.sites.decode(pair[0].?.instruction_hex);
    try std.testing.expect(r.mode == 1 and r.bank == .second and r.count == 1 and r.entries[0].cid == 80 and r.entries[0].role == 1);
    const high = try at(p, "VD16", 0, 38, 337);
    const proposed = try native.sites.decode(high.instruction_hex);
    try std.testing.expect(proposed.count == 1 and proposed.entries[0].cid == 143);
    const withheld = try at(p, "VH15", 8, 2, 64);
    try std.testing.expect(withheld.room_id == null); // cannot attach to a nearby registered event
    const bytes = try dir.readFileAlloc(io, "s2_roster.zon", a, .limited(native.max_bytes + 1));
    defer a.free(bytes);
    const encoded = try p.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, bytes, encoded);
}
test "whole S2 source packet accounts for every physically registered bank and every emitted or withheld staged pair" {
    var dir = try input("SUIKODEN_TEST_S2_ROSTER_ALL");
    defer dir.close(io);
    var b = try load(dir);
    defer b.deinit();
    const p = b.s2_roster.?;
    try identities(p);
    try std.testing.expectEqualStrings("all", p.scope);
    try std.testing.expectEqual(native.sites.Counts{ .overlays = 244, .source_requests = 157, .event_packet_requests = 154, .source_only_requests = 3, .first_bank_requests = 64, .second_bank_requests = 93, .mode0_requests = 54, .mode1_requests = 103 }, p.coverage);
    var cids = std.StaticBitSet(256).empty;
    var with_sites: usize = 0;
    for (p.areas) |region| {
        with_sites += @intFromBool(region.sites.len != 0);
        for (region.sites) |s| {
            const req = try native.sites.decode(s.instruction_hex);
            for (req.members()) |member| cids.set(member.cid);
        }
    }
    try std.testing.expect(with_sites == 53 and cids.count() == 52);
    var normal: usize = 0;
    var guests: usize = 0;
    var both: usize = 0;
    for (p.play) |bk| switch (bk.role) {
        .active => {
            normal += 1;
            both += @intFromBool(p.bank(.guest, bk.cid) != null);
        },
        .guest => guests += 1,
    };
    try std.testing.expect(normal == 83 and guests == 28 and both == 17);
}
test "genuine S1 and pre-roster S2 and selected-area preview never acquire native roster assertions" {
    inline for (.{ .{ "SUIKODEN_TEST_S1_ITEM_CAMPAIGN", false, false }, .{ "SUIKODEN_TEST_S2_ROSTER_LEGACY", true, true }, .{ "SUIKODEN_TEST_S2_ITEM_PREVIEW", true, false } }) |test_case| {
        var dir = try input(test_case[0]);
        defer dir.close(io);
        var b = try load(dir);
        defer b.deinit();
        try std.testing.expect(b.s2_roster == null and b.data.isSuikoden2() == test_case[1] and b.s2_retail_start_origin == test_case[2]);
        if (!test_case[1]) try std.testing.expect(b.shared_item_catalogue != null and b.shared_item_catalogue.?.items.len > 0);
    }
}
fn reject(dir: std.Io.Dir, cause: anyerror, path: []const u8) !void {
    var d: content.Diagnostic = .{};
    if (content.Bundle.loadNative(a, io, dir, &d)) |bundle| {
        var bad = bundle;
        defer bad.deinit();
        return error.AcceptedInvalidS2Roster;
    } else |err| {
        try std.testing.expectEqual(cause, err);
        try std.testing.expectEqualStrings(path, d.path);
    }
}
test "strict native roster rejects missing, locally restamped crossed IDs and forged staged operands" {
    var source = try input("SUIKODEN_TEST_S2_ROSTER");
    defer source.close(io);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var it = source.iterate();
    while (try it.next(io)) |e| {
        if (std.mem.eql(u8, e.name, "s2_provenance.zon") or std.mem.eql(u8, e.name, "s2_roster.zon")) continue;
        const name = try source.realPathFileAlloc(io, e.name, a);
        defer a.free(name);
        try tmp.dir.symLink(io, name, e.name, .{ .is_directory = e.kind == .directory });
    }
    const prov = try source.readFileAlloc(io, "s2_provenance.zon", a, .limited(32768));
    defer a.free(prov);
    const raw = try source.readFileAlloc(io, "s2_roster.zon", a, .limited(native.max_bytes + 1));
    defer a.free(raw);
    const original_hash = native.sha(raw);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = prov });
    try reject(tmp.dir, error.FileNotFound, "s2_roster.zon");
    const malformed = try std.mem.replaceOwned(u8, a, prov, &original_hash, "0");
    defer a.free(malformed);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = malformed });
    try reject(tmp.dir, error.InvalidS2RosterHash, "s2_provenance.zon");
    const cases = .{
        .{ "\"Flik\"", "\"Flick\"", error.S2RosterIdentityMismatch },
        .{ "CDROM/120_PLAY/FRI_D.BIN", "CDROM/120_PLAY/FRI.BIN", error.S2RosterPlayMismatch },
        .{ "700401015001460200", "700401015101460200", error.S2RosterOriginalMismatch },
    };
    inline for (cases) |c| {
        const bad = try std.mem.replaceOwned(u8, a, raw, c[0], c[1]);
        defer a.free(bad);
        try std.testing.expect(!std.mem.eql(u8, raw, bad));
        try tmp.dir.writeFile(io, .{ .sub_path = "s2_roster.zon", .data = bad });
        try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = prov });
        try reject(tmp.dir, error.S2RosterPackageMismatch, "s2_roster.zon");
        const re = try std.mem.replaceOwned(u8, a, prov, &original_hash, &native.sha(bad));
        defer a.free(re);
        try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = re });
        try reject(tmp.dir, c[2], "s2_roster.zon");
    }
    const unclaimed = try std.mem.replaceOwned(u8, a, prov, "roster_sources_sha256", "unclaimed_roster");
    defer a.free(unclaimed);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = unclaimed });
    var legacy = try load(tmp.dir);
    defer legacy.deinit();
    try std.testing.expect(legacy.s2_roster == null and legacy.s2_merchants != null);
}
