//! Headless runtime integration test for Suikoden II's opening vertical slice
//! (`VA01` Highland Youth Brigade Tent -> Highland Camp -> Mountain Path ->
//! East Cliff Path) and the four multi-game runtime seams executed directly
//! through OpenSuiko's production `field`, `new_game`, `character`, `battle`,
//! `journey`, `journey_content`, and `journey_boot` modules.

const std = @import("std");
const battle = @import("battle");
const character = @import("character");
const field = @import("field");
const journey = @import("journey");
const journey_boot = @import("journey_boot");
const journey_content = @import("journey_content");
const new_game = @import("new_game");

fn readPngDimensions(bytes: []const u8) !struct { w: i32, h: i32 } {
    if (bytes.len < 24 or !std.mem.eql(u8, bytes[0..8], "\x89PNG\r\n\x1a\n") or !std.mem.eql(u8, bytes[12..16], "IHDR")) {
        return error.InvalidPng;
    }
    return .{
        .w = @intCast(std.mem.readInt(u32, bytes[16..20], .big)),
        .h = @intCast(std.mem.readInt(u32, bytes[20..24], .big)),
    };
}

fn stepDirection(state: *field.State, pkg: field.Package, dir: field.Direction) field.Update {
    var last: field.Update = .{};
    for (0..pkg.step_ticks) |_| {
        last = state.tickWithArrival(pkg, .{ .direction = dir }, null, .immediate);
    }
    return last;
}

fn confirmDialogue(state: *field.State, pkg: field.Package) void {
    const room = pkg.rooms[state.room];
    while (state.dialogue) |dialogue| {
        const page = dialogue.pages(room)[dialogue.page];
        if (dialogue.revealedLength(page.len, state.scene_ticks) >= page.len) break;
        _ = state.tickWithArrival(pkg, .{}, null, .immediate);
    }
    _ = state.tickWithArrival(pkg, .{ .action = true }, null, .immediate);
}

test "multi-game seams: per-game canonical digest, special battles, 7th stat, 3 rune slots, and 108 roster capacity" {
    // Seam 4: 85+ roster capacity (108 Stars of Destiny), 7th stat (magic_defense), 3 rune slots.
    try std.testing.expect(field.game_state.Party.roster_capacity >= 85);
    try std.testing.expectEqual(@as(usize, 108), field.game_state.Party.roster_capacity);
    try std.testing.expectEqual(@as(usize, 108), journey.roster_capacity);

    var runes: character.RuneLoadout = .{};
    try std.testing.expect(runes.isEmpty());
    runes.setSlot(.head, 1);
    runes.setSlot(.right_hand, 2);
    runes.setSlot(.left_hand, 3);
    try std.testing.expectEqual(@as(u8, 3), runes.count());
    try std.testing.expectEqual(@as(?usize, 1), runes.slot(.head));
    try std.testing.expectEqual(@as(?usize, 2), runes.slot(.right_hand));
    try std.testing.expectEqual(@as(?usize, 3), runes.slot(.left_hand));

    const stats = character.Stats{ .attack = 13, .defense = 13, .skill = 13, .speed = 13, .magic = 13, .luck = 14, .magic_defense = 13 };
    try std.testing.expectEqual(@as(u16, 13), stats.magic_defense);

    // Seam 1: per-game canonical digest verification preserves S1 strictness while admitting per-package S2 digests.
    const sample_seed = ".{ .schema = \"suikoden-new-game/1\" }";
    var digest_buf: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(sample_seed, &digest_buf, .{});
    const sample_hex = std.fmt.bytesToHex(digest_buf, .lower);
    try new_game.verifyCanonicalFor(sample_seed, &sample_hex);
    try std.testing.expectError(error.CanonicalSeedMismatch, new_game.verifyCanonical(sample_seed));
    try std.testing.expectError(error.CanonicalSeedMismatch, new_game.verifyCanonicalFor(sample_seed[0 .. sample_seed.len - 1], &sample_hex));

    // Seam 3: data-driven special battle IDs (S1 defaults vs S2 wars & duels).
    const s1_data = journey.Data{
        .schema = "suikoden-journey/3",
        .title = "Suikoden",
        .battle = "battle/trial.zon",
        .encounters = &.{},
        .treasures = &.{},
    };
    try std.testing.expect(!s1_data.isSuikoden2());
    try std.testing.expect(s1_data.isSpecialBattleId("war:pannu_yakuta"));
    try std.testing.expect(s1_data.isSpecialBattleId("duel:pahn_teo"));
    try std.testing.expect(s1_data.isSpecialBattleId("ending:main"));
    try std.testing.expect(!s1_data.isSpecialBattleId("war:war_01"));
    try std.testing.expect(!s1_data.isSpecialBattleId("duel:idat_00"));

    const s2_data = journey.Data{
        .schema = journey.Data.s2_schema,
        .title = "Suikoden II",
        .battle = "battle/trial.zon",
        .encounters = &.{},
        .treasures = &.{},
        .new_game_sha256 = &sample_hex,
        .special_battles = .{
            .wars = &.{ "war_01", "war_16" },
            .duels = &.{ "idat_00", "idat_06" },
            .endings = &.{"main"},
        },
    };
    try std.testing.expect(s2_data.isSuikoden2());
    try std.testing.expect(s2_data.isSpecialBattleId("war:war_01"));
    try std.testing.expect(s2_data.isSpecialBattleId("war:war_16"));
    try std.testing.expect(s2_data.isSpecialBattleId("duel:idat_00"));
    try std.testing.expect(s2_data.isSpecialBattleId("duel:idat_06"));
    try std.testing.expect(s2_data.isSpecialBattleId("ending:main"));
    try std.testing.expect(!s2_data.isSpecialBattleId("war:pannu_yakuta"));
    try std.testing.expect(!s2_data.isSpecialBattleId("duel:pahn_teo"));
}

test "OpenSuiko field runtime loads and simulates an S2 suikoden-room/11 vertical slice" {
    const allocator = std.testing.allocator;
    const room_zon =
        \\.{
        \\    .schema = "suikoden-room/11",
        \\    .atlas = "atlas.png",
        \\    .cell_size = 8,
        \\    .start_room = "va01_room_1",
        \\    .start_x = 16,
        \\    .start_y = 16,
        \\    .step_ticks = 8,
        \\    .interaction_offsets = .{
        \\        .{ .x = 0, .y = 16 },
        \\        .{ .x = 0, .y = -16 },
        \\        .{ .x = -16, .y = 0 },
        \\        .{ .x = 16, .y = 0 },
        \\    },
        \\    .player_clips = .{
        \\        .{ .direction = .down, .idle_frame = 0, .frames = .{.{ .rect = .{ .x = 0, .y = 0, .w = 24, .h = 48 }, .anchor_x = 12, .anchor_y = 48, .ticks = 8 }} },
        \\        .{ .direction = .up, .idle_frame = 0, .frames = .{.{ .rect = .{ .x = 24, .y = 0, .w = 24, .h = 48 }, .anchor_x = 12, .anchor_y = 48, .ticks = 8 }} },
        \\        .{ .direction = .left, .idle_frame = 0, .frames = .{.{ .rect = .{ .x = 48, .y = 0, .w = 24, .h = 48 }, .anchor_x = 12, .anchor_y = 48, .ticks = 8 }} },
        \\        .{ .direction = .right, .idle_frame = 0, .frames = .{.{ .rect = .{ .x = 72, .y = 0, .w = 24, .h = 48 }, .anchor_x = 12, .anchor_y = 48, .ticks = 8 }} },
        \\    },
        \\    .rooms = .{
        \\        .{
        \\            .id = "va01_room_1",
        \\            .title = "Youth Brigade Tent",
        \\            .width = 48,
        \\            .height = 48,
        \\            .walkable = "000000011110011110011110011110001100",
        \\            .draws = .{.{ .rect = .{ .x = 0, .y = 0, .w = 48, .h = 48 }, .x = 0, .y = 0, .depth = 0 }},
        \\            .npcs = .{.{ .id = "jowy_tent", .name = "Jowy", .x = 16, .y = 0, .pages = .{ "You changed already, Riou?", "Let's go outside." } }},
        \\            .exits = .{.{ .x = 16, .y = 40, .w = 16, .h = 8, .room = "va01_room_0", .spawn_x = 16, .spawn_y = 16, .arrival_facing = .down }},
        \\            .scenery_atlas = "field/va01_room_1.png",
        \\        },
        \\        .{
        \\            .id = "va01_room_0",
        \\            .title = "Highland Camp",
        \\            .width = 48,
        \\            .height = 48,
        \\            .walkable = "111111111111111111111111111111111111",
        \\            .draws = .{.{ .rect = .{ .x = 0, .y = 0, .w = 48, .h = 48 }, .x = 0, .y = 0, .depth = 0 }},
        \\            .npcs = .{},
        \\            .exits = .{},
        \\            .scenery_atlas = "field/va01_room_0.png",
        \\        },
        \\    },
        \\}
    ;
    const new_game_zon =
        \\.{
        \\    .schema = "suikoden-new-game/1",
        \\    .room = "va01_room_1",
        \\    .spawn = .{ .x = 16, .y = 16 },
        \\    .default_name = "Riou",
        \\    .money = 0,
        \\    .hero = .{
        \\        .member = .{ .id = "hero", .name = "Riou", .hp = 24, .max_hp = 24, .status = .healthy, .rune_charges = .{ 0, 0, 0, 0 }, .max_rune_charges = .{ 0, 0, 0, 0 } },
        \\        .level = 1,
        \\        .experience = 0,
        \\        .base_stats = .{ .power = 13, .skill = 13, .defense = 13, .speed = 13, .magic = 13, .luck = 14, .magic_defense = 13 },
        \\        .weapon_level = 1,
        \\        .rune = null,
        \\        .runes = .{ .head = null, .right_hand = "bright_shield", .left_hand = null },
        \\        .equipped = .{},
        \\    },
        \\    .story_defaults = .none,
        \\}
    ;

    const parsed = try field.load(allocator, room_zon);
    defer parsed.deinit();
    const pkg = parsed.value;
    try pkg.validateAtlas(96, 48);

    const seed = try new_game.load(allocator, new_game_zon, pkg);
    defer seed.deinit();
    try std.testing.expectEqual(@as(u8, 13), seed.value.hero.base_stats.magic_defense);
    try std.testing.expectEqualStrings("bright_shield", seed.value.hero.runes.right_hand.?);

    var hero_members = [_]field.game_state.Member{seed.value.hero.member};
    var state = field.State.init(pkg, .{ .party = .init(&hero_members), .money = seed.value.money });

    // 1. Face up and talk to Jowy -> opens dialogue box with real text, confirm through 2 pages.
    _ = state.tickWithArrival(pkg, .{ .direction = .up, .action = true }, null, .immediate);
    try std.testing.expect(state.dialogue != null);
    confirmDialogue(&state, pkg);
    try std.testing.expect(state.dialogue != null);
    confirmDialogue(&state, pkg);
    try std.testing.expect(state.dialogue == null);

    // 2. Try walking into the blocked left tent wall (x=0 is blocked).
    _ = stepDirection(&state, pkg, .left); // x=16 -> 8 (walkable)
    try std.testing.expectEqual(@as(i32, 8), state.x);
    _ = stepDirection(&state, pkg, .left); // x=0 is '0' -> blocked!
    try std.testing.expectEqual(@as(i32, 8), state.x);

    // 3. Step back to x=16 and walk south through the doorway exit -> transitions to va01_room_0!
    _ = stepDirection(&state, pkg, .right); // x=16
    _ = stepDirection(&state, pkg, .down); // y=24
    _ = stepDirection(&state, pkg, .down); // y=32
    const entered = stepDirection(&state, pkg, .down); // y=40 -> triggers exit to va01_room_0!
    try std.testing.expectEqual(@as(?usize, 1), entered.room_entered);
    try std.testing.expectEqualStrings("va01_room_0", pkg.rooms[state.room].id);
}

test "live disc-compiled VA01 journey package loads through journey_content + journey_boot and replays" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const pkg_root = "kit/work/build/s2-candidate/va01_field_pkg";
    var dir = std.Io.Dir.cwd().openDir(io, pkg_root, .{}) catch |err| switch (err) {
        // Optional when the private Suikoden II disc package hasn't been compiled in this checkout.
        error.FileNotFound => return,
        else => return err,
    };
    defer dir.close(io);

    var diag: journey_content.Diagnostic = .{};
    var bundle = try journey_content.Bundle.loadNative(allocator, io, dir, &diag);
    defer bundle.deinit();
    try std.testing.expect(bundle.data.isSuikoden2());
    try std.testing.expect(bundle.data.isSpecialBattleId("war:war_01"));
    try std.testing.expect(bundle.data.isSpecialBattleId("duel:idat_00"));
    try std.testing.expect(!bundle.data.isSpecialBattleId("war:pannu_yakuta"));

    // Verify real synthesized Suikoden II KDT1 BGM tracks and room mappings.
    const bgm = bundle.region_bgm orelse return error.MissingRegionBgm;
    try std.testing.expectEqual(@as(usize, 3), bgm.tracks.len);
    try std.testing.expectEqualStrings("s2_camp", bgm.trackForRoom("va01_room_1").?.id);
    try std.testing.expectEqualStrings("s2_camp", bgm.trackForRoom("va01_room_0").?.id);
    try std.testing.expectEqualStrings("s2_promise", bgm.trackForRoom("va09_room_0").?.id);
    try std.testing.expectEqualStrings("s2_kyaro", bgm.trackForRoom("va05_room_0").?.id);
    for (bgm.tracks) |track| {
        const wav_path = try std.fs.path.join(allocator, &.{ "audio", track.path });
        defer allocator.free(wav_path);
        const wav_bytes = try dir.readFileAlloc(io, wav_path, allocator, .limited(8 * 1024 * 1024));
        defer allocator.free(wav_bytes);
        try std.testing.expect(wav_bytes.len >= 44);
        try std.testing.expectEqualStrings("RIFF", wav_bytes[0..4]);
        try std.testing.expectEqualStrings("WAVE", wav_bytes[8..12]);
        try std.testing.expectEqual(track.sample_rate, std.mem.readInt(u32, wav_bytes[24..28], .little));
        try std.testing.expectEqual(track.frames * 4, std.mem.readInt(u32, wav_bytes[40..44], .little));
    }

    const pkg = bundle.package;
    try std.testing.expectEqualStrings("Potch", pkg.currency_label);
    try std.testing.expectEqual(@as(usize, 8), pkg.rooms.len);
    // Tent 0 is cropped to 320x240 so adjacent tents never peek into the viewport.
    try std.testing.expectEqual(@as(i32, 320), pkg.rooms[0].width);
    try std.testing.expectEqual(@as(i32, 240), pkg.rooms[0].height);
    // Every room carries BG (depth=0), overhead FG canopy (depth=4096), plus per-prop Y-sorted/animated draws.
    var animated_props: usize = 0;
    for (pkg.rooms) |room| {
        try std.testing.expect(room.draws.len >= 2);
        try std.testing.expectEqual(@as(i32, 0), room.draws[0].depth);
        try std.testing.expectEqual(@as(i32, 4096), room.draws[1].depth);
        for (room.draws[2..]) |draw| {
            try std.testing.expect(draw.depth >= 1 and draw.depth <= 4095);
            if (draw.frames.len > 1) animated_props += 1;
        }
    }
    try std.testing.expect(animated_props >= 8);

    // Opening NPCs carry visible sprites and 64x64 dialogue portraits validated against atlas.png.
    var visible_npcs: usize = 0;
    var portrait_npcs: usize = 0;
    for (pkg.rooms) |room| for (room.npcs) |npc| {
        if (npc.sprite != null) visible_npcs += 1;
        if (npc.portrait != null) portrait_npcs += 1;
    };
    try std.testing.expect(visible_npcs >= 9);
    try std.testing.expect(portrait_npcs >= 7);

    const atlas_bytes = try dir.readFileAlloc(io, "atlas.png", allocator, .limited(8 * 1024 * 1024));
    defer allocator.free(atlas_bytes);
    const atlas_dims = try readPngDimensions(atlas_bytes);
    try pkg.validateAtlas(atlas_dims.w, atlas_dims.h);

    for (pkg.rooms) |room| {
        const scenery_path = room.scenery_atlas.?;
        const png_bytes = try dir.readFileAlloc(io, scenery_path, allocator, .limited(8 * 1024 * 1024));
        defer allocator.free(png_bytes);
        const dims = try readPngDimensions(png_bytes);
        try room.validateSceneryAtlas(dims.w, dims.h);
    }

    const battle_actors_bytes = try dir.readFileAlloc(io, "battle/actors.png", allocator, .limited(8 * 1024 * 1024));
    defer allocator.free(battle_actors_bytes);
    const ba_dims = try readPngDimensions(battle_actors_bytes);
    try bundle.combat.validateAtlas(ba_dims.w, ba_dims.h);

    const floor_bytes = try dir.readFileAlloc(io, "battle/floor.png", allocator, .limited(8 * 1024 * 1024));
    defer allocator.free(floor_bytes);
    const fl_dims = try readPngDimensions(floor_bytes);
    try std.testing.expectEqual(@as(i32, 320), fl_dims.w);
    try std.testing.expectEqual(@as(i32, 240), fl_dims.h);

    const seed = try journey_boot.loadSeedForJourney(allocator, io, dir, pkg, bundle.data);
    defer seed.deinit();
    try std.testing.expectEqualStrings("Riou", seed.value.default_name);
    try std.testing.expectEqual(@as(u16, 24), seed.value.hero.member.max_hp);
    try std.testing.expectEqual(@as(u8, 14), seed.value.hero.base_stats.magic_defense);

    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var boot = journey_boot.Boot{
        .allocator = allocator,
        .path = @constCast(""),
        .save_path = null,
        .bundle = bundle,
        .party = null,
        .seed = seed,
        .members = &members,
        .state = undefined,
    };
    var journey_state = try boot.newState();
    try std.testing.expectEqual(@as(u16, 14), journey_state.combat.characterAt(0).stats.magic_defense);
    try std.testing.expectEqualStrings("va01_room_1", pkg.rooms[journey_state.field_state.room].id);

    // 1. Talk to Jowy inside Youth Brigade Tent (cleaned real VA01.BIN dialogue pages).
    _ = journey_state.field_state.tickWithArrival(pkg, .{ .direction = .up, .action = true }, null, .immediate);
    try std.testing.expect(journey_state.field_state.dialogue != null);
    while (journey_state.field_state.dialogue != null) {
        confirmDialogue(&journey_state.field_state, pkg);
    }

    // 2. Walk south through the real Tent 0 doorway (py=224) into va01_room_0 ("Highland Camp")!
    var reached_camp = false;
    for (0..16) |_| {
        const u = stepDirection(&journey_state.field_state, pkg, .down);
        if (u.room_entered != null) {
            reached_camp = true;
            break;
        }
    }
    try std.testing.expect(reached_camp);
    try std.testing.expectEqualStrings("va01_room_0", pkg.rooms[journey_state.field_state.room].id);

    // 3. Verify Jowy in Highland Camp opens normal story dialogue (never an item shop!)
    //    and Captain Rowd plays his surprise-attack dialogue.
    const camp_idx = pkg.roomIndex("va01_room_0").?;
    const rowd_npc = pkg.rooms[camp_idx].npcs[0];
    const jowy_camp_npc = pkg.rooms[camp_idx].npcs[1];
    journey_state.field_state.enterRoom(camp_idx, .{ .x = jowy_camp_npc.x - 16, .y = jowy_camp_npc.y });
    _ = journey_state.field_state.tickWithArrival(pkg, .{ .direction = .right, .action = true }, null, .immediate);
    try std.testing.expect(journey_state.field_state.dialogue != null);
    try std.testing.expectEqual(.pages, journey_state.field_state.dialogue.?.phase);
    while (journey_state.field_state.dialogue != null) {
        confirmDialogue(&journey_state.field_state, pkg);
    }

    journey_state.field_state.enterRoom(camp_idx, .{ .x = rowd_npc.x - 16, .y = rowd_npc.y });
    _ = journey_state.field_state.tickWithArrival(pkg, .{ .direction = .right, .action = true }, null, .immediate);
    try std.testing.expect(journey_state.field_state.dialogue != null);
    while (journey_state.field_state.dialogue != null) {
        confirmDialogue(&journey_state.field_state, pkg);
    }

    // 4. Verify live S2 Event VM packet (`s2_events.zon`) & real VA01 bytecode execution!
    const s2_events = bundle.s2_events orelse return error.MissingS2Events;
    try std.testing.expect(s2_events.areas.len >= 200);
    try std.testing.expectEqual(@as(usize, 8), s2_events.rooms.len);
    try s2_events.validateAtlas(atlas_dims.w, atlas_dims.h);
    var vm = journey_state.s2_vm orelse return error.MissingS2Vm;
    // Enter Highland Camp (`va01_room_0`) and trigger real PS1 `ev[12]` (hx=0x2C, hy=0x52, facing=UP) -> `0x0C 01 13 1D`!
    vm.enterRoom("va01_room_0");
    vm.tick(.{ .hero_x = 0x2C * 8, .hero_y = 0x52 * 8, .hero_facing = .up, .scene_ticks = 1 });
    const tent_warp = vm.takeWarp().?;
    try std.testing.expectEqualStrings("va01_room_1", tent_warp.room_id);
    try std.testing.expectEqual(@as(i32, 0x13 * 8), tent_warp.x);
    try std.testing.expectEqual(@as(i32, 0x1D * 8), tent_warp.y);

    // Verify BOTH interactive branches of the REAL Suikoden II opening cutscene (`VA01 Scene 1 ev[10]`):
    // Path A: select Choice 0 ("Let's go outside....") -> sets `story[0] == 0x01`, unlocks controls!
    var jowy_lines: usize = 0;
    var saw_hurry_line = false;
    var saw_opening_choice = false;
    for (0..600) |_| {
        if (journey_state.s2_vm.?.active_choice) |choice| {
            try std.testing.expectEqual(@as(u8, 2), choice.count);
            try std.testing.expect(std.mem.indexOf(u8, choice.options[0], "outside") != null);
            try std.testing.expect(std.mem.indexOf(u8, choice.options[1], "sleep") != null);
            saw_opening_choice = true;
            // Confirm Choice 0 ("Let's go outside....").
            _ = journey_state.tick(.{ .field = .{ .action = true } }, .{});
        } else if (journey_state.s2_vm.?.active_dialogue) |dlg| {
            if (std.mem.eql(u8, dlg.speaker, "Jowy")) {
                jowy_lines += 1;
                try std.testing.expect(dlg.portrait != null);
                if (std.mem.indexOf(u8, dlg.text, "hurry") != null) saw_hurry_line = true;
            }
            _ = journey_state.tick(.{ .field = .{ .action = true } }, .{});
            _ = journey_state.tick(.{ .field = .{ .action = true } }, .{});
        } else {
            _ = journey_state.tick(.{}, .{});
            if ((journey_state.s2_vm.?.story[0] & 1) != 0 and !journey_state.s2_vm.?.controls_locked) break;
        }
    }
    try std.testing.expect(saw_hurry_line);
    try std.testing.expect(saw_opening_choice);
    try std.testing.expect(jowy_lines >= 3);
    try std.testing.expectEqual(@as(u8, 0x01), journey_state.s2_vm.?.story[0]);
    try std.testing.expect(!journey_state.s2_vm.?.controls_locked);

    // Path B: replay from fresh room state and pick Choice 1 ("I'm going to sleep.") via Down + Confirm!
    // Verifies `op 0x29` jumps to label `0xFF 0x01`, Jowy says "Goodnight", and sets `story[0] == 0x21`!
    var vm_sleep = journey.s2_event_runtime.State.init(s2_events);
    vm_sleep.enterRoom("va01_room_1");
    var saw_goodnight = false;
    for (0..600) |step| {
        const ticks: u32 = @intCast(step);
        if (vm_sleep.active_choice != null) {
            vm_sleep.tick(.{ .hero_x = 96, .hero_y = 136, .hero_facing = .down, .direction = .down, .scene_ticks = ticks });
            vm_sleep.tick(.{ .hero_x = 96, .hero_y = 136, .hero_facing = .down, .action = true, .scene_ticks = ticks + 1 });
        } else if (vm_sleep.active_dialogue) |dlg| {
            if (std.mem.indexOf(u8, dlg.text, "Goodnight") != null) saw_goodnight = true;
            vm_sleep.tick(.{ .hero_x = 96, .hero_y = 136, .hero_facing = .down, .action = true, .scene_ticks = ticks });
            vm_sleep.tick(.{ .hero_x = 96, .hero_y = 136, .hero_facing = .down, .action = true, .scene_ticks = ticks + 1 });
        } else {
            vm_sleep.tick(.{ .hero_x = 96, .hero_y = 136, .hero_facing = .down, .scene_ticks = ticks });
            if ((vm_sleep.story[0] & 0x20) != 0) break;
        }
    }
    try std.testing.expect(saw_goodnight);
    try std.testing.expectEqual(@as(u8, 0x21), vm_sleep.story[0]);

    // Trigger real PS1 `ev[13]` (hx=0x48, hy=0x58, facing=UP) -> `0x0C 01 3B 1D` -> automatically routes to `va01_tent_2`!
    vm.enterRoom("va01_room_0");
    vm.tick(.{ .hero_x = 0x48 * 8, .hero_y = 0x58 * 8, .hero_facing = .up, .scene_ticks = 2 });
    const tent2_warp = vm.takeWarp().?;
    try std.testing.expectEqualStrings("va01_tent_2", tent2_warp.room_id);

    // 5. Verify Waterfall Cliff Overlook (VA09) and Genkaku's Dojo / Kyaro Hills (VA05) NPC interactions.
    const va09_idx = pkg.roomIndex("va09_room_0").?;
    const va09_npc = pkg.rooms[va09_idx].npcs[0];
    journey_state.field_state.enterRoom(va09_idx, .{ .x = va09_npc.x, .y = va09_npc.y + 16 });
    _ = journey_state.field_state.tickWithArrival(pkg, .{ .direction = .up, .action = true }, null, .immediate);
    try std.testing.expect(journey_state.field_state.dialogue != null);
    while (journey_state.field_state.dialogue != null) {
        confirmDialogue(&journey_state.field_state, pkg);
    }

    const va05_idx = pkg.roomIndex("va05_room_0").?;
    const nanami = pkg.rooms[va05_idx].npcs[0];
    journey_state.field_state.enterRoom(va05_idx, .{ .x = nanami.x, .y = nanami.y + 16 });
    _ = journey_state.field_state.tickWithArrival(pkg, .{ .direction = .up, .action = true }, null, .immediate);
    try std.testing.expect(journey_state.field_state.dialogue != null);
    while (journey_state.field_state.dialogue != null) {
        confirmDialogue(&journey_state.field_state, pkg);
    }
}
