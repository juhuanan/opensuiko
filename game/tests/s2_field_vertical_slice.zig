//! Headless runtime integration test for Suikoden II's opening vertical slice
//! (`VA01` Highland Youth Brigade Tent -> Highland Camp -> Mountain Path ->
//! East Cliff Path) executed directly through OpenSuiko's production `field`
//! and `new_game` runtime modules.

const std = @import("std");
const field = @import("field");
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
        \\        .base_stats = .{ .power = 13, .skill = 13, .defense = 13, .speed = 13, .magic = 13, .luck = 14 },
        \\        .weapon_level = 1,
        \\        .rune = null,
        \\        .equipped = .{},
        \\    },
        \\    .story_defaults = .field_programs,
        \\}
    ;

    const parsed = try field.load(allocator, room_zon);
    defer parsed.deinit();
    const pkg = parsed.value;
    try pkg.validateAtlas(96, 48);

    const seed = try new_game.load(allocator, new_game_zon, pkg);
    defer seed.deinit();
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

test "live disc-compiled VA01 field package validates and replays through OpenSuiko field runtime" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const pkg_root = "kit/work/build/s2-candidate/va01_field_pkg";
    var dir = std.Io.Dir.cwd().openDir(io, pkg_root, .{}) catch |err| switch (err) {
        // Optional when the private Suikoden II disc package hasn't been compiled in this checkout.
        error.FileNotFound => return,
        else => return err,
    };
    defer dir.close(io);

    const room_bytes = try dir.readFileAlloc(io, "room.zon", allocator, .limited(field.Package.max_file_size));
    defer allocator.free(room_bytes);
    const parsed = try field.load(allocator, room_bytes);
    defer parsed.deinit();
    const pkg = parsed.value;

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

    const seed_bytes = try dir.readFileAlloc(io, new_game.Config.path, allocator, .limited(new_game.Config.max_bytes));
    defer allocator.free(seed_bytes);
    const seed = try new_game.load(allocator, seed_bytes, pkg);
    defer seed.deinit();
    try std.testing.expectEqualStrings("Riou", seed.value.default_name);
    try std.testing.expectEqual(@as(u16, 24), seed.value.hero.member.max_hp);

    var hero_members = [_]field.game_state.Member{seed.value.hero.member};
    var state = field.State.init(pkg, .{ .party = .init(&hero_members), .money = seed.value.money });
    try std.testing.expectEqualStrings("va01_room_1", pkg.rooms[state.room].id);

    // 1. Talk to Jowy inside Youth Brigade Tent (3 real VA01.BIN dialogue pages!).
    _ = state.tickWithArrival(pkg, .{ .direction = .up, .action = true }, null, .immediate);
    try std.testing.expect(state.dialogue != null);
    confirmDialogue(&state, pkg);
    confirmDialogue(&state, pkg);
    confirmDialogue(&state, pkg);
    try std.testing.expect(state.dialogue == null);

    // 2. Walk south through the real Tent 0 doorway (py=224) into va01_room_0 ("Highland Camp")!
    var reached_camp = false;
    for (0..16) |_| {
        const u = stepDirection(&state, pkg, .down);
        if (u.room_entered != null) {
            reached_camp = true;
            break;
        }
    }
    try std.testing.expect(reached_camp);
    try std.testing.expectEqualStrings("va01_room_0", pkg.rooms[state.room].id);

    // 3. Talk to Captain Rowd in Highland Camp (3 real VA01.BIN surprise-attack dialogue pages!).
    _ = state.tickWithArrival(pkg, .{ .direction = .right, .action = true }, null, .immediate);
    try std.testing.expect(state.dialogue != null);
    confirmDialogue(&state, pkg);
    confirmDialogue(&state, pkg);
    confirmDialogue(&state, pkg);
    try std.testing.expect(state.dialogue == null);
}
