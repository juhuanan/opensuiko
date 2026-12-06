//! Unit tests for the native field-event packet compiler.

const std = @import("std");
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const items = @import("../items.zig");
const region = @import("../region.zig");
const text = @import("../text.zig");
const world_points = @import("../world_points.zig");
const field_ast = @import("../field_ast.zig");
const choreography = @import("../field_graph_choreography.zig");
const field_queries = @import("../field_queries.zig");
const command_builder = @import("../field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const CommandList = std.ArrayList(CommandBuilder);
const messages = @import("../field_message.zig");
const TextRef = messages.OverlayRef;
const room_dialogue = @import("../field_dialogue_pool.zig");
const EventText = room_dialogue.EventText;
const TextList = room_dialogue.TextList;
const DialogueImages = room_dialogue.DialogueImages;
const DialogueSpeakers = room_dialogue.DialogueSpeakers;
const internBodyText = room_dialogue.internBodyText;
const DialoguePool = room_dialogue.DialoguePool;
const tokens_mod = @import("../field_tokens.zig");
const decodeTextTokens = tokens_mod.decodeTextTokens;
const normalizeMenuText = tokens_mod.normalizeMenuText;
const speakerName = tokens_mod.speakerName;
const speakerTokens = tokens_mod.speakerTokens;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const Predicate = pred_mod.Predicate;
const runtime_field = @import("field");
const runtime_events = @import("field_events");
const overlay_base: u32 = 0x80010000;
comptime {
    _ = runtime_field.Package;
    _ = runtime_events.BattleRooms.Packet;
}

const types_mod = @import("types.zig");
const common_mod = @import("common.zig");
const exits_mod = @import("exits.zig");
const initializers_mod = @import("initializers.zig");
const story_scenes_mod = @import("story_scenes.zig");
const wheel_mod = @import("wheel.zig");
const graph_lower_mod = @import("graph_lower.zig");
const room_qualify_mod = @import("room_qualify.zig");
const room_compile_mod = @import("room_compile.zig");

const Error = types_mod.Error;
const discoveredChest = common_mod.discoveredChest;
const discoveredMoneyChest = common_mod.discoveredMoneyChest;
const acquisitionTokens = common_mod.acquisitionTokens;
const hasToranIntruderMedia = story_scenes_mod.hasToranIntruderMedia;
const WheelMedia = wheel_mod.WheelMedia;
const loadWheelMedia = wheel_mod.loadWheelMedia;
const Packet = types_mod.Packet;
const RoomStorage = types_mod.RoomStorage;
const compile = room_compile_mod.compile;

// Internal bindings exercised by the unit tests below
const ActionRoom = types_mod.ActionRoom;
const ActorMovement = graph_lower_mod.ActorMovement;
const ArrivalCoordinates = types_mod.ArrivalCoordinates;
const BlockerTrace = types_mod.BlockerTrace;
const CameraPush = types_mod.CameraPush;
const Chest = types_mod.Chest;
const CompiledRooms = room_compile_mod.CompiledRooms;
const CountJoin = types_mod.CountJoin;
const DirectWarp = types_mod.DirectWarp;
const DiscoveredInteraction = types_mod.DiscoveredInteraction;
const EventTracks = types_mod.EventTracks;
const Facility = types_mod.Facility;
const FadePlacement = types_mod.FadePlacement;
const GateReset = types_mod.GateReset;
const GraphMotion = types_mod.GraphMotion;
const ItemBindings = types_mod.ItemBindings;
const LocalChoice = types_mod.LocalChoice;
const MenuTarget = types_mod.MenuTarget;
const MoneyChest = types_mod.MoneyChest;
const PlacementCell = types_mod.PlacementCell;
const ProgramTrigger = types_mod.ProgramTrigger;
const RecoveryArm = types_mod.RecoveryArm;
const RoomGraph = types_mod.RoomGraph;
const RoomSpec = types_mod.RoomSpec;
const ShopCall = types_mod.ShopCall;
const SimpleInteraction = types_mod.SimpleInteraction;
const SlotJoin = types_mod.SlotJoin;
const SourceExtent = types_mod.SourceExtent;
const TemporaryCast = types_mod.TemporaryCast;
const appendInventoryTake = common_mod.appendInventoryTake;
const appendNamedHeroTrack = common_mod.appendNamedHeroTrack;
const boatChoiceSource = common_mod.boatChoiceSource;
const cameraPushSource = common_mod.cameraPushSource;
const chest_reward_tail = types_mod.chest_reward_tail;
const command = types_mod.command;
const compileChest = common_mod.compileChest;
const compileConversation = common_mod.compileConversation;
const compileCrossExit = exits_mod.compileCrossExit;
const compileFloorMenu = common_mod.compileFloorMenu;
const compileGraphDialogue = graph_lower_mod.compileGraphDialogue;
const compileLocalChoice = common_mod.compileLocalChoice;
const compileMoneyChest = common_mod.compileMoneyChest;
const compileOrdinaryDialogue = common_mod.compileOrdinaryDialogue;
const compileRoom = room_compile_mod.compileRoom;
const compileRoomTransition = exits_mod.compileRoomTransition;
const compileStoryProgram = common_mod.compileStoryProgram;
const constructorReload = exits_mod.constructorReload;
const councilSentinelAlignment = initializers_mod.councilSentinelAlignment;
const crossAreaSource = exits_mod.crossAreaSource;
const directWarp = exits_mod.directWarp;
const discoveredInertProp = common_mod.discoveredInertProp;
const discoveredInteraction = common_mod.discoveredInteraction;
const dragonTakeoff = exits_mod.dragonTakeoff;
const eventIdentityField = room_compile_mod.eventIdentityField;
const fieldMoneyCommand = common_mod.fieldMoneyCommand;
const fixedCharacterGrowth = story_scenes_mod.fixedCharacterGrowth;
const floorMenuSource = common_mod.floorMenuSource;
const gateResetExit = exits_mod.gateResetExit;
const graphClosedInn = common_mod.graphClosedInn;
const graphCountJoin = story_scenes_mod.graphCountJoin;
const graphCountReward = story_scenes_mod.graphCountReward;
const graphCounterMenu = story_scenes_mod.graphCounterMenu;
const graphDeferredActorInit = initializers_mod.graphDeferredActorInit;
const graphDepartureSource = story_scenes_mod.graphDepartureSource;
const graphFadePlacement = story_scenes_mod.graphFadePlacement;
const graphPartyDeparture = story_scenes_mod.graphPartyDeparture;
const graphReserveGrowth = story_scenes_mod.graphReserveGrowth;
const graphReserveTail = story_scenes_mod.graphReserveTail;
const graphSceneryGate = initializers_mod.graphSceneryGate;
const graphSlotJoin = story_scenes_mod.graphSlotJoin;
const graphStageStream = initializers_mod.graphStageStream;
const graphTemporaryCast = story_scenes_mod.graphTemporaryCast;
const hasDepartureStage = initializers_mod.hasDepartureStage;
const identifyGraphService = story_scenes_mod.identifyGraphService;
const inspectQualifiedAction = story_scenes_mod.inspectQualifiedAction;
const isCharacterRecord = common_mod.isCharacterRecord;
const isDirectWarpPredicate = common_mod.isDirectWarpPredicate;
const joinGraphTransitions = common_mod.joinGraphTransitions;
const loadItemBindings = common_mod.loadItemBindings;
const localChoiceSource = common_mod.localChoiceSource;
const localWarpPrefix = exits_mod.localWarpPrefix;
const makeProgram = common_mod.makeProgram;
const pairedPlacement = story_scenes_mod.pairedPlacement;
const partyJoin = common_mod.partyJoin;
const partyMember = story_scenes_mod.partyMember;
const populationIdentityField = room_compile_mod.populationIdentityField;
const population_types = types_mod.population_types;
const prefixedCrossExit = exits_mod.prefixedCrossExit;
const qualifiesEntity = common_mod.qualifiesEntity;
const randomRecruitReply = story_scenes_mod.randomRecruitReply;
const recruitLine = common_mod.recruitLine;
const recruitLines = common_mod.recruitLines;
const recruitOfferSource = common_mod.recruitOfferSource;
const required_recruit_party = types_mod.required_recruit_party;
const reviewedFlaggedInteraction = story_scenes_mod.reviewedFlaggedInteraction;
const room_specs = types_mod.room_specs;
const sceneInitializer = initializers_mod.sceneInitializer;
const sceneryStageSource = common_mod.sceneryStageSource;
const sharedShopOffer = common_mod.sharedShopOffer;
const simpleInteraction = story_scenes_mod.simpleInteraction;
const sourceOnlyStagedReply = initializers_mod.sourceOnlyStagedReply;
const terminalPointExit = exits_mod.terminalPointExit;
const terminalSelfAlign = exits_mod.terminalSelfAlign;
const terminalWorldExit = exits_mod.terminalWorldExit;
const townRehearsal = initializers_mod.townRehearsal;
const worldTransition = common_mod.worldTransition;

comptime {
    _ = types_mod;
    _ = common_mod;
    _ = exits_mod;
    _ = initializers_mod;
    _ = story_scenes_mod;
    _ = wheel_mod;
    _ = graph_lower_mod;
    _ = room_qualify_mod;
    _ = room_compile_mod;
}

test "field compiler reads item controller bindings from ZON" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const bindings = try loadItemBindings(arena.allocator(),
        \\.{ .schema = "suikoden-item-shared-ledger/1", .items = .{
        \\  .{ .source_item_id = 1, .controller = .{ .kind = .items_enum, .tag = "medicine" } },
        \\  .{ .source_item_id = 2, .controller = .{ .kind = .unbound } },
        \\} }
    );
    try std.testing.expectEqualStrings("medicine", bindings.get(1).?);
    try std.testing.expect(bindings.get(2) == null);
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

test "paired placement requires both writes to the same actor on the same path" {
    const allocator = std.testing.allocator;
    var source = [_]u8{ 7, 0x80, 1, 12, 7, 0x80, 2, 15, 0xFD };
    const graph = try region.fieldGraph(allocator, &source, 0, 3);
    defer graph.deinit(allocator);
    var targets = std.AutoHashMap(usize, void).init(allocator);
    defer targets.deinit();
    try std.testing.expectEqual(PlacementCell{ .x = 12, .y = 15 }, (try pairedPlacement(graph, 0, &targets)).?);
    try std.testing.expect(try pairedPlacement(graph, 1, &targets) == null);
    source[5] = 1;
    try std.testing.expectError(error.UnsupportedScript, pairedPlacement(graph, 0, &targets));
    source[5] = 0x80;
    try targets.put(4, {});
    try std.testing.expectError(error.UnsupportedScript, pairedPlacement(graph, 1, &targets));
}

test "party join resolves roster slots and preserves explicit zero advances" {
    const ids = [_]?[]const u8{ null, "kessler" };
    try std.testing.expectError(error.UnsupportedScript, partyMember(&ids, 7));
    try std.testing.expectError(error.UnsupportedScript, partyMember(&ids, 0));
    const member = try partyMember(&ids, 1);
    try std.testing.expect(partyJoin(member, null).value.level_advances == null);
    try std.testing.expectEqual(0, partyJoin(member, 0).value.level_advances.?);
}

test "fixed character growth reads the member and count without a party edit" {
    const ids = [_]?[]const u8{ null, "kessler", "hix" };
    for ([_]u8{ 1, 2, 1 }, [_]u8{ 15, 37, 99 }) |member, count| {
        const growth = (try fixedCharacterGrowth(&.{ 0, member, count }, &ids)).value;
        try std.testing.expectEqual(.advance_character, growth.kind);
        try std.testing.expectEqualStrings(ids[member].?, growth.character.?);
        try std.testing.expectEqual(count, growth.level_advances.?);
        try std.testing.expect(growth.add_hero_level == null);
    }
    for ([_][]const u8{ &.{ 0, 1 }, &.{ 0, 1, 2, 3 }, &.{ 1, 1, 1 }, &.{ 0, 0, 1 }, &.{ 0, 3, 1 }, &.{ 0, 1, 0 }, &.{ 0, 1, 100 } }) |args|
        try std.testing.expectError(error.UnsupportedScript, fixedCharacterGrowth(args, &ids));
}

test "Toran media admission uses one native package and ignores JSON files" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const root = try temp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    try temp.dir.createDir(io, "battle", .default_dir);
    for ([_][]const u8{ "actors.png", "ground.png", "spell_effects.png", "trial.json", "spells.json" }) |filename| {
        const path = try std.fs.path.join(a, &.{ "battle", filename });
        defer a.free(path);
        try temp.dir.writeFile(io, .{ .sub_path = path, .data = "" });
    }
    try std.testing.expect(!try hasToranIntruderMedia(io, a, root));
    try temp.dir.writeFile(io, .{ .sub_path = "battle/trial.zon", .data = ".{ .encounters = .{ .{ .id = \"toran_intruder\" } } }" });
    try temp.dir.writeFile(io, .{ .sub_path = "battle/spells.zon", .data = ".{ .hurt_poses = .{} }" });
    try std.testing.expect(!try hasToranIntruderMedia(io, a, root));
    try temp.dir.writeFile(io, .{ .sub_path = "battle/spells.zon", .data = ".{ .hurt_poses = .{ .{ .id = \"toran_intruder\" } } }" });
    try std.testing.expect(try hasToranIntruderMedia(io, a, root));
}

test "typed field track preserves zero-cell moves and hold updates" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var tracks: EventTracks = .empty;
    var commands: CommandList = .empty;
    try appendNamedHeroTrack(allocator, &tracks, &commands, "hero_track", &.{ 0x80, 1, 0, 6, 2, 5 });
    const track = tracks.items[0];
    try std.testing.expectEqual(@as(?u8, 0), track.commands[0].cells);
    try std.testing.expectEqual(@as(?u16, 10), track.commands[1].updates);
    try std.testing.expectEqual(.finish, track.commands[2].kind);
    try std.testing.expectEqualStrings(track.id, commands.items[0].value.track.?);
    const bytes = try identity.typedCanonicalBytes(allocator, track, eventIdentityField);
    try std.testing.expectEqualStrings(
        "{\"actor\":\"hero\",\"commands\":[{\"cells\":0,\"direction\":\"right\",\"kind\":\"move\"},{\"kind\":\"hold\",\"updates\":10},{\"kind\":\"finish\"}],\"id\":\"hero_track\"}\n",
        bytes,
    );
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

test "actor movement plays the Keyaki hero track and respects castle branch targets" {
    const data = [_]u8{ 0x32, 0x80, 0, 3, 5 };
    var rows = [_]region.FieldInstruction{.{
        .row = .{ .pc = 0, .op = data[0], .operands = data[1..], .null_table = false, .unknown_layout = false },
        .end = data.len,
        .successors = &.{},
    }};
    var room: RoomGraph = .{ .features = .init(.{ .keyaki = true }) };
    var tracks: EventTracks = .empty;
    var motion: GraphMotion = .{
        .room = &room,
        .room_number = 0,
        .grid = .{ .width = 0, .height = 0, .cells = &.{} },
        .escape = null,
        .interaction = false,
        .tracks = &tracks,
    };
    var movement: ActorMovement = .{
        .data = &data,
        .graph = .{ .instructions = &rows },
        .entity_index = 15,
        .motion = &motion,
        .cast = null,
        .tier_departure = false,
        .hero_choice = false,
    };
    try std.testing.expectEqual(&tracks, (try movement.classify(0, false)).play_hero_track);
    motion.tracks = null;
    try std.testing.expectError(error.UnsupportedScript, movement.classify(0, false));
    motion.tracks = &tracks;
    movement.entity_index = 14;
    try std.testing.expectError(error.UnsupportedScript, movement.classify(0, false));

    room.features = .init(.{ .castle_muster = true });
    try std.testing.expect((try movement.classify(0, false)) == .omit);
    try std.testing.expectError(error.UnsupportedScript, movement.classify(0, true));
}

test "typed field program identity keeps explicit zero and false selection fields" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var commands: CommandList = .empty;
    try commands.append(allocator, command(.end_stream));
    var program = try makeProgram(allocator, "talk", 3, .interaction, &.{
        .{ .kind = .story_mask_set, .flag = .{ .id = "scenario_0004", .mask = 8 } },
    }, &.{.{ .kind = .has_item, .index = 0, .require_key = false }}, commands);
    program.owner_actors = &.{"keeper"};
    const bytes = try identity.typedCanonicalBytes(allocator, program, eventIdentityField);
    try std.testing.expectEqualStrings(
        \\{"commands":[{"kind":"end_stream"}],"conditions":[{"flag":{"id":"scenario_0004","mask":8},"kind":"story_mask_set"}],"entity":3,"entry":"ordinary","id":"talk","owner_actors":["keeper"],"selection":[{"index":0,"kind":"has_item","require_key":false}],"trigger":"interaction"}
        \\
    , bytes);
    const finished = try program.finish(allocator);
    try std.testing.expectEqual(.end_stream, finished.commands[0].kind);
    try std.testing.expectEqualStrings("keeper", finished.owner_actors.?[0]);
}

test "typed population identity preserves the historical sparse predicate projection" {
    const a = std.testing.allocator;
    const predicate: population_types.Predicate = .{ .pointer_state = .present, .terms = &.{
        .{ .kind = .interaction },
        .{ .kind = .has_item, .item_id = 14 },
        .{ .kind = .story_mask_clear, .flag = .{ .id = "scenario_0019", .mask = 32 } },
    } };
    const bytes = try identity.typedCanonicalBytes(a, predicate, populationIdentityField);
    defer a.free(bytes);
    try std.testing.expectEqualStrings(
        \\{"pointer_state":"present","terms":[{"kind":"interaction"},{"item_id":14,"kind":"has_item","require_key":false},{"flag":{"id":"scenario_0019","mask":32},"kind":"story_mask_clear"}]}
        \\
    , bytes);
}

test "unsupported graph lowering falls back without publishing a partial room" {
    var storage: RoomStorage = .{ .gpa = std.testing.allocator };
    defer storage.deinit();
    var packet = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer packet.deinit();
    const output = packet.allocator();
    var rooms: CompiledRooms = .{};
    var trace: BlockerTrace = .{};
    const bindings = ItemBindings.init(output);

    // A valid empty room has no destination for the transition candidate.
    var data: [128]u8 = @splat(0);
    for ([_]usize{ 0, 12, 16, 24 }, [_]u32{ 8, 24, 32, 64 }) |offset, target|
        std.mem.writeInt(u32, data[offset..][0..4], overlay_base + target, .little);
    data[64] = 1;
    data[66] = 1;
    const source: SourceExtent = .{ .lba = 1, .size = data.len };
    var spec: RoomSpec = .{ .file = "test.bin", .number = 0, .id = "test_room_0", .kind = .transition };
    const accepted_allocator = try storage.begin();
    const marker = try accepted_allocator.dupe(u8, "earlier room");
    {
        const candidate = try storage.begin();
        defer storage.discardLast();
        const attempt = compileRoom(candidate, source, &data, .empty, .empty, &bindings, &.{}, spec);
        try std.testing.expect(!try rooms.appendGraphCandidate(output, attempt, false, &trace));
        try std.testing.expectEqualStrings("UnsupportedRoom", trace.result);
        try std.testing.expectError(error.UnsupportedRoom, rooms.appendGraphCandidate(output, attempt, true, &trace));
        try std.testing.expectError(error.OutOfMemory, rooms.appendGraphCandidate(output, error.OutOfMemory, false, &trace));
        try std.testing.expectEqual(0, rooms.typed.items.len);
    }
    try std.testing.expectEqualStrings("earlier room", marker);
    spec.kind = .conversation;
    try rooms.append(output, try compileRoom(output, source, &data, .empty, .empty, &bindings, &.{}, spec));
    try std.testing.expectEqual(1, rooms.typed.items.len);
    try std.testing.expectEqualStrings(spec.id, rooms.typed.items[0].room);
}

test "shared local transitions converge only when their destinations agree" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var cmds: CommandList = .empty;
    for ([_]i64{ 24, 32 }) |x| {
        var warp = command(.room_transition);
        warp.set(.destination, "target_room");
        warp.set(.x, @intCast(x));
        warp.set(.y, 16);
        try cmds.append(allocator, warp);
    }
    try std.testing.expectError(error.UnsupportedScript, joinGraphTransitions(allocator, &cmds, &.{ 0, 1 }));
    cmds.items[0] = worldTransition("target_room", 32, 16);
    try std.testing.expectError(error.UnsupportedScript, joinGraphTransitions(allocator, &cmds, &.{ 0, 1 }));
    cmds.items[0] = cmds.items[1];
    cmds.items[0].set(.source_arrival, true);
    try std.testing.expectError(error.UnsupportedScript, joinGraphTransitions(allocator, &cmds, &.{ 0, 1 }));
    cmds.items[0] = cmds.items[1];
    cmds.items[0].set(.destination, try allocator.dupe(u8, "target_room"));
    try joinGraphTransitions(allocator, &cmds, &.{ 0, 1 });
    try std.testing.expectEqual(@as(usize, 3), cmds.items.len);
    for (cmds.items[0..2]) |jump| {
        try std.testing.expectEqualStrings("jump", @tagName(jump.value.kind));
        try std.testing.expectEqual(@as(i64, 2), jump.value.target.?);
    }
    try std.testing.expectEqualStrings("room_transition", @tagName(cmds.items[2].value.kind));
}

test "currency switches read the balance and field money instructions keep their own amount" {
    var instructions = [_]region.FieldInstruction{
        .{ .row = .{ .pc = 0, .op = 0x3D, .operands = &.{ 2, 3 }, .null_table = false, .unknown_layout = false }, .end = 3, .callback = .currency, .successors = &.{3} },
        .{ .row = .{ .pc = 3, .op = 0x2F, .operands = &.{ 2, 0xFE }, .null_table = false, .unknown_layout = false }, .end = 6, .successors = &.{ 6, 10 } },
        .{ .row = .{ .pc = 6, .op = 0x4C, .operands = &.{ 1, 3 }, .null_table = false, .unknown_layout = false }, .end = 9, .successors = &.{9} },
    };
    const graph = region.FieldGraph{ .instructions = &instructions };
    instructions[1].binary_query = region.BinaryQuery.recognize(instructions[0], instructions[1]);
    try std.testing.expect(instructions[1].binary_query == .currency);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expect(try field_queries.lower(arena.allocator(), graph, 1, .{}) == null);
    const lowered = (try field_queries.lower(arena.allocator(), graph, 1, .{ .funds = true })).?;
    try std.testing.expect(lowered.command.value.kind == .branch_funds);
    try std.testing.expectEqual(@as(?u32, 300), lowered.command.value.amount);
    try std.testing.expectEqualSlices(usize, &.{ 10, 6 }, lowered.destinations);
    try std.testing.expectEqual(@as(?u32, 300), (try fieldMoneyCommand(instructions[2].row.operands)).value.amount);
    try std.testing.expectEqual(@as(?u32, 20000), (try fieldMoneyCommand(&.{ 1, 200 })).value.amount);
    try std.testing.expectEqual(@as(?u32, 5000), (try fieldMoneyCommand(&.{ 0, 50 })).value.amount);
    try std.testing.expectEqual(@as(?u32, 10000), (try fieldMoneyCommand(&.{ 0, 0, 1 })).value.amount);
    try std.testing.expectEqual(@as(?u32, 10203), (try fieldMoneyCommand(&.{ 3, 3, 2, 1 })).value.amount);
    try std.testing.expectError(error.UnsupportedScript, fieldMoneyCommand(&.{ 0, 0 }));
    try std.testing.expectError(error.UnsupportedScript, fieldMoneyCommand(&.{ 2, 0 }));
    instructions[1].row.operands = &.{ 0x82, 0xFE };
    instructions[1].binary_query = region.BinaryQuery.recognize(instructions[0], instructions[1]);
    try std.testing.expect(instructions[1].binary_query == .none);
    try std.testing.expect(try field_queries.lower(arena.allocator(), graph, 1, .{ .funds = true }) == null);
    instructions[1].row.operands = &.{ 2, 0xFE };
    instructions[1].successors = &.{ 10, 6 };
    try std.testing.expect(region.BinaryQuery.recognize(instructions[0], instructions[1]) == .none);
    instructions[1].successors = &.{ 6, 10 };
    instructions[0].end = 2;
    try std.testing.expect(region.BinaryQuery.recognize(instructions[0], instructions[1]) == .none);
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
    const join: CountJoin = .{ .callback = 0, .control = 0, .alternate = 0, .join = 0, .member = 67 };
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
    const service = identifyGraphService(&source, graph);
    try std.testing.expect(service == .recovery);
    try std.testing.expectEqual([3]RecoveryArm{ .leave, .save, .rest }, service.recovery.arms);
    source[34] = 0xFD;
    try std.testing.expect(identifyGraphService(&source, graph) == .none);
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
    std.mem.swap(u8, &source[19], &source[21]); // Exchange the input and event waits.
    try std.testing.expect(discoveredMoneyChest(&source, entity) == null);
    std.mem.swap(u8, &source[19], &source[21]);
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
    instructions[1].binary_query = region.BinaryQuery.recognize(instructions[0], instructions[1]);
    try std.testing.expect(instructions[1].binary_query == .story_mask);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expect(try field_queries.lower(arena.allocator(), graph, 1, .{}) == null);
    const lowered = (try field_queries.lower(arena.allocator(), graph, 1, .{ .story = true })).?;
    try std.testing.expect(lowered.command.value.kind == .branch_story_mask);
    try std.testing.expectEqualStrings("scenario_0206", lowered.command.value.flag.?.id);
    try std.testing.expectEqual(@as(u8, 64), lowered.command.value.flag.?.mask);
    try std.testing.expectEqualSlices(usize, &.{ 10, 7 }, lowered.destinations);
    instructions[0].callback = null;
    try std.testing.expect(region.BinaryQuery.recognize(instructions[0], instructions[1]) == .none);
    instructions[0].callback = .story_mask;
    instructions[0].row.operands = &.{ 22, 206, 0 };
    try std.testing.expect(region.BinaryQuery.recognize(instructions[0], instructions[1]) == .none);
}

test "qualified reset exit retains disjoint masks and rejects an overlapping reset" {
    var source = [_]u8{
        1,    0,    2, 6, // Direct warp predicate.
        0x30, 0x29, 7, 1,
        0x29, 7,    2, 0x31,
        3,    1,    4, 8,
        0xFD,
    };
    const entities = [_]region.Entity{.{
        .flags = 0,
        .id = 0,
        .x_half = 0,
        .y_half = 0,
        .stream_offsets = .{ null, 0, 4 },
    }};
    const room: ActionRoom = .{ .entities = &entities, .party_ids = &.{}, .section = 0, .scenery_count = 0, .half_width = 16, .half_height = 16 };
    const graph = try region.fieldGraph(std.testing.allocator, &source, 4, 16);
    defer graph.deinit(std.testing.allocator);
    const action = inspectQualifiedAction(&source, graph, room, 0);
    try std.testing.expectEqualSlices(u8, &.{ 0x29, 7, 1, 0x29, 7, 2 }, action.reset_exit_masks.?);
    source[10] = 3;
    try std.testing.expect(inspectQualifiedAction(&source, graph, room, 0).reset_exit_masks == null);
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

test "a delayed recruit reveal distinguishes party admission from reserve growth" {
    const prefix = [_]u8{ 0x45, 68, 0x4B, 0, 68, 21, 0x24, 0x3A, 9, 0x0A, 5, 0x25 };
    for ([_][]const u8{ &(prefix ++ .{0xFD}), &(prefix ++ .{ 0x2E, 0xFB, 0xFB, 0xFD }) }, [_]bool{ true, false }) |bytes, joined| {
        const graph = try region.fieldGraph(std.testing.allocator, bytes, 0, 16);
        defer graph.deinit(std.testing.allocator);
        try std.testing.expectEqual(joined, @import("story_scenes.zig").fixedGrowthJoin(graph, 1, false, false));
    }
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
    try std.testing.expect(choreography.reviewedMotion(graph.instructions[3].row, .{ .temporary_slots = cast.slots }));
    try std.testing.expect(!choreography.reviewedMotion(graph.instructions[3].row, .{ .temporary_slots = cast.slots - 1 }));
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
    var cmds: CommandList = .empty;
    for ([_]i64{ 27, 28 }) |point| {
        var warp = command(.room_transition);
        warp.set(.destination, "target_room");
        warp.set(.x, 24);
        warp.set(.y, 16);
        warp.set(.world_point, @intCast(point));
        try cmds.append(allocator, warp);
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
    const service = identifyGraphService(&bytes, graph);
    try std.testing.expect(service == .customization);
    try std.testing.expectEqual(Facility.sound_themes, service.customization);
    var changed = bytes;
    changed[32] = 11;
    const changed_graph = try region.fieldGraph(allocator, &changed, 0, 32);
    defer changed_graph.deinit(allocator);
    try std.testing.expect(identifyGraphService(&changed, changed_graph) == .none);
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
    var texts: TextList = .empty;
    var prefix_texts: std.ArrayList(EventText) = .empty;
    var prefixes: DialogueSpeakers = .empty;
    var images: DialogueImages = .empty;
    var pool: DialoguePool = .{
        .portraits = .empty,
        .texts = &texts,
        .prefix_texts = &prefix_texts,
        .prefixes = &prefixes,
        .images = &images,
    };
    const bindings = ItemBindings.init(allocator);
    const compiled = try compileGraphDialogue(allocator, &data, &.{}, record, "test", graph, null, 0, "test_interaction", &.{}, &.{}, .{ .x = 16, .y = 24 }, &pool, &bindings, .{}, null);
    const cmds = compiled.program.commands;
    try std.testing.expectEqual(@as(usize, 14), cmds.len);
    try std.testing.expectEqual(@as(i64, 10), cmds[6].value.target.?);
    try std.testing.expectEqualStrings("story_or", @tagName(cmds[8].value.kind));
    try std.testing.expectEqual(@as(i64, 12), cmds[9].value.target.?);
    try std.testing.expectEqualStrings("delay", @tagName(cmds[11].value.kind));
    try std.testing.expectEqualStrings("end_stream", @tagName(cmds[13].value.kind));
}

test "an unnamed field scene compiles growth and party edits in script order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const bytes = [_]u8{ 0x4B, 0, 2, 37, 0x45, 1, 0x4B, 0, 1, 15, 0x4A, 0, 2, 0x4A, 3, 1, 0x45, 0xFF, 2, 0xFD };
    const graph = try region.fieldGraph(allocator, &bytes, 0, 8);
    var texts: TextList = .empty;
    var prefix_texts: std.ArrayList(EventText) = .empty;
    var prefixes: DialogueSpeakers = .empty;
    var images: DialogueImages = .empty;
    var pool: DialoguePool = .{ .portraits = .empty, .texts = &texts, .prefix_texts = &prefix_texts, .prefixes = &prefixes, .images = &images };
    const bindings = ItemBindings.init(allocator);
    const compiled = try compileGraphDialogue(allocator, &bytes, &.{}, .{ .record_off = 0, .section = 0, .entity_off = null, .entity_count = 0 }, "test", graph, null, 0, "test_growth", &.{}, &.{}, .{ .x = 0, .y = 0 }, &pool, &bindings, .{}, .{
        .room_number = 0,
        .grid = .{ .width = 0, .height = 0, .cells = &.{} },
        .escape = null,
        .interaction = false,
        .room = &.{ .party_ids = &.{ null, "kessler", "hix" } },
    });
    const cmds = compiled.program.commands;
    try std.testing.expectEqual(7, cmds.len);
    try std.testing.expectEqual(.advance_character, cmds[0].value.kind);
    try std.testing.expectEqualStrings("hix", cmds[0].value.character.?);
    try std.testing.expectEqual(37, cmds[0].value.level_advances.?);
    try std.testing.expectEqual(.recruit_toggle, cmds[1].value.kind);
    try std.testing.expectEqual(1, cmds[1].value.index.?);
    try std.testing.expectEqual(.advance_character, cmds[2].value.kind);
    try std.testing.expectEqualStrings("kessler", cmds[2].value.character.?);
    try std.testing.expectEqual(15, cmds[2].value.level_advances.?);
    try std.testing.expectEqual(.auxiliary_party_add, cmds[3].value.area.?.kind);
    try std.testing.expectEqual(2, cmds[3].value.area.?.character);
    try std.testing.expectEqual(.auxiliary_party_remove, cmds[4].value.area.?.kind);
    try std.testing.expectEqual(1, cmds[4].value.area.?.character);
    try std.testing.expectEqual(.recruit_toggle, cmds[5].value.kind);
    try std.testing.expectEqual(2, cmds[5].value.index.?);
    try std.testing.expectEqual(1, cmds[5].value.mask.?);
    try std.testing.expectEqual(.end_stream, cmds[6].value.kind);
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
    var cmds: CommandList = .empty;
    try cmds.append(allocator, command(.label));
    try std.testing.expectError(error.UnsupportedScript, appendInventoryTake(allocator, &cmds, &bindings, 0x9A));
    try std.testing.expectEqual(@as(usize, 1), cmds.items.len);
    try appendInventoryTake(allocator, &cmds, &bindings, 0xAC);
    const inventory = cmds.items[1].value.inventory.?;
    try std.testing.expectEqualStrings("window_crystal", inventory.take.?);
    try std.testing.expectEqual(@as(i64, 2), inventory.failure_target);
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
    var texts: TextList = .empty;
    const result = try compileLocalChoice(allocator, &data, record, menu, "inn", 0, "inn_e00_interaction", &.{}, &.{}, .{ .x = 16, .y = 24 }, &texts);
    const commands = result.program.commands;
    try std.testing.expectEqual(@as(i64, 2), commands[9].value.options.?);
    try std.testing.expectEqual(@as(i64, 150), commands[15].value.amount.?);
    try std.testing.expectEqual(@as(i64, 17), commands[13].value.target.?);
    try std.testing.expectEqualStrings("end_stream", @tagName(commands[18].value.kind));
    try std.testing.expectEqualStrings("wait_event_flags_low2", @tagName(commands[20].value.kind));
    try std.testing.expectEqual(@as(usize, 3), texts.rows.items[1].tokens.len);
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
    var texts: TextList = .empty;
    const data = [_]u8{ 0x11, 1, 0x12, 2, 1, 0x13, 1, 0x14, 0 };
    const compiled = try compileFloorMenu(allocator, &data, spec, 0, "lift_e00_ordinary", &.{}, &.{}, .{ .x = 192, .y = 128 }, &texts);
    const commands = compiled.program.commands;
    try std.testing.expectEqual(@as(usize, 19), commands.len);
    const branches = commands[6].value.targets.?;
    for (targets, 0..) |target, i| {
        const label = 7 + 3 * i;
        if (i != 0) try std.testing.expectEqual(@as(i64, @intCast(label)), branches[i - 1]);
        try std.testing.expectEqualStrings("label", @tagName(commands[label].value.kind));
        try std.testing.expectEqualStrings(target.destination, commands[label + 1].value.destination.?);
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
    var park = (try sceneInitializer(allocator, &data, &.{}, &entities, entities[2], 30, 30)).?;
    defer park.effects.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 2), park.effects.items.len);
    try std.testing.expect(park.effects.items[0].actor_axis.if_constructed);
    try std.testing.expectEqual(@as(u8, 254), park.effects.items[1].actor_axis.cell);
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
    try std.testing.expectEqual(@as(u8, 0), init.effects.items[0].actor_park.entity);
    try std.testing.expectEqual(@as(u8, 1), init.effects.items[5].actor_facing.transition);
    try std.testing.expectEqual(@as(u8, 0), init.effects.items[6].actor_motion.increment);
    data[21] = 1;
    try std.testing.expect(try sceneInitializer(allocator, &data, main, &entities, entities[1], 30, 30) == null);
}

test "one initializer coalesces consecutive edits to the same story byte" {
    const allocator = std.testing.allocator;
    const source = [_]u8{ 6, 0x30, 0x29, 21, 1, 0x29, 21, 2, 0x29, 21, 4, 9, 21, 2, 0x29, 21, 8, 0x31, 0xFD };
    const entity: region.Entity = .{ .id = 0, .flags = 16, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 1 } };
    var init = (try sceneInitializer(allocator, &source, &.{}, &.{}, entity, 30, 30)).?;
    defer init.effects.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 3), init.effects.items.len);
    try std.testing.expectEqualDeep(types_mod.InitEffect{ .story = .{ .set = false, .index = 21, .mask = 7 } }, init.effects.items[0]);
    try std.testing.expectEqualDeep(types_mod.InitEffect{ .story = .{ .set = true, .index = 21, .mask = 2 } }, init.effects.items[1]);
    try std.testing.expectEqualDeep(types_mod.InitEffect{ .story = .{ .set = false, .index = 21, .mask = 8 } }, init.effects.items[2]);
}

test "input-triggered movement remains an ordinary program" {
    var source = [_]u8{ 0x0B, 14, 14, 0x0C, 8, 8, 6, 0, 0, 0x32, 0x80, 1, 2, 5, 0x33, 0xFD };
    const track: region.Entity = .{ .id = 0, .flags = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, 0, 9 } };
    try std.testing.expect(initializers_mod.presentationOnlyInitializer(&source, track));
    source[6..9].* = .{ 4, 2, 6 }; // A pressed direction starts the track.
    try std.testing.expect(!initializers_mod.presentationOnlyInitializer(&source, track));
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
    const commands = compiled.program.commands;
    try std.testing.expectEqual(@as(usize, 4), commands.len);
    try std.testing.expectEqual(@as(i64, 3), commands[0].value.target.?);
    try std.testing.expectEqualStrings("end_stream", @tagName(commands[2].value.kind));
    const target = commands[3].value;
    try std.testing.expectEqualStrings("target_room_4", target.destination.?);
    try std.testing.expectEqual(@as(i64, 184), target.x.?);
    try std.testing.expectEqual(@as(i64, 56), target.y.?);
    try std.testing.expectEqual(@as(i64, 1), target.world_point.?);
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
    var texts: TextList = .empty;
    var bindings = ItemBindings.init(allocator);
    try bindings.put(1, "test_item");
    const chest: Chest = .{ .item = 1, .flag = .{ 185, 4 } };
    const compiled = try compileChest(allocator, body, chest, &bindings, "test", 0, entity, "test_e00_interaction", &.{}, &texts);
    const commands = compiled.program.commands;
    try std.testing.expectEqual(@as(usize, 26), commands.len);
    try std.testing.expectEqual(@as(i64, 10), commands[0].value.failure_target.?);
    try std.testing.expectEqual(@as(i64, 24), commands[9].value.target.?);
    for ([_]usize{ 10, 24 }) |label| try std.testing.expectEqualStrings("label", @tagName(commands[label].value.kind));
    try std.testing.expectEqualStrings("test_txt_0", commands[3].value.text.?);
    try std.testing.expectEqualStrings("test_txt_0", commands[13].value.text.?);
    try std.testing.expectEqualStrings("test_txt_1", commands[19].value.text.?);
    try std.testing.expectEqualStrings("hero", compiled.anchors[0].actor.?);
    try std.testing.expectEqual(@as(i32, 64), compiled.anchors[2].point.?.x);
    _ = try compileChest(allocator, body, chest, &bindings, "test", 1, entity, "test_e01_interaction", &.{}, &texts);
    try std.testing.expectEqual(@as(usize, 2), texts.rows.items.len);
    try std.testing.expectEqual(@as(usize, 2), texts.rows.items[0].tokens.len);
    std.mem.writeInt(u16, body[target + 0x1C ..][0..2], 0x1000, .little);
    const antique = try acquisitionTokens(allocator, body, 1);
    try std.testing.expectEqual(@as(usize, 1), antique.len);
    try std.testing.expectEqualStrings("b", antique[0].text.?);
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
    try std.testing.expectEqual(@as(usize, 7), tokens.len);
    try std.testing.expectEqualStrings("V", tokens[0].text.?);
    try std.testing.expectEqualStrings("a", tokens[6].text.?);
}

test "story interaction lowers source bit set and stream end" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const data = [_]u8{ 0x09, 194, 4, 0xFD };
    const entity = region.Entity{ .id = 0, .flags = 2, .x_half = 20, .y_half = 9, .stream_offsets = .{ null, null, 0 } };
    const empty: []const Term = &.{};
    const compiled = try compileStoryProgram(arena.allocator(), &data, 5, entity, "ve3_room_1_e05_interaction", empty, &.{}, .interaction, false);
    const commands = compiled.program.commands;
    try std.testing.expectEqual(@as(usize, 2), commands.len);
    try std.testing.expectEqualStrings("story_or", @tagName(commands[0].value.kind));
    const flag = commands[0].value.flag.?;
    try std.testing.expectEqualStrings("scenario_0194", flag.id);
    try std.testing.expectEqual(@as(i64, 4), flag.mask);
    try std.testing.expectEqualStrings("end_stream", @tagName(commands[1].value.kind));
}

test "ordinary story program lowers area request and bit clear" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const data = [_]u8{ 0x41, 0x21, 0x29, 45, 8, 0xFD };
    const entity = region.Entity{ .id = 100, .flags = 3, .x_half = 29, .y_half = 23, .stream_offsets = .{ null, null, 0 } };
    const empty: []const Term = &.{};
    const compiled = try compileStoryProgram(arena.allocator(), &data, 5, entity, "vb5c1_room_1_e05_ordinary", empty, &.{}, .none, true);
    const commands = compiled.program.commands;
    try std.testing.expectEqual(@as(usize, 2), commands.len);
    try std.testing.expectEqualStrings("story_andnot", @tagName(commands[0].value.kind));
    const flag = commands[0].value.flag.?;
    try std.testing.expectEqualStrings("scenario_0045", flag.id);
    try std.testing.expectEqual(@as(i64, 8), flag.mask);
    try std.testing.expectEqual(ProgramTrigger.none, compiled.program.trigger);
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
    const commands = compiled.program.commands;
    try std.testing.expectEqual(@as(usize, 1), commands.len);
    try std.testing.expectEqualStrings("room_transition", @tagName(commands[0].value.kind));
    try std.testing.expectEqualStrings("ve2_room_8", commands[0].value.destination.?);
    try std.testing.expectEqual(@as(i64, 536), commands[0].value.x.?);
    try std.testing.expectEqual(@as(i64, 488), commands[0].value.y.?);
}

test "VA7 money chest retains its selection, reward text and command order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const data = [_]u8{ 8, 0xAA, 0x10, 6, 8, 0xAA, 0x10, 5, 6, 0x09, 0xAA, 0x10, 0x41, 0x74, 0x4C, 3, 0, 10, 0, 0x02, 0x0C, 0x46, 0xFD };
    const entity = region.Entity{ .id = 0, .flags = 0x20, .x_half = 21, .y_half = 16, .stream_offsets = .{ 0, 4, 9 } };
    const empty: []const Term = &.{};
    var texts: TextList = .empty;
    const selection = [_]field_ast.Selection{.{ .kind = .hero_x_inclusive, .min = 20, .max = 22 }};
    const compiled = try compileMoneyChest(arena.allocator(), discoveredMoneyChest(&data, entity).?, "va7_room_4", 1, entity, "va7_room_4_e01_interaction", empty, &selection, &texts);
    try std.testing.expectEqualSlices(field_ast.Selection, &selection, compiled.program.selection);
    const commands = compiled.program.commands;
    try std.testing.expectEqual(@as(usize, 10), commands.len);
    try std.testing.expectEqualStrings("story_or", @tagName(commands[0].value.kind));
    try std.testing.expectEqualStrings("money_edit", @tagName(commands[1].value.kind));
    try std.testing.expectEqual(@as(i64, 3), commands[1].value.parameter.?);
    try std.testing.expectEqual(@as(i64, 1000), commands[1].value.amount.?);
    try std.testing.expectEqualStrings("open_box", @tagName(commands[2].value.kind));
    try std.testing.expectEqualStrings("wait_event_flags_low2", @tagName(commands[8].value.kind));
    const anchor = compiled.anchors[0];
    try std.testing.expectEqual(@as(u16, 2), anchor.command);
    const text_row = texts.rows.items[0];
    try std.testing.expectEqualStrings("va7_room_4_txt_0", text_row.id);
    try std.testing.expectEqual(@as(usize, 19), text_row.tokens.len);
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
    const commands = compiled.program.commands;
    try std.testing.expectEqual(@as(usize, 1), commands.len);
    try std.testing.expectEqualStrings("room_transition", @tagName(commands[0].value.kind));
    try std.testing.expectEqual(@as(i64, 536), commands[0].value.x.?);
    try std.testing.expectEqual(@as(i64, 488), commands[0].value.y.?);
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
    var texts: TextList = .empty;
    // A graph interaction in the same room may already have claimed the first ID.
    _ = try internBodyText(allocator, &texts, spec.id, try decodeTextTokens(allocator, &data, 64));
    const compiled = try compileConversation(allocator, &data, &.{}, record, spec, 2, entity, "va3_room_6_e02_interaction", empty, &.{}, .interaction, null, true, 48, 32, &bindings, &texts);
    const commands = compiled.program.commands;
    try std.testing.expectEqual(@as(usize, 9), commands.len);
    try std.testing.expectEqualStrings("open_box", @tagName(commands[0].value.kind));
    try std.testing.expectEqualStrings("wait_event_flags_low2", @tagName(commands[6].value.kind));
    try std.testing.expectEqualStrings("service", @tagName(commands[7].value.kind));
    try std.testing.expectEqual(@as(i64, 4), commands[7].value.selector.?);
    try std.testing.expectEqual(@as(i64, 5), commands[7].value.index.?);
    try std.testing.expectEqualStrings("end_stream", @tagName(commands[8].value.kind));
    try std.testing.expectEqualStrings("va3_room_6_txt_0", texts.rows.items[0].id);
    try std.testing.expectEqualStrings("va3_room_6_txt_1", texts.rows.items[1].id);
    try std.testing.expectEqualStrings(texts.rows.items[1].id, commands[2].value.text.?);
    const anchor = compiled.anchors[0];
    try std.testing.expectEqual(@as(u16, 0), anchor.command);
    try std.testing.expectEqual(@as(i32, 184), anchor.point.?.x);
    try std.testing.expectEqual(@as(i32, 152), anchor.point.?.y);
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
    var texts: TextList = .empty;
    const compiled = try compileConversation(allocator, &data, &.{}, record, spec, 2, entity, "vb1_room_2_e02_interaction", empty, &.{}, .interaction, null, true, 48, 32, &bindings, &texts);
    const commands = compiled.program.commands;
    try std.testing.expectEqual(@as(usize, 9), commands.len);
    try std.testing.expectEqualStrings("open_box", @tagName(commands[0].value.kind));
    try std.testing.expectEqualStrings("service", @tagName(commands[7].value.kind));
    data[81] = 1;
    try std.testing.expectError(error.UnsupportedScript, compileConversation(allocator, &data, &.{}, record, spec, 2, entity, "vb1_room_2_e02_interaction", empty, &.{}, .interaction, null, true, 48, 32, &bindings, &texts));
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
    var texts: TextList = .empty;
    const compiled = try compileOrdinaryDialogue(allocator, &data, spec, 0, entity, "vg1_room_1_e00_ordinary", empty, &selection, .{ .x = 112, .y = 96 }, 48, 32, &texts);
    const commands = compiled.program.commands;
    try std.testing.expectEqual(@as(usize, 11), commands.len);
    try std.testing.expectEqualStrings("story_or", @tagName(commands[0].value.kind));
    try std.testing.expectEqualStrings("delay", @tagName(commands[1].value.kind));
    try std.testing.expectEqual(@as(i64, 25), commands[1].value.updates.?);
    try std.testing.expectEqualStrings("open_box", @tagName(commands[2].value.kind));
    try std.testing.expectEqualStrings("wait_event_flags_low2", @tagName(commands[8].value.kind));
    try std.testing.expectEqualStrings("align_hero", @tagName(commands[9].value.kind));
    try std.testing.expectEqual(@as(i64, 112), commands[9].value.x.?);
    try std.testing.expectEqual(@as(i64, 96), commands[9].value.y.?);
    const anchor = compiled.anchors[0];
    try std.testing.expectEqual(@as(u16, 2), anchor.command);
    try std.testing.expectEqual(@as(i32, 120), anchor.point.?.x);
    try std.testing.expectEqual(@as(i32, 88), anchor.point.?.y);

    const body = data[entity.stream_offsets[2].?..][0..stream.len];
    std.mem.swap(u8, &body[15], &body[16]); // The low-bit wait must follow the box close.
    try std.testing.expectError(error.UnsupportedScript, compileOrdinaryDialogue(allocator, &data, spec, 0, entity, "vg1_room_1_e00_ordinary", empty, &selection, .{ .x = 112, .y = 96 }, 48, 32, &texts));
    try std.testing.expectEqual(1, texts.rows.items.len);
}
