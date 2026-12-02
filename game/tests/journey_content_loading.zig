const std = @import("std");
const battle_fixtures = @import("battle_fixtures.zig");
const content = @import("journey_content");
const journey = @import("journey");
const battle = @import("battle");
const field = @import("field");
const zon = @import("zon_load");
const pause = @import("pause_menu");
const support = @import("journey_content_fixtures.zig");
const field_events_path = support.field_events_path;
const fixtures = support.fixtures;

test "movie manifest checks the opening video and its soundtrack" {
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try temp.dir.createDir(io, "video", .default_dir);
    const hash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"; // "abc"
    var manifest: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer manifest.deinit();
    try manifest.writer.writeAll(".{ .schema = \"suikoden-movies/1\", .movies = .{");
    inline for (pause.title.movie_specs) |spec| {
        const video = "video/" ++ spec.id ++ ".sjv";
        const audio = "video/" ++ spec.id ++ ".wav";
        try temp.dir.writeFile(io, .{ .sub_path = video, .data = "abc" });
        try temp.dir.writeFile(io, .{ .sub_path = audio, .data = "abc" });
        try manifest.writer.writeAll(".{ .id = ." ++ spec.id ++ ", .video_path = \"" ++ video ++ "\", .video_sha256 = \"" ++ hash ++ "\", .audio_path = \"" ++ audio ++ "\", .audio_sha256 = \"" ++ hash ++ "\" },");
    }
    try manifest.writer.writeAll("} }");
    try temp.dir.writeFile(io, .{ .sub_path = "video/movies.zon", .data = manifest.written() });
    var diagnostic: content.Diagnostic = .{};
    try content.checkMovies(std.testing.allocator, io, temp.dir, &diagnostic);
    try temp.dir.writeFile(io, .{ .sub_path = "video/opening.wav", .data = "xyz" });
    try std.testing.expectError(error.MovieHashMismatch, content.checkMovies(std.testing.allocator, io, temp.dir, &diagnostic));
    try std.testing.expectEqualStrings("video/opening.wav", diagnostic.path);
    try temp.dir.deleteFile(io, "video/opening.sjv");
    try std.testing.expectError(error.FileNotFound, content.checkMovies(std.testing.allocator, io, temp.dir, &diagnostic));
    try std.testing.expectEqualStrings("video/opening.sjv", diagnostic.path);
}

test "journey bundle keeps borrowed content and retained allocator valid after moving owner" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    var diagnostic: content.Diagnostic = .{};
    try temp.dir.writeFile(io, .{ .sub_path = "battle/spells.json", .data = @embedFile("fixtures/spell_scene_library.json") });
    try temp.dir.writeFile(io, .{ .sub_path = "battle/unites.json", .data = @embedFile("fixtures/journey_unites_actor_library.json") });
    var first = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
    const allocator = first.allocator();
    var moved = first;
    first = undefined;
    defer moved.deinit();
    const bytes = try allocator.dupe(u8, "retained allocator after move");
    defer allocator.free(bytes);
    try std.testing.expectEqualStrings("retained allocator after move", bytes);
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try journey.State.init(moved.package, moved.data, moved.combat, moved.items, moved.inn, &members, .episode);
    state.bind();
    try state.combat.content.validate();
    try state.data.validate(state.package, state.combat.content);
    _ = try journey.Snapshot.capture(state);
    var boot = @import("journey_boot").Boot{
        .allocator = std.testing.allocator,
        .path = @constCast(""),
        .save_path = null,
        .bundle = moved,
        .party = null,
        .members = &members,
        .state = undefined,
    };
    var fresh = try boot.newFixtureState(.episode);
    try std.testing.expect(moved.battle_host != null);
    try std.testing.expect(fresh.combat.integrationHost() == moved.battle_host);
    try std.testing.expect(fresh.combat.spell_scenes == moved.spell_scenes);
    try std.testing.expect(fresh.combat.spell_scenes.?.indexOf("spell_1") != null);
    const snapshot = try journey.Snapshot.capture(fresh);
    try std.testing.expectEqual(try moved.spell_scenes.?.digest(), snapshot.spell_scene_hash.?);
    try std.testing.expectEqualStrings("suikoden-journey-save/43", snapshot.schema);
    try snapshot.apply(&fresh);
    try journey.save(io, std.testing.allocator, temp.dir, fresh);
    const saved = try temp.dir.readFileAlloc(io, journey.filename, std.testing.allocator, .limited(256 * 1024));
    defer std.testing.allocator.free(saved);
    const decoded = try journey.decodeSnapshot(std.testing.allocator, saved, fresh);
    defer decoded.deinit();
    try decoded.value.apply(&fresh);
    try std.testing.expect(fresh.combat.spell_scenes == moved.spell_scenes);
    var wrong = snapshot;
    wrong.spell_scene_hash.?[0] ^= 1;
    try std.testing.expectError(error.SpellSceneContentMismatch, wrong.apply(&fresh));
    var other_scenes = moved.spell_scenes.?.*;
    other_scenes.atlas = "alternate-spells.png";
    fresh.combat.spell_scenes = &other_scenes;
    try std.testing.expectError(error.SpellSceneContentMismatch, snapshot.apply(&fresh));
    fresh.combat.spell_scenes = null;
    try std.testing.expectError(error.SpellSceneContentMismatch, snapshot.apply(&fresh));
    try std.testing.expectError(error.SpellSceneContentMismatch, journey.save(io, std.testing.allocator, temp.dir, fresh));
    const retained = try temp.dir.readFileAlloc(io, journey.filename, std.testing.allocator, .limited(256 * 1024));
    defer std.testing.allocator.free(retained);
    try std.testing.expectEqualStrings(saved, retained);
    fresh.combat.spell_scenes = moved.spell_scenes;
    try snapshot.validate(fresh);
    try std.testing.expect(fresh.combat.integrationHost() == moved.battle_host);
    try std.testing.expect(diagnostic.cause == null);
}

test "journey bundle preserves filename and original read and parse errors" {
    var missing = std.testing.tmpDir(.{});
    defer missing.cleanup();
    const io = std.testing.io;
    var diagnostic: content.Diagnostic = .{};
    try std.testing.expectError(error.FileNotFound, content.Bundle.load(std.testing.allocator, io, missing.dir, &diagnostic));
    try std.testing.expectEqualStrings("room.json", diagnostic.path);
    try std.testing.expectEqual(error.FileNotFound, diagnostic.cause.?);
    try missing.dir.writeFile(io, .{ .sub_path = "room.json", .data = @embedFile("fixtures/journey_room.json") });
    try missing.dir.createDir(io, "battle", .default_dir);
    try std.testing.expectError(error.FileNotFound, content.Bundle.load(std.testing.allocator, io, missing.dir, &diagnostic));
    try std.testing.expectEqualStrings("battle/trial.json", diagnostic.path);
    try missing.dir.writeFile(io, .{ .sub_path = "battle/trial.json", .data = @embedFile("fixtures/journey_battle.json") });
    try std.testing.expectError(error.FileNotFound, content.Bundle.load(std.testing.allocator, io, missing.dir, &diagnostic));
    try std.testing.expectEqualStrings("journey.json", diagnostic.path);
    try missing.dir.writeFile(io, .{ .sub_path = "journey.json", .data = "{}" });
    try std.testing.expectError(error.MissingField, content.Bundle.load(std.testing.allocator, io, missing.dir, &diagnostic));
    try std.testing.expectEqualStrings("journey.json", diagnostic.path);
    try std.testing.expectEqual(error.MissingField, diagnostic.cause.?);
}

test "native journey loader neither falls back to JSON nor accepts JSON named ZON" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var dir = std.testing.tmpDir(.{});
    defer dir.cleanup();
    var diagnostic: content.Diagnostic = .{};
    const json = @embedFile("fixtures/journey_room.json");
    try dir.dir.writeFile(io, .{ .sub_path = "room.json", .data = json });
    try std.testing.expectError(error.FileNotFound, content.Bundle.loadNative(a, io, dir.dir, &diagnostic));
    try std.testing.expectEqualStrings("room.zon", diagnostic.path);
    try dir.dir.writeFile(io, .{ .sub_path = "room.zon", .data = json });
    try std.testing.expectError(error.ParseZon, content.Bundle.loadNative(a, io, dir.dir, &diagnostic));
    try std.testing.expectEqualStrings("room.zon", diagnostic.path);
}

test "native journey checks the battle reference and reports the packaged filename" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try temp.dir.createDir(io, "battle", .default_dir);
    inline for (.{
        .{ field.Package, "room.zon", @embedFile("fixtures/journey_room.json") },
        .{ battle.Content, "battle/trial.zon", @embedFile("fixtures/journey_battle.json") },
    }) |fixture| {
        const value = try std.json.parseFromSliceLeaky(fixture[0], a, fixture[2], .{});
        try temp.dir.writeFile(io, .{ .sub_path = fixture[1], .data = try zon.stringifyAlloc(a, value) });
    }
    var data = try std.json.parseFromSliceLeaky(journey.Data, a, @embedFile("fixtures/journey.json"), .{});
    try temp.dir.writeFile(io, .{ .sub_path = "journey.zon", .data = try zon.stringifyAlloc(a, data) });
    var diagnostic: content.Diagnostic = .{};
    try std.testing.expectError(error.InvalidJourney, content.Bundle.loadNative(a, io, temp.dir, &diagnostic));
    try std.testing.expectEqualStrings("journey.zon", diagnostic.path);

    data.battle = "battle/trial.zon";
    try temp.dir.writeFile(io, .{ .sub_path = "journey.zon", .data = try zon.stringifyAlloc(a, data) });
    try temp.dir.writeFile(io, .{ .sub_path = "battle/field_events.zon", .data = "{}" });
    try std.testing.expectError(error.ParseZon, content.Bundle.loadNative(a, io, temp.dir, &diagnostic));
    try std.testing.expectEqualStrings("battle/field_events.zon", diagnostic.path);
}

test "journey content check finds missing knockout bindings for encounter targets" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    var diagnostic: content.Diagnostic = .{};
    var bundle = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
    defer bundle.deinit();
    try std.testing.expect(!bundle.missingStrikeKnockout("bonbon"));

    const combat = try battle.load(std.testing.allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer combat.deinit();
    const actors = try battle.actor_host.loadBundle(std.testing.allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer actors.deinit();
    const scenes = try battle_fixtures.loadSpellScenesAlloc(std.testing.allocator);
    defer scenes.deinit();
    bundle.combat = combat.value;
    bundle.unite_actors = &actors.value;
    try std.testing.expect(bundle.missingStrikeKnockout("bonbon"));
    bundle.spell_scenes = &scenes.value;
    try std.testing.expect(!bundle.missingStrikeKnockout("bonbon"));
    try std.testing.expect(!bundle.missingStrikeKnockout("not_in_an_encounter"));
    for ([_][]const u8{ "creeper", "shadow_man", "mirage_f", "mirage_h" }) |enemy| {
        try std.testing.expect(bundle.missingStrikeKnockout(enemy));
    }

    var incomplete = scenes.value;
    var pose = incomplete.reactionPose("bonbon").?;
    pose.knockout = null;
    incomplete.hurt_poses = &.{pose};
    bundle.spell_scenes = &incomplete;
    try std.testing.expect(bundle.missingStrikeKnockout("bonbon"));
}

test "journey bundle preserves per-file limits and original validation errors" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    var diagnostic: content.Diagnostic = .{};
    const cases = .{
        .{ "room.json", field.Package.max_file_size, @embedFile("fixtures/journey_room.json"), error.UnsupportedSchema },
        .{ "battle/trial.json", battle.Content.max_file_size, @embedFile("fixtures/journey_battle.json"), error.UnsupportedBattleSchema },
        .{ "journey.json", journey.Data.max_file_size, @embedFile("fixtures/journey.json"), error.InvalidJourney },
    };
    inline for (cases) |case| {
        {
            const file = try temp.dir.createFile(io, case[0], .{});
            defer file.close(io);
            try file.setLength(io, case[1] + 1);
        }
        try std.testing.expectError(error.StreamTooLong, content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic));
        try std.testing.expectEqualStrings(case[0], diagnostic.path);
        try std.testing.expectEqual(error.StreamTooLong, diagnostic.cause.?);
        const document = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, case[2], .{});
        defer document.deinit();
        document.value.object.getPtr("schema").?.* = .{ .string = "unsupported" };
        const invalid = try std.json.Stringify.valueAlloc(std.testing.allocator, document.value, .{});
        defer std.testing.allocator.free(invalid);
        try temp.dir.writeFile(io, .{ .sub_path = case[0], .data = invalid });
        try std.testing.expectError(case[3], content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic));
        try std.testing.expectEqualStrings(case[0], diagnostic.path);
        try std.testing.expectEqual(case[3], diagnostic.cause.?);
        try temp.dir.writeFile(io, .{ .sub_path = case[0], .data = case[2] });
    }
    const item_bytes: [256 * 1024 + 1]u8 = @splat(' ');
    try std.testing.expectError(error.ItemDataTooLarge, @import("field").items.load(std.testing.allocator, &item_bytes));
}

test "canonical Journey format requires spells, actors and field events" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    try temp.dir.writeFile(io, .{
        .sub_path = "journey.json",
        .data =
        \\{"schema":"suikoden-journey/3","title":"Test",
        \\ "battle":"battle/trial.json","encounters":[],"treasures":[]}
        ,
    });
    var diagnostic: content.Diagnostic = .{};
    const resources = .{
        .{ "battle/spells.json", @embedFile("fixtures/spell_scene_library.json") },
        .{ "battle/unites.json", @embedFile("fixtures/journey_unites_actor_library.json") },
        .{ field_events_path, "" },
    };
    inline for (resources) |resource| {
        try std.testing.expectError(error.FileNotFound, content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic));
        try std.testing.expectEqualStrings(resource[0], diagnostic.path);
        try std.testing.expectEqual(error.FileNotFound, diagnostic.cause.?);
        if (resource[1].len != 0) try temp.dir.writeFile(io, .{ .sub_path = resource[0], .data = resource[1] });
    }

    const scenes = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, resources[0][1], .{});
    defer scenes.deinit();
    _ = scenes.value.object.getPtr("spells").?.array.orderedRemove(0);
    const bytes = try std.json.Stringify.valueAlloc(std.testing.allocator, scenes.value, .{});
    defer std.testing.allocator.free(bytes);
    try temp.dir.writeFile(io, .{ .sub_path = "battle/spells.json", .data = bytes });
    try std.testing.expectError(error.MissingSpellProgram, content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic));
    try std.testing.expectEqualStrings("battle/spells.json", diagnostic.path);
}

test "canonical package loads through the runtime bundle loader" {
    const io = std.testing.io;
    var directory = std.Io.Dir.cwd().openDir(io, "../kit/work/build/canonical", .{}) catch |err| switch (err) {
        error.FileNotFound => return error.SkipZigTest,
        else => return err,
    };
    defer directory.close(io);
    var diagnostic: content.Diagnostic = .{};
    var bundle = try content.Bundle.loadNative(std.testing.allocator, io, directory, &diagnostic);
    defer bundle.deinit();
    try std.testing.expectEqualStrings("vaa_room_2", bundle.package.start_room);
    try std.testing.expect(bundle.package.rooms.len >= 78);
    try std.testing.expect(bundle.data.field_encounters.?.forRoom("world_a") != null);
}

test "party content distinguishes missing and malformed files" {
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    var diagnostic: @import("party_content").Diagnostic = .{};
    try std.testing.expect((try @import("party_content").load(std.testing.allocator, io, temp.dir, false, &diagnostic)) == null);
    try std.testing.expectError(error.MissingPartyCatalogue, @import("party_content").load(std.testing.allocator, io, temp.dir, true, &diagnostic));
    try std.testing.expectEqualStrings("party/catalogue.zon", diagnostic.path);
    try temp.dir.createDir(io, "party", .default_dir);
    try temp.dir.writeFile(io, .{ .sub_path = "party/catalogue.zon", .data = ".{ .schema = \"unknown\", .characters = .{} }" });
    try std.testing.expectError(error.MissingPartyBindings, @import("party_content").load(std.testing.allocator, io, temp.dir, true, &diagnostic));
    try std.testing.expectEqualStrings("party/ownership_bindings.zon", diagnostic.path);
    try temp.dir.writeFile(io, .{ .sub_path = "party/ownership_bindings.zon", .data = ".{}" });
    try std.testing.expectError(error.InvalidCatalogue, @import("party_content").load(std.testing.allocator, io, temp.dir, false, &diagnostic));
    try std.testing.expectEqualStrings("party/catalogue.zon", diagnostic.path);
}

test "ZON nested string slices survive parsing and copying" {
    const Nested = struct {
        groups: []const struct { names: []const []const u8 },
    };
    const source_text = ".{ .groups = .{ .{ .names = .{ \"alpha\", \"beta\" } }, .{ .names = .{ \"gamma\" } } } }";
    const source = try std.testing.allocator.dupeSentinel(u8, source_text, 0);
    defer std.testing.allocator.free(source);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const value = try std.zon.parse.fromSlice(Nested, .{
        .gpa = std.testing.allocator,
        .arena = arena.allocator(),
        .source = source,
        .diagnostics = &diagnostics,
    });
    try std.testing.expectEqual(@as(usize, 2), value.groups.len);
    try std.testing.expectEqualStrings("alpha", value.groups[0].names[0]);
    try std.testing.expectEqualStrings("gamma", value.groups[1].names[0]);
}

test "malformed optional spell library fails with its filename" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    try temp.dir.writeFile(io, .{ .sub_path = "battle/spells.json", .data = "{}" });
    var diagnostic: content.Diagnostic = .{};
    try std.testing.expectError(error.MissingField, content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic));
    try std.testing.expectEqualStrings("battle/spells.json", diagnostic.path);
}

test "journey bundle reports malformed Unite content at its source filename" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    try temp.dir.writeFile(io, .{ .sub_path = "battle/unites.json", .data = "{}" });
    var diagnostic: content.Diagnostic = .{};
    try std.testing.expectError(error.MissingField, content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic));
    try std.testing.expectEqualStrings("battle/unites.json", diagnostic.path);
}
