//! Real normal output and Bundle routing; no market, inventory or shop host.
const std = @import("std");
const content = @import("journey_content");
const native = @import("s2_item_catalogue");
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
        std.debug.print("item catalogue {s}: {s}\n", .{ d.path, @errorName(err) });
        return err;
    };
}

fn reject(dir: std.Io.Dir, cause: anyerror, path: []const u8) !void {
    var d: content.Diagnostic = .{};
    if (content.Bundle.loadNative(a, io, dir, &d)) |pkg| {
        var unexpected = pkg;
        defer unexpected.deinit();
        return error.AcceptedInvalidItemCatalogue;
    } else |err| {
        try std.testing.expectEqual(cause, err);
        try std.testing.expectEqualStrings(path, d.path);
    }
}

test "item catalogue: normal release retains all physical rows separately from S1 UIDs" {
    var dir = try input("SUIKODEN_TEST_S2_ITEM_CAMPAIGN");
    defer dir.close(io);
    var pkg = try load(dir);
    defer pkg.deinit();
    try std.testing.expect(pkg.data.isSuikoden2() and pkg.s2_retail_start_origin and pkg.shared_item_catalogue == null);
    try std.testing.expect(pkg.s2_war_plans != null and pkg.s2_duel_programs != null);
    // Kept purely for the shared battle/field Rules ABI, not a native store.
    try std.testing.expect(pkg.package.roomIndex(pkg.items.room) == null and pkg.package.roomIndex(pkg.inn.room) == null);
    const p = pkg.s2_item_catalogue orelse return error.MissingS2ItemCatalogue;
    const data = try dir.readFileAlloc(io, "services/s2_item_catalogue.zon", a, .limited(native.max_bytes + 1));
    defer a.free(data);
    const enc = try p.encode(a);
    defer a.free(enc);
    try std.testing.expectEqualSlices(u8, data, enc);
    const counts = [_]usize{ 92, 105, 107, 13, 51, 79, 241 };
    var labels: [4]usize = @splat(0);
    var zero_named: usize = 0;
    for (p.banks, counts) |bank, n| {
        try std.testing.expectEqual(n, bank.rows.len);
        for (bank.rows) |row| {
            labels[@backingInt(row.label)] += 1;
            if (row.label == .named and row.base_potch == 0) zero_named += 1;
        }
    }
    try std.testing.expectEqual([4]usize{ 7, 35, 25, 621 }, labels);
    try std.testing.expectEqual(@as(usize, 148), zero_named);
    try std.testing.expectEqualStrings("Medicine", p.named(0, 1).?.name.?);
    try std.testing.expectEqual(@as(u32, 100), p.named(0, 1).?.base_potch);
    try std.testing.expectEqualStrings("[orb] Fire", p.named(2, 1).?.name.?);
    try std.testing.expectEqual(@as(u32, 6000), p.named(2, 1).?.base_potch);
    try std.testing.expectEqualStrings(p.named(6, 204).?.name.?, p.named(6, 234).?.name.?);
    try std.testing.expect(p.named(6, 204).?.base_potch == 1000 and p.named(6, 234).?.base_potch == 1750);
    try std.testing.expect(p.named(6, 0) == null and p.physical(6, 0).?.base_potch == 900);
    try std.testing.expect(p.physical(6, 86).?.label == .unresolved and p.named(6, 86) == null);
    try std.testing.expect(p.physical(7, 1) == null and p.physical(3, 13) == null);
}

test "item catalogue: actual S1, selected preview and prior special-mode release keep their old item path" {
    inline for (.{
        .{ "SUIKODEN_TEST_S1_ITEM_CAMPAIGN", false, false },
        .{ "SUIKODEN_TEST_S2_ITEM_PREVIEW", true, false },
        .{ "SUIKODEN_TEST_S2_ITEM_LEGACY", true, true },
    }) |c| {
        var dir = try input(c[0]);
        defer dir.close(io);
        var pkg = try load(dir);
        defer pkg.deinit();
        try std.testing.expectEqual(c[1], pkg.data.isSuikoden2());
        try std.testing.expectEqual(c[2], pkg.s2_retail_start_origin);
        try std.testing.expect(pkg.s2_item_catalogue == null and pkg.shared_item_catalogue != null);
        if (!c[1]) {
            try std.testing.expect(pkg.shared_item_catalogue.?.items.len > 0);
            try std.testing.expectEqualStrings("suikoden-items/7", pkg.items.schema);
        } else if (c[2]) try std.testing.expect(pkg.s2_duel_programs != null and pkg.s2_war_plans != null);
    }
}

test "item catalogue: reject crossed or missing source on a claim; ignore stray catalogue if unclaimed" {
    var source = try input("SUIKODEN_TEST_S2_ITEM_CAMPAIGN");
    defer source.close(io);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var it = source.iterate();
    while (try it.next(io)) |e| {
        if (std.mem.eql(u8, e.name, "services") or std.mem.eql(u8, e.name, "s2_provenance.zon") or std.mem.eql(u8, e.name, "disc-source.zon")) continue;
        const path = try source.realPathFileAlloc(io, e.name, a);
        defer a.free(path);
        try tmp.dir.symLink(io, path, e.name, .{ .is_directory = e.kind == .directory });
    }
    var services = try tmp.dir.createDirPathOpen(io, "services", .{});
    defer services.close(io);
    const provenance = try source.readFileAlloc(io, "s2_provenance.zon", a, .limited(32 * 1024));
    defer a.free(provenance);
    const raw = try source.readFileAlloc(io, "services/s2_item_catalogue.zon", a, .limited(native.max_bytes + 1));
    defer a.free(raw);
    const disc = try source.readFileAlloc(io, "disc-source.zon", a, .limited(4097));
    defer a.free(disc);
    try tmp.dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = disc });
    const no_war = try std.mem.replaceOwned(u8, a, provenance, "war_deployment_sha256", "unclaimed_war");
    defer a.free(no_war);
    const no_merchants = try std.mem.replaceOwned(u8, a, no_war, "merchant_calls_sha256", "unclaimed_merchants");
    defer a.free(no_merchants);
    const no_roster = try std.mem.replaceOwned(u8, a, no_merchants, "roster_sources_sha256", "unclaimed_roster");
    defer a.free(no_roster);
    const no_graph = try std.mem.replaceOwned(u8, a, no_roster, "route_graph_sha256", "unclaimed_graph");
    defer a.free(no_graph);
    const only_item = try std.mem.replaceOwned(u8, a, no_graph, "duel_programs_sha256", "unclaimed_duel");
    defer a.free(only_item);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = only_item });
    try reject(tmp.dir, error.FileNotFound, "services/s2_item_catalogue.zon");
    try services.writeFile(io, .{ .sub_path = "s2_item_catalogue.zon", .data = raw });
    {
        var b = try load(tmp.dir);
        defer b.deinit();
        try std.testing.expect(b.s2_item_catalogue != null and b.shared_item_catalogue == null and b.s2_duel_programs == null and b.s2_war_plans == null);
        const offset = std.mem.indexOf(u8, disc, b.s2_item_catalogue.?.executable_sha256) orelse return error.MissingDiscDigest;
        disc[offset] ^= 1;
        try tmp.dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = disc });
        try reject(tmp.dir, error.S2ItemDiscSourceMismatch, "disc-source.zon");
        disc[offset] ^= 1;
        try tmp.dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = disc });
    }
    // A coherent price cannot be restamped at the point of use. S1
    // lookalike names and a successful parse don't establish an S2 row.
    const name_at = std.mem.indexOf(u8, raw, "Medicine") orelse return error.MissingOriginalLabel;
    raw[name_at] = 'Q';
    try services.writeFile(io, .{ .sub_path = "s2_item_catalogue.zon", .data = raw });
    try reject(tmp.dir, error.S2ItemCatalogueMismatch, "services/s2_item_catalogue.zon");
    const stamp = std.mem.indexOf(u8, only_item, native.retail_stamp) orelse return error.MissingSourceStamp;
    only_item[stamp] ^= 1;
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = only_item });
    try reject(tmp.dir, error.S2ItemProvenanceMismatch, "s2_provenance.zon");
    const absent = try std.mem.replaceOwned(u8, a, only_item, "item_catalogue_sha256", "unclaimed_item");
    defer a.free(absent);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = absent });
    var ignored = try load(tmp.dir);
    defer ignored.deinit();
    try std.testing.expect(ignored.s2_retail_start_origin and ignored.s2_item_catalogue == null and ignored.shared_item_catalogue != null);
}
