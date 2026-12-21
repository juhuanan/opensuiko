//! Assemble the deployment arm of war/scenarios.zon. The existing S1 packet
//! is not a template for S2. This does not launch an event or supply mutable
//! formation data, a turn controller, or RNG.
const std = @import("std");
const model = @import("s2_war_plan");
const catalog = @import("compiler_shared").catalog;
const routes = @import("s2_battle_routes.zig");
const deploy = @import("s2_war_deployment.zig");
const release = @import("s2_release.zig");

fn sameExtent(a: catalog.CatalogEntry, b: catalog.CatalogEntry) bool {
    return !a.dir and !b.dir and a.lba == b.lba and a.size == b.size and std.mem.eql(u8, a.path, b.path);
}

pub const Builder = struct {
    executable_sha256: model.Hash,
    programs: [16]catalog.CatalogEntry,
    records: [16]?model.Scenario = @splat(null),

    pub fn init(executable: []const u8, catalog_entries: []const catalog.CatalogEntry) !Builder {
        return initForProfile(&release.north_america_1_0_profile, executable, catalog_entries);
    }

    pub fn initForProfile(profile: *const release.Profile, executable: []const u8, catalog_entries: []const catalog.CatalogEntry) !Builder {
        if (executable.len != profile.boot_size) return error.UnrecognizedS2WarExecutable;
        const hash = catalog.sha256Hex(executable);
        if (!std.mem.eql(u8, &hash, profile.boot_sha256)) return error.UnrecognizedS2WarExecutable;
        const files = try routes.warProgramsAt(executable, profile.war_table_ram, catalog_entries);
        if (!sameExtent(files[0], files[16])) return error.WrongS2WarAlias;
        var b = Builder{ .executable_sha256 = hash, .programs = files[1..17].* };
        for (&b.programs, 1..) |*file, i| {
            const path = model.programPath(@intCast(i)).?;
            if (!std.mem.eql(u8, path, file.path)) return error.WrongS2WarProgram;
            file.path = path;
        }
        return b;
    }

    /// Source extents can be supplied in any traversal order; selector 0 is
    /// only a duplicate native read-table entry, never an authored record.
    pub fn add(b: *Builder, selector: u8, file: catalog.CatalogEntry, data: []const u8) !void {
        return b.addWithMode(selector, file, data, false);
    }

    pub fn addWithMode(b: *Builder, selector: u8, file: catalog.CatalogEntry, data: []const u8, regional: bool) !void {
        const path = model.programPath(selector) orelse return error.InvalidS2WarSelector;
        const i = selector - 1;
        if (b.records[i] != null) return error.DuplicateS2WarProgram;
        if (!sameExtent(file, b.programs[i]) or file.size != data.len) return error.WrongS2WarProgram;
        b.records[i] = .{
            .selector = selector,
            .program_path = path,
            .source = .{ .lba = @intCast(file.lba), .byte_length = @intCast(file.size), .sha256 = catalog.sha256Hex(data) },
            .plan = if (regional) try deploy.inspectRegional(data) else try deploy.inspect(data),
        };
    }

    pub fn finish(b: *const Builder) !model.Packet {
        var records: [16]model.Scenario = undefined;
        for (&records, b.records) |*dst, src| dst.* = src orelse return error.MissingS2WarProgram;
        return model.Packet.fromVerifiedPrograms(b.executable_sha256, records);
    }

    pub fn finishRegional(b: *const Builder) !model.Packet {
        var records: [16]model.Scenario = undefined;
        for (&records, b.records) |*dst, src| dst.* = src orelse return error.MissingS2WarProgram;
        return model.Packet.fromVerifiedProgramsRegional(b.executable_sha256, records);
    }
};

/// Write only the existing campaign war/scenarios.zon; the caller records
/// the returned semantic digest in its normal package provenance. A selected
/// area preview has no campaign war binding and never reads the WAR banks.
pub fn writeCampaign(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *@import("compiler_shared").disc.Image,
    executable: []const u8,
    entries: []const catalog.CatalogEntry,
    war_dir: std.Io.Dir,
    retail_start: bool,
) !?model.Hash {
    return writeCampaignForProfile(io, gpa, image, &release.north_america_1_0_profile, executable, entries, war_dir, retail_start);
}

pub fn writeCampaignForProfile(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *@import("compiler_shared").disc.Image,
    profile: *const release.Profile,
    executable: []const u8,
    entries: []const catalog.CatalogEntry,
    war_dir: std.Io.Dir,
    retail_start: bool,
) !?model.Hash {
    if (!retail_start) {
        try war_dir.writeFile(io, .{ .sub_path = "scenarios.zon", .data = ".{}\n" });
        return null;
    }
    var b = try Builder.initForProfile(profile, executable, entries);
    for (b.programs, 1..) |file, selector| {
        const raw = try image.extract(io, gpa, file.lba, file.size);
        defer gpa.free(raw);
        if (profile.id == .north_america_1_0) {
            try b.add(@intCast(selector), file, raw);
        } else {
            b.addWithMode(@intCast(selector), file, raw, true) catch {
                try war_dir.writeFile(io, .{ .sub_path = "scenarios.zon", .data = ".{}\n" });
                return null;
            };
        }
    }
    const packet = if (profile.id == .north_america_1_0) try b.finish() else try b.finishRegional();
    if (profile.id == .north_america_1_0) {
        try packet.validate(model.north_america_v1_deployment);
    } else {
        try packet.validateRegional(packet.content_sha256);
    }
    const wire = try packet.encode(gpa);
    defer gpa.free(wire);
    try war_dir.writeFile(io, .{ .sub_path = "scenarios.zon", .data = wire });
    return packet.content_sha256;
}

fn env(key: []const u8) ![]u8 {
    return std.testing.environ.getAlloc(std.testing.allocator, key) catch |e| switch (e) {
        error.EnvironmentVariableMissing => error.SkipZigTest,
        else => e,
    };
}

test "war schema stays unambiguous before a verified scenario artifact is available" {
    const war = @import("war");
    const a = std.testing.allocator;
    try std.testing.expectError(error.MissingWarScenarioSchema, war.loadScenarios(a, ".{}\n", null));
    try std.testing.expectError(error.UnexpectedWarScenarioSchema, war.loadScenarios(a, ".{.schema=\"elsewhere/1\"}", null));
    try std.testing.expectError(error.MissingS2WarFingerprint, war.loadScenarios(a, ".{.schema=\"suikoden2-war-deployment/1\"}", null));
    const no_match: model.Hash = @splat('0');
    try std.testing.expectError(error.UnexpectedWarScenarioSchema, war.loadScenarios(a, ".{.schema=\"suikoden-war-rules/4\"}", no_match));
    try std.testing.expect(model.programPath(0) == null and model.programPath(17) == null);
}

test "the existing S1 war scenarios still decode through the S1 arm only" {
    const war = @import("war");
    const a = std.testing.allocator;
    const path = try env("SUIKODEN_TEST_S1_WAR_RULES");
    defer a.free(path);
    const source = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, a, .limited(war.max_json_bytes));
    defer a.free(source);
    const original = try war.load(a, source);
    defer original.deinit();
    const dispatch = try war.loadScenarios(a, source, null);
    defer dispatch.deinit();
    try std.testing.expect(dispatch == .s1);
    try std.testing.expectEqual(@as(usize, 9), dispatch.s1.value.scenarios.len);
    try std.testing.expectEqual(@as(usize, 108), dispatch.s1.value.leader_contract.leaders.len);
    try std.testing.expectEqualDeep(original.value, dispatch.s1.value);
    try std.testing.expectError(error.UnexpectedWarScenarioSchema, war.loadScenarios(a, source, @splat('0')));
}

test "sixteen original S2 programs round-trip and reject aliases, missing inputs and self-resealed plans" {
    const war = @import("war");
    const a = std.testing.allocator;
    const io = std.testing.io;
    const path = try env("SUIKODEN_TEST_S2_WAR_DIR");
    defer a.free(path);
    const exe_path = try env("SUIKODEN_TEST_S2_SLUS");
    defer a.free(exe_path);
    var dir = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer dir.close(io);
    const exe = try std.Io.Dir.cwd().readFileAlloc(io, exe_path, a, .limited(1024 * 1024));
    defer a.free(exe);
    // Independently enumerated raw ISO directory records, not values from
    // the executable table under test. No reader relies on file ordering.
    const lba = [_]u32{ 122250, 122590, 122932, 123284, 123624, 123978, 124323, 124671, 125019, 125363, 125704, 126048, 126393, 126746, 127091, 127430 };
    const size = [_]u32{ 695865, 699297, 719665, 694401, 723153, 706361, 711313, 711041, 703257, 696993, 703209, 705273, 722409, 704969, 692449, 705289 };
    var entries: [17]catalog.CatalogEntry = undefined;
    for (lba, size, 1..) |block, length, n| entries[16 - n] = .{
        .path = model.programPath(@intCast(n)).?,
        .lba = block,
        .size = length,
    };
    entries[16] = entries[0];
    try std.testing.expectError(error.AmbiguousSpecialBattleFile, Builder.init(exe, &entries));
    const duplicate = entries[0]; // selector 16: also original table's index 0
    entries[0].lba += 1;
    try std.testing.expectError(error.MissingSpecialBattleFile, Builder.init(exe, entries[0..16]));
    entries[0] = duplicate;
    entries[0].path = model.programPath(1).?; // same physical row, wrong name
    try std.testing.expectError(error.WrongS2WarProgram, Builder.init(exe, entries[0..16]));
    entries[0] = duplicate;
    exe[exe.len - 1] ^= 1;
    try std.testing.expectError(error.UnrecognizedS2WarExecutable, Builder.init(exe, entries[0..16]));
    exe[exe.len - 1] ^= 1;

    var b = try Builder.init(exe, entries[0..16]);
    try std.testing.expectError(error.MissingS2WarProgram, b.finish());
    var changed = b;
    for (entries[0..16], 0..) |file, j| {
        const selector: u8 = @intCast(16 - j);
        const name = std.fs.path.basename(file.path);
        const raw = try dir.readFileAlloc(io, name, a, .limited(1024 * 1024));
        defer a.free(raw);
        if (selector == 16) {
            try std.testing.expectError(error.InvalidS2WarSelector, b.add(0, file, raw));
            try std.testing.expectError(error.InvalidS2WarSelector, b.add(17, file, raw));
            try std.testing.expectError(error.WrongS2WarProgram, b.add(15, file, raw));
            try std.testing.expectError(error.WrongS2WarProgram, b.add(16, file, raw[0 .. raw.len - 1]));
        }
        try b.add(selector, file, raw);
        if (selector == 16) {
            try std.testing.expectError(error.DuplicateS2WarProgram, b.add(selector, file, raw));
            // Outside the verified deployment routine. Same descriptor,
            // valid instructions and size; full physical SHA must still differ.
            raw[raw.len - 1] ^= 1;
        }
        try changed.add(selector, file, raw);
    }
    const packet = try b.finish();
    try std.testing.expectError(error.UnrecognizedS2WarSource, changed.finish());
    const encoded = try packet.encode(a);
    defer a.free(encoded);
    const decoded = try war.loadScenarios(a, encoded, packet.content_sha256);
    defer decoded.deinit();
    try std.testing.expect(decoded == .s2);
    try std.testing.expectEqualDeep(packet, decoded.s2.value);
    try std.testing.expect(decoded.s2.value.scenario(0) == null and decoded.s2.value.scenario(17) == null);
    const recoded = try decoded.s2.value.encode(a);
    defer a.free(recoded);
    try std.testing.expectEqualSlices(u8, encoded, recoded);
    try std.testing.expectError(error.S2WarContentMismatch, war.loadScenarios(a, encoded, @splat('0')));
    try std.testing.expectError(error.MissingS2WarFingerprint, war.loadScenarios(a, encoded, null));
    const marks: [128]u8 = @splat(4);
    const story: [17]u8 = @splat(0x40);
    var assignment: model.Assignments = undefined;
    for (&assignment, 0..) |*v, j| v.* = @intCast(j / 2);
    assignment[0] = 0xff;
    for (1..17) |n| {
        const s = decoded.s2.value.scenario(@intCast(n)).?;
        const controlled: model.Inputs = .{ .status = &marks, .assignments = &assignment, .story = &story };
        const projected = s.plan.project(controlled);
        try std.testing.expect(projected == .ready);
        try std.testing.expectEqualDeep(b.records[n - 1].?.plan.project(controlled), projected);
        if (n > 5) try std.testing.expect(s.plan.project(.{ .status = &marks, .story = &story }) == .missing_saved_assignments);
    }
    // No duplicate, slot 0 alias, corrupt owner map or invalid post-write
    // can become a genuine plan even if a caller re-encodes altered records.
    var rows = packet.scenarios;
    rows[2] = rows[1];
    try std.testing.expectError(error.InvalidS2WarSelector, model.Packet.fromVerifiedPrograms(packet.executable_sha256, rows));
    rows = packet.scenarios;
    rows[0].selector = 0;
    try std.testing.expectError(error.InvalidS2WarSelector, model.Packet.fromVerifiedPrograms(packet.executable_sha256, rows));
    rows = packet.scenarios;
    rows[4].plan.character_ids[3] = rows[4].plan.character_ids[2];
    try std.testing.expect(rows[4].plan.project(.{}) == .invalid_plan);
    try std.testing.expectError(error.InvalidS2WarPlan, model.Packet.fromVerifiedPrograms(packet.executable_sha256, rows));
    rows = packet.scenarios;
    rows[7].plan.units.after_rows[0].?.side = 255;
    try std.testing.expect(rows[7].plan.project(.{}) == .invalid_plan);
    rows = packet.scenarios;
    rows[7].source.lba += 1;
    try std.testing.expectError(error.UnrecognizedS2WarSource, model.Packet.fromVerifiedPrograms(packet.executable_sha256, rows));
    rows = packet.scenarios;
    rows[4].plan.units.rows[0][0].coordinate_0 ^= 1;
    const recertified = try model.Packet.fromVerifiedPrograms(packet.executable_sha256, rows);
    const wrong = try recertified.encode(a);
    defer a.free(wrong);
    try std.testing.expectError(error.S2WarContentMismatch, war.loadScenarios(a, wrong, packet.content_sha256));
}
