//! Exercise the normal compiler's war/scenarios.zon through the shared Journey
//! Bundle. No war runtime, art, replay, prepared roster, or second exporter.
const std = @import("std");
const content = @import("journey_content");
const war = @import("war");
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
        std.debug.print("war package {s}: {s}\n", .{ d.path, @errorName(err) });
        return err;
    };
}

fn reject(dir: std.Io.Dir, cause: anyerror, path: []const u8) !void {
    var d: content.Diagnostic = .{};
    if (content.Bundle.loadNative(a, io, dir, &d)) |pkg| {
        var unexpected = pkg;
        defer unexpected.deinit();
        return error.AcceptedInvalidWarPackage;
    } else |err| {
        try std.testing.expectEqual(cause, err);
        try std.testing.expectEqualStrings(path, d.path);
    }
}

test "war campaign package: normal release artifact round-trips all sixteen native plans" {
    var dir = try input("SUIKODEN_TEST_S2_WAR_CAMPAIGN");
    defer dir.close(io);
    var pkg = try load(dir);
    defer pkg.deinit();
    try std.testing.expect(pkg.data.isSuikoden2() and pkg.s2_retail_start_origin);
    const plans = pkg.s2_war_plans orelse return error.MissingWarPlans;
    const encoded = try plans.encode(a);
    defer a.free(encoded);
    const actual = try dir.readFileAlloc(io, "war/scenarios.zon", a, .limited(256 * 1024));
    defer a.free(actual);
    try std.testing.expectEqualSlices(u8, actual, encoded);
    try std.testing.expectEqual(war.s2.north_america_v1_deployment, plans.content_sha256);
    try std.testing.expect(plans.scenario(0) == null and plans.scenario(17) == null);
    const specials = pkg.data.special_battles orelse return error.MissingWarIds;
    try std.testing.expectEqual(plans.scenarios.len, specials.wars.len);
    var kinds: [3]u8 = @splat(0);
    for (1..17) |i| {
        const selector: u8 = @intCast(i);
        const s = plans.scenario(selector) orelse return error.MissingWarSelector;
        try std.testing.expectEqualStrings(war.s2.programPath(selector).?, s.program_path);
        try std.testing.expectEqual(selector, s.selector);
        try std.testing.expect(std.ascii.eqlIgnoreCase(std.fs.path.stem(s.program_path), specials.wars[i - 1]));
        try std.testing.expect(s.plan.project(.{}) == .missing_character_status);
        kinds[@backingInt(s.plan.units.init_kind)] += 1;
    }
    try std.testing.expectEqual([3]u8{ 4, 1, 11 }, kinds);
    const marks: [128]u8 = @splat(0);
    try std.testing.expect(plans.scenario(16).?.plan.project(.{ .status = &marks }) == .missing_saved_assignments);
}

test "war campaign package: preview, legacy and S1 remain outside the S2 deployment arm" {
    inline for (.{
        .{ "SUIKODEN_TEST_S2_WAR_PREVIEW", true, false },
        .{ "SUIKODEN_TEST_S2_WAR_LEGACY", true, true },
        .{ "SUIKODEN_TEST_S1_WAR_CAMPAIGN", false, false },
    }) |case| {
        var dir = try input(case[0]);
        defer dir.close(io);
        var pkg = try load(dir);
        defer pkg.deinit();
        try std.testing.expectEqual(case[1], pkg.data.isSuikoden2());
        try std.testing.expectEqual(case[2], pkg.s2_retail_start_origin);
        try std.testing.expect(pkg.s2_war_plans == null);
        const actual = try dir.readFileAlloc(io, "war/scenarios.zon", a, .limited(war.max_json_bytes));
        defer a.free(actual);
        if (case[1]) {
            try std.testing.expectEqualStrings(".{}\n", actual);
        } else {
            const unchanged = try war.loadScenarios(a, actual, null);
            defer unchanged.deinit();
            try std.testing.expect(unchanged == .s1);
            try std.testing.expectEqual(@as(usize, 9), unchanged.s1.value.scenarios.len);
            try std.testing.expectEqual(@as(usize, 108), unchanged.s1.value.leader_contract.leaders.len);
        }
    }
}

test "war campaign package: a matched receipt requires its actual source and strict scenario arm" {
    var source = try input("SUIKODEN_TEST_S2_WAR_CAMPAIGN");
    defer source.close(io);
    // Only these new binding inputs are replaced in our disposable package.
    // All existing content is borrowed read-only from the normal compiler.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var it = source.iterate();
    while (try it.next(io)) |e| {
        if (std.mem.eql(u8, e.name, "war") or std.mem.eql(u8, e.name, "s2_provenance.zon") or std.mem.eql(u8, e.name, "disc-source.zon")) continue;
        const original = try source.realPathFileAlloc(io, e.name, a);
        defer a.free(original);
        try tmp.dir.symLink(io, original, e.name, .{ .is_directory = e.kind == .directory });
    }
    var war_dir = try tmp.dir.createDirPathOpen(io, "war", .{});
    defer war_dir.close(io);
    const provenance = try source.readFileAlloc(io, "s2_provenance.zon", a, .limited(32 * 1024));
    defer a.free(provenance);
    const disc = try source.readFileAlloc(io, "disc-source.zon", a, .limited(4096));
    defer a.free(disc);
    const packet = try source.readFileAlloc(io, "war/scenarios.zon", a, .limited(256 * 1024));
    defer a.free(packet);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = provenance });
    try tmp.dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = disc });
    try reject(tmp.dir, error.FileNotFound, "war/scenarios.zon");
    try war_dir.writeFile(io, .{ .sub_path = "scenarios.zon", .data = ".{}\n" });
    try reject(tmp.dir, error.MissingWarScenarioSchema, "war/scenarios.zon");
    try war_dir.writeFile(io, .{ .sub_path = "scenarios.zon", .data = ".{.schema=\"suikoden-war-rules/4\"}" });
    try reject(tmp.dir, error.UnexpectedWarScenarioSchema, "war/scenarios.zon");

    try war_dir.writeFile(io, .{ .sub_path = "scenarios.zon", .data = packet });
    const i = std.mem.indexOf(u8, provenance, &war.s2.north_america_v1_deployment) orelse return error.MissingSemanticDigest;
    provenance[i] ^= 1;
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = provenance });
    try reject(tmp.dir, error.S2WarProvenanceMismatch, "s2_provenance.zon");
    provenance[i] ^= 1;
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = provenance });

    const p = std.mem.indexOf(u8, disc, "SLUS_009.58") orelse return error.MissingDiscSource;
    disc[p] = 'X';
    try tmp.dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = disc });
    try reject(tmp.dir, error.S2WarDiscSourceMismatch, "disc-source.zon");
    disc[p] = 'S';
    const edit = std.mem.indexOf(u8, disc, ".boot_sha256 = \"") orelse return error.MissingExecutableHash;
    disc[edit + ".boot_sha256 = \"".len] ^= 1;
    try tmp.dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = disc });
    try reject(tmp.dir, error.S2WarDiscSourceMismatch, "disc-source.zon");

    // Unadvertised valid data, including files left by a different export,
    // does not promote a historical S2 package or borrow S1 capabilities.
    var legacy = try input("SUIKODEN_TEST_S2_WAR_LEGACY");
    defer legacy.close(io);
    const old_receipt = try legacy.readFileAlloc(io, "s2_provenance.zon", a, .limited(32 * 1024));
    defer a.free(old_receipt);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = old_receipt });
    var unclaimed = try load(tmp.dir);
    defer unclaimed.deinit();
    try std.testing.expect(unclaimed.s2_retail_start_origin and unclaimed.s2_war_plans == null);
}
