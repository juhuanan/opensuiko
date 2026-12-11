//! Normal export → actual shared Bundle. Native source facts are not a live
//! duel Session, a resident A4 buffer, a turn RNG result or a field return.
const std = @import("std");
const content = @import("journey_content");
const duel = @import("duel");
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
        std.debug.print("duel package {s}: {s}\n", .{ d.path, @errorName(err) });
        return err;
    };
}

fn reject(dir: std.Io.Dir, cause: anyerror, path: []const u8) !void {
    var d: content.Diagnostic = .{};
    if (content.Bundle.loadNative(a, io, dir, &d)) |pkg| {
        var unexpected = pkg;
        defer unexpected.deinit();
        return error.AcceptedInvalidDuelPackage;
    } else |err| {
        try std.testing.expectEqual(cause, err);
        try std.testing.expectEqualStrings(path, d.path);
    }
}

test "duel campaign package: normal release loads all seven native programs alongside war" {
    var source = try input("SUIKODEN_TEST_S2_DUEL_CAMPAIGN");
    defer source.close(io);
    var bundle = try load(source);
    defer bundle.deinit();
    try std.testing.expect(bundle.data.isSuikoden2() and bundle.s2_retail_start_origin and bundle.s2_war_plans != null);
    try std.testing.expect(bundle.duel_art == null);
    const p = bundle.s2_duel_programs orelse return error.MissingNativeDuels;
    const raw = try source.readFileAlloc(io, "duel/duels.zon", a, .limited(duel.s2.max_bytes));
    defer a.free(raw);
    const canonical = try p.encode(a);
    defer a.free(canonical);
    try std.testing.expectEqualSlices(u8, raw, canonical);
    try std.testing.expectEqualStrings(duel.s2.retail_content, p.content_sha256);
    for (p.programs, 0..) |row, i| {
        const r = row.rules;
        try std.testing.expectEqual(i, r.selector);
        try std.testing.expect(p.program(r.selector) != null);
        try std.testing.expectEqual(@as(u8, 1), r.material.player.native_id);
        try std.testing.expect(r.material.opponent_policy != null);
        try std.testing.expectEqual(i == 6, r.previously_loaded);
        try std.testing.expectEqual(i == 6, r.material_owner == .embedded_in_resident_program);
        try std.testing.expectEqual(i != 6, r.data_file != null and row.material_sha256 != null);
    }
    try std.testing.expectEqual(@as(u16, 50), p.program(0).?.rules.round_end.extra.dealt_damage_at_least);
    try std.testing.expectEqual(@as(u8, 3), p.program(4).?.rules.round_end.extra.hero_below_tenths_or_marked_defend.completed_round);
    try std.testing.expectEqual(@as(u8, 3), p.program(6).?.rules.round_end.extra.hero_below_tenths);
    try std.testing.expect(p.program(1).?.rules.round_end.extra == .none and p.program(7) == null);
    try std.testing.expectError(error.WrongDuelPackageKind, duel.loadPrograms(a, raw, .s1));
}

test "duel campaign package: clean war-only legacy and selected preview stay unbound; S1 keeps three duels" {
    inline for (.{
        .{ "SUIKODEN_TEST_S2_DUEL_LEGACY", true, true },
        .{ "SUIKODEN_TEST_S2_DUEL_PREVIEW", true, false },
        .{ "SUIKODEN_TEST_S1_DUEL_CAMPAIGN", false, false },
    }) |case| {
        var dir = try input(case[0]);
        defer dir.close(io);
        var bundle = try load(dir);
        defer bundle.deinit();
        try std.testing.expectEqual(case[1], bundle.data.isSuikoden2());
        try std.testing.expectEqual(case[2], bundle.s2_retail_start_origin and bundle.s2_war_plans != null);
        try std.testing.expect(bundle.s2_duel_programs == null);
        const raw = try dir.readFileAlloc(io, "duel/duels.zon", a, .limited(duel.s2.max_bytes));
        defer a.free(raw);
        if (case[1]) {
            try std.testing.expectEqualStrings(".{}\n", raw);
        } else {
            const original = try duel.load(a, raw);
            defer original.deinit();
            const paired = try duel.loadPrograms(a, raw, .s1);
            defer paired.deinit();
            try std.testing.expect(paired == .s1 and paired.s1.value.duels.len == 3);
            try std.testing.expectEqualDeep(original.value, paired.s1.value);
        }
    }
}

test "duel campaign package: claims are independent, reject crossed records, never adopt stray files" {
    var source = try input("SUIKODEN_TEST_S2_DUEL_CAMPAIGN");
    defer source.close(io);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var it = source.iterate();
    while (try it.next(io)) |e| {
        if (std.mem.eql(u8, e.name, "duel") or std.mem.eql(u8, e.name, "s2_provenance.zon") or std.mem.eql(u8, e.name, "disc-source.zon")) continue;
        const file = try source.realPathFileAlloc(io, e.name, a);
        defer a.free(file);
        try tmp.dir.symLink(io, file, e.name, .{ .is_directory = e.kind == .directory });
    }
    var sub = try tmp.dir.createDirPathOpen(io, "duel", .{});
    defer sub.close(io);
    const raw = try source.readFileAlloc(io, "duel/duels.zon", a, .limited(duel.s2.max_bytes));
    defer a.free(raw);
    const disc = try source.readFileAlloc(io, "disc-source.zon", a, .limited(4096));
    defer a.free(disc);
    try tmp.dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = disc });
    const both = try source.readFileAlloc(io, "s2_provenance.zon", a, .limited(32 * 1024));
    defer a.free(both);
    const just_war = try std.mem.replaceOwned(u8, a, both, "duel_programs_sha256", "unclaimed_duel");
    defer a.free(just_war);
    const just_duel = try std.mem.replaceOwned(u8, a, both, "war_deployment_sha256", "unclaimed_war");
    defer a.free(just_duel);
    const neither = try std.mem.replaceOwned(u8, a, just_duel, "duel_programs_sha256", "unclaimed_duel");
    defer a.free(neither);

    // Changing only the optional claims, not Journey/seed identity, tests
    // old package interoperability and independent ownership of both arms.
    try sub.writeFile(io, .{ .sub_path = "duels.zon", .data = raw });
    inline for (.{ .{ neither, false, false }, .{ just_war, true, false }, .{ just_duel, false, true }, .{ both, true, true } }) |case| {
        try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = case[0] });
        var bundle = try load(tmp.dir);
        defer bundle.deinit();
        try std.testing.expect(bundle.s2_retail_start_origin);
        try std.testing.expectEqual(case[1], bundle.s2_war_plans != null);
        try std.testing.expectEqual(case[2], bundle.s2_duel_programs != null);
    }
    const preview = try std.mem.replaceOwned(u8, a, both, ".retail_new_game", ".selected_area_preview");
    defer a.free(preview);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = preview });
    {
        var bundle = try load(tmp.dir);
        defer bundle.deinit();
        try std.testing.expect(!bundle.s2_retail_start_origin and bundle.s2_war_plans == null and bundle.s2_duel_programs == null);
    }

    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = just_duel });
    try sub.deleteFile(io, "duels.zon");
    try reject(tmp.dir, error.FileNotFound, "duel/duels.zon");
    try sub.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
    try reject(tmp.dir, error.MissingDuelPackageSchema, "duel/duels.zon");
    try sub.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{.schema=\"suikoden.duel-rules.v1\"}" });
    try reject(tmp.dir, error.WrongDuelPackageKind, "duel/duels.zon");
    var original = try load(source);
    defer original.deinit();
    var forged = original.s2_duel_programs.?.*;
    forged.programs[2].rules.material.opponent.initial_hp = 500; // genuine maximum, not its original initial 135
    const zon = @import("zon_load");
    const wrong = try zon.stringifyAllocOptions(a, forged, .{ .emit_default_optional_fields = false, .whitespace = true });
    defer a.free(wrong);
    try sub.writeFile(io, .{ .sub_path = "duels.zon", .data = wrong });
    try reject(tmp.dir, error.DuelPackageMismatch, "duel/duels.zon");
    try sub.writeFile(io, .{ .sub_path = "duels.zon", .data = raw });
    const i = std.mem.indexOf(u8, just_duel, duel.s2.retail_content) orelse return error.MissingBodyDigest;
    just_duel[i] ^= 1;
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = just_duel });
    try reject(tmp.dir, error.S2DuelProvenanceMismatch, "s2_provenance.zon");
    just_duel[i] ^= 1;
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = just_duel });
    const index = std.mem.indexOf(u8, disc, original.s2_duel_programs.?.executable_sha256) orelse return error.MissingDiscDigest;
    disc[index] ^= 1;
    try tmp.dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = disc });
    try reject(tmp.dir, error.S2DuelDiscSourceMismatch, "disc-source.zon");
}
