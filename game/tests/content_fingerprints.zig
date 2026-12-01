//! Compare save-facing fingerprints against the original byte projection of a real package.
const std = @import("std");
const identity = @import("content_identity");
const field_events = @import("field_events");
const battle = @import("battle");
const zon = @import("zon_load");

fn load(comptime T: type, dir: std.Io.Dir, file: []const u8) !zon.Parsed(T) {
    const allocator = std.testing.allocator;
    const bytes = try dir.readFileAlloc(std.testing.io, file, allocator, .limited(96 * 1024 * 1024));
    defer allocator.free(bytes);
    return zon.parseFromSlice(T, allocator, bytes, .{});
}

fn originalDigest(value: anytype) ![32]u8 {
    const bytes = try std.json.Stringify.valueAlloc(std.testing.allocator, value, .{});
    defer std.testing.allocator.free(bytes);
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    return hash;
}

test "existing field rooms, spells and Unite actors preserve historical save fingerprints" {
    const io = std.testing.io;
    var env = try std.testing.environ.createMap(std.testing.allocator);
    defer env.deinit();
    const dir = try std.Io.Dir.cwd().openDir(io, env.get("CANONICAL_CONTENT") orelse "kit/work/build/canonical", .{});
    defer dir.close(io);
    {
        const packet = try load(field_events.BattleRooms.Packet, dir, "battle/field_events.zon");
        defer packet.deinit();
        for (packet.value.rooms) |room| {
            errdefer std.debug.print("room fingerprint mismatch in {s}\n", .{room.room});
            try std.testing.expectEqual(try originalDigest(room), try identity.digest(room));
            try std.testing.expectEqual(try originalDigest(room.actors), try identity.digest(room.actors));
        }
    }
    const spells = try load(battle.spell_scene.Packet, dir, "battle/spells.zon");
    defer spells.deinit();
    try std.testing.expectEqual(try originalDigest(spells.value), try spells.value.digest());
    const actors = try load(battle.actor_host.Bundle, dir, "battle/unites.zon");
    defer actors.deinit();
    try std.testing.expectEqual(try originalDigest(actors.value), try actors.value.digest());
}
