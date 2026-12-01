const std = @import("std");

const ModSpec = struct { []const u8, []const u8, []const []const u8 };

const Registry = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    test_filter: ?[]const u8,
    mods: std.StringHashMapUnmanaged(*std.Build.Module) = .{},

    fn addData(self: *Registry, name: []const u8, path: std.Build.LazyPath) void {
        const m = self.b.createModule(.{ .root_source_file = path });
        self.mods.put(self.b.allocator, name, m) catch @panic("OOM");
    }

    fn bind(self: *Registry, alias: []const u8, existing: []const u8) void {
        self.mods.put(self.b.allocator, alias, self.get(existing)) catch @panic("OOM");
    }

    fn add(self: *Registry, name: []const u8, path: []const u8, dep_names: []const []const u8) void {
        const m = self.b.addModule(name, .{
            .root_source_file = self.b.path(path),
            .target = self.target,
            .optimize = self.optimize,
            .imports = self.imports(dep_names),
        });
        self.mods.put(self.b.allocator, name, m) catch @panic("OOM");
    }

    fn get(self: *const Registry, name: []const u8) *std.Build.Module {
        return self.mods.get(name) orelse std.debug.panic("unknown module: {s}", .{name});
    }

    fn imports(self: *const Registry, names: []const []const u8) []const std.Build.Module.Import {
        const out = self.b.allocator.alloc(std.Build.Module.Import, names.len) catch @panic("OOM");
        for (names, 0..) |name, i| out[i] = .{ .name = name, .module = self.get(name) };
        return out;
    }

    fn addTest(
        self: *const Registry,
        step: ?*std.Build.Step,
        source_path: []const u8,
        dep_names: []const []const u8,
        cwd_parent: bool,
    ) *std.Build.Step.Compile {
        const compile = self.b.addTest(.{
            .root_module = self.b.createModule(.{
                .root_source_file = self.b.path(source_path),
                .target = self.target,
                .optimize = self.optimize,
                .imports = self.imports(dep_names),
            }),
            .filters = if (self.test_filter) |filter| &.{filter} else &.{},
        });
        const run = self.b.addRunArtifact(compile);
        // Runtime packages and fixtures can change without recompiling the tests.
        run.has_side_effects = true;
        if (cwd_parent) run.setCwd(self.b.path(".."));
        if (step) |s| s.dependOn(&run.step);
        return compile;
    }

    fn addRayExe(
        self: *const Registry,
        name: []const u8,
        source_path: []const u8,
        raylib: *std.Build.Dependency,
        dep_names: []const []const u8,
    ) *std.Build.Step.Compile {
        const exe = self.b.addExecutable(.{
            .name = name,
            .root_module = self.b.createModule(.{
                .root_source_file = self.b.path(source_path),
                .target = self.target,
                .optimize = self.optimize,
                .imports = self.imports(dep_names),
            }),
        });
        exe.root_module.linkLibrary(raylib.artifact("raylib"));
        return exe;
    }
};

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const raylib = try b.dependencyLazy("raylib_zig", .{ .target = target, .optimize = optimize });
    var r = Registry{ .b = b, .target = target, .optimize = optimize, .test_filter = b.option([]const u8, "test-filter", "Run matching headless tests only") };
    r.mods.put(b.allocator, "raylib", raylib.module("raylib")) catch @panic("OOM");

    const special_battle_compiler = b.addExecutable(.{
        .name = "suikoden-special-battle-compiler",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/compiler/special_battle_main.zig"),
            .target = b.graph.host,
            .optimize = optimize,
        }),
    });
    r.addData("war_sound", b.path("src/war_sound.zig"));
    const war_audio_compiler = b.addExecutable(.{ .name = "suikoden-war-audio", .root_module = b.createModule(.{
        .root_source_file = b.path("src/compiler/war_playback.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .imports = r.imports(&.{"war_sound"}),
    }) });
    const run_war_audio = b.addRunArtifact(war_audio_compiler);
    run_war_audio.addPassthruArgs();
    b.step("compile-war-audio", "Export war music and sound effects to WAV").dependOn(&run_war_audio.step);
    const run_war_package = b.addRunArtifact(special_battle_compiler);
    run_war_package.addArg("war-package");
    run_war_package.addPassthruArgs();
    b.step("compile-war-package", "Compile all war assets into a fresh candidate directory").dependOn(&run_war_package.step);

    // Opt in with an explicit build input so the disc bytes participate in
    // the generator's cache key. No host compiler import points back at the
    // runtime modules, and none of the generated assets modify the source tree.
    const war_disc = b.option(std.Build.LazyPath, "war-disc", "Build runtime war assets from this disc image");
    const package_content = b.option(std.Build.LazyPath, "package-content", "Embed Journey rules and war resources from this native content package");
    if (war_disc != null and package_content != null) @panic("Select one war content source");
    const war_assets_dir = if (war_disc) |disc_path| dir: {
        const generate = b.addRunArtifact(special_battle_compiler);
        generate.addArg("war-package");
        const output = generate.addOutputDirectoryArg2("war-candidate", .{ .suffix = "/generated" });
        generate.addFileArg(disc_path);
        break :dir output.path(b, "generated/war");
    } else if (package_content) |content| dir: {
        const files = b.addWriteFiles();
        inline for (.{ "resources.bin", "resources.zon", "scenarios.zon", "content_manifest.zon" }) |name|
            _ = files.addCopyFile(content.path(b, "war/" ++ name), name);
        _ = files.add("resources.zig", @embedFile("src/war/packaged_resources.zig"));
        inline for (.{ "scenarios.zig", "content_manifest.zig" }) |name|
            _ = files.addCopyFile(b.path("assets/war/" ++ name), name);
        break :dir files.getDirectory();
    } else b.path("assets/war");
    r.addData("war_data", war_assets_dir.path(b, "resources.zig"));
    r.addData("war_scenarios_data", war_assets_dir.path(b, "scenarios.zig"));
    r.addData("war_manifest_data", war_assets_dir.path(b, "content_manifest.zig"));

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
        .{ "inn_content", "src/content/inn.zig" },
        .{ "encounter_content", "src/content/encounters.zig" },
        .{ "character_content", "src/content/characters.zig" },
        .{ "item_tables_content", "src/content/item_tables.zig" },
        .{ "growth_content", "src/content/growth.zig" },
        .{ "magic_content", "src/content/magic.zig" },
        .{ "services_content", "src/content/services.zig" },
        .{ "battle_camera_content", "src/content/battle_camera.zig" },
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
        .{ "field_text_data", "assets/campaign/field_text_data.zig" },
        .{ "middle_assets", "assets/campaign/middle.zig" },
        .{ "final_assets", "assets/campaign/final.zig" },
        .{ "ending_data", "assets/ending_data.zig" },
        .{ "new_game_data", "assets/campaign/new_game_data.zig" },
        .{ "party_data", "assets/party_session/catalogue.zig" },
        .{ "route_data", "assets/routes/region_b_vb6_c.zig" },
        .{ "opening_data", "assets/opening.zig" },
        .{ "opening_event_data", "assets/opening_events.zig" },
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
        .{ "validation", "src/validation.zig", &.{} },
        .{ "battle_rules", "src/battle_rules.zig", &.{} },
        .{ "zon_load", "src/zon_load.zig", &.{} },
        .{ "campaign_content_zon", "assets/campaign/content_zon.zig", &.{} },
        .{ "audio_route", "src/audio_route.zig", &.{"zon_load"} },
        .{ "content_identity", "src/content_identity.zig", &.{} },
        .{ "menu_layout", "src/menu_layout.zig", &.{} },
        .{ "settings", "src/settings.zig", &.{} },
        .{ "journey_clock", "src/journey_frame/clock.zig", &.{} },
        .{ "route_coordinates", "src/route_coordinates.zig", &.{} },
        .{ "event_runtime", "src/event_runtime.zig", &.{ "route_coordinates", "zon_load" } },
        .{ "game_state", "src/game_state.zig", &.{ "event_runtime", "item_data", "zon_load" } },
        .{ "character", "src/character.zig", &.{ "game_state", "battle_rules" } },
        .{ "opening_audio", "src/opening_audio/root.zig", &.{"zon_load"} },
        .{ "movement_batch", "src/movement_batch.zig", &.{} },
        .{ "area_host", "src/area_host/root.zig", &.{ "field_effect_data", "wheel_data", "event_runtime" } },
        .{ "fade", "src/field_fade.zig", &.{} },
        .{ "opening_save_policy", "src/opening/save_policy.zig", &.{} },
        .{ "fixed_q12", "src/fixed_q12.zig", &.{} },
        .{ "battle_camera", "src/battle_camera.zig", &.{ "battle_camera_content", "battle_sin_cos_data", "fixed_q12" } },
        .{ "hq_state", "src/hq_state.zig", &.{} },
        .{ "campaign_state", "src/campaign_state.zig", &.{} },
        .{ "war", "src/war.zig", &.{ "zon_load", "war_sound" } },
        .{ "field_motion", "src/field_motion.zig", &.{} },
        .{ "field_dialogue", "src/field_dialogue.zig", &.{"field_motion"} },
        .{ "field_movement", "src/field_movement.zig", &.{} },
        .{ "field_services", "src/field_services.zig", &.{} },
        .{ "field_interaction", "src/field_interaction.zig", &.{} },
        .{ "raylib_app", "src/raylib_app.zig", &.{"raylib"} },
        .{ "combat_systems", "src/combat_systems/root.zig", &.{ "validation", "combat_systems_data", "fixed_q12", "zon_load" } },
        .{ "game", "src/battle_menu.zig", &.{"combat_systems"} },
        .{ "campaign_policies", "src/campaign_policies/root.zig", &.{ "battle_rules", "campaign_policies_data" } },
        .{ "battle_systems", "src/battle_systems/root.zig", &.{ "battle_rules", "validation", "campaign_policies", "battle_systems_data", "zon_load" } },
        .{ "field", "src/field.zig", &.{ "game_state", "field_movement", "field_services", "field_interaction", "field_dialogue", "inn_zon", "inn_content", "validation", "event_runtime", "area_host", "route_coordinates", "zon_load" } },
        .{ "ui_font", "src/ui_font.zig", &.{ "field", "zon_load" } },
        .{ "ui", "src/ui.zig", &.{ "raylib", "ui_font", "field" } },
        .{ "world", "src/world.zig", &.{ "battle_rules", "world_data", "field", "zon_load" } },
        .{ "save_file", "src/save_file.zig", &.{ "field", "zon_load" } },
        .{ "battle_rewards", "src/battle_rewards.zig", &.{"field"} },
        .{ "battle_status", "src/battle_status.zig", &.{ "battle_rules", "battle_systems" } },
        .{ "battle_damage", "src/battle_damage.zig", &.{ "battle_rules", "zon_load" } },
        .{ "battle_presentation_flow", "src/battle_presentation_flow.zig", &.{"combat_systems"} },
        .{ "battle_turn", "src/battle_turn.zig", &.{ "battle_rules", "field", "battle_damage" } },
        .{ "battle", "src/battle.zig", &.{ "character", "field", "game", "validation", "battle_rules", "battle_rewards", "battle_status", "battle_damage", "battle_presentation_flow", "battle_turn", "battle_camera", "combat_systems", "battle_systems", "zon_load", "content_identity" } },
        .{ "combat_session", "src/combat_session/session.zig", &.{ "battle", "battle_rules", "battle_systems", "content_identity" } },
        .{ "combat_world_gate", "src/combat_session/world_gate.zig", &.{ "combat_session", "battle", "world" } },
        .{ "pause_menu", "src/pause_menu.zig", &.{ "field", "battle", "audio_route" } },
        .{ "world_field", "src/world_field.zig", &.{ "world", "field" } },
        .{ "world_battle", "src/world_battle.zig", &.{ "world", "world_field", "battle", "combat_session", "combat_world_gate", "world_battle_data", "battle_systems", "zon_load", "content_identity" } },
        .{ "world_view", "src/world_view.zig", &.{ "world", "field", "world_art_data", "zon_load" } },
        .{ "demo_batch", "src/demo_batch.zig", &.{ "battle", "field" } },
        .{ "opening_events", "src/opening_events.zig", &.{ "opening_event_data", "zon_load" } },
        .{ "opening_audience", "src/opening_audience.zig", &.{ "validation", "audience_data", "field_dialogue", "field_motion" } },
        .{ "dice_presentation", "src/dice_presentation.zig", &.{ "battle_camera", "field_dialogue", "zon_load" } },
        .{ "opening_event_adapter", "src/opening_event_adapter.zig", &.{ "event_runtime", "opening_audience" } },
        .{ "scene_population", "src/scene_population.zig", &.{ "event_runtime", "zon_load" } },
        .{ "field_ast", "src/compiler/field_ast.zig", &.{ "event_runtime", "route_coordinates", "scene_population" } },
        .{ "scene_dispatch", "src/scene_dispatch.zig", &.{ "scene_population", "event_runtime", "validation", "zon_load" } },
        .{ "field_actors", "src/field_actors.zig", &.{ "event_runtime", "field_motion", "scene_population" } },
        .{ "room2_text", "tests/evidence/field_text/root.zig", &.{ "field_text_data", "field_dialogue", "event_runtime" } },
        .{ "descriptor_release", "src/field_actor/descriptor_release.zig", &.{"movement_batch"} },
        .{ "hero_descriptor", "src/field_actor/hero_descriptor.zig", &.{"field_motion"} },
        .{ "opening_routes", "src/opening/routes.zig", &.{"event_runtime"} },
        .{ "draw_record_queue", "src/draw_record_queue.zig", &.{"event_runtime"} },
        .{ "opening_town", "src/opening/town.zig", &.{"event_runtime"} },
        .{ "opening_dungeon", "src/opening/dungeon.zig", &.{ "event_runtime", "opening_assets" } },
        .{ "opening_battle", "src/opening/battle.zig", &.{ "event_runtime", "battle", "combat_session" } },
        .{ "field_party", "src/field_party/root.zig", &.{"field"} },
        .{ "opening_records", "tests/evidence/opening_records/root.zig", &.{ "field", "field_party", "opening_assets" } },
        .{ "field_events", "src/field_events.zig", &.{ "field", "event_runtime", "scene_population", "field_motion", "field_actors", "field_dialogue", "movement_batch", "descriptor_release", "hero_descriptor", "scene_dispatch", "field_events_data", "audience_data", "fade", "field_party", "audio_route", "zon_load", "content_identity" } },
        .{ "new_game", "src/new_game.zig", &.{ "field", "zon_load" } },
        .{ "field_audio", "src/field_audio.zig", &.{"zon_load"} },
        .{ "field_presentation", "src/field_presentation.zig", &.{ "field", "field_dialogue" } },
        .{ "opening", "src/opening.zig", &.{ "field", "new_game", "opening_events", "opening_audience", "opening_data", "field_audio", "field_presentation", "ui_font", "zon_load" } },
        .{ "opening_start", "src/opening/start.zig", &.{ "battle_rules", "zon_load" } },
        .{ "opening_ledger", "src/campaign/opening_ledger.zig", &.{"opening_assets"} },
        .{ "recruitment", "src/recruitment.zig", &.{"character"} },
        .{ "party_session", "src/party_session/session.zig", &.{ "character", "game_state", "field", "recruitment", "combat_systems", "party_data" } },
        .{ "party_content", "src/party_content.zig", &.{ "party_session", "zon_load" } },
        .{ "opening_party", "src/opening/party/root.zig", &.{ "party_session", "character", "opening_records" } },
        .{ "item_ledger", "src/item_ledger/root.zig", &.{ "character", "field", "party_session", "zon_load" } },
        .{ "route_transitions", "src/route_transitions.zig", &.{ "event_runtime", "validation", "route_coordinates", "zon_load" } },
        .{ "travel_modes", "src/travel_modes/controller.zig", &.{ "route_transitions", "event_runtime", "travel_data" } },
        .{ "travel_checkpoint", "src/travel_modes/checkpoint.zig", &.{ "travel_modes", "route_transitions", "event_runtime" } },
        .{ "travel", "src/travel/root.zig", &.{ "validation", "event_runtime", "world", "campaign_policies", "field_actors", "field_motion", "scene_dispatch", "scene_population", "travel_data", "route_coordinates", "zon_load" } },
        .{ "opening_destination", "src/opening/destination.zig", &.{ "travel", "field", "field_actors", "field_events", "event_runtime", "field_motion", "scene_population", "opening_assets" } },
        .{ "opening_collision", "src/opening/collision/root.zig", &.{ "field_actors", "travel", "field_motion" } },
        .{ "world_graph", "src/world_graph/root.zig", &.{ "world_graph_data", "validation" } },
        .{ "duel", "src/duel.zig", &.{ "duel_data", "zon_load" } },
        .{ "optional_game_contracts", "src/optional_game_contracts.zig", &.{ "battle_rules", "zon_load" } },
    };
    for (core_modules) |spec| r.add(spec[0], spec[1], spec[2]);
    r.bind("owner_state_hq", "hq_state");
    r.bind("palace_fade", "fade");

    const top_modules = [_]ModSpec{
        .{ "hq", "src/hq/root.zig", &.{ "owner_state_hq", "battle", "field", "party_session", "event_runtime", "scene_population", "validation", "campaign_policies", "optional_game_contracts", "hq_data", "zon_load" } },
        .{ "platform_recovery", "src/platform_recovery/root.zig", &.{ "pause_menu", "field_audio", "field", "zon_load" } },
        .{ "journey_manifest", "src/journey_manifest.zig", &.{} },
        .{ "package_host", "src/package_host/root.zig", &.{ "validation", "package_host_data", "hq", "pause_menu", "zon_load", "journey_manifest", "compiled_disc" } },
        .{ "route", "src/campaign/route.zig", &.{"field"} },
        .{ "journey_travel", "src/journey_travel.zig", &.{ "field", "world", "travel_modes", "travel", "travel_data" } },
        .{ "journey_roster", "src/journey_roster.zig", &.{ "character", "field", "party_session" } },
        .{ "journey_save", "src/journey_save.zig", &.{ "character", "field", "campaign_policies", "pause_menu", "route", "campaign_state", "hq_state", "save_file", "journey_travel", "field_actors", "journey_roster", "zon_load", "battle" } },
        .{ "journey_battle", "src/journey_battle.zig", &.{ "character", "battle", "campaign_policies", "field" } },
        .{ "war_session", "src/war_session.zig", &.{ "war", "zon_load" } },
        .{ "war_content", "src/war_content.zig", &.{ "war_data", "zon_load" } },
        .{ "war_view", "src/war_view.zig", &.{ "war", "war_content", "war_data" } },
        .{ "war_view_platform", "src/war_view_platform.zig", &.{ "raylib", "war", "war_view", "ui" } },
        .{ "settings_platform", "src/settings_platform.zig", &.{ "raylib", "pause_menu" } },
        .{ "war_audio_platform", "src/war_audio_platform.zig", &.{ "raylib", "war_sound", "zon_load" } },
        .{ "war_mode", "src/war_mode.zig", &.{ "raylib", "raylib_app", "war", "war_session", "war_content", "war_view", "war_view_platform", "war_audio_platform", "package_host", "settings_platform", "save_file", "war_scenarios_data", "war_manifest_data", "zon_load" } },
        .{ "endings", "src/endings.zig", &.{"zon_load"} },
        .{ "chapters", "tests/evidence/chapters/root.zig", &.{ "event_runtime", "duel", "war", "war_session", "item_ledger", "party_session", "hq", "battle", "field", "endings", "zon_load" } },
        .{ "journey", "src/journey.zig", &.{ "character", "campaign_state", "hq_state", "hq", "new_game", "field", "field_events", "field_dialogue", "field_presentation", "ui_font", "battle", "pause_menu", "recruitment", "party_session", "route", "journey_save", "journey_roster", "journey_battle", "audio_route", "item_ledger", "dice_presentation", "travel_modes", "journey_travel", "item_overload_data", "duel", "war", "war_session", "war_scenarios_data", "endings", "ending_data", "zon_load" } },
        .{ "party_host", "src/party_session/host.zig", &.{ "character", "game_state", "party_session" } },
        .{ "journey_content", "src/journey_content.zig", &.{ "field", "field_events", "battle", "journey", "journey_battle", "ui_font", "item_ledger", "campaign_policies_data", "hq_data", "audio_route", "dice_presentation", "world_view", "zon_load", "journey_manifest", "pause_menu" } },
        .{ "engine", "src/engine.zig", &.{"journey"} },
        .{ "journey_boot", "src/journey_boot.zig", &.{ "field", "battle", "engine", "journey", "journey_content", "new_game", "party_content", "package_host", "save_file", "audio_route", "field_audio" } },
        .{ "journey_persistence", "src/journey_persistence.zig", &.{ "engine", "pause_menu" } },
        .{ "journey_frame", "src/journey_frame.zig", &.{ "journey_clock", "journey_content", "field", "battle", "pause_menu", "raylib", "raylib_app", "platform_recovery", "journey_persistence", "journey", "journey_boot", "game", "audio_route", "ui", "menu_layout", "battle_camera", "world_view", "world", "war_content", "war_view", "war_view_platform", "war_audio_platform", "settings_platform", "war_manifest_data", "endings", "zon_load" } },
        .{ "opening_launch", "src/campaign/opening_launch.zig", &.{ "opening_start", "opening_assets", "opening", "opening_events", "opening_audience", "field", "field_events", "opening_destination", "opening_save_policy", "opening_dungeon", "opening_battle", "opening_party" } },
        .{ "opening_package", "src/campaign/opening_package.zig", &.{ "opening_launch", "field" } },
        .{ "hq_session", "src/hq_session.zig", &.{ "hq", "journey" } },
        .{ "campaign", "src/campaign/root.zig", &.{ "campaign_content_zon", "opening_ledger", "middle_assets", "journey" } },
    };
    for (top_modules) |spec| r.add(spec[0], spec[1], spec[2]);
    r.get("pause_menu").addImport("hq", r.get("hq"));

    const campaign_test = b.step("test-campaign", "Run consolidated campaign and domain integration tests");
    const test_step = b.step("test", "Run headless behavior tests");

    // Primary native executable (headless diagnostics, journey runtime, war mode).
    const journey_exe = r.addRayExe("suikoden-journey", "src/journey_main.zig", raylib, &.{ "journey_boot", "journey_frame", "journey_content", "journey_persistence", "war_mode", "raylib" });
    const install_journey = b.addInstallArtifact(journey_exe, .{});
    b.getInstallStep().dependOn(&install_journey.step);
    b.step("build-journey", "Build only the connected game without launching a window").dependOn(&install_journey.step);
    b.step("run-journey", "Run the connected field/battle episode").dependOn(&b.addRunArtifact(journey_exe).step);
    // Compile the native runtime and views during headless checks without executing a window loop.
    test_step.dependOn(&journey_exe.step);

    const inspect_disc = b.addRunArtifact(b.addExecutable(.{
        .name = "suikoden-package-disc",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/compiler/package_disc.zig"),
            .target = b.graph.host,
            .optimize = optimize,
        }),
    }));
    inspect_disc.addPassthruArgs();
    b.step("inspect-disc", "Identify the selected PS1 source for native packaging").dependOn(&inspect_disc.step);
    const party_packager = b.addRunArtifact(b.addExecutable(.{
        .name = "suikoden-party-package",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/compiler/party_package_main.zig"),
            .target = b.graph.host,
            .optimize = optimize,
            .imports = r.imports(&.{ "party_content", "character_content", "item_tables_content", "preparation_content" }),
        }),
    }));
    party_packager.addPassthruArgs();
    b.step("compile-party-package", "Lower source-pinned party witnesses to package ZON").dependOn(&party_packager.step);

    const package_assembler = b.addExecutable(.{
        .name = "suikoden-package-assembler",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/package_assembler.zig"),
            .target = b.graph.host,
            .optimize = optimize,
            .imports = r.imports(&.{ "field", "opening_package" }),
        }),
    });
    const run_package_assembler = b.addRunArtifact(package_assembler);
    run_package_assembler.addPassthruArgs();
    b.step("assemble-package", "Rebuild the historical scene-based reference package").dependOn(&run_package_assembler.step);

    const bundle_tool = b.addExecutable(.{
        .name = "suikoden-bundle-macos",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bundle_macos.zig"),
            .target = b.graph.host,
            .optimize = optimize,
            .imports = r.imports(&.{ "journey_manifest", "zon_load" }),
        }),
    });
    const run_bundle_tool = b.addRunArtifact(bundle_tool);
    run_bundle_tool.addPassthruArgs();
    b.step("bundle-macos", "Assemble, sign and verify a private macOS candidate").dependOn(&run_bundle_tool.step);
    _ = r.addTest(test_step, "src/bundle_macos.zig", &.{ "journey_manifest", "zon_load" }, false);

    const replay = b.addExecutable(.{
        .name = "simulation-replay",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/simulation_replay.zig"),
            .target = target,
            .optimize = optimize,
            .imports = r.imports(&.{ "engine", "journey", "battle", "field", "field_events" }),
        }),
    });
    replay.stack_size = 64 * 1024 * 1024;
    b.step("simulation-replay", "Build the headless simulation replay runner").dependOn(&b.addInstallArtifact(replay, .{}).step);

    // Core, world, and domain test suites.
    _ = r.addTest(test_step, "src/journey_frame/clock.zig", &.{}, false);
    _ = r.addTest(test_step, "src/fixed_q12.zig", &.{}, false);
    const world_filter = b.option([]const u8, "world-test-filter", "Run matching world tests only");
    const world_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/world.zig"),
            .target = target,
            .optimize = optimize,
            .imports = r.imports(&.{ "world", "field", "world_field", "world_battle", "battle", "world_view", "field_events", "party_session", "party_host", "party_data", "route_transitions", "travel_modes", "travel_checkpoint", "route_data", "journey", "pause_menu", "campaign_policies", "combat_session", "character" }),
        }),
        .filters = if (world_filter) |filter| &.{filter} else &.{},
    });
    // Additive Opening field-event state; keep deep replay fixtures off the default test stack.
    world_tests.stack_size = 64 * 1024 * 1024;
    b.step("test-world", "Check source world traversal and encounter boundaries without media").dependOn(&b.addRunArtifact(world_tests).step);

    _ = r.addTest(test_step, "tests/event_runtime.zig", &.{ "event_runtime", "opening_event_adapter", "opening_audience", "field_actors", "wheel_data" }, true);
    _ = r.addTest(test_step, "tests/scene_population.zig", &.{ "scene_population", "event_runtime", "pause_menu" }, true);
    _ = r.addTest(test_step, "tests/duel.zig", &.{"duel"}, false);
    _ = r.addTest(test_step, "tests/room_package.zig", &.{ "field", "save_file", "pause_menu" }, false);
    _ = r.addTest(test_step, "tests/journey_content.zig", &.{ "journey_content", "journey", "battle", "field", "party_content", "party_session", "party_data", "journey_boot", "event_runtime", "ui_font", "pause_menu", "opening" }, false);
    _ = r.addTest(test_step, "tests/root.zig", &.{ "game", "field", "battle", "save_file", "pause_menu", "journey", "journey_clock", "party_session", "party_data", "opening", "opening_events", "opening_audience", "demo_batch", "audio_route", "ui_font", "battle_camera", "dice_presentation", "campaign", "campaign_policies_data" }, false);
    _ = r.addTest(test_step, "tests/route_transitions.zig", &.{ "route_transitions", "event_runtime" }, true);
    _ = r.addTest(test_step, "tests/scene_dispatch.zig", &.{ "scene_dispatch", "scene_population", "event_runtime" }, true);
    _ = r.addTest(test_step, "tests/war.zig", &.{"war"}, true);
    _ = r.addTest(test_step, "tests/war_content.zig", &.{"war_content"}, true);
    const embedded_war_tests = b.step("test-embedded-war", "Validate the rules, manifest and resource pool selected for runtime embedding");
    _ = r.addTest(embedded_war_tests, "tests/war_embedded.zig", &.{ "war", "war_content", "war_scenarios_data", "war_manifest_data" }, false);
    _ = r.addTest(test_step, "tests/war_session.zig", &.{ "war", "war_session", "zon_load" }, true);
    const war_playback_tests = b.step("test-war-playback", "Check war sessions, music routing and effects");
    _ = r.addTest(war_playback_tests, "tests/war_session.zig", &.{ "war", "war_session", "zon_load" }, true);
    _ = r.addTest(war_playback_tests, "tests/audio_route.zig", &.{"audio_route"}, true);
    const war_audio_files = r.addTest(war_playback_tests, "src/war_audio_platform.zig", &.{ "raylib", "war_sound", "zon_load" }, false);
    war_audio_files.root_module.linkLibrary(raylib.artifact("raylib"));
    _ = r.addTest(test_step, "tests/war_view.zig", &.{ "war", "war_content", "war_view" }, true);

    _ = r.addTest(b.step("test-settings", "Check ZON settings persistence"), "tests/settings.zig", &.{"settings"}, false);
    const zon_tests = b.step("test-zon-data", "Check ZON data and the native inn extractor");
    _ = r.addTest(zon_tests, "tests/zon_data.zig", &.{ "field", "new_game", "new_game_data", "world" }, false);
    const setup_zon_deps = &.{ "combat_systems", "field_events", "combat_systems_data", "field_events_data", "zon_load", "battle_systems", "battle_systems_data", "package_host", "journey_manifest" };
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

    const compiler_tests = b.step("test-compiler", "Check the native disc reader, LZSS decoder, JSON writer, text decoder and duel compiler");
    _ = r.addTest(compiler_tests, "src/compiler/disc.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/lzss.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/zon_fmt.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/field_ast.zig", &.{ "event_runtime", "route_coordinates", "scene_population" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/field_command_builder.zig", &.{ "event_runtime", "route_coordinates", "scene_population" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/text.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/duels.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/war_rules.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/war_visual.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/war_text.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/ps1_release.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/new_game_seed.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/catalog.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/items.zig", &.{}, false);
    const battle_section_tests = b.step("test-battle-sections", "Check battle section framing, pose sampling and script references");
    _ = r.addTest(battle_section_tests, "src/compiler/battle_sections.zig", &.{}, false);
    compiler_tests.dependOn(battle_section_tests);
    _ = r.addTest(compiler_tests, "src/compiler/identity.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/ledger.zig", &.{}, false);
    const audio_compiler_tests = b.step("test-audio", "Check the native A1-A5 production audio compiler modules");
    _ = r.addTest(audio_compiler_tests, "src/compiler/audio.zig", &.{}, false);
    _ = r.addTest(audio_compiler_tests, "src/compiler/defeat.zig", &.{}, false);
    _ = r.addTest(audio_compiler_tests, "src/compiler/jukebox.zig", &.{}, false);
    _ = r.addTest(audio_compiler_tests, "src/compiler/region.zig", &.{}, false);
    _ = r.addTest(audio_compiler_tests, "src/compiler/vab.zig", &.{}, false);
    _ = r.addTest(audio_compiler_tests, "src/compiler/spu.zig", &.{}, false);
    _ = r.addTest(audio_compiler_tests, "src/compiler/sound_context.zig", &.{}, false);
    _ = r.addTest(audio_compiler_tests, "src/compiler/battle_sfx.zig", &.{}, false);
    _ = r.addTest(audio_compiler_tests, "src/compiler/dice_audio.zig", &.{}, false);
    _ = r.addTest(audio_compiler_tests, "src/compiler/canonical_audio.zig", &.{}, false);
    compiler_tests.dependOn(audio_compiler_tests);
    _ = r.addTest(compiler_tests, "src/compiler/field.zig", &.{ "field", "field_events", "scene_population", "event_runtime", "route_coordinates", "zon_load" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/field_art_input.zig", &.{ "field", "zon_load" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/field_collision.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/psx_vram.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/area_art.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/room_art_compose.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_ground.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_art.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_actor_ir.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_combat_actors.zig", &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_unites.zig", &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_enemy_specials.zig", &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_trial_graphics.zig", &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_spell_source.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_spell_assets.zig", &.{ "battle_camera_content", "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_spell_scenes.zig", &.{"battle_camera_content"}, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_systems.zig", &.{ "character_content", "item_tables_content", "growth_content", "magic_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_core.zig", &.{ "battle_camera_content", "character_content", "item_tables_content", "growth_content", "magic_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/encounters.zig", &.{"encounter_content"}, false);
    _ = r.addTest(compiler_tests, "src/compiler/catalog.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/characters.zig", &.{"character_content"}, false);
    _ = r.addTest(compiler_tests, "src/compiler/item_tables.zig", &.{"item_tables_content"}, false);
    _ = r.addTest(compiler_tests, "src/compiler/growth.zig", &.{"growth_content"}, false);
    _ = r.addTest(compiler_tests, "src/compiler/preparation.zig", &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/magic.zig", &.{ "item_tables_content", "magic_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/party_catalogue.zig", &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/services.zig", &.{ "inn_content", "item_tables_content", "services_content" }, false);
    _ = r.addTest(compiler_tests, "tests/growth_conformance.zig", &.{ "growth_content", "battle_rules" }, false);

    const gameplay_tests = b.step("test-gameplay", "Check the native C1-C8 character and gameplay compiler modules and consumer conformance");
    _ = r.addTest(gameplay_tests, "src/compiler/disc.zig", &.{}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/text.zig", &.{}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/items.zig", &.{}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/identity.zig", &.{}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/ledger.zig", &.{}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/catalog.zig", &.{}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/characters.zig", &.{"character_content"}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/item_tables.zig", &.{"item_tables_content"}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/growth.zig", &.{"growth_content"}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/preparation.zig", &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(gameplay_tests, "src/compiler/magic.zig", &.{ "item_tables_content", "magic_content", "preparation_content" }, false);
    _ = r.addTest(gameplay_tests, "src/compiler/party_catalogue.zig", &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(gameplay_tests, "src/compiler/services.zig", &.{ "inn_content", "item_tables_content", "services_content" }, false);
    _ = r.addTest(gameplay_tests, "tests/growth_conformance.zig", &.{ "growth_content", "battle_rules" }, false);

    const inn_compiler = b.addExecutable(.{
        .name = "suikoden-compiler",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/compiler/main.zig"),
            .target = b.graph.host,
            .optimize = optimize,
            .imports = r.imports(&.{
                "battle_camera_content",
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
                "dice_presentation",
                "audio_route",
            }),
        }),
    });
    const run_inn_compiler = b.addRunArtifact(inn_compiler);
    run_inn_compiler.addPassthruArgs();
    b.step("compile-inn", "Compile inn rules to ZON from the disc or an extracted overlay; also gates --verify-disc/--verify-lzss").dependOn(&run_inn_compiler.step);
    b.step("compile-duels", "Compile source-backed duel rules JSON on stdout from the disc").dependOn(&run_inn_compiler.step);
    const run_duel_compiler = b.addRunArtifact(special_battle_compiler);
    run_duel_compiler.addArg("duel-presentation");
    run_duel_compiler.addPassthruArgs();
    b.step("compile-duel-presentation", "Compile duel rules and presentation into a fresh candidate directory").dependOn(&run_duel_compiler.step);
    const run_war_rules_compiler = b.addRunArtifact(special_battle_compiler);
    run_war_rules_compiler.addArg("war-rules");
    run_war_rules_compiler.addPassthruArgs();
    b.step("compile-war-rules", "Compile the nine war scenarios into a fresh candidate directory").dependOn(&run_war_rules_compiler.step);
    const run_war_visual_witness = b.addRunArtifact(special_battle_compiler);
    run_war_visual_witness.addArg("war-visual-witness");
    run_war_visual_witness.addPassthruArgs();
    b.step("verify-war-visual", "Emit a war visual decoder witness for the independent parity gate").dependOn(&run_war_visual_witness.step);
    const run_war_text_witness = b.addRunArtifact(special_battle_compiler);
    run_war_text_witness.addArg("war-text-witness");
    run_war_text_witness.addPassthruArgs();
    b.step("verify-war-text", "Emit a war text decoder witness for the independent parity gate").dependOn(&run_war_text_witness.step);
    b.step("compile-items", "Compile shop rules JSON from the disc into an output directory").dependOn(&run_inn_compiler.step);
    b.step("compile-ledger", "Compile the item identity packet from the disc and the reviewed admission").dependOn(&run_inn_compiler.step);
    b.step("compile-audio", "Compile the opening and battle audio candidates from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-defeat", "Compile the game-over CD-XA candidate from the raw image").dependOn(&run_inn_compiler.step);
    b.step("compile-region", "Compile the region BGM manifest and tracks from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-vab", "Compile version-6 VAB banks to mono VAG WAVs from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-sound-context", "Compile static regional/point sound bank context JSON from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-sfx", "Compile SPU battle SFX WAVs and manifest from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-dice-audio", "Compile dice music and SFX candidates from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-field-audio", "Compile canonical field music streams and founding CD-XA from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-canonical-audio", "Compile the complete canonical audio directory from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-field", "Compile the qualified field-event packet from the disc and decoded art").dependOn(&run_inn_compiler.step);
    b.step("compile-room-art", "Compile canonical field/world PNGs, shared atlas and ZON room, UI and art metadata from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-journey-encounters", "Join battle discovery and room metadata into journey.zon").dependOn(&run_inn_compiler.step);
    b.step("compile-dice-art", "Compile pinned dice presentation and disc atlases").dependOn(&run_inn_compiler.step);
    b.step("merge-sfx", "Join validated native sound cue manifests").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-core", "Compile canonical battle core JSON and PNGs (floor, ground, actors) from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-full", "Compile complete canonical battle/trial.json, unites.json and compacted actors/floor/ground PNGs (Phase 2B-3) from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-actors-2b1", "Compile Phase 2B-1 battle actor IR, physical runes, counter and ranged/melee bindings from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-unites-2b2a", "Compile Phase 2B-2a Unite attack controllers, programs and animations from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-unites", "Compile complete canonical battle/unites.json (Phase 2B-2) from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-encounters", "Compile or inspect candidate world encounter ZON").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-sections", "Inspect native 04_PLAY battle sections and BATTLE.BIN blobs").dependOn(&run_inn_compiler.step);

    const ui_media_compiler = b.addExecutable(.{
        .name = "suikoden-ui-media-compiler",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/compiler/ui_media_main.zig"),
            .target = b.graph.host,
            .optimize = optimize,
            .imports = r.imports(&.{"character_content"}),
        }),
    });
    const run_ui_media_compiler = b.addRunArtifact(ui_media_compiler);
    run_ui_media_compiler.addPassthruArgs();
    b.step("compile-ui-media", "Compile UI or cinematic resources into a fresh candidate").dependOn(&run_ui_media_compiler.step);
    const ui_media_tests = b.step("test-ui-media", "Run focused native UI/media decoder tests");
    for ([_][]const u8{
        "src/compiler/title_art.zig",
        "src/compiler/str_stream.zig",
        "src/compiler/str_package.zig",
        "src/compiler/ui_art.zig",
        "src/compiler/portrait_art.zig",
        "src/compiler/ending_source.zig",
    }) |ui_test_path| {
        _ = r.addTest(ui_media_tests, ui_test_path, &.{}, false);
    }
    compiler_tests.dependOn(ui_media_tests);

    const world_layer_compiler = b.addExecutable(.{
        .name = "suikoden-world-compiler",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/compiler/world_main.zig"),
            .target = b.graph.host,
            .optimize = optimize,
        }),
    });
    const run_world_layer_compiler = b.addRunArtifact(world_layer_compiler);
    run_world_layer_compiler.addPassthruArgs();
    b.step("compile-world-layer", "Compile canonical world geography and travel layer into a fresh candidate").dependOn(&run_world_layer_compiler.step);

    const gameplay_compiler = b.addExecutable(.{
        .name = "suikoden-gameplay-compiler",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/compiler/gameplay_main.zig"),
            .target = b.graph.host,
            .optimize = optimize,
            .imports = r.imports(&.{ "inn_content", "character_content", "item_tables_content", "growth_content", "preparation_content", "magic_content", "services_content" }),
        }),
    });
    const run_gameplay_compiler = b.addRunArtifact(gameplay_compiler);
    run_gameplay_compiler.addPassthruArgs();
    b.step("compile-gameplay", "Compile canonical character, item, growth, preparation, magic, catalogue, ledger and service data from the disc").dependOn(&run_gameplay_compiler.step);
    _ = r.addTest(b.step("test-hq-launch", "Check the production HQ context entry point"), "tests/hq/launch.zig", &.{"hq"}, false);
    _ = r.addTest(b.step("test-hq-session", "Check the production HQ constructor"), "tests/hq/session.zig", &.{"hq_session"}, false);

    _ = r.addTest(campaign_test, "tests/opening_suite.zig", &.{ "zon_load", "field", "battle", "pause_menu", "event_runtime", "opening", "opening_audience", "room2_text", "opening_assets", "opening_audio", "movement_batch", "descriptor_release", "hero_descriptor", "opening_routes", "palace_fade", "opening_town", "draw_record_queue", "opening_dungeon", "opening_battle", "combat_session", "opening_records", "area_host", "opening_party", "party_session", "party_data", "party_content", "opening_destination", "travel", "opening_collision", "field_actors", "field_events", "opening_ledger", "route", "opening_package", "journey", "journey_content", "journey_boot", "field_dialogue" }, false);
    _ = r.addTest(campaign_test, "tests/campaign_policies_suite.zig", &.{ "campaign_policies", "campaign_policies_data", "battle_rules", "battle", "field", "party_session", "item_ledger", "world", "world_view", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/travel_suite.zig", &.{ "travel", "travel_data", "event_runtime", "pause_menu", "campaign_policies", "world", "field_actors", "opening_audience", "scene_dispatch", "scene_population", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/battle_systems_suite.zig", &.{ "battle_systems", "battle_systems_data", "battle_rules", "battle_status", "campaign_policies", "battle", "world_battle", "world", "field", "combat_session" }, true);
    _ = r.addTest(campaign_test, "tests/combat_systems_suite.zig", &.{ "combat_systems", "combat_systems_data", "battle", "battle_rules", "field", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/hq_suite.zig", &.{ "hq", "hq_data", "event_runtime", "scene_population", "battle", "field", "party_session", "optional_game_contracts", "hq_session", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/package_host_suite.zig", &.{ "world_graph", "package_host", "package_host_data", "platform_recovery", "pause_menu", "field", "hq", "hq_data", "opening_data" }, true);
    _ = r.addTest(campaign_test, "tests/chapters_suite.zig", &.{ "chapters", "middle_assets", "final_assets", "event_runtime", "duel", "war", "war_session", "battle", "item_ledger", "campaign_policies_data", "party_session", "hq", "hq_data", "field", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/endings.zig", &.{ "endings", "ending_data", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/campaign_status.zig", &.{"campaign"}, false);
    _ = r.addTest(campaign_test, "tests/character_domain.zig", &.{ "character", "party_session" }, true);
    _ = r.addTest(campaign_test, "tests/optional_game_contracts.zig", &.{"optional_game_contracts"}, false);
}
