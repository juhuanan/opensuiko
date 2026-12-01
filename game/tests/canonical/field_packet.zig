const std = @import("std");
const journey_content = @import("journey_content");
const zon = @import("zon_load");

pub const FieldRooms = journey_content.BattleRooms;

pub fn canonicalFieldPacket(arena: std.mem.Allocator) !FieldRooms.Packet {
    const io = std.testing.io;
    const root = std.testing.environ.getAlloc(arena, "SUIKODEN_TEST_CANONICAL_PACKAGE") catch |err| switch (err) {
        error.EnvironmentVariableMissing => "../kit/work/build/canonical",
        else => return err,
    };
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{});
    defer dir.close(io);
    const wire = try dir.readFileAlloc(io, "battle/field_events.zon", arena, .limited(FieldRooms.max_bytes));
    return zon.parseFromSliceLeaky(FieldRooms.Packet, arena, wire, .{});
}

pub fn canonicalFieldRoom(arena: std.mem.Allocator, id: []const u8) !FieldRooms.Room {
    const packet = try canonicalFieldPacket(arena);
    for (packet.rooms) |room| if (std.mem.eql(u8, id, room.room)) return room;
    return error.MissingCanonicalFieldRoom;
}
