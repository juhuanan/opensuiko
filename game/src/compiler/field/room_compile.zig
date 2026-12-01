//! Room compilation, lowering, and top-level field packet entry points.
const std = @import("std");
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const items = @import("../items.zig");
const jukebox = @import("../jukebox.zig");
const region = @import("../region.zig");
const world_points = @import("../world_points.zig");
const field_art = @import("../field_art_input.zig");
const field_ast = @import("../field_ast.zig");
const graph_text = @import("../field_graph_text.zig");
const callback_scenes = @import("../field_callback_scenes.zig");
const command_builder = @import("../field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const CommandList = std.ArrayList(CommandBuilder);
const ServiceKind = @typeInfo(@FieldType(field_ast.Command, "facility")).optional.child;
const InventoryBuilder = command_builder.Record(field_ast.InventoryEdit);
const messages = @import("../field_message.zig");
const areaTextOffset = messages.areaTextOffset;
const room_dialogue = @import("../field_dialogue_pool.zig");
const DialogueData = room_dialogue.DialogueData;
const DialogueImage = room_dialogue.DialogueImage;
const DialogueSpeaker = room_dialogue.DialogueSpeaker;
const DialogueAnchors = room_dialogue.DialogueAnchors;
const EventText = room_dialogue.EventText;
const TextList = room_dialogue.TextList;
const DialogueImages = room_dialogue.DialogueImages;
const DialogueSpeakers = room_dialogue.DialogueSpeakers;
const dialogueTexts = room_dialogue.dialogueTexts;
const dialogueIdentityField = room_dialogue.dialogueIdentityField;
const internBodyText = room_dialogue.internBodyText;
const DialoguePool = room_dialogue.DialoguePool;
const tokens_mod = @import("../field_tokens.zig");
const decodeTextTokens = tokens_mod.decodeTextTokens;
const mergeGraphMenu = tokens_mod.mergeGraphMenu;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const TermKind = pred_mod.TermKind;
const CoordinateAxis = pred_mod.CoordinateAxis;
const Predicate = pred_mod.Predicate;
const storyFlagTyped = pred_mod.storyFlagTyped;
const decodePredicate = pred_mod.decodePredicate;
const decodePredicateProjected = pred_mod.decodePredicateProjected;
const predicateRange = pred_mod.predicateRange;
const selectionRange = pred_mod.selectionRange;
const conditionTerms = pred_mod.conditionTerms;
const selectionTermsProjected = pred_mod.selectionTermsProjected;
const recordStoryFlag = pred_mod.recordStoryFlag;
const recordStoryIndices = pred_mod.recordStoryIndices;
const hasInteraction = pred_mod.hasInteraction;
const extendedPopulation = pred_mod.extendedPopulation;
const runtime_events = @import("field_events");
const event_schema = @import("event_runtime").schema;

const types_mod = @import("types.zig");
const common_mod = @import("common.zig");
const exits_mod = @import("exits.zig");
const initializers_mod = @import("initializers.zig");
const story_scenes_mod = @import("story_scenes.zig");
const wheel_mod = @import("wheel.zig");
const graph_lower_mod = @import("graph_lower.zig");
const room_qualify_mod = @import("room_qualify.zig");
const ActionRoom = types_mod.ActionRoom;
const ActorList = types_mod.ActorList;
const BlockerTrace = types_mod.BlockerTrace;
const BoatChoice = types_mod.BoatChoice;
const Compiled = types_mod.Compiled;
const CrossExit = types_mod.CrossExit;
const DirectWarp = types_mod.DirectWarp;
const EventActor = types_mod.EventActor;
const EventActors = types_mod.EventActors;
const EventContent = types_mod.EventContent;
const EventProgram = types_mod.EventProgram;
const EventPrograms = types_mod.EventPrograms;
const EventStoryValue = types_mod.EventStoryValue;
const EventTrack = types_mod.EventTrack;
const EventTrackCommand = types_mod.EventTrackCommand;
const EventTracks = types_mod.EventTracks;
const Facility = types_mod.Facility;
const FacilitySet = types_mod.FacilitySet;
const FieldRoom = types_mod.FieldRoom;
const FloorMenu = types_mod.FloorMenu;
const GraphMotion = types_mod.GraphMotion;
const InitEffect = types_mod.InitEffect;
const ItemBindings = types_mod.ItemBindings;
const LegacyOutput = types_mod.LegacyOutput;
const MenuTarget = types_mod.MenuTarget;
const Packet = types_mod.Packet;
const PopulationEntities = types_mod.PopulationEntities;
const PopulationPrograms = types_mod.PopulationPrograms;
const ProgramBuild = types_mod.ProgramBuild;
const RoomActor = types_mod.RoomActor;
const RoomSpec = types_mod.RoomSpec;
const RoomStorage = types_mod.RoomStorage;
const SceneryStage = types_mod.SceneryStage;
const ScriptedArrival = types_mod.ScriptedArrival;
const ServiceExtents = types_mod.ServiceExtents;
const SharedShopEvent = types_mod.SharedShopEvent;
const SourceExtent = types_mod.SourceExtent;
const WheelMedia = types_mod.WheelMedia;
const command = types_mod.command;
const population_types = types_mod.population_types;
const room_specs = types_mod.room_specs;
const appendReplyTiming = common_mod.appendReplyTiming;
const authoredDialogue = common_mod.authoredDialogue;
const boatChoiceSource = common_mod.boatChoiceSource;
const boundedService = common_mod.boundedService;
const callbackWords = common_mod.callbackWords;
const cameraPushSource = common_mod.cameraPushSource;
const catalogSource = common_mod.catalogSource;
const chestRecruitGuard = common_mod.chestRecruitGuard;
const compileBoatChoice = common_mod.compileBoatChoice;
const compileCameraPush = common_mod.compileCameraPush;
const compileCameraTransfer = common_mod.compileCameraTransfer;
const compileChest = common_mod.compileChest;
const compileConversation = common_mod.compileConversation;
const compileFloorMenu = common_mod.compileFloorMenu;
const compileGraphClosedInn = common_mod.compileGraphClosedInn;
const compileGraphRecovery = common_mod.compileGraphRecovery;
const compileLocalChoice = common_mod.compileLocalChoice;
const compileMoneyChest = common_mod.compileMoneyChest;
const compileOrdinaryDialogue = common_mod.compileOrdinaryDialogue;
const compileRecruitChoice = common_mod.compileRecruitChoice;
const compileRecruitReply = common_mod.compileRecruitReply;
const compileService = common_mod.compileService;
const compileSharedShop = common_mod.compileSharedShop;
const compileStoryProgram = common_mod.compileStoryProgram;
const conversationAnchor = common_mod.conversationAnchor;
const destinationGrid = common_mod.destinationGrid;
const discoveredChest = common_mod.discoveredChest;
const discoveredInertProp = common_mod.discoveredInertProp;
const discoveredInteraction = common_mod.discoveredInteraction;
const discoveredMoneyChest = common_mod.discoveredMoneyChest;
const emitRecruitLine = common_mod.emitRecruitLine;
const finishChoiceProgram = common_mod.finishChoiceProgram;
const floorMenuSource = common_mod.floorMenuSource;
const gateSwap = common_mod.gateSwap;
const graphBranchesForward = common_mod.graphBranchesForward;
const graphClosedInn = common_mod.graphClosedInn;
const hasQualifiedEntity = common_mod.hasQualifiedEntity;
const inheritedRecruitReply = common_mod.inheritedRecruitReply;
const isCharacterRecord = common_mod.isCharacterRecord;
const loadItemBindings = common_mod.loadItemBindings;
const localChoiceSource = common_mod.localChoiceSource;
const mansionSavePoint = common_mod.mansionSavePoint;
const qualifiesEntity = common_mod.qualifiesEntity;
const readU16 = common_mod.readU16;
const recruitOfferSource = common_mod.recruitOfferSource;
const recruitResident = common_mod.recruitResident;
const recruitShopGreeting = common_mod.recruitShopGreeting;
const roomTransition = common_mod.roomTransition;
const sceneryStageSource = common_mod.sceneryStageSource;
const serviceCommand = common_mod.serviceCommand;
const sharedShopCompanion = common_mod.sharedShopCompanion;
const sharedShopOffer = common_mod.sharedShopOffer;
const sharedShopResident = common_mod.sharedShopResident;
const simpleSavePoint = common_mod.simpleSavePoint;
const sourceTail = common_mod.sourceTail;
const storyFlagEdit = common_mod.storyFlagEdit;
const wrappedSourceOnlyRequest = common_mod.wrappedSourceOnlyRequest;
const applyDirectWarpApproach = exits_mod.applyDirectWarpApproach;
const arrivalPlacement = exits_mod.arrivalPlacement;
const castleMusterWithoutArt = exits_mod.castleMusterWithoutArt;
const compileCrossExit = exits_mod.compileCrossExit;
const compileHarborSailingChoice = exits_mod.compileHarborSailingChoice;
const compilePointExit = exits_mod.compilePointExit;
const compileQualifiedWarp = exits_mod.compileQualifiedWarp;
const compileRoomTransition = exits_mod.compileRoomTransition;
const compileWorldExit = exits_mod.compileWorldExit;
const crossAreaSource = exits_mod.crossAreaSource;
const crossExitAlignment = exits_mod.crossExitAlignment;
const directWarp = exits_mod.directWarp;
const harborSailingChoice = exits_mod.harborSailingChoice;
const outsidePredicate = exits_mod.outsidePredicate;
const prefixedCrossExit = exits_mod.prefixedCrossExit;
const resolveBoatTarget = exits_mod.resolveBoatTarget;
const resolveMenuTarget = exits_mod.resolveMenuTarget;
const scriptedArrival = exits_mod.scriptedArrival;
const seekValleyLanding = exits_mod.seekValleyLanding;
const siblingRoomId = exits_mod.siblingRoomId;
const toranDeckReturn = exits_mod.toranDeckReturn;
const valeriaReturn = exits_mod.valeriaReturn;
const addFoundingAuthored = initializers_mod.addFoundingAuthored;
const compileSceneInitializer = initializers_mod.compileSceneInitializer;
const compileSceneryStages = initializers_mod.compileSceneryStages;
const fieldAudience = initializers_mod.fieldAudience;
const graphCouncil = initializers_mod.graphCouncil;
const graphStageStream = initializers_mod.graphStageStream;
const graphStoryInit = initializers_mod.graphStoryInit;
const hasDepartureStage = initializers_mod.hasDepartureStage;
const hideoutSourceOnly = initializers_mod.hideoutSourceOnly;
const kasumiCastleBriefing = initializers_mod.kasumiCastleBriefing;
const lorimarGateStage = initializers_mod.lorimarGateStage;
const standaloneStoryInit = initializers_mod.standaloneStoryInit;
const townRehearsal = initializers_mod.townRehearsal;
const addCastleRescue = story_scenes_mod.addCastleRescue;
const battleDirectoryFor = story_scenes_mod.battleDirectoryFor;
const castleDockKirkis = story_scenes_mod.castleDockKirkis;
const castleDockRescue = story_scenes_mod.castleDockRescue;
const compileDockUpgrade = story_scenes_mod.compileDockUpgrade;
const compileFixedDiceRoute = story_scenes_mod.compileFixedDiceRoute;
const compileGraphCustomization = story_scenes_mod.compileGraphCustomization;
const dockUpgrade = story_scenes_mod.dockUpgrade;
const flaggedScene = story_scenes_mod.flaggedScene;
const graphBathhouse = story_scenes_mod.graphBathhouse;
const graphCoordinateReply = story_scenes_mod.graphCoordinateReply;
const graphCounterMenu = story_scenes_mod.graphCounterMenu;
const graphDepartureSource = story_scenes_mod.graphDepartureSource;
const graphEntryScene = story_scenes_mod.graphEntryScene;
const graphFadePlacement = story_scenes_mod.graphFadePlacement;
const graphGuardedGift = story_scenes_mod.graphGuardedGift;
const graphOptionalGame = story_scenes_mod.graphOptionalGame;
const graphPartyProxy = story_scenes_mod.graphPartyProxy;
const graphRecruitServiceProxy = story_scenes_mod.graphRecruitServiceProxy;
const graphSavePoint = story_scenes_mod.graphSavePoint;
const hideoutViktor = story_scenes_mod.hideoutViktor;
const identifyEntityScenes = story_scenes_mod.identifyEntityScenes;
const inspectQualifiedAction = story_scenes_mod.inspectQualifiedAction;
const kalekkaSeedProxy = story_scenes_mod.kalekkaSeedProxy;
const koboldVillage = story_scenes_mod.koboldVillage;
const laterCastleSetupGuard = story_scenes_mod.laterCastleSetupGuard;
const manorUnboundReply = story_scenes_mod.manorUnboundReply;
const nightInnHiddenReply = story_scenes_mod.nightInnHiddenReply;
const nightInnPosition = story_scenes_mod.nightInnPosition;
const ordinaryCastScene = story_scenes_mod.ordinaryCastScene;
const prisonBattle = story_scenes_mod.prisonBattle;
const reunionDeparture = story_scenes_mod.reunionDeparture;
const reviewedFlaggedInteraction = story_scenes_mod.reviewedFlaggedInteraction;
const rocklandCupGame = story_scenes_mod.rocklandCupGame;
const saradyTeaPosition = story_scenes_mod.saradyTeaPosition;
const seifuBattle = story_scenes_mod.seifuBattle;
const seifuSequence = story_scenes_mod.seifuSequence;
const simpleInteraction = story_scenes_mod.simpleInteraction;
const toranMusterRoom = story_scenes_mod.toranMusterRoom;
const appendWheelActors = wheel_mod.appendWheelActors;
const compileWheelScene = wheel_mod.compileWheelScene;
const wheelDoor = wheel_mod.wheelDoor;
const compileGraphDialogue = graph_lower_mod.compileGraphDialogue;
const qualifyGraphRoom = room_qualify_mod.qualifyGraphRoom;

// Command projections retain explicit field presence for the historical digest.
pub const EventIdentity = struct {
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

pub fn eventIdentityField(value: anytype, comptime name: []const u8) bool {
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

pub fn populationPredicate(predicate: Predicate) population_types.Predicate {
    return .{ .pointer_state = if (predicate.present) .present else .null, .terms = predicate.terms };
}

pub fn populationIdentityField(value: anytype, comptime name: []const u8) bool {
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
pub const CompiledRoom = struct { room: FieldRoom, legacy: ?std.json.Value = null };

pub fn residentCollision(allocator: std.mem.Allocator, data: []const u8, entities: []const region.Entity) !runtime_events.ResidentCollision {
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

pub fn compileRoom(allocator: std.mem.Allocator, source: SourceExtent, data: []const u8, clips: field_art.ClipIndex, portraits: field_art.PortraitIndex, bindings: *const ItemBindings, main_body: []const u8, spec: RoomSpec, emit_legacy: bool) !CompiledRoom {
    const lowered = try lowerRoom(allocator, source, data, clips, portraits, bindings, main_body, spec, !emit_legacy);
    return lowered.finish(allocator, emit_legacy);
}

pub fn lowerRoom(allocator: std.mem.Allocator, source: SourceExtent, data: []const u8, clips: field_art.ClipIndex, portraits: field_art.PortraitIndex, bindings: *const ItemBindings, main_body: []const u8, spec: RoomSpec, include_collision: bool) !LoweredRoom {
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
                const action = qualified_action orelse inspectQualifiedAction(data, try region.fieldGraph(allocator, data, entity.stream_offsets[2].?, 512), action_room, index);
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
                    .battle_directory = battleDirectoryFor(&spec.graph, data, entities, scenes, index),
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

pub const LoweredRoom = struct {
    room: FieldRoom,
    event_identity: EventIdentity,

    pub fn finish(self: LoweredRoom, allocator: std.mem.Allocator, emit_legacy: bool) !CompiledRoom {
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

pub fn loadGraphFacilities(io: std.Io, allocator: std.mem.Allocator, image: anytype, catalog: []const catalog_reader.CatalogEntry) !FacilitySet {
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

pub const CompiledRooms = struct {
    typed: std.ArrayList(FieldRoom) = .empty,
    legacy: ?std.json.Array,

    pub fn appendGraphCandidate(self: *CompiledRooms, allocator: std.mem.Allocator, candidate: std.mem.Allocator, attempt: anyerror!LoweredRoom, required: bool, trace: *BlockerTrace) !bool {
        const lowered = attempt catch |err| {
            try trace.candidateFailed(err, required);
            return false;
        };
        try self.append(allocator, try lowered.finish(candidate, self.legacy != null));
        return true;
    }

    pub fn append(self: *CompiledRooms, allocator: std.mem.Allocator, result: CompiledRoom) !void {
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

pub fn compileRooms(io: std.Io, allocator: std.mem.Allocator, room_storage: *RoomStorage, image: anytype, catalog: []const catalog_reader.CatalogEntry, art: field_art.Index, ledger_bytes: []const u8, wheel: ?WheelMedia, toran_media: bool, report_blockers: bool, legacy_json: bool) !CompiledRooms {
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
