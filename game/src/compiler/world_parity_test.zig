//! Isolated world compiler parity test root, pending shared gate registration.
//!
//! Compiler-owned documents are ZON now, so this test parses produced ZON and
//! the tracked legacy JSON assets into the same named types and compares the
//! typed values. The Python oracles (`SUIKODEN_WORLD_REFERENCE`) stay JSON and
//! are still compared through `std.json.Value`.
const std = @import("std");
const maps = @import("world_maps.zig");
const nav = @import("world_navigation.zig");
const art = @import("world_terrain_art.zig");
const points = @import("world_points.zig");
const crossing = @import("world_crossing.zig");
const routes = @import("world_auto_routes.zig");
const admission = @import("world_encounter_admission.zig");
const encounter_package = @import("world_encounter_package.zig");
const world_package = @import("world_package.zig");
const transport = @import("world_transport.zig");
const teleport = @import("world_teleport.zig");
const teleport_packet = @import("world_teleport_packet.zig");
const water_packet = @import("world_water_packet.zig");
const field_reader = @import("region.zig");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const identity = @import("identity.zig");

test "assemble isolated P5 world layer" {
    var pool = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer pool.deinit();
    const arena = pool.allocator();
    var env = try std.testing.environ.createMap(arena);
    defer env.deinit();
    const requested = env.get("SUIKODEN_WORLD_LAYER_OUT") orelse return error.SkipZigTest;
    const io = std.testing.io;
    const cwd = std.Io.Dir.cwd();
    // Explicit artifact gate: a new directory is mandatory and no live input
    // path can be replaced by this test.
    try cwd.createDir(io, requested, .default_dir);
    const dest = try cwd.openDir(io, requested, .{});
    defer dest.close(io);
    const atlas_bytes = try readGateInput(io, arena, &env, "SUIKODEN_WORLD_ATLAS_RGBA");
    const entries = try catalog.parseCatalog(
        arena,
        try cwd.readFileAlloc(io, "kit/data/catalogs/extracted/iso_files.json", arena, .limited(1024 * 1024)),
    );
    var image = try disc.resolve(.{ .io = io, .allocator = arena, .environ = &env }, null);
    defer image.close(io);
    const result = try world_package.compile(io, arena, &image, entries, .{
        .rooms = try readGateInput(io, arena, &env, "SUIKODEN_WORLD_ROOMS"),
        .journey = try readGateInput(io, arena, &env, "SUIKODEN_WORLD_JOURNEY"),
        .trial = try readGateInput(io, arena, &env, "SUIKODEN_WORLD_TRIAL"),
        .discovery = try readGateInput(io, arena, &env, "SUIKODEN_WORLD_DISCOVERY"),
        .viki_qualification = try cwd.readFileAlloc(io, "kit/data/curated/world_teleport/viki.json", arena, .limited(64 * 1024)),
        .mirror_qualification = try cwd.readFileAlloc(io, "kit/data/curated/world_teleport/mirror.json", arena, .limited(64 * 1024)),
        .water_qualification = try cwd.readFileAlloc(io, "kit/data/curated/world_travel/water.json", arena, .limited(64 * 1024)),
        .atlas = .{ .width = 4096, .height = 3572, .pixels = std.mem.bytesAsSlice([4]u8, atlas_bytes) },
    });
    try std.testing.expectEqual(14, result.package.len);
    try std.testing.expectEqual(4, result.embedded.len);
    var room_zon = false;
    var journey_zon = false;
    for (result.package) |file| {
        room_zon = room_zon or std.mem.eql(u8, file.path, "room.zon");
        journey_zon = journey_zon or std.mem.eql(u8, file.path, "journey.zon");
        // Compiler-owned layer data is ZON; only media paths keep another form.
        try std.testing.expect(!std.mem.endsWith(u8, file.path, ".json"));
    }
    try std.testing.expect(room_zon and journey_zon);
    for (result.embedded) |file| {
        if (std.mem.endsWith(u8, file.path, ".zon")) try expectNamedSchema(arena, file.bytes);
    }
    try expectNamedSchema(arena, try world_package.transportHandoffsZon(arena, result.transport_handoffs));
    try expectNamedSchema(arena, try world_package.crossingProvenanceZon(arena, result.crossing_provenance));
    try writeWorldLayer(io, dest, "package", result.package);
    try writeWorldLayer(io, dest, "builtins", result.embedded);
}

/// Emitted documents are top-level named structs, so the first non-space text
/// is the struct literal and its first field is the schema marker.
fn expectNamedSchema(arena: std.mem.Allocator, bytes: []const u8) !void {
    const trimmed = std.mem.trimStart(u8, bytes, " \t\r\n");
    try std.testing.expect(std.mem.startsWith(u8, trimmed, ".{"));
    const body = std.mem.trimStart(u8, trimmed[2..], " \t\r\n");
    try std.testing.expect(std.mem.startsWith(u8, body, ".schema = \""));
    const schema = try nav.parseWire(struct { schema: []const u8 }, arena, bytes);
    try std.testing.expect(std.mem.startsWith(u8, schema.schema, "suikoden-"));
}

fn canonicalZon(arena: std.mem.Allocator, value: anytype) ![]const u8 {
    var aw: std.Io.Writer.Allocating = .init(arena);
    try std.zon.stringify.serializeArbitraryDepth(value, .{}, &aw.writer);
    return aw.toOwnedSlice();
}

fn readGateInput(io: std.Io, arena: std.mem.Allocator, env: *const std.process.Environ.Map, name: []const u8) ![]u8 {
    const path = env.get(name) orelse return error.MissingWorldLayerInput;
    return std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(96 * 1024 * 1024));
}

fn writeWorldLayer(io: std.Io, dest: std.Io.Dir, root: []const u8, files: []const world_package.File) !void {
    try dest.createDir(io, root, .default_dir);
    const dir = try dest.openDir(io, root, .{});
    defer dir.close(io);
    try dir.createDir(io, "travel", .default_dir);
    if (std.mem.eql(u8, root, "package")) try dir.createDir(io, "field", .default_dir);
    for (files) |file| try dir.writeFile(io, .{ .sub_path = file.path, .data = file.bytes });
}

test {
    _ = maps;
    _ = nav;
    _ = points;
    _ = crossing;
    _ = routes;
    _ = admission;
    _ = encounter_package;
    _ = teleport;
    _ = teleport_packet;
    _ = water_packet;
}

test "disc world resource, navigation, points and graphics parity" {
    const backing = std.testing.allocator;
    var pool = std.heap.ArenaAllocator.init(backing);
    defer pool.deinit();
    const arena = pool.allocator();
    var env = try std.testing.environ.createMap(arena);
    defer env.deinit();
    const reference_path = env.get("SUIKODEN_WORLD_REFERENCE") orelse return error.SkipZigTest;
    const tracked_catalog = "kit/data/catalogs/extracted/iso_files.json";
    const io = std.testing.io;
    const cwd = std.Io.Dir.cwd();
    const reference_bytes = try cwd.readFileAlloc(io, reference_path, arena, .limited(1024 * 1024));
    const oracle = (try std.json.parseFromSliceLeaky(std.json.Value, arena, reference_bytes, .{})).object;
    const expected = oracle.get("worlds").?.object;
    const catalog_bytes = try cwd.readFileAlloc(io, tracked_catalog, arena, .limited(1024 * 1024));
    const entries = try catalog.parseCatalog(arena, catalog_bytes);
    var image = try disc.resolve(.{ .io = io, .allocator = arena, .environ = &env }, null);
    defer image.close(io);
    const main = (try catalog.loadMain(io, arena, &image, entries)).body;

    const teleports = try teleport.compile(io, arena, &image, entries);
    try compare(arena, oracle.get("teleport").?, try toValue(arena, teleports, true));
    const teleport_inputs = "kit/data/curated/world_teleport/";
    const packet = try teleport_packet.compile(
        io,
        arena,
        &image,
        entries,
        try cwd.readFileAlloc(io, teleport_inputs ++ "viki.json", arena, .limited(64 * 1024)),
        try cwd.readFileAlloc(io, teleport_inputs ++ "mirror.json", arena, .limited(64 * 1024)),
    );
    try expectSameTyped(
        arena,
        teleport_packet.Viki,
        packet.viki,
        try legacyViki(arena, try cwd.readFileAlloc(io, "kit/data/reports/game_reference/travel/viki.json", arena, .limited(128 * 1024))),
    );
    try expectSameTyped(
        arena,
        teleport_packet.Mirror,
        packet.mirror,
        try cwd.readFileAlloc(io, "kit/data/reports/game_reference/travel/mirror.json", arena, .limited(128 * 1024)),
    );
    const water = try water_packet.compile(
        io,
        arena,
        &image,
        entries,
        try cwd.readFileAlloc(io, "kit/data/curated/world_travel/water.json", arena, .limited(64 * 1024)),
    );
    try expectSameTyped(
        arena,
        water_packet.Packet,
        water,
        try cwd.readFileAlloc(io, "kit/data/reports/game_reference/travel/water.json", arena, .limited(256 * 1024)),
    );
    if (oracle.get("transport")) |ref| {
        try compare(arena, ref, try toValue(arena, try transport.compile(io, arena, &image, entries), true));
    }

    try verifyFieldAdmission(io, arena, &image, entries, oracle.get("field_admission").?);
    if (oracle.get("world_admission")) |expected_admission| try verifyWorldAdmission(arena, expected_admission);
    if (oracle.get("full_admission")) |ref| {
        const room_document = try cwd.readFileAlloc(io, env.get("SUIKODEN_WORLD_ROOMS") orelse return error.MissingWorldRoomsPath, arena, .limited(32 * 1024 * 1024));
        const trial = try cwd.readFileAlloc(io, env.get("SUIKODEN_WORLD_TRIAL") orelse return error.MissingWorldTrialPath, arena, .limited(16 * 1024 * 1024));
        const discovery = try cwd.readFileAlloc(io, env.get("SUIKODEN_WORLD_DISCOVERY") orelse return error.MissingWorldDiscoveryPath, arena, .limited(16 * 1024 * 1024));
        const output = try encounter_package.parseAndAssemble(arena, try roomIds(arena, room_document), trial, discovery);
        const journey_bytes = try cwd.readFileAlloc(io, env.get("SUIKODEN_WORLD_JOURNEY") orelse return error.MissingWorldJourneyPath, arena, .limited(16 * 1024 * 1024));
        var journey = try nav.parseWire(encounter_package.Journey, arena, journey_bytes);
        try encounter_package.bindJourney(arena, &journey, output);
        try compare(arena, ref, try toValue(arena, journey, true));
        try encounter_package.bindJourney(arena, &journey, output);
        try compare(arena, ref, try toValue(arena, journey, true));
    }

    if (oracle.get("scripted_routes")) |scripted_routes| {
        const auto = try routes.compile(io, arena, &image, entries);
        try std.testing.expectEqualStrings(scripted_routes.string, try routes.emitZig(arena, auto));
    }

    const dirs = try points.decode(arena, main, entries);
    const source_value = oracle.get("point_source").?.array;
    try std.testing.expectEqual(dirs.len, source_value.items.len);
    for (dirs, source_value.items, 0..) |dir, ref_dir, i| {
        errdefer std.debug.print("mismatching world point directory: {d}\n", .{i});
        try compareDirectory(arena, dir, ref_dir);
    }
    try verifyCrossing(io, arena, &image, entries, oracle.get("crossing").?);
    if (oracle.get("room_points")) |ref_rooms| {
        const rooms_path = env.get("SUIKODEN_WORLD_ROOMS") orelse return error.MissingWorldRoomsPath;
        const room_bytes = try cwd.readFileAlloc(io, rooms_path, arena, .limited(32 * 1024 * 1024));
        const room_input = try nav.parseWire(world_package.Package, arena, room_bytes);
        // The typed document must not drop a single field the legacy package
        // carries; the world rows are added by the layer, never read back.
        const reserialized = try std.json.parseFromSliceLeaky(
            std.json.Value,
            arena,
            try std.json.Stringify.valueAlloc(arena, room_input, .{ .emit_null_optional_fields = true }),
            .{},
        );
        try expectSubset(arena, reserialized, try std.json.parseFromSliceLeaky(std.json.Value, arena, room_bytes, .{}));
        const rooms = try arena.alloc(points.Room, room_input.rooms.len);
        for (room_input.rooms, rooms) |row, *room| room.* = .{
            .id = row.id,
            .width = @intCast(row.width),
            .height = @intCast(row.height),
            .walkable = row.walkable,
        };
        const projection = try points.project(arena, dirs, rooms);
        const slus = try catalog.loadSlus(io, arena, &image, entries);
        const first = try points.initialEntry(slus, points.sourceArea(dirs, room_input.start_room), projection);
        compare(arena, ref_rooms.object.get("entries").?, try toValue(arena, projection.entries, false)) catch |err| {
            std.debug.print("mismatching retained entries\n", .{});
            return err;
        };
        try compare(arena, ref_rooms.object.get("placements").?, try toValue(arena, projection.placements, false));
        try compare(arena, ref_rooms.object.get("initial_world_entry").?, try toValue(arena, first, true));
        var source_areas: std.json.ObjectMap = .{};
        for (room_input.rooms) |room| {
            if (points.sourceArea(dirs, room.id)) |area| try source_areas.put(arena, room.id, .{ .string = area });
        }
        try compare(arena, ref_rooms.object.get("source_areas").?, .{ .object = source_areas });
    }

    const regions = std.enums.values(maps.Region);
    try std.testing.expectEqual(regions.len, expected.count());
    for (regions) |region| {
        const resource = try maps.load(io, backing, &image, entries, region);
        defer resource.map.deinit(backing);
        const projection = try nav.project(backing, region, resource.map, main);
        defer projection.deinit(backing);
        var native = try summarize(arena, resource, projection);
        if (art.placement(region)) |target| {
            const image_rgba = try art.compileStatic(backing, resource);
            defer image_rgba.deinit(backing);
            const art_bytes = try std.json.Stringify.valueAlloc(arena, .{
                .rgba_sha256 = @as([]const u8, &catalog.sha256Hex(std.mem.sliceAsBytes(image_rgba.pixels))),
                .draw = art.drawFor(region, image_rgba).?,
            }, .{});
            var art_value = try std.json.parseFromSliceLeaky(std.json.Value, arena, art_bytes, .{});
            switch (target) {
                .shared_atlas => {},
                .scenery_atlas => |path| try art_value.object.put(arena, "scenery_atlas", .{ .string = path }),
            }
            try native.object.put(arena, "static_art", art_value);
        }
        const ref = expected.get(@tagName(region)) orelse return error.MissingWorldReference;
        errdefer std.debug.print("world resource parity failed: {s}\n", .{region.roomId()});
        var fields = ref.object.iterator();
        try std.testing.expectEqual(ref.object.count(), native.object.count());
        while (fields.next()) |field| {
            const key = field.key_ptr.*;
            errdefer std.debug.print("mismatching field: {s}\n", .{key});
            const got = native.object.get(key) orelse return error.MissingNativeWorldField;
            try compare(arena, field.value_ptr.*, got);
        }
    }
}

fn roomIds(arena: std.mem.Allocator, room_document: []const u8) ![]const []const u8 {
    const package = try nav.parseWire(world_package.Package, arena, room_document);
    const ids = try arena.alloc([]const u8, package.rooms.len);
    for (package.rooms, ids) |room, *id| id.* = room.id;
    return ids;
}

/// Compare two documents of the same named type through their canonical ZON
/// form, so one may be produced ZON and the other a tracked legacy JSON asset.
fn expectSameTyped(arena: std.mem.Allocator, comptime T: type, produced: []const u8, legacy: []const u8) !void {
    const actual = try nav.parseWire(T, arena, produced);
    const expected = try nav.parseWire(T, arena, legacy);
    try std.testing.expectEqualStrings(
        try canonicalZon(arena, actual),
        try canonicalZon(arena, expected),
    );
}

/// The tracked Viki asset predates typed ZON and keys the unlock coverage map
/// by scenario id. Rewrite that one map into the typed row list so the rest of
/// the document can be compared field for field.
fn legacyViki(arena: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    var value = try std.json.parseFromSliceLeaky(std.json.Value, arena, bytes, .{});
    const unlock = value.object.getPtr("unlock") orelse return error.InvalidVikiAsset;
    const coverage = unlock.object.getPtr("coverage") orelse return error.InvalidVikiAsset;
    if (coverage.* != .object) return error.InvalidVikiAsset;
    var rows: std.json.Array = .init(arena);
    var fields = coverage.object.iterator();
    while (fields.next()) |entry| {
        if (entry.value_ptr.* != .string or !std.mem.startsWith(u8, entry.value_ptr.string, "0x"))
            return error.InvalidVikiAsset;
        var row: std.json.ObjectMap = .{};
        try row.put(arena, "id", .{ .string = entry.key_ptr.* });
        try row.put(arena, "mask", .{ .integer = try std.fmt.parseInt(i64, entry.value_ptr.string[2..], 16) });
        try rows.append(.{ .object = row });
    }
    unlock.object.put(arena, "coverage", .{ .array = rows }) catch unreachable;
    return std.json.Stringify.valueAlloc(arena, value, .{});
}

/// Every field of `expected` must exist in `actual` with an equal value. Extra
/// fields in `actual` (defaults that the legacy document omitted) are allowed.
fn expectSubset(arena: std.mem.Allocator, actual: std.json.Value, expected: std.json.Value) !void {
    switch (expected) {
        .object => |object| {
            var fields = object.iterator();
            while (fields.next()) |entry| {
                const got = switch (actual) {
                    .object => |got_object| got_object.get(entry.key_ptr.*) orelse return error.DroppedWorldPackageField,
                    else => return error.DroppedWorldPackageField,
                };
                try expectSubset(arena, got, entry.value_ptr.*);
            }
        },
        .array => |array| {
            const got = switch (actual) {
                .array => |got_array| got_array.items,
                else => return error.DroppedWorldPackageField,
            };
            try std.testing.expectEqual(array.items.len, got.len);
            for (array.items, got) |want, have| try expectSubset(arena, have, want);
        },
        .null => {},
        else => {
            // Slices compare by identity in `std.meta.eql`; compare the encoded
            // value instead so equal strings from different allocations agree.
            const want = try identity.canonicalBytes(arena, expected);
            const got = try identity.canonicalBytes(arena, actual);
            if (!std.mem.eql(u8, want, got)) {
                std.debug.print("mismatching value: expected {s}, got {s}\n", .{ want, got });
                return error.DroppedWorldPackageValue;
            }
        },
    }
}

fn verifyFieldAdmission(io: std.Io, arena: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, ref: std.json.Value) !void {
    const Row = struct {
        path: []const u8,
        room: usize,
        section: usize,
        config: ?struct { rate: u8, counter_threshold: u8, source_offset: usize, directory: usize },
    };
    const expectations = try std.json.parseFromSliceLeaky([]Row, arena, try identity.canonicalBytes(arena, ref), .{});
    var cache: std.StringHashMapUnmanaged([]const u8) = .empty;
    for (expectations) |row| {
        const cached = try cache.getOrPut(arena, row.path);
        if (!cached.found_existing) {
            const entry = try catalog.findEntry(entries, row.path);
            cached.value_ptr.* = try image.extract(io, arena, entry.lba, entry.size);
        }
        const raw = cached.value_ptr.*;
        const room = (try field_reader.roomRecord(raw, row.room)) orelse return error.MissingEncounterRoom;
        const section = try field_reader.sectionOffset(raw, room.section);
        try std.testing.expectEqual(row.section, section.?);
        const actual = try admission.decodeField(raw, section);
        if (row.config) |config| {
            try std.testing.expectEqual(.configuration, std.meta.activeTag(actual));
            try std.testing.expectEqual(config.rate, actual.configuration.rate);
            try std.testing.expectEqual(config.counter_threshold, actual.configuration.counter_threshold);
            try std.testing.expectEqual(config.source_offset, actual.configuration.source_offset);
            try std.testing.expectEqual(config.directory, actual.configuration.directory.source_offset);
        } else try std.testing.expectEqual(.no_configuration, std.meta.activeTag(actual));
    }
}

fn verifyWorldAdmission(arena: std.mem.Allocator, ref: std.json.Value) !void {
    const expected = try std.json.parseFromSliceLeaky(admission.Policy, arena, try identity.canonicalBytes(arena, ref), .{});
    const rows = try arena.alloc(admission.RoomBinding, expected.rooms.len);
    for (expected.rooms, rows) |row, *actual| {
        const region = for (std.enums.values(maps.Region)) |r| {
            if (std.mem.eql(u8, row.room, r.roomId())) break r;
        } else return error.InvalidWorldRoom;
        const reversed = try arena.dupe(admission.Candidate, row.candidates);
        std.mem.reverse(admission.Candidate, reversed);
        actual.* = try admission.bindWorld(arena, region, reversed);
    }
    try compare(arena, ref, try toValue(arena, admission.Policy{ .rooms = rows }, true));
}

fn verifyCrossing(io: std.Io, arena: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, ref: std.json.Value) !void {
    const compiled = try crossing.compile(io, arena, image, entries);
    const json = try std.json.Stringify.valueAlloc(arena, compiled.packet, .{});
    const parsed = try std.json.parseFromSliceLeaky(std.json.Value, arena, json, .{});
    var packet = parsed;
    const atlas_hash = packet.object.fetchOrderedRemove("atlas_sha256").?.value.string;
    try std.testing.expectEqualStrings(&catalog.sha256Hex(compiled.png_bytes), atlas_hash);
    try std.testing.expectEqualStrings(atlas_hash, compiled.proof.atlas_sha256);
    try std.testing.expectEqualStrings(ref.object.get("rgba_sha256").?.string, &catalog.sha256Hex(std.mem.sliceAsBytes(compiled.rgba)));
    try compare(arena, ref.object.get("packet").?, packet);
    try compare(arena, ref.object.get("boat").?, try toValue(arena, compiled.proof.boat, true));
    try compare(arena, ref.object.get("terrain").?, try toValue(arena, compiled.proof.terrain, true));
    try compare(arena, ref.object.get("source_words").?, try toValue(arena, compiled.proof.source_words, true));
}

fn toValue(arena: std.mem.Allocator, value: anytype, emit_nulls: bool) !std.json.Value {
    const bytes = try std.json.Stringify.valueAlloc(arena, value, .{ .emit_null_optional_fields = emit_nulls });
    return std.json.parseFromSliceLeaky(std.json.Value, arena, bytes, .{});
}

fn compare(arena: std.mem.Allocator, expected: std.json.Value, actual: std.json.Value) !void {
    try std.testing.expectEqualStrings(try identity.canonicalBytes(arena, expected), try identity.canonicalBytes(arena, actual));
}

fn compareDirectory(arena: std.mem.Allocator, dir: points.RegionDirectory, ref: std.json.Value) !void {
    const sources = try arena.alloc(?[]const u8, dir.field_sources.len);
    for (sources, dir.field_sources) |*path, file| path.* = if (file) |entry| entry.path else null;
    const Summary = struct {
        kind: u8,
        room_number: u8,
        camera: maps.Cell,
        spawn_half_cells: @FieldType(points.Point, "spawn_half_cells"),
        source_offset: usize,
    };
    const rows = try arena.alloc(Summary, dir.points.len);
    for (rows, dir.points) |*row, point| row.* = .{
        .kind = @backingInt(point.kind),
        .room_number = point.room_number,
        .camera = point.camera,
        .spawn_half_cells = point.spawn_half_cells,
        .source_offset = point.source_offset,
    };
    try compare(arena, ref, try toValue(arena, .{ .points = rows, .field_sources = sources }, true));
}

const PageSummary = struct {
    container: maps.Span,
    selector_span: maps.Span,
    texel_sha256: []const u8,
    selector_sha256: []const u8,
};

const PaletteSummary = struct { span: maps.Span, words_sha256: []const u8 };

fn summarize(arena: std.mem.Allocator, resource: maps.Resource, projection: nav.Projection) !std.json.Value {
    const map = resource.map;
    const pages = try arena.alloc(PageSummary, map.pages.len);
    for (map.pages, pages) |page, *row| row.* = .{
        .container = page.container,
        .selector_span = page.selector_span,
        .texel_sha256 = try arena.dupe(u8, &catalog.sha256Hex(page.texels)),
        .selector_sha256 = try arena.dupe(u8, &catalog.sha256Hex(&page.palette_by_tile)),
    };
    const palettes = try arena.alloc(PaletteSummary, map.palettes.len);
    for (map.palettes, palettes) |palette, *row| {
        var bytes: [maps.colors_per_palette * 2]u8 = undefined;
        for (palette.words, 0..) |word, i| std.mem.writeInt(u16, bytes[2 * i ..][0..2], word, .little);
        row.* = .{ .span = palette.span, .words_sha256 = try arena.dupe(u8, &catalog.sha256Hex(&bytes)) };
    }
    const bytes = try arena.alloc(u8, 2 * map.cells.len);
    for (map.cells, 0..) |tile, i| std.mem.writeInt(u16, bytes[2 * i ..][0..2], @backingInt(tile), .little);
    const encoded = try std.json.Stringify.valueAlloc(arena, .{
        .source = .{
            .path = resource.source.path,
            .lba = resource.source.lba,
            .size = resource.source.size,
            .sha256 = resource.source.sha256[0..],
        },
        .header = map.header,
        .cells_sha256 = @as([]const u8, &catalog.sha256Hex(bytes)),
        .pages = pages,
        .palettes = palettes,
        .navigation = projection,
    }, .{ .emit_null_optional_fields = false });
    return std.json.parseFromSliceLeaky(std.json.Value, arena, encoded, .{});
}
