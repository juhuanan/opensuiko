//! Native field-event packet compiler -- P3 semantic lowering.
//!
//! Qualified static conversations, service rooms, coordinate-triggered
//! doorways and local transitions are compiled from the disc plus decoded art
//! metadata and the shared item ledger. The compiler emits population packets, EventIR
//! programs, dialogue anchors, actor-art
//! references and all canonical content identities. Actor atlas rectangles
//! remain P4 output and are consumed as decoded metadata here.
//!
//! `make test-native-content` verifies the pinned compiled field packet.

const std = @import("std");
const zon_load = @import("zon_load");
const catalog_reader = @import("catalog.zig");
const collision = @import("field_collision.zig");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const items = @import("items.zig");
const jukebox = @import("jukebox.zig");
const region = @import("region.zig");
const text = @import("text.zig");
const world_points = @import("world_points.zig");
const field_art = @import("field_art_input.zig");
const field_ast = @import("field_ast.zig");
const graph_text = @import("field_graph_text.zig");
const TownScene = @import("field_town_scenes.zig").Scene;
const callback_scenes = @import("field_callback_scenes.zig");
const CallbackScene = callback_scenes.Scene;
const choreography = @import("field_graph_choreography.zig");
const field_queries = @import("field_queries.zig");
const command_builder = @import("field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const CommandList = std.ArrayList(CommandBuilder);
const CommandKind = field_ast.CommandKind;
const ServiceKind = @typeInfo(@FieldType(field_ast.Command, "facility")).optional.child;
const WaitBuilder = command_builder.Record(field_ast.Wait);
const AreaAction = @typeInfo(@FieldType(field_ast.Command, "area")).optional.child;
const AreaBuilder = command_builder.Record(AreaAction);
const InventoryBuilder = command_builder.Record(field_ast.InventoryEdit);
const CameraRequest = @typeInfo(@FieldType(field_ast.Command, "push")).optional.child;
const messages = @import("field_message.zig");
const TextRef = messages.OverlayRef;
const readTextRef = messages.readOverlay;
const takeRef = messages.takeOverlay;
const areaTextOffset = messages.areaTextOffset;
const room_dialogue = @import("field_dialogue_pool.zig");
const DialogueData = room_dialogue.DialogueData;
const DialogueImage = room_dialogue.DialogueImage;
const DialogueSpeaker = room_dialogue.DialogueSpeaker;
const DialogueAnchor = room_dialogue.DialogueAnchor;
const DialogueAnchors = room_dialogue.DialogueAnchors;
const EventText = room_dialogue.EventText;
const TextList = room_dialogue.TextList;
const DialogueImages = room_dialogue.DialogueImages;
const DialogueSpeakers = room_dialogue.DialogueSpeakers;
const dialogueTexts = room_dialogue.dialogueTexts;
const dialogueIdentityField = room_dialogue.dialogueIdentityField;
const internBodyText = room_dialogue.internBodyText;
const appendBoxDialogue = room_dialogue.appendBoxDialogue;
const DialoguePool = room_dialogue.DialoguePool;
const tokens_mod = @import("field_tokens.zig");
const decodeTextTokens = tokens_mod.decodeTextTokens;
const normalizeMenuText = tokens_mod.normalizeMenuText;
const mergeGraphMenu = tokens_mod.mergeGraphMenu;
const graphSpace = tokens_mod.graphSpace;
const speakerName = tokens_mod.speakerName;
const speakerTokens = tokens_mod.speakerTokens;
const pred_mod = @import("field_predicates.zig");
const Term = pred_mod.Term;
const TermKind = pred_mod.TermKind;
const CoordinateAxis = pred_mod.CoordinateAxis;
const Predicate = pred_mod.Predicate;
const CoordinateRange = pred_mod.CoordinateRange;
const storyFlagTyped = pred_mod.storyFlagTyped;
const decodePredicate = pred_mod.decodePredicate;
const decodePredicateProjected = pred_mod.decodePredicateProjected;
const predicateRange = pred_mod.predicateRange;
const selectionRange = pred_mod.selectionRange;
const conditionTerms = pred_mod.conditionTerms;
const selectionTerms = pred_mod.selectionTerms;
const selectionTermsProjected = pred_mod.selectionTermsProjected;
const recordStoryFlag = pred_mod.recordStoryFlag;
const recordStoryIndices = pred_mod.recordStoryIndices;
const hasInteraction = pred_mod.hasInteraction;
const extendedPopulation = pred_mod.extendedPopulation;
const world_maps = @import("world_maps.zig");
const runtime_field = @import("field");
const runtime_events = @import("field_events");
const event_schema = @import("event_runtime").schema;

const overlay_base: u32 = 0x80010000;
comptime {
    _ = runtime_field.Package;
    _ = runtime_events.BattleRooms.Packet;
}
const pad_direction_masks = [4]u16{ 0x1000, 0x2000, 0x4000, 0x8000 };

fn teoDuelRoom(room: []const u8) bool {
    return std.mem.eql(u8, room, "vb7d_room_0") or std.mem.eql(u8, room, "vb7d_room_1");
}

fn teoDuelSource(data: []const u8, main_body: []const u8, number: u8, entries: []const catalog_reader.CatalogEntry) !bool {
    // Pin the staging and action streams, entity records and overlay
    // callback imports together: only this projection omits the pumps.
    if (number > 1 or !std.mem.eql(u8, &identity.sha256Hex(data), "513af742c3525ed14ac6bfdf1be7cfa79e21cf35f9af7b88bda495a9384b8ec3")) return false;
    const wrapper = (try graphCallback(data, 3 + number)) orelse return false;
    if (wrapper != @as(usize, if (number == 0) 0x130 else 0x194)) return false;
    // The directory displacement in the wrapper selects group-zero
    // entry 4 (Pahn) or 5 (Hero). Match its loader record to the disc catalog.
    const insn = try readU32(data, wrapper + 0x30);
    if (insn != @as(u32, if (number == 0) 0x8C440010 else 0x8C440014)) return false;
    const directory = try catalog_reader.vword(main_body, items.main_base, 0x8016B358);
    const module = try catalog_reader.vword(main_body, items.main_base, directory + (insn & 0xFFFF));
    const lba = try catalog_reader.vword(main_body, items.main_base, module + 4);
    const size = try catalog_reader.vword(main_body, items.main_base, module);
    const path = if (number == 0) "/PAN_TEO.BIN" else "/SHU_TEO.BIN";
    for (entries) |entry| {
        if (entry.dir or !std.mem.endsWith(u8, entry.path, path)) continue;
        if (entry.lba != lba or entry.size != size) return false;
        if (number == 0) return true;
        // Selector 0x0F increments the Hero's Soul Eater level.
        return try catalog_reader.vword(main_body, items.main_base, 0x800C1AFC) == 0x80141AC4 and
            callbackWords(main_body, 0x80141AC4 - items.main_base, &.{ 0x3C038017, 0x8C63A0E4, 0, 0x94620018, 0, 0x24420001, 0x08050713, 0xA4620018 });
    }
    return false;
}

const DirectWarp = struct {
    room: u8,
    x: u8,
    y: u8,
    point: ?u8 = null,
    local_prefix: u8 = 0,
    delay_ticks: u8 = 0,
    arrival: ?collision.Point = null,
};
const CrossExit = struct { destination: []const u8, warp: DirectWarp, alignment: collision.Point, flag: ?[2]u8 = null, spawn: ?collision.Point = null };
const WorldExit = struct {
    retained: ?collision.Point,
    flags: [4][2]u8 = undefined,
    flag_count: usize = 0,
};
const PointExit = struct { handoff: GraphHandoff, delay: u8 };
const MenuTarget = struct { destination: []const u8, spawn: collision.Point };
const FloorMenu = struct { text_offset: usize, targets: []const MenuTarget };

const BlockerTrace = struct {
    phase: []const u8 = "not_attempted",
    result: []const u8 = "rejected",
    entity: ?usize = null,
    pc: ?usize = null,
    opcode: ?u8 = null,
    related_entity: ?usize = null,
    detail: []const u8 = "",

    fn locate(self: *BlockerTrace, phase: []const u8, entity: ?usize, pc: ?usize, opcode: ?u8) void {
        self.* = .{ .phase = phase, .entity = entity, .pc = pc, .opcode = opcode };
    }

    fn emit(self: BlockerTrace, room: []const u8, route: []const u8) void {
        std.debug.print("field-blocker\t{s}\t{s}\t{s}\t{s}\t{?d}\t{?d}\t{?d}\t{?d}\t{s}\n", .{
            room, route, self.phase, self.result, self.entity, self.pc, self.opcode, self.related_entity, self.detail,
        });
    }

    fn candidateFailed(self: *BlockerTrace, err: anyerror, required: bool) !void {
        if (required or err == error.OutOfMemory) return err;
        self.result = @errorName(err);
    }

    fn reject(trace: ?*BlockerTrace, reason: []const u8) bool {
        if (trace) |entry| entry.result = reason;
        return false;
    }
};

const SimpleInteraction = enum { dialogue, service };

/// Room-wide permissions and source records established during qualification.
const RoomGraph = struct {
    const Feature = enum {
        scenery,
        toran_welcome_hall,
        gregminster_opening,
        customization,
        teleport,
        closed_inn,
        keyaki,
        departure,
        counter,
        temporary,
        reserve_growth,
        chests,
        rikon,
        currency_chest,
        money_chest,
        party_departure,
        recovery,
        gate_reset,
        count_join,
        count_reward,
        fade_placement,
        town_recruit_scene,
        audience,
        town_performance,
        party_reunion,
        harbor_briefing,
        dock_upgrade,
        manor_recruit,
        palace_library,
        mansion_reunion,
        night_inn,
        manor_inn,
        kirinji_reward,
        kouan_rescue,
        mina_dance,
        hideout_raid,
        castle_muster,
        capital_departure,
        later_castle,
        founding_council,
        checkpoint_departure,
        warriors_house,
        valeria_return,
        toran_departure,
        dragon_return,
        milich_town,
        placed_fade_recruit,
        seifu,
        vz1_delay_only,
    };

    const Mode = enum { none, dialogue, motion };

    mode: Mode = .none,
    features: std.EnumSet(Feature) = .empty,
    owners: []const ?usize = &.{},
    scenery_scene: ?SceneryScene = null,
    crystal_gifts: ?CrystalGifts = null,
    staged_chest: ?StagedChest = null,
    relocation: ?SceneryRelocation = null,
    hydra_return: ?collision.Point = null,
    flagged_scene: ?FlaggedScene = null,
    battle_directory: ?usize = null,
    track_battle_directory: ?usize = null,
    linear_spatial_reply: ?LinearSpatialReply = null,
    recruit_conversation: ?RecruitConversation = null,
    ordinary_cast_scene: ?OrdinaryCastScene = null,
    guarded_choices: ?GuardedChoices = null,
    guarded_challenge: ?usize = null,
    gate: ?SceneryGate = null,
    service_extents: ServiceExtents = .{},
    handoffs: []const GraphHandoff = &.{},
    party_ids: []const ?[]const u8 = &.{},

    fn has(self: *const RoomGraph, feature: Feature) bool {
        return self.features.contains(feature);
    }

    fn battleDirectoryFor(self: *const RoomGraph, data: []const u8, entities: []const region.Entity, scenes: []const ?CallbackScene, index: usize) ?usize {
        if (self.has(.kouan_rescue) and (index == 13 or index == 14)) return self.battle_directory;
        if ((self.staged_chest == .golem and index == 3) or (self.staged_chest == .neclord and index == 9)) return self.track_battle_directory;
        if (self.guarded_choices == .challenge and index == 3) return self.guarded_challenge;

        const entity = entities[index];
        const tail = sourceTail(data, entity.stream_offsets[2]);
        const flagged = flaggedScene(data, entity);
        if (flagged == .scripted_battle or flagged == .chest_with_battle or
            (self.has(.toran_departure) and toranDeparturePhase(tail) == .fight) or
            gregminsterReturnPhase(tail) == .fight or scenes[index] == .castle_battle or
            scenes[index] == .castle_rescue_battle or scenes[index] == .kirov_battle or
            ruinedCapitalBattle(entity, tail)) return self.battle_directory;

        const directory = self.track_battle_directory orelse return null;
        const terminal_battle = if (self.has(.chests))
            terminalChestBattleSource(data, entities, index) != null
        else
            terminalTrackBattleSource(data, entities, scenes, index);
        return if (terminal_battle) directory else null;
    }
};

const RoomSpec = struct {
    graph: RoomGraph = .{},
    room_scene: ?CallbackScene = null,
    entity_scenes: ?[]const ?CallbackScene = null,
    /// Graphs visited by the general qualifier, indexed by source entity.
    qualified_actions: []const ?QualifiedAction = &.{},
    wheel: ?WheelMedia = null,
    file: []const u8,
    number: u8,
    id: []const u8,
    trace: ?*BlockerTrace = null,
    kind: enum { conversation, speaker_conversation, service, conversation_service, money_chest, doorway, story_interaction, mixed_story, transition, transition_conversation, ordinary_dialogue_transition, conversation_transition, chest_transition, cross_transition, floor_menu, local_choice_transition, boat_choice },
    simple_composition: ?SimpleInteraction = null,
    camera_composition: bool = false,
    scene_initializers: []const []const InitEffect = &.{},
    staged_actors: []const bool = &.{},
    camera_transfer: ?CameraTransfer = null,
    world_exits: []const ?WorldExit = &.{},
    point_exits: []const ?PointExit = &.{},
    fixed_dice_target: ?MenuTarget = null,
    /// Doorway, mixed-service, speaker, story and transition packets compile
    /// only qualified source entities; other records remain source-only.
    qualified_entity: u8 = 255,
    /// Mixed rooms may qualify several source records in stable source order.
    qualified_entities: []const u8 = &.{},
    /// Same-overlay destination used to validate local-warp spawn cells.
    transition_room: u8 = 255,
    transition_destination: []const u8 = "",
    /// Null entries are not exits.
    direct_warps: []const ?DirectWarp = &.{},
    /// Terminal exits discovered alongside explicitly qualified dialogue.
    companion_warps: []const ?DirectWarp = &.{},
    companion_cross: []const ?CrossExit = &.{},
    companion_departure: ?DepartureSource = null,
    companion_arrivals: []const ?ScriptedArrival = &.{},
    cross_exits: []const ?CrossExit = &.{},
    floor_menus: []const FloorMenu = &.{},
    local_choice: ?struct { entity: usize, menu: LocalChoice } = null,
    recruit_offer: ?struct { entity: usize, offer: RecruitOffer } = null,
    recruit_reply: ?usize = null,
    standalone_service: ?usize = null,
    recruit_shop_dialogue: ?usize = null,
    shared_shop: []const ?SharedShopEvent = &.{},
    shop_character: u8 = 0,
    shop_owner: ?usize = null,
    boat: ?struct { index: usize, menu: BoatChoice, target: MenuTarget, alignment: collision.Point } = null,
    founding_overnight: bool = false,
    founding_prison_grants: bool = false,
    facilities: FacilitySet = .{},
    /// Entity lowered as the ordinary dialogue program in a mixed room.
    dialogue_entity: u8 = 255,
    /// Entity lowered as a service inside a conversation/transition room.
    service_entity: u8 = 255,
    /// Source actor selector on the omitted service descriptor transition.
    service_descriptor_selector: u8 = 0,

    fn setGraph(self: *RoomSpec, mode: RoomGraph.Mode, warps: []const ?DirectWarp, owners: []const ?usize) void {
        self.kind = .local_choice_transition;
        self.graph.mode = mode;
        self.direct_warps = warps;
        self.graph.owners = owners;
    }
};

fn hasQualifiedEntity(spec: RoomSpec, index: usize) bool {
    if (spec.qualified_entities.len > 0) {
        for (spec.qualified_entities) |entity_index| if (entity_index == index) return true;
        return false;
    }
    return index == spec.qualified_entity;
}

fn qualifiesEntity(spec: RoomSpec, index: usize, interaction: bool) bool {
    if (spec.kind == .boat_choice) return !interaction;
    if (spec.direct_warps.len != 0)
        return if (interaction) hasQualifiedEntity(spec, index) else spec.direct_warps[index] != null;
    return switch (spec.kind) {
        .floor_menu => !interaction and index < spec.floor_menus.len,
        .boat_choice => unreachable,
        .doorway => hasQualifiedEntity(spec, index) and !interaction,
        .conversation_service, .money_chest, .speaker_conversation, .story_interaction => hasQualifiedEntity(spec, index) and interaction,
        .mixed_story, .transition_conversation, .ordinary_dialogue_transition, .conversation_transition, .chest_transition, .cross_transition, .local_choice_transition => hasQualifiedEntity(spec, index),
        .transition => hasQualifiedEntity(spec, index) and !interaction,
        .service => if (spec.qualified_entity == 255) interaction else index == spec.qualified_entity and interaction,
        .conversation => interaction,
    };
}

/// Python's population rule: an interaction without character-construction
/// flag 0x101 is an event prop even when its raw ID is nonzero. A null
/// classifier on a constructed actor record is an inherited reservation.
fn isCharacterRecord(entity: region.Entity, interaction: bool) bool {
    if (entity.id == 0) return false;
    if (interaction and entity.flags & 0x101 == 0) return false;
    if (entity.flags & 0x101 != 0 and entity.stream_offsets[0] == null) return false;
    return true;
}

const room_specs = [_]RoomSpec{
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 3, .id = "va3_room_3", .kind = .conversation },
    .{ .file = "DATA/02_AREA.B/VB5AB.BIN", .number = 2, .id = "vb5ab_room_2", .kind = .conversation },
    .{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 1, .id = "vc2_room_1", .kind = .conversation },
    .{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 2, .id = "vc2_room_2", .kind = .transition, .qualified_entity = 0, .transition_room = 0, .transition_destination = "vc2_room_0" },
    .{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 11, .id = "vc2_room_11", .kind = .conversation },
    .{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 3, .id = "vc2_room_3", .kind = .conversation },
    .{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 4, .id = "vc2_room_4", .kind = .service, .qualified_entity = 2 },
    .{ .file = "DATA/06_AREA.C/VC4.BIN", .number = 2, .id = "vc4_room_2", .kind = .conversation },
    .{ .file = "DATA/06_AREA.C/VC4.BIN", .number = 3, .id = "vc4_room_3", .kind = .conversation },
    .{ .file = "DATA/06_AREA.C/VC4.BIN", .number = 4, .id = "vc4_room_4", .kind = .conversation },
    .{ .file = "DATA/15_AREA.Z/VZ3.BIN", .number = 1, .id = "vz3_room_1", .kind = .conversation },
    .{ .file = "DATA/15_AREA.Z/VAC.BIN", .number = 11, .id = "vac_room_11", .kind = .conversation_transition, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vac_room_0" },
    .{ .file = "DATA/07_AREA.D/VD2.BIN", .number = 3, .id = "vd2_room_3", .kind = .service },
    .{ .file = "DATA/10_AREA.G/VG1.BIN", .number = 3, .id = "vg1_room_3", .kind = .service },
    .{ .file = "DATA/10_AREA.G/VG1.BIN", .number = 4, .id = "vg1_room_4", .kind = .conversation_transition, .qualified_entities = &.{ 1, 2 }, .service_entity = 1, .transition_room = 0, .transition_destination = "vg1_room_0" },
    .{ .file = "DATA/01_AREA.A/VA2.BIN", .number = 5, .id = "va2_room_5", .kind = .service },
    .{ .file = "DATA/01_AREA.A/VA2.BIN", .number = 6, .id = "va2_room_6", .kind = .conversation_transition, .qualified_entities = &.{ 0, 1, 2, 3 }, .service_entity = 3, .service_descriptor_selector = 1, .transition_room = 0, .transition_destination = "va2_room_0" },
    .{ .file = "DATA/15_AREA.Z/VZ2.BIN", .number = 6, .id = "vz2_room_6", .kind = .conversation_transition, .qualified_entities = &.{ 0, 1, 2, 3 }, .service_entity = 3, .service_descriptor_selector = 1, .transition_room = 0, .transition_destination = "vz2_room_0" },
    .{ .file = "DATA/01_AREA.A/VA2.BIN", .number = 2, .id = "va2_room_2", .kind = .conversation },
    .{ .file = "DATA/01_AREA.A/VA8.BIN", .number = 5, .id = "va8_room_5", .kind = .doorway, .qualified_entity = 4 },
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 4, .id = "va3_room_4", .kind = .conversation_service, .qualified_entity = 2 },
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 8, .id = "va3_room_8", .kind = .conversation },
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 9, .id = "va3_room_9", .kind = .conversation },
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 5, .id = "va3_room_5", .kind = .conversation_service, .qualified_entity = 2 },
    .{ .file = "DATA/02_AREA.B/VB5A1.BIN", .number = 2, .id = "vb5a1_room_2", .kind = .speaker_conversation, .qualified_entity = 2 },
    .{ .file = "DATA/02_AREA.B/VB5AG.BIN", .number = 1, .id = "vb5ag_room_1", .kind = .conversation },
    .{ .file = "DATA/08_AREA.E/VE3.BIN", .number = 1, .id = "ve3_room_1", .kind = .story_interaction, .qualified_entity = 5 },
    .{ .file = "DATA/02_AREA.B/VB5C1.BIN", .number = 1, .id = "vb5c1_room_1", .kind = .mixed_story, .qualified_entities = &.{ 3, 4, 5 } },
    .{ .file = "DATA/08_AREA.E/VE2.BIN", .number = 11, .id = "ve2_room_11", .kind = .transition_conversation, .qualified_entities = &.{ 0, 1, 2 }, .transition_room = 8, .transition_destination = "ve2_room_8" },
    .{ .file = "DATA/01_AREA.A/VAA.BIN", .number = 9, .id = "vaa_room_9", .kind = .transition, .qualified_entity = 0, .transition_room = 8, .transition_destination = "vaa_room_8" },
    .{ .file = "DATA/01_AREA.A/VA7.BIN", .number = 4, .id = "va7_room_4", .kind = .money_chest, .qualified_entity = 1 },
    .{ .file = "DATA/10_AREA.G/VG1.BIN", .number = 1, .id = "vg1_room_1", .kind = .ordinary_dialogue_transition, .qualified_entities = &.{ 0, 1 }, .transition_room = 0, .transition_destination = "vg1_room_0", .dialogue_entity = 0 },
    .{ .file = "DATA/01_AREA.A/VA1.BIN", .number = 14, .id = "va1_room_14", .kind = .conversation_transition, .qualified_entities = &.{ 0, 1, 2 }, .transition_room = 0, .transition_destination = "va1_room_0" },
    .{ .file = "DATA/01_AREA.A/VA1.BIN", .number = 15, .id = "va1_room_15", .kind = .conversation },
    .{ .file = "DATA/01_AREA.A/VA1.BIN", .number = 11, .id = "va1_room_11", .kind = .conversation_transition, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "va1_room_0" },
    .{ .file = "DATA/07_AREA.D/VD3.BIN", .number = 2, .id = "vd3_room_2", .kind = .conversation_transition, .qualified_entities = &.{ 0, 1, 2 }, .service_entity = 1, .transition_room = 0, .transition_destination = "vd3_room_0" },
    .{ .file = "DATA/01_AREA.A/VA1.BIN", .number = 13, .id = "va1_room_13", .kind = .transition, .qualified_entity = 0, .transition_room = 0, .transition_destination = "va1_room_0" },
    .{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 7, .id = "vc2_room_7", .kind = .transition, .qualified_entity = 0, .transition_room = 6, .transition_destination = "vc2_room_6" },
    .{ .file = "DATA/15_AREA.Z/VAC.BIN", .number = 13, .id = "vac_room_13", .kind = .transition, .qualified_entity = 0, .transition_room = 0, .transition_destination = "vac_room_0" },
    .{ .file = "DATA/15_AREA.Z/VZ3.BIN", .number = 8, .id = "vz3_room_8", .kind = .transition, .qualified_entity = 0, .transition_room = 0, .transition_destination = "vz3_room_0" },
    .{ .file = "DATA/01_AREA.A/VA1.BIN", .number = 8, .id = "va1_room_8", .kind = .conversation_transition, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "va1_room_0" },
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 6, .id = "va3_room_6", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "va3_room_0" },
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 7, .id = "va3_room_7", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "va3_room_0" },
    .{ .file = "DATA/02_AREA.B/VB1.BIN", .number = 2, .id = "vb1_room_2", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb1_room_0" },
    .{ .file = "DATA/02_AREA.B/VB2.BIN", .number = 1, .id = "vb2_room_1", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb2_room_0" },
    .{ .file = "DATA/06_AREA.C/VC4.BIN", .number = 5, .id = "vc4_room_5", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 1, .transition_destination = "vc4_room_1" },
    .{ .file = "DATA/06_AREA.C/VC4.BIN", .number = 6, .id = "vc4_room_6", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 1, .transition_destination = "vc4_room_1" },
    .{ .file = "DATA/15_AREA.Z/VAC.BIN", .number = 8, .id = "vac_room_8", .kind = .conversation_transition, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vac_room_0" },
    .{ .file = "DATA/02_AREA.B/VB3.BIN", .number = 3, .id = "vb3_room_3", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb3_room_0" },
    .{ .file = "DATA/06_AREA.C/VC4.BIN", .number = 7, .id = "vc4_room_7", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 1, .transition_destination = "vc4_room_1" },
    .{ .file = "DATA/15_AREA.Z/VZ3.BIN", .number = 4, .id = "vz3_room_4", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vz3_room_0" },
    .{ .file = "DATA/02_AREA.B/VB2.BIN", .number = 4, .id = "vb2_room_4", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb2_room_0" },
    .{ .file = "DATA/02_AREA.B/VB2.BIN", .number = 7, .id = "vb2_room_7", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb2_room_0" },
    .{ .file = "DATA/02_AREA.B/VB3.BIN", .number = 4, .id = "vb3_room_4", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb3_room_0" },
};

pub const Error = error{
    SourceShort,
    PointerOutsideSource,
    CatalogRowMissing,
    ArtClipMissing,
    PortraitMissing,
    UnsupportedSpeaker,
    UnsupportedRoom,
    UnsupportedPredicate,
    UnsupportedScript,
    MissingText,
    InvalidText,
    InvalidService,
    OutOfMemory,
};

fn readU16(data: []const u8, offset: usize) !u16 {
    if (offset + 2 > data.len) return error.SourceShort;
    return std.mem.readInt(u16, data[offset..][0..2], .little);
}

fn readU32(data: []const u8, offset: usize) !u32 {
    if (offset + 4 > data.len) return error.SourceShort;
    return std.mem.readInt(u32, data[offset..][0..4], .little);
}

fn pointerAt(data: []const u8, offset: usize) !?usize {
    const address = try readU32(data, offset);
    if (address < overlay_base) return null;
    const target: usize = @intCast(address - overlay_base);
    if (target >= data.len) return null;
    return target;
}

fn catalogSource(entries: []const catalog_reader.CatalogEntry, path: []const u8) !SourceExtent {
    for (entries) |entry| {
        if (!entry.dir and std.mem.eql(u8, entry.path, path)) return .{ .lba = entry.lba, .size = entry.size };
    }
    return error.CatalogRowMissing;
}

const TokenList = std.ArrayList(field_ast.Token);

const Compiled = struct {
    program: ProgramBuild,
    anchors: []const DialogueAnchor,
};

const EventProgram = std.meta.Child(@FieldType(EventContent, "programs"));
const ProgramTrigger = @FieldType(EventProgram, "trigger");
const EventPrograms = std.ArrayList(ProgramBuild);
const ProgramBuild = struct {
    id: []const u8,
    entry: @FieldType(EventProgram, "entry") = .ordinary,
    entity: u8,
    trigger: ProgramTrigger,
    conditions: []const field_ast.Condition,
    selection: []const field_ast.Selection,
    commands: []const CommandBuilder,
    owner_actor: ?[]const u8 = null,
    owner_actors: ?[]const []const u8 = null,

    fn finish(self: ProgramBuild, allocator: std.mem.Allocator) !EventProgram {
        const commands = try allocator.alloc(field_ast.Command, self.commands.len);
        for (self.commands, commands) |builder, *out| out.* = builder.value;
        return .{
            .id = self.id,
            .entry = self.entry,
            .entity = self.entity,
            .trigger = self.trigger,
            .conditions = self.conditions,
            .selection = self.selection,
            .commands = commands,
            .owner_actor = self.owner_actor,
            .owner_actors = self.owner_actors,
        };
    }
};

fn makeProgram(allocator: std.mem.Allocator, id: []const u8, index: usize, trigger: ProgramTrigger, conditions: []const Term, selection: []const field_ast.Selection, commands: CommandList) !ProgramBuild {
    const guards = try allocator.alloc(field_ast.Condition, conditions.len);
    for (conditions, guards) |term, *guard| guard.* = .{
        .kind = switch (term.kind) {
            .story_mask_set => .story_mask_set,
            .story_mask_clear => .story_mask_clear,
            else => return error.UnsupportedPredicate,
        },
        .flag = term.flag orelse return error.UnsupportedPredicate,
    };
    return .{
        .id = id,
        .entity = @intCast(index),
        .trigger = trigger,
        .conditions = guards,
        .selection = try allocator.dupe(field_ast.Selection, selection),
        .commands = commands.items,
    };
}

const command = command_builder.command;

fn auxiliaryPartyCommand(args: []const u8) !CommandBuilder {
    if (args.len != 2) return error.UnsupportedScript;
    const kind: @FieldType(AreaAction, "kind") = if (args[0] == 0) .auxiliary_party_add else .auxiliary_party_remove;
    var cmd = command(.area_action);
    cmd.setRecord(.area, AreaBuilder.from(.{ .kind = kind, .character = args[1] }));
    return cmd;
}

fn recruitFlagCommand(args: []const u8) !CommandBuilder {
    if (args.len == 1 and args[0] < 108) return .from(.{ .kind = .recruit_toggle, .index = args[0] });
    if (args.len == 2 and args[0] == 0xFF and args[1] < 108)
        return .from(.{ .kind = .recruit_toggle, .index = args[1], .mask = 1 });
    return error.UnsupportedScript;
}

fn storyFlagEdit(allocator: std.mem.Allocator, edit: enum { set, clear }, index: u8, mask: u8) !CommandBuilder {
    return .from(.{ .kind = if (edit == .set) CommandKind.story_or else CommandKind.story_andnot, .flag = try storyFlagTyped(allocator, index, mask) });
}

fn storyFlagCommand(allocator: std.mem.Allocator, row: region.EventRow) !CommandBuilder {
    if ((row.op != 0x09 and row.op != 0x29) or row.operands.len != 2) return error.UnsupportedScript;
    return storyFlagEdit(allocator, if (row.op == 0x09) .set else .clear, row.operands[0], row.operands[1]);
}

// MAIN's 4C handler reads the amount from the instruction itself. A balance
// predicate can live on the actor, on a preceding branch, or nowhere at all.
fn fieldMoneyCommand(args: []const u8) !CommandBuilder {
    if (args.len < 2) return error.UnsupportedScript;
    const amount: u32 = switch (args[0]) {
        0 => if (args[1] == 0 and args.len == 3) @as(u32, args[2]) * 10000 else if (args[1] != 0 and args.len == 2) @as(u32, args[1]) * 100 else return error.UnsupportedScript,
        1 => if (args.len == 2) @as(u32, args[1]) * 100 else return error.UnsupportedScript,
        3 => if (args.len == 4) args[1] + @as(u32, args[2]) * 100 + @as(u32, args[3]) * 10000 else return error.UnsupportedScript,
        else => return error.UnsupportedScript,
    };
    return .from(.{ .kind = .money_edit, .parameter = args[0], .amount = amount });
}

/// Lower the shared `0x43` service selectors. Selector 3 resolves its limit
/// byte through the argument/context table; selector 2 maps shop stock through
/// the canonical item ledger. Selectors 4/5 carry their source index directly.
fn serviceCommand(allocator: std.mem.Allocator, data: []const u8, selector: u8, index: u8, bindings: *const ItemBindings) !CommandBuilder {
    if (selector < 2 or selector > 5) return error.InvalidService;
    var resolved_index = index;
    if (selector == 3) {
        const root = (try pointerAt(data, 0)) orelse return error.InvalidService;
        const arguments = (try pointerAt(data, root + 16)) orelse return error.InvalidService;
        const context = (try pointerAt(data, arguments + 12 + 4 * @as(usize, index))) orelse return error.InvalidService;
        const limit = (try pointerAt(data, context)) orelse return error.InvalidService;
        if (limit >= data.len or data[limit] == 0) return error.InvalidService;
        resolved_index = data[limit];
    }
    var cmd = command(.service);
    cmd.set(.selector, selector);
    cmd.set(.index, resolved_index);
    if (selector == 2) {
        const root = (try pointerAt(data, 0)) orelse return error.InvalidService;
        const arguments = (try pointerAt(data, root + 16)) orelse return error.InvalidService;
        const context = (try pointerAt(data, arguments + 12 + 4 * @as(usize, index))) orelse return error.InvalidService;
        const stock = (try pointerAt(data, context)) orelse return error.InvalidService;
        var shop_items: std.ArrayList([]const u8) = .empty;
        var cursor = stock;
        while (cursor < data.len and data[cursor] != 0) : (cursor += 1) {
            if (bindings.get(data[cursor])) |tag| try shop_items.append(allocator, tag);
        }
        if (cursor >= data.len) return error.InvalidService;
        cmd.set(.shop_items, shop_items.items);
    }
    return cmd;
}

fn conversationAnchor(entity: region.Entity, placed: bool, selection: []const field_ast.Selection, half_width: usize, half_height: usize) collision.Point {
    if (placed) return .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 };
    const width: i64 = @intCast(half_width);
    const height: i64 = @intCast(half_height);
    const x = if (selectionRange(selection, .hero_x_inclusive)) |range|
        std.math.clamp(@divTrunc(range.first + @min(range.last, width - 1), 2), 0, width - 1)
    else
        @divTrunc(width, 2);
    const y = if (selectionRange(selection, .hero_y_inclusive)) |range|
        std.math.clamp(@divTrunc(range.first + @min(range.last, height - 1), 2), 0, height - 1)
    else
        @divTrunc(height, 2);
    return .{ .x = x * 8, .y = y * 8 };
}

fn compileConversation(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, record: region.RoomRecord, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, program_trigger: ProgramTrigger, alignment: ?collision.Point, placed: bool, half_width: usize, half_height: usize, bindings: *const ItemBindings, texts: *TextList) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 128);
    var message: ?messages.Record = null;
    var ended = false;
    var leading_commands: CommandList = .empty;
    var tail_commands: CommandList = .empty;
    var story_count: usize = 0;
    var wait_event_count: usize = 0;
    var service_count: usize = 0;
    for (rows) |row| {
        if (row.op == 0xFD) {
            ended = true;
            break;
        }
        switch (row.op) {
            0x01, 0x02, 0x0C, 0x00, 0x03, 0x0F, 0x07, 0x0B, 0x11, 0x18, 0x1E, 0x20, 0x3E, 0x0D, 0x12 => {},
            0x09 => {
                if (spec.kind != .transition_conversation or message != null or row.operands.len < 2) return error.UnsupportedScript;
                story_count += 1;
                try leading_commands.append(allocator, try storyFlagCommand(allocator, row));
            },
            0x4C => {
                if (spec.kind != .transition_conversation or !std.mem.eql(u8, row.operands, &.{ 0, 0x32 })) return error.UnsupportedScript;
                try leading_commands.append(allocator, try fieldMoneyCommand(row.operands));
            },
            0x41 => {
                // Reference-parity exclusion: Python currently drops source
                // sound selector 0x74. This room is not behavior-complete.
                if (spec.kind != .transition_conversation or !std.mem.eql(u8, row.operands, &.{0x74})) return error.UnsupportedScript;
            },
            0x17 => {
                // Parity-only: source box 1/layout 0 is flattened to the
                // generated box 0/layout 0 dialogue lifecycle.
                if (spec.kind != .transition_conversation or !std.mem.eql(u8, row.operands, &.{0})) return error.UnsupportedScript;
            },
            0x04, 0x1C => {
                if (message != null) return error.UnsupportedScript;
                const ref = try messages.Reference.fromRow(row);
                message = try ref.englishRecord(data, record, main_body);
            },
            0x46 => {
                if ((spec.kind != .conversation_service and spec.kind != .transition_conversation) or message == null) return error.UnsupportedScript;
                wait_event_count += 1;
                try tail_commands.append(allocator, command(.wait_event_flags_low2));
            },
            0x43 => {
                if ((spec.kind != .conversation_service and spec.kind != .transition_conversation) or message == null or row.operands.len < 2) return error.UnsupportedScript;
                service_count += 1;
                try tail_commands.append(allocator, try serviceCommand(allocator, data, row.operands[0], row.operands[1], bindings));
            },
            else => return error.UnsupportedScript,
        }
    }
    if (!ended or message == null) return error.UnsupportedScript;
    if (spec.kind == .conversation_service and (wait_event_count != 1 or service_count != 1)) return error.UnsupportedScript;
    if (spec.kind == .transition_conversation and !((story_count == 1 and wait_event_count == 1 and service_count == 0) or (story_count == 0 and wait_event_count == 1 and service_count == 1))) return error.UnsupportedScript;
    const tokens = try decodeTextTokens(allocator, message.?.bytes, message.?.start);
    const text_id = try texts.appendBody(allocator, spec.id, tokens);

    var commands: CommandList = .empty;
    try commands.appendSlice(allocator, leading_commands.items);
    var anchors: DialogueAnchors = .empty;
    try appendBoxDialogue(allocator, &commands, &anchors, program_id, text_id, conversationAnchor(entity, placed, selection, half_width, half_height), null);
    if (alignment) |destination| try appendHeroAlignment(allocator, &commands, destination);
    try commands.appendSlice(allocator, tail_commands.items);
    try commands.append(allocator, command(.end_stream));

    return finishChoiceProgram(allocator, program_id, entity_index, program_trigger, conditions, selection, commands, &anchors);
}

const ItemBindings = std.AutoHashMap(u16, []const u8);

fn loadItemBindings(allocator: std.mem.Allocator, bytes: []const u8) !ItemBindings {
    const Ledger = struct {
        schema: []const u8,
        items: []const struct {
            source_item_id: u16,
            controller: struct { kind: enum { unbound, items_enum }, tag: ?[]const u8 = null },
        },
    };
    const ledger = try zon_load.parseFromSliceLeaky(Ledger, allocator, bytes, .{ .ignore_unknown_fields = true });
    if (!std.mem.eql(u8, ledger.schema, "suikoden-item-shared-ledger/1")) return error.InvalidService;
    var bindings = ItemBindings.init(allocator);
    errdefer bindings.deinit();
    for (ledger.items) |item| {
        if (item.controller.kind != .items_enum) continue;
        const tag = item.controller.tag orelse return error.InvalidService;
        const entry = try bindings.getOrPut(item.source_item_id);
        if (entry.found_existing) return error.InvalidService;
        entry.value_ptr.* = tag;
    }
    return bindings;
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

fn compileService(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, bindings: *const ItemBindings) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 128);
    var commands: CommandList = .empty;
    var service_count: usize = 0;
    var ended = false;
    for (rows) |row| {
        if (row.op == 0xFD) {
            ended = true;
            break;
        }
        if (row.op == 0x11) {
            // The service descriptor transition is omitted by Python. The
            // exported actor already starts down; pin each qualified selector.
            if (spec.service_entity != 255 and entity_index == spec.service_entity and !std.mem.eql(u8, row.operands, &.{ spec.service_descriptor_selector, 2 })) return error.UnsupportedScript;
            continue;
        }
        if (row.op == 0x0A) {
            if (row.operands.len < 1) return error.UnsupportedScript;
            try appendReplyTiming(allocator, &commands, .{ .ticks = row.operands[0] });
            continue;
        }
        if (row.op != 0x43 or row.operands.len < 2) return error.UnsupportedScript;
        service_count += 1;
        try commands.append(allocator, try serviceCommand(allocator, data, row.operands[0], row.operands[1], bindings));
    }
    if (!ended or service_count != 1) return error.InvalidService;
    try commands.append(allocator, command(.end_stream));
    return .{ .program = try makeProgram(allocator, program_id, entity_index, .interaction, &.{}, &.{}, commands), .anchors = &.{} };
}

/// Lower the qualified one-write story subset. `0x09` sets scenario bits;
/// ordinary mixed-story streams may also carry a leading `0x41` request and
/// use `0x29` to clear bits. Unsupported control flow fails loudly.
fn compileStoryProgram(allocator: std.mem.Allocator, data: []const u8, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, program_trigger: ProgramTrigger, allow_area_request: bool) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 128);
    var commands: CommandList = .empty;
    var story_count: usize = 0;
    var ended = false;
    for (rows) |row| {
        if (row.op == 0xFD) {
            ended = true;
            break;
        }
        if (row.op == 0x41 and allow_area_request and row.operands.len >= 1) continue;
        if (row.op == 0x29 and !allow_area_request) return error.UnsupportedScript;
        story_count += 1;
        try commands.append(allocator, try storyFlagCommand(allocator, row));
    }
    if (!ended or story_count != 1) return error.UnsupportedScript;
    try commands.append(allocator, command(.end_stream));
    return .{ .program = try makeProgram(allocator, program_id, entity_index, program_trigger, conditions, selection, commands), .anchors = &.{} };
}

fn roomTransition(destination: []const u8, spawn: collision.Point) CommandBuilder {
    return .from(.{ .kind = .room_transition, .destination = destination, .x = @as(i32, @intCast(spawn.x)), .y = @as(i32, @intCast(spawn.y)) });
}

fn worldTransition(destination: []const u8, half_x: i64, half_y: i64) CommandBuilder {
    return .from(.{ .kind = .world_transition, .destination = destination, .x = @as(i32, @intCast(half_x)), .y = @as(i32, @intCast(half_y)) });
}

fn returnToWorld(retained: ?collision.Point) CommandBuilder {
    const cell = retained orelse return .from(.{ .kind = .world_transition, .return_to_entry = true });
    return .from(.{
        .kind = .world_transition,
        .retain_world_region = true,
        .x = @as(i32, @intCast(cell.x + 10)),
        .y = @as(i32, @intCast(cell.y + 8)),
    });
}

/// Lower a bounded same-overlay local warp. Discovered rooms use the
/// canonical nearest-cell rule; older explicit specs retain their strict check.
fn compileRoomTransition(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, destination_grid: collision.Grid) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 8);
    var destination: ?struct { x: u8, y: u8 } = null;
    var descriptor_count: usize = 0;
    var ended = false;
    for (rows) |row| {
        if (row.op == 0xFD) {
            ended = true;
            break;
        }
        if (row.op == 0x11 and destination == null and std.mem.eql(u8, row.operands, &.{ 0x80, 2 })) {
            // Reference-parity exclusion: Hero's forced-down descriptor
            // transition is omitted; arrival facing remains a known gap.
            descriptor_count += 1;
            if (descriptor_count > 1) return error.UnsupportedScript;
            continue;
        }
        if (destination != null or row.op != 0x03 or row.operands.len < 3) return error.UnsupportedScript;
        if (row.operands[0] != spec.transition_room) return error.UnsupportedScript;
        destination = .{ .x = row.operands[1], .y = row.operands[2] };
    }
    const target = destination orelse return error.UnsupportedScript;
    if (!ended) return error.UnsupportedScript;
    const arrival = if (spec.direct_warps.len != 0) spec.direct_warps[entity_index].?.arrival else null;
    const spawn: collision.Point = if (arrival) |point| point else if (target.x < destination_grid.width and target.y < destination_grid.height and
        destination_grid.cells[@as(usize, target.y) * destination_grid.width + target.x] == 1)
        .{ .x = @as(i64, target.x) * 8, .y = @as(i64, target.y) * 8 }
    else if (spec.direct_warps.len != 0)
        destination_grid.nearestWalkable(target.x, target.y) orelse return error.UnsupportedScript
    else
        return error.UnsupportedScript;

    var commands: CommandList = .empty;
    if (spec.direct_warps.len != 0)
        try appendReplyTiming(allocator, &commands, .{ .ticks = spec.direct_warps[entity_index].?.delay_ticks });
    try commands.append(allocator, roomTransition(spec.transition_destination, spawn));

    return .{ .program = try makeProgram(allocator, program_id, entity_index, .none, conditions, selection, commands), .anchors = &.{} };
}

/// Strict ordinary-event lowering for VG1 room 1. Python abstracts source
/// box 1/layout 0x80 to box 0/layout 0, omits Hero's code-8 image header and
/// box setup, preserves only the delay duration, and synthesizes a safe-exit
/// alignment. Those parity-only abstractions are pinned here.
fn compileOrdinaryDialogue(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, alignment: collision.Point, half_width: usize, half_height: usize, texts: *TextList) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const ops = [_]u8{ 0x09, 0x0A, 0x17, 0x12, 0x1C, 0x02, 0x18, 0x46, 0xFD };
    const rows = try region.decodeStream(allocator, data, start, ops.len);
    defer allocator.free(rows);
    if (rows.len != ops.len) return error.UnsupportedScript;
    for (rows, ops) |row, op| if (row.op != op) return error.UnsupportedScript;
    if (!std.mem.eql(u8, rows[0].operands, &.{ 0xA2, 0x02 }) or
        !std.mem.eql(u8, rows[1].operands, &.{5}) or
        !std.mem.eql(u8, rows[2].operands, &.{0x80}) or
        !std.mem.eql(u8, rows[3].operands, &.{ 1, 8 }) or
        rows[4].operands[0] != 1) return error.UnsupportedScript;
    if (selectionRange(selection, .hero_x_inclusive) == null or selectionRange(selection, .hero_y_inclusive) == null) return error.UnsupportedScript;
    const anchor = conversationAnchor(entity, false, selection, half_width, half_height);
    const offset = try areaTextOffset(data, rows[4].operands[1], rows[4].operands[2]);
    const text_id = try texts.appendBody(allocator, spec.id, try decodeTextTokens(allocator, data, offset));

    var commands: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try commands.append(allocator, try storyFlagCommand(allocator, rows[0]));
    try appendReplyTiming(allocator, &commands, .{ .ticks = rows[1].operands[0] });
    try appendBoxDialogue(allocator, &commands, &anchors, program_id, text_id, anchor, null);
    try commands.append(allocator, command(.wait_event_flags_low2));
    try appendHeroAlignment(allocator, &commands, alignment);
    try commands.append(allocator, command(.end_stream));
    return finishChoiceProgram(allocator, program_id, entity_index, .none, conditions, selection, commands, &anchors);
}

fn destinationGrid(allocator: std.mem.Allocator, data: []const u8, room: u8) !?collision.Grid {
    const record = (try region.roomRecord(data, room)) orelse return null;
    const section = (try region.sectionOffset(data, record.section)) orelse return null;
    return try collision.loadGroundGrid(allocator, data, section);
}

fn directWarp(data: []const u8, main_body: []const u8, entity: region.Entity) error{ NotPlainEvent, UnsupportedPredicate, UnsupportedScript }!DirectWarp {
    if (entity.id != 0 or (entity.flags != 0 and entity.flags != 2 and entity.flags != 8) or entity.stream_offsets[0] != null) return error.NotPlainEvent;
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    if (start > data.len or data.len - start < 5) return error.UnsupportedScript;
    const tail = data[start..];
    const prefix = localWarpPrefix(tail, main_body) orelse return error.UnsupportedScript;
    const raw = tail[prefix..];
    if (raw.len < 5) return error.UnsupportedScript;
    if (raw[0] != 3) return error.UnsupportedScript;
    const warp: DirectWarp = if (prefix == 0 and raw[1] == 0xFC and raw.len >= 7 and raw[6] == 0xFD)
        .{ .point = raw[2], .room = raw[3], .x = raw[4], .y = raw[5] }
    else if (raw[1] < 0xFA and raw[4] == 0xFD)
        .{ .room = raw[1], .x = raw[2], .y = raw[3], .local_prefix = @intCast(prefix), .delay_ticks = if (prefix > 3 and tail[prefix - 2] == 0x0A) tail[prefix - 1] else 0 }
    else
        return error.UnsupportedScript;
    const event = entity.stream_offsets[1] orelse return error.UnsupportedPredicate;
    if (event >= data.len or !isDirectWarpPredicate(data[event..])) return error.UnsupportedPredicate;
    return warp;
}

// Parity-only: the reference omits these MAIN command requests and these
// Hero-facing writes before a terminal local warp. Pin the source forms;
// a different selector or an extra opcode is not implicitly ignored.
fn localWarpPrefix(raw: []const u8, main_body: []const u8) ?usize {
    if (raw.len == 0) return null;
    if (std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 0, 0x0E, 0x0A, 2, 3, 16, 23, 23, 0xFD })) return 6;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x18, 0x41, 7, 3, 17, 23, 28, 0xFD }) and
        reviewedWarpRequest(main_body, 7) and
        (catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x18) catch return null) == 0x00A0) return 4;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 6, 3, 17, 23, 28, 0xFD }) and reviewedWarpRequest(main_body, 6)) return 2;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x39, 0x0A, 5, 3, 0, 79, 37, 0xFD }) and
        reviewedWarpRequest(main_body, 0x39)) return 4;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x59, 0x11, 0x80, 0, 0x0E, 0x0A, 2, 3, 5, 45, 38, 0xFD }) and
        reviewedWarpRequest(main_body, 0x59)) return 8;
    // Soniere's entrance sets a UI scenario bit before the local warp.
    // The reference keeps the timer, but not that request.
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x34, 0x11, 0x80, 0, 0x42, 0x16, 0x0E, 0x0A, 5, 3, 1, 47, 90, 0xFD }) and
        reviewedWarpRequest(main_body, 0x34) and
        (catalog_reader.vword(main_body, items.main_base, 0x800C1B18) catch return null) == 0x80141B88 and
        callbackWords(main_body, 0x80141B88 - items.main_base, &.{
            0x3C038018, 0x8C63DB24, 0, 0x906201B6, 0, 0x34420020, 0x08050713, 0xA06201B6,
        })) return 10;
    if (raw[0] == 0x11) {
        if (raw.len < 3 or raw[1] != 0x80 or raw[2] > 3) return null;
        // Python keeps the timer as a blocking delay. The bounded 0E
        // prelude and the facing change are not emitted.
        if (raw.len >= 5 and raw[2] == 0 and std.mem.eql(u8, raw[3..5], &.{ 0x0A, 1 })) return 5;
        if (raw.len >= 6 and raw[3] == 0x0E and raw[4] == 0x0A and
            ((raw[2] == 0 and (raw[5] == 2 or raw[5] == 5)) or (raw[2] == 2 and raw[5] == 5))) return 6;
        // The 42/16 request is omitted by Python only in this checked
        // facing/request/delay sequence.
        if (std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 2, 0x42, 0x16, 0x0E, 0x0A, 5 })) return 8;
        if (std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 0, 0x41, 0x64 }) and reviewedWarpRequest(main_body, 0x64)) return 5;
        return 3;
    }
    // VB3's bounded 42 19 changes source state before the warp; that
    // prelude is not represented by the reference's transition packet.
    if (raw[0] == 0x42) return if (raw.len >= 2 and raw[1] == 0x19) 2 else null;
    if (raw[0] != 0x41) return 0;
    if (raw.len < 2 or !reviewedWarpRequest(main_body, raw[1])) return null;
    if (raw[1] == 0xAE) return if (std.mem.startsWith(u8, raw[2..], &.{ 0x0A, 10 })) 4 else null;
    if (raw.len > 2 and raw[2] == 0x41)
        return if (raw.len >= 4 and ((raw[1] == 7 and (raw[3] == 0x54 or raw[3] == 0x60)) or
            (raw[1] == 6 and raw[3] == 0x12) or (raw[1] == 0x2C and raw[3] == 0x75)) and reviewedWarpRequest(main_body, raw[3])) 4 else null;
    if (raw[1] == 6 or raw[1] == 0x12) return null;
    return 2;
}

fn reviewedWarpRequest(main_body: []const u8, selector: u8) bool {
    const expected: u16 = switch (selector) {
        0x06 => 0x0014,
        0x07 => 0x0015,
        0x12 => 0x0082,
        0x2C => 0x0405,
        0x2D => 0x0406,
        0x2E => 0x0407,
        0x30 => 0x0409,
        0x33 => 0x040C,
        0x34 => 0x040D,
        0x35 => 0x040E,
        0x39 => 0x0412,
        0x3E => 0x0417,
        0x40 => 0x0419,
        0x51 => 0x042A,
        0x54 => 0x042D,
        0x59 => 0x0432,
        0x60 => 0x0439,
        0x64 => 0x043D,
        0x67 => 0x0440,
        0x68 => 0x0441,
        0x75 => 0x0508,
        0xAE => 0x0547,
        else => return false,
    };
    return (catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * @as(u32, selector)) catch return false) == expected;
}

fn crossAreaSource(dirs: world_points.Directories, file: []const u8, point: u8) ?catalog_reader.CatalogEntry {
    var target: ?catalog_reader.CatalogEntry = null;
    for (dirs) |dir| {
        for (dir.field_sources) |maybe_source| {
            const source = maybe_source orelse continue;
            if (!std.mem.eql(u8, source.path, file)) continue;
            if (point >= dir.field_sources.len) break;
            const dest = dir.field_sources[point] orelse return null;
            if (target) |existing| {
                if (!std.mem.eql(u8, existing.path, dest.path)) return null;
            }
            target = dest;
            break;
        }
    }
    return target;
}

fn crossExitAlignment(allocator: std.mem.Allocator, grid: collision.Grid, data: []const u8, entity: region.Entity) !?collision.Point {
    return outsidePredicate(allocator, grid, (try decodePredicate(allocator, data, entity.stream_offsets[1])).terms);
}

fn outsidePredicate(allocator: std.mem.Allocator, grid: collision.Grid, terms: []const Term) !?collision.Point {
    const x = predicateRange(terms, "x");
    const y = predicateRange(terms, "y");
    return collision.outsideBoxWalkable(
        allocator,
        grid,
        if (x) |range| @intCast(range.first) else 0,
        if (x) |range| @min(@as(usize, @intCast(range.last)), grid.width - 1) else grid.width - 1,
        if (y) |range| @intCast(range.first) else 0,
        if (y) |range| @min(@as(usize, @intCast(range.last)), grid.height - 1) else grid.height - 1,
    );
}

fn compileCrossExit(allocator: std.mem.Allocator, exit: CrossExit, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    // The Python packet retains the FD alignment tail but jumps over it
    // to the terminal handoff when the cross-area destination resolves.
    var commands: CommandList = .empty;
    if (exit.flag) |flag| {
        try commands.append(allocator, try storyFlagEdit(allocator, .set, flag[0], flag[1]));
    }
    var jump = command(.jump);
    jump.set(.target, @intCast(@as(i64, @intCast(commands.items.len)) + 3));
    try commands.append(allocator, jump);
    try appendHeroAlignment(allocator, &commands, exit.alignment);
    try commands.append(allocator, command(.end_stream));
    const spawn = exit.spawn orelse collision.Point{ .x = @as(i64, exit.warp.x) * 8, .y = @as(i64, exit.warp.y) * 8 };
    var transition = roomTransition(exit.destination, spawn);
    if (exit.warp.point) |point| transition.set(.world_point, @intCast(point));
    try commands.append(allocator, transition);
    return .{ .program = try makeProgram(allocator, program_id, index, .none, conditions, selection, commands), .anchors = &.{} };
}

fn prefixedCrossExit(data: []const u8, main_body: []const u8, entity: region.Entity) ?struct { warp: DirectWarp, flag: ?[2]u8 } {
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or
        !isDirectWarpPredicate(sourceTail(data, entity.stream_offsets[1]))) return null;
    var raw = sourceTail(data, entity.stream_offsets[2]);
    var flag: ?[2]u8 = null;
    if (std.mem.startsWith(u8, raw, &.{9})) {
        if (raw.len < 12 or raw[2] == 0 or !std.mem.eql(u8, raw[3..5], &.{ 0x41, 0x18 }) or
            (catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x18) catch return null) != 0x00A0) return null;
        flag = raw[1..3].*;
        raw = raw[5..];
    }
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 6 }) and reviewedWarpRequest(main_body, 6)) raw = raw[2..];
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x18, 0x42, 0x14 }) and
        (catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x18) catch return null) == 0x00A0) raw = raw[2..];
    if (std.mem.startsWith(u8, raw, &.{ 0x42, 0x14 })) raw = raw[2..] else if (flag != null) return null;
    if (raw.len < 7 or !std.mem.startsWith(u8, raw, &.{ 3, 0xFC }) or raw[6] != 0xFD) return null;
    return .{ .warp = .{ .point = raw[2], .room = raw[3], .x = raw[4], .y = raw[5] }, .flag = flag };
}

fn terminalWorldExit(data: []const u8, main_body: []const u8, entity: region.Entity) ?WorldExit {
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or
        !isDirectWarpPredicate(sourceTail(data, entity.stream_offsets[1]))) return null;
    var raw = sourceTail(data, entity.stream_offsets[2]);
    var exit: WorldExit = .{ .retained = null };
    while (raw.len >= 3 and raw[0] == 9) : (raw = raw[3..]) {
        if (exit.flag_count == exit.flags.len or raw[2] == 0) return null;
        exit.flags[exit.flag_count] = raw[1..3].*;
        exit.flag_count += 1;
    }
    // Verified area request; the reference packet projects only the handoff.
    if (exit.flag_count == 0 and std.mem.startsWith(u8, raw, &.{ 0x41, 0x30 }) and reviewedWarpRequest(main_body, 0x30)) raw = raw[2..];
    if (std.mem.startsWith(u8, raw, &.{ 3, 0xFF, 0xFD })) return exit;
    if (raw.len < 5 or !std.mem.startsWith(u8, raw, &.{ 3, 0xFE }) or raw[4] != 0xFD) return null;
    exit.retained = .{ .x = raw[2], .y = raw[3] };
    return exit;
}

fn terminalPointExit(data: []const u8, main_body: []const u8, entity: region.Entity) ?struct { operands: []const u8, delay: u8 } {
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or
        !isDirectWarpPredicate(sourceTail(data, entity.stream_offsets[1]))) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const prefix = localWarpPrefix(raw, main_body) orelse return null;
    // Only the bare exit and the reviewed facing/wait/timer sequence.
    if (prefix != 0 and !std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 0, 0x0E, 0x0A, 5 })) return null;
    const tail = raw[prefix..];
    if (tail.len < 8 or !std.mem.startsWith(u8, tail, &.{ 3, 0xFA }) or tail[7] != 0xFD or
        tail[5] >= 254 or tail[6] >= 254) return null;
    return .{ .operands = tail[1..7], .delay = if (prefix == 0) 0 else raw[5] };
}

fn compilePointExit(allocator: std.mem.Allocator, exit: PointExit, index: usize, id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands: CommandList = .empty;
    try appendReplyTiming(allocator, &commands, .{ .ticks = exit.delay });
    const route = exit.handoff;
    var transition = roomTransition(route.target.destination, route.target.spawn);
    transition.set(.world_entry, route.world_entry.?);
    try commands.append(allocator, transition);
    var anchors: DialogueAnchors = .empty;
    return finishChoiceProgram(allocator, id, index, .none, conditions, selection, commands, &anchors);
}

fn compileWorldExit(allocator: std.mem.Allocator, exit: WorldExit, index: usize, id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands: CommandList = .empty;
    for (exit.flags[0..exit.flag_count]) |flag| {
        try commands.append(allocator, try storyFlagEdit(allocator, .set, flag[0], flag[1]));
    }
    try commands.append(allocator, returnToWorld(exit.retained));
    var anchors: DialogueAnchors = .empty;
    return finishChoiceProgram(allocator, id, index, .none, conditions, selection, commands, &anchors);
}

fn fixedDiceRoute(allocator: std.mem.Allocator, data: []const u8, entity: region.Entity, round: u8) !?DirectWarp {
    if (entity.flags != 0 or entity.id != 0 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    // Two neighboring callers select distinct fixed rounds. The second
    // includes a recruit guard and another story gate; retain both.
    const ranges = if (round == 1 and guard.len >= 3 and guard[0] == 8 and guard[2] != 0) guard[3..] else if (round == 2 and
        guard.len >= 8 and guard[0] == 7 and guard[2] != 0 and guard[3] == 0x10 and guard[5] == 8 and guard[7] != 0) guard[8..] else return null;
    if (ranges.len < 7 or ranges[0] != 0x0B or ranges[3] != 0x0C or ranges[6] != 6 or ranges[1] > ranges[2] or ranges[4] > ranges[5]) return null;
    const start = entity.stream_offsets[2] orelse return null;
    const raw = sourceTail(data, start);
    if (raw.len < 13 or !std.mem.startsWith(u8, raw, &.{ 0x3D, raw[1], 3, 2, round, 4, 0x3D }) or
        raw[8] != 3 or raw[9] >= 0x80 or raw[12] != 0xFD) return null;
    const graph = region.fieldGraph(allocator, data, start, 4) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return null,
    };
    defer graph.deinit(allocator);
    const rows = graph.instructions;
    if (rows.len != 3 or rows[0].callback != .dice_setup or rows[1].callback != .dice_wait or rows[2].row.op != 3 or
        rows[0].end != start + 6 or rows[1].end != start + 8) return null;
    return .{ .room = raw[9], .x = raw[10], .y = raw[11] };
}

fn alternateDiceProjection(data: []const u8, graph: region.FieldGraph) bool {
    const rows = graph.instructions;
    if (rows.len < 3 or rows[0].callback != .alternate_dice_setup or rows[1].callback != .alternate_dice_wait or
        !std.mem.eql(u8, rows[0].row.operands, &.{ 0x12, 3, 2, 0, 2 }) or
        !std.mem.eql(u8, rows[1].row.operands, &.{0x14}) or rows[0].end != rows[1].row.pc or rows[1].end != rows[2].row.pc) return false;
    return std.mem.startsWith(u8, data[rows[2].row.pc..], &.{ 3, 0, 12, 53, 0xFD }) or
        std.mem.startsWith(u8, data[rows[2].row.pc..], &.{ 0x29, 0xE9, 1, 3, 0xFC, 0x11, 0, 12, 51, 0xFD });
}

fn hallDeparture(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xD3, 0x80, 0x0B, 5, 0x1C, 0, 0, 0x24, 2, 0x0C, 0x46 });
}

fn galleryExitPrefix(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x32, 0x80, 6, 0, 6, 1, 6, 0, 4, 1, 0, 1, 5, 0x33, 3 });
}

fn kirovSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    for ([_]struct { guard: []const u8, len: usize, digest: []const u8 }{
        .{ .guard = &.{ 7, 0xCB, 0x10, 8, 0xCC, 4, 6 }, .len = 0x56, .digest = "e00b81c161d43a16c4bdd169853155b40e9a152157eda9067562e495d4a7df6a" },
        .{ .guard = &.{ 7, 0xCB, 0x40, 8, 0xCC, 4, 6 }, .len = 0x76, .digest = "02080baecf040737cdf2323d4ee2a9f403935524da8d6b9402cf2d2e3fcd6a22" },
        .{ .guard = &.{ 7, 0xCA, 2, 8, 0xCB, 1, 6 }, .len = 0x2B, .digest = "11dbb1b25aeb2037b6ab35ee3eaedae46bae07ca66df0a65396368438b2aa52f" },
    }) |init| {
        if (std.mem.startsWith(u8, guard, init.guard) and raw.len >= init.len and std.mem.eql(u8, &identity.sha256Hex(raw[0..init.len]), init.digest)) return true;
    }
    return false;
}

fn warriorsSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const action = sourceTail(data, entity.stream_offsets[2]);
    if (std.mem.startsWith(u8, guard, &.{ 7, 0xDD, 0x80, 6 }))
        return std.mem.startsWith(u8, action, &.{ 0x30, 0x29, 0xDD, 0x80, 0x41, 0x19, 0x31, 0xFD });
    if (!std.mem.startsWith(u8, guard, &.{ 7, 0xCE, 1, 8, 0xCE, 4 })) return false;
    for ([_][]const u8{ &.{ 7, 0xDD, 0x20, 6 }, &.{ 7, 0xDD, 0x10, 8, 0xDD, 0x20, 6 }, &.{ 7, 0xDD, 8, 8, 0xDD, 0x10, 6 } }, [_]u8{ 14, 13, 12 }) |tail, slot| {
        if (std.mem.startsWith(u8, guard[6..], tail))
            return std.mem.startsWith(u8, action, &.{ 0x30, 0x3D, 0x1B, 10, slot, 0x31, 0xFD });
    }
    return std.mem.startsWith(u8, guard[6..], &.{ 8, 0xDD, 8, 6 }) and
        std.mem.startsWith(u8, action, &.{ 0x30, 9, 0xDD, 8, 0x3D, 0x1B, 10, 12, 0x31, 0xFD });
}

fn castleClutInit(data: []const u8, entity: region.Entity) ?usize {
    if (!gateInitializer(entity)) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (!std.mem.startsWith(u8, guard, &.{ 7, 0xCE, 1, 8, 0xCE, 4 })) return null;
    const offset: usize = for ([_][]const u8{ &.{ 7, 0xDD, 0x20, 6 }, &.{ 7, 0xDD, 0x10, 8, 0xDD, 0x20, 6 }, &.{ 7, 0xDD, 8, 8, 0xDD, 0x10, 6 }, &.{ 8, 0xDD, 8, 6 } }, 0..) |tail, tier| {
        if (!std.mem.startsWith(u8, guard[6..], tail)) continue;
        if (tier < 3 and std.mem.startsWith(u8, raw, &.{ 0x3D, 0x1B, 10, @as(u8, @intCast(14 - tier)), 0xFD })) break 0;
        if (tier == 1 and std.mem.startsWith(u8, raw, &.{ 0x30, 9, 0xDD, 0x20, 0x3D, 0x1B, 10, 14, 0x31, 0xFD })) break 4;
        if (tier == 2 and std.mem.startsWith(u8, raw, &.{ 0x30, 9, 0xDD, 0x10, 0x3D, 0x1B, 10, 13, 0x31, 0xFD })) break 4;
        if (tier == 3 and std.mem.startsWith(u8, raw, &.{ 0x30, 9, 0xDD, 8, 0x3D, 0x1B, 10, 12, 0x31, 0xFD })) break 4;
    } else return null;
    return entity.stream_offsets[2].? + offset;
}

fn lorimarGateStage(data: []const u8, entity: region.Entity, count: usize, width: usize, height: usize) ?[]const u8 {
    if (count < 2 or !gateInitializer(entity)) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    if (guard.len == 0 or (guard[0] != 7 and guard[0] != 8)) return null;
    const swap = gateSwapWithGuard(data, entity, count, width, height, guard[0]) orelse return null;
    if (swap.flag != 0xCA or swap.mask != 1 or swap.body[4] != 42 or swap.body[5] != 11 or
        @max(swap.body[3], swap.body[7]) != 1) return null;
    return swap.body[6..8];
}

fn fortressSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
    return gateInitializer(entity) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0xD1, 2, 8, 0xD0, 0x10, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x30, 0x11, 2, 3, 0x11, 4, 1, 0x31, 0xFD });
}

fn fortressChest(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xBB, 0x10, 0x29, 0xDC, 0x80, 0x49, 0x6D, 0x49, 0xFE, 2, 0x0C, 0x46, 0x0A, 5, 0x2F, 0x82, 0xFC, 0x43, 8, 0, 0xFD, 0xFC, 0xFD });
}

fn scoutingSourceOnly(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    if (gateInitializer(entity)) {
        if (std.mem.startsWith(u8, guard, &.{ 7, 0xC6, 4, 8, 0xC6, 2, 8, 0xC6, 8, 6 })) {
            return raw.len >= 0x53 and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x53]), "ce3de83e879dd194a413add3f4aa44138a8d90485beff250557f7befba0a0bf9");
        }
        return std.mem.startsWith(u8, guard, &.{ 7, 0xC6, 1, 8, 0xC6, 2, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x30, 7, 8, 1, 0xFE, 7, 8, 2, 0xFE, 7, 9, 1, 0xFE, 7, 9, 2, 0xFE, 0x31, 0xFD });
    }
    return entity.flags == 0 and entity.id == 0 and
        (std.mem.startsWith(u8, raw, &.{ 0x32, 0x80, 1, 2, 5, 0x33, 0xFD }) or
            std.mem.startsWith(u8, raw, &.{ 0x32, 0x80, 3, 4, 5, 0x33, 0xFD }));
}

fn siegeInitGuard(guard: []const u8) bool {
    return std.mem.startsWith(u8, guard, &.{ 7, 0xD3, 8, 8, 0xD3, 0x10, 6 });
}

fn lateToranSourceOnlyInitializer(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return (std.mem.startsWith(u8, guard, &.{ 7, 0xC3, 8, 8, 0xE6, 0x80, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 0x30, 7, 2, 1, 0xFE, 7, 2, 2, 0xFE, 0x31, 0xFD })) or
        (std.mem.startsWith(u8, guard, &.{ 7, 30, 0x80, 8, 31, 1, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x30, 0x3A, 0x80, 0x26, 4, 0, 0x3A, 0, 0x3A, 1, 0x3A, 2, 7, 3, 1, 23, 7, 3, 2, 8, 7, 4, 1, 19, 7, 4, 2, 13, 7, 5, 1, 27, 7, 5, 2, 13, 0x31, 0xFD }));
}

fn castleBattleSourceOnlyInitializer(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (std.mem.startsWith(u8, guard, &.{ 7, 0xD6, 8, 8, 0xD6, 0x10, 6 })) {
        return raw.len >= 0x5F and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x5F]), "6d3ce553dbdf6934d38efbba1de5a5c478418f01aa55385ba2f6e7995dba5f13");
    }
    if (std.mem.startsWith(u8, guard, &.{ 7, 0xD6, 8, 8, 0xD6, 0x20, 6 })) {
        return raw.len >= 0x1C and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1C]), "cb2d94730507302aad2982187433139c2352b41286954eca5985e6baad397e85");
    }
    return std.mem.startsWith(u8, guard, &.{ 7, 0xD6, 0x20, 8, 0xD6, 0x10, 0x0B, 28, 28, 0x0C, 19, 19, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 0x42, 0x18, 0xFD });
}

fn hallArrival(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xD3, 0x20, 0x10, 19, 34, 0x11, 0x80, 0, 0x11, 0, 2 });
}

fn hallLocalPoint(warp: DirectWarp, destination: []const u8) bool {
    // Overlay slot 1 resolves the adjoining room, not a world-map entry.
    return warp.point == 1 and warp.room == 0 and warp.x == 51 and warp.y == 13 and
        std.mem.eql(u8, destination, "vi2_room_0");
}

fn hallDepartureCallback(instruction: region.FieldInstruction) bool {
    // The reference retains the dialogue and exit, not either callback's
    // actor/camera playback. The graph decoder has verified both bodies.
    return instruction.callback == .cursor_only and
        (std.mem.eql(u8, instruction.row.operands, &.{ 0x0E, 12, 14 }) or
            std.mem.eql(u8, instruction.row.operands, &.{ 0x19, 5, 12, 11, 6, 20, 11 }));
}

const PlacementCell = struct { x: u8, y: u8 };

/// Combine contiguous X/Y writes to the same actor. The Y instruction may
/// be skipped only when every path to it also executes the X instruction.
fn pairedPlacement(graph: region.FieldGraph, i: usize, targets: *const std.AutoHashMap(usize, void)) !?PlacementCell {
    const rows = graph.instructions;
    const args = rows[i].row.operands;
    if (args.len != 3) return error.UnsupportedScript;
    const start = switch (args[1]) {
        1 => i,
        2 => if (i > 0) i - 1 else return error.UnsupportedScript,
        else => return error.UnsupportedScript,
    };
    if (start + 1 >= rows.len) return error.UnsupportedScript;
    const x = rows[start];
    const y = rows[start + 1];
    if (x.end != y.row.pc or targets.contains(y.row.pc) or x.row.op != 7 or y.row.op != 7 or
        x.row.operands.len != 3 or y.row.operands.len != 3 or x.row.operands[0] != y.row.operands[0] or
        x.row.operands[1] != 1 or y.row.operands[1] != 2) return error.UnsupportedScript;
    return if (i == start) .{ .x = x.row.operands[2], .y = y.row.operands[2] } else null;
}

fn appendGraphHeroPlacement(allocator: std.mem.Allocator, grid: collision.Grid, cmds: *CommandList, x: u8, y: u8) !void {
    const cell = grid.nearestWalkable(x, y) orelse return error.UnsupportedRoom;
    if (cell.x != @as(i64, x) * 8 or cell.y != @as(i64, y) * 8) return error.UnsupportedScript;
    var placement = command(.place_hero);
    placement.set(.x, @intCast(cell.x));
    placement.set(.y, @intCast(cell.y));
    try cmds.append(allocator, placement);
}

fn compileFixedDiceRoute(allocator: std.mem.Allocator, target: MenuTarget, index: usize, id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands: CommandList = .empty;
    try commands.append(allocator, command(.fixed_dice));
    try commands.append(allocator, roomTransition(target.destination, target.spawn));
    var anchors: DialogueAnchors = .empty;
    return finishChoiceProgram(allocator, id, index, .none, conditions, selection, commands, &anchors);
}

fn isDirectWarpPredicate(terms: []const u8) bool {
    var cursor: usize = 0;
    var axes: u2 = 0;
    var direction = false;
    var stage = false;
    for (0..20) |_| {
        if (cursor >= terms.len) return false;
        const op = terms[cursor];
        switch (op) {
            6 => return axes != 0,
            4 => {
                if (direction or terms.len - cursor < 2 or terms[cursor + 1] >= pad_direction_masks.len) return false;
                direction = true;
                cursor += 2;
            },
            1, 2, 0x0B, 0x0C => {
                const axis: u2 = if (op == 1 or op == 0x0B) 1 else 2;
                if (axes & axis != 0 or terms.len - cursor < 3) return false;
                if (@as(u16, terms[cursor + 1]) + (if (op <= 2) @as(u16, 2) else 0) > terms[cursor + 2]) return false;
                axes |= axis;
                cursor += 3;
            },
            7, 8 => {
                if (terms.len - cursor < 3 or terms[cursor + 2] == 0) return false;
                cursor += 3;
            },
            0x14 => {
                if (stage or terms.len - cursor < 3 or terms[cursor + 1] != 0xFF or
                    terms[cursor + 2] == 0 or terms[cursor + 2] > 4) return false;
                stage = true;
                cursor += 3;
            },
            else => return false,
        }
    }
    return false;
}

const DiscoveredInteraction = enum { resident, dialogue, service_dialogue };

fn identifyEntityScenes(allocator: std.mem.Allocator, data: []const u8, entities: []const region.Entity) ![]?CallbackScene {
    const scenes = try allocator.alloc(?CallbackScene, entities.len);
    for (entities, scenes) |entity, *scene| scene.* = callback_scenes.identify(sourceTail(data, entity.stream_offsets[2]));
    return scenes;
}

fn graphEntryScene(data: []const u8, graph: region.FieldGraph, entity: region.Entity, entry_scene: ?CallbackScene) ?CallbackScene {
    const first = graph.instructions[0].row.pc;
    if (entity.stream_offsets[2] == first) return entry_scene;
    return callback_scenes.identify(data[first..]);
}

fn sourceTail(data: []const u8, offset: ?usize) []const u8 {
    const start = offset orelse return &.{};
    return if (start < data.len) data[start..] else &.{};
}

fn discoveredInertProp(data: []const u8, entity: region.Entity) bool {
    if (entity.id != 0 or entity.flags != 2 or !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) return false;
    const event = sourceTail(data, entity.stream_offsets[1]);
    if (event.len < 4 or event[0] != 8 or event[2] == 0) return false;
    if (entity.stream_offsets[0] == null)
        return event[3] == 6 or std.mem.startsWith(u8, event[3..], &.{ 5, 6 });
    const classification = sourceTail(data, entity.stream_offsets[0]);
    return classification.len >= 4 and classification[3] == 6 and
        std.mem.eql(u8, classification[0..3], event[0..3]) and
        std.mem.startsWith(u8, event[3..], &.{ 5, 6 });
}

const chest_reward_tail = [_]u8{
    0x49, 0xFF, 0x02, 0x0C, 0x46, 0x0A, 5,
    0x2F, 0x82, 0xFC, 0x43, 8,    0,    0xFD,
    0xFC, 0xFD,
};
const last_item_id = 179;
const Chest = struct { item: u8, flag: ?[2]u8 };

fn chestGuard(data: []const u8, entity: region.Entity) ?[2]u8 {
    if (entity.flags != 0x20 or entity.id != 0) return null;
    const class = sourceTail(data, entity.stream_offsets[0]);
    const event = sourceTail(data, entity.stream_offsets[1]);
    if (class.len < 4 or event.len < 5 or class[0] != 8 or class[2] == 0 or class[3] != 6 or
        !std.mem.eql(u8, class[0..3], event[0..3]) or !std.mem.eql(u8, event[3..5], &.{ 5, 6 })) return null;
    return class[1..3].*;
}

pub fn discoveredChest(data: []const u8, entity: region.Entity) ?Chest {
    const guard = chestGuard(data, entity) orelse return null;
    var action = sourceTail(data, entity.stream_offsets[2]);
    var flag: ?[2]u8 = null;
    if (std.mem.startsWith(u8, action, &.{9})) {
        if (action.len < 3 or !std.mem.eql(u8, action[1..3], &guard)) return null;
        flag = action[1..3].*;
        action = action[3..];
    }
    // Exact mode-0 failure body and mode-1 FC label. Other switch layouts,
    // sounds and extra story writes are outside this recognized family.
    if (action.len < 4 or !std.mem.startsWith(u8, action, &.{ 0x41, 0x74, 0x49 }) or
        action[3] == 0 or action[3] > last_item_id or
        !std.mem.startsWith(u8, action[4..], &chest_reward_tail)) return null;
    return .{ .item = action[3], .flag = flag };
}

// The reference retains the guarded local warp after the vector/wait,
// sound and fade sequence, but emits none of those presentation requests.
fn chestVectorExit(data: []const u8, main_body: []const u8, entity: region.Entity, scenery_count: usize) ?DirectWarp {
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or entity.x_half != 0 or entity.y_half != 0) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    if (raw.len < 12 or raw[0] != 0x51 or raw[1] >= scenery_count or raw[1] >= 4 or
        raw[2] != ([_]u8{ 2, 1, 3, 1 })[raw[1]] or
        !std.mem.eql(u8, raw[3..12], &.{ 0x33, 0x41, 0xDB, 0x2A, 3, 13, 24, 33, 0xFD }) or
        guard.len < 10 or !std.mem.startsWith(u8, guard, &.{ 8, 13, 8, 0x0B }) or
        guard[6] != 0x0C or guard[9] != 6 or !isDirectWarpPredicate(guard) or
        (catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0xDB) catch return null) != 0x0807 or
        (catalog_reader.vword(main_body, items.main_base, 0x801716DC) catch return null) != 0xFE000200 or
        (catalog_reader.vword(main_body, items.main_base, 0x801716E0) catch return null) != 0x000200FE) return null;
    return .{ .room = raw[8], .x = raw[9], .y = raw[10], .local_prefix = 7 };
}

fn chestStoryProp(data: []const u8, entity: region.Entity, width: usize, height: usize) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        entity.x_half > 0 and entity.x_half < width and entity.y_half > 0 and entity.y_half < height and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        raw.len >= 4 and raw[0] == 9 and raw[2] != 0 and raw[3] == 0xFD;
}

// The packet omits source sound 0x74. Journey caps the money grant at 999999.
const MoneyChest = struct {
    flag: [2]u8,
    amount: i64,

    pub fn englishTokens(self: MoneyChest, allocator: std.mem.Allocator) ![]field_ast.Token {
        const message = try std.fmt.allocPrint(allocator, "{d} bits acquired!", .{self.amount});
        defer allocator.free(message);
        return speakerTokens(allocator, message);
    }
};

pub fn discoveredMoneyChest(data: []const u8, entity: region.Entity) ?MoneyChest {
    const guard = chestGuard(data, entity) orelse return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 14 or !std.mem.startsWith(u8, raw, &.{ 9, guard[0], guard[1], 0x41, 0x74, 0x4C, 3 }) or
        !std.mem.eql(u8, raw[10..14], &.{ 2, 0x0C, 0x46, 0xFD })) return null;
    const amount = @as(i64, raw[7]) + @as(i64, raw[8]) * 100 + @as(i64, raw[9]) * 10000;
    return if (amount > 0) .{ .flag = guard, .amount = amount } else null;
}

fn chestRecruitGuard(data: []const u8, entity: region.Entity) ?u8 {
    if (entity.flags != 3 or entity.id == 0 or entity.id >= 108) return null;
    const id: u8 = @intCast(entity.id);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 0x11, id, 6 }) or
        guard.len < 5 or guard[0] != 0x14 or guard[1] != 0xFF or guard[2] == 0 or guard[3] != 5 or guard[4] != 6) return null;
    return id;
}

fn graphChestRecruit(data: []const u8, entity: region.Entity, graph: region.FieldGraph) bool {
    const id = chestRecruitGuard(data, entity) orelse return false;
    for (graph.instructions, 0..) |instruction, i| {
        if (instruction.row.op != 0x45 or i + 1 >= graph.instructions.len) continue;
        const track = graph.instructions[i + 1].row;
        if (instruction.row.operands[0] == id and instruction.end == track.pc and track.op == 0x32 and
            choreography.reviewedMotion(track, .{}) and std.mem.startsWith(u8, data[graph.instructions[i + 1].end..], &.{ 0x33, 0x3A, track.operands[0], 0xFD })) return true;
    }
    return false;
}

const CrystalGifts = enum { grant_flag, separate_flag };

// The two guarded interactions share a resident and a once-only mask.
// Check their complete grant and capacity branches, not just opcode 49.
fn crystalGiftRoom(data: []const u8, entities: []const region.Entity) ?CrystalGifts {
    if (entities.len != 4) return null;
    for (entities[1..]) |entity| {
        if (entity.flags != 7 or entity.id != 136) return null;
    }
    if (entities[1].x_half != 24 or entities[1].y_half != 12 or
        !std.mem.startsWith(u8, sourceTail(data, entities[1].stream_offsets[0]), &.{6})) return null;
    for (entities[2..]) |entity| {
        if (entity.stream_offsets[0] != null or entity.x_half != 0 or entity.y_half != 0) return null;
    }
    if (!std.mem.startsWith(u8, sourceTail(data, entities[3].stream_offsets[1]), &.{ 5, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[3].stream_offsets[2]), &.{ 0x0B, 0, 4, 0, 0, 2, 0x0C, 0xFD })) return null;
    var family: ?CrystalGifts = null;
    for (entities[1..3], [_]u8{ 0, 1 }, [_]u8{ 0x80, 0x10 }) |entity, bit_slot, mask| {
        if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 8, bit_slot, mask, 8, 0x2F, 0x20, 5, 6 })) return null;
        var raw = sourceTail(data, entity.stream_offsets[2]);
        if (!takeBytes(&raw, &.{ 0x0B, 0, 4, 0, 7 - bit_slot, 2, 0x0C, 0x46, 0x0A, 5, 9, 0x2F, 0x20 })) return null;
        const variant: CrystalGifts = if (takeBytes(&raw, &.{ 0x41, 0x74 })) .separate_flag else .grant_flag;
        if (family != null and family.? != variant) return null;
        family = variant;
        const message: u8 = if (variant == .grant_flag) 0xFE else 0xFF;
        if (!takeBytes(&raw, &.{ 0x49, 0x95 + bit_slot, 0x49, message, 2, 0x0C, 0x46, 0x0A, 5, 0x2F, 0x82, 0xFC, 0x43, 8, 0, 0xFD, 0xFC, 0xFD })) return null;
    }
    return family;
}

fn mainString(body: []const u8, va: u32) ![]const u8 {
    const off = try catalog_reader.toOffset(items.main_base, va, body.len);
    const len = std.mem.indexOfScalar(u8, body[off..], 0) orelse return error.InvalidText;
    return body[off..][0..len];
}

/// MAIN 0x8013B9D8 (49 FE/FF): capped raw item name + suffix, or the shared
/// antique message. Keep glyph/control bytes intact until token decoding.
pub fn acquisitionTokens(allocator: std.mem.Allocator, body: []const u8, id: u8) ![]const field_ast.Token {
    if (id == 0 or id > last_item_id) return error.InvalidText;
    const record = try catalog_reader.vword(body, items.main_base, 0x80167658 + 4 * @as(u32, id));
    if (record < 0x801686CC or record >= 0x8016A0E0) return error.InvalidText;
    const class = try catalog_reader.vhalf(body, items.main_base, record + 0x1C);
    const pointer = try catalog_reader.vword(body, items.main_base, if (class & 0x7000 != 0) 0x80171C20 else 0x80171C1C);
    const message = try mainString(body, pointer);
    const name = if (class & 0x7000 == 0) blk: {
        const offset = try catalog_reader.toOffset(items.main_base, record, body.len);
        if (body.len - offset < 21) return error.InvalidText;
        const capped = body[offset..][0..21];
        break :blk capped[0 .. std.mem.indexOfScalar(u8, capped, 0) orelse capped.len];
    } else "";
    const encoded = try std.mem.concat(allocator, u8, &.{ name, message, &.{0} });
    defer allocator.free(encoded);
    return decodeTextTokens(allocator, encoded, 0);
}

const FloorMenuSource = struct {
    table: u8,
    entry: u8,
    count: usize,
    arms: [4]DirectWarp = undefined,
};

fn floorMenuSource(data: []const u8, entity: region.Entity) ?FloorMenuSource {
    if (entity.id != 0 or entity.flags != 0 or entity.stream_offsets[0] != null) return null;
    const predicate = sourceTail(data, entity.stream_offsets[1]);
    if (!std.mem.startsWith(u8, predicate, &.{ 0x10, 0x5C })) return null;
    var end: usize = 2;
    for (0..3) |_| {
        if (end >= predicate.len) return null;
        if (predicate[end] == 6) break;
        if (predicate.len - end < 4 or (predicate[end] != 7 and predicate[end] != 8) or predicate[end + 2] == 0) return null;
        end += 3;
    }
    if (end >= predicate.len or predicate[end] != 6) return null;

    const raw = sourceTail(data, entity.stream_offsets[2]);
    // The canonical elevator projection abstracts mode/facing, box 1
    // allocation, Hero's speaker code and sprite setup.
    const prefix = [_]u8{ 0x42, 0x1B, 0x11, 0x80, 2, 0x17, 0x80, 0x12, 1, 8, 0x1C, 1 };
    if (raw.len < 21 or !std.mem.startsWith(u8, raw, &prefix) or raw[14] != 5 or raw[15] != 0 or
        !std.mem.eql(u8, raw[17..20], &.{ 1, 0x18, 0x2F })) return null;
    const count = raw[16];
    if ((count != 2 and count != 4) or raw[20] != (0x80 | count)) return null;
    const labels = [_]u8{ 0xFB, 0xFA, 0xF9 };
    var cursor: usize = 21 + @as(usize, count) - 1;
    if (raw.len < cursor or !std.mem.eql(u8, raw[21..cursor], labels[0 .. count - 1])) return null;
    var result: FloorMenuSource = .{ .table = raw[12], .entry = raw[13], .count = count };
    for (result.arms[0..count], 0..) |*arm, index| {
        if (index != 0) {
            if (cursor == raw.len or raw[cursor] != labels[index - 1]) return null;
            cursor += 1;
        }
        if (raw.len - cursor < 7) return null;
        const warp = raw[cursor..][0..7];
        if (!std.mem.startsWith(u8, warp, &.{ 3, 0xFC }) or warp[6] != 0xFD) return null;
        // Source 2F searches for the first matching byte. No arm operand
        // may shadow a later label.
        for (labels[index .. count - 1]) |label| {
            if (std.mem.indexOfScalar(u8, warp, label) != null) return null;
        }
        arm.* = .{ .point = warp[2], .room = warp[3], .x = warp[4], .y = warp[5] };
        cursor += 7;
    }
    return result;
}

const BoatChoice = struct {
    story: [2]u8,
    text_ref: TextRef,
    world_index: u8,
    camera_x: u8,
    camera_y: u8,
};

fn boatChoiceSource(data: []const u8, entity: region.Entity) ?BoatChoice {
    if (entity.flags != 0 or entity.id != 0 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    const predicate = sourceTail(data, entity.stream_offsets[1]);
    if (predicate.len < 9 or predicate[0] != 0x0B or predicate[3] != 0x0C or
        !isDirectWarpPredicate(predicate) or !std.mem.eql(u8, predicate[6..9], &.{ 4, 2, 6 })) return null;
    var raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 3 or raw[0] != 9 or raw[2] == 0) return null;
    const story: [2]u8 = raw[1..3].*;
    raw = raw[3..];
    // Preserve the write before the prompt, but not the first 42 0C or
    // forced facing: the reference emits mode only at the source handoff.
    if (!takeBytes(&raw, &.{ 0x42, 0x0C, 0x11, 0x80, 2, 0x17, 0x80, 0x12, 1, 8 })) return null;
    const text_ref = takeRef(&raw, 1) orelse return null;
    if (!takeBytes(&raw, &.{ 5, 0, 2, 1, 0x18, 0x46, 0x2F, 0x82, 0xFC, 0x42, 0x0C, 3, 0xFB })) return null;
    if (raw.len < 6 or !std.mem.eql(u8, raw[3..6], &.{ 0xFD, 0xFC, 0xFD }) or std.mem.indexOfScalar(u8, raw[0..3], 0xFC) != null) return null;
    return .{ .story = story, .text_ref = text_ref, .world_index = raw[0], .camera_x = raw[1], .camera_y = raw[2] };
}

const SceneryStage = struct { guard: [3]u8, object: u8 };

fn kirinjiRewardRoom(data: []const u8, entities: []const region.Entity, scenery_count: u16) bool {
    if (entities.len != 3) return false;
    const reward = entities[1];
    if (reward.flags != 2 or reward.id != 0 or reward.x_half != 19 or reward.y_half != 16 or
        reward.stream_offsets[0] != null or
        !std.mem.startsWith(u8, sourceTail(data, reward.stream_offsets[1]), &.{ 8, 13, 16, 5, 6 })) return false;
    const stage = sceneryStageSource(data, entities[2]) orelse return false;
    if (!std.mem.eql(u8, &stage.guard, &.{ 7, 13, 16 }) or stage.object != 12 or stage.object >= scenery_count) return false;
    const raw = sourceTail(data, reward.stream_offsets[2]);
    if (raw.len < 0x61) return false;
    // The action through FD qualifies the legacy projection: it leaves
    // the live cast, immediate prop hide and fixed-box setup source-only.
    return std.mem.eql(u8, &identity.sha256Hex(raw[0..0x61]), "69176687cdeadad4609f67e4bbb124ed0d6102c9be8ec570723abccf431e3fde");
}

fn sceneryStageSource(data: []const u8, entity: region.Entity) ?SceneryStage {
    if (entity.flags != 0x10 or entity.id != 0 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    const predicate = sourceTail(data, entity.stream_offsets[1]);
    if (predicate.len < 4 or (predicate[0] != 7 and predicate[0] != 8) or predicate[2] == 0 or predicate[3] != 6) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 5 or raw[0] != 0x30 or raw[1] != 0x0F or !std.mem.eql(u8, raw[3..5], &.{ 0x31, 0xFD })) return null;
    return .{ .guard = predicate[0..3].*, .object = raw[2] };
}

fn compileBoatChoice(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, spec: RoomSpec, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, texts: *TextList) !Compiled {
    const boat = spec.boat.?;
    const x = selectionRange(selection, .hero_x_inclusive) orelse return error.UnsupportedPredicate;
    const y = selectionRange(selection, .hero_y_inclusive) orelse return error.UnsupportedPredicate;
    const point: collision.Point = .{ .x = @divTrunc(x.first + x.last, 2) * 8, .y = @divTrunc(y.first + y.last, 2) * 8 };
    const id = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try cmds.append(allocator, try storyFlagEdit(allocator, .set, boat.menu.story[0], boat.menu.story[1]));
    const options = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try boat.menu.text_ref.resolve(data, record)), 2, false);
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, texts, spec.id, options), point, 2);
    try appendReplyTiming(allocator, &cmds, .{ .wait = true });
    const branch_index = cmds.items.len;
    var branch = command(.branch_choice);
    branch.set(.target, null);
    try cmds.append(allocator, branch);
    try cmds.append(allocator, command(.label));
    var mode = command(.world_mode);
    mode.set(.code, 12);
    try cmds.append(allocator, mode);
    const jump_index = cmds.items.len;
    var jump = command(.jump);
    jump.set(.target, null);
    try cmds.append(allocator, jump);
    cmds.items[branch_index].set(.target, @intCast(cmds.items.len));
    try cmds.append(allocator, command(.label));
    try appendHeroAlignment(allocator, &cmds, boat.alignment);
    try cmds.append(allocator, command(.end_stream));
    cmds.items[jump_index].set(.target, @intCast(cmds.items.len));
    try cmds.append(allocator, worldTransition(boat.target.destination, boat.target.spawn.x, boat.target.spawn.y));
    return finishChoiceProgram(allocator, id, index, .none, conditions, selection, cmds, &anchors);
}

const LocalChoice = struct {
    greeting: TextRef,
    options: TextRef,
    greeting_wait: bool = false,
    effect: union(enum) {
        stay: struct { rate_index: u8, save_wait: bool },
        fade,
    },
};

fn localChoiceSource(data: []const u8, entity: region.Entity) ?LocalChoice {
    if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 })) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (entity.flags == 3 and entity.id != 0 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6}) and
        std.mem.startsWith(u8, raw, &.{ 0x0B, 0 }))
    {
        var i: usize = 2;
        const greeting = readTextRef(raw, &i, 0) orelse return null;
        if (!std.mem.startsWith(u8, raw[i..], &.{ 2, 0x0C, 0x17, 0x80 })) return null;
        i += 4;
        const options = readTextRef(raw, &i, 1) orelse return null;
        // Parity only: the reference emits the fades but omits 4C 02 FF.
        if (!std.mem.startsWith(u8, raw[i..], &.{ 5, 0, 2, 1, 0x18, 0x2F, 0x82, 0xFC, 0x24, 0x4C, 2, 0xFF, 0x25, 0xFD, 0xFC, 0xFD })) return null;
        return .{ .greeting = greeting, .options = options, .effect = .fade };
    }
    if (entity.id != 0 or entity.flags != 2 or entity.stream_offsets[0] != null) return null;
    if (raw.len < 2 or raw[0] != 0x17 or (raw[1] > 1 and raw[1] != 0x80)) return null;
    var i: usize = 2;
    const greeting = readTextRef(raw, &i, 1) orelse return null;
    if (!std.mem.startsWith(u8, raw[i..], &.{ 2, 0x18 })) return null;
    i += 2;
    const greeting_wait = std.mem.startsWith(u8, raw[i..], &.{0x46});
    i += @intFromBool(greeting_wait);
    if (!std.mem.startsWith(u8, raw[i..], &.{ 0x17, 0x80, 0x12, 1, 8 })) return null;
    i += 5;
    const options = readTextRef(raw, &i, 1) orelse return null;
    // Exactly three source arms: stay, decline, save. The selector searches
    // for raw label bytes; the rate index must not shadow either label.
    const prefix = [_]u8{ 5, 0, 3, 1, 0x18, 0x46, 0x2F, 0x83, 0xFC, 0xFB, 0x43, 6 };
    if (!std.mem.startsWith(u8, raw[i..], &prefix)) return null;
    i += prefix.len;
    if (i == raw.len or raw[i] > 4) return null;
    const rate = raw[i];
    i += 1;
    if (!std.mem.startsWith(u8, raw[i..], &.{ 0xFD, 0xFC, 0xFD, 0xFB })) return null;
    i += 4;
    const save_wait = std.mem.startsWith(u8, raw[i..], &.{0x46});
    i += @intFromBool(save_wait);
    if (!std.mem.startsWith(u8, raw[i..], &.{ 0x43, 7, 0xFF, 0xFD })) return null;
    return .{ .greeting = greeting, .options = options, .greeting_wait = greeting_wait, .effect = .{ .stay = .{ .rate_index = rate, .save_wait = save_wait } } };
}

fn compileFloorMenu(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, point: collision.Point, texts: *TextList) !Compiled {
    const menu = spec.floor_menus[index];
    const id = program_id;
    const tokens = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, menu.text_offset), menu.targets.len, false);
    const text_id = try internBodyText(allocator, texts, spec.id, tokens);
    var commands: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try appendBoxDialogue(allocator, &commands, &anchors, id, text_id, point, menu.targets.len);
    var branch = command(.branch_choice);
    const first_label = commands.items.len + 1;
    if (menu.targets.len == 2) {
        branch.set(.target, @intCast(first_label + 3));
    } else {
        var targets: std.ArrayList(u16) = .empty;
        for (1..menu.targets.len) |arm| try targets.append(allocator, @intCast(first_label + 3 * arm));
        branch.set(.targets, targets.items);
    }
    try commands.append(allocator, branch);
    for (menu.targets) |target| {
        try commands.append(allocator, command(.label));
        try commands.append(allocator, roomTransition(target.destination, target.spawn));
        try commands.append(allocator, command(.end_stream));
    }
    return finishChoiceProgram(allocator, id, index, .none, conditions, selection, commands, &anchors);
}

fn finishChoiceProgram(allocator: std.mem.Allocator, id: []const u8, index: usize, trigger: ProgramTrigger, conditions: []const Term, selection: []const field_ast.Selection, commands: CommandList, anchors: *DialogueAnchors) !Compiled {
    return .{
        .program = try makeProgram(allocator, id, index, trigger, conditions, selection, commands),
        .anchors = try anchors.toOwnedSlice(allocator),
    };
}

fn innPrice(data: []const u8, rate_index: u8) !i64 {
    const root = (try pointerAt(data, 0)) orelse return error.UnsupportedScript;
    const arguments = (try pointerAt(data, root + 16)) orelse return error.UnsupportedScript;
    const context = (try pointerAt(data, arguments + 12 + 4 * @as(usize, rate_index))) orelse return error.UnsupportedScript;
    const rate = (try pointerAt(data, context)) orelse return error.UnsupportedScript;
    if (data.len - rate < 2) return error.UnsupportedScript;
    return @as(i64, data[rate]) * data[rate + 1];
}

fn compileLocalChoice(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, menu: LocalChoice, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, point: collision.Point, texts: *TextList) !Compiled {
    const id = program_id;
    var commands: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    const greeting = try decodeTextTokens(allocator, data, try menu.greeting.resolve(data, record));
    try appendBoxDialogue(allocator, &commands, &anchors, id, try internBodyText(allocator, texts, room, greeting), point, null);
    if (menu.greeting_wait) try commands.append(allocator, command(.wait_event_flags_low2));
    // Parity: staying and declining are offered here; Save is in the pause
    // menu. Keep the source save arm's structure/wait, but not its service.
    const stay_menu = menu.effect == .stay;
    const choices = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try menu.options.resolve(data, record)), 2, stay_menu);
    try appendBoxDialogue(allocator, &commands, &anchors, id, try internBodyText(allocator, texts, room, choices), point, 2);
    if (stay_menu) try commands.append(allocator, command(.wait_event_flags_low2));
    var branch = command(.branch_choice);
    const branch_index = commands.items.len;
    branch.set(.target, null);
    try commands.append(allocator, branch);
    try commands.append(allocator, command(.label));
    switch (menu.effect) {
        .stay => |stay_menu_args| {
            var stay = command(.inn_stay);
            stay.set(.amount, @intCast(try innPrice(data, stay_menu_args.rate_index)));
            try commands.append(allocator, stay);
        },
        .fade => {
            try appendFade(allocator, &commands, true);
            try appendFade(allocator, &commands, false);
        },
    }
    try commands.append(allocator, command(.end_stream));
    commands.items[branch_index].set(.target, @intCast(commands.items.len));
    try commands.append(allocator, command(.label));
    try commands.append(allocator, command(.end_stream));
    if (stay_menu) {
        try commands.append(allocator, command(.label));
        if (menu.effect.stay.save_wait) try commands.append(allocator, command(.wait_event_flags_low2));
        try commands.append(allocator, command(.end_stream));
    }
    return finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, commands, &anchors);
}

const ReplyTiming = struct {
    wait: bool = false,
    ticks: u8 = 0,
};

const RecruitLine = struct { text: TextRef, speaker: u8 };
const RecruitLines = struct {
    entries: [3]RecruitLine = undefined,
    len: usize = 0,

    fn slice(self: *const RecruitLines) []const RecruitLine {
        return self.entries[0..self.len];
    }
};

const RecruitOffer = struct {
    character: u8,
    greeting: RecruitLines,
    choices: TextRef,
    accept: RecruitLines,
    confirmation: TextRef,
    decline: RecruitLines,
    before_choices: ReplyTiming,
    before_accept: ReplyTiming,
    after_accept: ReplyTiming,
    before_decline: ReplyTiming,
    join_advances: ?u8,
    decline_service: ?u8,
};

fn takeBytes(raw: *[]const u8, prefix: []const u8) bool {
    if (!std.mem.startsWith(u8, raw.*, prefix)) return false;
    raw.* = raw.*[prefix.len..];
    return true;
}

fn recruitLine(raw: *[]const u8, character: u8) ?RecruitLine {
    var rest = raw.*;
    if (rest.len < 5 or rest[0] != 0x0B or (rest[1] > 1 and rest[1] != 0x80) or rest[2] != 0x12 or rest[3] != 0) return null;
    const speaker = rest[4];
    if (speaker != character and !(character == 80 and speaker == 14)) return null;
    rest = rest[5..];
    const ref = takeRef(&rest, 0) orelse return null;
    if (!takeBytes(&rest, &.{ 2, 0x0C })) return null;
    raw.* = rest;
    return .{ .text = ref, .speaker = speaker };
}

fn recruitLines(raw: *[]const u8, character: u8) ?RecruitLines {
    var lines: RecruitLines = .{};
    while (recruitLine(raw, character)) |line| {
        if (lines.len == lines.entries.len) return null;
        lines.entries[lines.len] = line;
        lines.len += 1;
    }
    return if (lines.len != 0) lines else null;
}

fn takeReplyTiming(raw: *[]const u8) ReplyTiming {
    var timing: ReplyTiming = .{ .wait = takeBytes(raw, &.{0x46}) };
    if (raw.len >= 2 and raw.*[0] == 0x0A and raw.*[1] < 0xF8) {
        timing.ticks = raw.*[1];
        raw.* = raw.*[2..];
    }
    return timing;
}

fn recruitOfferSource(data: []const u8, entity: region.Entity) ?RecruitOffer {
    if (entity.x_half == 0 or entity.y_half == 0) return null;
    const classifier = sourceTail(data, entity.stream_offsets[0]);
    if (classifier.len < 3 or classifier[0] != 0x11) return null;
    const character = classifier[1];
    if (character != 69 and character != 70 and character != 80 and character != 89 and character != 95) return null;
    if (character == 70) {
        if (entity.flags != 2 or entity.id != 0) return null;
    } else if (entity.flags != 3 or entity.id != character) return null;
    if (character == 80) {
        if (!std.mem.startsWith(u8, classifier[2..], &.{ 7, 19, 8, 6 })) return null;
    } else if (classifier[2] != 6) return null;
    var predicate = sourceTail(data, entity.stream_offsets[1]);
    if (character == 70 and !takeBytes(&predicate, &.{ 0x11, character })) return null;
    if (character == 80 and !takeBytes(&predicate, &.{ 0x0E, 14 })) return null;
    if (!takeBytes(&predicate, &.{ 0x14, 0xFF, if (character == 80) 2 else 1 })) return null;
    if (predicate.len >= 2 and predicate[0] == 0x10 and predicate[1] < 108) predicate = predicate[2..];
    if (!takeBytes(&predicate, &.{ 5, 6 })) return null;

    var raw = sourceTail(data, entity.stream_offsets[2]);
    const greeting = recruitLines(&raw, character) orelse return null;
    const before_choices = takeReplyTiming(&raw);
    if (!takeBytes(&raw, &.{ 0x17, 0x80, 0x12, 1, 8 })) return null;
    const choices = takeRef(&raw, 1) orelse return null;
    if (!takeBytes(&raw, &.{ 5, 0, 2, 1, 0x18, 0x2F, 0x82, 0xFC })) return null;
    const default = raw;
    const before_accept = takeReplyTiming(&raw);
    const accept = recruitLines(&raw, character) orelse return null;
    const after_accept = takeReplyTiming(&raw);
    // The reference omits the sound/setup and movement/callback tail, not
    // the two delays, confirmation text or recruitment effects.
    if (!takeBytes(&raw, &.{ 0x41, 0x96, 0x0A, 3, 0, 0, 0x0A, 0x0A, 0x0C, 2, 0x12, 0, character })) return null;
    const confirmation = takeRef(&raw, 0) orelse return null;
    if (!takeBytes(&raw, &.{ 2, 1, 0, 0x46, 0x45, character })) return null;
    var advances: ?u8 = null;
    if (raw.len >= 4 and std.mem.startsWith(u8, raw, &.{ 0x4B, 0, character })) {
        if ((character != 69 and character != 70) or raw[3] > 99) return null;
        advances = raw[3];
        raw = raw[4..];
    }
    if (character == 70) {
        if (advances == null or !takeBytes(&raw, &.{ 0x42, 0x15 })) return null;
    } else {
        // The canonical projection does not emit this exact 4B 02 operation.
        if (character == 80 and !takeBytes(&raw, &.{ 0x4B, 2, 80, 5 })) return null;
        if (!takeBytes(&raw, &.{0x32}) or raw.len < 2 or raw[0] > 1) return null;
        raw = raw[1..]; // source descriptor selector
        var pairs: usize = 0;
        while (raw.len >= 2 and raw[0] != 5 and pairs < 4) : (pairs += 1) {
            if (raw[0] > 4 or raw[1] == 0 or raw[1] >= 0xF8) return null;
            raw = raw[2..];
        }
        if (pairs == 0 or !takeBytes(&raw, &.{ 5, 0x33, 0x3A }) or raw.len == 0 or raw[0] > 1) return null;
        raw = raw[1..];
    }
    if (!takeBytes(&raw, &.{ 0xFD, 0xFC })) return null;
    // Pin the handler's first-label search; a text selector or another
    // operand must not redirect decline into the middle of the first arm.
    if (std.mem.indexOfScalar(u8, default[0 .. default.len - raw.len - 1], 0xFC) != null) return null;
    const before_decline = takeReplyTiming(&raw);
    const decline = recruitLines(&raw, character) orelse return null;
    var decline_service: ?u8 = null;
    if (character == 70) {
        if (!takeBytes(&raw, &.{ 0x46, 0x43, 3 }) or raw.len == 0) return null;
        decline_service = raw[0];
        raw = raw[1..];
    }
    if (!takeBytes(&raw, &.{0xFD})) return null;
    return .{
        .character = character,
        .greeting = greeting,
        .choices = choices,
        .accept = accept,
        .confirmation = confirmation,
        .decline = decline,
        .before_choices = before_choices,
        .before_accept = before_accept,
        .after_accept = after_accept,
        .before_decline = before_decline,
        .join_advances = advances,
        .decline_service = decline_service,
    };
}

fn appendReplyTiming(allocator: std.mem.Allocator, commands: *CommandList, timing: ReplyTiming) !void {
    if (timing.wait) try commands.append(allocator, command(.wait_event_flags_low2));
    if (timing.ticks == 0) return;
    var delay = CommandBuilder.from(.{ .kind = .delay, .updates = @as(u16, timing.ticks) * 5 });
    delay.setRecord(.wait, .from(.{ .kind = .delay, .id = "delay" }));
    try commands.append(allocator, delay);
}

fn bodyText(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, ref: TextRef, room: []const u8, texts: *TextList) ![]const u8 {
    return internBodyText(allocator, texts, room, try decodeTextTokens(allocator, data, try ref.resolve(data, record)));
}

fn emitRecruitLine(pool: *DialoguePool, allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, room: []const u8, id: []const u8, point: collision.Point, entry: RecruitLine, cmds: *CommandList, anchors: *DialogueAnchors) !void {
    const text_id = try bodyText(allocator, data, record, entry.text, room, pool.texts);
    // The existing bounded recruitment family only admits these two speakers.
    try pool.emit(allocator, room, id, point, text_id, if (entry.speaker == 14 or entry.speaker == 70) entry.speaker else 0, null, cmds, anchors);
}

const BranchFixup = struct {
    command_index: usize,
    source: union(enum) { target: usize, failure_target: usize, targets: []const usize },
};

const Facility = enum {
    window_styles,
    sound_themes,
    music_player,

    fn prompt(self: Facility) []const u8 {
        return switch (self) {
            .window_styles => "Change window appearance",
            .sound_themes => "Choose a sound theme",
            .music_player => "Browse the music",
        };
    }
};
const FacilitySet = std.EnumSet(Facility);

fn graphCustomization(data: []const u8, graph: region.FieldGraph) ?Facility {
    const rows = graph.instructions;
    if (rows.len < 12) return null;
    // The source first displays a greeting. The Python service adapter uses
    // a normalized prompt instead, then dispatches the selector on accept.
    const prefix = [_]u8{ 0x0B, 0x12, 0x1C, 2, 0x0C, 0x17, 0x12, 0x1C, 5, 0x18, 0x46, 0x2F };
    const start: usize = if (rows[0].row.op == 0x41) 1 else 0;
    if (rows.len < start + prefix.len) return null;
    for (prefix, rows[start..][0..prefix.len]) |op, instruction| if (op != instruction.row.op) return null;
    const branch = rows[start + prefix.len - 1].row.pc;
    const tail = data[branch..];
    const format = struct {
        facility: Facility,
        suffix: []const u8,
    };
    for ([_]format{
        .{ .facility = .window_styles, .suffix = &.{ 0x24, 0x47, 0xFF, 0x0C } },
        .{ .facility = .sound_themes, .suffix = &.{ 0x24, 0x47, 0xFF, 0x0D } },
        .{ .facility = .sound_themes, .suffix = &.{ 0x41, 6, 0x24, 0x47, 0xFF, 0x0D } },
        .{ .facility = .music_player, .suffix = &.{ 0x46, 0x24, 0x47, 0xFF, 0x0E } },
    }) |entry| {
        var raw = tail;
        if (!takeBytes(&raw, &.{ 0x2F, 0x82, 0xFC }) or !takeBytes(&raw, entry.suffix) or
            !takeBytes(&raw, &.{ 0xFD, 0xFC, 0xFD })) continue;
        return entry.facility;
    }
    return null;
}

fn compileGraphCustomization(allocator: std.mem.Allocator, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool, facility: Facility) !Compiled {
    var tokens: TokenList = .empty;
    try tokens.appendSlice(allocator, try speakerTokens(allocator, facility.prompt()));
    try tokens.append(allocator, .{ .kind = .newline });
    try tokens.appendSlice(allocator, try speakerTokens(allocator, "Leave"));
    const text_id = try internBodyText(allocator, dialogue.texts, room, try tokens.toOwnedSlice(allocator));
    const id = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try appendBoxDialogue(allocator, &cmds, &anchors, id, text_id, null, 2);
    var branch = command(.branch_choice);
    branch.set(.target, @intCast(cmds.items.len + 2));
    try cmds.append(allocator, branch);
    var service = command(.service);
    service.set(.facility, switch (facility) {
        inline else => |kind| @field(ServiceKind, @tagName(kind)),
    });
    try cmds.append(allocator, service);
    try cmds.append(allocator, command(.end_stream));
    return finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &anchors);
}

fn hasTeleportCallback(data: []const u8) !bool {
    const root = (try pointerAt(data, 0)) orelse return false;
    const table = (try pointerAt(data, root + 16)) orelse return false;
    const target = (try pointerAt(data, table + 12)) orelse return false;
    const signature = [_]u8{ 0xE8, 0xFF, 0xBD, 0x27, 0x14, 0, 0xBF, 0xAF, 0x10, 0, 0xB0, 0xAF, 0x21, 0x80, 0x80, 0, 0x1C, 0x80, 3, 0x3C, 0xC4, 0x9B, 0x63, 0x8C, 0x1B, 0x80, 2, 0x3C, 0, 0xA0, 0x42, 0x34 };
    return std.mem.startsWith(u8, data[target..], &signature);
}

fn graphHasTeleport(graph: region.FieldGraph, entity: region.Entity, data: []const u8) !bool {
    if (entity.id != 97) return false;
    for (graph.instructions) |instruction| {
        if (instruction.row.op == 0x43 and std.mem.eql(u8, instruction.row.operands, &.{ 0xFF, 3 }))
            return hasTeleportCallback(data);
    }
    return false;
}

fn graphStageStream(data: []const u8, entity: region.Entity, count: usize) ?[]const u8 {
    if (entity.flags != 0x10 or entity.id != 0 or entity.stream_offsets[0] != null or entity.x_half != 0 or entity.y_half != 0) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len == 0 or raw[0] != 0x30) return null;
    var offset: usize = 1;
    while (raw.len - offset >= 2) : (offset += 2) {
        if (std.mem.startsWith(u8, raw[offset..], &.{ 0x31, 0xFD })) return if (offset > 1) raw[1..offset] else null;
        if (raw[offset] != 0x0F or raw[offset + 1] == 0xFF or raw[offset + 1] >= count) return null;
    }
    return null;
}

fn compileSceneryStages(allocator: std.mem.Allocator, spec: RoomSpec, entities: []const region.Entity, index: usize, id: []const u8, conditions: []const Term, stages: []const u8) !Compiled {
    const effects = try allocator.alloc(InitEffect, stages.len / 2);
    defer allocator.free(effects);
    for (effects, 0..) |*effect, i| effect.* = .{ .scenery_stage = stages[i * 2 + 1] };
    return compileSceneInitializer(allocator, spec, entities, effects, index, id, conditions, .tick);
}

fn isFieldBranch(op: u8) bool {
    return switch (op) {
        0x14, 0x15, 0x23, 0x2D, 0x2E, 0x2F => true,
        else => false,
    };
}

fn branchIndex(indices: *const std.AutoHashMap(usize, usize), pc: usize) !u16 {
    return std.math.cast(u16, indices.get(pc) orelse return error.UnsupportedScript) orelse error.UnsupportedScript;
}

fn resolveBranchFixups(allocator: std.mem.Allocator, cmds: *CommandList, indices: *const std.AutoHashMap(usize, usize), fixups: []const BranchFixup) !void {
    for (fixups) |fixup| {
        const cmd = &cmds.items[fixup.command_index];
        switch (fixup.source) {
            .target => |pc| cmd.set(.target, try branchIndex(indices, pc)),
            .failure_target => |pc| cmd.set(.failure_target, try branchIndex(indices, pc)),
            .targets => |pcs| {
                const targets = try allocator.alloc(u16, pcs.len);
                for (pcs, targets) |pc, *out| out.* = try branchIndex(indices, pc);
                cmd.set(.targets, targets);
            },
        }
    }
}

fn graphHasInn(graph: region.FieldGraph) bool {
    for (graph.instructions) |instruction| {
        const row = instruction.row;
        if (row.op == 0x43 and row.operands[0] == 6) return true;
    }
    return false;
}

fn graphClosedInn(data: []const u8, entity: region.Entity) bool {
    // The reference replaces this terminal save-call reply with a
    // Hero-anchored closed-inn message. Other save calls are not omitted.
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return raw.len >= 12 and raw[0] == 0x17 and raw[1] < 0x40 and
        std.mem.startsWith(u8, raw[2..], &.{ 4, 1, 31, 2, 0x18, 0x46, 0x43, 7, 255, 0xFD });
}

fn graphStagedWarp(data: []const u8, main_body: []const u8, entity: region.Entity, scenery_count: u16) ?DirectWarp {
    // Python keeps only the terminal room transition for this doorway.
    // Validate the scenery slot, adjacent alignment, and MAIN request
    // before dropping the source prelude from the parity packet.
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (entity.id != 0 or entity.flags != 2 or entity.stream_offsets[0] != null or raw.len < 12 or
        raw[0] != 0x0F or raw[1] >= scenery_count or raw[1] == 0xFF or
        raw[2] != 0x10 or raw[3] != entity.x_half or entity.y_half == 0 or raw[4] != entity.y_half - 1 or
        !std.mem.eql(u8, raw[5..8], &.{ 0x41, 0x61, 3 }) or raw[8] >= 0x80 or raw[11] != 0xFD)
        return null;
    if ((catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x61) catch return null) != 0x043A) return null;
    return .{ .room = raw[8], .x = raw[9], .y = raw[10], .local_prefix = 7 };
}

fn compileGraphClosedInn(allocator: std.mem.Allocator, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool) !Compiled {
    const text_id = try internBodyText(allocator, dialogue.texts, room, try speakerTokens(allocator, "No rooms are available tonight."));
    const id = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try appendBoxDialogue(allocator, &cmds, &anchors, id, text_id, null, null);
    try cmds.append(allocator, command(.end_stream));
    return finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &anchors);
}

/// Shared `compile_program` lowering, driven by source opcodes and reachable
/// edges. A supported control-flow graph is not permission to drop effects.
const GraphMotion = struct {
    const EntryFeatures = std.EnumSet(enum {
        council,
        bathhouse,
        counter_menu,
        counter_reply,
        gift,
        reply_hero_track,
        placed_fade_recruit,
        checks_funds,
        story_choice,
        reset_exit,
        town_recruit_scene,
        audience,
        party_reunion,
        kirinji_reward,
    });

    room: *const RoomGraph,
    entry_features: EntryFeatures = .empty,
    callback_scene: ?CallbackScene = null,
    room_number: u8,
    grid: collision.Grid,
    escape: ?collision.Point,
    interaction: bool,
    owns_interaction: bool = false,
    departure: ?DepartureSource = null,
    main_body: []const u8 = &.{},
    temporary: ?TemporaryCast = null,
    crystal_gift: ?CrystalGifts = null,
    recruit_conversation: ?RecruitConversation = null,
    ordinary_cast_scene: ?OrdinaryCastScene = null,
    reserve_growth_pc: ?usize = null,
    fade_placement: ?FadePlacement = null,
    party_departure: ?PartyDeparture = null,
    battle_directory: ?usize = null,
    seifu_sequence: ?SeifuSequence = null,
    tracks: ?*EventTracks = null,
    section: usize = 0,
    entities: []const region.Entity = &.{},
    slot_join: ?SlotJoin = null,
    gate_swap_pc: ?usize = null,
    count_join: ?CountJoin = null,
    count_reward: ?usize = null,
    scripted_arrival: ?ScriptedArrival = null,
    trace: ?*BlockerTrace = null,
};

const ScriptedArrival = struct { warp_pc: usize, point: collision.Point, cast: ?TemporaryCast = null };

fn arrivalPlacement(data: []const u8, allocator: std.mem.Allocator, warp: DirectWarp) !?collision.Point {
    const record = (try region.roomRecord(data, warp.room)) orelse return null;
    const section = (try region.sectionOffset(data, record.section)) orelse return null;
    const width = @as(usize, try readU16(data, section)) * 2;
    const height = @as(usize, try readU16(data, section + 2)) * 2;
    var result: ?collision.Point = null;
    for (try region.roomEntities(allocator, data, record)) |entity| {
        if (!gateInitializer(entity)) continue;
        const guard = sourceTail(data, entity.stream_offsets[1]);
        const body = sourceTail(data, entity.stream_offsets[2]);
        if (guard.len < 10 or !std.mem.startsWith(u8, guard, &.{ 0x0B, warp.x, warp.x, 0x0C, warp.y, warp.y, 8 }) or
            guard[8] == 0 or guard[9] != 6 or body.len < 44 or body[0] != 0x30) continue;
        // An arrival layout first positions four distinct ordinary actors,
        // then the Hero. Other initializers are not canonical spawn overrides.
        var actors: u64 = 0;
        for (0..4) |i| {
            const pair = body[1 + 8 * i ..][0..8];
            const slot = pair[1];
            if (slot >= 64 or actors & (@as(u64, 1) << @intCast(slot)) != 0 or
                !std.mem.startsWith(u8, pair, &.{ 7, slot, 1 }) or
                !std.mem.startsWith(u8, pair[4..], &.{ 7, slot, 2 })) break;
            actors |= @as(u64, 1) << @intCast(slot);
        } else {
            if (!std.mem.startsWith(u8, body[33..], &.{ 7, 0x80, 1 }) or
                !std.mem.startsWith(u8, body[37..], &.{ 7, 0x80, 2 }) or body[36] >= width or body[40] >= height) continue;
            if (result != null) return null;
            result = .{ .x = @as(i64, body[36]) * 8, .y = @as(i64, body[40]) * 8 };
        }
    }
    return result;
}

fn scriptedArrival(data: []const u8, main_body: []const u8, allocator: std.mem.Allocator, graph: region.FieldGraph, entity: region.Entity, party_ids: []const ?[]const u8) !?ScriptedArrival {
    if (graph.instructions.len == 0 or (entity.flags != 0 and entity.flags != 3) or
        !isDirectWarpPredicate(sourceTail(data, entity.stream_offsets[1]))) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const scene = raw.len >= 12 and raw[0] == 0x10 and std.mem.startsWith(u8, raw[3..], &.{ 0x42, 0x12, 0x32 });
    if (!scene and !(raw.len >= 9 and std.mem.startsWith(u8, raw, &.{ 7, 0, 1 }) and std.mem.startsWith(u8, raw[4..], &.{ 7, 0, 2 }) and raw[8] == 0x32)) return null;
    if (!reviewedWarpRequest(main_body, 0x64)) return null;
    const rows = graph.instructions;
    var result: ?ScriptedArrival = null;
    var cast: ?TemporaryCast = null;
    for (rows, 0..) |instruction, i| {
        const row = instruction.row;
        if (scene and row.op == 0x3B) {
            const ids = row.operands;
            if (cast != null or i + 2 >= rows.len or ids.len != 6 or ids[0] != 5 or ids[1] != 8 or
                rows[i + 1].row.op != 0x36 or rows[i + 2].row.op != 0x33 or instruction.end != rows[i + 1].row.pc or
                rows[i + 1].end != rows[i + 2].row.pc) return null;
            for (ids[1..], 1..) |id, j| {
                if (id >= party_ids.len or party_ids[id] == null or std.mem.indexOfScalar(u8, ids[1..j], id) != null) return null;
            }
            cast = .{ .order_pc = row.pc, .place_pc = rows[i + 1].row.pc, .release_pc = 0, .slots = 4 };
        }
        if (scene and row.op == 0x39) {
            if (cast == null or cast.?.release_pc != 0 or !std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})) return null;
            cast.?.release_pc = row.pc;
        }
        if (row.op != 3) continue;
        const tail: []const u8 = if (scene) &.{ 0x24, 0x0A, 15, 0x38, 0x41, 0x64 } else &.{ 0x41, 0x64, 0x0A, 15, 0x24, 0x0A, 20 };
        if (result != null or row.operands.len != 3 or row.operands[0] >= 0x80 or row.pc < tail.len or
            !std.mem.eql(u8, data[row.pc - tail.len .. row.pc], tail) or
            !std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})) return null;
        const warp: DirectWarp = .{ .room = row.operands[0], .x = row.operands[1], .y = row.operands[2] };
        const point = (try arrivalPlacement(data, allocator, warp)) orelse return null;
        result = .{ .warp_pc = row.pc, .point = point };
    }
    if (scene and (cast == null or cast.?.release_pc == 0 or
        (catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x73) catch return null) != 0x0506)) return null;
    if (result) |*arrival| arrival.cast = cast;
    return result;
}

// Reward follows the party scene's Hero track and stages the same object
// as the initializer guarded by the reward's story write.
fn graphCountReward(data: []const u8, graph: region.FieldGraph, join: CountJoin, entities: []const region.Entity, count: usize) ?usize {
    for (graph.instructions) |instruction| {
        const pc = instruction.row.pc;
        if (instruction.row.op != 0x32 or pc <= join.join) continue;
        const raw = data[pc..];
        if (raw.len < 26 or !std.mem.startsWith(u8, raw, &.{ 0x32, 0x80, 0, 4, 5, 0x33, 0x41, 0x96, 0x50, 0 }) or
            raw[10] == 0 or raw[11] != 0x0F or raw[12] >= count or raw[13] != 9 or raw[15] == 0 or
            !std.mem.startsWith(u8, raw[16..], &.{ 0x41, 0x96, 0, 0, 10, 10, 12, 1, 0x1C, 0 })) continue;
        for (entities) |entity| {
            if (gateInitializer(entity) and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, raw[14], raw[15], 6 }) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x0F, raw[12], 0xFD })) return pc;
        }
    }
    return null;
}

const required_recruit_party = [_]u8{ 2, 17, 20, 35, 67 };
const CountJoin = struct { callback: usize, control: usize, alternate: usize, join: usize, member: u8 };

// A six-member party gets a dismissal prompt before the two paths rejoin.
fn graphCountJoin(data: []const u8, entity: region.Entity, graph: region.FieldGraph, party_ids: []const ?[]const u8) ?CountJoin {
    const member = std.math.cast(u8, entity.id) orelse return null;
    if (entity.flags & 1 == 0 or std.mem.indexOfScalar(u8, &required_recruit_party, member) == null) return null;
    for (required_recruit_party) |required| if (required >= party_ids.len or party_ids[required] == null) return null;
    const rows = graph.instructions;
    var result: ?CountJoin = null;
    for (rows, 0..) |instruction, i| {
        if (instruction.callback != .party_count) continue;
        if (result != null or i + 1 >= rows.len or instruction.row.operands.len != 2 or instruction.row.operands[1] != 5) return null;
        const branch = rows[i + 1];
        if (branch.row.pc != instruction.end or branch.row.op != 0x2F or !std.mem.eql(u8, branch.row.operands, &.{ 2, 0xFA }) or
            branch.successors.len != 2 or branch.successors[0] != branch.end) return null;
        const prompt = data[branch.end..];
        if (prompt.len < 29 or !std.mem.startsWith(u8, prompt, &.{ 0x0B, 0x80, 0x1C, 0, 0 }) or
            !std.mem.eql(u8, prompt[6..13], &.{ 2, 0x0C, 0x46, 0x42, 5, 0x42, 6 })) return null;
        const tail = prompt[13..];
        if (!(std.mem.startsWith(u8, tail, &.{ 0x1F, 0, 0x46 }) or std.mem.startsWith(u8, tail, &.{ 0x46, 0x1F, 0 }))) return null;
        if (!std.mem.startsWith(u8, tail[3..], &.{ 0x2E, 0xF9, 0xFA, 0x1F, 0, 0xF9, 0x4A, 0, member, 0x4B, 0, member }) or tail[15] == 0 or
            branch.successors[1] != branch.end + 18) return null;
        const join = branch.end + 25;
        const jump_pc = branch.end + 16;
        for (rows[i + 1 ..]) |row| {
            if (row.row.pc == jump_pc and row.successors.len == 1 and row.successors[0] == join - 3) break;
        } else return null;
        result = .{ .callback = instruction.row.pc, .control = branch.end + 9, .alternate = branch.end + 19, .join = join, .member = member };
    }
    return result;
}

const GateReset = struct { flag: u8, masks: u8 };
const GateSwap = struct { body: []const u8, flag: u8, mask: u8 };

fn gateSwap(data: []const u8, entity: region.Entity, count: usize, width: usize, height: usize) ?GateSwap {
    const init = gateInitializer(entity);
    if (!init and (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null)) return null;
    return gateSwapWithGuard(data, entity, count, width, height, if (init) 7 else 8);
}

fn gateSwapWithGuard(data: []const u8, entity: region.Entity, count: usize, width: usize, height: usize, guard_op: u8) ?GateSwap {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const init = gateInitializer(entity);
    if (guard.len < 4 or guard[0] != guard_op or @popCount(guard[2]) != 1) return null;
    if (init and guard[3] != 6 or !init and !isDirectWarpPredicate(guard)) return null;
    if (!init and !std.mem.startsWith(u8, raw, &.{ 9, guard[1], guard[2] })) return null;
    const body = raw[if (init) @as(usize, 0) else 3..];
    if (body.len < 10 or !std.mem.startsWith(u8, body, &.{ 0x30, 0x40, 0xFE }) or body[6] != 0x0F or body[8] != 0x31 or
        body[3] == body[7] or @max(body[3], body[7]) >= count or body[4] >= width or body[5] >= height) return null;
    if (init and body[9] != 0xFD or !init and !std.mem.startsWith(u8, body[9..], &.{ 0x0B, 0x80, 0x1C, 0 })) return null;
    return .{ .body = body[0..9], .flag = guard[1], .mask = guard[2] };
}

fn graphGateReset(data: []const u8, entities: []const region.Entity, count: usize, width: usize, height: usize) ?GateReset {
    var result: ?GateReset = null;
    var pairs: usize = 0;
    for (entities) |entity| {
        if (!gateInitializer(entity)) continue;
        const init = gateSwap(data, entity, count, width, height) orelse continue;
        const prior = result orelse GateReset{ .flag = init.flag, .masks = 0 };
        if (prior.flag != init.flag or prior.masks & init.mask != 0) return null;
        var matches: usize = 0;
        for (entities) |other| {
            if (gateInitializer(other)) continue;
            const trigger = gateSwap(data, other, count, width, height) orelse continue;
            if (init.flag == trigger.flag and init.mask == trigger.mask and std.mem.eql(u8, init.body, trigger.body)) matches += 1;
        }
        if (matches != 1) return null;
        pairs += 1;
        result = .{ .flag = init.flag, .masks = prior.masks | init.mask };
    }
    for (entities) |entity| {
        if (!gateInitializer(entity) and gateSwap(data, entity, count, width, height) != null) {
            if (pairs == 0) return null;
            pairs -= 1;
        }
    }
    if (pairs != 0) return null;
    return result;
}

fn gateResetExit(data: []const u8, entity: region.Entity, reset: GateReset) ?[]const u8 {
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or !isDirectWarpPredicate(sourceTail(data, entity.stream_offsets[1]))) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    var p: usize = 0;
    var seen: u8 = 0;
    while (p + 3 <= raw.len and raw[p] == 0x29) : (p += 3) {
        if (raw[p + 1] != reset.flag or @popCount(raw[p + 2]) != 1 or (seen & raw[p + 2]) != 0) return null;
        seen |= raw[p + 2];
    }
    if (seen != reset.masks or raw.len - p < 5 or raw[p] != 3 or raw[p + 1] != 0xFE or raw[p + 4] != 0xFD) return null;
    return raw[p + 1 ..][0..3];
}

fn graphStoryInit(data: []const u8, entity: region.Entity) ?[2]u8 {
    if (!gateInitializer(entity)) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (guard.len < 4 or guard[0] != 7 or guard[2] == 0 or guard[3] != 6 or
        raw.len < 6 or !std.mem.startsWith(u8, raw, &.{ 0x30, 9 }) or raw[3] == 0 or
        !std.mem.eql(u8, raw[4..6], &.{ 0x31, 0xFD })) return null;
    return raw[2..4].*;
}

fn standaloneStoryInit(data: []const u8, entity: region.Entity) ?[2]u8 {
    if (!gateInitializer(entity) or !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 33, 0x40, 6 })) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 4 or raw[0] != 9 or raw[3] != 0xFD) return null;
    for ([_][2]u8{ .{ 42, 0x80 }, .{ 43, 1 }, .{ 43, 2 }, .{ 43, 8 }, .{ 43, 0x10 } }) |flag| {
        if (std.mem.eql(u8, raw[1..3], &flag)) return flag;
    }
    return null;
}

// The reference retains these coordinate-gated pumps as source-only:
// their staged actors/scenery are not projected as runtime effects.
fn coordinateSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (std.mem.startsWith(u8, guard, &.{ 7, 0xD6, 0x20, 8, 0xD6, 0x10, 0x0B, 20, 20, 0x0C, 24, 24, 6 }))
        return std.mem.startsWith(u8, raw, &.{ 0x42, 0x18, 0xFD });
    for ([_]struct { guard: []const u8, len: usize, digest: []const u8 }{
        .{ .guard = &.{ 7, 3, 0x20, 0x0B, 31, 31, 0x0C, 23, 23, 8, 3, 0x80, 6 }, .len = 0x2D, .digest = "1ff6c988727871bfe6161c6a4ae658a080a2e31a281426b01f134fa84508b3c8" },
        .{ .guard = &.{ 7, 3, 0x20, 0x0B, 27, 27, 0x0C, 29, 29, 8, 4, 1, 6 }, .len = 0x2B, .digest = "5ef7d0970475a38ea3f379841df67eac7749090d2ce5e7afd640cad89bd47d35" },
        .{ .guard = &.{ 7, 3, 0x20, 0x0B, 27, 27, 0x0C, 27, 27, 8, 4, 1, 6 }, .len = 0x3B, .digest = "84c01911a6e5d636124763d88d250a99d0fb6b5ff0f9416056d7aa1d60143788" },
        .{ .guard = &.{ 0x0B, 23, 23, 0x0C, 38, 38, 8, 8, 8, 6 }, .len = 0x51, .digest = "882a8a9fe2804ce3b4883581046d46d03d231da4dc4b2f659e1c79b6310474a9" },
        .{ .guard = &.{ 0x0B, 255, 255, 0x0C, 28, 28, 8, 8, 8, 6 }, .len = 0x29, .digest = "85002a7d8d03455aa4d82ec0c6af4276c6c73e88a526f814cfb6cb7b36acff57" },
    }) |init| {
        if (std.mem.startsWith(u8, guard, init.guard) and raw.len >= init.len and
            std.mem.eql(u8, &identity.sha256Hex(raw[0..init.len]), init.digest)) return true;
    }
    return false;
}

fn wrappedSourceOnlyRequest(data: []const u8, entity: region.Entity, room: []const u8) bool {
    if (!gateInitializer(entity)) return false;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    // These complete wrapped requests have no initializer effect in the
    // reference packet; keep their constructor records unbound.
    if (std.mem.eql(u8, room, "vad_room_8"))
        return std.mem.startsWith(u8, guard, &.{ 7, 26, 8, 8, 38, 0x80, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x30, 0x42, 0x18, 0x31, 0xFD });
    if (std.mem.eql(u8, room, "vb6_room_0"))
        return std.mem.startsWith(u8, guard, &.{ 7, 15, 8, 8, 15, 0x10, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x30, 0x3A, 1, 0x31, 0xFD });
    return false;
}

fn greatForestGreeting(data: []const u8, start: usize) bool {
    return start == 0x348F4 and data.len >= 0x34941 and
        std.mem.eql(u8, &identity.sha256Hex(data[start..0x34941]), "e9e62dcb4d57b0cfe2ba06fd8ba62397d8821a6ecad9d8116d4e480076e04f80");
}

fn greatForestEntry(data: []const u8, main_body: []const u8, entities: []const region.Entity, room: []const u8) bool {
    if (!std.mem.eql(u8, room, "vb6_room_0") or entities.len != 10 or !wrappedSourceOnlyRequest(data, entities[6], room)) return false;
    const greeting = entities[7];
    return greeting.flags == 3 and greeting.id == 136 and
        std.mem.startsWith(u8, sourceTail(data, greeting.stream_offsets[1]), &.{ 0x0B, 30, 36, 0x0C, 37, 37, 7, 15, 8, 8, 15, 0x10, 6 }) and
        greatForestGreeting(data, greeting.stream_offsets[2] orelse return false) and
        std.mem.startsWith(u8, sourceTail(data, entities[0].stream_offsets[2]), &.{ 0x41, 0x6C, 3, 1, 3, 30, 0xFD }) and
        (catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x6C) catch return false) == 0x0445 and
        std.mem.startsWith(u8, sourceTail(data, entities[1].stream_offsets[2]), &.{ 9, 39, 16, 3, 0xFB, 1, 86, 85, 0xFD });
}

const SlotJoin = struct { pc: usize, member: u8 };

// This projection keeps the loaded bit and join, not the temporary cast.
// Slot zero is the first section binding, not a global character index.
fn graphSlotJoin(data: []const u8, section: usize, entity: region.Entity, graph: region.FieldGraph, cast: ?TemporaryCast) ?SlotJoin {
    const temporary = cast orelse return null;
    const guard = sourceTail(data, entity.stream_offsets[0]);
    if (entity.flags != 3 or entity.id == 0 or entity.id >= 108 or guard.len < 7 or guard[0] != 7 or guard[2] == 0 or
        guard[3] != 8 or guard[4] != guard[1] or guard[5] == 0 or guard[6] != 6) return null;
    const table = (pointerAt(data, section + 0x34) catch return null) orelse return null;
    const contexts = (pointerAt(data, section + 0x20) catch return null) orelse return null;
    const record = (pointerAt(data, table) catch return null) orelse return null;
    if ((pointerAt(data, contexts + 4) catch return null) == null or
        (readU32(data, record) catch return null) != entity.id) return null;
    if (!std.mem.startsWith(u8, data[temporary.release_pc..], &.{ 0x39, 0x3A, 0, 0x41, 7, 0x41, 0x33, 9, guard[4], guard[5], 0xFD })) return null;
    const member: u8 = @intCast(entity.id);
    var found: ?SlotJoin = null;
    const rows = graph.instructions;
    for (rows, 0..) |instruction, i| {
        const row = instruction.row;
        if (row.op != 0x1F) continue;
        if (found != null or row.pc <= temporary.place_pc or row.pc >= temporary.release_pc or i == 0 or i + 1 >= rows.len or
            rows[i - 1].row.op != 0x46 or rows[i - 1].end != row.pc or !std.mem.eql(u8, row.operands, &.{0})) return null;
        const join = rows[i + 1].row;
        if (join.pc != instruction.end or join.op != 0x4B or join.operands.len != 3 or
            !std.mem.eql(u8, join.operands[0..2], &.{ 0, member }) or join.operands[2] == 0) return null;
        found = .{ .pc = row.pc, .member = member };
    }
    return found;
}

const RecoveryArm = enum { rest, leave, save };
const RecoveryMenu = struct { options: TextRef, arms: [3]RecoveryArm };

const GraphService = union(enum) {
    none,
    recovery: RecoveryMenu,
    customization: Facility,

    fn identify(data: []const u8, graph: region.FieldGraph) GraphService {
        if (graphRecoveryMenu(data, graph)) |menu| return .{ .recovery = menu };
        if (graphCustomization(data, graph)) |facility| return .{ .customization = facility };
        return .none;
    }
};

const ActionRoom = struct {
    entities: []const region.Entity,
    party_ids: []const ?[]const u8,
    section: usize,
    half_width: usize,
    half_height: usize,
    scenery_count: u16,
};

const QualifiedAction = struct {
    graph: region.FieldGraph,
    service: GraphService,
    reset_exit_masks: ?[]const u8,
    temporary: ?TemporaryCast,
    slot_join: ?SlotJoin,
    count_join: ?CountJoin,
    count_reward: ?usize,
    departure: ?PartyDeparture,
    reserve_growth_pc: ?usize,

    fn inspect(data: []const u8, graph: region.FieldGraph, room: ActionRoom, index: usize) QualifiedAction {
        const entity = room.entities[index];
        const temporary = graphTemporaryCast(graph, room.party_ids, room.half_width, room.half_height);
        const join = graphCountJoin(data, entity, graph, room.party_ids);
        return .{
            .graph = graph,
            .service = GraphService.identify(data, graph),
            .reset_exit_masks = graphResetExit(data, entity),
            .temporary = temporary,
            .slot_join = graphSlotJoin(data, room.section, entity, graph, temporary),
            .count_join = join,
            .count_reward = if (join) |j| graphCountReward(data, graph, j, room.entities, room.scenery_count) else null,
            .departure = graphPartyDeparture(data, entity, graph, room.party_ids),
            .reserve_growth_pc = graphReserveGrowth(data, entity, graph),
        };
    }
};

fn graphRecoveryMenu(data: []const u8, graph: region.FieldGraph) ?RecoveryMenu {
    const rows = graph.instructions;
    if (rows.len == 0) return null;
    const raw = data[rows[0].row.pc..];
    const first_prompt = std.mem.startsWith(u8, raw, &.{ 0x17, 0x80, 4, 1, 0, 2, 0x18, 0x46 });
    const second_prompt = raw.len >= 8 and std.mem.startsWith(u8, raw, &.{ 0x0B, 2, 0x1C, 0, 0 }) and std.mem.eql(u8, raw[6..8], &.{ 2, 0x0C });
    if ((!first_prompt and !second_prompt) or !std.mem.startsWith(u8, raw[8..], &.{ 0x17, 0x80, 0x12, 1, 8 })) return null;
    var cursor: usize = 13;
    const options = readTextRef(raw, &cursor, 1) orelse return null;
    if (!std.mem.startsWith(u8, raw[cursor..], &.{ 5, 0, 3, 1, 0x18, 0x46, 0x2F, 0x83, 0xFC, 0xFB })) return null;
    const switch_pc = rows[0].row.pc + cursor + 6;
    for (rows) |instruction| {
        if (instruction.row.pc != switch_pc) continue;
        if (instruction.successors.len != 3) return null;
        var arms: [3]RecoveryArm = undefined;
        var seen: [3]bool = @splat(false);
        for (instruction.successors, 0..) |target, i| {
            const body = data[target + @intFromBool(i != 0) ..];
            const arm: RecoveryArm = if (std.mem.startsWith(u8, body, &.{0xFD})) .leave else if (std.mem.startsWith(u8, body, &.{ 0x46, 0x43, 7, 0xFF, 0xFD })) .save else if (std.mem.startsWith(u8, body, &.{ 0x24, 0x4C, 2, 0, 0x0A, 3, 0x25, 0xFD }) or
                std.mem.startsWith(u8, body, &.{ 0x4C, 2, 0, 0x24, 0x0A, 60, 0x25, 0xFD })) .rest else return null;
            if (seen[@backingInt(arm)]) return null;
            seen[@backingInt(arm)] = true;
            arms[i] = arm;
        }
        return .{ .options = options, .arms = arms };
    }
    return null;
}

fn compileGraphRecovery(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, menu: RecoveryMenu, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, texts: *TextList) !Compiled {
    const source = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try menu.options.resolve(data, record)), 3, false);
    var choices: TokenList = .empty;
    var expected: TokenList = .empty;
    defer expected.deinit(allocator);
    for (menu.arms, 0..) |arm, i| {
        if (i != 0) {
            try choices.append(allocator, .{ .kind = .newline });
            try expected.append(allocator, .{ .kind = .newline });
        }
        const label: []const u8 = switch (arm) {
            .rest => "Rest",
            .leave => "Leave",
            .save => "Save",
        };
        try choices.appendSlice(allocator, try speakerTokens(allocator, label));
        try expected.appendSlice(allocator, try speakerTokens(allocator, if (arm != .leave) label else if (i == 0) "Don't save" else "Don't rest"));
    }
    if (!tokens_mod.equalTokens(source, expected.items)) return error.InvalidText;
    const id = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, texts, room, try choices.toOwnedSlice(allocator)), null, 3);
    const branch_index = cmds.items.len;
    try cmds.append(allocator, command(.branch_choice));
    var targets: std.ArrayList(u16) = .empty;
    for (menu.arms, 0..) |arm, i| {
        if (i != 0) try targets.append(allocator, @intCast(cmds.items.len));
        switch (arm) {
            .rest => try cmds.append(allocator, command(.party_restore)),
            .save => {
                var save = command(.service);
                save.set(.facility, .save_point);
                try cmds.append(allocator, save);
            },
            .leave => {},
        }
        try cmds.append(allocator, command(.end_stream));
    }
    cmds.items[branch_index].set(.targets, targets.items);
    return finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &anchors);
}

const PartyDeparture = struct { cleanup: usize, leave: usize, member: []const u8 };

// Match the recruit update and the full descriptor cleanup before a
// party removal; mode 2 and the actor copies are not emitted by Python.
fn graphPartyDeparture(data: []const u8, entity: region.Entity, graph: region.FieldGraph, party_ids: []const ?[]const u8) ?PartyDeparture {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const class = sourceTail(data, entity.stream_offsets[0]);
    if (entity.flags != 3 or entity.id == 0 or entity.id >= 108 or guard.len < 2 or guard[0] != 0x0E or
        !std.mem.startsWith(u8, class, &.{ 0x11, @intCast(entity.id) })) return null;
    const member_id = guard[1];
    if (member_id >= party_ids.len) return null;
    const member = party_ids[member_id] orelse return null;
    var found: ?PartyDeparture = null;
    for (graph.instructions, 0..) |instruction, i| {
        const row = instruction.row;
        if (row.op != 0x4B or !std.mem.eql(u8, row.operands, &.{ 2, @intCast(entity.id), 2 })) continue;
        if (found != null or i == 0) return null;
        const toggle = graph.instructions[i - 1];
        if (toggle.end != row.pc or toggle.row.op != 0x45 or !std.mem.eql(u8, toggle.row.operands, &.{@intCast(entity.id)})) return null;
        const raw = data[instruction.end..];
        if (raw.len < 33) return null;
        const a = raw[2];
        const b = raw[15];
        if (a >= 0x40 or b >= 0x40 or a == b or !std.mem.startsWith(u8, raw, &.{
            6,    1,         a,    2, 2,  6,  1,    a,  1,    4,
            6,    2,         a,    1, 15, b,  1,    15, 6,    2,
            a,    2,         10,   b, 2,  10, 0x3A, a,  0x3A, b,
            0x20, member_id, 0xFD,
        })) return null;
        found = .{ .cleanup = row.pc, .leave = instruction.end + 30, .member = member };
    }
    return found;
}

fn graphStoryClearExit(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 0 and entity.id == 0 and entity.stream_offsets[0] == null and
        isDirectWarpPredicate(sourceTail(data, entity.stream_offsets[1])) and
        raw.len >= 8 and raw[0] == 0x29 and raw[2] != 0 and raw[3] == 3 and raw[4] < 0x80 and raw[7] == 0xFD;
}

const FadePlacement = struct { first: usize, second: usize, x: u8, y: u8 };

// Two reciprocal scenery swaps bracket a Hero placement. Only the
// source operations inside these verified fade blocks may be projected out.
fn graphFadePlacement(data: []const u8, graph: region.FieldGraph, count: usize, width: usize, height: usize) ?FadePlacement {
    var first: ?struct { pc: usize, show: u8, hide: u8 } = null;
    var result: ?FadePlacement = null;
    for (graph.instructions) |instruction| {
        const pc = instruction.row.pc;
        if (instruction.row.op != 0x30) continue;
        const raw = data[pc..];
        if (pc == 0 or data[pc - 1] != 0x24 or raw.len < 12 or !std.mem.startsWith(u8, raw, &.{ 0x30, 0x40, 0xFE }) or raw[6] != 0x0F or
            raw[3] == raw[7] or @max(raw[3], raw[7]) >= count or raw[4] >= width or raw[5] >= height) return null;
        if (first == null) {
            if (!std.mem.startsWith(u8, raw[8..], &.{ 0x3A, 0x80, 0x31, 0x25, 0x4C, 2, 0 })) return null;
            first = .{ .pc = pc, .show = raw[3], .hide = raw[7] };
        } else {
            const prior = first.?;
            if (result != null or raw.len < 21 or raw[3] != prior.hide or raw[7] != prior.show or
                !std.mem.startsWith(u8, raw[8..], &.{ 7, 0x80, 1 }) or !std.mem.startsWith(u8, raw[12..], &.{ 7, 0x80, 2 }) or
                !std.mem.eql(u8, raw[16..21], &.{ 0x31, 0x26, 0, 2, 0x25 }) or raw[11] >= width or raw[15] >= height) return null;
            result = .{ .first = prior.pc, .second = pc, .x = raw[11], .y = raw[15] };
        }
    }
    return result;
}

const SceneryRelocation = struct {
    init_pc: usize,
    // Canonical scenery model: static objects precede the relocated copy.
    append_index: usize,
    swap: [7]u8,
    flag: [2]u8,

    fn effects(self: SceneryRelocation) [2]InitEffect {
        return .{ .{ .scenery_append = @intCast(self.append_index) }, .{ .scenery_stage = self.swap[6] } };
    }
};

fn graphSceneryRelocation(data: []const u8, entities: []const region.Entity, section: usize, count: usize) !?SceneryRelocation {
    const table = (try pointerAt(data, section + 0x28)) orelse return null;
    if (count < 2 or count > (data.len - table) / 5) return null;
    var found: ?SceneryRelocation = null;
    for (entities) |entity| {
        if (!gateInitializer(entity)) continue;
        const raw = sourceTail(data, entity.stream_offsets[2]);
        // Additional templates change the exported append index.
        const guard = sourceTail(data, entity.stream_offsets[1]);
        if (raw.len < 10 or !std.mem.eql(u8, raw[0..3], &.{ 0x30, 0x40, 0xFE }) or raw[6] != 0x0F or
            !std.mem.eql(u8, raw[8..10], &.{ 0x31, 0xFD }) or guard.len < 4 or guard[0] != 7 or guard[2] == 0 or guard[3] != 6) return null;
        const active = raw[3];
        const hidden = raw[7];
        if (found != null or active >= count or hidden >= count or active == hidden) return null;
        const pos = raw[4..6];
        if (!std.mem.eql(u8, pos, data[table + 5 * @as(usize, hidden) ..][0..2]) or
            std.mem.eql(u8, pos, data[table + 5 * @as(usize, active) ..][0..2])) return null;
        found = .{ .init_pc = entity.stream_offsets[2].?, .append_index = count, .swap = raw[1..8].*, .flag = guard[1..3].* };
    }
    return found;
}

fn graphRelocationBody(data: []const u8, pc: usize, relocation: SceneryRelocation) bool {
    return pc >= 6 and pc <= data.len and std.mem.eql(u8, data[pc - 6 .. pc], &.{ 9, relocation.flag[0], relocation.flag[1], 0x41, 0xF3, 0x30 }) and
        std.mem.startsWith(u8, data[pc..], &relocation.swap) and
        std.mem.startsWith(u8, data[pc + relocation.swap.len ..], &.{0x31});
}

fn graphResetExit(data: []const u8, entity: region.Entity) ?[]const u8 {
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 13 or raw[0] != 0x30 or !isDirectWarpPredicate(sourceTail(data, entity.stream_offsets[1]))) return null;
    var pos: usize = 1;
    var masks: [256]u8 = @splat(0);
    while (raw.len - pos >= 3 and raw[pos] == 0x29 and pos < 25) : (pos += 3) {
        const mask = raw[pos + 2];
        if (mask == 0 or masks[raw[pos + 1]] & mask != 0) return null;
        masks[raw[pos + 1]] |= mask;
    }
    if (pos < 7 or raw.len - pos < 6 or !std.mem.startsWith(u8, raw[pos..], &.{ 0x31, 3 }) or raw[pos + 2] >= 0x80 or raw[pos + 5] != 0xFD) return null;
    return raw[1..pos];
}

fn graphSavePoint(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x46, 0x43, 7, 0xFF, 0xFD });
}

fn simpleSavePoint(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        (std.mem.startsWith(u8, raw, &.{ 0x43, 7, 0xFF, 0xFD }) or
            std.mem.startsWith(u8, raw, &.{ 0x46, 0x43, 7, 0xFF, 0xFD }));
}

fn mansionSavePoint(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, raw, &.{ 0x17, 0x80, 0x12, 1, 8, 4, 1, 2, 2, 0x18, 0x46, 0x43, 7, 0xFF, 0xFD });
}

const ServiceExtents = struct {
    storage: ?SourceExtent = null,
    tablet: ?SourceExtent = null,
    library: ?SourceExtent = null,
};

const TemporaryCast = struct { order_pc: usize, place_pc: usize, release_pc: usize, slots: usize };

fn graphInventoryCast(graph: region.FieldGraph, party_ids: []const ?[]const u8, allow_story_prefix: bool) ?TemporaryCast {
    const rows = graph.instructions;
    if (rows.len < 5 or !(rows[0].row.op == 0x10 or (allow_story_prefix and rows[0].row.op == 9 and rows[0].end == rows[1].row.pc and rows[1].row.op == 0x10))) return null;
    var order: ?usize = null;
    var release: ?usize = null;
    for (rows, 0..) |instruction, i| {
        switch (instruction.row.op) {
            0x3B => {
                if (order != null or i + 2 >= rows.len or instruction.end != rows[i + 1].row.pc or
                    rows[i + 1].row.op != 0x36 or rows[i + 1].end != rows[i + 2].row.pc or rows[i + 2].row.op != 0x33) return null;
                const ids = instruction.row.operands;
                if (ids.len < 3 or ids.len > 7 or ids[0] != ids.len - 1 or ids[1] != 8) return null;
                var used: [256]bool = @splat(false);
                for (ids[1..]) |id| {
                    if (id >= party_ids.len or party_ids[id] == null or used[id]) return null;
                    used[id] = true;
                }
                order = i;
            },
            0x37 => {
                if (release != null or order == null or i + 1 >= rows.len or
                    instruction.end != rows[i + 1].row.pc or rows[i + 1].row.op != 0x38) return null;
                release = instruction.row.pc;
            },
            else => {},
        }
    }
    const i = order orelse return null;
    return .{ .order_pc = rows[i].row.pc, .place_pc = rows[i + 1].row.pc, .release_pc = release orelse return null, .slots = rows[i].row.operands[0] - 1 };
}

fn graphTemporaryCast(graph: region.FieldGraph, party_ids: []const ?[]const u8, width: usize, height: usize) ?TemporaryCast {
    if (graph.instructions.len < 3 or graph.instructions[0].row.op != 0x10) return null;
    var cast: ?TemporaryCast = null;
    for (graph.instructions[0 .. graph.instructions.len - 1], graph.instructions[1..]) |order, placement| {
        if (order.row.op != 0x3B or placement.row.op != 0x34 or order.end != placement.row.pc) continue;
        if (cast != null) return null;
        const ids = order.row.operands;
        const places = placement.row.operands;
        if (ids.len < 3 or ids.len > 7 or ids[0] != ids.len - 1 or ids[1] != 8 or
            places.len < 5 or places[0] != ids.len - 2 or places.len != 1 + 4 * @as(usize, places[0])) return null;
        var used: [256]bool = @splat(false);
        for (ids[1..]) |id| {
            if (id >= party_ids.len or party_ids[id] == null or used[id]) return null;
            used[id] = true;
        }
        var p: usize = 1;
        while (p < places.len) : (p += 4) {
            const id = places[p];
            if (id == 8 or !used[id] or (places[p + 1] != 0 and places[p + 1] != 2) or
                places[p + 2] >= width or places[p + 3] >= height) return null;
            used[id] = false;
        }
        var release: ?usize = null;
        for (graph.instructions) |instruction| {
            if (instruction.row.op != 0x39) continue;
            if (release != null or instruction.row.pc <= placement.row.pc) return null;
            release = instruction.row.pc;
        }
        cast = .{ .order_pc = order.row.pc, .place_pc = placement.row.pc, .release_pc = release orelse return null, .slots = places[0] };
    }
    return cast;
}

const CounterMenu = struct { guard: []const u8, choice: []const u8, writes_story: bool };

fn graphCounterMenu(data: []const u8, entity: region.Entity) ?CounterMenu {
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (guard.len < 10 or raw.len < 14 or guard[0] != 0x10 or guard[2] != 0x0B or guard[5] != 0x0C or
        !std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 0, 0x0B }) or
        !std.mem.eql(u8, raw[5..10], &.{ 0x12, 0, guard[1], 0x1C, 0 }) or
        !std.mem.eql(u8, raw[12..14], &.{ 2, 0x0C })) return null;
    const writes_story = raw.len >= 17 and raw[14] == 9;
    if (writes_story) {
        if (!std.mem.startsWith(u8, guard[8..], &.{ 8, raw[15], raw[16], 0x15, 8, 3, 6 }) or raw[16] == 0) return null;
    } else if (!std.mem.startsWith(u8, guard[8..], &.{ 3, 6 })) return null;
    const tail = raw[if (writes_story) @as(usize, 17) else 14..];
    if (tail.len < 31 or !std.mem.startsWith(u8, tail, &.{ 0x17, 0x80, 0x12, 1, 8, 0x1C, 1 }) or
        !std.mem.startsWith(u8, tail[9..], &.{ 5, 0, 3, 1, 0x18, 0x46, 0x2F, 0x83, 0xFC, 0xFB, 0x43, 0xFF, 7, 0xFD, 0xFC, 0xFD, 0xFB, 0x46, 0x43, 7, 0xFF, 0xFD })) return null;
    return .{ .guard = guard[0..8], .choice = tail[0..31], .writes_story = writes_story };
}

fn graphCoordinateReply(data: []const u8, entity: region.Entity) bool {
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null) return false;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    var raw = sourceTail(data, entity.stream_offsets[2]);
    if (guard.len < 10 or guard[0] != 0x10 or guard[2] != 0x0B or guard[5] != 0x0C or
        !std.mem.eql(u8, guard[8..10], &.{ 3, 6 }) or !takeBytes(&raw, &.{ 0x11, 0x80, 0 })) return false;
    if (raw.len >= 3 and raw[0] == 0x11 and raw[1] < 0x40 and raw[2] <= 3) raw = raw[3..];
    return raw.len >= 16 and raw[0] == 0x0B and
        std.mem.eql(u8, raw[2..7], &.{ 0x12, 0, guard[1], 0x1C, 0 }) and
        std.mem.eql(u8, raw[9..14], &.{ 2, 0x0C, 0x46, 0x43, 0xFF }) and raw[15] == 0xFD;
}

fn graphPartyProxy(data: []const u8, entity: region.Entity) bool {
    if (entity.flags != 0x802 or entity.id != 0) return false;
    const cls = sourceTail(data, entity.stream_offsets[0]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return cls.len >= 5 and cls[0] == 0x10 and cls[1] != 0 and
        std.mem.eql(u8, cls[2..5], &.{ 0x0F, cls[1], 6 }) and
        std.mem.startsWith(u8, guard, &.{ 0x10, cls[1], 0x0F, cls[1], 5, 6 }) and
        raw.len >= 7 and raw[0] == 0x0B and std.mem.eql(u8, raw[2..7], &.{ 0x12, 0, cls[1], 0x1C, 0 });
}

fn graphRecruitServiceProxy(data: []const u8, entity: region.Entity) bool {
    if (entity.flags != 0x802 or entity.id != 0) return false;
    const cls = sourceTail(data, entity.stream_offsets[0]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return cls.len >= 3 and cls[0] == 0x10 and cls[1] != 0 and cls[2] == 6 and
        std.mem.startsWith(u8, guard, &.{ 0x10, cls[1], 5, 6 }) and raw.len >= 4 and
        std.mem.startsWith(u8, raw, &.{ 0x43, 0x80 }) and raw[3] == 0xFD;
}

const GraphHandoff = struct { pc: usize, point: ?u8, target: MenuTarget, world_entry: ?[]const u8 = null };
const SceneryGate = struct { entry: usize, write_pc: usize, closed: usize, open: usize };

/// The reference keeps the flag and surrounding choice, but projects
/// neither the paired initializers nor the in-stream scenery swap.
fn graphSceneryGate(data: []const u8, entities: []const region.Entity, count: usize, width: usize, height: usize) ?SceneryGate {
    for (entities) |closed| {
        if (!gateInitializer(closed)) continue;
        const guard = sourceTail(data, closed.stream_offsets[1]);
        const raw = sourceTail(data, closed.stream_offsets[2]);
        if (guard.len < 4 or guard[0] != 8 or guard[2] == 0 or guard[3] != 6 or raw.len < 10 or
            !std.mem.startsWith(u8, raw, &.{ 0x30, 0x40, 0xFE }) or
            raw[6] != 0x0F or !std.mem.eql(u8, raw[8..10], &.{ 0x31, 0xFD })) continue;
        const a = raw[3];
        const b = raw[7];
        const x = raw[4];
        const y = raw[5];
        if (a == b or a >= count or b >= count or x >= width or y >= height) continue;
        const open = for (entities) |entity| {
            if (!gateInitializer(entity)) continue;
            if (std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, guard[1], guard[2], 6 }) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x30, 0x0F, a, 0x40, 0xFE, b, x, y, 0x31, 0xFD })) break entity;
        } else continue;
        for (entities) |choice| {
            if (choice.flags != 0 or choice.id != 0 or choice.stream_offsets[0] != null) continue;
            if (!std.mem.startsWith(u8, sourceTail(data, choice.stream_offsets[1]), guard[0..3])) continue;
            const action = sourceTail(data, choice.stream_offsets[2]);
            // A bounded write at the accepted arm, not a blanket 40/0F omission.
            const prefix = [_]u8{ 0x2F, 0x82, 0xFB, 9, guard[1], guard[2], 0x0F, a, 0x40, 0xFE, b, x, y, 0xFB, 0xFD };
            if (std.mem.indexOf(u8, action[0..@min(128, action.len)], &prefix)) |p| {
                const entry = choice.stream_offsets[2].?;
                return .{ .entry = entry, .write_pc = entry + p + 6, .closed = closed.stream_offsets[2].?, .open = open.stream_offsets[2].? };
            }
        }
    }
    return null;
}

fn gateInitializer(entity: region.Entity) bool {
    return entity.flags == 0x10 and entity.id == 0 and entity.x_half == 0 and entity.y_half == 0 and entity.stream_offsets[0] == null;
}

fn warriorsHouse(data: []const u8, entities: []const region.Entity) bool {
    if (entities.len != 16 or !gateInitializer(entities[14])) return false;
    const init = entities[14];
    if (!std.mem.startsWith(u8, sourceTail(data, init.stream_offsets[1]), &.{ 7, 0xCB, 8, 8, 0xCB, 16, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, init.stream_offsets[2]), &.{ 0x30, 7, 7, 1, 48, 7, 7, 2, 14, 7, 7, 3, 0xF2, 0x31, 0xFD })) return false;
    for ([_]struct { index: usize, character: u8, len: usize, digest: []const u8 }{
        .{ .index = 0, .character = 140, .len = 0x108, .digest = "f51288e1b3d33821587c90709dca7ba86d51929035a99c05c426278cdce91cf2" },
        .{ .index = 1, .character = 140, .len = 0x0F, .digest = "3c838a7c09ac64776f35e1659dd7a7762b7a1fa7fd00fcc5ed4d33cde68596a3" },
        .{ .index = 3, .character = 63, .len = 0xD4, .digest = "452c7213f7b024b291da4e67f71b5ab1828bd7990d3efb33246f3bed8ebe7187" },
        .{ .index = 5, .character = 33, .len = 0x3A, .digest = "5f3ce1b010c5e554a9284382d558722dfcb90c8249c5b58b358956479675e83f" },
        .{ .index = 9, .character = 35, .len = 0x6A, .digest = "672d43e0069d2cf4bb433bbe04c667507824c92b31bb09b5ecc74cdd779d6eb8" },
        .{ .index = 10, .character = 140, .len = 0x68, .digest = "49569049279813b18726115f5a3d49ac4df69b3fcf6e7712d2dd1dfcdf0c355a" },
        .{ .index = 11, .character = 35, .len = 0x32, .digest = "693d1309cdc83c3261ab93560aa67dbb6a0557d5bf8176f98f30e55f13c748fb" },
        .{ .index = 13, .character = 140, .len = 0x64, .digest = "15e1fa21f94846e3d8e95fe5d1f6d0e34e766292a925b620e3bcd851f838538f" },
    }) |shape| {
        const entity = entities[shape.index];
        const raw = sourceTail(data, entity.stream_offsets[2]);
        if (entity.id != shape.character or entity.flags != 3 or raw.len < shape.len or
            !std.mem.eql(u8, &identity.sha256Hex(raw[0..shape.len]), shape.digest)) return false;
    }
    return true;
}

fn graphBathhouse(data: []const u8, entity: region.Entity) bool {
    if (entity.id != 95 or entity.flags & 1 == 0) return false;
    const cls = sourceTail(data, entity.stream_offsets[0]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return std.mem.startsWith(u8, cls, &.{ 0x10, 95, 0x0F, 95, 6 }) and raw.len >= 12 and raw[0] == 0x0B and
        std.mem.eql(u8, raw[2..7], &.{ 0x12, 0, 95, 0x1C, 0 }) and
        std.mem.eql(u8, raw[9..12], &.{ 2, 0x0C, 0xFD });
}

fn graphCeremonyReturn(data: []const u8, pc: usize) bool {
    return (pc >= 6 and std.mem.startsWith(u8, data[pc - 6 ..], &.{ 0x42, 0x14, 0x0A, 0x0F, 0x41, 8, 3, 0xFC })) or
        (pc >= 7 and std.mem.startsWith(u8, data[pc - 7 ..], &.{ 0x42, 0x14, 0x24, 0x0A, 0x0F, 0x41, 8, 3, 0xFC }));
}

fn graphCounterReturn(data: []const u8, pc: usize) bool {
    return pc >= 7 and std.mem.startsWith(u8, data[pc - 7 ..], &.{9}) and
        std.mem.startsWith(u8, data[pc - 4 ..], &.{ 0x41, 2, 0x42, 0x14, 3, 0xFC });
}

fn graphCallback(data: []const u8, index: u8) !?usize {
    const root = (try pointerAt(data, 0)) orelse return null;
    const table = (try pointerAt(data, root + 16)) orelse return null;
    return pointerAt(data, table + 4 * @as(usize, index));
}

fn callbackWords(data: []const u8, start: usize, words: []const u32) bool {
    if (start > data.len or words.len > (data.len - start) / 4) return false;
    for (words, 0..) |word, i| {
        if ((readU32(data, start + 4 * i) catch return false) != word) return false;
    }
    return true;
}

fn vz1DelayCallback(data: []const u8, index: u8) bool {
    const callback = (graphCallback(data, index) catch return false) orelse return false;
    // Both wrappers allocate 0x50 through vtable +0x48 and save the result.
    const common = [_]u32{
        0x3C028002, 0x8C421890, 0x27BDFFE8, 0xAFBF0014, 0xAFB00010, 0x8C421BC4, 0,
        0x8C420048, 0x00808021, 0x0040F809, 0x34040050, 0x3C018002, 0xAC224B58, 0xA4400000,
    };
    const mode: []const u32 = switch (index) {
        3 => &.{0xA4400004},
        4 => &.{ 0x34030001, 0xA4430004 },
        else => return false,
    };
    return callbackWords(data, callback, &common) and
        callbackWords(data, callback + common.len * 4, mode) and
        callbackWords(data, callback + (common.len + mode.len) * 4, &.{ 0x3C028001, 0x24420240, 0xAE020498, 0x2402FFFF, 0x8FBF0014, 0x8FB00010, 0x03E00008, 0x27BD0018 }) and
        // The installed continuation reads the saved allocation and its mode.
        callbackWords(data, 0x240, &.{
            0x27BDFFC8, 0xAFB40028, 0x0080A021, 0x3C048002, 0x8C844B58, 0xAFBF0030,
            0xAFB5002C, 0xAFB30024, 0xAFB20020, 0xAFB1001C, 0xAFB00018, 0x84830004,
        });
}

fn vz1DelayOnlyRoom(data: []const u8, main_body: []const u8, entities: []const region.Entity) bool {
    if (entities.len != 6 or !reviewedWarpRequest(main_body, 6) or !vz1DelayCallback(data, 3) or !vz1DelayCallback(data, 4)) return false;
    for (entities[0..3], [_]u8{ 8, 2, 180 }, [_]u16{ 3, 3, 0x603 }) |entity, id, flags| {
        if (entity.id != id or entity.flags != flags or entity.x_half != 255 or entity.y_half != 255 or
            !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 6, 0xFF, 0, 0 }) or
            !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) or
            !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) return false;
    }
    const pump = entities[3];
    if (!gateInitializer(pump) or !std.mem.startsWith(u8, sourceTail(data, pump.stream_offsets[1]), &.{6}) or
        !std.mem.startsWith(u8, sourceTail(data, pump.stream_offsets[2]), &.{
            0x30, 0x3A, 0x80, 7,  2, 1, 27, 7, 2,    2, 8, 7,    0,    1, 26, 7, 0, 2, 8,
            7,    1,    1,    27, 7, 1, 2,  5, 0x26, 8, 9, 0x31, 0xFD,
        })) return false;
    const guards = [_][]const u8{ &.{ 0x10, 2, 6 }, &.{6} };
    const actions = [_][]const u8{
        &.{ 0x0A, 50, 0x32, 0, 4, 1, 2, 40, 5, 0x32, 1, 4, 1, 2, 40, 5, 0x33, 0x0A, 50, 0x41, 6, 0x43, 0xFF, 4, 0xFD },
        &.{
            0x0A, 50, 0x32, 2, 4, 1, 10,   20, 5, 0x33, 0x4D, 3,  2, 1,    0x0A, 5,  0x4D, 3, 2,    2,    0x4D, 2,    2,
            0x0A, 5,  0x4D, 3, 2, 0, 0x32, 2,  4, 1,    10,   20, 5, 0x33, 0x0A, 50, 0x41, 6, 0x43, 0xFF, 3,    0xFD,
        },
    };
    for (entities[4..6], guards, actions) |entity, guard, action| {
        if (entity.flags != 0 or entity.id != 0 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null or
            !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), guard) or
            !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), action)) return false;
    }
    return true;
}

fn graphServiceExtent(data: []const u8, main: []const u8, index: u8) ?SourceExtent {
    const callback = (graphCallback(data, index) catch return null) orelse return null;
    if (!callbackWords(data, callback, &.{ 0x3C02801C, 0x8C429BC4, 0x3C03801C, 0x8C63B4B8 }) or
        !callbackWords(data, callback + 0x20, &.{ 0x8C420004, 0x8C700000 }) or
        !callbackWords(data, callback + 0x60, &.{ 0x8C620010, 0, 0x0040F809, 0x3C058008 })) return null;
    const descriptor = readU32(data, callback + 0x5C) catch return null;
    const slot = descriptor & 0xFFFF;
    if (descriptor >> 16 != 0x8E04 or slot >= 32 or slot % 4 != 0) return null;
    const group = catalog_reader.vword(main, items.main_base, 0x8016B358) catch return null;
    const record = catalog_reader.vword(main, items.main_base, group +| slot) catch return null;
    const size = catalog_reader.vword(main, items.main_base, record) catch return null;
    const lba = catalog_reader.vword(main, items.main_base, record +| 4) catch return null;
    return .{ .size = size, .lba = lba };
}

fn graphOverlayFacility(data: []const u8, main: []const u8, index: u8, extents: ServiceExtents) ?ServiceKind {
    const extent = graphServiceExtent(data, main, index) orelse return null;
    inline for (.{ "storage", "tablet", "library" }) |name| {
        if (@field(extents, name)) |expected| {
            if (extent.lba == expected.lba and extent.size == expected.size) return @field(ServiceKind, name);
        }
    }
    return null;
}

fn graphTerminalReplyCallback(data: []const u8, index: u8) bool {
    const callback = (graphCallback(data, index) catch return false) orelse return false;
    const address_load = readU32(data, callback + 4) catch return false;
    return address_load >> 16 == 0x2442 and
        callbackWords(data, callback, &.{0x3C028005}) and
        callbackWords(data, callback + 8, &.{ 0xAC820494, 0x34020003, 0xA08204E0, 0xAC800498, 0x03E00008, 0x2402FFFF });
}

fn graphCounterCallback(data: []const u8, index: u8) bool {
    const callback = (graphCallback(data, index) catch return false) orelse return false;
    const high = readU32(data, callback) catch return false;
    const low = readU32(data, callback + 4) catch return false;
    const mode = readU32(data, callback + 12) catch return false;
    if (high >> 16 == 0x3C02 and (high & 0xFFFF == 0x8005 or high & 0xFFFF == 0x8007) and
        low >> 16 == 0x2442 and mode >> 16 == 0x3402 and mode & 0xFFFF >= 4 and mode & 0xFFFF <= 6)
        return callbackWords(data, callback + 8, &.{0xAC820494}) and
            callbackWords(data, callback + 16, &.{ 0xA08204E0, 0xAC800498, 0x03E00008, 0x2402FFFF });
    // The longer coordinate-reply wrapper gathers actor state before
    // installing mode 2. Match both ends, not merely the callback index.
    return callbackWords(data, callback, &.{ 0x3C03801B, 0x34638000, 0x3C0C801C, 0x8D8CB4B4, 0x00004021, 0x34070100 }) and
        callbackWords(data, callback + 0x20, &.{ 0xA0400000, 0x24E7FFFF, 0x04E1FFFD, 0x2442FFFF }) and
        callbackWords(data, callback + 0xD0, &.{ 0xAC820494, 0x34020002, 0xA08204E0, 0xAC800498, 0x03E00008, 0x2402FFFF });
}

fn graphContinuationCallback(data: []const u8, index: u8, slot: u16) bool {
    const callback = (graphCallback(data, index) catch return false) orelse return false;
    const resume_word = readU32(data, callback + 18 * 4) catch return false;
    if (resume_word >> 16 != 0x2442) return false;
    const resume_offset: i16 = @bitCast(@as(u16, @truncate(resume_word)));
    return resume_offset >= 0 and @rem(resume_offset, 4) == 0 and
        callbackWords(data, @intCast(resume_offset), &.{ 0x27BDFFE0, 0xAFBF001C, 0xAFB20018, 0xAFB10014, 0xAFB00010, 0x00809021, 0x3C10801B }) and
        callbackWords(data, callback, &.{
            0x3C02801C, 0x8C42B4B8, 0x27BDFFE8,                  0xAFBF0014, 0xAFB00010,  0x8C420000, 0x00808021,
            0x3C03801C, 0x8C639BC4, 0x8C440000 | @as(u32, slot), 0x8C620010, 0,           0x0040F809, 0x3C058008,
            0x2402FFFF, 0x3C01801C, 0xA422A01E,                  0x3C028001, resume_word, 0xAE020498, 0x2402FFFF,
            0x8FBF0014, 0x8FB00010, 0x03E00008,                  0x27BD0018,
        });
}

fn graphHeroChoiceCallback(data: []const u8, index: u8) bool {
    const callback = (graphCallback(data, index) catch return false) orelse return false;
    return callbackWords(data, callback + 18 * 4, &.{0x244200C4}) and graphContinuationCallback(data, index, 0);
}

fn graphHeroChoiceTrack(args: []const u8) bool {
    return std.mem.eql(u8, args, &.{ 0x80, 1, 1, 2, 0, 5 }) or
        std.mem.eql(u8, args, &.{ 0x80, 1, 1, 5 }) or std.mem.eql(u8, args, &.{ 0x80, 1, 2, 5 });
}

fn graphDeferredActorInit(data: []const u8, entity: region.Entity, entities: []const region.Entity, width: usize, height: usize) bool {
    if (entity.flags != 0x10 or entity.id != 0 or entity.stream_offsets[0] != null or entity.x_half != 0 or entity.y_half != 0) return false;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 11 or raw[0] != 0x30) return false;
    const park_hero = std.mem.startsWith(u8, raw[1..], &.{ 7, 0x80, 1, 0xFF, 7, 0x80, 2, 0xFF });
    const hero = park_hero and raw[9] == 0x26;
    const camera_tail = park_hero and !hero;
    // These initializers are source-only in the reference: the ordinary
    // pulls target conditional descriptors, and the camera variant first
    // parks Hero off-map. Do not emit partial coordinate writes.
    var pos: usize = if (hero) 12 else if (camera_tail) 9 else 1;
    var seen: usize = 0;
    while (pos <= raw.len and raw.len - pos >= 2) {
        if (std.mem.startsWith(u8, raw[pos..], &.{ 0x31, 0xFD })) return !camera_tail and seen > 0 and (!hero or seen == 2);
        if (camera_tail and raw[pos] == 0x26) {
            return seen == 1 and raw.len - pos >= 5 and raw[pos + 1] < width and raw[pos + 2] < height and
                std.mem.startsWith(u8, raw[pos + 3 ..], &.{ 0x31, 0xFD });
        }
        if (raw.len - pos < 8 or raw[pos] != 7 or raw[pos + 2] != 1 or raw[pos + 4] != 7 or
            raw[pos + 5] != raw[pos + 1] or raw[pos + 6] != 2 or seen >= 4) return false;
        const selector = raw[pos + 1];
        var slot: usize = 0;
        const actor = for (entities) |candidate| {
            if (candidate.flags & 0x101 == 0 or candidate.stream_offsets[0] == null) continue;
            if (slot == selector) break candidate;
            slot += 1;
        } else return false;
        if (selector >= 0x40 or actor.flags & ~@as(u16, 7) != 0) return false;
        if (camera_tail) {
            const cls = sourceTail(data, actor.stream_offsets[0]);
            const id = std.math.cast(u8, actor.id) orelse return false;
            if (raw[pos + 3] >= width or raw[pos + 7] >= height or cls.len < 5 or
                !std.mem.startsWith(u8, cls, &.{ 0x10, id, 0x0F, id, 6 })) return false;
            pos += 8;
        } else if (!hero) {
            const cls = sourceTail(data, actor.stream_offsets[0]);
            const guard = sourceTail(data, entity.stream_offsets[1]);
            if (raw[pos + 3] != 0xFE or raw[pos + 7] != 0xFE or cls.len < 2 or cls[0] != 0x10 or
                guard.len < 7 or guard[0] != 7 or guard[3] != 8 or guard[6] != 6) return false;
            pos += 8;
        } else {
            if (raw[10] >= width or raw[11] >= height or raw[pos + 3] >= width or raw[pos + 7] >= height or
                raw.len - pos < 11 or raw[pos + 8] != 0x11 or raw[pos + 9] != selector or raw[pos + 10] > 3) return false;
            pos += 11;
        }
        seen += 1;
    }
    return false;
}

const InitEffect = union(enum) {
    story: struct { set: bool, index: u8, mask: u8 },
    actor_axis: struct { entity: u8, x_axis: bool, cell: u8, if_constructed: bool = false },
    actor_point: struct { entity: u8, point: collision.Point },
    actor_facing: struct { entity: u8, transition: u8, if_constructed: bool = false },
    actor_motion: struct { entity: u8, increment: u8, if_constructed: bool = false },
    actor_park: struct { entity: u8, if_constructed: bool = false },
    scenery_stage: u16,
    scenery_append: u16,
    hero_facing: u8,
    hero: collision.Point,
    camera: collision.Point,

    fn sceneryCommand(self: InitEffect) CommandBuilder {
        return switch (self) {
            .scenery_stage => |object| .from(.{ .kind = .scenery_stage, .scenery_object = object }),
            .scenery_append => |object| .from(.{ .kind = .scenery_append, .scenery_object = object }),
            else => unreachable,
        };
    }
};

const InitEffects = struct {
    effects: std.ArrayList(InitEffect) = .empty,
    positioned: std.StaticBitSet(255) = .empty,
    presentation: bool = false,
};

fn rikonHarbor(data: []const u8, entities: []const region.Entity) bool {
    if (entities.len != 23 or !gateInitializer(entities[15]) or
        entities[0].flags != 3 or entities[0].id != 112 or entities[0].x_half != 254 or entities[0].y_half != 254 or
        entities[1].flags != 1 or entities[1].id != 112 or entities[1].stream_offsets[0] != null or
        !std.mem.startsWith(u8, sourceTail(data, entities[0].stream_offsets[0]), &.{ 7, 198, 2, 8, 192, 32, 8, 193, 1, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[15].stream_offsets[1]), &.{ 7, 198, 2, 8, 192, 32, 8, 193, 1, 7, 193, 32, 7, 193, 64, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[17].stream_offsets[1]), &.{ 0x15, 2, 0x14, 0xFF, 4, 8, 161, 32, 0x0C, 5, 10, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[18].stream_offsets[1]), &.{ 8, 161, 32, 0x0C, 5, 10, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[17].stream_offsets[2]), &.{ 9, 161, 32, 9, 161, 64, 0xFD }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[18].stream_offsets[2]), &.{ 9, 161, 32, 0xFD })) return false;
    for ([_]u16{ 125, 129, 148 }, 0..) |id, slot| {
        if (initializerActor(entities, @intCast(10 + slot)) != 11 + slot or entities[11 + slot].id != id or
            !std.mem.startsWith(u8, sourceTail(data, entities[11 + slot].stream_offsets[0]), &.{6})) return false;
    }
    for ([_]struct { usize, usize, []const u8 }{
        .{ 0, 37, "1dffe0ed40217d1d32cc1a50a44bd9ebfab7b3b50965827855b4d258bfdf9439" },
        .{ 1, 74, "bd0c45a7ff1ebb1c7fbc7f03ff7b807b16b66290eb27f5df4ebebfdd5a87dd11" },
        .{ 2, 368, "bb7b715c774ade7b2f4299f8ba9cb069eec2d18bb5279a9cca895ee960f83d02" },
        .{ 5, 183, "507b6b38e8230f6dbaad266868dfcdcedbf2cacab3e29d70357b0a78f5aa3bfe" },
        .{ 7, 37, "166a0bbff78937a13e074b06a02760d1b0472c973f9934404142177604a0c800" },
        .{ 15, 27, "4323679f23448d702d3d0e9f9c56dbe4f18403383a8c3c395b109194816f9b76" },
        .{ 16, 15, "706a20806c65aae00e7f41f00bc23d68595e2cbb9e979c6c268f501953c4c4a2" },
    }) |witness| {
        if (!boundedAction(data, entities[witness[0]], witness[1], witness[2])) return false;
    }
    return true;
}

fn initializerActor(entities: []const region.Entity, selector: u8) ?usize {
    if (selector >= 0x40) return null;
    var slot: usize = 0;
    for (entities, 0..) |candidate, i| {
        if (candidate.flags & 0x101 == 0 or candidate.stream_offsets[0] == null) continue;
        if (slot == selector) return if (candidate.id != 0 and candidate.flags & ~@as(u16, 7) == 0) i else null;
        slot += 1;
    }
    return null;
}

// A plain reply cannot move its speaker into range. Keep the population
// record, but do not publish a program for this bounded unplaced reply.
fn sourceOnlyStagedReply(data: []const u8, entities: []const region.Entity, host: usize) bool {
    const actor = entities[host];
    const id = std.math.cast(u8, actor.id) orelse return false;
    if (id == 0 or actor.flags != 3 or actor.x_half < 0xFE or actor.y_half < 0xFE) return false;
    const raw = sourceTail(data, actor.stream_offsets[2]);
    if (raw.len < 11 or initializerActor(entities, raw[1]) != host) return false;
    const standard = raw.len >= 12 and raw[0] == 0x0B and
        std.mem.eql(u8, raw[2..7], &.{ 0x12, 0, id, 0x1C, 0 }) and
        std.mem.eql(u8, raw[9..12], &.{ 2, 0x0C, 0xFD });
    const simple = raw[0] == 0x17 and std.mem.eql(u8, raw[2..7], &.{ 0x12, 1, id, 4, 1 }) and
        std.mem.eql(u8, raw[8..11], &.{ 2, 0x18, 0xFD });
    return standard or simple;
}

fn initializerGuardCovers(classifier: []const u8, guard: []const u8) bool {
    var cursor: usize = 0;
    while (cursor < classifier.len and cursor < 24) : (cursor += 3) {
        if (classifier[cursor] == 6) return true;
        if (classifier.len - cursor < 3 or (classifier[cursor] != 7 and classifier[cursor] != 8)) return false;
        var pos: usize = 0;
        while (pos + 3 <= guard.len and (guard[pos] == 7 or guard[pos] == 8)) : (pos += 3) {
            if (std.mem.eql(u8, classifier[cursor..][0..3], guard[pos..][0..3])) break;
        } else return false;
    }
    return false;
}

/// Resolve the slot against the full constructor order, including inactive
/// reservations. Keep the first pump's effects in source order.
fn sceneInitializer(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, entities: []const region.Entity, entity: region.Entity, width: usize, height: usize) !?InitEffects {
    return sceneInitializerWithScenery(allocator, data, main_body, entities, entity, width, height, null, false);
}

fn gregminsterMusterStage(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{
        0x30, 7, 0x80, 1,   101, 7, 0x80, 2,   120, 7, 0, 1,  103, 7, 0, 2,   123,  7,    1, 1, 98, 7, 1, 2, 125,
        7,    2, 1,    102, 7,   2, 2,    127, 7,   3, 1, 99, 7,   3, 2, 127, 0x31, 0xFD,
    });
}

fn gregminsterMusterSelector(data: []const u8) bool {
    return ((graphCallback(data, 7) catch return false) orelse return false) == 0x7C and
        callbackWords(data, 0x90, &.{ 0x244200E8, 0xAC820498, 0x8C621BC4, 0, 0x8C420048, 0, 0x0040F809, 0x3404005C }) and
        callbackWords(data, 0x230, &.{ 0x3C058005, 0x24A52B60, 0x0040F809 });
}

fn keyakiInnSource(data: []const u8, entities: []const region.Entity) bool {
    if (entities.len != 29 or !gateInitializer(entities[4]) or !gateInitializer(entities[7]) or
        initializerActor(entities, 0) != 10 or initializerActor(entities, 10) != 25 or
        entities[10].id != 119 or entities[25].id != 201 or
        !std.mem.startsWith(u8, sourceTail(data, entities[4].stream_offsets[1]), &.{ 7, 9, 16, 8, 10, 2, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[7].stream_offsets[1]), &.{ 7, 10, 2, 8, 10, 4, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[1].stream_offsets[2]), &.{ 0x41, 0xA4, 0x0A, 10, 0x40, 0xFE, 41, 53, 5, 0x10, 56, 8, 3, 1, 37, 9, 0xFD }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[2].stream_offsets[2]), &.{ 0x41, 0xA4, 0x0A, 10, 0x40, 0xFE, 41, 53, 5, 0x10, 56, 8, 0x41, 0x61, 3, 1, 37, 9, 0xFD }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[10].stream_offsets[0]), &.{ 8, 10, 2, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[25].stream_offsets[0]), &.{6}) or
        entities[9].flags != 8 or entities[9].id != 0 or entities[9].x_half != 56 or entities[9].y_half != 9 or
        entities[23].flags != 3 or entities[23].id != 109 or entities[23].x_half != 254 or entities[23].y_half != 254 or
        entities[9].stream_offsets[2] != entities[23].stream_offsets[2] or
        entities[25].x_half != 254 or entities[25].y_half != 254 or !graphClosedInn(data, entities[25])) return false;
    for ([_]usize{ 13, 16 }, [_]u8{ 2, 1 }, [_]u8{ 19, 20 }) |i, id, text_entry| {
        const actor = entities[i];
        if (actor.flags != 3 or actor.id != id or actor.x_half != 254 or actor.y_half != 254 or
            !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[0]), &.{ 8, 9, 32, 6 }) or
            !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[1]), &.{ 5, 7, 6, 32, 6 }) or
            !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[2]), &.{ 0x17, @as(u8, 3) - id, 0x12, 1, id, 4, 1, text_entry, 2, 0x18, 0xFD })) return false;
    }
    for ([_]struct { usize, usize, []const u8 }{
        .{ 4, 13, "1f63bcba3f4e6be9ae6c17cbb986a67c67b253ebe205eb585ed2eb41d281c027" },
        .{ 5, 162, "50bb77f9eaf575a63bccb1fd0ebadfcdabdd94df0b0da3aca75d434de5449bfc" },
        .{ 7, 20, "a1c67ba35bb2ab1370d760ec0b665bc24263977877ce213d7caaf86321fafbc8" },
        .{ 8, 74, "a60d316c2bf8481da9e7f1b17083d3e95f6924024a6a744f37e695e2ed3baea4" },
        .{ 9, 96, "4164d13412e4caa6428c5e71e4d8c9140bd2ec25fd9b38611ac3cfe16fb2b06a" },
        .{ 11, 602, "7ee54d37b0eeafe5e1dcb057ad2502b069135108212493e6a8a32fdb496c4fd1" },
        .{ 15, 35, "46c6ec68b0fe75d6d153299f99fd8bc86852fb65b8c8038af3008a8241071a45" },
    }) |w| {
        if (!boundedAction(data, entities[w[0]], w[1], w[2])) return false;
    }
    return true;
}

fn sceneInitializerWithScenery(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, entities: []const region.Entity, entity: region.Entity, width: usize, height: usize, scenery: ?u16, conditional_staging: bool) !?InitEffects {
    if (!gateInitializer(entity)) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    // The arrival starts south of Gregminster's collision grid before
    // the separate street track moves the cast back into bounds.
    const arrival_staging = entities.len == 21 and width == 184 and height == 112 and
        std.mem.startsWith(u8, guard, &.{ 8, 25, 1, 6 }) and gregminsterMusterStage(raw);
    const palace_staging = entities.len == 22 and width == 48 and height == 64 and
        entity.stream_offsets[2] == 0x854C and std.mem.startsWith(u8, guard, &.{ 7, 33, 16, 8, 33, 32, 6 }) and
        boundedAction(data, entity, 0x45, "b1501c67e2913295dd291a9cc76a73d0a09ceb6074621a8d15cc677f5b3541b6");
    // Position-qualified, single-effect Hero facing is run by the
    // initializer pump. Its eligibility stays in population.event_selection.
    if (guard.len >= 7 and guard[0] == 0x0B and guard[3] == 0x0C and guard[6] == 6 and
        guard[1] <= guard[2] and guard[4] <= guard[5] and guard[2] < width and guard[5] < height and
        raw.len >= 6 and std.mem.startsWith(u8, raw, &.{ 0x30, 0x11, 0x80 }) and raw[3] <= 3 and
        std.mem.eql(u8, raw[4..6], &.{ 0x31, 0xFD }))
    {
        const transition = catalog_reader.vword(main_body, items.main_base, 0x80171B98 + 4 * @as(u32, raw[3])) catch return null;
        if (transition > 3) return null;
        var result: InitEffects = .{ .presentation = true };
        try result.effects.append(allocator, .{ .hero_facing = @intCast(transition) });
        return result;
    }
    var g: usize = 0;
    if (scenery != null and guard.len >= 7 and guard[0] == 0x0B and guard[3] == 0x0C and
        guard[1] <= guard[2] and guard[2] < width and guard[4] <= guard[5] and guard[5] < height) g = 6;
    while (g < guard.len and (guard[g] == 7 or guard[g] == 8)) : (g += 3) {
        if (g >= 24 or guard.len - g < 3 or guard[g + 2] == 0) return null;
    }
    if (conditional_staging) {
        while (guard.len - g >= 2 and guard[g] == 0x0F and g < 24) : (g += 2) {}
    }
    if (g >= guard.len or guard[g] != 6) return null;
    if (std.mem.startsWith(u8, raw, &.{ 0x30, 0x42, 0x11, 0x31, 0xFD })) {
        const dispatch = try catalog_reader.vword(main_body, items.main_base, 0x800C1B04);
        if (dispatch != 0x80141AF8 or !callbackWords(main_body, 0x80141AF8 - items.main_base, &.{
            0x3C038018, 0x8C63DB24, 0, 0x906201B6, 0, 0x34420002, 0x08050713, 0xA06201B6,
        })) return null;
        var result: InitEffects = .{};
        try result.effects.append(allocator, .{ .story = .{ .set = true, .index = 38, .mask = 2 } });
        return result;
    }
    if (raw.len < 3 or raw[0] != 0x30) return null;
    var result: InitEffects = .{};
    var accepted = false;
    var parks_actor = false;
    defer if (!accepted) result.effects.deinit(allocator);
    var cursor: usize = 1;
    while (cursor < raw.len and result.effects.items.len < 61) {
        if (std.mem.startsWith(u8, raw[cursor..], &.{ 0x31, 0xFD }) or
            (raw.len - cursor >= 5 and raw[cursor] == 0x31 and raw[cursor + 1] == 9 and raw[cursor + 3] != 0 and raw[cursor + 4] == 0xFD) or
            (scenery != null and std.mem.startsWith(u8, raw[cursor..], &.{ 0x31, 0, 0x17, 3, 0x12, 1, 6 })))
        {
            if (result.effects.items.len == 0) return null;
            if (parks_actor and result.positioned.count() == 0 and !conditional_staging) return null;
            accepted = true;
            return result;
        }
        if (scenery) |count| {
            if (raw.len - cursor >= 2 and raw[cursor] == 0x0F and raw[cursor + 1] < count and
                std.mem.startsWith(u8, raw[1..], &.{ 0x0F, 0, 0x0F, 1, 0x0F, 2, 0x0F, 3, 0x0F, 4, 0x0F, 5, 0x0F, 6, 0x11, 0x80, 1, 0x31, 0xFD }))
            {
                try result.effects.append(allocator, .{ .scenery_stage = raw[cursor + 1] });
                cursor += 2;
                continue;
            }
            if (std.mem.startsWith(u8, raw[cursor..], &.{ 0x0F, 18, 0x3E, 0, 0x3E, 1, 0x31, 0xFD })) {
                if (count <= 18) return null;
                try result.effects.append(allocator, .{ .scenery_stage = 18 });
                try result.effects.append(allocator, .{ .scenery_append = count });
                try result.effects.append(allocator, .{ .scenery_append = count + 1 });
                cursor += 6;
                continue;
            }
        }
        if (raw.len - cursor >= 2 and raw[cursor] == 0x3A) {
            const i = initializerActor(entities, raw[cursor + 1]) orelse return null;
            const guarded = !std.mem.startsWith(u8, sourceTail(data, entities[i].stream_offsets[0]), &.{6});
            if (!conditional_staging and (entities[i].flags & 4 != 0 or guarded)) return null;
            result.positioned.unset(i);
            try result.effects.append(allocator, .{ .actor_park = .{ .entity = @intCast(i), .if_constructed = guarded } });
            try result.effects.append(allocator, .{ .actor_motion = .{ .entity = @intCast(i), .increment = 0, .if_constructed = guarded } });
            result.presentation = true;
            cursor += 2;
            continue;
        }
        if (raw.len - cursor < 3) return null;
        const op = raw[cursor];
        if (op == 9 or op == 0x29) {
            if (raw[cursor + 2] == 0) return null;
            try result.effects.append(allocator, .{ .story = .{ .set = op == 9, .index = raw[cursor + 1], .mask = raw[cursor + 2] } });
            cursor += 3;
            continue;
        }
        if (op == 0x26) {
            if (raw[cursor + 1] >= width or raw[cursor + 2] >= height) return null;
            try result.effects.append(allocator, .{ .camera = .{ .x = @as(i64, raw[cursor + 1]) * 8, .y = @as(i64, raw[cursor + 2]) * 8 } });
            result.presentation = true;
            cursor += 3;
            continue;
        }
        if (op == 0x11 and raw[cursor + 1] == 0x80 and raw[cursor + 2] <= 3) {
            const frame = catalog_reader.vword(main_body, items.main_base, 0x80171B98 + 4 * @as(u32, raw[cursor + 2])) catch return null;
            if (frame > 3) return null;
            try result.effects.append(allocator, .{ .hero_facing = @intCast(frame) });
            result.presentation = true;
            cursor += 3;
            continue;
        }
        if (op == 0x11 or (op == 7 and raw[cursor + 2] == 0)) {
            const i = initializerActor(entities, raw[cursor + 1]) orelse return null;
            // These edits must belong to the actors staged by this pump.
            if (!result.positioned.isSet(i)) return null;
            if (op == 0x11) {
                if (raw[cursor + 2] > 3) return null;
                const frame = catalog_reader.vword(main_body, items.main_base, 0x80171B98 + 4 * @as(u32, raw[cursor + 2])) catch return null;
                if (frame > 3) return null;
                try result.effects.append(allocator, .{ .actor_facing = .{ .entity = @intCast(i), .transition = @intCast(frame) } });
                cursor += 3;
            } else {
                if (raw.len - cursor < 4 or raw[cursor + 3] != (entities[i].flags >> 2) & 1) return null;
                try result.effects.append(allocator, .{ .actor_motion = .{ .entity = @intCast(i), .increment = raw[cursor + 3] } });
                cursor += 4;
            }
            continue;
        }
        const pair = raw[cursor..];
        if (pair.len < 8 or pair[0] != 7 or pair[2] != 1 or !std.mem.startsWith(u8, pair[4..], &.{ 7, pair[1], 2 })) return null;
        const selector = pair[1];
        const x = pair[3];
        const y = pair[7];
        if (selector == 0x80) {
            const camera_park = x < width and y == 0xFA and
                std.mem.startsWith(u8, pair[8..], &.{ 0x26, 0, 0, 0x31, 0xFD });
            const siege_park = x == 0xFE and y == 0xFE and
                std.mem.startsWith(u8, guard, &.{ 7, 0xCD, 4, 8, 0xD3, 1, 6 }) and
                std.mem.startsWith(u8, pair[8..], &.{ 0x26, 4, 17, 0x31, 0xFD });
            if ((x >= width or y >= height) and (x != 0xFF or y != 0xFF) and !camera_park and !siege_park and !arrival_staging) return null;
            try result.effects.append(allocator, .{ .hero = .{ .x = @as(i64, x) * 8, .y = @as(i64, y) * 8 } });
            result.presentation = true;
            cursor += 8;
            continue;
        }
        // FE/FE parks a live actor. It is not evidence of placement, and
        // a reserved constructor may be absent when the parking runs.
        const parked = x == 0xFE and y == 0xFE;
        parks_actor = parks_actor or parked;
        // The council stages slot 1 below the walkable map. This is
        // presentation placement, not an arrival or navigation cell.
        const council_offstage = (entities.len == 8 or entities.len == 6) and
            width == 48 and height == 32 and
            std.mem.startsWith(u8, guard, &.{ 7, 31, 2, 8, 31, 4, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0x80, 1, 255, 7, 0x80, 2, 255, 0x26, 4, 0, 7, 0, 1, 23, 7, 0, 2, 10, 7, 1, 1, 31, 7, 1, 2, 40, 0x31, 0xFD }) and
            selector == 1 and x == 31 and y == 40 and
            initializerActor(entities, 0) == entities.len - 2 and initializerActor(entities, 1) == entities.len - 1 and
            entities[entities.len - 2].id == 17 and entities[entities.len - 1].id == 115;
        if (selector >= 0x40 or (!parked and !council_offstage and !arrival_staging and (x >= width or y >= height))) return null;
        const actor_index = initializerActor(entities, selector) orelse return null;
        const actor = entities[actor_index];
        const placed = actor.x_half > 0 and actor.x_half < width and actor.y_half > 0 and actor.y_half < height;
        const conditional = !initializerGuardCovers(sourceTail(data, actor.stream_offsets[0]), guard[0..g]);
        const siege_conditional = conditional_staging and siegeInitGuard(guard);
        // Room 1's three off-map descriptors start at (99,99), not FE/FF.
        const palace_offstage = palace_staging and actor.x_half == 99 and actor.y_half == 99 and
            actor_index == @as(usize, selector) + 7 and selector >= 7 and selector <= 9 and
            actor.id == ([_]u16{ 150, 140, 157 })[selector - 7];
        if (actor.id == 0 or actor.flags & ~@as(u16, 7) != 0 or (conditional and !parked and !siege_conditional) or
            (!placed and !palace_offstage and (actor.x_half < 0xFE or actor.y_half < 0xFE)) or result.positioned.isSet(actor_index)) return null;
        if (!parked) result.positioned.set(actor_index);
        result.presentation = true;
        try result.effects.append(allocator, .{ .actor_axis = .{ .entity = @intCast(actor_index), .x_axis = true, .cell = x, .if_constructed = conditional } });
        try result.effects.append(allocator, .{ .actor_axis = .{ .entity = @intCast(actor_index), .x_axis = false, .cell = y, .if_constructed = conditional } });
        cursor += 8;
        if (conditional_staging and raw.len - cursor >= 3 and
            std.mem.eql(u8, pair[0..8], &.{ 7, 14, 1, 58, 7, 14, 2, 18 }) and
            std.mem.startsWith(u8, raw[cursor..], &.{ 0x11, 15, 3, 0x31, 0xFD }))
        {
            const facing_actor = initializerActor(entities, 15) orelse return null;
            if (!initializerGuardCovers(sourceTail(data, entities[facing_actor].stream_offsets[0]), guard[0..g])) return null;
            const frame = try catalog_reader.vword(main_body, items.main_base, 0x80171B98 + 12);
            if (frame > 3) return null;
            try result.effects.append(allocator, .{ .actor_facing = .{ .entity = @intCast(facing_actor), .transition = @intCast(frame) } });
            cursor += 3;
            continue;
        }
        if (raw.len - cursor >= 3 and std.mem.startsWith(u8, raw[cursor..], &.{ 0x11, selector })) {
            if (conditional and !siege_conditional) return null;
            const direction = raw[cursor + 2];
            if (direction > 3) return null;
            const frame = catalog_reader.vword(main_body, items.main_base, 0x80171B98 + 4 * @as(u32, direction)) catch return null;
            if (frame > 3) return null;
            try result.effects.append(allocator, .{ .actor_facing = .{ .entity = @intCast(actor_index), .transition = @intCast(frame), .if_constructed = conditional } });
            cursor += 3;
        }
        if (siege_conditional and selector == 4 and std.mem.startsWith(u8, raw[cursor..], &.{ 0x11, 3, 1, 0x11, 4, 3, 0x31, 0xFD })) {
            for ([_]u8{ 3, 4 }, [_]u8{ 1, 3 }) |slot, direction| {
                const facing_actor = initializerActor(entities, slot) orelse return null;
                if (!result.positioned.isSet(facing_actor)) return null;
                const frame = try catalog_reader.vword(main_body, items.main_base, 0x80171B98 + 4 * @as(u32, direction));
                if (frame > 3) return null;
                try result.effects.append(allocator, .{ .actor_facing = .{
                    .entity = @intCast(facing_actor),
                    .transition = @intCast(frame),
                    .if_constructed = !initializerGuardCovers(sourceTail(data, entities[facing_actor].stream_offsets[0]), guard[0..g]),
                } });
            }
            cursor += 6;
        }
    }
    return null;
}

// Compact selectors count constructors, including Krin (character zero).
fn toranNightActor(entities: []const region.Entity, selector: u8) !u8 {
    var slot: usize = 0;
    for (entities, 0..) |entity, i| {
        if (entity.flags != 3 or entity.stream_offsets[0] == null) continue;
        if (selector == slot) return @intCast(i);
        slot += 1;
    }
    return error.UnsupportedScript;
}

fn toranNightActorName(allocator: std.mem.Allocator, room: []const u8, entities: []const region.Entity, selector: u8) ![]const u8 {
    if (selector == 0x80) return "hero";
    const actor = try toranNightActor(entities, selector);
    return std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ room, actor, entities[actor].id });
}

fn toranFacing(main_body: []const u8, direction: u8) !u2 {
    if (direction > 3) return error.UnsupportedScript;
    const transition = try catalog_reader.vword(main_body, items.main_base, 0x80171B98 + 4 * @as(u32, direction));
    return std.math.cast(u2, transition) orelse error.UnsupportedScript;
}

fn toranNightInitializers(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, entities: []const region.Entity, record: region.RoomRecord) ![]const []const InitEffect {
    const section = (try region.sectionOffset(data, record.section)) orelse return error.UnsupportedRoom;
    const static_count = try readU16(data, section + 0x24);
    const inits = try allocator.alloc([]const InitEffect, entities.len);
    @memset(inits, &.{});
    for ([_]usize{ 4, 16, 18 }) |index| {
        const guard = sourceTail(data, entities[index].stream_offsets[1]);
        const graph = try region.fieldGraph(allocator, data, entities[index].stream_offsets[2].?, 64);
        defer graph.deinit(allocator);
        var effects: std.ArrayList(InitEffect) = .empty;
        for (graph.instructions) |instruction| {
            const args = instruction.row.operands;
            switch (instruction.row.op) {
                7 => {
                    if (args[1] != 1 and args[1] != 2) return error.UnsupportedScript;
                    const actor = try toranNightActor(entities, args[0]);
                    try effects.append(allocator, .{ .actor_axis = .{
                        .entity = actor,
                        .if_constructed = !initializerGuardCovers(sourceTail(data, entities[actor].stream_offsets[0]), guard),
                        .x_axis = args[1] == 1,
                        .cell = args[2],
                    } });
                },
                0x11 => {
                    const actor = try toranNightActor(entities, args[0]);
                    try effects.append(allocator, .{ .actor_facing = .{
                        .entity = actor,
                        .transition = try toranFacing(main_body, args[1]),
                        .if_constructed = !initializerGuardCovers(sourceTail(data, entities[actor].stream_offsets[0]), guard),
                    } });
                },
                0x3E => try effects.append(allocator, .{ .scenery_append = static_count + args[0] }),
                // Entry repeats the dismissal already performed by the banquet before its warp.
                0x20 => if (!std.mem.eql(u8, args, &.{0xFF})) return error.UnsupportedScript,
                0x30, 0x31, 0x41, 0xFD => {},
                else => return error.UnsupportedScript,
            }
        }
        inits[index] = try effects.toOwnedSlice(allocator);
    }
    return inits;
}

fn compileSceneInitializer(allocator: std.mem.Allocator, spec: RoomSpec, entities: []const region.Entity, effects: []const InitEffect, index: usize, id: []const u8, conditions: []const Term, timing: enum { tick, immediate }) !Compiled {
    var commands: CommandList = .empty;
    if (timing == .tick) try commands.append(allocator, command(.continue_tick));
    for (effects) |effect| {
        const row = switch (effect) {
            .story => |flag| try storyFlagEdit(allocator, if (flag.set) .set else .clear, flag.index, flag.mask),
            .hero, .camera => |point| blk: {
                var row = command(if (effect == .camera) .set_camera else if (spec.camera_transfer != null and spec.camera_transfer.?.pan != null) .set_hero_display else .place_hero);
                row.set(.x, @intCast(point.x));
                row.set(.y, @intCast(point.y));
                break :blk row;
            },
            .actor_axis, .actor_point, .actor_facing, .actor_motion, .actor_park => blk: {
                var row = command(switch (effect) {
                    .actor_axis, .actor_point, .actor_park => .place_actor,
                    .actor_facing => .actor_transition,
                    .actor_motion => .actor_motion,
                    else => unreachable,
                });
                const actor = switch (effect) {
                    .actor_point => |placement| target: {
                        row.set(.x, @intCast(placement.point.x));
                        row.set(.y, @intCast(placement.point.y));
                        break :target placement.entity;
                    },
                    .actor_axis => |axis| target: {
                        if (axis.x_axis) row.set(.x, @intCast(@as(i64, axis.cell) * 8)) else row.set(.y, @intCast(@as(i64, axis.cell) * 8));
                        if (axis.if_constructed) row.set(.if_actor_constructed, true);
                        break :target axis.entity;
                    },
                    .actor_facing => |facing| target: {
                        row.set(.transition, @intCast(facing.transition));
                        if (facing.if_constructed) row.set(.if_actor_constructed, true);
                        break :target facing.entity;
                    },
                    .actor_motion => |motion| target: {
                        row.set(.value, @intCast(motion.increment));
                        if (motion.if_constructed) row.set(.if_actor_constructed, true);
                        break :target motion.entity;
                    },
                    .actor_park => |target| blk2: {
                        row.set(.x, @intCast(0xFE * 8));
                        row.set(.y, @intCast(0xFE * 8));
                        if (target.if_constructed) row.set(.if_actor_constructed, true);
                        break :blk2 target.entity;
                    },
                    else => unreachable,
                };
                row.set(.actor, try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ spec.id, actor, entities[actor].id }));
                break :blk row;
            },
            .hero_facing => |transition| blk: {
                var row = command(.actor_transition);
                row.set(.actor, "hero");
                row.set(.transition, @intCast(transition));
                break :blk row;
            },
            .scenery_stage, .scenery_append => effect.sceneryCommand(),
        };
        try commands.append(allocator, row);
    }
    if (timing == .tick) try commands.append(allocator, command(.yield_tick));
    try commands.append(allocator, command(.end_stream));
    var anchors: DialogueAnchors = .empty;
    var compiled = try finishChoiceProgram(allocator, id, index, .none, conditions, &.{}, commands, &anchors);
    compiled.program.entry = .initialization;
    return compiled;
}

const CameraTransfer = struct {
    entity: usize,
    delay: u8,
    flag: [2]u8,
    point: u8,
    target: MenuTarget,
    pan: ?struct { dx: i32, dy: i32, updates: u16 } = null,
};

fn cameraTransferSource(data: []const u8, entity: region.Entity) ?struct { delay: u8, flag: [2]u8, warp: DirectWarp, guarded: bool } {
    if (entity.id != 0 or entity.flags != 0 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    // Both variants have the same vertical-pan instruction. The legacy
    // packet retains it only in the paired, story-guarded arrival.
    if (raw.len < 17 or raw[0] != 0x0A or raw[1] == 0 or
        !std.mem.eql(u8, raw[2..8], &.{ 8, 0, 0x24, 0x0A, raw[1], 9 }) or
        @popCount(raw[9]) != 1 or raw[10] != 3 or raw[11] != 0xFC or raw[16] != 0xFD) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const guarded = std.mem.startsWith(u8, guard, &.{ 8, raw[8], raw[9], 6 });
    if (!guarded and !std.mem.startsWith(u8, guard, &.{6})) return null;
    return .{ .delay = raw[1], .flag = raw[8..10].*, .warp = .{ .point = raw[12], .room = raw[13], .x = raw[14], .y = raw[15] }, .guarded = guarded };
}

fn compileCameraTransfer(allocator: std.mem.Allocator, transfer: CameraTransfer, id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands: CommandList = .empty;
    try appendReplyTiming(allocator, &commands, .{ .ticks = transfer.delay });
    if (transfer.pan) |pan| {
        var camera = command(.pan);
        camera.set(.dx, @intCast(pan.dx));
        camera.set(.dy, @intCast(pan.dy));
        camera.set(.updates, @intCast(pan.updates));
        var wait = WaitBuilder.from(.{ .kind = .pan });
        wait.set(.id, "pan");
        camera.setRecord(.wait, wait);
        try commands.append(allocator, camera);
    }
    try appendReplyTiming(allocator, &commands, .{ .ticks = transfer.delay });
    try commands.append(allocator, try storyFlagEdit(allocator, .set, transfer.flag[0], transfer.flag[1]));
    if (transfer.pan == null) {
        var jump = command(.jump);
        jump.set(.target, @intCast(@as(i64, @intCast(commands.items.len)) + 2));
        try commands.append(allocator, jump);
        try commands.append(allocator, command(.end_stream));
    }
    var transition = roomTransition(transfer.target.destination, transfer.target.spawn);
    if (transfer.pan == null) transition.set(.world_point, @intCast(transfer.point));
    try commands.append(allocator, transition);
    var anchors: DialogueAnchors = .empty;
    return finishChoiceProgram(allocator, id, transfer.entity, .none, conditions, selection, commands, &anchors);
}

// The question loop is shared by the council scenes. Require a reachable
// back-edge and three distinct two-way prompts, not just a dialogue count.
fn graphCouncil(graph: region.FieldGraph) bool {
    var prompts: usize = 0;
    var back: bool = false;
    for (graph.instructions) |instruction| {
        if (instruction.row.op == 0x2F and instruction.successors.len == 2) prompts += 1;
        if (instruction.row.op == 0x2D and std.mem.eql(u8, instruction.row.operands, &.{0xF9}) and
            instruction.successors.len == 1 and instruction.successors[0] < instruction.row.pc) back = true;
    }
    return prompts == 3 and back and graph.instructions.len != 0 and graph.instructions[0].row.op == 0x10;
}

fn isCouncilDismissal(data: []const u8, pc: usize) bool {
    return pc >= 3 and data[pc - 3] == 9 and
        std.mem.startsWith(u8, data[pc..], &.{ 0x20, 0xFF, 0x46, 0x0A, 0x0F, 0x41, 0x4D, 0x24, 0x0A, 0x0A, 3 });
}

fn councilSentinelAlignment(data: []const u8, instruction: region.FieldInstruction) bool {
    const pc = instruction.row.pc;
    const prelude = &.{ 0x20, 0xFF, 0x46, 0x0A, 0x0F, 0x41, 0x4D, 0x24, 0x0A, 0x0A };
    return pc >= prelude.len and instruction.successors.len == 0 and
        std.mem.startsWith(u8, data[pc..], &.{ 3, 0, 0xFF, 0xFF, 0xFD }) and
        std.mem.eql(u8, data[pc - prelude.len .. pc], prelude);
}

fn councilRoomSixReset(data: []const u8, instruction: region.FieldInstruction) bool {
    const pc = instruction.row.pc;
    return instruction.row.op == 3 and instruction.successors.len == 0 and pc >= 8 and
        std.mem.startsWith(u8, data[pc - 8 ..], &.{ 2, 0x0C, 9, 32, 1, 0x24, 0x0A, 15, 3, 6, 0xFF, 0xFF, 0xFD });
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

fn laterCastleCouncil(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.stream_offsets[0] != null and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 256)], &.{ 0x2F, 0x82, 0xFC, 0x20, 0xFF, 9, 29, 4, 3, 0xFA, 7, 2, 0, 0, 0, 0xFC }) != null;
}

fn antidoteMusterSite(data: []const u8, pc: usize, a: usize, b: usize) bool {
    const prefix = &.{ 0x20, 0xFF, 0x1F, 0xFF, 35, 0x4A, 0, 35, 0x1F, 0xFF, 17, 0x4A, 0, 17 };
    return (pc >= a and std.mem.startsWith(u8, data[pc - a ..], prefix)) or
        (pc >= b and std.mem.startsWith(u8, data[pc - b ..], prefix));
}

fn kasumiCastleBriefing(data: []const u8, start: usize) bool {
    const raw = data[start..];
    return std.mem.startsWith(u8, raw, &.{ 0x29, 0xE9, 64, 0x41, 0x50, 9, 0xE7, 64, 0x20, 0xFF }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 256)], &.{ 0x4B, 0, 23, 37 }) != null;
}

fn laterCastleSelector(data: []const u8, index: u8) bool {
    if (index != 44) return false;
    const root = (pointerAt(data, 0) catch return false) orelse return false;
    const imports = (pointerAt(data, root + 16) catch return false) orelse return false;
    const callback = (pointerAt(data, imports + 44 * 4) catch return false) orelse return false;
    return callbackWords(data, callback + 0x18, &.{ 0xAC820498, 0x8C621BC4, 0, 0x8C420048, 0, 0x0040F809, 0x3404005C });
}

fn laterCastleSetupGuard(guard: []const u8) bool {
    if (guard.len < 3 or (guard[0] != 7 and guard[0] != 8)) return false;
    return switch (guard[1]) {
        0xC2...0xC8, 0xCE, 0xD6, 0xE6...0xE8 => true,
        else => false,
    };
}

fn laterCastleSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (guard.len < 6 or guard[0] != 7 or guard[3] != 8) return false;
    // The reference excludes these pumps: an unsupported guard, a cue,
    // or parking alone with no verified visible placement.
    if ((std.mem.startsWith(u8, guard, &.{ 7, 0xC5, 1, 8, 0xE7, 0x40, 0x0F, 6, 0x0F, 1 }) and
        std.mem.startsWith(u8, raw, &.{ 0x30, 7 })) or
        (std.mem.startsWith(u8, guard, &.{ 7, 0xE7, 4, 8, 0xE7, 8, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x30, 0x41, 0x50, 7 })) or
        (std.mem.startsWith(u8, guard, &.{ 7, 0xC4, 4, 8, 0xE7, 1, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x30, 7, 2, 1, 0xFE, 7, 2, 2, 0xFE, 7, 3, 1, 0xFE, 7, 3, 2, 0xFE, 7, 4, 1, 0xFE, 7, 4, 2, 0xFE, 0x31, 0xFD }))) return true;
    if (guard[1] == 0x1E and
        (std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0x80, 1, 10, 7, 0x80, 2, 250 }) or
            std.mem.startsWith(u8, raw, &.{ 0x30, 0x3A, 9, 0x31, 0xFD }) or
            std.mem.startsWith(u8, raw, &.{ 0x30, 0x3A, 10, 0x31, 0xFD }))) return true;
    return (std.mem.startsWith(u8, guard, &.{ 7, 0x1D, 16, 8, 0x1E, 2, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0x80, 1, 31, 7, 0x80, 2, 13 })) or
        (std.mem.startsWith(u8, guard, &.{ 7, 0x18, 4, 8, 0x1E, 16, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x30, 7, 7, 1, 59, 7, 7, 2, 12 })) or
        (std.mem.startsWith(u8, guard, &.{ 7, 0x1F, 64, 8, 0x20, 1, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x30, 7, 7, 1, 59, 7, 7, 2, 13 })) or
        (std.mem.startsWith(u8, guard, &.{ 7, 0x20, 32, 8, 0x20, 128, 6 }) and
            (std.mem.startsWith(u8, raw, &.{ 0x30, 7, 7, 1, 60, 7, 7, 2, 13 }) or
                std.mem.startsWith(u8, raw, &.{ 0x30, 7, 9, 1, 60, 7, 9, 2, 13, 7, 9, 3, 0xF3 })));
}

/// The founding council's first two setup branches share the same action,
/// but the reference does not construct these actors from either guard.
fn foundingSourceOnlyInitializer(data: []const u8, index: usize, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return switch (index) {
        2, 5 => entity.stream_offsets[2] == 0x3FD24 and
            std.mem.startsWith(u8, guard, if (index == 2) &.{ 7, 12, 128, 8, 35, 2, 6 } else &.{ 7, 15, 2, 8, 20, 1, 0x0F, 2, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0, 1, 43, 7, 0, 2, 31, 0x31, 0xFD }),
        18 => entity.stream_offsets[2] == 0x3FEDC and
            std.mem.startsWith(u8, guard, &.{ 7, 15, 4, 8, 15, 8, 6 }),
        51 => entity.stream_offsets[2] == 0x40688 and
            std.mem.startsWith(u8, guard, &.{ 0x10, 6, 7, 14, 32, 8, 19, 16, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x30, 0x3A, 2, 0x31, 0xFD }),
        else => false,
    };
}

fn addFoundingAuthored(allocator: std.mem.Allocator, data: []const u8, section: usize, spec: RoomSpec, init_order: usize, dialogue: *DialoguePool, anchors: *DialogueAnchors, population: *PopulationEntities, pop_programs: *PopulationPrograms, programs: *EventPrograms, story_indices: *[256]bool) !void {
    for ([_]bool{ spec.founding_overnight, spec.founding_prison_grants }, [_][]const u8{ "overnight", "rescue_council" }, 0..) |enabled, suffix, variant| {
        if (!enabled) continue;
        const rest = variant == 0;
        const index = population.items.len;
        const id = try std.fmt.allocPrint(allocator, "{s}_{s}", .{ spec.id, suffix });
        const required: u8 = if (rest) 19 else 194;
        const blocked: u8 = if (rest) 15 else 230;
        var conditions = [_]Term{
            .{ .kind = .story_mask_set, .flag = try storyFlagTyped(allocator, required, if (rest) 64 else 1) },
            .{ .kind = .story_mask_clear, .flag = try storyFlagTyped(allocator, blocked, if (rest) 2 else 128) },
        };
        story_indices[required] = true;
        // The rescue initializer is cloned; the later prison events carry
        // its remaining flag in the same content namespace.
        story_indices[blocked] = true;
        var terms: std.ArrayList(Term) = .empty;
        try terms.appendSlice(allocator, &conditions);
        if (rest) try terms.append(allocator, .{ .kind = .interaction });
        var found = if (rest) blk: {
            var grid = try collision.loadGroundGrid(allocator, data, section);
            defer grid.deinit(allocator);
            for ([_]u8{ 28, 30 }) |y| {
                const xy = grid.nearestWalkable(10, y) orelse return error.UnsupportedRoom;
                if (xy.x != 80 or xy.y != @as(i64, y) * 8) return error.UnsupportedRoom;
            }
            break :blk population_types.Entity{
                .id = undefined,
                .source_order = undefined,
                .record_role = .event,
                .position = .{ .source_x = 10, .source_y = 28, .x = 80, .y = 224, .placement = .placed },
                .population_candidate = false,
                .source_character_id = null,
                .resource_id = null,
                .resource_domain = null,
                .classification = .{ .pointer_state = .present, .terms = try allocator.dupe(Term, &conditions) },
                .event_selection = undefined,
                .trigger = undefined,
                .initialization_order = undefined,
                .event = undefined,
            };
        } else population.items[42];
        found.id = try std.fmt.allocPrint(allocator, "{s}_trigger", .{id});
        found.source_order = @intCast(index);
        found.event_selection = .{ .pointer_state = .present, .terms = try terms.toOwnedSlice(allocator) };
        found.trigger = if (rest) .interaction else .initialization;
        found.initialization_order = if (rest) null else @intCast(init_order);
        found.event = .{
            .reference = try std.fmt.allocPrint(allocator, "{s}_authored", .{id}),
            .status = .resolved,
            .program_id = id,
        };
        try population.append(allocator, found);
        var cmds: CommandList = .empty;
        if (rest) {
            try authoredDialogue(allocator, dialogue, spec.id, id, &.{"Rest for the night?"}, false, &cmds, anchors);
            try authoredDialogue(allocator, dialogue, spec.id, id, &.{ "Rest now", "Later" }, true, &cmds, anchors);
            const branch = cmds.items.len;
            var choice = command(.branch_choice);
            choice.set(.target, 0);
            try cmds.append(allocator, choice);
            try appendFade(allocator, &cmds, true);
            try cmds.append(allocator, command(.party_restore));
            for ([_]u8{ 19, 15 }, [_]u8{ 128, 2 }) |flag, mask| {
                try cmds.append(allocator, try storyFlagEdit(allocator, .set, flag, mask));
            }
            try appendFade(allocator, &cmds, false);
            cmds.items[branch].set(.target, @intCast(cmds.items.len));
            try cmds.append(allocator, command(.end_stream));
        } else {
            const inherited = for (programs.items) |resolved| {
                if (resolved.entity == 42) break resolved.commands;
            } else return error.UnsupportedScript;
            try cmds.appendSlice(allocator, inherited);
        }
        var no_anchors: DialogueAnchors = .empty;
        var program = (try finishChoiceProgram(allocator, id, index, if (rest) .interaction else .none, &conditions, &.{}, cmds, &no_anchors)).program;
        if (!rest) program.entry = .initialization;
        try programs.append(allocator, program);
        try pop_programs.append(allocator, .{
            .id = id,
            .namespace = event_schema,
            .content_id = try std.fmt.allocPrint(allocator, "{s}_field_events", .{spec.id}),
        });
    }
}

fn prisonGrantSource(data: []const u8, later: bool) bool {
    const sites: [4]usize = if (later) .{ 0x3C800, 0x3C851, 0x3C868, 0x3C8C5 } else .{ 0x2EC58, 0x2ECAB, 0x2ECC4, 0x2ED21 };
    for (sites, [_][]const u8{ &.{ 9, 230, 64 }, &.{ 0x50, 0, 0x5A }, &.{ 9, 230, 128 }, &.{ 0x50, 0, 0x57 } }) |pc, bytes| {
        if (!std.mem.startsWith(u8, sourceTail(data, pc), bytes)) return false;
    }
    return true;
}

fn addCastleRescue(allocator: std.mem.Allocator, data: []const u8, room: []const u8, bodies: *TextList, anchors: *DialogueAnchors, actors: *ActorList, content_actors: *EventActors, population: *PopulationEntities, pop_programs: *PopulationPrograms, programs: *EventPrograms, story_indices: *[256]bool) !void {
    // The reference adds an explicitly authored rescue overlay to these
    // rooms. Keep it separate from the decoded resident scripts.
    const founding = std.mem.eql(u8, room, "vb5a2_room_0");
    if (!founding and !prisonGrantSource(data, std.mem.eql(u8, room, "vb5c4_room_0"))) return error.UnsupportedScript;
    const council_entity: i64 = if (founding) 38 else 12;
    if (population.items.len <= council_entity) return error.UnsupportedRoom;
    const resident = population.items[@intCast(council_entity)];
    const advisor = for (actors.items) |actor| {
        if (actor.entity == council_entity) break actor;
    } else return error.ArtClipMissing;
    const actor_id = if (founding) advisor.id else try std.fmt.allocPrint(allocator, "{s}_rescue_advisor", .{room});
    const resource = try std.fmt.allocPrint(allocator, "{s}_field_events", .{room});
    for ([_][]const u8{ "rescue_briefing", "prison_orders", "rescue_party" }, [_]u8{ 194, 195, 230 }, [_]u8{ 1, 8, 64 }, [_]u8{ 230, 230, 195 }, [_]u8{ 64, 128, 8 }, 0..) |suffix, required, mask, completed, blocked, step| {
        if (founding and step == 2) break;
        const expanded_advisor = !founding and step == 0;
        const index = population.items.len;
        const id = try std.fmt.allocPrint(allocator, "{s}_{s}", .{ room, suffix });
        const selection = try allocator.dupe(Term, &.{
            .{ .kind = .story_mask_set, .flag = try storyFlagTyped(allocator, required, mask) },
            .{ .kind = .story_mask_clear, .flag = try storyFlagTyped(allocator, completed, blocked) },
            .{ .kind = .interaction },
        });
        story_indices[required] = true;
        story_indices[completed] = true;
        var classification: population_types.Predicate = .{ .pointer_state = .null, .terms = &.{} };
        if (expanded_advisor) {
            classification = .{ .pointer_state = .present, .terms = try allocator.dupe(Term, &.{
                selection[0],
                .{ .kind = .story_mask_clear, .flag = try storyFlagTyped(allocator, 230, 128) },
            }) };
            try actors.append(allocator, .{
                .id = actor_id,
                .entity = @intCast(index),
                .facing = advisor.facing,
                .poses = advisor.poses,
            });
            try content_actors.append(allocator, .{ .id = actor_id });
        }
        try population.append(allocator, .{
            .id = try std.fmt.allocPrint(allocator, "{s}_trigger", .{id}),
            .source_order = @intCast(index),
            .record_role = if (expanded_advisor) .character else .event,
            .position = if (expanded_advisor)
                .{ .source_x = 58, .source_y = 19, .x = 464, .y = 152, .placement = .placed }
            else
                .{ .source_x = 0, .source_y = 0, .x = 0, .y = 0, .placement = .not_applicable },
            .population_candidate = expanded_advisor,
            .source_character_id = if (expanded_advisor) resident.source_character_id else null,
            .resource_id = if (expanded_advisor) resident.resource_id else null,
            .resource_domain = if (expanded_advisor) resident.resource_domain else null,
            .classification = classification,
            .event_selection = .{ .pointer_state = .present, .terms = selection },
            .trigger = .interaction,
            .initialization_order = null,
            .event = .{
                .reference = try std.fmt.allocPrint(allocator, "{s}_authored", .{id}),
                .status = .resolved,
                .program_id = id,
            },
        });

        var cmds: CommandList = .empty;
        if (step == 2) {
            try cmds.append(allocator, command(.party_select));
        } else {
            const lines = if (step == 0) "Take my letter to Antei.\nKimberly and Tesla can help us\nget inside Soniere Prison." else "The forged orders are ready.\nShow them to the prison guard.";
            for ([_][]const u8{ lines, "Make room for the papers,\nthen come see me again." }, 0..) |line, branch| {
                const tokens = try speakerTokens(allocator, line);
                for (line, tokens) |c, *token| {
                    if (c == '\n') token.* = .{ .kind = .newline };
                }
                const text_id = try internBodyText(allocator, bodies, room, tokens);
                const at = cmds.items.len;
                try appendBoxDialogue(allocator, &cmds, anchors, id, text_id, null, null);
                cmds.items[at].set(.actor, actor_id);
                anchors.items[anchors.items.len - 1].actor = actor_id;
                if (branch == 0) {
                    const inventory = InventoryBuilder.from(.{
                        .give = if (step == 0) "mathiu_s_letter__source_90" else "fake_orders",
                        .failure_target = @as(u16, @intCast(cmds.items.len + 3)),
                    });
                    var grant = command(.shared_inventory_edit);
                    grant.setRecord(.inventory, inventory);
                    try cmds.append(allocator, grant);
                    try cmds.append(allocator, try storyFlagEdit(allocator, .set, completed, blocked));
                    try cmds.append(allocator, command(.end_stream));
                }
            }
        }
        try cmds.append(allocator, command(.end_stream));
        var no_anchors: DialogueAnchors = .empty;
        var program = (try finishChoiceProgram(allocator, id, index, .interaction, selection[0..2], &.{}, cmds, &no_anchors)).program;
        if (expanded_advisor) {
            program.owner_actor = actor_id;
        } else {
            program.owner_actors = try allocator.dupe([]const u8, &.{actor_id});
        }
        try programs.append(allocator, program);
        try pop_programs.append(allocator, .{ .id = id, .namespace = event_schema, .content_id = resource });
    }
}

const DepartureSource = struct {
    request_pc: usize,
    scenery: u8,
    recruit: u8,
    destination: u8,
};

fn graphDepartureSource(data: []const u8, entity: region.Entity, scenery_count: usize) ?DepartureSource {
    if (entity.id != 0 or entity.flags != 0 or entity.stream_offsets[0] != null) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    // A recruited character and directional press gate a two-way choice.
    if (guard.len < 11 or guard[0] != 0x10 or guard[2] != 0x0B or guard[5] != 0x0C or
        !std.mem.eql(u8, guard[8..11], &.{ 4, 0, 6 }) or raw.len < 36 or
        !std.mem.startsWith(u8, raw, &.{ 0x17, 0x80, 0x12, 1, 8, 0x1C, 1 }) or
        !std.mem.eql(u8, raw[9..19], &.{ 5, 0, 2, 1, 0x18, 0x2F, 0x82, 0xFC, 0x41, 0xAF })) return null;
    const scenery = raw[21];
    if (scenery == 0xFF or scenery >= scenery_count or
        !std.mem.eql(u8, raw[19..30], &.{ 0x40, 0xFD, scenery, 0x0A, 3, 0x40, 0xFD, scenery, 0x0A, 3, 3 }) or
        raw[30] >= 0x80 or !std.mem.eql(u8, raw[33..36], &.{ 0xFD, 0xFC, 0xFD })) return null;
    return .{ .request_pc = entity.stream_offsets[2].? + 17, .scenery = scenery, .recruit = guard[1], .destination = raw[30] };
}

fn hasDepartureStage(data: []const u8, entities: []const region.Entity, count: usize, departure: DepartureSource) bool {
    for (entities) |entity| {
        const stages = graphStageStream(data, entity, count) orelse continue;
        if (std.mem.eql(u8, stages, &.{ 0x0F, departure.scenery }) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x11, departure.recruit, 6 })) return true;
    }
    return false;
}

fn appendHeroAlignment(allocator: std.mem.Allocator, cmds: *CommandList, point: collision.Point) !void {
    var align_cmd = CommandBuilder.from(.{ .kind = .align_hero, .x = @as(i32, @intCast(point.x)), .y = @as(i32, @intCast(point.y)) });
    align_cmd.setRecord(.wait, .from(.{ .kind = .alignment, .id = "alignment" }));
    try cmds.append(allocator, align_cmd);
}

fn graphOptionalGame(data: []const u8, entity: region.Entity) ?ServiceKind {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const id = std.math.cast(u8, entity.id) orelse return null;
    if (entity.id == 0 or entity.flags & 1 == 0 or raw.len < 17 or raw[0] != 0x0B or
        !std.mem.eql(u8, raw[2..7], &.{ 0x12, 0, id, 0x1C, 0 }) or
        !std.mem.eql(u8, raw[9..15], &.{ 2, 0x0C, 0x46, 0x24, 0x47, 0xFF }) or raw[16] != 0xFD) return null;
    return switch (raw[15]) {
        0x0B => .cup_game,
        0x0F => .card_game,
        else => null,
    };
}

fn graphGuardedGift(data: []const u8, entity: region.Entity) bool {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const classifier = sourceTail(data, entity.stream_offsets[0]);
    const id = std.math.cast(u8, entity.id) orelse return false;
    if (entity.id == 0 or entity.flags & 1 == 0 or raw.len < 38 or guard.len < 7 or
        !std.mem.startsWith(u8, classifier, &.{ 0x10, id, 0x0F, id, 6 }) or
        guard[0] != 7 or guard[3] != 8 or guard[6] != 6 or guard[5] == 0) return false;
    return std.mem.startsWith(u8, raw, &.{ 0x0A, 10, 0x0B }) and
        std.mem.eql(u8, raw[4..9], &.{ 0x12, 0, id, 0x1C, 0 }) and
        std.mem.eql(u8, raw[11..22], &.{ 2, 0x0C, 0x46, 0x0A, 5, 0, 0, 8, 11, 10, 1 }) and
        std.mem.eql(u8, raw[26..33], &.{ 2, 1, 0, 0x41, 0x96, 0x50, 0 }) and
        std.mem.eql(u8, raw[34..38], &.{ 9, guard[4], guard[5], 0xFD });
}

fn graphBranchesForward(programs: []const ProgramBuild) bool {
    for (programs) |program| {
        for (program.commands, 0..) |builder, i| if (!builder.value.targetsAreForward(i)) return false;
    }
    return true;
}

fn joinGraphTransitions(allocator: std.mem.Allocator, cmds: *CommandList, transitions: []const usize) !void {
    if (transitions.len == 0 or (transitions.len == 1 and transitions[0] + 1 == cmds.items.len)) return;
    const transition = cmds.items[transitions[0]];
    const terminal = std.math.cast(u16, cmds.items.len) orelse return error.UnsupportedScript;
    for (transitions) |at| {
        if (!@import("event_runtime").semanticEqual(transition.value, cmds.items[at].value)) return error.UnsupportedScript;
    }
    const jump = CommandBuilder.from(.{ .kind = .jump, .target = terminal });
    try cmds.ensureUnusedCapacity(allocator, 1);
    for (transitions) |at| cmds.items[at] = jump;
    cmds.appendAssumeCapacity(transition);
}

fn partyMember(ids: []const ?[]const u8, index: u8) ![]const u8 {
    if (index >= ids.len) return error.UnsupportedScript;
    return ids[index] orelse error.UnsupportedScript;
}

fn partyJoin(member: []const u8, advances: ?u8) CommandBuilder {
    var join = CommandBuilder.from(.{ .kind = .party_join, .character = member });
    if (advances) |count| join.set(.level_advances, count);
    return join;
}

// MAIN 0x80139134 looks up the member. Mode zero reads an unsigned count at
// 0x8013916C, advances that record and calls its finalizer at 0x80139200.
// The advance_character command represents positive counts through 99.
fn fixedCharacterGrowth(args: []const u8, party_ids: []const ?[]const u8) !CommandBuilder {
    if (args.len != 3 or args[0] != 0 or args[2] == 0 or args[2] > 99)
        return error.UnsupportedScript;
    const member = try partyMember(party_ids, args[1]);
    return .from(.{ .kind = .advance_character, .character = member, .level_advances = args[2] });
}

fn appendPartyLoadAndGrowth(allocator: std.mem.Allocator, cmds: *CommandList, args: []const u8, party_ids: []const ?[]const u8) !void {
    const growth = try fixedCharacterGrowth(args, party_ids);
    try appendPartyChange(allocator, cmds, .party_load, growth.value.character.?);
    try cmds.append(allocator, growth);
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

// These existing recruit sequences also project a party change into the packet.
fn fixedGrowthJoin(graph: region.FieldGraph, i: usize, ctx: *const GraphMotion, is_target: bool) bool {
    const rows = graph.instructions;
    if (i == 0 or i + 1 >= rows.len or is_target) return false;
    const instruction = rows[i];
    const args = instruction.row.operands;
    if (args.len != 3 or args[0] != 0) return false;
    const prev = rows[i - 1];
    const next = rows[i + 1].row;
    if (prev.end != instruction.row.pc or prev.row.op != 0x45 or !std.mem.eql(u8, prev.row.operands, args[1..2]) or
        next.pc != instruction.end) return false;
    return (next.op == 0x32 and choreography.reviewedMotion(next, .{})) or (ctx.room.has(.chests) and graphFadeJoin(graph, i)) or
        ctx.entry_features.contains(.placed_fade_recruit) or ((ctx.room.has(.recovery) or ctx.entry_features.contains(.town_recruit_scene)) and ctx.interaction and graphRecoveryJoin(graph, i));
}

fn reserveRecruit(graph: region.FieldGraph, i: usize, party_ids: []const ?[]const u8) ?[]const u8 {
    const rows = graph.instructions;
    if (i == 0 or i >= rows.len) return null;
    const op = rows[i].row;
    const args = op.operands;
    if (op.op != 0x4B or args.len != 3 or args[0] != 1 or args[2] == 0 or args[2] > 99 or args[1] >= party_ids.len) return null;
    const prev = rows[i - 1];
    if (prev.end != op.pc or prev.row.op != 0x45 or !std.mem.eql(u8, prev.row.operands, args[1..2])) return null;
    return party_ids[args[1]];
}

// The original walking exit can include a charge before the actor leaves.
fn graphReserveTail(graph: region.FieldGraph, i: usize, party_ids: []const ?[]const u8) bool {
    const rows = graph.instructions;
    if (i + 3 >= rows.len or reserveRecruit(graph, i, party_ids) == null) return false;
    var track = i + 1;
    if (rows[track].row.op == 0x4C) {
        if (!std.mem.eql(u8, rows[track].row.operands, &.{ 1, 100 }) or track + 3 >= rows.len) return false;
        track += 1;
    }
    for (rows[i .. track + 2], rows[i + 1 .. track + 3]) |a, b| {
        if (a.end != b.row.pc) return false;
    }
    const step = rows[track].row;
    return step.op == 0x32 and choreography.reviewedMotion(step, .{}) and rows[track + 1].row.op == 0x33 and
        rows[track + 2].row.op == 0x3A and std.mem.eql(u8, rows[track + 2].row.operands, step.operands[0..1]);
}

fn releasesRecruitedActor(graph: region.FieldGraph, i: usize, party_ids: []const ?[]const u8) bool {
    const rows = graph.instructions;
    if (i < 2 or rows[i].row.op != 0x3A) return false;
    if (rows[i - 1].row.op == 0x24) return graphFadeReserve(graph, i - 2, party_ids);
    if (i < 3 or rows[i - 1].row.op != 0x33) return false;
    const growth = if (rows[i - 3].row.op == 0x4C and i >= 4) i - 4 else i - 3;
    return graphReserveTail(graph, growth, party_ids);
}

fn graphFadeJoin(graph: region.FieldGraph, i: usize) bool {
    const rows = graph.instructions;
    if (i < 2 or i + 3 >= rows.len) return false;
    const row = rows[i].row;
    const args = row.operands;
    if (row.op != 0x4B or args.len != 3 or args[0] != 0 or args[2] == 0) return false;
    for (rows[i - 2 .. i + 3], rows[i - 1 .. i + 4]) |a, b| {
        if (a.end != b.row.pc) return false;
    }
    for (rows[i - 2 .. i]) |toggle| {
        if (toggle.row.op != 0x45 or !std.mem.eql(u8, toggle.row.operands, args[1..2])) return false;
    }
    return rows[i + 1].row.op == 0x24 and rows[i + 2].row.op == 0x3A and rows[i + 2].row.operands[0] < 0x40 and rows[i + 3].row.op == 0x25;
}

// A placed recruit's completion uses toggle, optional join, fade, release.
// Prove the trigger and inherited replies before admitting these linear rooms.
fn placedFadeRecruitRoom(data: []const u8, entities: []const region.Entity, owners: []const ?usize, programs: usize, exits: usize, has_chests: bool) bool {
    if (entities.len < 4 or owners.len < entities.len or entities[0].flags != 3) return false;
    const member = entities[0].id;
    const guard = sourceTail(data, entities[0].stream_offsets[1]);
    var raw = sourceTail(data, entities[0].stream_offsets[2]);
    if (member != 57 and member != 64 and member != 100) return false;
    const id: u8 = @intCast(member);
    if (!std.mem.startsWith(u8, sourceTail(data, entities[0].stream_offsets[0]), &.{ 0x11, id, 6 }) or owners[1] != 0) return false;
    const reply_guard = sourceTail(data, entities[1].stream_offsets[1]);
    const reply = sourceTail(data, entities[1].stream_offsets[2]);
    const bank: u8, const line: u8, const award_bank: u8 = switch (id) {
        57 => blk: {
            if (has_chests or entities.len != 4 or programs != 3 or exits != 1 or owners[2] != 0 or
                !std.mem.startsWith(u8, guard, &.{ 0x14, 0xFF, 2, 7, 0xA1, 1, 0x17, 0x9B, 5, 6 }) or
                !std.mem.startsWith(u8, reply_guard, &.{ 0x14, 0xFF, 2, 7, 0xA1, 1, 5, 6 }) or
                !std.mem.startsWith(u8, reply, &.{ 0x0B, 0, 0x12, 0, id, 0x1C, 0, 3, 0x11, 2, 0x0C, 0x46, 0xFD }) or
                !std.mem.startsWith(u8, sourceTail(data, entities[2].stream_offsets[1]), &.{ 5, 6 }) or
                !std.mem.startsWith(u8, sourceTail(data, entities[2].stream_offsets[2]), &.{ 9, 0xA1, 1, 0x0B, 0, 0x12, 0, id, 0x1C, 0, 3, 0x10, 2, 0x0C, 0x46, 0xFD }) or
                !takeBytes(&raw, &.{ 0x49, 0xFD, 0x9B })) return false;
            break :blk .{ 3, 0x12, 2 };
        },
        64 => blk: {
            if (has_chests or entities.len != 5 or programs != 2 or exits != 3 or
                !std.mem.startsWith(u8, guard, &.{ 0x14, 0xFF, 4, 5, 6 }) or
                !std.mem.startsWith(u8, reply_guard, &.{ 5, 6 }) or
                !std.mem.startsWith(u8, reply, &.{ 0x0B, 0, 0x12, 0, id, 0x1C, 0, 2, 0x0F, 2, 0x0C, 0xFD })) return false;
            break :blk .{ 2, 0x10, 3 };
        },
        100 => blk: {
            if (!has_chests or entities.len != 6 or programs != 3 or exits != 3 or discoveredChest(data, entities[2]) == null or
                !std.mem.startsWith(u8, guard, &.{ 0x11, id, 0x14, 0xFF, 2, 0x0E, 28, 5, 6 }) or
                !std.mem.startsWith(u8, reply_guard, &.{ 0x11, id, 5, 6 }) or
                !std.mem.startsWith(u8, reply, &.{ 0x0B, 0, 0x12, 0, id, 0x1C, 0, 2, 6, 2, 0x0C, 0xFD })) return false;
            break :blk .{ 2, 7, 1 };
        },
        else => unreachable,
    };
    if (!takeBytes(&raw, &.{ 0x0B, 0, 0x12, 0, id, 0x1C, 0, bank, line, 2, 0x0C })) return false;
    if (id != 64 and !takeBytes(&raw, &.{0x46})) return false;
    if (id != 100 and !takeBytes(&raw, &.{ 0x0A, 5 })) return false;
    if (!takeBytes(&raw, &.{ 0x41, 0x96, 0, 0, 10, 10, 12, 2, 0x12, 0, id, 0x1C, 0, award_bank, 1, 2, 1, 0, 0x46, 0x45, id })) return false;
    if (id == 64 and !takeBytes(&raw, &.{ 0x4B, 0, id, 49 })) return false;
    return std.mem.startsWith(u8, raw, &.{ 0x24, 0x3A, 0, 0x25, 0xFD });
}

const RecruitConversation = choreography.RecruitConversation;

// Both conversations build a transient party cast before a linear sequence
// of dialogue, alignment and recruitment. Match the full bounded stream
// before projecting its source-only cast choreography.
fn recruitConversation(data: []const u8, entities: []const region.Entity) ?RecruitConversation {
    if (entities.len != 2 and entities.len != 3) return null;
    const actor = entities[0];
    if (actor.flags != 3) return null;
    const guard = sourceTail(data, actor.stream_offsets[1]);
    const class = sourceTail(data, actor.stream_offsets[0]);
    const raw = sourceTail(data, actor.stream_offsets[2]);
    if (actor.id == 34 and entities.len == 2 and
        std.mem.startsWith(u8, guard, &.{ 7, 0xC3, 4, 8, 0xC3, 8, 5, 6 }) and
        std.mem.startsWith(u8, class, &.{ 7, 0xC3, 4, 8, 0xC3, 8, 6 }) and
        raw.len >= 275 and std.mem.eql(u8, &identity.sha256Hex(raw[0..275]), "0b233ef3d17005a325e7feb961c87ea2c374604e03f18a2d7dbab57afef4dc99")) return .retreat;
    if (actor.id != 24 or entities.len != 3 or
        !std.mem.startsWith(u8, guard, &.{ 7, 0xC7, 0x20, 8, 0xC8, 1, 5, 6 }) or
        !std.mem.startsWith(u8, class, &.{ 7, 0xC7, 0x20, 8, 0xC8, 1, 6 }) or
        raw.len < 196 or !std.mem.eql(u8, &identity.sha256Hex(raw[0..196]), "d53edd1287f55c8e013aebbebee659802bf34e973c1f9e886197b3d84f91ee0e")) return null;
    const recruit = entities[1];
    const reply = sourceTail(data, recruit.stream_offsets[2]);
    if (recruit.flags != 3 or recruit.id != 102 or
        !std.mem.startsWith(u8, sourceTail(data, recruit.stream_offsets[0]), &.{ 0x11, 102, 0x14, 0xFF, 3, 7, 0xA2, 2, 7, 0xA2, 4, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, recruit.stream_offsets[1]), &.{ 5, 6 }) or reply.len < 51 or
        !std.mem.eql(u8, &identity.sha256Hex(reply[0..51]), "e3033b3f49ad056c7ad468771b0b2bb91dc9c6d5443bd30a54eaf42cde44e90d")) return null;
    return .return_to_town;
}

const OrdinaryCastScene = choreography.OrdinaryCastScene;

// The ordinary cast program is linear; check it in full and bind it to
// its original guard and resident before admitting the room composition.
fn ordinaryCastScene(data: []const u8, entities: []const region.Entity, index: usize) ?OrdinaryCastScene {
    const actor = entities[index];
    const guard = sourceTail(data, actor.stream_offsets[1]);
    const raw = sourceTail(data, actor.stream_offsets[2]);
    if (actor.flags == 0 and actor.id == 0 and actor.x_half == 0 and actor.y_half == 0 and actor.stream_offsets[0] == null) {
        if (entities.len == 7 and index == 4 and
            std.mem.startsWith(u8, guard, &.{ 7, 8, 0x40, 8, 8, 0x80, 6 }) and
            boundedAction(data, actor, 0x7D, "a8b38eaad05e9106897ee98c8e75642a6d0082b930eb82f32e7303e92cd805e4")) return .sarady_arrival;
        if (entities.len == 11 and index >= 2 and index <= 4) {
            const shape: struct { guard: []const u8, len: usize, digest: []const u8 } = switch (index) {
                2 => .{ .guard = &.{ 0x0B, 26, 36, 0x0C, 19, 19, 7, 10, 8, 8, 10, 16, 6 }, .len = 0x16B, .digest = "201e8187ee18e7443c4ff2648fd5d09ef2991691c5487fab1c0b81426f00c430" },
                3 => .{ .guard = &.{ 0x0B, 26, 36, 0x0C, 19, 19, 8, 33, 64, 8, 10, 8, 6 }, .len = 0x2C, .digest = "ca3e4f3c5cc770bf0ef391d51e995371f147887185b62bc0b525c29c5252621f" },
                4 => .{ .guard = &.{ 0x0B, 28, 34, 0x0C, 21, 21, 8, 33, 64, 7, 10, 16, 6 }, .len = 0x28, .digest = "6b0e5161e23210371af354f6b3ef44d9243a972817c7d907814e31ce96306fa2" },
                else => unreachable,
            };
            if (std.mem.startsWith(u8, guard, shape.guard) and boundedAction(data, actor, shape.len, shape.digest)) return .kwaba_gate;
            return null;
        }
    }
    if (entities.len == 8 and index >= 3 and index <= 5 and actor.flags == 0 and actor.id == 0 and
        actor.x_half == 0 and actor.y_half == 0 and actor.stream_offsets[0] == null)
    {
        const shape: struct { guard: []const u8, len: usize, hash: []const u8 } = switch (index) {
            3 => .{ .guard = &.{ 0x0B, 8, 22, 0x0C, 24, 24, 7, 14, 8, 8, 14, 16, 8, 14, 32, 6 }, .len = 99, .hash = "fe4b5e8e50e09ad11687db1aaa865663b59fafd8e3f3c79cd140d3a5861bfec6" },
            4 => .{ .guard = &.{ 0x0B, 8, 22, 0x0C, 24, 24, 7, 14, 8, 8, 14, 16, 7, 14, 32, 6 }, .len = 89, .hash = "0a5c6c371e4f8b922a39c2bfe35116986bc73ae54ce16439261eafe6cf10f63b" },
            5 => .{ .guard = &.{ 0x0B, 8, 22, 0x0C, 24, 24, 7, 14, 8, 7, 14, 16, 8, 14, 32, 8, 46, 64, 6 }, .len = 96, .hash = "e46f69ec74723eb22806d3946a29be25a9875a819960d4cf57775fa3c84230cd" },
            else => unreachable,
        };
        if (std.mem.startsWith(u8, guard, shape.guard) and raw.len >= shape.len and
            std.mem.eql(u8, &identity.sha256Hex(raw[0..shape.len]), shape.hash)) return .kouan_storehouse;
        return null;
    }
    if (!std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[0]), &.{6})) return null;
    if (entities.len == 3 and index == 2 and actor.flags == 3 and actor.id == 14 and actor.x_half == 254 and actor.y_half == 254 and
        std.mem.startsWith(u8, guard, &.{ 0x0B, 26, 26, 0x0C, 26, 31, 8, 0x10, 4, 7, 0x10, 2, 6 }) and
        raw.len >= 102 and std.mem.eql(u8, &identity.sha256Hex(raw[0..102]), "6c0317939ec0a2b7b7648cf6497c8a7ec78a97af32ead21a301617dab449c752")) return .forest;
    if (entities.len == 6 and index == 1 and actor.flags == 7 and actor.id == 125 and actor.x_half == 13 and actor.y_half == 17 and
        std.mem.startsWith(u8, guard, &.{ 8, 0x25, 0x20, 0x0E, 76, 6 }) and
        raw.len >= 155 and std.mem.eql(u8, &identity.sha256Hex(raw[0..155]), "9fa045e5cce0169376dce07215d4e387d925c45d7eaebc3f137b8581415c90b5")) return .party_visit;
    return null;
}

const GuardedChoices = enum { challenge, inn_trade };

fn boundedAction(data: []const u8, entity: region.Entity, len: usize, digest: []const u8) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return raw.len >= len and std.mem.eql(u8, &identity.sha256Hex(raw[0..len]), digest);
}

// Both rooms contain a guarded ordinary completion beside a fully
// resolved interaction choice and inherited replies. Their effects
// remain distinct; only the checked action spans receive special lowering.
fn guardedChoices(data: []const u8, entities: []const region.Entity, owners: []const ?usize) ?GuardedChoices {
    if (entities.len == 10 and owners[3] == 1 and entities[1].flags == 3 and entities[1].id == 11 and
        std.mem.startsWith(u8, sourceTail(data, entities[1].stream_offsets[0]), &.{ 8, 0x25, 2, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[1].stream_offsets[1]), &.{ 7, 0x25, 4, 7, 0x2D, 0x20, 8, 0x25, 2, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[2].stream_offsets[1]), &.{ 7, 0x25, 4, 8, 0x25, 2, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[3].stream_offsets[1]), &.{ 0x0E, 32, 0x0E, 38, 0x14, 0xFF, 3, 5, 6 }) and
        boundedAction(data, entities[1], 135, "6902398ac06a1d76fd2459544fce9cacd4fff6c53c1ca5b89c691650883cc84c") and
        boundedAction(data, entities[2], 18, "b874677dccb7cf8bb1e1bbea6a139a035374b4af88cd0812d0883d4a66a33aee") and
        boundedAction(data, entities[3], 92, "c0b809a950ed540b81dedd17e055073d2b2af65d8387c817997b6930f65cb307")) return .challenge;
    if (entities.len != 11 or owners[5] != 4 or owners[6] != 4 or owners[7] != 4 or owners[9] != 8 or
        entities[4].flags != 3 or entities[4].id != 125 or entities[8].flags != 3 or entities[8].id != 84 or
        !std.mem.startsWith(u8, sourceTail(data, entities[5].stream_offsets[1]), &.{ 0x11, 54, 7, 0xA3, 0x10, 0x17, 0xA0, 5, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[8].stream_offsets[1]), &.{ 7, 0xA3, 0x40, 8, 0xA3, 0x80, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[9].stream_offsets[1]), &.{ 5, 6 }) or
        !boundedAction(data, entities[5], 46, "97479bd94d541b3f20d415fbc3258a958dcc3b8bc03d12b7c11e66b3b8758e45") or
        !boundedAction(data, entities[8], 48, "69a63fb1072ff48bafb2b67163de8b40b00845e911dfc6daa05295fe8d348397") or
        !boundedAction(data, entities[9], 21, "d1925bfd8b8d7b093a93492048b6d5e7a73bd4c5cb064fff0eb7912cb94fc610")) return null;
    for (entities[1..4]) |inn| {
        if (inn.flags != 2 or inn.id != 0 or inn.stream_offsets[0] != null or
            !std.mem.startsWith(u8, sourceTail(data, inn.stream_offsets[1]), &.{ 5, 6 }) or
            !boundedAction(data, inn, 38, "32e060ef31b40e443a354484fc09b3d4ac94f2705d1342b62e552271802ee52d")) return null;
    }
    return .inn_trade;
}

fn graphRecoveryJoin(graph: region.FieldGraph, i: usize) bool {
    const rows = graph.instructions;
    if (i == 0 or i + 4 >= rows.len) return false;
    const args = rows[i].row.operands;
    if (rows[i].row.op != 0x4B or args.len != 3 or args[0] != 0 or args[2] == 0) return false;
    for (rows[i - 1 .. i + 4], rows[i .. i + 5]) |a, b| if (a.end != b.row.pc) return false;
    return rows[i - 1].row.op == 0x45 and std.mem.eql(u8, rows[i - 1].row.operands, args[1..2]) and
        rows[i + 1].row.op == 0x24 and rows[i + 2].row.op == 0x3A and rows[i + 2].row.operands[0] < 0x40 and
        rows[i + 3].row.op == 0x25 and rows[i + 4].row.op == 0xFD;
}

// The reference retains the town rehearsal's dialogue, flags and fades.
// Its existing 4C/02 setup, ordinary actor staging and cue are not played
// back by the packet. Keep the room-family evidence in the source prelude.
fn townRehearsal(data: []const u8, entity: region.Entity) bool {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id != 0 and guard.len >= 7 and raw.len >= 8 and
        guard[0] == 7 and guard[2] != 0 and guard[3] == 8 and guard[1] == guard[4] and guard[5] != 0 and
        guard[6] == 6 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), guard[0..7]) and
        std.mem.startsWith(u8, raw, &.{ 9, guard[4], guard[5], 0x4C, 2, 0, 0x0B });
}

fn townParkedCallback(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id != 0 and entity.x_half >= 254 and entity.y_half >= 254 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6}) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        (std.mem.startsWith(u8, raw, &.{ 0x3D, 0x1B, 0, 0x0F, 0x3D, 0x1B, 0x0F, 1, 0xFD }) or
            std.mem.startsWith(u8, raw, &.{ 0x3D, 0x1B, 0x0F, 0, 0xFD }));
}

fn townParkingOnly(data: []const u8, entities: []const region.Entity, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (!gateInitializer(entity) or raw.len < 11 or
        !std.mem.startsWith(u8, raw, &.{ 0x30, 7, raw[2], 1, 0xFE, 7, raw[2], 2, 0xFE, 0x31, 0xFD })) return false;
    const index = initializerActor(entities, raw[2]) orelse return false;
    const id = std.math.cast(u8, entities[index].id) orelse return false;
    return std.mem.startsWith(u8, sourceTail(data, entities[index].stream_offsets[0]), &.{ 0x11, id, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x11, id });
}

fn fieldAudience(data: []const u8, entity: region.Entity) bool {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    var raw = sourceTail(data, entity.stream_offsets[2]);
    if (entity.flags != 3 or entity.id == 0 or guard.len < 7 or guard[0] != 7 or guard[2] == 0) return false;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x57 })) raw = raw[2..];
    if (raw.len < 21 or raw[0] != 9 or raw[1] != guard[1] or raw[2] == 0 or
        raw[3] != 0x11 or raw[4] >= 0x40 or raw[5] > 3 or raw[6] != 0x10) return false;
    return std.mem.startsWith(u8, raw[9..], &.{ 0x11, 0x80, 0, 0x3B, 3, 8, 21, 17, 0x36, 0x33, 0x0B });
}

fn audienceSourceOnly(data: []const u8, entity: region.Entity) bool {
    if (entity.x_half < 254 or entity.y_half < 254) return false;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return (entity.flags == 3 and entity.id != 0 and
        std.mem.startsWith(u8, raw, &.{ 0x41, 6, 0x1F, 0xFF, 35, 0x41, 6, 0x1F, 0xFF, 17, 0x41, 6, 0x1F, 0xFF, 2, 0xFD })) or
        (entity.flags == 2 and entity.id == 0 and std.mem.startsWith(u8, raw, &.{ 0x46, 0x43, 7, 0xFF, 0xFD }));
}

fn townPerformance(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const class = sourceTail(data, entity.stream_offsets[0]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    if (entity.flags != 3 or entity.id == 0 or raw.len < 16 or class.len < 4 or guard.len < 8 or
        class[0] != 8 or class[2] == 0 or class[3] != 6 or guard[0] != 8 or guard[3] != 7 or
        guard[1] != guard[4] or !std.mem.startsWith(u8, guard[6..], &.{ 5, 6 })) return false;
    return raw[0] == 0x10 and raw[3] == 0x11 and raw[4] < 0x40 and raw[5] <= 3 and
        std.mem.startsWith(u8, raw[6..], &.{ 0x11, 0x80, 3, 0x3B, 3, 8, 2, 4, 0x36, 0x0B });
}

fn reunionDeparture(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id != 0 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 0x42, 0x12, 0x10 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 512)], &.{ 0x20, 2, 0x20, 1, 0x20, 6, 0x20, 108, 9, 2, 2, 0xFD }) != null;
}

fn harborBriefing(data: []const u8, entities: []const region.Entity, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (!gateInitializer(entity) or raw.len < 76 or
        !std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0x80, 1, 31, 7, 0x80, 2, 13, 0x11, 0x80, 2, 0x26, 8, 0, 7, 2, 1, 0xFF, 7, 2, 2, 0xFF })) return false;
    for (0..6) |i| {
        const pair = raw[23 + 8 * i ..][0..8];
        const expected_slot: u8 = if (i == 5) 4 else 5 + @as(u8, @intCast(i));
        if (!std.mem.eql(u8, pair[0..3], &.{ 7, expected_slot, 1 }) or
            !std.mem.eql(u8, pair[4..7], &.{ 7, expected_slot, 2 }) or initializerActor(entities, expected_slot) == null) return false;
    }
    return std.mem.startsWith(u8, raw[71..], &.{ 0x11, 4, 1, 0x31, 0xFD });
}

fn dockUpgrade(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (entity.flags != 3 or entity.id != 20 or entity.x_half != 255 or entity.y_half != 255 or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0xE7, 0x10, 8, 0xE7, 0x20, 5, 6 }) or
        !std.mem.startsWith(u8, raw, &.{ 0x10, 0x12, 0x2A, 0x11, 0x80, 2 }) or raw.len < 0xAB) return false;
    const callback = (graphCallback(data, 13) catch return false) orelse return false;
    const digest = switch (callback) {
        0x1080 => "71e9c62e80b5ed9078353c9757d82494ab43182a38f8730d4d4c7bb7cc391fb2",
        0xBC4 => "9387fc74f9dcdc461e051f68758c9363b275e422fef6d443b2508150fcaa21dd",
        else => return false,
    };
    if (callback + 0x18C > data.len) return false;
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data[callback..][0..0x18C], &hash, .{});
    return std.mem.eql(u8, &std.fmt.bytesToHex(hash, .lower), digest) and
        std.mem.indexOf(u8, raw[0x40..0x60], &.{ 0x2F, 0x82, 0xFC, 0x3D, 3, 32, 0x2F, 2, 0xF8, 9, 0xE7, 0x20, 9, 0xC7, 1, 0x45, 0x43, 0x45, 0x14, 0x4A, 0, 32 }) != null and
        std.mem.indexOf(u8, raw[0x77..0x80], &.{ 0x42, 0x0C, 3, 0xFB, 9, 100, 75 }) != null and
        std.mem.indexOf(u8, raw[0x44..0xAB], &.{ 0x3D, 3, 32, 0x2F, 2, 0xFF }) != null;
}

fn authoredDialogue(allocator: std.mem.Allocator, dialogue: *DialoguePool, room: []const u8, id: []const u8, lines: []const []const u8, choice: bool, cmds: *CommandList, anchors: *DialogueAnchors) !void {
    var tokens: TokenList = .empty;
    for (lines, 0..) |line, i| {
        if (i != 0) try tokens.append(allocator, .{ .kind = .newline });
        try tokens.appendSlice(allocator, try speakerTokens(allocator, line));
    }
    const message = try internBodyText(allocator, dialogue.texts, room, try tokens.toOwnedSlice(allocator));
    try appendBoxDialogue(allocator, cmds, anchors, id, message, null, if (choice) lines.len else null);
}

// Only an explicitly opted-in authored scene uses this media. Never inspect
// a previous package or infer admission merely from files on disk.
pub fn hasToranIntruderMedia(io: std.Io, allocator: std.mem.Allocator, package_root: []const u8) !bool {
    const Id = struct { id: []const u8 };
    const path = try std.fs.path.join(allocator, &.{ package_root, "battle" });
    defer allocator.free(path);
    var dir = std.Io.Dir.cwd().openDir(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    defer dir.close(io);
    for ([_][]const u8{ "trial.zon", "spells.zon", "actors.png", "ground.png", "spell_effects.png" }) |name| {
        const stat = dir.statFile(io, name, .{}) catch |err| switch (err) {
            error.FileNotFound => return false,
            else => return err,
        };
        if (stat.kind != .file) return false;
    }
    const trial = try dir.readFileAlloc(io, "trial.zon", allocator, .limited(64 * 1024 * 1024));
    defer allocator.free(trial);
    const spells = try dir.readFileAlloc(io, "spells.zon", allocator, .limited(64 * 1024 * 1024));
    defer allocator.free(spells);
    const encounters = try zon_load.parseFromSlice(struct { encounters: []const Id }, allocator, trial, .{ .ignore_unknown_fields = true, .log_errors = false });
    defer encounters.deinit();
    const hurt = try zon_load.parseFromSlice(struct { hurt_poses: []const Id }, allocator, spells, .{ .ignore_unknown_fields = true, .log_errors = false });
    defer hurt.deinit();
    for ([_][]const Id{ encounters.value.encounters, hurt.value.hurt_poses }) |rows| {
        for (rows) |row| {
            if (std.mem.eql(u8, row.id, "toran_intruder")) break;
        } else return false;
    }
    return true;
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

fn kwandaCallback(instruction: region.FieldInstruction) bool {
    if (instruction.callback != .cursor_only) return false;
    return switch (instruction.row.pc) {
        0x3E504 => instruction.end == 0x3E50A and std.mem.eql(u8, instruction.row.operands, &.{ 7, 0, 255, 1, 2 }),
        0x3E50A => instruction.end == 0x3E50F and std.mem.eql(u8, instruction.row.operands, &.{ 13, 9, 33, 2 }),
        0x3E50F => instruction.end == 0x3E515 and std.mem.eql(u8, instruction.row.operands, &.{ 7, 1, 1, 1, 2 }),
        0x3E546 => instruction.end == 0x3E54B and std.mem.eql(u8, instruction.row.operands, &.{ 16, 0, 255, 5 }),
        else => false,
    };
}

fn compileKwandaChoice(a: std.mem.Allocator, data: []const u8, graph: region.FieldGraph, room: []const u8, id: []const u8, index: usize, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool) !Compiled {
    // The reference substitutes a short recap for the original two
    // prompts and the palette/particle sequence on the execution arm.
    var callbacks: usize = 0;
    for (graph.instructions) |instruction| {
        if (instruction.callback == null) continue;
        if (!kwandaCallback(instruction)) return error.UnsupportedScript;
        callbacks += 1;
    }
    if (callbacks != 4 or conditions.len != 0 or selection.len != 0) return error.UnsupportedScript;
    var guards = [_]Term{.{ .kind = .story_mask_set, .flag = try storyFlagTyped(a, 19, 4) }};
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try authoredDialogue(a, dialogue, room, id, &.{ "The Black Rune is broken.", "What will you do with me?" }, false, &cmds, &anchors);
    try authoredDialogue(a, dialogue, room, id, &.{ "Execute Kwanda", "Recruit Kwanda" }, true, &cmds, &anchors);
    const branch = cmds.items.len;
    for ([_]CommandKind{ .branch_choice, .story_or, .jump, .recruit_toggle }, 0..) |kind, i| {
        var cmd = command(kind);
        switch (i) {
            0 => cmd.set(.target, @intCast(branch + 3)),
            1 => cmd.set(.flag, try storyFlagTyped(a, 33, 2)),
            2 => cmd.set(.target, @intCast(branch + 6)),
            3 => cmd.set(.index, 25),
            else => unreachable,
        }
        try cmds.append(a, cmd);
    }
    try appendPartyChange(a, &cmds, .party_load, "kwanda");
    var growth = command(.advance_character);
    growth.set(.character, "kwanda");
    growth.set(.level_advances, 29);
    try cmds.append(a, growth);
    try cmds.append(a, try storyFlagEdit(a, .set, 19, 8));
    const grid = (try destinationGrid(a, data, 0)) orelse return error.UnsupportedRoom;
    defer grid.deinit(a);
    const spawn = grid.nearestWalkable(31, 48) orelse return error.UnsupportedRoom;
    try cmds.append(a, roomTransition("vc6_room_0", spawn));
    return finishChoiceProgram(a, id, index, .interaction, &guards, selection, cmds, &anchors);
}

fn appendSoniereEscape(allocator: std.mem.Allocator, graph: region.FieldGraph, routes: []const GraphHandoff, cmds: *CommandList) !void {
    try appendFade(allocator, cmds, true);
    var deposit = command(.warehouse_deposit);
    deposit.set(.character, "gremio");
    try cmds.append(allocator, deposit);
    var leave = command(.party_leave);
    leave.set(.character, "gremio");
    leave.set(.value, 1);
    try cmds.append(allocator, leave);
    for ([_]u8{ 2, 1, 6, 35, 3, 17 }) |member| {
        var toggle = command(.recruit_toggle);
        toggle.set(.index, @intCast(member));
        toggle.set(.mask, if (member == 2) 2 else 1);
        try cmds.append(allocator, toggle);
        if (member == 2) {
            try cmds.append(allocator, command(.soul_eater_advance));
            try cmds.append(allocator, command(.party_dismiss));
        }
    }
    for ([_]u8{ 38, 196 }, [_]u8{ 8, 4 }) |state, mask| {
        try cmds.append(allocator, try storyFlagEdit(allocator, .set, state, mask));
    }
    var branch = command(.branch_castle_tier);
    var targets: std.ArrayList(u16) = .empty;
    const first = cmds.items.len + 1;
    for (0..3) |i| try targets.append(allocator, @intCast(first + 2 * i));
    branch.set(.targets, targets.items);
    try cmds.append(allocator, branch);
    var count: usize = 0;
    for (graph.instructions) |instruction| {
        if (instruction.row.op != 3) continue;
        const route = try handoffAt(routes, instruction.row.pc);
        try cmds.append(allocator, roomTransition(route.target.destination, route.target.spawn));
        try cmds.append(allocator, command(.end_stream));
        count += 1;
    }
    if (count != 3) return error.UnsupportedScript;
}

fn appendSoniereGate(allocator: std.mem.Allocator, data: []const u8, section: usize, graph: region.FieldGraph, opening: bool, cmds: *CommandList) !void {
    if (!opening) try appendHeroAlignment(allocator, cmds, .{ .x = 72, .y = 456 });
    try cmds.append(allocator, command(.continue_tick));
    var write = command(if (opening) .story_or else .story_andnot);
    write.set(.flag, try storyFlagTyped(allocator, 0xC4, 8));
    try cmds.append(allocator, write);
    const scenery = try readU16(data, section + 0x24);
    const table = (try pointerAt(data, section + 0x28)) orelse return error.UnsupportedScript;
    if (scenery < 4 or scenery > (data.len - table) / 5) return error.UnsupportedScript;
    var count: usize = 0;
    for (graph.instructions) |instruction| {
        if (instruction.row.op != 0x40) continue;
        const args = instruction.row.operands;
        if (args.len != 4 or args[0] != 0xFE or args[1] >= scenery or !std.mem.startsWith(u8, data[instruction.end..], &.{0x0F})) return error.UnsupportedScript;
        const hidden = data[instruction.end + 1];
        if (hidden >= scenery or hidden == args[1]) return error.UnsupportedScript;
        for ([_]u8{ args[1], hidden }, [_]CommandKind{ .scenery_restore, .scenery_stage }) |slot, kind| {
            if (!std.mem.eql(u8, data[table + 5 * @as(usize, slot) ..][0..2], args[2..4])) return error.UnsupportedScript;
            var update = command(kind);
            update.set(.scenery_object, @intCast(slot));
            try cmds.append(allocator, update);
        }
        count += 1;
    }
    if (count != 2) return error.UnsupportedScript;
    try cmds.append(allocator, command(.yield_tick));
    try cmds.append(allocator, command(.end_stream));
}

fn dockSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return std.mem.startsWith(u8, raw, &.{ 0x30, 0x40, 0xFE, 1, 32, 41, 0x0F, 0, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x30, 0x40, 0xFE, 0, 32, 40, 0x0F, 1, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0x80, 1, 0xFF, 7, 0x80, 2, 0xFF, 0x26, 56, 7, 7, 0, 1, 52, 7, 0, 2, 21, 7, 7, 1, 72, 7, 7, 2, 34, 0x11, 7, 3, 7, 8, 1, 82, 7, 8, 2, 30, 0x31, 0xFD });
}

fn compileDockUpgrade(allocator: std.mem.Allocator, room: []const u8, program_id: []const u8, index: usize, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool) !Compiled {
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    const id = program_id;
    try authoredDialogue(allocator, dialogue, room, id, &.{ "Gen and Kamandol are ready to", "test the upgraded boat." }, false, &cmds, &anchors);
    try authoredDialogue(allocator, dialogue, room, id, &.{ "Take the boat out", "Leave it at the dock" }, true, &cmds, &anchors);
    const at = cmds.items.len;
    var choice = command(.branch_choice);
    choice.set(.target, 0);
    try cmds.append(allocator, choice);
    var pilot = command(.branch_party);
    pilot.set(.index, 32);
    try cmds.append(allocator, pilot);
    const absent = cmds.items.len;
    try authoredDialogue(allocator, dialogue, room, id, &.{ "Bring Tai Ho along to pilot", "the new boat." }, false, &cmds, &anchors);
    try cmds.append(allocator, command(.end_stream));
    cmds.items[at].set(.target, @intCast(cmds.items.len));
    try authoredDialogue(allocator, dialogue, room, id, &.{ "The boat will be here when", "you are ready." }, false, &cmds, &anchors);
    try cmds.append(allocator, command(.end_stream));
    const branches = try allocator.dupe(u16, &.{ @intCast(absent), @intCast(cmds.items.len) });
    cmds.items[at + 1].set(.targets, branches);
    try authoredDialogue(allocator, dialogue, room, id, &.{ "Tai Ho has the helm.", "Ready to launch." }, false, &cmds, &anchors);
    for ([_][2]u8{ .{ 231, 32 }, .{ 199, 1 } }) |flag| {
        try cmds.append(allocator, try storyFlagEdit(allocator, .set, flag[0], flag[1]));
    }
    for ([_]u8{ 67, 20 }) |member| {
        var toggle = command(.recruit_toggle);
        toggle.set(.index, @intCast(member));
        try cmds.append(allocator, toggle);
    }
    var action = command(.area_action);
    var auxiliary = AreaBuilder.from(.{ .kind = .auxiliary_party_add });
    auxiliary.set(.character, 32);
    action.setRecord(.area, auxiliary);
    try cmds.append(allocator, action);
    var mode = command(.world_mode);
    mode.set(.code, 12);
    try cmds.append(allocator, mode);
    try cmds.append(allocator, worldTransition("world_j", 100, 75));
    return finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &anchors);
}

fn appendPartyChange(allocator: std.mem.Allocator, cmds: *CommandList, kind: CommandKind, member: []const u8) !void {
    var cmd = command(kind);
    cmd.set(.character, member);
    try cmds.append(allocator, cmd);
}

fn manorRecruit(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 6 and entity.x_half == 0xFE and entity.y_half == 0xFE and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6}) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x10, 27, 19, 0x11, 0x80, 2, 0x11, 0, 0, 0x0B });
}

fn manorUnboundReply(data: []const u8, entity: region.Entity) bool {
    return entity.id == 0 and entity.flags == 3 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x0B, 2, 0x12, 0, 0, 0x1C, 0, 0, 0x8F, 2, 0x0C, 0xFD });
}

fn palaceLibrary(data: []const u8, entity: region.Entity) bool {
    const action = sourceTail(data, entity.stream_offsets[2]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        action.len >= 42 and std.mem.startsWith(u8, action, &.{ 0x10, 21, 38, 0x11, 0x80, 0, 0x11, 6, 2, 0x0B, 6, 0x12, 0, 113 }) and
        std.mem.indexOf(u8, action[14..42], &.{ 0x50, 1, 0x54 }) != null and
        std.mem.startsWith(u8, guard, &.{ 5, 7, 2, 4, 8, 2, 0x40, 6 });
}

fn mansionTedDeparture(data: []const u8, entity: region.Entity) bool {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id == 108 and entity.x_half == 254 and entity.y_half == 254 and
        std.mem.startsWith(u8, guard, &.{ 8, 0, 0x80, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 7, 0, 1, 35, 7, 0, 2, 16, 6, 1, 0, 2, 14 });
}

fn mansionReload(data: []const u8, graph: region.FieldGraph, instruction: region.FieldInstruction) bool {
    return graph.instructions.len > 8 and graph.instructions[0].row.op == 0x10 and
        std.mem.eql(u8, graph.instructions[0].row.operands, instruction.row.operands[1..]) and
        instruction.row.pc >= 3 and std.mem.eql(u8, data[instruction.row.pc - 3 .. instruction.row.pc], &.{ 0x24, 0x0A, 30 }) and
        terminalSelfAlign(data, instruction, false) and
        std.mem.startsWith(u8, sourceTail(data, graph.instructions[0].row.pc), &.{ 0x10, 10, 36, 0x11, 0x80, 3, 7, 0, 1, 10, 7, 0, 2, 36 });
}

fn nightInnScene(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 109 and entity.x_half == 254 and entity.y_half == 254 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 8, 9, 4, 7, 9, 2, 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x10, 38, 35, 0x11, 0x80, 3, 0x11, 0, 1, 9, 9, 4, 0x41, 0x4D });
}

fn saradyTeaPosition(data: []const u8, entity: region.Entity) ?[2]u8 {
    if (entity.flags != 3 or entity.x_half != 254 or entity.y_half != 254 or entity.stream_offsets[0] != 0x22024 or entity.stream_offsets[1] != 0x2202C) return null;
    if (data.len < 0x22F08 or region.saradyTeaContinuation(data, 0x22A90, 0x22BFC) == null) return null;
    const slot: u8, const pc: usize = switch (entity.stream_offsets[2] orelse return null) {
        0x22EE0 => .{ 0, 0x22E17 },
        0x22EC8 => .{ 1, 0x22E2F },
        0x22EFC => .{ 2, 0x22E3B },
        0x22ED4 => .{ 3, 0x22E23 },
        0x22E8C => .{ 4, 0x22E4F },
        0x22EEC => .{ 5, 0x22E57 },
        else => return null,
    };
    const ids = [_]u8{ 109, 1, 2, 35, 78, 40 };
    if (entity.id != ids[slot] or
        !std.mem.startsWith(u8, data[entity.stream_offsets[2].?..], &.{ 0x0B, slot, 0x12, 0, @intCast(entity.id) }) or
        !std.mem.startsWith(u8, data[pc..], &.{ 7, slot, 1 }) or
        !std.mem.startsWith(u8, data[pc + 4 ..], &.{ 7, slot, 2 })) return null;
    return .{ data[pc + 3], data[pc + 7] };
}

fn nightInnPosition(data: []const u8, entity: region.Entity) ?[2]u8 {
    if (nightInnScene(data, entity)) return .{ 35, 35 };
    if (entity.flags != 3 or entity.x_half != 254 or entity.y_half != 254 or entity.stream_offsets[0] == null or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 })) return null;
    const action = sourceTail(data, entity.stream_offsets[2]);
    if (action.len < 12 or action[0] != 0x0B or entity.id > 255 or
        !std.mem.startsWith(u8, action[2..], &.{
            0x12,
            0,
            @intCast(entity.id),
            0x1C,
            0,
            0,
        }) or
        !std.mem.eql(u8, action[9..12], &.{ 2, 0x0C, 0xFD })) return null;
    const slot = action[1];
    return if (slot == 1 and entity.id == 1) .{ 43, 29 } else if (slot == 2 and entity.id == 2) .{ 43, 19 } else if (slot == 3 and entity.id == 35) .{ 35, 19 } else null;
}

fn nightInnHiddenReply(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 109 and entity.x_half == 254 and entity.y_half == 254 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x0B, 0, 0x12, 0, 109, 0x1C, 0, 0, 0x6B, 2, 0x0C, 0xFD });
}

fn manorInnInitializer(data: []const u8, entity: region.Entity) bool {
    return gateInitializer(entity) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 8, 13, 64, 7, 13, 32, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{
            0x30, 7,  0x80, 1,    12, 7,    0x80, 2, 15,
            0x34, 3,  2,    2,    12, 18,   1,    2, 12,
            12,   35, 0,    6,    12, 0x11, 0x80, 3, 0x11,
            3,    1,  0x31, 0xFD,
        });
}

fn manorInnReset(data: []const u8, pc: usize) bool {
    return pc >= 8 and std.mem.startsWith(u8, data[pc - 8 ..], &.{ 0x29, 47, 64, 0x29, 47, 128, 0x41, 0x64, 3 });
}

fn hydraScene(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 0 and entity.id == 0 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, raw, &.{ 7, 6, 1, 19, 7, 6, 2, 29, 0x3A, 0, 0x10, 19, 35 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 512)], &.{ 9, 25, 16, 0x2A, 3, 0xFC, 12, 0, 29, 18, 0xFD }) != null;
}

fn hydraSourceOnly(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return std.mem.startsWith(u8, raw, &.{ 0x30, 7, 7, 1, 19, 7, 7, 2, 29, 0x3A, 0, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{
            0x30, 0x26, 0, 18, 7,    0x80, 1,    19, 7, 0x80, 2,    35,   7, 7,  1, 19,
            7,    7,    2, 29, 0x3A, 0,    7,    8,  1, 17,   7,    8,    2, 32, 7, 9,
            1,    16,   7, 9,  2,    37,   0x4D, 3,  9, 2,    0x31, 0xFD,
        });
}

fn hydraArrival(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog_reader.CatalogEntry, data: []const u8, room: u8) !?collision.Point {
    const source = for (entries) |entry| {
        if (std.mem.endsWith(u8, entry.path, "/VZV.BIN")) break entry;
    } else return null;
    const overlay = try image.extract(io, allocator, source.lba, source.size);
    defer allocator.free(overlay);
    for ([_]usize{ 0x1D8, 0x1EC, 0x1F8, 0x200, 0x204, 0x208, 0x20C, 0x214, 0x220, 0x22C, 0x2C4, 0x2C8 }, [_]u32{ 0x3C05801B, 0x34A58000, 0x3402000B, 0xA0228002, 0x34020008, 0xA0A20000, 0x34020009, 0xA0228001, 0xA4228004, 0xA4228006, 0x3C038003, 0x246394D8 }) |pc, instruction| {
        if (!callbackWords(overlay, pc, &.{instruction})) return null;
    }
    if (room != 9) return null;
    const x = try readU32(overlay, 0x218);
    const y = try readU32(overlay, 0x224);
    if (x >> 16 != 0x3402 or y >> 16 != 0x3402 or @as(u16, @truncate(x)) >= 254 or @as(u16, @truncate(y)) >= 254) return null;
    const grid = (try destinationGrid(allocator, data, room)) orelse return null;
    defer grid.deinit(allocator);
    return grid.nearestWalkable(@truncate(x), @truncate(y));
}

fn hideoutRaid(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 0x0203 and entity.id == 202 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x10, 14, 64, 0x11, 0x80, 3, 0x3B, 4, 8, 2, 1, 35, 0x34 });
}

fn hideoutViktor(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 0x0802 and entity.id == 0 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 7, 1, 8, 7, 32, 0x0F, 35, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0F, 35, 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x10, 37, 11, 0x11, 0x80, 0, 0x34, 2, 2, 2, 37, 11, 1, 2, 37, 11 });
}

fn hideoutSourceOnly(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return (entity.flags == 3 and (entity.id == 145 or entity.id == 200) and entity.x_half == 254 and entity.y_half == 254 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0F, 35, 5, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 0x10, 37, 11, 0x11, 0x80, 0, 0x34, 2, 2, 2, 37, 11, 1, 2, 37, 11 })) or
        (gateInitializer(entity) and std.mem.startsWith(u8, raw, &.{ 0x30, 7, 14, 1, 10, 7, 14, 2, 64, 7, 14, 0, 0, 0x41, 0x61, 0x31, 0xFD }));
}

fn hideoutReply(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 145 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x0B, 5, 4, 0, 24, 2, 0x0C, 0xFD });
}

fn appendHeroTrack(allocator: std.mem.Allocator, tracks: *EventTracks, cmds: *CommandList, program_id: []const u8, row: region.EventRow) !void {
    const id = try std.fmt.allocPrint(allocator, "{s}_hero_track_{x:0>5}", .{ program_id, row.pc });
    try appendNamedHeroTrack(allocator, tracks, cmds, id, row.operands);
}

fn appendNamedHeroTrack(allocator: std.mem.Allocator, tracks: *EventTracks, cmds: *CommandList, track_id: []const u8, data: []const u8) !void {
    if (data.len == 0 or data[0] != 0x80) return error.UnsupportedScript;
    try queueActorTrack(allocator, tracks, cmds, track_id, "hero", data);
    try cmds.append(allocator, command(.wait_tracks));
}

fn queueActorTrack(allocator: std.mem.Allocator, tracks: *EventTracks, cmds: *CommandList, track_id: []const u8, actor: []const u8, data: []const u8) !void {
    if (data.len < 2 or data.len % 2 != 0 or data[data.len - 1] != 5) return error.UnsupportedScript;
    var commands: std.ArrayList(EventTrackCommand) = .empty;
    const Direction = std.meta.Child(@FieldType(EventTrackCommand, "direction"));
    const directions = [_]Direction{ .up, .right, .down, .left };
    var i: usize = 1;
    while (i + 1 < data.len) : (i += 2) {
        const op = data[i];
        const value = data[i + 1];
        const sub: EventTrackCommand = switch (op) {
            0...3 => .{ .kind = .move, .direction = directions[op], .cells = value },
            4 => if (value < 255) .{ .kind = .set_motion, .motion = value } else return error.UnsupportedScript,
            6 => if (value == 0) .{ .kind = .hop } else .{ .kind = .hold, .updates = @as(u16, value) * 5 },
            7 => if (value != 0) .{ .kind = .advance, .cells = value } else return error.UnsupportedScript,
            else => return error.UnsupportedScript,
        };
        try commands.append(allocator, sub);
    }
    try commands.append(allocator, .{ .kind = .finish });
    try tracks.append(allocator, .{ .id = track_id, .actor = actor, .commands = try commands.toOwnedSlice(allocator) });
    var queue = command(.queue_track);
    queue.set(.track, track_id);
    try cmds.append(allocator, queue);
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

const SceneryScene = enum {
    kwanda_resolution,
    switches,
    conveyors,
    lock,
    mansion_ladder,
    fortress_intro,
    prison_doors,
    vault_entrance,
    shasarazade_arrival,
    castle_relocation,
    teien_gate,
    rockland_mansion,

    fn templateCount(self: SceneryScene) u16 {
        return switch (self) {
            .kwanda_resolution => 1,
            .switches => 14,
            .conveyors => 0,
            .lock => 11,
            .mansion_ladder => 1,
            .fortress_intro => 6,
            .prison_doors, .vault_entrance, .shasarazade_arrival, .castle_relocation, .teien_gate => 0,
            .rockland_mansion => 3,
        };
    }
};

// The field packet keeps the switches' scenery operations and conveyor
// Hero tracks, but not the conveyor object-attachment and relocation
// operations. Check the entire local predicate/action/constructor block
// and scenery inputs before lowering either composition.
fn sceneryScene(data: []const u8, file: []const u8, number: u8, section: usize, record: region.RoomRecord, entities: []const region.Entity) !?SceneryScene {
    const shape: struct { room: SceneryScene, entities: usize, start: usize, end: usize, digest: []const u8, static: u16, scenery_digest: []const u8 } = if (std.mem.eql(u8, file, "DATA/02_AREA.B/VB3.BIN") and number == 14)
        .{ .room = .mansion_ladder, .entities = 6, .start = 0x42EE0, .end = 0x43508, .digest = "d37ec589d606abb2de42b73eb4bcf40e0758a9b838defbd22e7b2f22221e0b31", .static = 3, .scenery_digest = "560f5bbf398192e747deaa8560baa88d115a2a0dc2dd13dab84eefcb38f8037c" }
    else if (std.mem.eql(u8, file, "DATA/06_AREA.C/VC6.BIN") and number == 14)
        .{ .room = .kwanda_resolution, .entities = 14, .start = 0x3E240, .end = 0x3E824, .digest = "e7462c20bfa53e78114f7bd71ed80cd05c94a8bcd6691bcd5c9400700a5cfdbe", .static = 1, .scenery_digest = "f10a5e22db0d2d5f6d55fb7833b96cdb7db0124daa7b87b81574fa5af0bbcea4" }
    else if (std.mem.eql(u8, file, "DATA/06_AREA.C/VC1.BIN") and number == 5)
        .{ .room = .fortress_intro, .entities = 6, .start = 0x2163C, .end = 0x217C8, .digest = "447d043e859509b09616b0b87f75d24eba8488e902e911c3ebee7c437e333ec8", .static = 2, .scenery_digest = "36d9c3b8a8691ba780c6c3c5e0a5fd753ba87357751a4abcb2df316dfe5367cb" }
    else if (std.mem.eql(u8, file, "DATA/07_AREA.D/VD5.BIN") and number == 7)
        .{ .room = .prison_doors, .entities = 27, .start = 0x4A740, .end = 0x4B808, .digest = "c94a53376f04cb3d2d0eb50bf508a17890ef4016cba1758fd376f04ccd5ee6ef", .static = 30, .scenery_digest = "e4472ced3572a21a4fa814b7548731b0520f0ca3b1642b2fc883e44e7a00b570" }
    else if (std.mem.eql(u8, file, "DATA/11_AREA.H/VH2.BIN") and number == 0)
        .{ .room = .shasarazade_arrival, .entities = 12, .start = 0x24D2C, .end = 0x24F14, .digest = "080b2852823db1cb4da3a8aed0c9555e2ac89a2ce9706036ea2b46826f9aa1fa", .static = 0, .scenery_digest = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" }
    else if (std.mem.eql(u8, file, "DATA/02_AREA.B/VB5B4.BIN") and number == 3)
        .{ .room = .castle_relocation, .entities = 12, .start = 0x29B44, .end = 0x2A6C4, .digest = "83bd05901f56141a4faa5906a3210764675bba53205b345ca449fe15f3316868", .static = 36, .scenery_digest = "d46f2d07ac38ed97c22fbd1e976f26ba23c95aa09aa85e1aef0cffe2f3f7c606" }
    else if (std.mem.eql(u8, file, "DATA/02_AREA.B/VB5C4.BIN") and number == 3)
        .{ .room = .castle_relocation, .entities = 12, .start = 0x3B9F8, .end = 0x3F3E8, .digest = "b57cc735c63740540fdd8d61b744dbaf223eca87bb1473d3b72c15f82700101c", .static = 37, .scenery_digest = "d8b2a8b081676018649a6a0c1b63c0988141d90ca69eefb26e8a87fa4c6e5237" }
    else if (std.mem.eql(u8, file, "DATA/02_AREA.B/VB5C4.BIN") and number == 7)
        .{ .room = .castle_relocation, .entities = 12, .start = 0x3B9F8, .end = 0x3F628, .digest = "dfb9df2c7d83a5c54842a7d6a8675a4dc788d0209f7234586a2c60ba69dca2af", .static = 39, .scenery_digest = "919a356bfac8804d760cc361f55a8846da584beecca50ccdc0996bc7fe110ada" }
    else if (std.mem.eql(u8, file, "DATA/07_AREA.D/VD2.BIN") and number == 0)
        .{ .room = .teien_gate, .entities = 25, .start = 0x45A08, .end = 0x46434, .digest = "90ef342d801f8982f9e54d6baeab127da02b2cc60ef880079b4c2baaf2b4c29d", .static = 100, .scenery_digest = "ca7300465b848067b31de43debb3e0ce602d28b59e4d6c35a6c8be53a7c1e9af" }
    else if (std.mem.eql(u8, file, "DATA/01_AREA.A/VA2.BIN") and number == 3)
        .{ .room = .rockland_mansion, .entities = 28, .start = 0x262A8, .end = 0x27764, .digest = "5f477ce47e8f1fcbea10f33e10ea9c6191cde00695a946b781b2027e5644ef69", .static = 58, .scenery_digest = "99d9beaaf64e4846f99a9f3f075c0116dc00a698ea06dc21e074293e6e8cbcb4" }
    else if (std.mem.eql(u8, file, "DATA/06_AREA.C/VC3.BIN")) switch (number) {
        0 => .{ .room = .vault_entrance, .entities = 8, .start = 0x26CB8, .end = 0x26E70, .digest = "e5776817cad96b73b53f559e4920d3b443482d1b0a3042e1edf62f3f65a4c308", .static = 1, .scenery_digest = "6f7f55169dcc575964378a92179fbcb036d36942d138a4e28a7f286b9739e2ba" },
        5 => .{ .room = .switches, .entities = 12, .start = 0x26FDC, .end = 0x2725C, .digest = "3ab7b25b0e6446827b8e6976ddd066831eece61a0efd5d365a29bc726b491d02", .static = 11, .scenery_digest = "cf800f6a4d8e90f941a0f8fe26eb641ef6feae39075b556c4953f6c770410819" },
        15 => .{ .room = .conveyors, .entities = 24, .start = 0x27600, .end = 0x27B78, .digest = "c639a6b415821ea2b447760821a08a3bd46a8a5adbc93f1adb248ee44176a607", .static = 7, .scenery_digest = "4ad15ab7289b116f156d7d7a6776d4aceec0b5d14c4a2a929ae51e203fcf45f2" },
        21 => .{ .room = .lock, .entities = 16, .start = 0x27DD0, .end = 0x28080, .digest = "2bf1994172b922b9f211e9bda946e6799befcfc2b1abe8586fbac2b62ae92ed5", .static = 1, .scenery_digest = "3d1d342710e389b0868233c773409a1ffa71596c968d2fd46d57aa0dc25e08f5" },
        else => return null,
    } else return null;
    if (entities.len != shape.entities or record.entity_off != shape.end - shape.entities * 24 or shape.end > data.len or
        !std.mem.eql(u8, &identity.sha256Hex(data[shape.start..shape.end]), shape.digest) or
        try readU16(data, section + 0x24) != shape.static) return null;
    const table = (try pointerAt(data, section + 0x28)) orelse return null;
    const length: usize = 5 * (@as(usize, shape.static) + shape.room.templateCount());
    if (table + length > data.len or !std.mem.eql(u8, &identity.sha256Hex(data[table..][0..length]), shape.scenery_digest)) return null;
    return shape.room;
}

fn prisonDoorPair(data: []const u8, section: usize, pc: usize) !?[2]u8 {
    const raw = sourceTail(data, pc);
    if (raw.len < 7 or !std.mem.startsWith(u8, raw, &.{ 0x40, 0xFE }) or raw[5] != 0x0F) return null;
    const show = raw[2];
    const hide = raw[6];
    const count = try readU16(data, section + 0x24);
    if (show == hide or @max(show, hide) >= count) return null;
    const table = (try pointerAt(data, section + 0x28)) orelse return null;
    if (table + 5 * @as(usize, count) > data.len) return null;
    // Both source rows already use the same position, so this is a pair
    // of existing instances rather than a relocation requiring a clone.
    for ([_]u8{ show, hide }) |object_index| {
        const entry = table + 5 * @as(usize, object_index);
        if (!std.mem.eql(u8, data[entry..][0..2], raw[3..5])) return null;
    }
    return .{ show, hide };
}

fn prisonBattle(index: usize) ?struct { selector: u8, directory: usize } {
    return switch (index) {
        1 => .{ .selector = 0, .directory = 0x5B5D4 },
        4 => .{ .selector = 1, .directory = 0x5B5F0 },
        7 => .{ .selector = 3, .directory = 0x5B628 },
        10 => .{ .selector = 4, .directory = 0x5B644 },
        else => null,
    };
}

fn compileVaultLock(allocator: std.mem.Allocator, dialogue: *DialoguePool, room: []const u8, id: []const u8, index: usize, conditions: []const Term, selection: []const field_ast.Selection, static: u16) !Compiled {
    // Existing reference projection: the story byte and plate checks
    // become one sequence command. The clue uses that same sequence.
    const combination = [_]u1{ 0, 1, 1, 0, 1, 0, 0, 1 };
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    if (index == 2) {
        var lines: [3][]const u8 = undefined;
        for (0..2) |i| {
            var names: [4][]const u8 = undefined;
            for (combination[i * 4 ..][0..4], &names) |plate, *name| name.* = if (plate == 0) "Left" else "Right";
            lines[i] = try std.mem.join(allocator, " ", &names);
        }
        lines[2] = "A wrong step resets the lock.";
        try authoredDialogue(allocator, dialogue, room, id, &lines, false, &cmds, &anchors);
    } else {
        try cmds.append(allocator, command(.continue_tick));
        if (index == 15) {
            var stage = command(.scenery_stage);
            stage.set(.scenery_object, @intCast(static + 10));
            try cmds.append(allocator, stage);
        } else {
            var pattern: u8 = 0;
            for (combination, 0..) |plate, i| pattern |= @as(u8, plate) << @as(u3, @intCast(i));
            var sequence = command(.sequence_input);
            sequence.set(.flag, try storyFlagTyped(allocator, 23, 255));
            sequence.set(.parameter, @intCast(pattern));
            sequence.set(.value, @intCast(@intFromBool(index == 10)));
            try cmds.append(allocator, sequence);
        }
        try cmds.append(allocator, try storyFlagEdit(allocator, .set, 22, if (index == 15) 4 else 2));
    }
    try cmds.append(allocator, command(.end_stream));
    return finishChoiceProgram(allocator, id, index, if (index == 2) .interaction else .none, conditions, selection, cmds, &anchors);
}

fn conveyorInit(data: []const u8, entity: region.Entity, count: u16, width: usize, height: usize) bool {
    if (!gateInitializer(entity)) return false;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return guard.len >= 4 and guard[0] == 7 and @popCount(guard[2]) == 1 and guard[3] == 6 and
        raw.len >= 8 and std.mem.startsWith(u8, raw, &.{ 0x30, 0x40, 0xFE }) and raw[3] < count and
        raw[4] < width and raw[5] < height and std.mem.eql(u8, raw[6..8], &.{ 0x31, 0xFD });
}

fn appendedSceneryInit(allocator: std.mem.Allocator, data: []const u8, entity: region.Entity, static: u16, templates: u16, stage_static: bool) !?[]const InitEffect {
    if (!gateInitializer(entity)) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (!std.mem.startsWith(u8, raw, &.{ 0x30, 0x3E }) and
        !(stage_static and std.mem.startsWith(u8, raw, &.{ 0x30, 0x0F }))) return null;
    var result: std.ArrayList(InitEffect) = .empty;
    errdefer result.deinit(allocator);
    var i: usize = 1;
    while (i + 1 < raw.len and result.items.len < 64) : (i += 2) {
        if (std.mem.startsWith(u8, raw[i..], &.{ 0x31, 0xFD })) return try result.toOwnedSlice(allocator);
        if (stage_static and raw[i] == 0x0F and raw[i + 1] < static) {
            try result.append(allocator, .{ .scenery_stage = raw[i + 1] });
            continue;
        }
        if (raw[i] != 0x3E or raw[i + 1] >= templates) break;
        try result.append(allocator, .{ .scenery_append = static + raw[i + 1] });
    }
    result.deinit(allocator);
    return null;
}

fn rocklandScript(data: []const u8, room: []const u8, index: usize, start: usize) bool {
    if (!std.mem.eql(u8, room, "va2_room_0")) return false;
    const span: struct { usize, usize, []const u8 } = switch (index) {
        22 => .{ 0x264B8, 0x265D3, "8c5edc26caebda1fa7d2e8010aed6ef67969ce628a467bfdaf25454db189bb02" },
        23 => .{ 0x266DC, 0x26783, "0b91b7d73e084d79151233b1329337fa3691c3d521a394d10f7a8aa80ecf5319" },
        32 => .{ 0x26600, 0x266DC, "f50e078fe84730f4198ef9bb622665733dcc8eddf54cbdcd155960273c1807ae" },
        35 => .{ 0x267B4, 0x267FB, "035ec0021a738254d605d9d0f4778848abb45351541a42c0a9137b99f7a45d9d" },
        36 => .{ 0x267FC, 0x26849, "8d39f15bc07ca030f0702f98c6567e2f955c03ee3000f5a16fa2cf250ec15c2b" },
        37 => .{ 0x2684C, 0x2689E, "db518872a584ef99a9428ce6ddd10121b22e6bae2ada79912b825fd6170f13dc" },
        else => return false,
    };
    return start == span[0] and data.len >= span[1] and std.mem.eql(u8, &identity.sha256Hex(data[start..span[1]]), span[2]);
}

fn rocklandCupGame(data: []const u8, room: []const u8, entity: region.Entity) bool {
    return std.mem.eql(u8, room, "va2_room_0") and entity.id == 103 and entity.flags == 7 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{
            0x0B, 13,   0x12, 0, 103,  4, 0, 19, 2,  0x0C, 0x46, 0x41, 6, 0x24, 0x0A, 7,
            0x47, 0xFF, 11,   3, 0xFC, 1, 0, 55, 67, 0xFD,
        });
}

fn singleBattleDirectory(data: []const u8, section: usize, selector: u8) !?usize {
    const constructors = try readU32(data, section + 0x1C);
    if (constructors > 255 or selector >= 0xFE) return null;
    const table = (try pointerAt(data, section + 0x20)) orelse return null;
    const directory = (try pointerAt(data, table + 4 * (@as(usize, constructors) + selector))) orelse return null;
    const selector_table = (try pointerAt(data, directory + 8)) orelse return null;
    if (try readU32(data, selector_table) != 1) return null;
    const encounter = (try pointerAt(data, selector_table + 4)) orelse return null;
    const aux = (try pointerAt(data, encounter + 0x14)) orelse return null;
    _ = (try pointerAt(data, aux)) orelse return null;
    return directory;
}

const StagedChest = choreography.StagedChest;

// A standard chest with a separate, bounded staged scene. Check the
// ordinary entry, cast and companion interaction before projecting it.
fn stagedChestSource(data: []const u8, entities: []const region.Entity) ?StagedChest {
    if (entities.len == 9 and entities[1].flags == 0 and entities[1].id == 0 and entities[1].stream_offsets[0] == null and
        entities[8].flags == 3 and entities[8].id == 39 and entities[8].x_half == 21 and entities[8].y_half == 27 and
        std.mem.startsWith(u8, sourceTail(data, entities[1].stream_offsets[1]), &.{ 0x0B, 38, 40, 0x0C, 41, 41, 4, 2, 8, 14, 16, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[3].stream_offsets[2]), &.{ 0x41, 7, 0x41, 0x54, 3, 28, 21, 59, 0xFD }) and
        std.mem.startsWith(u8, sourceTail(data, entities[8].stream_offsets[0]), &.{ 8, 13, 8, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[8].stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[1].stream_offsets[2]), &.{ 0, 0, 10, 10, 10, 1, 4, 0, 0, 2, 1, 0, 0xFD }) and
        boundedAction(data, entities[8], 127, "f7d2bd6461135298a11ded9fae56075c2fc4b490dda849ad56f4a8ee23c94598"))
    {
        for (entities[4..8]) |chest| {
            if (discoveredChest(data, chest) == null) return null;
        }
        return .juppo;
    }
    if (entities.len == 13 and discoveredChest(data, entities[10]) != null and discoveredChest(data, entities[11]) != null and
        entities[2].flags == 0 and entities[2].id == 0 and entities[2].stream_offsets[0] == null and
        entities[9].flags == 3 and entities[9].id == 122 and simpleSavePoint(data, entities[12]) and
        std.mem.startsWith(u8, sourceTail(data, entities[12].stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[2].stream_offsets[1]), &.{ 7, 26, 8, 0x0B, 90, 92, 0x0C, 44, 44, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[9].stream_offsets[0]), &.{ 8, 27, 128, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[9].stream_offsets[1]), &.{ 8, 27, 128, 0x0B, 52, 52, 6 }) and
        boundedAction(data, entities[2], 298, "f06426003d6f8fbdc6f917fb8398eaf88398b546780ac6a1a111940bc3336370") and
        boundedAction(data, entities[9], 14, "32f9848dc9c5397fbed67455a910c7ec0e1ec80990a897943f67c0f574c24dd3"))
    {
        for (entities[3..9]) |actor| {
            if (actor.flags != 3 or actor.id != 122 or actor.x_half != 255 or actor.y_half != 255 or
                !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[0]), &.{6}) or
                !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[1]), &.{ 5, 6 }) or
                !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[2]), &.{0xFD})) return null;
        }
        return .neclord;
    }
    if (entities.len == 9 and discoveredChest(data, entities[7]) != null and
        entities[0].flags == 3 and entities[0].id == 13 and entities[2].flags == 3 and entities[2].id == 5 and
        entities[4].flags == 3 and entities[4].id == 22 and entities[5].flags == 1 and entities[5].id == 22 and
        entities[6].flags == 3 and entities[6].id == 32 and entities[6].x_half == 250 and entities[6].y_half == 250 and
        std.mem.startsWith(u8, sourceTail(data, entities[0].stream_offsets[1]), &.{ 7, 199, 2, 8, 199, 16, 0x0B, 22, 24, 0x0C, 25, 27, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[2].stream_offsets[1]), &.{ 7, 199, 1, 8, 199, 32, 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[4].stream_offsets[1]), &.{ 0x11, 22, 0x14, 0xFF, 2, 0x0D, 200, 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[5].stream_offsets[1]), &.{ 0x11, 22, 0x14, 0xFF, 2, 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[6].stream_offsets[2]), &.{0xFD}) and
        boundedAction(data, entities[0], 21, "6b7a9df7488347be03abbdf85ea5483583860a3452294d75d41395584ec06c40") and
        boundedAction(data, entities[2], 147, "84c1b3ceb603f2c0995c1c518341a4a7bb58f9863cad45e229fda1cee09bf3fb") and
        boundedAction(data, entities[4], 129, "d60feee308fc7bd7d66a24927a31451865e40f22325bf340753f039715d4fb52") and
        boundedAction(data, entities[5], 82, "a1819ad5e70586ca2446a7f4c1f0a85e74e757d0d8d8316116a6648b63b54c78")) return .fire_spear;
    if (entities.len == 10 and discoveredChest(data, entities[9]) != null and
        entities[3].flags == 3 and entities[3].id == 26 and entities[4].flags == 0 and entities[4].id == 0 and entities[4].stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entities[3].stream_offsets[0]), &.{ 8, 2, 1, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[3].stream_offsets[1]), &.{ 8, 2, 1, 0x0C, 30, 30, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[4].stream_offsets[1]), &.{ 8, 2, 1, 0x0B, 20, 20, 0x0C, 20, 20, 6 }) and
        boundedAction(data, entities[3], 26, "8c21931471d0fd22c1a3174fcf526a65d6d4508eaff020c8b6f683840bbfe4d2") and
        boundedAction(data, entities[4], 205, "0965b29e2d46e01b7cd749fbf99110aa32c122beefc22dd003ccceb37cd2b5d3"))
    {
        for (entities[5..9], [_]u16{ 108, 2, 6, 1 }) |actor, id| {
            if (actor.flags != 3 or actor.id != id or actor.x_half != 254 or actor.y_half != 254 or
                !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[0]), &.{6}) or
                !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[1]), &.{ 5, 6 }) or
                !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[2]), &.{0xFD})) return null;
        }
        return .golem;
    }
    if (entities.len != 6 or discoveredChest(data, entities[0]) == null or
        entities[2].flags != 3 or entities[2].id != 35 or entities[4].flags != 3 or entities[4].id != 50 or
        entities[5].flags != 2 or entities[5].id != 0 or entities[5].stream_offsets[0] != null or
        !std.mem.startsWith(u8, sourceTail(data, entities[2].stream_offsets[0]), &.{ 8, 24, 2, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[2].stream_offsets[1]), &.{ 7, 24, 1, 8, 24, 2, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[4].stream_offsets[0]), &.{ 0x11, 50, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[4].stream_offsets[1]), &.{ 0x14, 0xFF, 2, 5, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[4].stream_offsets[2]), &.{ 0x3A, 2, 0xFD }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[5].stream_offsets[1]), &.{ 5, 0x11, 50, 0x14, 0xFF, 2, 6 }) or
        !boundedAction(data, entities[2], 297, "7e7150e05fcc5459264038abe0f5888e232d46d8095d28d0a5c2226f0f49f0b9") or
        !boundedAction(data, entities[5], 43, "982112e92b279ad17bbdd5ac935e9cee06a1b453ab02ca956c7b4460753c9404")) return null;
    return .reserve;
}

// One guarded selector-0 fight alongside a standard chest. Match the whole
// prelude and its actor slots before using the legacy battle projection.
fn terminalChestBattleSource(data: []const u8, entities: []const region.Entity, index: usize) ?usize {
    if (entities.len != 6 or discoveredChest(data, entities[5]) == null) return null;
    const entity = entities[index];
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const gate: [2]u8, const cast: []const region.Entity, const exit_count: usize = switch (index) {
        0 => .{ .{ 0x2E, 0x10 }, entities[0..4], 1 },
        2 => .{ .{ 0x1A, 0x10 }, entities[3..5], 2 },
        else => return null,
    };
    for (cast, 0..) |actor, slot| {
        if (actor.flags != 3 or actor.id != 122 or
            !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[0]), &.{ 8, gate[0], gate[1], 6 })) return null;
        if (index == 0 and slot == 0) continue;
        if (!std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[1]), &.{ 5, 6 }) or
            !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[2]), &.{0xFD})) return null;
    }
    if (index == 0) {
        if (!std.mem.startsWith(u8, guard, &.{ 7, 7, 4, 8, gate[0], gate[1], 6 }) or
            !std.mem.startsWith(u8, raw, &.{
                0x0A, 2, // initial pause
                0x32, 0, 6, 0, 6, 1, 5, 0x32, 1, 6, 0, 6, 1, 5, // first two actors
                0x32, 2, 6, 0, 6, 1, 5, 0x32, 3, 6, 0, 6, 1, 5, // second pair
                0x33, 0x0A, 2, 0x10, 19, 14, 0x11, 0x80, 1, 0x0A, 2, // wait and align Hero
                0x32, 0, 4, 4, 3, 8, 2, 0, 5, // first actor track
                0x32, 1, 4, 4, 0, 2, 3, 8, 5, // second actor track
                0x32, 2, 4, 4, 3, 7, 0, 4, 5, // third actor track
                0x32, 3, 4, 4, 3, 3, 0, 7, 1, 0, 5, // fourth actor track
                0x33, 9, gate[0], gate[1], 0x0A, 5, 0x47, 0, 0xFD, // wait, mark, dispatch, finish
            })) return null;
    } else if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or
        !std.mem.startsWith(u8, guard, &.{ 8, gate[0], gate[1], 0x0B, 32, 38, 0x0C, 44, 44, 6 }) or
        !std.mem.startsWith(u8, raw, &.{ 0x32, 0, 4, 4, 3, 19, 5, 0x32, 1, 4, 4, 3, 19, 5, 0x33, 9, gate[0], gate[1], 0x47, 0, 0xFD })) return null;
    return exit_count;
}

// Two guarded cast rows dispatch the same single-formation battle. The
// reference retains timing, hero alignment, the story write and dispatch,
// but does not emit these actor-only tracks.
fn terminalTrackBattleSource(data: []const u8, entities: []const region.Entity, scenes: []const ?CallbackScene, index: usize) bool {
    const entity = entities[index];
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const class = sourceTail(data, entity.stream_offsets[0]);
    if (entity.flags != 3 or entity.id != 122) return false;
    if (entities.len == 8 and index >= 3 and scenes[2] == .capital_patrol_warning) {
        const slot: u8 = @intCast(index - 3);
        const mask = @as(u8, 4) << @as(u3, @intCast(slot));
        return std.mem.startsWith(u8, class, &.{ 8, 0x1B, mask, 6 }) and
            std.mem.startsWith(u8, guard, &.{ 8, 0x1B, mask, 0x0B }) and
            std.mem.startsWith(u8, raw, &.{
                0x32, slot, 4,    4,    if (slot == 0) 2 else 1, if (slot == 0) 5 else 10, 5,
                0x33, 9,    0x1B, mask, 0x47,                    0,                        0xFD,
            });
    }
    if (entities.len == 3 and index < 2 and entities[0].stream_offsets[2] == entities[1].stream_offsets[2] and
        std.mem.startsWith(u8, guard, &.{ 7, 7, 4, 8, 0x2E, 8, 6 }) and
        std.mem.startsWith(u8, class, &.{ 8, 0x2E, 8, 6 }))
    {
        return std.mem.startsWith(u8, raw, &.{
            0x11, 0, 1, 0x11, 1, 1, 0x0A, 2, 0x10, 31, 15, 0x11, 0x80, 3, 0x0A, 2, // facing and hero alignment
            0x32, 0, 4, 4, 1, 10, 2, 1, 1, 0, 5, // first actor track
            0x32, 1, 4, 4, 1, 5, 0, 3, 1, 0, 5, // second actor track
            0x33, 9, 0x2E, 8, 0x0A, 5, 0x47, 0, 0xFD, // wait, mark, dispatch, finish
        });
    }
    if (entities.len != 6 or (index != 2 and index != 3) or
        !std.mem.startsWith(u8, class, &.{ 8, 0x1A, 0x20, 6 })) return false;
    const target: u8 = if (index == 2) 0 else 2;
    const mask: u8 = if (index == 2) 0x20 else 0x40;
    const y: u8 = if (index == 2) 43 else 25;
    for (entities[2 + target ..][0..2]) |actor| {
        if (actor.flags != 3 or actor.id != 122 or
            !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[0]), &.{ 8, 0x1A, mask, 6 })) return false;
    }
    return std.mem.startsWith(u8, guard, &.{ 8, 0x1A, mask, 0x0B, 26, 44, 0x0C, y, y, 6 }) and
        std.mem.startsWith(u8, raw, &.{
            0x32, target, 4, 4, 1, 14, 2, 0, 5, // first actor track
            0x32, target + 1, 4, 4, 3, 14, 2, 0, 5, // second actor track
            0x33, 9, 0x1A, mask, 0x47, 0, 0xFD, // wait, mark, dispatch, finish
        });
}

// Mt. Seifu's existing field packet projects cast blocking and tracks out of
// these six streams. Bind those omissions to the full reviewed stream and
// predicate, not to an opcode allowlist for the entire room.
const SeifuSequence = enum { entrance, summit_return, ant_first, ant_second, ant_reply, bandits, bosses, bandit_reply };

fn seifuEntrancePrep(data: []const u8, main_body: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity) or !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{6})) return false;
    const action = sourceTail(data, entity.stream_offsets[2]);
    if (std.mem.startsWith(u8, action, &.{ 0x41, 0x30, 0xFD })) return reviewedWarpRequest(main_body, 0x30);
    if (!std.mem.startsWith(u8, action, &.{ 0x42, 0x11, 0xFD })) return false;
    return callbackWords(main_body, 0x80171718 + 4 * 0x42 - items.main_base, &.{0x801398F8}) and
        callbackWords(main_body, 0x800C1B04 - items.main_base, &.{0x80141AF8}) and
        callbackWords(main_body, 0x80141AF8 - items.main_base, &.{ 0x3C038018, 0x8C63DB24, 0, 0x906201B6, 0, 0x34420002, 0x08050713, 0xA06201B6 });
}

fn seifuSequence(data: []const u8, entity: region.Entity, room: u8) ?SeifuSequence {
    if (room == 0) {
        if (entity.flags != 3 or entity.id != 114 or entity.x_half != 254 or entity.y_half != 254) return null;
        const action = sourceTail(data, entity.stream_offsets[2]);
        const guard = sourceTail(data, entity.stream_offsets[1]);
        if (entity.stream_offsets[2] == 0x24918 and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 6, 0xFF, 1, 0 }) and
            std.mem.startsWith(u8, guard, &.{ 0x0B, 28, 28, 0x0C, 36, 40, 7, 3, 0x20, 8, 3, 0x40, 6 }) and
            action.len >= 170 and std.mem.eql(u8, &identity.sha256Hex(action[0..170]), "f76493cbae90529229b16b40ff4993313c65781c6835e43f4fc425bca34fbac3"))
            return .entrance;
        if (entity.stream_offsets[2] == 0x249C4 and entity.stream_offsets[0] == null and
            std.mem.startsWith(u8, guard, &.{ 7, 4, 1, 8, 24, 0x80, 6 }) and
            action.len >= 68 and std.mem.eql(u8, &identity.sha256Hex(action[0..68]), "1ebbc77e518974a7758f6c6f6f74b64c329bd75eb0dbb7fe7589268ae0a59c1a"))
            return .summit_return;
        return null;
    }
    if (entity.flags != 0 or entity.id != 0 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    const pc = entity.stream_offsets[2] orelse return null;
    const shape: struct { phase: SeifuSequence, guard: [13]u8, len: usize, digest: []const u8 } = switch (room) {
        9 => switch (pc) {
            0x24F80 => .{ .phase = .ant_first, .guard = .{ 7, 3, 0x20, 0x0B, 42, 43, 0x0C, 22, 22, 8, 3, 0x80, 6 }, .len = 12, .digest = "28e5b32ea31dd82010c775ecb350e092444a392b1d819ba3acb64ac30174d02b" },
            0x24F8C => .{ .phase = .ant_second, .guard = .{ 7, 3, 0x20, 0x0B, 31, 31, 0x0C, 20, 20, 8, 3, 0x80, 6 }, .len = 281, .digest = "28ae25887059a0dd8a77078b0ca95609310dd0479beb2402190665e30b9bda2c" },
            0x250D8 => .{ .phase = .ant_reply, .guard = .{ 7, 3, 0x20, 0x0B, 31, 31, 0x0C, 23, 23, 8, 3, 0x80, 6 }, .len = 105, .digest = "7d1f21d0063088cb98bb2288d8ff46b69c6acb909b281e0c5f95269685e7b532" },
            else => return null,
        },
        13 => switch (pc) {
            0x25400 => .{ .phase = .bandits, .guard = .{ 7, 3, 0x20, 0x0B, 25, 25, 0x0C, 40, 40, 8, 4, 1, 6 }, .len = 386, .digest = "b7a2f268a2cf8bab55d529735a3ced7ba6b1e62354af74936aa97734bc6a7de4" },
            0x255B0 => .{ .phase = .bosses, .guard = .{ 7, 3, 0x20, 0x0B, 27, 27, 0x0C, 29, 29, 8, 4, 1, 6 }, .len = 51, .digest = "21a6a814ed73da4351b1c6e510ca167fb50190a86a4ecd9cf80763c584b01978" },
            0x25620 => .{ .phase = .bandit_reply, .guard = .{ 7, 3, 0x20, 0x0B, 27, 27, 0x0C, 27, 27, 8, 4, 1, 6 }, .len = 192, .digest = "7f364aa3e466b2c228f7540a992a9c591bde16abdc56938b289802172fbf5a89" },
            else => return null,
        },
        else => return null,
    };
    if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &shape.guard) or pc + shape.len > data.len or
        !std.mem.eql(u8, &identity.sha256Hex(data[pc..][0..shape.len]), shape.digest)) return null;
    return shape.phase;
}

const SeifuBattle = struct {
    selector: u8,
    directory: usize,
    id: []const u8,
    x: u8,
    y: u8,
};

fn seifuBattle(phase: SeifuSequence) ?SeifuBattle {
    return switch (phase) {
        .ant_first => .{ .selector = 0, .directory = 0x5BDF8, .id = "va7_r9_b0", .x = 40, .y = 22 },
        .ant_second => .{ .selector = 1, .directory = 0x5BE14, .id = "va7_r9_b1", .x = 31, .y = 23 },
        .bandits => .{ .selector = 0, .directory = 0x5BE4C, .id = "va7_r13_b0", .x = 27, .y = 29 },
        .bosses => .{ .selector = 1, .directory = 0x5BE30, .id = "va7_r13_b1", .x = 27, .y = 27 },
        .entrance, .summit_return, .ant_reply, .bandit_reply => null,
    };
}

fn kirovBattleDirectory(data: []const u8, section: usize) !?usize {
    const directory = (try singleBattleDirectory(data, section, 0)) orelse return null;
    const selected = (try pointerAt(data, directory + 8)) orelse return null;
    const formation = (try pointerAt(data, selected + 4)) orelse return null;
    const auxiliary = (try pointerAt(data, formation + 0x14)) orelse return null;
    if (!callbackWords(data, auxiliary + 4, &.{ 0x80012F28, 0, 0, 0x80012EE0 }) or
        !callbackWords(data, 0x2F48, &.{ 0x9443009E, 0x94440064, 0x34638000, 0xA4440066, 0xA443009E }) or
        !callbackWords(data, 0x2F04, &.{0x94620004}) or !callbackWords(data, 0x2F0C, &.{0xA4620006}) or
        !callbackWords(data, 0x2F1C, &.{0xAC800038})) return null;
    return directory;
}

const FlaggedScene = choreography.FlaggedScene;

// These records are recognized by both their guards and action streams.
// An entity flag alone does not establish its role, actor binding or effects.
fn flaggedScene(data: []const u8, entity: region.Entity) ?FlaggedScene {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    if (entity.flags == 0x0203 and entity.stream_offsets[0] != null) {
        if (entity.id == 200 and std.mem.startsWith(u8, guard, &.{ 8, 35, 8, 0x0B, 40, 42, 0x0C, 26, 26, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 7, 0, 1, 41, 7, 0, 2, 11, 0x10, 41, 15, 9, 35, 8, 0x47, 0, 0xFD })) return .scripted_battle;
        if (entity.id == 201 and std.mem.startsWith(u8, guard, &.{ 0x0C, 0, 31, 8, 35, 32, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x10, 31, 31, 0x11, 0x80, 0, 9, 35, 32, 0x47, 0, 0xFD })) return .scripted_battle;
        if (entity.id == 188 and std.mem.startsWith(u8, guard, &.{ 7, 209, 1, 8, 209, 128, 0x0B, 35, 41, 0x0C, 10, 22, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 9, 209, 128, 0x10, 39, 16, 0x11, 0x80, 3, 0x0B, 0x80, 0x12, 0, 17, 0x1C, 0, 0, 30, 2, 0x0C, 0x46, 0x41, 6, 0x47, 0, 0xFD })) return .chest_with_battle;
        if (entity.id == 184 and std.mem.startsWith(u8, guard, &.{ 7, 0xD6, 2, 8, 0xD6, 0x80, 0x0B, 16, 22, 0x0C, 34, 36, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 9, 0xD6, 0x80, 0x10, 19, 34, 0x11, 0x80, 2, 0x0B, 0x80, 0x12, 0, 35, 0x1C, 0, 0, 49, 2, 0x0C, 0x46, 0x41, 6, 0x47, 0, 0xFD })) return .chest_with_battle;
        if (entity.id == 199 and std.mem.startsWith(u8, guard, &.{ 5, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x0B, 0, 4, 0, 0, 2, 0x0C, 0xFD })) return .moravia_chest;
    }
    if (entity.flags == 0x20 and entity.id == 0 and chestGuard(data, entity) != null and
        std.mem.startsWith(u8, raw, &.{ 0x41, 0x96, 0x0A, 3, 0, 0, 5, 10, 19, 2, 0x1C, 0, 0, 3, 2, 1, 0, 0x50, 0, 0x56, 9, 16, 32, 0xFD })) return .vault_reward;
    if (entity.flags == 3 and entity.id == 106 and std.mem.startsWith(u8, guard, &.{ 0x11, 106, 0x14, 0xFF, 4, 7, 37, 16, 5, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 0x10, 25, 14, 0x11, 0x80, 1, 0x11, 0, 3, 0x0B, 0, 0x12, 0, 106 })) return .moravia_recruit;
    return null;
}

fn flagBattleSource(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog_reader.CatalogEntry, data: []const u8, section: usize, file: []const u8, selector: u8) !?usize {
    if (!std.mem.endsWith(u8, file, "/VC6.BIN")) return singleBattleDirectory(data, section, selector);
    // Neclord's Castle directory offsets address the logical concatenation
    // of the room overlay and its battle companion.
    const companion = for (entries) |entry| {
        if (!entry.dir and std.mem.eql(u8, entry.path, "DATA/06_AREA.C/VC61.BIN")) break entry;
    } else return null;
    const tail = try image.extract(io, allocator, companion.lba, companion.size);
    defer allocator.free(tail);
    const combined = try std.mem.concat(allocator, u8, &.{ data, tail });
    defer allocator.free(combined);
    return singleBattleDirectory(combined, section, selector);
}

fn castleGateResetRequest(raw: []const u8, main_body: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x41, 0x20, 0x29, 0x2D, 8, 0xFD }) and
        (catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x20) catch return false) == 0x0203;
}

fn castleGateResetRoom(data: []const u8, main_body: []const u8, room: []const u8, entities: []const region.Entity) bool {
    if (!std.mem.eql(u8, room, "vb5b1_room_1") or entities.len != 9) return false;
    const reset = entities[7];
    const war = entities[8];
    return reset.id == 100 and reset.flags == 3 and reset.x_half == 29 and reset.y_half == 23 and
        std.mem.startsWith(u8, sourceTail(data, reset.stream_offsets[0]), &.{ 0x10, 100, 6, 0xFF }) and
        std.mem.startsWith(u8, sourceTail(data, reset.stream_offsets[1]), &.{ 7, 45, 8, 6 }) and
        castleGateResetRequest(sourceTail(data, reset.stream_offsets[2]), main_body) and
        war.id == reset.id and war.flags == 1 and war.x_half == 0 and war.y_half == 0 and war.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, war.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, war.stream_offsets[2]), &.{
            0x0B, 5, 0x12, 0,    100,  0x1C, 0,    3,    0x5E, 2,    0x0C, 0x17, 0x80, 0x12, 1, 8,    0x1C, 1,  1,    7,    5,
            0,    2, 1,    0x18, 0x46, 0x2F, 0x82, 0xFC, 0x46, 0x24, 0x41, 6,    9,    45,   8, 0x47, 0xFF, 14, 0xFD, 0xFC, 0xFD,
        });
}

fn castleRoomMaskSetter(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    return entity.flags == 8 and entity.id == 0 and entity.stream_offsets[0] == null and
        raw.len >= 4 and raw[0] == 0x16 and raw[1] == 0 and (raw[2] == 1 or raw[2] == 2) and raw[3] == 0xFD and
        std.mem.startsWith(u8, guard, &.{ 0x0A, 0, raw[2], 0x0B }) and
        guard.len >= 11 and std.mem.eql(u8, guard[6..11], &.{ 0x0C, 32, 32, 4, 0 }) and guard.len >= 12 and guard[11] == 6;
}

// Match the constructor and event together; high flag bits are not a
// general license to treat a record as an ordinary NPC or prop.
fn reviewedFlaggedInteraction(data: []const u8, entity: region.Entity) bool {
    const class = sourceTail(data, entity.stream_offsets[0]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const action = sourceTail(data, entity.stream_offsets[2]);
    return switch (entity.flags) {
        0x0403 => entity.id == 255 and (std.mem.startsWith(u8, class, &.{ 6, 0xFF, 0, 0 }) or
            std.mem.startsWith(u8, class, &.{ 7, 1, 0x40, 8, 2, 0x40, 6, 0xFF })) and
            std.mem.startsWith(u8, guard, &.{ 5, 6 }) and
            (std.mem.startsWith(u8, action, &.{ 0x41, 0x98, 0x0A, 10, 0x11, 0, 2, 0xFD }) or
                std.mem.startsWith(u8, action, &.{ 0x41, 0x98, 0x0A, 10, 0x11, 5, 2, 0xFD })),
        0x0203 => entity.id == 190 and std.mem.startsWith(u8, class, &.{ 0x11, 90, 6, 0xFE }) and
            std.mem.startsWith(u8, guard, &.{ 0x11, 90, 0x14, 0xFF, 3, 7, 0xA2, 2 }) and
            std.mem.startsWith(u8, action, &.{ 0x10, 84, 15, 0x11, 0x80, 1, 0x4D, 3, 2, 1, 0x4D, 2, 2 }),
        0x0601 => entity.id == 181 and std.mem.startsWith(u8, class, &.{ 0x11, 54, 6, 0xFA }) and
            std.mem.startsWith(u8, guard, &.{ 0x11, 54, 0x14, 0xFF, 3, 0x17, 0x9C, 5, 6 }) and
            std.mem.startsWith(u8, action, &.{ 0x10, 39, 37, 0x11, 0x80, 1, 0x4D, 3, 11, 1, 0x4D, 2, 11 }),
        0x0802 => entity.id == 0 and ((std.mem.startsWith(u8, class, &.{ 8, 0xBB, 4, 6 }) and
            std.mem.startsWith(u8, guard, &.{ 8, 0xBB, 4, 5, 6 }) and
            std.mem.startsWith(u8, action, &.{ 9, 0xBB, 4, 0x29, 0xCD, 0x40, 0x49, 0x6C, 0x49, 0xFE })) or
            (std.mem.startsWith(u8, class, &.{ 8, 0xBB, 0x10, 6 }) and
                std.mem.startsWith(u8, guard, &.{ 8, 0xBB, 0x10, 5, 6 }) and fortressChest(action)) or
            (std.mem.startsWith(u8, class, &.{ 0x11, 54, 6, 0xFF }) and
                std.mem.startsWith(u8, action, &.{ 0x10, 39, 37, 0x11, 0x80, 1, 0x4D, 3, 11, 1, 0x4D, 2, 11 })) or
            (std.mem.startsWith(u8, class, &.{ 0x11, 90, 6, 0xFF }) and
                std.mem.startsWith(u8, guard, &.{ 8, 0xE6, 2, 5, 6 }) and
                std.mem.startsWith(u8, action, &.{0xFD}))),
        else => false,
    };
}

fn kalekkaSeedProxy(data: []const u8, entity: region.Entity) bool {
    if (entity.id == 0) return entity.flags == 0x0802 and reviewedFlaggedInteraction(data, entity) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 8, 0xE6, 2, 5, 6 });
    if (entity.id != 190 or entity.flags != 1 or entity.stream_offsets[0] != null) return false;
    const action = sourceTail(data, entity.stream_offsets[2]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const seed_start = &.{ 0x10, 84, 15, 0x11, 0x80, 1, 0x4D, 3, 2, 1, 0x4D, 2, 2 };
    return (std.mem.startsWith(u8, guard, &.{ 0x11, 90, 0x14, 0xFF, 3, 5, 6 }) and
        std.mem.startsWith(u8, action, &.{ 9, 0xA2, 2 }) and std.mem.startsWith(u8, action[3..], seed_start)) or
        (std.mem.startsWith(u8, guard, &.{ 0x11, 90, 5, 6 }) and std.mem.startsWith(u8, action, seed_start));
}

fn islandFlightExit(data: []const u8, instruction: region.FieldInstruction) bool {
    const pc = instruction.row.pc;
    return instruction.row.op == 3 and std.mem.eql(u8, instruction.row.operands, &.{ 0xFC, 9, 0, 132, 22 }) and
        pc >= 5 and std.mem.eql(u8, data[pc - 5 .. pc], &.{ 0x41, 7, 0x47, 0xFF, 9 });
}

fn palaceDoorReturn(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 110 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0, 0x10, 8, 0, 0x20, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 6, 2, 0x80, 2, 0x16, 0, 2, 0x16, 7, 0, 0, 0, 3, 0xFC, 0, 0, 101, 7, 0xFD });
}

fn endingBattleHandoff(data: []const u8, instruction: region.FieldInstruction) bool {
    const pc = instruction.row.pc;
    return instruction.row.op == 3 and pc >= 5 and std.mem.eql(u8, data[pc - 5 .. pc], &.{ 0x41, 0x1D, 0x24, 0x0A, 0x5A }) and
        std.mem.startsWith(u8, data[pc..], &.{ 3, 0xFC, 9, 0, 0, 0, 0xFD, 0xFD });
}

fn valeriaReturn(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x10, 23, 34, 7, 0, 1, 23, 7, 0, 2, 17, 0x32, 0, 2, 12, 5, 0x33 });
}

fn fortressDeparture(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x45, 30, 0x45, 21, 0x45, 27, 0x41, 0x32, 0x0B, 0, 0x12, 0, 16 });
}

fn dragonTakeoff(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x42, 13, 0x4E, 1, 3, 0xFE, 14, 60, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x42, 13, 0x4E, 0, 3, 0xFE, 67, 43, 0xFD });
}

test "dragon takeoff requires the matching mode, auto-route and full retained exit" {
    var source = [_]u8{ 0x42, 13, 0x4E, 1, 3, 0xFE, 14, 60, 0xFD };
    try std.testing.expect(dragonTakeoff(&source));
    try std.testing.expect(!dragonTakeoff(source[0 .. source.len - 1]));
    source[3] = 0;
    try std.testing.expect(!dragonTakeoff(&source));
}

fn seekValleyLanding(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xD1, 0x10, 0x1B, 0, 0x32, 0x80, 4, 2, 0, 4, 5, 0x33 }) or
        std.mem.startsWith(u8, raw, &.{ 9, 0xD1, 1, 9, 0xD1, 0x10, 0x1B, 0, 0x32, 0x80, 4, 2, 0, 4, 5, 0x33 });
}

fn dragonCastleReturn(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xDC, 0x40, 0x10, 28, 42, 0x11, 0x80, 3, 0x11, 4, 1, 0x0B, 4, 0x12, 0, 29 });
}

fn dragonDenSourceOnlyInit(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0, 1, 25, 7, 0, 2, 25, 7, 0x80, 1, 25, 7, 0x80, 2, 22, 0x26, 6, 29, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0, 1, 25, 7, 0, 2, 48, 0x31, 0xFD });
}

fn toranDeparturePhase(raw: []const u8) ?enum { fight, reply, depart } {
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 40, 47, 0x10, 25, 47, 0x10, 25, 42, 0x11, 0x80, 0, 0x3B, 5, 8, 2, 1, 35, 3, 0x36 })) return .fight;
    if (std.mem.startsWith(u8, raw, &.{ 9, 12, 0x80, 0x0B, 0x43, 0x12, 0, 3, 0x1C, 0, 0, 7, 2, 0x0C, 0x0A, 5, 0x11, 0x40, 1 })) return .reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x0A, 5, 0x11, 0x40, 1, 0x0B, 0x40, 0x12, 0, 2, 0x1C, 0, 0, 15 })) return .depart;
    return null;
}

fn toranDeckReturn(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 0x0603 and entity.id == 255 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 3, 0xFF, 0xFD, 0, 0x10, 40, 47 });
}

fn ruinedDockTrap(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 0 and entity.id == 0 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0B, 16, 16, 0x0C, 21, 21, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 3, 1, 24, 76, 0xFD });
}

fn ruinedDockArrival(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 12, 32, 0x10, 17, 27, 0x3B, 5, 8, 2, 1, 35, 3, 0x36, 0x33 });
}

fn toranMusterRoom(room: []const u8) bool {
    return std.mem.eql(u8, room, "vb5bg_room_2") or std.mem.eql(u8, room, "vb5cg_room_2");
}

fn toranMusterSourceOnlyInit(room: []const u8, index: usize) bool {
    // Room admission pins the exact guard and action for these records.
    const parking: usize = if (std.mem.eql(u8, room, "vb5cg_room_2")) 10 else 14;
    return index == parking or index == 16 or index == 17 or index == 19;
}

fn castleDockKirkis(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 4 and entity.x_half == 255 and entity.y_half == 255 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 15, 2, 8, 15, 4, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        castleDockRescue(sourceTail(data, entity.stream_offsets[2]));
}

fn castleDockScene(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 230, 2, 0, 0, 2, 10, 23, 3, 0x1C, 0, 2, 0 });
}

fn castleDockRescue(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x41, 0x50, 0x10, 17, 36, 0x11, 0x80, 2, 0x0B, 0xFF, 0x12, 0, 4, 0x1C }) or
        std.mem.startsWith(u8, raw, &.{ 0x10, 17, 38, 0x11, 0x80, 2, 0x0A, 5, 0x0B, 0xFF, 0x12, 0, 4, 0x1C });
}

fn sceneDelayRequest(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x41, 0x98, 0x0A, 10, 0x11, 0, 2, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x41, 0x98, 0x0A, 10, 0x11, 5, 2, 0xFD });
}

fn palaceSourceOnlyInit(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x30, 0x41, 0x10, 7, 0x80, 1, 138, 7, 0x80, 2, 254, 0x3A, 4, 0x3A, 5, 7, 5, 5, 0x26, 119, 9, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x30, 0x41, 0x10, 0x31, 0xFD });
}

fn palaceFlightScene(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x10, 128, 26, 0x11, 128, 1, 0x11, 4, 3 }) or
        std.mem.startsWith(u8, raw, &.{ 0x17, 4, 0x12, 1, 19, 0x1C, 1, 2, 0x4C, 2, 0x18, 0x46 }) or
        std.mem.startsWith(u8, raw, &.{ 0x10, 39, 23, 7, 7, 1, 39, 7, 7, 2, 23 }) or
        std.mem.startsWith(u8, raw, &.{ 7, 0x80, 1, 138, 7, 0x80, 2, 2, 7, 5, 1, 138 }) or
        std.mem.startsWith(u8, raw, &.{ 6, 2, 128, 2, 77, 6, 2, 77, 0x41, 6, 7, 6, 0, 0, 3, 10, 23, 7, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x24, 0x41, 0xAE, 0x0A, 10, 0x41, 0x11, 3, 1, 35, 103, 0xFD });
}

fn kakuStagehand(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 0x0504 and entity.id == 180 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 8, 43, 32, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 37, 128, 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x0B, 0x80, 4, 0, 12, 2, 0x0C, 0, 0, 10, 10, 13 });
}

fn ruinedCapitalCouncil(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x10, 7, 16, 0x10, 29, 19, 7, 9, 1, 29, 7, 9, 2, 19, 0x4D, 3, 9, 0 });
}

fn ruinedCapitalBattle(entity: region.Entity, raw: []const u8) bool {
    return entity.flags == 3 and entity.id == 122 and (std.mem.startsWith(u8, raw, &.{ 0x32, 0, 4, 4, 3, 27, 2, 0, 5, 0x33, 9, 26, 0x80, 0x47, 0, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x32, 1, 4, 4, 1, 19, 2, 0, 5, 0x33, 9, 27, 1, 0x47, 0, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x32, 2, 4, 4, 3, 27, 2, 0, 5, 0x32, 3, 4, 4, 3, 27, 2, 0, 5, 0x33, 9, 27, 2, 0x47, 0, 0xFD }));
}

fn kakuBoarding(raw: []const u8) bool {
    const track = [_]u8{ 2, 5, 1, 0, 5 };
    return std.mem.startsWith(u8, raw, &.{ 0x0B, 3, 0x12, 0, 32, 0x1C, 0, 0, 38, 2, 0x0C, 0x46 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 128)], &([_]u8{ 0x32, 3 } ++ track ++ [_]u8{ 0x32, 4 } ++ track ++ [_]u8{ 0x32, 0x80 } ++ track ++
            [_]u8{ 0x33, 0x0A, 5, 0x42, 12, 0x42, 20, 0x4E, 4, 3, 0xFB, 9, 119, 75, 0xFD })) != null;
}

fn appendKakuBoardingTrack(allocator: std.mem.Allocator, tracks: *EventTracks, cmds: *CommandList, room: []const u8, program_id: []const u8, args: []const u8) !void {
    if (args.len != 6 or !std.mem.eql(u8, args[1..], &.{ 2, 5, 1, 0, 5 })) return error.UnsupportedScript;
    const actor = switch (args[0]) {
        3 => try std.fmt.allocPrint(allocator, "{s}_actor_21_032", .{room}),
        4 => try std.fmt.allocPrint(allocator, "{s}_actor_22_038", .{room}),
        128 => "hero",
        else => return error.UnsupportedScript,
    };
    const id = try std.fmt.allocPrint(allocator, "{s}_boarding_{d}", .{ program_id, args[0] });
    try tracks.append(allocator, .{ .id = id, .actor = actor, .commands = &.{
        .{ .kind = .move, .direction = .down, .cells = 5 },
        .{ .kind = .move, .direction = .right, .cells = 0 },
        .{ .kind = .finish },
    } });
    var queue = command(.queue_track);
    queue.set(.track, id);
    try cmds.append(allocator, queue);
}

fn gregminsterReturnPhase(raw: []const u8) ?enum { fight, depart } {
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x19, 0x10, 23, 16, 0x3B, 3, 8, 35, 17, 0x36, 0x33, 0x0A, 15 })) return .fight;
    if (std.mem.startsWith(u8, raw, &.{ 0x3B, 3, 8, 35, 17, 0x36, 0x33, 0x0A, 10, 0x0B, 0, 0x12, 0, 117 })) return .depart;
    return null;
}

fn harborCounterAlign(data: []const u8, instruction: region.FieldInstruction) bool {
    const pc = instruction.row.pc;
    return terminalSelfAlign(data, instruction, false) and
        std.mem.eql(u8, instruction.row.operands, &.{ 0, 39, 37 }) and pc >= 6 and
        std.mem.eql(u8, data[pc - 6 .. pc], &.{ 0x45, 54, 0x4B, 2, 54, 4 });
}

fn islandArrival(data: []const u8, entity: region.Entity) bool {
    return gateInitializer(entity) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 2, 4, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x30, 7, 0x80, 1, 23, 7, 0x80, 2, 0xFE, 0x26, 0, 0, 0x31, 0xFD });
}

fn islandSourceOnlyInitializer(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const action = sourceTail(data, entity.stream_offsets[2]);
    return std.mem.startsWith(u8, action, &.{ 0x30, 0x3A, 0, 0x3A, 1, 0x26, 1, 4, 0x31, 0xFD }) or
        std.mem.startsWith(u8, action, &.{ 0x41, 0x60, 0xFD });
}

fn harborSailingChoice(data: []const u8, entity: region.Entity) ?[2]u8 {
    // The reference uses a dedicated projection: the FB label search can
    // otherwise land inside the FC/FB-family warp's operand bytes.
    const action = sourceTail(data, entity.stream_offsets[2]);
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0B, 26, 28, 0x0C, 67, 72, 4, 1, 6 }) or
        !std.mem.startsWith(u8, action, &.{ 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 1, 3, 0x1C, 1, 1, 4, 5, 0, 2, 1, 0x18, 0x2F, 0x82, 0xFB, 0x42, 0x0C, 3, 0xFB, 9, 47, 13, 0xFB, 0xFD })) return null;
    return action[26..28].*;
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

fn compileHarborSailingChoice(allocator: std.mem.Allocator, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, landing: [2]u8, texts: *TextList) !Compiled {
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    var options: TokenList = .empty;
    try options.appendSlice(allocator, try speakerTokens(allocator, "Set sail"));
    try options.append(allocator, .{ .kind = .newline });
    try options.appendSlice(allocator, try speakerTokens(allocator, "Stay ashore"));
    const id = program_id;
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, texts, room, try options.toOwnedSlice(allocator)), null, 2);
    var branch = command(.branch_choice);
    var jump = command(.jump);
    branch.set(.target, @intCast(cmds.items.len + 2));
    jump.set(.target, @intCast(cmds.items.len + 3));
    try cmds.append(allocator, branch);
    try cmds.append(allocator, jump);
    try cmds.append(allocator, command(.end_stream));
    var mode = command(.world_mode);
    mode.set(.code, 12);
    try cmds.append(allocator, mode);
    try cmds.append(allocator, worldTransition("world_j", landing[0], landing[1]));
    return finishChoiceProgram(allocator, id, index, .none, conditions, selection, cmds, &anchors);
}

fn appendManorPlacement(allocator: std.mem.Allocator, cmds: *CommandList, room: []const u8, entities: []const region.Entity, slot: u8, x: u8, y: u8) !void {
    const index = initializerActor(entities, slot) orelse return error.UnsupportedScript;
    var place = command(.place_actor);
    place.set(.actor, try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ room, index, entities[index].id }));
    place.set(.x, @intCast(@as(i64, x) * 8));
    place.set(.y, @intCast(@as(i64, y) * 8));
    try cmds.append(allocator, place);
}

fn graphFadeReserve(graph: region.FieldGraph, i: usize, party_ids: []const ?[]const u8) bool {
    const rows = graph.instructions;
    if (i + 4 >= rows.len or reserveRecruit(graph, i, party_ids) == null) return false;
    for (rows[i .. i + 4], rows[i + 1 .. i + 5]) |a, b| if (a.end != b.row.pc) return false;
    return rows[i + 1].row.op == 0x24 and rows[i + 2].row.op == 0x3A and rows[i + 2].row.operands[0] < 0x40 and
        rows[i + 3].row.op == 0x25 and rows[i + 4].row.op == 0x2E;
}

/// Compatibility projection for the late, party-gated recruit. Opcode
/// 4B/00 alone is not evidence for a reserve load: ordinary joins use it
/// too. Require the visibility predicate, four distinct prerequisites
/// and the full recruit/actor cleanup tail.
fn graphReserveGrowth(data: []const u8, entity: region.Entity, graph: region.FieldGraph) ?usize {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const cls = sourceTail(data, entity.stream_offsets[0]);
    if (entity.flags & 1 == 0 or entity.id == 0 or entity.id >= 108 or
        cls.len < 3 or cls[0] != 0x11 or cls[1] != entity.id or cls[2] != 6 or
        guard.len < 13 or !std.mem.startsWith(u8, guard, &.{ 0x14, 0xFF, 4 }) or
        !std.mem.eql(u8, guard[11..13], &.{ 5, 6 })) return null;
    var members: [256]bool = @splat(false);
    var p: usize = 3;
    while (p < 11) : (p += 2) {
        if (guard[p] != 0x0E or guard[p + 1] == 0 or guard[p + 1] == entity.id or members[guard[p + 1]]) return null;
        members[guard[p + 1]] = true;
    }
    const rows = graph.instructions;
    for (rows, 0..) |instruction, i| {
        const args = instruction.row.operands;
        if (instruction.row.op != 0x4B or args.len != 3 or args[0] != 0 or args[1] != entity.id or args[2] == 0 or
            i == 0 or i + 4 >= rows.len) continue;
        const toggle = rows[i - 1];
        const track = rows[i + 1];
        const wait = rows[i + 2];
        const release = rows[i + 3];
        if (toggle.end != instruction.row.pc or toggle.row.op != 0x45 or !std.mem.eql(u8, toggle.row.operands, args[1..2]) or
            instruction.end != track.row.pc or track.row.op != 0x32 or !choreography.reviewedMotion(track.row, .{}) or
            track.end != wait.row.pc or wait.row.op != 0x33 or wait.end != release.row.pc or release.row.op != 0x3A or
            !std.mem.eql(u8, release.row.operands, track.row.operands[0..1]) or
            release.end != rows[i + 4].row.pc or rows[i + 4].row.op != 0xFD) continue;
        return instruction.row.pc;
    }
    return null;
}

fn graphPointExit(data: []const u8, entity: region.Entity) ?[]const u8 {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or raw.len < 10 or
        !std.mem.startsWith(u8, raw, &.{ 0x42, 0x11, 3, 0xFA }) or raw[9] != 0xFD or
        guard.len < 7 or guard[0] != 0x0B or guard[3] != 0x0C or guard[6] != 6) return null;
    return raw[3..9];
}

fn graphPointExitInitializer(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    return entity.flags == 0x10 and entity.id == 0 and entity.stream_offsets[0] == null and
        entity.x_half == 0 and entity.y_half == 0 and std.mem.startsWith(u8, raw, &.{ 0x30, 0x42, 0x12, 0x31, 0xFD }) and
        guard.len >= 4 and guard[0] == 7 and guard[2] != 0 and guard[3] == 6;
}

/// A complete linear talk stream, optionally followed by one built-in service.
/// Qualify box framing here rather than letting the graph lowerer's legacy
/// projection silently discard arbitrary box or actor instructions.
fn simpleInteraction(graph: region.FieldGraph) ?SimpleInteraction {
    const rows = graph.instructions;
    var i: usize = 0;
    while (i < rows.len and (rows[i].row.op == 0x0B or rows[i].row.op == 0x17)) {
        i += 1;
        if (i < rows.len and rows[i].row.op == 0x12) i += 1;
        if (i + 3 >= rows.len or (rows[i].row.op != 0x04 and rows[i].row.op != 0x1C) or
            rows[i + 1].row.op != 2 or (rows[i + 2].row.op != 0x0C and rows[i + 2].row.op != 0x18)) return null;
        i += 3;
    }
    if (i == 0 and rows.len == 4 and rows[0].row.op == 0x11 and
        std.mem.eql(u8, rows[0].row.operands, &.{ 0, 2 }) and rows[1].row.op == 0x0A and
        rows[1].row.operands[0] != 0 and rows[2].row.op == 0x43) i = 2;
    if (i + 1 < rows.len and rows[i].row.op == 0x46) i += 1;
    if (i + 2 == rows.len and rows[i].row.op == 0x43 and rows[i].row.operands[0] >= 2 and
        rows[i].row.operands[0] <= 5 and rows[i + 1].row.op == 0xFD) return .service;
    if (i != 0 and rows[0].row.op != 0x46 and i + 1 == rows.len and rows[i].row.op == 0xFD) return .dialogue;
    return null;
}

// Two inherited replies preserve their boxes, not the intervening facing
// change or the final room-mask edit absent from the reference packet.
fn sonyaDialogueReply(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{
        0x0B, 0, 0x12, 0, 10,  4, 0, 2, 2, 0x0C, 0x46, 0x11, 2, 3,
        0x17, 2, 0x12, 1, 110, 4, 1, 3, 2, 0x18, 0xFD,
    }) or std.mem.startsWith(u8, raw, &.{ 0x0B, 0, 0x12, 0, 10, 4, 0, 0, 2, 0x0C, 0x16, 5, 2, 0xFD });
}

const LinearSpatialReply = enum { pressed, resident_track };

// Both replies fire from a coordinate guard, show one box, and project
// the exit from the trigger rectangle as an ordinary Hero alignment.
fn linearSpatialReplyRoom(data: []const u8, entities: []const region.Entity, index: usize) ?LinearSpatialReply {
    const entity = entities[index];
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or entity.x_half != 0 or entity.y_half != 0) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (entities.len == 2 and
        std.mem.startsWith(u8, guard, &.{ 8, 0xA2, 4, 0x0B, 30, 32, 0x0C, 11, 11, 4, 0, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 9, 0xA2, 4, 0x0A, 5, 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 0, 19, 2, 0x18, 0x46, 0xFD }))
        return .pressed;
    if (entities.len != 4 or index != 3 or
        !std.mem.startsWith(u8, guard, &.{ 0x0B, 10, 12, 0x0C, 10, 10, 6 }) or
        !std.mem.startsWith(u8, raw, &.{ 0x11, 0, 3, 0x0B, 0, 4, 0, 3, 2, 0x0C, 0x11, 0, 2, 0x32, 0x80, 2, 3, 5, 0x33, 0xFD })) return null;
    const resident = entities[1];
    const service = entities[2];
    if (resident.flags != 3 or resident.id != 148 or resident.x_half != 23 or resident.y_half != 11 or
        !std.mem.startsWith(u8, sourceTail(data, resident.stream_offsets[0]), &.{6}) or
        !std.mem.startsWith(u8, sourceTail(data, resident.stream_offsets[2]), &.{0xFD}) or
        service.flags != 2 or service.id != 0 or service.stream_offsets[0] != null or service.x_half != 23 or service.y_half != 15 or
        !std.mem.startsWith(u8, sourceTail(data, service.stream_offsets[1]), &.{ 5, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, service.stream_offsets[2]), &.{ 0x43, 2, 0, 0xFD })) return null;
    return .resident_track;
}

fn randomRecruitReply(data: []const u8, entity: region.Entity) bool {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return (entity.flags == 1 or entity.flags == 7) and entity.id != 0 and guard.len >= 6 and
        guard[0] == 0x10 and guard[1] < 108 and std.mem.startsWith(u8, guard[2..], &.{ 0x15, 2, 5, 6 }) and
        raw.len >= 12 and raw[0] == 0x0B and raw[2] == 0x12 and raw[3] == 0 and raw[4] == entity.id and
        raw[5] == 0x1C and raw[6] == 0 and std.mem.eql(u8, raw[9..12], &.{ 2, 0x0C, 0xFD });
}

const CameraPush = struct {
    transition: u32,
    dx: i64,
    dy: i64,
    updates: u8,
    repeats: u16,
};

fn cameraPushSource(data: []const u8, main_body: []const u8, entity: region.Entity) ?CameraPush {
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (guard.len < 9 or guard[0] != 0x0B or guard[3] != 0x0C or guard[6] != 4 or
        guard[7] > 3 or guard[8] != 6 or guard[1] > guard[2] or guard[4] > guard[5] or
        raw.len < 7 or !std.mem.startsWith(u8, raw, &.{ 0x11, 0x80 }) or raw[2] > 3 or
        raw[3] != 0x21 or raw[4] >= 8 or raw[6] != 0xFD) return null;
    const transition = catalog_reader.vword(main_body, items.main_base, 0x80171B98 + 4 * @as(u32, raw[2])) catch return null;
    const directions = [_]u32{ 1, 3, 0, 2 };
    if (transition != directions[raw[2]]) return null;
    const start = catalog_reader.toOffset(items.main_base, 0x801718D4 + 5 * @as(u32, raw[4]), main_body.len) catch return null;
    if (main_body.len - start < 5) return null;
    const profile = main_body[start..][0..5];
    const dx = @as(i64, @as(i8, @bitCast(profile[0]))) * 8;
    const dy = @as(i64, @as(i8, @bitCast(profile[1]))) * 8;
    const ox: i64 = @as(i8, @bitCast(profile[2]));
    const oy: i64 = @as(i8, @bitCast(profile[3]));
    const updates = profile[4];
    if ((@abs(dx) != 8 and @abs(dx) != 16) or @abs(dy) != 8 or updates != 8 or
        ox * updates != -dx or oy * updates != -dy) return null;
    return .{ .transition = transition, .dx = dx, .dy = dy, .updates = updates, .repeats = if (raw[5] == 0) 256 else raw[5] };
}

fn compileCameraPush(allocator: std.mem.Allocator, push: CameraPush, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands: CommandList = .empty;
    var facing = command(.actor_transition);
    facing.set(.actor, "hero");
    facing.set(.transition, @intCast(push.transition));
    try commands.append(allocator, facing);
    const profile: CameraRequest = .{
        .dx = @intCast(push.dx),
        .dy = @intCast(push.dy),
        .updates = @intCast(push.updates),
        .repeats = @intCast(push.repeats),
    };
    var wait = WaitBuilder.from(.{ .kind = .camera_push });
    wait.set(.id, "camera_push");
    var camera = command(.camera_push);
    camera.set(.push, profile);
    camera.setRecord(.wait, wait);
    try commands.append(allocator, camera);
    try commands.append(allocator, command(.end_stream));
    var anchors: DialogueAnchors = .empty;
    return finishChoiceProgram(allocator, program_id, index, .none, conditions, selection, commands, &anchors);
}

fn koboldVillage(room: []const u8) bool {
    return std.mem.eql(u8, room, "vb6_room_6");
}

fn koboldVillageSource(data: []const u8, record: region.RoomRecord, entities: []const region.Entity) bool {
    // Pin the room predicates, streams and constructors, plus the shared
    // VB6 initializer and idle actor pointers they reference.
    return entities.len == 36 and record.entity_off == 0x3572C and data.len >= 0x35A8C and
        std.mem.eql(u8, &identity.sha256Hex(data[0x35084..0x35A8C]), "5dcc499c02fa013eae6c519e3a9cdcf03f7cfddf5607f7c38f185df761ca9cdc") and
        std.mem.eql(u8, &identity.sha256Hex(data[0x34830..0x3484D]), "9df755befb9585123fa28941dd9bc78fa1d392c06f7cdfd950cfc39da4f0c2c7");
}

fn appendFieldBattle(allocator: std.mem.Allocator, cmds: *CommandList, encounter: []const u8) !void {
    var battle = command(.battle);
    battle.set(.battle, encounter);
    battle.set(.defeat_ends_run, true);
    try cmds.append(allocator, battle);
}

fn handoffAt(handoffs: []const GraphHandoff, pc: usize) !GraphHandoff {
    for (handoffs) |route| if (route.pc == pc) return route;
    return error.UnsupportedScript;
}

fn appendWarHandoff(allocator: std.mem.Allocator, cmds: *CommandList, transitions: *std.ArrayList(usize), handoffs: []const GraphHandoff, pc: usize) !void {
    const route = try handoffAt(handoffs, pc);
    var transition = roomTransition(route.target.destination, route.target.spawn);
    transition.set(.world_entry, route.world_entry orelse return error.UnsupportedScript);
    try transitions.append(allocator, cmds.items.len);
    try cmds.append(allocator, transition);
}

fn lowerFieldBattle(allocator: std.mem.Allocator, data: []const u8, room: []const u8, index: usize, graph: region.FieldGraph, i: usize, ctx: *const GraphMotion, callback_scene: ?CallbackScene, cmds: *CommandList, transitions: *std.ArrayList(usize)) !void {
    const instruction = graph.instructions[i];
    const row = instruction.row;
    const args = row.operands;
    if (std.mem.eql(u8, room, "vb5a2_room_4")) {
        if (index != 15 or !std.mem.eql(u8, args, &.{0}) or
            try singleBattleDirectory(data, ctx.section, args[0]) != 0x6DA34) return error.UnsupportedScript;
        return appendFieldBattle(allocator, cmds, "toran_intruder");
    }
    if (std.mem.eql(u8, room, "vb1_room_5")) {
        if (index != 11 or !std.mem.eql(u8, args, &.{0}) or
            try singleBattleDirectory(data, ctx.section, 0) != 0x3A2F8) return error.UnsupportedScript;
        return appendFieldBattle(allocator, cmds, "vb1_school");
    }
    if (koboldVillage(room) and index == 10 and row.pc == 0x35705 and std.mem.eql(u8, args, &.{ 0xFF, 0 })) {
        return appendFieldBattle(allocator, cmds, "war:pannu_yakuta");
    }
    if (ctx.room.scenery_scene == .prison_doors) {
        const encounter = prisonBattle(index) orelse return error.UnsupportedScript;
        if (ctx.interaction or !std.mem.eql(u8, args, &.{encounter.selector}) or
            !std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) or
            try singleBattleDirectory(data, ctx.section, encounter.selector) != encounter.directory) return error.UnsupportedScript;
        return appendFieldBattle(allocator, cmds, try std.fmt.allocPrint(allocator, "vd5_dir_{x}_1", .{encounter.directory}));
    }
    if (ctx.room.scenery_scene == .rockland_mansion) {
        const selector: u8 = switch (index) {
            18, 19 => 0,
            21 => 1,
            else => return error.UnsupportedScript,
        };
        const directory: usize = if (selector == 0) 0x405B0 else 0x405E8;
        if (ctx.interaction or !std.mem.eql(u8, args, &.{selector}) or
            !std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) or
            try singleBattleDirectory(data, ctx.section, selector) != directory) return error.UnsupportedScript;
        try appendFieldBattle(allocator, cmds, if (selector == 0) "va2_rescue_pair" else "va2_rescue_squad");
        // The rescue squads are present only while their battle bit is clear.
        // Retire the matching residents when control returns after victory.
        if (i == 0) return error.UnsupportedScript;
        const write_index = if (graph.instructions[i - 1].row.op == 0x0A and i >= 2) i - 2 else i - 1;
        const write = graph.instructions[write_index].row;
        if (write.op != 9 or write.operands.len != 2 or write.operands[0] != 46 or write.operands[1] == 0)
            return error.UnsupportedScript;
        const present = [_]u8{ 8, write.operands[0], write.operands[1], 6 };
        for (ctx.entities, 0..) |resident, entity_index| {
            if (!resident.constructsActor() or !std.mem.startsWith(u8, sourceTail(data, resident.stream_offsets[0]), &present)) continue;
            var release = command(.release_actor);
            release.set(.actor, try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ room, entity_index, resident.id }));
            try cmds.append(allocator, release);
        }
        return;
    }
    if (index >= 35 and rocklandScript(data, room, index, graph.instructions[0].row.pc)) {
        if (ctx.interaction or !std.mem.eql(u8, args, &.{0}) or
            try singleBattleDirectory(data, ctx.section, 0) != 0x40604) return error.UnsupportedScript;
        return appendFieldBattle(allocator, cmds, "va2_s0_e11");
    }
    if (ctx.seifu_sequence) |phase| {
        const seam = seifuBattle(phase) orelse return error.UnsupportedScript;
        if (!std.mem.eql(u8, args, &.{seam.selector}) or ctx.interaction or
            !std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) or
            try singleBattleDirectory(data, ctx.section, seam.selector) != seam.directory) return error.UnsupportedScript;
        try appendFieldBattle(allocator, cmds, seam.id);
        if (phase == .ant_second) {
            // The existing package restores the cast order after
            // the solo Ted encounter, not as part of field opcode 47.
            for ([_][]const u8{ "hero", "ted", "gremio", "pahn", "cleo", "ted" }, 0..) |member, j| {
                try appendPartyChange(allocator, cmds, if (j == 1) .party_leave else .party_join, member);
            }
        }
        const landing = ctx.grid.nearestWalkable(seam.x, seam.y) orelse return error.UnsupportedRoom;
        if (landing.x != @as(i64, seam.x) * 8 or landing.y != @as(i64, seam.y) * 8) return error.UnsupportedRoom;
        try appendHeroAlignment(allocator, cmds, landing);
        return;
    }
    if (callback_scene == .scouting_battle and std.mem.eql(u8, args, &.{ 0xFF, 2 })) {
        return appendFieldBattle(allocator, cmds, "war:scarleticia_pollen");
    }
    if (ctx.battle_directory) |directory| {
        const challenge = ctx.room.guarded_choices == .challenge and index == 3;
        const selector: u8 = if (callback_scene == .kouan_rescue) 1 else 0;
        if (!std.mem.eql(u8, args, &.{selector}) or
            (!challenge and (ctx.interaction or !std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})))) return error.UnsupportedScript;
        const stem = room[0 .. std.mem.lastIndexOf(u8, room, "_room_") orelse return error.UnsupportedScript];
        var battle = command(.battle);
        const golem = ctx.room.staged_chest == .golem and index == 3;
        if (golem and directory != 0x67554) return error.UnsupportedScript;
        battle.set(.battle, if (golem) "va4_golem" else try std.fmt.allocPrint(allocator, "{s}_dir_{x}_1", .{ stem, directory }));
        if (callback_scene == .kirov_battle) {
            battle.set(.defeat_target, @intCast(cmds.items.len + 1));
            try cmds.append(allocator, battle);
            var restore = command(.party_restore);
            restore.set(.hp_only, true);
            try cmds.append(allocator, restore);
            return;
        }
        battle.set(.defeat_ends_run, true);
        try cmds.append(allocator, battle);
        if (golem) {
            const landing = ctx.grid.nearestWalkable(20, 20) orelse return error.UnsupportedRoom;
            if (landing.x != 160 or landing.y != 160) return error.UnsupportedRoom;
            try appendHeroAlignment(allocator, cmds, landing);
        }
        return;
    }
    if ((ctx.room.has(.later_castle) or callback_scene == .palace_war or ctx.room.has(.founding_council)) and args.len == 2 and args[0] == 0xFF) {
        const name: []const u8 = switch (args[1]) {
            1 => "war:garan",
            3 => "war:scarleticia_antidote",
            4 => "war:teo_before_fire_spear",
            5 => "war:teo_fire_spear",
            7 => "war:shasarazade",
            8 => if (callback_scene == .palace_war) "war:gregminster" else return error.UnsupportedScript,
            else => return error.UnsupportedScript,
        };
        try appendFieldBattle(allocator, cmds, name);
        if (args[1] >= 4) {
            try appendWarHandoff(allocator, cmds, transitions, ctx.room.handoffs, row.pc);
        }
        return;
    }
    if (ctx.room.has(.checkpoint_departure) and std.mem.eql(u8, args, &.{ 0xFF, 6 })) {
        try appendFieldBattle(allocator, cmds, "war:northern_checkpoint");
        try appendWarHandoff(allocator, cmds, transitions, ctx.room.handoffs, row.pc);
        return;
    }
    if ((!ctx.room.has(.manor_recruit) and !ctx.room.has(.hideout_raid)) or ctx.interaction or args.len != 1 or
        !std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})) return error.UnsupportedScript;
    const directory = (try singleBattleDirectory(data, ctx.section, args[0])) orelse return error.UnsupportedScript;
    const stem = room[0 .. std.mem.lastIndexOf(u8, room, "_room_") orelse return error.UnsupportedScript];
    const encounter = if (ctx.room.has(.hideout_raid)) blk: {
        // This formation has an established package ID rather
        // than the generic one derived from its directory.
        if (directory != 0x51EF8 or !std.mem.eql(u8, stem, "va3")) return error.UnsupportedScript;
        break :blk "va3_raid";
    } else try std.fmt.allocPrint(allocator, "{s}_dir_{x}_1", .{ stem, directory });
    try appendFieldBattle(allocator, cmds, encounter);
}

/// These qualified programs replace the entire actor script, including its trigger and anchors.
fn compileStoryOverride(allocator: std.mem.Allocator, data: []const u8, room: []const u8, id: []const u8, index: usize, graph: region.FieldGraph, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool, ctx: *const GraphMotion, callback_scene: ?CallbackScene) !?Compiled {
    if (koboldVillage(room) and index == 15) {
        // Authored recap, not playback of the longer source exchange or
        // its separate encounter request.
        const effects = data[0x353E1..0x353EE];
        if (!std.mem.eql(u8, effects, &.{ 0x4B, 2, 14, 2, 0x4A, 0, 14, 9, 17, 4, 9, 17, 8 })) return error.UnsupportedScript;
        var recap: CommandList = .empty;
        var recap_anchors: DialogueAnchors = .empty;
        try authoredDialogue(allocator, dialogue, room, id, &.{
            "Enemy troops are at the fortress.", "Kuromimi and the village guard", "will join your army.",
        }, false, &recap, &recap_anchors);
        var mark = command(.recruit_mark_loaded);
        mark.set(.index, @intCast(effects[2]));
        try recap.append(allocator, mark);
        try recap.append(allocator, try storyFlagEdit(allocator, .set, effects[8], effects[9] | effects[12]));
        try recap.append(allocator, command(.end_stream));
        return try finishChoiceProgram(allocator, id, index, .none, conditions, selection, recap, &recap_anchors);
    }
    if (ctx.room.scenery_scene == .lock and (index == 2 or index == 5 or index == 10 or index == 15)) {
        return try compileVaultLock(allocator, dialogue, room, id, index, conditions, selection, try readU16(data, ctx.section + 0x24));
    }
    if (ctx.room.scenery_scene == .kwanda_resolution and index == 4)
        return try compileKwandaChoice(allocator, data, graph, room, id, index, conditions, selection, dialogue);
    if (callback_scene == .hermitage_abduction) {
        if (!ctx.interaction) return error.UnsupportedScript;
        var recap: CommandList = .empty;
        var recap_anchors: DialogueAnchors = .empty;
        // The reference uses an authored recap instead of playing the scene.
        try authoredDialogue(allocator, dialogue, room, id, &.{
            "Milich took Liukan to prison.", "We should tell Mathiu before", "we attempt a rescue.",
        }, false, &recap, &recap_anchors);
        try recap.append(allocator, try storyFlagEdit(allocator, .set, 0xC2, 1));
        try recap.append(allocator, command(.end_stream));
        return try finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, recap, &recap_anchors);
    }
    if (callback_scene == .soniere_escape or callback_scene == .soniere_open or callback_scene == .soniere_close) {
        if (ctx.interaction) return error.UnsupportedScript;
        var projected: CommandList = .empty;
        var projected_anchors: DialogueAnchors = .empty;
        if (callback_scene == .soniere_escape) {
            try authoredDialogue(allocator, dialogue, room, id, &.{ "Gremio stays to hold the door.", "You lead Liukan to safety." }, false, &projected, &projected_anchors);
            try appendSoniereEscape(allocator, graph, ctx.room.handoffs, &projected);
        } else try appendSoniereGate(allocator, data, ctx.section, graph, callback_scene == .soniere_open, &projected);
        return try finishChoiceProgram(allocator, id, index, .none, conditions, selection, projected, &projected_anchors);
    }
    if (callback_scene == .scouting_party) {
        if (ctx.interaction) return error.UnsupportedScript;
        var projected: CommandList = .empty;
        var projected_anchors: DialogueAnchors = .empty;
        try projected.append(allocator, try storyFlagEdit(allocator, .set, 198, 8));
        try authoredDialogue(allocator, dialogue, room, id, &.{
            "We need a way past the pollen.", "Viktor, Flik, and Gremio will", "join the scouting party.",
        }, false, &projected, &projected_anchors);
        const required: []const u8 = &.{ 35, 17, 2 };
        var members: usize = 0;
        for (graph.instructions) |instruction| {
            if (instruction.callback != .cursor_only) continue;
            if (members == required.len or !std.mem.eql(u8, instruction.row.operands, &.{ 3, required[members] })) return error.UnsupportedScript;
            members += 1;
        }
        if (members != required.len) return error.UnsupportedScript;
        for (required) |member| {
            var select = command(.party_select);
            select.set(.parameter, 5);
            select.set(.index, @intCast(member));
            select.setBytes(.required_party, required);
            try projected.append(allocator, select);
            try appendPartyChange(allocator, &projected, .party_load, try partyMember(ctx.room.party_ids, member));
        }
        try projected.append(allocator, try storyFlagEdit(allocator, .set, 198, 2));
        try projected.append(allocator, command(.end_stream));
        return try finishChoiceProgram(allocator, id, index, .none, conditions, selection, projected, &projected_anchors);
    }
    return null;
}

fn lowerSceneryDevice(allocator: std.mem.Allocator, data: []const u8, room: []const u8, program_id: []const u8, index: usize, ctx: *const GraphMotion, instruction: region.FieldInstruction, is_target: bool, cmds: *CommandList) !bool {
    const row = instruction.row;
    const args = row.operands;
    switch (ctx.room.scenery_scene orelse return false) {
        .conveyors, .mansion_ladder => {
            if (ctx.interaction) return false;
            if (row.op != 0x32) return row.op == 0x33 or (ctx.room.scenery_scene == .conveyors and row.op == 0x40);
            if (is_target or args[0] != 0x80 or !std.mem.startsWith(u8, data[instruction.end..], &.{0x33})) return error.UnsupportedScript;
            const tracks = ctx.tracks orelse return error.UnsupportedScript;
            if (ctx.room.scenery_scene == .mansion_ladder) {
                const track = try std.fmt.allocPrint(allocator, "{s}_ladder_{d}", .{ room, index });
                try appendNamedHeroTrack(allocator, tracks, cmds, track, args);
            } else try appendHeroTrack(allocator, tracks, cmds, program_id, row);
            return true;
        },
        .switches => {
            if (row.op != 0x3F) return row.op == 0x41 and args[0] == 0xA8;
            if (!ctx.interaction) return error.UnsupportedScript;
            if (args[1] > 1 or args[0] >= 11) return true;
            var scenery = command(if (args[1] == 0) .scenery_restore else .scenery_stage);
            scenery.set(.scenery_object, @intCast(@as(i64, try readU16(data, ctx.section + 0x24)) + args[0]));
            try cmds.append(allocator, scenery);
            return true;
        },
        .lock => return row.op == 0x3F and index >= 6 and index <= 14,
        else => return false,
    }
}

fn lowerCastleRelocation(allocator: std.mem.Allocator, data: []const u8, room: []const u8, index: usize, ctx: *const GraphMotion, instruction: region.FieldInstruction, cmds: *CommandList) !bool {
    const row = instruction.row;
    const args = row.operands;
    if (ctx.room_number == 3 and row.op == 7 and args[0] == 0x80 and args[1] == 1 and
        (index == 4 or ((index == 7 or index == 8) and std.mem.eql(u8, room, "vb5b4_room_3"))))
    {
        const tail = sourceTail(data, instruction.end);
        if (args[2] != 5 or !std.mem.startsWith(u8, tail, &.{ 7, 0x80, 2, 11 })) return error.UnsupportedScript;
        try appendGraphHeroPlacement(allocator, ctx.grid, cmds, args[2], tail[3]);
        return true;
    }
    if (index == 4 and row.pc == 0x3DEB8 and row.op == 7) {
        const tail = sourceTail(data, instruction.end);
        if (!std.mem.eql(u8, args, &.{ 0x80, 1, 24 }) or !std.mem.startsWith(u8, tail, &.{ 7, 0x80, 2, 11 })) return error.UnsupportedScript;
        try appendGraphHeroPlacement(allocator, ctx.grid, cmds, args[2], tail[3]);
        return true;
    }
    return switch (index) {
        // Keep the reference's fade, dialogue and Hero staging;
        // skip only the unprojected source operations in each script.
        4 => switch (row.op) {
            0x07, 0x26, 0x30, 0x31, 0x32, 0x33, 0x40, 0x41 => true,
            else => false,
        },
        6 => switch (row.op) {
            0x07, 0x11, 0x20, 0x32, 0x33 => true,
            0x41 => ctx.room_number == 3 and args[0] == 0x50,
            else => false,
        },
        7, 8 => row.op == 0x32 or row.op == 0x33 or row.op == 0x3A or
            (ctx.room_number == 3 and (row.op == 7 or row.op == 0x26 or row.op == 0x41)),
        11 => switch (row.op) {
            0x00, 0x07, 0x20, 0x32, 0x33, 0x3A, 0x40, 0x41, 0x45 => true,
            else => false,
        },
        else => false,
    };
}

fn lowerPrisonDoor(allocator: std.mem.Allocator, data: []const u8, section: usize, row: region.EventRow, cmds: *CommandList) !bool {
    if (row.op == 0x40) {
        const pair = (try prisonDoorPair(data, section, row.pc)) orelse return error.UnsupportedScript;
        for (pair, [_]CommandKind{ .scenery_restore, .scenery_stage }) |slot, kind| {
            var update = command(kind);
            update.set(.scenery_object, @intCast(slot));
            try cmds.append(allocator, update);
        }
        return true;
    }
    if (row.op == 0x0F and row.pc >= 5 and try prisonDoorPair(data, section, row.pc - 5) != null) return true;
    return switch (row.op) {
        0x07, 0x11, 0x30, 0x31, 0x32, 0x33, 0x3A, 0x41 => true,
        else => false,
    };
}

/// Decides how the source actor movement contributes to the emitted program.
const ActorMovement = struct {
    data: []const u8,
    graph: region.FieldGraph,
    entity_index: usize,
    motion: ?*const GraphMotion,
    cast: ?TemporaryCast,
    tier_departure: bool,
    hero_choice: bool,

    const Action = union(enum) { omit, play_hero_track: *EventTracks };

    fn classify(self: ActorMovement, i: usize, is_target: bool) !Action {
        const instruction = self.graph.instructions[i];
        const row = instruction.row;
        const args = row.operands;
        const ctx = self.motion orelse {
            // A linear service script omits its opening facing instruction.
            if (i == 0 and row.op == 0x11 and simpleInteraction(self.graph) == .service) return .omit;
            return error.UnsupportedScript;
        };
        const room = ctx.room;
        if (room.has(.keyaki) and self.entity_index == 15 and row.op == 0x32 and std.mem.eql(u8, args, &.{ 0x80, 0, 3, 5 })) return .{ .play_hero_track = ctx.tracks orelse return error.UnsupportedScript };
        if (room.flagged_scene) |family| if (choreography.flaggedMovement(family, row)) return .omit;
        if (room.has(.later_castle) and choreography.laterCastleMovement(row)) return .omit;
        const slots = if (self.cast) |cast| if (row.pc > cast.place_pc and row.pc < cast.release_pc) cast.slots else 0 else 0;
        if (ctx.scripted_arrival != null and ctx.scripted_arrival.?.cast != null and slots != 0 and row.op == 0x32 and
            (std.mem.eql(u8, args, &.{ 0x41, 3, 5, 2, 7, 3, 16, 1, 0, 5 }) or
                std.mem.eql(u8, args, &.{ 0x43, 3, 8, 2, 7, 3, 13, 1, 0, 5 }) or
                std.mem.eql(u8, args, &.{ 0, 2, 2, 3, 18, 0, 0, 4, 0xFF, 5 }))) return .omit;
        if (ctx.count_reward) |pc| {
            if ((row.pc == pc or row.pc == pc + 18) and !is_target) return .omit;
        }
        if (ctx.entry_features.contains(.story_choice)) {
            if (row.op == 0 and (std.mem.eql(u8, args, &.{ 0, 3, 19, 20, 3 }) or std.mem.eql(u8, args, &.{ 0, 3, 20, 20, 2 }))) return .omit;
            if (row.op == 0x32 and std.mem.eql(u8, args, &.{ 0x80, 2, 3, 5 }) and
                std.mem.startsWith(u8, self.data[instruction.end..], &.{0x33})) return .omit;
        }
        if (row.op == 0 and i == 0 and ctx.fade_placement != null and
            std.mem.eql(u8, args, &.{ 0, 3, 19, 20, 3 })) return .omit;
        if (row.op == 0 and ((ctx.entry_features.contains(.gift) and std.mem.eql(u8, args, &.{ 0, 8, 11, 10, 1 })) or
            (room.gate != null and row.pc == room.gate.?.entry and std.mem.eql(u8, args, &.{ 0, 10, 10, 12, 1 })))) return .omit;
        if (ctx.entry_features.contains(.audience) and
            ((row.op == 0 and i == 0 and args.len == 5 and args[0] == 0 and args[1] == 3 and args[4] == 3 and
                std.mem.startsWith(u8, self.data[instruction.end..], &.{0x1C})) or
                (choreography.reviewedHeroTrack(row) and std.mem.startsWith(u8, self.data[instruction.end..], &.{0x33})))) return .omit;
        if (room.has(.town_performance) and
            (choreography.reviewedHeroTrack(row) or (row.op == 0x32 and
                std.mem.eql(u8, args, &.{ 0x80, 6, 1, 3, 0, 6, 1, 0, 0, 6, 1, 1, 0, 6, 1, 2, 0, 6, 1, 5 }) and
                std.mem.startsWith(u8, self.data[instruction.end..], &.{0x33})))) return .omit;
        if (room.has(.town_performance) and row.op == 0x11 and
            ((args[0] == 0x40 or args[0] == 0x41) and args[1] <= 3)) return .omit;
        if (room.has(.dock_upgrade) and !ctx.interaction and row.op == 0 and
            (std.mem.eql(u8, args, &.{ 0, 2, 10, 23, 3 }) or std.mem.eql(u8, args, &.{ 0, 5, 10, 16, 2 }))) return .omit;
        if (room.has(.palace_library) and ctx.interaction and row.op == 0 and
            (std.mem.eql(u8, args, &.{ 0, 10, 10, 10, 1 }) or std.mem.eql(u8, args, &.{ 0, 5, 10, 20, 2 }))) return .omit;
        if (room.has(.mansion_reunion)) {
            if (row.op == 0x3A and args[0] == 0x80) return .omit;
            if (row.op == 0x32 and (choreography.reviewedMotion(row, .{ .max_track_bytes = 32 }) or
                std.mem.eql(u8, args, &.{ 0x80, 3, 1, 0, 10, 1, 26, 0, 7, 5 }))) return .omit;
        }
        if (room.has(.night_inn)) {
            if (row.op == 0 and !ctx.interaction and std.mem.eql(u8, args, &.{ 0, 5, 10, 20, 1 })) return .omit;
            if (row.op == 0x32 and choreography.reviewedHeroTrack(row)) return .omit;
        }
        if (room.has(.manor_inn)) {
            if (row.op == 0x11 and choreography.reviewedMotion(row, .{ .temporary_slots = 3 })) return .omit;
            if (row.op == 0x32 and (choreography.reviewedMotion(row, .{ .temporary_slots = 3, .allow_reverse = true, .max_track_bytes = 40 }) or choreography.reviewedHeroTrack(row))) return .omit;
        }
        if (room.hydra_return != null and
            (choreography.hydraTrack(row) or (row.op == 0x11 and choreography.reviewedMotion(row, .{ .temporary_slots = 3 })) or
                (row.op == 0x3A and (args[0] < 16 or args[0] == 0x80)))) return .omit;
        if (room.has(.hideout_raid)) {
            if (row.op == 0x32 and args[0] == 0x80) return .{ .play_hero_track = ctx.tracks orelse return error.UnsupportedScript };
            if (row.op == 0x32 and choreography.reviewedMotion(row, .{ .temporary_slots = 3, .allow_reverse = true, .max_track_bytes = 40 })) return .omit;
            if (row.op == 0x11 and choreography.reviewedMotion(row, .{ .temporary_slots = 3 })) return .omit;
            if (row.op == 0 and (std.mem.eql(u8, args, &.{ 0, 10, 10, 11, 1 }) or
                std.mem.eql(u8, args, &.{ 0, 10, 10, 12, 2 }))) return .omit;
        }
        if (self.tier_departure and ((row.op == 0x32 and choreography.reviewedMotion(row, .{ .temporary_slots = 2, .max_track_bytes = 40 })) or
            (row.op == 0x11 and choreography.reviewedMotion(row, .{ .temporary_slots = 2 })))) return .omit;
        if (room.has(.castle_muster) and !is_target and
            (choreography.reviewedMotion(row, .{ .temporary_slots = 5, .max_track_bytes = 40 }) or choreography.reviewedHeroTrack(row))) return .omit;
        if ((room.has(.capital_departure) or room.has(.checkpoint_departure)) and
            (choreography.reviewedMotion(row, .{ .max_track_bytes = 40 }) or choreography.reviewedHeroTrack(row))) return .omit;
        if (room.has(.dock_upgrade) and !ctx.interaction and row.op == 0x32 and
            choreography.reviewedMotion(row, .{ .max_track_bytes = 32 })) return .omit;
        if (room.has(.manor_recruit) and choreography.manorRecruitMovement(row)) return .omit;
        if (ctx.entry_features.contains(.reply_hero_track) and row.op == 0x32 and
            std.mem.eql(u8, args, &.{ 0x80, 2, 3, 5 })) return .omit;
        if (choreography.reviewedMotion(row, .{ .temporary_slots = slots, .allow_reverse = slots != 0 and ctx.slot_join != null })) return .omit;
        if (self.hero_choice and row.op == 0x32 and graphHeroChoiceTrack(args) and
            std.mem.startsWith(u8, self.data[instruction.end..], &.{0x33})) return .omit;
        return error.UnsupportedScript;
    }
};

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

const GraphDialogueOptions = struct {
    owner: ?[]const u8 = null,
    allow_teleport: bool = false,
    resident_speaker: ?graph_text.ResidentSpeaker = null,
};

fn compileGraphDialogue(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, record: region.RoomRecord, room: []const u8, graph: region.FieldGraph, classifier: ?usize, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, point: collision.Point, dialogue: *DialoguePool, bindings: *const ItemBindings, options: GraphDialogueOptions, motion: ?GraphMotion) !Compiled {
    const room_graph: *const RoomGraph = if (motion) |ctx| ctx.room else &.{};
    const entry_features: GraphMotion.EntryFeatures = if (motion) |ctx| ctx.entry_features else .empty;
    const owner = options.owner;
    const scene_raw = data[graph.instructions[0].row.pc..];
    const town = TownScene.identify(scene_raw, motion != null, room_graph.guarded_choices == .inn_trade and index == 5);
    const callback_scene = if (motion) |ctx| ctx.callback_scene orelse (if (callback_scenes.fixedBoxReply(graph)) CallbackScene.fixed_box_reply else null) else null;
    if (motion) |*ctx| {
        if (try compileStoryOverride(allocator, data, room, program_id, index, graph, conditions, selection, dialogue, ctx, callback_scene)) |program| return program;
    }
    const gregminster_opening = room_graph.has(.gregminster_opening);
    const kobold_village = motion != null and koboldVillage(room);
    const village_choreography = kobold_village and (index == 5 or index == 7 or index == 9 or index == 10 or index == 17);
    const teo_duel = motion != null and teoDuelRoom(room);
    const seika_school = motion != null and std.mem.eql(u8, room, "vb1_room_5");
    const rematch = teo_duel and motion.?.room_number == 1;
    const founding_council = room_graph.has(.founding_council);
    const flik_council = for (graph.instructions) |instruction| {
        if (instruction.callback == .toran_cast) break true;
    } else false;
    const rockland_script = rocklandScript(data, room, index, graph.instructions[0].row.pc);
    const forest_greeting = std.mem.eql(u8, room, "vb6_room_0") and greatForestGreeting(data, graph.instructions[0].row.pc);
    const palace_audience = std.mem.eql(u8, room, "vaa_room_2") and
        graph.instructions[0].row.pc == 0x50D80 and data.len >= 0x50F9B and
        std.mem.eql(u8, &identity.sha256Hex(data[0x50D80..0x50F9B]), "47ccb1270bce269fe2564df46628575fb72bbf55acf8e9f6aaa7d0586793be62");
    const tea = room_graph.has(.night_inn) and std.mem.eql(u8, room, "va8_room_10") and
        region.saradyTeaContinuation(data, 0x22A90, 0x22BFC) != null;
    const tea_scene = tea and (index == 3 or index == 5 or index == 6) and data.len >= 0x22FBD and
        std.mem.eql(u8, &identity.sha256Hex(data[0x22A90..0x22C01]), "a1afefc9d06135838d9c2668b6a7c97133baee056501405228fd0dc8fdcd724d") and
        std.mem.eql(u8, &identity.sha256Hex(data[0x22C30..0x22E89]), "30db2ace4cabd7466a98ae37e1c6fd734af02b233daaee29ccad7738acce2e80") and
        std.mem.eql(u8, &identity.sha256Hex(data[0x22F08..0x22FBD]), "245b4ab79897a4a623b899e34e119405e3134cac3abb69393ad68f24fa2159bd");
    const keyaki = room_graph.has(.keyaki);
    const keyaki_night = keyaki and index == 11;
    const inn = keyaki_night or graphHasInn(graph) or entry_features.contains(.counter_menu) or (room_graph.has(.night_inn) and for (graph.instructions) |inst| {
        if (inst.row.op == 0x43 and std.mem.eql(u8, inst.row.operands, &.{ 7, 0xFF })) break true;
    } else false);
    const tier_departure = motion != null and tierDeparturePrelude(data, graph);
    const kasumi_briefing = room_graph.has(.later_castle) and kasumiCastleBriefing(data, graph.instructions[0].row.pc);
    const scripted = if (motion) |ctx| ctx.scripted_arrival else null;
    const temporary = if (motion) |ctx| ctx.temporary orelse (if (scripted) |arrival| arrival.cast else null) else null;
    const inventory_cast = if (motion) |ctx| graphInventoryCast(graph, room_graph.party_ids, ctx.count_reward != null) else null;
    const hero_choice = if (room_graph.has(.departure) and !motion.?.interaction) for (graph.instructions) |instruction| {
        const row = instruction.row;
        if (row.op == 0x43 and row.operands[0] == 0x80 and graphHeroChoiceCallback(data, row.operands[1])) break true;
    } else false else false;
    const ceremony = for (room_graph.handoffs) |handoff| {
        if (handoff.point == null) continue;
        for (graph.instructions) |instruction| {
            if (instruction.row.pc == handoff.pc) break;
        } else continue;
        break true;
    } else false;
    const id = program_id;
    const toran_welcome_hall = room_graph.has(.toran_welcome_hall);
    const toran_banquet = toran_welcome_hall and index == 15;
    const toran_night = motion != null and std.mem.eql(u8, room, "vb5a2_room_4");
    const island = motion != null and (for (graph.instructions) |instruction| {
        if (islandFlightExit(data, instruction)) break true;
    } else false);
    const island_reply = motion != null and std.mem.startsWith(u8, data[graph.instructions[0].row.pc..], &.{
        7, 0x80, 1, 20, 7, 0x80, 2, 0xF8, 7, 0, 1, 20, 7, 0, 2, 0xFB, 0x11, 0x80, 2, 0x1B, 0,
    });
    const island_delay = sceneDelayRequest(data[graph.instructions[0].row.pc..]);
    const island_door = std.mem.startsWith(u8, data[graph.instructions[0].row.pc..], &.{ 0x41, 0x31, 3, 1, 25, 59, 0xFD });
    // In each of these programs the same character is tested, loaded by
    // 1F, and made mandatory by the sole 4A add. Use that roster operand
    // for both arms of the vacancy check and for its dismissal menu.
    const required_member: ?u8 = if (callback_scene == .warriors_hix or callback_scenes.lorimarProjection(callback_scene)) member: {
        for (graph.instructions) |ins| {
            if (ins.row.op == 0x4A and ins.row.operands[0] == 0) break :member ins.row.operands[1];
        }
        return error.UnsupportedScript;
    } else null;
    const castle_war = callback_scene == .palace_war or if (room_graph.has(.later_castle)) for (graph.instructions) |inst| {
        if (inst.row.op == 0x47) break true;
    } else false else false;
    const hall_depart = hallDeparture(scene_raw);
    const hall_arrival = hallArrival(scene_raw);
    const ending_battle = for (graph.instructions) |instruction| {
        if (endingBattleHandoff(data, instruction)) break true;
    } else false;
    const palace_return = std.mem.startsWith(u8, scene_raw, &.{ 6, 2, 0x80, 2, 0x16, 0, 2, 0x16, 7, 0, 0, 0, 3, 0xFC, 0, 0, 101, 7, 0xFD });
    const palace_door = std.mem.startsWith(u8, scene_raw, &.{ 0x41, 0x10, 3, 0, 39, 92, 0xFD });
    const valeria_return = valeriaReturn(scene_raw);
    const valeria_recruit = valeria_return and
        std.mem.indexOf(u8, scene_raw[0..@min(scene_raw.len, 0xD0)], &.{ 0x42, 5, 0x42, 6, 0x1F, 0, 0x4B, 1, 36, 2, 0x4A, 0, 36 }) != null;
    const fortress = fortressDeparture(scene_raw);
    const dragon_flight = for (graph.instructions) |instruction| {
        if (instruction.row.op == 0x42 and dragonTakeoff(data[instruction.row.pc..])) break true;
    } else false;
    const seek_landing = seekValleyLanding(scene_raw);
    const ruined_council = ruinedCapitalCouncil(scene_raw);
    const ruined_dock = ruinedDockArrival(scene_raw);
    const ruined_dock_exit = std.mem.startsWith(u8, scene_raw, &.{ 0x41, 7, 0x41, 0x35, 3, 9, 13, 44, 0xFD });
    const kaku_boarding = kakuBoarding(scene_raw);
    const alternate_dice = alternateDiceProjection(data, graph);
    const palace_flight = palaceFlightScene(scene_raw);
    const kaku_meg = std.mem.startsWith(u8, scene_raw, &.{ 0x0B, 11, 0x12, 0, 76, 0x1C, 0, 2, 14, 2, 0x0C, 0x46, 0x10, 63, 19, 0x11, 0x80, 0, 0x11, 11, 2, 0x3B });
    const kaku_stagehand = std.mem.startsWith(u8, scene_raw, &.{ 0x0B, 0x80, 4, 0, 12, 2, 0x0C, 0, 0, 10, 10, 13 });
    const capital_battle = motion != null and motion.?.battle_directory != null and scene_raw[0] == 0x32;
    const dock_intro = castleDockScene(scene_raw);
    const dock_rescue = castleDockRescue(scene_raw);
    const vincent_meal = entry_features.contains(.checks_funds) and std.mem.startsWith(u8, scene_raw, &.{ 0x41, 0x57, 9, 0xC3, 0x10 });
    const dock_staging = std.mem.startsWith(u8, scene_raw, &.{ 0x10, 17, 42, 0x3B, 2, 8, 4, 0x34, 1, 4, 2, 17, 42 });
    const dock_dialogue = std.mem.startsWith(u8, scene_raw, &.{ 0x10, 17, 29, 0x0B, 1, 0x12, 0, 15, 0x1C, 0, 1, 0 });
    const boarding_choice = motion != null and (std.mem.startsWith(u8, scene_raw, &.{ 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 3, 0, 5, 0, 2, 1, 0x18, 0x2F, 0x82, 0xFC, 0x42, 12, 3, 0xFB, 9, 100, 75 }) or
        std.mem.startsWith(u8, scene_raw, &.{ 0x11, 0x80, 1, 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 5, 0, 5, 0, 2, 1, 0x18, 0x46, 0x2F, 0x82, 0xFC, 0x42, 12, 3, 0xFB, 9, 119, 75 }));
    const dragon_return = dragonCastleReturn(scene_raw);
    const dragon_den_landing = std.mem.startsWith(u8, scene_raw, &.{ 9, 0xDC, 2, 0x11, 0x80, 2, 0x1B, 0, 0x32, 0x80, 4, 2, 0, 4, 5, 0x33 });
    const dragon_recruit = std.mem.startsWith(u8, scene_raw, &.{ 0x0B, 3, 0x12, 0, 55, 0x1C, 0, 3, 0, 2, 0x0C });
    const dragon_door = std.mem.startsWith(u8, scene_raw, &.{ 0x11, 0x80, 0, 0x42, 0x16, 0x0E, 0x0A, 5, 3, 1, 23, 43, 0xFD });
    // The complete script and constructor block is pinned at admission.
    const toran_muster = motion != null and toranMusterRoom(room);
    const forest_map_room = motion != null and std.mem.eql(u8, room, "vc5_room_0");
    const gregminster_inn = motion != null and std.mem.eql(u8, room, "va1_room_3");
    const council_reset = for (graph.instructions) |instruction| {
        if (councilRoomSixReset(data, instruction)) break true;
    } else false;
    const ceremony_choice = std.mem.eql(u8, room, "vb5c4_room_8") and scene_raw.len >= 0xBD and
        std.mem.eql(u8, &identity.sha256Hex(scene_raw[0..0xBD]), "cf4e73631452d3249635718848b1788f921b3b69563b675d73c92f7193de24fb");
    const ceremony_sendoff = std.mem.eql(u8, room, "vb5c4_room_8") and scene_raw.len >= 0x41 and
        std.mem.eql(u8, &identity.sha256Hex(scene_raw[0..0x41]), "c953d3630edf38eb9f0f0df23d7f48139ad7551253b74354f5ee3d88cccff0da");
    const council_sendoff = ceremony_sendoff or std.mem.startsWith(u8, scene_raw, &.{ 0x0A, 15, 0x2A, 0x41, 0x56, 7, 14, 1, 60, 7, 14, 2, 14 });
    const council_return = for (graph.instructions) |instruction| {
        if (std.mem.eql(u8, room, "vb5c4_room_8") and
            (instruction.row.pc == 0x3E344 or instruction.row.pc == 0x3E3B1) and
            graphCeremonyReturn(data, instruction.row.pc) and std.mem.eql(u8, instruction.row.operands, &.{ 0xFC, 23, 3, 255, 255 })) break true;
        if (instruction.row.op == 3 and std.mem.eql(u8, instruction.row.operands, &.{ 0xFC, 25, 9, 255, 255 }) and
            std.mem.startsWith(u8, scene_raw, &.{ 0x17, 14, 0x12, 1, 118, 0x1C, 1, 8 })) break true;
    } else false;
    const toran_phase = if (motion != null) toranDeparturePhase(scene_raw) else null;
    const gregminster_phase = if (motion != null) gregminsterReturnPhase(scene_raw) else null;
    const toran_deck = motion != null and std.mem.startsWith(u8, scene_raw, &.{ 3, 0xFF, 0xFD, 0, 0x10, 40, 47 });
    const fortress_return = for (graph.instructions) |instruction| {
        if (instruction.row.op == 0x45 and std.mem.startsWith(u8, data[instruction.row.pc..], &.{
            0x45, 16,   0x4B, 0, 16, 44,   0x45, 42, 0x4B, 0,    42,   27,   0x11, 1,    2,
            0x17, 1,    0x12, 1, 27, 0x1C, 1,    0,  50,   2,    0x18, 0x17, 7,    0x12, 1,
            35,   0x1C, 1,    0, 51, 2,    0x18, 3,  0xFF, 0xFD,
        })) break true;
    } else false;
    const reunion_prize: ?usize = if (entry_features.contains(.party_reunion) and !motion.?.interaction) find: {
        const tail = &.{ 9, 0x25, 0x40, 0x49, 0x3E, 0x49, 0xFE, 2, 0x0C, 0x46, 0x0A, 5, 0x2F, 0x82, 0xFC, 0x43, 8, 0, 0xFD, 0xFC, 0xFD };
        for (graph.instructions) |instruction| {
            if (std.mem.startsWith(u8, data[instruction.row.pc..], tail)) break :find instruction.row.pc;
        }
        break :find null;
    } else null;
    const query_permissions: field_queries.Permissions = .{
        .funds = entry_features.contains(.checks_funds),
        .story = entry_features.contains(.story_choice),
    };
    const actor_movement = ActorMovement{
        .data = data,
        .graph = graph,
        .entity_index = index,
        .motion = if (motion) |*ctx| ctx else null,
        .cast = temporary orelse inventory_cast,
        .tier_departure = tier_departure,
        .hero_choice = hero_choice,
    };
    const room_staging = choreography.Room{
        .village_choreography = village_choreography,
        .founding_council = founding_council,
        .gregminster_inn = gregminster_inn,
        .forest_map_room = forest_map_room,
        .teo_duel = teo_duel,
        .rematch = rematch,
        .toran_muster = toran_muster,
    };
    const cast_staging: choreography.Cast = if (motion) |ctx| .{
        .recruit = ctx.recruit_conversation,
        .ordinary = ctx.ordinary_cast_scene,
        .keyaki = room_graph.has(.keyaki),
        .rikon = room_graph.has(.rikon),
        .chest = room_graph.staged_chest,
        .challenge = room_graph.guarded_choices == .challenge,
        .kirinji_reward = entry_features.contains(.kirinji_reward),
    } else .{};
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    var targets = std.AutoHashMap(usize, void).init(allocator);
    defer targets.deinit();
    for (graph.instructions) |instruction| {
        if (isFieldBranch(instruction.row.op)) for (instruction.successors) |pc| try targets.put(pc, {});
    }
    var indices = std.AutoHashMap(usize, usize).init(allocator);
    defer indices.deinit();
    var fixups: std.ArrayList(BranchFixup) = .empty;
    defer fixups.deinit(allocator);
    var transitions: std.ArrayList(usize) = .empty;
    defer transitions.deinit(allocator);
    var text_writer = graph_text.Writer{
        .allocator = allocator,
        .pool = dialogue,
        .resident_speaker = options.resident_speaker,
        .room = room,
        .program = id,
        .point = point,
        .commands = &cmds,
        .anchors = &anchors,
    };
    var last_choice: ?usize = null;
    var pending_grant: ?struct { item: u8, command_index: usize, message: ?[]const u8 = null } = null;
    var failed_grant: ?struct { pc: usize, message: []const u8 } = null;
    for (graph.instructions, 0..) |instruction, i| {
        if (cmds.items.len > 512) return error.UnsupportedScript;
        const row = instruction.row;
        const args = row.operands;
        if (motion) |ctx| if (ctx.trace) |trace| trace.locate("lower_instruction", index, row.pc, row.op);
        // The complete VZ1 graph is checked at admission. Keep only
        // its explicit waits and terminal marker, not overlay playback.
        if (room_graph.has(.vz1_delay_only) and row.op != 0x0A and row.op != 0xFD) continue;
        try indices.put(row.pc, cmds.items.len);
        const is_target = targets.contains(row.pc);
        if (row.op == 0x3A and motion != null and releasesRecruitedActor(graph, i, room_graph.party_ids)) {
            const actor = initializerActor(motion.?.entities, args[0]) orelse return error.UnsupportedScript;
            if (actor != index) return error.UnsupportedScript;
            var release = command(.release_actor);
            release.set(.actor, try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ room, actor, motion.?.entities[actor].id }));
            try cmds.append(allocator, release);
            continue;
        }
        // The Antei room fingerprint includes Vincent's complete staging stream.
        // Keep temporary cast choreography out of the persistent party.
        if (vincent_meal and switch (row.op) {
            0, 7, 0x11, 0x32, 0x33, 0x36...0x38, 0x3B => true,
            0x41 => args[0] == 0x52 or args[0] == 0x39,
            else => false,
        }) continue;
        // The following council meeting releases Viktor from the forced list.
        if (row.op == 0x4A and (founding_council or (room_graph.has(.later_castle))) and
            row.pc >= 5 and std.mem.startsWith(u8, data[row.pc - 5 ..], &.{ 0x41, 0x48, 9, 230, 16, 0x4A, 1, 35 }))
        {
            try cmds.append(allocator, try auxiliaryPartyCommand(args));
            continue;
        }
        if (!is_target and room_staging.omits(index, instruction)) continue;
        if (reunion_prize) |pc| {
            if (row.pc == pc) {
                var grant = command(.chest_grant);
                grant.set(.item_name, bindings.get(0x3E) orelse return error.UnsupportedScript);
                grant.set(.failure_target, 0);
                grant.set(.flag, try storyFlagTyped(allocator, 0x25, 0x40));
                try cmds.append(allocator, grant);
                const message = try internBodyText(allocator, dialogue.texts, room, try acquisitionTokens(allocator, motion.?.main_body, 0x3E));
                try appendBoxDialogue(allocator, &cmds, &anchors, id, message, null, null);
                try appendReplyTiming(allocator, &cmds, .{ .wait = true, .ticks = 5 });
                try cmds.append(allocator, command(.end_stream));
                break;
            }
        }
        if (!is_target and cast_staging.omits(index, row)) continue;
        if (is_target) {
            if (text_writer.queued != 0) return error.UnsupportedScript;
            try cmds.append(allocator, command(.label));
        }
        // The hall packet has no banquet cast tracks or camera pan. Keep the original
        // dialogue branches, party dismissal, fades and transfer at their source positions.
        if (toran_banquet and switch (row.op) {
            7, 0x11, 0x32, 0x33, 0x36, 0x3B, 0x41 => true,
            else => false,
        }) continue;
        if (toran_night) {
            const ctx = motion.?;
            switch (row.op) {
                7, 0x11, 0x3A => {
                    const actor = try toranNightActorName(allocator, room, ctx.entities, args[0]);
                    var cmd = command(if (row.op == 0x11) .actor_transition else .place_actor);
                    cmd.set(.actor, actor);
                    if (row.op == 0x11) {
                        cmd.set(.transition, try toranFacing(ctx.main_body, args[1]));
                    } else if (row.op == 0x3A) {
                        cmd.set(.x, 0xFE * 8);
                        cmd.set(.y, 0xFE * 8);
                    } else switch (args[1]) {
                        1 => cmd.set(.x, @as(i32, args[2]) * 8),
                        2 => cmd.set(.y, @as(i32, args[2]) * 8),
                        else => return error.UnsupportedScript,
                    }
                    try cmds.append(allocator, cmd);
                    continue;
                },
                0x32 => {
                    const actor = try toranNightActorName(allocator, room, ctx.entities, args[0]);
                    const track = try std.fmt.allocPrint(allocator, "{s}_track_{x}", .{ program_id, row.pc });
                    try queueActorTrack(allocator, ctx.tracks.?, &cmds, track, actor, args);
                    continue;
                },
                0x33 => {
                    try cmds.append(allocator, command(.wait_tracks));
                    continue;
                },
                0x41 => continue, // The room music selector is exported by the audio compiler.
                else => {},
            }
        }
        if (toran_welcome_hall and switch (index) {
            5, 13 => row.op == 0x11 or row.op == 0x43,
            41, 42 => row.op == 0x43,
            50 => row.op == 0x41 or row.op == 0x40,
            else => false,
        }) continue;
        // In the pinned opening composition these writes and movement
        // queues stage the source cast but do not appear in the packet.
        if (gregminster_opening and switch (index) {
            2, 7, 9, 11, 13, 15, 17, 19, 21, 23 => row.op == 0,
            5, 25, 26, 30, 33, 35 => row.op == 0x32 or row.op == 0x33,
            37 => switch (row.op) {
                0, 0x11, 0x1F, 0x32, 0x33, 0x34, 0x39, 0x3A, 0x41 => true,
                else => false,
            },
            39, 42, 43, 44 => switch (row.op) {
                6, 7, 8, 0x11, 0x32...0x34, 0x36...0x3B => true,
                else => false,
            },
            else => false,
        }) continue;
        // The house's bounded scripts retain dialogue, story, fades and
        // Hero alignment. Temporary actors, tracks and camera remain source-only.
        if (room_graph.has(.warriors_house) and !is_target and switch (index) {
            0, 9 => switch (row.op) {
                7, 0x11, 0x32, 0x33, 0x41, 0x42 => true,
                else => false,
            },
            1 => row.op == 0x11,
            3, 5, 11, 13 => switch (row.op) {
                7, 8, 0x11, 0x30...0x33, 0x41 => true,
                else => false,
            },
            10 => switch (row.op) {
                0x11, 0x33, 0x36...0x38, 0x3B => true,
                else => false,
            },
            else => false,
        }) continue;
        if (motion) |*ctx| {
            if (try lowerSceneryDevice(allocator, data, room, program_id, index, ctx, instruction, is_target, &cmds)) continue;
        }
        if (room_graph.scenery_scene == .kwanda_resolution and switch (row.op) {
            7, 0x32, 0x33 => index == 2 or index == 9,
            0x0F, 0x3E => index == 6,
            0x11 => index == 7,
            8, 0x36...0x38, 0x3B, 0x4D => index == 9,
            0x2A, 0x2B, 0x41 => true,
            else => false,
        }) continue;
        if (motion) |ctx| if (room_graph.scenery_scene == .fortress_intro and !ctx.interaction and switch (row.op) {
            0x11 => index == 1 or index == 4,
            0x33, 0x36, 0x37, 0x38, 0x3B => index == 4,
            0x41 => (index == 1 and args[0] == 0x30) or (index == 4 and args[0] == 0x4E),
            else => false,
        }) continue;
        if (motion != null and std.mem.eql(u8, room, "vb6_room_0") and !is_target and
            row.op == 0x41 and row.pc == 0x348BC and std.mem.startsWith(u8, data[row.pc..], &.{ 0x41, 0x6C, 3, 1, 3, 30, 0xFD }) and
            (try catalog_reader.vhalf(motion.?.main_body, items.main_base, 0x80171C2C + 2 * 0x6C)) == 0x0445) continue;
        // The reference keeps the greeting but not its temporary cast.
        if (forest_greeting and !is_target and switch (row.op) {
            0x11, 0x30...0x33, 0x36...0x38, 0x3A, 0x3B => true,
            else => false,
        }) continue;
        if (room_graph.scenery_scene == .vault_entrance and index == 3 and (row.op == 0x32 or row.op == 0x33)) continue;
        if (room_graph.scenery_scene == .teien_gate and switch (index) {
            // Preserve the dialogue and waits without replaying the omitted
            // temporary cast, actor release, or world mode request.
            0 => switch (row.op) {
                7, 0x11, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3B => true,
                else => false,
            },
            1 => row.op == 0 or row.op == 0x3A,
            3, 16, 17 => row.op == 0x42 and std.mem.eql(u8, args, &.{12}),
            18, 20...23 => row.op == 0x11 or row.op == 0x0E,
            19 => row.op == 0 and std.mem.eql(u8, args, &.{ 0, 6, 10, 16, 3 }),
            else => false,
        }) continue;
        if (motion) |*ctx| {
            if (room_graph.scenery_scene == .castle_relocation and !ctx.interaction and
                try lowerCastleRelocation(allocator, data, room, index, ctx, instruction, &cmds)) continue;
        }
        if (room_graph.scenery_scene == .shasarazade_arrival and index == 1 and (row.op == 0x11 or row.op == 0x32 or row.op == 0x33)) continue;
        if (motion) |*ctx| {
            if (room_graph.scenery_scene == .prison_doors and
                try lowerPrisonDoor(allocator, data, ctx.section, row, &cmds)) continue;
        }
        // The reference keeps Rockland's dialogue, story writes and Hero
        // alignments, not its actor and scenery choreography.
        const rockland_mansion = room_graph.scenery_scene == .rockland_mansion;
        if ((rockland_script or rockland_mansion) and !is_target and switch (row.op) {
            7, 8, 0x0F, 0x11, 0x30...0x34, 0x36...0x3B, 0x41, 0x4D, 0x4F => true,
            0, 6 => rockland_mansion and (index == 11 or index == 13 or index == 14),
            else => false,
        }) continue;
        if (std.mem.eql(u8, room, "va2_room_0") and index == 21 and row.op == 8 and
            graph.instructions[0].row.pc == 0x2649C and std.mem.startsWith(u8, data[0x264A4..], &.{ 8, 0, 12, 8, 3, 27, 0x0A, 15, 8, 1, 27, 8, 2, 12, 0x0A, 10, 9, 7, 2, 0xFD })) continue;
        // The source's guard movement is not part of the exported reply.
        if (std.mem.eql(u8, room, "vaa_room_2") and !is_target and
            row.op == 6 and (row.pc == 0x50FA9 or row.pc == 0x50FBF) and
            std.mem.eql(u8, args, &.{ 1, 0x80, 2, 4 })) continue;
        // The palace audience keeps its dialogue, delays, story
        // mutation and valid Hero placements, not the staged actor VM.
        if (palace_audience and !is_target and switch (row.op) {
            7 => args[0] != 0x80,
            8, 0x11, 0x1D, 0x32, 0x33, 0x34, 0x39, 0x3A, 0x41, 0x4D => true,
            else => false,
        }) continue;
        if (tea and index == 0 and i == 0 and row.op == 0 and std.mem.eql(u8, args, &.{ 0, 6, 10, 19, 1 })) continue;
        // In the pinned program spans the reference preserves explicit
        // Hero placement but projects out cast choreography and staging.
        if (tea_scene and switch (row.op) {
            7 => args[0] != 0x80,
            0x0F, 0x11, 0x26, 0x32, 0x33, 0x41, 0x42 => true,
            else => false,
        }) continue;
        if (motion) |ctx| if (ctx.seifu_sequence) |phase| {
            if (switch (row.op) {
                0x07, 0x11, 0x32, 0x33, 0x3A, 0x4D => true,
                0x36, 0x37, 0x38, 0x3B => phase == .entrance,
                0x41 => phase == .bandit_reply and i == 0,
                else => false,
            }) continue;
        };
        if (failed_grant) |failure| {
            if (row.pc == failure.pc) try appendBoxDialogue(allocator, &cmds, &anchors, id, failure.message, null, null);
        }
        // The reference retains dialogue, story writes and the handoff, but
        // not these source presentation requests.
        if ((island or island_reply) and !is_target and switch (row.op) {
            0x06, 0x08, 0x11, 0x19, 0x1A, 0x1B, 0x30, 0x31, 0x32, 0x33, 0x3A, 0x4D, 0x4F => true,
            0x07 => args[0] != 0x80 or island_reply or std.mem.eql(u8, args, &.{ 0x80, 1, 14 }) or std.mem.eql(u8, args, &.{ 0x80, 2, 13 }),
            0x41 => args[0] == 7 or args[0] == 0x9D or args[0] == 0x9E,
            0x42 => args[0] == 0x11 or args[0] == 0x12 or args[0] == 0x14,
            0x47 => std.mem.eql(u8, args, &.{ 0xFF, 9 }),
            else => false,
        }) continue;
        if (island_delay and (row.op == 0x11 or row.op == 0x41)) continue;
        if ((island_door or town == .kalekka_door) and row.op == 0x41) continue;
        if (row.op == 0x41 and (palace_door or ending_battle and (args[0] == 0x4C or args[0] == 0x1D))) continue;
        if (palace_return and ((row.op == 6 and i == 0) or (row.op == 7 and std.mem.eql(u8, args, &.{ 0, 0, 0 })))) continue;
        if (dragon_flight and (row.op == 0x11 or row.op == 0x1A)) continue;
        if (dragon_recruit and row.op == 0x3A and std.mem.eql(u8, args, &.{3})) continue;
        if (dragon_door and (row.op == 0x11 or row.op == 0x42 or row.op == 0x0E)) continue;
        if ((dragon_return or dragon_flight or dragon_den_landing) and switch (row.op) {
            0x11, 0x1A, 0x1B, 0x30, 0x31, 0x32, 0x33 => true,
            7 => dragon_return and std.mem.eql(u8, args, &.{ 0x80, 3, 0xF5 }),
            else => false,
        }) continue;
        if (seek_landing and switch (row.op) {
            0x1B, 0x30, 0x31, 0x32, 0x33, 0x34, 0x38, 0x3B => true,
            else => false,
        }) continue;
        if ((council_reset or ceremony_choice) and switch (row.op) {
            0x20 => std.mem.eql(u8, args, &.{0xFF}) and (i == 0 or ceremony_choice),
            0x41 => args[0] == 6 or args[0] == 0xFA or args[0] == 0x48,
            0x11 => std.mem.eql(u8, args, &.{ 0, 3 }),
            else => false,
        }) continue;
        if (council_sendoff and switch (row.op) {
            0x20 => ceremony_sendoff and i == 0 and std.mem.eql(u8, args, &.{0xFF}),
            0x2A, 0x2B => true,
            0x41 => args[0] == 0x56,
            0x11 => std.mem.eql(u8, args, &.{ 14, 2 }),
            else => false,
        }) continue;
        if (council_return and switch (row.op) {
            0x32, 0x33 => true,
            0x11 => args[0] == 7 and args[1] <= 1,
            0x41 => args[0] == 8 or args[0] == 0x28,
            0x42 => args[0] == 20,
            else => false,
        }) continue;
        if (toran_phase != null and switch (row.op) {
            0x11 => true,
            0x08, 0x33, 0x36, 0x38, 0x3B, 0x4D => toran_phase == .fight,
            0x2A, 0x2B, 0x30, 0x31 => toran_phase == .reply,
            0x41 => (toran_phase == .reply and args[0] == 0x2A) or (toran_phase == .depart and args[0] == 6),
            0x43 => toran_phase == .reply and std.mem.eql(u8, args, &.{ 0xFF, 3 }),
            else => false,
        }) continue;
        if (ruined_council and switch (row.op) {
            7, 0x11, 0x26, 0x30, 0x31, 0x32, 0x33, 0x34, 0x39, 0x3A, 0x4D => true,
            0x41 => args[0] == 0xEB or args[0] == 0x8B or args[0] == 0x88 or args[0] == 3,
            0x42 => args[0] == 0x17 or args[0] == 0x18 or args[0] == 0x14,
            else => false,
        }) continue;
        if (capital_battle and (row.op == 0x32 or row.op == 0x33)) continue;
        const placement_scene = callback_scene == .late_village_arrival or callback_scene == .tigerwolf_entry or callback_scene == .tigerwolf_terrace or
            (callback_scene == .seek_rescue and std.mem.eql(u8, args, &.{ 0x80, 1, 24 })) or
            (callback_scene == .siege_arrival and std.mem.eql(u8, args, &.{ 0x80, 1, 23 }));
        if (placement_scene and row.op == 7 and args.len == 3 and args[0] == 0x80 and args[1] == 1) {
            const tail = data[instruction.end..];
            if (is_target or tail.len < 4 or !std.mem.startsWith(u8, tail, &.{ 7, 0x80, 2 })) return error.UnsupportedScript;
            try appendGraphHeroPlacement(allocator, motion.?.grid, &cmds, args[2], tail[3]);
            continue;
        }
        if (callback_scene == .tigerwolf_terrace and row.op == 0xFD) {
            if (!std.mem.startsWith(u8, sourceTail(data, graph.instructions[0].row.pc + 0x79), &.{ 0x10, 23, 37 })) return error.UnsupportedScript;
            try appendGraphHeroPlacement(allocator, motion.?.grid, &cmds, 23, 37);
        }
        if (callback_scene == .siege_actor_move and row.op == 7 and std.mem.eql(u8, args, &.{ 3, 1, 22 })) {
            if (!std.mem.startsWith(u8, data[instruction.end..], &.{ 7, 3, 2, 57, 0xFD })) return error.UnsupportedScript;
            try appendManorPlacement(allocator, &cmds, room, motion.?.entities, 3, 22, 57);
            continue;
        }
        if (callback_scene == .gregminster_muster and row.op == 0x32 and args[0] == 0x80) {
            const ctx = motion orelse return error.UnsupportedScript;
            if (ctx.entities.len != 21 or !std.mem.eql(u8, args, &.{ 0x80, 0, 20, 5 })) return error.UnsupportedScript;
            const stage = sourceTail(data, ctx.entities[14].stream_offsets[2]);
            if (!gregminsterMusterStage(stage)) return error.UnsupportedScript;
            const x = stage[4];
            const y = stage[8] - args[2];
            const target = ctx.grid.nearestWalkable(x, y) orelse return error.UnsupportedRoom;
            if (target.x != @as(i64, x) * 8 or target.y != @as(i64, y) * 8) return error.UnsupportedRoom;
            try appendHeroAlignment(allocator, &cmds, target);
            continue;
        }
        if (callback_scene == .warriors_hix and (row.op == 0x11 or row.op == 0x32) and args[0] == 0x80) {
            if (row.op == 0x32) {
                try appendHeroTrack(allocator, motion.?.tracks orelse return error.UnsupportedScript, &cmds, program_id, row);
            } else {
                var turn = command(.actor_transition);
                turn.set(.actor, "hero");
                turn.set(.transition, try toranFacing(motion.?.main_body, args[1]));
                try cmds.append(allocator, turn);
            }
            continue;
        }
        if (callback_scenes.moraviaRecruit(callback_scene) and (row.op == 0x32 or row.op == 0x33 or row.op == 7)) {
            if (row.op == 0x33) {
                try cmds.append(allocator, command(.wait_tracks));
                continue;
            }
            const ctx = motion.?;
            if (initializerActor(ctx.entities, args[0]) != index) return error.UnsupportedScript;
            const actor = try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ room, index, ctx.entities[index].id });
            if (row.op == 0x32) {
                const track_id = try std.fmt.allocPrint(allocator, "{s}_exit_{x}", .{ program_id, row.pc });
                try queueActorTrack(allocator, ctx.tracks orelse return error.UnsupportedScript, &cmds, track_id, actor, args);
            } else {
                if (args[2] != 0xFE or (args[1] != 1 and args[1] != 2)) return error.UnsupportedScript;
                if (args[1] == 1) {
                    if (!std.mem.startsWith(u8, data[instruction.end..], &.{ 7, args[0], 2, 0xFE })) return error.UnsupportedScript;
                    var park = command(.place_actor);
                    park.set(.actor, actor);
                    park.set(.x, @as(i32, args[2]) * 8);
                    park.set(.y, @as(i32, args[2]) * 8);
                    try cmds.append(allocator, park);
                }
            }
            continue;
        }
        if (callback_scenes.omitsInstruction(callback_scene, instruction, is_target)) continue;
        if (galleryExitPrefix(scene_raw) and (row.op == 0x32 or row.op == 0x33) and !is_target) continue;
        if ((hall_depart or hall_arrival) and !is_target and switch (row.op) {
            7, 0x11, 0x30, 0x31, 0x32, 0x33 => true,
            0x41 => args[0] == 0x4E or (hall_depart and args[0] == 0xF1),
            0x40 => hall_depart and args[0] == 0xFE,
            0x0F => hall_depart and (args[0] == 1 or args[0] == 2),
            0x3D => hall_depart and hallDepartureCallback(instruction),
            else => false,
        }) continue;
        if ((kaku_meg or kaku_stagehand) and switch (row.op) {
            0x00, 0x11, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3A, 0x3B => true,
            else => false,
        }) continue;
        if (palace_flight and row.op == 7 and args[0] == 0x80 and
            std.mem.startsWith(u8, scene_raw, &.{ 7, 0x80, 1, 138, 7, 0x80, 2, 2 }))
        {
            if (i == 0 and row.pc != 0x4FC90) {
                const ctx = motion orelse return error.UnsupportedScript;
                const landing = ctx.grid.nearestWalkable(138, 2) orelse return error.UnsupportedRoom;
                if (landing.x != 1104 or landing.y != 16) return error.UnsupportedRoom;
                var place = command(.place_hero);
                place.set(.x, @intCast(landing.x));
                place.set(.y, @intCast(landing.y));
                try cmds.append(allocator, place);
            }
            continue;
        }
        if (palace_flight and switch (row.op) {
            0x06, 0x11, 0x1A, 0x1B, 0x32, 0x33, 0x3A => true,
            7 => args[0] != 0x80,
            0x41 => args[0] == 6 or args[0] == 7 or args[0] == 0x98 or args[0] == 0xAE or args[0] == 0x11,
            0x42 => args[0] == 0x14,
            0x47 => std.mem.eql(u8, args, &.{ 0xFF, 9 }),
            else => false,
        }) continue;
        if (ruined_dock_exit and row.op == 0x41) continue;
        if (ruined_dock and switch (row.op) {
            7, 0x11, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3A, 0x3B => true,
            else => false,
        }) continue;
        if (kaku_boarding and row.op == 0x32) {
            const ctx = motion orelse return error.UnsupportedScript;
            try appendKakuBoardingTrack(allocator, ctx.tracks orelse return error.UnsupportedScript, &cmds, room, program_id, args);
            continue;
        }
        if (kaku_boarding and row.op == 0x33) {
            try cmds.append(allocator, command(.wait_tracks));
            continue;
        }
        if ((dock_intro or dock_rescue or dock_staging or dock_dialogue or boarding_choice) and switch (row.op) {
            0x00, 0x11, 0x32, 0x33, 0x34, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B => true,
            0x20 => dock_intro and std.mem.eql(u8, args, &.{0xFF}),
            0x41 => dock_rescue and args[0] == 0x50,
            0x42 => dock_rescue and args[0] == 0x14,
            else => false,
        }) continue;
        if (gregminster_phase != null and switch (row.op) {
            0x32, 0x33, 0x36, 0x37, 0x38, 0x39, 0x3B, 0x4D => true,
            0x41 => gregminster_phase == .fight and (args[0] == 0x19 or args[0] == 7),
            else => false,
        }) continue;
        if (valeria_return and !is_target and switch (row.op) {
            0x11, 0x32, 0x33, 0x34, 0x39, 0x3A => true,
            0x42 => args[0] == 5 or args[0] == 6,
            else => false,
        }) continue;
        if ((fortress or fortress_return) and !is_target and switch (row.op) {
            0x00, 0x08, 0x11, 0x32, 0x33 => true,
            7 => fortress and (std.mem.eql(u8, args, &.{ 0x80, 1, 23 }) or std.mem.eql(u8, args, &.{ 0x80, 2, 48 })),
            0x41 => args[0] == 0x32 or args[0] == 0x25,
            else => false,
        }) continue;
        if (town.omits(row, is_target)) continue;
        if (motion) |ctx| if (ctx.fade_placement) |placement| {
            const first_offset = row.pc -| placement.first;
            const second_offset = row.pc -| placement.second;
            if ((row.pc >= placement.first and (first_offset <= 10 or first_offset == 12)) or
                (row.pc >= placement.second and second_offset <= 17))
            {
                if (is_target) return error.UnsupportedScript;
                if (row.pc == placement.second + 8) {
                    const x = @as(i64, placement.x) * 8;
                    const y = @as(i64, placement.y) * 8;
                    const walkable = ctx.grid.nearestWalkable(placement.x, placement.y) orelse return error.UnsupportedScript;
                    if (walkable.x != x or walkable.y != y) return error.UnsupportedScript;
                    var place = command(.place_hero);
                    place.set(.x, @intCast(x));
                    place.set(.y, @intCast(y));
                    try cmds.append(allocator, place);
                }
                continue;
            }
        };
        if (motion) |ctx| if (ctx.party_departure) |departure| {
            if (row.pc >= departure.cleanup and row.pc <= departure.leave) {
                if (is_target) return error.UnsupportedScript;
                if (row.pc == departure.leave) {
                    var leave = command(.party_leave);
                    leave.set(.character, departure.member);
                    try cmds.append(allocator, leave);
                }
                continue;
            }
        };
        if (motion) |ctx| if (ctx.gate_swap_pc) |pc| {
            if (row.pc >= pc and row.pc - pc <= 8) {
                if (is_target) return error.UnsupportedScript;
                continue;
            }
        };
        if (std.mem.eql(u8, room, "va1_room_7") and sonyaDialogueReply(scene_raw) and
            (row.op == 0x11 or row.op == 0x16)) continue;
        if (seika_school) {
            // The room qualifier checks the complete scene span. Cast,
            // choreography and music requests are retained as source only.
            switch (row.op) {
                0, 8, 0x11, 0x30...0x34, 0x36...0x3B, 0x41 => continue,
                7 => if (row.pc != 0x210AB) continue else {
                    const tail = data[instruction.end..];
                    try appendGraphHeroPlacement(allocator, motion.?.grid, &cmds, args[2], tail[3]);
                    continue;
                },
                else => {},
            }
        }
        switch (row.op) {
            // Box selection, pad waits and byte labels are projected onto
            // the canonical box lifecycle and source-PC targets.
            0x01, 0x02, 0x0C, 0x18, 0xF8...0xFC => {},
            0xF0, 0xFE, 0xFF => {
                if (callback_scene == .manor_rune and (row.op == 0xFE or row.op == 0xFF)) continue;
                if (callback_scene == .warriors_hix and row.op == 0xFF and is_target) continue;
                if (room_graph.has(.later_castle) and row.op == 0xFE and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x17, 0x80, 0x12, 1, 8, 0x1C })) continue;
                if (room_graph.has(.hideout_raid) and row.op != 0xF0 and is_target) continue;
                if (room_graph.has(.manor_inn) and row.op == 0xFE and is_target and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0B, 2, 0x12, 0, 15 })) continue;
                if (room_graph.has(.mansion_reunion) and ((row.op == 0xFE and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0A, 5, 0x17, 0x80 })) or
                    (row.op == 0xFF and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x33, 0x24, 3 })) or
                    (row.op != 0xF0 and is_target))) continue;
                if (!is_target or (!entry_features.contains(.checks_funds) and (row.op == 0xF0 or temporary == null))) return error.UnsupportedScript;
            },
            0x3D => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (alternate_dice and i < 2) continue;
                if (dragon_return and instruction.callback == .castle_tier and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x2F, 4, 0xFB, 0xFC, 0xF9 })) continue;
                if (instruction.callback == .actor_side) {
                    if (!ctx.interaction or !callback_scenes.moraviaRecruit(callback_scene) or initializerActor(ctx.entities, args[1]) != index) return error.UnsupportedScript;
                    continue;
                }
                if (instruction.callback == .toran_cast or instruction.callback == .party_member or
                    instruction.callback == .party_full or instruction.callback == .recruit_dead) continue;
                if (room_graph.hydra_return != null and !ctx.interaction and instruction.callback == .cursor_only and !is_target) continue;
                if (ctx.count_join) |join| if (row.pc == join.callback and !is_target) continue;
                if (i + 1 >= graph.instructions.len or !query_permissions.allows(graph.instructions[i + 1].binary_query)) return error.UnsupportedScript;
            },
            0x00, 0x11, 0x32, 0x33, 0x3A => switch (try actor_movement.classify(i, is_target)) {
                .omit => {},
                .play_hero_track => |tracks| try appendHeroTrack(allocator, tracks, &cmds, program_id, row),
            },
            0x34 => if (!(motion != null and ((room_graph.has(.manor_recruit) and !motion.?.interaction and std.mem.eql(u8, args, &.{0xFF})) or
                (room_graph.has(.hideout_raid) and ((args.len == 5 and std.mem.eql(u8, args, &.{ 1, 2, 0xFF, 0, 0 })) or
                    (args.len == 9 and args[0] == 2 and args[1] == 2 and args[5] == 1) or
                    (args.len == 13 and args[0] == 3 and args[1] == 2 and args[5] == 1 and args[9] == 35))) or
                (room_graph.hydra_return != null and std.mem.eql(u8, args, &.{ 2, 35, 0, 19, 35, 17, 0, 19, 35 })) or
                (room_graph.has(.manor_inn) and std.mem.eql(u8, args, &.{ 3, 2, 3, 6, 12, 1, 1, 6, 18, 35, 1, 9, 18 })))))
            {
                if (temporary == null or row.pc != temporary.?.place_pc or is_target) return error.UnsupportedScript;
            },
            0x3B, 0x36, 0x39 => {
                // The legacy council dialogue does not instantiate or
                // dispose the temporary party descriptors it names.
                const ctx = motion orelse return error.UnsupportedScript;
                if (room_graph.has(.later_castle) and !is_target) {
                    if (row.op == 0x3B and (std.mem.eql(u8, args, &.{ 1, 8 }) or std.mem.eql(u8, args, &.{ 3, 8, 17, 21 }))) continue;
                    if (row.op == 0x36 and i != 0 and graph.instructions[i - 1].row.op == 0x3B and
                        graph.instructions[i - 1].end == row.pc) continue;
                    if (row.op == 0x39 and std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 29, 1 })) continue;
                }
                if (room_graph.has(.hideout_raid) and !is_target) {
                    if (row.op == 0x3B and (std.mem.eql(u8, args, &.{ 4, 8, 2, 1, 35 }) or
                        std.mem.eql(u8, args, &.{ 3, 8, 2, 1 })) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{0x34})) continue;
                    if (row.op == 0x39) continue;
                }
                if (room_graph.has(.manor_recruit) and !ctx.interaction) {
                    if (row.op == 0x3B and !is_target and std.mem.eql(u8, args, &.{ 5, 8, 2, 1, 35, 30 }) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{ 0x34, 0xFF })) continue;
                    if (row.op == 0x39 and (std.mem.startsWith(u8, data[instruction.end..], &.{0x30}) or
                        std.mem.startsWith(u8, data[instruction.end..], &.{ 0x3A, 3 }))) continue;
                }
                if (room_graph.has(.night_inn) and !ctx.interaction and row.op == 0x3B and
                    std.mem.eql(u8, args, &.{ 5, 8, 2, 1, 35, 109 }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x36, 0x33 })) continue;
                if (room_graph.has(.manor_inn) and !is_target) {
                    if (row.op == 0x3B and std.mem.eql(u8, args, &.{ 4, 8, 2, 1, 35 }) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{0x34})) continue;
                    if (row.op == 0x39 and std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 13 })) continue;
                }
                if (room_graph.hydra_return != null and !ctx.interaction and row.op == 0x39 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x30, 7, 0x80 })) continue;
                if (inventory_cast) |cast| {
                    if (((row.op == 0x3B and row.pc == cast.order_pc) or (row.op == 0x36 and row.pc == cast.place_pc)) and
                        !is_target) continue;
                }
                if (temporary) |cast| {
                    if ((row.op == 0x3B and row.pc == cast.order_pc and !is_target) or
                        (row.op == 0x36 and scripted != null and row.pc == cast.place_pc and !is_target) or
                        (row.op == 0x39 and row.pc == cast.release_pc and i != 0 and graph.instructions[i - 1].row.op == 0x33 and
                            graph.instructions[i - 1].end == row.pc and !is_target)) continue;
                    if (row.op == 0x39 and scripted != null and row.pc == cast.release_pc and i != 0 and
                        graph.instructions[i - 1].row.op == 7 and graph.instructions[i - 1].end == row.pc and !is_target) continue;
                }
                if (room_graph.has(.town_performance) and !is_target) {
                    if (row.op == 0x3B and std.mem.eql(u8, args, &.{ 3, 8, 2, 4 }) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{0x36})) continue;
                    if (row.op == 0x36 and i != 0 and graph.instructions[i - 1].row.op == 0x3B and
                        graph.instructions[i - 1].end == row.pc) continue;
                    if (row.op == 0x39 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x11, 0x80, 2, 0x41 })) continue;
                }
                if (room_graph.has(.castle_muster) and !is_target and
                    ((row.op == 0x3B and std.mem.eql(u8, args, &.{ 5, 8, 2, 4, 35, 14 }) and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x36, 0x33 })) or
                        (row.op == 0x36 and i != 0 and graph.instructions[i - 1].row.op == 0x3B))) continue;
                if (!entry_features.contains(.council) and !entry_features.contains(.audience) and !room_graph.has(.night_inn)) return error.UnsupportedScript;
                if (row.op == 0x3B) {
                    if (args.len < 2 or args.len > 7 or args[0] != args.len - 1 or
                        !std.mem.startsWith(u8, data[instruction.end..], &.{ 0x36, 0x33 })) return error.UnsupportedScript;
                    var slots: [256]bool = @splat(false);
                    for (args[1..]) |member| {
                        if (member >= room_graph.party_ids.len or room_graph.party_ids[member] == null or slots[member]) return error.UnsupportedScript;
                        slots[member] = true;
                    }
                } else if (row.op == 0x36) {
                    if (i == 0 or graph.instructions[i - 1].row.op != 0x3B or
                        graph.instructions[i - 1].end != row.pc or is_target) return error.UnsupportedScript;
                } else {
                    if (row.pc == 0 or data[row.pc - 1] != 0x24 or
                        !std.mem.startsWith(u8, data[instruction.end..], &.{9})) return error.UnsupportedScript;
                    for (graph.instructions[0..i]) |earlier| {
                        if (earlier.row.op == 0x3B) break;
                    } else return error.UnsupportedScript;
                }
            },
            0x37, 0x38 => {
                if (motion != null and (room_graph.has(.later_castle) or room_graph.has(.castle_muster) or room_graph.has(.town_performance) or room_graph.has(.night_inn) or (entry_features.contains(.audience) and motion.?.interaction)) and !is_target) {
                    const paired = if (row.op == 0x37) std.mem.startsWith(u8, data[instruction.end..], &.{0x38}) else i != 0 and graph.instructions[i - 1].row.op == 0x37 and graph.instructions[i - 1].end == row.pc;
                    if (paired) continue;
                }
                if (scripted) |arrival| {
                    if (row.op == 0x38 and arrival.cast != null and row.pc + 3 == arrival.warp_pc and !is_target) continue;
                }
                const cast = inventory_cast orelse return error.UnsupportedScript;
                if (row.pc != cast.release_pc + @as(usize, row.op - 0x37) or is_target) return error.UnsupportedScript;
            },
            0x50 => {
                if (args.len != 2 or args[0] > 1) return error.UnsupportedScript;
                if (!(motion != null and ((entry_features.contains(.gift) and args[0] == 0) or
                    (room_graph.has(.rikon) and index == 2 and std.mem.eql(u8, args, &.{ 1, 0xB0 })) or
                    (callback_scene == .astral_reward and std.mem.eql(u8, args, &.{ 0, 0x54 })) or
                    (callback_scene == .kimberly_letter and std.mem.eql(u8, args, &.{ 1, 0x5A })) or
                    (entry_features.contains(.kirinji_reward) and std.mem.eql(u8, args, &.{ 0, 0xAF })) or
                    (forest_map_room and index == 7 and std.mem.eql(u8, args, &.{ 0, 0x52 })) or
                    (callback_scene == .fortress_flight and std.mem.eql(u8, args, &.{ 1, 0x59 })) or
                    (callback_scene == .dragon_grass and std.mem.eql(u8, args, &.{ 0, 0x59 })) or
                    (room_graph.flagged_scene == .vault_reward and std.mem.eql(u8, args, &.{ 0, 0x56 })) or
                    (room_graph.has(.later_castle) and args[0] == 0 and (args[1] == 0x57 or args[1] == 0x5A)) or
                    (room_graph.has(.palace_library) and motion.?.interaction and std.mem.eql(u8, args, &.{ 1, 0x54 })) or
                    (room_graph.has(.night_inn) and !motion.?.interaction and std.mem.eql(u8, args, &.{ 1, 0xB1 })) or
                    (room_graph.has(.manor_inn) and !motion.?.interaction and std.mem.eql(u8, args, &.{ 1, 0xAF })) or
                    (room_graph.scenery_scene == .castle_relocation and index == 11 and std.mem.eql(u8, args, &.{ 0, 0xB2 })) or
                    (room_graph.has(.hideout_raid) and (std.mem.eql(u8, args, &.{ 0, 0xB1 }) or std.mem.eql(u8, args, &.{ 0, 0x55 }))) or
                    (motion.?.count_reward != null and row.pc == motion.?.count_reward.? + 8 and !is_target))))
                {
                    const cast = inventory_cast orelse return error.UnsupportedScript;
                    if (row.pc <= cast.place_pc or row.pc >= cast.release_pc) return error.UnsupportedScript;
                }
                try appendInventoryEdit(allocator, &cmds, bindings, args[1], if (args[0] == 0) "give" else "take");
            },
            0x07 => {
                if (callback_scene == .mina_dance or callback_scene == .kimberly_letter) {
                    // Only the Hero's visible placement is part of these two scenes.
                    if (args[0] != 0x80) continue;
                    if (is_target) return error.UnsupportedScript;
                    const cell = try pairedPlacement(graph, i, &targets) orelse continue;
                    if (callback_scene == .kimberly_letter and cell.x == 0xFE and cell.y == 0xFE) continue;
                    try appendGraphHeroPlacement(allocator, motion.?.grid, &cmds, cell.x, cell.y);
                    continue;
                }
                if (keyaki_night and std.mem.eql(u8, args, &.{ 0x80, 1, 51 }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 7, 0x80, 2, 10 }))
                {
                    try appendGraphHeroPlacement(allocator, motion.?.grid, &cmds, 51, 10);
                    continue;
                }
                if (palace_audience and args.len == 3 and args[0] == 0x80) {
                    const ctx = motion orelse return error.UnsupportedScript;
                    const cell = try pairedPlacement(graph, i, &targets) orelse continue;
                    if (cell.x >= ctx.grid.width or cell.y >= ctx.grid.height or ctx.grid.cells[@as(usize, cell.y) * ctx.grid.width + cell.x] != 1) continue;
                    try appendGraphHeroPlacement(allocator, ctx.grid, &cmds, cell.x, cell.y);
                    continue;
                }
                if (callback_scene == .manor_reposition or callback_scenes.manorRuneResidentPlacement(callback_scene, args)) {
                    const ctx = motion orelse return error.UnsupportedScript;
                    if (args.len != 3 or args[0] >= 3) return error.UnsupportedScript;
                    const cell = try pairedPlacement(graph, i, &targets) orelse continue;
                    try appendManorPlacement(allocator, &cmds, room, ctx.entities, args[0], cell.x, cell.y);
                    continue;
                }
                if ((callback_scene == .manor_rune or callback_scene == .manor_ted_choice) and
                    (std.mem.eql(u8, args, &.{ 0x80, 1, 10 }) or std.mem.eql(u8, args, &.{ 0x80, 2, 11 })))
                {
                    if (args[1] == 2) continue;
                    const ctx = motion orelse return error.UnsupportedScript;
                    if (!std.mem.startsWith(u8, data[instruction.end..], &.{ 7, 0x80, 2, 11 }) or
                        ctx.grid.width <= 10 or ctx.grid.height <= 11 or ctx.grid.cells[11 * ctx.grid.width + 10] != 1) return error.UnsupportedScript;
                    var place = command(.place_hero);
                    place.set(.x, 80);
                    place.set(.y, 88);
                    try cmds.append(allocator, place);
                    continue;
                }
                if (room_graph.flagged_scene == .scripted_battle and
                    (std.mem.eql(u8, args, &.{ 0, 1, 41 }) or std.mem.eql(u8, args, &.{ 0, 2, 11 }))) continue;
                if (room_graph.has(.later_castle) and args.len == 3 and args[0] >= 10 and args[0] <= 15 and
                    (args[1] == 1 or args[1] == 2)) continue;
                if (room_graph.has(.capital_departure) and args.len >= 2 and
                    ((args.len == 2 and (args[0] == 9 or args[0] == 10) and args[1] == 5) or
                        (args.len == 3 and ((args[0] == 6 and (args[1] == 1 or args[1] == 2)) or
                            ((args[0] == 9 or args[0] == 10) and args[1] == 3 and args[2] == 10) or
                            ((args[0] == 1 or args[0] == 9 or args[0] == 10) and (args[1] == 1 or args[1] == 2) and args[2] == 255))))) continue;
                if (room_graph.has(.checkpoint_departure) and args.len == 3 and
                    (args[0] == 18 or args[0] == 19) and (args[1] == 1 or args[1] == 2)) continue;
                if (room_graph.has(.castle_muster) and !is_target and
                    ((args.len == 3 and args[0] >= 2 and args[0] <= 10 and (args[1] == 1 or args[1] == 2)) or
                        std.mem.eql(u8, args, &.{ 0x11, 4, 0, 0x1F, 0x46 }))) continue;
                if (room_graph.has(.hideout_raid) and args.len == 3 and !is_target) {
                    if (args[0] < 16 and args[1] == 0 and args[2] == 0) continue;
                    if (std.mem.eql(u8, args, &.{ 0x80, 2, 0xFF })) continue;
                }
                if (room_graph.hydra_return != null and !motion.?.interaction and !is_target) {
                    if (args.len == 2 and args[0] < 16 and args[1] == 5) continue;
                    if (args.len == 3 and args[0] < 16 and args[1] == 3 and (args[2] == 5 or args[2] == 9 or args[2] >= 0xEB)) continue;
                    if (std.mem.eql(u8, args, &.{ 0x80, 1, 200 }) and std.mem.startsWith(u8, data[instruction.end..], &.{ 7, 0x80, 2, 32 })) continue;
                    if (std.mem.eql(u8, args, &.{ 0x80, 2, 32 }) and row.pc >= 4 and
                        std.mem.eql(u8, data[row.pc - 4 .. row.pc], &.{ 7, 0x80, 1, 200 })) continue;
                }
                if (room_graph.has(.manor_inn) and args.len == 3 and
                    ((args[0] < 5 and args[1] == 0 and args[2] == 0) or
                        (args[0] == 0x42 and ((args[1] == 1 and args[2] == 6) or (args[1] == 2 and args[2] == 15))))) continue;
                if (room_graph.has(.night_inn) and args.len == 3 and args[0] < 6 and
                    ((args[1] == 0 and args[2] == 0) or (args[1] == 3 and args[2] >= 0xDD))) continue;
                if (room_graph.has(.mansion_reunion) and args.len == 3 and args[1] == 0 and args[2] == 0 and
                    args[0] < 5 and !is_target) continue;
                if (motion != null and (room_graph.has(.mansion_reunion) or room_graph.has(.night_inn) or room_graph.has(.manor_inn) or room_graph.hydra_return != null or room_graph.has(.hideout_raid)) and args.len == 3 and args[0] == 0x80 and args[1] <= 2 and args[1] >= 1) {
                    const cell = try pairedPlacement(graph, i, &targets) orelse continue;
                    try cmds.append(allocator, .from(.{ .kind = .place_hero, .x = @as(i32, cell.x) * 8, .y = @as(i32, cell.y) * 8 }));
                    continue;
                }
                if (room_graph.has(.palace_library) and !motion.?.interaction and
                    std.mem.eql(u8, args, &.{ 9, 0, 0 }) and
                    (std.mem.startsWith(u8, data[instruction.end..], &.{ 7, 9, 1 }) or
                        std.mem.startsWith(u8, data[instruction.end..], &.{ 0x41, 0xAE }))) continue;
                if (room_graph.has(.manor_recruit) and !motion.?.interaction and args.len == 3 and args[0] < 0x40) {
                    if (args[1] == 1 and row.pc != 0 and
                        (std.mem.startsWith(u8, data[row.pc - 1 ..], &.{ 3, 7, 1, 1, 26, 7, 1, 2, 8 }) or
                            (row.pc >= 8 and std.mem.eql(u8, data[row.pc - 8 .. row.pc], &.{ 7, 1, 1, 26, 7, 1, 2, 8 }) and std.mem.eql(u8, args, &.{ 0, 1, 27 }))))
                    {
                        const tail = sourceTail(data, instruction.end);
                        if (tail.len < 4 or !std.mem.startsWith(u8, tail, &.{ 7, args[0], 2 })) return error.UnsupportedScript;
                        try appendManorPlacement(allocator, &cmds, room, motion.?.entities, args[0], args[2], tail[3]);
                    }
                    if (args[1] == 0 and args[2] == 0) continue;
                }
                if (scripted != null and scripted.?.cast != null and args.len == 3 and args[2] == 0xFE and !is_target) {
                    const cast = scripted.?.cast.?;
                    if (row.pc > cast.place_pc and row.pc < cast.release_pc) {
                        if (args[1] == 1 and (args[0] == 0 or (args[0] >= 0x40 and args[0] < 0x44)) and
                            std.mem.startsWith(u8, data[instruction.end..], &.{ 7, 0, 2, 0xFE })) continue;
                        if (args[1] == 2 and args[0] == 0 and i != 0 and graph.instructions[i - 1].row.op == 7 and
                            graph.instructions[i - 1].end == row.pc) continue;
                    }
                }
                // Legacy Python projects static actor positioning out of
                // these scenes. Require a complete, contiguous X/Y pair,
                // not the Hero or party-descriptor forms.
                if (motion == null or args.len != 3 or args[0] >= 0x40) return error.UnsupportedScript;
                if (entry_features.contains(.party_reunion) and reunion_prize != null and args[1] == 0 and args[2] == 0) continue;
                _ = try pairedPlacement(graph, i, &targets);
            },
            0x4B => {
                const ctx = &(motion orelse return error.UnsupportedScript);
                if (kobold_village and index == 10 and row.pc == 0x356C2 and std.mem.eql(u8, args, &.{ 0, 21, 22 })) {
                    try appendPartyLoadAndGrowth(allocator, &cmds, args, room_graph.party_ids);
                    continue;
                }
                if (rematch and index == 3 and args.len == 3 and args[0] == 0 and
                    (args[1] == 48 or args[1] == 49) and args[2] == 28)
                {
                    try appendPartyLoadAndGrowth(allocator, &cmds, args, room_graph.party_ids);
                    continue;
                }
                const scene_join = if (callback_scene) |scene| switch (scene) {
                    .mina_dance => std.mem.eql(u8, args, &.{ 0, 61, 13 }),
                    .kouan_rescue => std.mem.eql(u8, args, &.{ 0, 30, 17 }) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{ 0x4A, 0, 30 }),
                    .scouting_recruit => std.mem.eql(u8, args, &.{ 0, 91, 20 }),
                    else => false,
                } else false;
                if (scene_join or
                    (gregminster_opening and index == 37 and row.pc == 0x3B827 and std.mem.eql(u8, args, &.{ 0, 35, 6 })) or
                    (toran_muster and index == 22 and std.mem.eql(u8, args, &.{ 0, 10, 47 })))
                {
                    try cmds.append(allocator, partyJoin(try partyMember(room_graph.party_ids, args[1]), args[2]));
                    continue;
                }
                if (founding_council and (row.pc == 0x4004C or row.pc == 0x40199) and std.mem.eql(u8, args, &.{ 0, 4, 14 })) {
                    try cmds.append(allocator, partyJoin("kirkis", args[2]));
                    continue;
                }
                if ((callback_scene == .fortress_recruit and std.mem.eql(u8, args, &.{ 0, 19, 18 })) or
                    (callback_scene == .warriors_tengaar and std.mem.eql(u8, args, &.{ 0, 33, 41 })))
                {
                    try appendPartyLoadAndGrowth(allocator, &cmds, args, room_graph.party_ids);
                    continue;
                }
                if (callback_scene == .palace_recruit_debug and std.mem.eql(u8, args, &.{ 0, 8, 95 })) {
                    const member = try partyMember(room_graph.party_ids, 8);
                    if (!std.mem.eql(u8, member, "hero")) return error.UnsupportedScript;
                    try cmds.append(allocator, partyJoin(member, 95));
                    continue;
                }
                if (room_graph.staged_chest == .reserve and index == 2 and std.mem.eql(u8, args, &.{ 0, 37, 39 })) {
                    try appendPartyLoadAndGrowth(allocator, &cmds, args, room_graph.party_ids);
                    continue;
                }
                if ((room_graph.guarded_choices == .challenge and index == 1 and !ctx.interaction and args.len == 3 and args[0] == 0) or
                    (room_graph.scenery_scene == .teien_gate and index == 1 and std.mem.eql(u8, args, &.{ 0, 66, 46 })))
                {
                    try cmds.append(allocator, partyJoin(try partyMember(room_graph.party_ids, args[1]), args[2]));
                    continue;
                }
                if (kaku_meg and std.mem.eql(u8, args, &.{ 0, 76, 15 })) {
                    try cmds.append(allocator, partyJoin(try partyMember(room_graph.party_ids, args[1]), args[2]));
                    continue;
                }
                if (valeria_return and std.mem.eql(u8, args, &.{ 1, 36, 2 })) {
                    if (valeria_recruit) {
                        var advance = command(.advance_character);
                        advance.set(.character, "valeria");
                        advance.set(.level_advances, 2);
                        advance.set(.add_hero_level, true);
                        try cmds.append(allocator, advance);
                    }
                    continue;
                }
                if (fortress_return and (std.mem.eql(u8, args, &.{ 0, 16, 44 }) or std.mem.eql(u8, args, &.{ 0, 42, 27 }))) {
                    try appendPartyLoadAndGrowth(allocator, &cmds, args, room_graph.party_ids);
                    continue;
                }
                if (harborCounterAlign(data, if (i + 1 < graph.instructions.len) graph.instructions[i + 1] else instruction)) continue;
                if (town == .harbor_workshop and (std.mem.eql(u8, args, &.{ 0, 5, 22 }) or std.mem.eql(u8, args, &.{ 0, 13, 26 })) and i > 0 and
                    graph.instructions[i - 1].row.op == 0x45 and std.mem.eql(u8, graph.instructions[i - 1].row.operands, args[1..2]))
                {
                    try appendPartyLoadAndGrowth(allocator, &cmds, args, room_graph.party_ids);
                    continue;
                }
                if (args.len == 3 and args[1] < room_graph.party_ids.len and i > 0 and
                    graph.instructions[i - 1].row.op == 0x45 and std.mem.eql(u8, graph.instructions[i - 1].row.operands, args[1..2]) and
                    ((std.mem.eql(u8, args, &.{ 0, 52, 34 }) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{ 0x24, 0x3A, 2, 0x25, 0x2E, 0xFB })) or
                        (dragon_recruit and std.mem.eql(u8, args, &.{ 0, 55, 36 }) and
                            std.mem.startsWith(u8, data[instruction.end..], &.{ 0x24, 0x3A, 3, 0x25, 0x2E, 0xFB })) or
                        (callback_scene == .castle_rescue_recruit and std.mem.eql(u8, args, &.{ 0, 107, 47 }) and
                            std.mem.startsWith(u8, data[instruction.end..], &.{ 0x24, 0x3A, 9, 0x25, 0x2E, 0xFB }))))
                {
                    try cmds.append(allocator, partyJoin(try partyMember(room_graph.party_ids, args[1]), args[2]));
                    continue;
                }
                if (room_graph.has(.castle_muster) and (std.mem.eql(u8, args, &.{ 0, 9, 11 }) or std.mem.eql(u8, args, &.{ 0, 75, 15 })) and
                    i != 0 and graph.instructions[i - 1].end == row.pc and graph.instructions[i - 1].row.op == 0x45 and
                    std.mem.eql(u8, graph.instructions[i - 1].row.operands, args[1..2]))
                {
                    try appendPartyLoadAndGrowth(allocator, &cmds, args, room_graph.party_ids);
                    continue;
                }
                if (room_graph.has(.hideout_raid) and std.mem.eql(u8, args, &.{ 0, 109, 5 })) {
                    try cmds.append(allocator, partyJoin("odessa", 5));
                    continue;
                }
                if (room_graph.has(.manor_recruit) and args.len == 3 and args[0] == 0 and args[1] < room_graph.party_ids.len and i != 0 and !is_target) {
                    const prior = graph.instructions[i - 1];
                    if (prior.row.op == 0x45 and prior.end == row.pc and std.mem.eql(u8, prior.row.operands, args[1..2])) {
                        var cmd = command(if (ctx.interaction) .advance_character else .party_join);
                        cmd.set(.character, try partyMember(room_graph.party_ids, args[1]));
                        if (args[2] != 0) cmd.set(.level_advances, args[2]);
                        try cmds.append(allocator, cmd);
                        continue;
                    }
                }
                if (ctx.count_join) |join| {
                    if (row.pc == join.join and !is_target) {
                        try cmds.append(allocator, partyJoin(try partyMember(room_graph.party_ids, join.member), args[2]));
                        continue;
                    }
                }
                if (ctx.slot_join) |join| {
                    if (row.pc == join.pc + 2 and !is_target) {
                        const member = try partyMember(room_graph.party_ids, join.member);
                        try cmds.append(allocator, partyJoin(member, args[2]));
                        continue;
                    }
                }
                if (!inn and !is_target) if (reserveRecruit(graph, i, room_graph.party_ids)) |member| {
                    var advance = command(.advance_character);
                    advance.set(.character, member);
                    advance.set(.level_advances, args[2]);
                    advance.set(.add_hero_level, true);
                    try cmds.append(allocator, advance);
                    continue;
                };
                if (!fixedGrowthJoin(graph, i, ctx, is_target)) {
                    try cmds.append(allocator, try fixedCharacterGrowth(args, room_graph.party_ids));
                    continue;
                }
                if (ctx.reserve_growth_pc == row.pc) {
                    try appendPartyLoadAndGrowth(allocator, &cmds, args, room_graph.party_ids);
                    continue;
                }
                const member = try partyMember(room_graph.party_ids, args[1]);
                try cmds.append(allocator, partyJoin(member, if (args[2] == 0) null else args[2]));
            },
            0x1F => {
                if (required_member) |member| {
                    if (args.len != 1 or args[0] != @intFromBool(callback_scene == .lorimar_reply)) return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, .party_load, try partyMember(room_graph.party_ids, member));
                    continue;
                }
                if (flik_council and std.mem.eql(u8, args, &.{ 0xFF, 35 })) {
                    try appendPartyChange(allocator, &cmds, .party_load, try partyMember(room_graph.party_ids, 35));
                    continue;
                }
                if (founding_council and (index == 3 or index == 6 or index == 13) and args.len == 2 and args[0] == 0xFF) {
                    try appendPartyChange(allocator, &cmds, .party_load, try partyMember(room_graph.party_ids, args[1]));
                    continue;
                }
                if (callback_scene == .gregminster_muster and args.len == 2 and args[0] == 0xFF and
                    (args[1] == 35 or args[1] == 17))
                {
                    try appendPartyChange(allocator, &cmds, .party_load, try partyMember(room_graph.party_ids, args[1]));
                    continue;
                }
                if (ruined_dock and std.mem.eql(u8, args, &.{0}) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x4B, 0, 32, 9 }))
                {
                    try appendPartyChange(allocator, &cmds, .party_load, "tai_ho");
                    continue;
                }
                if (valeria_return and std.mem.eql(u8, args, &.{0})) {
                    if (valeria_recruit) try appendPartyChange(allocator, &cmds, .party_load, "valeria");
                    continue;
                }
                if (room_graph.has(.later_castle) and args.len == 2 and args[0] == 0xFF and
                    (args[1] == 15 or args[1] == 17 or args[1] == 21 or args[1] == 23 or args[1] == 35))
                {
                    if (antidoteMusterSite(data, row.pc, 2, 8))
                        try appendPartyChange(allocator, &cmds, .party_load, try partyMember(room_graph.party_ids, args[1]));
                    continue;
                }
                if (room_graph.has(.capital_departure) and std.mem.eql(u8, args, &.{0}) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x4A, 0, 35 })) continue;
                if (room_graph.has(.castle_muster) and args[0] <= 1 and !is_target) continue;
                if (room_graph.has(.hideout_raid) and args.len == 1 and !is_target) {
                    if (args[0] == 1 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x4B, 0, 109, 5 })) continue;
                    if (args[0] == 2 and std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 24, 32 })) {
                        try appendPartyChange(allocator, &cmds, .party_join, "viktor");
                        continue;
                    }
                }
                if (reunion_prize != null and args.len == 1 and args[0] <= 3 and !is_target) {
                    const members = [_][]const u8{ "ted", "gremio", "cleo", "pahn" };
                    try appendPartyChange(allocator, &cmds, .party_join, members[args[0]]);
                    continue;
                }
                const ctx = motion orelse return error.UnsupportedScript;
                if (room_graph.has(.harbor_briefing) and !ctx.interaction and args.len == 2 and args[0] == 0xFF and
                    (args[1] == 15 or args[1] == 23)) continue;
                if (ctx.count_join) |join| {
                    if ((row.pc == join.control + 4 or row.pc == join.control + 5 or row.pc == join.alternate) and !is_target) continue;
                }
                const join = ctx.slot_join orelse return error.UnsupportedScript;
                if (row.pc != join.pc or is_target) return error.UnsupportedScript;
                var mark = command(.recruit_mark_loaded);
                mark.set(.index, @intCast(join.member));
                try cmds.append(allocator, mark);
            },
            0x4A => {
                if (motion) |ctx| {
                    if (valeria_return and !valeria_recruit and std.mem.eql(u8, args, &.{ 0, 36 })) continue;
                    if (room_graph.has(.later_castle)) {
                        if (std.mem.eql(u8, args, &.{ 1, 35 })) continue;
                        if (args[0] == 0 and switch (args[1]) {
                            15, 17, 21, 23, 35 => true,
                            else => false,
                        }) {
                            const muster = (args[1] == 17 or args[1] == 35) and i >= 2 and
                                graph.instructions[i - 1].row.op == 0x1F and
                                std.mem.eql(u8, graph.instructions[i - 1].row.operands, &.{ 0xFF, args[1] }) and
                                antidoteMusterSite(data, row.pc, 5, 11);
                            if (!muster and !(flik_council and args[1] == 35)) continue;
                        }
                    }
                    if (room_graph.has(.capital_departure) and std.mem.eql(u8, args, &.{ 0, 35 })) continue;
                    if (room_graph.has(.castle_muster) and !is_target and
                        (std.mem.eql(u8, args, &.{ 0, 36 }) or std.mem.eql(u8, args, &.{ 0, 35 }))) continue;
                    if (room_graph.has(.harbor_briefing) and !ctx.interaction and (std.mem.eql(u8, args, &.{ 0, 23 }) or std.mem.eql(u8, args, &.{ 0, 15 }))) continue;
                }
                try cmds.append(allocator, try auxiliaryPartyCommand(args));
            },
            0x4C => {
                if (args[0] <= 1) {
                    try cmds.append(allocator, try fieldMoneyCommand(args));
                    continue;
                }
                const ctx = motion orelse return error.UnsupportedScript;
                if (callback_scene == .castle_founding and std.mem.eql(u8, args, &.{ 2, 0 })) {
                    try cmds.append(allocator, command(.party_restore));
                    continue;
                }
                if (tea_scene and index == 6 and row.pc == 0x22FB3 and std.mem.eql(u8, args, &.{ 2, 255 })) {
                    try cmds.append(allocator, command(.party_restore));
                    continue;
                }
                if (room_graph.has(.night_inn) and !ctx.interaction and std.mem.eql(u8, args, &.{ 2, 0xFF }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 9, 0x10, 0xFD }))
                {
                    try cmds.append(allocator, command(.party_restore));
                    continue;
                }
                if (room_graph.has(.dock_upgrade) and !ctx.interaction and std.mem.eql(u8, args, &.{ 2, 0 }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x45, 0xFF, 1, 0x45, 0xFF, 20, 0x45, 0xFF, 17, 0x20, 0xFF, 3, 0xFC })) continue;
                if (entry_features.contains(.town_recruit_scene) and !ctx.interaction and i == 1 and std.mem.eql(u8, args, &.{ 2, 0 })) continue;
                return error.UnsupportedScript;
            },
            0x10 => {
                const ctx = motion orelse return error.UnsupportedScript;
                const x = args[0];
                const y = args[1];
                if (x < ctx.grid.width and y < ctx.grid.height and ctx.grid.cells[@as(usize, y) * ctx.grid.width + x] == 1) {
                    try appendHeroAlignment(allocator, &cmds, .{ .x = @as(i64, x) * 8, .y = @as(i64, y) * 8 });
                }
            },
            0x03 => {
                if (region.saradyTeaContinuation(data, graph.instructions[0].row.pc, row.pc)) |continuation| {
                    if (instruction.successors.len != 1 or instruction.successors[0] != continuation) return error.UnsupportedScript;
                    var jump = command(.jump);
                    jump.set(.target, null);
                    try fixups.append(allocator, .{ .command_index = cmds.items.len, .source = .{ .target = continuation } });
                    try cmds.append(allocator, jump);
                    continue;
                }
                const ctx = motion orelse return error.UnsupportedScript;
                const teien_exit = room_graph.scenery_scene == .teien_gate and (index == 3 or index == 16 or index == 17) and
                    std.mem.eql(u8, args, &.{ 0xFB, 9, 46, 95 });
                const rikon_exit = room_graph.has(.rikon) and (index == 0 or index == 7) and std.mem.eql(u8, args, &.{ 0xFB, 10, 85, 15 });
                if (teien_exit or rikon_exit) {
                    const route = try handoffAt(room_graph.handoffs, row.pc);
                    const world = worldTransition(route.target.destination, @divExact(route.target.spawn.x, 8), @divExact(route.target.spawn.y, 8));
                    try transitions.append(allocator, cmds.items.len);
                    try cmds.append(allocator, world);
                    continue;
                }
                if (callback_scene == .hermitage_boat and std.mem.eql(u8, args, &.{ 0xFB, 10, 52, 85 })) {
                    const route = try handoffAt(room_graph.handoffs, row.pc);
                    const world = worldTransition(route.target.destination, @as(i64, args[2]) + 10, @as(i64, args[3]) + 8);
                    try transitions.append(allocator, cmds.items.len);
                    try cmds.append(allocator, world);
                    continue;
                }
                if ((boarding_choice or kaku_boarding) and args.len == 4 and std.mem.eql(u8, args[0..2], &.{ 0xFB, 9 })) {
                    const world = worldTransition(world_maps.Region.j.roomId(), args[2], args[3]);
                    try transitions.append(allocator, cmds.items.len);
                    try cmds.append(allocator, world);
                    continue;
                }
                if (ending_battle and endingBattleHandoff(data, instruction)) {
                    var battle = command(.battle);
                    battle.set(.battle, "ending:main");
                    battle.set(.defeat_ends_run, false);
                    try cmds.append(allocator, battle);
                    try cmds.append(allocator, command(.end_stream));
                    break;
                }
                if (room_graph.hydra_return) |arrival| if (std.mem.eql(u8, args, &.{ 0xFC, 12, 0, 29, 18 })) {
                    var battle = command(.battle);
                    battle.set(.battle, "vzv_dir_194d8_1");
                    battle.set(.defeat_ends_run, true);
                    try cmds.append(allocator, battle);
                    try appendHeroAlignment(allocator, &cmds, arrival);
                    try cmds.append(allocator, command(.end_stream));
                    break;
                };
                if (args[0] == 0xFD or (room_graph.has(.dock_upgrade) and std.mem.eql(u8, args, &.{ 0xFC, 26, 5, 0xFF, 0xFF }) and graphCeremonyReturn(data, row.pc))) {
                    var branch = command(.branch_castle_tier);
                    const branch_index = cmds.items.len;
                    try cmds.append(allocator, branch);
                    var tier_targets: std.ArrayList(u16) = .empty;
                    for (room_graph.handoffs) |handoff| {
                        if (handoff.pc != row.pc) continue;
                        try tier_targets.append(allocator, @intCast(cmds.items.len));
                        var transition = roomTransition(handoff.target.destination, handoff.target.spawn);
                        transition.set(.world_point, @intCast(handoff.point orelse return error.UnsupportedScript));
                        try cmds.append(allocator, transition);
                        try cmds.append(allocator, command(.end_stream));
                    }
                    switch (tier_targets.items.len) {
                        2 => try tier_targets.append(allocator, tier_targets.items[1]),
                        3 => branch.set(.parameter, 1),
                        else => return error.UnsupportedScript,
                    }
                    branch.set(.targets, tier_targets.items);
                    cmds.items[branch_index] = branch;
                    continue;
                }
                if (room_graph.has(.dock_upgrade) and std.mem.eql(u8, args, &.{ 0xFB, 9, 100, 75 }) and row.pc >= 2 and
                    std.mem.eql(u8, data[row.pc - 2 .. row.pc], &.{ 0x42, 0x0C }))
                {
                    const world = worldTransition("world_j", args[2], args[3]);
                    try transitions.append(allocator, cmds.items.len);
                    try cmds.append(allocator, world);
                    continue;
                }
                if (room_graph.has(.capital_departure) and std.mem.eql(u8, args, &.{ 0xFB, 9, 108, 20 }) and row.pc >= 2 and
                    std.mem.eql(u8, data[row.pc - 2 .. row.pc], &.{ 0x42, 0x0C }))
                {
                    const from_choice = for (graph.instructions[0..i]) |prior| {
                        if (prior.row.op == 0x2F) break true;
                    } else false;
                    const route = try handoffAt(room_graph.handoffs, row.pc);
                    const world = if (from_choice)
                        worldTransition(route.target.destination, args[2], args[3])
                    else
                        worldTransition(route.target.destination, @divExact(route.target.spawn.x, 8), @divExact(route.target.spawn.y, 8));
                    try transitions.append(allocator, cmds.items.len);
                    try cmds.append(allocator, world);
                    continue;
                }
                if (room_graph.has(.gate_reset) and !ctx.interaction and args[0] == 0xFE) {
                    try cmds.append(allocator, returnToWorld(.{ .x = args[1], .y = args[2] }));
                    continue;
                }
                if ((!ctx.interaction or toran_deck and args[0] == 0xFF) and (args[0] == 0xFF or args[0] == 0xFE) and
                    (std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) or
                        (gregminster_opening and (index == 43 or index == 44) and args[0] == 0xFF)))
                {
                    const retained: ?collision.Point = if (args[0] == 0xFE) .{ .x = args[1], .y = args[2] } else null;
                    try cmds.append(allocator, returnToWorld(retained));
                    continue;
                }
                for (room_graph.handoffs) |handoff| {
                    if (handoff.pc != row.pc) continue;
                    var transition = roomTransition(handoff.target.destination, handoff.target.spawn);
                    if (handoff.point) |point_index| transition.set(.world_point, @intCast(point_index));
                    if (handoff.world_entry) |entry| transition.set(.world_entry, entry);
                    const tier_exit = dragon_return or callback_scene == .qlon_release;
                    if (!tier_exit) try transitions.append(allocator, cmds.items.len);
                    try cmds.append(allocator, transition);
                    if (tier_exit) try cmds.append(allocator, command(.end_stream));
                    break;
                } else {
                    const point_handoff = entry_features.contains(.council) and args.len == 5 and args[0] == 0xFC;
                    const destination = if (point_handoff) args[2] else if (args.len == 3 and args[0] < 0x80) args[0] else return error.UnsupportedScript;
                    const grid = (try destinationGrid(allocator, data, destination)) orelse return error.UnsupportedRoom;
                    defer grid.deinit(allocator);
                    const spawn = if (scripted) |arrival| blk: {
                        if (row.pc != arrival.warp_pc) return error.UnsupportedScript;
                        break :blk arrival.point;
                    } else grid.nearestWalkable(args[args.len - 2], args[args.len - 1]) orelse return error.UnsupportedRoom;
                    const inn_reset = room_graph.has(.manor_inn) and manorInnReset(data, row.pc) and terminalSelfAlign(data, instruction, false);
                    if (destination == ctx.room_number and ((callback_scene == .fortress_recruit and std.mem.eql(u8, args, &.{ 2, 23, 23 })) or
                        (callback_scene == .lorimar_recruit and std.mem.eql(u8, args, &.{ 0, 35, 55 }))))
                    {
                        try appendHeroAlignment(allocator, &cmds, spawn);
                        try cmds.append(allocator, command(.end_stream));
                        continue;
                    }
                    if (destination == ctx.room_number and !vincent_meal and !toran_night and !(rockland_script and index == 22) and callback_scene != .siege_choice and callback_scene != .kirov_arrival and !constructorReload(data, classifier, graph, instruction) and
                        !(inn_reset and classifier != null) and
                        !(room_graph.has(.mansion_reunion) and mansionReload(data, graph, instruction)))
                    {
                        if (!terminalSelfAlign(data, instruction, ctx.interaction) and !inn_reset and !harborCounterAlign(data, instruction) and
                            !councilSentinelAlignment(data, instruction) and
                            !(ctx.room_number == 6 and councilRoomSixReset(data, instruction))) return error.UnsupportedScript;
                        try appendHeroAlignment(allocator, &cmds, spawn);
                        try cmds.append(allocator, command(.end_stream));
                        continue;
                    }
                    var transition = roomTransition(try siblingRoomId(allocator, room, destination), spawn);
                    if (point_handoff) transition.set(.world_point, args[1]);
                    if (vincent_meal) {
                        try cmds.append(allocator, transition);
                        try cmds.append(allocator, command(.end_stream));
                        continue;
                    }
                    try transitions.append(allocator, cmds.items.len);
                    try cmds.append(allocator, transition);
                }
            },
            0x0B, 0x17 => if (args[0] == 0x80) {
                text_writer.speaker = 0;
            },
            0x12 => text_writer.speaker = args[1],
            0x04, 0x1C => {
                const ref = try messages.Reference.fromRow(row);
                const message_record = try ref.englishRecord(data, record, main_body);
                const tokens = try decodeTextTokens(allocator, message_record.bytes, message_record.start);
                try text_writer.message(tokens, graph_text.feedsChoice(graph.instructions[i + 1 ..], &targets));
            },
            0x05 => {
                if (try text_writer.choice(args[1], if (inn) .inn else .ordinary)) |count| {
                    // These scenes display a choice without a subsequent script switch.
                    if (callback_scene != .castle_battle and !(room_graph.scenery_scene == .castle_relocation and index == 4) and
                        !(seika_school and row.pc == 0x21014)) last_choice = count;
                }
            },
            0x2F => {
                if ((dragon_return or callback_scene == .qlon_release) and i > 0 and graph.instructions[i - 1].callback == .castle_tier and
                    graph.instructions[i - 1].end == row.pc and instruction.successors.len == 4)
                {
                    if (text_writer.queued != 0 or last_choice != null) return error.UnsupportedScript;
                    const branch = command(.branch_castle_tier);
                    try fixups.append(allocator, .{ .command_index = cmds.items.len, .source = .{ .targets = instruction.successors[1..] } });
                    try cmds.append(allocator, branch);
                    continue;
                }
                if (pending_grant) |grant| {
                    if (!std.mem.eql(u8, args, &.{ 0x82, 0xFC }) or instruction.successors.len != 2 or
                        text_writer.queued != 0 or last_choice != null or instruction.successors[0] != instruction.end) return error.UnsupportedScript;
                    const failure = instruction.successors[0];
                    failed_grant = .{ .pc = failure, .message = grant.message orelse return error.UnsupportedScript };
                    try fixups.append(allocator, .{ .command_index = grant.command_index, .source = .{ .failure_target = failure } });
                    var jump = command(.jump);
                    jump.set(.target, null);
                    try fixups.append(allocator, .{ .command_index = cmds.items.len, .source = .{ .target = instruction.successors[1] } });
                    try cmds.append(allocator, jump);
                    pending_grant = null;
                    continue;
                }
                const full_party_check = i != 0 and motion != null and motion.?.count_join != null and
                    motion.?.count_join.?.callback == graph.instructions[i - 1].row.pc;
                var permissions = query_permissions;
                permissions.party_count = full_party_check or callback_scene == .warriors_hix;
                if (try field_queries.lower(allocator, graph, i, permissions)) |query| {
                    if (text_writer.queued != 0 or last_choice != null) return error.UnsupportedScript;
                    try fixups.append(allocator, .{ .command_index = cmds.items.len, .source = .{ .targets = query.destinations } });
                    try cmds.append(allocator, query.command);
                    continue;
                }
                const count = last_choice orelse return error.UnsupportedScript;
                const inn_arms = if (keyaki_night and std.mem.eql(u8, args, &.{ 0x82, 0xFC })) @as(usize, 2) else 3;
                if ((!inn and instruction.successors.len != count) or (inn and (count != 2 or instruction.successors.len != inn_arms))) return error.UnsupportedScript;
                last_choice = null;
                var branch = command(.branch_choice);
                const at = cmds.items.len;
                if (count == 2) {
                    branch.set(.target, null);
                    try fixups.append(allocator, .{ .command_index = at, .source = .{ .target = instruction.successors[1] } });
                } else {
                    try fixups.append(allocator, .{ .command_index = at, .source = .{ .targets = instruction.successors[1..count] } });
                }
                try cmds.append(allocator, branch);
                if (instruction.end != instruction.successors[0]) {
                    var jump = command(.jump);
                    jump.set(.target, null);
                    try fixups.append(allocator, .{ .command_index = cmds.items.len, .source = .{ .target = instruction.successors[0] } });
                    try cmds.append(allocator, jump);
                }
            },
            0x14, 0x23, 0x2D, 0x2E => {
                var jump = command(.jump);
                jump.set(.target, null);
                try fixups.append(allocator, .{ .command_index = cmds.items.len, .source = .{ .target = instruction.successors[0] } });
                try cmds.append(allocator, jump);
            },
            0x09, 0x29 => {
                if (args[1] == 0) return error.UnsupportedScript;
                if (motion != null and motion.?.crystal_gift == .grant_flag and row.op == 9 and
                    std.mem.eql(u8, args, &.{ 0x2F, 0x20 })) continue;
                try cmds.append(allocator, try storyFlagCommand(allocator, row));
            },
            0x49 => {
                const ctx = motion orelse return error.UnsupportedScript;
                const crystal = ctx.crystal_gift != null and args.len == 1 and (args[0] == 0x95 or args[0] == 0x96);
                if (args.len == 2 and args[0] == 0xFD and ((town == .kalekka_scroll and args[1] == 0xAD) or
                    (entry_features.contains(.placed_fade_recruit) and args[1] == 0x9B) or
                    (town == .kalekka_seeds and args[1] >= 0xA1 and args[1] <= 0xA3) or
                    (town == .harbor_trade and args[1] == scene_raw[4]) or
                    (args[1] == 0xAB and std.mem.startsWith(u8, scene_raw, &.{ 0x0B, 4, 0x12, 0, 86 }))))
                {
                    try appendInventoryEdit(allocator, &cmds, bindings, args[1], "take");
                } else if (args.len == 1 and pending_grant == null and (crystal or ((args[0] == 0x6C or
                    (args[0] == 0x6D and fortressChest(scene_raw)) or (town == .harbor_trade and args[0] + @as(u16, 1) == scene_raw[4])) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x49, 0xFE, 2, 0x0C, 0x46, 0x0A, 5, 0x2F, 0x82, 0xFC, 0x43, 8, 0, 0xFD, 0xFC, 0xFD }))))
                {
                    var grant = command(.chest_grant);
                    grant.set(.item_name, bindings.get(args[0]) orelse return error.UnsupportedScript);
                    grant.set(.failure_target, null);
                    if (crystal and ctx.crystal_gift == .grant_flag) grant.set(.flag, try storyFlagTyped(allocator, 0x2F, 0x20));
                    pending_grant = .{ .item = args[0], .command_index = cmds.items.len };
                    try cmds.append(allocator, grant);
                } else if (args.len == 1 and (args[0] == 0xFE or (args[0] == 0xFF and ctx.crystal_gift == .separate_flag)) and pending_grant != null) {
                    const grant = &pending_grant.?;
                    const message = try internBodyText(allocator, dialogue.texts, room, try acquisitionTokens(allocator, ctx.main_body, grant.item));
                    grant.message = message;
                    try appendBoxDialogue(allocator, &cmds, &anchors, id, message, null, null);
                } else return error.UnsupportedScript;
            },
            0x0A => try appendReplyTiming(allocator, &cmds, .{ .ticks = args[0] }),
            0x47 => try lowerFieldBattle(allocator, data, room, index, graph, i, &(motion orelse return error.UnsupportedScript), callback_scene, &cmds, &transitions),
            0x0E => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (!room_graph.has(.gate_reset) or ctx.interaction or row.pc < 6 or
                    !std.mem.eql(u8, data[row.pc - 6 .. row.pc - 5], &.{9}) or
                    !std.mem.eql(u8, data[row.pc - 3 .. row.pc], &.{ 0x11, 0x80, 0 }) or
                    !std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0A, 5, 3 }) or is_target) return error.UnsupportedScript;
            },
            0x24, 0x25 => try appendFade(allocator, &cmds, row.op == 0x24),
            0x45 => {
                if (room_graph.has(.later_castle) and args.len == 2 and args[0] == 0xFF and
                    (args[1] == 15 or args[1] == 23)) continue;
                if (motion != null and (room_graph.has(.capital_departure) or room_graph.has(.checkpoint_departure)) and args.len == 2 and
                    args[0] == 0xFF and (args[1] == 7 or args[1] == 17 or args[1] == 21 or args[1] == 27 or args[1] == 30)) continue;
                if (reunion_prize != null and std.mem.eql(u8, args, &.{ 0xFF, 6 })) continue;
                if (room_graph.has(.dock_upgrade) and !motion.?.interaction and args.len == 2 and
                    args[0] == 0xFF and (args[1] == 1 or args[1] == 20 or args[1] == 17)) continue;
                try cmds.append(allocator, try recruitFlagCommand(args));
            },
            0x46 => try appendReplyTiming(allocator, &cmds, .{ .wait = true }),
            // The shared HQ greeting request is validated against MAIN by
            // admission. The canonical packet does not emit its sound.
            0x41 => if (args[0] != 0x57 and !(motion != null and (args[0] == 0x96 or args[0] == 0x78))) {
                const ctx = motion orelse return error.UnsupportedScript;
                if (i == 0 and args[0] == 0x20 and std.mem.eql(u8, room, "vb5b1_room_1") and castleGateResetRequest(scene_raw, ctx.main_body)) continue;
                if (ctx.crystal_gift == .separate_flag and args[0] == 0x74) continue;
                if (room_graph.flagged_scene == .chest_with_battle and args[0] == 6 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x47, 0, 0xFD })) continue;
                if (room_graph.has(.later_castle) and switch (args[0]) {
                    6, 7, 8, 0x19, 0x20, 0x21, 0x28, 0x48, 0x4D, 0x50, 0xAF, 0xFA => true,
                    else => false,
                }) continue;
                if (room_graph.has(.capital_departure) and (args[0] == 7 or args[0] == 0x18 or args[0] == 0x19 or args[0] == 0x56 or args[0] == 0x8B)) continue;
                if (tier_departure and (args[0] == 0x19 or args[0] == 0xA5 or args[0] == 3 or args[0] == 8)) continue;
                if (entry_features.contains(.audience) and ((ctx.interaction and args[0] == 0x40 and std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})) or
                    (!ctx.interaction and args[0] == 0x35 and std.mem.startsWith(u8, data[instruction.end..], &.{3})))) continue;
                if (room_graph.has(.town_performance) and !is_target and
                    (args[0] == 7 or args[0] == 0x50 or args[0] == 0x36 or args[0] == 0x25 or (i == 0 and args[0] == 6))) continue;
                if (entry_features.contains(.party_reunion) and !ctx.interaction and args[0] == 0x25 and i == 1 and
                    graph.instructions[0].row.op == 0x24 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0A, 30, 3 })) continue;
                if (room_graph.has(.dock_upgrade) and !ctx.interaction and i == 0 and args[0] == 0x60 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 0xE7, 0x80, 0x32 })) continue;
                if (room_graph.has(.dock_upgrade) and !ctx.interaction and i == 0 and args[0] == 0x19 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0A, 0x19, 0x32 })) continue;
                if (room_graph.has(.manor_recruit) and !is_target and
                    (args[0] == 0x53 or args[0] == 0x4F or args[0] == 0x89 or args[0] == 0x85 or args[0] == 0x33 or args[0] == 7)) continue;
                if (room_graph.has(.mansion_reunion) and !ctx.interaction and !is_target and
                    (args[0] == 0x4A or args[0] == 6 or args[0] == 0x65)) continue;
                if (room_graph.has(.night_inn) and !is_target and (args[0] == 0x4D or args[0] == 0x64 or args[0] == 0x65)) continue;
                if (room_graph.has(.manor_inn) and (args[0] == 0x52 or args[0] == 6 or args[0] == 0x59 or args[0] == 0x53 or args[0] == 0x64)) continue;
                if (room_graph.has(.hideout_raid) and (args[0] == 6 or args[0] == 7 or args[0] == 0x4B or args[0] == 0x50 or args[0] == 0x61 or args[0] == 0x9C)) continue;
                if (room_graph.hydra_return != null and !ctx.interaction and switch (args[0]) {
                    3, 6, 0x4C, 0x5A, 0x67, 0x8B, 0x8C, 0x91, 0xDD...0xE4, 0xE6, 0xE8 => true,
                    else => false,
                }) continue;
                if (room_graph.has(.palace_library) and !ctx.interaction) {
                    const next = sourceTail(data, instruction.end);
                    if (args[0] == 0xAE and next.len >= 5 and next[0] == 0x0A and
                        (next[1] == 4 or next[1] == 10) and std.mem.startsWith(u8, next[2..], &.{ 0x41, 0x10, 3 })) continue;
                    if (args[0] == 0xAE and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x41, 0x10, 3 })) continue;
                    if (args[0] == 0x10 and std.mem.startsWith(u8, data[instruction.end..], &.{3})) continue;
                }
                if (entry_features.contains(.town_recruit_scene) and !ctx.interaction and args[0] == 0x65 and
                    i != 0 and graph.instructions[i - 1].row.op == 0x11 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0A, 0x19, 0x25 })) continue;
                if (scripted) |arrival| {
                    if (args[0] == 0x64 and (row.pc + 2 == arrival.warp_pc or row.pc + 7 == arrival.warp_pc)) continue;
                    if (args[0] == 0x73 and arrival.cast != null and row.pc > arrival.cast.?.place_pc and row.pc < arrival.cast.?.release_pc and
                        std.mem.startsWith(u8, data[instruction.end..], &.{ 7, 0, 1, 0xFE, 7, 0, 2, 0xFE })) continue;
                }
                if (ctx.slot_join != null and (args[0] == 7 or args[0] == 0x52 or args[0] == 0x33)) continue;
                if (entry_features.contains(.story_choice) and args[0] == 0xEF and row.pc >= 6 and
                    std.mem.eql(u8, data[row.pc - 6 .. row.pc], &.{ 0, 0, 3, 20, 20, 2 })) continue;
                if (room_graph.relocation) |relocation| {
                    if (entry_features.contains(.story_choice) and args[0] == 0xF3 and graphRelocationBody(data, instruction.end + 1, relocation)) continue;
                }
                const council_request = entry_features.contains(.council) and ((args[0] == 0x4D and row.pc >= 5 and isCouncilDismissal(data, row.pc - 5)) or
                    (args[0] == 0x50 and row.pc >= 3 and std.mem.eql(u8, data[row.pc - 3 .. row.pc], &.{ 0x11, 0x80, 2 })));
                const ceremony_request = ceremony and ((args[0] == 8 and graphCeremonyReturn(data, instruction.end)) or
                    (args[0] == 0x19 and i == 0 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0A, 0x19, 0x0B })) or
                    (room_graph.has(.counter) and args[0] == 2 and graphCounterReturn(data, instruction.end + 2)));
                if (!council_request and !ceremony_request) {
                    const departure = ctx.departure orelse return error.UnsupportedScript;
                    if (args[0] != 0xAF or row.pc != departure.request_pc) return error.UnsupportedScript;
                }
            },
            0x20 => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (gregminster_opening and index == 39 and std.mem.eql(u8, args, &.{0x6C})) {
                    try appendPartyChange(allocator, &cmds, .party_leave, "ted");
                    continue;
                }
                if (room_graph.has(.rikon) and index == 2 and args.len == 1 and (args[0] == 20 or args[0] == 67)) {
                    try appendPartyChange(allocator, &cmds, .party_leave, try partyMember(room_graph.party_ids, args[0]));
                    continue;
                }
                if (teo_duel and std.mem.eql(u8, args, &.{ 0xFE, 6 })) {
                    var leave = command(.party_leave);
                    leave.set(.character, try partyMember(room_graph.party_ids, 6));
                    leave.set(.value, 1);
                    try cmds.append(allocator, leave);
                    continue;
                }
                if (room_graph.has(.keyaki) and index == 5 and std.mem.eql(u8, args, &.{109})) {
                    try appendPartyChange(allocator, &cmds, .party_leave, "odessa");
                    continue;
                }
                if (room_graph.staged_chest == .neclord and index == 2 and std.mem.eql(u8, args, &.{35})) {
                    try appendPartyChange(allocator, &cmds, .party_leave, try partyMember(room_graph.party_ids, 35));
                    continue;
                }
                if (callback_scene == .krin_departure and std.mem.eql(u8, args, &.{15})) {
                    const member = try partyMember(room_graph.party_ids, 15);
                    if (!std.mem.eql(u8, member, "krin")) return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, .party_leave, member);
                    continue;
                }
                if (callback_scene == .bandit_intro and std.mem.eql(u8, args, &.{35})) {
                    try appendPartyChange(allocator, &cmds, .party_leave, try partyMember(room_graph.party_ids, 35));
                    continue;
                }
                if ((toran_banquet or callback_scene == .castle_founding or callback_scene == .gregminster_muster) and std.mem.eql(u8, args, &.{0xFF})) {
                    try cmds.append(allocator, command(.party_dismiss));
                    continue;
                }
                if (ctx.seifu_sequence == .ant_second and args.len == 2 and args[0] == 0xFC) {
                    try appendPartyChange(allocator, &cmds, .party_leave, try partyMember(room_graph.party_ids, args[1]));
                    continue;
                }
                if (callback_scene == .manor_rune and std.mem.eql(u8, args, &.{6})) {
                    try appendPartyChange(allocator, &cmds, .party_leave, try partyMember(room_graph.party_ids, 6));
                    continue;
                }
                if (callback_scene == .warriors_tengaar and std.mem.eql(u8, args, &.{35})) {
                    try appendPartyChange(allocator, &cmds, .party_leave, try partyMember(room_graph.party_ids, 35));
                    continue;
                }
                if (callback_scene == .fortress_leave and std.mem.eql(u8, args, &.{29})) {
                    var leave = command(.party_leave);
                    leave.set(.character, try partyMember(room_graph.party_ids, 29));
                    leave.set(.value, 1);
                    try cmds.append(allocator, leave);
                    continue;
                }
                if (callback_scene == .seek_farewell and std.mem.eql(u8, args, &.{7})) {
                    const member = try partyMember(room_graph.party_ids, 7);
                    if (!std.mem.eql(u8, member, "liukan")) return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, .party_leave, member);
                    continue;
                }
                if (ruined_council and std.mem.eql(u8, args, &.{17})) {
                    try appendPartyChange(allocator, &cmds, .party_leave, "flik");
                    continue;
                }
                if (room_graph.has(.later_castle)) {
                    if (args.len == 1 and args[0] == 0xFF) {
                        const tail = data[instruction.end..];
                        if (std.mem.startsWith(u8, tail, &.{ 0x1F, 0xFF, 35, 0x4A, 0, 35, 0x1F, 0xFF, 17, 0x4A, 0, 17 }) or
                            kasumi_briefing)
                            try cmds.append(allocator, command(.party_dismiss));
                        continue;
                    }
                    if (args.len == 1 and args[0] < room_graph.party_ids.len) {
                        if (room_graph.party_ids[args[0]]) |member| try appendPartyChange(allocator, &cmds, .party_leave, member);
                        continue;
                    }
                }
                if (room_graph.has(.capital_departure) and std.mem.eql(u8, args, &.{0xFF}) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x30, 7, 9, 3, 10 })) continue;
                if (room_graph.has(.castle_muster) and std.mem.eql(u8, args, &.{0xFD}) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x1F, 0, 0x1F, 1, 0x4A })) continue;
                if (room_graph.has(.mansion_reunion) and !ctx.interaction and std.mem.eql(u8, args, &.{ 0xFC, 108 })) {
                    try appendPartyChange(allocator, &cmds, .party_leave, "ted");
                    continue;
                }
                if (room_graph.has(.manor_recruit) and !ctx.interaction and args.len == 1 and args[0] < room_graph.party_ids.len and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x25, 9 }))
                {
                    try appendPartyChange(allocator, &cmds, .party_leave, try partyMember(room_graph.party_ids, args[0]));
                    continue;
                }
                if (room_graph.has(.dock_upgrade) and !ctx.interaction and std.mem.eql(u8, args, &.{0xFF}) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 3, 0xFC })) continue;
                if (entry_features.contains(.party_reunion) and ctx.interaction and args.len == 1) {
                    const member: []const u8 = switch (args[0]) {
                        1 => "cleo",
                        2 => "gremio",
                        6 => "pahn",
                        108 => "ted",
                        else => return error.UnsupportedScript,
                    };
                    try appendPartyChange(allocator, &cmds, .party_leave, member);
                } else if (!entry_features.contains(.council) or !isCouncilDismissal(data, row.pc)) return error.UnsupportedScript;
            },
            0x4F => {
                if (reunion_prize == null or !std.mem.eql(u8, args, &.{ 0, 23, 14 })) return error.UnsupportedScript;
            },
            0x2A => {
                if (room_graph.hydra_return != null and !motion.?.interaction) continue;
                if (!(entry_features.contains(.party_reunion) and !motion.?.interaction and
                    std.mem.startsWith(u8, data[instruction.end..], &.{3}))) return error.UnsupportedScript;
            },
            0x08, 0x2B, 0x48 => {
                if (room_graph.has(.later_castle) and row.op == 0x08 and args.len == 2 and args[0] <= 3 and args[1] == 5) continue;
                if (!(room_graph.hydra_return != null and !motion.?.interaction and !is_target and
                    ((row.op == 8 and args.len == 2 and (args[0] == 0 or args[0] == 2) and (args[1] == 6 or args[1] == 12)) or
                        (row.op == 0x2B and args.len == 0) or
                        (row.op == 0x48 and args.len == 1 and (args[0] == 2 or args[0] == 4 or args[0] == 16))))) return error.UnsupportedScript;
            },
            0x3C => {
                if (args.len == 1 and (callback_scene == .manor_ted_join and args[0] == 108 or
                    callback_scene == .manor_party_join and (args[0] == 6 or args[0] == 1)))
                {
                    const member = if (args[0] == 108) "ted" else try partyMember(room_graph.party_ids, args[0]);
                    try appendPartyChange(allocator, &cmds, .party_join, member);
                    continue;
                }
                if (!room_graph.has(.mansion_reunion) or args.len != 1 or is_target) return error.UnsupportedScript;
                const member: []const u8 = switch (args[0]) {
                    108 => "ted",
                    2 => "gremio",
                    else => return error.UnsupportedScript,
                };
                try appendPartyChange(allocator, &cmds, .party_join, member);
            },
            0x26, 0x2C, 0x4D => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (room_graph.flagged_scene == .moravia_chest and row.op == 0x4D and
                    (std.mem.eql(u8, args, &.{ 2, 0 }) or (args.len == 3 and args[0] == 3 and args[1] == 0 and args[2] <= 2))) continue;
                if (room_graph.has(.capital_departure) and row.op == 0x4D and
                    ((args.len == 2 and args[0] <= 2 and (args[1] == 4 or args[1] == 7)) or
                        (args.len == 3 and args[0] == 3 and args[1] == 7 and args[2] <= 11))) continue;
                if (room_graph.has(.hideout_raid) and !is_target) {
                    if (row.op == 0x26 and std.mem.eql(u8, args, &.{ 0, 0 })) continue;
                    if (row.op == 0x4D and ((args.len == 2 and args[0] == 2 and (args[1] == 14 or args[1] == 15)) or
                        (args.len == 3 and args[0] == 3 and (args[1] == 14 or args[1] == 15) and args[2] <= 7))) continue;
                }
                if (room_graph.has(.night_inn) and row.op == 0x26 and args.len == 2 and args[0] == 8 and
                    (args[1] == 5 or args[1] == 7 or args[1] == 9)) continue;
                if (room_graph.has(.manor_inn) and row.op == 0x26 and std.mem.eql(u8, args, &.{ 0, 1 })) continue;
                if (room_graph.hydra_return != null and !ctx.interaction and !is_target) {
                    if (row.op == 0x26 and std.mem.eql(u8, args, &.{ 0, 18 })) continue;
                    if (row.op == 0x4D and ((args.len == 2 and args[0] <= 2 and args[1] >= 6 and args[1] <= 9) or
                        (args.len == 3 and args[0] == 3 and args[1] >= 7 and args[1] <= 14 and args[2] < 16))) continue;
                }
                if (!room_graph.has(.mansion_reunion) or ctx.interaction or is_target) return error.UnsupportedScript;
                if (row.op == 0x26 and !(std.mem.eql(u8, args, &.{ 4, 0 }) or std.mem.eql(u8, args, &.{ 0, 18 }))) return error.UnsupportedScript;
                if (row.op == 0x4D and (args.len != 3 or args[0] != 3 or args[1] < 5 or args[1] > 10)) return error.UnsupportedScript;
            },
            0x06 => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (room_graph.has(.mansion_reunion) and args.len == 4 and args[0] == 1 and args[1] < 5 and args[2] <= 3 and !is_target) continue;
                if (!room_graph.has(.palace_library) or ctx.interaction or is_target or
                    !((args.len == 4 and args[0] == 1 and (args[1] == 9 or args[1] == 0x80)) or
                        (args.len == 7 and args[0] == 2 and args[1] == 0x80 and args[4] == 9))) return error.UnsupportedScript;
            },
            0x1E => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (!room_graph.has(.palace_library) or ctx.interaction or !std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 0, 8 })) return error.UnsupportedScript;
            },
            0x4E => {
                if (!kaku_boarding and (!dragon_flight or row.pc < 2 or !dragonTakeoff(data[row.pc - 2 ..]))) return error.UnsupportedScript;
                var action = command(.auto_route);
                action.set(.value, args[0]);
                try cmds.append(allocator, action);
            },
            0x42 => {
                if (required_member) |member| {
                    if (args[0] == 5 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x42, 6 })) continue;
                    if (args[0] != 6 or i == 0 or !std.mem.eql(u8, data[graph.instructions[i - 1].row.pc..row.pc], &.{ 0x42, 5 })) return error.UnsupportedScript;
                    var select = command(.party_select);
                    select.set(.parameter, 5);
                    select.set(.index, member);
                    select.setBytes(.required_party, try allocator.dupe(u8, &.{member}));
                    try cmds.append(allocator, select);
                    continue;
                }
                if (flik_council and args[0] == 5 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x42, 6 })) continue;
                if (flik_council and args[0] == 6 and row.pc >= 2 and std.mem.eql(u8, data[row.pc - 2 .. row.pc], &.{ 0x42, 5 })) {
                    var selector = command(.party_select);
                    selector.set(.parameter, 5);
                    try cmds.append(allocator, selector);
                    continue;
                }
                if (rematch and row.pc == 0xC728 and std.mem.eql(u8, args, &.{0x0F})) {
                    try cmds.append(allocator, command(.soul_eater_advance));
                    continue;
                }
                if (founding_council and index == 19 and row.pc == 0x40046 and std.mem.eql(u8, args, &.{6})) {
                    var selector = command(.party_select);
                    selector.set(.parameter, 5);
                    try cmds.append(allocator, selector);
                    continue;
                }
                const ctx = motion orelse return error.UnsupportedScript;
                if (room_graph.staged_chest == .juppo and index == 8 and args[0] == 25) {
                    var mode = command(.world_mode);
                    mode.set(.code, args[0]);
                    try cmds.append(allocator, mode);
                    continue;
                }
                if ((callback_scene == .dock_transfer or callback_scene == .dock_transfer_mode) and ceremony and args[0] == 20) {
                    if (callback_scene == .dock_transfer_mode) {
                        var mode = command(.world_mode);
                        mode.set(.code, 20);
                        try cmds.append(allocator, mode);
                    }
                    continue;
                }
                if (callback_scene == .manor_rune and std.mem.eql(u8, args, &.{14})) {
                    var grant = command(.rune_grant);
                    grant.set(.character, "hero");
                    grant.set(.rune, "soul_eater");
                    try cmds.append(allocator, grant);
                    continue;
                }
                if (ctx.interaction and args[0] == 20 and std.mem.startsWith(u8, scene_raw, &.{ 0x0B, 4, 0x12, 0, 38, 4, 0, 5, 2, 0x0C }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 3, 0xFC, 4, 0, 17, 43, 0xFD })) continue;
                if ((boarding_choice or callback_scene == .hermitage_boat or (room_graph.has(.rikon) and (index == 0 or index == 7))) and args[0] == 12 or kaku_boarding and (args[0] == 12 or args[0] == 20)) {
                    var mode = command(.world_mode);
                    mode.set(.code, args[0]);
                    try cmds.append(allocator, mode);
                    continue;
                }
                if (toran_phase == .reply and args[0] == 1) continue;
                if (toran_phase == .depart and (args[0] == 2 or args[0] == 20)) {
                    var mode = command(.world_mode);
                    mode.set(.code, args[0]);
                    try cmds.append(allocator, mode);
                    continue;
                }
                if (dragon_flight and dragonTakeoff(data[row.pc..])) {
                    var mode = command(.world_mode);
                    mode.set(.code, args[0]);
                    try cmds.append(allocator, mode);
                    continue;
                }
                if (room_graph.has(.later_castle) and (args[0] == 0x14 or args[0] == 0x15)) continue;
                if (room_graph.has(.capital_departure) and args[0] == 0x0C and std.mem.startsWith(u8, data[instruction.end..], &.{ 3, 0xFB, 9, 108, 20 })) {
                    for (graph.instructions[0..i]) |prior| {
                        if (prior.row.op != 0x2F) continue;
                        var mode = command(.world_mode);
                        mode.set(.code, 12);
                        try cmds.append(allocator, mode);
                        break;
                    }
                    continue;
                }
                if (tier_departure and args[0] == 0x14 and std.mem.startsWith(u8, data[instruction.end..], &.{0x24})) continue;
                if (room_graph.has(.hideout_raid) and !ctx.interaction and args[0] == 0x0F and
                    std.mem.startsWith(u8, data[instruction.end..], &.{3}))
                {
                    try cmds.append(allocator, command(.soul_eater_advance));
                    continue;
                }
                if (room_graph.hydra_return != null and !ctx.interaction and !is_target and
                    (args[0] == 0x15 or args[0] == 0x17 or args[0] == 0x1C)) continue;
                if (room_graph.has(.dock_upgrade) and !ctx.interaction and args[0] == 0x0C and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 3, 0xFB, 9, 100, 75 }))
                {
                    var mode = command(.world_mode);
                    mode.set(.code, args[0]);
                    try cmds.append(allocator, mode);
                    continue;
                }
                if (room_graph.has(.dock_upgrade) and !ctx.interaction and args[0] == 0x14 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 3, 0xFC })) continue;
                if (room_graph.has(.dock_upgrade) and !ctx.interaction and args[0] == 0x14 and graphCeremonyReturn(data, row.pc + 7) and
                    std.mem.startsWith(u8, data[row.pc + 7 ..], &.{ 3, 0xFC, 26, 5, 0xFF, 0xFF }))
                {
                    var mode = command(.world_mode);
                    mode.set(.code, args[0]);
                    try cmds.append(allocator, mode);
                    continue;
                }
                if (entry_features.contains(.party_reunion) and ctx.interaction and i == 0 and args[0] == 0x12) continue;
                if (scripted != null and scripted.?.cast != null and args[0] == 0x12 and i == 1 and !is_target) continue;
                if (ctx.count_join) |join| {
                    if (row.pc == join.control and !is_target) {
                        var select = command(.party_select);
                        select.set(.parameter, 5);
                        select.set(.index, @intCast(join.member));
                        select.setBytes(.required_party, &required_recruit_party);
                        try cmds.append(allocator, select);
                        continue;
                    }
                    if (row.pc == join.control + 2 and !is_target) continue;
                }
                if (args[0] == 0x11) {
                    for (room_graph.handoffs) |handoff| {
                        if (handoff.pc == instruction.end and handoff.world_entry != null) break;
                    } else return error.UnsupportedScript;
                } else if (!ceremony or !(graphCeremonyReturn(data, row.pc + 6) or (room_graph.has(.harbor_briefing) and graphCeremonyReturn(data, row.pc + 7)) or
                    (room_graph.has(.counter) and graphCounterReturn(data, instruction.end)))) return error.UnsupportedScript;
            },
            0x40 => {
                // The qualified departure's object operations are
                // source-only in Python; their two delays are retained.
                const ctx = motion orelse return error.UnsupportedScript;
                if (callback_scene == .lorimar_gate and std.mem.eql(u8, args, &.{ 0xFE, 1, 42, 11 }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0F, 0 }))
                {
                    for ([_]CommandKind{ .scenery_restore, .scenery_stage }, 0..) |kind, slot| {
                        var update = command(kind);
                        update.set(.scenery_object, @intCast(1 - @as(i64, @intCast(slot))));
                        try cmds.append(allocator, update);
                    }
                    continue;
                }
                if (room_graph.relocation) |relocation| {
                    if (entry_features.contains(.story_choice) and graphRelocationBody(data, row.pc, relocation)) {
                        for (relocation.effects()) |effect| try cmds.append(allocator, effect.sceneryCommand());
                        continue;
                    }
                }
                if (room_graph.gate) |gate| {
                    if (row.pc == gate.write_pc + 2 and !is_target) continue;
                }
                const departure = ctx.departure orelse return error.UnsupportedScript;
                if ((row.pc != departure.request_pc + 2 and row.pc != departure.request_pc + 7) or
                    !std.mem.eql(u8, args, &.{ 0xFD, departure.scenery })) return error.UnsupportedScript;
            },
            0x0F => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (callback_scene == .lorimar_gate and row.pc >= 5 and
                    std.mem.eql(u8, data[row.pc - 5 .. instruction.end], &.{ 0x40, 0xFE, 1, 42, 11, 0x0F, 0 })) continue;
                if (town == .kalekka_gate and args[0] == 0 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x32, 0, 3, 3, 2, 0, 5, 0x33, 0x37, 0x38 })) {
                    var stage = command(.scenery_stage);
                    stage.set(.scenery_object, 0);
                    try cmds.append(allocator, stage);
                    continue;
                }
                if (room_graph.has(.mansion_reunion) and !ctx.interaction and !is_target and (args[0] == 39 or args[0] == 40)) continue;
                if (room_graph.has(.town_performance) and !ctx.interaction and !is_target and args[0] == 0 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x11, 2, 3 })) continue;
                if (ctx.count_reward) |pc| if (row.pc == pc + 11 and !is_target) continue;
                if (room_graph.relocation) |relocation| {
                    if (entry_features.contains(.story_choice) and row.pc >= 5 and graphRelocationBody(data, row.pc - 5, relocation) and !is_target) continue;
                }
                const gate = room_graph.gate orelse return error.UnsupportedScript;
                if (row.pc != gate.write_pc or is_target) return error.UnsupportedScript;
            },
            0x30, 0x31 => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (room_graph.has(.later_castle) and !is_target) continue;
                if (room_graph.has(.capital_departure) and !is_target) continue;
                if (room_graph.has(.hideout_raid) and !is_target) continue;
                if (room_graph.hydra_return != null and !ctx.interaction and !is_target) continue;
                if (room_graph.has(.night_inn) and !is_target) continue;
                if (room_graph.has(.mansion_reunion) and !ctx.interaction and !is_target) continue;
                if (room_graph.has(.manor_recruit) and !ctx.interaction and !is_target) continue;
                if (room_graph.has(.dock_upgrade) and !ctx.interaction and !is_target) {
                    if (row.op == 0x30 and std.mem.startsWith(u8, data[instruction.end..], &.{7})) continue;
                    if (row.op == 0x31 and std.mem.startsWith(u8, data[instruction.end..], &.{0x32})) continue;
                }
                if (entry_features.contains(.reset_exit)) continue;
                const relocation = room_graph.relocation orelse return error.UnsupportedScript;
                if (!entry_features.contains(.story_choice) or is_target) return error.UnsupportedScript;
                const swap_pc = if (row.op == 0x30) instruction.end else if (row.pc >= 7) row.pc - 7 else return error.UnsupportedScript;
                if (!graphRelocationBody(data, swap_pc, relocation)) return error.UnsupportedScript;
            },
            0x43 => {
                if (callback_scene == .gregminster_muster and std.mem.eql(u8, args, &.{ 0xFF, 7 }) and gregminsterMusterSelector(data)) {
                    try cmds.append(allocator, command(.party_select));
                    continue;
                }
                if (room_graph.scenery_scene == .kwanda_resolution and index == 7 and std.mem.eql(u8, args, &.{ 0x80, 3 })) {
                    try dialogue.registerImage(allocator, 8);
                    var battle = command(.battle);
                    battle.set(.battle, "duel:shu_kwanda");
                    battle.set(.defeat_ends_run, true);
                    try cmds.append(allocator, battle);
                    continue;
                }
                if (teo_duel and std.mem.eql(u8, args, &.{ 0x80, if (rematch) 4 else 3 })) {
                    // The rematch includes Hero's portrait metadata for
                    // the duel, not as an extra dialogue prefix.
                    if (rematch) try dialogue.registerImage(allocator, 8);
                    var battle = command(.battle);
                    battle.set(.battle, if (rematch) "duel:shu_teo" else "duel:pahn_teo");
                    battle.set(.defeat_ends_run, rematch);
                    try cmds.append(allocator, battle);
                    continue;
                }
                if (failed_grant != null and row.pc == failed_grant.?.pc and std.mem.eql(u8, args, &.{ 8, 0 })) {
                    const text_id = try internBodyText(allocator, dialogue.texts, room, try speakerTokens(allocator, "Carrying too many items."));
                    try appendBoxDialogue(allocator, &cmds, &anchors, id, text_id, point, null);
                    continue;
                }
                if (motion != null and (room_graph.has(.later_castle) or founding_council or (toran_welcome_hall and index == 11)) and args[0] == 0x80 and motion.?.interaction and
                    std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}))
                {
                    if (graphOverlayFacility(data, motion.?.main_body, args[1], room_graph.service_extents)) |facility| {
                        var service = command(.service);
                        service.set(.facility, facility);
                        try cmds.append(allocator, service);
                        continue;
                    }
                }
                if (founding_council) {
                    if (index == 29 and std.mem.eql(u8, args, &.{ 0x80, 3 })) continue;
                    if ((row.pc == 0x3FE8B or row.pc == 0x3FEB5) and std.mem.eql(u8, args, &.{ 0xFF, 44 }) and
                        (try graphCallback(data, 44)) == 0x371C and laterCastleSelector(data, 44))
                    {
                        try cmds.append(allocator, command(.party_select));
                        continue;
                    }
                }
                if (room_graph.has(.later_castle) and std.mem.eql(u8, args, &.{ 0xFF, 0x2C }) and
                    row.pc >= 8 and std.mem.eql(u8, data[row.pc - 8 .. row.pc], &.{ 0x18, 0x46, 0x2F, 0x82, 0xFC, 0x29, 44, 2 }) and
                    laterCastleSelector(data, args[1]) and std.mem.startsWith(u8, data[instruction.end..], &.{ 0xFD, 0xFC, 0x29, 44, 2 }))
                {
                    try cmds.append(allocator, command(.party_select));
                    continue;
                }
                if (room_graph.has(.later_castle) and
                    (std.mem.eql(u8, args, &.{ 0x80, 3 }) or std.mem.eql(u8, args, &.{ 0x80, 0x2E }) or std.mem.eql(u8, args, &.{ 0xFF, 0x2C })) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})) continue;
                if (room_graph.has(.capital_departure) and std.mem.eql(u8, args, &.{ 0xFF, 3 }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})) continue;
                if (room_graph.has(.harbor_briefing) and !motion.?.interaction and
                    std.mem.eql(u8, args, &.{ 0xFF, 3 }) and std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}))
                {
                    // Reference leaves the briefing's overlay call source-only.
                } else if (args[0] == 6 and inn) {
                    var stay = command(.inn_stay);
                    stay.set(.amount, @intCast(try innPrice(data, args[1])));
                    try cmds.append(allocator, stay);
                } else if (options.allow_teleport and std.mem.eql(u8, args, &.{ 0xFF, 3 })) {
                    var service = command(.service);
                    service.set(.facility, .teleport);
                    try cmds.append(allocator, service);
                } else if (room_graph.has(.counter) and args[0] == 0xFF and
                    (motion.?.interaction or entry_features.contains(.counter_menu) or entry_features.contains(.counter_reply)) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) and graphCounterCallback(data, args[1]))
                {
                    // The reference retains the waits and branch arms,
                    // but does not emit a runtime service for these callbacks.
                } else if (room_graph.has(.departure) and std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) and
                    ((args[0] == 0x80 and !motion.?.interaction and graphHeroChoiceCallback(data, args[1])) or
                        (args[0] == 0xFF and motion.?.interaction and graphTerminalReplyCallback(data, args[1]))))
                {
                    // Canonical graph has no service for these wrappers.
                } else if (room_graph.has(.departure) and motion.?.interaction and args[0] == 0x80 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}))
                {
                    if (graphOverlayFacility(data, motion.?.main_body, args[1], room_graph.service_extents)) |facility| {
                        var service = command(.service);
                        service.set(.facility, facility);
                        try cmds.append(allocator, service);
                    } else if (!(owner != null and graphContinuationCallback(data, args[1], 12))) return error.UnsupportedScript;
                } else if (!(inn and std.mem.eql(u8, args, &.{ 7, 0xFF }))) {
                    try cmds.append(allocator, try serviceCommand(allocator, data, args[0], args[1], bindings));
                }
            },
            0xFD => if (cmds.items.len != 0) {
                if (room_graph.has(.castle_muster) and row.pc >= 9 and
                    std.mem.eql(u8, data[row.pc - 9 .. row.pc], &.{ 0x4A, 0, 36, 0x4A, 0, 35, 9, 18, 64 }))
                {
                    // Reference shortcut: enter the duel chamber directly
                    // after the briefing, rather than past the later boss.
                    const grid = (try destinationGrid(allocator, data, 14)) orelse return error.UnsupportedRoom;
                    defer grid.deinit(allocator);
                    const spawn = grid.nearestWalkable(36, 2) orelse return error.UnsupportedRoom;
                    try cmds.append(allocator, roomTransition(try siblingRoomId(allocator, room, 14), spawn));
                    continue;
                }
                if (motion != null and (entry_features.contains(.bathhouse) or (founding_council and index == 28))) {
                    var service = command(.service);
                    service.set(.facility, .bathhouse);
                    try cmds.append(allocator, service);
                }
                if (seek_landing) {
                    const ctx = motion orelse return error.UnsupportedScript;
                    const table = try catalog_reader.vword(ctx.main_body, items.main_base, 0x80170064 + 4 * 5);
                    if (try catalog_reader.vword(ctx.main_body, items.main_base, table + 14) != 0x000E0000 or
                        try catalog_reader.vword(ctx.main_body, items.main_base, table + 18) != 0x0A13003E) return error.UnsupportedScript;
                    const landing = ctx.grid.nearestWalkable(19, 10) orelse return error.UnsupportedRoom;
                    if (landing.x != 152 or landing.y != 80) return error.UnsupportedRoom;
                    var place = command(.place_hero);
                    place.set(.x, @intCast(landing.x));
                    place.set(.y, @intCast(landing.y));
                    try cmds.append(allocator, place);
                } else if (island_reply) {
                    try appendHeroAlignment(allocator, &cmds, .{ .x = 184, .y = 144 });
                } else if (!castle_war) if (motion) |ctx| {
                    // The night events close their own coordinate triggers with a story
                    // flag. The original intruder script ends at the battle return.
                    if (ctx.battle_directory == null and !toran_night) if (ctx.escape) |escape| try appendHeroAlignment(allocator, &cmds, escape);
                };
                try cmds.append(allocator, command(.end_stream));
            },
            else => return error.UnsupportedScript,
        }
    }
    if (castle_war and cmds.items.len != 0 and
        cmds.items[cmds.items.len - 1].value.kind == .jump)
        try cmds.append(allocator, command(.end_stream));
    if (motion) |ctx| if (ctx.trace) |trace| trace.locate("lower_finalize", index, null, null);
    if (text_writer.queued != 0 or last_choice != null or pending_grant != null or cmds.items.len == 0 or cmds.items.len > 512) return error.UnsupportedScript;
    try resolveBranchFixups(allocator, &cmds, &indices, fixups.items);
    try joinGraphTransitions(allocator, &cmds, transitions.items);
    if (cmds.items.len > 512) return error.UnsupportedScript;
    if (owner != null) for (anchors.items) |*anchor| {
        if ((town == .harbor_trade or (motion != null and motion.?.crystal_gift != null)) and anchor.actor != null) continue;
        anchor.point = null;
        anchor.interaction_actor = true;
    };
    var compiled = try finishChoiceProgram(allocator, id, index, if (motion == null or motion.?.interaction) .interaction else .none, conditions, selection, cmds, &anchors);
    if (owner) |actor| {
        if (motion != null and motion.?.owns_interaction) {
            compiled.program.owner_actor = actor;
        } else {
            compiled.program.owner_actors = try allocator.dupe([]const u8, &.{actor});
        }
    }
    return compiled;
}

fn appendRecruitment(allocator: std.mem.Allocator, cmds: *CommandList, character: u8, member: []const u8, advances: ?u8) !void {
    try cmds.append(allocator, command(.wait_event_flags_low2));
    try cmds.append(allocator, .from(.{ .kind = .recruit_toggle, .index = character }));
    if (advances) |count| try cmds.append(allocator, partyJoin(member, if (count == 0) null else count));
}

fn compileRecruitChoice(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, offer: RecruitOffer, room: []const u8, entity: region.Entity, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool, bindings: *const ItemBindings) !Compiled {
    const id = program_id;
    const point: collision.Point = .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 };
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    for (offer.greeting.slice()) |line| try emitRecruitLine(dialogue, allocator, data, record, room, id, point, line, &cmds, &anchors);
    try appendReplyTiming(allocator, &cmds, offer.before_choices);
    const options = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try offer.choices.resolve(data, record)), 2, false);
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, dialogue.texts, room, options), point, 2);
    const branch_index = cmds.items.len;
    var branch = command(.branch_choice);
    branch.set(.target, null);
    try cmds.append(allocator, branch);
    try cmds.append(allocator, command(.label));
    try appendReplyTiming(allocator, &cmds, offer.before_accept);
    for (offer.accept.slice()) |line| try emitRecruitLine(dialogue, allocator, data, record, room, id, point, line, &cmds, &anchors);
    try appendReplyTiming(allocator, &cmds, offer.after_accept);
    try appendReplyTiming(allocator, &cmds, .{ .ticks = 3 });
    try emitRecruitLine(dialogue, allocator, data, record, room, id, point, .{ .text = offer.confirmation, .speaker = offer.character }, &cmds, &anchors);
    // These are 04_PLAY IDs.
    try appendRecruitment(allocator, &cmds, offer.character, if (offer.character == 69) "meese" else "maas", offer.join_advances);
    try cmds.append(allocator, command(.end_stream));
    cmds.items[branch_index].set(.target, @intCast(cmds.items.len));
    try cmds.append(allocator, command(.label));
    try appendReplyTiming(allocator, &cmds, offer.before_decline);
    for (offer.decline.slice()) |line| try emitRecruitLine(dialogue, allocator, data, record, room, id, point, line, &cmds, &anchors);
    if (offer.decline_service) |service| {
        try appendReplyTiming(allocator, &cmds, .{ .wait = true });
        try cmds.append(allocator, try serviceCommand(allocator, data, 3, service, bindings));
    }
    try cmds.append(allocator, command(.end_stream));
    return finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &anchors);
}

fn inheritedRecruitReply(data: []const u8, entity: region.Entity, owner: region.Entity) ?TextRef {
    if (entity.id != owner.id or entity.flags != 3 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 })) return null;
    var raw = sourceTail(data, entity.stream_offsets[2]);
    const reply = recruitLine(&raw, @intCast(owner.id)) orelse return null;
    return if (reply.speaker == owner.id and takeBytes(&raw, &.{0xFD})) reply.text else null;
}

fn compileRecruitReply(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, reply: TextRef, room: []const u8, owner_index: usize, owner: region.Entity, index: usize, program_id: []const u8, texts: *TextList) !Compiled {
    const id = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, reply, room, texts), .{ .x = 0, .y = 0 }, null);
    anchors.items[0].point = null;
    anchors.items[0].interaction_actor = true;
    try cmds.append(allocator, command(.end_stream));
    var compiled = try finishChoiceProgram(allocator, id, index, .interaction, &.{}, &.{}, cmds, &anchors);
    const actor_id = try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ room, owner_index, owner.id });
    compiled.program.owner_actors = try allocator.dupe([]const u8, &.{actor_id});
    return compiled;
}

fn boundedService(data: []const u8, entity: region.Entity) ?u8 {
    if (!((entity.flags == 3 and entity.id != 0 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6})) or
        (entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null)) or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 })) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return if (raw.len >= 4 and raw[0] == 0x43 and raw[1] == 3 and raw[3] == 0xFD) raw[2] else null;
}

fn recruitShopGreeting(data: []const u8, entity: region.Entity, character: u8) ?struct { line: RecruitLine, service: u8 } {
    if (character != 70 or entity.flags != 2 or entity.id != 0 or entity.stream_offsets[0] != null or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x11, character, 5, 6 })) return null;
    var raw = sourceTail(data, entity.stream_offsets[2]);
    const line = recruitLine(&raw, character) orelse return null;
    if (!takeBytes(&raw, &.{ 0x46, 0x43, 3 }) or raw.len < 2 or raw[1] != 0xFD) return null;
    return .{ .line = line, .service = raw[0] };
}

fn recruitResident(data: []const u8, entity: region.Entity, character: u8) bool {
    if (character != 70 or entity.flags != 3 or !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) return false;
    const classifier = sourceTail(data, entity.stream_offsets[0]);
    return (entity.id == character and (entity.stream_offsets[0] == null or std.mem.startsWith(u8, classifier, &.{ 0x11, character, 6 }))) or
        (entity.id == 146 and std.mem.startsWith(u8, classifier, &.{ 0x10, character, 6 }));
}

const ShopCall = struct { selector: u8, index: u8 };
const SharedShopOffer = struct {
    character: u8,
    greeting: TextRef,
    preliminary: ?struct { text: TextRef, option: TextRef } = null,
    options: TextRef,
    accept: TextRef,
    pre_accept: ReplyTiming,
    post_accept: ReplyTiming,
    recruitment: ?struct { confirmation: TextRef, advances: ?u8 },
    decline: ?TextRef,
    pre_decline: ReplyTiming = .{},
    service_wait: bool,
    service: ?ShopCall,
    accept_item: ?u8 = null,
    sale: ?struct { item: u8, payment: CommandBuilder } = null,
    fade: bool = false,
    reload: ?DirectWarp,
};

const SharedShopEvent = union(enum) {
    offer: SharedShopOffer,
    service: struct { greeting: ?TextRef = null, call: ShopCall },
    talk: TextRef,
};

fn takeShopCall(raw: *[]const u8) ?ShopCall {
    if (raw.len < 3 or raw.*[0] != 0x43 or raw.*[1] < 2 or raw.*[1] > 5) return null;
    const service: ShopCall = .{ .selector = raw.*[1], .index = raw.*[2] };
    raw.* = raw.*[3..];
    return service;
}

fn sharedShopOffer(data: []const u8, entity: region.Entity) ?SharedShopOffer {
    const predicate = sourceTail(data, entity.stream_offsets[1]);
    var raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 5 or !std.mem.startsWith(u8, raw, &.{ 0x0B, 0, 0x12, 0 })) return null;
    const character = raw[4];
    if (character != 72 and character != 87 and character != 96 and character != 99 and character != 104) return null;
    const primary = if (character == 72 or character == 87) blk: {
        if (entity.id != character or (entity.flags != 3 and entity.flags != 1)) return null;
        if (entity.flags == 3) {
            if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 0x11, character, 6 }) or
                !std.mem.startsWith(u8, predicate, if (character == 72) &.{ 0x14, 0xFF, 2, 0x0E, 70, 0x0E, 69, 0x0E, 5, 5, 6 } else &.{ 0x14, 0xFF, 3, 0x17, 0xAC, 5, 6 })) return null;
            break :blk true;
        }
        if (character != 72 or entity.stream_offsets[0] != null or entity.x_half != 0 or entity.y_half != 0 or !std.mem.startsWith(u8, predicate, &.{ 5, 6 })) return null;
        break :blk false;
    } else blk: {
        if (entity.flags != 2 or entity.id != 0 or entity.stream_offsets[0] != null) return null;
        if (character == 96) {
            if (!std.mem.startsWith(u8, predicate, &.{ 0x11, 96, 0x14, 0xFF, 2, 0x17, 0x9A, 5, 6 })) return null;
            break :blk true;
        }
        if (std.mem.startsWith(u8, predicate, &.{ 0x11, character, 0x14, 0xFF, if (character == 104) 2 else 3, 5, 6 })) break :blk true;
        if (!std.mem.startsWith(u8, predicate, &.{ 0x11, character, 5, 6 })) return null;
        break :blk false;
    };
    var greeting = (recruitLine(&raw, character) orelse return null).text;
    var preliminary: @FieldType(SharedShopOffer, "preliminary") = null;
    if (character == 96) {
        if (!takeBytes(&raw, &.{ 0x17, 0x80, 0x12, 1, 8 })) return null;
        const option = takeRef(&raw, 1) orelse return null;
        if (!takeBytes(&raw, &.{ 5, 0, 1, 1, 0x18, 0x46 })) return null;
        preliminary = .{ .text = greeting, .option = option };
        greeting = (recruitLine(&raw, character) orelse return null).text;
    }
    if (!takeBytes(&raw, &.{ 0x17, 0x80, 0x12, 1, 8 })) return null;
    const options = takeRef(&raw, 1) orelse return null;
    if (!takeBytes(&raw, &.{ 5, 0, 2, 1, 0x18, 0x46, 0x2F, 0x82, 0xFC })) return null;
    const default = raw;
    const pre_accept = takeReplyTiming(&raw);
    const accept = (recruitLine(&raw, character) orelse return null).text;
    const post_accept = takeReplyTiming(&raw);
    var recruitment: @FieldType(SharedShopOffer, "recruitment") = null;
    var reload: ?DirectWarp = null;
    var accept_item: ?u8 = null;
    var fade = false;
    if (primary) {
        if (character == 87) {
            if (!takeBytes(&raw, &.{ 0x49, 0xFD, 0xAC })) return null;
            accept_item = 0xAC;
        }
        if (!takeBytes(&raw, &.{ 0x41, 0x96, 0, 0, 0x0A, 0x0A, 0x0C, 2, 0x12, 0, character })) return null;
        const confirmation = takeRef(&raw, 0) orelse return null;
        if (!takeBytes(&raw, &.{ 2, 1, 0, 0x46, 0x45, character })) return null;
        var advances: ?u8 = null;
        if (character == 72) {
            if (!takeBytes(&raw, &.{ 0x4B, 0, 72 }) or raw.len == 0 or raw[0] >= 100) return null;
            advances = raw[0];
            raw = raw[1..];
            if (!takeBytes(&raw, &.{ 0x32, 0, 1, 10, 2, 12, 5, 0x33, 0x3A, 0 })) return null;
        } else if (character == 87) {
            if (!takeBytes(&raw, &.{ 0x24, 0x3A, 0, 0x25 })) return null;
            fade = true;
        } else {
            if (!takeBytes(&raw, &.{ 0x0A, 5, 3, 0 }) or raw.len < 2 or raw[0] >= 0xF8 or raw[1] >= 0xF8) return null;
            reload = .{ .room = 0, .x = raw[0], .y = raw[1], .delay_ticks = 5 };
            raw = raw[2..];
        }
        recruitment = .{ .confirmation = confirmation, .advances = advances };
    }
    if (!takeBytes(&raw, &.{ 0x2E, 0xFB })) return null;
    const decline_label = raw;
    if (std.mem.indexOfScalar(u8, default[0 .. default.len - raw.len], 0xFC) != null or !takeBytes(&raw, &.{0xFC})) return null;
    const pre_decline = if (character == 96) takeReplyTiming(&raw) else ReplyTiming{};
    const decline: ?TextRef = if (character == 72) null else (recruitLine(&raw, character) orelse return null).text;
    const service_wait = takeBytes(&raw, &.{0x46});
    var sale: @FieldType(SharedShopOffer, "sale") = null;
    const service = switch (character) {
        87 => null,
        96 => blk: {
            if (!takeBytes(&raw, &.{ 0x49, 0xFD, 0x9A, 0x4C }) or raw.len < 2 or raw[0] != 0 or raw[1] == 0) return null;
            sale = .{ .item = 0x9A, .payment = fieldMoneyCommand(raw[0..2]) catch return null };
            raw = raw[2..];
            break :blk null;
        },
        else => takeShopCall(&raw) orelse return null,
    };
    if (std.mem.indexOfScalar(u8, decline_label[0 .. decline_label.len - raw.len], 0xFB) != null or !takeBytes(&raw, &.{ 0xFB, 0xFD })) return null;
    return .{ .character = character, .greeting = greeting, .preliminary = preliminary, .options = options, .accept = accept, .pre_accept = pre_accept, .post_accept = post_accept, .recruitment = recruitment, .decline = decline, .pre_decline = pre_decline, .service_wait = service_wait, .service = service, .accept_item = accept_item, .sale = sale, .fade = fade, .reload = reload };
}

fn sharedShopCompanion(data: []const u8, entity: region.Entity, character: u8) ?SharedShopEvent {
    const predicate = sourceTail(data, entity.stream_offsets[1]);
    var raw = sourceTail(data, entity.stream_offsets[2]);
    if (entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null) {
        const plain = std.mem.startsWith(u8, predicate, &.{ 0x11, character, 5, 6 });
        const greeted = std.mem.startsWith(u8, predicate, &.{ 0x10, character, 5, 6 });
        if (plain) {
            const greeting = if (character == 96) blk: {
                const line = recruitLine(&raw, character) orelse return null;
                if (!takeBytes(&raw, &.{0x46})) return null;
                break :blk line.text;
            } else null;
            const call = takeShopCall(&raw) orelse return null;
            return if (takeBytes(&raw, &.{0xFD})) .{ .service = .{ .greeting = greeting, .call = call } } else null;
        }
        if (greeted and raw.len >= 2 and raw[0] == 0x17 and raw[1] <= 1) {
            raw = raw[2..];
            const ref = takeRef(&raw, 1) orelse return null;
            if (!takeBytes(&raw, &.{ 2, 0x18, 0x46 })) return null;
            const call = takeShopCall(&raw) orelse return null;
            return if (takeBytes(&raw, &.{0xFD})) .{ .service = .{ .greeting = ref, .call = call } } else null;
        }
    }
    if (character == 87 and std.mem.startsWith(u8, predicate, &.{ 5, 6 })) {
        if (entity.flags == 1 and entity.id == character and entity.x_half == 0 and entity.y_half == 0 and entity.stream_offsets[0] == null) {
            const reply = recruitLine(&raw, character) orelse return null;
            return if (takeBytes(&raw, &.{0xFD})) .{ .talk = reply.text } else null;
        }
        if (entity.flags == 3 and entity.id == 129 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6})) {
            const call = takeShopCall(&raw) orelse return null;
            return if (takeBytes(&raw, &.{0xFD})) .{ .service = .{ .call = call } } else null;
        }
    }
    if (character == 72 and entity.flags == 7 and entity.id == 125 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6}) and
        std.mem.startsWith(u8, predicate, &.{ 5, 6 }))
    {
        if (!takeBytes(&raw, &.{ 0x0B, 1 })) return null;
        const ref = takeRef(&raw, 0) orelse return null;
        return if (takeBytes(&raw, &.{ 2, 0x0C, 0xFD })) .{ .talk = ref } else null;
    }
    return null;
}

fn sharedShopResident(data: []const u8, entity: region.Entity, character: u8) bool {
    if (character == 72 or entity.flags != 3 or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) return false;
    const classifier = sourceTail(data, entity.stream_offsets[0]);
    return (entity.id == character and std.mem.startsWith(u8, classifier, &.{ 0x11, character, 6 })) or
        ((entity.id == 119 or entity.id == 146) and std.mem.startsWith(u8, classifier, &.{ 0x10, character, 6 }));
}

fn appendInventoryTake(allocator: std.mem.Allocator, cmds: *CommandList, bindings: *const ItemBindings, item: u8) !void {
    return appendInventoryEdit(allocator, cmds, bindings, item, "take");
}

fn appendInventoryEdit(allocator: std.mem.Allocator, cmds: *CommandList, bindings: *const ItemBindings, item: u8, verb: []const u8) !void {
    const tag = bindings.get(item) orelse return error.UnsupportedScript;
    var inventory = InventoryBuilder.from(.{ .failure_target = @as(u16, @intCast(cmds.items.len + 1)) });
    if (std.mem.eql(u8, verb, "take")) inventory.set(.take, tag) else inventory.set(.give, tag);
    // Canonical projection: success and failure both advance to the next command.
    var edit = command(.shared_inventory_edit);
    edit.setRecord(.inventory, inventory);
    try cmds.append(allocator, edit);
}

fn appendFade(allocator: std.mem.Allocator, cmds: *CommandList, fade_out: bool) !void {
    var fade = command(if (fade_out) .fade_out else .fade_in);
    if (fade_out) {
        fade.set(.blend_mode, 2);
        fade.set(.draw_slot, 10);
    }
    var wait = WaitBuilder.from(.{ .kind = .fade });
    wait.set(.id, "fade");
    fade.setRecord(.wait, wait);
    try cmds.append(allocator, fade);
}

fn compileSharedShop(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, evt: SharedShopEvent, spec: RoomSpec, entity: region.Entity, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, texts: *TextList, bindings: *const ItemBindings, owner: ?usize, reload: ?MenuTarget) !Compiled {
    const id = program_id;
    const point: collision.Point = .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 };
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    switch (evt) {
        .offer => |offer| {
            if (offer.preliminary) |first| {
                try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, first.text, spec.id, texts), point, null);
                try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, first.option, spec.id, texts), point, null);
                try appendReplyTiming(allocator, &cmds, .{ .wait = true });
            }
            try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, offer.greeting, spec.id, texts), point, null);
            const options = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try offer.options.resolve(data, record)), 2, false);
            try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, texts, spec.id, options), point, 2);
            try appendReplyTiming(allocator, &cmds, .{ .wait = true });
            const branch_index = cmds.items.len;
            var branch = command(.branch_choice);
            branch.set(.target, null);
            try cmds.append(allocator, branch);
            try cmds.append(allocator, command(.label));
            try appendReplyTiming(allocator, &cmds, offer.pre_accept);
            try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, offer.accept, spec.id, texts), point, null);
            try appendReplyTiming(allocator, &cmds, offer.post_accept);
            if (offer.accept_item) |item| try appendInventoryTake(allocator, &cmds, bindings, item);
            if (offer.recruitment) |recruitment| {
                try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, recruitment.confirmation, spec.id, texts), point, null);
                try appendRecruitment(allocator, &cmds, spec.shop_character, "moose", recruitment.advances);
            }
            if (offer.fade) {
                try appendFade(allocator, &cmds, true);
                try appendFade(allocator, &cmds, false);
            }
            if (offer.reload) |w| try appendReplyTiming(allocator, &cmds, .{ .ticks = w.delay_ticks });
            const jump_index = cmds.items.len;
            var jump = command(.jump);
            jump.set(.target, null);
            try cmds.append(allocator, jump);
            cmds.items[branch_index].set(.target, @intCast(cmds.items.len));
            try cmds.append(allocator, command(.label));
            try appendReplyTiming(allocator, &cmds, offer.pre_decline);
            if (offer.decline) |decline| try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, decline, spec.id, texts), point, null);
            if (offer.service_wait) try appendReplyTiming(allocator, &cmds, .{ .wait = true });
            if (offer.service) |call| try cmds.append(allocator, try serviceCommand(allocator, data, call.selector, call.index, bindings));
            if (offer.sale) |sale| {
                try appendInventoryTake(allocator, &cmds, bindings, sale.item);
                try cmds.append(allocator, sale.payment);
            }
            if (reload != null) try cmds.append(allocator, command(.end_stream));
            cmds.items[jump_index].set(.target, @intCast(cmds.items.len));
            if (reload) |target| {
                try cmds.append(allocator, roomTransition(target.destination, target.spawn));
            } else try cmds.append(allocator, command(.label));
        },
        .service => |service| {
            if (service.greeting) |greeting| {
                try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, greeting, spec.id, texts), point, null);
                try appendReplyTiming(allocator, &cmds, .{ .wait = true });
            }
            try cmds.append(allocator, try serviceCommand(allocator, data, service.call.selector, service.call.index, bindings));
        },
        .talk => |ref| try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, ref, spec.id, texts), point, null),
    }
    if (reload == null) try cmds.append(allocator, command(.end_stream));
    if (owner != null) for (anchors.items) |*entry| {
        entry.point = null;
        entry.interaction_actor = true;
    };
    var compiled = try finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &anchors);
    if (owner) |owner_index| {
        const actor_id = try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ spec.id, owner_index, spec.shop_character });
        compiled.program.owner_actors = try allocator.dupe([]const u8, &.{actor_id});
    }
    return compiled;
}

fn compileChest(allocator: std.mem.Allocator, main_body: []const u8, chest: Chest, bindings: *const ItemBindings, room: []const u8, index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, texts: *TextList) !Compiled {
    const tag = bindings.get(chest.item) orelse return error.UnsupportedScript;
    const id = program_id;
    const acquisition = try internBodyText(allocator, texts, room, try acquisitionTokens(allocator, main_body, chest.item));
    const full = try internBodyText(allocator, texts, room, try speakerTokens(allocator, "Carrying too many items."));
    var commands: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    var grant = command(.chest_grant);
    grant.set(.item_name, tag);
    grant.set(.failure_target, 0);
    if (chest.flag) |flag| grant.set(.flag, try storyFlagTyped(allocator, flag[0], flag[1]));
    try commands.append(allocator, grant);
    // Parity: source 41 74 is omitted by Python; setup/waits are normalized.
    try appendBoxDialogue(allocator, &commands, &anchors, id, acquisition, null, null);
    try appendReplyTiming(allocator, &commands, .{ .wait = true, .ticks = 5 });
    const jump = commands.items.len;
    var success = command(.jump);
    success.set(.target, 0);
    try commands.append(allocator, success);

    commands.items[0].set(.failure_target, @intCast(commands.items.len));
    try commands.append(allocator, command(.label));
    try appendBoxDialogue(allocator, &commands, &anchors, id, acquisition, null, null);
    try appendBoxDialogue(allocator, &commands, &anchors, id, full, .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 }, null);
    try commands.append(allocator, command(.end_stream));
    commands.items[jump].set(.target, @intCast(commands.items.len));
    try commands.append(allocator, command(.label));
    try commands.append(allocator, command(.end_stream));

    return finishChoiceProgram(allocator, id, index, .interaction, conditions, &.{}, commands, &anchors);
}

fn compileMoneyChest(allocator: std.mem.Allocator, chest: MoneyChest, room: []const u8, index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, texts: *TextList) !Compiled {
    const id = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try cmds.append(allocator, try storyFlagEdit(allocator, .set, chest.flag[0], chest.flag[1]));
    var money = command(.money_edit);
    money.set(.parameter, 3);
    money.set(.amount, @intCast(chest.amount));
    try cmds.append(allocator, money);
    const text_id = try internBodyText(allocator, texts, room, try chest.englishTokens(allocator));
    try appendBoxDialogue(allocator, &cmds, &anchors, id, text_id, .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 }, null);
    try appendReplyTiming(allocator, &cmds, .{ .wait = true });
    try cmds.append(allocator, command(.end_stream));
    return finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &anchors);
}

fn discoveredInteraction(data: []const u8, entity: region.Entity, allow_flag7: bool) ?DiscoveredInteraction {
    if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 })) return null;
    const action = sourceTail(data, entity.stream_offsets[2]);
    if ((entity.flags == 3 or (allow_flag7 and entity.flags == 7)) and entity.id != 0 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6})) {
        if (std.mem.startsWith(u8, action, &.{0xFD})) return .resident;
        // Static actor dialogue: the established lowerer abstracts the
        // box-slot selector, sprite setup and pad wait to its static lifecycle.
        if (action.len >= 8 and action[0] == 0x0B and action[1] <= 2 and action[2] == 4 and action[3] == 0 and
            std.mem.eql(u8, action[5..8], &.{ 2, 0x0C, 0xFD })) return .dialogue;
        return null;
    }
    if (entity.flags != 2 or entity.id != 0 or entity.stream_offsets[0] != null or action.len < 12) return null;
    // Proven stock/context selectors following a room-text greeting.
    if (std.mem.startsWith(u8, action, &.{ 0x0B, 0, 4, 0 }) and
        std.mem.eql(u8, action[5..9], &.{ 2, 0x0C, 0x46, 0x43 }) and
        action[9] >= 2 and action[9] <= 5 and action[11] == 0xFD) return .service_dialogue;
    return null;
}

fn applyDirectWarpApproach(spec: RoomSpec, index: usize, event: Predicate) !void {
    // Canonical parity only: Python SOUTH_EXIT_APPROACH extends these
    // triggers one row toward reachable floor.
    if (spec.direct_warps.len == 0 or index != 0) return;
    const approach: i64 = if (spec.graph.has(.kouan_rescue)) 42 else if (std.mem.eql(u8, spec.file, "DATA/01_AREA.A/VAA.BIN")) switch (spec.number) {
        7 => 72,
        8 => 162,
        else => return,
    } else return;
    if (event.terms.len < 2) return error.UnsupportedPredicate;
    const y_range = event.terms[1].coordinate orelse return error.UnsupportedPredicate;
    if (y_range.first != approach + 1) return error.UnsupportedPredicate;
    event.terms[1].coordinate.?.first = @intCast(approach);
}

const SourceExtent = struct { lba: u64, size: u64 };

fn resolveBoatTarget(io: std.Io, allocator: std.mem.Allocator, image: anytype, catalog: []const catalog_reader.CatalogEntry, main_body: []const u8, menu: BoatChoice) !?MenuTarget {
    if (menu.world_index >= 12) return null;
    const descriptor = try catalog_reader.vword(main_body, items.main_base, 0x8016F3B4 + 4 * @as(u32, menu.world_index));
    const source = try world_points.resolveMasterDescriptor(main_body, catalog, descriptor);
    // Lake Toran is the proven ordinary boat region for this source form.
    if (!std.mem.eql(u8, source.path, world_maps.Region.j.sourcePath())) return null;
    const bytes = try image.extract(io, allocator, source.lba, source.size);
    defer allocator.free(bytes);
    const map = try world_maps.decode(allocator, bytes);
    defer map.deinit(allocator);
    const cell: world_maps.Cell = .{ .column = @as(u16, menu.camera_x) + 10, .row = @as(u16, menu.camera_y) + 8 };
    const tile = map.header.dimensions.index(cell) orelse return null;
    const movement_code = @backingInt(map.cells[tile]);
    // The reference projects FB to world travel when the normal walk grid
    // is blocked, and the source boat path requires a water tile.
    if (movement_code >= map.header.movement_threshold or movement_code >= 21) return null;
    return .{ .destination = world_maps.Region.j.roomId(), .spawn = .{ .x = menu.camera_x, .y = menu.camera_y } };
}

fn resolveMenuTarget(io: std.Io, allocator: std.mem.Allocator, image: anytype, directories: world_points.Directories, rooms: []const region.RoomRef, file: []const u8, warp: DirectWarp) !?MenuTarget {
    const dest = crossAreaSource(directories, file, warp.point.?) orelse return null;
    return roomArrival(io, allocator, image, rooms, dest, warp.room, warp.x, warp.y, .source_cell);
}

const ArrivalCoordinates = enum {
    source_cell,
    travel_sentinels,

    fn spawn(self: ArrivalCoordinates, grid: collision.Grid, x: u8, y: u8) ?collision.Point {
        if (self == .source_cell) return grid.nearestWalkable(x, y);
        const px = if (x >= 254) @as(i64, @intCast(grid.width)) * 4 else @as(i64, x) * 8;
        const py = if (y >= 254) @as(i64, @intCast(grid.height)) * 4 else @as(i64, y) * 8;
        return grid.nearestWalkablePixels(px, py);
    }
};

fn roomArrival(io: std.Io, allocator: std.mem.Allocator, image: anytype, rooms: []const region.RoomRef, dest: catalog_reader.CatalogEntry, number: u8, x: u8, y: u8, coordinates: ArrivalCoordinates) !?MenuTarget {
    const target = for (rooms) |ref| {
        if (ref.room == number and std.mem.eql(u8, ref.file, dest.path)) break ref;
    } else return null;
    const data = try image.extract(io, allocator, dest.lba, dest.size);
    defer allocator.free(data);
    const grid = (try destinationGrid(allocator, data, number)) orelse return null;
    defer grid.deinit(allocator);
    return .{ .destination = target.id, .spawn = coordinates.spawn(grid, x, y) orelse return null };
}

fn resolveGraphWorldTarget(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog_reader.CatalogEntry, operands: []const u8) !?MenuTarget {
    const world = world_points.regionFor(operands[1]) orelse return null;
    const source = for (entries) |entry| {
        if (!entry.dir and std.mem.eql(u8, entry.path, world.sourcePath())) break entry;
    } else return null;
    const data = try image.extract(io, allocator, source.lba, source.size);
    defer allocator.free(data);
    const dims = (try world_maps.decodeHeader(data)).dimensions;
    // World tiles are 16 px; this legacy packet exports the camera plus
    // foot anchor in 8 px field cells, even outside the town grid.
    const x = @as(u16, operands[2]) + 10;
    const y = @as(u16, operands[3]) + 8;
    if (x >= 2 * dims.columns or y >= 2 * dims.rows) return null;
    return .{ .destination = world.roomId(), .spawn = .{ .x = @as(i64, x) * 8, .y = @as(i64, y) * 8 } };
}

fn validRetainedWorldExit(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog_reader.CatalogEntry, directories: world_points.Directories, file: []const u8, operands: []const u8) !bool {
    var found = false;
    for (directories, 0..) |directory, i| {
        for (directory.field_sources) |maybe_source| {
            if (maybe_source) |source| if (std.mem.eql(u8, source.path, file)) break;
        } else continue;
        const region_index: u8 = @intCast(i);
        const explicit = [_]u8{ 0xFB, region_index, operands[1], operands[2] };
        if (try resolveGraphWorldTarget(io, allocator, image, entries, &explicit) == null) return false;
        found = true;
    }
    return found;
}

fn resolveGraphPointExit(io: std.Io, allocator: std.mem.Allocator, image: anytype, directories: world_points.Directories, rooms: []const region.RoomRef, pc: usize, operands: []const u8) !?GraphHandoff {
    const transfer = region.FieldTransfer.decode(operands) catch return null;
    if (transfer != .room or transfer.room.area != .point) return null;
    const source = transfer.room.area.point;
    const area = source.region orelse return null;
    if (area >= directories.len) return null;
    const world = world_points.regionFor(area);
    // Region I has a field directory but no world map. Its story
    // handoff must not publish a world-map entry.
    if (world == null and !std.mem.eql(u8, operands, &.{ 0xFA, 8, 0, 0, 23, 23 })) return null;
    const directory = directories[area];
    const point = source.index;
    if (point >= directory.field_sources.len or (world != null and point >= directory.points.len)) return null;
    const dest = directory.field_sources[point] orelse return null;
    const target = (try roomArrival(io, allocator, image, rooms, dest, transfer.room.number, transfer.room.x, transfer.room.y, .travel_sentinels)) orelse return null;
    return .{
        .pc = pc,
        .point = null,
        .world_entry = if (world) |map| try std.fmt.allocPrint(allocator, "{s}_point_{d}", .{ map.roomId(), point }) else null,
        .target = target,
    };
}

fn tierDeparturePrelude(data: []const u8, graph: region.FieldGraph) bool {
    const rows = graph.instructions;
    if (rows.len < 3 or !std.mem.startsWith(u8, data[rows[0].row.pc..], &.{ 0x41, 0x19, 0x41, 0xA5, 0x0A, 0x19 })) return false;
    return std.mem.startsWith(u8, data[rows[rows.len - 1].row.pc..], &.{ 3, 0xFD, 3, 2, 0xFF, 0xFF, 0xFD });
}

fn castleMuster(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id == 4 and
        std.mem.startsWith(u8, raw, &.{ 0x0A, 5, 0x32, 1, 4, 1, 3, 3, 0, 1, 5, 0x33 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 512)], &.{ 0x37, 0x38, 3, 0xFA, 1, 24, 0, 17, 38, 0xFD }) != null;
}

fn capitalTierDeparture(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id == 115 and
        std.mem.startsWith(u8, raw, &.{ 0x41, 0x19, 9, 0xD6, 0x10, 0x10, 43, 29, 0x10, 41, 29 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 1024)], &.{ 9, 31, 64, 0x45, 17, 0x45, 21, 0x45, 7, 3, 0xFD, 0, 0, 16, 43, 0xFD }) != null;
}

fn checkpointTierDeparture(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 0 and entity.id == 0 and
        std.mem.startsWith(u8, raw, &.{ 0x45, 0xFF, 30, 0x45, 0xFF, 21, 0x45, 0xFF, 27 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 512)], &.{ 9, 29, 16, 3, 0xFD, 4, 0, 31, 25, 0xFD }) != null;
}

fn castleMusterWithoutArt(data: []const u8, entity: region.Entity) bool {
    return castleMuster(data, entity) or (entity.flags == 3 and (entity.id == 2 or entity.id == 14) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD}));
}

fn resolveCastleTier(io: std.Io, allocator: std.mem.Allocator, image: anytype, directories: world_points.Directories, rooms: []const region.RoomRef, main_body: []const u8, pc: usize, operands: []const u8) !?[]const GraphHandoff {
    if (operands.len != 5 or operands[0] != 0xFD) return null;
    const bases = try catalog_reader.vword(main_body, items.main_base, 0x801716D8);
    var routes: std.ArrayList(GraphHandoff) = .empty;
    for ([_]u5{ 0, 8, 16 }) |shift| {
        const point = std.math.add(u8, @truncate(bases >> shift), operands[1]) catch return null;
        if (shift == 0 and point < directories[1].field_sources.len and directories[1].field_sources[point] == null) continue;
        var route = (try resolveGraphPointExit(io, allocator, image, directories, rooms, pc, &.{ 0xFA, 1, point, operands[2], operands[3], operands[4] })) orelse return null;
        route.point = point;
        route.world_entry = null;
        try routes.append(allocator, route);
    }
    return routes.items;
}

fn resolveCheckpointWar(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog_reader.CatalogEntry, directories: world_points.Directories, rooms: []const region.RoomRef, pc: usize) !?GraphHandoff {
    const source = for (entries) |entry| {
        if (!entry.dir and std.mem.endsWith(u8, entry.path, "/WAR_KITA.BIN")) break entry;
    } else return null;
    const data = try image.extract(io, allocator, source.lba, source.size);
    defer allocator.free(data);
    for ([_]usize{ 0x16CD0, 0x16CD8, 0x16CE0, 0x16CE8, 0x16CF8, 0x16D14, 0x16D20 }, [_]u32{ 0x8C63DB24, 0xA0620002, 0x8C63DB24, 0xA0620000, 0xA0400001, 0xA4620004, 0xA4620006 }) |offset, word| {
        if (!callbackWords(data, offset, &.{word})) return null;
    }
    var args = [_]u8{ 0xFA, 0, 0, 0, 0, 0 };
    for ([_]usize{ 0x16CD4, 0x16CE4, 0x16D10, 0x16D18 }, [_]usize{ 1, 2, 4, 5 }) |offset, index| {
        const word = try readU32(data, offset);
        if (word >> 8 != 0x340200) return null;
        args[index] = @truncate(word);
    }
    return resolveGraphPointExit(io, allocator, image, directories, rooms, pc, &args);
}

fn resolveLaterCastleWar(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog_reader.CatalogEntry, directories: world_points.Directories, rooms: []const region.RoomRef, pc: usize, mode: u8) !?GraphHandoff {
    const path: []const u8, const start: usize, const end: usize, const digest: []const u8, const fields: [5]usize = switch (mode) {
        4 => .{ "/WAR_TEO1.BIN", 0x1627C, 0x162CC, "2793a3f817ae730e6987482c96ddf00c5d8b50e4272de901e303021ce318887b", .{ 0x16280, 0x16290, 0, 0x162BC, 0x162BC } },
        5 => .{ "/WAR_TEO2.BIN", 0x16458, 0x164AC, "dfa4d2086603775bf2f539fd728bdd02b8758070eef0030105df5b72919ad415", .{ 0x16460, 0x16470, 0x16460, 0x1649C, 0x1649C } },
        7 => .{ "/WAR_SHAS.BIN", 0x16CD0, 0x16D24, "ae8eb6341d068307b3cda0a53bf4601b8283acf58ce5b74cb04380b54b8e5778", .{ 0x16CD4, 0, 0, 0x16D10, 0x16D18 } },
        8 => .{ "/WAR_LAST.BIN", 0x16CD0, 0x16D20, "d3724b1adf0dae399a7da3d66c55ae4bbe73d1f8ec0d8256f19ec59b306b53b1", .{ 0, 0x16CE4, 0x16CF4, 0x16D10, 0x16D10 } },
        else => return null,
    };
    const source = for (entries) |entry| {
        if (!entry.dir and std.mem.endsWith(u8, entry.path, path)) break entry;
    } else return null;
    const data = try image.extract(io, allocator, source.lba, source.size);
    defer allocator.free(data);
    if (end > data.len or !std.mem.eql(u8, &identity.sha256Hex(data[start..end]), digest)) return null;
    var args = [_]u8{ 0xFA, 0, 0, 0, 0, 0 };
    for (args[1..], fields) |*operand, offset| {
        if (offset != 0) operand.* = @truncate(try readU32(data, offset));
    }
    return resolveGraphPointExit(io, allocator, image, directories, rooms, pc, &args);
}

fn siblingRoomId(allocator: std.mem.Allocator, room: []const u8, number: u8) ![]const u8 {
    const prefix = room[0 .. std.mem.lastIndexOf(u8, room, "_room_") orelse return error.UnsupportedRoom];
    return std.fmt.allocPrint(allocator, "{s}_room_{d}", .{ prefix, number });
}

fn terminalSelfAlign(data: []const u8, instruction: region.FieldInstruction, interaction: bool) bool {
    const row = instruction.row;
    // This is the reference's ordinary-scene alignment projection. A
    // same-room interaction may intentionally reload actor constructors.
    return !interaction and row.op == 3 and row.operands.len == 3 and row.operands[0] < 0x80 and row.operands[1] < 254 and row.operands[2] < 254 and
        instruction.successors.len == 0 and std.mem.startsWith(u8, sourceTail(data, instruction.end), &.{0xFD});
}

// MAIN's local request has no same-room bypass. Do not project it to alignment
// when a preceding story write can retire the interaction's own constructor.
fn constructorReload(data: []const u8, classifier_pc: ?usize, graph: region.FieldGraph, instruction: region.FieldInstruction) bool {
    if (!terminalSelfAlign(data, instruction, false)) return false;
    const classifier = sourceTail(data, classifier_pc);
    if (classifier.len == 0 or (classifier[0] != 7 and classifier[0] != 8)) return false;
    if (graph.instructions.len > 512) return false;
    var reaches_warp: std.StaticBitSet(512) = .empty;
    var pending: [512]usize = undefined;
    pending[0] = instruction.row.pc;
    var count: usize = 1;
    var visited: usize = 0;
    while (visited < count) : (visited += 1) {
        for (graph.instructions, 0..) |row, i| {
            if (!reaches_warp.isSet(i) and std.mem.indexOfScalar(usize, row.successors, pending[visited]) != null) {
                reaches_warp.set(i);
                pending[count] = row.row.pc;
                count += 1;
            }
        }
    }
    var cursor: usize = 0;
    while (cursor + 3 <= classifier.len and cursor < 24) : (cursor += 3) {
        const test_op = classifier[cursor];
        if (test_op != 7 and test_op != 8) break;
        const mask = classifier[cursor + 2];
        if (mask == 0) return false;
        var predecessors = reaches_warp.iterator(.{});
        while (predecessors.next()) |i| {
            const prior = graph.instructions[i];
            if (prior.row.operands.len != 2) continue;
            const write = prior.row.op;
            if (prior.row.operands[0] == classifier[cursor + 1] and
                ((test_op == 8 and write == 9 and prior.row.operands[1] & mask == mask) or
                    (test_op == 7 and write == 0x29 and prior.row.operands[1] & mask != 0))) return true;
        }
    }
    return false;
}

fn compileQualifiedWarp(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, explicit_grid: ?collision.Grid) !Compiled {
    if (spec.direct_warps.len == 0)
        return compileRoomTransition(allocator, data, spec, index, entity, program_id, conditions, selection, explicit_grid.?);
    const warp = spec.direct_warps[index] orelse return error.UnsupportedScript;
    const grid = (try destinationGrid(allocator, data, warp.room)) orelse return error.UnsupportedRoom;
    defer grid.deinit(allocator);
    var exit_spec = spec;
    exit_spec.transition_room = warp.room;
    exit_spec.transition_destination = try siblingRoomId(allocator, spec.id, warp.room);
    var normalized_entity = entity;
    normalized_entity.stream_offsets[2] = entity.stream_offsets[2].? + warp.local_prefix;
    return compileRoomTransition(allocator, data, exit_spec, index, normalized_entity, program_id, conditions, selection, grid);
}

pub const WheelMedia = struct {
    clips: [4]@import("field").Clip,
    cues: [2]bool = @splat(false),
};

const wheel_cues = [2]u16{ 0x505, 0x52A };
const wheel_monster = "vb3_room_28_actor_06_200";
const wheel_sources = [3]struct { first: usize, end: usize, rows: usize, actor: []const u8, tracks: usize }{
    .{ .first = 0x40E38, .end = 0x40F7D, .rows = 132, .actor = "vb3_room_28_spin_2_hero", .tracks = 1 },
    .{ .first = 0x40F80, .end = 0x40FBB, .rows = 21, .actor = "vb3_room_28_return_hero", .tracks = 2 },
    .{ .first = 0x40FBC, .end = 0x41101, .rows = 132, .actor = "vb3_room_28_spin_4_hero", .tracks = 1 },
};

/// Only the wheel needs canonical room and sound metadata. Absent package
/// metadata does not qualify it; other rooms keep using opening art as before.
pub fn loadWheelMedia(io: std.Io, allocator: std.mem.Allocator, canonical: []const u8, legacy_allowed: bool) !?WheelMedia {
    var dir = std.Io.Dir.cwd().openDir(io, canonical, .{}) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer dir.close(io);
    const room_zon = try readOptionalMetadata(dir, io, allocator, "room.zon", 32 * 1024 * 1024);
    const clips = if (room_zon) |bytes| blk: {
        const RoomMedia = struct {
            rooms: []const struct { id: []const u8, wheel_map: ?u32 = null },
            player_clips: []const @import("field").Clip,
        };
        const room = try zon_load.parseFromSliceLeaky(RoomMedia, allocator, bytes, .{ .ignore_unknown_fields = true });
        for (room.rooms) |row| {
            if (std.mem.eql(u8, row.id, "vb3_room_28") and row.wheel_map != null) break;
        } else return null;
        break :blk room.player_clips;
    } else blk: {
        if (!legacy_allowed) return null;
        const bytes = (try readOptionalMetadata(dir, io, allocator, "room.json", 32 * 1024 * 1024)) orelse return null;
        const RoomMedia = struct {
            rooms: []const struct { id: []const u8, wheel_map: ?std.json.Value = null },
            player_clips: ?[]const @import("field").Clip = null,
        };
        const room = try std.json.parseFromSliceLeaky(RoomMedia, allocator, bytes, .{ .ignore_unknown_fields = true });
        for (room.rooms) |row| {
            if (std.mem.eql(u8, row.id, "vb3_room_28") and row.wheel_map != null) break;
        } else return null;
        break :blk room.player_clips orelse return null;
    };
    if (clips.len == 0) return null;
    if (clips.len != 4) return error.ArtClipMissing;

    var result: WheelMedia = .{ .clips = clips[0..4].* };
    const AudioMedia = struct { cues: []const struct { id: u16 } };
    const audio = if (try readOptionalMetadata(dir, io, allocator, "audio/sfx/battle_sfx.zon", 1024 * 1024)) |bytes|
        try zon_load.parseFromSliceLeaky(AudioMedia, allocator, bytes, .{ .ignore_unknown_fields = true })
    else legacy: {
        if (!legacy_allowed) return result;
        const bytes = (try readOptionalMetadata(dir, io, allocator, "audio/sfx/battle_sfx.json", 1024 * 1024)) orelse return result;
        break :legacy try std.json.parseFromSliceLeaky(AudioMedia, allocator, bytes, .{ .ignore_unknown_fields = true });
    };
    for (audio.cues) |row| {
        if (std.mem.indexOfScalar(u16, &wheel_cues, row.id)) |slot| result.cues[slot] = true;
    }
    return result;
}

fn readOptionalMetadata(dir: std.Io.Dir, io: std.Io, allocator: std.mem.Allocator, name: []const u8, limit: usize) !?[]const u8 {
    return dir.readFileAlloc(io, name, allocator, .limited(limit)) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
}

fn wheelDoor(data: []const u8, main_body: []const u8, entity: region.Entity, offset: usize) !DirectWarp {
    const tail = sourceTail(data, entity.stream_offsets[2]);
    // The paired music requests are omitted by the reference only at these
    // wheel exits. Do not widen localWarpPrefix for unrelated doors.
    if (entity.stream_offsets[2] != offset or tail.len < 9 or
        !std.mem.startsWith(u8, tail, &.{ 0x41, 7, 0x41, 0x34, 3 }) or tail[8] != 0xFD or
        !reviewedWarpRequest(main_body, 7) or !reviewedWarpRequest(main_body, 0x34) or
        !isDirectWarpPredicate(sourceTail(data, entity.stream_offsets[1]))) return error.UnsupportedScript;
    return .{ .room = tail[5], .x = tail[6], .y = tail[7], .local_prefix = 4 };
}

fn wheelActor(selector: u8, proxy: []const u8) ![]const u8 {
    return switch (selector) {
        0 => wheel_monster,
        0x40 => proxy,
        0x80 => "hero",
        else => error.UnsupportedScript,
    };
}

fn wheelText(box: u8, text_id: []const u8) CommandBuilder {
    var text_cmd = command(.text);
    text_cmd.set(.box, @intCast(box));
    text_cmd.set(.text, text_id);
    var wait = WaitBuilder.from(.{ .kind = .text });
    wait.set(.id, text_id);
    text_cmd.setRecord(.wait, wait);
    return text_cmd;
}

fn wheelBoxRequires(a: std.mem.Allocator, box: u8) !WaitBuilder {
    var requires = WaitBuilder.from(.{ .kind = .box_closed });
    requires.set(.id, try std.fmt.allocPrint(a, "box_{d}", .{box}));
    return requires;
}

fn wheelAcquired(a: std.mem.Allocator, main_body: []const u8, room: []const u8, program: []const u8, reward: u8, texts: *TextList, local_anchors: *DialogueAnchors, cmds: *CommandList) !void {
    const hero: []const u8 = "hero";
    try local_anchors.append(a, .{ .program = program, .command = @intCast(cmds.items.len), .box = 0, .actor = hero });
    var open = command(.open_box);
    open.set(.box, 0);
    open.set(.actor, hero);
    open.setRecord(.requires, try wheelBoxRequires(a, 0));
    try cmds.append(a, open);
    const text_id = try internBodyText(a, texts, room, try acquisitionTokens(a, main_body, reward));
    try cmds.append(a, wheelText(0, text_id));
}

fn appendWheelActors(a: std.mem.Allocator, data: []const u8, media: WheelMedia, actors: *ActorList, content: *EventActors) !void {
    var poses: @FieldType(RoomActor, "poses") = undefined;
    const clips = media.clips;
    for (clips, [_]@FieldType(RoomActor, "facing"){ .down, .up, .left, .right }, &poses) |clip, direction, *pose| {
        if (clip.direction != direction or clip.idle_frame >= clip.frames.len) return error.ArtClipMissing;
        pose.* = clip.frames[clip.idle_frame];
    }
    for ([_]usize{ 3, 2, 4 }) |index| {
        const source = wheel_sources[index - 2];
        // First alignment, then the single dynamic Hero constructor.
        const spawn = data[source.first + 3 ..][0..6];
        if (!std.mem.startsWith(u8, spawn, &.{ 0x34, 1, 8, 0 })) return error.UnsupportedScript;
        try actors.append(a, .{
            .id = source.actor,
            .entity = @intCast(index),
            .poses = poses,
            .clips = clips,
            .scene_actor = .{ .character = spawn[2], .x = @as(i32, spawn[4]) * 8, .y = @as(i32, spawn[5]) * 8 },
        });
        try content.append(a, .{ .id = source.actor });
    }
}

fn compileWheelScene(a: std.mem.Allocator, data: []const u8, main_body: []const u8, record: region.RoomRecord, spec: RoomSpec, index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, bindings: *const ItemBindings, texts: *TextList, tracks: *EventTracks, half_width: usize, half_height: usize) !Compiled {
    const source = wheel_sources[index - 2];
    if (entity.stream_offsets[2] != source.first) return error.UnsupportedScript;
    const rows = try region.decodeStream(a, data[0..source.end], source.first, source.rows + 1);
    defer a.free(rows);
    if (rows.len != source.rows or rows[rows.len - 1].pc + 1 != source.end or rows[0].op != 0x10) return error.UnsupportedScript;

    const returning = index == 3;
    const proxy: []const u8 = source.actor;
    const prog: []const u8 = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    var offsets: [132]?usize = @splat(null);
    const Branch = struct { cmd: usize, targets: [7]usize, count: usize };
    const FullBag = struct { cmd: usize, item: u8, id: []const u8, ticks: u8 };
    var branches: std.ArrayList(Branch) = .empty;
    defer branches.deinit(a);
    var bags: std.ArrayList(FullBag) = .empty;
    defer bags.deinit(a);
    var reward: ?u8 = null;
    var i: usize = 0;
    const initial_tracks = tracks.items.len;
    while (i < rows.len) : (i += 1) {
        const row = rows[i];
        if (row.unknown_layout or row.null_table) return error.UnsupportedScript;
        offsets[i] = cmds.items.len;
        const args = row.operands;
        var cmd: CommandBuilder = undefined;
        switch (row.op) {
            0x02 => cmd = command(.wait_for_accept),
            0x30 => cmd = command(.continue_tick),
            0x31 => cmd = command(.yield_tick),
            0x33 => cmd = command(.wait_tracks),
            0x46 => cmd = command(.wait_event_flags_low2),
            0xFD => cmd = command(.end_stream),
            0xF0, 0xF8...0xFC => cmd = command(.label),
            0x00 => {
                cmd = command(.open_fixed_box);
                cmd.set(.box, args[0]);
                cmd.set(.x, @intCast(@as(i64, args[1]) * 8 + 10));
                cmd.set(.y, @intCast(@as(i64, args[2]) * 8 + 16));
                cmd.set(.width, @intCast((@as(i64, args[3]) + 8) * 8));
                cmd.set(.height, @intCast(@as(i64, args[4]) * 12));
                cmd.setRecord(.requires, try wheelBoxRequires(a, args[0]));
            },
            0x01, 0x0C => {
                cmd = command(.close_box);
                cmd.set(.box, @intCast(if (row.op == 1) args[0] else 0));
            },
            0x07 => {
                if (i + 1 == rows.len) return error.UnsupportedScript;
                const next = rows[i + 1];
                if (args[1] != 1 or next.op != 7 or next.operands.len != 3 or next.operands[0] != args[0] or next.operands[1] != 2) return error.UnsupportedScript;
                i += 1;
                cmd = command(if (args[0] == 0x80) .place_hero else .place_actor);
                cmd.set(.x, @intCast(@as(i64, args[2]) * 8));
                cmd.set(.y, @intCast(@as(i64, next.operands[2]) * 8));
                if (args[0] != 0x80) cmd.set(.actor, try wheelActor(args[0], proxy));
            },
            0x08 => {
                if (args[0] >= 4) return error.UnsupportedScript;
                cmd = command(.pan);
                cmd.set(.dx, @intCast(@as(i32, @bitCast(try catalog_reader.vword(main_body, items.main_base, 0x80171860 + @as(u32, args[0]) * 4)))));
                cmd.set(.dy, @intCast(@as(i32, @bitCast(try catalog_reader.vword(main_body, items.main_base, 0x80171870 + @as(u32, args[0]) * 4)))));
                cmd.set(.updates, @intCast(@as(i64, args[1]) * 4));
                var wait = WaitBuilder.from(.{ .kind = .pan });
                wait.set(.id, "pan");
                cmd.setRecord(.wait, wait);
            },
            0x0A => {
                try appendReplyTiming(a, &cmds, .{ .ticks = args[0] });
                continue;
            },
            0x10 => {
                try appendHeroAlignment(a, &cmds, .{ .x = @as(i64, args[0]) * 8, .y = @as(i64, args[1]) * 8 });
                continue;
            },
            0x11 => {
                if (args[1] > 3) return error.UnsupportedScript;
                cmd = command(.actor_transition);
                cmd.set(.actor, try wheelActor(args[0], proxy));
                cmd.set(.transition, @intCast(try catalog_reader.vword(main_body, items.main_base, 0x80171B98 + @as(u32, args[1]) * 4)));
            },
            0x1C => cmd = wheelText(args[0], try bodyText(a, data, record, (try messages.Reference.fromRow(row)).overlay, spec.id, texts)),
            0x22 => {
                cmd = command(switch (args[0]) {
                    0 => .wheel_spin,
                    1 => .wheel_restore,
                    2 => .wheel_turn,
                    3 => .wheel_align,
                    else => return error.UnsupportedScript,
                });
                if (args[0] == 2) cmd.set(.updates, args[1]);
            },
            0x2F => {
                var branch: Branch = .{ .cmd = cmds.items.len, .targets = undefined, .count = args.len };
                if (args.len == 7 and args[0] == 0x87) {
                    cmd = command(.branch_wheel);
                    branch.targets[0] = i + 1;
                    for (args[1..], 1..) |label, slot| branch.targets[slot] = try wheelLabel(rows, i + 1, label);
                } else if (args.len == 2 and args[0] == 0x82 and reward != null) {
                    cmd = command(.jump);
                    branch.count = 1;
                    branch.targets[0] = try wheelLabel(rows, i + 1, args[1]);
                } else return error.UnsupportedScript;
                try branches.append(a, branch);
            },
            0x32 => {
                if (args.len != 4 or args[0] != 0x40 or (args[1] != 0 and args[1] != 2) or args[3] != 5) return error.UnsupportedScript;
                const prefix = if (returning) "vb3_room_28_return" else try std.fmt.allocPrint(a, "vb3_room_28_spin_{d}", .{index});
                const track_id = try std.fmt.allocPrint(a, "{s}_track_{x:0>5}", .{ prefix, row.pc });
                const steps = try a.dupe(EventTrackCommand, &.{
                    .{ .kind = .move, .direction = if (args[1] == 0) .up else .down, .cells = args[2] },
                    .{ .kind = .finish },
                });
                try tracks.append(a, .{ .id = track_id, .actor = source.actor, .commands = steps });
                cmd = command(.queue_track);
                cmd.set(.track, track_id);
            },
            0x34, 0x39 => {
                cmd = command(if (row.op == 0x34) .spawn_actor else .release_actor);
                cmd.set(.actor, proxy);
            },
            0x3A => {
                if (args[0] != 0x80) return error.UnsupportedScript;
                // MAIN's ordinary camera focuses at (152,112) and clamps to
                // the (320,240) viewport after moving Hero to the align cell.
                const alignment = rows[0].operands;
                var camera = command(.set_camera);
                camera.set(.x, @intCast(std.math.clamp(@as(i64, alignment[0]) * 8 - 152, 0, @as(i64, @intCast(half_width)) * 8 - 320)));
                camera.set(.y, @intCast(std.math.clamp(@as(i64, alignment[1]) * 8 - 112, 0, @as(i64, @intCast(half_height)) * 8 - 240)));
                try cmds.append(a, camera);
                cmd = command(.hide_hero);
            },
            0x41 => {
                const cue = try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + @as(u32, args[0]) * 2);
                const cue_index = std.mem.indexOfScalar(u16, &wheel_cues, cue) orelse return error.UnsupportedScript;
                const available = spec.wheel.?.cues[cue_index];
                // Preserve the source command's slot for branch offsets when
                // the cue has not been packaged; never invent playback.
                cmd = command(if (available) .play_sound else .label);
                if (available) cmd.set(.cue, @intCast(cue));
            },
            0x43 => {
                if (!std.mem.eql(u8, args, &.{ 8, 0 })) return error.UnsupportedScript;
                cmd = wheelOverload(bindings.get(reward orelse return error.UnsupportedScript) orelse return error.InvalidService);
            },
            0x47 => {
                if (!std.mem.eql(u8, args, &.{0})) return error.UnsupportedScript;
                cmd = command(.battle);
                cmd.set(.battle, "vb3_wheel_monster");
                cmd.set(.defeat_ends_run, true);
            },
            0x49 => {
                if (args[0] == 0xFE) {
                    try wheelAcquired(a, main_body, spec.id, prog, reward orelse return error.UnsupportedScript, texts, &anchors, &cmds);
                    continue;
                }
                if (i + 5 >= rows.len or rows[i + 1].op != 0x49 or !std.mem.eql(u8, rows[i + 1].operands, &.{0xFE}) or
                    rows[i + 2].op != 2 or rows[i + 3].op != 0x0C or rows[i + 4].op != 0x46) return error.UnsupportedScript;
                reward = args[0];
                const item: []const u8 = bindings.get(args[0]) orelse return error.InvalidService;
                try bags.append(a, .{ .cmd = cmds.items.len, .item = args[0], .id = item, .ticks = if (rows[i + 5].op == 0x0A) rows[i + 5].operands[0] else 0 });
                cmd = command(.chest_grant);
                cmd.set(.item_name, item);
                cmd.set(.failure_target, 0);
            },
            0x4B => {
                if (args.len != 2 or args[1] != 0xFF or (args[0] != 3 and args[0] != 4)) return error.UnsupportedScript;
                cmd = command(if (args[0] == 3) .party_gain_experience else .party_lose_experience);
            },
            else => return error.UnsupportedScript,
        }
        try cmds.append(a, cmd);
    }
    for (branches.items) |branch| {
        const cmd = &cmds.items[branch.cmd];
        if (branch.count == 1) {
            cmd.set(.target, @intCast(offsets[branch.targets[0]] orelse return error.UnsupportedScript));
        } else {
            var targets: std.ArrayList(u16) = .empty;
            for (branch.targets[0..branch.count]) |target|
                try targets.append(a, @intCast(offsets[target] orelse return error.UnsupportedScript));
            cmd.set(.targets, targets.items);
        }
    }
    for (bags.items) |bag| {
        cmds.items[bag.cmd].set(.failure_target, @intCast(cmds.items.len));
        try wheelAcquired(a, main_body, spec.id, prog, bag.item, texts, &anchors, &cmds);
        try cmds.append(a, command(.wait_for_accept));
        var close = command(.close_box);
        close.set(.box, 0);
        try cmds.append(a, close);
        try appendReplyTiming(a, &cmds, .{ .wait = true, .ticks = bag.ticks });
        try cmds.append(a, wheelOverload(bag.id));
        try cmds.append(a, command(.end_stream));
    }
    if (tracks.items.len - initial_tracks != source.tracks or cmds.items.len != (if (returning) @as(usize, 20) else 141) or
        anchors.items.len != (if (returning) @as(usize, 0) else 4)) return error.UnsupportedScript;
    return finishChoiceProgram(a, prog, index, .none, conditions, selection, cmds, &anchors);
}

fn wheelLabel(rows: []const region.EventRow, start: usize, label: u8) !usize {
    for (rows[start..], start..) |row, i| {
        if (row.op == label) return i;
    }
    return error.UnsupportedScript;
}

fn wheelOverload(item: []const u8) CommandBuilder {
    var overload = command(.item_overload);
    overload.set(.item_name, item);
    return overload;
}

const FieldRoom = @import("field_events").BattleRooms.Room;
const EventContent = @FieldType(FieldRoom, "content");
const EventActor = std.meta.Child(@FieldType(EventContent, "actors"));
const EventActors = std.ArrayList(EventActor);
const EventStoryValue = std.meta.Child(@FieldType(EventContent, "story_values"));
const EventTrack = std.meta.Child(@FieldType(EventContent, "tracks"));
const EventTrackCommand = std.meta.Child(@FieldType(EventTrack, "commands"));
const EventTracks = std.ArrayList(EventTrack);

// Command projections retain explicit field presence for the historical digest.
const EventIdentity = struct {
    schema: []const u8,
    id: []const u8,
    content_sha256: []const u8 = "",
    story_values: []const EventStoryValue,
    actors: []const EventActor,
    texts: []const EventText,
    tracks: []const EventTrack,
    programs: []const ProgramBuild,
    forward_branches: ?bool,
};

fn eventIdentityField(value: anytype, comptime name: []const u8) bool {
    const T = @TypeOf(value);
    if (T == EventActor) return std.mem.eql(u8, name, "id");
    if (T == field_ast.Token and @typeInfo(@FieldType(T, name)) == .optional) return @field(value, name) != null;
    if (T == EventTrackCommand and @typeInfo(@FieldType(T, name)) == .optional) return @field(value, name) != null;
    if (T == ProgramBuild and @typeInfo(@FieldType(T, name)) == .optional) return @field(value, name) != null;
    // Include explicitly written zero/false values, not just non-defaults.
    if (T == field_ast.Selection) {
        if (comptime std.mem.eql(u8, name, "kind")) return true;
        const has = struct {
            fn field(comptime key: []const u8) bool {
                return std.mem.eql(u8, name, key);
            }
        }.field;
        return switch (value.kind) {
            .hero_x_inclusive, .hero_y_inclusive => has("min") or has("max"),
            .pressed_mask => has("mask"),
            .party_absent, .party_contains, .party_count_equals, .recruit_count_at_least, .recruit_present, .recruit_absent, .recruit_ever => has("index"),
            .has_item => has("index") or has("require_key"),
            .level_at_least => has("index") or has("min"),
            .stage_at_least => has("min"),
            .random_chance => has("divisor"),
            .room_mask_set, .room_mask_clear => has("index") or has("mask"),
            .money_at_least => has("amount"),
            else => false,
        };
    }
    if (T == EventIdentity and comptime std.mem.eql(u8, name, "content_sha256")) return value.content_sha256.len != 0;
    if (T == EventIdentity and comptime std.mem.eql(u8, name, "forward_branches")) return value.forward_branches != null;
    return true;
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

const RoomActor = std.meta.Child(@FieldType(FieldRoom, "actors"));
const ActorList = std.ArrayList(RoomActor);
const population_types = @import("scene_population");
const PopulationEntities = std.ArrayList(population_types.Entity);
const PopulationPrograms = std.ArrayList(population_types.Program);

fn populationPredicate(predicate: Predicate) population_types.Predicate {
    return .{ .pointer_state = if (predicate.present) .present else .null, .terms = predicate.terms };
}

fn populationIdentityField(value: anytype, comptime name: []const u8) bool {
    // Population identity was computed before the hash field was inserted.
    // Only predicate terms used sparse fields; entity nulls were explicit.
    if (@TypeOf(value) == population_types.Packet and comptime std.mem.eql(u8, name, "content_sha256"))
        return value.content_sha256.len != 0;
    if (@TypeOf(value) == Term) {
        if (comptime std.mem.eql(u8, name, "require_key")) return value.kind == .has_item;
        if (@typeInfo(@FieldType(Term, name)) == .optional) return @field(value, name) != null;
    }
    return true;
}
const CompiledRoom = struct { room: FieldRoom, legacy: ?std.json.Value = null };

fn residentCollision(allocator: std.mem.Allocator, data: []const u8, entities: []const region.Entity) !runtime_events.ResidentCollision {
    const Blocker = std.meta.Child(@FieldType(runtime_events.ResidentCollision, "fixed"));
    var fixed: std.ArrayList(Blocker) = .empty;
    var live_actors = false;
    for (entities) |entity| {
        switch (entity.flags & 3) {
            3 => live_actors = true,
            2 => {
                const when = if (entity.flags & 0x800 != 0) conditional: {
                    const classifier = try decodePredicate(allocator, data, entity.stream_offsets[0]);
                    if (!classifier.present) continue;
                    break :conditional classifier.terms;
                } else &.{};
                try fixed.append(allocator, .{ .x = @as(i32, entity.x_half) * 8, .y = @as(i32, entity.y_half) * 8, .when = when });
            },
            else => {},
        }
    }
    return .{ .live_actors = live_actors, .fixed = try fixed.toOwnedSlice(allocator) };
}

fn compileRoom(allocator: std.mem.Allocator, source: SourceExtent, data: []const u8, clips: field_art.ClipIndex, portraits: field_art.PortraitIndex, bindings: *const ItemBindings, main_body: []const u8, spec: RoomSpec, emit_legacy: bool) !CompiledRoom {
    const lowered = try lowerRoom(allocator, source, data, clips, portraits, bindings, main_body, spec, !emit_legacy);
    return lowered.finish(allocator, emit_legacy);
}

fn lowerRoom(allocator: std.mem.Allocator, source: SourceExtent, data: []const u8, clips: field_art.ClipIndex, portraits: field_art.PortraitIndex, bindings: *const ItemBindings, main_body: []const u8, spec: RoomSpec, include_collision: bool) !LoweredRoom {
    const record = (try region.roomRecord(data, spec.number)) orelse return error.UnsupportedRoom;
    const section = (try region.sectionOffset(data, record.section)) orelse return error.UnsupportedRoom;
    const half_width = try readU16(data, section) * 2;
    const half_height = try readU16(data, section + 2) * 2;
    const entities = try region.roomEntities(allocator, data, record);
    const action_room: ActionRoom = .{
        .entities = entities,
        .party_ids = spec.graph.party_ids,
        .section = section,
        .half_width = half_width,
        .half_height = half_height,
        .scenery_count = try readU16(data, section + 0x24),
    };
    const scenes = spec.entity_scenes orelse try identifyEntityScenes(allocator, data, entities);
    defer if (spec.entity_scenes == null) allocator.free(scenes);
    const graph_owned = spec.graph.mode != .none and for (spec.graph.owners) |owner| {
        if (owner != null) break true;
    } else false;
    var ground: ?collision.Grid = null;
    defer if (ground) |grid| grid.deinit(allocator);
    if (spec.kind == .doorway or spec.kind == .ordinary_dialogue_transition or spec.graph.mode == .motion or spec.companion_departure != null or spec.companion_arrivals.len != 0) ground = try collision.loadGroundGrid(allocator, data, section);
    var transition_ground: ?collision.Grid = null;
    defer if (transition_ground) |grid| grid.deinit(allocator);
    if (spec.direct_warps.len == 0 and (spec.kind == .transition or spec.kind == .transition_conversation or spec.kind == .ordinary_dialogue_transition or spec.kind == .conversation_transition)) {
        transition_ground = (try destinationGrid(allocator, data, spec.transition_room)) orelse return error.UnsupportedRoom;
    }

    var population_entities: PopulationEntities = .empty;
    var population_programs: PopulationPrograms = .empty;
    var actors: ActorList = .empty;
    var previous_actor_omissions: std.ArrayList(u8) = .empty;
    var content_actors: EventActors = .empty;
    var content_texts: TextList = .empty;
    var prefix_texts: std.ArrayList(EventText) = .empty;
    var prefixes: DialogueSpeakers = .empty;
    var images: DialogueImages = .empty;
    var recruit_dialogue: DialoguePool = .{ .portraits = portraits, .texts = &content_texts, .prefix_texts = &prefix_texts, .prefixes = &prefixes, .images = &images };
    var content_programs: EventPrograms = .empty;
    var content_tracks: EventTracks = .empty;
    var anchors: DialogueAnchors = .empty;
    var population_extended = entities.len == 0 or spec.wheel != null or spec.companion_cross.len != 0 or spec.companion_departure != null or spec.kind == .local_choice_transition;
    var placed_event = false;
    var story_indices: [256]bool = @splat(false);
    var initialization_order: usize = 0;
    var has_initializer_owner = false;

    const use_story_initializer = spec.graph.has(.gate_reset) or if (spec.room_scene) |scene| switch (scene) {
        .hermitage_abduction, .moravia_gate, .scouting_party, .qlon_release, .lorimar_gate, .warriors_hix, .kirov_battle => true,
        else => false,
    } else false;

    for (entities, 0..) |source_entity, index| {
        var entity = source_entity;
        const tea_position = if (spec.graph.has(.night_inn)) saradyTeaPosition(data, entity) else null;
        const night_position = if (spec.graph.has(.night_inn)) tea_position orelse nightInnPosition(data, entity) else null;
        if (night_position) |position| {
            entity.x_half = position[0];
            entity.y_half = position[1];
        }
        if (spec.trace) |trace| trace.locate("lower_classifier_predicate", index, entity.stream_offsets[0], null);
        const classification = try decodePredicate(allocator, data, entity.stream_offsets[0]);
        const counter_menu = if (spec.graph.has(.counter)) graphCounterMenu(data, entity) else null;
        const coordinate_reply = spec.graph.has(.counter) and graphCoordinateReply(data, entity);
        const viktor_proxy = spec.graph.has(.hideout_raid) and hideoutViktor(data, entity);
        const staged_party_guard = spec.graph.has(.later_castle) and entity.flags == 0x10;
        const hall_guard = spec.graph.has(.toran_welcome_hall) and (index == 5 or index == 6 or index == 13);
        const party_proxy = (spec.graph.has(.toran_welcome_hall) and (index == 5 or index == 6)) or (spec.graph.has(.counter) and graphPartyProxy(data, entity)) or
            (spec.graph.has(.kouan_rescue) and (index == 13 or index == 14)) or
            (spec.room_scene == .forest_gate and entity.flags == 0 and entity.id == 0 and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0F, 4, 0x0F, 9, 0x0F, 75, 0x0F, 51, 0x0B, 60, 60, 6 }) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 3, 1, 3, 30, 0xFD })) or
            viktor_proxy or staged_party_guard or
            (spec.graph.hydra_return != null and entity.flags == 0 and entity.id == 0 and entity.stream_offsets[0] == null);
        const recruit_proxy = spec.graph.has(.departure) and graphRecruitServiceProxy(data, entity);
        if (spec.trace) |trace| trace.locate("lower_event_predicate", index, entity.stream_offsets[1], null);
        // The legacy packet omits the random term on the stage-qualified
        // flag setter. Both setters close their own guard without moving.
        var event = try decodePredicateProjected(allocator, data, entity.stream_offsets[1], hall_guard or counter_menu != null or coordinate_reply or (spec.graph.has(.rikon) and index == 17));
        if (std.mem.eql(u8, spec.id, "va1_room_3") and spec.graph.mode == .motion and index == 11) {
            // Match the reference's explicit exclusion of the earlier
            // patron after the later inn state takes over.
            var terms: std.ArrayList(Term) = .empty;
            try terms.appendSlice(allocator, event.terms);
            try terms.append(allocator, .{ .kind = .story_mask_clear, .flag = try storyFlagTyped(allocator, 5, 128) });
            event.terms = try terms.toOwnedSlice(allocator);
        }
        if (spec.graph.has(.kouan_rescue) and index == 13) {
            // The legacy export retains the party-absent guard for both
            // variants but not this source branch's final size check.
            if (event.terms.len != 5) return error.UnsupportedPredicate;
            const tail = event.terms[4];
            if (tail.kind != .party_count_equals or tail.count != 6)
                return error.UnsupportedPredicate;
            event.terms = event.terms[0..4];
        }
        if (tea_position != null) {
            var terms: std.ArrayList(Term) = .empty;
            try terms.appendSlice(allocator, event.terms);
            for ([_]u8{ 8, 64 }, [_]TermKind{ .story_mask_set, .story_mask_clear }) |mask, kind| {
                try terms.append(allocator, .{ .kind = kind, .flag = try storyFlagTyped(allocator, 8, mask) });
            }
            event.terms = try terms.toOwnedSlice(allocator);
        }
        if (spec.room_scene == .scouting_party and scenes[index] == .scouting_party) {
            if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 198, 4, 8, 198, 2, 8, 198, 8, 6 }) or event.terms.len != 3) return error.UnsupportedPredicate;
            event.terms = event.terms[0..2];
        }
        if (entity.flags == 3 and entity.id == 19 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 1, 64, 8, 2, 64, 6 }) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 8, 1, 128, 5, 6 }) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x10, 128, 26, 0x11, 128, 1, 0x11, 4, 3, 0x0B, 4 }))
        {
            var terms: std.ArrayList(Term) = .empty;
            try terms.appendSlice(allocator, event.terms);
            try terms.append(allocator, .{ .kind = .story_mask_clear, .flag = try storyFlagTyped(allocator, 2, 64) });
            event.terms = try terms.toOwnedSlice(allocator);
        }
        if (spec.graph.has(.dragon_return) and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{
            9, 0xDC, 1, 0x29, 0xD1, 4, 0x29, 0xDC, 2, 0x10, 25, 45, 0x11, 0x80, 2, 0x1A, 0, 0x42, 13, 0x4E, 0,
        })) {
            // The reference exposes the round-trip prerequisite at the
            // reachable boarding area instead of the original armed bit.
            const terms = try allocator.dupe(Term, event.terms);
            var replaced = false;
            for (terms) |*term| {
                const flag = term.flag orelse continue;
                if (term.kind != .story_mask_set or !std.mem.eql(u8, flag.id, "scenario_0220") or flag.mask != 2) continue;
                term.* = .{ .kind = .story_mask_set, .flag = try storyFlagTyped(allocator, 209, 4) };
                replaced = true;
                break;
            }
            if (!replaced) return error.UnsupportedPredicate;
            event.terms = terms;
        }
        if (spec.graph.has(.valeria_return) and valeriaReturn(sourceTail(data, entity.stream_offsets[2])) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x12, 6, 8, 16, 2, 7, 18, 4, 6 }))
        {
            // The reference leaves the source party-count gate out of this
            // packet; retain the two story terms, not a new choice.
            event.terms = event.terms[1..];
        }
        if (spec.graph.has(.later_castle) and entity.stream_offsets[2] != null and kasumiCastleBriefing(data, entity.stream_offsets[2].?)) {
            if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 233, 64 })) return error.UnsupportedPredicate;
            var terms: std.ArrayList(Term) = .empty;
            try terms.appendSlice(allocator, event.terms[1..]);
            for ([_]CoordinateAxis{ .x, .y }, [_]u8{ 55, 22 }, [_]u8{ 57, 24 }) |axis, first, last| {
                try terms.append(allocator, .{ .kind = .coordinate_range, .coordinate = .{ .axis = axis, .first = first, .last = last } });
            }
            event.terms = try terms.toOwnedSlice(allocator);
        }
        try applyDirectWarpApproach(spec, index, event);
        const interaction = hasInteraction(event.terms);
        // The night cast includes Krin, whose source character ID is zero.
        const night_krin = index == 14 and std.mem.eql(u8, spec.id, "vb5a2_room_4");
        const placed = entity.x_half > 0 and entity.x_half < half_width and entity.y_half > 0 and entity.y_half < half_height;
        // Character zero is a valid room-bank binding as well as a common
        // value on event-only records. Require the constructor and its art.
        const zero_resident = entity.id == 0 and entity.constructsActor() and blk: {
            const key = try std.fmt.allocPrint(allocator, "{s}_character_000", .{spec.id});
            const art = clips.get(key) orelse break :blk false;
            break :blk (placed and art.resident_animations) or (!art.legacy_idle_only and entity.wanderingResident());
        };
        const raw_character = entity.id != 0 or night_krin or zero_resident;
        const inherited_actor = raw_character and entity.flags & 0x101 != 0 and entity.stream_offsets[0] == null and (spec.graph.mode != .motion or interaction);
        const is_character = if (spec.graph.mode == .motion and !interaction) raw_character else night_krin or zero_resident or isCharacterRecord(entity, interaction);
        const scene_init: []const InitEffect = if (spec.scene_initializers.len == 0) &.{} else spec.scene_initializers[index];
        const camera_transfer = spec.camera_transfer != null and spec.camera_transfer.?.entity == index;
        const init_graph = (spec.graph.has(.scenery) or spec.graph.has(.gate_reset) or scene_init.len != 0) and entity.flags & 0x10 != 0;
        const standalone_story: ?[2]u8 = if (spec.graph.has(.gregminster_opening) and index == 41)
            sourceTail(data, entity.stream_offsets[2])[2..4].*
        else if (spec.graph.mode != .none)
            standaloneStoryInit(data, entity)
        else
            null;
        const initializer_actor = (spec.staged_actors.len != 0 and spec.staged_actors[index]) or parked: for (spec.scene_initializers) |effects| {
            for (effects) |effect| {
                if ((effect == .actor_park and effect.actor_park.entity == index) or
                    (effect == .actor_axis and effect.actor_axis.entity == index)) break :parked true;
            }
        } else false;
        const stage_stream = if (init_graph and spec.graph.has(.scenery)) blk: {
            const count = try readU16(data, section + 0x24);
            break :blk graphStageStream(data, entity, count) orelse if (spec.room_scene == .lorimar_gate) lorimarGateStage(data, entity, count, half_width, half_height) else null;
        } else null;
        const story_init = if (init_graph and use_story_initializer) graphStoryInit(data, entity) else null;
        const relocation_init = init_graph and spec.graph.relocation != null and entity.stream_offsets[2] == spec.graph.relocation.?.init_pc;
        const companion = spec.companion_warps.len != 0 and spec.companion_warps[index] != null;
        const companion_arrival = if (spec.companion_arrivals.len != 0) spec.companion_arrivals[index] else null;
        const companion_cross = if (spec.companion_cross.len != 0) spec.companion_cross[index] else null;
        const world_exit = if (spec.world_exits.len != 0) spec.world_exits[index] else null;
        const point_exit = if (spec.point_exits.len != 0) spec.point_exits[index] else null;
        const companion_stage = if (spec.companion_departure) |departure| blk: {
            const stages = graphStageStream(data, entity, try readU16(data, section + 0x24)) orelse break :blk null;
            break :blk if (std.mem.eql(u8, stages, &.{ 0x0F, departure.scenery }) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x11, departure.recruit, 6 })) stages else null;
        } else null;
        const companion_departure = if (spec.companion_departure) |departure| entity.stream_offsets[2] != null and entity.stream_offsets[2].? + 17 == departure.request_pc else false;
        const qualified = if (spec.wheel != null) index < 6 else spec.fixed_dice_target != null or companion or companion_arrival != null or companion_cross != null or world_exit != null or point_exit != null or companion_stage != null or companion_departure or relocation_init or stage_stream != null or story_init != null or standalone_story != null or scene_init.len != 0 or camera_transfer or ((spec.graph.mode == .motion or spec.camera_composition) and hasQualifiedEntity(spec, index)) or qualifiesEntity(spec, index, interaction);
        if (spec.graph.mode == .motion and entity.id == 190 and kalekkaSeedProxy(data, entity) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 9, 0xA2, 2 }))
        {
            // Python removes this unbound reply after interning its text.
            const start = entity.stream_offsets[2].?;
            var text_rows: [4][]field_ast.Token = undefined;
            for ([_]usize{ 0x15, 0x21, 0x33, 0x42 }, 0..) |delta, i| {
                const rows = try region.decodeStream(allocator, data, start + delta, 1);
                defer allocator.free(rows);
                if (rows[0].op != 0x1C) return error.UnsupportedScript;
                const ref = try messages.Reference.fromRow(rows[0]);
                text_rows[i] = try decodeTextTokens(allocator, data, try ref.overlay.resolve(data, record));
            }
            for (0..text_rows.len) |i| {
                if (i == 1) {
                    _ = try internBodyText(allocator, &content_texts, spec.id, try mergeGraphMenu(allocator, text_rows[1..2], 2, false));
                    continue;
                }
                _ = try internBodyText(allocator, &content_texts, spec.id, text_rows[i]);
            }
        }
        const program_id = try std.fmt.allocPrint(allocator, "{s}_e{d:0>2}_{s}", .{ spec.id, index, if (interaction) "interaction" else if ((spec.kind == .boat_choice or init_graph or companion_stage != null or standalone_story != null) and entity.flags & 0x10 != 0) "initialization" else "ordinary" });
        var conditions: []Term = &.{};
        var selection: []const field_ast.Selection = &.{};
        var alignment: ?collision.Point = null;
        if (qualified and (companion or companion_cross != null or spec.kind != .service)) {
            if (spec.trace) |trace| trace.locate("lower_selection_predicate", index, entity.stream_offsets[1], null);
            conditions = try conditionTerms(allocator, event);
            if (viktor_proxy) conditions = try conditionTerms(allocator, classification);
            selection = try selectionTermsProjected(allocator, event, party_proxy or (spec.graph.has(.founding_council) and index == 6));
            if (spec.trace) |trace| trace.locate("lower_entity", index, entity.stream_offsets[2], null);
            if ((spec.kind == .doorway and !companion and companion_arrival == null) or (spec.kind == .ordinary_dialogue_transition and index == spec.dialogue_entity)) {
                const x_range = predicateRange(event.terms, "x") orelse return error.UnsupportedScript;
                const y_range = predicateRange(event.terms, "y") orelse return error.UnsupportedScript;
                alignment = try collision.outsideBoxWalkable(allocator, ground.?, @intCast(x_range.first), @intCast(x_range.last), @intCast(y_range.first), @intCast(y_range.last)) orelse return error.UnsupportedScript;
            }
        }
        if (!qualified and ((spec.graph.has(.manor_recruit) and manorUnboundReply(data, entity)) or
            (spec.graph.has(.night_inn) and nightInnHiddenReply(data, entity))))
        {
            // The reference interns the reply text before the owner
            // post-pass removes the program; later text IDs depend on it.
            const pc = entity.stream_offsets[2].? + 5;
            const rows = try region.decodeStream(allocator, data, pc, 1);
            defer allocator.free(rows);
            const ref = try messages.Reference.fromRow(rows[0]);
            const message_record = try ref.englishRecord(data, record, main_body);
            const tokens = try decodeTextTokens(allocator, message_record.bytes, message_record.start);
            _ = try internBodyText(allocator, &content_texts, spec.id, tokens);
        }
        const compiled: ?Compiled = if (!qualified) null else if (spec.fixed_dice_target) |target|
            try compileFixedDiceRoute(allocator, target, index, program_id, conditions, selection)
        else if (spec.wheel != null) switch (index) {
            0, 1 => try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, null),
            2...4 => try compileWheelScene(allocator, data, main_body, record, spec, index, entity, program_id, conditions, selection, bindings, &content_texts, &content_tracks, half_width, half_height),
            5 => try compileStoryProgram(allocator, data, index, entity, program_id, conditions, selection, .none, false),
            else => unreachable,
        } else if (harborSailingChoice(data, entity)) |landing|
            try compileHarborSailingChoice(allocator, spec.id, index, program_id, conditions, selection, landing, &content_texts)
        else if (companion_cross) |exit|
            try compileCrossExit(allocator, exit, index, program_id, conditions, selection)
        else if (world_exit) |exit|
            try compileWorldExit(allocator, exit, index, program_id, conditions, selection)
        else if (point_exit) |exit|
            try compilePointExit(allocator, exit, index, program_id, conditions, selection)
        else if (companion_stage) |stages|
            try compileSceneryStages(allocator, spec, entities, index, program_id, conditions, stages)
        else if (companion_departure or companion_arrival != null) blk: {
            const graph = try region.fieldGraph(allocator, data, entity.stream_offsets[2].?, 512);
            defer graph.deinit(allocator);
            const x = selectionRange(selection, .hero_x_inclusive) orelse return error.UnsupportedPredicate;
            const y = selectionRange(selection, .hero_y_inclusive) orelse return error.UnsupportedPredicate;
            const anchor: collision.Point = if (placed) .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 } else .{ .x = @divTrunc(x.first + x.last, 2) * 8, .y = @divTrunc(y.first + y.last, 2) * 8 };
            break :blk try compileGraphDialogue(allocator, data, main_body, record, spec.id, graph, entity.stream_offsets[0], index, program_id, conditions, selection, anchor, &recruit_dialogue, bindings, .{}, .{
                .room = &.{},
                .callback_scene = graphEntryScene(data, graph, entity, scenes[index]),
                .room_number = spec.number,
                .grid = ground.?,
                .escape = try outsidePredicate(allocator, ground.?, event.terms),
                .interaction = false,
                .departure = if (companion_departure) spec.companion_departure else null,
                .scripted_arrival = companion_arrival,
            });
        } else if (companion) blk: {
            var route_spec = spec;
            route_spec.direct_warps = spec.companion_warps;
            break :blk try compileQualifiedWarp(allocator, data, route_spec, index, entity, program_id, conditions, selection, null);
        } else switch (spec.kind) {
            .boat_choice => if (spec.boat.?.index == index)
                try compileBoatChoice(allocator, data, record, spec, index, program_id, conditions, selection, &content_texts)
            else if (sceneryStageSource(data, entity)) |stage|
                try compileSceneInitializer(allocator, spec, entities, &.{.{ .scenery_stage = stage.object }}, index, program_id, conditions, .tick)
            else
                try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground),
            .local_choice_transition => if (spec.graph.mode != .none) blk: {
                if (scene_init.len != 0) break :blk try compileSceneInitializer(allocator, spec, entities, scene_init, index, program_id, conditions, .tick);
                if (camera_transfer) break :blk try compileCameraTransfer(allocator, spec.camera_transfer.?, program_id, conditions, selection);
                if ((spec.camera_composition or spec.room_scene == .scouting_party) and !interaction and spec.direct_warps[index] == null and cameraPushSource(data, main_body, entity) != null) {
                    const push = cameraPushSource(data, main_body, entity) orelse return error.UnsupportedScript;
                    break :blk try compileCameraPush(allocator, push, index, program_id, conditions, selection);
                }
                if (stage_stream) |stages| break :blk try compileSceneryStages(allocator, spec, entities, index, program_id, conditions, stages);
                if (story_init orelse standalone_story) |flag| {
                    const effects = [_]InitEffect{.{ .story = .{ .set = true, .index = flag[0], .mask = flag[1] } }};
                    break :blk try compileSceneInitializer(allocator, spec, entities, &effects, index, program_id, conditions, if (story_init != null) .tick else .immediate);
                }
                if (relocation_init) break :blk try compileSceneInitializer(allocator, spec, entities, &spec.graph.relocation.?.effects(), index, program_id, conditions, .tick);
                if (spec.graph.has(.chests) and interaction) {
                    if (discoveredChest(data, entity)) |chest| break :blk try compileChest(allocator, main_body, chest, bindings, spec.id, index, entity, program_id, conditions, &content_texts);
                }
                if (spec.graph.has(.money_chest) and interaction) {
                    if (discoveredMoneyChest(data, entity)) |chest| break :blk try compileMoneyChest(allocator, chest, spec.id, index, entity, program_id, conditions, &.{}, &content_texts);
                }
                if (interaction and ((spec.graph.has(.currency_chest) and graphSavePoint(data, entity)) or
                    (std.mem.eql(u8, spec.id, "vc5_room_0") and index == 6 and graphSavePoint(data, entity)) or
                    (spec.graph.staged_chest == .neclord and index == 12 and simpleSavePoint(data, entity)) or
                    ((spec.simple_composition != null or spec.graph.has(.capital_departure) or spec.graph.has(.valeria_return) or spec.graph.flagged_scene == .chest_with_battle or spec.room_scene == .soniere_escape) and simpleSavePoint(data, entity)) or
                    (spec.graph.has(.mansion_reunion) and mansionSavePoint(data, entity))))
                {
                    var commands: CommandList = .empty;
                    var service = command(.service);
                    service.set(.facility, .save_point);
                    try commands.append(allocator, service);
                    try commands.append(allocator, command(.end_stream));
                    var empty_anchors: DialogueAnchors = .empty;
                    break :blk try finishChoiceProgram(allocator, program_id, index, .interaction, conditions, selection, commands, &empty_anchors);
                }
                if (spec.direct_warps[index] != null) {
                    var warp = try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground);
                    if (interaction) warp.program.trigger = .interaction;
                    break :blk warp;
                }
                if (spec.graph.has(.closed_inn) and graphClosedInn(data, entity))
                    break :blk try compileGraphClosedInn(allocator, spec.id, index, program_id, conditions, selection, &recruit_dialogue);
                if (spec.graph.has(.dock_upgrade) and dockUpgrade(data, entity))
                    break :blk try compileDockUpgrade(allocator, spec.id, program_id, index, conditions, selection, &recruit_dialogue);
                const owner: ?[]const u8 = if (spec.graph.owners[index]) |i| try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ spec.id, i, entities[i].id }) else null;
                if (spec.graph.staged_chest == .fire_spear and index == 2) {
                    // The reference wraps the source grant in authored
                    // dialogue and a separate full-inventory continuation.
                    const id = program_id;
                    var cmds: CommandList = .empty;
                    var local_anchors: DialogueAnchors = .empty;
                    try authoredDialogue(allocator, &recruit_dialogue, spec.id, id, &.{ "The Fire Spears are ready.", "Ask Kun To about shipping them." }, false, &cmds, &local_anchors);
                    const grant_index = cmds.items.len;
                    const inventory = InventoryBuilder.from(.{ .give = "fire_spear", .failure_target = 0 });
                    var grant = command(.shared_inventory_edit);
                    grant.setRecord(.inventory, inventory);
                    try cmds.append(allocator, grant);
                    try cmds.append(allocator, try storyFlagEdit(allocator, .set, 199, 32));
                    try authoredDialogue(allocator, &recruit_dialogue, spec.id, id, &.{"Received the Fire Spears."}, false, &cmds, &local_anchors);
                    try cmds.append(allocator, command(.end_stream));
                    cmds.items[grant_index].value.inventory.?.failure_target = @intCast(cmds.items.len);
                    try authoredDialogue(allocator, &recruit_dialogue, spec.id, id, &.{"There is no room for the cargo."}, false, &cmds, &local_anchors);
                    try cmds.append(allocator, command(.end_stream));
                    break :blk try finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &local_anchors);
                }
                const card_game = spec.graph.guarded_choices == .inn_trade and index == 9;
                const cup_game = spec.room_scene == .kirov_battle and scenes[index] == .kirov_cups;
                if (interaction and (card_game or cup_game)) {
                    const actor = owner orelse return error.UnsupportedScript;
                    var commands: CommandList = .empty;
                    try commands.append(allocator, try storyFlagEdit(allocator, .set, if (card_game) 0xA3 else 0xA2, 0x20));
                    try commands.append(allocator, .from(.{ .kind = .service, .facility = if (card_game) ServiceKind.card_game else ServiceKind.cup_game }));
                    try commands.append(allocator, command(.end_stream));
                    var anchors_unused: DialogueAnchors = .empty;
                    var game = try finishChoiceProgram(allocator, program_id, index, .interaction, conditions, selection, commands, &anchors_unused);
                    game.program.owner_actors = try allocator.dupe([]const u8, &.{actor});
                    break :blk game;
                }
                const qualified_action = if (spec.qualified_actions.len != 0) spec.qualified_actions[index] else null;
                const action = qualified_action orelse QualifiedAction.inspect(data, try region.fieldGraph(allocator, data, entity.stream_offsets[2].?, 512), action_room, index);
                const graph = action.graph;
                defer if (qualified_action == null) graph.deinit(allocator);
                switch (action.service) {
                    .recovery => |menu| if (spec.graph.has(.recovery) and interaction)
                        break :blk try compileGraphRecovery(allocator, data, record, menu, spec.id, index, program_id, conditions, selection, &content_texts),
                    .customization => |facility| {
                        if (!spec.facilities.contains(facility)) return error.UnsupportedScript;
                        break :blk try compileGraphCustomization(allocator, spec.id, index, program_id, conditions, selection, &recruit_dialogue, facility);
                    },
                    .none => {},
                }
                if (interaction) {
                    const returns_from_cups = rocklandCupGame(data, spec.id, entity);
                    const optional: ?ServiceKind = if (returns_from_cups) .cup_game else if (spec.graph.has(.departure)) graphOptionalGame(data, entity) else null;
                    if (optional) |facility| {
                        var commands: CommandList = .empty;
                        var service = command(.service);
                        service.set(.facility, facility);
                        try commands.append(allocator, service);
                        if (returns_from_cups) {
                            for (graph.instructions) |instruction| {
                                if (instruction.row.op != 3) continue;
                                const transfer = try region.FieldTransfer.decode(instruction.row.operands);
                                if (transfer != .room or transfer.room.area != .point) return error.UnsupportedScript;
                                const landing = transfer.room;
                                var transition = roomTransition(spec.id, .{ .x = @as(i64, landing.x) * 8, .y = @as(i64, landing.y) * 8 });
                                transition.set(.world_point, landing.area.point.index);
                                try commands.append(allocator, transition);
                            }
                        } else try commands.append(allocator, command(.end_stream));
                        var empty_anchors: DialogueAnchors = .empty;
                        break :blk try finishChoiceProgram(allocator, program_id, index, .interaction, conditions, selection, commands, &empty_anchors);
                    }
                }
                const x = selectionRange(selection, .hero_x_inclusive);
                const y = selectionRange(selection, .hero_y_inclusive);
                const temporary = if (spec.graph.has(.temporary)) action.temporary else null;
                const count_join = if (spec.graph.has(.count_join) and interaction) action.count_join else null;
                const seifu = if (spec.graph.has(.seifu)) seifuSequence(data, entity, spec.number) else null;
                const cast = if (!interaction and spec.graph.ordinary_cast_scene != null) ordinaryCastScene(data, entities, index) else null;
                const motion: ?GraphMotion = if (spec.graph.mode == .motion) .{
                    .room = &spec.graph,
                    .entry_features = .init(.{
                        .council = (spec.graph.has(.departure) or spec.graph.has(.later_castle)) and graphCouncil(graph),
                        .bathhouse = spec.graph.has(.departure) and interaction and graphBathhouse(data, entity),
                        .counter_menu = counter_menu != null or (spec.graph.has(.toran_welcome_hall) and index == 5),
                        .counter_reply = coordinate_reply,
                        .gift = spec.graph.has(.departure) and graphGuardedGift(data, entity),
                        .reply_hero_track = index == 3 and spec.graph.linear_spatial_reply == .resident_track,
                        .placed_fade_recruit = index == 0 and spec.graph.has(.placed_fade_recruit),
                        .checks_funds = interaction and for (graph.instructions) |instruction| {
                            if (instruction.binary_query == .currency) break true;
                        } else false,
                        .story_choice = spec.graph.relocation != null and !interaction and
                            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0, 0, 3, 19, 20, 3 }),
                        .reset_exit = spec.graph.relocation != null and action.reset_exit_masks != null,
                        .town_recruit_scene = spec.graph.has(.town_recruit_scene) and (interaction or townRehearsal(data, entity)),
                        .audience = spec.graph.has(.audience) and (!interaction or fieldAudience(data, entity)),
                        .party_reunion = spec.graph.has(.party_reunion) and (!interaction or reunionDeparture(data, entity)),
                        .kirinji_reward = spec.graph.has(.kirinji_reward) and index == 1,
                    }),
                    .callback_scene = graphEntryScene(data, graph, entity, scenes[index]),
                    .room_number = spec.number,
                    .grid = ground.?,
                    .interaction = interaction,
                    .owns_interaction = spec.graph.owners[index] == index,
                    .departure = if (spec.graph.has(.departure)) graphDepartureSource(data, entity, try readU16(data, section + 0x24)) else null,
                    .main_body = main_body,
                    .temporary = temporary,
                    .slot_join = if (interaction and spec.graph.has(.temporary)) action.slot_join else null,
                    .count_join = count_join,
                    .count_reward = if (spec.graph.has(.count_reward) and count_join != null) action.count_reward else null,
                    .crystal_gift = if (index == 1 or index == 2) spec.graph.crystal_gifts else null,
                    .recruit_conversation = if (interaction) spec.graph.recruit_conversation else null,
                    .ordinary_cast_scene = cast,
                    .reserve_growth_pc = if (spec.graph.has(.reserve_growth)) action.reserve_growth_pc else null,
                    .gate_swap_pc = if (spec.graph.has(.gate_reset) and !interaction and gateSwap(data, entity, try readU16(data, section + 0x24), half_width, half_height) != null)
                        entity.stream_offsets[2].? + 3
                    else
                        null,
                    .fade_placement = if (spec.graph.has(.fade_placement) and interaction and entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null)
                        graphFadePlacement(data, graph, try readU16(data, section + 0x24), half_width, half_height)
                    else
                        null,
                    .party_departure = if (spec.graph.has(.party_departure) and interaction) action.departure else null,
                    .seifu_sequence = seifu,
                    .battle_directory = spec.graph.battleDirectoryFor(data, entities, scenes, index),
                    .tracks = &content_tracks,
                    .section = section,
                    .entities = entities,
                    .trace = spec.trace,
                    .escape = if (cast == .kwaba_gate and (index == 3 or index == 4)) escape: {
                        // The checked legacy refusal programs exit the
                        // trigger on the Hero's approach side, not the
                        // first cell returned by the generic search.
                        const bx = x orelse return error.UnsupportedPredicate;
                        const by = y orelse return error.UnsupportedPredicate;
                        const cell_x: usize = @intCast(@divTrunc(bx.first + bx.last, 2));
                        const cell_y: usize = @intCast(by.first + @as(i64, if (index == 3) -2 else 2));
                        const grid = ground.?;
                        if (cell_x >= grid.width or cell_y >= grid.height or grid.cells[cell_y * grid.width + cell_x] != 1) return error.UnsupportedRoom;
                        break :escape .{ .x = @as(i64, @intCast(cell_x)) * 8, .y = @as(i64, @intCast(cell_y)) * 8 };
                    } else if ((x != null or y != null) and !spec.graph.has(.hideout_raid) and !(spec.graph.has(.keyaki) and index == 15) and !(spec.graph.has(.rikon) and (index == 17 or index == 18)) and
                        !(spec.graph.scenery_scene == .castle_relocation and std.mem.eql(u8, spec.id, "vb5b4_room_3") and index >= 6 and index <= 8) and
                        !(spec.graph.has(.night_inn) and (index == 3 or index == 5) and region.saradyTeaContinuation(data, 0x22A90, 0x22BFC) != null) and
                        !callback_scenes.lorimarProjection(scenes[index]) and
                        scenes[index] != .village_return and
                        scenes[index] != .tigerwolf_terrace and
                        scenes[index] != .late_village_arrival and
                        scenes[index] != .castle_rescue_exit_warning and
                        scenes[index] != .scouting_battle and !(spec.graph.has(.night_inn) and !interaction and
                        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0, 0, 5, 10, 20, 1 })) and !(spec.graph.has(.town_performance) and !interaction and
                        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x41, 6, 0x17 })) and
                        (if (seifu) |phase| seifuBattle(phase) == null else true) and spec.graph.scenery_scene != .conveyors and
                        spec.graph.scenery_scene != .mansion_ladder and !(spec.graph.scenery_scene == .lock and index >= 5 and index <= 14) and
                        !(spec.graph.scenery_scene == .prison_doors and prisonBattle(index) != null))
                        try outsidePredicate(allocator, ground.?, event.terms)
                    else
                        null,
                } else null;
                const point: collision.Point = if (spec.graph.scenery_scene == .kwanda_resolution and index != 4) .{ .x = 160, .y = 176 } else if (placed) .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 } else if (x != null and y != null) .{
                    .x = @max(0, @min(@as(i64, half_width - 1), @divTrunc(x.?.first + @min(x.?.last, half_width - 1), 2))) * 8,
                    .y = @max(0, @min(@as(i64, half_height - 1), @divTrunc(y.?.first + @min(y.?.last, half_height - 1), 2))) * 8,
                } else .{ .x = @as(i64, half_width / 2) * 8, .y = @as(i64, half_height / 2) * 8 };
                break :blk try compileGraphDialogue(allocator, data, main_body, record, spec.id, graph, entity.stream_offsets[0], index, program_id, conditions, selection, point, &recruit_dialogue, bindings, .{ .owner = owner, .allow_teleport = spec.graph.has(.teleport) and entity.id == 97 }, motion);
            } else if (spec.shared_shop.len != 0 and spec.shared_shop[index] != null) blk: {
                const shop = spec.shared_shop[index].?;
                const reload: ?MenuTarget = if (shop == .offer and shop.offer.reload != null) reload: {
                    const warp = shop.offer.reload.?;
                    const grid = (try destinationGrid(allocator, data, warp.room)) orelse return error.UnsupportedRoom;
                    defer grid.deinit(allocator);
                    break :reload .{ .destination = try siblingRoomId(allocator, spec.id, warp.room), .spawn = grid.nearestWalkable(warp.x, warp.y) orelse return error.UnsupportedRoom };
                } else null;
                break :blk try compileSharedShop(allocator, data, record, shop, spec, entity, index, program_id, conditions, selection, &content_texts, bindings, if (inherited_actor) spec.shop_owner else null, reload);
            } else if (spec.recruit_offer != null and spec.recruit_offer.?.entity == index)
                try compileRecruitChoice(allocator, data, record, spec.recruit_offer.?.offer, spec.id, entity, index, program_id, conditions, selection, &recruit_dialogue, bindings)
            else if (spec.recruit_reply == index) blk: {
                const owner_index = spec.recruit_offer.?.entity;
                const owner = entities[owner_index];
                break :blk try compileRecruitReply(allocator, data, record, inheritedRecruitReply(data, entity, owner).?, spec.id, owner_index, owner, index, program_id, &content_texts);
            } else if (spec.recruit_shop_dialogue == index) blk: {
                const greeting = recruitShopGreeting(data, entity, spec.recruit_offer.?.offer.character).?;
                const id = program_id;
                var cmds: CommandList = .empty;
                var service_anchors: DialogueAnchors = .empty;
                try emitRecruitLine(&recruit_dialogue, allocator, data, record, spec.id, id, .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 }, greeting.line, &cmds, &service_anchors);
                try appendReplyTiming(allocator, &cmds, .{ .wait = true });
                try cmds.append(allocator, try serviceCommand(allocator, data, 3, greeting.service, bindings));
                try cmds.append(allocator, command(.end_stream));
                break :blk try finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &service_anchors);
            } else if (spec.standalone_service == index) blk: {
                var cmds: CommandList = .empty;
                var service_anchors: DialogueAnchors = .empty;
                try cmds.append(allocator, try serviceCommand(allocator, data, 3, boundedService(data, entity).?, bindings));
                try cmds.append(allocator, command(.end_stream));
                break :blk try finishChoiceProgram(allocator, program_id, index, .interaction, conditions, selection, cmds, &service_anchors);
            } else if (spec.local_choice != null and spec.local_choice.?.entity == index)
                try compileLocalChoice(allocator, data, record, spec.local_choice.?.menu, spec.id, index, program_id, conditions, selection, .{
                    .x = if (placed) @as(i64, entity.x_half) * 8 else @as(i64, half_width / 2) * 8,
                    .y = if (placed) @as(i64, entity.y_half) * 8 else @as(i64, half_height / 2) * 8,
                }, &content_texts)
            else if (interaction)
                try compileConversation(allocator, data, main_body, record, spec, index, entity, program_id, conditions, selection, .interaction, alignment, placed, half_width, half_height, bindings, &content_texts)
            else
                try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground),
            .floor_menu => try compileFloorMenu(allocator, data, spec, index, program_id, conditions, selection, .{
                .x = @as(i64, half_width / 2) * 8,
                .y = @as(i64, half_height / 2) * 8,
            }, &content_texts),
            .service => try compileService(allocator, data, spec, index, entity, program_id, bindings),
            .money_chest => try compileMoneyChest(allocator, discoveredMoneyChest(data, entity) orelse return error.UnsupportedScript, spec.id, index, entity, program_id, conditions, selection, &content_texts),
            .story_interaction => try compileStoryProgram(allocator, data, index, entity, program_id, conditions, selection, .interaction, false),
            .conversation, .speaker_conversation, .mixed_story => if (interaction) blk: {
                const graph = try region.fieldGraph(allocator, data, entity.stream_offsets[2] orelse return error.UnsupportedScript, 512);
                defer graph.deinit(allocator);
                if (simpleInteraction(graph) != .dialogue) return error.UnsupportedScript;
                const point = conversationAnchor(entity, placed, selection, half_width, half_height);
                const speaker: graph_text.ResidentSpeaker = switch (spec.kind) {
                    .conversation => .unlabelled,
                    .speaker_conversation => .required_named_portrait,
                    .mixed_story => .named_portrait,
                    else => unreachable,
                };
                break :blk try compileGraphDialogue(allocator, data, main_body, record, spec.id, graph, entity.stream_offsets[0], index, program_id, conditions, selection, point, &recruit_dialogue, bindings, .{ .resident_speaker = speaker }, null);
            } else try compileStoryProgram(allocator, data, index, entity, program_id, conditions, selection, .none, true),
            .transition => try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground),
            .cross_transition => if (spec.cross_exits[index]) |exit|
                try compileCrossExit(allocator, exit, index, program_id, conditions, selection)
            else
                try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground),
            .chest_transition => if (interaction)
                try compileChest(allocator, main_body, discoveredChest(data, entity) orelse return error.UnsupportedScript, bindings, spec.id, index, entity, program_id, conditions, &content_texts)
            else
                try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground),
            .ordinary_dialogue_transition => if (index == spec.dialogue_entity)
                try compileOrdinaryDialogue(allocator, data, spec, index, entity, program_id, conditions, selection, alignment.?, half_width, half_height, &content_texts)
            else
                try compileRoomTransition(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground.?),
            // Parity-only: Python freezes 0B00/0B80 dialogue anchors to source
            // positions; source descriptor/Hero anchoring remains unresolved.
            .conversation_transition => if (spec.service_entity != 255 and index == spec.service_entity)
                try compileService(allocator, data, spec, index, entity, program_id, bindings)
            else if (interaction)
                try compileConversation(allocator, data, main_body, record, spec, index, entity, program_id, conditions, selection, .interaction, alignment, placed, half_width, half_height, bindings, &content_texts)
            else
                try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground),
            .transition_conversation => if (interaction)
                try compileConversation(allocator, data, main_body, record, spec, index, entity, program_id, conditions, selection, .interaction, alignment, placed, half_width, half_height, bindings, &content_texts)
            else
                try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground),
            .conversation_service, .doorway => try compileConversation(allocator, data, main_body, record, spec, index, entity, program_id, conditions, selection, if (interaction) .interaction else .none, alignment, placed, half_width, half_height, bindings, &content_texts),
        };
        var classification_terms = if (interaction and !inherited_actor and !spec.graph.has(.founding_council)) try conditionTerms(allocator, classification) else classification.terms;
        if (spec.shop_owner == index) classification_terms = classification.terms;
        if (spec.recruit_offer != null and ((spec.recruit_offer.?.entity == index and entity.id != 0) or
            (spec.recruit_offer.?.offer.character == 70 and entity.id == 70 and !inherited_actor))) classification_terms = classification.terms;
        if (spec.graph.has(.money_chest) and qualified and interaction and chestRecruitGuard(data, entity) != null) classification_terms = classification.terms;
        if (spec.graph.mode == .motion and entity.flags == 0x0203 and reviewedFlaggedInteraction(data, entity)) classification_terms = classification.terms;
        if (!qualified and interaction and spec.direct_warps.len != 0 and discoveredInertProp(data, entity)) {
            classification_terms = try conditionTerms(allocator, event);
        }
        // The reference also counts the ordinary inherited event e02
        // when retaining its constructor's complete visibility terms.
        const graph_actor_owner = spec.graph.mode != .none and
            (std.mem.indexOfScalar(?usize, spec.graph.owners, index) != null or (toranMusterRoom(spec.id) and index == 1));
        if (tea_position != null) {
            classification_terms = conditions;
        } else if (night_position != null) {
            if (entity.id == 109) {
                classification_terms = classification.terms;
            } else {
                var terms: std.ArrayList(Term) = .empty;
                for ([_]u8{ 2, 16 }, [_]TermKind{ .story_mask_set, .story_mask_clear }) |mask, kind| {
                    try terms.append(allocator, .{ .kind = kind, .flag = try storyFlagTyped(allocator, 9, mask) });
                }
                classification_terms = try terms.toOwnedSlice(allocator);
            }
        } else if (graph_actor_owner or initializer_actor) {
            // Alternate interactions reuse the constructor's independent
            // visibility gate, not the current action's story conditions.
            classification_terms = classification.terms;
        } else if (interaction and !inherited_actor and classification_terms.len == 0 and conditions.len > 0 and placed and
            !(spec.graph.has(.kirinji_reward) and index == 1))
        {
            classification_terms = conditions;
        }
        const council_respondent = ((spec.number == 6 and std.mem.endsWith(u8, spec.file, "/VB5B3.BIN")) or
            (std.mem.eql(u8, spec.id, "vb5c4_room_8") and (index == 4 or index == 5))) and
            (entity.id == 30 or entity.id == 37) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 32, 1, 0x10, @intCast(entity.id), 6 });
        const seed_proxy = spec.graph.mode == .motion and entity.id == 0 and kalekkaSeedProxy(data, entity);
        const classification_out = if (recruit_proxy or (spec.graph.has(.checkpoint_departure) and entity.id == 82 and !interaction and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 0x11, 82, 6 }) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 9, 0xA5, 0x80, 7, 18, 1 })))
            Predicate{ .present = true, .terms = &.{} }
        else if (spec.graph.has(.mina_dance) and (index == 5 or index == 8 or index == 11))
            // These displayed patrons borrow visibility from their event;
            // the adjacent talk points remain separate placed records.
            Predicate{ .present = true, .terms = try conditionTerms(allocator, event) }
        else if (council_respondent or (spec.graph.has(.milich_town) and index == 12))
            // The packet keeps these recruitment terms in event
            // selection, not constructor visibility.
            Predicate{ .present = true, .terms = try conditionTerms(allocator, classification) }
        else if (seed_proxy)
            Predicate{ .present = true, .terms = try conditionTerms(allocator, event) }
        else if (inherited_actor)
            Predicate{ .present = false, .terms = &.{} }
        else if (interaction and (compiled != null or classification_terms.len != 0 or classification.present or spec.direct_warps.len == 0))
            Predicate{ .present = true, .terms = classification_terms }
        else
            classification;
        try recordStoryIndices(classification_out.terms, &story_indices);
        try recordStoryIndices(event.terms, &story_indices);
        if (compiled) |program| {
            for (program.program.commands) |row| {
                if (row.value.flag) |flag| try recordStoryFlag(flag, &story_indices);
            }
        }
        const is_initialization = entity.flags & 0x10 != 0;
        const init_ord: ?u8 = if (is_initialization) @intCast(initialization_order) else null;
        if (is_initialization) initialization_order += 1;
        const placement: @FieldType(population_types.Position, "placement") = if (is_character)
            (if (placed) .placed else if (entity.x_half == 0 and entity.y_half == 0) .unpositioned else .off_map_staging)
        else if (interaction and !inherited_actor and placed) .placed else .not_applicable;
        if (!is_character and !inherited_actor and interaction and placed) placed_event = true;

        const basename = spec.file[std.mem.lastIndexOfScalar(u8, spec.file, '/').? + 1 ..];
        var prefix_buffer: [3]u8 = undefined;
        @memcpy(prefix_buffer[0..3], basename[0..3]);
        for (&prefix_buffer) |*c| c.* = std.ascii.toLower(c.*);

        const event_out = if (spec.graph.scenery_scene == .kwanda_resolution and index == 4) resolved: {
            var terms: std.ArrayList(Term) = .empty;
            try terms.appendSlice(allocator, event.terms);
            const choice = compiled orelse return error.UnsupportedScript;
            for (choice.program.conditions) |guard| try terms.append(allocator, .{
                .kind = switch (guard.kind) {
                    .story_mask_set => .story_mask_set,
                    .story_mask_clear => .story_mask_clear,
                },
                .flag = guard.flag,
            });
            break :resolved Predicate{ .present = event.present, .terms = try terms.toOwnedSlice(allocator) };
        } else if (party_proxy or (spec.graph.has(.founding_council) and (index == 5 or index == 6)) or (spec.graph.has(.hideout_raid) and hideoutSourceOnly(data, entity))) filtered: {
            var terms: std.ArrayList(Term) = .empty;
            for (event.terms) |term| {
                if (term.kind != .party_excludes or (staged_party_guard and scene_init.len != 0 and laterCastleSetupGuard(sourceTail(data, entity.stream_offsets[1])))) {
                    try terms.append(allocator, term);
                }
            }
            if (viktor_proxy) try terms.appendSlice(allocator, conditions);
            break :filtered Predicate{ .present = event.present, .terms = try terms.toOwnedSlice(allocator) };
        } else event;
        population_extended = population_extended or spec.kind == .cross_transition or spec.kind == .service or spec.kind == .conversation_service or spec.kind == .money_chest or spec.service_entity != 255 or
            extendedPopulation(classification_out, if (spec.room_scene == .forest_gate) event_out else event);
        try population_entities.append(allocator, .{
            .id = try std.fmt.allocPrint(allocator, "{s}_entity_{d:0>2}", .{ spec.id, index }),
            .source_order = @intCast(index),
            .record_role = if (is_initialization) .initialization else if (is_character) .character else .event,
            .population_candidate = !is_initialization and is_character and entity.flags & 0x101 != 0,
            .source_character_id = if (is_character) entity.id else null,
            .resource_id = if (is_character) try std.fmt.allocPrint(allocator, "{s}_character_{d:0>3}", .{ prefix_buffer, entity.id }) else null,
            .resource_domain = if (is_character) (if (entity.flags & 0x200 != 0) .active_party_character else .area_character_context) else null,
            .position = .{
                .source_x = entity.x_half,
                .source_y = entity.y_half,
                .x = @as(i32, entity.x_half) * 8,
                .y = @as(i32, entity.y_half) * 8,
                .placement = placement,
            },
            .classification = populationPredicate(classification_out),
            .event_selection = populationPredicate(event_out),
            .trigger = if (is_initialization) .initialization else if (interaction) .interaction else .ordinary,
            .initialization_order = init_ord,
            .event = .{
                .reference = try std.fmt.allocPrint(allocator, "{s}_entity_{d:0>2}_stream", .{ spec.id, index }),
                .status = if (compiled != null) .resolved else .source_only,
                .program_id = if (compiled != null) program_id else null,
            },
        });

        if (compiled) |binding| {
            var program = binding;
            if (initializer_actor and interaction and !inherited_actor) {
                const actor = try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ spec.id, index, entity.id });
                program.program.owner_actor = actor;
                has_initializer_owner = true;
            }
            try population_programs.append(allocator, .{
                .id = program_id,
                .namespace = event_schema,
                .content_id = try std.fmt.allocPrint(allocator, "{s}_field_events", .{spec.id}),
            });
            try content_programs.append(allocator, program.program);
            for (program.anchors) |anchor| {
                var value = anchor;
                if (initializer_actor and interaction and value.point != null) {
                    value.point = null;
                    value.interaction_actor = true;
                }
                try anchors.append(allocator, value);
            }
        }

        const duplicate_shop_actor = spec.shared_shop.len != 0 and spec.shop_owner == null and
            sharedShopResident(data, entity, spec.shop_character) and entity.id != spec.shop_character;
        // The boarding constructor has a sibling record even though that
        // record projects as an ordinary event, not an owned interaction.
        const staged_owner = (spec.graph.has(.rikon) and index == 0) or (spec.graph.mode == .motion and !placed and ((entity.x_half == 0xFF and entity.y_half == 0xFF) or
            (entity.x_half == 254 and entity.y_half == 254 and scenes[index] == .tigerwolf_meeting) or
            (entity.x_half == 254 and entity.y_half == 254 and scenes[index] == .siege_greeting) or
            (spec.graph.has(.hideout_raid) and hideoutSourceOnly(data, entity))) and for (spec.graph.owners) |owner_index|
        {
            if (owner_index == index) break true;
        } else false);
        const seek_cast = qualified and entity.flags == 0x0403 and entity.id == 255 and
            seekValleyLanding(sourceTail(data, entity.stream_offsets[2]));
        const dragon_cast = spec.graph.has(.dragon_return) and qualified and entity.flags == 0x0403 and entity.id == 255;
        const castle_cast = qualified and entity.flags == 3 and entity.id == 10 and entity.x_half == 255 and entity.y_half == 255 and
            scenes[index] == .castle_battle;
        const rescue_cast = qualified and entity.flags == 3 and entity.id == 121 and entity.x_half == 254 and entity.y_half == 254 and
            scenes[index] == .castle_rescue_battle;
        const qlon_cast = qualified and entity.flags == 3 and entity.id == 28 and entity.x_half == 254 and entity.y_half == 254 and
            scenes[index] == .qlon_release;
        const lorimar_cast = qualified and entity.flags == 3 and entity.id == 35 and entity.x_half == 254 and entity.y_half == 254 and
            scenes[index] == .lorimar_reply;
        const entrance_cast = spec.graph.has(.seifu) and spec.number == 0 and seifuSequence(data, entity, 0) == .entrance;
        if (is_character and (placed or (spec.wheel != null and index == 6) or staged_owner or initializer_actor or seek_cast or dragon_cast or castle_cast or rescue_cast or qlon_cast or lorimar_cast or entrance_cast or castleDockKirkis(data, entity))) {
            const clip_key = try std.fmt.allocPrint(allocator, "{s}_character_{d:0>3}", .{ spec.id, entity.id });
            if (duplicate_shop_actor and !(if (clips.get(clip_key)) |art| art.resident_animations else false)) continue;
            const clip = clips.get(clip_key) orelse {
                // The two opening actors keep their marked population
                // records, but neither has a room clip in the reference.
                if (spec.graph.has(.mina_dance) and ((index == 0 and entity.id == 17) or
                    (index == 1 and entity.id == 21))) continue;
                // The final-war crowd remains in population; the
                // reference art only has clips for the two principals.
                if (spec.graph.mode == .motion and std.mem.eql(u8, spec.id, "vaad_room_0") and entities.len == 38 and index >= 6 and
                    scenes[3] == .palace_war and
                    entity.flags == 3 and (entity.id == 122 or (entity.id >= 180 and entity.id <= 186)) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 8, 33, 16, 6, 0xFF }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) continue;
                if (std.mem.eql(u8, spec.id, "vb5bg_room_2") and index == 5 and entity.id == 64) continue;
                if (spec.room_scene == .inn_early_reply and entity.flags == 3 and (entity.id == 1 or entity.id == 2) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x17, if (entity.id == 1) 0x80 else 1, 0x12, 1, @as(u8, @intCast(entity.id)), 0x1C, 1, 4, if (entity.id == 1) 3 else 2, 2, 0x18, 0xFD })) continue;
                if (spec.graph.scenery_scene == .shasarazade_arrival and entity.flags == 3) continue;
                if (spec.graph.mode == .motion and spec.number == 4 and std.mem.endsWith(u8, spec.file, "/VB7.BIN") and
                    (entity.id == 3 or entity.id == 35 or entity.id == 1 or entity.id == 2) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 12, 0x40, 6 }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) continue;
                // This placed active-party candidate is retained in the
                // population packet, but the reference has no clip or event.
                if (spec.graph.has(.seifu) and spec.number == 9 and index == 11 and !qualified and
                    entity.flags == 0x0203 and entity.id == 255 and entity.x_half == 31 and entity.y_half == 13 and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 3, 0x20, 8, 3, 0x80, 6, 0xFF }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) continue;
                if (spec.room_scene == .qlon_release and (entity.id == 35 or entity.id == 17) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 0xE7, 2, 8, 0xC5, 8, 6, 0xFF, 1 }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) continue;
                if (night_position != null or (spec.graph.has(.castle_muster) and castleMusterWithoutArt(data, entity)) or
                    castleDockRescue(sourceTail(data, entity.stream_offsets[2])) or
                    (spec.graph.has(.toran_departure) and toranDeckReturn(data, entity)) or
                    (entity.flags == 0x0203 and reviewedFlaggedInteraction(data, entity)) or
                    flaggedScene(data, entity) == .scripted_battle or flaggedScene(data, entity) == .chest_with_battle or
                    (spec.graph.flagged_scene == .moravia_recruit and entity.id == 27 and !qualified)) continue;
                return error.ArtClipMissing;
            };
            const actor_id = try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ spec.id, index, entity.id });
            const extra_bank = clip.party_graphic or clip.direction_count < 4;
            if (extra_bank and (!placed or !source_entity.constructsActor())) continue;
            if (extra_bank or duplicate_shop_actor or (zero_resident and !night_krin and !entity.wanderingResident()))
                try previous_actor_omissions.append(allocator, @intCast(index));
            const facing: @FieldType(RoomActor, "facing") = if (source_entity.constructsActor()) blk: {
                if (!classification.present or classification.end + 2 > data.len) return error.SourceShort;
                break :blk @fromBackingInt(@intCast(data[classification.end + 1] & 3));
            } else .down;
            if (@backingInt(facing) >= clip.direction_count) return error.MissingResidentPose;
            try actors.append(allocator, .{
                .id = actor_id,
                .entity = @intCast(index),
                .poses = clip.poses,
                .resident = if (clip.resident_animations and source_entity.constructsActor()) .{
                    .facing = facing,
                    .animate_at_rest = source_entity.animatesAtRest(),
                    .selection = if (entity.wanderingResident()) &.{} else classification.terms,
                    .direction_count = clip.direction_count,
                    .party_graphic = clip.party_graphic,
                    .clips = if (source_entity.animatesAtRest() and !entity.wanderingResident()) clip.walking orelse return error.ArtClipMissing else null,
                } else null,
                .wandering = if (entity.wanderingResident() and placed and !clip.legacy_idle_only) blk: {
                    break :blk .{
                        .mode = if (entity.flags & 0x100 != 0 and clip.resting != null) .proximity else if (entity.flags & 1 != 0) .near_home else .room,
                        .facing = facing,
                        .clips = clip.walking orelse return error.ArtClipMissing,
                        .selection = classification.terms,
                        .resting = if (entity.flags & 0x100 != 0) clip.resting else null,
                    };
                } else null,
            });
            try content_actors.append(allocator, .{ .id = actor_id });
        }
    }

    if (spec.wheel) |media| try appendWheelActors(allocator, data, media, &actors, &content_actors);
    if (spec.graph.has(.founding_council)) try addFoundingAuthored(allocator, data, section, spec, initialization_order, &recruit_dialogue, &anchors, &population_entities, &population_programs, &content_programs, &story_indices);
    if (spec.graph.has(.later_castle) or spec.founding_prison_grants) try addCastleRescue(allocator, data, spec.id, &content_texts, &anchors, &actors, &content_actors, &population_entities, &population_programs, &content_programs, &story_indices);
    const all_texts = try std.mem.concat(allocator, EventText, &.{ prefix_texts.items, content_texts.rows.items });

    var population_story: std.ArrayList(population_types.StoryValue) = .empty;
    var event_story: std.ArrayList(EventStoryValue) = .empty;
    for (story_indices, 0..) |present, index| {
        if (!present) continue;
        const id = try std.fmt.allocPrint(allocator, "scenario_{d:0>4}", .{index});
        try population_story.append(allocator, .{
            .id = id,
            .storage = .scenario,
            .byte_index = @intCast(index),
        });
        try event_story.append(allocator, .{
            .id = id,
            .storage = .scenario,
            .byte_index = @intCast(index),
            .initial = 0,
        });
    }
    const source_digest = identity.sha256Hex(data);
    var population: population_types.Packet = .{
        .schema = if (placed_event) population_types.prop_schema else if (population_extended) population_types.extended_schema else population_types.coordinate_schema,
        .id = try std.fmt.allocPrint(allocator, "{s}_population", .{spec.id}),
        .content_sha256 = "",
        .source = .{ .file = spec.file, .lba = @intCast(source.lba), .size = @intCast(source.size), .sha256 = try allocator.dupe(u8, &source_digest), .room = spec.number },
        .coordinate_contract = .{
            .source_units = "half_cell",
            .pixel_units = "pixel",
            .source_to_pixel = "pixel = source * 8",
            .axes = "x_right_y_down",
            .origin = "room_top_left",
            .source_coordinate_max = 255,
            .pixel_coordinate_max = 2040,
            .room_half_width = half_width,
            .room_half_height = half_height,
        },
        .duplicate_policy = "preserve_source_records",
        .story_values = try population_story.toOwnedSlice(allocator),
        .programs = try population_programs.toOwnedSlice(allocator),
        .entities = try population_entities.toOwnedSlice(allocator),
    };
    const population_bytes = try identity.typedCanonicalBytes(allocator, population, populationIdentityField);
    defer allocator.free(population_bytes);
    const population_digest = identity.sha256Hex(population_bytes);
    population.content_sha256 = try allocator.dupe(u8, &population_digest);

    var event_identity: EventIdentity = .{
        .schema = event_schema,
        .id = try std.fmt.allocPrint(allocator, "{s}_field_events", .{spec.id}),
        .story_values = if (event_story.items.len == 0) try allocator.alloc(EventStoryValue, 0) else try event_story.toOwnedSlice(allocator),
        .actors = if (content_actors.items.len == 0) try allocator.alloc(EventActor, 0) else try content_actors.toOwnedSlice(allocator),
        .texts = all_texts,
        .tracks = if (content_tracks.items.len == 0) try allocator.alloc(EventTrack, 0) else try content_tracks.toOwnedSlice(allocator),
        .programs = content_programs.items,
        .forward_branches = graphBranchesForward(content_programs.items),
    };
    const event_bytes = try identity.typedCanonicalBytes(allocator, event_identity, eventIdentityField);
    defer allocator.free(event_bytes);
    const content_digest = identity.sha256Hex(event_bytes);
    event_identity.content_sha256 = try allocator.dupe(u8, &content_digest);
    const finished_programs = try allocator.alloc(EventProgram, content_programs.items.len);
    for (content_programs.items, finished_programs) |program, *finished| finished.* = try program.finish(allocator);
    const content: EventContent = .{
        .schema = event_identity.schema,
        .id = event_identity.id,
        .story_values = event_identity.story_values,
        .actors = event_identity.actors,
        .texts = all_texts,
        .tracks = event_identity.tracks,
        .programs = finished_programs,
        .forward_branches = event_identity.forward_branches,
        .content_sha256 = event_identity.content_sha256,
    };

    // Keyaki's initializer-owned reply already has a Hero anchor. It
    // carries an owner for eligibility but needs no dynamic point anchor.
    const village_recap = koboldVillage(spec.id) and for (anchors.items) |anchor| {
        if (anchor.actor != null) break true;
    } else false;
    const dialogue_schema = if (village_recap)
        DialogueData.party_schema
    else if ((has_initializer_owner and !spec.graph.has(.keyaki)) or graph_owned or spec.recruit_reply != null or spec.shop_owner != null)
        DialogueData.interaction_schema
    else if (spec.wheel != null or spec.kind == .chest_transition or spec.graph.has(.chests) or spec.graph.has(.customization) or spec.graph.has(.closed_inn) or spec.room_scene == .hermitage_abduction or spec.graph.scenery_scene == .lock or spec.graph.scenery_scene == .kwanda_resolution)
        DialogueData.party_schema
    else
        DialogueData.room_portrait_schema;
    var dialogue: DialogueData = .{
        .schema = dialogue_schema,
        .content_sha256 = "",
        .allow_pages = true,
        .allow_substitution = true,
        .default_speed = .normal,
        .configuration = @splat(.{ .normal_pace = 3, .pressed_pace = 1 }),
        .anchors = try anchors.toOwnedSlice(allocator),
        .texts = try dialogueTexts(allocator, all_texts),
        .prefixes = if (prefixes.items.len == 0) try allocator.alloc(DialogueSpeaker, 0) else try prefixes.toOwnedSlice(allocator),
        .images = if (images.items.len == 0) try allocator.alloc(DialogueImage, 0) else try images.toOwnedSlice(allocator),
        .descriptor_changes = &.{},
    };
    const dialogue_bytes = try identity.typedCanonicalBytes(allocator, dialogue, dialogueIdentityField);
    defer allocator.free(dialogue_bytes);
    const dialogue_digest = identity.sha256Hex(dialogue_bytes);
    dialogue.content_sha256 = try allocator.dupe(u8, &dialogue_digest);

    // Keep an explicit empty actor array on the canonical wire, distinct
    // from the runtime default omitted by the ZON writer.
    const room_actors = if (actors.items.len == 0) try allocator.alloc(RoomActor, 0) else try actors.toOwnedSlice(allocator);
    return .{ .event_identity = event_identity, .room = .{
        .room = spec.id,
        .population = population,
        .content = content,
        .dialogue = dialogue,
        .actors = room_actors,
        .resident_collision = if (include_collision) try residentCollision(allocator, data, entities) else null,
        .previous_actor_omissions = try previous_actor_omissions.toOwnedSlice(allocator),
    } };
}

const LoweredRoom = struct {
    room: FieldRoom,
    event_identity: EventIdentity,

    fn finish(self: LoweredRoom, allocator: std.mem.Allocator, emit_legacy: bool) !CompiledRoom {
        if (!emit_legacy) return .{ .room = self.room };
        var room = self.room;
        room.resident_collision = null;
        var binding: std.json.ObjectMap = .{};
        try binding.put(allocator, "room", .{ .string = room.room });
        const population_json = try identity.typedCanonicalBytes(allocator, room.population, populationIdentityField);
        defer allocator.free(population_json);
        try binding.put(allocator, "population", try std.json.parseFromSliceLeaky(std.json.Value, allocator, population_json, .{ .allocate = .alloc_always }));
        const content_json = try identity.typedCanonicalBytes(allocator, self.event_identity, eventIdentityField);
        defer allocator.free(content_json);
        try binding.put(allocator, "content", try std.json.parseFromSliceLeaky(std.json.Value, allocator, content_json, .{ .allocate = .alloc_always }));
        const dialogue_json = try identity.typedCanonicalBytes(allocator, room.dialogue.?, dialogueIdentityField);
        defer allocator.free(dialogue_json);
        try binding.put(allocator, "dialogue", try std.json.parseFromSliceLeaky(std.json.Value, allocator, dialogue_json, .{ .allocate = .alloc_always }));
        const actor_json = try std.json.Stringify.valueAlloc(allocator, room.actors, .{});
        defer allocator.free(actor_json);
        try binding.put(allocator, "actors", try std.json.parseFromSliceLeaky(std.json.Value, allocator, actor_json, .{ .allocate = .alloc_always }));
        return .{ .room = room, .legacy = .{ .object = binding } };
    }
};

/// Admit the shared dialogue pass only when every source record is handled.
/// This first composition supports interaction programs, inherited actors,
/// inert FD streams and local coordinate exits. Other room types continue
/// through the previously verified lowerers.
fn qualifySeikaSchool(data: []const u8, main_body: []const u8, record: region.RoomRecord, entities: []const region.Entity, present: *const [256]bool, spec: *RoomSpec, warps: []?DirectWarp, owners: []?usize) bool {
    const table = 0x21510;
    const count = 27;
    if (!present[0] or entities.len != count or record.entity_off != table or data.len < table + count * 24 or
        !std.mem.eql(u8, &identity.sha256Hex(data[0x20DA8..table]), "205dd538381097c128d9027d61b44ab8dbda8b8de3299ff94236d251da919020") or
        !std.mem.eql(u8, &identity.sha256Hex(data[table .. table + count * 24]), "b1f253cf13cf7ed6c4e8f84f0ef2432e4594df1dd60fa1e0eb369ce52aa39fdd") or
        !reviewedWarpRequest(main_body, 0x33)) return false;
    const raw = sourceTail(data, entities[0].stream_offsets[2]);
    if (!std.mem.startsWith(u8, raw, &.{ 0x41, 0x33, 3, 0, 49, 20, 0xFD })) return false;
    for (warps[0..3]) |*warp| warp.* = .{ .room = raw[3], .x = raw[4], .y = raw[5], .local_prefix = 2 };
    for ([_]usize{ 4, 5, 7, 9, 15, 16, 18, 19 }, [_]usize{ 3, 3, 6, 8, 10, 10, 10, 10 }) |event, owner| {
        owners[event] = owner;
    }
    spec.setGraph(.motion, warps[0..count], owners[0..count]);
    spec.qualified_entities = &.{ 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 16, 18, 19, 23, 26 };
    return true;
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

fn qualifyGraphRoom(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, record: region.RoomRecord, entities: []const region.Entity, present: *const [256]bool, spec: *RoomSpec, warps: []?DirectWarp, owners: []?usize, programs: []u8, clips: field_art.ClipIndex, directories: world_points.Directories, io: std.Io, image: anytype, rooms: []const region.RoomRef, entries: []const catalog_reader.CatalogEntry, toran_media: bool) !bool {
    if (std.mem.eql(u8, spec.id, "va1_room_0")) {
        // The complete source block includes constructors, guards, actions
        // (including e41's 24 actor writes), and the entity table.
        if (record.entity_off != 0x3BAD8 or entities.len != 55 or data.len < 0x3C000 or
            !std.mem.eql(u8, &identity.sha256Hex(data[0x3B214..0x3C000]), "db56fd223ac8d6dcb708df70cecbe153032f6e494261f9111f5862a9a6d950cb") or
            try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x53) != 0x042C or
            try catalog_reader.vword(main_body, items.main_base, 0x800C1ADC) != 0x80141974 or
            !callbackWords(main_body, 0x80141974 - items.main_base, &.{
                0x3C028017, 0x9042159B, 0, 0x38420008, 0x3C018017, 0xA022159B, 0x08050713, 0,
            }))
            return BlockerTrace.reject(spec.trace, "gregminster_opening_source");
        for ([_]usize{ 1, 3, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 38 }) |index| {
            var entity = entities[index];
            const prefix: u8 = switch (index) {
                3 => 8,
                4 => 8,
                38 => 27,
                else => 0,
            };
            if (prefix != 0) entity.stream_offsets[2] = entity.stream_offsets[2].? + prefix;
            // e38 is the resident's scripted approach rather than a
            // plain exit entity. The pinned action's terminal warp is shared.
            if (index == 38) {
                const raw = sourceTail(data, entity.stream_offsets[2]);
                if (!std.mem.startsWith(u8, raw, &.{ 3, 1, 23, 44, 0xFD }) or !present[1]) return false;
                warps[index] = .{ .room = raw[1], .x = raw[2], .y = raw[3], .local_prefix = prefix };
            } else {
                var warp = try directWarp(data, main_body, entity);
                if (warp.point != null or !present[warp.room]) return false;
                if (prefix != 0) {
                    warp.local_prefix = prefix;
                    warp.delay_ticks = 2;
                }
                warps[index] = warp;
            }
        }
        for ([_]usize{ 31, 34, 36 }, [_]usize{ 30, 33, 35 }) |reply, host| {
            if (entities[reply].id != entities[host].id or entities[reply].stream_offsets[0] != null) return false;
            owners[reply] = host;
        }
        spec.setGraph(.motion, warps[0..entities.len], owners[0..entities.len]);
        spec.graph.features.insert(.gregminster_opening);
        for (programs[0..45], 0..) |*program, i| program.* = @intCast(i);
        programs[45] = 54;
        spec.qualified_entities = programs[0..46];
        return true;
    }
    if (std.mem.eql(u8, spec.id, "vb1_room_5"))
        return qualifySeikaSchool(data, main_body, record, entities, present, spec, warps, owners);
    const kobold_village = koboldVillage(spec.id);
    if (kobold_village) {
        if (!koboldVillageSource(data, record, entities))
            return BlockerTrace.reject(spec.trace, "kobold_village_source");
        const request = try catalog_reader.vword(main_body, items.main_base, 0x8016F258);
        const size = try catalog_reader.vword(main_body, items.main_base, request);
        const lba = try catalog_reader.vword(main_body, items.main_base, request + 4);
        for (entries) |entry| {
            if (!entry.dir and entry.lba == lba and entry.size == size and
                std.mem.eql(u8, entry.path, "DATA/16_WAR/WAR_KUWA.BIN")) break;
        } else return BlockerTrace.reject(spec.trace, "kobold_village_war_selector");
    }
    if (std.mem.eql(u8, spec.id, "vb5a1_room_0")) {
        // The pinned overlay includes both the complete room source and the
        // callback bodies whose side effects the default export omits.
        if (entities.len != 51 or record.entity_off != 0x3ACD8 or
            !std.mem.eql(u8, &identity.sha256Hex(data), "d395ea052942a878faac6fa10c23985792fb0b0a8cd803d397ace03448c65e0c") or
            try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0xAF) != 0x0548 or
            graphOverlayFacility(data, main_body, 0x2C, spec.graph.service_extents) != .storage)
            return BlockerTrace.reject(spec.trace, "toran_welcome_hall_source");
        for (entities[0..4], 0..) |entity, i| {
            const warp = try directWarp(data, main_body, entity);
            if (warp.point != null or !present[warp.room]) return false;
            warps[i] = warp;
        }
        for (entities[43..50]) |entity| if (graphStageStream(data, entity, 62) == null) return false;
        owners[10] = 9;
        owners[16] = 15;
        owners[18] = 17;
        for (owners[21..41]) |*owner| owner.* = 20;
        spec.setGraph(.motion, warps[0..entities.len], owners[0..entities.len]);
        spec.graph.features.insert(.scenery);
        spec.graph.features.insert(.toran_welcome_hall);
        const banquet = try region.fieldGraph(allocator, data, entities[15].stream_offsets[2].?, 512);
        defer banquet.deinit(allocator);
        for (banquet.instructions) |instruction| {
            const row = instruction.row;
            if (row.op != 3) continue;
            const args = row.operands;
            if (args.len != 5 or args[0] != 0xFC) return false;
            const target = try resolveMenuTarget(io, allocator, image, directories, rooms, spec.file, .{
                .point = args[1],
                .room = args[2],
                .x = args[3],
                .y = args[4],
            }) orelse return BlockerTrace.reject(spec.trace, "toran_banquet_destination");
            spec.graph.handoffs = try allocator.dupe(GraphHandoff, &.{.{ .pc = row.pc, .point = args[1], .target = target }});
            break;
        } else return false;
        spec.qualified_entities = &.{ 5, 7, 8, 9, 10, 11, 13, 15, 16, 17, 18, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 50 };
        return true;
    }
    if (std.mem.eql(u8, spec.id, "vb5a2_room_4")) {
        if (entities.len != 23 or !present[0] or
            !std.mem.eql(u8, &identity.sha256Hex(data), "809159ba5816345f3314a3dec50c2a1e4cedd54f1086ed412ea5530a18d423d3"))
            return BlockerTrace.reject(spec.trace, "toran_night_source");
        var owner: ?usize = null;
        for (entities, 0..) |entity, i| {
            if (entity.flags == 3) owner = i;
            const event = try decodePredicate(allocator, data, entity.stream_offsets[1]);
            if (entity.stream_offsets[0] == null and hasInteraction(event.terms)) owners[i] = owner;
        }
        spec.setGraph(.motion, warps[0..entities.len], owners[0..entities.len]);
        spec.graph.features.insert(.scenery);
        spec.scene_initializers = try toranNightInitializers(allocator, data, main_body, entities, record);
        spec.qualified_entities = &.{ 0, 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 17, 19, 20 };
        return true;
    }
    const gregminster_inn = std.mem.eql(u8, spec.id, "va1_room_3");
    if (gregminster_inn and (record.entity_off != 0x3DDE8 or entities.len != 18 or data.len < 0x3DF98 or
        !std.mem.eql(u8, &identity.sha256Hex(data[0x3B214..0x3DF98]), "012646164df74908584afca7fd801a26386fd7752a3175a059006650000ed8d2") or
        !reviewedWarpRequest(main_body, 6) or !reviewedWarpRequest(main_body, 0x75) or
        try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x65) != 0x043E or
        try innPrice(data, 4) != 30))
        return BlockerTrace.reject(spec.trace, "gregminster_inn_source");
    const forest_map_room = std.mem.eql(u8, spec.id, "vc5_room_0");
    if (forest_map_room and (record.entity_off != 0x203A8 or entities.len != 11 or data.len < 0x204B0 or
        !std.mem.eql(u8, &identity.sha256Hex(data[0x200FC..0x204B0]), "c6facb1663e04180875f03229382b09fe1ed2f4bcc7d535c2029e46573a70fc6") or
        !reviewedWarpRequest(main_body, 7) or
        try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x37) != 0x0410 or
        try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x93) != 0x0527))
        return BlockerTrace.reject(spec.trace, "forest_map_source");
    const teo_duel = teoDuelRoom(spec.id);
    if (teo_duel and !try teoDuelSource(data, main_body, spec.number, entries))
        return BlockerTrace.reject(spec.trace, "teo_duel_source");
    const toran_muster = toranMusterRoom(spec.id);
    if (toran_muster) {
        const start: usize, const end: usize, const digest: []const u8 = if (std.mem.eql(u8, spec.id, "vb5cg_room_2"))
            .{ 0x49380, 0x4A350, "c581cdde3a1bb8b7d54f33696986b870255ee920bb9932fe9dacf31043e34eb0" }
        else
            .{ 0x48BD4, 0x49CDC, "fed406cc3e5f409b794ee742f966ed3ccca5d004b06bcda563897b44cdcd0ac6" };
        if (entities.len != 27 or record.entity_off != end - 27 * 24 or data.len < end or
            !std.mem.eql(u8, &identity.sha256Hex(data[start..end]), digest))
            return BlockerTrace.reject(spec.trace, "toran_muster_source");
    }
    if (std.mem.eql(u8, spec.id, "vz1_room_0")) {
        if (!vz1DelayOnlyRoom(data, main_body, entities)) return BlockerTrace.reject(spec.trace, "vz1_delay_only_source");
        spec.setGraph(.motion, warps[0..entities.len], owners[0..entities.len]);
        spec.graph.features.insert(.vz1_delay_only);
        spec.qualified_entities = &.{ 4, 5 };
        return true;
    }
    if (entities.len == 2) dice: {
        const first = (try fixedDiceRoute(allocator, data, entities[0], 1)) orelse break :dice;
        const second = (try fixedDiceRoute(allocator, data, entities[1], 2)) orelse break :dice;
        if (!std.meta.eql(first, second) or first.room == spec.number or !present[first.room]) break :dice;
        const a = sourceTail(data, entities[0].stream_offsets[1]);
        const b = sourceTail(data, entities[1].stream_offsets[1]);
        if (!std.mem.eql(u8, a[1..3], b[1..3]) or !std.mem.eql(u8, a[3..10], b[8..15])) break :dice;
        const grid = (try destinationGrid(allocator, data, first.room)) orelse break :dice;
        defer grid.deinit(allocator);
        const spawn = grid.nearestWalkable(first.x, first.y) orelse break :dice;
        spec.kind = .local_choice_transition;
        spec.simple_composition = .service;
        spec.fixed_dice_target = .{ .destination = try siblingRoomId(allocator, spec.id, first.room), .spawn = spawn };
        return true;
    }
    // First milestone is the rooms that need both real inn choice branches
    // and actor ownership. This filter distinguishes the new generic
    // composition from the existing unowned inn packet, not by room ID.
    var has_inn = false;
    var has_inherited_reply = false;
    var graph_scenery = false;
    var customization = false;
    var teleport = false;
    var has_choice = false;
    var has_motion = false;
    var has_ordinary = false;
    var terminal_track_battles: usize = 0;
    var has_castle_clut_init = false;
    var alternate_dice_routes: usize = 0;
    const hall_departure = for (entities) |entity| {
        if (hallDeparture(sourceTail(data, entity.stream_offsets[2]))) break true;
    } else false;
    const scenes = try identifyEntityScenes(allocator, data, entities);
    spec.entity_scenes = scenes;
    const final_court = court: {
        if (!std.mem.eql(u8, spec.id, "vac_room_16") or entities.len != 15) break :court false;
        const init = entities[0];
        break :court gateInitializer(init) and
            std.mem.startsWith(u8, sourceTail(data, init.stream_offsets[1]), &.{ 7, 26, 8, 8, 44, 8, 6 }) and
            init.stream_offsets[1] == entities[1].stream_offsets[1] and
            std.mem.startsWith(u8, sourceTail(data, init.stream_offsets[2]), &.{ 0x30, 7, 0x80, 1, 0xFF, 7, 0x80, 2, 0xFF, 0x26, 82, 8, 0x41, 0x28, 0x31, 0xFD }) and
            scenes[1] == .final_court_council and
            scenes[4] == .final_court_departure and
            try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x28) == 0x0401;
    };
    const warriors_house = std.mem.eql(u8, spec.id, "ve1_room_1") and warriorsHouse(data, entities);
    const kouan_rescue = kouan: {
        if (!std.mem.eql(u8, spec.id, "vb3_room_5") or entities.len != 15 or
            entities[5].id != 121 or entities[13].id != 30 or entities[14].id != 0 or
            !std.mem.startsWith(u8, sourceTail(data, entities[0].stream_offsets[1]), &.{ 0x0B, 44, 46, 0x0C, 43, 43, 4, 2, 6 }) or
            !std.mem.startsWith(u8, sourceTail(data, entities[5].stream_offsets[1]), &.{ 8, 14, 1, 7, 13, 128, 0x0B, 44, 46, 0x0C, 29, 29, 6 }) or
            !gateInitializer(entities[4]) or !gateInitializer(entities[10])) break :kouan false;
        const guards = [_][]const u8{
            &.{ 0x0B, 24, 24, 0x0C, 10, 16, 8, 14, 4, 0x0F, 30, 0x12, 6 },
            &.{ 0x0B, 24, 24, 0x0C, 10, 16, 8, 14, 4, 0x0F, 30, 6 },
        };
        for (entities[13..15], guards, scenes[13..15]) |entity, guard, scene| {
            if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), guard) or
                scene != .kouan_rescue) break :kouan false;
        }
        break :kouan scenes[5] == .kouan_guard_scene and
            boundedAction(data, entities[4], 0x3A, "7007b333cb0f424eb9a2bf8b9c744e186e8a5abe83ac86b6e3fd7706aca4a5e4") and
            boundedAction(data, entities[10], 0x19, "9f0eb4634dd0219f138a7760aa36ea1874c4e2cb7f40a956ce1f2de62857c911");
    };
    const kimberly_letter = std.mem.eql(u8, spec.id, "vd1_room_1") and entities.len == 6 and
        entities[0].id == 45 and entities[0].flags == 3 and
        std.mem.startsWith(u8, sourceTail(data, entities[0].stream_offsets[0]), &.{ 8, 0xC3, 4, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[0].stream_offsets[1]), &.{ 7, 0xE6, 0x40, 8, 0xC3, 4, 5, 6 }) and
        scenes[0] == .kimberly_letter;
    const palace_debrief = palace: {
        if (!std.mem.eql(u8, spec.id, "vaad_room_1") or entities.len != 22 or
            !gateInitializer(entities[0]) or !gateInitializer(entities[3]) or
            entities[0].stream_offsets[2] != 0x8484 or entities[3].stream_offsets[2] != 0x854C or
            !boundedAction(data, entities[0], 0x19, "c392275da22b67f9fc425a1deac208f92aad4953824b88ac63e7efe99527b606") or
            !std.mem.startsWith(u8, sourceTail(data, entities[0].stream_offsets[1]), &.{ 7, 33, 1, 8, 33, 8, 6 }) or
            try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x53) != 0x042C) break :palace false;
        const guards = [_][]const u8{
            &.{ 7, 33, 1, 8, 33, 2, 6 },
            &.{ 7, 33, 4, 8, 33, 8, 6 },
            &.{ 7, 33, 16, 8, 33, 32, 6 },
            &.{ 0x10, 23, 7, 33, 32, 8, 33, 64, 6 },
            &.{ 7, 33, 32, 8, 33, 64, 6 },
        };
        for ([_]usize{ 1, 2, 4, 5, 6 }, guards, [_]usize{ 0x84A0, 0x84F0, 0x8594, 0x85C8, 0x8614 }) |index, guard, pc| {
            const entity = entities[index];
            if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or entity.stream_offsets[2] != pc or
                !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), guard) or
                scenes[index] != .palace_debrief) break :palace false;
        }
        break :palace true;
    };
    const milich_town = std.mem.eql(u8, spec.id, "vd1_room_0") and entities.len == 43 and
        entities[0].flags == 3 and entities[0].id == 50 and
        std.mem.startsWith(u8, sourceTail(data, entities[0].stream_offsets[1]), &.{ 7, 0xCF, 2, 8, 0xC3, 16, 5, 6 }) and
        boundedAction(data, entities[0], 0x135, "d186777c4fbe6b0bc0f29ac784c7a76e6094a8ee7c0acb259fcc09b0e108e204") and
        gateInitializer(entities[14]) and
        std.mem.startsWith(u8, sourceTail(data, entities[14].stream_offsets[1]), &.{ 7, 0xCF, 2, 8, 0xC3, 16, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[14].stream_offsets[2]), &.{ 0x30, 0x3A, 2, 0x3A, 3, 0x3A, 4, 0x3A, 5, 0x3A, 6, 0x31, 0xFD }) and
        scenes[2] == .milich_town_choice and
        scenes[12] == .milich_town_reply;
    const mina_dance = dance: {
        if (!std.mem.eql(u8, spec.id, "vd1_room_6") or entities.len != 26 or
            entities[0].id != 17 or entities[2].id != 61 or entities[3].id != 61 or
            entities[2].flags != 3 or entities[3].flags != 1 or entities[3].stream_offsets[0] != null or
            !std.mem.startsWith(u8, sourceTail(data, entities[2].stream_offsets[1]), &.{ 0x11, 61, 0x14, 0xFF, 2, 0x18, 29, 5, 6 }) or
            !std.mem.startsWith(u8, sourceTail(data, entities[3].stream_offsets[1]), &.{ 0x11, 61, 5, 6 })) break :dance false;
        const init = entities[21];
        if (!gateInitializer(init) or
            !std.mem.startsWith(u8, sourceTail(data, init.stream_offsets[1]), &.{ 7, 198, 1, 6 }) or
            !std.mem.startsWith(u8, sourceTail(data, init.stream_offsets[2]), &.{ 0x30, 0x4D, 3, 4, 14, 0x4D, 3, 5, 5, 0x4D, 3, 6, 11, 0x31, 0xFD })) break :dance false;
        for ([_]usize{ 5, 8, 11 }, [_][2]u8{ .{ 42, 13 }, .{ 38, 19 }, .{ 38, 22 } }) |i, position| {
            const actor = entities[i];
            if (actor.id != 187 or actor.flags != 0x603 or actor.x_half != position[0] or actor.y_half != position[1] or
                !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[0]), &.{6}) or
                !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[1]), &.{ 8, 198, 1, 5, 6 }) or
                !std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[2]), &.{0xFD})) break :dance false;
        }
        break :dance scenes[0] == .mina_departure and
            scenes[2] == .mina_dance and
            scenes[3] == .mina_dance and
            reviewedWarpRequest(main_body, 0x39);
    };
    const callback_scene_room = if (mina_dance) CallbackScene.mina_dance else if (milich_town) CallbackScene.milich_town_choice else if (palace_debrief) CallbackScene.palace_debrief else if (kimberly_letter) CallbackScene.kimberly_letter else if (kouan_rescue) CallbackScene.kouan_rescue else if (final_court) CallbackScene.final_court_council else if (warriors_house) CallbackScene.warriors_house else for (scenes) |matched| {
        const scene = matched orelse continue;
        if (scene == .gregminster_muster and std.mem.eql(u8, spec.id, "vac_room_0") and entities.len == 21 and gregminsterMusterSelector(data)) break scene;
        if (scene == .palace_war and std.mem.eql(u8, spec.id, "vaad_room_0") and entities.len == 38 and
            try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0xF2) == 0x081E) break scene;
        if (scene == .kouan_exterior and std.mem.eql(u8, spec.id, "vb3_room_0") and entities.len == 21 and
            reviewedWarpRequest(main_body, 0x33) and reviewedWarpRequest(main_body, 0x59) and
            try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x85) == 0x0518) break scene;
        if (scene == .seika_entrance and try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x4E) == 0x0427) break scene;
        if (scene == .kalekka_watch and entities.len == 3 and
            scenes[0] == scene and
            scenes[1] == scene and
            try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x69) == 0x0442) break scene;
        if (scene == .castle_council_transfer or scene == .late_toran_departure or scene == .krin_departure or scene == .pannu_search or scene == .pannu_greeting or scene == .soniere_entrance or scene == .shasarazade_entry) break scene;
        if (scene == .manor_rune or scene == .kirov_battle or scene == .warriors_hix or scene == .lorimar_gate or scene == .qlon_release or scene == .fortress_search or scene == .dragon_grass or scene == .scouting_party or scene == .soniere_escape or scene == .siege_arrival or scene == .moravia_gate or scene == .hermitage_abduction or scene == .village_departure or scene == .castle_staging or scene == .castle_battle or scene == .late_village_arrival or
            scene == .tigerwolf_terrace or scene == .tigerwolf_entry or scene == .seek_rescue or scene == .castle_rescue_battle or scene == .gallery_rehearsal or scene == .castle_founding or
            scene == .dock_transfer or scene == .dock_transfer_mode or scene == .inn_early_reply or scene == .bandit_intro or scene == .forest_gate or scene == .capital_patrol_warning or scene == .astral_reward or scene == .manor_escort) break scene;
    } else null;
    const castle_gate_reset = castleGateResetRoom(data, main_body, spec.id, entities);
    const marked_entrance = for (entities) |entity| {
        const flag = standaloneStoryInit(data, entity) orelse continue;
        if (flag[0] == 42 and flag[1] == 0x80) break CallbackScene.entrance_warning;
        if (flag[0] == 43 and flag[1] == 0x10) break CallbackScene.entrance_party;
    } else null;
    const entrance = if (marked_entrance != null and std.mem.indexOfScalar(?CallbackScene, scenes, marked_entrance) != null) marked_entrance else null;
    const tigerwolf = callback_scene_room == .tigerwolf_terrace or callback_scene_room == .tigerwolf_entry;
    const hermitage = callback_scene_room == .hermitage_abduction;
    const moravia_gates = callback_scene_room == .moravia_gate;
    const siege = callback_scene_room == .siege_arrival;
    const soniere_escape = callback_scene_room == .soniere_escape;
    const scouting = callback_scene_room == .scouting_party;
    const fortress_search = callback_scene_room == .fortress_search;
    const qlon = callback_scene_room == .qlon_release;
    const lorimar = callback_scene_room == .lorimar_gate;
    const warriors = callback_scene_room == .warriors_hix;
    const kirov = callback_scene_room == .kirov_battle;
    const early_manor = callback_scene_room == .manor_rune;
    const gallery = callback_scene_room == .gallery_rehearsal;
    var gallery_exits: usize = 0;
    var ordinary_witness: ?usize = null;
    var chest_witness: ?usize = null;
    var has_join = false;
    var has_chests = false;
    var has_fade_join = false;
    var has_shop = false;
    var has_currency = false;
    var has_money_chest = false;
    var has_chest_recruit = false;
    var has_party_departure = false;
    var has_story_clear_exit = false;
    var has_recovery = false;
    var has_recovery_join = false;
    var has_story_callback = false;
    var has_relocation_body = false;
    var has_fade_placement = false;
    var reset_masks: ?[]const u8 = null;
    var has_save_point = false;
    var has_reserve = false;
    var has_reserve_growth = false;
    var has_explicit_point = false;
    var has_exit_initializer = false;
    var has_inventory = false;
    var closed_inn = false;
    var staged_warp = false;
    var has_departure = false;
    var has_temporary = false;
    var has_world_exit = false;
    var has_point_handoff = false;
    var has_tier_departure = false;
    var castle_return_sites: usize = 0;
    var castle_return_targets: usize = 0;
    var has_deferred_init = false;
    var has_hub_services = false;
    var handoffs: std.ArrayList(GraphHandoff) = .empty;
    var placement_owner: ?usize = null;
    var owner: ?usize = null;
    var program_count: usize = 0;
    var warp_count: usize = 0;
    var local_chest_programs: usize = 0;
    var has_local_chest_companion = false;
    const has_chest_source = for (entities) |entity| {
        if (discoveredChest(data, entity) != null) break true;
    } else false;
    const cross_exits = try allocator.alloc(?CrossExit, entities.len);
    @memset(cross_exits, null);
    const world_exits = try allocator.alloc(?WorldExit, entities.len);
    @memset(world_exits, null);
    const point_exits = try allocator.alloc(?PointExit, entities.len);
    @memset(point_exits, null);
    var has_cross_exit = false;
    var has_terminal_world = false;
    var has_point_exit = false;
    var simple_interactions: usize = 0;
    var simple_service = false;
    var has_simple_dialogue = false;
    var simple_initializers = true;
    var camera_pushes: usize = 0;
    const section = (try region.sectionOffset(data, record.section)) orelse return false;
    const seifu_room = seifu: {
        if (!std.mem.eql(u8, spec.file, "DATA/01_AREA.A/VA7.BIN")) break :seifu false;
        if (spec.number == 0) {
            break :seifu entities.len == 7 and seifuSequence(data, entities[2], 0) == .entrance and
                seifuSequence(data, entities[3], 0) == .summit_return and
                entities[4].stream_offsets[2] == 0x2490C and seifuEntrancePrep(data, main_body, entities[4]) and
                entities[5].stream_offsets[2] == 0x24910 and seifuEntrancePrep(data, main_body, entities[5]) and
                std.meta.eql(standaloneStoryInit(data, entities[6]), @as(?[2]u8, .{ 43, 8 }));
        }
        const expected: [3]SeifuSequence = switch (spec.number) {
            9 => if (entities.len == 12) .{ .ant_first, .ant_second, .ant_reply } else break :seifu false,
            13 => if (entities.len == 17) .{ .bandits, .bosses, .bandit_reply } else break :seifu false,
            else => break :seifu false,
        };
        for (if (spec.number == 9) [3]usize{ 2, 3, 5 } else [3]usize{ 1, 3, 5 }, expected) |index, phase| {
            if (seifuSequence(data, entities[index], spec.number) != phase) break :seifu false;
            if (seifuBattle(phase)) |battle| {
                if (try singleBattleDirectory(data, section, battle.selector) != battle.directory) break :seifu false;
            }
        }
        break :seifu true;
    };
    const width = @as(usize, try readU16(data, section)) * 2;
    const height = @as(usize, try readU16(data, section + 2)) * 2;
    const static_scenery = try readU16(data, section + 0x24);
    const staged_chest_source = stagedChestSource(data, entities);
    const keyaki = keyakiInnSource(data, entities);
    if (keyaki) {
        if (static_scenery <= 41) return false;
        for ([_]u8{ 0x59, 0x61, 0xA4, 0x4D, 0x6B, 0x4E }, [_]u16{ 0x0432, 0x043A, 0x053D, 0x0426, 0x0444, 0x0427 }) |selector, request| {
            if (try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * @as(u32, selector)) != request) return false;
        }
    }
    const rikon = rikonHarbor(data, entities);
    const scenery_scene = try sceneryScene(data, spec.file, spec.number, section, record, entities);
    if (scenery_scene == .kwanda_resolution) {
        // The room's 43 80 03 callback loads group-zero slot six.
        const wrapper = (try graphCallback(data, 3)) orelse return false;
        if (wrapper != 0x49C or !std.mem.eql(u8, &identity.sha256Hex(data[0x49C..0x500]), "eb5cc34aac9d6075c1a6700b021bdd256d691461222f597c8393464d4cbb6cb3")) return false;
        const directory = try catalog_reader.vword(main_body, items.main_base, 0x8016B358);
        const module = try catalog_reader.vword(main_body, items.main_base, directory + 24);
        const size = try catalog_reader.vword(main_body, items.main_base, module);
        const lba = try catalog_reader.vword(main_body, items.main_base, module + 4);
        for (entries) |entry| {
            if (!entry.dir and std.mem.endsWith(u8, entry.path, "/SHU_KWA.BIN") and entry.lba == lba and entry.size == size) break;
        } else return false;
        graph_scenery = true;
    }
    const scenery_gate = graphSceneryGate(data, entities, static_scenery, width, height);
    const reset_gate = graphGateReset(data, entities, static_scenery, width, height);
    var has_retained_exit = false;
    var has_fade_reserve = false;
    var has_count_join = false;
    var has_count_reward = false;
    var has_story_init = false;
    const relocation = try graphSceneryRelocation(data, entities, section, static_scenery);
    const scene_inits = try allocator.alloc([]const InitEffect, entities.len);
    @memset(scene_inits, &.{});
    const staged_actors = try allocator.alloc(bool, entities.len);
    @memset(staged_actors, false);
    var has_scene_init = false;
    var init_presentation = false;
    const has_dock_upgrade = for (entities) |entity| {
        if (dockUpgrade(data, entity)) break true;
    } else false;
    const has_mansion_reunion = for (entities) |entity| {
        if (mansionTedDeparture(data, entity)) break true;
    } else false;
    const has_hideout_raid = for (entities) |entity| {
        if (hideoutRaid(data, entity)) break true;
    } else false;
    const has_castle_muster = for (entities) |entity| {
        if (castleMuster(data, entity)) break true;
    } else false;
    const capital_departure = for (entities) |entity| {
        if (capitalTierDeparture(data, entity)) break true;
    } else false;
    const later_castle = for (entities) |entity| {
        if (laterCastleCouncil(data, entity)) break true;
    } else false;
    const founding_council = std.mem.eql(u8, spec.id, "vb5a2_room_0") and entities.len == 52 and
        std.mem.eql(u8, &identity.sha256Hex(data), "809159ba5816345f3314a3dec50c2a1e4cedd54f1086ed412ea5530a18d423d3");
    const island_scene = for (entities) |entity| {
        if (entity.flags == 0x0403 and reviewedFlaggedInteraction(data, entity)) break true;
    } else false;
    const palace_return = for (entities) |entity| {
        if (palaceDoorReturn(data, entity)) break true;
    } else false;
    const scripted_return = for (entities) |entity| {
        const raw = sourceTail(data, entity.stream_offsets[2]);
        if (valeriaReturn(raw) or fortressDeparture(raw) or ruinedCapitalCouncil(raw) or castleDockScene(raw) or ruinedDockArrival(raw)) break true;
    } else false;
    const ruined_dock = for (entities) |entity| {
        if (ruinedDockArrival(sourceTail(data, entity.stream_offsets[2]))) break true;
    } else false;
    const kaku_boarding = for (entities) |entity| {
        if (kakuBoarding(sourceTail(data, entity.stream_offsets[2]))) break true;
    } else false;
    const castle_dock = for (entities) |entity| {
        if (castleDockScene(sourceTail(data, entity.stream_offsets[2]))) break true;
    } else false;
    const ruined_capital = for (entities) |entity| {
        if (ruinedCapitalCouncil(sourceTail(data, entity.stream_offsets[2]))) break true;
    } else false;
    const seek_landing = for (entities) |entity| {
        if (seekValleyLanding(sourceTail(data, entity.stream_offsets[2]))) break true;
    } else false;
    const toran_departure = for (entities) |entity| {
        if (toranDeckReturn(data, entity)) break true;
    } else false;
    const gregminster_return = for (entities) |entity| {
        if (gregminsterReturnPhase(sourceTail(data, entity.stream_offsets[2])) == .fight) break true;
    } else false;
    const dragon_return = for (entities) |entity| {
        if (dragonCastleReturn(sourceTail(data, entity.stream_offsets[2]))) break true;
    } else false;
    var ending_battle = false;
    const kalekka_gate = for (entities) |entity| {
        if (entity.flags == 0x0203 and reviewedFlaggedInteraction(data, entity)) break true;
    } else false;
    const harbor_scene = for (entities) |entity| {
        if (harborSailingChoice(data, entity) != null) break true;
    } else false;
    const flagged_scene = for (entities) |entity| {
        if (flaggedScene(data, entity)) |family| break family;
    } else null;
    const battle_directory = if (kouan_rescue) dir: {
        const directory = (try singleBattleDirectory(data, section, 1)) orelse return BlockerTrace.reject(spec.trace, "kouan_rescue_directory");
        if (directory != 0x67DA4) return BlockerTrace.reject(spec.trace, "kouan_rescue_directory");
        break :dir directory;
    } else if (kirov)
        (try kirovBattleDirectory(data, section)) orelse return BlockerTrace.reject(spec.trace, "kirov_battle_directory")
    else if (ruined_capital or gregminster_return or toran_departure or callback_scene_room == .castle_battle or callback_scene_room == .castle_rescue_battle or flagged_scene == .scripted_battle or flagged_scene == .chest_with_battle)
        (try flagBattleSource(io, allocator, image, entries, data, section, spec.file, 0)) orelse return BlockerTrace.reject(spec.trace, "flagged_battle_directory")
    else
        null;
    const checkpoint_departure = for (entities) |entity| {
        if (checkpointTierDeparture(data, entity)) break true;
    } else false;
    const hydra_return = for (entities) |entity| {
        if (hydraScene(data, entity)) {
            break (try hydraArrival(io, allocator, image, entries, data, spec.number)) orelse
                return BlockerTrace.reject(spec.trace, "hydra_return_changed");
        }
    } else null;
    for (entities, 0..) |entity, index| {
        if (kobold_village and index == 28) continue;
        if (teo_duel and gateInitializer(entity)) continue;
        if (founding_council and foundingSourceOnlyInitializer(data, index, entity)) continue;
        if (callback_scene_room == .late_toran_departure and lateToranSourceOnlyInitializer(data, entity)) continue;
        if (kirov and kirovSourceOnlyInit(data, entity)) continue;
        if (warriors and warriorsSourceOnlyInit(data, entity)) continue;
        if (fortress_search and fortressSourceOnlyInit(data, entity)) continue;
        if (scouting and scoutingSourceOnly(data, entity)) continue;
        if (callback_scene_room == .castle_battle and castleBattleSourceOnlyInitializer(data, entity)) continue;
        if (dragon_return and gateInitializer(entity) and dragonDenSourceOnlyInit(sourceTail(data, entity.stream_offsets[2]))) continue;
        if (seek_landing and gateInitializer(entity) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0xDC, 1, 8, 0xD1, 0x10, 6 }) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x30, 7, 0x80, 1, 19, 7, 0x80, 2, 0xFA, 0x31, 0xFD }))
        {
            scene_inits[index] = try allocator.dupe(InitEffect, &.{.{ .hero = .{ .x = 152, .y = 2000 } }});
            has_scene_init = true;
            init_presentation = true;
            continue;
        }
        if (island_scene and islandSourceOnlyInitializer(data, entity)) continue;
        if (island_scene and islandArrival(data, entity)) {
            scene_inits[index] = try allocator.dupe(InitEffect, &.{
                .{ .hero = .{ .x = 184, .y = 2032 } }, .{ .camera = .{ .x = 0, .y = 0 } },
            });
            has_scene_init = true;
            init_presentation = true;
            continue;
        }
        if (later_castle and laterCastleSourceOnlyInit(data, entity)) continue;
        if (reset_gate != null and graphStoryInit(data, entity) != null) continue;
        if (has_dock_upgrade and dockSourceOnlyInit(data, entity)) continue;
        if (hydra_return != null and hydraSourceOnly(data, entity)) continue;
        if (scenery_scene == .shasarazade_arrival and index == 0 and gateInitializer(entity)) {
            const raw = sourceTail(data, entity.stream_offsets[2]);
            if (!std.mem.startsWith(u8, raw, &.{ 0x30, 0x26, 20, 34, 7, 0x80, 1, 39, 7, 0x80, 2, 70, 0x31, 0xFD })) return false;
            // This entry starts below the ground grid. Keep its first pump
            // and camera in order, rather than clamping it to a different spawn.
            scene_inits[index] = try allocator.dupe(InitEffect, &.{
                .{ .camera = .{ .x = @as(i64, raw[2]) * 8, .y = @as(i64, raw[3]) * 8 } },
                .{ .hero = .{ .x = @as(i64, raw[7]) * 8, .y = @as(i64, raw[11]) * 8 } },
            });
            has_scene_init = true;
            init_presentation = true;
            continue;
        }
        if (scenery_scene == .prison_doors and index >= 17 and index <= 26 and gateInitializer(entity)) {
            const start = entity.stream_offsets[2].?;
            const raw = sourceTail(data, start);
            if (raw.len < 10 or raw[0] != 0x30 or !std.mem.eql(u8, raw[8..10], &.{ 0x31, 0xFD })) return false;
            const pair = (try prisonDoorPair(data, section, start + 1)) orelse return false;
            // Entry starts with both static rows active; only the hide
            // needs emitting, unlike an ordinary door toggle.
            scene_inits[index] = try allocator.dupe(InitEffect, &.{.{ .scenery_stage = pair[1] }});
            has_scene_init = true;
            continue;
        }
        if (scenery_scene) |scenery| {
            if (scenery == .kwanda_resolution and (index == 3 or index == 8)) continue;
            if (try appendedSceneryInit(allocator, data, entity, static_scenery, scenery.templateCount(), scenery == .kwanda_resolution)) |effects| {
                scene_inits[index] = effects;
                has_scene_init = true;
                continue;
            }
        }
        if (std.mem.eql(u8, spec.id, "va2_room_0") and static_scenery == 41 and gateInitializer(entity)) {
            const raw = sourceTail(data, entity.stream_offsets[2]);
            const guard = sourceTail(data, entity.stream_offsets[1]);
            if ((index == 30 and std.mem.startsWith(u8, guard, &.{ 8, 7, 8, 7, 7, 1, 6 }) and
                std.mem.startsWith(u8, raw, &.{ 0x30, 0x3E, 0, 0x3E, 1, 0x3E, 2, 0x3E, 3, 0x0F, 39, 0x0F, 40, 0x31, 0xFD })) or
                (index == 31 and std.mem.startsWith(u8, guard, &.{ 8, 7, 32, 7, 7, 4, 6 }) and
                    std.mem.startsWith(u8, raw, &.{ 0x30, 0x3E, 4, 0x3E, 5, 0x3E, 6, 0x3E, 7, 0x31, 0xFD })))
            {
                const effects = (try appendedSceneryInit(allocator, data, entity, static_scenery, 8, true)) orelse return false;
                scene_inits[index] = effects;
                has_scene_init = true;
                continue;
            }
        }
        const init_guard = sourceTail(data, entity.stream_offsets[1]);
        if (keyaki and index == 4) {
            const raw = sourceTail(data, entity.stream_offsets[2]);
            if (raw[4] >= width or raw[8] >= height) return false;
            scene_inits[index] = try allocator.dupe(InitEffect, &.{
                .{ .actor_axis = .{ .entity = 25, .x_axis = true, .cell = raw[4] } },
                .{ .actor_axis = .{ .entity = 25, .x_axis = false, .cell = raw[8] } },
                .{ .actor_park = .{ .entity = 10 } },
                .{ .actor_motion = .{ .entity = 10, .increment = 0 } },
            });
            staged_actors[25] = true;
            has_scene_init = true;
            init_presentation = true;
            continue;
        }
        if (founding_council and (index == 41 or index == 42)) {
            // Reference staging points keep the council prompts reachable.
            const raw = sourceTail(data, entity.stream_offsets[2]);
            const grid = try collision.loadGroundGrid(allocator, data, section);
            defer grid.deinit(allocator);
            const placements = [_]InitEffect{
                .{ .actor_point = .{ .entity = 31, .point = .{ .x = 432, .y = 152 } } },
                .{ .actor_point = .{ .entity = 38, .point = .{ .x = 464, .y = 152 } } },
            };
            if (initializerActor(entities, 13) != 31 or initializerActor(entities, 17) != 38 or
                (index == 41 and !std.mem.startsWith(u8, raw[33..], &.{ 7, 13, 1, 60, 7, 13, 2, 18 })) or
                (index == 42 and !std.mem.startsWith(u8, raw[9..], &.{ 7, 17, 1, 60, 7, 17, 2, 13 }))) return false;
            for (placements[@as(usize, if (index == 41) 0 else 1)..]) |placement| {
                const actor = placement.actor_point;
                const target = grid.nearestWalkable(@intCast(@divExact(actor.point.x, 8)), @intCast(@divExact(actor.point.y, 8))) orelse return false;
                if (!std.meta.eql(actor.point, target)) return false;
                const clip = try std.fmt.allocPrint(allocator, "{s}_character_{d:0>3}", .{ spec.id, entities[actor.entity].id });
                if (!clips.contains(clip)) return false;
                staged_actors[actor.entity] = true;
            }
            scene_inits[index] = try allocator.dupe(InitEffect, placements[@as(usize, if (index == 41) 0 else 1)..]);
            has_scene_init = true;
            init_presentation = true;
            continue;
        }
        if (toran_muster and toranMusterSourceOnlyInit(spec.id, index)) continue;
        if (toran_muster and index == 25) {
            const raw = sourceTail(data, entity.stream_offsets[2]);
            const actor = initializerActor(entities, raw[2]) orelse return false;
            if (actor != 23 or raw[4] >= width or raw[8] >= height) return false;
            scene_inits[index] = try allocator.dupe(InitEffect, &.{
                .{ .actor_axis = .{ .entity = @intCast(actor), .x_axis = true, .cell = raw[4] } },
                .{ .actor_axis = .{ .entity = @intCast(actor), .x_axis = false, .cell = raw[8] } },
            });
            staged_actors[actor] = true;
            has_scene_init = true;
            init_presentation = true;
            continue;
        }
        const conditional_staging = (later_castle and laterCastleSetupGuard(init_guard)) or (siege and siegeInitGuard(init_guard)) or (rikon and index == 15) or (founding_council and index == 40) or (milich_town and index == 14);
        if (try sceneInitializerWithScenery(allocator, data, main_body, entities, entity, width, height, if (has_mansion_reunion or capital_departure) static_scenery else null, conditional_staging)) |init| {
            for (init.effects.items) |effect| {
                const actor = switch (effect) {
                    .actor_park => |target| target.entity,
                    .actor_axis => |axis| if (axis.cell == 0xFE) axis.entity else continue,
                    else => continue,
                };
                const target = entities[actor];
                const clip = try std.fmt.allocPrint(allocator, "{s}_character_{d:0>3}", .{ spec.id, target.id });
                if (!clips.contains(clip)) {
                    if (spec.trace) |trace| trace.locate("qualify_entity", index, entity.stream_offsets[2], 0x30);
                    return BlockerTrace.reject(spec.trace, "initializer_actor_binding");
                }
            }
            var it = init.positioned.iterator(.{});
            while (it.next()) |actor| {
                const target = entities[actor];
                const clip = try std.fmt.allocPrint(allocator, "{s}_character_{d:0>3}", .{ spec.id, target.id });
                if (!clips.contains(clip)) {
                    if (spec.trace) |trace| trace.locate("qualify_entity", index, entity.stream_offsets[2], 0x30);
                    return BlockerTrace.reject(spec.trace, "initializer_actor_binding");
                }
                staged_actors[actor] = true;
            }
            has_scene_init = true;
            init_presentation = init_presentation or init.presentation;
            scene_inits[index] = init.effects.items;
        }
    }
    if (entities.len == 2 and scene_inits[0].len == 2 and scene_inits[0][0] == .hero and scene_inits[0][1] == .camera and
        scene_inits[0][0].hero.x == 2040 and scene_inits[0][0].hero.y == 2040)
    {
        if (cameraTransferSource(data, entities[1])) |transfer| arrival: {
            const init_guard = sourceTail(data, entities[0].stream_offsets[1]);
            if (!std.mem.startsWith(u8, init_guard, if (transfer.guarded) &.{ 8, transfer.flag[0], transfer.flag[1], 6 } else &.{6})) break :arrival;
            if (try resolveMenuTarget(io, allocator, image, directories, rooms, spec.file, transfer.warp)) |target| {
                var route: CameraTransfer = .{ .entity = 1, .delay = transfer.delay, .flag = transfer.flag, .point = transfer.warp.point.?, .target = target };
                if (transfer.guarded) {
                    // 08/00/24: the signed direction table gives vertical
                    // -1, and the consumer takes two counts off 8*duration
                    // per update. Require the pan to land at the scene top.
                    const dx = try catalog_reader.vword(main_body, items.main_base, 0x80171860);
                    const dy = try catalog_reader.vword(main_body, items.main_base, 0x80171870);
                    const updates = 0x24 * 4;
                    if (dx != 0 or dy != 0xFFFFFFFF or scene_inits[0][1].camera.y != updates or
                        try catalog_reader.vword(main_body, items.main_base, 0x8013CC94) != 0x000318C0 or
                        try catalog_reader.vword(main_body, items.main_base, 0x8013EDBC) != 0x24E2FFFE or
                        target.spawn.x != @as(i64, transfer.warp.x) * 8 or target.spawn.y != @as(i64, transfer.warp.y) * 8) break :arrival;
                    route.pan = .{ .dx = @bitCast(dx), .dy = @bitCast(dy), .updates = updates };
                }
                spec.setGraph(.dialogue, warps[0..entities.len], owners[0..entities.len]);
                spec.scene_initializers = scene_inits;
                spec.camera_transfer = route;
                return true;
            }
        }
    }
    var primary_counter: ?CounterMenu = null;
    var sibling_counter: ?CounterMenu = null;
    for (entities) |entity| {
        const counter = graphCounterMenu(data, entity) orelse continue;
        const slot = if (counter.writes_story) &primary_counter else &sibling_counter;
        if (slot.* != null) return false;
        slot.* = counter;
    }
    const counter_room = if (primary_counter) |primary| blk: {
        const sibling = sibling_counter orelse return false;
        if (!std.mem.eql(u8, primary.guard, sibling.guard) or !std.mem.eql(u8, primary.choice, sibling.choice) or
            !graphCounterCallback(data, 7)) return false;
        break :blk true;
    } else false;
    const has_rehearsal = for (entities) |entity| {
        if (townRehearsal(data, entity)) break true;
    } else false;
    const has_audience = for (entities) |entity| {
        if (fieldAudience(data, entity)) break true;
    } else false;
    const has_performance = for (entities) |entity| {
        if (townPerformance(data, entity)) break true;
    } else false;
    const has_reunion = for (entities) |entity| {
        if (reunionDeparture(data, entity)) break true;
    } else false;
    const has_harbor_briefing = for (entities) |entity| {
        if (harborBriefing(data, entities, entity)) break true;
    } else false;
    const has_manor_recruit = for (entities) |entity| {
        if (manorRecruit(data, entity)) break true;
    } else false;
    const has_palace_library = for (entities) |entity| {
        if (palaceLibrary(data, entity)) break true;
    } else false;
    const has_night_inn = for (entities) |entity| {
        if (spec.number == 10 and std.mem.endsWith(u8, spec.file, "/VA8.BIN") and saradyTeaPosition(data, entity) != null) break true;
        if (nightInnScene(data, entity)) break true;
    } else false;
    const has_manor_inn = for (entities) |entity| {
        if (manorInnInitializer(data, entity)) break true;
    } else false;
    const actions = try allocator.alloc(?QualifiedAction, entities.len);
    @memset(actions, null);
    spec.qualified_actions = actions;
    const action_room: ActionRoom = .{
        .entities = entities,
        .party_ids = spec.graph.party_ids,
        .section = section,
        .half_width = width,
        .half_height = height,
        .scenery_count = static_scenery,
    };
    for (entities, 0..) |entity, index| {
        if (spec.trace) |trace| trace.locate("qualify_entity", index, entity.stream_offsets[2], null);
        const start = entity.stream_offsets[2] orelse return BlockerTrace.reject(spec.trace, "no_action_stream");
        // Temporary setup and unplaced replies remain source-only. The
        // initializer still positions the e25 actor independently.
        if (keyaki and (index == 7 or index == 13 or index == 16 or index == 23 or index == 25)) continue;
        // The descriptor-only action stays source-only; population still
        // retains the placed actor and its event predicate.
        if (staged_chest_source == .reserve and index == 4) continue;
        if (scouting and scoutingSourceOnly(data, entity)) continue;
        if (entity.stream_offsets[1] == null) return BlockerTrace.reject(spec.trace, "no_event_predicate");
        if (has_hideout_raid and hideoutSourceOnly(data, entity)) {
            // The parked action is source-only, but its constructor still
            // owns the following inherited reply.
            if (entity.flags == 3 and entity.stream_offsets[0] != null) owner = index;
            continue;
        }
        if (entity.flags & 0x10 != 0) {
            // e28's eight actor motion rows are source-only, unlike
            // the separate scenario-write and Kuromimi staging pumps.
            if (kobold_village and index == 28) continue;
            if (gregminster_inn and index == 17) continue;
            if (forest_map_room and index == 4) continue;
            if (toran_muster and toranMusterSourceOnlyInit(spec.id, index)) continue;
            if (founding_council and foundingSourceOnlyInitializer(data, index, entity)) continue;
            if (callback_scene_room == .late_toran_departure and lateToranSourceOnlyInitializer(data, entity)) continue;
            if (teo_duel and gateInitializer(entity)) continue;
            if (scene_inits[index].len != 0) continue;
            if (scenery_scene == .kwanda_resolution and (index == 3 or index == 8)) continue;
            if (standaloneStoryInit(data, entity) != null) continue;
            // The reference leaves these two reviewed first pumps source-only.
            if (seifu_room and spec.number == 0 and (index == 4 or index == 5)) continue;
            if (coordinateSourceOnlyInit(data, entity)) continue;
            if (std.mem.eql(u8, spec.id, "va2_room_0") and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{6}) and
                std.mem.startsWith(u8, data[start..], &.{ 0x41, 0x2E, 0xFD }) and reviewedWarpRequest(main_body, 0x2E)) continue;
            if (std.mem.eql(u8, spec.id, "va2_room_0") and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 4, 1, 8, 4, 2, 8, 34, 8, 6 }) and
                start == 0x26784 and data.len >= 0x267B1 and
                std.mem.eql(u8, &identity.sha256Hex(data[start..0x267B1]), "2c72c69d1465dafe833cd41ce484f3cfeff8b66de7d4327e2d678e6620774e2b")) continue;
            if (wrappedSourceOnlyRequest(data, entity, spec.id)) continue;
            if (callback_scene_room == .castle_founding and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 12, 0x80, 6 }) and
                std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x41, 0x2A, 0x31, 0xFD }) and
                (try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x2A)) == 0x0403) continue;
            if (spec.number == 19 and std.mem.endsWith(u8, spec.file, "/VB5.BIN") and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{6}) and
                std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x41, 0x35, 0x31, 0xFD }) and
                reviewedWarpRequest(main_body, 0x35)) continue;
            if (scenery_scene == .conveyors and conveyorInit(data, entity, static_scenery, width, height)) continue;
            if (scenery_scene == .switches and index == 10 and gateInitializer(entity)) continue;
            if (scenery_scene == .vault_entrance and index == 6 and gateInitializer(entity)) continue;
            if (scenery_scene == .castle_relocation and index == 10 and gateInitializer(entity)) continue;
            // The original appends three objects and stages a static row.
            // This first pump is present only as source metadata in Python.
            if (scenery_scene == .rockland_mansion and index == 25 and gateInitializer(entity)) continue;
            // Both gate pumps mutate the original live tile table. The
            // reference preserves the guarded entities but omits the writes.
            if (scenery_scene == .teien_gate and (index == 14 or index == 15) and gateInitializer(entity)) continue;
            if (spec.number == 2 and std.mem.endsWith(u8, spec.file, "/VAA.BIN") and gateInitializer(entity)) {
                // The reference retains both constructor records, not an
                // emitted audio request or actor-release initializer.
                const guard = sourceTail(data, entity.stream_offsets[1]);
                const raw = data[start..];
                if (std.mem.startsWith(u8, guard, &.{6}) and std.mem.startsWith(u8, raw, &.{ 0x41, 0x11, 0xFD }) and
                    try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x11) == 0x0081) continue;
                if (std.mem.startsWith(u8, guard, &.{ 7, 0, 0x40, 6 }) and
                    std.mem.startsWith(u8, raw, &.{ 0x30, 0x3A, 0, 0x3A, 1, 0x3A, 2, 0x3A, 3, 0x3A, 9, 0x3A, 8, 0x3A, 7, 0x31, 0xFD })) continue;
            }
            if (gallery and gateInitializer(entity) and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0x23, 1, 6 }) and
                std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x40, 0xFE, 15, 21, 44, 0x31, 0xFD })) continue;
            if (std.mem.endsWith(u8, spec.file, "/VE3.BIN")) {
                if (castleClutInit(data, entity)) |pc| {
                    const source_only = try region.fieldGraph(allocator, data, pc, 3);
                    defer source_only.deinit(allocator);
                    if (source_only.instructions[0].callback != .cursor_only) return false;
                    has_castle_clut_init = true;
                    continue;
                }
            }
            if ((final_court and index == 0) or (warriors_house and index == 14)) continue;
            if (early_manor and gateInitializer(entity) and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 5, 1, 8, 5, 4, 6 }) and
                data.len - start >= 0x3E and std.mem.eql(u8, &identity.sha256Hex(data[start..][0..0x3E]), "5be23c32a7b6819ef82a7ad15a8119502448fa77614c540febd34066638e02a8")) continue;
            if (kirov and kirovSourceOnlyInit(data, entity)) continue;
            if (warriors and warriorsSourceOnlyInit(data, entity)) continue;
            if (fortress_search and fortressSourceOnlyInit(data, entity)) continue;
            if ((hermitage or moravia_gates or scouting or qlon or lorimar or warriors or kirov) and graphStoryInit(data, entity) != null) {
                graph_scenery = true; // Enables the graph initializer emission path.
                continue;
            }
            if (lorimar and lorimarGateStage(data, entity, static_scenery, width, height) != null) {
                graph_scenery = true;
                continue;
            }
            if (lorimar and gateInitializer(entity) and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0xCA, 2, 8, 0xCA, 4, 6 }) and
                data.len - start >= 0x2F and std.mem.eql(u8, &identity.sha256Hex(data[start..][0..0x2F]), "cf31cb6f09828fd8de6f7c7a1aab60489d5a3f0512243bda7b82144661e3dcbb")) continue;
            if (moravia_gates and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0xC7, 1, 8, 0xC7, 2, 6 }) and
                std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x11, 0, 0, 0x11, 1, 0, 0x31, 0xFD })) continue;
            if (callback_scene_room == .castle_rescue_battle and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0xCE, 1, 8, 0xCE, 4, 6 }) and
                std.mem.startsWith(u8, data[start..], &.{ 0x3D, 0x1B, 10, 14, 0xFD }))
            {
                const source_only = try region.fieldGraph(allocator, data, start, 2);
                defer source_only.deinit(allocator);
                if (source_only.instructions[0].callback != .cursor_only) return false;
                continue;
            }
            if (callback_scene_room == .seek_rescue and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0xD0, 0x20, 6 }) and
                std.mem.startsWith(u8, data[start..], &.{
                    0x30, 0x0F, 0, 0x40, 0xFE, 13, 31, 34, 0x0F, 1, 0x40, 0xFE, 14, 27, 47, 0x0F, 2, 0x40, 0xFE, 15, 11, 46, 0x31, 0xFD,
                })) continue;
            if (callback_scene_room == .castle_battle and castleBattleSourceOnlyInitializer(data, entity)) continue;
            if (callback_scene_room == .late_village_arrival and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0xD5, 1, 6 }) and
                std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x40, 0xFE, 0, 22, 26, 0x31, 0xFD })) continue;
            if (callback_scene_room == .village_departure and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0xCD, 0x10, 6 }) and
                std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x0F, 0, 0x0F, 1, 0x40, 0xFE, 2, 22, 36, 0x31, 0xFD })) continue;
            // The reference leaves this actor staging initializer source-only.
            if (hall_departure and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0xD3, 0x40, 8, 0xD3, 0x80, 6 }) and
                std.mem.startsWith(u8, data[start..], &.{
                    0x30, 0x26, 0,    0,  7, 0x80, 1, 0xFE, 7, 0x80, 2, 0xFE, 7,    7, 1, 26, 7, 7, 2,  10, 0x11, 7, 3,  7,    0x46, 3, 0xFE,
                    7,    1,    1,    26, 7, 1,    2, 14,   7, 1,    3, 0xF2, 0x11, 1, 3, 7,  2, 1, 29, 7,  2,    2, 11, 0x11, 2,    3, 0x0F,
                    0,    0x31, 0xFD,
                })) continue;
            if (spec.number == 0 and std.mem.endsWith(u8, spec.file, "/VAA.BIN") and gateInitializer(entity) and palaceSourceOnlyInit(data[start..])) continue;
            if (kaku_boarding and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 24, 16, 6 }) and
                std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x42, 0, 0x29, 24, 16, 0x31, 0xFD })) continue;
            if (std.mem.endsWith(u8, spec.file, "/VB5.BIN") and spec.number == 0 and gateInitializer(entity) and
                (std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x42, 0, 7, 1, 1, 255, 7, 1, 2, 255, 0x31, 0xFD }) or
                    std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x42, 0, 0x29, 35, 64, 0x31, 0xFD }) or
                    std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x41, 0x60, 0x31, 0xFD }))) continue;
            if (gregminster_return and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 25, 4, 8, 25, 8, 6 }) and
                std.mem.startsWith(u8, data[start..], &.{ 0x30, 7, 0, 1, 255, 7, 0, 2, 255, 7, 1, 1, 23, 7, 1, 2, 10, 0x31, 0xFD })) continue;
            if (dragon_return and gateInitializer(entity) and dragonDenSourceOnlyInit(data[start..])) continue;
            if (toran_departure and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 12, 0x40, 6, 8, 12, 0x80, 6 }) and
                std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x34, 5, 2, 1, 22, 42, 1, 1, 28, 42, 35, 1, 22, 45 })) continue;
            if (seek_landing and gateInitializer(entity) and
                (std.mem.startsWith(u8, data[start..], &.{ 0x30, 7, 0, 1, 19, 7, 0, 2, 20, 0x31, 0xFD }) or
                    std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x11, 0x80, 2, 7, 0, 1, 19, 7, 0, 2, 255, 7, 0x80, 1, 19, 7, 0x80, 2, 252, 0x26, 0, 2, 0x31, 0xFD }))) continue;
            if (gateInitializer(entity) and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x11, 90, 7, 0xCD, 1, 8, 0xCD, 2, 6 }) and
                std.mem.startsWith(u8, data[start..], &.{ 0x30, 0x3A, 2, 0x31, 0xFD })) continue;
            if (island_scene and islandSourceOnlyInitializer(data, entity)) continue;
            if (flagged_scene == .moravia_chest and gateInitializer(entity) and
                std.mem.startsWith(u8, data[start..], &.{ 0x30, 7, 0, 3, 0xF0, 7, 0, 5, 0x31, 0xFD })) continue;
            if (later_castle and laterCastleSourceOnlyInit(data, entity)) continue;
            if (has_manor_inn and manorInnInitializer(data, entity)) continue;
            if (hydra_return != null and hydraSourceOnly(data, entity)) continue;
            if (has_rehearsal and townParkingOnly(data, entities, entity)) continue;
            if (has_harbor_briefing and harborBriefing(data, entities, entity)) continue;
            if (has_dock_upgrade and dockSourceOnlyInit(data, entity)) continue;
            if (spec.trace) |trace| trace.locate("qualify_predicate", index, entity.stream_offsets[1], null);
            const predicate = try decodePredicate(allocator, data, entity.stream_offsets[1]);
            for (predicate.terms) |term| {
                if (term.kind != .story_mask_set and term.kind != .story_mask_clear and
                    term.kind != .recruit_absent and term.kind != .recruit_present)
                {
                    if (spec.trace) |trace| trace.detail = @tagName(term.kind);
                    return BlockerTrace.reject(spec.trace, "initializer_predicate_form");
                }
            }
            if (spec.trace) |trace| trace.locate("qualify_entity", index, start, data[start]);
            if (graphStageStream(data, entity, static_scenery) != null) {
                graph_scenery = true;
                continue;
            }
            if (std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{6}) and gateInitializer(entity) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x30, 0x31, 0xFD })) continue;
            simple_initializers = false;
            if (reset_gate != null) {
                if (gateSwap(data, entity, static_scenery, width, height) != null) continue;
                if (graphStoryInit(data, entity) != null) {
                    has_story_init = true;
                    continue;
                }
            }
            if (scenery_gate) |gate| {
                if (start == gate.closed or start == gate.open) continue;
            }
            if (relocation) |swap| {
                if (start == swap.init_pc) {
                    graph_scenery = true;
                    continue;
                }
            }
            if (graphDeferredActorInit(data, entity, entities, width, height)) {
                has_deferred_init = true;
                continue;
            }
            if (graphPointExitInitializer(data, entity)) {
                has_exit_initializer = true;
                continue;
            }
            // Python's standalone 0F initializer has no tick boundary
            // and remains source-only (unlike the 30 ... 31 wrapper).
            const raw = data[start..];
            if (entity.flags == 0x10 and entity.id == 0 and entity.x_half == 0 and entity.y_half == 0 and entity.stream_offsets[0] == null and
                raw.len >= 3 and raw[0] == 0x0F and raw[1] != 0xFF and raw[1] < static_scenery and raw[2] == 0xFD) continue;
            if (mina_dance and index == 21) continue;
            return BlockerTrace.reject(spec.trace, "unrecognized_initializer");
        }
        if (entity.flags & 0x101 != 0 and entity.stream_offsets[0] != null) owner = index;
        if (data[start] == 0xFD) continue;
        if (castle_gate_reset and index == 8) continue;
        if (warriors and entity.flags == 0x802 and entity.id == 0 and entity.stream_offsets[1] == entity.stream_offsets[2] and
            std.mem.startsWith(u8, data[start..], &.{ 5, 6, 0, 0, 0xFD })) continue;
        if (castleRoomMaskSetter(data, entity)) continue;
        if (std.mem.endsWith(u8, spec.file, "/VB5.BIN") and spec.number == 0 and !present[1] and ruinedDockTrap(data, entity)) continue;
        if (castle_dock and castleDockKirkis(data, entity)) owners[index] = index;
        if (prefixedCrossExit(data, main_body, entity)) |cross| {
            if (try resolveMenuTarget(io, allocator, image, directories, rooms, spec.file, cross.warp)) |target| {
                if (!std.mem.eql(u8, target.destination, spec.id)) {
                    const grid = try collision.loadGroundGrid(allocator, data, section);
                    defer grid.deinit(allocator);
                    if (try crossExitAlignment(allocator, grid, data, entity)) |alignment| {
                        var warp = cross.warp;
                        if (hall_departure and hallLocalPoint(warp, target.destination)) warp.point = null;
                        cross_exits[index] = .{ .destination = target.destination, .warp = warp, .alignment = alignment, .flag = cross.flag, .spawn = target.spawn };
                        warp_count += 1;
                        has_cross_exit = true;
                        continue;
                    }
                }
            }
            return BlockerTrace.reject(spec.trace, "cross_exit_destination_or_alignment");
        }
        if (terminalWorldExit(data, main_body, entity)) |world_exit| {
            const viable = if (world_exit.retained) |cell|
                try validRetainedWorldExit(io, allocator, image, entries, directories, spec.file, &.{ 0xFE, @intCast(cell.x), @intCast(cell.y) })
            else for (directories, 0..) |directory, i| {
                if (world_points.regionFor(@intCast(i)) == null) continue;
                for (directory.field_sources) |maybe_source| {
                    if (maybe_source) |source| if (std.mem.eql(u8, source.path, spec.file)) break;
                } else continue;
                break true;
            } else false;
            if (!viable) return BlockerTrace.reject(spec.trace, "world_exit_destination");
            world_exits[index] = world_exit;
            warp_count += 1;
            has_terminal_world = true;
            continue;
        }
        if (terminalPointExit(data, main_body, entity)) |exit| {
            const handoff = (try resolveGraphPointExit(io, allocator, image, directories, rooms, start, exit.operands)) orelse
                return BlockerTrace.reject(spec.trace, "point_exit_destination");
            if (std.mem.eql(u8, handoff.target.destination, spec.id)) return BlockerTrace.reject(spec.trace, "same_room_destination");
            point_exits[index] = .{ .handoff = handoff, .delay = exit.delay };
            warp_count += 1;
            has_point_exit = true;
            continue;
        }
        if (callback_scene_room == .dragon_grass and entity.flags == 0 and entity.id == 0 and entity.stream_offsets[0] == null and
            std.mem.startsWith(u8, data[start..], &.{ 3, 0xFA, 5, 1, 10, 28, 6, 0xFD }) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0B, 27, 33, 0x0C, 46, 49, 6 }))
        {
            const route = (try resolveGraphPointExit(io, allocator, image, directories, rooms, start, data[start + 1 ..][0..6])) orelse return false;
            point_exits[index] = .{ .handoff = route, .delay = 0 };
            warp_count += 1;
            has_point_exit = true;
            continue;
        }
        if (scenery_scene == .kwanda_resolution and (index == 12 or index == 13)) continue;
        const local_warp: ?DirectWarp = directWarp(data, main_body, entity) catch if (has_chest_source) vector: {
            const warp = chestVectorExit(data, main_body, entity, static_scenery) orelse break :vector null;
            has_local_chest_companion = true;
            break :vector warp;
        } else null;
        if (local_warp) |warp| {
            if (spec.trace) |trace| trace.locate("qualify_instruction", index, start + warp.local_prefix, 3);
            if (warp.point != null) return BlockerTrace.reject(spec.trace, "unqualified_warp_form");
            if (warp.room == spec.number) return BlockerTrace.reject(spec.trace, "same_room_destination");
            if (!present[warp.room]) return BlockerTrace.reject(spec.trace, "destination_not_in_census");
            warps[index] = warp;
            warp_count += 1;
            continue;
        }
        if (discoveredChest(data, entity) != null) {
            if (entity.x_half == 0 or entity.x_half >= width or entity.y_half == 0 or entity.y_half >= height) return false;
            has_chests = true;
            if (chest_witness == null) chest_witness = index;
            simple_interactions += 1;
            local_chest_programs += 1;
            programs[program_count] = @intCast(index);
            program_count += 1;
            continue;
        }
        if (discoveredMoneyChest(data, entity) != null) {
            if (entity.x_half == 0 or entity.x_half >= width or entity.y_half == 0 or entity.y_half >= height or
                try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x74) != 0x0507) return false;
            has_money_chest = true;
            simple_interactions += 1;
            simple_service = true;
            programs[program_count] = @intCast(index);
            program_count += 1;
            continue;
        }
        const flagged_actor = entity.flags == 0x0403 and entity.id != 0 and entity.stream_offsets[0] != null and
            callbackWords(main_body, 0x8012F298 - items.main_base, &.{ 0x30420400, 0x10400003, 0x340500FF, 0x34620020, 0xA222FFFD });
        const reviewed_interaction = (entity.flags != 0x0403 or flagged_actor) and reviewedFlaggedInteraction(data, entity);
        const deck_return = toran_departure and toranDeckReturn(data, entity);
        if (entity.flags != 0 and entity.flags != 1 and entity.flags != 2 and entity.flags != 3 and entity.flags != 7 and !flagged_actor and !reviewed_interaction and !deck_return and flaggedScene(data, entity) == null and
            !(callback_scene_room == .castle_rescue_battle and entity.flags == 0x802 and scenes[index] == .castle_rescue_exit_warning) and
            !(kaku_boarding and kakuStagehand(data, entity)) and
            !(castle_dock and entity.flags == 0x0603 and entity.id == 200 and castleDockRescue(data[start..])) and
            !(counter_room and (entity.flags == 0x23 or graphPartyProxy(data, entity))) and
            !(has_hideout_raid and (hideoutRaid(data, entity) or hideoutViktor(data, entity))) and
            !graphRecruitServiceProxy(data, entity) and !(keyaki and ((index == 9 and entity.flags == 8) or
            (index == 26 and entity.flags == 0x802 and graphClosedInn(data, entity))))) return BlockerTrace.reject(spec.trace, "unsupported_entity_flags");
        const counter_menu = if (counter_room) graphCounterMenu(data, entity) else null;
        // Python has no lowering for the sibling choice without the state
        // write. The pair has already been matched above in source.
        if (counter_menu != null and !counter_menu.?.writes_story) continue;
        if (spec.trace) |trace| trace.locate("qualify_predicate", index, entity.stream_offsets[1], null);
        const event = try decodePredicateProjected(allocator, data, entity.stream_offsets[1], counter_menu != null or
            (counter_room and graphCoordinateReply(data, entity)));
        const interaction = hasInteraction(event.terms);
        if (interaction and chestStoryProp(data, entity, width, height)) {
            has_local_chest_companion = true;
            local_chest_programs += 1;
        }
        if (kalekkaSeedProxy(data, entity)) continue;
        if (founding_council and index == 22 and entity.id == 2 and entity.x_half == 255 and entity.y_half == 255 and
            std.mem.startsWith(u8, data[start..], &.{ 0x0B, 0xFF, 0x12, 0, 2, 0x1C, 0, 6, 1, 2, 0x0C, 0xFD })) continue;
        if (std.mem.eql(u8, spec.id, "va2_room_0") and index == 28 and entity.flags == 3 and entity.id == 12 and
            entity.x_half == 254 and entity.y_half == 254 and start == 0x26600 and std.mem.startsWith(u8, data[start..], &.{ 0x10, 29, 12, 0x11, 0x80, 0 })) continue;
        if (has_night_inn and interaction and nightInnHiddenReply(data, entity)) continue;
        if (has_manor_recruit and interaction and manorUnboundReply(data, entity)) continue;
        if (has_dock_upgrade and interaction and dockUpgrade(data, entity)) {
            if (!staged_actors[index]) return BlockerTrace.reject(spec.trace, "dock_upgrade_actor_binding");
            has_choice = true;
            programs[program_count] = @intCast(index);
            program_count += 1;
            continue;
        }
        if (flagged_actor and interaction and !reviewed_interaction) {
            if (spec.trace) |trace| trace.locate("qualify_entity", index, start, null);
            return BlockerTrace.reject(spec.trace, "flagged_actor_interaction");
        }
        if (!interaction and harborSailingChoice(data, entity) != null) {
            has_choice = true;
            programs[program_count] = @intCast(index);
            program_count += 1;
            continue;
        }
        has_save_point = has_save_point or (interaction and graphSavePoint(data, entity));
        if (interaction and simpleSavePoint(data, entity) and entity.x_half > 0 and entity.x_half < width and entity.y_half > 0 and entity.y_half < height) {
            simple_interactions += 1;
            simple_service = true;
        }
        if (interaction and event.terms.len == 1) {
            if (graphStagedWarp(data, main_body, entity, static_scenery)) |warp| {
                if (warp.room == spec.number or !present[warp.room]) return false;
                warps[index] = warp;
                warp_count += 1;
                programs[program_count] = @intCast(index);
                program_count += 1;
                staged_warp = true;
                continue;
            }
        }
        if (!interaction) {
            if (cameraPushSource(data, main_body, entity) != null) {
                camera_pushes += 1;
                programs[program_count] = @intCast(index);
                program_count += 1;
                continue;
            }
            has_ordinary = true;
            if (ordinary_witness == null) ordinary_witness = index;
            if (terminalTrackBattleSource(data, entities, scenes, index)) terminal_track_battles += 1;
        }
        if (spec.trace) |trace| trace.locate("qualify_entity", index, start, null);
        const host = if (interaction and entity.flags & 0x101 != 0 and entity.stream_offsets[0] == null) blk: {
            const host = owner orelse return BlockerTrace.reject(spec.trace, "no_inherited_owner");
            if (entity.id == 0) return BlockerTrace.reject(spec.trace, "no_inherited_character");
            if (spec.trace) |trace| trace.locate("qualify_predicate", host, entities[host].stream_offsets[0], null);
            const classification = try decodePredicate(allocator, data, entities[host].stream_offsets[0]);
            for (classification.terms) |term| switch (term.kind) {
                .story_mask_set, .story_mask_clear, .recruit_present, .recruit_absent, .stage_at_least, .party_excludes => {},
                else => return BlockerTrace.reject(spec.trace, "inherited_owner_predicate_form"),
            };
            owners[index] = host;
            has_inherited_reply = true;
            break :blk host;
        } else index;
        if (spec.trace) |trace| trace.locate("qualify_entity", index, start, null);
        const actor = entities[host];
        if (interaction and (actor.x_half == 0 or actor.x_half >= width or actor.y_half == 0 or actor.y_half >= height) and
            !(has_night_inn and (nightInnPosition(data, actor) != null or saradyTeaPosition(data, actor) != null)) and
            !(has_hideout_raid and ((hideoutReply(data, entity) and hideoutSourceOnly(data, actor)) or hideoutViktor(data, entity))))
        {
            // A reply can inherit a descriptor created by an earlier
            // ordinary event rather than a statically placed character.
            // A placed descriptor, not equality between initializer and
            // event predicates, is the interaction's spatial condition.
            // Match the reference's bindings to live actor positions.
            const initialized = staged_actors[host] and actor.x_half >= 0xFE and actor.y_half >= 0xFE;
            const siege_reply = siege and host != index and actor.id == 108 and actor.x_half == 254 and actor.y_half == 254 and
                scenes[host] == .siege_greeting and
                (scenes[index] == .siege_choice or std.mem.startsWith(u8, data[start..], &.{ 0x0B, 3, 0x12, 0, 108, 0x1C, 0, 0, 79, 2, 0x0C, 0x46, 0xFD }));
            if (!initialized and !siege_reply and !(castle_dock and castleDockKirkis(data, actor)) and !(tigerwolf and host != index and actor.id == 111 and actor.x_half == 254 and actor.y_half == 254 and
                scenes[host] == .tigerwolf_meeting and
                std.mem.startsWith(u8, data[start..], &.{ 0x0B, 1, 0x12, 0, 111, 0x1C, 0, 0, 15, 2, 0x0C, 0x46, 0xFD })) and
                (host == index or actor.x_half != 0xFF or actor.y_half != 0xFF or
                    placement_owner != host))
            {
                if (host == index and ((flagged_scene == .moravia_recruit and entity.id == 27 and
                    std.mem.startsWith(u8, data[start..], &.{ 0x0B, 0, 0x12, 0, 27, 0x1C, 0, 1, 6, 2, 0x0C, 0xFD })) or sourceOnlyStagedReply(data, entities, host) or
                    (has_rehearsal and townParkedCallback(data, entity)) or
                    (has_audience and audienceSourceOnly(data, entity)))) continue;
                if (spec.trace) |trace| trace.related_entity = host;
                return BlockerTrace.reject(spec.trace, "unqualified_actor_position");
            }
        }
        if (host != index) {
            const key = try std.fmt.allocPrint(allocator, "{s}_character_{d:0>3}", .{ spec.id, actor.id });
            if (!clips.contains(key)) return BlockerTrace.reject(spec.trace, "missing_owner_clip");
        }
        if (interaction and host == index and graphClosedInn(data, entity)) {
            closed_inn = true;
            programs[program_count] = @intCast(index);
            program_count += 1;
            continue;
        }
        if (interaction and host == index and (graphOptionalGame(data, entity) != null or graphRecruitServiceProxy(data, entity)))
            has_hub_services = true;
        if (spec.trace) |trace| trace.locate("qualify_graph", index, start, null);
        if (scenes[index] == .bandit_door and !reviewedWarpRequest(main_body, data[start + 7]))
            return BlockerTrace.reject(spec.trace, "bandit_gate_request_changed");
        var failure_pc = start;
        const graph = region.fieldGraphLocated(allocator, data, start, 512, if (spec.trace != null) &failure_pc else null) catch |err| {
            if (spec.trace) |trace| trace.locate("qualify_graph", index, failure_pc, if (failure_pc < data.len) data[failure_pc] else null);
            return err;
        };
        const action = QualifiedAction.inspect(data, graph, action_room, index);
        actions[index] = action;
        const alternate_dice = !interaction and entity.flags == 0 and entity.id == 0 and
            entity.stream_offsets[0] == null and alternateDiceProjection(data, graph);
        if (alternate_dice) alternate_dice_routes += 1;
        for (graph.instructions, 0..) |instruction, callback_index| {
            switch (instruction.callback orelse continue) {
                .castle_tier => if ((!dragonCastleReturn(data[start..]) and scenes[index] != .soniere_escape and scenes[index] != .qlon_release) or
                    !std.mem.startsWith(u8, data[instruction.end..], &.{ 0x2F, 4, 0xFB, 0xFC, 0xF9 }))
                    return BlockerTrace.reject(spec.trace, "castle_tier_callback_context"),
                .cursor_only, .dice_setup, .dice_wait, .alternate_dice_setup, .alternate_dice_wait => {
                    if (scenery_scene == .kwanda_resolution and index == 4 and kwandaCallback(instruction)) continue;
                    if (teo_duel and spec.number == 1 and index == 3 and instruction.row.pc == 0xC70C and instruction.callback == .cursor_only) continue;
                    if (early_manor and scenes[index] == .manor_rune and callback_scenes.sourceOnly(.manor_rune, instruction)) continue;
                    if (lorimar and callback_scenes.lorimarProjection(scenes[index]) and instruction.callback == .cursor_only) continue;
                    if (interaction and scenes[index] == .hermitage_abduction and instruction.callback == .cursor_only) continue;
                    if (siege and !interaction and callback_scenes.siegeProjection(scenes[index]) and instruction.callback == .cursor_only) continue;
                    if (scouting and !interaction and scenes[index] == .scouting_party and instruction.callback == .cursor_only) continue;
                    if (callback_scene_room == .dragon_grass and !interaction and scenes[index] == .dragon_grass and instruction.callback == .cursor_only) continue;
                    if (if (!interaction) scenes[index] else null) |scene| {
                        if (callback_scenes.sourceOnly(scene, instruction)) continue;
                    }
                    if (hall_departure and hallDeparture(data[start..]) and hallDepartureCallback(instruction)) continue;
                    if (alternate_dice and callback_index < 2) continue;
                    if (hydra_return != null and !interaction and instruction.callback == .cursor_only) continue;
                    if (spec.trace) |trace| trace.locate("qualify_callback", index, instruction.row.pc, 0x3D);
                    return BlockerTrace.reject(spec.trace, "callback_effect_not_lowered");
                },
                else => {},
            }
        }
        const simple_form = simpleInteraction(graph) orelse
            if (host != index and spec.number == 7 and std.mem.endsWith(u8, spec.file, "/VA1.BIN") and sonyaDialogueReply(data[start..])) SimpleInteraction.dialogue else null;
        if (interaction) if (simple_form) |form| {
            const random = for (event.terms) |term| {
                if (term.kind == .random_chance) break true;
            } else false;
            if (!random or randomRecruitReply(data, entity)) {
                simple_interactions += 1;
                simple_service = simple_service or form == .service;
                has_simple_dialogue = has_simple_dialogue or form == .dialogue;
            }
        };
        if (interaction) {
            if (action.count_join) |join| {
                has_count_join = true;
                if (graphInventoryCast(graph, spec.graph.party_ids, true)) |cast| {
                    if (cast.release_pc < join.join and action.count_reward != null) has_count_reward = true;
                }
            }
        }
        if (interaction and action.departure != null) has_party_departure = true;
        if (!interaction and graphStoryClearExit(data, entity)) has_story_clear_exit = true;
        if (interaction and graphChestRecruit(data, entity, graph)) has_chest_recruit = true;
        if (interaction and entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
            graphFadePlacement(data, graph, static_scenery, width, height) != null) has_fade_placement = true;
        if (relocation != null and !interaction) {
            if (action.reset_exit_masks) |masks| {
                if (reset_masks) |prior| {
                    if (!std.mem.eql(u8, masks, prior)) return false;
                } else reset_masks = masks;
                var offset: usize = 0;
                while (offset < masks.len) : (offset += 3) {
                    if (masks[offset + 1] == relocation.?.flag[0] and masks[offset + 2] & relocation.?.flag[1] != 0) return false;
                }
            }
        }
        has_reserve_growth = has_reserve_growth or (interaction and action.reserve_growth_pc != null);
        const inventory_cast = graphInventoryCast(graph, spec.graph.party_ids, false);
        has_temporary = has_temporary or action.temporary != null;
        const slot_join = if (interaction) action.slot_join else null;
        if (!interaction) {
            if (graphDepartureSource(data, entity, static_scenery)) |departure| {
                if (!present[departure.destination] or departure.destination == spec.number or
                    !hasDepartureStage(data, entities, static_scenery, departure) or
                    try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0xAF) != 0x0548) return false;
                has_departure = true;
            }
        }
        switch (action.service) {
            .recovery => has_recovery = has_recovery or interaction,
            .customization => |facility| {
                if (!spec.facilities.contains(facility) or host != index) return false;
                customization = true;
            },
            .none => {},
        }
        if (try graphHasTeleport(graph, entity, data)) teleport = true;
        var explicit_destination: ?[]const u8 = null;
        for (graph.instructions, 0..) |instruction, graph_index| {
            const row = instruction.row;
            const args = row.operands;
            if (spec.trace) |trace| trace.locate("qualify_instruction", index, row.pc, row.op);
            if (slot_join != null and row.op == 0x41 and (args[0] == 7 or args[0] == 0x52 or args[0] == 0x33)) {
                const word = try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * @as(u32, args[0]));
                if (word != @as(u16, switch (args[0]) {
                    7 => 0x0015,
                    0x33 => 0x040C,
                    else => 0x042B,
                })) return false;
            }
            if (row.op == 0x41 and (args[0] == 0x57 or args[0] == 0x96 or args[0] == 0x78)) {
                const word = try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * @as(u32, args[0]));
                if (word != @as(u16, switch (args[0]) {
                    0x57 => 0x0430,
                    0x78 => 0x050B,
                    else => 0x052A,
                })) return false;
            }
            if (row.op == 0x41 and (args[0] == 0x4D or args[0] == 0x50) and
                try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * @as(u32, args[0])) !=
                    @as(u16, if (args[0] == 0x4D) 0x0426 else 0x0429)) return false;
            if (row.op == 0x41 and (args[0] == 0x19 or args[0] == 8) and
                try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * @as(u32, args[0])) !=
                    @as(u16, if (args[0] == 0x19) 0x00A1 else 0x0053)) return false;
            if (relocation != null and row.op == 0x41 and (args[0] == 0xEF or args[0] == 0xF3) and
                try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * @as(u32, args[0])) !=
                    @as(u16, if (args[0] == 0xEF) 0x081B else 0x081F)) return false;
            if (counter_room and row.op == 0x41 and args[0] == 2 and
                try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 2) != 0x0010) return false;
            if (row.op == 5 and args[1] >= 2) has_choice = true;
            if (row.op == 0x32) has_motion = true;
            if (!interaction and row.op == 7) placement_owner = index;
            if (row.op == 0x4B and args.len == 3 and args[0] == 0) has_join = true;
            if (row.op == 0x4B and graphFadeJoin(graph, graph_index)) has_fade_join = true;
            if (interaction and row.op == 0x4B and graphFadeReserve(graph, graph_index, spec.graph.party_ids)) has_fade_reserve = true;
            if (interaction and row.op == 0x4B and graphRecoveryJoin(graph, graph_index)) has_recovery_join = true;
            if (interaction and instruction.binary_query == .currency) has_currency = true;
            if (!interaction and instruction.binary_query == .story_mask) has_story_callback = true;
            if (!interaction and row.op == 0x40 and relocation != null and graphRelocationBody(data, row.pc, relocation.?)) has_relocation_body = true;
            if (interaction and row.op == 0x43 and args[0] == 2) has_shop = true;
            if (row.op == 0x4B and graphReserveTail(graph, graph_index, spec.graph.party_ids)) has_reserve = true;
            if (row.op == 0x50 and inventory_cast != null and args.len == 2 and args[0] <= 1) has_inventory = true;
            if (later_castle and row.op == 0x47 and args.len == 2 and args[0] == 0xFF and args[1] >= 4) {
                try handoffs.append(allocator, (try resolveLaterCastleWar(io, allocator, image, entries, directories, rooms, row.pc, args[1])) orelse return false);
            }
            if (callback_scene_room == .palace_war and index == 3 and row.op == 0x47 and std.mem.eql(u8, args, &.{ 0xFF, 8 })) {
                try handoffs.append(allocator, (try resolveLaterCastleWar(io, allocator, image, entries, directories, rooms, row.pc, 8)) orelse return false);
            }
            if (checkpoint_departure and row.op == 0x47 and std.mem.eql(u8, args, &.{ 0xFF, 6 }) and
                std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}))
            {
                const route = (try resolveCheckpointWar(io, allocator, image, entries, directories, rooms, row.pc)) orelse return false;
                if (!std.mem.eql(u8, route.target.destination, spec.id)) return false;
                try handoffs.append(allocator, route);
            }
            if (row.op == 3) {
                if (endingBattleHandoff(data, instruction) and entity.flags == 0x0403 and entity.id == 27 and !interaction) {
                    ending_battle = true;
                    continue;
                }
                if (hydra_return != null and hydraScene(data, entity) and std.mem.eql(u8, args, &.{ 0xFC, 12, 0, 29, 18 })) continue;
                if (!interaction and args[0] == 0xFE) {
                    if (!std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) or
                        !try validRetainedWorldExit(io, allocator, image, entries, directories, spec.file, args)) return false;
                    if (reset_gate) |reset| _ = gateResetExit(data, entity, reset) orelse return false;
                    has_retained_exit = true;
                    continue;
                }
                if ((!interaction or deck_return) and args[0] == 0xFF and std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})) {
                    const member = for (directories) |directory| {
                        for (directory.field_sources) |entry| {
                            if (entry) |source| {
                                if (std.mem.eql(u8, source.path, spec.file)) break;
                            }
                        } else continue;
                        break true;
                    } else false;
                    if (!member) return BlockerTrace.reject(spec.trace, "world_exit_destination");
                    continue;
                }
                if (if (!interaction) graphPointExit(data, entity) else null) |operands| {
                    if (row.pc != start + 2) return false;
                    const route = (try resolveGraphPointExit(io, allocator, image, directories, rooms, row.pc, operands)) orelse return false;
                    if (std.mem.eql(u8, route.target.destination, spec.id)) return false;
                    try handoffs.append(allocator, route);
                    has_explicit_point = true;
                    continue;
                }
                if (has_harbor_briefing and !interaction and args.len == 6 and args[0] == 0xFA and row.pc == start + 3 and
                    graph.instructions[0].row.op == 9 and args[4] < 254 and args[5] < 254 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}))
                {
                    try handoffs.append(allocator, (try resolveGraphPointExit(io, allocator, image, directories, rooms, row.pc, args)) orelse return false);
                    continue;
                }
                if (args[0] == 0xFA) {
                    var route = (try resolveGraphPointExit(io, allocator, image, directories, rooms, row.pc, args)) orelse
                        return BlockerTrace.reject(spec.trace, "explicit_point_destination");
                    if (palace_debrief) {
                        if ((index != 5 and index != 6) or !std.mem.eql(u8, args, &.{ 0xFA, 11, 0, 0, 101, 130 }) or
                            !std.mem.eql(u8, route.target.destination, "vac_room_0") or route.target.spawn.x != 808 or route.target.spawn.y != 880 or
                            !std.mem.eql(u8, route.world_entry orelse return false, "world_z_point_0")) return false;
                        warp_count += 1;
                    }
                    if (scenery_scene == .shasarazade_arrival) {
                        if (interaction or index != 1 or !std.mem.eql(u8, args, &.{ 0xFA, 7, 1, 0, 0xFF, 0xFF }) or
                            !std.mem.eql(u8, route.target.destination, "vd7_room_0") or
                            !std.mem.eql(u8, route.world_entry orelse return false, "world_h_point_1")) return false;
                        try handoffs.append(allocator, route);
                        warp_count += 1;
                        continue;
                    }
                    if (!interaction and scenes[index] == .village_departure) {
                        if (route.world_entry != null or !std.mem.eql(u8, route.target.destination, "vi1_room_0")) return false;
                        try handoffs.append(allocator, route);
                        continue;
                    }
                    if (!interaction and scenes[index] == .soniere_escape) {
                        route.world_entry = null;
                        try handoffs.append(allocator, route);
                        continue;
                    }
                    if (!interaction and scenes[index] == .late_village_choice) {
                        if (!std.mem.eql(u8, args, &.{ 0xFA, 4, 1, 23, 24, 19 }) or
                            !std.mem.eql(u8, route.target.destination, "ve2_room_23")) return false;
                        try handoffs.append(allocator, route);
                        continue;
                    }
                    if (!interaction and scenes[index] == .dragon_grass) {
                        if (!std.mem.eql(u8, args, &.{ 0xFA, 5, 1, 10, 28, 6 })) return false;
                        try handoffs.append(allocator, route);
                        continue;
                    }
                    if (later_castle and kasumiCastleBriefing(data, start)) {
                        if (args[1] != 1 or (args[2] != 24 and args[2] != 16) or !std.mem.eql(u8, args[3..], &.{ 0, 254, 254 })) return false;
                        // The reference substitutes the dock's meeting cell.
                        route = (try resolveGraphPointExit(io, allocator, image, directories, rooms, row.pc, &.{ 0xFA, 1, args[2], 0, 16, 43 })) orelse return false;
                        route.point = args[2];
                        route.world_entry = null;
                    }
                    if (dragonCastleReturn(data[start..]) or scenes[index] == .qlon_release) {
                        if (!std.mem.eql(u8, args, &.{ 0xFA, 1, 24, 0, 16, 43 }) and
                            !std.mem.eql(u8, args, &.{ 0xFA, 1, 16, 0, 16, 43 })) return false;
                        try handoffs.append(allocator, route);
                        continue;
                    }
                    if (explicit_destination) |prior| {
                        if (!std.mem.eql(u8, prior, route.target.destination)) return BlockerTrace.reject(spec.trace, "divergent_explicit_points");
                    }
                    explicit_destination = route.target.destination;
                    try handoffs.append(allocator, route);
                    continue;
                }
                if (args[0] == 0xFD) {
                    const routes = (try resolveCastleTier(io, allocator, image, directories, rooms, main_body, row.pc, args)) orelse
                        return BlockerTrace.reject(spec.trace, "castle_tier_destination");
                    try handoffs.appendSlice(allocator, routes);
                    castle_return_sites += 1;
                    castle_return_targets += routes.len;
                    has_tier_departure = has_tier_departure or teo_duel or tierDeparturePrelude(data, graph);
                    continue;
                }
                if (later_castle and std.mem.eql(u8, args, &.{ 0xFC, 20, 0, 26, 15 }) and row.pc >= 6 and
                    std.mem.eql(u8, data[row.pc - 6 .. row.pc], &.{ 0x46, 0x24, 0x39, 9, 29, 1 }))
                {
                    const target = (try resolveMenuTarget(io, allocator, image, directories, rooms, spec.file, .{ .point = 20, .room = 0, .x = 26, .y = 15 })) orelse return false;
                    if (!std.mem.eql(u8, target.destination, spec.id)) return false;
                    try handoffs.append(allocator, .{ .pc = row.pc, .point = 20, .target = target });
                    continue;
                }
                if ((!interaction or kakuBoarding(data[start..])) and args.len == 4 and args[0] == 0xFB) {
                    const target = (try resolveGraphWorldTarget(io, allocator, image, entries, args)) orelse return false;
                    try handoffs.append(allocator, .{ .pc = row.pc, .point = null, .target = target });
                    has_world_exit = true;
                    continue;
                }
                if (args.len == 5 and args[0] == 0xFC and
                    (islandFlightExit(data, instruction) or (!interaction and graphCeremonyReturn(data, row.pc) and !std.mem.eql(u8, args, &.{ 0xFC, 0, 16, 20, 20 })) or (counter_room and interaction and graphCounterReturn(data, row.pc)) or
                        (has_dock_upgrade and !interaction and args[3] < 254 and args[4] < 254 and
                            std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}))))
                {
                    if (has_dock_upgrade and !interaction and std.mem.eql(u8, args, &.{ 0xFC, 26, 5, 0xFF, 0xFF })) {
                        // Python folds the staging-only room into its two
                        // verified tier exits; keep the staging file as proof.
                        const staging = crossAreaSource(directories, spec.file, 26) orelse return false;
                        const staged = try image.extract(io, allocator, staging.lba, staging.size);
                        defer allocator.free(staged);
                        if (staged.len <= 0x38A1D or !std.mem.eql(u8, staged[0x38870..0x3893F], staged[0x38948..0x38A17])) return false;
                        for ([_]usize{ 0x38A17, 0x3893F }, [_]u8{ 27, 20 }) |pc, point| {
                            if (!std.mem.startsWith(u8, staged[pc..], &.{ 3, 0xFC, point, 0, 20, 20, 0xFD })) return false;
                            const target = (try resolveMenuTarget(io, allocator, image, directories, rooms, staging.path, .{
                                .point = point,
                                .room = 0,
                                .x = 20,
                                .y = 20,
                            })) orelse return false;
                            try handoffs.append(allocator, .{ .pc = row.pc, .point = point, .target = target });
                        }
                        has_point_handoff = true;
                        continue;
                    }
                    var route: DirectWarp = .{ .point = args[1], .room = args[2], .x = args[3], .y = args[4] };
                    if (scenes[index] == .late_toran_departure and route.room == 1) {
                        const dest = crossAreaSource(directories, spec.file, args[1]) orelse return false;
                        if (!std.mem.endsWith(u8, dest.path, "/VB9.BIN")) return false;
                        const cinematic = try image.extract(io, allocator, dest.lba, dest.size);
                        defer allocator.free(cinematic);
                        const first = (try region.roomRecord(cinematic, 0)) orelse return false;
                        const alias = (try region.roomRecord(cinematic, 1)) orelse return false;
                        const a = first.entity_off orelse return false;
                        const b = alias.entity_off orelse return false;
                        const len = @as(usize, first.entity_count) * 24;
                        if (len == 0 or first.entity_count != alias.entity_count or len > cinematic.len - a or len > cinematic.len - b or
                            !std.mem.eql(u8, cinematic[a .. a + len], cinematic[b .. b + len])) return false;
                        route.room = 0;
                    }
                    const target = (try resolveMenuTarget(io, allocator, image, directories, rooms, spec.file, route)) orelse
                        return BlockerTrace.reject(spec.trace, "cross_area_destination");
                    try handoffs.append(allocator, .{ .pc = row.pc, .point = args[1], .target = target });
                    if (!islandFlightExit(data, instruction)) has_point_handoff = true;
                    continue;
                }
                if (args.len == 5 and args[0] == 0xFC and (std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) or
                    (fortress_search and callback_scenes.fortressProjection(scenes[index]) and std.mem.eql(u8, args, &.{ 0xFC, 0, 8, 2, 46 })) or
                    region.palaceFlightProjection(data, start, row.pc)) and
                    (!graphCouncil(graph) or (if (crossAreaSource(directories, spec.file, args[1])) |area| !std.mem.eql(u8, area.path, spec.file) else false)))
                {
                    const route: DirectWarp = .{ .point = args[1], .room = args[2], .x = args[3], .y = args[4] };
                    const target = (try resolveMenuTarget(io, allocator, image, directories, rooms, spec.file, route)) orelse
                        return BlockerTrace.reject(spec.trace, "cross_area_destination");
                    const hall_exit = hall_departure and hallLocalPoint(route, target.destination);
                    try handoffs.append(allocator, .{ .pc = row.pc, .point = if (hall_exit) null else args[1], .target = target });
                    continue;
                }
                const destination = if (args.len == 5 and args[0] == 0xFC and graphCouncil(graph)) blk: {
                    const area = crossAreaSource(directories, spec.file, args[1]) orelse return false;
                    if (!std.mem.eql(u8, area.path, spec.file)) return false;
                    break :blk args[2];
                } else if (args.len == 3 and args[0] < 0x80) args[0] else return BlockerTrace.reject(spec.trace, "unqualified_warp_form");
                if (destination == spec.number and !(milich_town and index == 0) and !(index == 22 and rocklandScript(data, spec.id, index, start)) and region.saradyTeaContinuation(data, start, row.pc) == null and scenes[index] != .siege_choice and scenes[index] != .fortress_recruit and scenes[index] != .lorimar_recruit and scenes[index] != .kirov_arrival and !terminalSelfAlign(data, instruction, interaction) and
                    !harborCounterAlign(data, instruction) and
                    !(spec.number == 6 and councilRoomSixReset(data, instruction)) and
                    !constructorReload(data, entity.stream_offsets[0], graph, instruction) and
                    !(later_castle and councilSentinelAlignment(data, instruction)) and
                    !(has_manor_inn and manorInnReset(data, row.pc) and terminalSelfAlign(data, instruction, false))) return BlockerTrace.reject(spec.trace, "same_room_destination");
                if (!present[destination]) return BlockerTrace.reject(spec.trace, "destination_not_in_census");
                if (gallery and !interaction and galleryExitPrefix(data[start..])) gallery_exits += 1;
            }
        }
        if (graphHasInn(graph)) {
            for (graph.instructions) |instruction| {
                if (instruction.row.op == 0x2F and instruction.successors.len == 3) {
                    has_inn = true;
                    break;
                }
            }
        }
        programs[program_count] = @intCast(index);
        program_count += 1;
    }
    if (spec.trace) |trace| trace.locate("qualify_composition", null, null, null);
    if (kobold_village) {
        if (warp_count != 4 or !has_world_exit or !has_choice or has_chests or has_inherited_reply or
            !std.mem.eql(u8, programs[0..program_count], &.{ 1, 5, 7, 9, 10, 15, 17, 33, 34, 35 }) or
            !has_scene_init or scene_inits[6].len != 1 or scene_inits[8].len != 4 or !staged_actors[7] or handoffs.items.len != 1 or
            !std.mem.eql(u8, handoffs.items[0].target.destination, "world_c"))
            return BlockerTrace.reject(spec.trace, "kobold_village_composition");
        spec.setGraph(.motion, warps[0..entities.len], owners[0..entities.len]);
        spec.qualified_entities = programs[0..program_count];
        spec.scene_initializers = scene_inits;
        spec.staged_actors = staged_actors;
        spec.graph.handoffs = handoffs.items;
        return true;
    }
    if (scenery_scene == .kwanda_resolution and (!has_choice or has_inherited_reply or has_chests or !has_scene_init or
        warp_count != 1 or warps[0] == null or warps[0].?.room != 16 or scene_inits[1].len != 2 or
        scene_inits[5].len != 2 or scene_inits[10].len != 2 or
        !std.mem.eql(u8, programs[0..program_count], &.{ 2, 4, 6, 7, 9 })))
        return BlockerTrace.reject(spec.trace, "kwanda_resolution_composition");
    if (teo_duel and (!has_choice or warp_count != 0 or has_scene_init or
        castle_return_sites != @as(usize, if (spec.number == 0) 2 else 1) or handoffs.items.len != castle_return_targets or
        !std.mem.eql(u8, programs[0..program_count], if (spec.number == 0) &.{ 1, 3, 5 } else &.{ 1, 3 })))
        return BlockerTrace.reject(spec.trace, "teo_duel_composition");
    const chest_services = has_chests and has_fade_join and has_inn and has_shop and !has_inherited_reply;
    const chest_gate = has_chests and scenery_gate != null and has_inherited_reply and has_ordinary;
    const currency_chest = has_chests and has_currency and has_save_point and !has_inherited_reply and !has_ordinary;
    const money_chest = has_chests and has_money_chest and has_chest_recruit and !has_inherited_reply;
    const story_relocation = relocation != null and has_story_callback and has_relocation_body and reset_masks != null and !has_inherited_reply;
    const party_departure = has_party_departure and has_story_clear_exit and has_choice and has_join and has_inn and has_inherited_reply;
    const recovery_chest = has_recovery and has_chests and has_temporary and has_ordinary and !has_inherited_reply;
    const recovery = recovery_chest or (has_recovery and has_recovery_join and has_inherited_reply and has_ordinary and !has_chests);
    const terminal_travel = has_cross_exit or has_terminal_world or has_point_exit;
    if (keyaki and (has_chests or !has_scene_init or !closed_inn or !has_inn or has_inherited_reply or graph_scenery or terminal_travel or
        warp_count != 2 or scene_inits[4].len != 4 or
        !std.mem.eql(u8, programs[0..program_count], &.{ 1, 2, 5, 6, 8, 9, 10, 11, 12, 15, 24, 26, 27, 28 })))
        return BlockerTrace.reject(spec.trace, "keyaki_inn_composition");
    if (rikon and (has_chests or !has_scene_init or !has_inherited_reply or !has_world_exit or terminal_travel or graph_scenery or
        warp_count != 3 or handoffs.items.len != 3 or scene_inits[15].len != 6 or owners[14] != 13 or
        !std.mem.eql(u8, programs[0..program_count], &.{ 0, 1, 2, 5, 7, 11, 12, 13, 14, 16, 17, 18 })))
        return BlockerTrace.reject(spec.trace, "rikon_harbor_composition");
    var room_masks: u8 = 0;
    for (entities) |entity| {
        if (castleRoomMaskSetter(data, entity)) room_masks |= data[entity.stream_offsets[2].? + 2];
    }
    const local_chests = has_chests and has_local_chest_companion and !has_ordinary and simple_initializers and !has_inherited_reply and
        !graph_scenery and !has_scene_init and !terminal_travel and warp_count != 0 and local_chest_programs == program_count and program_count + warp_count <= 64;
    const simple_forms = local_chests or (!has_ordinary and simple_initializers and !has_inherited_reply and
        simple_interactions == program_count and (has_simple_dialogue or simple_service or graph_scenery or has_scene_init or terminal_travel or
        (has_castle_clut_init and program_count == 0 and warp_count != 0) or (room_masks == 3 and has_chests)) and (program_count + warp_count <= 64 or graph_scenery));
    if (has_recovery and !recovery) return BlockerTrace.reject(spec.trace, "recovery_composition");
    if (has_party_departure and !party_departure) return BlockerTrace.reject(spec.trace, "party_departure_composition");
    if (relocation != null and !story_relocation) return BlockerTrace.reject(spec.trace, "scenery_relocation_composition");
    if (has_money_chest and !money_chest and !simple_forms) return BlockerTrace.reject(spec.trace, "money_chest_composition");
    const guarded_chest_battle = witness: {
        if (!has_chests or local_chest_programs != 1 or program_count != 2 or has_inherited_reply or
            terminal_travel or has_scene_init or graph_scenery or scenery_scene != null) break :witness false;
        const expected_exits = terminalChestBattleSource(data, entities, ordinary_witness orelse break :witness false) orelse break :witness false;
        break :witness warp_count == expected_exits;
    };
    const placed_fade_recruit = !has_ordinary and has_inherited_reply and !terminal_travel and !has_scene_init and !graph_scenery and
        placedFadeRecruitRoom(data, entities, owners, program_count, warp_count, has_chests);
    const staged_chest: ?StagedChest = stage: {
        const family = staged_chest_source orelse break :stage null;
        if (!has_chests or !has_ordinary or has_scene_init or graph_scenery or terminal_travel) break :stage null;
        break :stage switch (family) {
            .golem => if (!has_inherited_reply and program_count == 3 and local_chest_programs == 1 and warp_count == 3 and
                try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x8F) == 0x0523) family else null,
            .reserve => if (!has_inherited_reply and program_count == 3 and local_chest_programs == 1 and warp_count == 1 and
                reviewedWarpRequest(main_body, 7) and reviewedWarpRequest(main_body, 0x34)) family else null,
            .neclord => if (!has_inherited_reply and program_count == 5 and local_chest_programs == 2 and warp_count == 2) family else null,
            .fire_spear => if (has_inherited_reply and program_count == 7 and local_chest_programs == 1 and warp_count == 1 and
                owners[1] == 0 and owners[3] == 2 and owners[5] == 4 and
                try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x96) == 0x052A) family else null,
            .juppo => if (!has_inherited_reply and program_count == 6 and local_chest_programs == 4 and warp_count == 3 and
                reviewedWarpRequest(main_body, 7) and reviewedWarpRequest(main_body, 0x54)) family else null,
        };
    };
    if (has_chests and !(staged_chest != null or placed_fade_recruit or guarded_chest_battle or scenery_scene != null or entrance == .entrance_party or fortress_search or soniere_escape or siege or callback_scene_room == .castle_staging or callback_scene_room == .castle_battle or callback_scene_room == .late_village_arrival or callback_scene_room == .castle_rescue_battle or hall_departure or ruined_dock or chest_services or chest_gate or currency_chest or money_chest or recovery_chest or simple_forms or checkpoint_departure or flagged_scene == .chest_with_battle or flagged_scene == .moravia_chest)) {
        if (spec.trace) |trace| trace.related_entity = chest_witness;
        return BlockerTrace.reject(spec.trace, "chest_composition");
    }
    if (scenery_gate != null and !chest_gate) return BlockerTrace.reject(spec.trace, "scenery_gate_composition");
    const gate_reset = reset_gate != null and has_retained_exit and has_story_init and has_fade_reserve and has_inherited_reply;
    if (reset_gate != null and !gate_reset) return BlockerTrace.reject(spec.trace, "gate_reset_composition");
    const count_reward = has_count_reward and !has_inherited_reply and !has_chests and !has_ordinary;
    const count_join = has_count_join and (has_inherited_reply and has_choice or count_reward);
    if (has_count_join and !count_join) return BlockerTrace.reject(spec.trace, "count_join_composition");
    const town_recruit_scene = has_rehearsal and has_motion and has_recovery_join and has_inherited_reply;
    if (has_rehearsal and !town_recruit_scene) return BlockerTrace.reject(spec.trace, "town_recruit_composition");
    const audience = has_audience and has_world_exit and has_motion and has_inherited_reply and has_choice;
    const performance = has_performance and has_ordinary and init_presentation and has_motion and has_inherited_reply and has_choice;
    const party_reunion = has_reunion and has_ordinary and init_presentation and has_motion and warp_count != 0;
    const alternate_dice_room = entities.len == 2 and alternate_dice_routes == 2;
    const track_battle_directory = if (staged_chest == .golem or staged_chest == .neclord or guarded_chest_battle or (callback_scene_room == .capital_patrol_warning and terminal_track_battles == 5 and program_count == 6 and warp_count == 2) or
        (terminal_track_battles == 2 and terminal_track_battles == program_count and !terminal_travel and !has_scene_init and !graph_scenery and warp_count == @as(usize, if (entities.len == 3) 1 else 2)))
        (try singleBattleDirectory(data, section, 0)) orelse return BlockerTrace.reject(spec.trace, "terminal_track_battle_directory")
    else
        null;
    const crystal_gifts = if (!has_ordinary and has_inherited_reply and program_count == 3 and warp_count == 1 and !terminal_travel)
        crystalGiftRoom(data, entities)
    else
        null;
    if (crystal_gifts == .separate_flag and try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x74) != 0x0507) return false;
    const linear_spatial_reply: ?LinearSpatialReply = reply: {
        if (warp_count != 1 or terminal_travel or has_inherited_reply or has_scene_init or graph_scenery) break :reply null;
        const kind = linearSpatialReplyRoom(data, entities, ordinary_witness orelse break :reply null) orelse break :reply null;
        break :reply switch (kind) {
            .pressed => if (program_count == 1) kind else null,
            .resident_track => if (program_count == 2 and simple_interactions == 1 and has_shop) kind else null,
        };
    };
    const forest_entry = greatForestEntry(data, main_body, entities, spec.id);
    const seek_back_exit = match: {
        if (entities.len != 6 or warp_count != 2 or program_count != 3 or handoffs.items.len != 3 or
            !has_world_exit or !has_scene_init or !std.mem.endsWith(u8, spec.file, "/VF1.BIN")) break :match false;
        if (!std.mem.startsWith(u8, sourceTail(data, entities[5].stream_offsets[1]), &.{ 7, 0xE6, 2, 6 }) or
            !std.mem.startsWith(u8, sourceTail(data, entities[5].stream_offsets[2]), &.{ 0x30, 0x42, 0x11, 0x31, 0xFD })) break :match false;
        for (entities[2..5]) |entity| {
            if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 3, 0xFB, 5, 83, 45, 0xFD })) break :match false;
        }
        break :match true;
    };
    const dock_transfer = (callback_scene_room == .dock_transfer or callback_scene_room == .dock_transfer_mode) and
        has_scene_init and scene_inits[0].len == 2 and scene_inits[0][0] == .hero and scene_inits[0][1] == .camera and
        for (handoffs.items) |route| {
            if (route.point == 24 and std.mem.eql(u8, route.target.destination, "vb5bg_room_0") and route.target.spawn.x == 704 and route.target.spawn.y == 448) break true;
        } else false;
    const ceremony_dock = ceremony: {
        if (!std.mem.eql(u8, spec.id, "vb5c4_room_8") or entities.len != 28 or !has_scene_init or
            !has_point_handoff or data.len < 0x3E3B8 or !gateInitializer(entities[1]) or scene_inits[1].len == 0) break :ceremony false;
        const arrivals = [_]usize{ 0x3E344, 0x3E3B1 };
        for ([_]usize{ 7, 8 }, arrivals) |index, pc| {
            const entity = entities[index];
            const guard = sourceTail(data, entity.stream_offsets[1]);
            if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or
                !std.mem.startsWith(u8, guard, if (index == 7) &.{ 7, 32, 16, 8, 32, 32, 0x16, 107, 6 } else &.{ 7, 32, 16, 8, 32, 32, 6 }) or
                !graphCeremonyReturn(data, pc) or !std.mem.startsWith(u8, data[pc..], &.{ 3, 0xFC, 23, 3, 255, 255, 0xFD })) break :ceremony false;
            for (handoffs.items) |handoff| {
                if (handoff.pc == pc and handoff.point == 23 and std.mem.eql(u8, handoff.target.destination, "vb5cc_room_3") and
                    handoff.target.spawn.x == 352 and handoff.target.spawn.y == 368) break;
            } else break :ceremony false;
        }
        break :ceremony true;
    };
    const recruit_conversation = if (!has_ordinary and !has_chests and !has_inherited_reply and !terminal_travel and !has_scene_init and !graph_scenery and warp_count == 1 and program_count + 1 == entities.len)
        recruitConversation(data, entities)
    else
        null;
    if (recruit_conversation == .return_to_town and
        (try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x53) != 0x042C or
            try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x41) != 0x041A)) return false;
    const ordinary_cast_scene: ?OrdinaryCastScene = cast: {
        if (has_chests or has_scene_init or graph_scenery) break :cast null;
        const family = ordinaryCastScene(data, entities, ordinary_witness orelse break :cast null) orelse break :cast null;
        if (terminal_travel and family != .sarady_arrival) break :cast null;
        break :cast switch (family) {
            .forest => if (!has_inherited_reply and program_count == 1 and warp_count == 2 and
                try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x9D) == 0x0536) family else null,
            .party_visit => if (has_inherited_reply and program_count == 5 and warp_count == 1 and
                owners[2] == 1 and owners[3] == 1 and owners[5] == 4 and simple_interactions == 4) family else null,
            .kouan_storehouse => if (!has_inherited_reply and program_count == 5 and warp_count == 3 and
                std.mem.eql(u8, programs[0..5], &.{ 3, 4, 5, 6, 7 }) and
                ordinaryCastScene(data, entities, 4) == family and ordinaryCastScene(data, entities, 5) == family and
                std.mem.startsWith(u8, sourceTail(data, entities[6].stream_offsets[2]), &.{ 0x29, 14, 128, 0xFD }) and
                std.mem.startsWith(u8, sourceTail(data, entities[7].stream_offsets[2]), &.{ 0x29, 14, 64, 0xFD })) family else null,
            .sarady_arrival => if (!has_inherited_reply and has_terminal_world and !has_cross_exit and !has_point_exit and
                program_count == 3 and warp_count == 4 and world_exits[0] != null and world_exits[0].?.retained == null and
                std.mem.eql(u8, programs[0..3], &.{ 4, 5, 6 })) family else null,
            .kwaba_gate => if (!has_inherited_reply and program_count == 7 and warp_count == 2 and
                std.mem.eql(u8, programs[0..7], &.{ 2, 3, 4, 5, 6, 9, 10 }) and
                ordinaryCastScene(data, entities, 3) == family and ordinaryCastScene(data, entities, 4) == family) family else null,
        };
    };
    const guarded_choices = if (has_ordinary and has_inherited_reply and has_choice and warp_count == 1 and
        !terminal_travel and !has_scene_init and !graph_scenery and !has_chests and program_count == 9)
        guardedChoices(data, entities, owners)
    else
        null;
    const guarded_challenge = if (guarded_choices == .challenge)
        (try singleBattleDirectory(data, section, 0)) orelse return BlockerTrace.reject(spec.trace, "challenge_battle_directory")
    else
        null;
    if (guarded_choices == .inn_trade and
        (try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 6) != 0x0014 or
            try catalog_reader.vword(main_body, items.main_base, 0x8016F258 + 4 * 15) != 0x80163F44 or
            try catalog_reader.vword(main_body, items.main_base, 0x80163F44) != 157380 or
            try catalog_reader.vword(main_body, items.main_base, 0x80163F48) != 81068)) return false;
    const kirinji_reward = !has_ordinary and !has_chests and !has_inherited_reply and !has_scene_init and
        graph_scenery and !terminal_travel and program_count == 1 and programs[0] == 1 and warp_count == 1 and
        warps[0] != null and warps[0].?.room == 29 and
        kirinjiRewardRoom(data, entities, static_scenery) and
        try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x96) == 0x052A;
    const motion = staged_chest != null or guarded_choices != null or kirinji_reward or ordinary_cast_scene != null or recruit_conversation != null or ceremony_dock or placed_fade_recruit or seek_back_exit or forest_entry or linear_spatial_reply != null or entrance != null or crystal_gifts != null or seifu_room or track_battle_directory != null or callback_scene_room != null or hall_departure or alternate_dice_room or kaku_boarding or gregminster_return or dragon_return or toran_departure or seek_landing or scripted_return or ending_battle or palace_return or kalekka_gate or island_scene or flagged_scene != null or capital_departure or checkpoint_departure or has_castle_muster or has_tier_departure or has_hideout_raid or hydra_return != null or has_night_inn or has_manor_recruit or has_dock_upgrade or party_reunion or performance or audience or town_recruit_scene or count_reward or (has_choice and (has_motion and ((has_inherited_reply and (has_ordinary or has_inn and has_reserve or has_inventory)) or (has_join and has_inn) or has_temporary) or has_departure or chest_services or chest_gate or currency_chest or money_chest or story_relocation or has_fade_placement or gate_reset or count_join));
    const council_transfer = council: {
        if (callback_scene_room != .castle_council_transfer) break :council false;
        const shape: struct { init: usize, pc: usize, point: u8, destination: []const u8 } =
            if (std.mem.eql(u8, spec.id, "vb5b3_room_2") and entities.len == 8)
                .{ .init = 4, .pc = 0x2FC09, .point = 24, .destination = "vb5bg_room_2" }
            else if (std.mem.eql(u8, spec.id, "vb5c3_room_2") and entities.len == 6)
                .{ .init = 2, .pc = 0x318A9, .point = 16, .destination = "vb5cg_room_2" }
            else
                break :council false;
        if (scene_inits[shape.init].len != 6) break :council false;
        for (handoffs.items) |route| {
            if (route.pc == shape.pc and route.point == shape.point and std.mem.eql(u8, route.target.destination, shape.destination) and
                route.target.spawn.x == 368 and route.target.spawn.y == 400) break :council true;
        }
        break :council false;
    };
    const late_toran_departure = toran: {
        if (callback_scene_room != .late_toran_departure or warp_count != 1 or program_count != 4 or handoffs.items.len != 1) break :toran false;
        const late = std.mem.eql(u8, spec.id, "vb5cg_room_3");
        if (!late and !std.mem.eql(u8, spec.id, "vb5bg_room_3")) break :toran false;
        const init: usize = if (late) 9 else 8;
        if (entities.len != init + 2 or !lateToranSourceOnlyInitializer(data, entities[init - 1]) or
            !lateToranSourceOnlyInitializer(data, entities[init]) or (late and !lateToranSourceOnlyInitializer(data, entities[4]))) break :toran false;
        const route = handoffs.items[0];
        break :toran route.point == 43 and std.mem.eql(u8, route.target.destination, "vb9_room_0") and
            route.target.spawn.x == 160 and route.target.spawn.y == 160;
    };
    if ((has_deferred_init or (has_point_handoff and !dock_transfer and !ceremony_dock and !council_transfer and !late_toran_departure and !toran_muster) or counter_room or has_hub_services) and !has_departure and !has_dock_upgrade) return BlockerTrace.reject(spec.trace, "departure_required");
    if (callback_scene_room == .late_toran_departure and !late_toran_departure) return BlockerTrace.reject(spec.trace, "late_toran_composition");
    if (forest_map_room) {
        if (!has_terminal_world or !has_save_point or has_cross_exit or has_point_exit or has_scene_init or
            warp_count != 4 or !std.mem.eql(u8, programs[0..program_count], &.{ 5, 6, 7 }))
            return BlockerTrace.reject(spec.trace, "forest_map_composition");
        for (world_exits[0..4]) |maybe_exit| {
            const exit = maybe_exit orelse return false;
            if (exit.retained != null or exit.flag_count != 0) return false;
        }
    }
    if (has_world_exit and !forest_map_room and !rikon and !seek_back_exit and !forest_entry and !lorimar and !qlon and !scouting and !hermitage and !kaku_boarding and !castle_dock and !harbor_scene and !kalekka_gate and !has_temporary and !audience and !has_dock_upgrade and !capital_departure and !checkpoint_departure and scenery_scene != .teien_gate) return BlockerTrace.reject(spec.trace, "world_exit_without_temporary_cast");
    const castle_gate_composition = castle_gate_reset and warp_count == 2 and program_count == 6 and simple_interactions == 5 and
        ordinary_witness == 7 and !has_inherited_reply;
    if (castle_gate_reset and !castle_gate_composition) return BlockerTrace.reject(spec.trace, "castle_gate_reset_composition");
    if (gregminster_inn and (!has_inn or warp_count != 2 or has_scene_init or
        owners[8] != 7 or owners[10] != 9 or owners[13] != 12 or
        !std.mem.eql(u8, programs[0..program_count], &.{ 2, 3, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 })))
        return BlockerTrace.reject(spec.trace, "gregminster_inn_composition");
    if (has_ordinary and !keyaki and !motion and !gregminster_inn and !forest_map_room and !rikon and !castle_gate_composition and scenery_scene == null) {
        if (spec.trace) |trace| trace.related_entity = ordinary_witness;
        return BlockerTrace.reject(spec.trace, "ordinary_without_qualified_motion");
    }
    if ((closed_inn or staged_warp) and !keyaki and !(closed_inn and staged_warp and has_inn and !has_inherited_reply and !customization and !teleport and !graph_scenery)) return BlockerTrace.reject(spec.trace, "staged_inn_composition");
    if ((has_reserve_growth or has_explicit_point or has_exit_initializer) and
        !(has_reserve_growth and has_explicit_point and has_exit_initializer and has_inherited_reply and motion)) return BlockerTrace.reject(spec.trace, "reserve_growth_composition");
    const manor_departure = callback_scene_room == .manor_escort and program_count == 1 and entities.len == 5 and programs[0] == 2;
    if (mina_dance and (!has_ordinary or !has_inherited_reply or !has_choice or !has_inn or has_scene_init or has_chests or
        owners[3] != 2 or warp_count != 2 or program_count != 11 or
        !std.mem.eql(u8, programs[0..program_count], &.{ 0, 2, 3, 6, 7, 9, 10, 12, 13, 20, 23 })))
        return BlockerTrace.reject(spec.trace, "mina_dance_composition");
    if (kimberly_letter and (!has_inherited_reply or has_ordinary or has_chests or has_scene_init or
        warp_count != 1 or warps[5] == null or warps[5].?.room != 0 or warps[5].?.delay_ticks != 5 or
        program_count != 3 or owners[1] != 0 or owners[2] != 0 or !std.mem.eql(u8, programs[0..program_count], &.{ 0, 1, 2 })))
        return BlockerTrace.reject(spec.trace, "kimberly_letter_composition");
    if (kouan_rescue and (!has_scene_init or scene_inits[4].len != 15 or scene_inits[10].len != 6 or
        has_inherited_reply or has_chests or warp_count != 3 or program_count != 3 or
        !std.mem.eql(u8, programs[0..program_count], &.{ 5, 13, 14 }))) return BlockerTrace.reject(spec.trace, "kouan_rescue_composition");
    if (warriors_house and (!has_ordinary or has_chests or has_inherited_reply or has_scene_init or
        program_count != 11 or warp_count != 1 or warps[15] == null or warps[15].?.room != 0 or
        !std.mem.eql(u8, programs[0..program_count], &.{ 0, 1, 2, 3, 4, 5, 7, 9, 10, 11, 13 })))
        return BlockerTrace.reject(spec.trace, "warriors_house_composition");
    if (final_court and (!has_ordinary or has_chests or has_inherited_reply or has_scene_init or program_count != 4 or
        !std.mem.eql(u8, programs[0..program_count], &.{ 1, 2, 3, 4 }))) return BlockerTrace.reject(spec.trace, "final_court_composition");
    if (palace_debrief and (!has_scene_init or !init_presentation or scene_inits[0].len != 5 or scene_inits[3].len != 17 or
        !has_choice or has_inherited_reply or warp_count != 2 or handoffs.items.len != 2 or
        !std.mem.eql(u8, programs[0..program_count], &.{ 1, 2, 4, 5, 6 })))
        return BlockerTrace.reject(spec.trace, "palace_debrief_composition");
    const palace_war = callback_scene_room == .palace_war and has_scene_init and program_count == 4 and handoffs.items.len == 1 and
        std.mem.eql(u8, handoffs.items[0].target.destination, "vaad_room_1");
    if (warp_count == 0 and !palace_war and !final_court and !manor_departure and !(lorimar and has_world_exit) and !(warriors and handoffs.items.len != 0 and has_retained_exit) and
        !(gallery and gallery_exits == 6 and program_count == gallery_exits + 1) and !dock_transfer and !scouting and !tigerwolf and !alternate_dice_room and !toran_departure and !scripted_return and !ending_battle and !island_scene and !has_departure and !has_explicit_point and !story_relocation and !party_departure and !audience and !has_tier_departure and !capital_departure and !checkpoint_departure) return BlockerTrace.reject(spec.trace, "no_qualified_exit");
    const legacy_scene = rikon or scenery_scene != null or (has_inn and has_inherited_reply) or customization or (teleport and graph_scenery) or motion or gregminster_inn or forest_map_room or castle_gate_composition or closed_inn;
    if (milich_town and (!has_choice or !has_currency or !has_inherited_reply or camera_pushes != 16 or warp_count != 8 or program_count != 31))
        return BlockerTrace.reject(spec.trace, "milich_camera_composition");
    const camera_scene = milich_town or (!has_ordinary and camera_pushes != 0 and camera_pushes == program_count and simple_initializers and !graph_scenery);
    if (camera_pushes != 0 and !camera_scene and !scouting) return BlockerTrace.reject(spec.trace, "camera_push_composition");
    const simple_scene = !legacy_scene and (simple_forms or (!has_ordinary and !has_chests and !has_money_chest and simple_initializers and
        has_inherited_reply and simple_interactions == program_count and simple_interactions != 0));
    if (!legacy_scene and !simple_scene and !camera_scene) return BlockerTrace.reject(spec.trace, "no_qualified_scene_family");
    if (toran_muster) {
        const late = std.mem.eql(u8, spec.id, "vb5cg_room_2");
        if (!teleport or !graph_scenery or warp_count != 1 or warps[0] == null or warps[0].?.room != 1 or
            owners[8] != 7 or owners[9] != 7 or scene_inits[25].len != 2 or handoffs.items.len != 2 or
            !std.mem.eql(u8, programs[0..program_count], &.{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 18, 20, 22, 26 }))
            return BlockerTrace.reject(spec.trace, "toran_muster_composition");
        const first = handoffs.items[0];
        const second = handoffs.items[1];
        if (first.point != @as(u8, if (late) 20 else 28) or first.target.spawn.x != 232 or first.target.spawn.y != 72 or
            !std.mem.eql(u8, first.target.destination, if (late) "vb5c4_room_0" else "vb5b4_room_0") or
            second.point != @as(u8, if (late) 19 else 26) or second.target.spawn.x != @as(i64, if (late) 576 else 592) or
            second.target.spawn.y != @as(i64, if (late) 480 else 384) or
            !std.mem.eql(u8, second.target.destination, if (late) "vb5c3_room_0" else "vb5b2_room_0"))
            return BlockerTrace.reject(spec.trace, "toran_muster_handoffs");
    }
    if (has_inherited_reply and (customization or teleport) and !toran_muster) return BlockerTrace.reject(spec.trace, "inherited_reply_composition");
    if (founding_council) {
        const expected = [_]u8{ 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 19, 20, 23, 24, 25, 26, 27, 28, 29, 31, 32, 39, 46, 47, 48, 49, 50 };
        if (!std.mem.eql(u8, programs[0..program_count], &expected) or warps[0] == null or warps[1] == null or scene_inits[40].len != 20 or
            scene_inits[41].len != 2 or scene_inits[42].len != 1 or !graph_scenery)
            return BlockerTrace.reject(spec.trace, "founding_council_stage_inventory");
        spec.founding_overnight = toran_media;
    }
    if (graph_scenery and callback_scene_room == null and scenery_scene != .kwanda_resolution and !kaku_boarding and !harbor_scene and !kalekka_gate and !customization and !teleport and !has_departure and !story_relocation and !simple_scene and !has_dock_upgrade and !capital_departure and !kirinji_reward) return BlockerTrace.reject(spec.trace, "scenery_composition");
    const graph_mode: RoomGraph.Mode = if (keyaki or rikon or motion or gregminster_inn or forest_map_room or castle_gate_composition or scenery_scene != null) .motion else .dialogue;
    spec.setGraph(graph_mode, warps[0..entities.len], owners[0..entities.len]);
    spec.qualified_entities = programs[0..program_count];
    if (has_cross_exit) spec.companion_cross = cross_exits;
    if (has_terminal_world) spec.world_exits = world_exits;
    if (has_point_exit) spec.point_exits = point_exits;
    if (has_scene_init) {
        spec.scene_initializers = scene_inits;
        spec.staged_actors = staged_actors;
    }
    spec.graph.features = .init(.{
        .milich_town = milich_town,
        .scenery = graph_scenery,
        .customization = customization,
        .teleport = teleport,
        .closed_inn = closed_inn,
        .keyaki = keyaki,
        .departure = has_departure,
        .counter = counter_room,
        .temporary = has_temporary,
        .reserve_growth = has_reserve_growth,
        .chests = has_chests,
        .rikon = rikon,
        .currency_chest = currency_chest,
        .money_chest = money_chest or (simple_scene and has_money_chest),
        .party_departure = party_departure,
        .recovery = recovery,
        .fade_placement = has_fade_placement,
        .town_recruit_scene = town_recruit_scene,
        .audience = audience,
        .town_performance = performance,
        .party_reunion = party_reunion,
        .harbor_briefing = has_harbor_briefing,
        .dock_upgrade = has_dock_upgrade,
        .manor_recruit = has_manor_recruit,
        .palace_library = has_palace_library,
        .mansion_reunion = has_mansion_reunion,
        .night_inn = has_night_inn,
        .manor_inn = has_manor_inn,
        .kirinji_reward = kirinji_reward,
        .kouan_rescue = kouan_rescue,
        .mina_dance = mina_dance,
        .hideout_raid = has_hideout_raid,
        .castle_muster = has_castle_muster,
        .capital_departure = capital_departure,
        .later_castle = later_castle,
        .founding_council = founding_council,
        .checkpoint_departure = checkpoint_departure,
        .warriors_house = warriors_house,
        .toran_departure = toran_departure,
        .dragon_return = dragon_return,
        .valeria_return = for (entities) |entity| {
            if (valeriaReturn(sourceTail(data, entity.stream_offsets[2]))) break true;
        } else false,
        .placed_fade_recruit = placed_fade_recruit,
        .seifu = seifu_room,
        .gate_reset = gate_reset,
        .count_join = count_join,
        .count_reward = count_reward,
    });
    spec.camera_composition = camera_scene;
    if (simple_scene) spec.simple_composition = if (simple_service) .service else .dialogue;
    spec.graph.scenery_scene = scenery_scene;
    spec.graph.crystal_gifts = crystal_gifts;
    spec.graph.staged_chest = staged_chest;
    spec.graph.relocation = if (story_relocation) relocation else null;
    spec.graph.hydra_return = hydra_return;
    if (founding_council) for (entries) |entry| {
        if (!std.mem.endsWith(u8, entry.path, "/VB5B3.BIN")) continue;
        const witness = try image.extract(io, allocator, entry.lba, entry.size);
        defer allocator.free(witness);
        if (!prisonGrantSource(witness, false)) return false;
        spec.founding_prison_grants = true;
        break;
    };
    spec.graph.flagged_scene = flagged_scene;
    spec.room_scene = callback_scene_room;
    spec.graph.battle_directory = battle_directory;
    spec.graph.track_battle_directory = track_battle_directory;
    spec.graph.linear_spatial_reply = linear_spatial_reply;
    spec.graph.recruit_conversation = recruit_conversation;
    spec.graph.ordinary_cast_scene = ordinary_cast_scene;
    spec.graph.guarded_choices = guarded_choices;
    spec.graph.guarded_challenge = guarded_challenge;
    spec.graph.gate = scenery_gate;
    spec.graph.handoffs = handoffs.items;
    return true;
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

pub const Packet = @import("field_events").BattleRooms.Packet;
pub const LegacyOutput = struct { packet: Packet, json: []const u8 };

/// Graph candidates own their decoded inputs and lowered output until the packet
/// is written. Rejected candidates release their allocations before fallback.
pub const RoomStorage = struct {
    gpa: std.mem.Allocator,
    head: ?*Entry = null,

    const Entry = struct { arena: std.heap.ArenaAllocator, previous: ?*Entry };

    fn begin(self: *RoomStorage) !std.mem.Allocator {
        const entry = try self.gpa.create(Entry);
        entry.* = .{ .arena = .init(self.gpa), .previous = self.head };
        self.head = entry;
        return entry.arena.allocator();
    }

    fn discardLast(self: *RoomStorage) void {
        const entry = self.head.?;
        self.head = entry.previous;
        entry.arena.deinit();
        self.gpa.destroy(entry);
    }

    pub fn deinit(self: *RoomStorage) void {
        while (self.head != null) self.discardLast();
    }
};

const CompiledRooms = struct {
    typed: std.ArrayList(FieldRoom) = .empty,
    legacy: ?std.json.Array,

    fn appendGraphCandidate(self: *CompiledRooms, allocator: std.mem.Allocator, candidate: std.mem.Allocator, attempt: anyerror!LoweredRoom, required: bool, trace: *BlockerTrace) !bool {
        const lowered = attempt catch |err| {
            try trace.candidateFailed(err, required);
            return false;
        };
        try self.append(allocator, try lowered.finish(candidate, self.legacy != null));
        return true;
    }

    fn append(self: *CompiledRooms, allocator: std.mem.Allocator, result: CompiledRoom) !void {
        try self.typed.append(allocator, result.room);
        if (self.legacy) |*legacy| try legacy.append(result.legacy.?);
    }
};

pub fn compile(io: std.Io, allocator: std.mem.Allocator, room_storage: *RoomStorage, image: anytype, catalog: []const catalog_reader.CatalogEntry, art: field_art.Index, ledger_bytes: []const u8, wheel: ?WheelMedia, toran_media: bool, report_blockers: bool) !Packet {
    var rooms = try compileRooms(io, allocator, room_storage, image, catalog, art, ledger_bytes, wheel, toran_media, report_blockers, false);
    return .{ .schema = runtime_events.BattleRooms.current_schema, .rooms = try rooms.typed.toOwnedSlice(allocator) };
}

pub fn compileLegacy(io: std.Io, allocator: std.mem.Allocator, room_storage: *RoomStorage, image: anytype, catalog: []const catalog_reader.CatalogEntry, art: field_art.Index, ledger_bytes: []const u8, wheel: ?WheelMedia, report_blockers: bool) !LegacyOutput {
    var rooms = try compileRooms(io, allocator, room_storage, image, catalog, art, ledger_bytes, wheel, false, report_blockers, true);
    var root: std.json.ObjectMap = .{};
    try root.put(allocator, "schema", .{ .string = runtime_events.BattleRooms.current_schema });
    try root.put(allocator, "rooms", .{ .array = rooms.legacy.? });
    return .{
        .packet = .{ .schema = runtime_events.BattleRooms.current_schema, .rooms = try rooms.typed.toOwnedSlice(allocator) },
        .json = try identity.emitCompact(allocator, .{ .object = root }),
    };
}

fn compileRooms(io: std.Io, allocator: std.mem.Allocator, room_storage: *RoomStorage, image: anytype, catalog: []const catalog_reader.CatalogEntry, art: field_art.Index, ledger_bytes: []const u8, wheel: ?WheelMedia, toran_media: bool, report_blockers: bool, legacy_json: bool) !CompiledRooms {
    const clips = art.clips;
    const portraits = art.portraits;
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
    var rooms: CompiledRooms = .{ .legacy = if (legacy_json) std.json.Array.init(allocator) else null };
    var explicit = std.StringHashMap(void).init(allocator);
    defer explicit.deinit();
    const directory_start = std.Io.Clock.awake.now(io);
    const discovered = try region.discoverAreaRooms(allocator, image, io, catalog);
    const directory_time = directory_start.durationTo(std.Io.Clock.awake.now(io));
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
        try rooms.append(allocator, try compileRoom(allocator, source, data, clips, portraits, &bindings, main_body, spec, legacy_json));
    }
    const graph_party_ids = party_ids[0..108];
    var first: usize = 0;
    var admitted: [11]usize = @splat(0);
    var graph_checked: usize = 0;
    var rejected: [6]usize = @splat(0);
    const discovery_start = std.Io.Clock.awake.now(io);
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
            const room_count = rooms.typed.items.len;
            const prior_rejected = rejected;
            var graph_trace: BlockerTrace = .{};
            var fallback_trace: BlockerTrace = .{ .phase = "entity_census" };
            defer if (report_blockers and rooms.typed.items.len == room_count) {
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
                try rooms.append(allocator, try compileRoom(allocator, source, data, clips, portraits, &bindings, main_body, .{
                    .file = file,
                    .number = ref.room,
                    .id = ref.id,
                    .kind = .transition,
                    .direct_warps = &warps,
                    .wheel = media,
                }, legacy_json));
                admitted[10] += 1;
                continue :next_room;
            };
            if (entities.len == 0) {
                try rooms.append(allocator, try compileRoom(allocator, source, data, clips, portraits, &bindings, main_body, .{
                    .file = file,
                    .number = ref.room,
                    .id = ref.id,
                    .kind = .conversation,
                }, legacy_json));
                continue;
            }
            graph_room: {
                // Both rooms are required by the banquet. A generic fallback here
                // would publish a loadable package with a broken story transition.
                const required = std.mem.eql(u8, ref.id, "vb5a1_room_0") or std.mem.eql(u8, ref.id, "vb5a2_room_4");
                graph_checked += 1;
                graph_trace.locate("qualify_room", null, null, null);
                const candidate = try room_storage.begin();
                var accepted = false;
                defer if (!accepted) room_storage.discardLast();
                var graph_warps: [255]?DirectWarp = @splat(null);
                var owners: [255]?usize = @splat(null);
                var programs: [255]u8 = undefined;
                var spec: RoomSpec = .{ .file = file, .number = ref.room, .id = ref.id, .kind = .transition, .facilities = facilities, .graph = .{ .party_ids = graph_party_ids, .service_extents = service_extents } };
                if (report_blockers) spec.trace = &graph_trace;
                const admitted_graph = qualifyGraphRoom(candidate, data, main_body, record, entities, &present, &spec, &graph_warps, &owners, &programs, clips, directories, io, image, discovered, catalog, toran_media) catch |err| {
                    try graph_trace.candidateFailed(err, required);
                    break :graph_room;
                };
                if (!admitted_graph) {
                    if (required) return error.UnsupportedRoom;
                    break :graph_room;
                }
                graph_trace.locate("lower_room", null, null, null);
                const attempt = lowerRoom(candidate, source, data, clips, portraits, &bindings, main_body, spec, true);
                accepted = try rooms.appendGraphCandidate(allocator, candidate, attempt, required, &graph_trace);
                if (!accepted) break :graph_room;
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
                try rooms.append(allocator, try compileRoom(allocator, source, data, clips, portraits, &bindings, main_body, spec, legacy_json));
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
                try rooms.append(allocator, try compileRoom(allocator, source, data, clips, portraits, &bindings, main_body, spec, legacy_json));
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
                break :blk 8;
            } else if (recruit) |offer| blk: {
                spec.kind = .local_choice_transition;
                spec.recruit_offer = offer;
                spec.recruit_reply = reply;
                spec.standalone_service = standalone_service;
                spec.recruit_shop_dialogue = shop_dialogue;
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
            try rooms.append(allocator, try compileRoom(allocator, source, data, clips, portraits, &bindings, main_body, spec, legacy_json));
            admitted[family] += 1;
        }
        first = last;
    }
    std.debug.print("Field discovery: {d} local-exit, {d} dialogue, {d} dialogue/service, {d} chest, {d} cross-area, {d} floor menu, {d} local choices, {d} recruit offers, {d} shared shops, {d} boat choices; skipped {d} entity, {d} predicate, {d} script, {d} destination, {d} spawn, {d} composition\n", .{ admitted[0], admitted[1], admitted[2], admitted[3], admitted[4], admitted[5], admitted[6], admitted[7], admitted[8], admitted[9], rejected[0], rejected[1], rejected[2], rejected[3], rejected[4], rejected[5] });
    std.debug.print("Shared graph admission checked {d} rooms, admitted {d}. Area directory {d} ms, room discovery and lowering {d} ms\n", .{
        graph_checked, admitted[10], directory_time.toMilliseconds(), discovery_start.durationTo(std.Io.Clock.awake.now(io)).toMilliseconds(),
    });
    return rooms;
}

test "unsupported graph lowering falls back without publishing a partial room" {
    var storage: RoomStorage = .{ .gpa = std.testing.allocator };
    defer storage.deinit();
    var packet = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer packet.deinit();
    const output = packet.allocator();
    var rooms: CompiledRooms = .{ .legacy = null };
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
        const attempt = lowerRoom(candidate, source, &data, .empty, .empty, &bindings, &.{}, spec, true);
        try std.testing.expect(!try rooms.appendGraphCandidate(output, candidate, attempt, false, &trace));
        try std.testing.expectEqualStrings("UnsupportedRoom", trace.result);
        try std.testing.expectError(error.UnsupportedRoom, rooms.appendGraphCandidate(output, candidate, attempt, true, &trace));
        try std.testing.expectError(error.OutOfMemory, rooms.appendGraphCandidate(output, candidate, error.OutOfMemory, false, &trace));
        try std.testing.expectEqual(0, rooms.typed.items.len);
    }
    try std.testing.expectEqualStrings("earlier room", marker);
    spec.kind = .conversation;
    try rooms.append(output, try compileRoom(output, source, &data, .empty, .empty, &bindings, &.{}, spec, false));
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
    const service = GraphService.identify(&source, graph);
    try std.testing.expect(service == .recovery);
    try std.testing.expectEqual([3]RecoveryArm{ .leave, .save, .rest }, service.recovery.arms);
    source[34] = 0xFD;
    try std.testing.expect(GraphService.identify(&source, graph) == .none);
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
    const action = QualifiedAction.inspect(&source, graph, room, 0);
    try std.testing.expectEqualSlices(u8, &.{ 0x29, 7, 1, 0x29, 7, 2 }, action.reset_exit_masks.?);
    source[10] = 3;
    try std.testing.expect(QualifiedAction.inspect(&source, graph, room, 0).reset_exit_masks == null);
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
    const service = GraphService.identify(&bytes, graph);
    try std.testing.expect(service == .customization);
    try std.testing.expectEqual(Facility.sound_themes, service.customization);
    var changed = bytes;
    changed[32] = 11;
    const changed_graph = try region.fieldGraph(allocator, &changed, 0, 32);
    defer changed_graph.deinit(allocator);
    try std.testing.expect(GraphService.identify(&changed, changed_graph) == .none);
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
    try std.testing.expectEqual(@as(u8, 0), init.effects.items[0].actor_park.entity);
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
