//! Native field-event packet compiler -- P3 semantic lowering.
//!
//! Qualified static conversations, service rooms, coordinate-triggered
//! doorways and local transitions are compiled from the disc plus decoded art
//! metadata and the shared item ledger. The compiler emits population packets, EventIR
//! programs, dialogue anchors, actor-art
//! references and all canonical content identities. Actor atlas rectangles
//! remain P4 output and are consumed as decoded metadata here.
//!
//! `make test-field-compiler` regenerates the same multi-room packet with
//! the Python reference and compares the compact field_events.json bytes.

const std = @import("std");
const catalog_reader = @import("catalog.zig");
const collision = @import("field_collision.zig");
const identity = @import("identity.zig");
const items = @import("items.zig");
const jukebox = @import("jukebox.zig");
const region = @import("region.zig");
const world_points = @import("world_points.zig");
const field_art = @import("field_art_input.zig");
const wire = @import("field_wire.zig");
const object = wire.object;
const array = wire.array;
const str = wire.str;
const integer = wire.integer;
const field_ast = @import("field_ast.zig");
const tokens_mod = @import("field_tokens.zig");
const decodeTextTokens = tokens_mod.decodeTextTokens;
const normalizeMenuText = tokens_mod.normalizeMenuText;
const speakerName = tokens_mod.speakerName;
const speakerTokens = tokens_mod.speakerTokens;
const pred_mod = @import("field_predicates.zig");
const Term = pred_mod.Term;
const runtime_field = @import("field");
const runtime_events = @import("field_events");
const common = @import("field/common.zig");
const wheel_mod = @import("field/wheel.zig");
pub const Error = common.Error;
pub const WheelMedia = wheel_mod.WheelMedia;
pub const loadWheelMedia = wheel_mod.loadWheelMedia;
const overlay_base = common.overlay_base;
const DirectWarp = common.DirectWarp;
const CrossExit = common.CrossExit;
const MenuTarget = common.MenuTarget;
const FloorMenu = common.FloorMenu;
const BlockerTrace = common.BlockerTrace;
const SimpleInteraction = common.SimpleInteraction;
const TextRef = common.TextRef;
const ItemBindings = common.ItemBindings;
const DialoguePool = common.DialoguePool;
const Facility = common.Facility;
const FacilitySet = common.FacilitySet;
const readU16 = common.readU16;
const sourceTail = common.sourceTail;
const callbackWords = common.callbackWords;
const areaTextOffset = common.areaTextOffset;
const command = common.command;
const put = common.put;
const add = common.add;
const acquisitionTokens = common.acquisitionTokens;
const loadItemBindings = common.loadItemBindings;
const isDirectWarpPredicate = common.isDirectWarpPredicate;
const isCharacterRecord = common.isCharacterRecord;
const wheelDoor = wheel_mod.wheelDoor;
const types_mod = @import("field/types.zig");
const RoomSpec = types_mod.RoomSpec;
const qualifiesEntity = types_mod.qualifiesEntity;
const room_specs = types_mod.room_specs;
const catalogSource = types_mod.catalogSource;
const DiscoveredInteraction = types_mod.DiscoveredInteraction;
const Chest = types_mod.Chest;
const MoneyChest = types_mod.MoneyChest;
const BoatChoice = types_mod.BoatChoice;
const SceneryStage = types_mod.SceneryStage;
const LocalChoice = types_mod.LocalChoice;
const ScriptedArrival = types_mod.ScriptedArrival;
const CountJoin = types_mod.CountJoin;
const GateReset = types_mod.GateReset;
const SlotJoin = types_mod.SlotJoin;
const RecoveryArm = types_mod.RecoveryArm;
const FadePlacement = types_mod.FadePlacement;
const ServiceExtents = types_mod.ServiceExtents;
const TemporaryCast = types_mod.TemporaryCast;
const CameraPush = types_mod.CameraPush;
const ShopCall = types_mod.ShopCall;
const SharedShopEvent = types_mod.SharedShopEvent;
const initializers_mod = @import("field/initializers.zig");
const sceneryStageSource = initializers_mod.sceneryStageSource;
const graphStageStream = initializers_mod.graphStageStream;
const arrivalPlacement = initializers_mod.arrivalPlacement;
const scriptedArrival = initializers_mod.scriptedArrival;
const gateResetExit = initializers_mod.gateResetExit;
const wrappedSourceOnlyRequest = initializers_mod.wrappedSourceOnlyRequest;
const graphSceneryGate = initializers_mod.graphSceneryGate;
const graphDeferredActorInit = initializers_mod.graphDeferredActorInit;
const story_scenes_mod = @import("field/story_scenes.zig");
const destinationGrid = story_scenes_mod.destinationGrid;
const directWarp = story_scenes_mod.directWarp;
const localWarpPrefix = story_scenes_mod.localWarpPrefix;
const crossAreaSource = story_scenes_mod.crossAreaSource;
const crossExitAlignment = story_scenes_mod.crossExitAlignment;
const prefixedCrossExit = story_scenes_mod.prefixedCrossExit;
const terminalWorldExit = story_scenes_mod.terminalWorldExit;
const terminalPointExit = story_scenes_mod.terminalPointExit;
const discoveredInertProp = story_scenes_mod.discoveredInertProp;
const chest_reward_tail = story_scenes_mod.chest_reward_tail;
const discoveredChest = story_scenes_mod.discoveredChest;
const discoveredMoneyChest = story_scenes_mod.discoveredMoneyChest;
const floorMenuSource = story_scenes_mod.floorMenuSource;
const boatChoiceSource = story_scenes_mod.boatChoiceSource;
const localChoiceSource = story_scenes_mod.localChoiceSource;
const recruitLine = story_scenes_mod.recruitLine;
const recruitLines = story_scenes_mod.recruitLines;
const recruitOfferSource = story_scenes_mod.recruitOfferSource;
const graphCustomization = story_scenes_mod.graphCustomization;
const graphClosedInn = story_scenes_mod.graphClosedInn;
const graphCountReward = story_scenes_mod.graphCountReward;
const required_recruit_party = story_scenes_mod.required_recruit_party;
const graphCountJoin = story_scenes_mod.graphCountJoin;
const graphSlotJoin = story_scenes_mod.graphSlotJoin;
const graphRecoveryMenu = story_scenes_mod.graphRecoveryMenu;
const graphPartyDeparture = story_scenes_mod.graphPartyDeparture;
const graphFadePlacement = story_scenes_mod.graphFadePlacement;
const graphCurrencySwitch = story_scenes_mod.graphCurrencySwitch;
const graphStorySwitch = story_scenes_mod.graphStorySwitch;
const graphCurrencyCharge = story_scenes_mod.graphCurrencyCharge;
const graphTemporaryCast = story_scenes_mod.graphTemporaryCast;
const graphCounterMenu = story_scenes_mod.graphCounterMenu;
const sourceOnlyStagedReply = story_scenes_mod.sourceOnlyStagedReply;
const sceneInitializer = story_scenes_mod.sceneInitializer;
const councilSentinelAlignment = story_scenes_mod.councilSentinelAlignment;
const graphDepartureSource = story_scenes_mod.graphDepartureSource;
const hasDepartureStage = story_scenes_mod.hasDepartureStage;
const joinGraphTransitions = story_scenes_mod.joinGraphTransitions;
const reviewedGraphMotionFor = story_scenes_mod.reviewedGraphMotionFor;
const graphReserveTail = story_scenes_mod.graphReserveTail;
const townRehearsal = story_scenes_mod.townRehearsal;
const reviewedFlaggedInteraction = story_scenes_mod.reviewedFlaggedInteraction;
const dragonTakeoff = story_scenes_mod.dragonTakeoff;
const graphReserveGrowth = story_scenes_mod.graphReserveGrowth;
const simpleInteraction = story_scenes_mod.simpleInteraction;
const randomRecruitReply = story_scenes_mod.randomRecruitReply;
const cameraPushSource = story_scenes_mod.cameraPushSource;
const inheritedRecruitReply = story_scenes_mod.inheritedRecruitReply;
const boundedService = story_scenes_mod.boundedService;
const recruitShopGreeting = story_scenes_mod.recruitShopGreeting;
const recruitResident = story_scenes_mod.recruitResident;
const sharedShopOffer = story_scenes_mod.sharedShopOffer;
const sharedShopCompanion = story_scenes_mod.sharedShopCompanion;
const sharedShopResident = story_scenes_mod.sharedShopResident;
const appendInventoryTake = story_scenes_mod.appendInventoryTake;
const discoveredInteraction = story_scenes_mod.discoveredInteraction;
const resolveBoatTarget = story_scenes_mod.resolveBoatTarget;
const resolveMenuTarget = story_scenes_mod.resolveMenuTarget;
const ArrivalCoordinates = story_scenes_mod.ArrivalCoordinates;
const constructorReload = story_scenes_mod.constructorReload;
const terminalSelfAlign = story_scenes_mod.terminalSelfAlign;
const primitives_mod = @import("field/primitives.zig");
const compileConversation = primitives_mod.compileConversation;
const compileStoryProgram = primitives_mod.compileStoryProgram;
const compileRoomTransition = primitives_mod.compileRoomTransition;
const compileMoneyConversation = primitives_mod.compileMoneyConversation;
const compileOrdinaryDialogue = primitives_mod.compileOrdinaryDialogue;
const compileCrossExit = primitives_mod.compileCrossExit;
const compileFloorMenu = primitives_mod.compileFloorMenu;
const compileLocalChoice = primitives_mod.compileLocalChoice;
const compileChest = primitives_mod.compileChest;
const graph_lower_mod = @import("field/graph_lower.zig");
const compileGraphDialogue = graph_lower_mod.compileGraphDialogue;
const room_compile_mod = @import("field/room_compile.zig");
const compileRoom = room_compile_mod.compileRoom;
const room_qualify_mod = @import("field/room_qualify.zig");
const qualifyGraphRoom = room_qualify_mod.qualifyGraphRoom;

comptime {
    _ = runtime_field.Package;
    _ = runtime_events.BattleRooms.Packet;
}

fn loadGraphFacilities(io: std.Io, allocator: std.mem.Allocator, image: anytype, catalog: []const catalog_reader.CatalogEntry) !FacilitySet {
    var available: FacilitySet = .{};
    for ([_]struct { facility: Facility, path: []const u8, offset: usize, first: u16, style: u8 }{
        .{ .facility = .window_styles, .path = "DATA/03_SHIRO/WIN_SEL.BIN", .offset = 0x3DC8, .first = 95, .style = 0 },
        .{ .facility = .sound_themes, .path = "DATA/03_SHIRO/MEL_SEL.BIN", .offset = 0x3D1C, .first = 91, .style = 4 },
    }) |entry| validate: {
        const source = try catalogSource(catalog, entry.path);
        const data = try image.extract(io, allocator, source.lba, source.size);
        defer allocator.free(data);
        for (0..4) |i| {
            const offset = entry.offset + 4 * i;
            if (offset + 4 > data.len or try readU16(data, offset) != entry.first + i or
                data[offset + 2] != 36 or data[offset + 3] != entry.style + i) break :validate;
        }
        if (entry.facility == .sound_themes) {
            for ([_]u16{ 0x21, 0x22, 0x23, 0x24, 0x4D }, 0..) |word, i| {
                if (try readU16(data, 0x3D54 + i * 2) != word) break :validate;
            }
        }
        available.insert(entry.facility);
    }
    const playlist = try jukebox.playlistIndices(allocator, io, image, catalog);
    defer allocator.free(playlist);
    if (playlist.len == 16) available.insert(.music_player);
    return available;
}

pub fn compile(io: std.Io, allocator: std.mem.Allocator, image: anytype, catalog: []const catalog_reader.CatalogEntry, art: field_art.Index, ledger_bytes: []const u8, wheel: ?WheelMedia, report_blockers: bool) !std.json.Value {
    const clips = art.clips;
    const bindings = try loadItemBindings(allocator, ledger_bytes);
    const main_body = (try catalog_reader.loadMain(io, allocator, image, catalog)).body;
    const facilities = try loadGraphFacilities(io, allocator, image, catalog);
    const service_extents: ServiceExtents = .{
        .storage = try catalogSource(catalog, "DATA/03_SHIRO/AZUKARI.BIN"),
        .tablet = try catalogSource(catalog, "DATA/03_SHIRO/STONE.BIN"),
        .library = try catalogSource(catalog, "DATA/03_SHIRO/BOOKS.BIN"),
    };
    {
        const extent = service_extents.library.?;
        const books = try image.extract(io, allocator, extent.lba, extent.size);
        defer allocator.free(books);
        if (books.len < 0x3DF8 or !callbackWords(books, 0x3DCC, &.{ 106, 107, 108, 109, 110, 111, 112, 113, 0 }) or
            !std.mem.startsWith(u8, books[0x3DF0..], &.{ 1, 2, 4, 8, 16, 32, 64, 128 })) return error.UnsupportedScript;
    }
    var rooms = array(allocator);
    var explicit = std.StringHashMap(void).init(allocator);
    defer explicit.deinit();
    const discovered = try region.discoverAreaRooms(allocator, image, io, catalog);
    const directories = try world_points.decode(allocator, main_body, catalog);
    var party_ids: [256]?[]const u8 = @splat(null);
    {
        var scratch = std.heap.ArenaAllocator.init(allocator);
        defer scratch.deinit();
        for (try catalog_reader.loadPlayResources(io, scratch.allocator(), image, catalog)) |member| {
            if (member.character_id >= party_ids.len or party_ids[member.character_id] != null) continue;
            party_ids[member.character_id] = try items.stableId(allocator, member.name);
        }
    }
    for (room_specs) |base_spec| {
        var spec = base_spec;
        try explicit.putNoClobber(spec.id, {});
        const source = try catalogSource(catalog, spec.file);
        const data = try image.extract(io, allocator, source.lba, source.size);
        defer allocator.free(data);
        var companion_warps: [255]?DirectWarp = @splat(null);
        var companion_cross: [255]?CrossExit = @splat(null);
        var companion_arrivals: [255]?ScriptedArrival = @splat(null);
        {
            var scratch = std.heap.ArenaAllocator.init(allocator);
            defer scratch.deinit();
            const record = (try region.roomRecord(data, spec.number)) orelse return error.UnsupportedRoom;
            const entities = try region.roomEntities(scratch.allocator(), data, record);
            const section = (try region.sectionOffset(data, record.section)) orelse return error.UnsupportedRoom;
            const scenery_count = try readU16(data, section + 0x24);
            for (entities, 0..) |entity, index| {
                if (qualifiesEntity(spec, index, false)) continue;
                if (spec.kind == .doorway and entity.flags & 0x10 == 0 and entity.stream_offsets[2] != null) scripted: {
                    const graph = region.fieldGraph(scratch.allocator(), data, entity.stream_offsets[2].?, 512) catch |err| {
                        if (err == error.OutOfMemory) return err;
                        break :scripted;
                    };
                    if (try scriptedArrival(data, main_body, scratch.allocator(), graph, entity, &party_ids)) |arrival| {
                        companion_arrivals[index] = arrival;
                        spec.companion_arrivals = companion_arrivals[0..entities.len];
                        continue;
                    }
                }
                if (prefixedCrossExit(data, main_body, entity)) |cross| {
                    if (try resolveMenuTarget(io, scratch.allocator(), image, directories, discovered, spec.file, cross.warp)) |target| {
                        if (target.spawn.x != @as(i64, cross.warp.x) * 8 or target.spawn.y != @as(i64, cross.warp.y) * 8) continue;
                        const grid = try collision.loadGroundGrid(scratch.allocator(), data, section);
                        const alignment = (try crossExitAlignment(scratch.allocator(), grid, data, entity)) orelse continue;
                        companion_cross[index] = .{ .destination = target.destination, .warp = cross.warp, .alignment = alignment, .flag = cross.flag };
                        spec.companion_cross = companion_cross[0..entities.len];
                    }
                    continue;
                }
                if (graphDepartureSource(data, entity, scenery_count)) |departure| {
                    if (!hasDepartureStage(data, entities, scenery_count, departure) or
                        try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0xAF) != 0x0548) continue;
                    for (discovered) |target| {
                        if (departure.destination == target.room and std.mem.eql(u8, spec.file, target.file)) break;
                    } else continue;
                    if (spec.companion_departure != null) return error.UnsupportedScript;
                    spec.companion_departure = departure;
                    continue;
                }
                var warp = directWarp(data, main_body, entity) catch continue;
                if (warp.point != null or warp.room == spec.number or warp.room >= 0x80) continue;
                for (discovered) |target| {
                    if (warp.room == target.room and std.mem.eql(u8, spec.file, target.file)) break;
                } else continue;
                if (warp.local_prefix == 5 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x11, 0x80, 0, 0x41, 0x64 })) {
                    warp.arrival = try arrivalPlacement(data, scratch.allocator(), warp);
                }
                companion_warps[index] = warp;
            }
            spec.companion_warps = companion_warps[0..entities.len];
        }
        try add(allocator, &rooms, try compileRoom(allocator, source, data, art, &bindings, main_body, spec));
    }
    const graph_party_ids = party_ids[0..108];
    var first: usize = 0;
    var admitted: [11]usize = @splat(0);
    var graph_checked: usize = 0;
    var rejected: [6]usize = @splat(0);
    var inherited_recruit_rooms = false;
    while (first < discovered.len) {
        const file = discovered[first].file;
        var last = first;
        var present: [256]bool = @splat(false);
        while (last < discovered.len and std.mem.eql(u8, file, discovered[last].file)) : (last += 1) {
            present[discovered[last].room] = true;
        }
        const source = try catalogSource(catalog, file);
        const data = try image.extract(io, allocator, source.lba, source.size);
        defer allocator.free(data);
        const Reject = enum { entity, predicate, script, destination, spawn, composition };
        next_room: for (discovered[first..last]) |ref| {
            if (explicit.contains(ref.id)) continue;
            const room_count = rooms.items.len;
            const prior_rejected = rejected;
            var graph_trace: BlockerTrace = .{};
            var fallback_trace: BlockerTrace = .{ .phase = "entity_census" };
            defer if (report_blockers and rooms.items.len == room_count) {
                for (std.enums.values(Reject)) |reason| {
                    if (rejected[@backingInt(reason)] != prior_rejected[@backingInt(reason)]) {
                        fallback_trace.result = @tagName(reason);
                        break;
                    }
                }
                graph_trace.emit(ref.id, "graph");
                fallback_trace.emit(ref.id, "fallback");
            };
            const record = (try region.roomRecord(data, ref.room)) orelse return error.UnsupportedRoom;
            const entities = try region.roomEntities(allocator, data, record);
            defer allocator.free(entities);
            if (entities.len != record.entity_count) {
                rejected[@backingInt(Reject.entity)] += 1;
                continue;
            }
            if (wheel) |media| if (std.mem.eql(u8, ref.id, "vb3_room_28")) {
                const digest = identity.sha256Hex(data);
                if (!std.mem.eql(u8, &digest, "67c548a5e5e7047da175e37c98c61506ec60da40ef9a990d63c93f8a464d3410") or
                    entities.len != 7 or !present[20] or !present[29]) return error.UnsupportedRoom;
                const warps: [7]?DirectWarp = .{
                    try wheelDoor(data, main_body, entities[0], 0x431BC),
                    try wheelDoor(data, main_body, entities[1], 0x431C8),
                    null,
                    null,
                    null,
                    null,
                    null,
                };
                for (warps[0..2]) |maybe_warp| {
                    const warp = maybe_warp.?;
                    const grid = (try destinationGrid(allocator, data, warp.room)) orelse return error.UnsupportedRoom;
                    defer grid.deinit(allocator);
                    const point = grid.nearestWalkable(warp.x, warp.y) orelse return error.UnsupportedRoom;
                    if (point.x != @as(i64, warp.x) * 8 or point.y != @as(i64, warp.y) * 8) return error.UnsupportedRoom;
                }
                try add(allocator, &rooms, try compileRoom(allocator, source, data, art, &bindings, main_body, .{
                    .file = file,
                    .number = ref.room,
                    .id = ref.id,
                    .kind = .transition,
                    .direct_warps = &warps,
                    .wheel = media,
                }));
                admitted[10] += 1;
                continue :next_room;
            };
            if (entities.len == 0) {
                try add(allocator, &rooms, try compileRoom(allocator, source, data, art, &bindings, main_body, .{
                    .file = file,
                    .number = ref.room,
                    .id = ref.id,
                    .kind = .conversation,
                }));
                continue;
            }
            graph_room: {
                graph_checked += 1;
                graph_trace.locate("qualify_room", null, null, null);
                var scratch = std.heap.ArenaAllocator.init(allocator);
                defer scratch.deinit();
                var graph_warps: [255]?DirectWarp = @splat(null);
                var owners: [255]?usize = @splat(null);
                var programs: [255]u8 = undefined;
                var spec: RoomSpec = .{ .file = file, .number = ref.room, .id = ref.id, .kind = .transition, .facilities = facilities, .graph_party_ids = graph_party_ids, .service_extents = service_extents };
                if (report_blockers) spec.trace = &graph_trace;
                const admitted_graph = qualifyGraphRoom(scratch.allocator(), data, main_body, record, entities, &present, &spec, &graph_warps, &owners, &programs, clips, directories, io, image, discovered, catalog) catch |err| {
                    if (err == error.OutOfMemory) return err;
                    graph_trace.result = @errorName(err);
                    break :graph_room;
                };
                if (!admitted_graph) break :graph_room;
                graph_trace.locate("lower_room", null, null, null);
                _ = compileRoom(scratch.allocator(), source, data, art, &bindings, main_body, spec) catch |err| {
                    if (err == error.OutOfMemory) return err;
                    graph_trace.result = @errorName(err);
                    break :graph_room;
                };
                try add(allocator, &rooms, try compileRoom(allocator, source, data, art, &bindings, main_body, spec));
                admitted[10] += 1;
                continue :next_room;
            }
            fallback_trace.locate("candidate_family", null, null, null);
            if (std.mem.startsWith(u8, ref.fname, "/VB5") and floorMenuSource(data, entities[0]) != null) menu_room: {
                if (entities.len > 4) break :menu_room;
                var menus: [4]FloorMenu = undefined;
                var targets: [4][4]MenuTarget = undefined;
                for (entities, 0..) |entity, i| {
                    fallback_trace.locate("floor_menu", i, entity.stream_offsets[2], null);
                    const menu = floorMenuSource(data, entity) orelse break :menu_room;
                    const graph = try region.fieldGraph(allocator, data, entity.stream_offsets[2].?, 40);
                    defer graph.deinit(allocator);
                    // Both decoders must reach exactly one warp per option.
                    var reachable_warps: usize = 0;
                    for (graph.instructions) |instruction| {
                        if (instruction.row.op == 3) reachable_warps += 1;
                    }
                    if (reachable_warps != menu.count) return error.UnsupportedScript;
                    for (menu.arms[0..menu.count], 0..) |arm, j| {
                        targets[i][j] = (try resolveMenuTarget(io, allocator, image, directories, discovered, file, arm)) orelse {
                            rejected[@backingInt(Reject.destination)] += 1;
                            continue :next_room;
                        };
                    }
                    menus[i] = .{ .text_offset = try areaTextOffset(data, menu.table, menu.entry), .targets = targets[i][0..menu.count] };
                }
                const spec: RoomSpec = .{
                    .file = file,
                    .number = ref.room,
                    .id = ref.id,
                    .kind = .floor_menu,
                    .floor_menus = menus[0..entities.len],
                };
                try add(allocator, &rooms, try compileRoom(allocator, source, data, art, &bindings, main_body, spec));
                admitted[5] += 1;
                continue :next_room;
            }
            var warps: [255]?DirectWarp = @splat(null);
            boat_room: {
                var boat: ?struct { index: usize, menu: BoatChoice } = null;
                for (entities, 0..) |entity, i| {
                    if (boatChoiceSource(data, entity)) |menu| {
                        if (boat != null) break :boat_room;
                        boat = .{ .index = i, .menu = menu };
                    }
                }
                const choice = boat orelse break :boat_room;
                const section = (try region.sectionOffset(data, record.section)) orelse break :boat_room;
                const scenery_count = try readU16(data, section + 0x24);
                var stages: [2]SceneryStage = undefined;
                var stage_count: usize = 0;
                var local_count: usize = 0;
                var local_warps: [255]?DirectWarp = @splat(null);
                for (entities, 0..) |entity, i| {
                    if (i == choice.index) continue;
                    if (sceneryStageSource(data, entity)) |stage| {
                        if (stage_count == stages.len or stage.object >= scenery_count) break :boat_room;
                        stages[stage_count] = stage;
                        stage_count += 1;
                    } else {
                        const warp = directWarp(data, main_body, entity) catch break :boat_room;
                        if (warp.point != null or warp.room == ref.room or !present[warp.room]) break :boat_room;
                        const grid = (try destinationGrid(allocator, data, warp.room)) orelse break :boat_room;
                        defer grid.deinit(allocator);
                        if (grid.nearestWalkable(warp.x, warp.y) == null) break :boat_room;
                        local_warps[i] = warp;
                        local_count += 1;
                    }
                }
                if (local_count == 0 or stage_count != 2 or stages[0].object == stages[1].object or
                    stages[0].guard[0] == stages[1].guard[0] or !std.mem.eql(u8, stages[0].guard[1..], stages[1].guard[1..])) break :boat_room;
                const grid = try collision.loadGroundGrid(allocator, data, section);
                defer grid.deinit(allocator);
                const box = sourceTail(data, entities[choice.index].stream_offsets[1]);
                if (box[2] >= grid.width or box[5] >= grid.height) break :boat_room;
                const alignment = (try collision.outsideBoxWalkable(allocator, grid, box[1], box[2], box[4], box[5])) orelse break :boat_room;
                const target = (try resolveBoatTarget(io, allocator, image, catalog, main_body, choice.menu)) orelse break :boat_room;
                const spec: RoomSpec = .{
                    .file = file,
                    .number = ref.room,
                    .id = ref.id,
                    .kind = .boat_choice,
                    .direct_warps = local_warps[0..entities.len],
                    .boat = .{ .index = choice.index, .menu = choice.menu, .target = target, .alignment = alignment },
                };
                try add(allocator, &rooms, try compileRoom(allocator, source, data, art, &bindings, main_body, spec));
                admitted[9] += 1;
                continue :next_room;
            }
            var cross_exits: [255]?CrossExit = @splat(null);
            var cross_count: usize = 0;
            var talkers: [255]u8 = undefined;
            var talker_count: usize = 0;
            var exits: usize = 0;
            var service: u8 = 255;
            var residents: usize = 0;
            var chests: [255]u8 = undefined;
            var chest_count: usize = 0;
            var choice: @FieldType(RoomSpec, "local_choice") = null;
            var recruit: @FieldType(RoomSpec, "recruit_offer") = null;
            var reply: ?usize = null;
            var standalone_service: ?usize = null;
            var shop_dialogue: ?usize = null;
            var shared_events: [255]?SharedShopEvent = @splat(null);
            var shop_character: u8 = 0;
            var shop_primary: ?usize = null;
            var shop_secondary: ?usize = null;
            for (entities, 0..) |entity, i| {
                if (sharedShopOffer(data, entity)) |offer| {
                    if (shop_character != 0 and shop_character != offer.character) continue :next_room;
                    shop_character = offer.character;
                    const slot = if (offer.recruitment != null) &shop_primary else &shop_secondary;
                    if (slot.* != null) continue :next_room;
                    slot.* = i;
                    shared_events[i] = .{ .offer = offer };
                    continue;
                }
                if (recruitOfferSource(data, entity)) |offer| {
                    if (recruit != null) {
                        rejected[@backingInt(Reject.composition)] += 1;
                        continue :next_room;
                    }
                    recruit = .{ .entity = i, .offer = offer };
                    continue;
                }
                const menu = localChoiceSource(data, entity) orelse continue;
                if (choice != null) {
                    rejected[@backingInt(Reject.composition)] += 1;
                    continue :next_room;
                }
                choice = .{ .entity = i, .menu = menu };
            }
            if (shop_character != 0) {
                const primary = shop_primary orelse continue :next_room;
                if (choice != null or recruit != null) continue :next_room;
                if (shop_character == 72 or shop_character == 87) {
                    if (entities[primary].x_half == 0 or entities[primary].y_half == 0 or primary + 1 >= entities.len) continue :next_room;
                    if (shop_character == 72 and shop_secondary != primary + 1) continue :next_room;
                    if (shop_character == 87 and sharedShopCompanion(data, entities[primary + 1], shop_character) == null) continue :next_room;
                } else {
                    var original: ?region.Entity = null;
                    var replacement: ?region.Entity = null;
                    for (entities) |entity| {
                        if (!sharedShopResident(data, entity, shop_character)) continue;
                        const slot = if (entity.id == shop_character) &original else &replacement;
                        if (slot.* != null) continue :next_room;
                        slot.* = entity;
                    }
                    const a = original orelse continue :next_room;
                    const b = replacement orelse continue :next_room;
                    if (a.x_half != b.x_half or a.y_half != b.y_half) continue :next_room;
                    const warp = shared_events[primary].?.offer.reload.?;
                    if (!present[warp.room]) continue :next_room;
                    const grid = (try destinationGrid(allocator, data, warp.room)) orelse continue :next_room;
                    defer grid.deinit(allocator);
                    if (grid.nearestWalkable(warp.x, warp.y) == null) continue :next_room;
                }
            }
            if (recruit) |offer| {
                if (choice != null) continue :next_room;
                const owner = entities[offer.entity];
                const section = (try region.sectionOffset(data, record.section)) orelse return error.UnsupportedRoom;
                if (owner.x_half >= 2 * try readU16(data, section) or owner.y_half >= 2 * try readU16(data, section + 2)) continue :next_room;
                if (offer.offer.character != 70) {
                    if (offer.entity + 1 >= entities.len or inheritedRecruitReply(data, entities[offer.entity + 1], owner) == null) continue :next_room;
                    reply = offer.entity + 1;
                }
            }
            for (entities, 0..) |entity, index| {
                fallback_trace.locate("terminal_entity", index, entity.stream_offsets[2], null);
                if (wrappedSourceOnlyRequest(data, entity, ref.id)) continue;
                if (shop_character != 0) {
                    if (sharedShopResident(data, entity, shop_character)) continue;
                    if (shared_events[index] == null) shared_events[index] = sharedShopCompanion(data, entity, shop_character);
                    if (shared_events[index] != null) {
                        talkers[talker_count] = @intCast(index);
                        talker_count += 1;
                        continue;
                    }
                    // The bounded composition permits only decoded local doors
                    // besides its shared menus and their companion records.
                    if (entity.id != 0 or entity.stream_offsets[0] != null) continue :next_room;
                }
                if (recruit != null and (recruit.?.entity == index or reply == index)) {
                    talkers[talker_count] = @intCast(index);
                    talker_count += 1;
                    continue;
                }
                if (recruit) |offer| {
                    if (recruitResident(data, entity, offer.offer.character)) continue;
                    if (recruitShopGreeting(data, entity, offer.offer.character) != null) {
                        if (shop_dialogue != null) continue :next_room;
                        shop_dialogue = index;
                        talkers[talker_count] = @intCast(index);
                        talker_count += 1;
                        continue;
                    }
                }
                if (recruit != null and boundedService(data, entity) != null) {
                    if (standalone_service != null) continue :next_room;
                    standalone_service = index;
                    talkers[talker_count] = @intCast(index);
                    talker_count += 1;
                    continue;
                }
                if (choice != null and choice.?.entity == index) {
                    talkers[talker_count] = @intCast(index);
                    talker_count += 1;
                    continue;
                }
                if (discoveredInertProp(data, entity)) continue;
                if (discoveredChest(data, entity)) |chest| {
                    const section = (try region.sectionOffset(data, record.section)) orelse return error.UnsupportedRoom;
                    const half_width = try readU16(data, section) * 2;
                    const half_height = try readU16(data, section + 2) * 2;
                    if (entity.x_half == 0 or entity.y_half == 0 or entity.x_half >= half_width or entity.y_half >= half_height) {
                        rejected[@backingInt(Reject.entity)] += 1;
                        continue :next_room;
                    }
                    if (!bindings.contains(chest.item)) {
                        rejected[@backingInt(Reject.script)] += 1;
                        continue :next_room;
                    }
                    chests[chest_count] = @intCast(index);
                    chest_count += 1;
                    continue;
                }
                if (discoveredInteraction(data, entity, choice != null and choice.?.menu.effect == .stay)) |interaction| {
                    switch (interaction) {
                        .resident => residents += 1,
                        .dialogue => {
                            talkers[talker_count] = @intCast(index);
                            talker_count += 1;
                        },
                        .service_dialogue => {
                            if (service != 255) {
                                rejected[@backingInt(Reject.composition)] += 1;
                                continue :next_room;
                            }
                            service = @intCast(index);
                        },
                    }
                    continue;
                }
                const warp = directWarp(data, main_body, entity) catch |err| {
                    const reason: Reject = switch (err) {
                        error.NotPlainEvent => .entity,
                        error.UnsupportedPredicate => .predicate,
                        error.UnsupportedScript => .script,
                    };
                    rejected[@backingInt(reason)] += 1;
                    continue :next_room;
                };
                if (warp.point) |point| {
                    if (shop_character != 0) continue :next_room;
                    const dest = crossAreaSource(directories, file, point) orelse {
                        rejected[@backingInt(Reject.destination)] += 1;
                        continue :next_room;
                    };
                    const target = for (discovered) |candidate| {
                        if (candidate.room == warp.room and std.mem.eql(u8, candidate.file, dest.path)) break candidate;
                    } else {
                        rejected[@backingInt(Reject.destination)] += 1;
                        continue :next_room;
                    };
                    const target_data = try image.extract(io, allocator, dest.lba, dest.size);
                    defer allocator.free(target_data);
                    const grid = (try destinationGrid(allocator, target_data, warp.room)) orelse return error.UnsupportedRoom;
                    defer grid.deinit(allocator);
                    if (warp.x >= grid.width or warp.y >= grid.height or grid.cells[@as(usize, warp.y) * grid.width + warp.x] != 1) {
                        rejected[@backingInt(Reject.spawn)] += 1;
                        continue :next_room;
                    }
                    const current = (try destinationGrid(allocator, data, ref.room)) orelse return error.UnsupportedRoom;
                    defer current.deinit(allocator);
                    const alignment = (try crossExitAlignment(allocator, current, data, entity)) orelse {
                        rejected[@backingInt(Reject.predicate)] += 1;
                        continue :next_room;
                    };
                    cross_exits[index] = .{ .destination = target.id, .warp = warp, .alignment = alignment };
                    cross_count += 1;
                    warps[index] = warp;
                    continue;
                }
                if (!present[warp.room]) {
                    rejected[@backingInt(Reject.destination)] += 1;
                    continue :next_room;
                }
                const grid = (try destinationGrid(allocator, data, warp.room)) orelse return error.UnsupportedRoom;
                defer grid.deinit(allocator);
                if (grid.nearestWalkable(warp.x, warp.y) == null) {
                    rejected[@backingInt(Reject.spawn)] += 1;
                    continue :next_room;
                }
                warps[index] = warp;
                exits += 1;
            }
            if (exits == 0 or (service != 255 and talker_count != 0) or
                ((cross_count != 0 or chest_count != 0) and (talker_count != 0 or residents != 0 or service != 255)) or
                (cross_count != 0 and chest_count != 0))
            {
                fallback_trace.locate("composition", null, null, null);
                rejected[@backingInt(Reject.composition)] += 1;
                continue;
            }
            var spec: RoomSpec = .{
                .file = file,
                .number = ref.room,
                .id = ref.id,
                .kind = .transition,
                .direct_warps = warps[0..entities.len],
            };
            const family: usize = if (shop_character != 0) blk: {
                spec.kind = .local_choice_transition;
                spec.shop_character = shop_character;
                spec.shop_owner = if (shop_character == 72 or shop_character == 87) shop_primary else null;
                spec.shared_shop = shared_events[0..entities.len];
                spec.qualified_entities = talkers[0..talker_count];
                inherited_recruit_rooms = inherited_recruit_rooms or spec.shop_owner != null or shop_character == 96;
                break :blk 8;
            } else if (recruit) |offer| blk: {
                spec.kind = .local_choice_transition;
                spec.recruit_offer = offer;
                spec.recruit_reply = reply;
                spec.standalone_service = standalone_service;
                spec.recruit_shop_dialogue = shop_dialogue;
                inherited_recruit_rooms = inherited_recruit_rooms or reply != null;
                spec.qualified_entities = talkers[0..talker_count];
                break :blk 7;
            } else if (choice) |menu| blk: {
                spec.kind = .local_choice_transition;
                spec.local_choice = menu;
                spec.qualified_entities = talkers[0..talker_count];
                break :blk 6;
            } else if (cross_count != 0) blk: {
                spec.kind = .cross_transition;
                spec.cross_exits = cross_exits[0..entities.len];
                break :blk 4;
            } else if (chest_count != 0) blk: {
                spec.kind = .chest_transition;
                spec.qualified_entities = chests[0..chest_count];
                break :blk 3;
            } else if (service != 255) blk: {
                spec.kind = .transition_conversation;
                spec.service_entity = service;
                spec.qualified_entity = service;
                break :blk 2;
            } else if (talker_count != 0) blk: {
                spec.kind = .conversation_transition;
                spec.qualified_entities = talkers[0..talker_count];
                break :blk 1;
            } else 0;
            try add(allocator, &rooms, try compileRoom(allocator, source, data, art, &bindings, main_body, spec));
            admitted[family] += 1;
        }
        first = last;
    }
    std.debug.print("Field discovery: {d} local-exit, {d} dialogue, {d} dialogue/service, {d} chest, {d} cross-area, {d} floor menu, {d} local choices, {d} recruit offers, {d} shared shops, {d} boat choices; skipped {d} entity, {d} predicate, {d} script, {d} destination, {d} spawn, {d} composition\n", .{ admitted[0], admitted[1], admitted[2], admitted[3], admitted[4], admitted[5], admitted[6], admitted[7], admitted[8], admitted[9], rejected[0], rejected[1], rejected[2], rejected[3], rejected[4], rejected[5] });
    std.debug.print("Shared graph admission checked {d} rooms, admitted {d}\n", .{ graph_checked, admitted[10] });
    var packet = object(allocator);
    try put(allocator, &packet, "schema", try str(allocator, if (admitted[9] != 0) "suikoden-battle-field-events" else if (inherited_recruit_rooms or admitted[10] != 0) "suikoden-battle-field-events/50" else if (admitted[4] != 0) "suikoden-battle-field-events/49" else "suikoden-battle-field-events/21"));
    try put(allocator, &packet, "rooms", .{ .array = rooms });
    return .{ .object = packet };
}

test "council sentinel projection requires the complete dismissal prelude" {
    var data = [_]u8{ 0x20, 0xFF, 0x46, 0x0A, 0x0F, 0x41, 0x4D, 0x24, 0x0A, 0x0A, 3, 0, 0xFF, 0xFF, 0xFD };
    const allocator = std.testing.allocator;
    const graph = try region.fieldGraph(allocator, &data, 0, 10);
    defer graph.deinit(allocator);
    const terminal = graph.instructions[graph.instructions.len - 1];
    try std.testing.expect(councilSentinelAlignment(&data, terminal));
    data[6] = 0x50;
    try std.testing.expect(!councilSentinelAlignment(&data, terminal));
}

test "dragon takeoff requires the matching mode, auto-route and full retained exit" {
    var source = [_]u8{ 0x42, 13, 0x4E, 1, 3, 0xFE, 14, 60, 0xFD };
    try std.testing.expect(dragonTakeoff(&source));
    try std.testing.expect(!dragonTakeoff(source[0 .. source.len - 1]));
    source[3] = 0;
    try std.testing.expect(!dragonTakeoff(&source));
}

test "flagged event admission requires its constructor, guard and action" {
    const class = [_]u8{ 6, 0xFF, 0, 0 };
    const guard = [_]u8{ 5, 6 };
    const action = [_]u8{ 0x41, 0x98, 0x0A, 10, 0x11, 0, 2, 0xFD };
    const entity: region.Entity = .{
        .flags = 0x0403,
        .id = 255,
        .x_half = 20,
        .y_half = 17,
        .stream_offsets = .{ 0, class.len, class.len + guard.len },
    };
    const source = class ++ guard ++ action;
    try std.testing.expect(reviewedFlaggedInteraction(&source, entity));
    try std.testing.expect(!reviewedFlaggedInteraction(source[0 .. source.len - 1], entity));
    for ([_]usize{ 1, class.len, class.len + guard.len + 3 }) |offset| {
        var changed = source;
        changed[offset] ^= 1;
        try std.testing.expect(!reviewedFlaggedInteraction(&changed, entity));
    }
}

test "shared local transitions converge only when their destinations agree" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var cmds = array(allocator);
    for ([_]i64{ 24, 32 }) |x| {
        var warp = try command(allocator, "room_transition");
        try put(allocator, &warp, "destination", try str(allocator, "target_room"));
        try put(allocator, &warp, "x", integer(x));
        try put(allocator, &warp, "y", integer(16));
        try add(allocator, &cmds, .{ .object = warp });
    }
    try std.testing.expectError(error.UnsupportedScript, joinGraphTransitions(allocator, &cmds, &.{ 0, 1 }));
    cmds.items[0] = cmds.items[1];
    try joinGraphTransitions(allocator, &cmds, &.{ 0, 1 });
    try std.testing.expectEqual(@as(usize, 3), cmds.items.len);
    for (cmds.items[0..2]) |jump| {
        try std.testing.expectEqualStrings("jump", jump.object.get("kind").?.string);
        try std.testing.expectEqual(@as(i64, 2), jump.object.get("target").?.integer);
    }
    try std.testing.expectEqualStrings("room_transition", cmds.items[2].object.get("kind").?.string);
}

test "currency charge must match the checked amount on the fallthrough arm" {
    var instructions = [_]region.FieldInstruction{
        .{ .row = .{ .pc = 0, .op = 0x3D, .operands = &.{ 2, 3 }, .null_table = false, .unknown_layout = false }, .end = 3, .callback = .currency, .successors = &.{3} },
        .{ .row = .{ .pc = 3, .op = 0x2F, .operands = &.{ 2, 0xFE }, .null_table = false, .unknown_layout = false }, .end = 6, .successors = &.{ 6, 10 } },
        .{ .row = .{ .pc = 6, .op = 0x4C, .operands = &.{ 1, 3 }, .null_table = false, .unknown_layout = false }, .end = 9, .successors = &.{9} },
    };
    const graph = region.FieldGraph{ .instructions = &instructions };
    try std.testing.expect(graphCurrencySwitch(graph, 1));
    try std.testing.expect(graphCurrencyCharge(graph, 2));
    instructions[2].row.operands = &.{ 1, 4 };
    try std.testing.expect(!graphCurrencyCharge(graph, 2));
    instructions[1].row.operands = &.{ 0x82, 0xFE };
    try std.testing.expect(!graphCurrencySwitch(graph, 1));
}

test "post-join reward requires matching scenery initializer and story guard" {
    var data = [_]u8{
        0,    7,    192,  32,   6,  0x0F, 0,    0xFD,
        0x32, 0x80, 0,    4,    5,  0x33, 0x41, 0x96,
        0x50, 0,    0xB0, 0x0F, 0,  9,    192,  32,
        0x41, 0x96, 0,    0,    10, 10,   12,   1,
        0x1C, 0,
    };
    var rows = [_]region.FieldInstruction{
        .{ .row = .{ .pc = 8, .op = 0x32, .operands = data[9..13], .null_table = false, .unknown_layout = false }, .end = 13, .successors = &.{13} },
    };
    const graph: region.FieldGraph = .{ .instructions = &rows };
    const init: region.Entity = .{ .flags = 0x10, .id = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 1, 5 } };
    const join: CountJoin = .{ .callback = 0, .switch_pc = 0, .control = 0, .alternate = 0, .join = 0, .member = 67 };
    try std.testing.expectEqual(@as(?usize, 8), graphCountReward(&data, graph, join, &.{init}, 2));
    data[6] = 1;
    try std.testing.expectEqual(@as(?usize, null), graphCountReward(&data, graph, join, &.{init}, 2));
    data[6] = 0;
    data[3] = 64;
    try std.testing.expectEqual(@as(?usize, null), graphCountReward(&data, graph, join, &.{init}, 2));
}

test "party-count join requires both arms to reach the same recruit" {
    var data = [_]u8{
        0x3D, 1,    5,    0x2F, 2,    0xFA,
        0x0B, 0x80, 0x1C, 0,    0,    35,
        2,    0x0C, 0x46, 0x42, 5,    0x42,
        6,    0x1F, 0,    0x46, 0x2E, 0xF9,
        0xFA, 0x1F, 0,    0xF9, 0x4A, 0,
        20,   0x4B, 0,    20,   22,
    };
    var rows = [_]region.FieldInstruction{
        .{ .row = .{ .pc = 0, .op = 0x3D, .operands = data[1..3], .null_table = false, .unknown_layout = false }, .end = 3, .callback = .party_count, .successors = &.{3} },
        .{ .row = .{ .pc = 3, .op = 0x2F, .operands = data[4..6], .null_table = false, .unknown_layout = false }, .end = 6, .successors = &.{ 6, 24 } },
        .{ .row = .{ .pc = 22, .op = 0x2E, .operands = data[23..24], .null_table = false, .unknown_layout = false }, .end = 24, .successors = &.{28} },
    };
    var party_ids: [68]?[]const u8 = @splat(null);
    for (required_recruit_party) |member| party_ids[member] = "member";
    const entity: region.Entity = .{ .flags = 1, .id = 20, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, null, 0 } };
    const graph: region.FieldGraph = .{ .instructions = &rows };
    try std.testing.expectEqual(@as(usize, 31), graphCountJoin(&data, entity, graph, &party_ids).?.join);
    rows[2].successors = &.{31};
    try std.testing.expect(graphCountJoin(&data, entity, graph, &party_ids) == null);
    rows[2].successors = &.{28};
    data[33] = 67;
    try std.testing.expect(graphCountJoin(&data, entity, graph, &party_ids) == null);
}

test "retained-world exit clears exactly the paired scenery flags" {
    var data = [_]u8{
        0x0B, 1,   2,  0x0C, 3,   4, 6,
        0x29, 201, 2,  0x29, 201, 4, 3,
        0xFE, 68,  52, 0xFD,
    };
    const entity: region.Entity = .{ .flags = 0, .id = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 7 } };
    const reset: GateReset = .{ .flag = 201, .masks = 6 };
    try std.testing.expectEqualSlices(u8, &.{ 0xFE, 68, 52 }, gateResetExit(&data, entity, reset).?);
    try std.testing.expect(gateResetExit(&data, entity, .{ .flag = 201, .masks = 14 }) == null);
    data[12] = 2;
    try std.testing.expect(gateResetExit(&data, entity, reset) == null);
}

test "slot load requires join and actor to match the section binding" {
    var data: [144]u8 = @splat(0);
    std.mem.writeInt(u32, data[0x20..][0..4], overlay_base + 60, .little);
    std.mem.writeInt(u32, data[0x34..][0..4], overlay_base + 56, .little);
    std.mem.writeInt(u32, data[56..][0..4], overlay_base + 68, .little);
    std.mem.writeInt(u32, data[64..][0..4], overlay_base + 72, .little);
    data[68] = 3;
    @memcpy(data[72..79], &[_]u8{ 7, 11, 8, 8, 11, 16, 6 });
    const script = [_]u8{ 0x46, 0x1F, 0, 0x4B, 0, 3, 8, 0x39, 0x3A, 0, 0x41, 7, 0x41, 0x33, 9, 11, 16, 0xFD };
    @memcpy(data[80..][0..script.len], &script);
    const allocator = std.testing.allocator;
    const graph = try region.fieldGraph(allocator, &data, 80, 16);
    defer graph.deinit(allocator);
    const entity: region.Entity = .{ .flags = 3, .id = 3, .x_half = 1, .y_half = 1, .stream_offsets = .{ 72, null, 80 } };
    const cast: TemporaryCast = .{ .order_pc = 78, .place_pc = 79, .release_pc = 87, .slots = 1 };
    try std.testing.expectEqual(SlotJoin{ .pc = 81, .member = 3 }, graphSlotJoin(&data, 0, entity, graph, cast).?);
    data[85] = 4;
    try std.testing.expect(graphSlotJoin(&data, 0, entity, graph, cast) == null);
    data[85] = 3;
    data[68] = 4;
    try std.testing.expect(graphSlotJoin(&data, 0, entity, graph, cast) == null);
}

test "recovery menu follows switch order and rejects duplicate actions" {
    var source = [_]u8{
        0x17, 0x80, 4,    1,    0,    2,    0x18, 0x46,
        0x17, 0x80, 0x12, 1,    8,    4,    1,    1,
        5,    0,    3,    1,    0x18, 0x46, 0x2F, 0x83,
        0xFC, 0xFB, 0xFD, 0xFC, 0x46, 0x43, 7,    0xFF,
        0xFD, 0xFB, 0x4C, 2,    0,    0x24, 0x0A, 60,
        0x25, 0xFD,
    };
    const allocator = std.testing.allocator;
    const graph = try region.fieldGraph(allocator, &source, 0, 32);
    defer graph.deinit(allocator);
    try std.testing.expectEqual([3]RecoveryArm{ .leave, .save, .rest }, graphRecoveryMenu(&source, graph).?.arms);
    source[34] = 0xFD;
    try std.testing.expect(graphRecoveryMenu(&source, graph) == null);
}

test "party departure must remove its guarded member and release both copied actors" {
    var source = [_]u8{
        0x11, 3,    6,    0x0E, 1,    5, 6,
        0x45, 3,    0x4B, 2,    3,    2, 6,
        1,    6,    2,    2,    6,    1, 6,
        1,    4,    6,    2,    6,    1, 15,
        2,    1,    15,   6,    2,    6, 2,
        10,   2,    2,    10,   0x3A, 6, 0x3A,
        2,    0x20, 1,    0xFD,
    };
    const allocator = std.testing.allocator;
    const graph = try region.fieldGraph(allocator, &source, 7, 16);
    defer graph.deinit(allocator);
    const entity: region.Entity = .{ .flags = 3, .id = 3, .x_half = 1, .y_half = 1, .stream_offsets = .{ 0, 3, 7 } };
    const roster: []const ?[]const u8 = &.{ null, "member_a", "member_b" };
    const departure = graphPartyDeparture(&source, entity, graph, roster).?;
    try std.testing.expectEqualStrings("member_a", departure.member);
    source[4] = 2;
    try std.testing.expect(graphPartyDeparture(&source, entity, graph, roster) == null);
    source[4] = 1;
    source[42] = 6;
    try std.testing.expect(graphPartyDeparture(&source, entity, graph, roster) == null);
}

test "money chest decodes base-100 places and requires the matching opened flag" {
    var source = [_]u8{
        8, 173, 8,    6,    8,    173,  8, 5, 6,
        9, 173, 8,    0x41, 0x74, 0x4C, 3, 5, 7,
        1, 2,   0x0C, 0x46, 0xFD,
    };
    const entity: region.Entity = .{ .flags = 0x20, .id = 0, .x_half = 1, .y_half = 1, .stream_offsets = .{ 0, 4, 9 } };
    try std.testing.expectEqual(MoneyChest{ .flag = .{ 173, 8 }, .amount = 10705 }, discoveredMoneyChest(&source, entity).?);
    source[11] = 4;
    try std.testing.expect(discoveredMoneyChest(&source, entity) == null);
}

test "fade placement requires reciprocal scenery slots and a bounded Hero coordinate pair" {
    var source = [_]u8{
        0x24, 0x30, 0x40, 0xFE, 0, 28,   9,    0x0F, 1, 0x3A, 0x80, 0x31, 0x25, 0x4C, 2,    0,
        0x24, 0x30, 0x40, 0xFE, 1, 25,   10,   0x0F, 0, 7,    0x80, 1,    33,   7,    0x80, 2,
        16,   0x31, 0x26, 0,    2, 0x25, 0xFD,
    };
    const allocator = std.testing.allocator;
    const graph = try region.fieldGraph(allocator, &source, 0, 32);
    defer graph.deinit(allocator);
    try std.testing.expectEqual(FadePlacement{ .first = 1, .second = 17, .x = 33, .y = 16 }, graphFadePlacement(&source, graph, 3, 34, 24).?);
    try std.testing.expect(graphFadePlacement(&source, graph, 3, 33, 24) == null);
    source[24] = 2;
    try std.testing.expect(graphFadePlacement(&source, graph, 3, 34, 24) == null);
}

test "story-mask callback requires the verified callback kind and a nonzero mask" {
    var instructions = [_]region.FieldInstruction{
        .{ .row = .{ .pc = 0, .op = 0x3D, .operands = &.{ 22, 206, 64 }, .null_table = false, .unknown_layout = false }, .end = 4, .callback = .story_mask, .successors = &.{4} },
        .{ .row = .{ .pc = 4, .op = 0x2F, .operands = &.{ 2, 0xFA }, .null_table = false, .unknown_layout = false }, .end = 7, .successors = &.{ 7, 10 } },
    };
    const graph = region.FieldGraph{ .instructions = &instructions };
    try std.testing.expect(graphStorySwitch(graph, 1));
    try std.testing.expect(!graphCurrencySwitch(graph, 1));
    instructions[0].callback = null;
    try std.testing.expect(!graphStorySwitch(graph, 1));
    instructions[0].callback = .story_mask;
    instructions[0].row.operands = &.{ 22, 206, 0 };
    try std.testing.expect(!graphStorySwitch(graph, 1));
}

test "scenery gate requires opposite story guards and matching swap coordinates" {
    var source = [_]u8{
        8,    197,  2,    6,    7,    197,  2,    6,
        0x30, 0x40, 0xFE, 0,    4,    23,   0x0F, 1,
        0x31, 0xFD, 0x30, 0x0F, 0,    0x40, 0xFE, 1,
        4,    23,   0x31, 0xFD, 0x2F, 0x82, 0xFB, 9,
        197,  2,    0x0F, 0,    0x40, 0xFE, 1,    4,
        23,   0xFB, 0xFD,
    };
    const entities = [_]region.Entity{
        .{ .flags = 0x10, .id = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 8 } },
        .{ .flags = 0x10, .id = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 4, 18 } },
        .{ .flags = 0, .id = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 28 } },
    };
    try std.testing.expectEqual(@as(usize, 34), graphSceneryGate(&source, &entities, 2, 32, 32).?.write_pc);
    try std.testing.expect(graphSceneryGate(&source, &entities, 1, 32, 32) == null);
    source[25] = 24;
    try std.testing.expect(graphSceneryGate(&source, &entities, 2, 32, 32) == null);
    source[25] = 23;
    source[4] = 8;
    try std.testing.expect(graphSceneryGate(&source, &entities, 2, 32, 32) == null);
}

test "reserve growth requires distinct party prerequisites and a matching recruit tail" {
    const allocator = std.testing.allocator;
    var source = [_]u8{
        0x45, 71, 0x4B, 0,    71,   44, 0x32, 0,  2,    10, 5,    0x33, 0x3A, 0, 0xFD,
        0x11, 71, 6,    0x14, 0xFF, 4,  0x0E, 70, 0x0E, 69, 0x0E, 72,   0x0E, 5, 5,
        6,
    };
    const entity: region.Entity = .{ .id = 71, .flags = 3, .x_half = 17, .y_half = 10, .stream_offsets = .{ 15, 18, 0 } };
    const graph = try region.fieldGraph(allocator, &source, 0, 16);
    defer graph.deinit(allocator);
    try std.testing.expectEqual(@as(?usize, 2), graphReserveGrowth(&source, entity, graph));
    source[28] = 72;
    try std.testing.expectEqual(@as(?usize, null), graphReserveGrowth(&source, entity, graph));
    source[28] = 5;
    source[13] = 1;
    try std.testing.expectEqual(@as(?usize, null), graphReserveGrowth(&source, entity, graph));
}

test "reserve tail requires the same recruit and the same released descriptor" {
    const allocator = std.testing.allocator;
    var source = [_]u8{ 0x45, 1, 0x4B, 1, 1, 3, 0x4C, 1, 100, 0x32, 2, 1, 7, 5, 0x33, 0x3A, 2, 0xFD };
    const roster = [_]?[]const u8{ null, "cleo" };
    const graph = try region.fieldGraph(allocator, &source, 0, 16);
    defer graph.deinit(allocator);
    try std.testing.expect(graphReserveTail(graph, 1, &roster));
    source[16] = 3;
    try std.testing.expect(!graphReserveTail(graph, 1, &roster));
    source[16] = 2;
    source[4] = 0;
    try std.testing.expect(!graphReserveTail(graph, 1, &roster));
}

test "temporary party placement must name each non-Hero cast member exactly once" {
    const allocator = std.testing.allocator;
    var bytes = [_]u8{
        0x10, 12,   12,   0x3B, 3,  8,  2, 1,
        0x34, 2,    1,    2,    12, 12, 2, 2,
        12,   12,   0x32, 0x41, 1,  3,  5, 0x33,
        0x39, 0xFD,
    };
    var roster: [9]?[]const u8 = @splat(null);
    roster[1] = "cleo";
    roster[2] = "gremio";
    roster[8] = "hero";
    const graph = try region.fieldGraph(allocator, &bytes, 0, 16);
    defer graph.deinit(allocator);
    const cast = graphTemporaryCast(graph, &roster, 16, 16).?;
    try std.testing.expectEqual(@as(usize, 2), cast.slots);
    try std.testing.expect(reviewedGraphMotionFor(graph.instructions[3].row, cast.slots));
    try std.testing.expect(!reviewedGraphMotionFor(graph.instructions[3].row, cast.slots - 1));
    try std.testing.expect(graphTemporaryCast(graph, &roster, 12, 16) == null);
    bytes[14] = 1;
    try std.testing.expect(graphTemporaryCast(graph, &roster, 16, 16) == null);
}

test "counter choice requires the negated guard for its story write" {
    var bytes = [_]u8{
        0x11, 0x80, 0,    0x0B, 0,  0x12, 0,    46,   0x1C, 0,    3,    0x6D, 2,    0x0C, 9,    0xA0, 1,
        0x17, 0x80, 0x12, 1,    8,  0x1C, 1,    1,    0x16, 5,    0,    3,    1,    0x18, 0x46, 0x2F, 0x83,
        0xFC, 0xFB, 0x43, 0xFF, 7,  0xFD, 0xFC, 0xFD, 0xFB, 0x46, 0x43, 7,    0xFF, 0xFD, 0x10, 46,   0x0B,
        58,   60,   0x0C, 13,   13, 8,    0xA0, 1,    0x15, 8,    3,    6,
    };
    const entity: region.Entity = .{ .id = 0, .flags = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 48, 0 } };
    try std.testing.expect(graphCounterMenu(&bytes, entity).?.writes_story);
    bytes[58] = 2;
    try std.testing.expect(graphCounterMenu(&bytes, entity) == null);
    bytes[58] = 1;
    bytes[45] = 6;
    try std.testing.expect(graphCounterMenu(&bytes, entity) == null);
}

test "deferred camera tail checks actor identity and the complete tick" {
    var bytes = [_]u8{
        0x30, 7, 0x80, 1,    0xFF, 7, 0x80, 2,  0xFF,
        7,    0, 1,    14,   7,    0, 2,    14, 0x26,
        0,    0, 0x31, 0xFD, 0x10, 7, 0x0F, 7,  6,
    };
    const initializer: region.Entity = .{ .id = 0, .flags = 0x10, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, null, 0 } };
    const actor: region.Entity = .{ .id = 7, .flags = 3, .x_half = 8, .y_half = 9, .stream_offsets = .{ 22, null, null } };
    try std.testing.expect(graphDeferredActorInit(&bytes, initializer, &.{actor}, 16, 16));
    bytes[18] = 16;
    try std.testing.expect(!graphDeferredActorInit(&bytes, initializer, &.{actor}, 16, 16));
    bytes[18] = 0;
    bytes[21] = 0;
    try std.testing.expect(!graphDeferredActorInit(&bytes, initializer, &.{actor}, 16, 16));
}

test "deferred actor initializer requires a complete position pair and a reserved actor" {
    var bytes = [_]u8{
        0x30, 7,    0, 1, 0xFE, 7,    0, 2,    0xFE, 0x31, 0xFD,
        7,    0xC3, 8, 8, 0xE6, 0x80, 6, 0x10, 70,   6,
    };
    const initializer: region.Entity = .{ .id = 0, .flags = 0x10, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 11, 0 } };
    const constructor: region.Entity = .{ .id = 70, .flags = 3, .x_half = 8, .y_half = 9, .stream_offsets = .{ 18, null, null } };
    try std.testing.expect(graphDeferredActorInit(&bytes, initializer, &.{constructor}, 64, 64));
    try std.testing.expect(!graphDeferredActorInit(&bytes, initializer, &.{}, 64, 64));
    bytes[6] = 1;
    try std.testing.expect(!graphDeferredActorInit(&bytes, initializer, &.{constructor}, 64, 64));
}

test "departure requires matching object operations and an opposite recruit stage guard" {
    var bytes = [_]u8{
        0x17, 0x80, 0x12, 1,    8,    0x1C, 1,  5,    0x10, 5,  0,    2, 1, 0x18, 0x2F, 0x82, 0xFC,
        0x41, 0xAF, 0x40, 0xFD, 3,    0x0A, 3,  0x40, 0xFD, 3,  0x0A, 3, 3, 8,    23,   15,   0xFD,
        0xFC, 0xFD, 0x10, 92,   0x0B, 24,   27, 0x0C, 39,   39, 4,    0, 6, 0x30, 0x0F, 3,    0x31,
        0xFD, 0x11, 92,   6,
    };
    const event: region.Entity = .{ .id = 0, .flags = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 36, 0 } };
    const stage: region.Entity = .{ .id = 0, .flags = 0x10, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 52, 47 } };
    const departure = graphDepartureSource(&bytes, event, 4).?;
    try std.testing.expectEqual(@as(u8, 8), departure.destination);
    try std.testing.expect(hasDepartureStage(&bytes, &.{stage}, 4, departure));
    try std.testing.expect(graphDepartureSource(&bytes, event, 3) == null);
    bytes[53] = 93;
    try std.testing.expect(!hasDepartureStage(&bytes, &.{stage}, 4, departure));
    bytes[26] = 2;
    try std.testing.expect(graphDepartureSource(&bytes, event, 4) == null);
}

test "terminal handoff identity includes its world point" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var cmds = array(allocator);
    for ([_]i64{ 27, 28 }) |point| {
        var warp = try command(allocator, "room_transition");
        try put(allocator, &warp, "destination", try str(allocator, "target_room"));
        try put(allocator, &warp, "x", integer(24));
        try put(allocator, &warp, "y", integer(16));
        try put(allocator, &warp, "world_point", integer(point));
        try add(allocator, &cmds, .{ .object = warp });
    }
    try std.testing.expectError(error.UnsupportedScript, joinGraphTransitions(allocator, &cmds, &.{ 0, 1 }));
}

test "travel sentinels center only the specified axis before the walkable search" {
    var cells = [_]u8{ 0, 0, 0, 1, 0, 1, 0, 0, 0 };
    const grid: collision.Grid = .{ .width = 3, .height = 3, .cells = &cells };
    try std.testing.expectEqual(collision.Point{ .x = 0, .y = 8 }, ArrivalCoordinates.source_cell.spawn(grid, 0, 254).?);
    try std.testing.expectEqual(collision.Point{ .x = 0, .y = 12 }, ArrivalCoordinates.travel_sentinels.spawn(grid, 0, 254).?);
    try std.testing.expectEqual(collision.Point{ .x = 0, .y = 8 }, ArrivalCoordinates.travel_sentinels.spawn(grid, 255, 1).?);
    try std.testing.expectEqual(collision.Point{ .x = 16, .y = 12 }, ArrivalCoordinates.travel_sentinels.spawn(grid, 2, 255).?);
}

test "closed inn reply requires the terminal save call and matching dialogue form" {
    const bytes = [_]u8{ 0x17, 1, 4, 1, 31, 2, 0x18, 0x46, 0x43, 7, 255, 0xFD };
    const entity: region.Entity = .{ .id = 146, .flags = 3, .x_half = 42, .y_half = 25, .stream_offsets = .{ null, null, 0 } };
    try std.testing.expect(graphClosedInn(&bytes, entity));
    try std.testing.expect(!graphClosedInn(bytes[0 .. bytes.len - 1], entity));
    var changed = bytes;
    changed[9] = 6;
    try std.testing.expect(!graphClosedInn(&changed, entity));
}

test "shared stage initializer rejects objects outside the static scenery table" {
    const bytes = [_]u8{ 0x30, 0x0F, 3, 0x0F, 1, 0x31, 0xFD };
    const entity: region.Entity = .{ .id = 0, .flags = 0x10, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, null, 0 } };
    try std.testing.expectEqualSlices(u8, &.{ 0x0F, 3, 0x0F, 1 }, graphStageStream(&bytes, entity, 4).?);
    try std.testing.expect(graphStageStream(&bytes, entity, 3) == null);
    try std.testing.expect(graphStageStream(bytes[0 .. bytes.len - 1], entity, 4) == null);
}

test "shared customization dispatches only the reviewed selector and branch form" {
    const bytes = [_]u8{ 0x0B, 0, 0x12, 0, 86, 0x1C, 0, 1, 2, 2, 0x0C, 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 1, 3, 5, 0, 2, 1, 0x18, 0x46, 0x2F, 0x82, 0xFC, 0x24, 0x47, 0xFF, 0x0D, 0xFD, 0xFC, 0xFD };
    const allocator = std.testing.allocator;
    const graph = try region.fieldGraph(allocator, &bytes, 0, 32);
    defer graph.deinit(allocator);
    try std.testing.expectEqual(Facility.sound_themes, graphCustomization(&bytes, graph).?);
    var changed = bytes;
    changed[32] = 11;
    const changed_graph = try region.fieldGraph(allocator, &changed, 0, 32);
    defer changed_graph.deinit(allocator);
    try std.testing.expect(graphCustomization(&changed, changed_graph) == null);
}

test "shared dialogue resolves a story-write arm and a converging continuation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var data: [128]u8 = @splat(0);
    std.mem.writeInt(u32, data[12..16], 0x80010040, .little);
    std.mem.writeInt(u32, data[64..68], 0x80010050, .little);
    @memcpy(data[80..84], &[_]u8{ 0x11, 1, 0x12, 0 });
    const script = [_]u8{ 4, 0, 0, 5, 0, 2, 1, 0x2F, 0x82, 0xFC, 9, 39, 8, 0x2E, 0xFB, 0xFC, 0x0A, 1, 0xFB, 0xFD };
    @memcpy(data[96..][0..script.len], &script);
    const graph = try region.fieldGraph(allocator, &data, 96, 32);
    defer graph.deinit(allocator);
    const record: region.RoomRecord = .{ .record_off = 0, .section = 0, .entity_off = null, .entity_count = 0 };
    var texts = array(allocator);
    var prefix_texts = array(allocator);
    var prefixes = array(allocator);
    var images = array(allocator);
    var pool: DialoguePool = .{
        .portraits = object(allocator),
        .texts = &texts,
        .prefix_texts = &prefix_texts,
        .prefixes = &prefixes,
        .images = &images,
    };
    const bindings = ItemBindings.init(allocator);
    const compiled = try compileGraphDialogue(allocator, &data, record, "test", graph, null, 0, "test_interaction", &.{}, &.{}, .{ .x = 16, .y = 24 }, null, &pool, &bindings, false, null);
    const cmds = compiled.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(usize, 14), cmds.len);
    try std.testing.expectEqual(@as(i64, 10), cmds[6].object.get("target").?.integer);
    try std.testing.expectEqualStrings("story_or", cmds[8].object.get("kind").?.string);
    try std.testing.expectEqual(@as(i64, 12), cmds[9].object.get("target").?.integer);
    try std.testing.expectEqualStrings("delay", cmds[11].object.get("kind").?.string);
    try std.testing.expectEqualStrings("end_stream", cmds[13].object.get("kind").?.string);
}

test "boat choice keeps pre-menu story write and rejects a shadowed decline label" {
    const predicate = [_]u8{ 0x0B, 4, 8, 0x0C, 10, 10, 4, 2, 6 };
    const menu = [_]u8{ 9, 48, 4, 0x42, 0x0C, 0x11, 0x80, 2, 0x17, 0x80, 0x12, 1, 8, 4, 1, 5, 5, 0, 2, 1, 0x18, 0x46, 0x2F, 0x82, 0xFC, 0x42, 0x0C, 3, 0xFB, 9, 10, 20, 0xFD, 0xFC, 0xFD };
    const entity: region.Entity = .{ .id = 0, .flags = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, predicate.len } };
    const data = predicate ++ menu;
    const boat = boatChoiceSource(&data, entity).?;
    try std.testing.expectEqual([2]u8{ 48, 4 }, boat.story);
    try std.testing.expectEqual(@as(u8, 9), boat.world_index);
    var malformed = data;
    malformed[data.len - 4] = 0xFC;
    try std.testing.expect(boatChoiceSource(&malformed, entity) == null);
    malformed = data;
    malformed[predicate.len + 2] = 0;
    try std.testing.expect(boatChoiceSource(&malformed, entity) == null);
}

test "scenery initializer retains the story guard and exact scheduler boundary" {
    const data = [_]u8{ 8, 63, 16, 6, 0x30, 0x0F, 3, 0x31, 0xFD };
    const entity: region.Entity = .{ .id = 0, .flags = 0x10, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 4 } };
    const stage = sceneryStageSource(&data, entity).?;
    try std.testing.expectEqual([3]u8{ 8, 63, 16 }, stage.guard);
    try std.testing.expectEqual(@as(u8, 3), stage.object);
    var malformed = data;
    malformed[7] = 0x30;
    try std.testing.expect(sceneryStageSource(&malformed, entity) == null);
}

test "inventory take resolves a ledger ID and fails to the next command" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var bindings = ItemBindings.init(allocator);
    try bindings.put(0xAC, "window_crystal");
    var cmds = array(allocator);
    try add(allocator, &cmds, .{ .object = try command(allocator, "label") });
    try std.testing.expectError(error.UnsupportedScript, appendInventoryTake(allocator, &cmds, &bindings, 0x9A));
    try std.testing.expectEqual(@as(usize, 1), cmds.items.len);
    try appendInventoryTake(allocator, &cmds, &bindings, 0xAC);
    const inventory = cmds.items[1].object.get("inventory").?.object;
    try std.testing.expectEqualStrings("window_crystal", inventory.get("take").?.string);
    try std.testing.expectEqual(@as(i64, 2), inventory.get("failure_target").?.integer);
}

test "shared shop checks the decline marker and continuation independently" {
    const predicate = [_]u8{ 0x11, 99, 5, 6 };
    const line = [_]u8{ 0x0B, 0, 0x12, 0, 99, 4, 0, 7, 2, 0x0C };
    const choice = [_]u8{ 0x17, 0x80, 0x12, 1, 8, 4, 1, 8, 5, 0, 2, 1, 0x18, 0x46, 0x2F, 0x82, 0xFC };
    const decline = [_]u8{0xFC} ++ line ++ [_]u8{ 0x46, 0x43, 4, 3, 0xFB, 0xFD };
    const data = predicate ++ line ++ choice ++ line ++ [_]u8{ 0x2E, 0xFB } ++ decline;
    const entity: region.Entity = .{ .id = 0, .flags = 2, .x_half = 1, .y_half = 1, .stream_offsets = .{ null, 0, predicate.len } };
    const offer = sharedShopOffer(&data, entity).?;
    try std.testing.expectEqual(ShopCall{ .selector = 4, .index = 3 }, offer.service.?);
    try std.testing.expect(offer.reload == null and offer.recruitment == null);
    var malformed = data;
    malformed[data.len - 3] = 0xFB; // service index now shadows the actual continuation
    try std.testing.expect(sharedShopOffer(&malformed, entity) == null);
    malformed = data;
    malformed[predicate.len + line.len + choice.len + 7] = 0xFC;
    try std.testing.expect(sharedShopOffer(&malformed, entity) == null);
}

test "recruit dialogue lines retain speaker order and bound the shared parser" {
    const kuromimi = [_]u8{ 0x0B, 0x80, 0x12, 0, 14, 0x1C, 0, 2, 16, 2, 0x0C };
    const npc = [_]u8{ 0x0B, 0, 0x12, 0, 80, 4, 0, 4, 2, 0x0C };
    var raw: []const u8 = &(npc ++ kuromimi ++ npc ++ [_]u8{0x46});
    const lines = recruitLines(&raw, 80).?;
    try std.testing.expectEqual(@as(usize, 3), lines.len);
    try std.testing.expectEqual(@as(u8, 14), lines.slice()[1].speaker);
    try std.testing.expectEqual(TextRef{ .table = 2, .entry = 16 }, lines.slice()[1].text);
    try std.testing.expectEqualSlices(u8, &.{0x46}, raw);
    raw = &(npc ++ kuromimi ++ npc ++ kuromimi);
    try std.testing.expect(recruitLines(&raw, 80) == null);
    raw = &kuromimi;
    try std.testing.expect(recruitLine(&raw, 70) == null);
    try std.testing.expectEqualSlices(u8, &kuromimi, raw);
}

test "recruit choice admission checks operands cannot shadow the decline marker" {
    const character = 69;
    const classifier = [_]u8{ 0x11, character, 6 };
    const predicate = [_]u8{ 0x14, 0xFF, 1, 0x10, 70, 5, 6 };
    const line = [_]u8{ 0x0B, 1, 0x12, 0, character, 0x1C, 0, 1, 3, 2, 0x0C };
    const choice = [_]u8{ 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 1, 2, 5, 0, 2, 1, 0x18, 0x2F, 0x82, 0xFC };
    const accept = [_]u8{ 0x41, 0x96, 0x0A, 3, 0, 0, 0x0A, 0x0A, 0x0C, 2, 0x12, 0, character, 0x1C, 0, 2, 1, 2, 1, 0, 0x46, 0x45, character, 0x4B, 0, character, 19, 0x32, 1, 2, 3, 5, 0x33, 0x3A, 1, 0xFD };
    const start = classifier.len + predicate.len;
    const data = classifier ++ predicate ++ line ++ choice ++ line ++ accept ++ [_]u8{0xFC} ++ line ++ [_]u8{0xFD};
    const entity: region.Entity = .{ .id = character, .flags = 3, .x_half = 10, .y_half = 20, .stream_offsets = .{ 0, classifier.len, start } };
    try std.testing.expectEqual(@as(?u8, 19), recruitOfferSource(&data, entity).?.join_advances);
    var invalid = data;
    invalid[start + line.len + choice.len + 8] = 0xFC;
    try std.testing.expect(recruitOfferSource(&invalid, entity) == null);
    try std.testing.expect(recruitOfferSource(data[0 .. data.len - 1], entity) == null);
}

test "inn choice decoder pins the stay decline and save arms" {
    const data = [_]u8{
        5,    6,
        0x17, 0x80,
        4,    1,
        0,    2,
        0x18, 0x46,
        0x17, 0x80,
        0x12, 1,
        8,    0x1C,
        1,    0,
        3,    5,
        0,    3,
        1,    0x18,
        0x46, 0x2F,
        0x83, 0xFC,
        0xFB, 0x43,
        6,    4,
        0xFD, 0xFC,
        0xFD, 0xFB,
        0x46, 0x43,
        7,    0xFF,
        0xFD,
    };
    const entity = region.Entity{ .id = 0, .flags = 2, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 2 } };
    const menu = localChoiceSource(&data, entity).?;
    try std.testing.expectEqual(TextRef{ .table = null, .entry = 0 }, menu.greeting);
    try std.testing.expectEqual(TextRef{ .table = 0, .entry = 3 }, menu.options);
    try std.testing.expect(menu.greeting_wait);
    try std.testing.expect(menu.effect.stay.save_wait);
    try std.testing.expectEqual(@as(u8, 4), menu.effect.stay.rate_index);
    var malformed = data;
    malformed[31] = 0xFC; // shadows the decline label
    try std.testing.expect(localChoiceSource(&malformed, entity) == null);
    try std.testing.expect(localChoiceSource(data[0 .. data.len - 1], entity) == null);
}

test "inn choice lowering charges the source price only on the stay arm" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var data: [128]u8 = @splat(0);
    for ([_][2]usize{ .{ 0, 20 }, .{ 12, 64 }, .{ 36, 48 }, .{ 60, 76 }, .{ 64, 90 }, .{ 68, 100 }, .{ 76, 84 } }) |pair| {
        std.mem.writeInt(u32, data[pair[0]..][0..4], 0x80010000 + @as(u32, @intCast(pair[1])), .little);
    }
    @memcpy(data[84..86], &[_]u8{ 2, 75 });
    @memcpy(data[90..92], &[_]u8{ 0x11, 0 });
    @memcpy(data[100..106], &[_]u8{ 0x11, 1, 0x12, 1, 0x13, 0 });
    const record: region.RoomRecord = .{ .record_off = 0, .section = 0, .entity_off = null, .entity_count = 0 };
    const menu: LocalChoice = .{
        .greeting = .{ .table = null, .entry = 0 },
        .options = .{ .table = null, .entry = 1 },
        .effect = .{ .stay = .{ .rate_index = 0, .save_wait = true } },
    };
    var texts = array(allocator);
    const result = try compileLocalChoice(allocator, &data, record, menu, "inn", 0, "inn_e00_interaction", &.{}, &.{}, .{ .x = 16, .y = 24 }, &texts);
    const commands = result.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(i64, 2), commands[9].object.get("options").?.integer);
    try std.testing.expectEqual(@as(i64, 150), commands[15].object.get("amount").?.integer);
    try std.testing.expectEqual(@as(i64, 17), commands[13].object.get("target").?.integer);
    try std.testing.expectEqualStrings("end_stream", commands[18].object.get("kind").?.string);
    try std.testing.expectEqualStrings("wait_event_flags_low2", commands[20].object.get("kind").?.string);
    try std.testing.expectEqual(@as(usize, 3), texts.items[1].object.get("tokens").?.array.items.len);
}

test "floor menu decoder follows the default arm and checks source labels" {
    const predicate = [_]u8{ 0x10, 0x5C, 6 };
    const header = [_]u8{ 0x42, 0x1B, 0x11, 0x80, 2, 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 0, 9, 5, 0, 2, 1, 0x18, 0x2F, 0x82, 0xFB };
    const payload = [_]u8{ 3, 0xFC, 30, 0, 5, 7, 0xFD, 0xFB, 3, 0xFC, 31, 1, 8, 9, 0xFD };
    const data = predicate ++ header ++ payload;
    const entity = region.Entity{ .id = 0, .flags = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, predicate.len } };
    const source = floorMenuSource(&data, entity).?;
    try std.testing.expectEqual(@as(usize, 2), source.count);
    try std.testing.expectEqual(@as(u8, 9), source.entry);
    try std.testing.expectEqual(DirectWarp{ .room = 0, .x = 5, .y = 7, .point = 30 }, source.arms[0]);
    try std.testing.expectEqual(DirectWarp{ .room = 1, .x = 8, .y = 9, .point = 31 }, source.arms[1]);
    var malformed = data;
    malformed[predicate.len + header.len + 4] = 0xFB;
    try std.testing.expect(floorMenuSource(&malformed, entity) == null);
    try std.testing.expect(floorMenuSource(data[0 .. data.len - 1], entity) == null);
}

test "floor menu lowering preserves option order and checks text row count" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const targets = [_]MenuTarget{
        .{ .destination = "basement", .spawn = .{ .x = 8, .y = 16 } },
        .{ .destination = "floor_1", .spawn = .{ .x = 24, .y = 32 } },
        .{ .destination = "floor_2", .spawn = .{ .x = 40, .y = 48 } },
        .{ .destination = "floor_3", .spawn = .{ .x = 56, .y = 64 } },
    };
    const spec: RoomSpec = .{ .file = "unused", .number = 0, .id = "lift", .kind = .floor_menu, .floor_menus = &.{.{ .text_offset = 0, .targets = &targets }} };
    var texts = array(allocator);
    const data = [_]u8{ 0x11, 1, 0x12, 2, 1, 0x13, 1, 0x14, 0 };
    const compiled = try compileFloorMenu(allocator, &data, spec, 0, "lift_e00_ordinary", &.{}, &.{}, .{ .x = 192, .y = 128 }, &texts);
    const commands = compiled.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(usize, 19), commands.len);
    const branches = commands[6].object.get("targets").?.array.items;
    for (targets, 0..) |target, i| {
        const label = 7 + 3 * i;
        if (i != 0) try std.testing.expectEqual(@as(i64, @intCast(label)), branches[i - 1].integer);
        try std.testing.expectEqualStrings("label", commands[label].object.get("kind").?.string);
        try std.testing.expectEqualStrings(target.destination, commands[label + 1].object.get("destination").?.string);
    }
    try std.testing.expectError(error.InvalidText, normalizeMenuText(allocator, try decodeTextTokens(allocator, &data, 0), 2, false));
}

test "simple composition recognizes linear dialogue and services but rejects other effects" {
    const allocator = std.testing.allocator;
    const fixtures = .{
        .{ &[_]u8{ 0x17, 0, 0x12, 1, 46, 0x1C, 1, 4, 0, 2, 0x18, 0xFD }, @as(?SimpleInteraction, .dialogue) },
        .{ &[_]u8{ 0x11, 0, 2, 0x0A, 3, 0x43, 2, 0, 0xFD }, @as(?SimpleInteraction, .service) },
        .{ &[_]u8{ 0x0B, 0, 0x04, 0, 0, 2, 0x0C, 0x09, 1, 2, 0xFD }, @as(?SimpleInteraction, null) },
        .{ &[_]u8{ 0x11, 1, 2, 0x0A, 3, 0x43, 2, 0, 0xFD }, @as(?SimpleInteraction, null) },
        .{ &[_]u8{ 0x43, 0xFF, 3, 0xFD }, @as(?SimpleInteraction, null) },
    };
    inline for (fixtures) |fixture| {
        const graph = try region.fieldGraph(allocator, fixture[0], 0, 16);
        defer graph.deinit(allocator);
        try std.testing.expectEqual(fixture[1], simpleInteraction(graph));
    }
}

test "initializer resolves reserved actor slots and requires the full tick wrapper" {
    const allocator = std.testing.allocator;
    var data = [_]u8{
        8, 7, 1, 6, // A conditional constructor reserves slot zero.
        6, // The second constructor is always present.
        7,    1,    2,    6, // Initializer predicate.
        0x30, 7,    1,    1,
        10,   7,    1,    2,
        12,   0x31, 0xFD,
        7, 1, 2, 5, 6, // Interaction uses the same guard.
    };
    const entities = [_]region.Entity{
        .{ .id = 13, .flags = 3, .x_half = 1, .y_half = 1, .stream_offsets = .{ 0, null, null } },
        .{ .id = 14, .flags = 3, .x_half = 254, .y_half = 254, .stream_offsets = .{ 4, 20, null } },
        .{ .id = 0, .flags = 16, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 5, 9 } },
    };
    var init = (try sceneInitializer(allocator, &data, &.{}, &entities, entities[2], 30, 30)).?;
    defer init.effects.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 2), init.effects.items.len);
    try std.testing.expectEqual(@as(u8, 1), init.effects.items[0].actor_axis.entity);
    try std.testing.expectEqual(@as(u8, 12), init.effects.items[1].actor_axis.cell);
    try std.testing.expect(init.positioned.isSet(1));
    data[11] = 0;
    data[15] = 0;
    try std.testing.expect(try sceneInitializer(allocator, &data, &.{}, &entities, entities[2], 30, 30) == null);
    data[11] = 1;
    data[15] = 1;
    data[19] = 0x46;
    try std.testing.expect(try sceneInitializer(allocator, &data, &.{}, &entities, entities[2], 30, 30) == null);
}

test "guarded camera push reads signed MAIN profile and rejects unsupported actors" {
    const allocator = std.testing.allocator;
    const direction_offset = 0x80171B98 - items.main_base;
    const profile_offset = 0x801718D4 - items.main_base;
    const main = try allocator.alloc(u8, direction_offset + 16);
    defer allocator.free(main);
    @memset(main, 0);
    std.mem.writeInt(u32, main[direction_offset..][0..4], 1, .little);
    @memcpy(main[profile_offset..][0..5], &[_]u8{ 0xFE, 1, 2, 0xFF, 8 });
    var data = [_]u8{ 0x0B, 10, 20, 0x0C, 30, 35, 4, 1, 6, 0x11, 0x80, 0, 0x21, 0, 0, 0xFD };
    const entity: region.Entity = .{ .flags = 0, .id = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 9 } };
    try std.testing.expectEqual(CameraPush{ .transition = 1, .dx = -16, .dy = 8, .updates = 8, .repeats = 256 }, cameraPushSource(&data, main, entity).?);
    main[profile_offset + 2] = 1;
    try std.testing.expect(cameraPushSource(&data, main, entity) == null);
    main[profile_offset + 2] = 2;
    data[10] = 1;
    try std.testing.expect(cameraPushSource(&data, main, entity) == null);
}

test "same-room alignment admits only bounded ordinary terminal requests" {
    var instruction: region.FieldInstruction = .{
        .row = .{ .pc = 0, .op = 3, .operands = &.{ 1, 7, 9 }, .null_table = false, .unknown_layout = false },
        .end = 4,
        .successors = &.{},
    };
    const raw = [_]u8{ 3, 1, 7, 9, 0xFD };
    try std.testing.expect(terminalSelfAlign(&raw, instruction, false));
    try std.testing.expect(!terminalSelfAlign(&raw, instruction, true));
    try std.testing.expect(!terminalSelfAlign(raw[0..4], instruction, false));
    instruction.row.operands = &.{ 1, 254, 9 };
    try std.testing.expect(!terminalSelfAlign(&raw, instruction, false));
}

test "same-room reload requires a constructor-invalidating write reaching the warp" {
    const data = [_]u8{ 8, 6, 4, 6, 9, 6, 4, 3, 0, 8, 9, 0xFD };
    const allocator = std.testing.allocator;
    const graph = try region.fieldGraph(allocator, &data, 4, 8);
    defer graph.deinit(allocator);
    try std.testing.expect(constructorReload(&data, 0, graph, graph.instructions[1]));
    try std.testing.expect(!constructorReload(&data, 3, graph, graph.instructions[1]));
    var disconnected = graph.instructions[0];
    disconnected.successors = &.{};
    var nodes = [_]region.FieldInstruction{ disconnected, graph.instructions[1] };
    try std.testing.expect(!constructorReload(&data, 0, .{ .instructions = &nodes }, graph.instructions[1]));
}

test "staging pump distinguishes conditional parking from visible placement" {
    const allocator = std.testing.allocator;
    var data = [_]u8{
        8,    7, 1, 6,  6,   7, 1, 2,  6,
        0x30, 7, 0, 1,  254, 7, 0, 2,  254,
        7,    1, 1, 10, 7,   1, 2, 12, 0x31,
        0xFD,
    };
    const entities = [_]region.Entity{
        .{ .id = 13, .flags = 3, .x_half = 1, .y_half = 1, .stream_offsets = .{ 0, null, null } },
        .{ .id = 14, .flags = 3, .x_half = 254, .y_half = 254, .stream_offsets = .{ 4, null, null } },
        .{ .id = 0, .flags = 16, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 5, 9 } },
    };
    var init = (try sceneInitializer(allocator, &data, &.{}, &entities, entities[2], 30, 30)).?;
    defer init.effects.deinit(allocator);
    try std.testing.expect(init.effects.items[0].actor_axis.if_constructed);
    try std.testing.expect(!init.effects.items[2].actor_axis.if_constructed);
    try std.testing.expect(!init.positioned.isSet(0) and init.positioned.isSet(1));
    data[18..20].* = .{ 0x31, 0xFD };
    try std.testing.expect(try sceneInitializer(allocator, &data, &.{}, &entities, entities[2], 30, 30) == null);
}

test "staging pump preserves separate facing and speed edits and stops at the first yield" {
    const allocator = std.testing.allocator;
    const directions = 0x80171B98 - items.main_base;
    const main = try allocator.alloc(u8, directions + 16);
    defer allocator.free(main);
    @memset(main, 0);
    std.mem.writeInt(u32, main[directions..][0..4], 1, .little);
    var data = [_]u8{
        6,    0x30, 0x3A, 0,    7, 0, 1, 10, 7, 0, 2,    12,
        0x26, 2,    3,    0x11, 0, 0, 7, 0,  0, 0, 0x31, 9,
        26,   1,    0xFD,
    };
    const entities = [_]region.Entity{
        .{ .id = 13, .flags = 3, .x_half = 254, .y_half = 254, .stream_offsets = .{ 0, null, null } },
        .{ .id = 0, .flags = 16, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 1 } },
    };
    var init = (try sceneInitializer(allocator, &data, main, &entities, entities[1], 30, 30)).?;
    defer init.effects.deinit(allocator);
    try std.testing.expect(init.positioned.isSet(0));
    try std.testing.expectEqual(@as(usize, 7), init.effects.items.len);
    try std.testing.expectEqual(@as(u8, 0), init.effects.items[0].actor_park);
    try std.testing.expectEqual(@as(u8, 1), init.effects.items[5].actor_facing.transition);
    try std.testing.expectEqual(@as(u8, 0), init.effects.items[6].actor_motion.increment);
    data[21] = 1;
    try std.testing.expect(try sceneInitializer(allocator, &data, main, &entities, entities[1], 30, 30) == null);
}

test "source-only staging reply must use its own reserved descriptor" {
    var source = [_]u8{ 6, 0x0B, 0, 0x12, 0, 42, 0x1C, 0, 0, 1, 2, 0x0C, 0xFD };
    var actors = [_]region.Entity{
        .{ .id = 42, .flags = 3, .x_half = 254, .y_half = 254, .stream_offsets = .{ 0, null, 1 } },
    };
    try std.testing.expect(sourceOnlyStagedReply(&source, &actors, 0));
    source[2] = 1;
    try std.testing.expect(!sourceOnlyStagedReply(&source, &actors, 0));
    source[2] = 0;
    source[12] = 0x46;
    try std.testing.expect(!sourceOnlyStagedReply(&source, &actors, 0));
    source[12] = 0xFD;
    actors[0].x_half = 10;
    try std.testing.expect(!sourceOnlyStagedReply(&source, &actors, 0));
}

test "town rehearsal binds the setup to the guarded story write" {
    var source = [_]u8{ 7, 193, 1, 8, 193, 2, 6, 9, 193, 2, 0x4C, 2, 0, 0x0B, 0 };
    const entity: region.Entity = .{ .flags = 3, .id = 2, .x_half = 11, .y_half = 22, .stream_offsets = .{ 0, 0, 7 } };
    try std.testing.expect(townRehearsal(&source, entity));
    source[9] = 4;
    try std.testing.expect(!townRehearsal(&source, entity));
    source[9] = 2;
    source[12] = 1;
    try std.testing.expect(!townRehearsal(&source, entity));
}

test "random recruit reply pins the source selection and terminal talk framing" {
    const entity: region.Entity = .{ .flags = 7, .id = 62, .x_half = 10, .y_half = 10, .stream_offsets = .{ null, 0, 6 } };
    var bytes = [_]u8{ 0x10, 60, 0x15, 2, 5, 6, 0x0B, 4, 0x12, 0, 62, 0x1C, 0, 0, 0x71, 2, 0x0C, 0xFD };
    try std.testing.expect(randomRecruitReply(&bytes, entity));
    bytes[3] = 1;
    try std.testing.expect(!randomRecruitReply(&bytes, entity));
    bytes[3] = 2;
    bytes[17] = 0x46;
    try std.testing.expect(!randomRecruitReply(&bytes, entity));
}

test "companion cross exit requires a plain coordinate trigger and terminal warp" {
    var data = [_]u8{ 0x0B, 30, 32, 0x0C, 19, 20, 6, 0x42, 0x14, 3, 0xFC, 5, 0, 39, 10, 0xFD };
    var entity: region.Entity = .{ .flags = 0, .id = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 7 } };
    const exit = prefixedCrossExit(&data, &.{}, entity).?;
    try std.testing.expectEqual(DirectWarp{ .point = 5, .room = 0, .x = 39, .y = 10 }, exit.warp);
    try std.testing.expectEqual(@as(?[2]u8, null), exit.flag);
    entity.flags = 2;
    try std.testing.expect(prefixedCrossExit(&data, &.{}, entity) == null);
    entity.flags = 0;
    data[15] = 0x46;
    try std.testing.expect(prefixedCrossExit(&data, &.{}, entity) == null);
}

test "terminal travel distinguishes entry return, retained region and explicit point" {
    const guard = [_]u8{ 0x0B, 1, 4, 0x0C, 5, 6, 6 };
    const entity: region.Entity = .{ .flags = 0, .id = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, guard.len } };
    const back = terminalWorldExit(&(guard ++ [_]u8{ 3, 0xFF, 0xFD }), &.{}, entity).?;
    try std.testing.expect(back.retained == null and back.flag_count == 0);
    const retained = terminalWorldExit(&(guard ++ [_]u8{ 9, 39, 64, 3, 0xFE, 101, 51, 0xFD }), &.{}, entity).?;
    try std.testing.expectEqual(collision.Point{ .x = 101, .y = 51 }, retained.retained.?);
    try std.testing.expectEqualSlices(u8, &.{ 39, 64 }, &retained.flags[0]);
    try std.testing.expect(terminalWorldExit(&(guard ++ [_]u8{ 9, 39, 64, 3, 0xFE, 101, 51, 0x46 }), &.{}, entity) == null);
    const point = terminalPointExit(&(guard ++ [_]u8{ 0x11, 0x80, 0, 0x0E, 0x0A, 5, 3, 0xFA, 5, 4, 1, 19, 27, 0xFD }), &.{}, entity).?;
    try std.testing.expectEqual(@as(u8, 5), point.delay);
    try std.testing.expectEqualSlices(u8, &.{ 0xFA, 5, 4, 1, 19, 27 }, point.operands);
    try std.testing.expect(terminalPointExit(&(guard ++ [_]u8{ 3, 0xFA, 5, 4, 1, 254, 27, 0xFD }), &.{}, entity) == null);
}

test "discovery accepts only a coordinate event with one direct warp" {
    const entity = region.Entity{ .id = 0, .flags = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 7 } };
    const canonical = [_]u8{ 0x0B, 14, 16, 0x0C, 30, 30, 6, 3, 12, 23, 7, 0xFD };
    try std.testing.expectEqual(DirectWarp{ .room = 12, .x = 23, .y = 7 }, try directWarp(&canonical, &.{}, entity));
    try std.testing.expectError(error.UnsupportedScript, directWarp(canonical[0..11], &.{}, entity));
    var bytes = canonical;
    bytes[8] = 0xFA;
    try std.testing.expectError(error.UnsupportedScript, directWarp(&bytes, &.{}, entity));
    bytes = canonical;
    bytes[11] = 0x41;
    try std.testing.expectError(error.UnsupportedScript, directWarp(&bytes, &.{}, entity));
    bytes = canonical;
    bytes[4] = 31;
    try std.testing.expectError(error.UnsupportedPredicate, directWarp(&bytes, &.{}, entity));
    var classified = entity;
    classified.stream_offsets[0] = 0;
    try std.testing.expectError(error.NotPlainEvent, directWarp(&canonical, &.{}, classified));
}

test "cross-area discovery requires the full FC stream and an unambiguous loader slot" {
    const entity = region.Entity{ .id = 0, .flags = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 7 } };
    const data = [_]u8{ 0x0B, 14, 16, 0x0C, 30, 30, 6, 3, 0xFC, 1, 4, 23, 7, 0xFD };
    try std.testing.expectEqual(DirectWarp{ .point = 1, .room = 4, .x = 23, .y = 7 }, try directWarp(&data, &.{}, entity));
    try std.testing.expectError(error.UnsupportedScript, directWarp(data[0 .. data.len - 1], &.{}, entity));
    const source: catalog_reader.CatalogEntry = .{ .path = "source", .lba = 1, .size = 2048 };
    const target: catalog_reader.CatalogEntry = .{ .path = "target", .lba = 2, .size = 2048 };
    const other: catalog_reader.CatalogEntry = .{ .path = "other", .lba = 3, .size = 2048 };
    var dirs: world_points.Directories = @splat(.{ .field_sources = &.{} });
    dirs[0].field_sources = &.{ source, target };
    dirs[1].field_sources = &.{ source, target };
    try std.testing.expectEqual(target, crossAreaSource(dirs, "source", 1).?);
    dirs[1].field_sources = &.{ source, other };
    try std.testing.expect(crossAreaSource(dirs, "source", 1) == null);
    dirs[1].field_sources = &.{ source, null };
    try std.testing.expect(crossAreaSource(dirs, "source", 1) == null);
    try std.testing.expect(crossAreaSource(dirs, "source", 2) == null);
}

test "cross-area lowering jumps past the fallback to the handoff" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const compiled = try compileCrossExit(arena.allocator(), .{
        .destination = "target_room_4",
        .warp = .{ .room = 4, .point = 1, .x = 23, .y = 7 },
        .alignment = .{ .x = 112, .y = 232 },
    }, 0, "test_exit", &.{}, &.{});
    const commands = compiled.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(usize, 4), commands.len);
    try std.testing.expectEqual(@as(i64, 3), commands[0].object.get("target").?.integer);
    try std.testing.expectEqualStrings("end_stream", commands[2].object.get("kind").?.string);
    const target = commands[3].object;
    try std.testing.expectEqualStrings("target_room_4", target.get("destination").?.string);
    try std.testing.expectEqual(@as(i64, 184), target.get("x").?.integer);
    try std.testing.expectEqual(@as(i64, 56), target.get("y").?.integer);
    try std.testing.expectEqual(@as(i64, 1), target.get("world_point").?.integer);
}

test "discovery accepts one-axis ranges, story guards, and valid directional selectors" {
    try std.testing.expect(isDirectWarpPredicate(&.{ 0x0B, 2, 4, 6 }));
    try std.testing.expect(isDirectWarpPredicate(&.{ 0x0C, 30, 30, 4, 2, 6 }));
    try std.testing.expect(isDirectWarpPredicate(&.{ 0x0B, 2, 4, 0x0C, 30, 30, 4, 3, 6 }));
    try std.testing.expect(isDirectWarpPredicate(&.{ 0x0B, 2, 4, 7, 22, 16, 8, 24, 4, 6 }));
    try std.testing.expect(!isDirectWarpPredicate(&.{ 0x0B, 2, 4, 8, 22, 0, 6 }));
    try std.testing.expect(!isDirectWarpPredicate(&.{ 0x0B, 2, 4, 8, 22 }));
    try std.testing.expect(!isDirectWarpPredicate(&.{ 0x0B, 2, 4, 4, 4, 6 }));
    try std.testing.expect(!isDirectWarpPredicate(&.{ 0x0B, 2, 4, 4, 3 }));
    try std.testing.expect(!isDirectWarpPredicate(&.{ 4, 3, 6 }));
    try std.testing.expect(!isDirectWarpPredicate(&.{ 0x0B, 2, 4, 5, 6 }));
    try std.testing.expect(isDirectWarpPredicate(&.{ 7, 13, 16, 1, 21, 25, 2, 6, 8, 6 }));
    try std.testing.expect(!isDirectWarpPredicate(&.{ 1, 21, 22, 6 }));
    try std.testing.expect(!isDirectWarpPredicate(&.{ 1, 21, 25, 0x0B, 22, 24, 6 }));
}

test "local warp discovery keeps the bounded timer and rejects unreviewed preludes" {
    const entity = region.Entity{ .id = 0, .flags = 8, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 4 } };
    const data = [_]u8{ 1, 21, 25, 6, 0x11, 0x80, 0, 0x0E, 0x0A, 2, 3, 4, 23, 7, 0xFD };
    try std.testing.expectEqual(DirectWarp{ .room = 4, .x = 23, .y = 7, .local_prefix = 6, .delay_ticks = 2 }, try directWarp(&data, &.{}, entity));
    var different = data;
    different[9] = 3;
    try std.testing.expectError(error.UnsupportedScript, directWarp(&different, &.{}, entity));
    try std.testing.expect(localWarpPrefix(&.{ 0x41, 0xFF, 3 }, &.{}) == null);
    try std.testing.expect(localWarpPrefix(&.{ 0x41, 0x75, 3 }, &.{}) == null);
}

test "inert story props retain only the exact empty stream" {
    const entity = region.Entity{ .id = 0, .flags = 2, .x_half = 8, .y_half = 9, .stream_offsets = .{ null, 0, 5 } };
    try std.testing.expect(discoveredInertProp(&.{ 8, 230, 2, 5, 6, 0xFD }, entity));
    try std.testing.expect(!discoveredInertProp(&.{ 8, 230, 2, 5, 6, 0x41 }, entity));
    try std.testing.expect(!discoveredInertProp(&.{ 8, 230, 2, 5, 6 }, entity));
}

test "discovery distinguishes resident actors, dialogue, and dialogue services" {
    const data = [_]u8{
        6,    5, 6,    0xFD,
        0x0B, 2, 4,    0,
        7,    2, 0x0C, 0xFD,
        0x0B, 0, 4,    0,
        7,    2, 0x0C, 0x46,
        0x43, 2, 3,    0xFD,
    };
    var entity = region.Entity{ .id = 125, .flags = 3, .x_half = 1, .y_half = 1, .stream_offsets = .{ 0, 1, 3 } };
    try std.testing.expectEqual(DiscoveredInteraction.resident, discoveredInteraction(&data, entity, false).?);
    entity.stream_offsets[2] = 4;
    try std.testing.expectEqual(DiscoveredInteraction.dialogue, discoveredInteraction(&data, entity, false).?);
    entity = .{ .id = 0, .flags = 2, .x_half = 1, .y_half = 1, .stream_offsets = .{ null, 1, 12 } };
    try std.testing.expectEqual(DiscoveredInteraction.service_dialogue, discoveredInteraction(&data, entity, false).?);
    var unsupported = data;
    unsupported[21] = 7;
    try std.testing.expect(discoveredInteraction(&unsupported, entity, false) == null);
    try std.testing.expect(discoveredInteraction(data[0..23], entity, false) == null);
}

test "chest discovery pins the story guard and both switch arms" {
    const entity = region.Entity{ .id = 0, .flags = 0x20, .x_half = 8, .y_half = 9, .stream_offsets = .{ 0, 4, 9 } };
    const predicates = [_]u8{ 8, 185, 4, 6, 8, 185, 4, 5, 6 };
    const action = [_]u8{ 9, 185, 4, 0x41, 0x74, 0x49, 25 } ++ chest_reward_tail;
    const raw = predicates ++ action;
    try std.testing.expectEqual(Chest{ .item = 25, .flag = .{ 185, 4 } }, discoveredChest(&raw, entity).?);
    const without_write = predicates ++ action[3..].*;
    try std.testing.expectEqual(Chest{ .item = 25, .flag = null }, discoveredChest(&without_write, entity).?);
    var wrong = raw;
    wrong[11] = 8;
    try std.testing.expect(discoveredChest(&wrong, entity) == null);
    wrong = raw;
    wrong[wrong.len - 2] = 0xFB;
    try std.testing.expect(discoveredChest(&wrong, entity) == null);
    try std.testing.expect(discoveredChest(raw[0 .. raw.len - 1], entity) == null);
}

test "chest lowering retains both outcomes and interns shared acquisition text" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const body = try allocator.alloc(u8, 0x80171C24 - items.main_base);
    @memset(body, 0);
    const entity = region.Entity{ .id = 0, .flags = 0x20, .x_half = 8, .y_half = 9, .stream_offsets = .{ null, null, null } };
    const record: u32 = 0x801686CC;
    const target = record - items.main_base;
    const table = 0x80167658 - items.main_base;
    const strings = 0x80171C1C - items.main_base;
    std.mem.writeInt(u32, body[table + 4 ..][0..4], record, .little);
    std.mem.writeInt(u32, body[strings..][0..4], record + 0x40, .little);
    std.mem.writeInt(u32, body[strings + 4 ..][0..4], record + 0x50, .little);
    body[target] = 0x2B;
    body[target + 0x40] = 0x11;
    body[target + 0x50] = 0x12;
    var texts = array(allocator);
    var bindings = ItemBindings.init(allocator);
    try bindings.put(1, "test_item");
    const chest: Chest = .{ .item = 1, .flag = .{ 185, 4 } };
    const compiled = try compileChest(allocator, body, chest, &bindings, "test", 0, entity, "test_e00_interaction", &.{}, &texts);
    const commands = compiled.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(usize, 26), commands.len);
    try std.testing.expectEqual(@as(i64, 10), commands[0].object.get("failure_target").?.integer);
    try std.testing.expectEqual(@as(i64, 24), commands[9].object.get("target").?.integer);
    for ([_]usize{ 10, 24 }) |label| try std.testing.expectEqualStrings("label", commands[label].object.get("kind").?.string);
    try std.testing.expectEqualStrings("test_txt_0", commands[3].object.get("text").?.string);
    try std.testing.expectEqualStrings("test_txt_0", commands[13].object.get("text").?.string);
    try std.testing.expectEqualStrings("test_txt_1", commands[19].object.get("text").?.string);
    try std.testing.expectEqualStrings("hero", compiled.anchors[0].object.get("actor").?.string);
    try std.testing.expectEqual(@as(i64, 64), compiled.anchors[2].object.get("point").?.object.get("x").?.integer);
    _ = try compileChest(allocator, body, chest, &bindings, "test", 1, entity, "test_e01_interaction", &.{}, &texts);
    try std.testing.expectEqual(@as(usize, 2), texts.items.len);
    try std.testing.expectEqual(@as(usize, 2), texts.items[0].object.get("tokens").?.array.items.len);
    std.mem.writeInt(u16, body[target + 0x1C ..][0..2], 0x1000, .little);
    const antique = try acquisitionTokens(allocator, body, 1);
    try std.testing.expectEqual(@as(usize, 1), antique.array.items.len);
    try std.testing.expectEqualStrings("b", antique.array.items[0].object.get("text").?.string);
}

test "speaker names use source dialogue character IDs" {
    try std.testing.expectEqualStrings("Valeria", speakerName(36).?);
    try std.testing.expectEqualStrings("Soldier", speakerName(124).?);
    try std.testing.expect(speakerName(8) == null);
}

test "speaker prefix tokens preserve name characters" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const tokens = try speakerTokens(arena.allocator(), "Valeria");
    try std.testing.expectEqual(@as(usize, 7), tokens.array.items.len);
    try std.testing.expectEqualStrings("V", tokens.array.items[0].object.get("text").?.string);
    try std.testing.expectEqualStrings("a", tokens.array.items[6].object.get("text").?.string);
}

test "story interaction lowers source bit set and stream end" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const data = [_]u8{ 0x09, 194, 4, 0xFD };
    const entity = region.Entity{ .id = 0, .flags = 2, .x_half = 20, .y_half = 9, .stream_offsets = .{ null, null, 0 } };
    const empty: []const Term = &.{};
    const compiled = try compileStoryProgram(arena.allocator(), &data, 5, entity, "ve3_room_1_e05_interaction", empty, &.{}, "interaction", false);
    const commands = compiled.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(usize, 2), commands.len);
    try std.testing.expectEqualStrings("story_or", commands[0].object.get("kind").?.string);
    const flag = commands[0].object.get("flag").?.object;
    try std.testing.expectEqualStrings("scenario_0194", flag.get("id").?.string);
    try std.testing.expectEqual(@as(i64, 4), flag.get("mask").?.integer);
    try std.testing.expectEqualStrings("end_stream", commands[1].object.get("kind").?.string);
}

test "ordinary story program lowers area request and bit clear" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const data = [_]u8{ 0x41, 0x21, 0x29, 45, 8, 0xFD };
    const entity = region.Entity{ .id = 100, .flags = 3, .x_half = 29, .y_half = 23, .stream_offsets = .{ null, null, 0 } };
    const empty: []const Term = &.{};
    const compiled = try compileStoryProgram(arena.allocator(), &data, 5, entity, "vb5c1_room_1_e05_ordinary", empty, &.{}, "none", true);
    const commands = compiled.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(usize, 2), commands.len);
    try std.testing.expectEqualStrings("story_andnot", commands[0].object.get("kind").?.string);
    const flag = commands[0].object.get("flag").?.object;
    try std.testing.expectEqualStrings("scenario_0045", flag.get("id").?.string);
    try std.testing.expectEqual(@as(i64, 8), flag.get("mask").?.integer);
    try std.testing.expectEqualStrings("none", compiled.program.object.get("trigger").?.string);
}

test "local warp validates destination and emits terminal transition" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const data = [_]u8{ 0x03, 8, 67, 61, 0xFD };
    const cells = try arena.allocator().alloc(u8, 112 * 64);
    @memset(cells, 1);
    const grid = collision.Grid{ .width = 112, .height = 64, .cells = cells };
    const spec = RoomSpec{ .file = "DATA/08_AREA.E/VE2.BIN", .number = 11, .id = "ve2_room_11", .kind = .transition_conversation, .transition_room = 8, .transition_destination = "ve2_room_8" };
    const entity = region.Entity{ .id = 0, .flags = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, null, 0 } };
    const empty: []const Term = &.{};
    const compiled = try compileRoomTransition(arena.allocator(), &data, spec, 1, entity, "ve2_room_11_e01_ordinary", empty, &.{}, grid);
    const commands = compiled.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(usize, 1), commands.len);
    try std.testing.expectEqualStrings("room_transition", commands[0].object.get("kind").?.string);
    try std.testing.expectEqualStrings("ve2_room_8", commands[0].object.get("destination").?.string);
    try std.testing.expectEqual(@as(i64, 536), commands[0].object.get("x").?.integer);
    try std.testing.expectEqual(@as(i64, 488), commands[0].object.get("y").?.integer);
}

test "money conversation lowers generated reward text and command order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const data = [_]u8{ 0x09, 0xAA, 0x10, 0x41, 0x74, 0x4C, 3, 0, 10, 0, 0x02, 0x0C, 0x46, 0xFD };
    const spec = RoomSpec{ .file = "DATA/01_AREA.A/VA7.BIN", .number = 4, .id = "va7_room_4", .kind = .money_conversation, .qualified_entity = 1 };
    const entity = region.Entity{ .id = 0, .flags = 0x20, .x_half = 21, .y_half = 16, .stream_offsets = .{ null, null, 0 } };
    const empty: []const Term = &.{};
    const compiled = try compileMoneyConversation(arena.allocator(), &data, spec, 1, entity, "va7_room_4_e01_interaction", empty, &.{}, 0);
    const commands = compiled.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(usize, 10), commands.len);
    try std.testing.expectEqualStrings("story_or", commands[0].object.get("kind").?.string);
    try std.testing.expectEqualStrings("money_edit", commands[1].object.get("kind").?.string);
    try std.testing.expectEqual(@as(i64, 3), commands[1].object.get("parameter").?.integer);
    try std.testing.expectEqual(@as(i64, 1000), commands[1].object.get("amount").?.integer);
    try std.testing.expectEqualStrings("open_box", commands[2].object.get("kind").?.string);
    try std.testing.expectEqualStrings("wait_event_flags_low2", commands[8].object.get("kind").?.string);
    const anchor = compiled.anchors[0].object;
    try std.testing.expectEqual(@as(i64, 2), anchor.get("command").?.integer);
    const text_obj = compiled.text_value.?.object;
    try std.testing.expectEqualStrings("va7_room_4_txt_0", text_obj.get("id").?.string);
    try std.testing.expectEqual(@as(usize, 19), text_obj.get("tokens").?.array.items.len);
}

test "interaction props and inherited actor reservations are not characters" {
    const character = region.Entity{ .id = 132, .flags = 0x7, .x_half = 14, .y_half = 15, .stream_offsets = .{ 0, null, null } };
    const prop = region.Entity{ .id = 255, .flags = 0x2, .x_half = 17, .y_half = 10, .stream_offsets = .{ null, null, null } };
    const inherited = region.Entity{ .id = 100, .flags = 0x1, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, null, null } };
    try std.testing.expect(isCharacterRecord(character, true));
    try std.testing.expect(!isCharacterRecord(prop, true));
    try std.testing.expect(!isCharacterRecord(inherited, true));
}

test "local warp pins omitted Hero descriptor before transition" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const data = [_]u8{ 0x11, 0x80, 2, 0x03, 8, 67, 61, 0xFD };
    const cells = try arena.allocator().alloc(u8, 112 * 64);
    @memset(cells, 1);
    const grid = collision.Grid{ .width = 112, .height = 64, .cells = cells };
    const spec = RoomSpec{ .file = "DATA/08_AREA.E/VE2.BIN", .number = 11, .id = "ve2_room_11", .kind = .transition, .transition_room = 8, .transition_destination = "ve2_room_8" };
    const entity = region.Entity{ .id = 0, .flags = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, null, 0 } };
    const empty: []const Term = &.{};
    const compiled = try compileRoomTransition(arena.allocator(), &data, spec, 1, entity, "ve2_room_11_e01_ordinary", empty, &.{}, grid);
    const commands = compiled.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(usize, 1), commands.len);
    try std.testing.expectEqualStrings("room_transition", commands[0].object.get("kind").?.string);
    try std.testing.expectEqual(@as(i64, 536), commands[0].object.get("x").?.integer);
    try std.testing.expectEqual(@as(i64, 488), commands[0].object.get("y").?.integer);
}

test "service admission honors explicit entity without changing broad rooms" {
    const broad = RoomSpec{ .file = "DATA/07_AREA.D/VD2.BIN", .number = 3, .id = "vd2_room_3", .kind = .service };
    const scoped = RoomSpec{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 4, .id = "vc2_room_4", .kind = .service, .qualified_entity = 2 };
    try std.testing.expect(qualifiesEntity(broad, 0, true));
    try std.testing.expect(qualifiesEntity(broad, 1, true));
    try std.testing.expect(!qualifiesEntity(broad, 0, false));
    try std.testing.expect(!qualifiesEntity(scoped, 0, true));
    try std.testing.expect(!qualifiesEntity(scoped, 1, true));
    try std.testing.expect(qualifiesEntity(scoped, 2, true));
    try std.testing.expect(!qualifiesEntity(scoped, 2, false));
}

test "transition conversation lowers dialogue service before local exit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var data: [160]u8 = @splat(0);
    std.mem.writeInt(u32, data[28..32], overlay_base + 40, .little);
    std.mem.writeInt(u32, data[40..44], overlay_base + 64, .little);
    data[64] = 'A';
    const stream = [_]u8{ 0x04, 0, 0, 0x46, 0x43, 0x04, 0x05, 0xFD };
    @memcpy(data[80..][0..stream.len], &stream);
    const spec = RoomSpec{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 6, .id = "va3_room_6", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "va3_room_0" };
    const record = region.RoomRecord{ .record_off = 16, .section = 0, .entity_off = null, .entity_count = 0 };
    const entity = region.Entity{ .id = 0, .flags = 0x2, .x_half = 23, .y_half = 19, .stream_offsets = .{ null, null, 80 } };
    const empty: []const Term = &.{};
    var bindings = ItemBindings.init(allocator);
    defer bindings.deinit();
    var portraits: std.json.ObjectMap = .empty;
    defer portraits.deinit(allocator);
    const compiled = try compileConversation(allocator, &data, record, spec, 2, entity, "va3_room_6_e02_interaction", empty, &.{}, "interaction", null, true, 48, 32, &bindings, portraits, 0);
    const commands = compiled.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(usize, 9), commands.len);
    try std.testing.expectEqualStrings("open_box", commands[0].object.get("kind").?.string);
    try std.testing.expectEqualStrings("wait_event_flags_low2", commands[6].object.get("kind").?.string);
    try std.testing.expectEqualStrings("service", commands[7].object.get("kind").?.string);
    try std.testing.expectEqual(@as(i64, 4), commands[7].object.get("selector").?.integer);
    try std.testing.expectEqual(@as(i64, 5), commands[7].object.get("index").?.integer);
    try std.testing.expectEqualStrings("end_stream", commands[8].object.get("kind").?.string);
    try std.testing.expectEqualStrings("va3_room_6_txt_0", compiled.text_value.?.object.get("id").?.string);
    const anchor = compiled.anchors[0].object;
    try std.testing.expectEqual(@as(i64, 0), anchor.get("command").?.integer);
    try std.testing.expectEqual(@as(i64, 184), anchor.get("point").?.object.get("x").?.integer);
    try std.testing.expectEqual(@as(i64, 152), anchor.get("point").?.object.get("y").?.integer);
}

test "transition conversation pins source box 1 layout 0 omission" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var data: [160]u8 = @splat(0);
    std.mem.writeInt(u32, data[28..32], overlay_base + 40, .little);
    std.mem.writeInt(u32, data[40..44], overlay_base + 64, .little);
    data[64] = 'A';
    const stream = [_]u8{ 0x17, 0, 0x04, 0, 0, 0x46, 0x43, 0x04, 0x05, 0xFD };
    @memcpy(data[80..][0..stream.len], &stream);
    const spec = RoomSpec{ .file = "DATA/02_AREA.B/VB1.BIN", .number = 2, .id = "vb1_room_2", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb1_room_0" };
    const record = region.RoomRecord{ .record_off = 16, .section = 0, .entity_off = null, .entity_count = 0 };
    const entity = region.Entity{ .id = 0, .flags = 0x2, .x_half = 16, .y_half = 15, .stream_offsets = .{ null, null, 80 } };
    const empty: []const Term = &.{};
    var bindings = ItemBindings.init(allocator);
    defer bindings.deinit();
    var portraits: std.json.ObjectMap = .empty;
    defer portraits.deinit(allocator);
    const compiled = try compileConversation(allocator, &data, record, spec, 2, entity, "vb1_room_2_e02_interaction", empty, &.{}, "interaction", null, true, 48, 32, &bindings, portraits, 0);
    const commands = compiled.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(usize, 9), commands.len);
    try std.testing.expectEqualStrings("open_box", commands[0].object.get("kind").?.string);
    try std.testing.expectEqualStrings("service", commands[7].object.get("kind").?.string);
    data[81] = 1;
    try std.testing.expectError(error.UnsupportedScript, compileConversation(allocator, &data, record, spec, 2, entity, "vb1_room_2_e02_interaction", empty, &.{}, "interaction", null, true, 48, 32, &bindings, portraits, 0));
}

test "six-room armor and rune service batch specs remain pinned" {
    const expected = [_]struct {
        id: []const u8,
        file: []const u8,
        number: u8,
        transition_room: u8,
        destination: []const u8,
    }{
        .{ .id = "vb2_room_4", .file = "DATA/02_AREA.B/VB2.BIN", .number = 4, .transition_room = 0, .destination = "vb2_room_0" },
        .{ .id = "vb2_room_7", .file = "DATA/02_AREA.B/VB2.BIN", .number = 7, .transition_room = 0, .destination = "vb2_room_0" },
        .{ .id = "vb3_room_3", .file = "DATA/02_AREA.B/VB3.BIN", .number = 3, .transition_room = 0, .destination = "vb3_room_0" },
        .{ .id = "vb3_room_4", .file = "DATA/02_AREA.B/VB3.BIN", .number = 4, .transition_room = 0, .destination = "vb3_room_0" },
        .{ .id = "vc4_room_7", .file = "DATA/06_AREA.C/VC4.BIN", .number = 7, .transition_room = 1, .destination = "vc4_room_1" },
        .{ .id = "vz3_room_4", .file = "DATA/15_AREA.Z/VZ3.BIN", .number = 4, .transition_room = 0, .destination = "vz3_room_0" },
    };
    for (expected) |wanted| {
        var matched = false;
        for (room_specs) |spec| {
            if (!std.mem.eql(u8, spec.id, wanted.id)) continue;
            matched = true;
            try std.testing.expect(spec.kind == .transition_conversation);
            try std.testing.expectEqualStrings(wanted.file, spec.file);
            try std.testing.expectEqual(wanted.number, spec.number);
            try std.testing.expectEqual(@as(u8, 2), spec.service_entity);
            try std.testing.expectEqual(wanted.transition_room, spec.transition_room);
            try std.testing.expectEqualStrings(wanted.destination, spec.transition_destination);
            try std.testing.expectEqual(@as(usize, 2), spec.qualified_entities.len);
            try std.testing.expectEqual(@as(u8, 0), spec.qualified_entities[0]);
            try std.testing.expectEqual(@as(u8, 2), spec.qualified_entities[1]);
        }
        try std.testing.expect(matched);
    }
}

test "six-room hybrid service batch specs remain pinned" {
    const expected = [_]struct {
        id: []const u8,
        file: []const u8,
        number: u8,
        kind: @FieldType(RoomSpec, "kind"),
        qualified_entity: u8,
        service_entity: u8,
        transition_room: u8,
        transition_destination: []const u8,
    }{
        .{ .id = "va3_room_7", .file = "DATA/01_AREA.A/VA3.BIN", .number = 7, .kind = .transition_conversation, .qualified_entity = 255, .service_entity = 2, .transition_room = 0, .transition_destination = "va3_room_0" },
        .{ .id = "vb1_room_2", .file = "DATA/02_AREA.B/VB1.BIN", .number = 2, .kind = .transition_conversation, .qualified_entity = 255, .service_entity = 2, .transition_room = 0, .transition_destination = "vb1_room_0" },
        .{ .id = "vb2_room_1", .file = "DATA/02_AREA.B/VB2.BIN", .number = 1, .kind = .transition_conversation, .qualified_entity = 255, .service_entity = 2, .transition_room = 0, .transition_destination = "vb2_room_0" },
        .{ .id = "vc4_room_5", .file = "DATA/06_AREA.C/VC4.BIN", .number = 5, .kind = .transition_conversation, .qualified_entity = 255, .service_entity = 2, .transition_room = 1, .transition_destination = "vc4_room_1" },
        .{ .id = "vc4_room_6", .file = "DATA/06_AREA.C/VC4.BIN", .number = 6, .kind = .transition_conversation, .qualified_entity = 255, .service_entity = 2, .transition_room = 1, .transition_destination = "vc4_room_1" },
        .{ .id = "vac_room_8", .file = "DATA/15_AREA.Z/VAC.BIN", .number = 8, .kind = .conversation_transition, .qualified_entity = 255, .service_entity = 2, .transition_room = 0, .transition_destination = "vac_room_0" },
    };
    for (expected) |wanted| {
        var matched = false;
        for (room_specs) |spec| {
            if (!std.mem.eql(u8, spec.id, wanted.id)) continue;
            matched = true;
            try std.testing.expect(spec.kind == wanted.kind);
            try std.testing.expectEqualStrings(wanted.file, spec.file);
            try std.testing.expectEqual(wanted.number, spec.number);
            try std.testing.expectEqual(wanted.qualified_entity, spec.qualified_entity);
            try std.testing.expectEqual(wanted.service_entity, spec.service_entity);
            try std.testing.expectEqual(wanted.transition_room, spec.transition_room);
            try std.testing.expectEqualStrings(wanted.transition_destination, spec.transition_destination);
        }
        try std.testing.expect(matched);
    }
}

test "six-room transition and service batch specs remain pinned" {
    const expected = [_]struct {
        id: []const u8,
        file: []const u8,
        number: u8,
        kind: @FieldType(RoomSpec, "kind"),
        qualified_entity: u8,
        service_entity: u8,
        transition_room: u8,
        transition_destination: []const u8,
    }{
        .{ .id = "va1_room_13", .file = "DATA/01_AREA.A/VA1.BIN", .number = 13, .kind = .transition, .qualified_entity = 0, .service_entity = 255, .transition_room = 0, .transition_destination = "va1_room_0" },
        .{ .id = "vc2_room_7", .file = "DATA/06_AREA.C/VC2.BIN", .number = 7, .kind = .transition, .qualified_entity = 0, .service_entity = 255, .transition_room = 6, .transition_destination = "vc2_room_6" },
        .{ .id = "vac_room_13", .file = "DATA/15_AREA.Z/VAC.BIN", .number = 13, .kind = .transition, .qualified_entity = 0, .service_entity = 255, .transition_room = 0, .transition_destination = "vac_room_0" },
        .{ .id = "vz3_room_8", .file = "DATA/15_AREA.Z/VZ3.BIN", .number = 8, .kind = .transition, .qualified_entity = 0, .service_entity = 255, .transition_room = 0, .transition_destination = "vz3_room_0" },
        .{ .id = "va1_room_8", .file = "DATA/01_AREA.A/VA1.BIN", .number = 8, .kind = .conversation_transition, .qualified_entity = 255, .service_entity = 2, .transition_room = 0, .transition_destination = "va1_room_0" },
        .{ .id = "va3_room_6", .file = "DATA/01_AREA.A/VA3.BIN", .number = 6, .kind = .transition_conversation, .qualified_entity = 255, .service_entity = 2, .transition_room = 0, .transition_destination = "va3_room_0" },
    };
    for (expected) |wanted| {
        var matched = false;
        for (room_specs) |spec| {
            if (!std.mem.eql(u8, spec.id, wanted.id)) continue;
            matched = true;
            try std.testing.expect(spec.kind == wanted.kind);
            try std.testing.expectEqualStrings(wanted.file, spec.file);
            try std.testing.expectEqual(wanted.number, spec.number);
            try std.testing.expectEqual(wanted.qualified_entity, spec.qualified_entity);
            try std.testing.expectEqual(wanted.service_entity, spec.service_entity);
            try std.testing.expectEqual(wanted.transition_room, spec.transition_room);
            try std.testing.expectEqualStrings(wanted.transition_destination, spec.transition_destination);
        }
        try std.testing.expect(matched);
    }
}

test "six-room service and conversation batch specs remain pinned" {
    const expected = [_]struct {
        id: []const u8,
        file: []const u8,
        number: u8,
        kind: @FieldType(RoomSpec, "kind"),
        qualified_entity: u8,
        service_entity: u8,
        transition_room: u8,
        transition_destination: []const u8,
    }{
        .{ .id = "va1_room_11", .file = "DATA/01_AREA.A/VA1.BIN", .number = 11, .kind = .conversation_transition, .qualified_entity = 255, .service_entity = 2, .transition_room = 0, .transition_destination = "va1_room_0" },
        .{ .id = "vac_room_11", .file = "DATA/15_AREA.Z/VAC.BIN", .number = 11, .kind = .conversation_transition, .qualified_entity = 255, .service_entity = 2, .transition_room = 0, .transition_destination = "vac_room_0" },
        .{ .id = "vc2_room_4", .file = "DATA/06_AREA.C/VC2.BIN", .number = 4, .kind = .service, .qualified_entity = 2, .service_entity = 255, .transition_room = 255, .transition_destination = "" },
        .{ .id = "vb5ag_room_1", .file = "DATA/02_AREA.B/VB5AG.BIN", .number = 1, .kind = .conversation, .qualified_entity = 255, .service_entity = 255, .transition_room = 255, .transition_destination = "" },
        .{ .id = "va3_room_5", .file = "DATA/01_AREA.A/VA3.BIN", .number = 5, .kind = .conversation_service, .qualified_entity = 2, .service_entity = 255, .transition_room = 255, .transition_destination = "" },
        .{ .id = "vg1_room_4", .file = "DATA/10_AREA.G/VG1.BIN", .number = 4, .kind = .conversation_transition, .qualified_entity = 255, .service_entity = 1, .transition_room = 0, .transition_destination = "vg1_room_0" },
    };
    for (expected) |wanted| {
        var matched = false;
        for (room_specs) |spec| {
            if (!std.mem.eql(u8, spec.id, wanted.id)) continue;
            matched = true;
            try std.testing.expect(spec.kind == wanted.kind);
            try std.testing.expectEqualStrings(wanted.file, spec.file);
            try std.testing.expectEqual(wanted.number, spec.number);
            try std.testing.expectEqual(wanted.qualified_entity, spec.qualified_entity);
            try std.testing.expectEqual(wanted.service_entity, spec.service_entity);
            try std.testing.expectEqual(wanted.transition_room, spec.transition_room);
            try std.testing.expectEqualStrings(wanted.transition_destination, spec.transition_destination);
        }
        try std.testing.expect(matched);
    }
}

test "six-room static conversation batch specs remain pinned" {
    const expected = [_]struct { id: []const u8, file: []const u8, number: u8 }{
        .{ .id = "va1_room_15", .file = "DATA/01_AREA.A/VA1.BIN", .number = 15 },
        .{ .id = "va2_room_2", .file = "DATA/01_AREA.A/VA2.BIN", .number = 2 },
        .{ .id = "va3_room_8", .file = "DATA/01_AREA.A/VA3.BIN", .number = 8 },
        .{ .id = "va3_room_9", .file = "DATA/01_AREA.A/VA3.BIN", .number = 9 },
        .{ .id = "vc4_room_3", .file = "DATA/06_AREA.C/VC4.BIN", .number = 3 },
        .{ .id = "vc4_room_4", .file = "DATA/06_AREA.C/VC4.BIN", .number = 4 },
    };
    for (expected) |wanted| {
        var matched = false;
        for (room_specs) |spec| {
            if (!std.mem.eql(u8, spec.id, wanted.id)) continue;
            matched = true;
            try std.testing.expect(spec.kind == .conversation);
            try std.testing.expectEqualStrings(wanted.file, spec.file);
            try std.testing.expectEqual(wanted.number, spec.number);
        }
        try std.testing.expect(matched);
    }
}

test "VZ2 room 6 spec and composite source shape remain pinned" {
    var matched = false;
    for (room_specs) |spec| {
        if (!std.mem.eql(u8, spec.id, "vz2_room_6")) continue;
        matched = true;
        try std.testing.expect(spec.kind == .conversation_transition);
        try std.testing.expectEqual(@as(u8, 3), spec.service_entity);
        try std.testing.expectEqual(@as(u8, 1), spec.service_descriptor_selector);
        try std.testing.expectEqual(@as(u8, 0), spec.transition_room);
        try std.testing.expectEqualStrings("vz2_room_0", spec.transition_destination);
    }
    try std.testing.expect(matched);
    const allocator = std.testing.allocator;
    const service = [_]u8{ 0x11, 0x01, 0x02, 0x0A, 0x03, 0x43, 0x02, 0x02, 0xFD };
    const stock = [_]u8{ 0x02, 0x0A, 0x0B, 0x20, 0x2E, 0x43, 0x00 };
    const rows = try region.decodeStream(allocator, &service, 0, 8);
    defer allocator.free(rows);
    try std.testing.expectEqual(@as(usize, 4), rows.len);
    try std.testing.expectEqual(@as(u8, 1), rows[0].operands[0]);
    try std.testing.expectEqual(@as(u8, 2), rows[0].operands[1]);
    try std.testing.expectEqual(@as(u8, 3), rows[1].operands[0]);
    try std.testing.expectEqual(@as(u8, 2), rows[2].operands[0]);
    try std.testing.expectEqual(@as(u8, 2), rows[2].operands[1]);
    try std.testing.expectEqualSlices(u8, &.{ 0x02, 0x0A, 0x0B, 0x20, 0x2E, 0x43, 0x00 }, &stock);
}

test "VA2 room 6 source streams and delayed shop remain pinned" {
    const allocator = std.testing.allocator;
    const exit = [_]u8{ 0x03, 0x00, 0x0D, 0x36, 0xFD };
    const first = [_]u8{ 0x0B, 0x00, 0x04, 0x00, 0x00, 0x02, 0x0C, 0xFD };
    const second = [_]u8{ 0x0B, 0x01, 0x04, 0x00, 0x01, 0x02, 0x0C, 0xFD };
    const service = [_]u8{ 0x11, 0x01, 0x02, 0x0A, 0x03, 0x43, 0x02, 0x02, 0xFD };
    const stock = [_]u8{ 0x02, 0x0A, 0x0B, 0x20, 0x2E, 0x43, 0x00 };
    const exit_rows = try region.decodeStream(allocator, &exit, 0, 8);
    defer allocator.free(exit_rows);
    const first_rows = try region.decodeStream(allocator, &first, 0, 8);
    defer allocator.free(first_rows);
    const second_rows = try region.decodeStream(allocator, &second, 0, 8);
    defer allocator.free(second_rows);
    const service_rows = try region.decodeStream(allocator, &service, 0, 8);
    defer allocator.free(service_rows);
    try std.testing.expectEqual(@as(usize, 2), exit_rows.len);
    try std.testing.expectEqual(@as(u8, 0x0D), exit_rows[0].operands[1]);
    try std.testing.expectEqual(@as(u8, 0x36), exit_rows[0].operands[2]);
    try std.testing.expectEqual(@as(usize, 5), first_rows.len);
    try std.testing.expectEqual(@as(u8, 0), first_rows[0].operands[0]);
    try std.testing.expectEqual(@as(usize, 5), second_rows.len);
    try std.testing.expectEqual(@as(u8, 1), second_rows[0].operands[0]);
    try std.testing.expectEqual(@as(usize, 4), service_rows.len);
    try std.testing.expectEqual(@as(u8, 1), service_rows[0].operands[0]);
    try std.testing.expectEqual(@as(u8, 2), service_rows[0].operands[1]);
    try std.testing.expectEqual(@as(u8, 3), service_rows[1].operands[0]);
    try std.testing.expectEqual(@as(u8, 2), service_rows[2].operands[0]);
    try std.testing.expectEqual(@as(u8, 2), service_rows[2].operands[1]);
    try std.testing.expectEqualSlices(u8, &.{ 0x02, 0x0A, 0x0B, 0x20, 0x2E, 0x43, 0x00 }, &stock);
}

test "VD3 room 2 source streams and service selector remain pinned" {
    const allocator = std.testing.allocator;
    const conversation = [_]u8{ 0x0B, 0x00, 0x04, 0x00, 0x06, 0x02, 0x0C, 0xFD };
    const service = [_]u8{ 0x11, 0x00, 0x02, 0x43, 0x02, 0x00, 0xFD };
    const exit = [_]u8{ 0x11, 0x80, 0x02, 0x03, 0x00, 0x11, 0x27, 0xFD };
    const conversation_rows = try region.decodeStream(allocator, &conversation, 0, 8);
    defer allocator.free(conversation_rows);
    const service_rows = try region.decodeStream(allocator, &service, 0, 8);
    defer allocator.free(service_rows);
    const exit_rows = try region.decodeStream(allocator, &exit, 0, 8);
    defer allocator.free(exit_rows);
    try std.testing.expectEqual(@as(usize, 5), conversation_rows.len);
    try std.testing.expectEqual(@as(u8, 6), conversation_rows[1].operands[1]);
    try std.testing.expectEqual(@as(usize, 3), service_rows.len);
    try std.testing.expectEqual(@as(u8, 0), service_rows[0].operands[0]);
    try std.testing.expectEqual(@as(u8, 2), service_rows[0].operands[1]);
    try std.testing.expectEqual(@as(u8, 2), service_rows[1].operands[0]);
    try std.testing.expectEqual(@as(u8, 0), service_rows[1].operands[1]);
    try std.testing.expectEqual(@as(usize, 3), exit_rows.len);
    try std.testing.expectEqual(@as(u8, 0x80), exit_rows[0].operands[0]);
    try std.testing.expectEqual(@as(u8, 0), exit_rows[1].operands[0]);
    try std.testing.expectEqual(@as(u8, 0x11), exit_rows[1].operands[1]);
    try std.testing.expectEqual(@as(u8, 0x27), exit_rows[1].operands[2]);
}

test "VA1 room 14 source selectors and bounded streams remain pinned" {
    const allocator = std.testing.allocator;
    const first = [_]u8{ 0x0B, 0x00, 0x04, 0x00, 0x00, 0x02, 0x0C, 0xFD };
    const second = [_]u8{ 0x0B, 0x80, 0x04, 0x00, 0x01, 0x02, 0x0C, 0xFD };
    const exit = [_]u8{ 0x03, 0x00, 0x36, 0x2E, 0xFD };
    const first_rows = try region.decodeStream(allocator, &first, 0, 8);
    defer allocator.free(first_rows);
    const second_rows = try region.decodeStream(allocator, &second, 0, 8);
    defer allocator.free(second_rows);
    const exit_rows = try region.decodeStream(allocator, &exit, 0, 8);
    defer allocator.free(exit_rows);
    try std.testing.expectEqual(@as(usize, 5), first_rows.len);
    try std.testing.expectEqual(@as(u8, 0), first_rows[0].operands[0]);
    try std.testing.expectEqual(@as(u8, 0x80), second_rows[0].operands[0]);
    try std.testing.expectEqual(@as(u8, 1), second_rows[1].operands[1]);
    try std.testing.expectEqual(@as(usize, 2), exit_rows.len);
    try std.testing.expectEqual(@as(u8, 0), exit_rows[0].operands[0]);
    try std.testing.expectEqual(@as(u8, 0x36), exit_rows[0].operands[1]);
    try std.testing.expectEqual(@as(u8, 0x2E), exit_rows[0].operands[2]);
}

test "ordinary dialogue preserves delay wait alignment order and anchor" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var data: [160]u8 = @splat(0);
    std.mem.writeInt(u32, data[0..4], overlay_base + 8, .little);
    std.mem.writeInt(u32, data[28..32], overlay_base + 32, .little);
    std.mem.writeInt(u32, data[32..36], overlay_base + 40, .little);
    std.mem.writeInt(u32, data[116..120], overlay_base + 128, .little);
    data[128] = 'A';
    const stream = [_]u8{ 0x09, 0xA2, 0x02, 0x0A, 5, 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 0, 0x13, 0x02, 0x18, 0x46, 0xFD };
    @memcpy(data[132..][0..stream.len], &stream);
    const spec = RoomSpec{ .file = "DATA/10_AREA.G/VG1.BIN", .number = 1, .id = "vg1_room_1", .kind = .ordinary_dialogue_transition, .dialogue_entity = 0 };
    const entity = region.Entity{ .id = 0, .flags = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, null, 132 } };
    const selection = [_]field_ast.Selection{
        .{ .kind = .hero_x_inclusive, .min = 14, .max = 16 },
        .{ .kind = .hero_y_inclusive, .min = 11, .max = 11 },
    };
    const empty: []const Term = &.{};
    const compiled = try compileOrdinaryDialogue(allocator, &data, spec, 0, entity, "vg1_room_1_e00_ordinary", empty, &selection, .{ .x = 112, .y = 96 }, 48, 32, 0);
    const commands = compiled.program.object.get("commands").?.array.items;
    try std.testing.expectEqual(@as(usize, 11), commands.len);
    try std.testing.expectEqualStrings("story_or", commands[0].object.get("kind").?.string);
    try std.testing.expectEqualStrings("delay", commands[1].object.get("kind").?.string);
    try std.testing.expectEqual(@as(i64, 25), commands[1].object.get("updates").?.integer);
    try std.testing.expectEqualStrings("open_box", commands[2].object.get("kind").?.string);
    try std.testing.expectEqualStrings("wait_event_flags_low2", commands[8].object.get("kind").?.string);
    try std.testing.expectEqualStrings("align_hero", commands[9].object.get("kind").?.string);
    try std.testing.expectEqual(@as(i64, 112), commands[9].object.get("x").?.integer);
    try std.testing.expectEqual(@as(i64, 96), commands[9].object.get("y").?.integer);
    const anchor = compiled.anchors[0].object;
    try std.testing.expectEqual(@as(i64, 2), anchor.get("command").?.integer);
    try std.testing.expectEqual(@as(i64, 120), anchor.get("point").?.object.get("x").?.integer);
    try std.testing.expectEqual(@as(i64, 88), anchor.get("point").?.object.get("y").?.integer);
}
