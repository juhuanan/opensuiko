//! Per-room actor, population, and program assembly (`compileRoom`).

const std = @import("std");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const region = @import("../region.zig");
const field_art = @import("../field_art_input.zig");
const wire = @import("../field_wire.zig");
const object = wire.object;
const array = wire.array;
const str = wire.str;
const integer = wire.integer;
const boolean = wire.boolean;
const storyFlag = wire.storyFlag;
const field_ast = @import("../field_ast.zig");
const tokens_mod = @import("../field_tokens.zig");
const decodeTextTokens = tokens_mod.decodeTextTokens;
const tokenValue = tokens_mod.tokenValue;
const tokensValue = tokens_mod.tokensValue;
const mergeGraphMenu = tokens_mod.mergeGraphMenu;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const TermKind = pred_mod.TermKind;
const CoordinateAxis = pred_mod.CoordinateAxis;
const Predicate = pred_mod.Predicate;
const storyFlagTyped = pred_mod.storyFlagTyped;
const decodePredicate = pred_mod.decodePredicate;
const decodePredicateProjected = pred_mod.decodePredicateProjected;
const predicateValue = pred_mod.predicateValue;
const predicateRange = pred_mod.predicateRange;
const selectionRange = pred_mod.selectionRange;
const conditionTerms = pred_mod.conditionTerms;
const selectionTermsProjected = pred_mod.selectionTermsProjected;
const conditionTermFromValue = pred_mod.conditionTermFromValue;
const recordProgramStoryIndices = pred_mod.recordProgramStoryIndices;
const recordStoryIndices = pred_mod.recordStoryIndices;
const storyValues = pred_mod.storyValues;
const hasInteraction = pred_mod.hasInteraction;
const extendedPopulation = pred_mod.extendedPopulation;
const runtime_events = @import("field_events");
const RoomActor = runtime_events.RoomActor;
const common = @import("common.zig");
const callbacks = @import("callbacks.zig");
const wheel = @import("wheel.zig");
const MenuTarget = common.MenuTarget;
const Compiled = common.Compiled;
const ItemBindings = common.ItemBindings;
const DialoguePool = common.DialoguePool;
const readU16 = common.readU16;
const sourceTail = common.sourceTail;
const appendReplyTiming = common.appendReplyTiming;
const command = common.command;
const put = common.put;
const add = common.add;
const identify = common.identify;
const internBodyText = common.internBodyText;
const finishChoiceProgram = common.finishChoiceProgram;
const serviceCommand = common.serviceCommand;
const isCharacterRecord = common.isCharacterRecord;
const graphTextRef = common.graphTextRef;
const callbackScene = callbacks.callbackScene;
const lorimarProjection = callbacks.lorimarProjection;
const appendWheelActors = wheel.appendWheelActors;
const compileWheelScene = wheel.compileWheelScene;
const types_mod = @import("types.zig");
const RoomSpec = types_mod.RoomSpec;
const hasQualifiedEntity = types_mod.hasQualifiedEntity;
const qualifiesEntity = types_mod.qualifiesEntity;
const GraphMotion = types_mod.GraphMotion;
const InitEffect = types_mod.InitEffect;
const SourceExtent = types_mod.SourceExtent;
const initializers_mod = @import("initializers.zig");
const lorimarGateStage = initializers_mod.lorimarGateStage;
const sceneryStageSource = initializers_mod.sceneryStageSource;
const compileSceneryStage = initializers_mod.compileSceneryStage;
const graphStageStream = initializers_mod.graphStageStream;
const compileGraphStages = initializers_mod.compileGraphStages;
const gateSwap = initializers_mod.gateSwap;
const graphStoryInit = initializers_mod.graphStoryInit;
const standaloneStoryInit = initializers_mod.standaloneStoryInit;
const compileGraphStoryInit = initializers_mod.compileGraphStoryInit;
const compileStoryInitializer = initializers_mod.compileStoryInitializer;
const compileGraphRelocationInit = initializers_mod.compileGraphRelocationInit;
const compileSceneInitializer = initializers_mod.compileSceneInitializer;
const story_scenes_mod = @import("story_scenes.zig");
const teoDuelRoom = story_scenes_mod.teoDuelRoom;
const destinationGrid = story_scenes_mod.destinationGrid;
const outsidePredicate = story_scenes_mod.outsidePredicate;
const discoveredInertProp = story_scenes_mod.discoveredInertProp;
const discoveredChest = story_scenes_mod.discoveredChest;
const discoveredMoneyChest = story_scenes_mod.discoveredMoneyChest;
const chestRecruitGuard = story_scenes_mod.chestRecruitGuard;
const graphCustomization = story_scenes_mod.graphCustomization;
const graphClosedInn = story_scenes_mod.graphClosedInn;
const graphCountReward = story_scenes_mod.graphCountReward;
const graphCountJoin = story_scenes_mod.graphCountJoin;
const greatForestEntry = story_scenes_mod.greatForestEntry;
const graphSlotJoin = story_scenes_mod.graphSlotJoin;
const graphRecoveryMenu = story_scenes_mod.graphRecoveryMenu;
const graphPartyDeparture = story_scenes_mod.graphPartyDeparture;
const graphFadePlacement = story_scenes_mod.graphFadePlacement;
const graphResetExit = story_scenes_mod.graphResetExit;
const graphCurrencySwitch = story_scenes_mod.graphCurrencySwitch;
const graphSavePoint = story_scenes_mod.graphSavePoint;
const simpleSavePoint = story_scenes_mod.simpleSavePoint;
const mansionSavePoint = story_scenes_mod.mansionSavePoint;
const graphTemporaryCast = story_scenes_mod.graphTemporaryCast;
const graphCounterMenu = story_scenes_mod.graphCounterMenu;
const graphCoordinateReply = story_scenes_mod.graphCoordinateReply;
const graphPartyProxy = story_scenes_mod.graphPartyProxy;
const graphRecruitServiceProxy = story_scenes_mod.graphRecruitServiceProxy;
const graphBathhouse = story_scenes_mod.graphBathhouse;
const compileCameraTransfer = story_scenes_mod.compileCameraTransfer;
const graphCouncil = story_scenes_mod.graphCouncil;
const kasumiCastleBriefing = story_scenes_mod.kasumiCastleBriefing;
const laterCastleSetupGuard = story_scenes_mod.laterCastleSetupGuard;
const addFoundingAuthored = story_scenes_mod.addFoundingAuthored;
const addCastleRescue = story_scenes_mod.addCastleRescue;
const graphDepartureSource = story_scenes_mod.graphDepartureSource;
const graphOptionalGame = story_scenes_mod.graphOptionalGame;
const graphGuardedGift = story_scenes_mod.graphGuardedGift;
const graphBranchesForward = story_scenes_mod.graphBranchesForward;
const ordinaryCastScene = story_scenes_mod.ordinaryCastScene;
const townRehearsal = story_scenes_mod.townRehearsal;
const fieldAudience = story_scenes_mod.fieldAudience;
const reunionDeparture = story_scenes_mod.reunionDeparture;
const dockUpgrade = story_scenes_mod.dockUpgrade;
const authoredDialogue = story_scenes_mod.authoredDialogue;
const appendToranIntruder = story_scenes_mod.appendToranIntruder;
const compileDockUpgrade = story_scenes_mod.compileDockUpgrade;
const manorUnboundReply = story_scenes_mod.manorUnboundReply;
const saradyTeaPosition = story_scenes_mod.saradyTeaPosition;
const nightInnPosition = story_scenes_mod.nightInnPosition;
const nightInnHiddenReply = story_scenes_mod.nightInnHiddenReply;
const hideoutViktor = story_scenes_mod.hideoutViktor;
const hideoutSourceOnly = story_scenes_mod.hideoutSourceOnly;
const prisonBattle = story_scenes_mod.prisonBattle;
const rocklandCupGame = story_scenes_mod.rocklandCupGame;
const terminalChestBattleSource = story_scenes_mod.terminalChestBattleSource;
const terminalTrackBattleSource = story_scenes_mod.terminalTrackBattleSource;
const seifuSequence = story_scenes_mod.seifuSequence;
const seifuBattle = story_scenes_mod.seifuBattle;
const flaggedScene = story_scenes_mod.flaggedScene;
const reviewedFlaggedInteraction = story_scenes_mod.reviewedFlaggedInteraction;
const kalekkaSeedProxy = story_scenes_mod.kalekkaSeedProxy;
const valeriaReturn = story_scenes_mod.valeriaReturn;
const seekValleyLanding = story_scenes_mod.seekValleyLanding;
const toranDeparturePhase = story_scenes_mod.toranDeparturePhase;
const toranDeckReturn = story_scenes_mod.toranDeckReturn;
const toranMusterRoom = story_scenes_mod.toranMusterRoom;
const castleDockUnboundReply = story_scenes_mod.castleDockUnboundReply;
const castleDockRescue = story_scenes_mod.castleDockRescue;
const ruinedCapitalBattle = story_scenes_mod.ruinedCapitalBattle;
const gregminsterReturnPhase = story_scenes_mod.gregminsterReturnPhase;
const harborSailingChoice = story_scenes_mod.harborSailingChoice;
const graphReserveGrowth = story_scenes_mod.graphReserveGrowth;
const cameraPushSource = story_scenes_mod.cameraPushSource;
const koboldVillage = story_scenes_mod.koboldVillage;
const inheritedRecruitReply = story_scenes_mod.inheritedRecruitReply;
const compileRecruitReply = story_scenes_mod.compileRecruitReply;
const boundedService = story_scenes_mod.boundedService;
const recruitShopGreeting = story_scenes_mod.recruitShopGreeting;
const sharedShopResident = story_scenes_mod.sharedShopResident;
const applyDirectWarpApproach = story_scenes_mod.applyDirectWarpApproach;
const castleMusterWithoutArt = story_scenes_mod.castleMusterWithoutArt;
const siblingRoomId = story_scenes_mod.siblingRoomId;
const packetValue = story_scenes_mod.packetValue;
const primitives_mod = @import("primitives.zig");
const compileConversation = primitives_mod.compileConversation;
const compileService = primitives_mod.compileService;
const compileStoryProgram = primitives_mod.compileStoryProgram;
const compileRoomTransition = primitives_mod.compileRoomTransition;
const compileMoneyConversation = primitives_mod.compileMoneyConversation;
const compileOrdinaryDialogue = primitives_mod.compileOrdinaryDialogue;
const compileCrossExit = primitives_mod.compileCrossExit;
const compilePointExit = primitives_mod.compilePointExit;
const compileWorldExit = primitives_mod.compileWorldExit;
const compileFixedDiceRoute = primitives_mod.compileFixedDiceRoute;
const compileBoatChoice = primitives_mod.compileBoatChoice;
const compileFloorMenu = primitives_mod.compileFloorMenu;
const compileLocalChoice = primitives_mod.compileLocalChoice;
const compileGraphCustomization = primitives_mod.compileGraphCustomization;
const compileGraphClosedInn = primitives_mod.compileGraphClosedInn;
const compileGraphRecovery = primitives_mod.compileGraphRecovery;
const compileHarborSailingChoice = primitives_mod.compileHarborSailingChoice;
const compileCameraPush = primitives_mod.compileCameraPush;
const compileRecruitChoice = primitives_mod.compileRecruitChoice;
const compileSharedShop = primitives_mod.compileSharedShop;
const compileChest = primitives_mod.compileChest;
const compileMoneyChest = primitives_mod.compileMoneyChest;
const compileQualifiedWarp = primitives_mod.compileQualifiedWarp;
const graph_lower_mod = @import("graph_lower.zig");
const compileGraphDialogue = graph_lower_mod.compileGraphDialogue;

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

pub fn compileRoom(allocator: std.mem.Allocator, source: SourceExtent, data: []const u8, art: field_art.Index, bindings: *const ItemBindings, main_body: []const u8, spec: RoomSpec) !std.json.Value {
    const clips = art.clips;
    const portraits = art.portraits;
    const record = (try region.roomRecord(data, spec.number)) orelse return error.UnsupportedRoom;
    const section = (try region.sectionOffset(data, record.section)) orelse return error.UnsupportedRoom;
    const half_width = try readU16(data, section) * 2;
    const half_height = try readU16(data, section + 2) * 2;
    const entities = try region.roomEntities(allocator, data, record);
    const graph_owned = spec.graph_dialogue and for (spec.graph_owners) |owner| {
        if (owner != null) break true;
    } else false;
    const base_extended = std.mem.endsWith(u8, spec.file, "/VB1.BIN") or std.mem.endsWith(u8, spec.file, "/VB2.BIN");
    const content_schema = if (spec.graph_warriors_house) "suikoden-event-ir/17" else if (spec.graph_count_reward) "suikoden-event-ir/15" else if (spec.kind == .boat_choice or spec.graph_scenery) "suikoden-event-ir/29" else if (spec.simple_composition != null and spec.graph_chests) "suikoden-event-ir/8" else if (spec.graph_customization or spec.graph_closed_inn or spec.graph_currency_chest or (spec.graph_money_chest and spec.simple_composition == null)) "suikoden-event-ir/8" else if (graph_owned or spec.recruit_reply != null or spec.shop_owner != null or spec.shop_character == 96) "suikoden-event-ir/27" else if (spec.graph_recovery and spec.graph_chests) "suikoden-event-ir/14" else if (spec.graph_chests or spec.graph_fade_placement) "suikoden-event-ir/17" else if (spec.graph_temporary and !spec.graph_recruit_effect) "suikoden-event-ir/1" else if (spec.simple_composition) |simple| if (simple == .service or base_extended) "suikoden-event-ir/2" else "suikoden-event-ir/1" else if (spec.graph_dialogue or spec.recruit_offer != null or spec.shared_shop.len != 0) "suikoden-event-ir/2" else if (spec.kind == .cross_transition) "suikoden-event-ir/26" else if (spec.local_choice != null and spec.local_choice.?.menu.effect == .fade) "suikoden-event-ir/17" else if (spec.kind == .chest_transition) "suikoden-event-ir/8" else if (spec.kind == .floor_menu or spec.kind == .service or spec.kind == .conversation_service or spec.kind == .money_conversation or spec.service_entity != 255 or
        (spec.kind == .local_choice_transition and base_extended)) "suikoden-event-ir/2" else "suikoden-event-ir/1";
    const has_travel = spec.companion_cross.len != 0 or spec.world_exits.len != 0 or spec.point_exits.len != 0;
    const terminal_travel = spec.graph_dialogue and has_travel;
    const guarded_actor_edits = edits: for (spec.scene_initializers) |effects| {
        for (effects) |effect| {
            if (effect == .actor_axis and effect.actor_axis.if_constructed) break :edits true;
        }
    } else false;
    const packet_schema = if (spec.toran_welcome_hall) "suikoden-event-ir/29" else if (teoDuelRoom(spec.id)) (if (spec.number == 0) "suikoden-event-ir/27" else "suikoden-event-ir/26") else if (spec.wheel != null) "suikoden-event-ir/29" else if (spec.graph_staged_chest == .juppo) "suikoden-event-ir/10" else if (spec.graph_vz1_delay_only) "suikoden-event-ir/1" else if (spec.graph_late_toran_departure) "suikoden-event-ir/26" else if (spec.graph_ordinary_cast_scene == .forest or spec.graph_ordinary_cast_scene == .kouan_storehouse or spec.graph_manor_departure or spec.graph_castle_gate_reset or spec.graph_pannu_search) "suikoden-event-ir/1" else if (spec.graph_recruit_conversation == .retreat) "suikoden-event-ir/17" else if (spec.graph_scenery_scene) |scene| switch (scene) {
        .conveyors, .rockland_mansion => "suikoden-event-ir/8",
        .vault_entrance, .shasarazade_arrival, .castle_relocation, .teien_gate => "suikoden-event-ir/27",
        else => "suikoden-event-ir/29",
    } else if (spec.graph_ordinary_cast_scene == .kwaba_gate) "suikoden-event-ir/1" else if (spec.graph_motion and std.mem.eql(u8, spec.id, "va2_room_0")) "suikoden-event-ir/29" else if (spec.graph_track_battle_directory != null)
        (if (spec.graph_chests) "suikoden-event-ir/8" else "suikoden-event-ir/1")
    else if (spec.graph_linear_spatial_reply == .pressed or greatForestEntry(data, main_body, entities, spec.id)) "suikoden-event-ir/1" else if (entities.len == 0)
        // The island overlay's reference baseline is /3 even for its
        // empty sections, unlike the normal /2 empty bindings.
        (if (std.mem.endsWith(u8, spec.file, "/VB5I0.BIN")) "suikoden-event-ir/3" else "suikoden-event-ir/2")
    else if (spec.graph_seifu) switch (spec.number) {
        0 => "suikoden-event-ir/27", // entry dialogue, initialization and world handoff
        13 => "suikoden-event-ir/17", // summit fades
        else => "suikoden-event-ir/1",
    } else if (spec.graph_final_court or spec.graph_kalekka_watch or spec.graph_ending_battle or spec.graph_gallery_rehearsal or spec.graph_seek_back_exit or spec.graph_early_inn_visit or spec.graph_forest_gate) "suikoden-event-ir/1" else if (spec.graph_hall_departure) "suikoden-event-ir/8" else if (spec.graph_toran_departure or spec.graph_ruined_dock or spec.graph_alternate_dice or spec.graph_late_village or spec.graph_hermitage or spec.graph_moravia_gates) "suikoden-event-ir/26" else if (spec.graph_dragon_return or spec.graph_castle_dock or spec.graph_ruined_capital) "suikoden-event-ir/27" else if (spec.graph_flagged_scene) |family| switch (family) {
        .scripted_battle, .vault_reward => "suikoden-event-ir/1",
        .chest_with_battle, .moravia_chest => if (spec.graph_scenery) "suikoden-event-ir/29" else "suikoden-event-ir/8",
        .moravia_recruit => "suikoden-event-ir/27",
    } else if (spec.graph_night_inn) "suikoden-event-ir/17" else if (spec.graph_scouting or spec.graph_milich_town) "suikoden-event-ir/28" else if (guarded_actor_edits or spec.graph_manor_recruit or spec.graph_mansion_reunion or spec.graph_early_manor or spec.companion_departure != null or (terminal_travel and spec.graph_scenery)) "suikoden-event-ir/29" else if (terminal_travel and (spec.initializer_presentation or graph_owned)) "suikoden-event-ir/27" else if (has_travel) "suikoden-event-ir/26" else if (spec.camera_composition) "suikoden-event-ir/28" else if (spec.initializer_presentation and !spec.graph_scenery) "suikoden-event-ir/27" else content_schema;
    var ground: ?collision.Grid = null;
    defer if (ground) |grid| grid.deinit(allocator);
    if (spec.kind == .doorway or spec.kind == .ordinary_dialogue_transition or spec.graph_motion or spec.companion_departure != null or spec.companion_arrivals.len != 0) ground = try collision.loadGroundGrid(allocator, data, section);
    var transition_ground: ?collision.Grid = null;
    defer if (transition_ground) |grid| grid.deinit(allocator);
    if (spec.direct_warps.len == 0 and (spec.kind == .transition or spec.kind == .transition_conversation or spec.kind == .ordinary_dialogue_transition or spec.kind == .conversation_transition)) {
        transition_ground = (try destinationGrid(allocator, data, spec.transition_room)) orelse return error.UnsupportedRoom;
    }

    var source_obj = object(allocator);
    try put(allocator, &source_obj, "file", try str(allocator, spec.file));
    try put(allocator, &source_obj, "lba", integer(@intCast(source.lba)));
    try put(allocator, &source_obj, "size", integer(@intCast(source.size)));
    const source_digest = identity.sha256Hex(data);
    try put(allocator, &source_obj, "sha256", try str(allocator, &source_digest));
    try put(allocator, &source_obj, "room", integer(spec.number));

    var population_entities = array(allocator);
    var population_programs = array(allocator);
    var actors = array(allocator);
    var previous_actor_omissions = array(allocator);
    var content_actors = array(allocator);
    var content_texts = array(allocator);
    var prefix_texts = array(allocator);
    var prefixes = array(allocator);
    var images = array(allocator);
    var recruit_dialogue: DialoguePool = .{ .portraits = portraits, .texts = &content_texts, .prefix_texts = &prefix_texts, .prefixes = &prefixes, .images = &images };
    var content_programs = array(allocator);
    var content_tracks = array(allocator);
    var anchors = array(allocator);
    var population_extended = entities.len == 0 or spec.wheel != null or spec.companion_cross.len != 0 or spec.companion_departure != null or (spec.kind == .local_choice_transition and !std.mem.eql(u8, packet_schema, "suikoden-event-ir/1"));
    var placed_event = false;
    var story_indices: [256]bool = @splat(false);
    var initialization_order: usize = 0;
    var body_text_count: usize = 0;
    var has_initializer_owner = false;

    for (entities, 0..) |source_entity, index| {
        var entity = source_entity;
        const tea_position = if (spec.graph_night_inn) saradyTeaPosition(data, entity) else null;
        const night_position = if (spec.graph_night_inn) tea_position orelse nightInnPosition(data, entity) else null;
        if (night_position) |position| {
            entity.x_half = position[0];
            entity.y_half = position[1];
        }
        if (spec.trace) |trace| trace.locate("lower_classifier_predicate", index, entity.stream_offsets[0], null);
        const classification = try decodePredicate(allocator, data, entity.stream_offsets[0]);
        const counter_menu = if (spec.graph_counter) graphCounterMenu(data, entity) else null;
        const coordinate_reply = spec.graph_counter and graphCoordinateReply(data, entity);
        const viktor_proxy = spec.graph_hideout_raid and hideoutViktor(data, entity);
        const staged_party_guard = spec.graph_later_castle and entity.flags == 0x10;
        const hall_guard = spec.toran_welcome_hall and (index == 5 or index == 6 or index == 13);
        const party_proxy = (spec.toran_welcome_hall and (index == 5 or index == 6)) or (spec.graph_counter and graphPartyProxy(data, entity)) or
            (spec.graph_kouan_rescue and (index == 13 or index == 14)) or
            (spec.graph_forest_gate and entity.flags == 0 and entity.id == 0 and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0F, 4, 0x0F, 9, 0x0F, 75, 0x0F, 51, 0x0B, 60, 60, 6 }) and
                std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 3, 1, 3, 30, 0xFD })) or
            viktor_proxy or staged_party_guard or
            (spec.graph_hydra_return != null and entity.flags == 0 and entity.id == 0 and entity.stream_offsets[0] == null);
        const recruit_proxy = spec.graph_departure and graphRecruitServiceProxy(data, entity);
        if (spec.trace) |trace| trace.locate("lower_event_predicate", index, entity.stream_offsets[1], null);
        // The legacy packet omits the random term on the stage-qualified
        // flag setter. Both setters close their own guard without moving.
        var event = try decodePredicateProjected(allocator, data, entity.stream_offsets[1], hall_guard or counter_menu != null or coordinate_reply or (spec.graph_rikon and index == 17));
        if (std.mem.eql(u8, spec.id, "va1_room_3") and spec.graph_motion and index == 11) {
            // Match the reference's explicit exclusion of the earlier
            // patron after the later inn state takes over.
            var terms: std.ArrayList(Term) = .empty;
            try terms.appendSlice(allocator, event.terms);
            try terms.append(allocator, .{ .kind = .story_mask_clear, .flag = try storyFlagTyped(allocator, 5, 128) });
            event.terms = try terms.toOwnedSlice(allocator);
        }
        if (spec.graph_kouan_rescue and index == 13) {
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
        if (spec.graph_scouting and callbackScene(sourceTail(data, entity.stream_offsets[2])) == .scouting_party) {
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
        if (spec.graph_dragon_return and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{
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
        if (spec.graph_valeria_return and valeriaReturn(sourceTail(data, entity.stream_offsets[2])) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x12, 6, 8, 16, 2, 7, 18, 4, 6 }))
        {
            // The reference leaves the source party-count gate out of this
            // packet; retain the two story terms, not a new choice.
            event.terms = event.terms[1..];
        }
        if (spec.graph_later_castle and entity.stream_offsets[2] != null and kasumiCastleBriefing(data, entity.stream_offsets[2].?)) {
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
        const placed = entity.x_half > 0 and entity.x_half < half_width and entity.y_half > 0 and entity.y_half < half_height;
        // Character zero is a valid room-bank binding as well as a common
        // value on event-only records. Require the constructor and its art.
        const zero_resident = entity.id == 0 and entity.constructsActor() and blk: {
            const key = try std.fmt.allocPrint(allocator, "{s}_character_000", .{spec.id});
            const bank = clips.get(key) orelse break :blk false;
            break :blk (placed and bank.resident_animations) or (!bank.legacy_idle_only and entity.wanderingResident());
        };
        const raw_character = entity.id != 0 or zero_resident;
        const inherited_actor = raw_character and entity.flags & 0x101 != 0 and entity.stream_offsets[0] == null and (!spec.graph_motion or interaction);
        const is_character = if (spec.graph_motion and !interaction) raw_character else zero_resident or isCharacterRecord(entity, interaction);
        const scene_init: []const InitEffect = if (spec.scene_initializers.len == 0) &.{} else spec.scene_initializers[index];
        const camera_transfer = spec.camera_transfer != null and spec.camera_transfer.?.entity == index;
        const init_graph = (spec.graph_scenery or spec.graph_gate_reset or scene_init.len != 0) and entity.flags & 0x10 != 0;
        const standalone_story: ?[2]u8 = if (spec.graph_gregminster_opening and index == 41)
            sourceTail(data, entity.stream_offsets[2])[2..4].*
        else if (spec.graph_dialogue)
            standaloneStoryInit(data, entity)
        else
            null;
        const initializer_actor = (spec.staged_actors.len != 0 and spec.staged_actors[index]) or parked: for (spec.scene_initializers) |effects| {
            for (effects) |effect| {
                if ((effect == .actor_park and effect.actor_park == index) or
                    (effect == .actor_axis and effect.actor_axis.entity == index)) break :parked true;
            }
        } else false;
        const stage_stream = if (init_graph and spec.graph_scenery) blk: {
            const count = try readU16(data, section + 0x24);
            break :blk graphStageStream(data, entity, count) orelse if (spec.graph_lorimar) lorimarGateStage(data, entity, count, half_width, half_height) else null;
        } else null;
        const story_init = if (init_graph and (spec.graph_gate_reset or spec.graph_hermitage or spec.graph_moravia_gates or spec.graph_scouting or spec.graph_qlon or spec.graph_lorimar or spec.graph_warriors or spec.graph_kirov)) graphStoryInit(data, entity) else null;
        const relocation_init = init_graph and spec.graph_relocation != null and entity.stream_offsets[2] == spec.graph_relocation.?.init_pc;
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
        const qualified = if (spec.wheel != null) index < 6 else spec.fixed_dice_target != null or companion or companion_arrival != null or companion_cross != null or world_exit != null or point_exit != null or companion_stage != null or companion_departure or relocation_init or stage_stream != null or story_init != null or standalone_story != null or scene_init.len != 0 or camera_transfer or ((spec.graph_motion or spec.camera_composition) and hasQualifiedEntity(spec, index)) or qualifiesEntity(spec, index, interaction);
        if (spec.graph_motion and entity.id == 190 and kalekkaSeedProxy(data, entity) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 9, 0xA2, 2 }))
        {
            // Python removes this unbound reply after interning its text.
            const start = entity.stream_offsets[2].?;
            var text_rows: [4][]field_ast.Token = undefined;
            for ([_]usize{ 0x15, 0x21, 0x33, 0x42 }, 0..) |delta, i| {
                const rows = try region.decodeStream(allocator, data, start + delta, 1);
                defer allocator.free(rows);
                if (rows[0].op != 0x1C) return error.UnsupportedScript;
                text_rows[i] = try decodeTextTokens(allocator, data, try graphTextRef(rows[0]).resolve(data, record));
            }
            for (0..text_rows.len) |i| {
                if (i == 1) {
                    _ = try internBodyText(allocator, &content_texts, spec.id, try tokensValue(allocator, try mergeGraphMenu(allocator, text_rows[1..2], 2, false)));
                    continue;
                }
                var values = array(allocator);
                for (text_rows[i]) |token| try add(allocator, &values, try tokenValue(allocator, token));
                _ = try internBodyText(allocator, &content_texts, spec.id, .{ .array = values });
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
            selection = try selectionTermsProjected(allocator, event, party_proxy or (spec.graph_founding_council and index == 6));
            if (spec.trace) |trace| trace.locate("lower_entity", index, entity.stream_offsets[2], null);
            if ((spec.kind == .doorway and !companion and companion_arrival == null) or (spec.kind == .ordinary_dialogue_transition and index == spec.dialogue_entity)) {
                const x_range = predicateRange(event.terms, "x") orelse return error.UnsupportedScript;
                const y_range = predicateRange(event.terms, "y") orelse return error.UnsupportedScript;
                alignment = try collision.outsideBoxWalkable(allocator, ground.?, @intCast(x_range.first), @intCast(x_range.last), @intCast(y_range.first), @intCast(y_range.last)) orelse return error.UnsupportedScript;
            }
        }
        if (!qualified and ((spec.graph_manor_recruit and manorUnboundReply(data, entity)) or
            (spec.graph_night_inn and nightInnHiddenReply(data, entity))))
        {
            // The reference interns the reply text before the owner
            // post-pass removes the program; later text IDs depend on it.
            const pc = entity.stream_offsets[2].? + 5;
            const rows = try region.decodeStream(allocator, data, pc, 1);
            defer allocator.free(rows);
            const tokens = try decodeTextTokens(allocator, data, try graphTextRef(rows[0]).resolve(data, record));
            var values = array(allocator);
            for (tokens) |token| try add(allocator, &values, try tokenValue(allocator, token));
            _ = try internBodyText(allocator, &content_texts, spec.id, .{ .array = values });
        }
        const compiled: ?Compiled = if (!qualified) null else if (spec.fixed_dice_target) |target|
            try compileFixedDiceRoute(allocator, target, index, program_id, conditions, selection)
        else if (spec.wheel != null) switch (index) {
            0, 1 => try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, null),
            2...4 => try compileWheelScene(allocator, data, main_body, record, spec.id, spec.wheel, index, entity, program_id, conditions, selection, bindings, &content_texts, &content_tracks, half_width, half_height),
            5 => try compileStoryProgram(allocator, data, index, entity, program_id, conditions, selection, "none", false),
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
            try compileGraphStages(allocator, index, program_id, conditions, stages)
        else if (companion_departure or companion_arrival != null) blk: {
            const graph = try region.fieldGraph(allocator, data, entity.stream_offsets[2].?, 512);
            defer graph.deinit(allocator);
            const x = selectionRange(selection, .hero_x_inclusive) orelse return error.UnsupportedPredicate;
            const y = selectionRange(selection, .hero_y_inclusive) orelse return error.UnsupportedPredicate;
            const anchor: collision.Point = if (placed) .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 } else .{ .x = @divTrunc(x.first + x.last, 2) * 8, .y = @divTrunc(y.first + y.last, 2) * 8 };
            break :blk try compileGraphDialogue(allocator, data, record, spec.id, graph, entity.stream_offsets[0], index, program_id, conditions, selection, anchor, null, &recruit_dialogue, bindings, false, .{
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
                try compileSceneryStage(allocator, index, program_id, conditions, stage.object)
            else
                try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground),
            .local_choice_transition => if (spec.graph_dialogue) blk: {
                if (scene_init.len != 0) break :blk try compileSceneInitializer(allocator, spec, entities, scene_init, index, program_id, conditions);
                if (camera_transfer) break :blk try compileCameraTransfer(allocator, spec.camera_transfer.?, program_id, conditions, selection);
                if ((spec.camera_composition or spec.graph_scouting) and !interaction and spec.direct_warps[index] == null and cameraPushSource(data, main_body, entity) != null) {
                    const push = cameraPushSource(data, main_body, entity) orelse return error.UnsupportedScript;
                    break :blk try compileCameraPush(allocator, push, index, program_id, conditions, selection);
                }
                if (stage_stream) |stages| break :blk try compileGraphStages(allocator, index, program_id, conditions, stages);
                if (story_init) |flag| break :blk try compileGraphStoryInit(allocator, index, program_id, conditions, flag);
                if (standalone_story) |flag| break :blk try compileStoryInitializer(allocator, index, program_id, conditions, flag, false);
                if (relocation_init) break :blk try compileGraphRelocationInit(allocator, index, program_id, conditions, spec.graph_relocation.?);
                if (spec.graph_chests and interaction) {
                    if (discoveredChest(data, entity)) |chest| break :blk try compileChest(allocator, main_body, chest, bindings, spec.id, index, entity, program_id, conditions, &content_texts);
                }
                if (spec.graph_money_chest and interaction) {
                    if (discoveredMoneyChest(data, entity)) |chest| break :blk try compileMoneyChest(allocator, chest, spec.id, index, entity, program_id, conditions, &content_texts);
                }
                if (interaction and ((spec.graph_currency_chest and graphSavePoint(data, entity)) or
                    (std.mem.eql(u8, spec.id, "vc5_room_0") and index == 6 and graphSavePoint(data, entity)) or
                    (spec.graph_staged_chest == .neclord and index == 12 and simpleSavePoint(data, entity)) or
                    ((spec.simple_composition != null or spec.graph_capital_departure or spec.graph_valeria_return or spec.graph_flagged_scene == .chest_with_battle or spec.graph_soniere_escape) and simpleSavePoint(data, entity)) or
                    (spec.graph_mansion_reunion and mansionSavePoint(data, entity))))
                {
                    var commands = array(allocator);
                    var service = try command(allocator, "service");
                    try put(allocator, &service, "facility", try str(allocator, "save_point"));
                    try add(allocator, &commands, .{ .object = service });
                    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
                    var empty_anchors = array(allocator);
                    break :blk try finishChoiceProgram(allocator, try str(allocator, program_id), index, "interaction", conditions, selection, commands, &empty_anchors);
                }
                if (spec.direct_warps[index] != null) {
                    var warp = try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground);
                    if (interaction) warp.program.object.getPtr("trigger").?.* = try str(allocator, "interaction");
                    break :blk warp;
                }
                if (spec.graph_closed_inn and graphClosedInn(data, entity))
                    break :blk try compileGraphClosedInn(allocator, spec.id, index, program_id, conditions, selection, &recruit_dialogue);
                if (spec.graph_dock_upgrade and dockUpgrade(data, entity))
                    break :blk try compileDockUpgrade(allocator, spec.id, program_id, index, conditions, selection, &recruit_dialogue);
                const owner: ?std.json.Value = if (spec.graph_owners[index]) |i| try str(allocator, try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ spec.id, i, entities[i].id })) else null;
                if (spec.graph_staged_chest == .fire_spear and index == 2) {
                    // The reference wraps the source grant in authored
                    // dialogue and a separate full-inventory continuation.
                    const id = try str(allocator, program_id);
                    var cmds = array(allocator);
                    var local_anchors = array(allocator);
                    try authoredDialogue(allocator, &recruit_dialogue, spec.id, id, &.{ "The Fire Spears are ready.", "Ask Kun To about shipping them." }, false, &cmds, &local_anchors);
                    const grant_index = cmds.items.len;
                    const inventory: field_ast.InventoryEdit = .{ .give = "fire_spear", .failure_target = 0 };
                    var grant = try command(allocator, "shared_inventory_edit");
                    try put(allocator, &grant, "inventory", inventory);
                    try add(allocator, &cmds, .{ .object = grant });
                    var story = try command(allocator, "story_or");
                    try put(allocator, &story, "flag", try storyFlag(allocator, 199, 32));
                    try add(allocator, &cmds, .{ .object = story });
                    try authoredDialogue(allocator, &recruit_dialogue, spec.id, id, &.{"Received the Fire Spears."}, false, &cmds, &local_anchors);
                    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                    cmds.items[grant_index].object.getPtr("inventory").?.object.getPtr("failure_target").?.* = integer(@intCast(cmds.items.len));
                    try authoredDialogue(allocator, &recruit_dialogue, spec.id, id, &.{"There is no room for the cargo."}, false, &cmds, &local_anchors);
                    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                    break :blk try finishChoiceProgram(allocator, id, index, "interaction", conditions, selection, cmds, &local_anchors);
                }
                if (spec.graph_guarded_choices == .inn_trade and interaction and index == 9) {
                    var commands = array(allocator);
                    var story = try command(allocator, "story_or");
                    try put(allocator, &story, "flag", try storyFlag(allocator, 0xA3, 0x20));
                    try add(allocator, &commands, .{ .object = story });
                    var service = try command(allocator, "service");
                    try put(allocator, &service, "facility", try str(allocator, "card_game"));
                    try add(allocator, &commands, .{ .object = service });
                    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
                    var anchors_unused = array(allocator);
                    var compiled_card = try finishChoiceProgram(allocator, try str(allocator, program_id), index, "interaction", conditions, selection, commands, &anchors_unused);
                    var card_owners = array(allocator);
                    try add(allocator, &card_owners, owner orelse return error.UnsupportedScript);
                    try put(allocator, &compiled_card.program.object, "owner_actors", .{ .array = card_owners });
                    break :blk compiled_card;
                }
                if (spec.graph_kirov and interaction and callbackScene(sourceTail(data, entity.stream_offsets[2])) == .kirov_cups) {
                    var commands = array(allocator);
                    var story = try command(allocator, "story_or");
                    try put(allocator, &story, "flag", try storyFlag(allocator, 0xA2, 0x20));
                    try add(allocator, &commands, .{ .object = story });
                    var service = try command(allocator, "service");
                    try put(allocator, &service, "facility", try str(allocator, "cup_game"));
                    try add(allocator, &commands, .{ .object = service });
                    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
                    var empty_anchors = array(allocator);
                    var compiled_cups = try finishChoiceProgram(allocator, try str(allocator, program_id), index, "interaction", conditions, selection, commands, &empty_anchors);
                    var owners = array(allocator);
                    try add(allocator, &owners, owner orelse return error.UnsupportedScript);
                    try put(allocator, &compiled_cups.program.object, "owner_actors", .{ .array = owners });
                    break :blk compiled_cups;
                }
                const graph = try region.fieldGraphProjected(allocator, data, entity.stream_offsets[2].?, 512, null, spec.graph_later_castle);
                defer graph.deinit(allocator);
                if (spec.graph_recovery and interaction) {
                    if (graphRecoveryMenu(data, graph)) |menu| break :blk try compileGraphRecovery(allocator, data, record, menu, spec.id, index, program_id, conditions, selection, &content_texts);
                }
                if (graphCustomization(data, graph)) |facility| {
                    if (!spec.facilities.contains(facility)) return error.UnsupportedScript;
                    break :blk try compileGraphCustomization(allocator, spec.id, index, program_id, conditions, selection, &recruit_dialogue, facility);
                }
                if (interaction) {
                    const optional = if (rocklandCupGame(data, spec.id, entity)) "cup_game" else if (spec.graph_departure) graphOptionalGame(data, entity) else null;
                    if (optional) |facility| {
                        var commands = array(allocator);
                        var service = try command(allocator, "service");
                        try put(allocator, &service, "facility", try str(allocator, facility));
                        try add(allocator, &commands, .{ .object = service });
                        try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
                        var empty_anchors = array(allocator);
                        break :blk try finishChoiceProgram(allocator, try str(allocator, program_id), index, "interaction", conditions, selection, commands, &empty_anchors);
                    }
                }
                const x = selectionRange(selection, .hero_x_inclusive);
                const y = selectionRange(selection, .hero_y_inclusive);
                const temporary = if (spec.graph_temporary) graphTemporaryCast(graph, spec.graph_party_ids, half_width, half_height) else null;
                const count_join = if (spec.graph_count_join and interaction) graphCountJoin(data, entity, graph, spec.graph_party_ids) else null;
                const seifu = if (spec.graph_seifu) seifuSequence(data, entity, spec.number) else null;
                const cast = if (!interaction and spec.graph_ordinary_cast_scene != null) ordinaryCastScene(data, entities, index) else null;
                const motion: ?GraphMotion = if (spec.graph_motion) .{
                    .room_number = spec.number,
                    .scenery_scene = spec.graph_scenery_scene,
                    .gregminster_opening = spec.graph_gregminster_opening,
                    .warriors_house = spec.graph_warriors_house,
                    .grid = ground.?,
                    .interaction = interaction,
                    .party_ids = spec.graph_party_ids,
                    .departure = if (spec.graph_departure) graphDepartureSource(data, entity, try readU16(data, section + 0x24)) else null,
                    .council = (spec.graph_departure or spec.graph_later_castle) and graphCouncil(graph),
                    .headquarters = spec.graph_departure,
                    .service_extents = spec.service_extents,
                    .main_body = main_body,
                    .bathhouse = spec.graph_departure and interaction and graphBathhouse(data, entity),
                    .handoffs = spec.graph_handoffs,
                    .counter = spec.graph_counter,
                    .counter_menu = counter_menu != null or (spec.toran_welcome_hall and index == 5),
                    .toran_welcome_hall = spec.toran_welcome_hall,
                    .counter_reply = coordinate_reply,
                    .temporary = temporary,
                    .slot_join = if (interaction) graphSlotJoin(data, section, entity, graph, temporary) else null,
                    .count_join = count_join,
                    .count_reward = if (spec.graph_count_reward and count_join != null) graphCountReward(data, graph, count_join.?, entities, try readU16(data, section + 0x24)) else null,
                    .gift = spec.graph_departure and graphGuardedGift(data, entity),
                    .crystal_gift = if (index == 1 or index == 2) spec.graph_crystal_gifts else null,
                    .reply_hero_track = index == 3 and spec.graph_linear_spatial_reply == .resident_track,
                    .placed_fade_recruit = index == 0 and spec.graph_placed_fade_recruit,
                    .recruit_conversation = if (interaction) spec.graph_recruit_conversation else null,
                    .ordinary_cast_scene = cast,
                    .vz1_delay_only = spec.graph_vz1_delay_only,
                    .guarded_choice = spec.graph_guarded_choices,
                    .reserve_growth_pc = if (spec.graph_reserve_growth) graphReserveGrowth(data, entity, graph) else null,
                    .chest_room = spec.graph_chests,
                    .staged_chest = spec.graph_staged_chest,
                    .keyaki = spec.graph_keyaki,
                    .rikon = spec.graph_rikon,
                    .gate = spec.graph_gate,
                    .gate_reset = spec.graph_gate_reset,
                    .gate_swap_pc = if (spec.graph_gate_reset and !interaction and gateSwap(data, entity, try readU16(data, section + 0x24), half_width, half_height) != null)
                        entity.stream_offsets[2].? + 3
                    else
                        null,
                    .currency_choice = spec.graph_currency_chest and interaction and for (graph.instructions, 0..) |_, i| {
                        if (graphCurrencySwitch(graph, i)) break true;
                    } else false,
                    .story_choice = spec.graph_relocation != null and !interaction and
                        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0, 0, 3, 19, 20, 3 }),
                    .relocation = spec.graph_relocation,
                    .reset_exit = spec.graph_relocation != null and graphResetExit(data, entity) != null,
                    .fade_placement = if (spec.graph_fade_placement and interaction and entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null)
                        graphFadePlacement(data, graph, try readU16(data, section + 0x24), half_width, half_height)
                    else
                        null,
                    .party_departure = if (spec.graph_party_departure and interaction) graphPartyDeparture(data, entity, graph, spec.graph_party_ids) else null,
                    .recovery_room = spec.graph_recovery,
                    .town_recruit_scene = spec.graph_town_recruit_scene and (interaction or townRehearsal(data, entity)),
                    .audience = spec.graph_audience and (!interaction or fieldAudience(data, entity)),
                    .town_performance = spec.graph_town_performance,
                    .party_reunion = spec.graph_party_reunion and (!interaction or reunionDeparture(data, entity)),
                    .harbor_briefing = spec.graph_harbor_briefing,
                    .dock_upgrade = spec.graph_dock_upgrade,
                    .manor_recruit = spec.graph_manor_recruit,
                    .palace_library = spec.graph_palace_library,
                    .mansion_reunion = spec.graph_mansion_reunion,
                    .night_inn = spec.graph_night_inn,
                    .manor_inn = spec.graph_manor_inn,
                    .kirinji_reward = spec.graph_kirinji_reward and index == 1,
                    .hydra_return = spec.graph_hydra_return,
                    .hideout_raid = spec.graph_hideout_raid,
                    .castle_muster = spec.graph_castle_muster,
                    .capital_departure = spec.graph_capital_departure,
                    .checkpoint_departure = spec.graph_checkpoint_departure,
                    .flagged_scene = spec.graph_flagged_scene,
                    .seifu_sequence = seifu,
                    .battle_directory = if (spec.graph_kouan_rescue and (index == 13 or index == 14)) spec.graph_battle_directory else if ((spec.graph_staged_chest == .golem and index == 3) or (spec.graph_staged_chest == .neclord and index == 9)) spec.graph_track_battle_directory else if (spec.graph_guarded_choices == .challenge and index == 3) spec.graph_guarded_challenge else if (flaggedScene(data, entity) == .scripted_battle or flaggedScene(data, entity) == .chest_with_battle or
                        (spec.graph_toran_departure and toranDeparturePhase(sourceTail(data, entity.stream_offsets[2])) == .fight) or
                        gregminsterReturnPhase(sourceTail(data, entity.stream_offsets[2])) == .fight or
                        callbackScene(sourceTail(data, entity.stream_offsets[2])) == .castle_battle or
                        callbackScene(sourceTail(data, entity.stream_offsets[2])) == .castle_rescue_battle or
                        callbackScene(sourceTail(data, entity.stream_offsets[2])) == .kirov_battle or
                        ruinedCapitalBattle(entity, sourceTail(data, entity.stream_offsets[2]))) spec.graph_battle_directory else if (spec.graph_track_battle_directory != null and
                        (if (spec.graph_chests) terminalChestBattleSource(data, entities, index) != null else terminalTrackBattleSource(data, entities, index)))
                        spec.graph_track_battle_directory
                    else
                        null,
                    .later_castle = spec.graph_later_castle,
                    .founding_council = spec.graph_founding_council,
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
                    } else if ((x != null or y != null) and !spec.graph_hideout_raid and !(spec.graph_keyaki and index == 15) and !(spec.graph_rikon and (index == 17 or index == 18)) and
                        !(spec.graph_scenery_scene == .castle_relocation and std.mem.eql(u8, spec.id, "vb5b4_room_3") and index >= 6 and index <= 8) and
                        !(spec.graph_night_inn and (index == 3 or index == 5) and region.saradyTeaContinuation(data, 0x22A90, 0x22BFC) != null) and
                        !lorimarProjection(callbackScene(sourceTail(data, entity.stream_offsets[2]))) and
                        callbackScene(sourceTail(data, entity.stream_offsets[2])) != .village_return and
                        callbackScene(sourceTail(data, entity.stream_offsets[2])) != .tigerwolf_terrace and
                        callbackScene(sourceTail(data, entity.stream_offsets[2])) != .late_village_arrival and
                        callbackScene(sourceTail(data, entity.stream_offsets[2])) != .castle_rescue_exit_warning and
                        callbackScene(sourceTail(data, entity.stream_offsets[2])) != .scouting_battle and !(spec.graph_night_inn and !interaction and
                        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0, 0, 5, 10, 20, 1 })) and !(spec.graph_town_performance and !interaction and
                        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x41, 6, 0x17 })) and
                        (if (seifu) |phase| seifuBattle(phase) == null else true) and spec.graph_scenery_scene != .conveyors and
                        spec.graph_scenery_scene != .mansion_ladder and !(spec.graph_scenery_scene == .lock and index >= 5 and index <= 14) and
                        !(spec.graph_scenery_scene == .prison_doors and prisonBattle(index) != null))
                        try outsidePredicate(allocator, ground.?, event.terms)
                    else
                        null,
                } else null;
                const point: collision.Point = if (spec.graph_scenery_scene == .kwanda_resolution and index != 4) .{ .x = 160, .y = 176 } else if (placed) .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 } else if (x != null and y != null) .{
                    .x = @max(0, @min(@as(i64, half_width - 1), @divTrunc(x.?.first + @min(x.?.last, half_width - 1), 2))) * 8,
                    .y = @max(0, @min(@as(i64, half_height - 1), @divTrunc(y.?.first + @min(y.?.last, half_height - 1), 2))) * 8,
                } else .{ .x = @as(i64, half_width / 2) * 8, .y = @as(i64, half_height / 2) * 8 };
                break :blk try compileGraphDialogue(allocator, data, record, spec.id, graph, entity.stream_offsets[0], index, program_id, conditions, selection, point, owner, &recruit_dialogue, bindings, spec.graph_teleport and entity.id == 97, motion);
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
                const id = try str(allocator, program_id);
                var cmds = array(allocator);
                var service_anchors = array(allocator);
                try recruit_dialogue.line(allocator, data, record, spec.id, id, .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 }, greeting.line, &cmds, &service_anchors);
                try appendReplyTiming(allocator, &cmds, .{ .wait = true });
                try add(allocator, &cmds, try serviceCommand(allocator, data, 3, greeting.service, bindings));
                try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                break :blk try finishChoiceProgram(allocator, id, index, "interaction", conditions, selection, cmds, &service_anchors);
            } else if (spec.standalone_service == index) blk: {
                var cmds = array(allocator);
                var service_anchors = array(allocator);
                try add(allocator, &cmds, try serviceCommand(allocator, data, 3, boundedService(data, entity).?, bindings));
                try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                break :blk try finishChoiceProgram(allocator, try str(allocator, program_id), index, "interaction", conditions, selection, cmds, &service_anchors);
            } else if (spec.local_choice != null and spec.local_choice.?.entity == index)
                try compileLocalChoice(allocator, data, record, spec.local_choice.?.menu, spec.id, index, program_id, conditions, selection, .{
                    .x = if (placed) @as(i64, entity.x_half) * 8 else @as(i64, half_width / 2) * 8,
                    .y = if (placed) @as(i64, entity.y_half) * 8 else @as(i64, half_height / 2) * 8,
                }, &content_texts)
            else if (interaction)
                try compileConversation(allocator, data, record, spec, index, entity, program_id, conditions, selection, "interaction", alignment, placed, half_width, half_height, bindings, portraits, content_texts.items.len)
            else
                try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground),
            .floor_menu => try compileFloorMenu(allocator, data, spec, index, program_id, conditions, selection, .{
                .x = @as(i64, half_width / 2) * 8,
                .y = @as(i64, half_height / 2) * 8,
            }, &content_texts),
            .service => try compileService(allocator, data, spec, index, entity, program_id, bindings),
            .money_conversation => try compileMoneyConversation(allocator, data, spec, index, entity, program_id, conditions, selection, body_text_count),
            .story_interaction => try compileStoryProgram(allocator, data, index, entity, program_id, conditions, selection, "interaction", false),
            .mixed_story => if (interaction)
                try compileConversation(allocator, data, record, spec, index, entity, program_id, conditions, selection, "interaction", alignment, placed, half_width, half_height, bindings, portraits, body_text_count)
            else
                try compileStoryProgram(allocator, data, index, entity, program_id, conditions, selection, "none", true),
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
                try compileOrdinaryDialogue(allocator, data, spec, index, entity, program_id, conditions, selection, alignment.?, half_width, half_height, body_text_count)
            else
                try compileRoomTransition(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground.?),
            // Parity-only: Python freezes 0B00/0B80 dialogue anchors to source
            // positions; source descriptor/Hero anchoring remains unresolved.
            .conversation_transition => if (spec.service_entity != 255 and index == spec.service_entity)
                try compileService(allocator, data, spec, index, entity, program_id, bindings)
            else if (interaction)
                try compileConversation(allocator, data, record, spec, index, entity, program_id, conditions, selection, "interaction", alignment, placed, half_width, half_height, bindings, portraits, body_text_count)
            else
                try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground),
            .transition_conversation => if (interaction)
                try compileConversation(allocator, data, record, spec, index, entity, program_id, conditions, selection, "interaction", alignment, placed, half_width, half_height, bindings, portraits, body_text_count)
            else
                try compileQualifiedWarp(allocator, data, spec, index, entity, program_id, conditions, selection, transition_ground),
            .conversation, .speaker_conversation, .conversation_service, .doorway => try compileConversation(allocator, data, record, spec, index, entity, program_id, conditions, selection, if (interaction) "interaction" else "none", alignment, placed, half_width, half_height, bindings, portraits, body_text_count),
        };
        var classification_terms = if (interaction and !inherited_actor and !spec.graph_founding_council) try conditionTerms(allocator, classification) else classification.terms;
        if (spec.shop_owner == index) classification_terms = classification.terms;
        if (spec.recruit_offer != null and ((spec.recruit_offer.?.entity == index and entity.id != 0) or
            (spec.recruit_offer.?.offer.character == 70 and entity.id == 70 and !inherited_actor))) classification_terms = classification.terms;
        if (spec.graph_money_chest and qualified and interaction and chestRecruitGuard(data, entity) != null) classification_terms = classification.terms;
        if (spec.graph_motion and entity.flags == 0x0203 and reviewedFlaggedInteraction(data, entity)) classification_terms = classification.terms;
        if (!qualified and interaction and spec.direct_warps.len != 0 and discoveredInertProp(data, entity)) {
            classification_terms = try conditionTerms(allocator, event);
        }
        // The reference also counts the ordinary inherited event e02
        // when retaining its constructor's complete visibility terms.
        const graph_actor_owner = spec.graph_dialogue and
            (std.mem.indexOfScalar(?usize, spec.graph_owners, index) != null or (toranMusterRoom(spec.id) and index == 1));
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
            !(spec.graph_kirinji_reward and index == 1))
        {
            classification_terms = conditions;
        }
        const council_respondent = ((spec.number == 6 and std.mem.endsWith(u8, spec.file, "/VB5B3.BIN")) or
            (std.mem.eql(u8, spec.id, "vb5c4_room_8") and (index == 4 or index == 5))) and
            (entity.id == 30 or entity.id == 37) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 32, 1, 0x10, @intCast(entity.id), 6 });
        const seed_proxy = spec.graph_motion and entity.id == 0 and kalekkaSeedProxy(data, entity);
        const classification_out = if (recruit_proxy or (spec.graph_checkpoint_departure and entity.id == 82 and !interaction and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 0x11, 82, 6 }) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 9, 0xA5, 0x80, 7, 18, 1 })))
            Predicate{ .present = true, .terms = &.{} }
        else if (spec.graph_mina_dance and (index == 5 or index == 8 or index == 11))
            // These displayed patrons borrow visibility from their event;
            // the adjacent talk points remain separate placed records.
            Predicate{ .present = true, .terms = try conditionTerms(allocator, event) }
        else if (council_respondent or (spec.graph_milich_town and index == 12))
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
        if (compiled) |program| try recordProgramStoryIndices(program.program, &story_indices);
        const is_initialization = entity.flags & 0x10 != 0;
        const init_ord: ?i64 = if (is_initialization) @intCast(initialization_order) else null;
        if (is_initialization) initialization_order += 1;
        const trigger: []const u8 = if (is_initialization) "initialization" else if (interaction) "interaction" else "ordinary";
        const placement: []const u8 = if (is_character)
            (if (placed) "placed" else if (entity.x_half == 0 and entity.y_half == 0) "unpositioned" else "off_map_staging")
        else if (interaction and !inherited_actor and placed) "placed" else "not_applicable";
        if (!is_character and !inherited_actor and interaction and placed) placed_event = true;

        var position = object(allocator);
        try put(allocator, &position, "source_x", integer(entity.x_half));
        try put(allocator, &position, "source_y", integer(entity.y_half));
        try put(allocator, &position, "x", integer(@as(i64, entity.x_half) * 8));
        try put(allocator, &position, "y", integer(@as(i64, entity.y_half) * 8));
        try put(allocator, &position, "placement", try str(allocator, placement));

        var event_ref = object(allocator);
        try put(allocator, &event_ref, "reference", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_entity_{d:0>2}_stream", .{ spec.id, index })));
        try put(allocator, &event_ref, "status", try str(allocator, if (compiled != null) "resolved" else "source_only"));
        try put(allocator, &event_ref, "program_id", if (compiled != null) try str(allocator, program_id) else std.json.Value{ .null = {} });

        const basename = spec.file[std.mem.lastIndexOfScalar(u8, spec.file, '/').? + 1 ..];
        var prefix_buffer: [3]u8 = undefined;
        @memcpy(prefix_buffer[0..3], basename[0..3]);
        for (&prefix_buffer) |*c| c.* = std.ascii.toLower(c.*);

        var pop_entity = object(allocator);
        try put(allocator, &pop_entity, "id", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_entity_{d:0>2}", .{ spec.id, index })));
        try put(allocator, &pop_entity, "source_order", integer(@intCast(index)));
        try put(allocator, &pop_entity, "record_role", try str(allocator, if (is_initialization) "initialization" else if (is_character) "character" else "event"));
        try put(allocator, &pop_entity, "population_candidate", boolean(!is_initialization and is_character and entity.flags & 0x101 != 0));
        try put(allocator, &pop_entity, "source_character_id", if (is_character) integer(entity.id) else std.json.Value{ .null = {} });
        try put(allocator, &pop_entity, "resource_id", if (is_character) try str(allocator, try std.fmt.allocPrint(allocator, "{s}_character_{d:0>3}", .{ prefix_buffer, entity.id })) else std.json.Value{ .null = {} });
        try put(allocator, &pop_entity, "resource_domain", if (is_character) try str(allocator, if (entity.flags & 0x200 != 0) "active_party_character" else "area_character_context") else std.json.Value{ .null = {} });
        try put(allocator, &pop_entity, "position", .{ .object = position });
        try put(allocator, &pop_entity, "classification", try predicateValue(allocator, classification_out));
        const event_out = if (spec.graph_scenery_scene == .kwanda_resolution and index == 4) resolved: {
            var terms: std.ArrayList(Term) = .empty;
            try terms.appendSlice(allocator, event.terms);
            const choice = compiled orelse return error.UnsupportedScript;
            for (choice.program.object.get("conditions").?.array.items) |item| try terms.append(allocator, try conditionTermFromValue(item));
            break :resolved Predicate{ .present = event.present, .terms = try terms.toOwnedSlice(allocator) };
        } else if (party_proxy or (spec.graph_founding_council and (index == 5 or index == 6)) or (spec.graph_hideout_raid and hideoutSourceOnly(data, entity))) filtered: {
            var terms: std.ArrayList(Term) = .empty;
            for (event.terms) |term| {
                if (term.kind != .party_excludes or (staged_party_guard and scene_init.len != 0 and laterCastleSetupGuard(sourceTail(data, entity.stream_offsets[1])))) {
                    try terms.append(allocator, term);
                }
            }
            if (viktor_proxy) try terms.appendSlice(allocator, conditions);
            break :filtered Predicate{ .present = event.present, .terms = try terms.toOwnedSlice(allocator) };
        } else event;
        population_extended = population_extended or spec.kind == .cross_transition or spec.kind == .service or spec.kind == .conversation_service or spec.kind == .money_conversation or spec.service_entity != 255 or
            extendedPopulation(classification_out, if (spec.graph_forest_gate) event_out else event);
        try put(allocator, &pop_entity, "event_selection", try predicateValue(allocator, event_out));
        try put(allocator, &pop_entity, "trigger", try str(allocator, trigger));
        try put(allocator, &pop_entity, "initialization_order", if (init_ord) |order| integer(order) else std.json.Value{ .null = {} });
        try put(allocator, &pop_entity, "event", .{ .object = event_ref });
        try add(allocator, &population_entities, .{ .object = pop_entity });

        if (compiled) |binding| {
            var program = binding;
            if (spec.camera_transfer != null and spec.camera_transfer.?.pan != null) {
                // The independently lowered pan packet appends its empty
                // selection after the pre-built command list.
                const terms = program.program.object.get("selection").?;
                _ = program.program.object.orderedRemove("selection");
                try put(allocator, &program.program.object, "selection", terms);
            }
            if (initializer_actor and interaction and !inherited_actor) {
                const actor = try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ spec.id, index, entity.id });
                try put(allocator, &program.program.object, "owner_actor", try str(allocator, actor));
                has_initializer_owner = true;
            }
            if (program.text_value != null) body_text_count += 1;
            var pop_program = object(allocator);
            try put(allocator, &pop_program, "id", try str(allocator, program_id));
            try put(allocator, &pop_program, "namespace", try str(allocator, packet_schema));
            try put(allocator, &pop_program, "content_id", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_field_events", .{spec.id})));
            try add(allocator, &population_programs, .{ .object = pop_program });
            try add(allocator, &content_programs, program.program);
            if (program.prefix) |prefix| {
                const text_index = @as(i64, @intCast(prefix_texts.items.len));
                const image_index = @as(i64, @intCast(images.items.len));
                try add(allocator, &prefix_texts, prefix.text_value);
                try add(allocator, &images, prefix.image_value);
                var prefix_obj = object(allocator);
                try put(allocator, &prefix_obj, "program", try str(allocator, program_id));
                try put(allocator, &prefix_obj, "command", integer(@intCast(prefix.command_index)));
                try put(allocator, &prefix_obj, "box", integer(0));
                try put(allocator, &prefix_obj, "image", integer(image_index));
                try put(allocator, &prefix_obj, "text", integer(text_index));
                try add(allocator, &prefixes, .{ .object = prefix_obj });
            }
            if (program.text_value) |text_value| try add(allocator, &content_texts, text_value);
            for (program.anchors) |anchor| {
                var value = anchor;
                if (initializer_actor and interaction and value.object.orderedRemove("point")) {
                    try put(allocator, &value.object, "interaction_actor", boolean(true));
                }
                try add(allocator, &anchors, value);
            }
        }

        const duplicate_shop_actor = spec.shared_shop.len != 0 and spec.shop_owner == null and
            sharedShopResident(data, entity, spec.shop_character) and entity.id != spec.shop_character;
        // The boarding constructor has a sibling record even though that
        // record projects as an ordinary event, not an owned interaction.
        const staged_owner = (spec.graph_rikon and index == 0) or (spec.graph_motion and !placed and ((entity.x_half == 0xFF and entity.y_half == 0xFF) or
            (entity.x_half == 254 and entity.y_half == 254 and callbackScene(sourceTail(data, entity.stream_offsets[2])) == .tigerwolf_meeting) or
            (entity.x_half == 254 and entity.y_half == 254 and callbackScene(sourceTail(data, entity.stream_offsets[2])) == .siege_greeting) or
            (spec.graph_hideout_raid and hideoutSourceOnly(data, entity))) and for (spec.graph_owners) |owner_index|
        {
            if (owner_index == index) break true;
        } else false);
        const seek_cast = qualified and entity.flags == 0x0403 and entity.id == 255 and
            seekValleyLanding(sourceTail(data, entity.stream_offsets[2]));
        const dragon_cast = spec.graph_dragon_return and qualified and entity.flags == 0x0403 and entity.id == 255;
        const castle_cast = qualified and entity.flags == 3 and entity.id == 10 and entity.x_half == 255 and entity.y_half == 255 and
            callbackScene(sourceTail(data, entity.stream_offsets[2])) == .castle_battle;
        const rescue_cast = qualified and entity.flags == 3 and entity.id == 121 and entity.x_half == 254 and entity.y_half == 254 and
            callbackScene(sourceTail(data, entity.stream_offsets[2])) == .castle_rescue_battle;
        const qlon_cast = qualified and entity.flags == 3 and entity.id == 28 and entity.x_half == 254 and entity.y_half == 254 and
            callbackScene(sourceTail(data, entity.stream_offsets[2])) == .qlon_release;
        const lorimar_cast = qualified and entity.flags == 3 and entity.id == 35 and entity.x_half == 254 and entity.y_half == 254 and
            callbackScene(sourceTail(data, entity.stream_offsets[2])) == .lorimar_reply;
        const entrance_cast = spec.graph_seifu and spec.number == 0 and seifuSequence(data, entity, 0) == .entrance;
        if (is_character and (placed or (spec.wheel != null and index == 6) or staged_owner or initializer_actor or seek_cast or dragon_cast or castle_cast or rescue_cast or qlon_cast or lorimar_cast or entrance_cast or castleDockUnboundReply(data, entity))) {
            const clip_key = try std.fmt.allocPrint(allocator, "{s}_character_{d:0>3}", .{ spec.id, entity.id });
            if (duplicate_shop_actor and !art.resident_rules) continue;
            const clip = clips.get(clip_key) orelse {
                // The two opening actors keep their marked population
                // records, but neither has a room clip in the reference.
                if (spec.graph_mina_dance and ((index == 0 and entity.id == 17) or
                    (index == 1 and entity.id == 21))) continue;
                // The final-war crowd remains in population; the
                // reference art only has clips for the two principals.
                if (spec.graph_motion and std.mem.eql(u8, spec.id, "vaad_room_0") and entities.len == 38 and index >= 6 and
                    callbackScene(sourceTail(data, entities[3].stream_offsets[2])) == .palace_war and
                    entity.flags == 3 and (entity.id == 122 or (entity.id >= 180 and entity.id <= 186)) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 8, 33, 16, 6, 0xFF }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) continue;
                if (std.mem.eql(u8, spec.id, "vb5bg_room_2") and index == 5 and entity.id == 64) continue;
                if (spec.graph_early_inn_visit and entity.flags == 3 and (entity.id == 1 or entity.id == 2) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x17, if (entity.id == 1) 0x80 else 1, 0x12, 1, @as(u8, @intCast(entity.id)), 0x1C, 1, 4, if (entity.id == 1) 3 else 2, 2, 0x18, 0xFD })) continue;
                if (spec.graph_scenery_scene == .shasarazade_arrival and entity.flags == 3) continue;
                if (spec.graph_motion and spec.number == 4 and std.mem.endsWith(u8, spec.file, "/VB7.BIN") and
                    (entity.id == 3 or entity.id == 35 or entity.id == 1 or entity.id == 2) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 12, 0x40, 6 }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) continue;
                // This placed active-party candidate is retained in the
                // population packet, but the reference has no clip or event.
                if (spec.graph_seifu and spec.number == 9 and index == 11 and !qualified and
                    entity.flags == 0x0203 and entity.id == 255 and entity.x_half == 31 and entity.y_half == 13 and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 3, 0x20, 8, 3, 0x80, 6, 0xFF }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) continue;
                if (spec.graph_qlon and (entity.id == 35 or entity.id == 17) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 0xE7, 2, 8, 0xC5, 8, 6, 0xFF, 1 }) and
                    std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) continue;
                if (night_position != null or (spec.graph_castle_muster and castleMusterWithoutArt(data, entity)) or
                    castleDockRescue(sourceTail(data, entity.stream_offsets[2])) or
                    (spec.graph_toran_departure and toranDeckReturn(data, entity)) or
                    (entity.flags == 0x0203 and reviewedFlaggedInteraction(data, entity)) or
                    flaggedScene(data, entity) == .scripted_battle or flaggedScene(data, entity) == .chest_with_battle or
                    (spec.graph_flagged_scene == .moravia_recruit and entity.id == 27 and !qualified)) continue;
                return error.ArtClipMissing;
            };
            const actor_id = try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ spec.id, index, entity.id });
            const extra_bank = clip.party_graphic or clip.direction_count < 4;
            if (extra_bank and (!placed or !source_entity.constructsActor())) continue;
            if (extra_bank or duplicate_shop_actor or (zero_resident and !entity.wanderingResident()))
                try add(allocator, &previous_actor_omissions, integer(@intCast(index)));
            const facing: @FieldType(RoomActor, "facing") = if (source_entity.constructsActor()) blk: {
                if (!classification.present or classification.end + 2 > data.len) return error.SourceShort;
                break :blk @fromBackingInt(@intCast(data[classification.end + 1] & 3));
            } else .down;
            if (@backingInt(facing) >= clip.direction_count) return error.MissingResidentPose;
            const actor: RoomActor = .{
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
            };
            try add(allocator, &actors, try packetValue(allocator, actor));
            var actor_ref = object(allocator);
            try put(allocator, &actor_ref, "id", try str(allocator, actor_id));
            try add(allocator, &content_actors, .{ .object = actor_ref });
        }
    }

    if (spec.wheel) |media| try appendWheelActors(allocator, data, media, &actors, &content_actors);
    if (spec.toran_intruder_landing) |landing| try appendToranIntruder(allocator, &recruit_dialogue, spec.id, packet_schema, landing, &anchors, &population_entities, &population_programs, &content_programs, &story_indices);
    if (spec.graph_founding_council) try addFoundingAuthored(allocator, data, section, spec, packet_schema, initialization_order, &recruit_dialogue, &anchors, &population_entities, &population_programs, &content_programs, &story_indices);
    if (spec.graph_later_castle or spec.founding_prison_grants) try addCastleRescue(allocator, data, spec.id, packet_schema, &content_texts, &anchors, &actors, &content_actors, &population_entities, &population_programs, &content_programs, &story_indices);
    const versions = @import("event_runtime").schema_versions;
    var emitted_schema: []const u8 = packet_schema;
    for (content_programs.items) |program| {
        for (program.object.get("commands").?.array.items) |cmd| {
            const kind = std.meta.stringToEnum(field_ast.CommandKind, cmd.object.get("kind").?.string) orelse return error.UnsupportedScript;
            const required_schema: []const u8 = switch (kind) {
                .branch_story_mask => versions.story_query_schema,
                .branch_party_size, .branch_recruit_dead, .branch_actor_side => versions.field_query_schema,
                .branch_party_full => versions.actor_owners_schema,
                .branch_funds => versions.campaign_schema,
                else => continue,
            };
            if (!versions.atLeast(emitted_schema, versions.parseVersion(required_schema).?)) emitted_schema = required_schema;
        }
    }
    for (population_programs.items) |*ref| try put(allocator, &ref.object, "namespace", try str(allocator, emitted_schema));
    var all_texts = array(allocator);
    for (prefix_texts.items) |text_value| try add(allocator, &all_texts, text_value);
    for (content_texts.items) |text_value| try add(allocator, &all_texts, text_value);

    var coordinate = object(allocator);
    try put(allocator, &coordinate, "source_units", try str(allocator, "half_cell"));
    try put(allocator, &coordinate, "pixel_units", try str(allocator, "pixel"));
    try put(allocator, &coordinate, "source_to_pixel", try str(allocator, "pixel = source * 8"));
    try put(allocator, &coordinate, "axes", try str(allocator, "x_right_y_down"));
    try put(allocator, &coordinate, "origin", try str(allocator, "room_top_left"));
    try put(allocator, &coordinate, "source_coordinate_max", integer(255));
    try put(allocator, &coordinate, "pixel_coordinate_max", integer(2040));
    try put(allocator, &coordinate, "room_half_width", integer(half_width));
    try put(allocator, &coordinate, "room_half_height", integer(half_height));

    var population = object(allocator);
    try put(allocator, &population, "schema", try str(allocator, if (placed_event) "suikoden-scene-population/4" else if (population_extended) "suikoden-scene-population/3" else "suikoden-scene-population/2"));
    try put(allocator, &population, "id", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_population", .{spec.id})));
    try put(allocator, &population, "source", .{ .object = source_obj });
    try put(allocator, &population, "coordinate_contract", .{ .object = coordinate });
    try put(allocator, &population, "duplicate_policy", try str(allocator, "preserve_source_records"));
    try put(allocator, &population, "story_values", try storyValues(allocator, &story_indices, false));
    try put(allocator, &population, "programs", .{ .array = population_programs });
    try put(allocator, &population, "entities", .{ .array = population_entities });
    try identify(allocator, &population);

    var content = object(allocator);
    try put(allocator, &content, "schema", try str(allocator, emitted_schema));
    try put(allocator, &content, "id", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_field_events", .{spec.id})));
    try put(allocator, &content, "story_values", try storyValues(allocator, &story_indices, true));
    try put(allocator, &content, "actors", .{ .array = content_actors });
    try put(allocator, &content, "texts", .{ .array = all_texts });
    try put(allocator, &content, "tracks", .{ .array = content_tracks });
    try put(allocator, &content, "programs", .{ .array = content_programs });
    if (versions.atLeast(emitted_schema, 27)) {
        try put(allocator, &content, "forward_branches", boolean(try graphBranchesForward(allocator, content_programs.items)));
    }
    try identify(allocator, &content);

    var configuration = array(allocator);
    for (0..3) |_| {
        var pace = object(allocator);
        try put(allocator, &pace, "normal_pace", integer(3));
        try put(allocator, &pace, "pressed_pace", integer(1));
        try add(allocator, &configuration, .{ .object = pace });
    }
    var dialogue_texts = array(allocator);
    for (all_texts.items) |value| try add(allocator, &dialogue_texts, value);
    var dialogue = object(allocator);
    // Keyaki's initializer-owned reply already has a Hero anchor. It
    // carries an owner for eligibility but needs no dynamic point anchor.
    const village_recap = koboldVillage(spec.id) and for (anchors.items) |anchor| {
        if (anchor.object.get("actor") != null) break true;
    } else false;
    try put(allocator, &dialogue, "schema", try str(allocator, if (village_recap) "suikoden-field-dialogue/9" else if ((has_initializer_owner and !spec.graph_keyaki) or graph_owned or spec.recruit_reply != null or spec.shop_owner != null) "suikoden-field-dialogue/10" else if (spec.wheel != null or spec.kind == .chest_transition or spec.graph_chests or spec.graph_customization or spec.graph_closed_inn or spec.graph_hermitage or spec.graph_scenery_scene == .lock or spec.graph_scenery_scene == .kwanda_resolution) "suikoden-field-dialogue/9" else "suikoden-field-dialogue/8"));
    try put(allocator, &dialogue, "allow_pages", boolean(true));
    try put(allocator, &dialogue, "allow_substitution", boolean(true));
    try put(allocator, &dialogue, "default_speed", try str(allocator, "normal"));
    try put(allocator, &dialogue, "configuration", .{ .array = configuration });
    try put(allocator, &dialogue, "anchors", .{ .array = anchors });
    try put(allocator, &dialogue, "texts", .{ .array = dialogue_texts });
    try put(allocator, &dialogue, "prefixes", .{ .array = prefixes });
    try put(allocator, &dialogue, "images", .{ .array = images });
    try put(allocator, &dialogue, "descriptor_changes", .{ .array = array(allocator) });
    try identify(allocator, &dialogue);

    var binding = object(allocator);
    try put(allocator, &binding, "room", try str(allocator, spec.id));
    try put(allocator, &binding, "population", .{ .object = population });
    try put(allocator, &binding, "content", .{ .object = content });
    try put(allocator, &binding, "dialogue", .{ .object = dialogue });
    try put(allocator, &binding, "actors", .{ .array = actors });
    if (art.resident_rules) try put(allocator, &binding, "resident_collision", try packetValue(allocator, try residentCollision(allocator, data, entities)));
    if (previous_actor_omissions.items.len != 0) try put(allocator, &binding, "previous_actor_omissions", .{ .array = previous_actor_omissions });
    return .{ .object = binding };
}
