//! Native world stage for P5. Accepts the field compositor's pixels and
//! metadata plus the battle compiler's trial/discovery outputs. The caller
//! alone writes files, runs package validators, and publishes a package.
//!
//! The field package is a named typed document: it is parsed from ZON (or the
//! legacy JSON form, see `nav.parseWire`) into `Package`, patched as values,
//! and emitted as ZON. No `std.json.Value` tree is built or mutated.
const std = @import("std");
const maps = @import("world_maps.zig");
const terrain = @import("world_terrain_art.zig");
const nav = @import("world_navigation.zig");
const points = @import("world_points.zig");
const crossing = @import("world_crossing.zig");
const admission = @import("world_encounter_package.zig");
const routes = @import("world_auto_routes.zig");
const ports = @import("world_teleport_packet.zig");
const water = @import("world_water_packet.zig");
const transport = @import("world_transport.zig");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const png = @import("rgba_png.zig");
const zon = @import("zon_fmt.zig");

const Allocator = std.mem.Allocator;

pub const File = struct { path: []const u8, bytes: []const u8 };
const Atlas = struct {
    width: u32,
    height: u32,
    /// Existing P5 atlas placements. The stage writes only A's reserved crop.
    pixels: []png.Pixel,
};
pub const AtlasInput = struct {
    width: u32,
    height: u32,
    pixels: []const png.Pixel,

    pub fn fromRgba(bytes: []const u8) !AtlasInput {
        const width = 4096;
        const stride = width * @sizeOf(png.Pixel);
        if (bytes.len == 0 or bytes.len % stride != 0) return error.InvalidWorldAtlasBytes;
        return .{ .width = width, .height = @intCast(bytes.len / stride), .pixels = std.mem.bytesAsSlice(png.Pixel, bytes) };
    }
};
pub const Inputs = struct {
    /// Field package (`room.zon`, or the legacy `room.json` during the cutover).
    rooms: []const u8,
    /// Journey package (`journey.zon` / `journey.json`).
    journey: []const u8,
    /// Battle trial catalogue (`battle/trial.zon` / `battle/trial.json`).
    trial: []const u8,
    /// Battle discovery provenance (`battle/provenance.zon` / `.json`).
    discovery: []const u8,
    viki_qualification: []const u8,
    mirror_qualification: []const u8,
    water_qualification: []const u8,
    atlas: AtlasInput,
};
pub const Output = struct {
    /// Relative to the candidate package root.
    package: []const File,
    /// Relative to the generated builtins root, never installed into the
    /// package root. The build consumes these at existing embed boundaries.
    embedded: []const File,
    /// Qualified handoffs for the field event compiler, not a new runtime
    /// packet. P5 can forward them without applying any gameplay effects.
    transport_handoffs: transport.Contribution,
    crossing_provenance: crossing.Proof,
};

// --- Field package wire schema -------------------------------------------
//
// Field order matches the runtime declaration in `field.zig` so the emitted
// ZON reads like the loader's definition. Required wire fields carry no
// declared default: `std.zon.stringify` drops fields equal to a default, and a
// vanished required field breaks the loader. Collections that a composer may
// legitimately omit on input keep an empty default and are emitted explicitly
// because `room.zon` is written with the non-skipping serializer.

pub const StoryFlag = admission.StoryFlag;

pub const Point = struct { x: i32, y: i32 };

pub const Rect = struct { x: u32, y: u32, w: u32, h: u32 };

/// `field.Direction`; the tags are the runtime wire names.
pub const Direction = enum { down, up, left, right };

pub const Frame = struct { rect: Rect, anchor_x: i32, anchor_y: i32, ticks: u16 };

pub const Clip = struct {
    direction: Direction,
    idle_frame: usize,
    frames: []const Frame,
    flags: u2 = 3,
};

pub const DrawFrame = struct { rect: Rect, x: i32, y: i32, ticks: u16 };

pub const RoomFlagKind = enum { room_mask_set, room_mask_clear };

pub const RoomFlagCondition = struct { kind: RoomFlagKind, index: u8, mask: u8 };

pub const Draw = struct {
    rect: Rect,
    x: i32,
    y: i32,
    depth: i32,
    hidden_by: ?StoryFlag = null,
    frames: []const DrawFrame = &.{},
    room_conditions: ?[]const RoomFlagCondition = null,
    prop: ?u6 = null,
    scenery_object: ?u16 = null,
};

pub const RecruitmentDialogue = struct {
    choices: [2][]const u8,
    accepted_prefix: []const u8,
    accepted_suffix: []const u8,
    declined: []const []const u8,
    joined: []const u8,
};

pub const NpcService = enum { blacksmith, rune };
pub const NpcMarker = enum { treasure, service };

pub const Npc = struct {
    id: []const u8,
    name: []const u8,
    x: i32,
    y: i32,
    pages: []const []const u8,
    service: ?NpcService = null,
    weapon_limit: u8 = 16,
    marker: ?NpcMarker = null,
    hidden_by: ?StoryFlag = null,
    absent_by: ?StoryFlag = null,
    minimum_recruitment_tier: u8 = 0,
    recruitment: ?RecruitmentDialogue = null,
    scenario_index: ?u8 = null,
    scenario_set_mask: u8 = 0,
    scenario_clear_mask: u8 = 0,
};

pub const Event = struct {
    id: []const u8,
    name: []const u8,
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    flag: StoryFlag,
    requires: ?StoryFlag = null,
    pages: []const []const u8,
};

pub const BoatRapids = struct {
    requires: admission.StoryFlagRef,
    warned: admission.StoryFlagRef,
    pages: []const []const u8,
};

pub const SceneryObject = struct {
    x: u16,
    y: u16,
    width_cells: u8,
    height_cells: u8,
    layer: u8,
    collides: bool,
    mask: []const u8,
};

pub const SceneryModel = struct {
    schema: []const u8,
    columns: usize,
    rows: usize,
    initial_count: usize,
    terrain: []const u8,
    objects: []const SceneryObject,
};

pub const ExitConditionKind = enum { story_mask_set, story_mask_clear };

pub const ExitCondition = struct { kind: ExitConditionKind, flag: admission.StoryFlagRef };

pub const Exit = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    room: []const u8,
    spawn_x: i32,
    spawn_y: i32,
    world_entry: ?[]const u8 = null,
    conditions: ?[1]ExitCondition = null,
    source_arrival: ?bool = null,
};

pub const WorldEntry = struct {
    id: []const u8,
    world_room: []const u8,
    point: u8,
    area: []const u8,
    return_x: i32,
    return_y: i32,
};

pub const Room = struct {
    id: []const u8,
    title: []const u8,
    width: i32,
    height: i32,
    walkable: []const u8,
    boat_walkable: ?[]const u8 = null,
    boat_rapids: ?BoatRapids = null,
    draws: []const Draw,
    npcs: []const Npc = &.{},
    exits: []const Exit = &.{},
    events: []const Event = &.{},
    scenery_atlas: ?[]const u8 = null,
    scenery_model: ?SceneryModel = null,
    wheel_map: ?u12 = null,
    source_area: ?[]const u8 = null,
};

pub const Package = struct {
    schema: []const u8,
    atlas: []const u8,
    cell_size: u8,
    start_room: []const u8,
    start_x: i32,
    start_y: i32,
    step_ticks: u16,
    interaction_offsets: [4]Point,
    player_clips: []const Clip,
    rooms: []const Room,
    world_entries: []const WorldEntry = &.{},
    initial_world_entry: ?[]const u8 = null,
};

// --- Evidence documents ---------------------------------------------------
//
// These are written beside the layer, never installed into the package, and
// are not consumed at runtime. Each one is a named top-level struct with an
// explicit schema field: a nested proof struct that declares the same schema
// as a default would otherwise be dropped by the ZON serializer.

pub const transport_handoffs_schema = "suikoden-world-transport-handoffs/1";
pub const crossing_provenance_schema = "suikoden-world-crossing-provenance/1";

pub const TransportHandoffs = struct {
    schema: []const u8,
    flights: [3]transport.Flight,
    dragon_return: [3]transport.Destination,
    castle_landings: [3]transport.CastleLanding,
    upgrades: [2]transport.UpgradeLaunch,
};

/// `world_maps.Source` with the digest rendered as hex text instead of a
/// 64-element byte array.
pub const ProvenanceSource = struct { path: []const u8, lba: u64, size: u64, sha256: []const u8 };

/// `crossing.Proof` restated without its defaulted `schema`/`decoder`/`scope`
/// fields, so every evidence field survives serialization.
pub const CrossingProvenance = struct {
    schema: []const u8,
    decoder: []const u8,
    source: ProvenanceSource,
    main: ProvenanceSource,
    boat: @FieldType(crossing.Proof, "boat"),
    terrain: @FieldType(crossing.Proof, "terrain"),
    source_words: @FieldType(crossing.Proof, "source_words"),
    atlas_sha256: []const u8,
    scope: []const u8,
};

pub fn transportHandoffsZon(arena: Allocator, handoffs: transport.Contribution) ![]const u8 {
    return zon.stringifyAlloc(arena, TransportHandoffs{
        .schema = transport_handoffs_schema,
        .flights = handoffs.flights,
        .dragon_return = handoffs.dragon_return,
        .castle_landings = handoffs.castle_landings,
        .upgrades = handoffs.upgrades,
    });
}

fn provenanceSource(arena: Allocator, source: maps.Source) !ProvenanceSource {
    return .{
        .path = source.path,
        .lba = source.lba,
        .size = source.size,
        .sha256 = try arena.dupe(u8, &source.sha256),
    };
}

pub fn crossingProvenanceZon(arena: Allocator, proof: crossing.Proof) ![]const u8 {
    return zon.stringifyAlloc(arena, CrossingProvenance{
        .schema = crossing_provenance_schema,
        .decoder = proof.decoder,
        .source = try provenanceSource(arena, proof.source),
        .main = try provenanceSource(arena, proof.main),
        .boat = proof.boat,
        .terrain = proof.terrain,
        .source_words = proof.source_words,
        .atlas_sha256 = proof.atlas_sha256,
        .scope = proof.scope,
    });
}

// Keep insertion order identical to the field composer when the input has
// no world rows yet. Existing rows retain their positions in the room list.
const room_order: [11]maps.Region = .{ .a, .b, .c, .d, .e, .f, .g, .h, .k, .z, .j };

fn title(region: maps.Region) []const u8 {
    return switch (region) {
        .a => "World map",
        .b => "Toran region",
        .j => "Lake Toran",
        inline else => |r| "Region " ++ &[_]u8{std.ascii.toUpper(@tagName(r)[0])},
    };
}

fn worldRow(arena: Allocator, rooms: *std.ArrayList(Room), region: maps.Region) !usize {
    for (rooms.items, 0..) |row, index| {
        if (std.mem.eql(u8, row.id, region.roomId())) return index;
    }
    try rooms.append(arena, .{
        .id = region.roomId(),
        .title = title(region),
        .width = 0,
        .height = 0,
        .walkable = "",
        .draws = &.{},
    });
    return rooms.items.len - 1;
}

fn rapidsRow(arena: Allocator, source: nav.Rapids) !BoatRapids {
    return .{
        .requires = .{ .id = source.requires.id, .mask = source.requires.mask },
        .warned = .{ .id = source.warned.id, .mask = source.warned.mask },
        .pages = try arena.dupe([]const u8, source.pages[0..]),
    };
}

fn updateRoom(arena: Allocator, row: *Room, projection: nav.Projection, draw: ?terrain.Draw, scenery: ?[]const u8) !void {
    row.width = @intCast(projection.width);
    row.height = @intCast(projection.height);
    // The projection lives in the per-region scratch arena.
    row.walkable = try arena.dupe(u8, projection.walkable);
    row.boat_walkable = if (projection.boat_walkable) |mask| try arena.dupe(u8, mask) else null;
    row.boat_rapids = if (projection.boat_rapids) |source| try rapidsRow(arena, source) else null;
    row.scenery_atlas = scenery;
    if (draw) |source| {
        row.draws = try arena.dupe(Draw, &.{.{
            .rect = .{ .x = source.rect.x, .y = source.rect.y, .w = source.rect.w, .h = source.rect.h },
            .x = source.x,
            .y = source.y,
            .depth = source.depth,
        }});
    } else {
        row.draws = &.{};
    }
}

fn exitRow(source: points.Exit) Exit {
    return .{
        .x = @intCast(source.x),
        .y = @intCast(source.y),
        .w = @intCast(source.w),
        .h = @intCast(source.h),
        .room = source.room,
        .spawn_x = @intCast(source.spawn_x),
        .spawn_y = @intCast(source.spawn_y),
        .world_entry = source.world_entry,
        .conditions = if (source.conditions) |conditions| .{.{
            .kind = .story_mask_clear,
            .flag = .{ .id = conditions[0].flag.id, .mask = conditions[0].flag.mask },
        }} else null,
        .source_arrival = source.source_arrival,
    };
}

fn entryRow(source: points.Entry) WorldEntry {
    return .{
        .id = source.id,
        .world_room = source.world_room,
        .point = source.point,
        .area = source.area,
        .return_x = @intCast(source.return_x),
        .return_y = @intCast(source.return_y),
    };
}

fn applyEntrances(arena: Allocator, package: *Package, dirs: points.Directories, slus: catalog.ExeImage) !void {
    // `Package.rooms` is a read-only input slice; patch a mutable copy.
    const rooms = try arena.dupe(Room, package.rooms);
    package.rooms = rooms;
    const room_inputs = try arena.alloc(points.Room, package.rooms.len);
    for (package.rooms, room_inputs) |row, *input| input.* = .{
        .id = row.id,
        .width = @intCast(row.width),
        .height = @intCast(row.height),
        .walkable = row.walkable,
    };
    const projected = try points.project(arena, dirs, room_inputs);
    const start_area = points.sourceArea(dirs, package.start_room);
    package.initial_world_entry = try points.initialEntry(slus, start_area, projected);
    const entries = try arena.alloc(WorldEntry, projected.entries.len);
    for (projected.entries, entries) |source, *row| row.* = entryRow(source);
    package.world_entries = entries;
    var schema: u8 = 16;
    for (rooms, 0..) |_, index| {
        const row = &rooms[index];
        if (row.scenery_model != null) schema = @max(schema, 17);
        for (row.draws) |draw| {
            if (draw.scenery_object != null) schema = 18;
        }
        if (points.sourceArea(dirs, row.id)) |area| row.source_area = area;
        for (projected.entries) |entry| {
            if (!std.mem.eql(u8, row.id, entry.world_room)) continue;
            var exits: std.ArrayList(Exit) = .empty;
            for (projected.placements) |placement| {
                if (std.mem.eql(u8, row.id, placement.world_room)) try exits.append(arena, exitRow(placement.exit));
            }
            row.exits = try exits.toOwnedSlice(arena);
            break;
        }
    }
    package.schema = switch (schema) {
        16 => "suikoden-room/16",
        17 => "suikoden-room/17",
        18 => "suikoden-room/18",
        else => unreachable,
    };
}

fn paste(atlas: Atlas, tile: terrain.Image, origin: struct { x: u32, y: u32 }) !void {
    if (origin.x > atlas.width or tile.width > atlas.width - origin.x or
        origin.y > atlas.height or tile.height > atlas.height - origin.y) return error.WorldAtlasReservationMissing;
    for (0..tile.height) |y| {
        const dest = (@as(usize, origin.y) + y) * atlas.width + origin.x;
        @memcpy(atlas.pixels[dest..][0..tile.width], tile.pixels[y * tile.width ..][0..tile.width]);
    }
}

/// The sibling crossing compiler owns the packet document. Publish its ZON
/// serializer under a `.zon` name as soon as it exists, and refuse to write a
/// ZON document under the legacy `.json` name.
fn crossingPacketPath(arena: Allocator, declared: []const u8) ![]const u8 {
    if (comptime !@hasDecl(crossing.Contribution, "zon")) return declared;
    if (!std.mem.endsWith(u8, declared, ".json")) return declared;
    return std.fmt.allocPrint(arena, "{s}.zon", .{declared[0 .. declared.len - ".json".len]});
}

fn crossingPacket(arena: Allocator, boat: crossing.Contribution, path: []const u8) ![]const u8 {
    if (comptime @hasDecl(crossing.Contribution, "zon")) {
        if (!std.mem.endsWith(u8, path, ".zon")) return error.MismatchedCrossingPacketEncoding;
        return boat.zon(arena);
    }
    const bytes = try boat.json(arena);
    const trimmed = std.mem.trimStart(u8, bytes, " \t\r\n");
    if (trimmed.len == 0 or trimmed[0] == '.') return error.MismatchedCrossingPacketEncoding;
    return bytes;
}

pub fn compile(io: std.Io, arena: Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, inputs: Inputs) !Output {
    const package = try nav.parseWire(Package, arena, inputs.rooms);
    if (inputs.atlas.pixels.len != @as(u64, inputs.atlas.width) * inputs.atlas.height)
        return error.InvalidWorldPackage;
    if (!std.mem.eql(u8, package.atlas, "atlas.png")) return error.InvalidWorldAtlasPath;
    const main = try catalog.loadMain(io, arena, image, entries);
    const directories = try points.decode(arena, main.body, entries);
    var output: std.ArrayList(File) = .empty;
    // The caller owns its input atlas. Keep it unchanged on failure and let
    // P5 publish only the complete output after all contributions validate.
    const atlas: Atlas = .{
        .width = inputs.atlas.width,
        .height = inputs.atlas.height,
        .pixels = try arena.dupe(png.Pixel, inputs.atlas.pixels),
    };
    var rooms: std.ArrayList(Room) = .empty;
    try rooms.appendSlice(arena, package.rooms);

    // A private scratch allocator keeps the full-resolution art intermediates
    // from accumulating in the long-lived output arena.
    for (room_order) |region| {
        var scratch = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer scratch.deinit();
        const work = scratch.allocator();
        const resource = try maps.load(io, work, image, entries, region);
        const masks = try nav.project(work, region, resource.map, main.body);
        const row = try worldRow(arena, &rooms, region);
        var drawing: ?terrain.Draw = null;
        var scenery: ?[]const u8 = null;
        if (terrain.placement(region)) |target| {
            const scenery_image = try terrain.compileStatic(work, resource);
            drawing = terrain.drawFor(region, scenery_image);
            switch (target) {
                .shared_atlas => |origin| try paste(atlas, scenery_image, .{ .x = origin.x, .y = origin.y }),
                .scenery_atlas => |path| {
                    scenery = path;
                    try output.append(arena, .{ .path = path, .bytes = try scenery_image.encode(arena) });
                },
            }
        }
        try updateRoom(arena, &rooms.items[row], masks, drawing, scenery);
    }
    var finished = package;
    finished.rooms = try rooms.toOwnedSlice(arena);
    const slus = try catalog.loadSlus(io, arena, image, entries);
    try applyEntrances(arena, &finished, directories, slus);
    var journey = try nav.parseWire(admission.Journey, arena, inputs.journey);
    const room_ids = try arena.alloc([]const u8, finished.rooms.len);
    for (finished.rooms, room_ids) |row, *id| id.* = row.id;
    const encounters = try admission.parseAndAssemble(arena, room_ids, inputs.trial, inputs.discovery);
    try admission.bindJourney(arena, &journey, encounters);
    try output.append(arena, .{ .path = "room.zon", .bytes = try zon.stringifyAlloc(arena, finished) });
    try output.append(arena, .{ .path = "journey.zon", .bytes = try zon.stringifyCompactAlloc(arena, journey) });
    try output.append(arena, .{
        .path = "atlas.png",
        .bytes = try png.encode(arena, atlas.width, atlas.height, atlas.pixels),
    });
    const boat = try crossing.compile(io, arena, image, entries);
    try output.append(arena, .{ .path = crossing.atlas_path, .bytes = boat.png_bytes });
    const crossing_path = try crossingPacketPath(arena, crossing.packet_path);
    try output.append(arena, .{ .path = crossing_path, .bytes = try crossingPacket(arena, boat, crossing_path) });

    const services = try ports.compile(io, arena, image, entries, inputs.viki_qualification, inputs.mirror_qualification);
    const auto = try routes.compile(io, arena, image, entries);
    return .{
        .package = try output.toOwnedSlice(arena),
        .embedded = try arena.dupe(File, &.{
            .{ .path = "travel/viki.zon", .bytes = services.viki },
            .{ .path = "travel/mirror.zon", .bytes = services.mirror },
            .{ .path = "travel/water.zon", .bytes = try water.compile(io, arena, image, entries, inputs.water_qualification) },
            .{ .path = "travel/scripted_routes.zig", .bytes = try routes.emitZig(arena, auto) },
        }),
        .transport_handoffs = try transport.compile(io, arena, image, entries),
        .crossing_provenance = boat.proof,
    };
}

test "world package documents parse from ZON and legacy JSON into the same type" {
    var pool = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer pool.deinit();
    const arena = pool.allocator();
    const json =
        \\{"schema":"suikoden-room/16","atlas":"atlas.png","cell_size":8,"start_room":"world_a","start_x":0,"start_y":0,"step_ticks":4,"interaction_offsets":[{"x":0,"y":16},{"x":0,"y":-8},{"x":-16,"y":0},{"x":16,"y":0}],"player_clips":[],"rooms":[{"id":"world_a","title":"World map","width":1280,"height":960,"walkable":"10","draws":[],"unknown":true}],"world_entries":[],"initial_world_entry":null}
    ;
    const zoned =
        \\.{ .schema = "suikoden-room/16", .atlas = "atlas.png", .cell_size = 8, .start_room = "world_a", .start_x = 0, .start_y = 0, .step_ticks = 4, .interaction_offsets = .{ .{ .x = 0, .y = 16 }, .{ .x = 0, .y = -8 }, .{ .x = -16, .y = 0 }, .{ .x = 16, .y = 0 } }, .player_clips = .{}, .rooms = .{.{ .id = "world_a", .title = "World map", .width = 1280, .height = 960, .walkable = "10", .draws = .{} }}, .world_entries = .{} }
    ;
    const from_json = try nav.parseWire(Package, arena, json);
    try std.testing.expectEqual(@as(usize, 1), from_json.rooms.len);
    try std.testing.expectEqual(@as(usize, 0), from_json.rooms[0].npcs.len);
    try std.testing.expect(from_json.initial_world_entry == null);
    const from_zon = try nav.parseWire(Package, arena, zoned);
    try std.testing.expectEqualStrings(from_json.rooms[0].title, from_zon.rooms[0].title);
    try std.testing.expectEqual(@as(i32, 960), from_zon.rooms[0].height);
    try std.testing.expectEqual(@as(usize, 0), from_zon.rooms[0].draws.len);
}
