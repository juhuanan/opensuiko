//! Graph dialogue and actor movement lowering.
const std = @import("std");
const script_match = @import("../field_script_match.zig");
const matchesActionAt = common_mod.matchesActionAt;
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const items = @import("../items.zig");
const region = @import("../region.zig");
const field_ast = @import("../field_ast.zig");
const graph_text = @import("../field_graph_text.zig");
const TownScene = @import("../field_town_scenes.zig").Scene;
const callback_scenes = @import("../field_callback_scenes.zig");
const CallbackScene = callback_scenes.Scene;
const choreography = @import("../field_graph_choreography.zig");
const field_queries = @import("../field_queries.zig");
const command_builder = @import("../field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const CommandList = std.ArrayList(CommandBuilder);
const CommandKind = field_ast.CommandKind;
const messages = @import("../field_message.zig");
const room_dialogue = @import("../field_dialogue_pool.zig");
const DialogueAnchors = room_dialogue.DialogueAnchors;
const internBodyText = room_dialogue.internBodyText;
const appendBoxDialogue = room_dialogue.appendBoxDialogue;
const DialoguePool = room_dialogue.DialoguePool;
const tokens_mod = @import("../field_tokens.zig");
const decodeTextTokens = tokens_mod.decodeTextTokens;
const speakerTokens = tokens_mod.speakerTokens;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const storyFlagTyped = pred_mod.storyFlagTyped;
const world_maps = @import("../world_maps.zig");

const types_mod = @import("types.zig");
const common_mod = @import("common.zig");
const exits_mod = @import("exits.zig");
const initializers_mod = @import("initializers.zig");
const story_scenes_mod = @import("story_scenes.zig");
const BranchFixup = types_mod.BranchFixup;
const Compiled = types_mod.Compiled;
const EventTracks = types_mod.EventTracks;
const GraphDialogueOptions = types_mod.GraphDialogueOptions;
const GraphMotion = types_mod.GraphMotion;
const ItemBindings = types_mod.ItemBindings;
const RoomGraph = types_mod.RoomGraph;
const TemporaryCast = types_mod.TemporaryCast;
const command = types_mod.command;
const required_recruit_party = types_mod.required_recruit_party;
const acquisitionTokens = common_mod.acquisitionTokens;
const appendFade = common_mod.appendFade;
const appendHeroAlignment = common_mod.appendHeroAlignment;
const appendHeroTrack = common_mod.appendHeroTrack;
const appendInventoryEdit = common_mod.appendInventoryEdit;
const appendPartyChange = common_mod.appendPartyChange;
const appendReplyTiming = common_mod.appendReplyTiming;
const auxiliaryPartyCommand = common_mod.auxiliaryPartyCommand;
const destinationGrid = common_mod.destinationGrid;
const fieldMoneyCommand = common_mod.fieldMoneyCommand;
const finishChoiceProgram = common_mod.finishChoiceProgram;
const fortressChest = common_mod.fortressChest;
const graphCallback = common_mod.graphCallback;
const graphHasInn = common_mod.graphHasInn;
const handoffAt = common_mod.handoffAt;
const initializerActor = common_mod.initializerActor;
const innPrice = common_mod.innPrice;
const isFieldBranch = common_mod.isFieldBranch;
const joinGraphTransitions = common_mod.joinGraphTransitions;
const partyJoin = common_mod.partyJoin;
const queueActorTrack = common_mod.queueActorTrack;
const recruitFlagCommand = common_mod.recruitFlagCommand;
const resolveBranchFixups = common_mod.resolveBranchFixups;
const roomTransition = common_mod.roomTransition;
const serviceCommand = common_mod.serviceCommand;
const sourceTail = common_mod.sourceTail;
const storyFlagCommand = common_mod.storyFlagCommand;
const toranFacing = common_mod.toranFacing;
const toranNightActorName = common_mod.toranNightActorName;
const worldTransition = common_mod.worldTransition;
const constructorReload = exits_mod.constructorReload;
const dragonCastleReturn = exits_mod.dragonCastleReturn;
const dragonTakeoff = exits_mod.dragonTakeoff;
const fortressDeparture = exits_mod.fortressDeparture;
const galleryExitPrefix = exits_mod.galleryExitPrefix;
const hallArrival = exits_mod.hallArrival;
const harborCounterAlign = exits_mod.harborCounterAlign;
const islandFlightExit = exits_mod.islandFlightExit;
const returnToWorld = exits_mod.returnToWorld;
const ruinedDockArrival = exits_mod.ruinedDockArrival;
const seekValleyLanding = exits_mod.seekValleyLanding;
const siblingRoomId = exits_mod.siblingRoomId;
const terminalSelfAlign = exits_mod.terminalSelfAlign;
const tierDeparturePrelude = exits_mod.tierDeparturePrelude;
const toranDeparturePhase = exits_mod.toranDeparturePhase;
const valeriaReturn = exits_mod.valeriaReturn;
const antidoteMusterSite = initializers_mod.antidoteMusterSite;
const appendKakuBoardingTrack = initializers_mod.appendKakuBoardingTrack;
const councilRoomSixReset = initializers_mod.councilRoomSixReset;
const councilSentinelAlignment = initializers_mod.councilSentinelAlignment;
const gregminsterMusterSelector = initializers_mod.gregminsterMusterSelector;
const gregminsterMusterStage = initializers_mod.gregminsterMusterStage;
const gregminsterReturnPhase = initializers_mod.gregminsterReturnPhase;
const isCouncilDismissal = initializers_mod.isCouncilDismissal;
const kakuBoarding = initializers_mod.kakuBoarding;
const kasumiCastleBriefing = initializers_mod.kasumiCastleBriefing;
const lowerSceneryDevice = initializers_mod.lowerSceneryDevice;
const ruinedCapitalCouncil = initializers_mod.ruinedCapitalCouncil;
const alternateDiceProjection = story_scenes_mod.alternateDiceProjection;
const appendGraphHeroPlacement = story_scenes_mod.appendGraphHeroPlacement;
const appendManorPlacement = story_scenes_mod.appendManorPlacement;
const appendPartyLoadAndGrowth = story_scenes_mod.appendPartyLoadAndGrowth;
const castleDockRescue = story_scenes_mod.castleDockRescue;
const castleDockScene = story_scenes_mod.castleDockScene;
const castleGateResetRequest = story_scenes_mod.castleGateResetRequest;
const compileStoryOverride = story_scenes_mod.compileStoryOverride;
const endingBattleHandoff = story_scenes_mod.endingBattleHandoff;
const fixedCharacterGrowth = story_scenes_mod.fixedCharacterGrowth;
const fixedGrowthJoin = story_scenes_mod.fixedGrowthJoin;
const graphCeremonyReturn = story_scenes_mod.graphCeremonyReturn;
const graphContinuationCallback = story_scenes_mod.graphContinuationCallback;
const graphCounterCallback = story_scenes_mod.graphCounterCallback;
const graphCounterReturn = story_scenes_mod.graphCounterReturn;
const graphHeroChoiceCallback = story_scenes_mod.graphHeroChoiceCallback;
const graphHeroChoiceTrack = story_scenes_mod.graphHeroChoiceTrack;
const graphInventoryCast = story_scenes_mod.graphInventoryCast;
const graphOverlayFacility = story_scenes_mod.graphOverlayFacility;
const graphRelocationBody = story_scenes_mod.graphRelocationBody;
const graphTerminalReplyCallback = story_scenes_mod.graphTerminalReplyCallback;
const greatForestGreeting = story_scenes_mod.greatForestGreeting;
const hallDeparture = story_scenes_mod.hallDeparture;
const hallDepartureCallback = story_scenes_mod.hallDepartureCallback;
const koboldVillage = story_scenes_mod.koboldVillage;
const laterCastleSelector = story_scenes_mod.laterCastleSelector;
const lowerCastleRelocation = story_scenes_mod.lowerCastleRelocation;
const lowerFieldBattle = story_scenes_mod.lowerFieldBattle;
const lowerPrisonDoor = story_scenes_mod.lowerPrisonDoor;
const manorInnReset = story_scenes_mod.manorInnReset;
const mansionReload = story_scenes_mod.mansionReload;
const pairedPlacement = story_scenes_mod.pairedPlacement;
const palaceFlightScene = story_scenes_mod.palaceFlightScene;
const partyMember = story_scenes_mod.partyMember;
const releasesRecruitedActor = story_scenes_mod.releasesRecruitedActor;
const reserveRecruit = story_scenes_mod.reserveRecruit;
const rocklandScript = story_scenes_mod.rocklandScript;
const sceneDelayRequest = story_scenes_mod.sceneDelayRequest;
const simpleInteraction = story_scenes_mod.simpleInteraction;
const sonyaDialogueReply = story_scenes_mod.sonyaDialogueReply;
const teoDuelRoom = story_scenes_mod.teoDuelRoom;
const toranMusterRoom = story_scenes_mod.toranMusterRoom;

/// Decides how the source actor movement contributes to the emitted program.
pub const ActorMovement = struct {
    data: []const u8,
    graph: region.FieldGraph,
    entity_index: usize,
    motion: ?*const GraphMotion,
    cast: ?TemporaryCast,
    tier_departure: bool,
    hero_choice: bool,

    pub const Action = union(enum) { omit, play_hero_track: *EventTracks };

    pub fn classify(self: ActorMovement, i: usize, is_target: bool) !Action {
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

pub fn compileGraphDialogue(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, record: region.RoomRecord, room: []const u8, graph: region.FieldGraph, classifier: ?usize, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, point: collision.Point, dialogue: *DialoguePool, bindings: *const ItemBindings, options: GraphDialogueOptions, motion: ?GraphMotion) !Compiled {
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
    const rockland_script = rocklandScript(room, index, graph);
    const forest_greeting = std.mem.eql(u8, room, "vb6_room_0") and greatForestGreeting(graph);
    const palace_audience = std.mem.eql(u8, room, "vaa_room_2") and
        graph.instructions[0].row.pc == 0x50D80 and
        (script_match.Rule{ .opening = &.{ 16, 62, 78, 17, 128, 3 }, .shape = .{ .choices = 1 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 0, 110 } },
            .{ .op = .dialogue_page, .operands = &.{ 0, 0, 26 } },
            .{ .op = .set_story, .operands = &.{ 0, 64 } },
        } }).matchesGraph(data, graph);
    const tea = room_graph.has(.night_inn) and std.mem.eql(u8, room, "va8_room_10") and
        region.saradyTeaContinuation(data, 0x22A90, 0x22BFC) != null;
    const tea_scene = tea and (index == 3 or index == 5 or index == 6) and data.len >= 0x22FBD and
        matchesActionAt(data, 0x22A90, .{ .opening = &.{ 50, 4, 2, 17, 1, 3, 5 }, .shape = .{ .choices = 3, .transfers = 1 }, .cues = &.{
            .{ .op = .transfer, .operands = &.{ 10, 255, 28 } },
            .{ .op = .speaker, .operands = &.{ 0, 35 } },
            .{ .op = .set_story, .operands = &.{ 8, 8 } },
        } }) and
        matchesActionAt(data, 0x22C30, .{ .opening = &.{ 17, 4, 2, 11, 4 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 0, 35 } },
            .{ .op = .dialogue_page, .operands = &.{ 0, 0, 55 } },
            .{ .op = .set_story, .operands = &.{ 8, 8 } },
        } }) and
        matchesActionAt(data, 0x22F08, .{ .opening = &.{ 10, 20, 50, 2, 3, 6, 2, 6, 1, 12 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 0, 78 } },
            .{ .op = .set_story, .operands = &.{ 8, 64 } },
            .{ .op = .transfer, .operands = &.{ 5, 16, 16 } },
        } });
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
    // Room admission also checks the source table and staging pumps.
    const toran_muster = motion != null and toranMusterRoom(room);
    const forest_map_room = motion != null and std.mem.eql(u8, room, "vc5_room_0");
    const gregminster_inn = motion != null and std.mem.eql(u8, room, "va1_room_3");
    const council_reset = for (graph.instructions) |instruction| {
        if (councilRoomSixReset(data, instruction)) break true;
    } else false;
    const ceremony_room = std.mem.eql(u8, room, "vb5c4_room_8");
    const ceremony_choice = ceremony_room and std.mem.startsWith(u8, scene_raw, &.{ 0x41, 6, 0x0A, 10, 0x41, 0xFA }) and
        graph.hasInstruction(0x2F, &.{ 0x82, 0xFC }) and graph.hasInstruction(0x2F, &.{ 0x82, 0xFB }) and
        graph.hasInstruction(0x2F, &.{ 0x82, 0xFA }) and graph.hasInstruction(9, &.{ 32, 1 }) and
        graph.hasInstruction(3, &.{ 6, 0xFF, 0xFF });
    const ceremony_sendoff = ceremony_room and std.mem.startsWith(u8, scene_raw, &.{ 0x20, 0xFF, 0x0A, 15, 0x2A, 0x41, 0x56 }) and
        graph.hasInstruction(0x12, &.{ 1, 118 }) and graph.hasInstruction(9, &.{ 32, 16 });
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
        // In these tea programs the reference preserves explicit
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
