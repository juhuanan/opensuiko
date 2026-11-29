//! Isolated registration while the P5 package entry point is under development.
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const character_content = b.createModule(.{
        .root_source_file = b.path("src/content/characters.zig"),
        .target = target,
        .optimize = optimize,
    });
    const root = b.createModule(.{
        .root_source_file = b.path("src/compiler/ui_media_main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "character_content", .module = character_content }},
    });
    const exe = b.addExecutable(.{ .name = "suikoden-ui-media-compiler", .root_module = root });
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("compile-ui-media", "Compile UI or cinematic resources into a fresh candidate").dependOn(&run.step);

    const check = b.step("test-ui-media", "Run focused native UI/media decoder tests");
    for ([_][]const u8{
        "src/compiler/title_art.zig",
        "src/compiler/str_stream.zig",
        "src/compiler/str_package.zig",
        "src/compiler/ui_art.zig",
        "src/compiler/portrait_art.zig",
        "src/compiler/ending_source.zig",
    }) |path| {
        const tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(path),
            .target = target,
            .optimize = optimize,
        }) });
        check.dependOn(&b.addRunArtifact(tests).step);
    }
}
