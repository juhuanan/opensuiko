//! OpenSuiko build orchestration: modules, desktop executables, installer suite, and tests.
const std = @import("std");
const reg = @import("build/registry.zig");
const modules = @import("build/modules.zig");
const tests = @import("build/tests.zig");

const install_deps = &[_][]const u8{
    "compiler_shared",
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
    var r = reg.Registry{
        .b = b,
        .target = target,
        .optimize = optimize,
        .test_filter = test_filter,
        .test_file = test_file,
        .test_step = test_step,
    };
    r.mods.put(b.allocator, "raylib", raylib.module("raylib")) catch @panic("OOM");

    const compiler = modules.register(&r, b, war_disc, package_content, @embedFile("src/war/packaged_resources.zig"));

    const manager_deps: []const []const u8 = &.{ "battle", "duel", "field", "journey", "journey_boot", "journey_content", "manager_bgr555", "manager_library", "manager_runner", "manager_state", "manager_playground", "pause_menu", "platform_views", "raylib", "raylib_app", "shader_plugins", "ui", "war_content", "war_manifest_data", "war_view", "war_view_platform" };
    const manager_exe = r.addRayExe("suikoden-manager", "src/manager/manager_main.zig", raylib, manager_deps);
    if (target.result.os.tag == .windows) manager_exe.stack_size = 8 * 1024 * 1024;
    const install_manager = b.addInstallArtifact(manager_exe, .{});
    b.step("build-manager", "Build the standalone Asset Manager, Gallery & Combat Playground desktop tool").dependOn(&install_manager.step);

    const manager_tests = b.step("test-manager", "Run headless unit tests for the Suikoden Asset Manager modules");
    _ = r.addTest(manager_tests, "src/manager/bgr555.zig", &.{}, false);
    _ = r.addTest(manager_tests, "src/manager/library.zig", &.{}, false);
    _ = r.addTest(manager_tests, "src/manager/runner.zig", &.{}, false);
    _ = r.addTest(manager_tests, "src/manager/state.zig", &.{ "battle", "field", "journey_boot", "manager_bgr555" }, false);
    _ = r.addTest(manager_tests, "src/manager/playground.zig", &.{ "battle", "duel", "journey", "journey_boot", "journey_content", "pause_menu", "s2_event_runtime", "war", "war_scenarios_data", "war_session" }, true);

    const campaign_test = b.step("test-campaign", "Run consolidated campaign and domain integration tests");

    // Primary native executable (headless diagnostics, journey runtime, war mode).
    const journey_exe = r.addRayExe("suikoden-journey", "src/journey/journey_main.zig", raylib, &.{ "journey_boot", "journey_frame", "journey_content", "journey_persistence", "saturn_package", "psp_package", "war_mode", "raylib" });
    if (target.result.os.tag == .windows) journey_exe.stack_size = 8 * 1024 * 1024;
    const install_journey = b.addInstallArtifact(journey_exe, .{});
    b.getInstallStep().dependOn(&install_journey.step);
    b.step("build-journey", "Build only the connected game without launching a window").dependOn(&install_journey.step);
    b.step("run-journey", "Run the connected field/battle episode").dependOn(&b.addRunArtifact(journey_exe).step);
    // Compile the native runtime and views during headless checks without executing a window loop.
    if (r.test_file == null and r.test_filter == null) test_step.dependOn(&journey_exe.step);

    _ = r.addHostTool("prepare-layout", "Ensure local work directories and compatibility aliases", "prepare-layout", "src/tools/prepare_layout.zig", &.{});
    const party_package_exe = r.addHostTool("compile-party-package", "Compile the party catalogue and ownership bindings to package ZON", "suikoden-party-package", "src/compiler/party_package_main.zig", &.{ "character_ids", "field", "party_content", "character_content", "item_tables_content", "preparation_content" });
    _ = r.addHostTool("bundle-macos", "Assemble, sign and verify a private macOS candidate", "suikoden-bundle-macos", "src/tools/bundle_macos.zig", &.{ "journey_manifest", "zon_load" });
    _ = r.addTest(test_step, "src/tools/bundle_macos.zig", &.{ "journey_manifest", "zon_load" }, false);
    _ = r.addTest(test_step, "src/core/shader_plugins.zig", &.{"builtin_shaders"}, false);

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
    b.step("simulation-replay", "Build the headless simulation replay runner").dependOn(&b.addInstallArtifact(replay, .{}).step);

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

    tests.register(&r, b, raylib, target, optimize, test_step, campaign_test, compiler, install_deps);
}
