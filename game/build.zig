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

    fn addHostExe(
        self: *const Registry,
        name: []const u8,
        source_path: []const u8,
        dep_names: []const []const u8,
    ) *std.Build.Step.Compile {
        return self.b.addExecutable(.{
            .name = name,
            .root_module = self.b.createModule(.{
                .root_source_file = self.b.path(source_path),
                .target = self.target,
                .optimize = self.optimize,
                .imports = self.imports(dep_names),
            }),
        });
    }

    fn addRunStep(
        self: *const Registry,
        step_name: []const u8,
        description: []const u8,
        exe: *std.Build.Step.Compile,
        first_arg: ?[]const u8,
    ) void {
        const run = self.b.addRunArtifact(exe);
        if (first_arg) |arg| run.addArg(arg);
        run.addPassthruArgs();
        self.b.step(step_name, description).dependOn(&run.step);
    }

    fn addHostTool(
        self: *const Registry,
        step_name: []const u8,
        description: []const u8,
        exe_name: []const u8,
        source_path: []const u8,
        dep_names: []const []const u8,
    ) *std.Build.Step.Compile {
        const exe = self.addHostExe(exe_name, source_path, dep_names);
        self.addRunStep(step_name, description, exe, null);
        return exe;
    }

    fn addTests(
        self: *const Registry,
        step: ?*std.Build.Step,
        paths: []const []const u8,
        dep_names: []const []const u8,
        cwd_parent: bool,
    ) void {
        for (paths) |path| _ = self.addTest(step, path, dep_names, cwd_parent);
    }
};

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const test_filter = b.option([]const u8, "test-filter", "Run matching headless tests only");
    const test_file = b.option([]const u8, "test-file", "Use test to run only this test root, e.g. tests/root.zig or src/compiler/field.zig");
    const war_disc = b.option(std.Build.LazyPath, "war-disc", "Build runtime war assets from this disc image");
    const package_content = b.option(std.Build.LazyPath, "package-content", "Embed Journey rules and war resources from this native content package");
    if (war_disc != null and package_content != null) @panic("Select one war content source");
    const raylib = try b.dependencyLazy("raylib_zig", .{ .target = target, .optimize = optimize });
    if (b.graph.needed_lazy_dependencies.count() != 0) return error.LazyDependencyNeeded;
    const test_step = b.step("test", "Run headless behavior tests");
    var r = Registry{
        .b = b,
        .target = target,
        .optimize = optimize,
        .test_filter = test_filter,
        .test_file = test_file,
        .test_step = test_step,
    };
    r.mods.put(b.allocator, "raylib", raylib.module("raylib")) catch @panic("OOM");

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
        .{ "validation", "src/validation.zig", &.{} },
        .{ "content_identity", "src/content_identity.zig", &.{} },
        .{ "s2_war_plan", "src/war/s2_deployment.zig", &.{"content_identity"} },
        .{ "s2_status_vram", "src/compiler/psx_vram.zig", &.{} },
        .{ "s2_ordinary_formations", "src/content/s2_ordinary_formations.zig", &.{} },
        .{ "zon_load", "src/zon_load.zig", &.{"content_identity"} },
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
        .{ "audio_route", "src/audio_route.zig", &.{ "validation", "zon_load" } },
        .{ "saturn_package", "src/package_host/saturn_package.zig", &.{ "audio_route", "zon_load", "growth_content", "character_content" } },
        .{ "viewport", "src/viewport.zig", &.{} },
        .{ "clear_data", "src/saves/clear_data.zig", &.{} },
        .{ "gallery", "src/gallery.zig", &.{"clear_data"} },
        .{ "psp_package", "src/package_host/psp_package.zig", &.{ "zon_load", "gallery", "viewport" } },
        .{ "menu_layout", "src/menu_layout.zig", &.{} },
        .{ "settings", "src/saves/settings.zig", &.{} },
        .{ "journey_clock", "src/journey/journey_frame/clock.zig", &.{} },
        .{ "route_coordinates", "src/route_coordinates.zig", &.{} },
        .{ "field_motion", "src/field/field_motion.zig", &.{"zon_load"} },
        .{ "event_runtime", "src/event_runtime.zig", &.{ "field_motion", "route_coordinates", "validation", "zon_load" } },
        .{ "game_state", "src/game_state.zig", &.{ "event_runtime", "item_data", "validation", "zon_load" } },
        .{ "character", "src/character.zig", &.{ "game_state", "battle_rules" } },
        .{ "movement_batch", "src/movement_batch.zig", &.{} },
        .{ "area_host", "src/area_host/root.zig", &.{ "field_effect_data", "wheel_data", "event_runtime" } },
        .{ "fade", "src/field/field_fade.zig", &.{} },
        .{ "fixed_q12", "src/fixed_q12.zig", &.{} },
        .{ "battle_camera", "src/battle/battle_camera.zig", &.{ "battle_camera_content", "battle_sin_cos_data", "fixed_q12" } },
        .{ "hq_state", "src/hq_state.zig", &.{} },
        .{ "campaign_state", "src/campaign_state.zig", &.{} },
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
        .{ "ui_font", "src/ui_font.zig", &.{ "field", "zon_load", "field_dialogue" } },
        .{ "ui", "src/platform/ui.zig", &.{ "raylib", "ui_font", "field" } },
        .{ "world", "src/world.zig", &.{ "battle_rules", "validation", "world_data", "field", "zon_load" } },
        .{ "save_file", "src/saves/save_file.zig", &.{ "field", "zon_load" } },
        .{ "battle_turn", "src/battle/battle_turn.zig", &.{ "battle_rules", "field" } },
        .{ "battle", "src/battle/battle.zig", &.{ "s2_ordinary_formations", "content_identity", "character", "field", "battle_menu", "validation", "battle_rules", "battle_turn", "battle_camera", "combat_systems", "battle_systems", "zon_load" } },
        .{ "combat_session", "tests/support/combat_session/session.zig", &.{ "content_identity", "battle", "battle_rules", "battle_systems" } },
        .{ "combat_world_gate", "tests/support/combat_session/world_gate.zig", &.{ "combat_session", "battle", "world" } },
        .{ "pause_menu", "src/pause_menu.zig", &.{ "s2_title_name_input", "field", "battle", "audio_route", "settings", "clear_data", "gallery", "viewport", "zon_load" } },
        .{ "world_field", "tests/support/world_field.zig", &.{ "world", "field" } },
        .{ "world_battle", "tests/support/world_battle.zig", &.{ "content_identity", "world", "world_field", "battle", "combat_session", "combat_world_gate", "world_battle_data", "battle_systems", "zon_load" } },
        .{ "world_view", "src/world_view.zig", &.{ "world", "field", "world_art_data", "zon_load" } },
        .{ "demo_batch", "tests/support/demo_batch.zig", &.{ "battle", "field", "zon_load" } },
        .{ "dice_presentation", "src/dice/dice_presentation.zig", &.{ "battle_camera", "field_dialogue", "zon_load" } },
        .{ "dice_entry", "src/dice/dice_entry.zig", &.{ "field_dialogue", "dice_presentation" } },
        .{ "scene_population", "src/scene_population.zig", &.{ "event_runtime", "validation", "zon_load" } },
        .{ "field_ast", "src/compiler/field_ast.zig", &.{ "event_runtime", "route_coordinates", "scene_population" } },
        .{ "scene_dispatch", "src/scene_dispatch.zig", &.{ "scene_population", "event_runtime", "validation", "zon_load" } },
        .{ "field_actors", "src/field/field_actors.zig", &.{ "event_runtime", "field_motion", "scene_population", "validation", "zon_load" } },
        .{ "descriptor_release", "src/field_actor/descriptor_release.zig", &.{"movement_batch"} },
        .{ "hero_descriptor", "src/field_actor/hero_descriptor.zig", &.{"field_motion"} },
        .{ "field_party", "src/field_party/root.zig", &.{ "field", "zon_load" } },
        .{ "field_events", "src/field/field_events.zig", &.{ "content_identity", "field", "event_runtime", "scene_population", "field_motion", "field_actors", "field_dialogue", "movement_batch", "descriptor_release", "hero_descriptor", "scene_dispatch", "field_events_data", "audience_data", "fade", "field_party", "audio_route", "validation", "zon_load" } },
        .{ "new_game", "src/new_game.zig", &.{ "field", "validation", "zon_load" } },
        .{ "s2_field_isa", "src/content/s2_field_isa/s2_opcode_walk.zig", &.{} },
        .{ "s2_program_args", "src/content/s2_program_args.zig", &.{"s2_field_isa"} },
        .{ "s1_story_runtime", "src/s1_story_runtime.zig", &.{ "field", "zon_load" } },
        .{ "s2_event_runtime", "src/s2/s2_event_runtime.zig", &.{ "s2_actor_names", "s2_roster", "field", "validation", "zon_load", "s2_program_args" } },
        .{ "s2_minigames", "src/s2/s2_minigames.zig", &.{"field"} },
        .{ "s2_stage_exchange", "src/content/s2_stage_exchange.zig", &.{ "field", "s2_campaign_graph", "s2_event_runtime", "s2_program_args" } },
        .{ "field_audio", "src/field/field_audio.zig", &.{"zon_load"} },
        .{ "field_presentation", "src/field/field_presentation.zig", &.{ "field", "field_dialogue" } },
        .{ "opening_ledger", "tests/support/campaign/opening_ledger.zig", &.{ "opening_assets", "zon_load" } },
        .{ "recruitment", "src/recruitment.zig", &.{"character"} },
        .{ "party_session", "src/party_session/session.zig", &.{ "character", "game_state", "field", "recruitment", "combat_systems", "party_data", "validation", "zon_load" } },
        .{ "s2_party_in_worker", "src/s2/s2_party_in_worker.zig", &.{ "s2_actor_names", "field", "party_session", "s2_program_args" } },
        .{ "party_content", "src/party_content.zig", &.{ "party_session", "zon_load" } },
        .{ "item_ledger", "src/item_ledger/root.zig", &.{ "character", "field", "party_session", "validation", "zon_load" } },
        .{ "route_transitions", "src/route_transitions.zig", &.{ "event_runtime", "validation", "route_coordinates", "zon_load" } },
        .{ "travel_modes", "src/travel_modes/controller.zig", &.{ "route_transitions", "event_runtime", "travel_data" } },
        .{ "travel_checkpoint", "tests/support/travel_modes/checkpoint.zig", &.{ "travel_modes", "route_transitions", "event_runtime", "zon_load" } },
        .{ "travel", "src/travel/root.zig", &.{ "validation", "event_runtime", "world", "campaign_policies", "field_actors", "field_motion", "scene_dispatch", "scene_population", "travel_data", "route_coordinates", "route_transitions", "zon_load" } },
        .{ "world_graph", "tests/support/world_graph/root.zig", &.{ "world_graph_data", "validation", "zon_load" } },
        .{ "duel", "src/duel.zig", &.{ "duel_data", "zon_load", "s2_duel_wire" } },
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
        _ = files.add("resources.zig", @embedFile("src/war/packaged_resources.zig"));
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
        .{ "route", "src/campaign/route.zig", &.{"field"} },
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
        .{ "endings", "src/endings.zig", &.{"zon_load"} },
        .{ "dice_result", "src/dice/dice_result.zig", &.{ "hq", "field_dialogue", "dice_presentation", "dice_entry" } },
        .{ "field_dialogue_view", "src/field/field_dialogue_view.zig", &.{ "validation", "zon_load", "field", "field_dialogue", "ui_font", "field_presentation" } },
        .{ "party_selector_view", "src/party_selector_view.zig", &.{ "field", "party_session", "battle", "field_presentation" } },
        .{ "journey", "src/journey/journey.zig", &.{ "s1_story_runtime", "s2_field_frame_random", "s2_level_growth", "s2_stage_exchange", "s2_party_in_worker", "s2_start_party", "s2_roster", "s2_merchants", "s2_item_catalogue", "s2_minigames", "character", "campaign_state", "hq_state", "hq", "new_game", "s2_event_runtime", "field", "field_events", "field_dialogue", "field_presentation", "field_dialogue_view", "party_selector_view", "ui_font", "battle", "pause_menu", "recruitment", "party_session", "route", "journey_save", "journey_roster", "journey_battle", "audio_route", "item_ledger", "dice_presentation", "dice_entry", "dice_result", "travel_modes", "journey_travel", "item_overload_data", "duel", "war", "war_session", "war_scenarios_data", "endings", "ending_data", "validation", "zon_load" } },
        .{ "duel_presentation", "src/duel_presentation.zig", &.{ "field", "journey" } },
        .{ "journey_content", "src/journey/journey_content.zig", &.{ "s1_story_runtime", "new_game", "s2_start_party", "s2_stage_exchange", "s2_campaign_graph", "s2_roster", "s2_merchants", "s2_item_catalogue", "journey_manifest", "field_dialogue", "pause_menu", "field", "field_events", "s2_event_runtime", "battle", "journey", "journey_battle", "duel_presentation", "ui_font", "item_ledger", "campaign_policies_data", "hq_data", "audio_route", "dice_presentation", "world_view", "zon_load" } },
        .{ "journey_boot", "src/journey/journey_boot.zig", &.{ "clear_data", "field", "battle", "journey", "journey_content", "new_game", "party_content", "package_host", "save_file", "audio_route", "field_audio" } },
        .{ "journey_persistence", "src/journey/journey_persistence.zig", &.{ "journey", "pause_menu" } },
        .{ "dice_view", "src/dice/dice_view.zig", &.{ "raylib", "raylib_app", "journey" } },
        .{ "builtin_shaders", "assets/shaders/builtin.zig", &.{} },
        .{ "shader_plugins", "src/shader_plugins.zig", &.{"builtin_shaders"} },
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

    const manager_deps: []const []const u8 = &.{ "battle", "duel", "field", "journey", "journey_boot", "journey_content", "manager_bgr555", "manager_library", "manager_runner", "manager_state", "manager_playground", "pause_menu", "platform_views", "raylib", "raylib_app", "shader_plugins", "ui", "war_content", "war_manifest_data", "war_view", "war_view_platform" };
    const manager_exe = r.addRayExe("suikoden-manager", "src/manager/manager_main.zig", raylib, manager_deps);
    manager_exe.stack_size = 64 * 1024 * 1024;
    const install_manager = b.addInstallArtifact(manager_exe, .{});
    b.step("build-manager", "Build the standalone Asset Manager, Gallery & Combat Playground desktop tool").dependOn(&install_manager.step);

    const manager_tests = b.step("test-manager", "Run headless unit tests for the Suikoden Asset Manager modules");
    _ = r.addTest(manager_tests, "src/manager/bgr555.zig", &.{}, false);
    _ = r.addTest(manager_tests, "src/manager/library.zig", &.{}, false);
    _ = r.addTest(manager_tests, "src/manager/runner.zig", &.{}, false);
    _ = r.addTest(manager_tests, "src/manager/state.zig", &.{ "battle", "field", "journey_boot", "manager_bgr555" }, false);
    const pg_test = r.addTest(manager_tests, "src/manager/playground.zig", &.{ "battle", "duel", "journey", "journey_boot", "journey_content", "pause_menu", "s2_event_runtime", "war", "war_scenarios_data", "war_session" }, true);
    pg_test.stack_size = 64 * 1024 * 1024;

    const campaign_test = b.step("test-campaign", "Run consolidated campaign and domain integration tests");

    // Primary native executable (headless diagnostics, journey runtime, war mode).
    const journey_exe = r.addRayExe("suikoden-journey", "src/journey/journey_main.zig", raylib, &.{ "journey_boot", "journey_frame", "journey_content", "journey_persistence", "saturn_package", "psp_package", "war_mode", "raylib" });
    journey_exe.stack_size = 64 * 1024 * 1024;
    const install_journey = b.addInstallArtifact(journey_exe, .{});
    b.getInstallStep().dependOn(&install_journey.step);
    b.step("build-journey", "Build only the connected game without launching a window").dependOn(&install_journey.step);
    b.step("run-journey", "Run the connected field/battle episode").dependOn(&b.addRunArtifact(journey_exe).step);
    // Compile the native runtime and views during headless checks without executing a window loop.
    if (r.test_file == null and r.test_filter == null) test_step.dependOn(&journey_exe.step);

    _ = r.addHostTool("prepare-layout", "Ensure local work directories and compatibility aliases", "prepare-layout", "src/prepare_layout.zig", &.{});
    const party_package_exe = r.addHostTool("compile-party-package", "Compile the party catalogue and ownership bindings to package ZON", "suikoden-party-package", "src/compiler/party_package_main.zig", &.{ "character_ids", "field", "party_content", "character_content", "item_tables_content", "preparation_content" });
    _ = r.addHostTool("bundle-macos", "Assemble, sign and verify a private macOS candidate", "suikoden-bundle-macos", "src/bundle_macos.zig", &.{ "journey_manifest", "zon_load" });
    _ = r.addTest(test_step, "src/bundle_macos.zig", &.{ "journey_manifest", "zon_load" }, false);
    _ = r.addTest(test_step, "src/shader_plugins.zig", &.{"builtin_shaders"}, false);

    const replay_deps = &.{ "journey", "battle", "field", "field_events", "zon_load" };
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
    _ = r.addTest(test_step, "src/journey/journey_frame/clock.zig", &.{}, false);
    _ = r.addTest(test_step, "src/fixed_q12.zig", &.{}, false);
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
    _ = r.addTest(field_wire_tests, "src/content_identity.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/zon_load.zig", &.{}, false);
    _ = r.addTest(compiler_tests, "src/validation.zig", &.{}, false);
    _ = r.addTest(field_wire_tests, "tests/native_field_contract.zig", &.{ "field_events", "zon_load" }, false);
    compiler_tests.dependOn(field_wire_tests);
    _ = r.addTest(compiler_tests, "src/prepare_layout.zig", &.{}, false);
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
    _ = r.addTest(ui_media_tests, "src/title.zig", &.{ "field", "s2_title_name_input", "clear_data", "gallery" }, false);
    compiler_tests.dependOn(ui_media_tests);

    _ = r.addHostTool("compile-saturn", "Inspect and extract Sega Saturn Genso Suikoden assets", "suikoden-saturn-compiler", "src/compiler/saturn_main.zig", &.{ "character_ids", "growth_content", "character_content" });
    const saturn_tests = b.step("test-saturn", "Run Sega Saturn disc, CUE, color, and asset extractor tests");
    r.addTests(saturn_tests, &.{
        "src/compiler/saturn_color.zig",
        "src/compiler/saturn_cue.zig",
        "src/compiler/saturn_release.zig",
        "src/compiler/saturn_vfs.zig",
        "src/compiler/saturn_portraits.zig",
        "src/compiler/saturn_vdp2.zig",
        "src/compiler/saturn_ments.zig",
        "src/compiler/saturn_audio.zig",
        "src/compiler/saturn_mura.zig",
        "src/compiler/saturn_world.zig",
        "src/compiler/saturn_duels.zig",
        "src/compiler/saturn_war.zig",
        "src/compiler/saturn_video.zig",
        "src/compiler/saturn_field.zig",
        "src/compiler/saturn_services.zig",
        "src/compiler/saturn_sfx.zig",
        "src/compiler/saturn_extra_banks.zig",
    }, &.{}, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn_gameplay.zig", &.{ "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn_war_rules.zig", &.{ "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn_battle_data.zig", &.{ "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn_world_data.zig", &.{ "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn_monsters.zig", &.{ "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn_engine_pack.zig", &.{ "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/compiler/saturn_playable.zig", &.{ "character_ids", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "src/package_host/saturn_package.zig", &.{ "audio_route", "zon_load", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "tests/saturn_pack_conformance.zig", &.{ "audio_route", "zon_load", "growth_content", "character_content" }, false);
    _ = r.addTest(saturn_tests, "tests/saturn_package_boot.zig", &.{"saturn_package"}, false);
    compiler_tests.dependOn(saturn_tests);

    _ = r.addHostTool("compile-pc", "Inspect, verify, and extract 1998 Windows Suikoden PC assets", "suikoden-pc-compiler", "src/compiler/pc_main.zig", &.{});
    const pc_tests = b.step("test-pc", "Run pure-Zig Suikoden PC decoder and asset-pack tests");
    r.addTests(pc_tests, &.{
        "src/compiler/pc_szdd.zig",
        "src/compiler/pc_z2.zig",
        "src/compiler/pc_is3.zig",
        "src/compiler/pc_iso.zig",
        "src/compiler/pc_avi.zig",
        "src/compiler/pc_text.zig",
        "src/compiler/pc_dat.zig",
        "src/compiler/pc_datadll.zig",
        "src/compiler/pc_area_dll.zig",
        "src/compiler/pc_world_map.zig",
        "src/compiler/pc_pack.zig",
        "src/compiler/pc_s2_journey.zig",
    }, &.{}, false);
    compiler_tests.dependOn(pc_tests);

    _ = r.addHostTool("compile-psp", "Inspect, verify, and extract PSP Genso Suikoden I & II assets", "suikoden-psp-compiler", "src/compiler/psp_main.zig", &.{});
    const psp_tests = b.step("test-psp", "Run pure-Zig PSP Genso Suikoden I & II decoder and asset extractor tests");
    r.addTests(psp_tests, &.{
        "src/compiler/psp_iso.zig",
        "src/compiler/psp_text.zig",
        "src/compiler/psp_graphics.zig",
        "src/compiler/psp_s2_graphics.zig",
        "src/compiler/psp_s2_rooms.zig",
        "src/compiler/psp_s1_journey.zig",
        "src/compiler/psp_s2_journey.zig",
        "src/compiler/psp_audio.zig",
        "src/compiler/psp_mwo3.zig",
        "src/compiler/psp_rooms.zig",
        "src/viewport.zig",
        "src/saves/clear_data.zig",
    }, &.{}, false);
    _ = r.addTest(psp_tests, "src/gallery.zig", &.{"clear_data"}, false);
    _ = r.addTest(psp_tests, "src/package_host/psp_package.zig", &.{ "zon_load", "gallery", "viewport" }, false);
    _ = r.addTest(psp_tests, "tests/psp_package_boot.zig", &.{ "psp_package", "pause_menu" }, false);
    _ = r.addTest(psp_tests, "src/platform_recovery/display.zig", &.{"pause_menu"}, false);
    compiler_tests.dependOn(psp_tests);

    _ = r.addHostTool("compile-s2", "Inspect and extract PlayStation Suikoden II assets", "suikoden-s2-compiler", "src/compiler/s2_main.zig", &.{ "s2_level_growth", "s2_program_args", "s2_field_isa", "s2_start_party", "s2_ordinary_formations", "s2_war_plan", "s2_duel_wire", "s2_item_catalogue", "s2_merchants", "s2_roster", "s2_roster_sites", "s2_campaign_graph" });

    const install_deps = &[_][]const u8{
        "character_ids",
        "growth_content",
        "character_content",
        "s2_level_growth",
        "s2_program_args",
        "s2_field_isa",
        "s2_start_party",
        "s2_ordinary_formations",
        "s2_war_plan",
        "s2_duel_wire",
        "s2_item_catalogue",
        "s2_merchants",
        "s2_roster",
        "s2_roster_sites",
        "s2_campaign_graph",
    };
    const install_exe = r.addHostTool("compile-install", "Auto-detect Suikoden I & II sources across platforms and export campaigns", "suikoden-install", "src/compiler/install_main.zig", install_deps);
    const install_cli = b.addInstallArtifact(install_exe, .{});
    const install_native_compiler = b.addInstallArtifact(compiler, .{});
    const install_party_pkg = b.addInstallArtifact(party_package_exe, .{});
    const build_install_step = b.step("build-install", "Install suikoden-install and its helper compilers into zig-out/bin");
    build_install_step.dependOn(&install_cli.step);
    build_install_step.dependOn(&install_native_compiler.step);
    build_install_step.dependOn(&install_party_pkg.step);
    const build_suite_step = b.step("build-suite", "Build and install universal suikoden-journey, suikoden-manager, suikoden-install, and helper compilers");
    build_suite_step.dependOn(&install_journey.step);
    build_suite_step.dependOn(&install_manager.step);
    build_suite_step.dependOn(build_install_step);
    const install_tests = b.step("test-install", "Run unified installer CLI unit tests");
    _ = r.addTest(install_tests, "src/compiler/install_main.zig", install_deps, false);
    compiler_tests.dependOn(install_tests);
    const s2_tests = b.step("test-s2", "Run Suikoden II release, LZSS, text, table, play art, and area extractor tests");
    r.addTests(s2_tests, &.{
        "src/compiler/s2_release.zig",
        "src/compiler/s2_battle_encounters.zig",
        "src/compiler/s2_battle_sources.zig",
        "src/compiler/s2_combat_feedback.zig",
        "src/compiler/s2_battle_continuation.zig",
        "src/compiler/s2_battle_menu_source.zig",
        "src/compiler/s2_lzss.zig",
        "src/compiler/s2_japanese_text.zig",
        "src/compiler/s2_text.zig",
        "src/compiler/s2_tables.zig",
        "src/compiler/s2_play.zig",
        "src/compiler/s2_area.zig",
        "src/compiler/s2_duels.zig",
        "src/compiler/s2_audio.zig",
        "src/compiler/s2_world.zig",
        "src/compiler/s2_war.zig",
        "src/compiler/s2_kdt2.zig",
        "src/compiler/s2_event_vm.zig",
        "src/compiler/s2_campaign_compiler.zig",
        "src/compiler/s2_campaign_routes.zig",
        "src/compiler/s2_opcode_coverage.zig",
        "src/compiler/s2_retail_start.zig",
        "src/compiler/s2_title_logo.zig",
        "src/compiler/s2_field_package.zig",
        "src/compiler/s2_campaign_export.zig",
    }, &.{ "s2_ordinary_formations", "s2_war_plan", "s2_field_isa", "s2_program_args" }, false);
    _ = r.addTest(s2_tests, "src/content/s2_field_isa/s2_opcode_walk.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/content/s2_program_args.zig", &.{"s2_field_isa"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_opcode_support.zig", &.{"s2_program_args"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_actor_effects.zig", &.{"s2_field_isa"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_actor_effect_art.zig", &.{ "s2_program_args", "s2_duel_wire" }, false);
    _ = r.addTest(s2_tests, "src/s2/s2_actor_effect_lifecycle.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/s2/s2_actor_effect_pose.zig", &.{"s2_program_args"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_camera_pan.zig", &.{"s2_field_isa"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_direct_motion_source_test.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/content/s2_actor_paths.zig", &.{"s2_field_isa"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_program_calls.zig", &.{"s2_field_isa"}, false);
    _ = r.addTest(s2_tests, "src/war/s2_deployment.zig", &.{"content_identity"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_service_programs.zig", &.{ "s2_program_args", "s2_field_isa" }, false);
    _ = r.addTest(s2_tests, "src/content/s2_party_in.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_party_in_source.zig", &.{"s2_program_args"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_actor_names.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/content/s2_party_faces.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_party_faces.zig", &.{ "s2_program_args", "s2_duel_wire" }, false);
    _ = r.addTest(s2_tests, "src/content/s2_title_name_input.zig", &.{"s2_actor_names"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_title_name_keys.zig", &.{"s2_start_party"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_name_source.zig", &.{ "s2_start_party", "s2_roster" }, false);
    _ = r.addTest(s2_tests, "src/s2/s2_party_in_worker.zig", &.{ "s2_actor_names", "field", "s2_program_args", "party_session" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_field_programs.zig", &.{"s2_program_args"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_route_defaults.zig", &.{"s2_campaign_graph"}, false);
    _ = r.addTest(s2_tests, "src/journey/s2_random_custody.zig", &.{ "s2_field_frame_random", "s2_event_runtime", "s2_start_party", "battle" }, true);
    _ = r.addTest(s2_tests, "src/journey/s2_field_growth.zig", &.{ "s2_level_growth", "s2_event_runtime", "journey_roster", "s2_start_party", "battle" }, true);
    _ = r.addTest(s2_tests, "src/s2/s2_minigames.zig", &.{"field"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_level_growth.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/content/s2_field_frame_random.zig", &.{"battle_rules"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_random_origin.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/content/s2_field_random_room.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_random_origin_source.zig", &.{"s2_start_party"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_field_random_source.zig", &.{"s2_program_args"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_level_growth_source.zig", &.{"s2_level_growth"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_level_sites.zig", &.{"s2_field_isa"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_start_party.zig", &.{ "s2_roster", "s2_level_growth", "s2_start_party", "s2_ordinary_formations" }, false);
    _ = r.addTest(s2_tests, "src/content/s2_route_meaning.zig", &.{}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_character_catalogue.zig", &.{ "s2_roster", "s2_roster_sites" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_tablet_source.zig", &.{"s2_roster"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_roster_sites.zig", &.{"s2_roster_sites"}, false);
    _ = r.addTest(s2_tests, "src/content/s2_roster_sites.zig", &.{ "s2_campaign_scope", "zon_load" }, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_item_catalogue.zig", &.{"s2_item_catalogue"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_duel_program.zig", &.{"s2_duel_wire"}, false);
    _ = r.addTest(s2_tests, "src/compiler/s2_war_scenarios.zig", &.{ "s2_war_plan", "war" }, false);
    compiler_tests.dependOn(s2_tests);

    const s2_slice_tests = b.step("test-s2-slice", "Run live OpenSuiko runtime vertical-slice replay on compiled Suikoden II VA01 field package");
    _ = r.addTest(s2_slice_tests, "src/compiler/s2_spell_vfx.zig", &.{}, false);
    _ = r.addTest(s2_slice_tests, "src/s1_story_runtime.zig", &.{ "field", "zon_load" }, false);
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
    const s2_bridge_test = r.addTest(s2_slice_tests, "tests/s2_battle_bridge.zig", &.{ "clear_data", "battle", "s2_event_runtime", "journey", "journey_content", "journey_boot", "audio_route" }, true);
    s2_bridge_test.stack_size = 64 * 1024 * 1024;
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
