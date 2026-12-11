const std = @import("std");
const canonical = @import("canonical_fixtures.zig");
const content = @import("journey_content");
const journey = @import("journey");
const battle = @import("battle");
const field = @import("field");
const ui_font = @import("ui_font");
const support = @import("journey_content_fixtures.zig");
const opening_rooms = support.opening_rooms;
const fixtures = support.fixtures;
const writeWindowSound = support.writeWindowSound;
const writeFieldBattle = support.writeFieldBattle;
const waitForBattleMenu = support.waitForBattleMenu;

fn dialogueFont(window: *[9]ui_font.WindowPiece) ui_font.Font {
    for (window, 0..) |*piece, index| piece.* = .{ .role = @fromBackingInt(@intCast(index)), .rect = .{ .x = 0, .y = 0, .w = 12, .h = 12 } };
    return .{
        .schema = "suikoden-ui-font/1",
        .window = window,
        .glyphs = &.{
            .{ .character = "G", .rect = .{ .x = 32, .y = 0, .w = 8, .h = 12 }, .advance = 8 },
            .{ .character = "o", .rect = .{ .x = 40, .y = 0, .w = 8, .h = 12 }, .advance = 8 },
            .{ .character = "R", .rect = .{ .x = 48, .y = 0, .w = 8, .h = 12 }, .advance = 8 },
            .{ .character = "H", .rect = .{ .x = 56, .y = 0, .w = 8, .h = 12 }, .advance = 8 },
            .{ .character = "e", .rect = .{ .x = 64, .y = 0, .w = 8, .h = 12 }, .advance = 8 },
            .{ .character = "r", .rect = .{ .x = 72, .y = 0, .w = 8, .h = 12 }, .advance = 8 },
        },
    };
}

test "package field battle stages movement, shared camera, portraits, and visible dialogue before combat" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    var diagnostic: content.Diagnostic = .{};
    try writeFieldBattle(io, temp.dir, "area_a_1", .dialogue);
    try std.testing.expectError(error.MissingUiFont, content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic));
    try std.testing.expectEqualStrings("ui.zon", diagnostic.path);
    var window: [9]ui_font.WindowPiece = undefined;
    const font = dialogueFont(&window);
    var incomplete = font;
    incomplete.glyphs = font.glyphs[0..1];
    const missing_bytes = try @import("zon_load").stringifyExactAlloc(std.testing.allocator, incomplete);
    defer std.testing.allocator.free(missing_bytes);
    try temp.dir.writeFile(io, .{ .sub_path = "ui.zon", .data = missing_bytes });
    try std.testing.expectError(error.MissingOpeningGlyph, content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic));
    try std.testing.expectEqualStrings("ui.zon", diagnostic.path);
    try writeFieldBattle(io, temp.dir, "area_a_1", .motion);
    const bytes = try @import("zon_load").stringifyExactAlloc(std.testing.allocator, font);
    defer std.testing.allocator.free(bytes);
    try temp.dir.writeFile(io, .{ .sub_path = "ui.zon", .data = bytes });
    {
        var motion_bundle = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
        defer motion_bundle.deinit();
        try std.testing.expect(!motion_bundle.room_battles.?.hasPortraits());
    }
    try writeFieldBattle(io, temp.dir, "area_a_1", .portrait);
    var loaded = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
    defer loaded.deinit();
    try std.testing.expect(loaded.room_battles.?.hasPortraits());
    try loaded.room_battles.?.validatePortraitAtlas(272, 80);
    try std.testing.expectError(error.InvalidFieldPortraitAtlas, loaded.room_battles.?.validatePortraitAtlas(271, 80));
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var boot: @import("journey_boot").Boot = .{ .allocator = std.testing.allocator, .path = @constCast(""), .save_path = null, .bundle = loaded, .party = null, .members = &members, .state = undefined };
    var state = try boot.newFixtureState(.episode);
    for (0..state.package.step_ticks) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(@as(i32, 264), state.field_state.x);
    const base_camera = state.fieldCamera();
    const first_frame = state.package.player_clips[@backingInt(state.field_state.facing)].frames[1];
    const first_hero = (try state.scriptedFieldHero(base_camera)).?;
    try std.testing.expectEqual(base_camera.x + 258 - @as(f32, @floatFromInt(first_frame.anchor_x)), first_hero.x);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(base_camera.x - 1, state.fieldCamera().x);
    try std.testing.expectEqual(base_camera.y + 2, state.fieldCamera().y);
    const session = state.field_event.?.session;
    const saved_session = try session.encodeCheckpoint(std.testing.allocator);
    defer std.testing.allocator.free(saved_session);
    var restored = try @TypeOf(session.*).decodeCheckpoint(std.testing.allocator, saved_session);
    defer restored.deinit();
    try restored.value.validate(state.field_event.?.binding.*);
    try std.testing.expectEqualDeep(session.scripted_camera, restored.value.scripted_camera);
    restored.value.scripted_camera.?.pan.?.remaining = 0;
    try std.testing.expectError(error.InvalidCameraPan, restored.value.validate(state.field_event.?.binding.*));
    for (0..18) |_| {
        try std.testing.expectEqual(.closed, session.boxes[0].phase);
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expectEqual(@as(i32, 272), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 200), state.field_state.y);
    try std.testing.expectEqual(base_camera.x - 12, state.fieldCamera().x);
    try std.testing.expectEqual(base_camera.y + 24, state.fieldCamera().y);
    for (0..12) |_| {
        try std.testing.expectEqual(.closed, session.boxes[0].phase);
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expectEqual(@as(i32, 264), state.field_state.x);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(@as(?u16, 0x501), state.takeFieldSound());
    try std.testing.expectEqual(@as(?u16, null), state.takeFieldSound());
    const list = try std.testing.allocator.create(journey.field_dialogue_view.presentation.List);
    defer std.testing.allocator.destroy(list);
    try state.composeFieldBattleDialogue(loaded.ui.?, list);
    try std.testing.expectEqual(@as(usize, 4), list.length);
    try std.testing.expectEqual(.line, std.meta.activeTag(list.pieces[0]));
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{ .confirm = true });
    var drew_room_portrait = false;
    for (0..60) |_| {
        if (!drew_room_portrait and session.boxes[0].phase == .open and session.boxes[0].image == 0) {
            try state.composeFieldBattleDialogue(loaded.ui.?, list);
            try std.testing.expectEqual(@as(i32, 80), list.pieces[9].sprite.rect.x);
            drew_room_portrait = true;
        }
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expect(drew_room_portrait);
    try std.testing.expectEqual(.field, state.mode);
    try std.testing.expectEqual(@as(u8, 4), state.field_state.progress.story.scenario.?.scenario[1]);
    try state.composeFieldBattleDialogue(loaded.ui.?, list);
    try std.testing.expectEqual(window.len + 4, list.length);
    try std.testing.expectEqualStrings("Go", state.field_event.?.session.text_job.?.state.visible());
    try std.testing.expectEqual(@as(?u8, 1), session.boxes[0].image);
    try std.testing.expectEqual(@as(i32, 144), list.pieces[9].sprite.rect.x);
    try std.testing.expect(list.pieces[9].sprite.mirror);
    try std.testing.expectEqual(@as(i32, 48), list.pieces[10].sprite.rect.x);
    try std.testing.expectEqual(@as(i32, 32), list.pieces[11].sprite.rect.x);
    try std.testing.expectEqual(@as(i32, 40), list.pieces[12].sprite.rect.x);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{ .confirm = true });
    try std.testing.expectEqual(.field, state.mode);
    try std.testing.expectEqual(.open, state.field_event.?.session.boxes[0].phase);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try state.composeFieldBattleDialogue(loaded.ui.?, list);
    try std.testing.expectEqual(@as(usize, 4), list.length);
    for (0..19) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(.field, state.mode);
    for (0..16) |_| {
        if (session.scripted_camera.?.pan == null) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
        try std.testing.expectEqual(.field, state.mode);
    } else return error.ScriptedPanDidNotFinish;
    try std.testing.expectEqual(base_camera.x + 16, state.fieldCamera().x);
    try std.testing.expectEqual(base_camera.y - 4, state.fieldCamera().y);
    try std.testing.expectEqual(.up, state.field_state.facing);
    try std.testing.expectEqual(@as(u2, 1), (try state.scriptedFieldHero(state.fieldCamera())).?.variant);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(.battle, state.mode);
    try std.testing.expectEqual(@as(u8, 6), state.field_state.progress.story.scenario.?.scenario[1]);
    try state.composeFieldBattleDialogue(loaded.ui.?, list);
    try std.testing.expectEqual(@as(usize, 0), list.length);
}

test "package field battle choices wait for confirmation and select battle or field return" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    var window: [9]ui_font.WindowPiece = undefined;
    const font = dialogueFont(&window);
    const bytes = try @import("zon_load").stringifyExactAlloc(std.testing.allocator, font);
    defer std.testing.allocator.free(bytes);
    try temp.dir.writeFile(io, .{ .sub_path = "ui.zon", .data = bytes });
    const list = try std.testing.allocator.create(journey.field_dialogue_view.presentation.List);
    defer std.testing.allocator.destroy(list);
    const Outcome = enum { battle, alternate, scene, join };
    for ([_]Outcome{ .battle, .alternate, .scene, .join }) |outcome| {
        const alternate = outcome == .alternate;
        if (outcome == .battle) {
            const allocator = std.testing.allocator;
            const trial = try battle.load(allocator, try canonical.episodeBattle());
            defer trial.deinit();
            const encounters = try allocator.dupe(battle.Encounter, trial.value.encounters);
            defer allocator.free(encounters);
            encounters[0].reward_policy = .none;
            encounters[0].escape_allowed = false;
            encounters[0].scripted_finish = .{ .after_round = 1, .wait_ticks = 12 };
            const enemies = try allocator.dupe(battle.Profile, trial.value.enemies);
            defer allocator.free(enemies);
            enemies[trial.value.enemyIndex(encounters[0].enemies[0]).?].max_hp = 9999;
            var configured = trial.value;
            configured.schema = "suikoden-battle-trial/46";
            configured.encounters = encounters;
            configured.enemies = enemies;
            const encoded = try @import("zon_load").stringifyExactAlloc(allocator, configured);
            defer allocator.free(encoded);
            try temp.dir.writeFile(io, .{ .sub_path = "battle/trial.zon", .data = encoded });
        }
        if (outcome == .join) {
            const allocator = std.testing.allocator;
            const parsed = try field.load(allocator, try canonical.episodeRoom());
            defer parsed.deinit();
            const entry_count = opening_rooms.len - 1;
            const rooms = try allocator.alloc(field.Room, entry_count + parsed.value.rooms.len);
            defer allocator.free(rooms);
            @memcpy(rooms[entry_count..], parsed.value.rooms);
            const inn_index = parsed.value.roomIndex("vb6_inn").?;
            const template = parsed.value.rooms[inn_index];
            var exits: [entry_count]field.Exit = undefined;
            for (rooms[0..entry_count], &exits, 0..) |*room, *exit, index| {
                exit.* = .{ .x = 256, .y = 208, .w = 8, .h = 8, .room = opening_rooms[index + 1], .spawn_x = 248, .spawn_y = 208 };
                room.* = template;
                room.id = opening_rooms[index];
                room.npcs = &.{};
                room.events = &.{};
                room.exits = exits[index .. index + 1];
            }
            exits[0].conditions = &.{.{ .kind = .story_mask_set, .flag = .{ .id = "scenario_0001", .mask = 4 } }};
            rooms[entry_count + inn_index].exits = &.{.{
                .x = 248,
                .y = 216,
                .w = 8,
                .h = 8,
                .room = "vb6_village",
                .spawn_x = 400,
                .spawn_y = 264,
                .direction = .down,
                .arrival_facing = .up,
                .conditions = exits[0].conditions,
                .room_conditions = &.{.{ .kind = .room_mask_set, .index = 0, .mask = 2 }},
                .world_exit = true,
            }};
            var package = parsed.value;
            package.rooms = rooms;
            package.start_room = opening_rooms[0];
            const encoded = try @import("zon_load").stringifyExactAlloc(allocator, package);
            defer allocator.free(encoded);
            try temp.dir.writeFile(io, .{ .sub_path = "room.zon", .data = encoded });

            const parsed_journey = try @import("zon_load").parseFromSlice(journey.Data, allocator, try canonical.episodeJourney(), .{});
            defer parsed_journey.deinit();
            var configured = parsed_journey.value;
            configured.field_encounters = .{
                .schema = "suikoden-field-movement-encounters/3",
                .rooms = &.{.{ .room = "vb6_village", .rate = 2, .counter_threshold = 60, .candidates = &.{.{ .id = "area_a_1", .enemy_level_sum = 5 }} }},
                .suppress_when = .{ .kind = .story_mask_set, .flag = .{ .id = "scenario_0001", .mask = 4 } },
                .clear_suppression_on_world_entry = true,
            };
            const journey_bytes = try @import("zon_load").stringifyExactAlloc(allocator, configured);
            defer allocator.free(journey_bytes);
            try temp.dir.writeFile(io, .{ .sub_path = "journey.zon", .data = journey_bytes });
        }
        try writeFieldBattle(io, temp.dir, "area_a_1", switch (outcome) {
            .scene => .scene,
            .join => .join,
            .battle => .opening_battle,
            .alternate => .choice,
        });
        var diagnostic: content.Diagnostic = .{};
        if (outcome == .scene) {
            const allocator = std.testing.allocator;
            const parsed = try field.load(allocator, try canonical.episodeRoom());
            defer parsed.deinit();
            var package = parsed.value;
            const rooms = try allocator.dupe(field.Room, package.rooms);
            defer allocator.free(rooms);
            const room = &rooms[package.roomIndex("vb6_inn").?];
            var draws = [_]field.Draw{ room.draws[0], room.draws[0] };
            draws[0].room_conditions = &.{.{ .kind = .room_mask_clear, .index = 0, .mask = 4 }};
            draws[1].room_conditions = &.{.{ .kind = .room_mask_set, .index = 0, .mask = 4 }};
            draws[1].x += 8;
            room.draws = &draws;
            package.rooms = rooms;
            const encoded = try @import("zon_load").stringifyExactAlloc(allocator, package);
            defer allocator.free(encoded);
            try temp.dir.writeFile(io, .{ .sub_path = "room.zon", .data = encoded });

            const sound_path = "audio/sfx/battle_sfx.zon";
            try temp.dir.createDirPath(io, "audio/sfx");
            try temp.dir.writeFile(io, .{ .sub_path = sound_path, .data = ".{ .schema = \"suikoden-battle-sfx/1\", .sample_rate = 44100, .cues = .{} }" });
            try std.testing.expectError(error.MissingFieldSoundCue, content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic));
            try std.testing.expectEqualStrings("audio/sfx/battle_sfx.zon", diagnostic.path);
            try writeWindowSound(io, temp.dir);
        }
        var loaded = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
        defer loaded.deinit();
        if (outcome == .battle) try temp.dir.writeFile(io, .{ .sub_path = "battle/trial.zon", .data = try canonical.episodeBattle() });
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        const boot = try std.testing.allocator.create(@import("journey_boot").Boot);
        defer std.testing.allocator.destroy(boot);
        boot.* = .{ .allocator = std.testing.allocator, .path = @constCast(""), .save_path = null, .bundle = loaded, .party = null, .members = &members, .state = undefined };
        const OpeningSeed = @FieldType(journey.State.Start, "opening");
        const witness = if (outcome == .join)
            try @import("zon_load").parseFromSlice(OpeningSeed, std.testing.allocator, @import("opening_data").zon, .{ .ignore_unknown_fields = true })
        else
            null;
        defer if (witness) |seed| seed.deinit();
        const start: journey.State.Start = if (witness) |seed| .{ .opening = seed.value } else .episode;
        defer if (boot.party) |*party| party.deinit();
        if (outcome == .join) {
            const party_content = @import("party_content");
            const roster_data = @import("party_data").zon;
            var party_dir = try temp.dir.createDirPathOpen(io, "party", .{});
            defer party_dir.close(io);
            try party_content.emit(std.testing.allocator, io, party_dir, roster_data, try @import("canonical_fixtures.zig").ownershipBindingsSource());
            var party_diagnostic: party_content.Diagnostic = .{};
            boot.party = try party_content.load(std.testing.allocator, io, temp.dir, true, &party_diagnostic);
        }
        const state = try std.testing.allocator.create(journey.State);
        defer std.testing.allocator.destroy(state);
        state.* = try boot.newFixtureState(start);
        const initial_rng = state.combat.random;
        var room_actors: [64]journey.RoomActorDraw = undefined;
        if (outcome == .scene) {
            try std.testing.expect(!state.room_battles.?.ownsRoomExit("vb6_inn"));
            try std.testing.expectEqual(@as(u8, 4), state.field_state.progress.story.scenario.?.scenario[1]);
            try std.testing.expect(state.field_state.local_flags.matches(0, 2, true));
            const draws = state.package.rooms[state.field_state.room].draws;
            try std.testing.expect(draws[0].sampleVisible(&state.field_state) != null);
            try std.testing.expect(draws[1].sampleVisible(&state.field_state) == null);
            try std.testing.expectError(error.InvalidFieldActorAtlas, state.room_battles.?.validateActorAtlas(31, 8));
            const actor_draws = state.roomActorDraws(.{ .x = 0, .y = 0 }, &room_actors);
            try std.testing.expectEqual(@as(usize, 1), actor_draws.len);
            try std.testing.expectEqual(@as(i32, 0), actor_draws[0].rect.x);
            try std.testing.expectEqual(@as(f32, 268), actor_draws[0].x);
        }
        if (outcome == .join) {
            try std.testing.expectEqual(.opening, state.route.stage);
            try std.testing.expect(state.room_battles.?.ownsPartyJoin("pahn"));
            try std.testing.expect(!state.room_battles.?.ownsPartyJoin("cleo"));
            try std.testing.expect(!state.route.milestones.initial_party);
            try std.testing.expect(state.combat.rune(0) == null);
            const bag = &state.combat.progress.party.at(0).inventory;
            @memset(bag.slots[bag.count()..], .{ .id = .medicine, .uses = 6 });
            for ([_]journey.opening_route.Stage{ .dungeon, .palace, .first_town }) |stage| {
                for (0..state.package.step_ticks) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
                try std.testing.expectEqual(stage, state.route.stage);
            }
            try std.testing.expectEqualStrings("vb6_inn", state.package.rooms[state.field_state.room].id);
            try std.testing.expectEqual(@as(usize, 1), state.combat.partyCount());
            try std.testing.expect(!state.field_encounter_clock.enabled);
            try state.field_state.local_flags.orByte(0, 2);
            try journey.save(io, std.testing.allocator, temp.dir, state);
            try journey.restore(io, std.testing.allocator, temp.dir, state);
            try std.testing.expect(state.field_state.local_flags.matches(0, 2, true));
            const before_exit = try std.testing.allocator.create(journey.Snapshot);
            defer std.testing.allocator.destroy(before_exit);
            before_exit.* = try journey.Snapshot.capture(state);
            for (0..state.package.step_ticks) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .down } }, .{});
            try std.testing.expectEqual(.world, state.route.stage);
            try std.testing.expectEqual(@as(u64, 4), state.route.journal);
            try std.testing.expectEqualStrings("vb6_village", state.package.rooms[state.field_state.room].id);
            try std.testing.expectEqual(.up, state.field_state.facing);
            try std.testing.expectEqual(@as(u8, 0), state.field_state.local_flags.values[0]);
            try std.testing.expect(state.field_encounter_clock.enabled);
            try std.testing.expectEqual(@as(u8, 0), state.combat.progress.story.scenario.?.scenario[1]);
            try std.testing.expectEqualDeep(initial_rng, state.combat.random);
            try journey.save(io, std.testing.allocator, temp.dir, state);
            try journey.restore(io, std.testing.allocator, temp.dir, state);
            try std.testing.expectEqual(.up, state.field_state.facing);
            try before_exit.apply(state);
            state.combat.characterMut(0).rune = state.combat.content.systems.?.runeIndex("fire") orelse return error.MissingFixtureRune;
        }
        if (outcome == .battle) {
            const fallback = [_]journey.Trigger{.{ .id = "old_guard_trigger", .room = "vb6_inn", .x = 256, .y = 208, .w = 8, .h = 8, .encounter = "area_a_1", .flag = .forest_battle_one_won }};
            const encounters = state.data.encounters;
            state.data.encounters = &fallback;
            const before_arrival = try std.testing.allocator.create(journey.Snapshot);
            defer std.testing.allocator.destroy(before_arrival);
            before_arrival.* = try journey.Snapshot.capture(state);
            var story = state.room_battles.?.initial_story;
            try story.clear(.{ .id = "scenario_0001", .mask = 4 });
            state.combat.progress.story.scenario = story;
            state.field_state.progress = state.combat.progress;
            for (0..state.package.step_ticks) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
            try std.testing.expectEqual(.field, state.mode);
            try std.testing.expectEqual(@as(i32, 256), state.field_state.x);
            try before_arrival.apply(state);
            var competing = fallback;
            competing[0].encounter = "area_a_2";
            competing[0].x = 248;
            state.data.encounters = &competing;
            state.field_state.enterRoom(state.package.roomIndex("vb6_village").?, .{ .x = 400, .y = 264 });
            for (0..state.package.step_ticks) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
            try std.testing.expectEqualStrings("vb6_inn", state.package.rooms[state.field_state.room].id);
            try std.testing.expectEqual(.field, state.mode);
            try std.testing.expect(state.field_event != null);
            state.data.encounters = encounters;
            try before_arrival.apply(state);
            try journey.save(io, std.testing.allocator, temp.dir, state);
            try journey.restore(io, std.testing.allocator, temp.dir, state);
            const x = state.field_state.x;
            _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
            try std.testing.expect(state.field_event != null);
            try std.testing.expectEqual(x, state.field_state.x);
            try std.testing.expectEqual(@as(u16, 0), state.field_state.remaining);
        } else {
            for (0..state.package.step_ticks) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
        }
        if (outcome == .scene) {
            _ = try state.tickWithFieldEvents(.{}, .{});
            try std.testing.expect(state.field_event == null);
            const room_events = state.room_battles.?;
            var binding = room_events.bindingFor("vb6_inn").?;
            const story = state.field_state.progress.story.scenario.?;
            const actors = try binding.constructRoomActors(story);
            const Session = @TypeOf(room_events.session);
            const host = state.combat.integrationHost().?;
            var ids: [6]u8 = undefined;
            const roster = ids[0..state.combat.partyCount()];
            for (state.combat.progress.party.items(), roster) |member, *id| id.* = host.characterId(member.id).?;
            const leader = roster[0];
            roster[0] = 4;
            binding.party = roster;
            try std.testing.expectError(error.UnavailableFieldInteraction, Session.beginInteraction(binding, state.field_state, 1, 0, actors));
            roster[0] = leader;
            roster[roster.len - 1] = 1;
            try std.testing.expectError(error.UnavailableFieldInteraction, Session.beginInteraction(binding, state.field_state, 1, 0, actors));
            try std.testing.expectEqualDeep(story, state.field_state.progress.story.scenario.?);
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
            try std.testing.expect(state.field_event != null);
        }
        if (outcome == .join) {
            _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
            try std.testing.expect(state.field_event == null);
            const open_gate = state.field_state;
            try state.field_state.local_flags.orByte(0, 4);
            _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .down } }, .{});
            try std.testing.expect(state.field_event == null);
            state.field_state = open_gate;
            _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .down } }, .{});
            try std.testing.expect(state.field_event != null);
        }
        for (0..100) |_| {
            _ = try state.tickWithFieldEvents(.{}, .{});
            if (state.field_event) |owner| if (owner.session.instance.?.choiceBox(owner.binding.content) != null) break;
        } else return error.FieldChoiceDidNotOpen;
        const owner = state.field_event.?;
        const session = owner.session;
        if (outcome == .scene) try std.testing.expectEqualStrings("Go\nHero", session.text_job.?.state.visible());
        if (outcome == .scene) state.field_encounter_clock.updates = 17;
        try state.composeFieldBattleDialogue(loaded.ui.?, list);
        try std.testing.expectEqual(@as(i32, 156), list.pieces[list.length - 5].additive_fill.rect.y);
        _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down, .action = true } }, .{});
        _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
        try std.testing.expectEqual(@as(u1, 0), session.instance.?.execution.choice);
        try std.testing.expectEqual(.choice, session.instance.?.execution.wait.?.kind);
        if (alternate) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .up } }, .{});
        try state.composeFieldBattleDialogue(loaded.ui.?, list);
        try std.testing.expectEqual(@as(i32, if (alternate) 168 else 156), list.pieces[list.length - 5].additive_fill.rect.y);
        const checkpoint = try session.encodeCheckpoint(std.testing.allocator);
        defer std.testing.allocator.free(checkpoint);
        var restored = try @TypeOf(session.*).decodeCheckpoint(std.testing.allocator, checkpoint);
        defer restored.deinit();
        try restored.value.validate(owner.binding.*);
        const wait = &restored.value.instance.?.execution.wait.?;
        const choice_command = wait.command_index;
        wait.command_index = 0;
        try std.testing.expectError(error.InvalidEventWait, restored.value.validate(owner.binding.*));
        wait.command_index = choice_command;
        session.* = restored.value;
        try std.testing.expectEqual(@as(u8, 4), state.field_state.progress.story.scenario.?.scenario[1]);
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
        try std.testing.expectEqual(.field, state.mode);
        try std.testing.expectEqual(@as(u1, @intFromBool(alternate)), session.instance.?.execution.choice);
        try std.testing.expect(session.instance.?.execution.wait == null);
        var moved_while_closing = false;
        var reached_exit_mark = false;
        var faded_before_exit = false;
        var room_flag_committed = false;
        var actor_turned = false;
        var sound_count: usize = 0;
        for (0..80) |_| {
            _ = try state.tickWithFieldEvents(.{}, .{});
            for (state.roomActorDraws(.{ .x = 0, .y = 0 }, &room_actors)) |actor| actor_turned = actor_turned or actor.rect.x == 24;
            if (state.takeFieldSound()) |cue| {
                try std.testing.expectEqual(@as(u16, 0x501), cue);
                const actors = state.roomActorDraws(.{ .x = 0, .y = 0 }, &room_actors);
                try std.testing.expectEqual(@as(usize, 1), actors.len);
                // Two right steps and one down step, minus the fixture's sprite anchor.
                try std.testing.expectEqual(@as(f32, 272 + 2 * 8 - 4), actors[0].x);
                try std.testing.expectEqual(@as(f32, 208 + 8 - 8), actors[0].y);
                try std.testing.expect(state.takeFieldSound() == null);
                sound_count += 1;
            }
            moved_while_closing = moved_while_closing or (session.alignment != null and session.boxes[0].phase == .closing);
            reached_exit_mark = reached_exit_mark or (state.field_event != null and state.field_state.x == 264 and !state.field_state.walking);
            if (state.field_event != null) if (session.fadeOverlay()) |fade| {
                faded_before_exit = faded_before_exit or fade.color[0] == 255;
            };
            if (state.field_state.local_flags.matches(0, 4, true)) {
                const draws = state.package.rooms[state.field_state.room].draws;
                try std.testing.expect(draws[0].sampleVisible(&state.field_state) == null);
                try std.testing.expectEqual(draws[0].x + 8, draws[1].sampleVisible(&state.field_state).?.x);
                room_flag_committed = true;
            }
            if (state.mode == .battle or state.field_event == null) break;
        } else return error.FieldChoiceDidNotResolve;
        try std.testing.expectEqual(@as(usize, @intFromBool(outcome == .scene)), sound_count);
        try std.testing.expectEqual(outcome == .scene, faded_before_exit);
        try std.testing.expectEqual(outcome == .scene, room_flag_committed);
        try std.testing.expectEqual(outcome == .scene, actor_turned);
        try std.testing.expectEqual(alternate, moved_while_closing);
        const expected_story: u8 = switch (outcome) {
            .battle, .scene => 6,
            .alternate => 4,
            .join => 3,
        };
        try std.testing.expectEqual(expected_story, state.field_state.progress.story.scenario.?.scenario[1]);
        if (outcome != .battle) {
            try std.testing.expectEqual(.field, state.mode);
            try std.testing.expect(state.field_event == null);
            if (outcome == .scene or outcome == .join) {
                const reentered = outcome == .scene;
                if (reentered) {
                    const draws = state.package.rooms[state.field_state.room].draws;
                    try std.testing.expect(draws[0].sampleVisible(&state.field_state) != null);
                    try std.testing.expect(draws[1].sampleVisible(&state.field_state) == null);
                    try std.testing.expect(reached_exit_mark);
                    try std.testing.expectEqual(@as(u8, 2), state.field_state.local_flags.values[0]);
                    try std.testing.expectEqual(@as(u16, 0), state.field_encounter_clock.updates);
                }
                try std.testing.expectEqual(@as(u32, 1), state.field_state.room_entries);
                try std.testing.expectEqualStrings(if (reentered) "vb6_inn" else "vb6_village", state.package.rooms[state.field_state.room].id);
                try std.testing.expectEqual(@as(i32, if (reentered) 248 else 400), state.field_state.x);
                try std.testing.expectEqual(@as(i32, if (reentered) 208 else 264), state.field_state.y);
                if (reentered) {
                    try journey.save(io, std.testing.allocator, temp.dir, state.*);
                    try journey.restore(io, std.testing.allocator, temp.dir, state);
                    try std.testing.expectEqual(expected_story, state.field_state.progress.story.scenario.?.scenario[1]);
                    var saved = try journey.Snapshot.capture(state.*);
                    saved.story.scenario.?.scenario[1] |= 1;
                    try saved.apply(state);
                    _ = try state.tickWithFieldEvents(.{}, .{});
                    try std.testing.expectEqual(@as(u8, 7), state.field_state.progress.story.scenario.?.scenario[1]);
                }
            } else {
                try std.testing.expectEqual(@as(i32, 272), state.field_state.x);
                try std.testing.expectEqualStrings("vb6_inn", state.package.rooms[state.field_state.room].id);
                try std.testing.expectEqual(@as(u32, 0), state.field_state.room_entries);
            }
        } else {
            try std.testing.expectEqual(.battle, state.mode);
            try std.testing.expect(!state.route.milestones.opening_battles);
            const balance = state.combat.progress.money;
            const experience = state.combat.activeCharacters().experience;
            state.combat.reward_drop = true;
            const defeated = try std.testing.allocator.create(journey.State);
            defer std.testing.allocator.destroy(defeated);
            defeated.* = state.*;
            defeated.combat.phase = .defeat;
            defeated.mode = .defeat;
            _ = try defeated.tickWithFieldEvents(.{}, .{ .confirm = true });
            try std.testing.expectEqual(.game_over, defeated.mode);
            try std.testing.expect(defeated.scripted_battle == null and defeated.checkpoint == null);
            try std.testing.expectEqualDeep(state.field_state.progress.story, defeated.field_state.progress.story);
            const run_rng = state.combat.random;
            try waitForBattleMenu(state);
            _ = try state.tickWithFieldEvents(.{}, .{ .down = true });
            _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
            try std.testing.expectEqual(.run_refused, state.combat.phase);
            try std.testing.expect(state.scripted_battle != null and state.field_event != null);
            try std.testing.expectEqual(@as(u8, 6), state.field_state.progress.story.scenario.?.scenario[1]);
            _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
            try std.testing.expectEqual(.resolving, state.combat.phase);
            try std.testing.expectEqualDeep(run_rng, state.combat.random);
            var finish_started: ?u32 = null;
            var finish_rng = state.combat.random;
            for (0..2000) |_| {
                if (state.combat.phase == .victory and state.combat.rewardReady()) break;
                if (finish_started == null and state.combat.coordinator != null and state.combat.coordinator.?.stage == .victory_wait) {
                    try std.testing.expectEqual(@as(u32, 2), state.combat.round);
                    finish_started = state.combat.camera_ticks;
                    finish_rng = state.combat.random;
                }
                if (state.combat.phase == .battle_menu) {
                    for (0..3) |_| _ = try state.tickWithFieldEvents(.{}, .{ .down = true });
                    _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
                } else {
                    _ = try state.tickWithFieldEvents(.{}, .{ .confirm = state.combat.phase == .confirm_round });
                }
            } else return error.FieldBattleDidNotFinish;
            try std.testing.expectEqual(@as(u32, 12), state.combat.camera_ticks - (finish_started orelse return error.MissingScriptedFinish));
            try std.testing.expect(state.combat.enemy_hp[0] > 0);
            try std.testing.expectEqualDeep(finish_rng, state.combat.random);
            try std.testing.expectEqual(balance, state.combat.progress.money);
            try std.testing.expectEqualDeep(experience, state.combat.activeCharacters().experience);
            try std.testing.expect(state.combat.dropped_item == null);
            try std.testing.expect(!state.route.milestones.opening_battles);
            _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
            try std.testing.expectEqual(.field, state.mode);
            try std.testing.expect(state.route.milestones.opening_battles);
            _ = try state.tickWithFieldEvents(.{}, .{});
            try std.testing.expectEqual(@as(u8, 7), state.field_state.progress.story.scenario.?.scenario[1]);
            for (0..40) |_| {
                if (state.field_event == null) break;
                _ = try state.tickWithFieldEvents(.{}, .{});
            } else return error.ArrivalDidNotFinish;
            _ = try state.tickWithFieldEvents(.{}, .{});
            try std.testing.expect(state.field_event == null);
            const saved = try journey.Snapshot.capture(state.*);
            state.* = try boot.newFixtureState(start);
            try saved.apply(state);
            _ = try state.tickWithFieldEvents(.{}, .{});
            try std.testing.expect(state.field_event == null);
            state.field_state.enterRoom(state.field_state.room, .{ .x = saved.x, .y = saved.y });
            _ = try state.tickWithFieldEvents(.{}, .{});
            try std.testing.expect(state.field_event != null);
        }
        if (outcome == .join) {
            try std.testing.expectEqual(.world, state.route.stage);
            try std.testing.expectEqual(@as(u64, 4), state.route.journal);
            try std.testing.expectEqual(.left, state.field_state.facing);
            try std.testing.expect(state.field_encounter_clock.enabled);
            try std.testing.expect(state.route.milestones.initial_party);
            try std.testing.expectEqual(@as(usize, 2), state.combat.partyCount());
            try std.testing.expectEqualStrings("hero", state.combat.progress.party.at(0).id);
            const joined = state.combat.ownedMember(1);
            try std.testing.expectEqualStrings("pahn", joined.member.id);
            const reserved = state.combat.reserveMember(state.roster.reserves[0].?).owned;
            try std.testing.expectEqualStrings("gremio", reserved.member.id);
            try std.testing.expectEqual(.antitoxin, reserved.member.inventory.slots[reserved.member.inventory.count() - 1].?.id);
            try std.testing.expect(state.combat.hasRune(0, "water"));
            try std.testing.expectEqual(.needle, state.combat.progress.party.at(0).inventory.slots[8].?.id);
            try std.testing.expectEqualStrings("water_crystal", state.shared_items[0].?);
            try std.testing.expect(state.shared_items[1] == null);
            try std.testing.expectEqualDeep(initial_rng, state.combat.random);
            try journey.save(io, std.testing.allocator, temp.dir, state.*);
            state.* = try boot.newFixtureState(start);
            try journey.restore(io, std.testing.allocator, temp.dir, state);
            try std.testing.expectEqual(.world, state.route.stage);
            try std.testing.expectEqual(.left, state.field_state.facing);
            try std.testing.expect(state.route.milestones.initial_party);
            try std.testing.expect(state.combat.hasRune(0, "water"));
            try std.testing.expectEqual(.needle, state.combat.progress.party.at(0).inventory.slots[8].?.id);
            try std.testing.expectEqualStrings("water_crystal", state.shared_items[0].?);
            try std.testing.expect(state.shared_items[1] == null);
            try std.testing.expectEqualDeep(initial_rng, state.combat.random);
            state.menu.selected = .item;
            _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
            try std.testing.expectEqual(.items, state.menu.phase);
            _ = try state.tickWithFieldEvents(.{ .left = true }, .{});
            try std.testing.expectEqual(.shared_items, state.menu.phase);
            try std.testing.expectEqualStrings("Water crystal", state.sharedItemNames()[0].?);
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
            try std.testing.expectEqual(.shared_items, state.menu.phase);
            _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
            try std.testing.expectEqual(.items, state.menu.phase);
            try std.testing.expectEqual(@as(usize, 0), state.menu.member);
            _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
            try std.testing.expectEqual(.root, state.menu.phase);
            try std.testing.expectEqual(@as(usize, 2), state.combat.partyCount());
            try std.testing.expectEqualDeep(joined, state.combat.ownedMember(1));
            try std.testing.expectEqualDeep(reserved, state.combat.reserveMember(state.roster.reserves[0].?).owned);
            try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "gremio");
            try std.testing.expectEqual(@as(usize, 3), state.combat.partyCount());
            try std.testing.expectEqualDeep(reserved, state.combat.ownedMember(2));
            try std.testing.expect(state.combat.hasRune(2, "wind"));
            try std.testing.expect(state.roster.reserves[0] == null);
            try std.testing.expectEqual(@as(u8, 3), state.field_state.progress.story.scenario.?.scenario[1]);
        }
    }
}

test "authored field translations load through the package and preserve choice rows and substitutions" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try fixtures(io, temp.dir);
    try writeFieldBattle(io, temp.dir, "area_a_1", .scene);
    var window: [9]ui_font.WindowPiece = undefined;
    const font_bytes = try @import("zon_load").stringifyExactAlloc(a, dialogueFont(&window));
    defer a.free(font_bytes);
    try temp.dir.writeFile(io, .{ .sub_path = "ui.zon", .data = font_bytes });
    const base = try temp.dir.readFileAlloc(io, support.field_events_path, a, .limited(16 * 1024 * 1024));
    defer a.free(base);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(base, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    try temp.dir.createDirPath(io, "field");
    const path = "field/localization.zon";
    const template =
        \\.{ .schema = "suikoden-field-translation/1", .field_sha256 = "HASH",
        \\   .font = .{.{ .character = "é", .ink = .{1,0,0,0,0,0,0,0,0,0,0,0},
        \\       .shadow = .{0,0,0,0,0,0,0,0,0,0,0,0} }},
        \\   .rooms = .{.{ .id = "vb6_inn", .texts = .{.{ .id = "test_warning", .runs = .{"Hé"} }} }} }
    ;
    const bytes = try std.mem.replaceOwned(u8, a, template, "HASH", &hex);
    defer a.free(bytes);
    try temp.dir.writeFile(io, .{ .sub_path = path, .data = bytes });
    var diagnostic: content.Diagnostic = .{};
    var loaded = try content.Bundle.load(a, io, temp.dir, &diagnostic);
    defer loaded.deinit();
    try std.testing.expect(loaded.field_locale.?.authored);
    const binding = loaded.room_battles.?.bindingFor("vb6_inn").?;
    const translated = binding.dialogue.texts[0].tokens;
    try std.testing.expectEqual(@as(usize, 4), translated.len);
    try std.testing.expectEqualStrings("H", translated[0].text.?);
    try std.testing.expectEqualStrings("é", translated[1].text.?);
    try std.testing.expectEqual(.newline, translated[2].kind);
    try std.testing.expectEqual(.player_name, translated[3].kind);
    try std.testing.expect(loaded.ui.?.localizedGlyph("é").?.field_font);
    try std.testing.expect(!binding.localized_texts[1] and binding.localized_timing == null);

    for ([_]struct { from: []const u8, to: []const u8, err: anyerror }{
        .{ .from = "Hé", .to = "Hø", .err = error.MissingFieldTranslationGlyph },
        .{ .from = "Hé", .to = "H\\n", .err = error.InvalidFieldTranslationRuns },
        .{ .from = "\"Hé\"", .to = "\"H\", \"H\"", .err = error.InvalidFieldTranslationRuns },
        .{ .from = &hex, .to = "wrong-base", .err = error.FieldLocalizationSourceMismatch },
    }) |case| {
        const invalid = try std.mem.replaceOwned(u8, a, bytes, case.from, case.to);
        defer a.free(invalid);
        try temp.dir.writeFile(io, .{ .sub_path = path, .data = invalid });
        try std.testing.expectError(case.err, content.Bundle.load(a, io, temp.dir, &diagnostic));
        try std.testing.expectEqualStrings(path, diagnostic.path);
    }

    // A translator can install only interface labels. Identical keys in
    // different domains remain independent and omitted entries use base text.
    const labels_only = try @import("zon_load").stringifyExactAlloc(a, .{
        .schema = "suikoden-translation/2",
        .field_sha256 = hex[0..],
        .labels = .{
            .{ .domain = .war, .key = "save", .text = "Her" },
            .{ .domain = .menu, .key = "save", .text = "He" },
        },
    });
    defer a.free(labels_only);
    try temp.dir.writeFile(io, .{ .sub_path = path, .data = labels_only });
    var labels_bundle = try content.Bundle.load(a, io, temp.dir, &diagnostic);
    defer labels_bundle.deinit();
    const font = labels_bundle.ui.?;
    try std.testing.expectEqualStrings("He", font.label(.menu, "save", "Save"));
    try std.testing.expectEqualStrings("Her", font.label(.war, "save", "Save"));
    try std.testing.expectEqualStrings("Load", font.label(.menu, "load", "Load"));
    const duplicate = try std.mem.replaceOwned(u8, a, labels_only, ".war", ".menu");
    defer a.free(duplicate);
    try temp.dir.writeFile(io, .{ .sub_path = path, .data = duplicate });
    try std.testing.expectError(error.DuplicateTranslationLabel, content.Bundle.load(a, io, temp.dir, &diagnostic));

    const ascii_template =
        \\.{ .schema = "suikoden-field-translation/1", .field_sha256 = "HASH",
        \\   .rooms = .{.{ .id = "vb6_inn", .texts = .{.{ .id = "test_warning", .runs = .{"He"} }} }} }
    ;
    const ascii = try std.mem.replaceOwned(u8, a, ascii_template, "HASH", &hex);
    defer a.free(ascii);
    try temp.dir.writeFile(io, .{ .sub_path = path, .data = ascii });
    var second = try content.Bundle.load(a, io, temp.dir, &diagnostic);
    defer second.deinit();
    try std.testing.expectEqual(@as(usize, 0), second.field_locale.?.font.len);
    const other = second.room_battles.?.bindingFor("vb6_inn").?;
    try std.testing.expect(!std.mem.eql(u8, binding.context.content_sha256, other.context.content_sha256));
    try std.testing.expect(!std.mem.eql(u8, binding.context.dialogue_sha256, other.context.dialogue_sha256));
}
