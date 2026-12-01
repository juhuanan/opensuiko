//! Explicit migration check against the independent historical source witnesses.
//! Run with -Dtest-file=src/compiler/source_inputs_test.zig from the project root.
const std = @import("std");
const input = @import("source_input.zig");
const ledger = @import("ledger.zig");
const magic = @import("magic.zig");
const party = @import("party_content");
const iso = @import("catalog.zig");
const disc = @import("disc.zig");

fn read(arena: std.mem.Allocator, path: []const u8) ![]const u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, arena, .limited(4 * 1024 * 1024));
}

fn compare(comptime T: type, arena: std.mem.Allocator, comptime legacy: []const u8, comptime native: []const u8) !void {
    errdefer std.debug.print("comparing {s} to {s}\n", .{ legacy, native });
    const reference = try std.json.parseFromSliceLeaky(T, arena, try read(arena, legacy), .{ .ignore_unknown_fields = true });
    const actual = try @import("zon_fmt.zig").parseFromSliceLeaky(T, arena, try read(arena, native), .{ .ignore_unknown_fields = true });
    try std.testing.expectEqualDeep(reference, actual);
}

test "curated projections retain their historical evidence and source identities" {
    var pool = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer pool.deinit();
    const arena = pool.allocator();
    const spells = "game/assets/magic_actions/catalogue";
    const items = "kit/data/curated/item_runtime_admission";
    inline for (.{ spells, items }, .{ "kit/data/reports/game_reference/magic_actions/catalogue", items }, .{ magic.source_pin, ledger.admission_pin }) |stem, reference_stem, witness| {
        const historical = try read(arena, reference_stem ++ ".json");
        const native = try read(arena, stem ++ ".zon");
        try std.testing.expectEqual(iso.sha256Hex(historical), witness.sourceDigest(native));
        const edited = try std.mem.concat(arena, u8, &.{ native, "\n" });
        try std.testing.expectEqual(iso.sha256Hex(edited), witness.sourceDigest(edited));
    }
    try compare(magic.MagicCatalogue, arena, "kit/data/reports/game_reference/magic_actions/catalogue.json", spells ++ ".zon");
    try std.testing.expectEqualDeep(try ledger.parseAdmission(arena, try read(arena, items ++ ".json")), try ledger.parseAdmission(arena, try read(arena, items ++ ".zon")));
    try compare(ledger.ProgressionDoc, arena, "kit/data/reports/game_reference/campaign/middle/item_progression.json", "game/assets/campaign/middle/item_progression.zon");
    try compare(ledger.MenuListsDoc, arena, "kit/data/reports/game_reference/combat_systems/menu_lists.json", "game/assets/combat_systems/menu_lists.zon");
    try compare(@import("dice_art.zig").Evidence, arena, "kit/data/reports/dice_presentation.json", "kit/data/curated/dice_presentation.zon");
    try compare(@import("dice_presentation").Packet, arena, "kit/data/reports/dice_presentation.json", "kit/data/curated/dice_presentation.zon");
    try compare(@import("field_events").FieldPredicates, arena, "kit/data/reports/game_reference/field_predicates.json", "game/assets/field_predicates.zon");
    inline for (.{ "world_teleport/viki", "world_teleport/mirror", "world_travel/water" }, .{ @import("world_teleport_packet.zig").Viki, @import("world_teleport_packet.zig").Mirror, @import("world_water_packet.zig").Packet }) |stem, T| {
        try compare(T, arena, "kit/data/curated/" ++ stem ++ ".json", "kit/data/curated/" ++ stem ++ ".zon");
    }
}

test "all 78 disc-derived party rows match the released projection including Kanak's sixteen weapon names" {
    var pool = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer pool.deinit();
    const a = pool.allocator();
    const io = std.testing.io;
    const roster_bytes = try read(a, "kit/data/reports/game_reference/party_session/catalogue.json");
    const original = try party.schema.decode(a, roster_bytes);
    defer original.deinit();
    const bindings = try party.schema.decodeBindings(a, try read(a, "kit/data/reports/game_reference/magic_actions/ownership_bindings.json"), roster_bytes);
    defer bindings.deinit();
    try std.testing.expectEqualDeep(bindings.value, try input.read(party.schema.OwnershipBindings, a, try read(a, "game/assets/magic_actions/ownership_bindings.zon")));

    var env = try std.testing.environ.createMap(a);
    defer env.deinit();
    var image = try disc.resolve(.{ .allocator = a, .io = io, .environ = &env }, null);
    defer image.close(io);
    const rows = try @import("party_catalogue.zig").fromDisc(io, a, &image, try iso.readCatalog(io, a, &image));
    try std.testing.expectEqual(@as(usize, 78), rows.len);
    try std.testing.expectEqual(original.value.characters.len, rows.len);
    var found_kanak = false;
    for (rows, original.value.characters) |row, reference| {
        const projected = try @import("party_package_main.zig").packageCharacter(a, row);
        try std.testing.expectEqualDeep(reference, projected);
        if (std.mem.eql(u8, row.id, "kanak")) {
            try std.testing.expectEqualStrings("Sickle & chain", row.seed.weapon.names[0].?);
            for (row.seed.weapon.names, projected.seed.weapon.names) |name, display| {
                try std.testing.expect(name != null and display == null);
            }
            found_kanak = true;
        }
    }
    try std.testing.expect(found_kanak);
}
