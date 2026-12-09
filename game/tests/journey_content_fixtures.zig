const std = @import("std");
const content = @import("journey_content");
const journey = @import("journey");
const battle = @import("battle");
const field = @import("field");
const runtime = @import("event_runtime");

const compact_room_width = 304;
const compact_room_height = 224;

pub const field_events_path = "battle/field_events.zon";

pub const opening_rooms = [_][]const u8{ "test_route_start", "test_route_dungeon", "test_route_palace", "vb6_inn" };

pub fn fixtures(io: std.Io, directory: std.Io.Dir) !void {
    try directory.createDir(io, "battle", .default_dir);
    try directory.writeFile(io, .{ .sub_path = "room.zon", .data = @embedFile("fixtures/journey_room.zon") });
    try directory.writeFile(io, .{ .sub_path = "battle/trial.zon", .data = @embedFile("fixtures/journey_battle.zon") });
    const journey_text = try std.mem.replaceOwned(u8, std.testing.allocator, @embedFile("fixtures/journey.zon"), "\"battle/trial.json\"", "\"battle/trial.zon\"");
    defer std.testing.allocator.free(journey_text);
    try directory.writeFile(io, .{ .sub_path = "journey.zon", .data = journey_text });
}

pub fn writeWindowSound(io: std.Io, directory: std.Io.Dir) !void {
    try directory.createDirPath(io, "audio/sfx");
    try directory.writeFile(io, .{ .sub_path = "audio/sfx/battle_sfx.zon", .data =
        \\.{ .schema = "suikoden-battle-sfx/1", .sample_rate = 44100, .cues = .{ .{ .id = 1281, .path = "0501.wav", .frames = 1, .sha256 = "0000000000000000000000000000000000000000000000000000000000000000", .bank = 0, .program = 0, .note = 60, .retrigger = false } } }
    });
}

pub fn writeFieldBattle(io: std.Io, directory: std.Io.Dir, encounter: []const u8, variant: enum { silent, escape_branch, terminal_defeat, dialogue, motion, portrait, choice, scene, join, opening_battle, hero_track, compact_hero_track, scenery, facilities }) !void {
    const hash = "0000000000000000000000000000000000000000000000000000000000000000";
    const compact = variant == .compact_hero_track;
    const with_hero_track = variant == .hero_track or compact;
    const with_dialogue = variant != .silent and variant != .escape_branch and variant != .terminal_defeat and variant != .scenery and variant != .facilities and !with_hero_track;
    if (with_dialogue) try writeWindowSound(io, directory);
    const with_portrait = variant == .portrait;
    const with_motion = variant == .motion or with_portrait;
    const with_choice = variant == .choice or variant == .scene or variant == .join or variant == .opening_battle;
    const approach = [_]runtime.Command{
        .{ .kind = .align_hero, .x = 272, .y = 200 },
        .{ .kind = .pan, .dx = 1, .dy = -2, .updates = 12 },
        .{ .kind = .align_hero, .x = 264, .y = 200 },
    };
    const open = [_]runtime.Command{
        .{ .kind = .open_box, .box = 0, .requires = if (with_motion) .{ .kind = .alignment, .id = "alignment" } else .{ .kind = .box_closed, .id = "box_0" } },
    };
    const portrait_commands = [_]runtime.Command{
        .{ .kind = .start_or_wait_dialogue, .box = 0, .code = 42, .wait = .{ .kind = .speaker_prefix, .id = "box_0" } },
        .{ .kind = .start_or_wait_dialogue, .box = 0, .code = 8 },
        .{ .kind = .start_or_wait_dialogue, .box = 0, .code = 124 },
    };
    const body = [_]runtime.Command{
        .{ .kind = .text, .box = 0, .text = "test_warning", .wait = .{ .kind = .text, .id = "test_warning" } },
        .{ .kind = .wait_for_accept },
        .{ .kind = .close_box, .box = 0 },
    };
    const exit_pan = [_]runtime.Command{.{ .kind = .pan, .dx = -1, .dy = 1, .updates = 28 }};
    const battle_commands = [_]runtime.Command{
        .{ .kind = .story_or, .flag = .{ .id = "scenario_0001", .mask = 2 } },
        .{ .kind = .delay, .updates = 2, .wait = .{ .kind = .delay, .id = "delay" } },
        .{ .kind = .battle, .battle = encounter, .requires = if (with_dialogue) .{ .kind = .event_flags_low2, .id = "dialogue_flags" } else null },
        .{ .kind = .story_or, .flag = .{ .id = "scenario_0001", .mask = 1 } },
        .{ .kind = .end_stream },
    };
    var escape_branch = battle_commands[0 .. battle_commands.len - 1].* ++ [_]runtime.Command{
        .{ .kind = .jump, .target = 6 },
        .{ .kind = .story_or, .flag = .{ .id = "scenario_0001", .mask = 8 } },
        .{ .kind = .end_stream },
    };
    escape_branch[2].escape_target = escape_branch.len - 1;
    escape_branch[2].defeat_target = escape_branch.len - 2;
    var terminal_defeat = battle_commands;
    terminal_defeat[2].defeat_ends_run = true;
    const dialogue_battle = open ++ body ++ battle_commands;
    const motion_battle = approach ++ open ++ body ++ exit_pan ++ battle_commands;
    const portrait_battle = approach ++ open ++ portrait_commands ++ body ++ [_]runtime.Command{
        .{ .kind = .actor_transition, .actor = "hero", .transition = 1 },
    } ++ exit_pan ++ battle_commands;
    const portrait_start = approach.len + open.len;
    const choice_prelude = open ++ [_]runtime.Command{
        body[0],
        .{ .kind = .choice, .box = 0, .options = 2 },
        .{ .kind = .close_box, .box = 0 },
    };
    const battle_arm = [_]runtime.Command{.{ .kind = .wait_boxes }} ++ battle_commands[0 .. battle_commands.len - 1].*;
    const alternate = choice_prelude.len + 1 + battle_arm.len + 1;
    const choice_battle = choice_prelude ++ [_]runtime.Command{
        .{ .kind = .branch_choice, .target = alternate },
    } ++ battle_arm ++ [_]runtime.Command{
        .{ .kind = .jump, .target = alternate + 2 },
        .{ .kind = .align_hero, .x = 272, .y = 200 },
        .{ .kind = .wait_boxes },
        .{ .kind = .end_stream, .requires = .{ .kind = .alignment, .id = "alignment" } },
    };
    var optional_exit = choice_battle ++ [_]runtime.Command{
        .{ .kind = .room_transition, .destination = "vb6_village", .x = 400, .y = 264 },
    };
    optional_exit[alternate - 1].target = optional_exit.len - 1;
    var opening_battle = choice_battle;
    for (&opening_battle) |*command| if (command.kind == .battle) {
        command.escape_target = opening_battle.len - 1;
    };
    var scene = choice_battle;
    for (&scene) |*command| {
        if (command.kind == .battle) command.* = if (variant == .join)
            .{ .kind = .party_join, .character = "gremio" }
        else
            .{ .kind = .align_hero, .x = 264, .y = 208 };
    }
    scene[scene.len - 1] = if (variant == .scene)
        .{ .kind = .room_transition, .destination = "vb6_inn", .x = 248, .y = 208 }
    else
        .{ .kind = .room_transition, .destination = "vb6_village", .x = 400, .y = 264, .arrival_facing = .left };
    const scene_with_sound = scene[0 .. scene.len - 1].* ++ [_]runtime.Command{
        .{ .kind = .actor_transition, .actor = "test_guard", .transition = 3 },
        .{ .kind = .queue_track, .track = "guard_walk" },
        .{ .kind = .wait_tracks },
        .{ .kind = .play_sound, .cue = 0x501 },
        .{ .kind = .fade_out, .blend_mode = 2, .draw_slot = 10, .wait = .{ .kind = .fade, .id = "fade" } },
        .{ .kind = .area_action, .area = .{ .kind = .room_flag, .bits = 4 } },
        scene[scene.len - 1],
    };
    const joining_scene = scene[0 .. scene.len - 1].* ++ [_]runtime.Command{
        .{ .kind = .rune_grant, .character = "hero", .rune = "water" },
        .{ .kind = .inventory_edit, .character = "hero", .inventory = .{ .give = "antitoxin", .failure_target = scene.len + 2 } },
        .{ .kind = .story_or, .flag = .{ .id = "scenario_0001", .mask = 8 } },
        .{ .kind = .inventory_edit, .character = "hero", .inventory = .{ .take = "medicine", .give = "needle", .failure_target = scene.len + 3 } },
        .{ .kind = .inventory_edit, .character = "gremio", .inventory = .{ .give = "antitoxin", .failure_target = scene.len + 4 } },
        .{ .kind = .party_leave, .character = "gremio" },
        .{ .kind = .party_join, .character = "pahn" },
        .{ .kind = .shared_inventory_edit, .inventory = .{ .give = "fire_crystal", .failure_target = scene.len + 10 } },
        .{ .kind = .shared_inventory_edit, .inventory = .{ .take = "fire_crystal", .give = "water_crystal", .failure_target = scene.len + 10 } },
        .{ .kind = .shared_inventory_edit, .inventory = .{ .take = "fire_crystal", .give = "wind_crystal", .failure_target = scene.len + 10 } },
        .{ .kind = .story_or, .flag = .{ .id = "scenario_0001", .mask = 8 } },
        .{ .kind = .rune_grant, .character = "gremio", .rune = "wind" },
        scene[scene.len - 1],
    };
    var packet: content.BattleRooms.Packet = .{
        .schema = content.BattleRooms.current_schema,
        .opening_battles = if (variant == .opening_battle) &.{.{ .room = "vb6_inn", .program = "test_guard" }} else &.{},
        .rooms = &.{.{
            .room = "vb6_inn",
            .dialogue = if (with_dialogue) .{
                .schema = if (with_portrait) "suikoden-field-dialogue/8" else "suikoden-field-dialogue/7",
                .content_sha256 = hash,
                .allow_substitution = variant == .scene,
                .anchors = &.{.{ .program = "test_guard", .command = if (with_motion) approach.len else 0, .box = 0, .point = .{ .x = 264, .y = 208 } }},
                .texts = &.{
                    .{ .id = "test_warning", .tokens = if (with_choice)
                        &.{ .{ .kind = .glyph, .text = "G" }, .{ .kind = .glyph, .text = "o" }, .{ .kind = .newline }, if (variant == .scene) .{ .kind = .player_name } else .{ .kind = .glyph, .text = "R" } }
                    else
                        &.{ .{ .kind = .glyph, .text = "G" }, .{ .kind = .glyph, .text = "o" } } },
                    .{ .id = "test_name", .tokens = &.{.{ .kind = .glyph, .text = "R" }} },
                },
                .prefixes = if (with_portrait) &.{
                    .{ .program = "test_guard", .command = portrait_start, .box = 0, .text = 1, .image = 0 },
                    .{ .program = "test_guard", .command = portrait_start + 1, .box = 0, .image = 1 },
                    .{ .program = "test_guard", .command = portrait_start + 2, .box = 0, .image = 2 },
                } else &.{},
                .images = if (with_portrait) &.{
                    .{ .id = "guard_portrait", .character = 42, .width = 64, .height = 64, .plane_sha256 = hash, .palette_sha256 = hash, .domain = .room, .atlas_rect = .{ .x = 80, .y = 16, .w = 64, .h = 64 } },
                    .{ .id = "hero_portrait", .character = 8, .width = 64, .height = 64, .plane_sha256 = hash, .palette_sha256 = hash, .atlas_rect = .{ .x = 144, .y = 16, .w = 64, .h = 64 } },
                    .{ .id = "absent_portrait", .character = 124, .width = 64, .height = 64, .plane_sha256 = hash, .palette_sha256 = hash, .atlas_rect = .{ .x = 208, .y = 16, .w = 64, .h = 64 } },
                } else &.{},
                .descriptor_changes = &.{},
                .configuration = @splat(.{ .normal_pace = 3, .pressed_pace = 1 }),
                .default_speed = .normal,
            } else null,
            .population = .{
                .schema = "suikoden-scene-population/2",
                .id = "test_room_population",
                .content_sha256 = hash,
                .source = .{ .file = "authored_fixture", .lba = 0, .size = 1, .sha256 = hash, .room = 0 },
                .coordinate_contract = .{
                    .source_units = "half_cell",
                    .pixel_units = "pixel",
                    .source_to_pixel = "pixel = source * 8",
                    .axes = "x_right_y_down",
                    .origin = "room_top_left",
                    .source_coordinate_max = 255,
                    .pixel_coordinate_max = 2040,
                    .room_half_width = if (compact) compact_room_width / 8 else 48,
                    .room_half_height = if (compact) compact_room_height / 8 else 32,
                },
                .duplicate_policy = "preserve_source_records",
                .story_values = &.{.{ .id = "scenario_0001", .storage = .scenario, .byte_index = 1 }},
                .programs = &.{.{ .id = "test_guard", .namespace = "suikoden-event-ir/1", .content_id = "test_room_events" }},
                .entities = &.{.{
                    .id = "test_guard_owner",
                    .source_order = 0,
                    .record_role = .event,
                    .population_candidate = false,
                    .source_character_id = null,
                    .resource_id = null,
                    .resource_domain = null,
                    .position = .{ .source_x = 0, .source_y = 0, .x = 0, .y = 0, .placement = .not_applicable },
                    .classification = .{ .pointer_state = .null, .terms = &.{} },
                    .event_selection = .{ .pointer_state = .present, .terms = &.{
                        .{ .kind = .story_mask_clear, .flag = .{ .id = "scenario_0001", .mask = 2 } },
                        .{ .kind = .coordinate_range, .coordinate = .{ .axis = .x, .first = 32, .last = 32 } },
                        .{ .kind = .coordinate_range, .coordinate = .{ .axis = .y, .first = 26, .last = 26 } },
                    } },
                    .trigger = .ordinary,
                    .initialization_order = null,
                    .event = .{ .reference = "test_guard_stream", .status = .resolved, .program_id = "test_guard" },
                }},
            },
            .content = .{
                .schema = "suikoden-event-ir/1",
                .id = "test_room_events",
                .content_sha256 = hash,
                .story_values = &.{.{ .id = "scenario_0001", .storage = .scenario, .byte_index = 1, .initial = if (variant == .scene) 0 else 4 }},
                .texts = if (with_dialogue) &.{
                    .{ .id = "test_warning", .tokens = if (with_choice)
                        &.{ .{ .kind = .glyph, .text = "G" }, .{ .kind = .glyph, .text = "o" }, .{ .kind = .newline }, if (variant == .scene) .{ .kind = .player_name } else .{ .kind = .glyph, .text = "R" } }
                    else
                        &.{ .{ .kind = .glyph, .text = "G" }, .{ .kind = .glyph, .text = "o" } } },
                    .{ .id = "test_name", .tokens = &.{.{ .kind = .glyph, .text = "R" }} },
                } else &.{},
                .tracks = if (with_hero_track) &.{
                    .{ .id = "cross_room", .actor = "hero", .commands = &.{
                        .{ .kind = .move, .direction = .right, .cells = 2 },
                        .{ .kind = .finish },
                    } },
                    .{ .id = "turn_corner", .actor = "hero", .commands = &.{
                        .{ .kind = .move, .direction = .down, .cells = 1 },
                        .{ .kind = .finish },
                    } },
                } else &.{},
                .programs = &.{.{
                    .id = "test_guard",
                    .entry = .ordinary,
                    .entity = 0,
                    .trigger = .none,
                    .conditions = &.{.{ .kind = .story_mask_set, .flag = .{ .id = "scenario_0001", .mask = 4 } }},
                    .commands = switch (variant) {
                        .silent => &battle_commands,
                        .escape_branch => &escape_branch,
                        .terminal_defeat => &terminal_defeat,
                        .dialogue => &dialogue_battle,
                        .motion => &motion_battle,
                        .portrait => &portrait_battle,
                        .choice => &optional_exit,
                        .opening_battle => &opening_battle,
                        .scene => &scene_with_sound,
                        .join => &joining_scene,
                        .scenery => &.{
                            .{ .kind = .continue_tick },
                            .{ .kind = .scenery_stage, .scenery_object = 0 },
                            .{ .kind = .scenery_append, .scenery_object = 1 },
                            .{ .kind = .scenery_stage, .scenery_object = 2 },
                            .{ .kind = .end_stream },
                        },
                        .facilities => &.{
                            .{ .kind = .service, .facility = .save_point },
                            .{ .kind = .end_stream },
                        },
                        .hero_track, .compact_hero_track => &.{
                            .{ .kind = .queue_track, .track = "cross_room" },
                            .{ .kind = .wait_tracks },
                            .{ .kind = .queue_track, .track = "turn_corner" },
                            .{ .kind = .wait_tracks },
                            .{ .kind = .story_or, .flag = .{ .id = "scenario_0001", .mask = 2 } },
                            .{ .kind = .end_stream },
                        },
                    },
                }},
            },
        }},
    };
    var room = packet.rooms[0];
    const secondary_exit = "test_secondary_exit";
    var programs = [_]runtime.Program{ room.content.programs[0], room.content.programs[0] };
    var join_programs: [3]runtime.Program = undefined;
    var references = [_]@TypeOf(room.population.programs[0]){ room.population.programs[0], room.population.programs[0] };
    var entities = [_]@TypeOf(room.population.entities[0]){ room.population.entities[0], room.population.entities[0] };
    var scenery_entities: [3]@TypeOf(entities[0]) = undefined;
    var terms = [_]@TypeOf(entities[1].event_selection.terms[0]){ entities[1].event_selection.terms[0], entities[1].event_selection.terms[1], entities[1].event_selection.terms[2] };
    const interaction_terms = [_]@TypeOf(terms[0]){ terms[0], .{ .kind = .interaction } };
    if (variant == .facilities) {
        room.content.schema = runtime.schema;
        room.population.schema = "suikoden-scene-population/4";
        programs[0].trigger = .interaction;
        programs[1] = .{ .id = "test_storage_counter", .entry = .ordinary, .entity = 1, .trigger = .interaction, .commands = &.{
            .{ .kind = .service, .facility = .storage },
            .{ .kind = .end_stream },
        } };
        for (&references, &entities, programs, [2]i32{ 264, 240 }, 0..) |*reference, *entity, program, x, i| {
            reference.namespace = room.content.schema;
            reference.id = program.id;
            entity.id = program.id;
            entity.source_order = @intCast(i);
            entity.trigger = .interaction;
            entity.position = .{ .source_x = @intCast(@divExact(x, 8)), .source_y = 26, .x = x, .y = 208, .placement = .placed };
            entity.classification = .{ .pointer_state = .present, .terms = &.{} };
            entity.event_selection.terms = &.{.{ .kind = .interaction }};
            entity.event = .{ .reference = program.id, .status = .resolved, .program_id = program.id };
        }
        room.content.programs = &programs;
        room.population.programs = &references;
        room.population.entities = &entities;
        packet.rooms = (&room)[0..1];
    }
    if (variant == .scenery) {
        const pose: field.Frame = .{ .rect = .{ .x = 0, .y = 0, .w = 8, .h = 8 }, .anchor_x = 4, .anchor_y = 8, .ticks = 1 };
        const visitor = "test_visitor";
        room.actors = &.{.{ .id = visitor, .entity = 2, .poses = @splat(pose) }};
        room.content.actors = &.{.{ .id = visitor }};
        room.content.schema = runtime.schema;
        room.content.forward_branches = true;
        room.population.schema = "suikoden-scene-population/4";
        programs[0].trigger = .interaction;
        programs[1] = .{ .id = "test_room_setup", .entry = .initialization, .entity = 1, .trigger = .none, .commands = &.{
            .{ .kind = .continue_tick },
            .{ .kind = .story_or, .flag = .{ .id = "scenario_0001", .mask = 8 } },
            .{ .kind = .place_actor, .actor = visitor, .x = 288, .y = 184, .if_actor_constructed = true },
            .{ .kind = .actor_motion, .actor = visitor, .value = 0, .if_actor_constructed = true },
            .{ .kind = .actor_transition, .actor = visitor, .transition = 3, .if_actor_constructed = true },
            .{ .kind = .scenery_append, .scenery_object = 1 },
            .{ .kind = .yield_tick },
            .{ .kind = .end_stream },
        } };
        references[0].namespace = room.content.schema;
        references[1] = references[0];
        references[1].id = programs[1].id;
        entities[0].trigger = .interaction;
        entities[0].position = .{ .source_x = 32, .source_y = 26, .x = 256, .y = 208, .placement = .placed };
        entities[0].classification = .{ .pointer_state = .present, .terms = &.{} };
        entities[0].event_selection.terms = &interaction_terms;
        entities[1].source_order = 1;
        entities[1].id = "test_room_setup_owner";
        entities[1].record_role = .initialization;
        entities[1].trigger = .initialization;
        entities[1].initialization_order = 0;
        entities[1].event_selection.terms = &.{};
        entities[1].event = .{ .reference = "test_room_setup_stream", .status = .resolved, .program_id = programs[1].id };
        room.content.programs = &programs;
        room.population.programs = &references;
        scenery_entities = entities ++ [_]@TypeOf(entities[0]){.{
            .id = "test_visitor_owner",
            .source_order = 2,
            .record_role = .character,
            .population_candidate = true,
            .source_character_id = 42,
            .resource_id = visitor,
            .resource_domain = .area_character_context,
            .position = .{ .source_x = 32, .source_y = 23, .x = 256, .y = 184, .placement = .placed },
            .classification = .{ .pointer_state = .present, .terms = &.{.{ .kind = .story_mask_set, .flag = .{ .id = "scenario_0001", .mask = 8 } }} },
            .event_selection = .{ .pointer_state = .null, .terms = &.{} },
            .trigger = .ordinary,
            .initialization_order = null,
            .event = .{ .reference = "test_visitor_stream", .status = .source_only, .program_id = null },
        }};
        room.population.entities = &scenery_entities;
        packet.rooms = (&room)[0..1];
    }
    if (variant == .opening_battle or variant == .escape_branch) {
        programs[0].entity = 1;
        if (variant == .opening_battle) {
            programs[0].trigger = .area_entry;
            entities[0].trigger = .area_entry;
            entities[0].event_selection.terms = &.{};
        }
        entities[1] = entities[0];
        entities[1].source_order = 1;
        entities[0].id = "test_source_only_owner";
        entities[0].event = .{ .reference = "test_source_only_stream", .status = .source_only, .program_id = null };
        room.content.programs = programs[0..1];
        room.population.entities = &entities;
        packet.rooms = (&room)[0..1];
    }
    if (variant == .scene) {
        room.actors = &.{.{ .id = "test_guard", .entity = 0, .poses = .{
            .{ .rect = .{ .x = 0, .y = 0, .w = 8, .h = 8 }, .anchor_x = 4, .anchor_y = 8, .ticks = 1 },
            .{ .rect = .{ .x = 8, .y = 0, .w = 8, .h = 8 }, .anchor_x = 4, .anchor_y = 8, .ticks = 1 },
            .{ .rect = .{ .x = 16, .y = 0, .w = 8, .h = 8 }, .anchor_x = 4, .anchor_y = 8, .ticks = 1 },
            .{ .rect = .{ .x = 24, .y = 0, .w = 8, .h = 8 }, .anchor_x = 4, .anchor_y = 8, .ticks = 1 },
        } }};
        room.content.actors = &.{.{ .id = "test_guard" }};
        room.content.tracks = &.{.{ .id = "guard_walk", .actor = "test_guard", .commands = &.{
            .{ .kind = .move, .direction = .right, .cells = 1 },
            .{ .kind = .move, .direction = .down, .cells = 1 },
            .{ .kind = .move, .direction = .right, .cells = 1 },
            .{ .kind = .finish },
        } }};
        programs[0].trigger = .interaction;
        programs[0].selection = &.{
            .{ .kind = .party_contains, .index = 8 },
            .{ .kind = .party_absent, .index = 1 },
        };
        entities[0].trigger = .interaction;
        entities[0].record_role = .character;
        entities[0].population_candidate = true;
        entities[0].source_character_id = 42;
        entities[0].resource_id = "test_guard";
        entities[0].resource_domain = .area_character_context;
        entities[0].position = .{ .source_x = 34, .source_y = 26, .x = 272, .y = 208, .placement = .placed };
        entities[0].classification = .{ .pointer_state = .present, .terms = &.{} };
        entities[0].event_selection.terms = &interaction_terms;
        programs[1] = .{ .id = "test_room_setup", .entry = .initialization, .entity = 1, .trigger = .none, .commands = &.{
            .{ .kind = .continue_tick },
            .{ .kind = .story_or, .flag = .{ .id = "scenario_0001", .mask = 4 } },
            .{ .kind = .story_andnot, .flag = .{ .id = "scenario_0001", .mask = 1 } },
            .{ .kind = .area_action, .area = .{ .kind = .room_flag, .bits = 2 } },
            .{ .kind = .yield_tick },
            .{ .kind = .story_or, .flag = .{ .id = "scenario_0001", .mask = 8 } },
            .{ .kind = .end_stream },
        } };
        references[1].id = programs[1].id;
        entities[1].id = "test_room_setup_owner";
        entities[1].source_order = 1;
        entities[1].record_role = .initialization;
        entities[1].trigger = .initialization;
        entities[1].initialization_order = 0;
        entities[1].event_selection.terms = &.{};
        entities[1].event.reference = "test_room_setup_stream";
        entities[1].event.program_id = programs[1].id;
        room.content.programs = &programs;
        room.population.programs = &references;
        room.population.entities = &entities;
        packet.rooms = (&room)[0..1];
    }
    if (variant == .join) {
        programs[0].selection = &.{
            .{ .kind = .hero_x_strict, .min = 31, .max = 33 },
            .{ .kind = .hero_y_inclusive, .min = 26, .max = 26 },
            .{ .kind = .pressed_mask, .mask = 0x4000 },
            .{ .kind = .room_mask_set, .mask = 2 },
            .{ .kind = .room_mask_clear, .mask = 4 },
        };
        entities[0].event_selection.terms = entities[0].event_selection.terms[0..1];
        programs[1].id = secondary_exit;
        programs[1].entity = 1;
        programs[1].commands = scene[scene.len - 1 ..];
        references[1].id = secondary_exit;
        entities[1].id = "test_secondary_exit_owner";
        entities[1].source_order = 1;
        entities[1].event.reference = "test_secondary_exit_stream";
        entities[1].event.program_id = secondary_exit;
        terms[1].coordinate.?.first = 33;
        terms[1].coordinate.?.last = 33;
        entities[1].event_selection.terms = &terms;
        join_programs = programs ++ [_]runtime.Program{.{
            .id = "test_unused_join",
            .entry = .ordinary,
            .entity = 2,
            .trigger = .none,
            .commands = &.{ .{ .kind = .party_join, .character = "cleo" }, .{ .kind = .end_stream } },
        }};
        room.content.programs = &join_programs;
        room.population.programs = &references;
        room.population.entities = &entities;
        packet.rooms = (&room)[0..1];
        packet.opening_route = .{
            .dungeon = opening_rooms[1],
            .palace = opening_rooms[2],
            .first_town = opening_rooms[3],
            .initial_party = &.{ "gremio", "pahn" },
        };
        packet.opening_world_exits = &.{ .{ .room = "vb6_inn", .program = secondary_exit }, .{ .room = "vb6_inn", .program = "test_guard" } };
    }
    const bytes = try @import("zon_load").stringifyExactAlloc(std.testing.allocator, packet);
    defer std.testing.allocator.free(bytes);
    try directory.writeFile(io, .{ .sub_path = field_events_path, .data = bytes });
}

pub fn waitForBattleMenu(state: *journey.State) !void {
    for (0..battle.entrance.cursor_at) |_| {
        if (state.combat.phase != .entering) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expectEqual(.battle_menu, state.combat.phase);
}
