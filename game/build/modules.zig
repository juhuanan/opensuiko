//! Core data, runtime, platform, compiler-host, and Asset Manager Zig module graph.
const std = @import("std");
const reg = @import("registry.zig");
const Registry = reg.Registry;
const ModSpec = reg.ModSpec;

pub fn register(
    r: *Registry,
    b: *std.Build,
    war_disc: ?std.Build.LazyPath,
    package_content: ?std.Build.LazyPath,
    packaged_resources: []const u8,
) *std.Build.Step.Compile {
    r.addData("war_sound", b.path("src/war/war_sound.zig"));

    const receipt = b.addWriteFiles();
    if (package_content) |content| {
        _ = receipt.addCopyFile(content.path(b, "disc-source.zon"), "disc-source.zon");
    } else {
        _ = receipt.add("disc-source.zon", "");
    }
    r.addData("compiled_disc", receipt.add("binding.zig", "pub const source = @embedFile(\"disc-source.zon\");\n"));

    const rules_dir = if (package_content) |content| dir: {
        const files = b.addWriteFiles();
        inline for (.{ "items.zig", "inn_zon.zig", "duels.zig" }) |name|
            _ = files.addCopyFile(b.path("assets/" ++ name), name);
        inline for (.{ "items.zon", "inn.zon" }) |name|
            _ = files.addCopyFile(content.path(b, "services/" ++ name), name);
        _ = files.addCopyFile(content.path(b, "duel/duels.zon"), "duels.zon");
        break :dir files.getDirectory();
    } else b.path("assets");
    r.addData("item_data", rules_dir.path(b, "items.zig"));
    r.addData("duel_data", rules_dir.path(b, "duels.zig"));
    const data_modules = [_][2][]const u8{
        .{ "compiler_provenance", "assets/compiler_provenance.zig" },
        .{ "inn_content", "src/content/inn.zig" },
        .{ "encounter_content", "src/content/encounters.zig" },
        .{ "character_content", "src/content/characters.zig" },
        .{ "item_tables_content", "src/content/item_tables.zig" },
        .{ "growth_content", "src/content/growth.zig" },
        .{ "magic_content", "src/content/magic.zig" },
        .{ "services_content", "src/content/services.zig" },
        .{ "character_ids", "src/battle_systems/character_ids.zig" },
        .{ "campaign_policies_data", "assets/campaign_policies.zig" },
        .{ "travel_data", "assets/travel.zig" },
        .{ "field_effect_data", "assets/travel/founding_effects.zig" },
        .{ "wheel_data", "assets/travel/kouan_wheel.zig" },
        .{ "item_overload_data", "assets/travel/item_overload.zig" },
        .{ "battle_systems_data", "assets/battle_systems.zig" },
        .{ "combat_systems_data", "assets/combat_systems.zig" },
        .{ "hq_data", "assets/hq.zig" },
        .{ "world_graph_data", "assets/world_graph.zig" },
        .{ "package_host_data", "assets/package_host.zig" },
        .{ "opening_assets", "assets/campaign/opening.zig" },
        .{ "middle_assets", "assets/campaign/middle.zig" },
        .{ "ending_data", "assets/ending_data.zig" },
        .{ "new_game_data", "assets/campaign/new_game_data.zig" },
        .{ "party_data", "assets/party_session/catalogue.zig" },
        .{ "route_data", "assets/routes/region_b_vb6_c.zig" },
        .{ "opening_data", "assets/opening.zig" },
        .{ "audience_data", "assets/opening_audience.zig" },
        .{ "field_events_data", "assets/field_events.zig" },
        .{ "world_data", "assets/world_b.zig" },
        .{ "world_battle_data", "assets/world_b_battle.zig" },
        .{ "world_art_data", "assets/world_art_b.zig" },
        .{ "battle_sin_cos_data", "assets/battle_sin_cos.zig" },
    };
    for (data_modules) |pair| r.addData(pair[0], b.path(pair[1]));
    r.addData("inn_zon", rules_dir.path(b, "inn_zon.zig"));
    r.get("inn_zon").addImport("inn_content", r.get("inn_content"));

    const core_modules = [_]ModSpec{
        .{ "preparation_content", "src/content/preparation.zig", &.{"item_tables_content"} },
        .{ "validation", "src/core/validation.zig", &.{} },
        .{ "content_identity", "src/core/content_identity.zig", &.{} },
        .{ "s2_war_plan", "src/war/s2_deployment.zig", &.{"content_identity"} },
        .{ "s2_status_vram", "src/compiler/psx_vram.zig", &.{} },
        .{ "compiler_shared", "src/compiler/shared.zig", &.{} },
        .{ "s2_ordinary_formations", "src/content/s2_ordinary_formations.zig", &.{} },
        .{ "zon_load", "src/core/zon_load.zig", &.{"content_identity"} },
        .{ "s2_item_catalogue", "src/content/s2_item_catalogue.zig", &.{"zon_load"} },
        .{ "s2_campaign_scope", "src/content/s2_campaign_scope.zig", &.{} },
        .{ "s2_roster_sites", "src/content/s2_roster_sites.zig", &.{ "s2_campaign_scope", "zon_load" } },
        .{ "s2_campaign_graph", "src/content/s2_campaign_graph.zig", &.{ "s2_campaign_scope", "zon_load" } },
        .{ "s2_roster", "src/content/s2_roster.zig", &.{ "s2_roster_sites", "zon_load" } },
        .{ "s2_actor_names", "src/content/s2_actor_names.zig", &.{} },
        .{ "s2_level_growth", "src/content/s2_level_growth.zig", &.{} },
        .{ "s2_title_name_input", "src/content/s2_title_name_input.zig", &.{"s2_actor_names"} },
        .{ "s2_start_party", "src/content/s2_start_party.zig", &.{ "s2_title_name_input", "s2_level_growth", "s2_actor_names", "s2_roster", "s2_item_catalogue", "s2_ordinary_formations", "zon_load" } },
        .{ "s2_merchants", "src/content/s2_merchants.zig", &.{ "zon_load", "s2_item_catalogue" } },
        .{ "s2_duel_wire", "src/content/s2_duel_wire.zig", &.{"zon_load"} },
        .{ "battle_camera_content", "src/content/battle_camera.zig", &.{"zon_load"} },
        .{ "battle_rules", "src/battle/battle_rules.zig", &.{ "validation", "zon_load" } },
        .{ "s2_field_frame_random", "src/content/s2_field_frame_random.zig", &.{"battle_rules"} },
        .{ "campaign_content_zon", "assets/campaign/content_zon.zig", &.{} },
        .{ "audio_route", "src/core/audio_route.zig", &.{ "validation", "zon_load" } },
        .{ "saturn_package", "src/package_host/saturn_package.zig", &.{ "audio_route", "zon_load", "growth_content", "character_content" } },
        .{ "viewport", "src/core/viewport.zig", &.{} },
        .{ "clear_data", "src/saves/clear_data.zig", &.{} },
        .{ "gallery", "src/menu/gallery.zig", &.{"clear_data"} },
        .{ "psp_package", "src/package_host/psp_package.zig", &.{ "zon_load", "gallery", "viewport" } },
        .{ "menu_layout", "src/menu/menu_layout.zig", &.{} },
        .{ "settings", "src/saves/settings.zig", &.{} },
        .{ "journey_clock", "src/journey/journey_frame/clock.zig", &.{} },
        .{ "route_coordinates", "src/world/route_coordinates.zig", &.{} },
        .{ "field_motion", "src/field/field_motion.zig", &.{"zon_load"} },
        .{ "event_runtime", "src/event_runtime.zig", &.{ "field_motion", "route_coordinates", "validation", "zon_load" } },
        .{ "game_state", "src/rpg/game_state.zig", &.{ "event_runtime", "item_data", "validation", "zon_load" } },
        .{ "character", "src/rpg/character.zig", &.{ "game_state", "battle_rules" } },
        .{ "movement_batch", "src/field/movement_batch.zig", &.{} },
        .{ "area_host", "src/area_host/root.zig", &.{ "field_effect_data", "wheel_data", "event_runtime" } },
        .{ "fade", "src/field/field_fade.zig", &.{} },
        .{ "fixed_q12", "src/core/fixed_q12.zig", &.{} },
        .{ "battle_camera", "src/battle/battle_camera.zig", &.{ "battle_camera_content", "battle_sin_cos_data", "fixed_q12" } },
        .{ "hq_state", "src/rpg/hq_state.zig", &.{} },
        .{ "campaign_state", "src/rpg/campaign_state.zig", &.{} },
        .{ "war", "src/war/war.zig", &.{ "zon_load", "war_sound", "s2_war_plan" } },
        .{ "field_dialogue", "src/field/field_dialogue.zig", &.{"field_motion"} },
        .{ "field_movement", "src/field/field_movement.zig", &.{} },
        .{ "field_services", "src/field/field_services.zig", &.{} },
        .{ "field_interaction", "src/field/field_interaction.zig", &.{} },
        .{ "raylib_app", "src/platform/raylib_app.zig", &.{"raylib"} },
        .{ "combat_systems", "src/combat_systems/root.zig", &.{ "validation", "combat_systems_data", "fixed_q12", "zon_load" } },
        .{ "battle_menu", "src/battle/battle_menu.zig", &.{"combat_systems"} },
        .{ "campaign_policies", "src/campaign_policies/root.zig", &.{ "battle_rules", "campaign_policies_data", "validation", "zon_load" } },
        .{ "battle_systems", "src/battle_systems/root.zig", &.{ "character_ids", "battle_rules", "validation", "campaign_policies", "battle_systems_data", "zon_load" } },
        .{ "field", "src/field/field.zig", &.{ "game_state", "field_movement", "field_services", "field_interaction", "field_dialogue", "inn_zon", "inn_content", "validation", "event_runtime", "area_host", "route_coordinates", "zon_load" } },
        .{ "ui_font", "src/core/ui_font.zig", &.{ "field", "zon_load", "field_dialogue" } },
        .{ "ui", "src/platform/ui.zig", &.{ "raylib", "ui_font", "field" } },
        .{ "world", "src/world/world.zig", &.{ "battle_rules", "validation", "world_data", "field", "zon_load" } },
        .{ "save_file", "src/saves/save_file.zig", &.{ "field", "zon_load" } },
        .{ "save_slots", "src/saves/save_slots.zig", &.{"field"} },
        .{ "battle_turn", "src/battle/battle_turn.zig", &.{ "battle_rules", "field" } },
        .{ "battle", "src/battle/battle.zig", &.{ "s2_ordinary_formations", "content_identity", "character", "field", "battle_menu", "validation", "battle_rules", "battle_turn", "battle_camera", "combat_systems", "battle_systems", "zon_load" } },
        .{ "combat_session", "tests/support/combat_session/session.zig", &.{ "content_identity", "battle", "battle_rules", "battle_systems" } },
        .{ "combat_world_gate", "tests/support/combat_session/world_gate.zig", &.{ "combat_session", "battle", "world" } },
        .{ "pause_menu", "src/pause_menu.zig", &.{ "s2_title_name_input", "field", "battle", "audio_route", "settings", "save_slots", "clear_data", "gallery", "viewport", "zon_load" } },
        .{ "world_field", "tests/support/world_field.zig", &.{ "world", "field" } },
        .{ "world_battle", "tests/support/world_battle.zig", &.{ "content_identity", "world", "world_field", "battle", "combat_session", "combat_world_gate", "world_battle_data", "battle_systems", "zon_load" } },
        .{ "world_view", "src/world/world_view.zig", &.{ "world", "field", "world_art_data", "zon_load" } },
        .{ "demo_batch", "tests/support/demo_batch.zig", &.{ "battle", "field", "zon_load" } },
        .{ "dice_presentation", "src/dice/dice_presentation.zig", &.{ "battle_camera", "field_dialogue", "zon_load" } },
        .{ "dice_entry", "src/dice/dice_entry.zig", &.{ "field_dialogue", "dice_presentation" } },
        .{ "scene_population", "src/field/scene_population.zig", &.{ "event_runtime", "validation", "zon_load" } },
        .{ "field_ast", "src/compiler/field_ast.zig", &.{ "event_runtime", "route_coordinates", "scene_population" } },
        .{ "scene_dispatch", "src/field/scene_dispatch.zig", &.{ "scene_population", "event_runtime", "validation", "zon_load" } },
        .{ "field_actors", "src/field/field_actors.zig", &.{ "event_runtime", "field_motion", "scene_population", "validation", "zon_load" } },
        .{ "descriptor_release", "src/field_actor/descriptor_release.zig", &.{"movement_batch"} },
        .{ "hero_descriptor", "src/field_actor/hero_descriptor.zig", &.{"field_motion"} },
        .{ "field_party", "src/field_party/root.zig", &.{ "field", "zon_load" } },
        .{ "field_events", "src/field/field_events.zig", &.{ "content_identity", "field", "event_runtime", "scene_population", "field_motion", "field_actors", "field_dialogue", "movement_batch", "descriptor_release", "hero_descriptor", "scene_dispatch", "field_events_data", "audience_data", "fade", "field_party", "audio_route", "validation", "zon_load" } },
        .{ "new_game", "src/rpg/new_game.zig", &.{ "field", "validation", "zon_load" } },
        .{ "s2_field_isa", "src/content/s2_field_isa/s2_opcode_walk.zig", &.{} },
        .{ "s2_program_args", "src/content/s2_program_args.zig", &.{"s2_field_isa"} },
        .{ "s1_story_runtime", "src/field/s1_story_runtime.zig", &.{ "field", "zon_load" } },
        .{ "s2_event_runtime", "src/s2/s2_event_runtime.zig", &.{ "s2_actor_names", "s2_roster", "field", "validation", "zon_load", "s2_program_args" } },
        .{ "s2_minigames", "src/s2/s2_minigames.zig", &.{"field"} },
        .{ "s2_stage_exchange", "src/content/s2_stage_exchange.zig", &.{ "field", "s2_campaign_graph", "s2_event_runtime", "s2_program_args" } },
        .{ "field_audio", "src/field/field_audio.zig", &.{"zon_load"} },
        .{ "field_presentation", "src/field/field_presentation.zig", &.{ "field", "field_dialogue" } },
        .{ "opening_ledger", "tests/support/campaign/opening_ledger.zig", &.{ "opening_assets", "zon_load" } },
        .{ "recruitment", "src/rpg/recruitment.zig", &.{"character"} },
        .{ "party_session", "src/party_session/session.zig", &.{ "character", "game_state", "field", "recruitment", "combat_systems", "party_data", "validation", "zon_load" } },
        .{ "s2_party_in_worker", "src/s2/s2_party_in_worker.zig", &.{ "s2_actor_names", "field", "party_session", "s2_program_args" } },
        .{ "party_content", "src/rpg/party_content.zig", &.{ "party_session", "zon_load" } },
        .{ "item_ledger", "src/item_ledger/root.zig", &.{ "character", "field", "party_session", "validation", "zon_load" } },
        .{ "route_transitions", "src/world/route_transitions.zig", &.{ "event_runtime", "validation", "route_coordinates", "zon_load" } },
        .{ "travel_modes", "src/travel/travel_modes.zig", &.{ "route_transitions", "event_runtime", "travel_data" } },
        .{ "travel_checkpoint", "tests/support/travel_modes/checkpoint.zig", &.{ "travel_modes", "route_transitions", "event_runtime", "zon_load" } },
        .{ "travel", "src/travel/root.zig", &.{ "validation", "event_runtime", "world", "campaign_policies", "field_actors", "field_motion", "scene_dispatch", "scene_population", "travel_data", "route_coordinates", "route_transitions", "zon_load" } },
        .{ "world_graph", "tests/support/world_graph/root.zig", &.{ "world_graph_data", "validation", "zon_load" } },
        .{ "duel", "src/duel/duel.zig", &.{ "duel_data", "zon_load", "s2_duel_wire" } },
        .{ "optional_game_contracts", "src/optional_games/optional_game_contracts.zig", &.{ "battle_rules", "zon_load" } },
    };
    for (core_modules) |spec| r.add(spec[0], spec[1], spec[2]);

    const compiler = r.addHostExe("suikoden-compiler", "src/compiler/main.zig", &.{
        "character_ids",
        "battle_camera_content",
        "compiler_provenance",
        "field",
        "field_ast",
        "field_events",
        "zon_load",
        "scene_population",
        "event_runtime",
        "route_coordinates",
        "inn_content",
        "encounter_content",
        "character_content",
        "item_tables_content",
        "growth_content",
        "magic_content",
        "preparation_content",
        "services_content",
        "dice_presentation",
        "audio_route",
        "war_sound",
    });

    const war_assets_dir = if (war_disc) |disc_path| dir: {
        const generate = b.addRunArtifact(compiler);
        generate.addArg("war-package");
        const output = generate.addOutputDirectoryArg2("war-candidate", .{ .suffix = "/generated" });
        generate.addFileArg(disc_path);
        break :dir output.path(b, "generated/war");
    } else if (package_content) |content| dir: {
        const files = b.addWriteFiles();
        inline for (.{ "resources.bin", "resources.zon", "scenarios.zon", "content_manifest.zon" }) |name|
            _ = files.addCopyFile(content.path(b, "war/" ++ name), name);
        _ = files.add("resources.zig", packaged_resources);
        inline for (.{ "scenarios.zig", "content_manifest.zig" }) |name|
            _ = files.addCopyFile(b.path("assets/war/" ++ name), name);
        break :dir files.getDirectory();
    } else b.path("assets/war");
    r.addData("war_data", war_assets_dir.path(b, "resources.zig"));
    r.addData("war_scenarios_data", war_assets_dir.path(b, "scenarios.zig"));
    r.addData("war_manifest_data", war_assets_dir.path(b, "content_manifest.zig"));

    const top_modules = [_]ModSpec{
        .{ "hq", "src/hq/root.zig", &.{ "hq_state", "battle", "field", "party_session", "event_runtime", "scene_population", "validation", "campaign_policies", "optional_game_contracts", "hq_data", "zon_load" } },
        .{ "platform_recovery", "src/platform_recovery/root.zig", &.{ "pause_menu", "field_audio", "field", "zon_load" } },
        .{ "journey_manifest", "src/journey/journey_manifest.zig", &.{} },
        .{ "package_host", "src/package_host/host.zig", &.{ "validation", "package_host_data", "hq", "pause_menu", "zon_load", "journey_manifest", "compiled_disc" } },
        .{ "route", "src/journey/route.zig", &.{"field"} },
        .{ "journey_travel", "src/journey/journey_travel.zig", &.{ "field", "world", "travel_modes", "travel", "travel_data" } },
        .{ "journey_roster", "src/journey/journey_roster.zig", &.{ "character", "field", "party_session" } },
        .{ "journey_save", "src/journey/journey_save.zig", &.{ "s2_event_runtime", "battle", "character", "field", "campaign_policies", "pause_menu", "route", "campaign_state", "hq_state", "save_file", "journey_travel", "field_actors", "journey_roster", "zon_load" } },
        .{ "journey_battle", "src/journey/journey_battle.zig", &.{ "character", "battle", "campaign_policies", "field" } },
        .{ "war_session", "src/war/war_session.zig", &.{ "war", "zon_load" } },
        .{ "war_content", "src/war/war_content.zig", &.{ "war_data", "zon_load" } },
        .{ "war_view", "src/war/war_view.zig", &.{ "war", "war_content", "war_data" } },
        .{ "war_view_platform", "src/war/war_view_platform.zig", &.{ "raylib", "war", "war_view", "ui" } },
        .{ "settings_platform", "src/platform/settings_platform.zig", &.{ "raylib", "pause_menu" } },
        .{ "war_audio_platform", "src/war/war_audio_platform.zig", &.{ "raylib", "war_sound", "zon_load" } },
        .{ "war_mode", "src/war/war_mode.zig", &.{ "raylib", "raylib_app", "war", "war_session", "war_content", "war_view", "war_view_platform", "war_audio_platform", "package_host", "settings_platform", "save_file", "war_scenarios_data", "war_manifest_data", "zon_load" } },
        .{ "endings", "src/menu/endings.zig", &.{"zon_load"} },
        .{ "dice_result", "src/dice/dice_result.zig", &.{ "hq", "field_dialogue", "dice_presentation", "dice_entry" } },
        .{ "field_dialogue_view", "src/field/field_dialogue_view.zig", &.{ "validation", "zon_load", "field", "field_dialogue", "ui_font", "field_presentation" } },
        .{ "party_selector_view", "src/menu/party_selector_view.zig", &.{ "field", "party_session", "battle", "field_presentation" } },
        .{ "journey", "src/journey/journey.zig", &.{ "s1_story_runtime", "s2_field_frame_random", "s2_level_growth", "s2_stage_exchange", "s2_party_in_worker", "s2_start_party", "s2_roster", "s2_merchants", "s2_item_catalogue", "s2_minigames", "character", "campaign_state", "hq_state", "hq", "new_game", "s2_event_runtime", "field", "field_events", "field_dialogue", "field_presentation", "field_dialogue_view", "party_selector_view", "ui_font", "battle", "pause_menu", "recruitment", "party_session", "route", "journey_save", "journey_roster", "journey_battle", "audio_route", "item_ledger", "dice_presentation", "dice_entry", "dice_result", "travel_modes", "journey_travel", "item_overload_data", "duel", "war", "war_session", "war_scenarios_data", "endings", "ending_data", "validation", "zon_load" } },
        .{ "duel_presentation", "src/duel/duel_presentation.zig", &.{ "field", "journey" } },
        .{ "journey_content", "src/journey/journey_content.zig", &.{ "s1_story_runtime", "new_game", "s2_start_party", "s2_stage_exchange", "s2_campaign_graph", "s2_roster", "s2_merchants", "s2_item_catalogue", "journey_manifest", "field_dialogue", "pause_menu", "field", "field_events", "s2_event_runtime", "battle", "journey", "journey_battle", "duel_presentation", "ui_font", "item_ledger", "campaign_policies_data", "hq_data", "audio_route", "dice_presentation", "world_view", "zon_load" } },
        .{ "journey_boot", "src/journey/journey_boot.zig", &.{ "clear_data", "field", "battle", "journey", "journey_content", "new_game", "party_content", "package_host", "save_file", "audio_route", "field_audio" } },
        .{ "journey_persistence", "src/journey/journey_persistence.zig", &.{ "journey", "pause_menu" } },
        .{ "dice_view", "src/dice/dice_view.zig", &.{ "raylib", "raylib_app", "journey" } },
        .{ "builtin_shaders", "assets/shaders/builtin.zig", &.{} },
        .{ "shader_plugins", "src/core/shader_plugins.zig", &.{"builtin_shaders"} },
        .{ "post_shader", "src/platform/post_shader.zig", &.{ "raylib", "shader_plugins", "settings" } },
        .{ "platform_views", "src/platform_views.zig", &.{ "raylib", "raylib_app", "field", "battle", "pause_menu", "journey", "journey_boot", "journey_content", "ui", "menu_layout", "battle_camera", "world_view", "world", "audio_route", "war_audio_platform", "battle_menu", "endings", "zon_load" } },
        .{ "journey_frame", "src/journey/journey_frame.zig", &.{ "journey_clock", "journey_content", "field", "battle", "pause_menu", "raylib", "raylib_app", "platform_recovery", "journey_persistence", "journey", "journey_boot", "battle_menu", "audio_route", "ui", "menu_layout", "battle_camera", "world_view", "world", "war_content", "war_view", "war_view_platform", "war_audio_platform", "settings_platform", "war_manifest_data", "endings", "zon_load", "dice_view", "platform_views", "post_shader" } },
        .{ "campaign", "tests/support/campaign/root.zig", &.{ "zon_load", "campaign_content_zon", "opening_ledger", "middle_assets", "journey" } },
    };
    for (top_modules) |spec| r.add(spec[0], spec[1], spec[2]);
    r.get("battle").addImport("party_session", r.get("party_session"));
    r.get("pause_menu").addImport("hq", r.get("hq"));

    r.add("manager_bgr555", "src/manager/bgr555.zig", &.{});
    r.add("manager_library", "src/manager/library.zig", &.{});
    r.add("manager_runner", "src/manager/runner.zig", &.{});
    r.add("manager_state", "src/manager/state.zig", &.{ "battle", "field", "journey_boot", "manager_bgr555" });
    r.add("manager_playground", "src/manager/playground.zig", &.{ "battle", "duel", "journey", "journey_boot", "journey_content", "pause_menu", "s2_event_runtime", "war", "war_scenarios_data", "war_session" });

    return compiler;
}
