const std = @import("std");
const party = @import("party_content");

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len != 4) return error.ExpectedCatalogueBindingsAndOutputDirectory;
    const cwd = std.Io.Dir.cwd();
    const catalogue = try cwd.readFileAlloc(init.io, args[1], allocator, .limited(1024 * 1024));
    const bindings = try cwd.readFileAlloc(init.io, args[2], allocator, .limited(64 * 1024));
    var output = try cwd.openDir(init.io, args[3], .{});
    defer output.close(init.io);
    try party.emit(allocator, init.io, output, catalogue, bindings);
}
