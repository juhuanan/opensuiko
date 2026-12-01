const std = @import("std");

const ModSpec = struct { []const u8, []const u8, []const []const u8 };

const Registry = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    test_filter: ?[]const u8,
    test_file: ?[]const u8,
    test_step: *std.Build.Step,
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
        run.step.name = self.b.fmt("run {s}", .{source_path});
        // Runtime packages and fixtures can change without recompiling the tests.
        run.has_side_effects = true;
        if (cwd_parent) run.setCwd(self.b.path(".."));
        if (step) |s| {
            if (s != self.test_step or self.test_file == null) s.dependOn(&run.step);
        }
        self.registerTestFile(source_path, &run.step);
        return compile;
    }

    // The ordinary suites already import these tests. Create another compilation
    // root only when a developer selects a domain directly.
    fn addFocusedDomains(self: *const Registry, paths: []const []const u8, deps: []const []const u8, cwd_parent: bool) ?*std.Build.Step.Compile {
        const file = self.test_file orelse return null;
        for (paths) |path| {
            if (std.mem.eql(u8, file, path)) {
                return self.addTest(null, path, deps, cwd_parent);
            }
        }
        return null;
    }

    fn registerTestFile(self: *const Registry, path: []const u8, run: *std.Build.Step) void {
        if (self.test_file) |file| {
            // Some compiler roots also belong to a domain suite.
            if (self.test_step.dependencies.items.len == 0 and std.mem.eql(u8, file, path)) self.test_step.dependOn(run);
        }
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
    const test_step = b.step("test", "Run headless behavior tests");
    var r = Registry{
        .b = b,
        .target = target,
        .optimize = optimize,
        .test_filter = b.option([]const u8, "test-filter", "Run matching headless tests only"),
        .test_file = b.option([]const u8, "test-file", "Use test to run only this test root, e.g. tests/root.zig or src/compiler/field.zig"),
        .test_step = test_step,
    };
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
        .{ "content_identity", "src/content_identity.zig", &.{} },
        .{ "campaign_content_zon", "assets/campaign/content_zon.zig", &.{} },
        .{ "audio_route", "src/audio_route.zig", &.{"zon_load"} },
        .{ "menu_layout", "src/menu_layout.zig", &.{} },
        .{ "settings", "src/settings.zig", &.{} },
        .{ "journey_clock", "src/journey_frame/clock.zig", &.{} },
        .{ "route_coordinates", "src/route_coordinates.zig", &.{} },
        .{ "event_runtime", "src/event_runtime.zig", &.{ "route_coordinates", "zon_load" } },
        .{ "game_state", "src/game_state.zig", &.{ "event_runtime", "item_data", "zon_load" } },
        .{ "character", "src/character.zig", &.{ "game_state", "battle_rules" } },
        .{ "opening_audio", "tests/reference/opening_proto/opening_audio/root.zig", &.{"zon_load"} },
        .{ "movement_batch", "src/movement_batch.zig", &.{} },
        .{ "area_host", "src/area_host/root.zig", &.{ "field_effect_data", "wheel_data", "event_runtime" } },
        .{ "fade", "src/field_fade.zig", &.{} },
        .{ "opening_save_policy", "tests/reference/opening_proto/opening/save_policy.zig", &.{"zon_load"} },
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
        .{ "campaign_policies", "src/campaign_policies/root.zig", &.{ "battle_rules", "campaign_policies_data", "zon_load" } },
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
        .{ "battle", "src/battle.zig", &.{ "content_identity", "character", "field", "game", "validation", "battle_rules", "battle_rewards", "battle_status", "battle_damage", "battle_presentation_flow", "battle_turn", "battle_camera", "combat_systems", "battle_systems", "zon_load" } },
        .{ "combat_session", "src/combat_session/session.zig", &.{ "content_identity", "battle", "battle_rules", "battle_systems" } },
        .{ "combat_world_gate", "src/combat_session/world_gate.zig", &.{ "combat_session", "battle", "world" } },
        .{ "pause_menu", "src/pause_menu.zig", &.{ "field", "battle", "audio_route", "settings" } },
        .{ "world_field", "src/world_field.zig", &.{ "world", "field" } },
        .{ "world_battle", "src/world_battle.zig", &.{ "content_identity", "world", "world_field", "battle", "combat_session", "combat_world_gate", "world_battle_data", "battle_systems", "zon_load" } },
        .{ "world_view", "src/world_view.zig", &.{ "world", "field", "world_art_data", "zon_load" } },
        .{ "demo_batch", "src/demo_batch.zig", &.{ "battle", "field" } },
        .{ "opening_events", "tests/reference/opening_proto/opening_events.zig", &.{ "opening_event_data", "zon_load" } },
        .{ "opening_audience", "tests/reference/opening_proto/opening_audience.zig", &.{ "validation", "audience_data", "field_dialogue", "field_motion", "zon_load" } },
        .{ "dice_presentation", "src/dice_presentation.zig", &.{ "battle_camera", "field_dialogue", "zon_load" } },
        .{ "opening_event_adapter", "tests/reference/opening_proto/opening_event_adapter.zig", &.{ "event_runtime", "opening_audience" } },
        .{ "scene_population", "src/scene_population.zig", &.{ "event_runtime", "zon_load" } },
        .{ "field_ast", "src/compiler/field_ast.zig", &.{ "event_runtime", "route_coordinates", "scene_population" } },
        .{ "scene_dispatch", "src/scene_dispatch.zig", &.{ "scene_population", "event_runtime", "validation", "zon_load" } },
        .{ "field_actors", "src/field_actors.zig", &.{ "event_runtime", "field_motion", "scene_population" } },
        .{ "room2_text", "tests/evidence/field_text/root.zig", &.{ "field_text_data", "field_dialogue", "event_runtime", "zon_load" } },
        .{ "descriptor_release", "src/field_actor/descriptor_release.zig", &.{"movement_batch"} },
        .{ "hero_descriptor", "src/field_actor/hero_descriptor.zig", &.{"field_motion"} },
        .{ "opening_routes", "tests/reference/opening_proto/opening/routes.zig", &.{ "event_runtime", "zon_load" } },
        .{ "draw_record_queue", "src/draw_record_queue.zig", &.{"event_runtime"} },
        .{ "opening_town", "tests/reference/opening_proto/opening/town.zig", &.{ "event_runtime", "zon_load" } },
        .{ "opening_dungeon", "tests/reference/opening_proto/opening/dungeon.zig", &.{ "event_runtime", "opening_assets", "zon_load" } },
        .{ "opening_battle", "tests/reference/opening_proto/opening/battle.zig", &.{ "event_runtime", "battle", "combat_session", "zon_load" } },
        .{ "field_party", "src/field_party/root.zig", &.{ "field", "zon_load" } },
        .{ "opening_records", "tests/evidence/opening_records/root.zig", &.{ "field", "field_party", "opening_assets" } },
        .{ "field_events", "src/field_events.zig", &.{ "content_identity", "field", "event_runtime", "scene_population", "field_motion", "field_actors", "field_dialogue", "movement_batch", "descriptor_release", "hero_descriptor", "scene_dispatch", "field_events_data", "audience_data", "fade", "field_party", "audio_route", "zon_load" } },
        .{ "new_game", "src/new_game.zig", &.{ "field", "zon_load" } },
        .{ "field_audio", "src/field_audio.zig", &.{"zon_load"} },
        .{ "field_presentation", "src/field_presentation.zig", &.{ "field", "field_dialogue" } },
        .{ "opening", "tests/reference/opening_proto/opening.zig", &.{ "field", "new_game", "opening_events", "opening_audience", "opening_data", "field_audio", "field_presentation", "ui_font", "zon_load" } },
        .{ "opening_ledger", "src/campaign/opening_ledger.zig", &.{ "opening_assets", "zon_load" } },
        .{ "recruitment", "src/recruitment.zig", &.{"character"} },
        .{ "party_session", "src/party_session/session.zig", &.{ "character", "game_state", "field", "recruitment", "combat_systems", "party_data", "zon_load" } },
        .{ "party_content", "src/party_content.zig", &.{ "party_session", "zon_load" } },
        .{ "opening_party", "tests/reference/opening_proto/opening/party/root.zig", &.{ "party_session", "character", "opening_records", "zon_load" } },
        .{ "item_ledger", "src/item_ledger/root.zig", &.{ "character", "field", "party_session", "zon_load" } },
        .{ "route_transitions", "src/route_transitions.zig", &.{ "event_runtime", "validation", "route_coordinates", "zon_load" } },
        .{ "travel_modes", "src/travel_modes/controller.zig", &.{ "route_transitions", "event_runtime", "travel_data" } },
        .{ "travel_checkpoint", "src/travel_modes/checkpoint.zig", &.{ "travel_modes", "route_transitions", "event_runtime" } },
        .{ "travel", "src/travel/root.zig", &.{ "validation", "event_runtime", "world", "campaign_policies", "field_actors", "field_motion", "scene_dispatch", "scene_population", "travel_data", "route_coordinates", "zon_load" } },
        .{ "opening_destination", "tests/reference/opening_proto/opening/destination.zig", &.{ "travel", "field", "field_actors", "field_events", "event_runtime", "field_motion", "scene_population", "opening_assets", "zon_load" } },
        .{ "opening_collision", "tests/reference/opening_proto/opening/collision/root.zig", &.{ "field_actors", "travel", "field_motion" } },
        .{ "world_graph", "src/world_graph/root.zig", &.{ "world_graph_data", "validation", "zon_load" } },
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
        .{ "journey_save", "src/journey_save.zig", &.{ "battle", "character", "field", "campaign_policies", "pause_menu", "route", "campaign_state", "hq_state", "save_file", "journey_travel", "field_actors", "journey_roster", "zon_load" } },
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
        .{ "journey_content", "src/journey_content.zig", &.{ "journey_manifest", "pause_menu", "field", "field_events", "battle", "journey", "journey_battle", "ui_font", "item_ledger", "campaign_policies_data", "hq_data", "audio_route", "dice_presentation", "world_view", "zon_load" } },
        .{ "engine", "src/engine.zig", &.{"journey"} },
        .{ "journey_boot", "src/journey_boot.zig", &.{ "field", "battle", "engine", "journey", "journey_content", "new_game", "party_content", "package_host", "save_file", "audio_route", "field_audio" } },
        .{ "journey_persistence", "src/journey_persistence.zig", &.{ "engine", "pause_menu" } },
        .{ "journey_frame", "src/journey_frame.zig", &.{ "journey_clock", "journey_content", "field", "battle", "pause_menu", "raylib", "raylib_app", "platform_recovery", "journey_persistence", "journey", "journey_boot", "game", "audio_route", "ui", "menu_layout", "battle_camera", "world_view", "world", "war_content", "war_view", "war_view_platform", "war_audio_platform", "settings_platform", "war_manifest_data", "endings", "zon_load" } },
        .{ "hq_session", "src/hq_session.zig", &.{ "hq", "journey" } },
        .{ "campaign", "src/campaign/root.zig", &.{ "zon_load", "campaign_content_zon", "opening_ledger", "middle_assets", "journey" } },
    };
    for (top_modules) |spec| r.add(spec[0], spec[1], spec[2]);
    r.get("pause_menu").addImport("hq", r.get("hq"));

    const campaign_test = b.step("test-campaign", "Run consolidated campaign and domain integration tests");

    // Primary native executable (headless diagnostics, journey runtime, war mode).
    const journey_exe = r.addRayExe("suikoden-journey", "src/journey_main.zig", raylib, &.{ "journey_boot", "journey_frame", "journey_content", "journey_persistence", "war_mode", "raylib" });
    const install_journey = b.addInstallArtifact(journey_exe, .{});
    b.getInstallStep().dependOn(&install_journey.step);
    b.step("build-journey", "Build only the connected game without launching a window").dependOn(&install_journey.step);
    b.step("run-journey", "Run the connected field/battle episode").dependOn(&b.addRunArtifact(journey_exe).step);
    // Compile the native runtime and views during headless checks without executing a window loop.
    if (r.test_file == null and r.test_filter == null) test_step.dependOn(&journey_exe.step);

    const prepare_layout = b.addRunArtifact(b.addExecutable(.{
        .name = "prepare-layout",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/prepare_layout.zig"),
            .target = b.graph.host,
            .optimize = optimize,
            .imports = r.imports(&.{"zon_load"}),
        }),
    }));
    prepare_layout.addPassthruArgs();
    b.step("prepare-layout", "Restore legacy extraction paths from the ZON map").dependOn(&prepare_layout.step);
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
    b.step("compile-party-package", "Compile the party catalogue and ownership bindings to package ZON").dependOn(&party_packager.step);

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

    const replay_deps = &.{ "engine", "journey", "battle", "field", "field_events", "zon_load" };
    _ = r.addTest(test_step, "tests/simulation_replay.zig", replay_deps, false);
    const replay = b.addExecutable(.{
        .name = "simulation-replay",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/simulation_replay.zig"),
            .target = target,
            .optimize = optimize,
            .imports = r.imports(replay_deps),
        }),
    });
    replay.stack_size = 64 * 1024 * 1024;
    b.step("simulation-replay", "Build the headless simulation replay runner").dependOn(&b.addInstallArtifact(replay, .{}).step);

    // Core, world, and domain test suites.
    _ = r.addTest(test_step, "src/journey_frame/clock.zig", &.{}, false);
    _ = r.addTest(test_step, "src/fixed_q12.zig", &.{}, false);
    const world_filter = b.option([]const u8, "world-test-filter", "Run matching world tests only");
    const world_test_deps: []const []const u8 = &.{ "world", "field", "world_field", "world_battle", "battle", "world_view", "field_events", "party_session", "party_host", "party_data", "route_transitions", "travel_modes", "travel_checkpoint", "route_data", "journey", "pause_menu", "campaign_policies", "combat_session", "character" };
    const world_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/world.zig"),
            .target = target,
            .optimize = optimize,
            .imports = r.imports(world_test_deps),
        }),
        .filters = if (world_filter orelse r.test_filter) |filter| &.{filter} else &.{},
    });
    // Additive Opening field-event state; keep deep replay fixtures off the default test stack.
    world_tests.stack_size = 64 * 1024 * 1024;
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
        domain.stack_size = world_tests.stack_size;
        domain.filters = world_tests.filters;
    }

    const event_test_deps: []const []const u8 = &.{ "event_runtime", "opening_event_adapter", "opening_audience", "field_actors", "wheel_data", "zon_load" };
    _ = r.addTest(test_step, "tests/event_runtime.zig", event_test_deps, true);
    _ = r.addFocusedDomains(&.{
        "tests/event_dialogue.zig",
        "tests/event_playback.zig",
        "tests/event_transactions.zig",
        "tests/event_validation.zig",
        "tests/event_wheel.zig",
    }, event_test_deps, true);
    _ = r.addTest(test_step, "tests/scene_population.zig", &.{ "scene_population", "event_runtime", "pause_menu" }, true);
    _ = r.addTest(test_step, "tests/duel.zig", &.{"duel"}, false);
    _ = r.addTest(test_step, "tests/room_package.zig", &.{ "field", "save_file", "pause_menu" }, false);
    const journey_content_test_deps: []const []const u8 = &.{ "journey_content", "journey", "battle", "field", "party_content", "party_session", "party_data", "journey_boot", "event_runtime", "ui_font", "pause_menu", "opening", "zon_load" };
    _ = r.addTest(test_step, "tests/journey_content.zig", journey_content_test_deps, false);
    _ = r.addFocusedDomains(&.{
        "tests/journey_content_battles.zig",
        "tests/journey_content_dialogue.zig",
        "tests/journey_content_field.zig",
        "tests/journey_content_loading.zig",
        "tests/journey_content_modes.zig",
    }, journey_content_test_deps, false);
    _ = r.addTest(test_step, "tests/root.zig", &.{ "game", "field", "battle", "save_file", "pause_menu", "journey", "journey_clock", "party_session", "party_data", "opening", "opening_events", "opening_audience", "demo_batch", "audio_route", "ui_font", "battle_camera", "dice_presentation", "campaign", "campaign_policies_data", "zon_load" }, false);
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
    }, &.{ "battle", "battle_camera", "field", "game" }, false);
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
    _ = r.addTest(test_step, "tests/route_transitions.zig", &.{ "route_transitions", "event_runtime" }, true);
    _ = r.addTest(test_step, "tests/scene_dispatch.zig", &.{ "scene_dispatch", "scene_population", "event_runtime", "zon_load" }, true);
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
    r.addData("reference_fixtures", b.path("../kit/data/reports/game_reference/fixtures.zig"));
    const zon_tests = b.step("test-zon-data", "Check ZON data and the native inn extractor");
    _ = r.addTest(zon_tests, "tests/zon_data.zig", &.{ "reference_fixtures", "field", "new_game", "new_game_data", "world" }, false);
    const setup_zon_deps = &.{ "reference_fixtures", "combat_systems", "field_events", "combat_systems_data", "field_events_data", "zon_load", "battle_systems", "battle_systems_data", "package_host", "journey_manifest", "hq", "hq_data" };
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
    _ = r.addTest(field_wire_tests, "src/content_identity.zig", &.{}, false);
    _ = r.addTest(field_wire_tests, "tests/native_field_contract.zig", &.{ "field_events", "zon_load" }, false);
    compiler_tests.dependOn(field_wire_tests);
    _ = r.addTest(compiler_tests, "src/prepare_layout.zig", &.{"zon_load"}, false);
    for ([_][]const u8{
        "src/compiler/rgba_png.zig",
        "src/compiler/japanese_dialogue.zig",
        "src/compiler/ps1_release.zig",
        "src/compiler/new_game_seed.zig",
        "src/compiler/lzss.zig",
        "src/compiler/zon_fmt.zig",
    }) |path| _ = r.addTest(compiler_tests, path, &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/field_ast.zig", &.{ "event_runtime", "route_coordinates", "scene_population" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/field_command_builder.zig", &.{ "event_runtime", "route_coordinates", "scene_population" }, false);
    for ([_][]const u8{
        "src/compiler/duels.zig",
        "src/compiler/war_rules.zig",
        "src/compiler/war_visual.zig",
        "src/compiler/war_text.zig",
    }) |path| _ = r.addTest(compiler_tests, path, &.{}, false);
    const battle_section_tests = b.step("test-battle-sections", "Check battle section framing, pose sampling and script references");
    _ = r.addTest(battle_section_tests, "src/compiler/battle_sections.zig", &.{}, false);
    compiler_tests.dependOn(battle_section_tests);
    const audio_compiler_tests = b.step("test-audio", "Check the native A1-A5 production audio compiler modules");
    for ([_][]const u8{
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
    }) |path| _ = r.addTest(audio_compiler_tests, path, &.{}, false);
    compiler_tests.dependOn(audio_compiler_tests);
    _ = r.addTest(compiler_tests, "src/compiler/field.zig", &.{ "field", "field_events", "scene_population", "event_runtime", "route_coordinates", "zon_load" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/field_art_input.zig", &.{ "field", "zon_load" }, false);
    for ([_][]const u8{
        "src/compiler/field_collision.zig",
        "src/compiler/psx_vram.zig",
        "src/compiler/area_art.zig",
        "src/compiler/room_art_compose.zig",
        "src/compiler/battle_ground.zig",
        "src/compiler/battle_art.zig",
        "src/compiler/battle_actor_ir.zig",
    }) |path| _ = r.addTest(compiler_tests, path, &.{}, false);
    for ([_][]const u8{
        "src/compiler/battle_combat_actors.zig",
        "src/compiler/battle_unites.zig",
        "src/compiler/battle_enemy_specials.zig",
        "src/compiler/battle_trial_graphics.zig",
    }) |path| _ = r.addTest(compiler_tests, path, &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_spell_source.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_spell_assets.zig", &.{ "battle_camera_content", "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_spell_scenes.zig", &.{"battle_camera_content"}, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_systems.zig", &.{ "character_content", "item_tables_content", "growth_content", "magic_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/battle_core.zig", &.{ "battle_camera_content", "character_content", "item_tables_content", "growth_content", "magic_content", "preparation_content" }, false);
    _ = r.addTest(compiler_tests, "src/compiler/encounters.zig", &.{"encounter_content"}, false);
    // The private-disc comparison is opt-in through -Dtest-file.
    _ = r.addTest(null, "src/compiler/source_inputs_test.zig", &.{ "party_content", "magic_content", "preparation_content", "item_tables_content", "character_content", "dice_presentation", "field_events" }, true);
    _ = r.addTest(null, "tests/content_fingerprints.zig", &.{ "content_identity", "battle", "field_events", "zon_load" }, true);
    _ = r.addTest(null, "src/compiler/catalog_disc_test.zig", &.{}, true);

    const gameplay_tests = b.step("test-gameplay", "Check the native C1-C8 character and gameplay compiler modules and consumer conformance");
    for ([_][]const u8{
        "src/compiler/disc.zig",
        "src/compiler/text.zig",
        "src/compiler/items.zig",
        "src/compiler/identity.zig",
        "src/compiler/ledger.zig",
        "src/compiler/catalog.zig",
    }) |path| _ = r.addTest(gameplay_tests, path, &.{}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/characters.zig", &.{"character_content"}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/item_tables.zig", &.{"item_tables_content"}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/growth.zig", &.{"growth_content"}, false);
    _ = r.addTest(gameplay_tests, "src/compiler/preparation.zig", &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(gameplay_tests, "src/compiler/magic.zig", &.{ "item_tables_content", "magic_content", "preparation_content" }, false);
    _ = r.addTest(gameplay_tests, "src/compiler/party_catalogue.zig", &.{ "character_content", "item_tables_content", "preparation_content" }, false);
    _ = r.addTest(gameplay_tests, "src/compiler/services.zig", &.{ "inn_content", "item_tables_content", "services_content" }, false);
    _ = r.addTest(gameplay_tests, "tests/growth_conformance.zig", &.{ "growth_content", "battle_rules" }, false);

    compiler_tests.dependOn(gameplay_tests);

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
    const field_destinations = b.addExecutable(.{
        .name = "audit-field-destinations",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/compiler/field_destinations.zig"),
            .target = b.graph.host,
            .optimize = optimize,
            .imports = r.imports(&.{ "zon_load", "event_runtime" }),
        }),
    });
    const run_field_destinations = b.addRunArtifact(field_destinations);
    _ = r.addTest(compiler_tests, "src/compiler/field_destinations.zig", &.{ "zon_load", "event_runtime" }, false);
    run_field_destinations.addPassthruArgs();
    b.step("audit-field-destinations", "Check original field and world destinations against a native package").dependOn(&run_field_destinations.step);
    b.step("build-native-compiler", "Compile the native extractor without running it").dependOn(&inn_compiler.step);
    run_inn_compiler.addPassthruArgs();
    b.step("compile-inn", "Compile inn rules to ZON from the disc or an extracted overlay; also gates --verify-disc/--verify-lzss").dependOn(&run_inn_compiler.step);
    b.step("compile-duels", "Compile duel rules from the disc and write ZON to stdout").dependOn(&run_inn_compiler.step);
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
    b.step("compile-items", "Compile shop rules and their provenance to ZON").dependOn(&run_inn_compiler.step);
    b.step("compile-ledger", "Compile the item identity packet from the disc and the reviewed admission").dependOn(&run_inn_compiler.step);
    b.step("compile-audio", "Compile the opening and battle audio candidates from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-defeat", "Compile the game-over CD-XA candidate from the raw image").dependOn(&run_inn_compiler.step);
    b.step("compile-region", "Compile the region BGM manifest and tracks from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-vab", "Compile version-6 VAB banks to mono VAG WAVs from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-sound-context", "Compile regional and point sound bank context to ZON").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-sfx", "Compile SPU battle SFX WAVs and manifest from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-dice-audio", "Compile dice music and SFX candidates from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-field-audio", "Compile canonical field music streams and founding CD-XA from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-canonical-audio", "Compile the complete canonical audio directory from the disc").dependOn(&run_inn_compiler.step);
    const field_compiler = b.addExecutable(.{
        .name = "suikoden-field-compiler",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/compiler/field_main.zig"),
            .target = b.graph.host,
            .optimize = optimize,
            .imports = r.imports(&.{ "field", "field_events", "scene_population", "event_runtime", "route_coordinates", "zon_load" }),
        }),
    });
    const run_field_compiler = b.addRunArtifact(field_compiler);
    run_field_compiler.addPassthruArgs();
    b.step("compile-field", "Compile the qualified field-event packet from the disc and decoded art").dependOn(&run_field_compiler.step);
    b.step("compile-room-art", "Compile canonical field/world PNGs, shared atlas and ZON room, UI and art metadata from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-journey-encounters", "Join battle discovery and room metadata into journey.zon").dependOn(&run_inn_compiler.step);
    b.step("compile-dice-art", "Compile pinned dice presentation and disc atlases").dependOn(&run_inn_compiler.step);
    b.step("merge-sfx", "Join validated native sound cue manifests").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-core", "Compile battle core rules to ZON and floor, ground and actor images to PNG").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-full", "Compile the complete battle ZON data and PNG atlases from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-actors-2b1", "Compile Phase 2B-1 battle actor IR, physical runes, counter and ranged/melee bindings from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-unites-2b2a", "Compile Phase 2B-2a Unite attack controllers, programs and animations from the disc").dependOn(&run_inn_compiler.step);
    b.step("compile-battle-unites", "Compile Unite attack data from the disc to unites.zon").dependOn(&run_inn_compiler.step);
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

    _ = r.addTest(campaign_test, "tests/opening_suite.zig", &.{ "zon_load", "field", "battle", "event_runtime", "opening_audience", "room2_text", "opening_assets", "opening_audio", "movement_batch", "descriptor_release", "hero_descriptor", "opening_routes", "palace_fade", "opening_town", "draw_record_queue", "opening_dungeon", "opening_battle", "combat_session", "opening_records", "area_host", "opening_party", "party_session", "party_data", "opening_destination", "travel", "opening_collision", "field_actors", "field_events", "opening_ledger", "route", "journey" }, false);

    const canonical_test_deps: []const []const u8 = &.{ "battle", "event_runtime", "field", "field_actors", "field_dialogue", "field_events", "journey", "journey_boot", "journey_content", "opening_data", "party_content", "party_data", "party_session", "pause_menu", "zon_load" };
    for ([_][]const u8{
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
    }) |domain| {
        _ = r.addTest(campaign_test, domain, canonical_test_deps, false);
    }

    const replay_step = b.step("replay-campaign", "Play New Game through both endings on the existing package");
    const full_replay = r.addTest(replay_step, "tests/campaign_replay.zig", canonical_test_deps, false);
    if (r.test_filter == null) full_replay.filters = &.{"canonical continuous New Game story through full and partial-roster credits"};
    _ = r.addTest(campaign_test, "tests/campaign_policies_suite.zig", &.{ "reference_fixtures", "campaign_policies", "campaign_policies_data", "battle_rules", "battle", "field", "party_session", "item_ledger", "world", "world_view", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/travel_suite.zig", &.{ "travel", "travel_data", "event_runtime", "pause_menu", "campaign_policies", "world", "field_actors", "opening_audience", "scene_dispatch", "scene_population", "zon_load" }, true);
    const battle_system_test_deps: []const []const u8 = &.{ "reference_fixtures", "zon_load", "battle_systems", "battle_systems_data", "battle_rules", "battle_status", "campaign_policies", "battle", "world_battle", "world", "field", "combat_session" };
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
    _ = r.addTest(campaign_test, "tests/combat_systems_suite.zig", &.{ "reference_fixtures", "combat_systems", "combat_systems_data", "battle", "battle_rules", "field", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/hq_suite.zig", &.{ "reference_fixtures", "hq", "hq_data", "event_runtime", "scene_population", "battle", "field", "party_session", "optional_game_contracts", "hq_session", "zon_load" }, true);
    _ = r.addFocusedDomains(&.{"tests/reference/opening/suite.zig"}, &.{ "zon_load", "battle", "battle_rules", "field", "field_events", "journey", "opening", "opening_assets", "opening_audience", "opening_battle", "opening_destination", "opening_dungeon", "opening_events", "opening_party", "opening_save_policy", "party_data", "party_session" }, false);
    _ = r.addFocusedDomains(&.{"tests/reference/migration/suite.zig"}, &.{"validation"}, false);
    _ = r.addTest(campaign_test, "tests/package_host_suite.zig", &.{ "reference_fixtures", "zon_load", "world_graph", "package_host", "package_host_data", "platform_recovery", "pause_menu", "field", "hq", "hq_data", "opening_data" }, true);
    _ = r.addTest(campaign_test, "tests/chapters_suite.zig", &.{ "reference_fixtures", "chapters", "middle_assets", "final_assets", "event_runtime", "duel", "war", "war_session", "battle", "item_ledger", "campaign_policies_data", "party_session", "hq", "hq_data", "field", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/endings.zig", &.{ "endings", "ending_data", "zon_load" }, true);
    _ = r.addTest(campaign_test, "tests/campaign_status.zig", &.{"campaign"}, false);
    _ = r.addTest(campaign_test, "tests/character_domain.zig", &.{ "character", "party_session" }, true);
    _ = r.addTest(campaign_test, "tests/optional_game_contracts.zig", &.{"optional_game_contracts"}, false);
    if (r.test_file) |file| {
        if (test_step.dependencies.items.len == 0)
            test_step.dependOn(&b.addFail(b.fmt("Unknown test root '{s}'. Use a registered game-relative path.", .{file})).step);
    }
}
