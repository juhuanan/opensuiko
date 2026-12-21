//! Headless runtime, world, campaign, compiler, platform-port, and S2 test suites.
const std = @import("std");
const reg = @import("registry.zig");
const Registry = reg.Registry;

pub fn register(
    r: *Registry,
    b: *std.Build,
    raylib: *std.Build.Dependency,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    test_step: *std.Build.Step,
    campaign_test: *std.Build.Step,
    compiler: *std.Build.Step.Compile,
    install_deps: []const []const u8,
) void {
    // Core, world, and domain test suites.
    _ = r.addTest(test_step, "src/journey/journey_frame/clock.zig", &.{}, false);
    _ = r.addTest(test_step, "src/core/fixed_q12.zig", &.{}, false);
    const world_filter = b.option([]const u8, "world-test-filter", "Run matching world tests only");
    const world_test_deps: []const []const u8 = &.{ "world", "field", "world_field", "world_battle", "battle", "world_view", "field_events", "party_session", "party_data", "route_transitions", "travel_modes", "travel_checkpoint", "route_data", "journey", "pause_menu", "campaign_policies", "combat_session", "character", "zon_load" };
    const world_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/world.zig"),
            .target = target,
            .optimize = optimize,
            .imports = r.imports(world_test_deps),
        }),
        .filters = if (world_filter orelse r.test_filter) |filter| &.{filter} else &.{},
    });
    const world_run = b.addRunArtifact(world_tests);
    b.step("test-world", "Check source world traversal and encounter boundaries without media").dependOn(&world_run.step);
    r.registerTestFile("tests/world.zig", &world_run.step);
    if (r.addFocusedDomains(&.{
        "tests/battle_commander.zig",
        "tests/battle_enemy_area_magic.zig",
        "tests/battle_enemy_regional.zig",
        "tests/battle_enemy_wave.zig",
        "tests/battle_holly_fairy.zig",
        "tests/battle_rabbit.zig",
        "tests/world_battle_actors.zig",
        "tests/world_battles.zig",
        "tests/world_rendering.zig",
        "tests/world_traversal.zig",
    }, world_test_deps, false)) |domain| {
        domain.filters = world_tests.filters;
    }

    const event_test_deps: []const []const u8 = &.{ "event_runtime", "field_motion", "field_actors", "wheel_data", "zon_load" };
    _ = r.addTest(test_step, "tests/event_runtime.zig", event_test_deps, true);
    _ = r.addFocusedDomains(&.{
        "tests/event_dialogue.zig",
        "tests/event_playback.zig",
        "tests/event_transactions.zig",
        "tests/event_validation.zig",
        "tests/event_wheel.zig",
    }, event_test_deps, true);
    _ = r.addTest(test_step, "tests/scene_population.zig", &.{ "scene_population", "event_runtime", "pause_menu", "zon_load" }, true);
    _ = r.addTest(test_step, "tests/duel.zig", &.{ "duel", "zon_load" }, false);
    _ = r.addTest(test_step, "tests/room_package.zig", &.{ "field", "save_file", "pause_menu" }, false);
    const journey_content_test_deps: []const []const u8 = &.{ "journey_content", "journey", "battle", "field", "party_content", "party_session", "party_data", "journey_boot", "event_runtime", "ui_font", "pause_menu", "opening_data", "zon_load" };
    _ = r.addTest(test_step, "tests/journey_content.zig", journey_content_test_deps, false);
    _ = r.addFocusedDomains(&.{
        "tests/journey_content_battles.zig",
        "tests/journey_content_dialogue.zig",
        "tests/journey_content_field.zig",
        "tests/journey_content_loading.zig",
        "tests/journey_content_modes.zig",
    }, journey_content_test_deps, false);
    _ = r.addTest(test_step, "tests/root.zig", &.{ "battle_menu", "field", "field_motion", "battle", "save_file", "pause_menu", "journey", "journey_clock", "party_session", "party_data", "demo_batch", "audio_route", "ui_font", "battle_camera", "dice_presentation", "campaign", "campaign_policies_data", "zon_load" }, false);
    _ = r.addFocusedDomains(&.{
        "tests/battle_actor_camera.zig",
        "tests/battle_actor_commander.zig",
        "tests/battle_actor_effects.zig",
        "tests/battle_actor_lifecycle.zig",
        "tests/battle_actor_movement.zig",
        "tests/battle_actor_projectiles.zig",
        "tests/battle_actor_rabbit.zig",
        "tests/battle_actor_runes.zig",
        "tests/battle_actor_status.zig",
        "tests/battle_actor_unites.zig",
        "tests/battle_actor_unite_bindings.zig",
        "tests/battle_actor_unite_playback.zig",
        "tests/battle_actor_unite_recipients.zig",
        "tests/battle_commands.zig",
        "tests/battle_counter_ant.zig",
        "tests/battle_counter_contact.zig",
        "tests/battle_counter_melee.zig",
        "tests/battle_counter_parry.zig",
        "tests/battle_counter_party_rounds.zig",
        "tests/battle_counter_ranged.zig",
        "tests/battle_layout.zig",
        "tests/battle_magic.zig",
        "tests/battle_rules.zig",
        "tests/battle_scene_assets.zig",
        "tests/battle_spell_geometry.zig",
        "tests/battle_spell_ballistics.zig",
        "tests/battle_spell_particles.zig",
        "tests/battle_spell_projection.zig",
        "tests/battle_spell_screen_effects.zig",
        "tests/battle_spell_playback.zig",
        "tests/battle_unite_assets.zig",
        "tests/battle_unite_playback.zig",
        "tests/battle_unite_programs.zig",
    }, &.{ "battle", "battle_camera", "field", "battle_menu", "zon_load" }, false);
    _ = r.addFocusedDomains(&.{
        "tests/journey_combat_status.zig",
        "tests/journey_encounters.zig",
        "tests/journey_enemy_turns.zig",
        "tests/journey_field.zig",
        "tests/journey_inventory.zig",
        "tests/journey_party.zig",
        "tests/journey_runes.zig",
        "tests/journey_saves.zig",
        "tests/journey_services.zig",
    }, &.{ "battle", "campaign_policies_data", "field", "journey", "journey_clock", "party_session", "pause_menu", "zon_load" }, false);
    _ = r.addTest(test_step, "tests/route_transitions.zig", &.{ "route_transitions", "event_runtime", "zon_load" }, true);
    _ = r.addTest(test_step, "tests/scene_dispatch.zig", &.{ "scene_dispatch", "scene_population", "event_runtime", "zon_load" }, true);
    _ = r.addTest(test_step, "tests/war.zig", &.{"war"}, true);
    _ = r.addTest(test_step, "tests/war_content.zig", &.{"war_content"}, true);
    const embedded_war_tests = b.step("test-embedded-war", "Validate the rules, manifest and resource pool selected for runtime embedding");
    _ = r.addTest(embedded_war_tests, "tests/war_embedded.zig", &.{ "war", "war_content", "war_scenarios_data", "war_manifest_data" }, false);
    _ = r.addTest(test_step, "tests/war_session.zig", &.{ "war", "war_session", "zon_load" }, true);
    const war_playback_tests = b.step("test-war-playback", "Check war sessions, music routing and effects");
    _ = r.addTest(war_playback_tests, "tests/war_session.zig", &.{ "war", "war_session", "zon_load" }, true);
    _ = r.addTest(war_playback_tests, "tests/audio_route.zig", &.{"audio_route"}, true);
    const war_audio_files = r.addTest(war_playback_tests, "src/war/war_audio_platform.zig", &.{ "raylib", "war_sound", "zon_load" }, false);
    war_audio_files.root_module.linkLibrary(raylib.artifact("raylib"));
    _ = r.addTest(test_step, "tests/war_view.zig", &.{ "war", "war_content", "war_view" }, true);

    _ = r.addTest(b.step("test-settings", "Check ZON settings persistence"), "tests/settings.zig", &.{"settings"}, false);
    const zon_tests = b.step("test-zon-data", "Check ZON data and the native inn extractor");
    _ = r.addTest(zon_tests, "tests/zon_data.zig", &.{ "field", "new_game", "new_game_data", "world" }, false);
    const setup_zon_deps = &.{ "combat_systems", "field_events", "combat_systems_data", "field_events_data", "zon_load", "battle_systems", "battle_systems_data", "package_host", "journey_manifest", "hq", "hq_data" };
    _ = r.addTest(zon_tests, "tests/setup_zon.zig", setup_zon_deps, false);
    const emit_setup_zon = b.addRunArtifact(b.addExecutable(.{
        .name = "emit-setup-zon",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/setup_zon.zig"),
            .target = target,
            .optimize = optimize,
            .imports = r.imports(setup_zon_deps),
        }),
    }));
    emit_setup_zon.addPassthruArgs();
    b.step("emit-setup-zon", "Convert pinned reference data into typed setup ZON for review").dependOn(&emit_setup_zon.step);
    _ = r.addTest(zon_tests, "src/compiler/inn.zig", &.{"inn_content"}, false);

    const compiler_tests = b.step("test-compiler", "Run native compiler unit and fixture tests without rebuilding assets");
    const field_wire_tests = b.step("test-native-field", "Check a small typed field packet and its program references");
    _ = r.addTest(field_wire_tests, "src/core/content_identity.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/core/zon_load.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/core/validation.zig", &.{}, false);
    _ = r.addTest(field_wire_tests, "tests/native_field_contract.zig", &.{ "field_events", "zon_load" }, false);
    compiler_tests.dependOn(field_wire_tests);
    _ = r.addTest(compiler_tests, "src/tools/prepare_layout.zig", &.{}, false);
    r.addTests(compiler_tests, &.{
        "src/compiler/cli_paths.zig",
        "src/compiler/rgba_png.zig",
        "src/compiler/ps1_color.zig",
        "src/compiler/japanese_dialogue.zig",
        "src/compiler/japanese_text.zig",
        "src/compiler/ps1_release.zig",
        "src/compiler/new_game_seed.zig",
        "src/compiler/lzss.zig",
        "src/compiler/zon_fmt.zig",
    }, &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/field_ast.zig", &.{ "event_runtime", "route_coordinates", "scene_population" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/field_command_builder.zig", &.{ "event_runtime", "route_coordinates", "scene_population" }, false);
    r.addTests(compiler_tests, &.{
        "src/compiler/duels.zig",
        "src/compiler/war_rules.zig",
        "src/compiler/war_visual.zig",
        "src/compiler/war_text.zig",
    }, &.{}, false);
    const battle_section_tests = b.step("test-battle-sections", "Check battle section framing, pose sampling and script references");
    _ = r.addTest(battle_section_tests, "src/compiler/battle_sections.zig", &.{}, false);
    compiler_tests.dependOn(battle_section_tests);
    const audio_compiler_tests = b.step("test-audio", "Check the native A1-A5 production audio compiler modules");
    r.addTests(audio_compiler_tests, &.{
        "src/compiler/audio.zig",
        "src/compiler/defeat.zig",
        "src/compiler/jukebox.zig",
        "src/compiler/region.zig",
        "src/compiler/vab.zig",
        "src/compiler/spu.zig",
        "src/compiler/sound_context.zig",
        "src/compiler/battle_sfx.zig",
        "src/compiler/dice_audio.zig",
        "src/compiler/canonical_audio.zig",
    }, &.{}, false);
    compiler_tests.dependOn(audio_compiler_tests);
    _ = r.addTest(compiler_tests, "src/compiler/field.zig", &.{ "field", "field_events", "scene_population", "event_runtime", "route_coordinates", "zon_load" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/field_art_input.zig", &.{ "field", "zon_load" }, false);
    r.addTests(compiler_tests, &.{
        "src/compiler/field_collision.zig",
        "src/compiler/psx_vram.zig",
        "src/compiler/area_art.zig",
        "src/compiler/room_art_compose.zig",
        "src/compiler/battle_ground.zig",
        "src/compiler/battle_art.zig",
        "src/compiler/battle_actor_ir.zig",
    }, &.{}, false);
    r.addTests(compiler_tests, &.{
        "src/compiler/battle_combat_actors.zig",
        "src/compiler/battle_unites.zig",
        "src/compiler/battle_enemy_specials.zig",
        "src/compiler/battle_trial_graphics.zig",
    }, &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_spell_source.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_spell_assets.zig", &.{ "battle_camera_content", "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_spell_scenes.zig", &.{"battle_camera_content"}, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_systems.zig", &.{ "character_content", "item_tables_content", "growth_content", "magic_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_core.zig", &.{ "compiler_provenance", "battle_camera_content", "character_content", "item_tables_content", "growth_content", "magic_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/encounters.zig", &.{"encounter_content"}, false);
    // The private-disc comparison is opt-in through -Dtest-file.
    _ = r.addTest(null, "tests/content_fingerprints.zig", &.{ "content_identity", "battle", "field_events", "zon_load" }, true);
    _ = r.addTest(null, "src/compiler/catalog_disc_test.zig", &.{}, true);

    const gameplay_tests = b.step("test-gameplay", "Check the native C1-C8 character and gameplay compiler modules and consumer conformance");
    r.addTests(gameplay_tests, &.{
        "src/compiler/disc.zig",
        "src/compiler/text.zig",
        "src/compiler/items.zig",
        "src/compiler/identity.zig",
        "src/compiler/catalog.zig",
    }, &.{}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/ledger.zig", &.{"compiler_provenance"}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/characters.zig", &.{"character_content"}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/item_tables.zig", &.{"item_tables_content"}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/growth.zig", &.{"growth_content"}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/preparation.zig", &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(gameplay_tests, "src/compiler/magic.zig", &.{ "compiler_provenance", "item_tables_content", "magic_content", "preparation_content" }, false);
    _ = r.addTest(gameplay_tests, "src/compiler/party_catalogue.zig", &.{ "character_ids", "field", "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(gameplay_tests, "src/compiler/services.zig", &.{ "inn_content", "item_tables_content", "services_content" }, false);
    _ = r.addTest(gameplay_tests, "tests/growth_conformance.zig", &.{ "growth_content", "battle_rules" }, false);

    compiler_tests.dependOn(gameplay_tests);

    const run_compiler = b.addRunArtifact(compiler);
    run_compiler.addPassthruArgs();
    b.step("build-native-compiler", "Compile the native extractor without running it").dependOn(&compiler.step);

    _ = r.addTest(compiler_tests, "src/compiler/field_destinations.zig", &.{ "zon_load", "event_runtime" }, false);

    for ([_][2][]const u8{
        .{ "compile-inn", "Compile inn rules to ZON from the disc or an extracted overlay; also gates --verify-disc/--verify-lzss" },
        .{ "compile-duels", "Compile duel rules from the disc and write ZON to stdout" },
        .{ "compile-items", "Compile shop rules and their provenance to ZON" },
        .{ "compile-ledger", "Compile the item identity packet from the disc and the reviewed admission" },
        .{ "compile-audio", "Compile the opening and battle audio candidates from the disc" },
        .{ "compile-defeat", "Compile the game-over CD-XA candidate from the raw image" },
        .{ "compile-region", "Compile the region BGM manifest and tracks from the disc" },
        .{ "compile-vab", "Compile version-6 VAB banks to mono VAG WAVs from the disc" },
        .{ "compile-sound-context", "Compile regional and point sound bank context to ZON" },
        .{ "compile-battle-sfx", "Compile SPU battle SFX WAVs and manifest from the disc" },
        .{ "compile-dice-audio", "Compile dice music and SFX candidates from the disc" },
        .{ "compile-field-audio", "Compile canonical field music streams and founding CD-XA from the disc" },
        .{ "compile-canonical-audio", "Compile the complete canonical audio directory from the disc" },
        .{ "compile-room-art", "Compile canonical field/world PNGs, shared atlas and ZON room, UI and art metadata from the disc" },
        .{ "compile-journey-encounters", "Join battle discovery and room metadata into journey.zon" },
        .{ "compile-dice-art", "Compile pinned dice presentation and disc atlases" },
        .{ "merge-sfx", "Join validated native sound cue manifests" },
        .{ "compile-battle-core", "Compile battle core rules to ZON and floor, ground and actor images to PNG" },
        .{ "compile-battle-full", "Compile the complete battle ZON data and PNG atlases from the disc" },
        .{ "compile-battle-actors-2b1", "Compile Phase 2B-1 battle actor IR, physical runes, counter and ranged/melee bindings from the disc" },
        .{ "compile-battle-unites-2b2a", "Compile Phase 2B-2a Unite attack controllers, programs and animations from the disc" },
        .{ "compile-battle-unites", "Compile Unite attack data from the disc to unites.zon" },
        .{ "compile-encounters", "Compile or inspect candidate world encounter ZON" },
        .{ "compile-battle-sections", "Inspect native 04_PLAY battle sections and BATTLE.BIN blobs" },
        .{ "compile-field", "Compile the qualified field-event packet from the disc and decoded art" },
    }) |spec| b.step(spec[0], spec[1]).dependOn(&run_compiler.step);

    for ([_][3][]const u8{
        .{ "compile-war-package", "Compile all war assets into a fresh candidate directory", "war-package" },
        .{ "compile-duel-presentation", "Compile duel rules and presentation into a fresh candidate directory", "duel-presentation" },
        .{ "compile-war-rules", "Compile the nine war scenarios into a fresh candidate directory", "war-rules" },
        .{ "verify-war-visual", "Emit a war visual decoder witness for the independent parity gate", "war-visual-witness" },
        .{ "verify-war-text", "Emit a war text decoder witness for the independent parity gate", "war-text-witness" },
        .{ "compile-war-audio", "Export war music and sound effects to WAV", "war-audio" },
        .{ "inspect-disc", "Identify the selected PS1 source for native packaging", "inspect-disc" },
        .{ "audit-field-destinations", "Check original field and world destinations against a native package", "audit-field-destinations" },
        .{ "compile-ui-media", "Compile UI or cinematic resources into a fresh candidate", "ui-media" },
        .{ "compile-world-layer", "Compile canonical world geography and travel layer into a fresh candidate", "world-layer" },
        .{ "compile-gameplay", "Compile canonical character, item, growth, preparation, magic, catalogue, ledger and service data from the disc", "gameplay" },
    }) |spec| r.addRunStep(spec[0], spec[1], compiler, spec[2]);

    const ui_media_tests = b.step("test-ui-media", "Run focused native UI/media decoder tests");
    r.addTests(ui_media_tests, &.{
        "src/compiler/title_art.zig",
        "src/compiler/str_stream.zig",
        "src/compiler/str_package.zig",
        "src/platform/movie_archive.zig",
        "src/compiler/ui_art.zig",
        "src/compiler/portrait_art.zig",
        "src/compiler/ending_source.zig",
    }, &.{}, false);
    _ = r.addTest(ui_media_tests, "src/menu/title.zig", &.{ "field", "s2_title_name_input", "save_slots", "clear_data", "gallery" }, false);
    compiler_tests.dependOn(ui_media_tests);

    _ = r.addHostTool("compile-saturn", "Inspect and extract Sega Saturn Genso Suikoden assets", "suikoden-saturn-compiler", "src/compiler/saturn/saturn_main.zig", &.{ "compiler_shared", "character_ids", "growth_content", "character_content" });
    const saturn_tests = b.step("test-saturn", "Run Sega Saturn disc, CUE, color, and asset extractor tests");
    r.addTests(saturn_tests, &.{
        "src/compiler/saturn/saturn_color.zig",
        "src/compiler/saturn/saturn_cue.zig",
        "src/compiler/saturn/saturn_release.zig",
        "src/compiler/saturn/saturn_vfs.zig",
        "src/compiler/saturn/saturn_portraits.zig",
        "src/compiler/saturn/saturn_vdp2.zig",
        "src/compiler/saturn/saturn_ments.zig",
        "src/compiler/saturn/saturn_audio.zig",
        "src/compiler/saturn/saturn_mura.zig",
        "src/compiler/saturn/saturn_world.zig",
        "src/compiler/saturn/saturn_duels.zig",
        "src/compiler/saturn/saturn_war.zig",
        "src/compiler/saturn/saturn_video.zig",
        "src/compiler/saturn/saturn_field.zig",
        "src/compiler/saturn/saturn_services.zig",
        "src/compiler/saturn/saturn_sfx.zig",
        "src/compiler/saturn/saturn_extra_banks.zig",
    }, &.{"compiler_shared"}, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn/saturn_gameplay.zig", &.{ "compiler_shared", "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn/saturn_war_rules.zig", &.{ "compiler_shared", "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn/saturn_battle_data.zig", &.{ "compiler_shared", "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn/saturn_world_data.zig", &.{ "compiler_shared", "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn/saturn_monsters.zig", &.{ "compiler_shared", "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn/saturn_engine_pack.zig", &.{ "compiler_shared", "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn/saturn_playable.zig", &.{ "compiler_shared", "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/package_host/saturn_package.zig", &.{ "audio_route", "zon_load", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "tests/saturn_pack_conformance.zig", &.{ "audio_route", "zon_load", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "tests/saturn_package_boot.zig", &.{"saturn_package"}, false);
    compiler_tests.dependOn(saturn_tests);

    _ = r.addHostTool("compile-pc", "Inspect, verify, and extract 1998 Windows Suikoden PC assets", "suikoden-pc-compiler", "src/compiler/pc/pc_main.zig", &.{"compiler_shared"});
    const pc_tests = b.step("test-pc", "Run pure-Zig Suikoden PC decoder and asset-pack tests");
    r.addTests(pc_tests, &.{
        "src/compiler/pc/pc_szdd.zig",
        "src/compiler/pc/pc_z2.zig",
        "src/compiler/pc/pc_is3.zig",
        "src/compiler/pc/pc_iso.zig",
        "src/compiler/pc/pc_avi.zig",
        "src/compiler/pc/pc_text.zig",
        "src/compiler/pc/pc_dat.zig",
        "src/compiler/pc/pc_datadll.zig",
        "src/compiler/pc/pc_area_dll.zig",
        "src/compiler/pc/pc_world_map.zig",
        "src/compiler/pc/pc_pack.zig",
        "src/compiler/pc/pc_s2_journey.zig",
    }, &.{"compiler_shared"}, false);
    compiler_tests.dependOn(pc_tests);

    _ = r.addHostTool("compile-psp", "Inspect, verify, and extract PSP Genso Suikoden I & II assets", "suikoden-psp-compiler", "src/compiler/psp/psp_main.zig", &.{"compiler_shared"});
    const psp_tests = b.step("test-psp", "Run pure-Zig PSP Genso Suikoden I & II decoder and asset extractor tests");
    r.addTests(psp_tests, &.{
        "src/compiler/psp/psp_iso.zig",
        "src/compiler/psp/psp_text.zig",
        "src/compiler/psp/psp_graphics.zig",
        "src/compiler/psp/psp_s2_graphics.zig",
        "src/compiler/psp/psp_s2_rooms.zig",
        "src/compiler/psp/psp_s1_journey.zig",
        "src/compiler/psp/psp_s2_journey.zig",
        "src/compiler/psp/psp_audio.zig",
        "src/compiler/psp/psp_mwo3.zig",
        "src/compiler/psp/psp_rooms.zig",
        "src/core/viewport.zig",
        "src/saves/clear_data.zig",
    }, &.{"compiler_shared"}, false);
    _ = r.addTest(psp_tests, "src/menu/gallery.zig", &.{"clear_data"}, false);
    _ = r.addTest(psp_tests, "src/package_host/psp_package.zig", &.{ "zon_load", "gallery", "viewport" }, false);
    _ = r.addTest(psp_tests, "tests/psp_package_boot.zig", &.{ "psp_package", "pause_menu" }, false);
    _ = r.addTest(psp_tests, "src/platform_recovery/display.zig", &.{"pause_menu"}, false);
    compiler_tests.dependOn(psp_tests);

    _ = r.addHostTool("compile-s2", "Inspect and extract PlayStation Suikoden II assets", "suikoden-s2-compiler", "src/compiler/s2/s2_main.zig", &.{ "compiler_shared", "s2_level_growth", "s2_program_args", "s2_field_isa", "s2_start_party", "s2_ordinary_formations", "s2_war_plan", "s2_duel_wire", "s2_item_catalogue", "s2_merchants", "s2_roster", "s2_roster_sites", "s2_campaign_graph" });
    const install_tests = b.step("test-install", "Run unified installer CLI unit tests");
    _ = r.addTest(install_tests, "src/compiler/install_main.zig", install_deps, false);
    compiler_tests.dependOn(install_tests);
    const s2_tests = b.step("test-s2", "Run Suikoden II release, LZSS, text, table, play art, and area extractor tests");
    r.addTests(s2_tests, &.{
        "src/compiler/s2/s2_release.zig",
        "src/compiler/s2/s2_battle_encounters.zig",
        "src/compiler/s2/s2_battle_sources.zig",
        "src/compiler/s2/s2_combat_feedback.zig",
        "src/compiler/s2/s2_battle_continuation.zig",
        "src/compiler/s2/s2_battle_menu_source.zig",
        "src/compiler/s2_lzss.zig",
        "src/compiler/s2/s2_japanese_text.zig",
        "src/compiler/s2/s2_text.zig",
        "src/compiler/s2/s2_tables.zig",
        "src/compiler/s2/s2_play.zig",
        "src/compiler/s2/s2_area.zig",
        "src/compiler/s2/s2_duels.zig",
        "src/compiler/s2/s2_audio.zig",
        "src/compiler/s2/s2_world.zig",
        "src/compiler/s2/s2_war.zig",
        "src/compiler/s2/s2_kdt2.zig",
        "src/compiler/s2/s2_event_vm.zig",
        "src/compiler/s2/s2_campaign_compiler.zig",
        "src/compiler/s2/s2_campaign_routes.zig",
        "src/compiler/s2/s2_opcode_coverage.zig",
        "src/compiler/s2/s2_retail_start.zig",
        "src/compiler/s2/s2_title_logo.zig",
        "src/compiler/s2/s2_field_package.zig",
        "src/compiler/s2/s2_campaign_export.zig",
    }, &.{ "compiler_shared", "s2_ordinary_formations", "s2_war_plan", "s2_field_isa", "s2_program_args" }, false);
    _ = r.addTest(s2_tests, "src/content/s2_field_isa/s2_opcode_walk.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/content/s2_program_args.zig", &.{"s2_field_isa"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_opcode_support.zig", &.{ "compiler_shared", "s2_program_args" }, false);
    _ = r.addTest(s2_tests, "src/content/s2_actor_effects.zig", &.{"s2_field_isa"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_actor_effect_art.zig", &.{ "compiler_shared", "s2_program_args", "s2_duel_wire" }, false);
    _ = r.addTest(s2_tests, "src/s2/s2_actor_effect_lifecycle.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/s2/s2_actor_effect_pose.zig", &.{"s2_program_args"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_camera_pan.zig", &.{"s2_field_isa"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_direct_motion_source_test.zig", &.{"compiler_shared"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_actor_paths.zig", &.{"s2_field_isa"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_program_calls.zig", &.{"s2_field_isa"}, false);
    _ = r.addTest(s2_tests, "src/war/s2_deployment.zig", &.{"content_identity"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_service_programs.zig", &.{ "compiler_shared", "s2_program_args", "s2_field_isa" }, false);
    _ = r.addTest(s2_tests, "src/content/s2_party_in.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_party_in_source.zig", &.{ "compiler_shared", "s2_program_args" }, false);
    _ = r.addTest(s2_tests, "src/content/s2_actor_names.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/content/s2_party_faces.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_party_faces.zig", &.{ "compiler_shared", "s2_program_args", "s2_duel_wire" }, false);
    _ = r.addTest(s2_tests, "src/content/s2_title_name_input.zig", &.{"s2_actor_names"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_title_name_keys.zig", &.{ "compiler_shared", "s2_start_party" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_name_source.zig", &.{ "compiler_shared", "s2_start_party", "s2_roster" }, false);
    _ = r.addTest(s2_tests, "src/s2/s2_party_in_worker.zig", &.{ "s2_actor_names", "field", "s2_program_args", "party_session" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_field_programs.zig", &.{ "compiler_shared", "s2_program_args" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_route_defaults.zig", &.{ "compiler_shared", "s2_campaign_graph" }, false);
    _ = r.addTest(s2_tests, "src/journey/s2_random_custody.zig", &.{ "s2_field_frame_random", "s2_event_runtime", "s2_start_party", "battle" }, true);
    _ = r.addTest(s2_tests, "src/journey/s2_field_growth.zig", &.{ "s2_level_growth", "s2_event_runtime", "journey_roster", "s2_start_party", "battle" }, true);
    _ = r.addTest(s2_tests, "src/s2/s2_minigames.zig", &.{"field"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_level_growth.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/content/s2_field_frame_random.zig", &.{"battle_rules"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_random_origin.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/content/s2_field_random_room.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_random_origin_source.zig", &.{ "compiler_shared", "s2_start_party" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_field_random_source.zig", &.{ "compiler_shared", "s2_program_args" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_level_growth_source.zig", &.{ "compiler_shared", "s2_level_growth" }, false);
    _ = r.addTest(s2_tests, "src/content/s2_level_sites.zig", &.{"s2_field_isa"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_start_party.zig", &.{ "compiler_shared", "s2_roster", "s2_level_growth", "s2_start_party", "s2_ordinary_formations" }, false);
    _ = r.addTest(s2_tests, "src/content/s2_route_meaning.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_character_catalogue.zig", &.{ "compiler_shared", "s2_roster", "s2_roster_sites" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_tablet_source.zig", &.{ "compiler_shared", "s2_roster" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_roster_sites.zig", &.{ "compiler_shared", "s2_roster_sites" }, false);
    _ = r.addTest(s2_tests, "src/content/s2_roster_sites.zig", &.{ "s2_campaign_scope", "zon_load" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_item_catalogue.zig", &.{ "compiler_shared", "s2_item_catalogue" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_duel_program.zig", &.{ "compiler_shared", "s2_duel_wire" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2/s2_war_scenarios.zig", &.{ "compiler_shared", "s2_war_plan", "war" }, false);
    compiler_tests.dependOn(s2_tests);

    const s2_slice_tests = b.step("test-s2-slice", "Run live OpenSuiko runtime vertical-slice replay on compiled Suikoden II VA01 field package");
    _ = r.addTest(s2_slice_tests, "src/compiler/s2/s2_spell_vfx.zig", &.{"compiler_shared"}, false);
    _ = r.addTest(s2_slice_tests, "src/field/s1_story_runtime.zig", &.{ "field", "zon_load" }, false);
    _ = r.addTest(s2_slice_tests, "src/battle/battle_script.zig", &.{}, false);
    _ = r.addTest(s2_slice_tests, "src/s2/s2_event_runtime.zig", &.{ "s2_actor_names", "s2_roster", "field", "validation", "zon_load", "s2_program_args" }, false);
    _ = r.addTest(s2_slice_tests, "tests/s2_ordinary_enemy_contact.zig", &.{ "battle", "battle_camera", "battle_rules", "party_session", "s2_ordinary_formations", "s2_status_vram" }, false);
    // Real software OpenGL target, not a window/original executable. Opt in
    // separately from the portable numerical/field suite.
    const draw_frame_test = r.addTest(b.step("test-frame-capture", "Check completed scene readback on a windowless graphics backend"), "tests/completed_battle_frame.zig", &.{ "raylib", "raylib_app", "platform_views", "ui", "battle", "battle_camera", "battle_rules", "party_session", "field", "s2_ordinary_formations", "s2_status_vram" }, false);
    draw_frame_test.root_module.linkLibrary(raylib.artifact("raylib"));
    if (r.target.result.os.tag == .macos) draw_frame_test.root_module.linkFramework("OpenGL", .{});

    _ = r.addTest(s2_slice_tests, "tests/s2_scene_source_package.zig", &.{ "journey_content", "journey_boot", "s2_event_runtime", "zon_load" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_staged_route_package.zig", &.{ "s2_campaign_graph", "journey_content" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_actor_effect_package.zig", &.{ "journey_boot", "journey_content", "journey" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_field_motion_package.zig", &.{ "journey_boot", "journey_content", "journey" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_journey_module_stage.zig", &.{ "journey_boot", "journey_content", "journey" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_stage_program_package.zig", &.{ "s2_campaign_graph", "journey_content", "s2_event_runtime" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_program_args_package.zig", &.{ "s2_event_runtime", "s2_program_args", "journey_content" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_named_title.zig", &.{ "s2_event_runtime", "journey_content", "journey", "journey_boot", "pause_menu", "battle", "save_file" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_start_party_package.zig", &.{ "journey_content", "journey_boot", "s2_start_party" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_route_graph_package.zig", &.{ "s2_campaign_graph", "journey_content" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_roster_package.zig", &.{ "s2_roster", "journey_content" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_merchants_package.zig", &.{ "s2_merchants", "journey_content" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_item_campaign_package.zig", &.{ "journey_content", "s2_item_catalogue", "zon_load" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_duel_campaign_package.zig", &.{ "journey_content", "duel", "zon_load" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_war_campaign_package.zig", &.{ "journey_content", "war" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_field_encounter_admission.zig", &.{ "battle", "s2_event_runtime", "journey", "journey_battle", "journey_content", "journey_boot" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_battle_bridge.zig", &.{ "clear_data", "battle", "s2_event_runtime", "journey", "journey_content", "journey_boot", "audio_route" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_campaign_state.zig", &.{ "field", "battle", "s2_event_runtime", "journey", "journey_content", "journey_boot", "zon_load" }, true);
    _ = r.addTest(s2_slice_tests, "tests/s2_field_vertical_slice.zig", &.{ "field", "new_game", "battle", "character", "s2_event_runtime", "journey", "journey_content", "journey_boot" }, true);
    const hq_launch_test = b.step("test-hq-launch", "Check the production HQ context entry point");
    _ = r.addTest(hq_launch_test, "tests/hq/launch.zig", &.{"hq"}, false);
    b.step("test-hq-session", "Check the production HQ constructor").dependOn(hq_launch_test);

    const canonical_test_deps: []const []const u8 = &.{ "battle", "event_runtime", "field", "field_actors", "field_dialogue", "field_events", "journey", "journey_boot", "journey_content", "opening_data", "party_content", "party_data", "party_session", "pause_menu", "zon_load" };
    r.addTests(campaign_test, &.{
        "tests/canonical_battle.zig",
        "tests/canonical_field_actors.zig",
        "tests/canonical_field_events.zig",
        "tests/canonical_localization.zig",
        "tests/canonical_opening.zig",
        "tests/canonical_opening_story.zig",
        "tests/canonical_recruitment.zig",
        "tests/canonical_services.zig",
        "tests/canonical_story.zig",
        "tests/canonical_travel.zig",
    }, canonical_test_deps, false);

    const replay_step = b.step("replay-campaign", "Play New Game through both endings on the existing package");
    const full_replay = r.addTest(replay_step, "tests/campaign_replay.zig", canonical_test_deps, false);
    if (r.test_filter == null) full_replay.filters = &.{"canonical continuous New Game story through full and partial-roster credits"};
    _ = r.addTest(campaign_test, "tests/campaign_policies_suite.zig", &.{ "campaign_policies", "campaign_policies_data", "battle_rules", "battle", "field", "party_session", "item_ledger", "world", "world_view", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/travel_suite.zig", &.{ "travel", "travel_data", "event_runtime", "pause_menu", "campaign_policies", "world", "field_actors", "scene_dispatch", "scene_population", "zon_load" }, true);
    const battle_system_test_deps: []const []const u8 = &.{ "zon_load", "battle_systems", "battle_systems_data", "battle_rules", "campaign_policies", "battle", "world_battle", "world", "field", "combat_session" };
    _ = r.addTest(campaign_test, "tests/battle_systems_suite.zig", battle_system_test_deps, true);
    _ = r.addFocusedDomains(&.{
        "tests/battle_melee_catalogue.zig",
        "tests/battle_party_ranged_attacks.zig",
        "tests/battle_unite_attack_reactions.zig",
        "tests/battle_unite_attack_targeting.zig",
        "tests/battle_unite_journey_attacks.zig",
        "tests/battle_systems_enemies.zig",
        "tests/battle_systems_items.zig",
        "tests/battle_systems_melee.zig",
        "tests/battle_systems_outcomes.zig",
        "tests/battle_systems_spells.zig",
        "tests/battle_systems_status.zig",
        "tests/battle_systems_unites.zig",
    }, battle_system_test_deps, true);
    _ = r.addTest(campaign_test, "tests/combat_systems_suite.zig", &.{ "combat_systems", "combat_systems_data", "battle", "battle_rules", "field", "party_data", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/hq_suite.zig", &.{ "hq", "hq_data", "event_runtime", "scene_population", "battle", "field", "party_session", "optional_game_contracts", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/package_host_suite.zig", &.{ "zon_load", "world_graph", "package_host", "package_host_data", "platform_recovery", "pause_menu", "field", "hq", "hq_data", "opening_data" }, true);
    _ = r.addTest(campaign_test, "tests/endings.zig", &.{ "endings", "ending_data", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/campaign_status.zig", &.{"campaign"}, false);
    _ = r.addTest(campaign_test, "tests/character_domain.zig", &.{ "character", "party_session" }, true);
    _ = r.addTest(campaign_test, "tests/optional_game_contracts.zig", &.{"optional_game_contracts"}, false);
    if (r.test_file) |file| {
        if (test_step.dependencies.items.len == 0)
            test_step.dependOn(&b.addFail(b.fmt("Unknown test root '{s}'. Use a registered game-relative path.", .{file})).step);
    }
}
