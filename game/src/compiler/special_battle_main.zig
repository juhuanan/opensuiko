//! Standalone duel and war candidate entry point; no runtime staging dependency.
const std = @import("std");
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
    var image = try disc.resolve(.{ .io = io, .allocator = allocator, .environ = init.environ_map }, if (args.len == 4) args[3] else null);
    defer image.close(io);

    if (std.mem.eql(u8, args[1], "duel-presentation")) {
        const candidate = try presentation.compile(io, allocator, &image);
        var root = try createCandidate(cwd, io, output);
        defer root.close(io);
        try root.createDir(io, "duel", .default_dir);
        try root.writeFile(io, .{ .sub_path = "duel/atlas.png", .data = candidate.atlas });
        try root.writeFile(io, .{ .sub_path = "duel/presentation.zon", .data = candidate.presentation });
        try root.writeFile(io, .{ .sub_path = "duels.zon", .data = candidate.rules });
    } else if (std.mem.eql(u8, args[1], "war-rules")) {
        const scenarios = try war_rules.compile(io, allocator, &image);
        var root = try createCandidate(cwd, io, output);
        defer root.close(io);
        try root.createDir(io, "war", .default_dir);
        try root.writeFile(io, .{ .sub_path = "war/scenarios.zon", .data = scenarios });
    } else if (std.mem.eql(u8, args[1], "war-visual-witness")) {
        const witness = try war_visual.compileWitness(io, allocator, &image);
        var root = try createCandidate(cwd, io, output);
        defer root.close(io);
        try root.writeFile(io, .{ .sub_path = "visual_parity.zon", .data = witness });
    } else if (std.mem.eql(u8, args[1], "war-text-witness")) {
        const witness = try war_text.compileWitness(io, allocator, &image);
        var root = try createCandidate(cwd, io, output);
        defer root.close(io);
        try root.writeFile(io, .{ .sub_path = "text_parity.zon", .data = witness });
    } else if (std.mem.eql(u8, args[1], "war-package")) {
        const candidate = try war_package.compile(io, allocator, &image);
        var root = try createCandidate(cwd, io, output);
        defer root.close(io);
        try root.createDir(io, "war", .default_dir);
        var war = try root.openDir(io, "war", .{});
        defer war.close(io);
        try war.writeFile(io, .{ .sub_path = "content_manifest.zon", .data = candidate.content_manifest });
        try war.writeFile(io, .{ .sub_path = "resources.bin", .data = candidate.resource_binary });
        try war.writeFile(io, .{ .sub_path = "resources.zon", .data = candidate.resource_spans });
        try war.writeFile(io, .{ .sub_path = "resources.zig", .data = candidate.resource_index });
        try war.writeFile(io, .{ .sub_path = "scenarios.zon", .data = candidate.scenarios });
        try war.writeFile(io, .{ .sub_path = "content_manifest.zig", .data = "pub const zon = @embedFile(\"content_manifest.zon\");\n" });
        try war.writeFile(io, .{ .sub_path = "scenarios.zig", .data = "pub const zon = @embedFile(\"scenarios.zon\");\n" });
    } else return error.UnknownSpecialBattleCandidateMode;
}

fn createCandidate(cwd: std.Io.Dir, io: std.Io, path: []const u8) !std.Io.Dir {
    // Never overwrite a previous candidate or a production directory.
    try cwd.createDir(io, path, .default_dir);
    return cwd.openDir(io, path, .{});
}
