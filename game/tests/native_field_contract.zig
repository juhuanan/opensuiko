//! Small authored field packet exercising the same wire type as field_events.zon.
const std = @import("std");
const Rooms = @import("field_events").BattleRooms;
const zon = @import("zon_load");

test "native field packet round-trips room, program and opening references" {
    const allocator = std.testing.allocator;
    const hash = "0000000000000000000000000000000000000000000000000000000000000000";
    const packet: Rooms.Packet = .{
        .schema = Rooms.current_schema,
        .rooms = &.{.{
            .room = "contract_room",
            .population = .{
                .schema = "suikoden-scene-population/2",
                .id = "contract_population",
                .content_sha256 = hash,
                .source = .{ .file = "authored_fixture", .lba = 0, .size = 1, .sha256 = hash, .room = 0 },
                .coordinate_contract = .{
                    .source_units = "half_cell",
                    .pixel_units = "pixel",
                    .source_to_pixel = "pixel = source * 8",
                    .axes = "x_right_y_down",
                    .origin = "room_top_left",
                    .source_coordinate_max = 255,
                    .pixel_coordinate_max = 2040,
                    .room_half_width = 12,
                    .room_half_height = 12,
                },
                .duplicate_policy = "preserve_source_records",
                .story_values = &.{},
                .programs = &.{.{ .id = "contract_exit", .namespace = "suikoden-event-ir/1", .content_id = "contract_events" }},
                .entities = &.{},
            },
            .content = .{
                .schema = "suikoden-event-ir/1",
                .id = "contract_events",
                .content_sha256 = hash,
                .programs = &.{.{
                    .id = "contract_exit",
                    .entry = .ordinary,
                    .entity = 0,
                    .trigger = .none,
                    .commands = &.{
                        .{ .kind = .delay, .updates = 3, .wait = .{ .kind = .delay, .id = "delay" } },
                        .{ .kind = .end_stream },
                    },
                }},
            },
        }},
        .opening_world_exits = &.{.{ .room = "contract_room", .program = "contract_exit" }},
    };
    const bytes = try zon.stringifyAlloc(allocator, packet);
    defer allocator.free(bytes);
    const read = try zon.parseFromSlice(Rooms.Packet, allocator, bytes, .{});
    defer read.deinit();

    try std.testing.expectEqualDeep(packet, read.value);
    try read.value.validateSchemas();
    var obsolete_packet = read.value;
    obsolete_packet.schema = "suikoden-battle-field-events/26";
    try std.testing.expectError(error.InvalidBattleFieldEvents, obsolete_packet.validateSchemas());
    const room = read.value.rooms[0];
    try room.content.validate();
    var obsolete = room.content;
    obsolete.schema = "suikoden-event-ir/31";
    try std.testing.expectError(error.UnsupportedEventSchema, obsolete.validate());
    const ref = read.value.opening_world_exits[0];
    const program = room.content.program(ref.program) orelse return error.MissingProgram;
    try std.testing.expect(ref.matches(room.room, program.id));
    try std.testing.expectEqualStrings(room.content.id, room.population.program(ref.program).?.content_id);
    try std.testing.expectEqual(@as(u16, 3), program.commands[0].updates.?);
    try std.testing.expectEqual(.end_stream, program.commands[1].kind);
    try std.testing.expectError(error.ParseZon, zon.parseFromSlice(Rooms.Packet, allocator, "{}", .{ .log_errors = false }));
}
