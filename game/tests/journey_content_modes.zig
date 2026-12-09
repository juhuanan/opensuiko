const std = @import("std");
const content = @import("journey_content");
const journey = @import("journey");
const battle = @import("battle");
const field = @import("field");
const fixtures = @import("journey_content_fixtures.zig").fixtures;

test "duel atlas clips bind to the loaded exchange clock and reject the authored preview" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const presentation = content.duel_presentation;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try fixtures(io, temp.dir);
    try temp.dir.createDir(io, "duel", .default_dir);

    const rules = try journey.duel.load(allocator, journey.duel.content_zon);
    defer rules.deinit();
    const tile: field.Rect = .{ .x = 0, .y = 0, .w = 1, .h = 1 };
    const idle: [2]presentation.Frame = .{
        .{ .rect = tile, .ticks = 2, .x = 0, .y = 0 },
        .{ .rect = tile, .ticks = 1, .x = 1, .y = 0 },
    };
    var scenes: [3]presentation.Scene = undefined;
    var exchanges: [3][9]presentation.Exchange = undefined;
    var exchanges_frames: [3][9][2]presentation.Frame = undefined;
    var defeats: [3][2]presentation.Frame = undefined;
    for (rules.value.duels, &scenes, &exchanges, &exchanges_frames, &defeats) |match, *scene, *paired, *frames, *fall| {
        for (match.exchanges, paired, frames) |script, *pair, *poses| {
            poses.* = .{ idle[0], idle[1] };
            poses[0].ticks = 1;
            poses[1].ticks = @intCast(script.updates - 1);
            pair.* = .{ .id = script.id, .clips = .{ poses, poses } };
        }
        for (match.fighters, fall) |fighter, *pose| {
            pose.* = .{ .rect = tile, .ticks = @intCast(fighter.defeat_updates), .x = 2, .y = 0 };
        }
        scene.* = .{ .id = match.id, .backdrop = tile, .idle = .{ &idle, &idle }, .defeat = .{ fall[0..1], fall[1..2] }, .exchanges = paired };
    }
    const atlas_bytes = "atlas fixture";
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(atlas_bytes, &digest, .{});
    const hash = std.fmt.bytesToHex(digest, .lower);
    const packet: presentation.Packet = .{ .schema = "suikoden-duel-presentation/1", .atlas_sha256 = &hash, .scenes = &scenes, .art_origin = presentation.extracted_origin };
    var preview = packet;
    preview.art_origin = "authored-duel-art/1";
    try std.testing.expectError(error.AuthoredDuelPreview, preview.validate(rules.value));
    preview.art_origin = null;
    try std.testing.expectError(error.UnverifiedDuelArt, preview.validate(rules.value));
    const bytes = try @import("zon_load").stringifyExactAlloc(allocator, packet);
    defer allocator.free(bytes);
    try temp.dir.writeFile(io, .{ .sub_path = presentation.path, .data = bytes });
    try temp.dir.writeFile(io, .{ .sub_path = presentation.atlas_path, .data = "changed bytes" });
    var diagnostic: content.Diagnostic = .{};
    try std.testing.expectError(error.DuelAtlasMismatch, content.Bundle.load(allocator, io, temp.dir, &diagnostic));
    try temp.dir.writeFile(io, .{ .sub_path = presentation.atlas_path, .data = atlas_bytes });
    var loaded = try content.Bundle.load(allocator, io, temp.dir, &diagnostic);
    defer loaded.deinit();
    try loaded.duel_art.?.validateAtlas(1, 1);
    try std.testing.expectError(error.InvalidDuelAtlas, loaded.duel_art.?.validateAtlas(0, 1));
    scenes[0].gauges = .{ .{ .x = 0, .y = 0, .w = 128, .h = 32 }, .{ .x = 128, .y = 0, .w = 128, .h = 32 } };
    try packet.validateAtlas(256, 32);
    try std.testing.expectError(error.InvalidDuelAtlas, packet.validateAtlas(255, 32));

    const fighters: [2]journey.duel.FighterState = @splat(.{ .maximum_hp = 50, .hp = 50, .attack = 20, .defense = 10 });
    var state = try journey.duel.State.init(&rules.value, scenes[0].id, fighters, .{ .values = &.{ 0, 0, 0 } });
    const art = loaded.duel_art.?.scene(state.duel.id).?;
    try std.testing.expectEqual(@as(i32, 1), art.frame(state, .player, 2).x);
    try std.testing.expectEqual(@as(i32, 0), art.frame(state, .player, 3).x);
    try state.choose(.attack);
    try std.testing.expectEqual(@as(i32, 0), art.frame(state, .opponent, 100).x);
    try state.tick();
    try std.testing.expectEqual(@as(i32, 0), art.frame(state, .opponent, 100).x);
    try state.tick();
    try std.testing.expectEqual(@as(i32, 1), art.frame(state, .opponent, 100).x);

    exchanges_frames[0][0][1].ticks -= 1;
    try std.testing.expectError(error.InvalidDuelClip, packet.validate(rules.value));
}

test "journey duel mode lifecycle returns cleanly to field" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    var diagnostic: content.Diagnostic = .{};
    var loaded = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
    defer loaded.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var boot: @import("journey_boot").Boot = .{
        .allocator = std.testing.allocator,
        .path = @constCast(""),
        .save_path = null,
        .bundle = loaded,
        .party = null,
        .members = &members,
        .state = undefined,
    };
    var state = try boot.newFixtureState(.episode);
    defer state.releaseRestoredSave();

    const profiles = [2]journey.duel.FighterState{
        .{ .maximum_hp = 1000, .hp = 1000, .attack = 500, .defense = 80 },
        .{ .maximum_hp = 10, .hp = 10, .attack = 20, .defense = 10 },
    };
    const rolls = [_]u15{ 0, 0, 0, 0, 0, 0, 0, 0 };
    try state.startDuel(std.testing.allocator, "pahn_teo", profiles, .{ .values = &rolls });
    try std.testing.expectEqual(journey.Mode.duel, state.mode);
    try std.testing.expect(state.active_duel != null);
    try state.tickDuel(false, true, false);
    try state.tickDuel(true, false, false);
    try state.chooseDuelCommand(.desperate_attack);
    var ticks: usize = 0;
    while (state.mode == .duel and ticks < 2000) : (ticks += 1) {
        const confirm = if (state.active_duel) |active| active.state.phase == .finished or active.state.phase == .choosing else false;
        try state.tickDuel(false, false, confirm);
    }
    try std.testing.expectEqual(journey.Mode.field, state.mode);
    try std.testing.expect(state.active_duel == null);
}

test "journey war mode lifecycle initializes and resolves" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    const war_bytes = try std.Io.Dir.cwd().readFileAlloc(io, "assets/war/scenarios.zon", std.testing.allocator, .limited(4 * 1024 * 1024));
    defer std.testing.allocator.free(war_bytes);
    const war_packet = try journey.war.load(std.testing.allocator, war_bytes);
    defer war_packet.deinit();
    var diagnostic: content.Diagnostic = .{};
    var loaded = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
    defer loaded.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var boot: @import("journey_boot").Boot = .{
        .allocator = std.testing.allocator,
        .path = @constCast(""),
        .save_path = null,
        .bundle = loaded,
        .party = null,
        .members = &members,
        .state = undefined,
    };
    var state = try boot.newFixtureState(.episode);
    defer state.releaseRestoredSave();

    const scenario = war_packet.value.scenarios[2];
    try state.startWar(std.testing.allocator, .{ .scenario = scenario, .rng = .{ .state = 1 } });
    try std.testing.expectEqual(journey.Mode.war, state.mode);
    try std.testing.expect(state.active_war != null);
    var ticks: usize = 0;
    while (state.mode == .war and ticks < 4000) : (ticks += 1) {
        const active = &(state.active_war orelse break);
        const confirm = switch (active.session.engine.phase) {
            .scripted => if (active.session.engine.script) |script| script.phase == scenario.lifecycle.wait_phase else false,
            .result => true,
            else => false,
        };
        try state.tickWar(.{ .confirm = confirm });
    }
    try std.testing.expectEqual(journey.Mode.field, state.mode);
    try std.testing.expect(state.active_war == null);
}

test "journey startWarById resolves embedded war scenario cleanly" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    var diagnostic: content.Diagnostic = .{};
    var loaded = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
    defer loaded.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var boot: @import("journey_boot").Boot = .{
        .allocator = std.testing.allocator,
        .path = @constCast(""),
        .save_path = null,
        .bundle = loaded,
        .party = null,
        .members = &members,
        .state = undefined,
    };
    var state = try boot.newFixtureState(.episode);
    defer state.releaseRestoredSave();

    try state.startWarById(std.testing.allocator, "scarleticia_pollen", 1);
    try std.testing.expectEqual(journey.Mode.war, state.mode);
    try std.testing.expect(state.active_war != null);
    try std.testing.expectEqualStrings("scarleticia_pollen", state.active_war.?.session.engine.scenario.id);
    const wait_phase = state.active_war.?.session.engine.scenario.lifecycle.wait_phase;
    var ticks: usize = 0;
    while (state.mode == .war and ticks < 4000) : (ticks += 1) {
        const active = &(state.active_war orelse break);
        const confirm = switch (active.session.engine.phase) {
            .scripted => if (active.session.engine.script) |script| script.phase == wait_phase else false,
            .result => true,
            else => false,
        };
        try state.tickWar(.{ .confirm = confirm });
    }
    try std.testing.expectEqual(journey.Mode.field, state.mode);
    try std.testing.expect(state.active_war == null);
}

test "journey startDuelById dispatches all three canonical duels" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    var diagnostic: content.Diagnostic = .{};
    var loaded = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
    defer loaded.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var boot: @import("journey_boot").Boot = .{
        .allocator = std.testing.allocator,
        .path = @constCast(""),
        .save_path = null,
        .bundle = loaded,
        .party = null,
        .members = &members,
        .state = undefined,
    };
    var state = try boot.newFixtureState(.episode);
    defer state.releaseRestoredSave();

    const cases = .{
        .{ "shu_kwanda", 280, 280, 150, 75 },
        .{ "pahn_teo", 370, 370, 290, 150 },
        .{ "shu_teo", 360, 180, 240, 105 },
    };
    inline for (cases) |case| {
        try state.startDuelById(std.testing.allocator, case[0]);
        try std.testing.expectEqual(journey.Mode.duel, state.mode);
        try std.testing.expectEqualStrings(case[0], state.active_duel.?.state.duel.id);
        const opponent = state.active_duel.?.state.fighters[1];
        try std.testing.expectEqual(case[1], opponent.maximum_hp);
        try std.testing.expectEqual(case[2], opponent.hp);
        try std.testing.expectEqual(case[3], opponent.attack);
        try std.testing.expectEqual(case[4], opponent.defense);
        try std.testing.expectEqual(.duel, state.audioScene());
        state.deinitActiveModes();
        state.mode = .field;
    }
}

test "journey ending mode initializes and advances through epilogue cleanly" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    var diagnostic: content.Diagnostic = .{};
    var loaded = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
    defer loaded.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var boot: @import("journey_boot").Boot = .{
        .allocator = std.testing.allocator,
        .path = @constCast(""),
        .save_path = null,
        .bundle = loaded,
        .party = null,
        .members = &members,
        .state = undefined,
    };
    var state = try boot.newFixtureState(.episode);
    defer state.releaseRestoredSave();

    try state.startEnding(std.testing.allocator);
    try std.testing.expectEqual(journey.Mode.ending, state.mode);
    try std.testing.expect(state.active_ending != null);
    try std.testing.expectEqual(.ending, state.audioScene());
    const phases = state.active_ending.?.parsed.value.bounded_ending.main_ending_phases;
    for (0..phases) |_| try state.tickEnding(false, false, true);
    try std.testing.expectEqual(phases, state.active_ending.?.phase_index);
    try state.tickEnding(false, true, false);
    try std.testing.expectEqual(@as(u16, 1), state.active_ending.?.entry_cursor);
    try state.tickEnding(true, false, false);
    try std.testing.expectEqual(@as(u16, 0), state.active_ending.?.entry_cursor);
    try state.tickEnding(false, false, true);
    try std.testing.expectEqual(journey.Mode.field, state.mode);
    try std.testing.expect(state.active_ending == null);
}
