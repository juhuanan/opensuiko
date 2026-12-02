//! Standalone duel and war candidate entry point; no runtime staging dependency.
const std = @import("std");
const cli_paths = @import("cli_paths.zig");
const disc = @import("disc.zig");
const presentation = @import("duel_presentation.zig");
const war_rules = @import("war_rules.zig");
const war_visual = @import("war_visual.zig");
const war_text = @import("war_text.zig");
const war_package = @import("war_package.zig");

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len < 3 or args.len > 4) return error.ExpectedModeNewCandidateDirectoryAndOptionalDisc;
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    const output = args[2];
    const mode = std.meta.stringToEnum(enum {
        @"duel-presentation",
        @"war-rules",
        @"war-visual-witness",
        @"war-text-witness",
        @"war-package",
    }, args[1]) orelse return error.UnknownSpecialBattleCandidateMode;

    var image = try disc.resolve(.{ .io = io, .allocator = allocator, .environ = init.environ_map }, if (args.len == 4) args[3] else null);
    defer image.close(io);

    switch (mode) {
        .@"duel-presentation" => {
            const candidate = try presentation.compile(io, allocator, &image);
            var root = try cli_paths.createCandidateDir(cwd, io, output);
            defer root.close(io);
            try root.createDir(io, "duel", .default_dir);
            try cli_paths.writeFiles(io, root, &.{
                .{ "duel/atlas.png", candidate.atlas },
                .{ "duel/presentation.zon", candidate.presentation },
                .{ "duels.zon", candidate.rules },
            });
        },
        .@"war-rules" => {
            const scenarios = try war_rules.compile(io, allocator, &image);
            var root = try cli_paths.createCandidateDir(cwd, io, output);
            defer root.close(io);
            try root.createDir(io, "war", .default_dir);
            try root.writeFile(io, .{ .sub_path = "war/scenarios.zon", .data = scenarios });
        },
        .@"war-visual-witness" => {
            const witness = try war_visual.compileWitness(io, allocator, &image);
            var root = try cli_paths.createCandidateDir(cwd, io, output);
            defer root.close(io);
            try root.writeFile(io, .{ .sub_path = "visual_parity.zon", .data = witness });
        },
        .@"war-text-witness" => {
            const witness = try war_text.compileWitness(io, allocator, &image);
            var root = try cli_paths.createCandidateDir(cwd, io, output);
            defer root.close(io);
            try root.writeFile(io, .{ .sub_path = "text_parity.zon", .data = witness });
        },
        .@"war-package" => {
            const candidate = try war_package.compile(io, allocator, &image);
            var root = try cli_paths.createCandidateDir(cwd, io, output);
            defer root.close(io);
            try root.createDir(io, "war", .default_dir);
            var war = try root.openDir(io, "war", .{});
            defer war.close(io);
            try cli_paths.writeFiles(io, war, &.{
                .{ "content_manifest.zon", candidate.content_manifest },
                .{ "resources.bin", candidate.resource_binary },
                .{ "resources.zon", candidate.resource_spans },
                .{ "resources.zig", candidate.resource_index },
                .{ "scenarios.zon", candidate.scenarios },
                .{ "content_manifest.zig", "pub const zon = @embedFile(\"content_manifest.zon\");\n" },
                .{ "scenarios.zig", "pub const zon = @embedFile(\"scenarios.zon\");\n" },
            });
        },
    }
}
