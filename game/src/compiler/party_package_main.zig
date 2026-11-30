const std = @import("std");
const party = @import("party_content");
const facts = @import("party_catalogue.zig");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const zon = @import("zon_fmt.zig");

pub fn packageCharacter(arena: std.mem.Allocator, row: facts.CharacterFacts) !party.schema.Character {
    const seed = row.seed;
    const inventory = try arena.alloc(party.schema.Item, seed.inventory.len);
    for (seed.inventory, inventory) |item, *out| {
        const Slot = @typeInfo(@FieldType(party.schema.Item, "slot")).optional.child;
        out.* = .{
            .id = item.id,
            .uses = item.uses,
            .slot = if (item.slot) |name| std.meta.stringToEnum(Slot, name) orelse return error.UnsupportedEquipmentSlot else null,
            .locked = item.locked,
            .identified = item.identified,
        };
    }
    const Status = @typeInfo(@FieldType(party.schema.Seed, "status")).optional.child;
    var growth: [6]u4 = undefined;
    for (row.growth, &growth) |value, *out| out.* = std.math.cast(u4, value) orelse return error.InvalidGrowth;
    var charges: [4]u16 = undefined;
    for (seed.charges, &charges) |value, *out| out.* = value;
    return .{
        .id = row.id,
        .name = row.name,
        .source_character_id = row.source_character_id,
        .resource = row.resource,
        .resource_sha256 = row.resource_sha256,
        .growth = growth,
        .seed = .{
            .hp = seed.hp,
            .max_hp = seed.max_hp,
            .level = seed.level,
            .experience = seed.experience,
            .stats = facts.widenStats(seed.stats),
            .status = if (seed.status) |name| std.meta.stringToEnum(Status, name) orelse return error.UnsupportedStatus else null,
            .charges = charges,
            .inventory = inventory,
            .weapon = .{
                .level = seed.weapon.level,
                // Kanak's released seed leaves these optional names empty. The menu reads his battle profile.
                .names = if (std.mem.eql(u8, row.id, "kanak")) @splat(null) else seed.weapon.names,
                .powers = seed.weapon.powers,
            },
            .rune_name = seed.rune_name,
            .rune_source_id = seed.rune_source_id,
            .rune_unresolved = seed.rune_unresolved,
            .rune_locked = seed.rune_locked,
            .weapon_element = std.meta.stringToEnum(@FieldType(party.schema.Seed, "weapon_element"), @tagName(seed.weapon_element)) orelse return error.InvalidElement,
            .weapon_fragments = seed.weapon_fragments,
        },
    };
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const cwd = std.Io.Dir.cwd();
    if (args.len == 4) {
        // Explicit historical import of the source-pinned JSON pair.
        const roster = try cwd.readFileAlloc(init.io, args[1], arena, .limited(1024 * 1024));
        const bindings = try cwd.readFileAlloc(init.io, args[2], arena, .limited(64 * 1024));
        var output = try cwd.openDir(init.io, args[3], .{});
        defer output.close(init.io);
        return party.emit(arena, init.io, output, roster, bindings);
    }
    if (args.len != 3) return error.ExpectedBindingsAndOutputDirectory;
    const bytes = try cwd.readFileAlloc(init.io, args[1], arena, .limited(64 * 1024));
    const bindings = if (std.mem.endsWith(u8, args[1], ".json"))
        (try party.schema.decodeBindingSource(arena, bytes)).value
    else
        try zon.parseFromSliceLeaky(party.schema.OwnershipBindings, arena, bytes, .{});
    var image = try disc.resolve(.{ .io = init.io, .allocator = arena, .environ = init.environ_map }, null);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const rows = try facts.fromDisc(init.io, arena, &image, entries);
    const roster = try arena.alloc(party.schema.Character, rows.len);
    for (rows, roster) |row, *out| out.* = try packageCharacter(arena, row);
    var output = try cwd.openDir(init.io, args[2], .{});
    defer output.close(init.io);
    try party.emitNative(arena, init.io, output, .{ .schema = "suikoden-party-source-facts/1", .characters = roster }, bindings);
}
