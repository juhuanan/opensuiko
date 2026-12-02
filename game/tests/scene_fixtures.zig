//! Shared scene dispatch, population, and event-bundle fixture loaders.
const std = @import("std");
const dispatch = @import("scene_dispatch");
const population = @import("scene_population");
const event_runtime = @import("event_runtime");
const zon_load = @import("zon_load");

const max_file_bytes: usize = 4 * 1024 * 1024;
const LinkedBundle = struct { contents: []const struct { content: ?event_runtime.Content = null } };

pub const Contents = struct {
    bundle: zon_load.Parsed(LinkedBundle),
    external: ?event_runtime.Content.ParsedContent = null,
    values: [8]event_runtime.Content = undefined,
    count: usize = 0,

    pub fn slice(self: *const Contents) []const event_runtime.Content {
        return self.values[0..self.count];
    }

    pub fn deinit(self: Contents) void {
        if (self.external) |external| external.deinit();
        self.bundle.deinit();
    }
};

pub fn readFile(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, allocator, .limited(max_file_bytes));
}

pub fn loadDispatch(allocator: std.mem.Allocator) !dispatch.ParsedPacket {
    const bytes = try readFile(allocator, "game/assets/scenes/dispatch/vaa_vb6.zon");
    defer allocator.free(bytes);
    return dispatch.load(allocator, bytes);
}

pub fn loadPopulation(allocator: std.mem.Allocator, scene_id: []const u8) !population.ParsedPacket {
    const path = if (std.mem.eql(u8, scene_id, "vaa_room2"))
        "game/assets/scenes/population/vaa_room2.zon"
    else
        "game/assets/scenes/population/vb6_room6.zon";
    const bytes = try readFile(allocator, path);
    defer allocator.free(bytes);
    return population.load(allocator, bytes);
}

pub fn loadContents(allocator: std.mem.Allocator, scene_id: []const u8, always_load_external: bool) !Contents {
    const path = if (std.mem.eql(u8, scene_id, "vaa_room2"))
        "game/assets/scenes/events/vaa_room2.zon"
    else
        "game/assets/scenes/events/vb6_room6.zon";
    const bytes = try readFile(allocator, path);
    defer allocator.free(bytes);
    var result: Contents = .{
        .bundle = try zon_load.parseFromSlice(LinkedBundle, allocator, bytes, .{ .ignore_unknown_fields = true }),
    };
    errdefer result.deinit();
    for (result.bundle.value.contents) |record| if (record.content) |content| {
        result.values[result.count] = try content.prepare(result.bundle.arena.allocator());
        result.count += 1;
    };
    if (always_load_external or std.mem.eql(u8, scene_id, "vb6_room6")) {
        const external = try readFile(allocator, "game/assets/events/vb6_room6_field_host.zon");
        defer allocator.free(external);
        result.external = try event_runtime.Content.loadWire(allocator, external, .{});
        result.values[result.count] = result.external.?.value;
        result.count += 1;
    }
    return result;
}
