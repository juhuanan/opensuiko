//! Control-flow graph dialogue and event lowering (`compileGraphDialogue`).

const std = @import("std");
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const items = @import("../items.zig");
const region = @import("../region.zig");
const wire = @import("../field_wire.zig");
const array = wire.array;
const str = wire.str;
const integer = wire.integer;
const boolean = wire.boolean;
const storyFlag = wire.storyFlag;
const field_ast = @import("../field_ast.zig");
const tokens_mod = @import("../field_tokens.zig");
const decodeTextTokens = tokens_mod.decodeTextTokens;
const tokensValue = tokens_mod.tokensValue;
const mergeGraphMenu = tokens_mod.mergeGraphMenu;
const speakerTokens = tokens_mod.speakerTokens;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const world_maps = @import("../world_maps.zig");
const common = @import("common.zig");
const callbacks = @import("callbacks.zig");
const Compiled = common.Compiled;
const ItemBindings = common.ItemBindings;
const DialoguePool = common.DialoguePool;
const BranchFixup = common.BranchFixup;
const readU16 = common.readU16;
const sourceTail = common.sourceTail;
const graphCallback = common.graphCallback;
const appendReplyTiming = common.appendReplyTiming;
const command = common.command;
const put = common.put;
const add = common.add;
const acquisitionTokens = common.acquisitionTokens;
const internBodyText = common.internBodyText;
const appendBoxDialogue = common.appendBoxDialogue;
const finishChoiceProgram = common.finishChoiceProgram;
const serviceCommand = common.serviceCommand;
const graphTextRef = common.graphTextRef;
const isFieldBranch = common.isFieldBranch;
const resolveBranchFixups = common.resolveBranchFixups;
const hallDeparture = callbacks.hallDeparture;
const callbackScene = callbacks.callbackScene;
const galleryExitPrefix = callbacks.galleryExitPrefix;
const earlyManorProjection = callbacks.earlyManorProjection;
const kirovProjection = callbacks.kirovProjection;
const warriorsProjection = callbacks.warriorsProjection;
const lorimarProjection = callbacks.lorimarProjection;
const qlonProjection = callbacks.qlonProjection;
const fortressProjection = callbacks.fortressProjection;
const moraviaRecruit = callbacks.moraviaRecruit;
const siegeProjection = callbacks.siegeProjection;
const callbackSceneSourceOnly = callbacks.callbackSceneSourceOnly;
const hallArrival = callbacks.hallArrival;
const hallDepartureCallback = callbacks.hallDepartureCallback;
const types_mod = @import("types.zig");
const GraphMotion = types_mod.GraphMotion;
const initializers_mod = @import("initializers.zig");
const appendGraphHeroPlacement = initializers_mod.appendGraphHeroPlacement;
const graphRelocationBody = initializers_mod.graphRelocationBody;
const appendGraphRelocation = initializers_mod.appendGraphRelocation;
const initializerActor = initializers_mod.initializerActor;
const gregminsterMusterStage = initializers_mod.gregminsterMusterStage;
const queueActorTrack = initializers_mod.queueActorTrack;
const story_scenes_mod = @import("story_scenes.zig");
const teoDuelRoom = story_scenes_mod.teoDuelRoom;
const destinationGrid = story_scenes_mod.destinationGrid;
const alternateDiceProjection = story_scenes_mod.alternateDiceProjection;
const fortressChest = story_scenes_mod.fortressChest;
const graphHasInn = story_scenes_mod.graphHasInn;
const required_recruit_party = story_scenes_mod.required_recruit_party;
const greatForestGreeting = story_scenes_mod.greatForestGreeting;
const graphCurrencySwitch = story_scenes_mod.graphCurrencySwitch;
const graphStorySwitch = story_scenes_mod.graphStorySwitch;
const graphCurrencyCharge = story_scenes_mod.graphCurrencyCharge;
const graphInventoryCast = story_scenes_mod.graphInventoryCast;
const graphCeremonyReturn = story_scenes_mod.graphCeremonyReturn;
const graphCounterReturn = story_scenes_mod.graphCounterReturn;
const graphOverlayFacility = story_scenes_mod.graphOverlayFacility;
const graphTerminalReplyCallback = story_scenes_mod.graphTerminalReplyCallback;
const graphCounterCallback = story_scenes_mod.graphCounterCallback;
const graphContinuationCallback = story_scenes_mod.graphContinuationCallback;
const graphHeroChoiceCallback = story_scenes_mod.graphHeroChoiceCallback;
const graphHeroChoiceTrack = story_scenes_mod.graphHeroChoiceTrack;
const gregminsterMusterSelector = story_scenes_mod.gregminsterMusterSelector;
const isCouncilDismissal = story_scenes_mod.isCouncilDismissal;
const councilSentinelAlignment = story_scenes_mod.councilSentinelAlignment;
const councilRoomSixReset = story_scenes_mod.councilRoomSixReset;
const antidoteMusterSite = story_scenes_mod.antidoteMusterSite;
const kasumiCastleBriefing = story_scenes_mod.kasumiCastleBriefing;
const laterCastleSelector = story_scenes_mod.laterCastleSelector;
const appendGraphAlignment = story_scenes_mod.appendGraphAlignment;
const joinGraphTransitions = story_scenes_mod.joinGraphTransitions;
const reviewedGraphMotionFor = story_scenes_mod.reviewedGraphMotionFor;
const reviewedGraphMotionWithReverse = story_scenes_mod.reviewedGraphMotionWithReverse;
const reviewedMotionBounded = story_scenes_mod.reviewedMotionBounded;
const reviewedGraphMotion = story_scenes_mod.reviewedGraphMotion;
const graphReserveTail = story_scenes_mod.graphReserveTail;
const graphFadeJoin = story_scenes_mod.graphFadeJoin;
const graphRecoveryJoin = story_scenes_mod.graphRecoveryJoin;
const reviewedHeroTrack = story_scenes_mod.reviewedHeroTrack;
const hydraTrack = story_scenes_mod.hydraTrack;
const authoredDialogue = story_scenes_mod.authoredDialogue;
const compileKwandaChoice = story_scenes_mod.compileKwandaChoice;
const appendSoniereEscape = story_scenes_mod.appendSoniereEscape;
const appendSoniereGate = story_scenes_mod.appendSoniereGate;
const appendPartyChange = story_scenes_mod.appendPartyChange;
const mansionReload = story_scenes_mod.mansionReload;
const manorInnReset = story_scenes_mod.manorInnReset;
const appendHeroTrack = story_scenes_mod.appendHeroTrack;
const appendNamedHeroTrack = story_scenes_mod.appendNamedHeroTrack;
const prisonDoorPair = story_scenes_mod.prisonDoorPair;
const prisonBattle = story_scenes_mod.prisonBattle;
const compileVaultLock = story_scenes_mod.compileVaultLock;
const rocklandScript = story_scenes_mod.rocklandScript;
const singleBattleDirectory = story_scenes_mod.singleBattleDirectory;
const seifuBattle = story_scenes_mod.seifuBattle;
const castleGateResetRequest = story_scenes_mod.castleGateResetRequest;
const islandFlightExit = story_scenes_mod.islandFlightExit;
const endingBattleHandoff = story_scenes_mod.endingBattleHandoff;
const valeriaReturn = story_scenes_mod.valeriaReturn;
const fortressDeparture = story_scenes_mod.fortressDeparture;
const dragonTakeoff = story_scenes_mod.dragonTakeoff;
const seekValleyLanding = story_scenes_mod.seekValleyLanding;
const dragonCastleReturn = story_scenes_mod.dragonCastleReturn;
const toranDeparturePhase = story_scenes_mod.toranDeparturePhase;
const ruinedDockArrival = story_scenes_mod.ruinedDockArrival;
const toranMusterRoom = story_scenes_mod.toranMusterRoom;
const castleDockScene = story_scenes_mod.castleDockScene;
const castleDockRescue = story_scenes_mod.castleDockRescue;
const sceneDelayRequest = story_scenes_mod.sceneDelayRequest;
const palaceFlightScene = story_scenes_mod.palaceFlightScene;
const ruinedCapitalCouncil = story_scenes_mod.ruinedCapitalCouncil;
const kakuBoarding = story_scenes_mod.kakuBoarding;
const appendKakuBoardingTrack = story_scenes_mod.appendKakuBoardingTrack;
const gregminsterReturnPhase = story_scenes_mod.gregminsterReturnPhase;
const harborCounterAlign = story_scenes_mod.harborCounterAlign;
const appendManorPlacement = story_scenes_mod.appendManorPlacement;
const graphFadeReserve = story_scenes_mod.graphFadeReserve;
const simpleInteraction = story_scenes_mod.simpleInteraction;
const sonyaDialogueReply = story_scenes_mod.sonyaDialogueReply;
const koboldVillage = story_scenes_mod.koboldVillage;
const appendInventoryEdit = story_scenes_mod.appendInventoryEdit;
const appendFade = story_scenes_mod.appendFade;
const tierDeparturePrelude = story_scenes_mod.tierDeparturePrelude;
const siblingRoomId = story_scenes_mod.siblingRoomId;
const constructorReload = story_scenes_mod.constructorReload;
const terminalSelfAlign = story_scenes_mod.terminalSelfAlign;
const primitives_mod = @import("primitives.zig");
const innPrice = primitives_mod.innPrice;

pub fn compileGraphDialogue(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, room: []const u8, graph: region.FieldGraph, classifier: ?usize, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, point: collision.Point, owner: ?std.json.Value, dialogue: *DialoguePool, bindings: *const ItemBindings, allow_teleport: bool, motion: ?GraphMotion) !Compiled {
    const gregminster_opening = motion != null and motion.?.gregminster_opening;
    const kobold_village = motion != null and koboldVillage(room);
    const village_choreography = kobold_village and (index == 5 or index == 7 or index == 9 or index == 10 or index == 17);
    const teo_duel = motion != null and teoDuelRoom(room);
    const seika_school = motion != null and std.mem.eql(u8, room, "vb1_room_5");
    const rematch = teo_duel and motion.?.room_number == 1;
    const founding_council = motion != null and motion.?.founding_council;
    const rockland_script = rocklandScript(data, room, index, graph.instructions[0].row.pc);
    const forest_greeting = std.mem.eql(u8, room, "vb6_room_0") and greatForestGreeting(data, graph.instructions[0].row.pc);
    const palace_audience = std.mem.eql(u8, room, "vaa_room_2") and
        graph.instructions[0].row.pc == 0x50D80 and data.len >= 0x50F9B and
        std.mem.eql(u8, &identity.sha256Hex(data[0x50D80..0x50F9B]), "47ccb1270bce269fe2564df46628575fb72bbf55acf8e9f6aaa7d0586793be62");
    const tea = motion != null and motion.?.night_inn and std.mem.eql(u8, room, "va8_room_10") and
        region.saradyTeaContinuation(data, 0x22A90, 0x22BFC) != null;
    const tea_scene = tea and (index == 3 or index == 5 or index == 6) and data.len >= 0x22FBD and
        std.mem.eql(u8, &identity.sha256Hex(data[0x22A90..0x22C01]), "a1afefc9d06135838d9c2668b6a7c97133baee056501405228fd0dc8fdcd724d") and
        std.mem.eql(u8, &identity.sha256Hex(data[0x22C30..0x22E89]), "30db2ace4cabd7466a98ae37e1c6fd734af02b233daaee29ccad7738acce2e80") and
        std.mem.eql(u8, &identity.sha256Hex(data[0x22F08..0x22FBD]), "245b4ab79897a4a623b899e34e119405e3134cac3abb69393ad68f24fa2159bd");
    const keyaki = motion != null and motion.?.keyaki;
    const keyaki_night = keyaki and index == 11;
    const inn = keyaki_night or graphHasInn(graph) or (motion != null and (motion.?.counter_menu or (motion.?.night_inn and for (graph.instructions) |inst| {
        if (inst.row.op == 0x43 and std.mem.eql(u8, inst.row.operands, &.{ 7, 0xFF })) break true;
    } else false)));
    const tier_departure = motion != null and tierDeparturePrelude(data, graph);
    const kasumi_briefing = motion != null and motion.?.later_castle and kasumiCastleBriefing(data, graph.instructions[0].row.pc);
    const scripted = if (motion) |ctx| ctx.scripted_arrival else null;
    const temporary = if (motion) |ctx| ctx.temporary orelse (if (scripted) |arrival| arrival.cast else null) else null;
    const inventory_cast = if (motion) |ctx| graphInventoryCast(graph, ctx.party_ids, ctx.count_reward != null) else null;
    const hero_choice = if (motion != null and motion.?.headquarters and !motion.?.interaction) for (graph.instructions) |instruction| {
        const row = instruction.row;
        if (row.op == 0x43 and row.operands[0] == 0x80 and graphHeroChoiceCallback(data, row.operands[1])) break true;
    } else false else false;
    const ceremony = if (motion) |ctx| for (ctx.handoffs) |handoff| {
        if (handoff.point == null) continue;
        for (graph.instructions) |instruction| {
            if (instruction.row.pc == handoff.pc) break;
        } else continue;
        break true;
    } else false else false;
    const id = try str(allocator, program_id);
    if (kobold_village and index == 15) {
        // Authored recap, not playback of the longer source exchange or
        // its separate encounter request.
        const effects = data[0x353E1..0x353EE];
        if (!std.mem.eql(u8, effects, &.{ 0x4B, 2, 14, 2, 0x4A, 0, 14, 9, 17, 4, 9, 17, 8 })) return error.UnsupportedScript;
        var recap = array(allocator);
        var recap_anchors = array(allocator);
        try authoredDialogue(allocator, dialogue, room, id, &.{
            "Enemy troops are at the fortress.", "Kuromimi and the village guard", "will join your army.",
        }, false, &recap, &recap_anchors);
        var mark = try command(allocator, "recruit_mark_loaded");
        try put(allocator, &mark, "index", integer(effects[2]));
        try add(allocator, &recap, .{ .object = mark });
        var story = try command(allocator, "story_or");
        try put(allocator, &story, "flag", try storyFlag(allocator, effects[8], effects[9] | effects[12]));
        try add(allocator, &recap, .{ .object = story });
        try add(allocator, &recap, .{ .object = try command(allocator, "end_stream") });
        return finishChoiceProgram(allocator, id, index, "none", conditions, selection, recap, &recap_anchors);
    }
    if (motion) |ctx| if (ctx.scenery_scene == .lock and (index == 2 or index == 5 or index == 10 or index == 15)) {
        return compileVaultLock(allocator, dialogue, room, id, index, conditions, selection, try readU16(data, ctx.section + 0x24));
    };
    const toran_welcome_hall = motion != null and motion.?.toran_welcome_hall;
    if (toran_welcome_hall and index == 15) {
        // Authored recap, not playback of the welcome script's cast edits.
        var projected = array(allocator);
        var projected_anchors = array(allocator);
        const greeting = try internBodyText(allocator, dialogue.texts, room, try speakerTokens(allocator, "Our new allies are here. Shall we welcome them over dinner?"));
        try dialogue.emit(allocator, room, id, null, greeting, 27, null, &projected, &projected_anchors);
        try authoredDialogue(allocator, dialogue, room, id, &.{ "Let's celebrate.", "Is this a good time?" }, true, &projected, &projected_anchors);
        var write = try command(allocator, "story_or");
        try put(allocator, &write, "flag", try storyFlag(allocator, 19, 16));
        try add(allocator, &projected, .{ .object = write });
        try add(allocator, &projected, .{ .object = try command(allocator, "end_stream") });
        return finishChoiceProgram(allocator, id, index, "none", conditions, selection, projected, &projected_anchors);
    }
    if (motion != null and motion.?.scenery_scene == .kwanda_resolution and index == 4)
        return compileKwandaChoice(allocator, data, graph, room, id, index, conditions, selection, dialogue);
    const island = motion != null and (for (graph.instructions) |instruction| {
        if (islandFlightExit(data, instruction)) break true;
    } else false);
    const island_reply = motion != null and std.mem.startsWith(u8, data[graph.instructions[0].row.pc..], &.{
        7, 0x80, 1, 20, 7, 0x80, 2, 0xF8, 7, 0, 1, 20, 7, 0, 2, 0xFB, 0x11, 0x80, 2, 0x1B, 0,
    });
    const island_delay = sceneDelayRequest(data[graph.instructions[0].row.pc..]);
    const island_door = std.mem.startsWith(u8, data[graph.instructions[0].row.pc..], &.{ 0x41, 0x31, 3, 1, 25, 59, 0xFD });
    const kalekka_return = motion != null and std.mem.startsWith(u8, data[graph.instructions[0].row.pc..], &.{
        9, 0xCD, 1, 0x10, 41, 54, 0x11, 0x80, 0, 0x11, 0, 2, 0x30, 7, 3, 1, 41,
    });
    const scene_raw = data[graph.instructions[0].row.pc..];
    const callback_scene = if (motion != null) callbackScene(scene_raw) else null;
    // In each of these programs the same character is tested, loaded by
    // 1F, and made mandatory by the sole 4A add. Use that roster operand
    // for both arms of the vacancy check and for its dismissal menu.
    const required_member: ?u8 = if (callback_scene == .warriors_hix or lorimarProjection(callback_scene)) member: {
        for (graph.instructions) |ins| {
            if (ins.row.op == 0x4A and ins.row.operands[0] == 0) break :member ins.row.operands[1];
        }
        return error.UnsupportedScript;
    } else null;
    const castle_war = callback_scene == .palace_war or if (motion != null and motion.?.later_castle) for (graph.instructions) |inst| {
        if (inst.row.op == 0x47) break true;
    } else false else false;
    if (callback_scene == .hermitage_abduction) {
        if (!motion.?.interaction) return error.UnsupportedScript;
        var recap = array(allocator);
        var recap_anchors = array(allocator);
        // The reference uses an authored recap instead of playing the scene.
        try authoredDialogue(allocator, dialogue, room, id, &.{
            "Milich took Liukan to prison.", "We should tell Mathiu before", "we attempt a rescue.",
        }, false, &recap, &recap_anchors);
        var write = try command(allocator, "story_or");
        try put(allocator, &write, "flag", try storyFlag(allocator, 0xC2, 1));
        try add(allocator, &recap, .{ .object = write });
        try add(allocator, &recap, .{ .object = try command(allocator, "end_stream") });
        return finishChoiceProgram(allocator, id, index, "interaction", conditions, selection, recap, &recap_anchors);
    }
    if (callback_scene == .soniere_escape or callback_scene == .soniere_open or callback_scene == .soniere_close) {
        if (motion.?.interaction) return error.UnsupportedScript;
        var projected = array(allocator);
        var projected_anchors = array(allocator);
        if (callback_scene == .soniere_escape) {
            try authoredDialogue(allocator, dialogue, room, id, &.{ "Gremio stays to hold the door.", "You lead Liukan to safety." }, false, &projected, &projected_anchors);
            try appendSoniereEscape(allocator, graph, motion.?.handoffs, &projected);
        } else try appendSoniereGate(allocator, data, motion.?.section, graph, callback_scene == .soniere_open, &projected);
        return finishChoiceProgram(allocator, id, index, "none", conditions, selection, projected, &projected_anchors);
    }
    if (callback_scene == .scouting_party) {
        if (motion.?.interaction) return error.UnsupportedScript;
        var projected = array(allocator);
        var projected_anchors = array(allocator);
        var started = try command(allocator, "story_or");
        try put(allocator, &started, "flag", try storyFlag(allocator, 198, 8));
        try add(allocator, &projected, .{ .object = started });
        try authoredDialogue(allocator, dialogue, room, id, &.{
            "We need a way past the pollen.", "Viktor, Flik, and Gremio will", "join the scouting party.",
        }, false, &projected, &projected_anchors);
        const required = [_]u8{ 35, 17, 2 };
        var members: usize = 0;
        for (graph.instructions) |instruction| {
            if (instruction.callback != .cursor_only) continue;
            if (members == required.len or !std.mem.eql(u8, instruction.row.operands, &.{ 3, required[members] })) return error.UnsupportedScript;
            members += 1;
        }
        if (members != required.len) return error.UnsupportedScript;
        for (required) |member| {
            var select = try command(allocator, "party_select");
            try put(allocator, &select, "parameter", integer(5));
            try put(allocator, &select, "index", integer(member));
            var accepted = array(allocator);
            for (required) |needed| try add(allocator, &accepted, integer(needed));
            try put(allocator, &select, "required_party", .{ .array = accepted });
            try add(allocator, &projected, .{ .object = select });
            try appendPartyChange(allocator, &projected, "party_load", motion.?.party_ids[member] orelse return error.UnsupportedScript);
        }
        var completed = try command(allocator, "story_or");
        try put(allocator, &completed, "flag", try storyFlag(allocator, 198, 2));
        try add(allocator, &projected, .{ .object = completed });
        try add(allocator, &projected, .{ .object = try command(allocator, "end_stream") });
        return finishChoiceProgram(allocator, id, index, "none", conditions, selection, projected, &projected_anchors);
    }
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
    const kalekka_gate = motion != null and std.mem.startsWith(u8, scene_raw, &.{ 9, 0xCD, 2, 0x11, 0x80, 0, 0x3B, 2, 8, 35, 0x36 });
    const kalekka_seeds = motion != null and std.mem.startsWith(u8, scene_raw, &.{ 0x10, 84, 15, 0x11, 0x80, 1, 0x4D, 3, 2, 1, 0x4D, 2, 2, 0x41, 0x96, 0x49, 0xFD, 0xA1 });
    const kalekka_scroll = motion != null and std.mem.startsWith(u8, scene_raw, &.{ 0x41, 0x96, 0x49, 0xFD, 0xAD, 0, 0, 6, 0x0B, 0x10, 1 });
    const kalekka_fade = motion != null and std.mem.startsWith(u8, scene_raw, &.{ 0x24, 0x0A, 5, 0x4C, 2, 0, 0x25, 0x0A, 3, 0x32, 0x80, 1, 3, 5, 0x33, 0xFD });
    const kalekka_reply = motion != null and std.mem.startsWith(u8, scene_raw, &.{ 0, 0, 8, 10, 12, 1, 0x1C, 0, 3, 7, 2, 1, 0, 0x46, 0x10 });
    const harbor_workshop = motion != null and std.mem.startsWith(u8, scene_raw, &.{ 9, 0xC8, 2, 0x11, 0x80, 2, 0x32, 2, 4, 4, 0, 5, 5, 0x33, 0x0A, 5, 0x30, 0x0F, 0 });
    const harbor_exchange = motion != null and std.mem.startsWith(u8, scene_raw, &.{ 0x0B, 4, 0x12, 0, 86 });
    const harbor_trade = motion != null and scene_raw.len >= 5 and std.mem.startsWith(u8, scene_raw, &.{ 0x41, 0x96, 0x49, 0xFD }) and
        scene_raw[4] >= 0x9D and (scene_raw[4] <= 0x9F or
        (motion.?.guarded_choice == .inn_trade and index == 5 and scene_raw[4] == 0xA0));
    const harbor_counter = motion != null and std.mem.startsWith(u8, scene_raw, &.{ 0x10, 39, 37, 0x11, 0x80, 1, 0x4D, 3, 11, 1, 0x4D, 2, 11 });
    const kalekka_door = std.mem.startsWith(u8, scene_raw, &.{ 9, 0xCD, 0x20, 0x41, 0x35, 3, 3, 11, 59, 0xFD });
    const reunion_prize: ?usize = if (motion != null and motion.?.party_reunion and !motion.?.interaction) find: {
        const tail = &.{ 9, 0x25, 0x40, 0x49, 0x3E, 0x49, 0xFE, 2, 0x0C, 0x46, 0x0A, 5, 0x2F, 0x82, 0xFC, 0x43, 8, 0, 0xFD, 0xFC, 0xFD };
        for (graph.instructions) |instruction| {
            if (std.mem.startsWith(u8, data[instruction.row.pc..], tail)) break :find instruction.row.pc;
        }
        break :find null;
    } else null;
    var cmds = array(allocator);
    var anchors = array(allocator);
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
    var speaker: u8 = 0;
    var pending_rows: [4][]field_ast.Token = undefined;
    var pending_len: usize = 0;
    var pending_speaker: u8 = 0;
    var last_choice: ?usize = null;
    var pending_grant: ?struct { item: u8, command_index: usize, message: ?std.json.Value = null } = null;
    var failed_grant: ?struct { pc: usize, message: std.json.Value } = null;
    for (graph.instructions, 0..) |instruction, i| {
        if (cmds.items.len > 512) return error.UnsupportedScript;
        const row = instruction.row;
        const args = row.operands;
        if (motion) |ctx| if (ctx.trace) |trace| trace.locate("lower_instruction", index, row.pc, row.op);
        // The complete VZ1 graph is checked at admission. Keep only
        // its explicit waits and terminal marker, not overlay playback.
        if (motion != null and motion.?.vz1_delay_only and row.op != 0x0A and row.op != 0xFD) continue;
        try indices.put(row.pc, cmds.items.len);
        // The reviewed ordinary village streams retain dialogue, delays
        // and story effects, not their cast/scenery choreography.
        if (village_choreography and !targets.contains(row.pc) and switch (row.op) {
            7, 0x11, 0x26, 0x30...0x33, 0x36...0x3B, 0x41, 0x4D => true,
            else => false,
        }) continue;
        if (founding_council and !targets.contains(row.pc) and switch (row.op) {
            0, 8, 0x11, 0x30...0x34, 0x39...0x3B, 0x41 => true,
            7 => index == 13 or index == 31,
            0x40 => index == 47 and std.mem.eql(u8, args, &.{ 0xFD, 32 }),
            0x42 => index == 19 and args[0] == 5,
            0x1F => (index == 19 or index == 20) and std.mem.eql(u8, args, &.{ 0xFF, 4 }),
            0x4A => index == 6 or index == 7 or index == 19 or index == 20 or index == 32,
            else => false,
        }) continue;
        // Only the complete, admitted inn scripts use these source-only
        // placement, cast, request and patron-latch projections.
        if (gregminster_inn and !targets.contains(row.pc) and switch (index) {
            5 => row.op == 0x11 or row.op == 0x32 or row.op == 0x33 or row.op == 0x41,
            8, 10, 11, 14 => row.op == 0x16,
            16 => switch (row.op) {
                7, 8, 0x11, 0x32, 0x33, 0x34, 0x39 => true,
                else => false,
            },
            else => false,
        }) continue;
        // These cast edits and requests are source-only in the pinned
        // forest composition; delays, dialogue and the item grant remain.
        if (forest_map_room and !targets.contains(row.pc) and switch (index) {
            5 => switch (row.op) {
                7, 8, 0x11, 0x32, 0x33, 0x36, 0x39, 0x3A, 0x3B, 0x41, 0x4D => true,
                else => false,
            },
            7 => row.op == 0 or row.op == 0x3A or row.op == 0x41,
            else => false,
        }) continue;
        // The source qualification pins these streams. Their actor/scene
        // choreography and area requests have no commands in the reference.
        if (teo_duel and !targets.contains(row.pc) and switch (row.op) {
            7, 0x11, 0x26, 0x30...0x33, 0x41, 0x4D => true,
            0, 0x2A, 0x2B => rematch,
            0x3D => rematch and instruction.callback == .cursor_only,
            0x50 => std.mem.eql(u8, args, &.{ 2, 6 }),
            else => false,
        }) continue;
        if (toran_muster and !targets.contains(row.pc) and switch (index) {
            2 => switch (row.op) {
                0x11, 0x33, 0x36...0x38, 0x3B => true,
                else => false,
            },
            18, 20 => switch (row.op) {
                0x11, 0x32, 0x33, 0x41, 0x42, 0x4D => true,
                else => false,
            },
            22 => row.op == 0x3A,
            26 => switch (row.op) {
                8, 0x32, 0x33, 0x3A => true,
                else => false,
            },
            else => false,
        }) continue;
        if (reunion_prize) |pc| {
            if (row.pc == pc) {
                var grant = try command(allocator, "chest_grant");
                try put(allocator, &grant, "item_name", try str(allocator, bindings.get(0x3E) orelse return error.UnsupportedScript));
                try put(allocator, &grant, "failure_target", integer(0));
                try put(allocator, &grant, "flag", try storyFlag(allocator, 0x25, 0x40));
                try add(allocator, &cmds, .{ .object = grant });
                const message = try internBodyText(allocator, dialogue.texts, room, try acquisitionTokens(allocator, motion.?.main_body, 0x3E));
                try appendBoxDialogue(allocator, &cmds, &anchors, id, message, null, null);
                try appendReplyTiming(allocator, &cmds, .{ .wait = true, .ticks = 5 });
                try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                break;
            }
        }
        if (motion != null and motion.?.recruit_conversation != null and !targets.contains(row.pc) and switch (row.op) {
            7, 0x11, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3B => true,
            0x41 => motion.?.recruit_conversation == .return_to_town and (args[0] == 0x53 or args[0] == 0x41),
            else => false,
        }) continue;
        if (motion != null and motion.?.ordinary_cast_scene == .forest and !targets.contains(row.pc) and switch (row.op) {
            7, 8, 0x11, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3A, 0x3B => true,
            0x41 => args[0] == 0x9D,
            else => false,
        }) continue;
        // Only the admitted bounded spans project these choreography and
        // request rows out. Dialogue, timing and handoffs remain in the graph.
        if (keyaki and !targets.contains(row.pc) and switch (index) {
            1, 2 => row.op == 0x41 or row.op == 0x40 or row.op == 0x10,
            5, 8 => switch (row.op) {
                0x11, 0x32, 0x33, 0x34, 0x39, 0x3B, 0x41 => true,
                else => false,
            },
            9 => switch (row.op) {
                0x10 => std.mem.eql(u8, args, &.{ 56, 8 }),
                0x11, 0x32, 0x33, 0x3A, 0x40, 0x41 => true,
                else => false,
            },
            11 => switch (row.op) {
                7 => args[0] != 0x80 or args[1] == 2,
                8, 0x11, 0x26, 0x30, 0x31, 0x32, 0x33, 0x41 => true,
                else => false,
            },
            15 => row.op == 0x11 or row.op == 0x33,
            else => false,
        }) continue;
        if (motion != null and !targets.contains(row.pc)) {
            if (motion.?.rikon and (index == 1 or index == 2 or index == 5 or index == 16) and switch (row.op) {
                7, 0x11, 0x1F, 0x30, 0x31, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3B, 0x40, 0x41 => true,
                else => false,
            }) continue;
            const family = motion.?.staged_chest;
            if ((family == .juppo and index == 1 and row.op == 0) or
                (family == .juppo and index == 8 and switch (row.op) {
                    0x11, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3A, 0x3B => true,
                    else => false,
                }) or (family == .golem and index == 4 and switch (row.op) {
                6, 7, 0x11, 0x3A => true,
                else => false,
            }) or (family == .golem and index == 3 and (row.op == 0x2A or (row.op == 0x41 and args[0] == 0x8F))) or
                (family == .reserve and index == 2 and switch (row.op) {
                    0x0F, 0x11, 0x32, 0x33, 0x34, 0x39, 0x3A, 0x3B => true,
                    else => false,
                }) or (family == .reserve and index == 5 and row.op == 0x41 and (args[0] == 7 or args[0] == 0x34)) or
                (family == .neclord and index == 2 and switch (row.op) {
                    7, 0x11, 0x26, 0x32, 0x33, 0x34, 0x39, 0x3A => true,
                    else => false,
                }) or (family == .neclord and index == 9 and (row.op == 0x32 or row.op == 0x33)) or
                (family == .fire_spear and index == 4 and switch (row.op) {
                    0, 0x3A, 0x4B, 0x4C => true,
                    else => false,
                })) continue;
        }
        if (motion != null and motion.?.guarded_choice == .challenge and index == 3 and !targets.contains(row.pc) and switch (row.op) {
            0x11, 0x33, 0x36, 0x37, 0x38, 0x3B => true,
            else => false,
        }) continue;
        // Preserve the dialogue and predicate escape, not the source-only
        // temporary party descriptors or their queued approach/retreat.
        if (motion != null and motion.?.ordinary_cast_scene == .kouan_storehouse and !targets.contains(row.pc) and switch (row.op) {
            0x11, 0x30...0x34, 0x39, 0x3B => true,
            else => false,
        }) continue;
        if (motion != null and !targets.contains(row.pc)) {
            const cast_only = switch (row.op) {
                0x11, 0x32...0x34, 0x39, 0x3B => true,
                else => false,
            };
            if (motion.?.ordinary_cast_scene == .sarady_arrival and cast_only) continue;
            if (motion.?.ordinary_cast_scene == .kwaba_gate and (cast_only or row.op == 7 or row.op == 0x3A or row.op == 0x4D)) continue;
        }
        if (motion != null and motion.?.kirinji_reward and !targets.contains(row.pc) and switch (row.op) {
            0x00, 0x0F, 0x11, 0x33, 0x36...0x38, 0x3B => true,
            else => false,
        }) continue;
        if (targets.contains(row.pc)) {
            if (pending_len != 0) return error.UnsupportedScript;
            try add(allocator, &cmds, .{ .object = try command(allocator, "label") });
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
        if (motion != null and motion.?.warriors_house and !targets.contains(row.pc) and switch (index) {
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
        if (motion) |ctx| if ((ctx.scenery_scene == .conveyors or ctx.scenery_scene == .mansion_ladder) and !ctx.interaction) {
            if (row.op == 0x32) {
                if (targets.contains(row.pc) or args[0] != 0x80 or !std.mem.startsWith(u8, data[instruction.end..], &.{0x33})) return error.UnsupportedScript;
                const tracks = ctx.tracks orelse return error.UnsupportedScript;
                if (ctx.scenery_scene == .mansion_ladder) {
                    const track = try std.fmt.allocPrint(allocator, "{s}_ladder_{d}", .{ room, index });
                    try appendNamedHeroTrack(allocator, tracks, &cmds, track, args);
                } else try appendHeroTrack(allocator, tracks, &cmds, program_id, row);
                continue;
            }
            if (row.op == 0x33 or (ctx.scenery_scene == .conveyors and row.op == 0x40)) continue;
        };
        if (motion) |ctx| if (ctx.scenery_scene == .switches and row.op == 0x3F) {
            if (!ctx.interaction) return error.UnsupportedScript;
            // Apply the same instance geometry updates as the legacy
            // packet, which doesn't lower the remaining sync modes.
            if (args[1] > 1 or args[0] >= 11) continue;
            var scenery = try command(allocator, if (args[1] == 0) "scenery_restore" else "scenery_stage");
            try put(allocator, &scenery, "scenery_object", integer(@as(i64, try readU16(data, ctx.section + 0x24)) + args[0]));
            try add(allocator, &cmds, .{ .object = scenery });
            continue;
        };
        if (motion) |ctx| if (ctx.scenery_scene == .lock and row.op == 0x3F and index >= 6 and index <= 14) continue;
        if (motion) |ctx| if (ctx.scenery_scene == .switches and row.op == 0x41 and args[0] == 0xA8) continue;
        if (motion) |ctx| if (ctx.scenery_scene == .kwanda_resolution and switch (row.op) {
            7, 0x32, 0x33 => index == 2 or index == 9,
            0x0F, 0x3E => index == 6,
            0x11 => index == 7,
            8, 0x36...0x38, 0x3B, 0x4D => index == 9,
            0x2A, 0x2B, 0x41 => true,
            else => false,
        }) continue;
        if (motion) |ctx| if (ctx.scenery_scene == .fortress_intro and !ctx.interaction and switch (row.op) {
            0x11 => index == 1 or index == 4,
            0x33, 0x36, 0x37, 0x38, 0x3B => index == 4,
            0x41 => (index == 1 and args[0] == 0x30) or (index == 4 and args[0] == 0x4E),
            else => false,
        }) continue;
        if (motion != null and std.mem.eql(u8, room, "vb6_room_0") and !targets.contains(row.pc) and
            row.op == 0x41 and row.pc == 0x348BC and std.mem.startsWith(u8, data[row.pc..], &.{ 0x41, 0x6C, 3, 1, 3, 30, 0xFD }) and
            (try catalog_reader.vhalf(motion.?.main_body, items.main_base, 0x80171C2C + 2 * 0x6C)) == 0x0445) continue;
        // The reference keeps the greeting but not its temporary cast.
        if (forest_greeting and !targets.contains(row.pc) and switch (row.op) {
            0x11, 0x30...0x33, 0x36...0x38, 0x3A, 0x3B => true,
            else => false,
        }) continue;
        if (motion) |ctx| if (ctx.scenery_scene == .vault_entrance and index == 3 and (row.op == 0x32 or row.op == 0x33)) continue;
        if (motion) |ctx| if (ctx.scenery_scene == .teien_gate and switch (index) {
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
        if (motion) |ctx| if (ctx.scenery_scene == .castle_relocation and !ctx.interaction) {
            if (ctx.room_number == 3 and row.op == 7 and args[0] == 0x80 and args[1] == 1 and
                (index == 4 or ((index == 7 or index == 8) and std.mem.eql(u8, room, "vb5b4_room_3"))))
            {
                const tail = sourceTail(data, instruction.end);
                if (args[2] != 5 or !std.mem.startsWith(u8, tail, &.{ 7, 0x80, 2, 11 })) return error.UnsupportedScript;
                try appendGraphHeroPlacement(allocator, ctx.grid, &cmds, args[2], tail[3]);
                continue;
            }
            if (index == 4 and row.pc == 0x3DEB8 and row.op == 7) {
                const tail = sourceTail(data, instruction.end);
                if (!std.mem.eql(u8, args, &.{ 0x80, 1, 24 }) or !std.mem.startsWith(u8, tail, &.{ 7, 0x80, 2, 11 })) return error.UnsupportedScript;
                try appendGraphHeroPlacement(allocator, ctx.grid, &cmds, args[2], tail[3]);
                continue;
            }
            if (switch (index) {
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
            }) continue;
        };
        if (motion) |ctx| if (ctx.scenery_scene == .shasarazade_arrival and index == 1 and (row.op == 0x11 or row.op == 0x32 or row.op == 0x33)) continue;
        if (motion) |ctx| if (ctx.scenery_scene == .prison_doors) {
            if (row.op == 0x40) {
                const pair = (try prisonDoorPair(data, ctx.section, row.pc)) orelse return error.UnsupportedScript;
                for (pair, [_][]const u8{ "scenery_restore", "scenery_stage" }) |slot, kind| {
                    var update = try command(allocator, kind);
                    try put(allocator, &update, "scenery_object", integer(slot));
                    try add(allocator, &cmds, .{ .object = update });
                }
                continue;
            }
            if (row.op == 0x0F and row.pc >= 5 and try prisonDoorPair(data, ctx.section, row.pc - 5) != null) continue;
            if (switch (row.op) {
                0x07, 0x11, 0x30, 0x31, 0x32, 0x33, 0x3A, 0x41 => true,
                else => false,
            }) continue;
        };
        // The reference keeps Rockland's dialogue, story writes and Hero
        // alignments, not its actor and scenery choreography.
        const rockland_mansion = motion != null and motion.?.scenery_scene == .rockland_mansion;
        if ((rockland_script or rockland_mansion) and !targets.contains(row.pc) and switch (row.op) {
            7, 8, 0x0F, 0x11, 0x30...0x34, 0x36...0x3B, 0x41, 0x4D, 0x4F => true,
            0, 6 => rockland_mansion and (index == 11 or index == 13 or index == 14),
            else => false,
        }) continue;
        if (std.mem.eql(u8, room, "va2_room_0") and index == 21 and row.op == 8 and
            graph.instructions[0].row.pc == 0x2649C and std.mem.startsWith(u8, data[0x264A4..], &.{ 8, 0, 12, 8, 3, 27, 0x0A, 15, 8, 1, 27, 8, 2, 12, 0x0A, 10, 9, 7, 2, 0xFD })) continue;
        // The source's guard movement is not part of the exported reply.
        if (std.mem.eql(u8, room, "vaa_room_2") and !targets.contains(row.pc) and
            row.op == 6 and (row.pc == 0x50FA9 or row.pc == 0x50FBF) and
            std.mem.eql(u8, args, &.{ 1, 0x80, 2, 4 })) continue;
        // The palace audience keeps its dialogue, delays, story
        // mutation and valid Hero placements, not the staged actor VM.
        if (palace_audience and !targets.contains(row.pc) and switch (row.op) {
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
        if ((island or island_reply) and !targets.contains(row.pc) and switch (row.op) {
            0x06, 0x08, 0x11, 0x19, 0x1A, 0x1B, 0x30, 0x31, 0x32, 0x33, 0x3A, 0x4D, 0x4F => true,
            0x07 => args[0] != 0x80 or island_reply or std.mem.eql(u8, args, &.{ 0x80, 1, 14 }) or std.mem.eql(u8, args, &.{ 0x80, 2, 13 }),
            0x41 => args[0] == 7 or args[0] == 0x9D or args[0] == 0x9E,
            0x42 => args[0] == 0x11 or args[0] == 0x12 or args[0] == 0x14,
            0x47 => std.mem.eql(u8, args, &.{ 0xFF, 9 }),
            else => false,
        }) continue;
        if (island_delay and (row.op == 0x11 or row.op == 0x41)) continue;
        if ((island_door or kalekka_door) and row.op == 0x41) continue;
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
            if (targets.contains(row.pc) or tail.len < 4 or !std.mem.startsWith(u8, tail, &.{ 7, 0x80, 2 })) return error.UnsupportedScript;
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
            try appendGraphAlignment(allocator, &cmds, target);
            continue;
        }
        if (callback_scene == .warriors_hix and (row.op == 0x11 or row.op == 0x32) and args[0] == 0x80) {
            if (row.op == 0x32) {
                try appendHeroTrack(allocator, motion.?.tracks orelse return error.UnsupportedScript, &cmds, program_id, row);
            } else {
                if (args[1] > 3) return error.UnsupportedScript;
                const facing = try catalog_reader.vword(motion.?.main_body, items.main_base, 0x80171B98 + 4 * @as(u32, args[1]));
                var turn = try command(allocator, "actor_transition");
                try put(allocator, &turn, "actor", try str(allocator, "hero"));
                try put(allocator, &turn, "transition", integer(std.math.cast(u2, facing) orelse return error.UnsupportedScript));
                try add(allocator, &cmds, .{ .object = turn });
            }
            continue;
        }
        if (moraviaRecruit(callback_scene) and (row.op == 0x32 or row.op == 0x33 or row.op == 7)) {
            if (row.op == 0x33) {
                try add(allocator, &cmds, .{ .object = try command(allocator, "wait_tracks") });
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
                    var park = try command(allocator, "place_actor");
                    try put(allocator, &park, "actor", try str(allocator, actor));
                    try put(allocator, &park, "x", integer(@as(i32, args[2]) * 8));
                    try put(allocator, &park, "y", integer(@as(i32, args[2]) * 8));
                    try add(allocator, &cmds, .{ .object = park });
                }
            }
            continue;
        }
        if (callback_scene != null and callbackSceneSourceOnly(callback_scene.?, instruction) and
            (!targets.contains(row.pc) or moraviaRecruit(callback_scene) or callback_scene == .moravia_gate or siegeProjection(callback_scene) or
                callback_scene == .scouting_order or callback_scene == .scouting_growth or callback_scene == .dragon_grass or callback_scene == .palace_debrief or fortressProjection(callback_scene) or qlonProjection(callback_scene) or lorimarProjection(callback_scene) or callback_scene == .lorimar_followup or callback_scene == .lorimar_recruit or warriorsProjection(callback_scene) or kirovProjection(callback_scene) or earlyManorProjection(callback_scene))) continue;
        if (galleryExitPrefix(scene_raw) and (row.op == 0x32 or row.op == 0x33) and !targets.contains(row.pc)) continue;
        if ((hall_depart or hall_arrival) and !targets.contains(row.pc) and switch (row.op) {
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
                var place = try command(allocator, "place_hero");
                try put(allocator, &place, "x", integer(landing.x));
                try put(allocator, &place, "y", integer(landing.y));
                try add(allocator, &cmds, .{ .object = place });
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
            try add(allocator, &cmds, .{ .object = try command(allocator, "wait_tracks") });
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
        if (valeria_return and !targets.contains(row.pc) and switch (row.op) {
            0x11, 0x32, 0x33, 0x34, 0x39, 0x3A => true,
            0x42 => args[0] == 5 or args[0] == 6,
            else => false,
        }) continue;
        if ((fortress or fortress_return) and !targets.contains(row.pc) and switch (row.op) {
            0x00, 0x08, 0x11, 0x32, 0x33 => true,
            7 => fortress and (std.mem.eql(u8, args, &.{ 0x80, 1, 23 }) or std.mem.eql(u8, args, &.{ 0x80, 2, 48 })),
            0x41 => args[0] == 0x32 or args[0] == 0x25,
            else => false,
        }) continue;
        if (kalekka_return and !targets.contains(row.pc) and switch (row.op) {
            0x11, 0x30, 0x31, 0x32, 0x33 => true,
            7 => args[0] == 3 or args[0] == 4,
            else => false,
        }) continue;
        if (kalekka_gate and !targets.contains(row.pc) and switch (row.op) {
            0x11, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3B => true,
            else => false,
        }) continue;
        if (kalekka_fade and (row.op == 0x4C or row.op == 0x32 or row.op == 0x33)) continue;
        if (kalekka_reply and row.op == 0) continue;
        if (harbor_workshop and !targets.contains(row.pc) and switch (row.op) {
            0x00, 0x11, 0x0F, 0x30, 0x31, 0x32, 0x33, 0x4D => true,
            else => false,
        }) continue;
        if ((harbor_exchange or harbor_counter or harbor_trade) and !targets.contains(row.pc) and switch (row.op) {
            0x00 => std.mem.eql(u8, args, &.{ 0, 10, 10, 12, 2 }) or
                ((harbor_exchange or harbor_trade) and std.mem.eql(u8, args, &.{ 0, 6, 11, 16, 1 })),
            0x11 => std.mem.eql(u8, args, &.{ 0x80, 1 }),
            0x3A => args[0] == 4,
            0x4D => harbor_counter and args[1] == 11,
            else => false,
        }) continue;
        if (harbor_counter and row.op == 0x4D and std.mem.eql(u8, args, &.{ 3, 11, 0 })) continue;
        if ((kalekka_seeds or kalekka_scroll) and !targets.contains(row.pc) and switch (row.op) {
            0x00, 0x11, 0x3A, 0x4D => true,
            else => false,
        }) continue;
        if (motion) |ctx| if (ctx.fade_placement) |placement| {
            const first_offset = row.pc -| placement.first;
            const second_offset = row.pc -| placement.second;
            if ((row.pc >= placement.first and (first_offset <= 10 or first_offset == 12)) or
                (row.pc >= placement.second and second_offset <= 17))
            {
                if (targets.contains(row.pc)) return error.UnsupportedScript;
                if (row.pc == placement.second + 8) {
                    const x = @as(i64, placement.x) * 8;
                    const y = @as(i64, placement.y) * 8;
                    const walkable = ctx.grid.nearestWalkable(placement.x, placement.y) orelse return error.UnsupportedScript;
                    if (walkable.x != x or walkable.y != y) return error.UnsupportedScript;
                    var place = try command(allocator, "place_hero");
                    try put(allocator, &place, "x", integer(x));
                    try put(allocator, &place, "y", integer(y));
                    try add(allocator, &cmds, .{ .object = place });
                }
                continue;
            }
        };
        if (motion) |ctx| if (ctx.party_departure) |departure| {
            if (row.pc >= departure.cleanup and row.pc <= departure.leave) {
                if (targets.contains(row.pc)) return error.UnsupportedScript;
                if (row.pc == departure.leave) {
                    var leave = try command(allocator, "party_leave");
                    try put(allocator, &leave, "character", try str(allocator, departure.member));
                    try add(allocator, &cmds, .{ .object = leave });
                }
                continue;
            }
        };
        if (motion) |ctx| if (ctx.gate_swap_pc) |pc| {
            if (row.pc >= pc and row.pc - pc <= 8) {
                if (targets.contains(row.pc)) return error.UnsupportedScript;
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
                if (callback_scene == .warriors_hix and row.op == 0xFF and targets.contains(row.pc)) continue;
                if (motion != null and motion.?.later_castle and row.op == 0xFE and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x17, 0x80, 0x12, 1, 8, 0x1C })) continue;
                if (motion != null and motion.?.hideout_raid and row.op != 0xF0 and targets.contains(row.pc)) continue;
                if (motion != null and motion.?.manor_inn and row.op == 0xFE and targets.contains(row.pc) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0B, 2, 0x12, 0, 15 })) continue;
                if (motion != null and motion.?.mansion_reunion and ((row.op == 0xFE and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0A, 5, 0x17, 0x80 })) or
                    (row.op == 0xFF and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x33, 0x24, 3 })) or
                    (row.op != 0xF0 and targets.contains(row.pc)))) continue;
                if (!targets.contains(row.pc) or (!(motion != null and motion.?.currency_choice) and (row.op == 0xF0 or temporary == null))) return error.UnsupportedScript;
            },
            0x3D => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (alternate_dice and i < 2) continue;
                if (dragon_return and instruction.callback == .castle_tier and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x2F, 4, 0xFB, 0xFC, 0xF9 })) continue;
                if (instruction.callback == .actor_side) {
                    if (!ctx.interaction or !moraviaRecruit(callback_scene) or initializerActor(ctx.entities, args[1]) != index) return error.UnsupportedScript;
                    continue;
                }
                if (instruction.callback == .toran_cast or instruction.callback == .party_member or instruction.callback == .party_full or instruction.callback == .recruit_dead) continue;
                if (instruction.callback == .toran_count_boundary or instruction.callback == .founding_cast_boundary) {
                    if (ctx.escape) |escape| try appendGraphAlignment(allocator, &cmds, escape);
                    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                    continue;
                }
                if (ctx.hydra_return != null and !ctx.interaction and instruction.callback == .cursor_only and !targets.contains(row.pc)) continue;
                // The following switch reads the result of this party-count callback.
                if (ctx.count_join) |join| if (row.pc == join.callback and !targets.contains(row.pc)) continue;
                if (!(ctx.currency_choice and graphCurrencySwitch(graph, i + 1)) and
                    !(ctx.story_choice and graphStorySwitch(graph, i + 1))) return error.UnsupportedScript;
            },
            // Source actor steps, queue waits, facing and release. This
            // projection omits them only for the reviewed legacy forms;
            // it does not stand in for actor-track playback.
            0x00, 0x11, 0x32, 0x33, 0x3A => {
                if (keyaki and index == 15 and row.op == 0x32 and std.mem.eql(u8, args, &.{ 0x80, 0, 3, 5 })) {
                    try appendHeroTrack(allocator, motion.?.tracks orelse return error.UnsupportedScript, &cmds, program_id, row);
                    continue;
                }
                if (motion != null and motion.?.flagged_scene != null) {
                    const family = motion.?.flagged_scene.?;
                    if ((family == .scripted_battle or family == .chest_with_battle) and row.op == 0x11 and args[0] == 0x80 and args[1] <= 3) continue;
                    if (family == .vault_reward and row.op == 0 and std.mem.eql(u8, args, &.{ 0, 5, 10, 19, 2 })) continue;
                    if (family == .moravia_recruit and (reviewedGraphMotionFor(row, 0) or
                        (row.op == 0 and std.mem.eql(u8, args, &.{ 0, 6, 11, 15, 2 })) or
                        (row.op == 0x32 and args.len >= 4 and args[0] == 0x80 and args[args.len - 1] == 5 and
                            (std.mem.eql(u8, args[1..], &.{ 1, 0, 7, 1, 5 }) or std.mem.eql(u8, args[1..], &.{ 2, 0, 7, 2, 5 }) or reviewedHeroTrack(row))))) continue;
                }
                if (motion != null and motion.?.later_castle and (reviewedMotionBounded(row, 8, false, 40) or
                    reviewedHeroTrack(row) or (row.op == 0x32 and (std.mem.eql(u8, args, &.{ 15, 6, 1, 4, 2, 3, 0, 7, 2, 5 }) or
                    std.mem.eql(u8, args, &.{ 14, 6, 1, 4, 2, 0, 0, 7, 2, 5 }) or
                    std.mem.eql(u8, args, &.{ 0x80, 6, 1, 4, 2, 1, 0, 7, 2, 5 }) or
                    std.mem.eql(u8, args, &.{ 0x80, 6, 1, 4, 2, 2, 0, 7, 2, 5 }) or
                    std.mem.eql(u8, args, &.{ 11, 6, 70, 4, 2, 2, 0, 7, 3, 5 }) or
                    std.mem.eql(u8, args, &.{ 10, 6, 10, 0, 0, 6, 10, 2, 0, 3, 0, 5 }) or
                    (args.len == 12 and args[0] < 16 and args[args.len - 1] == 5))) or
                    (row.op == 0 and args.len == 5 and args[0] == 0 and
                        (args[1] == 6 or args[1] == 7) and args[2] == 11 and args[3] >= 14 and args[3] <= 16 and args[4] <= 2))) continue;
                // The linear service projection preserves the delay but not
                // the setup facing of its first actor slot.
                if (motion == null and i == 0 and row.op == 0x11 and simpleInteraction(graph) == .service) continue;
                const slots = if (temporary orelse inventory_cast) |cast| if (row.pc > cast.place_pc and row.pc < cast.release_pc) cast.slots else 0 else 0;
                if (scripted != null and scripted.?.cast != null and slots != 0 and row.op == 0x32 and
                    (std.mem.eql(u8, args, &.{ 0x41, 3, 5, 2, 7, 3, 16, 1, 0, 5 }) or
                        std.mem.eql(u8, args, &.{ 0x43, 3, 8, 2, 7, 3, 13, 1, 0, 5 }) or
                        std.mem.eql(u8, args, &.{ 0, 2, 2, 3, 18, 0, 0, 4, 0xFF, 5 }))) continue;
                if (motion) |ctx| if (ctx.count_reward) |pc| {
                    if ((row.pc == pc or row.pc == pc + 18) and !targets.contains(row.pc)) continue;
                };
                if (motion != null and motion.?.story_choice) {
                    if (row.op == 0 and (std.mem.eql(u8, args, &.{ 0, 3, 19, 20, 3 }) or std.mem.eql(u8, args, &.{ 0, 3, 20, 20, 2 }))) continue;
                    if (row.op == 0x32 and std.mem.eql(u8, args, &.{ 0x80, 2, 3, 5 }) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{0x33})) continue;
                }
                if (row.op == 0 and i == 0 and motion != null and motion.?.fade_placement != null and
                    std.mem.eql(u8, args, &.{ 0, 3, 19, 20, 3 })) continue;
                if (row.op == 0 and motion != null and ((motion.?.gift and std.mem.eql(u8, args, &.{ 0, 8, 11, 10, 1 })) or
                    (motion.?.gate != null and row.pc == motion.?.gate.?.entry and std.mem.eql(u8, args, &.{ 0, 10, 10, 12, 1 })))) continue;
                if (motion != null and motion.?.audience and
                    ((row.op == 0 and i == 0 and args.len == 5 and args[0] == 0 and args[1] == 3 and args[4] == 3 and
                        std.mem.startsWith(u8, data[instruction.end..], &.{0x1C})) or
                        (reviewedHeroTrack(row) and std.mem.startsWith(u8, data[instruction.end..], &.{0x33})))) continue;
                if (motion != null and motion.?.town_performance and
                    (reviewedHeroTrack(row) or (row.op == 0x32 and
                        std.mem.eql(u8, args, &.{ 0x80, 6, 1, 3, 0, 6, 1, 0, 0, 6, 1, 1, 0, 6, 1, 2, 0, 6, 1, 5 }) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{0x33})))) continue;
                if (motion != null and motion.?.town_performance and row.op == 0x11 and
                    ((args[0] == 0x40 or args[0] == 0x41) and args[1] <= 3)) continue;
                if (motion != null and motion.?.dock_upgrade and !motion.?.interaction and row.op == 0 and
                    (std.mem.eql(u8, args, &.{ 0, 2, 10, 23, 3 }) or std.mem.eql(u8, args, &.{ 0, 5, 10, 16, 2 }))) continue;
                if (motion != null and motion.?.palace_library and motion.?.interaction and row.op == 0 and
                    (std.mem.eql(u8, args, &.{ 0, 10, 10, 10, 1 }) or std.mem.eql(u8, args, &.{ 0, 5, 10, 20, 2 }))) continue;
                if (motion != null and motion.?.mansion_reunion) {
                    if (row.op == 0x3A and args[0] == 0x80) continue;
                    if (row.op == 0x32 and (reviewedMotionBounded(row, 0, false, 32) or
                        std.mem.eql(u8, args, &.{ 0x80, 3, 1, 0, 10, 1, 26, 0, 7, 5 }))) continue;
                }
                if (motion != null and motion.?.night_inn) {
                    if (row.op == 0 and !motion.?.interaction and std.mem.eql(u8, args, &.{ 0, 5, 10, 20, 1 })) continue;
                    if (row.op == 0x32 and reviewedHeroTrack(row)) continue;
                }
                if (motion != null and motion.?.manor_inn) {
                    if (row.op == 0x11 and reviewedGraphMotionFor(row, 3)) continue;
                    if (row.op == 0x32 and (reviewedMotionBounded(row, 3, true, 40) or reviewedHeroTrack(row))) continue;
                }
                if (motion != null and motion.?.hydra_return != null and
                    (hydraTrack(row) or (row.op == 0x11 and reviewedGraphMotionFor(row, 3)) or
                        (row.op == 0x3A and (args[0] < 16 or args[0] == 0x80)))) continue;
                if (motion != null and motion.?.hideout_raid) {
                    if (row.op == 0x32 and args[0] == 0x80) {
                        try appendHeroTrack(allocator, motion.?.tracks orelse return error.UnsupportedScript, &cmds, program_id, row);
                        continue;
                    }
                    if (row.op == 0x32 and reviewedMotionBounded(row, 3, true, 40)) continue;
                    if (row.op == 0x11 and reviewedGraphMotionFor(row, 3)) continue;
                    if (row.op == 0 and (std.mem.eql(u8, args, &.{ 0, 10, 10, 11, 1 }) or
                        std.mem.eql(u8, args, &.{ 0, 10, 10, 12, 2 }))) continue;
                }
                if (tier_departure and ((row.op == 0x32 and reviewedMotionBounded(row, 2, false, 40)) or
                    (row.op == 0x11 and reviewedGraphMotionFor(row, 2)))) continue;
                if (motion != null and motion.?.castle_muster and !targets.contains(row.pc) and
                    (reviewedMotionBounded(row, 5, false, 40) or reviewedHeroTrack(row))) continue;
                if (motion != null and (motion.?.capital_departure or motion.?.checkpoint_departure) and
                    (reviewedMotionBounded(row, 0, false, 40) or reviewedHeroTrack(row))) continue;
                if (motion != null and motion.?.dock_upgrade and !motion.?.interaction and row.op == 0x32 and
                    reviewedMotionBounded(row, 0, false, 32)) continue;
                if (motion != null and motion.?.manor_recruit and
                    ((row.op == 0x32 and (reviewedMotionBounded(row, 5, true, 32) or reviewedHeroTrack(row) or
                        std.mem.eql(u8, args, &.{ 0x80, 3, 0, 7, 3, 5 }) or
                        std.mem.eql(u8, args, &.{ 2, 3, 0, 7, 2, 5 }) or
                        std.mem.eql(u8, args, &.{ 3, 4, 4, 1, 0, 7, 5, 5 }) or
                        std.mem.eql(u8, args, &.{ 3, 4, 1, 1, 0, 7, 3, 5 }))) or
                        (row.op == 0x11 and reviewedGraphMotionFor(row, 5)))) continue;
                if (motion != null and motion.?.reply_hero_track and row.op == 0x32 and
                    std.mem.eql(u8, args, &.{ 0x80, 2, 3, 5 })) continue;
                if (motion == null or (!reviewedGraphMotionWithReverse(row, slots, slots != 0 and motion.?.slot_join != null) and !(hero_choice and row.op == 0x32 and
                    graphHeroChoiceTrack(args) and std.mem.startsWith(u8, data[instruction.end..], &.{0x33})))) return error.UnsupportedScript;
            },
            0x34 => if (!(motion != null and ((motion.?.manor_recruit and !motion.?.interaction and std.mem.eql(u8, args, &.{0xFF})) or
                (motion.?.hideout_raid and ((args.len == 5 and std.mem.eql(u8, args, &.{ 1, 2, 0xFF, 0, 0 })) or
                    (args.len == 9 and args[0] == 2 and args[1] == 2 and args[5] == 1) or
                    (args.len == 13 and args[0] == 3 and args[1] == 2 and args[5] == 1 and args[9] == 35))) or
                (motion.?.hydra_return != null and std.mem.eql(u8, args, &.{ 2, 35, 0, 19, 35, 17, 0, 19, 35 })) or
                (motion.?.manor_inn and std.mem.eql(u8, args, &.{ 3, 2, 3, 6, 12, 1, 1, 6, 18, 35, 1, 9, 18 })))))
            {
                if (temporary == null or row.pc != temporary.?.place_pc or targets.contains(row.pc)) return error.UnsupportedScript;
            },
            0x3B, 0x36, 0x39 => {
                // The legacy council dialogue does not instantiate or
                // dispose the temporary party descriptors it names.
                const ctx = motion orelse return error.UnsupportedScript;
                if (ctx.later_castle and !targets.contains(row.pc)) {
                    if (row.op == 0x3B and (std.mem.eql(u8, args, &.{ 1, 8 }) or std.mem.eql(u8, args, &.{ 3, 8, 17, 21 }))) continue;
                    if (row.op == 0x36 and i != 0 and graph.instructions[i - 1].row.op == 0x3B and
                        graph.instructions[i - 1].end == row.pc) continue;
                    if (row.op == 0x39 and std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 29, 1 })) continue;
                }
                if (ctx.hideout_raid and !targets.contains(row.pc)) {
                    if (row.op == 0x3B and (std.mem.eql(u8, args, &.{ 4, 8, 2, 1, 35 }) or
                        std.mem.eql(u8, args, &.{ 3, 8, 2, 1 })) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{0x34})) continue;
                    if (row.op == 0x39) continue;
                }
                if (ctx.manor_recruit and !ctx.interaction) {
                    if (row.op == 0x3B and !targets.contains(row.pc) and std.mem.eql(u8, args, &.{ 5, 8, 2, 1, 35, 30 }) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{ 0x34, 0xFF })) continue;
                    if (row.op == 0x39 and (std.mem.startsWith(u8, data[instruction.end..], &.{0x30}) or
                        std.mem.startsWith(u8, data[instruction.end..], &.{ 0x3A, 3 }))) continue;
                }
                if (ctx.night_inn and !ctx.interaction and row.op == 0x3B and
                    std.mem.eql(u8, args, &.{ 5, 8, 2, 1, 35, 109 }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x36, 0x33 })) continue;
                if (ctx.manor_inn and !targets.contains(row.pc)) {
                    if (row.op == 0x3B and std.mem.eql(u8, args, &.{ 4, 8, 2, 1, 35 }) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{0x34})) continue;
                    if (row.op == 0x39 and std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 13 })) continue;
                }
                if (ctx.hydra_return != null and !ctx.interaction and row.op == 0x39 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x30, 7, 0x80 })) continue;
                if (inventory_cast) |cast| {
                    if (((row.op == 0x3B and row.pc == cast.order_pc) or (row.op == 0x36 and row.pc == cast.place_pc)) and
                        !targets.contains(row.pc)) continue;
                }
                if (temporary) |cast| {
                    if ((row.op == 0x3B and row.pc == cast.order_pc and !targets.contains(row.pc)) or
                        (row.op == 0x36 and scripted != null and row.pc == cast.place_pc and !targets.contains(row.pc)) or
                        (row.op == 0x39 and row.pc == cast.release_pc and i != 0 and graph.instructions[i - 1].row.op == 0x33 and
                            graph.instructions[i - 1].end == row.pc and !targets.contains(row.pc))) continue;
                    if (row.op == 0x39 and scripted != null and row.pc == cast.release_pc and i != 0 and
                        graph.instructions[i - 1].row.op == 7 and graph.instructions[i - 1].end == row.pc and !targets.contains(row.pc)) continue;
                }
                if (ctx.town_performance and !targets.contains(row.pc)) {
                    if (row.op == 0x3B and std.mem.eql(u8, args, &.{ 3, 8, 2, 4 }) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{0x36})) continue;
                    if (row.op == 0x36 and i != 0 and graph.instructions[i - 1].row.op == 0x3B and
                        graph.instructions[i - 1].end == row.pc) continue;
                    if (row.op == 0x39 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x11, 0x80, 2, 0x41 })) continue;
                }
                if (ctx.castle_muster and !targets.contains(row.pc) and
                    ((row.op == 0x3B and std.mem.eql(u8, args, &.{ 5, 8, 2, 4, 35, 14 }) and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x36, 0x33 })) or
                        (row.op == 0x36 and i != 0 and graph.instructions[i - 1].row.op == 0x3B))) continue;
                if (!ctx.council and !ctx.audience and !ctx.night_inn) return error.UnsupportedScript;
                if (row.op == 0x3B) {
                    if (args.len < 2 or args.len > 7 or args[0] != args.len - 1 or
                        !std.mem.startsWith(u8, data[instruction.end..], &.{ 0x36, 0x33 })) return error.UnsupportedScript;
                    var slots: [256]bool = @splat(false);
                    for (args[1..]) |member| {
                        if (member >= ctx.party_ids.len or ctx.party_ids[member] == null or slots[member]) return error.UnsupportedScript;
                        slots[member] = true;
                    }
                } else if (row.op == 0x36) {
                    if (i == 0 or graph.instructions[i - 1].row.op != 0x3B or
                        graph.instructions[i - 1].end != row.pc or targets.contains(row.pc)) return error.UnsupportedScript;
                } else {
                    if (row.pc == 0 or data[row.pc - 1] != 0x24 or
                        !std.mem.startsWith(u8, data[instruction.end..], &.{9})) return error.UnsupportedScript;
                    for (graph.instructions[0..i]) |earlier| {
                        if (earlier.row.op == 0x3B) break;
                    } else return error.UnsupportedScript;
                }
            },
            0x37, 0x38 => {
                if (motion != null and (motion.?.later_castle or motion.?.castle_muster or motion.?.town_performance or motion.?.night_inn or (motion.?.audience and motion.?.interaction)) and !targets.contains(row.pc)) {
                    const paired = if (row.op == 0x37) std.mem.startsWith(u8, data[instruction.end..], &.{0x38}) else i != 0 and graph.instructions[i - 1].row.op == 0x37 and graph.instructions[i - 1].end == row.pc;
                    if (paired) continue;
                }
                if (scripted) |arrival| {
                    if (row.op == 0x38 and arrival.cast != null and row.pc + 3 == arrival.warp_pc and !targets.contains(row.pc)) continue;
                }
                const cast = inventory_cast orelse return error.UnsupportedScript;
                if (row.pc != cast.release_pc + @as(usize, row.op - 0x37) or targets.contains(row.pc)) return error.UnsupportedScript;
            },
            0x50 => {
                if (args.len != 2 or args[0] > 1) return error.UnsupportedScript;
                if (!(motion != null and ((motion.?.gift and args[0] == 0) or
                    (motion.?.rikon and index == 2 and std.mem.eql(u8, args, &.{ 1, 0xB0 })) or
                    (callback_scene == .astral_reward and std.mem.eql(u8, args, &.{ 0, 0x54 })) or
                    (callback_scene == .kimberly_letter and std.mem.eql(u8, args, &.{ 1, 0x5A })) or
                    (motion.?.kirinji_reward and std.mem.eql(u8, args, &.{ 0, 0xAF })) or
                    (forest_map_room and index == 7 and std.mem.eql(u8, args, &.{ 0, 0x52 })) or
                    (callback_scene == .fortress_flight and std.mem.eql(u8, args, &.{ 1, 0x59 })) or
                    (callback_scene == .dragon_grass and std.mem.eql(u8, args, &.{ 0, 0x59 })) or
                    (motion.?.flagged_scene == .vault_reward and std.mem.eql(u8, args, &.{ 0, 0x56 })) or
                    (motion.?.later_castle and args[0] == 0 and (args[1] == 0x57 or args[1] == 0x5A)) or
                    (motion.?.palace_library and motion.?.interaction and std.mem.eql(u8, args, &.{ 1, 0x54 })) or
                    (motion.?.night_inn and !motion.?.interaction and std.mem.eql(u8, args, &.{ 1, 0xB1 })) or
                    (motion.?.manor_inn and !motion.?.interaction and std.mem.eql(u8, args, &.{ 1, 0xAF })) or
                    (motion.?.scenery_scene == .castle_relocation and index == 11 and std.mem.eql(u8, args, &.{ 0, 0xB2 })) or
                    (motion.?.hideout_raid and (std.mem.eql(u8, args, &.{ 0, 0xB1 }) or std.mem.eql(u8, args, &.{ 0, 0x55 }))) or
                    (motion.?.count_reward != null and row.pc == motion.?.count_reward.? + 8 and !targets.contains(row.pc)))))
                {
                    const cast = inventory_cast orelse return error.UnsupportedScript;
                    if (row.pc <= cast.place_pc or row.pc >= cast.release_pc) return error.UnsupportedScript;
                }
                try appendInventoryEdit(allocator, &cmds, bindings, args[1], if (args[0] == 0) "give" else "take");
            },
            0x07 => {
                if (callback_scene == .mina_dance) {
                    // Retain the Hero's fade placement, not the dance choreography.
                    if (args[0] != 0x80) continue;
                    if (args.len != 3 or targets.contains(row.pc)) return error.UnsupportedScript;
                    if (args[1] == 2 and i != 0 and graph.instructions[i - 1].end == row.pc and
                        graph.instructions[i - 1].row.op == 7 and
                        std.mem.startsWith(u8, graph.instructions[i - 1].row.operands, &.{ 0x80, 1 })) continue;
                    const tail = sourceTail(data, instruction.end);
                    if (args[1] != 1 or tail.len < 4 or !std.mem.startsWith(u8, tail, &.{ 7, 0x80, 2 })) return error.UnsupportedScript;
                    try appendGraphHeroPlacement(allocator, motion.?.grid, &cmds, args[2], tail[3]);
                    continue;
                }
                if (callback_scene == .kimberly_letter) {
                    const ctx = motion orelse return error.UnsupportedScript;
                    if (args[0] != 0x80) continue; // temporary actor descriptor
                    if (args.len != 3 or targets.contains(row.pc)) return error.UnsupportedScript;
                    if (args[1] == 2 and i != 0 and graph.instructions[i - 1].end == row.pc and
                        graph.instructions[i - 1].row.op == 7 and
                        std.mem.startsWith(u8, graph.instructions[i - 1].row.operands, &.{ 0x80, 1 })) continue;
                    const tail = sourceTail(data, instruction.end);
                    if (args[1] != 1 or tail.len < 4 or !std.mem.startsWith(u8, tail, &.{ 7, 0x80, 2 })) return error.UnsupportedScript;
                    // The intermediate hide parks both axes off-grid.
                    if (args[2] == 0xFE and tail[3] == 0xFE) continue;
                    try appendGraphHeroPlacement(allocator, ctx.grid, &cmds, args[2], tail[3]);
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
                    if (args[1] == 2 and i != 0 and graph.instructions[i - 1].row.op == 7 and graph.instructions[i - 1].end == row.pc and
                        std.mem.startsWith(u8, graph.instructions[i - 1].row.operands, &.{ 0x80, 1 })) continue;
                    const tail = sourceTail(data, instruction.end);
                    if (args[1] != 1 or tail.len < 4 or !std.mem.startsWith(u8, tail, &.{ 7, 0x80, 2 })) return error.UnsupportedScript;
                    const x = args[2];
                    const y = tail[3];
                    if (x >= ctx.grid.width or y >= ctx.grid.height or ctx.grid.cells[@as(usize, y) * ctx.grid.width + x] != 1) continue;
                    try appendGraphHeroPlacement(allocator, ctx.grid, &cmds, x, y);
                    continue;
                }
                if (callback_scene == .manor_reposition or callbacks.manorRuneResidentPlacement(callback_scene, args)) {
                    const ctx = motion orelse return error.UnsupportedScript;
                    if (args.len != 3 or args[0] >= 3) return error.UnsupportedScript;
                    if (args[1] != 1) {
                        if (args[1] != 2 or i == 0 or graph.instructions[i - 1].end != row.pc or
                            !std.mem.startsWith(u8, graph.instructions[i - 1].row.operands, &.{ args[0], 1 })) return error.UnsupportedScript;
                        continue;
                    }
                    const tail = data[instruction.end..];
                    if (tail.len < 4 or !std.mem.startsWith(u8, tail, &.{ 7, args[0], 2 })) return error.UnsupportedScript;
                    try appendManorPlacement(allocator, &cmds, room, ctx.entities, args[0], args[2], tail[3]);
                    continue;
                }
                if ((callback_scene == .manor_rune or callback_scene == .manor_ted_choice) and
                    (std.mem.eql(u8, args, &.{ 0x80, 1, 10 }) or std.mem.eql(u8, args, &.{ 0x80, 2, 11 })))
                {
                    if (args[1] == 2) continue;
                    const ctx = motion orelse return error.UnsupportedScript;
                    if (!std.mem.startsWith(u8, data[instruction.end..], &.{ 7, 0x80, 2, 11 }) or
                        ctx.grid.width <= 10 or ctx.grid.height <= 11 or ctx.grid.cells[11 * ctx.grid.width + 10] != 1) return error.UnsupportedScript;
                    var place = try command(allocator, "place_hero");
                    try put(allocator, &place, "x", integer(80));
                    try put(allocator, &place, "y", integer(88));
                    try add(allocator, &cmds, .{ .object = place });
                    continue;
                }
                if (motion != null and motion.?.flagged_scene == .scripted_battle and
                    (std.mem.eql(u8, args, &.{ 0, 1, 41 }) or std.mem.eql(u8, args, &.{ 0, 2, 11 }))) continue;
                if (motion != null and motion.?.later_castle and args.len == 3 and args[0] >= 10 and args[0] <= 15 and
                    (args[1] == 1 or args[1] == 2)) continue;
                if (motion != null and motion.?.capital_departure and args.len >= 2 and
                    ((args.len == 2 and (args[0] == 9 or args[0] == 10) and args[1] == 5) or
                        (args.len == 3 and ((args[0] == 6 and (args[1] == 1 or args[1] == 2)) or
                            ((args[0] == 9 or args[0] == 10) and args[1] == 3 and args[2] == 10) or
                            ((args[0] == 1 or args[0] == 9 or args[0] == 10) and (args[1] == 1 or args[1] == 2) and args[2] == 255))))) continue;
                if (motion != null and motion.?.checkpoint_departure and args.len == 3 and
                    (args[0] == 18 or args[0] == 19) and (args[1] == 1 or args[1] == 2)) continue;
                if (motion != null and motion.?.castle_muster and !targets.contains(row.pc) and
                    ((args.len == 3 and args[0] >= 2 and args[0] <= 10 and (args[1] == 1 or args[1] == 2)) or
                        std.mem.eql(u8, args, &.{ 0x11, 4, 0, 0x1F, 0x46 }))) continue;
                if (motion != null and motion.?.hideout_raid and args.len == 3 and !targets.contains(row.pc)) {
                    if (args[0] < 16 and args[1] == 0 and args[2] == 0) continue;
                    if (std.mem.eql(u8, args, &.{ 0x80, 2, 0xFF })) continue;
                }
                if (motion != null and motion.?.hydra_return != null and !motion.?.interaction and !targets.contains(row.pc)) {
                    if (args.len == 2 and args[0] < 16 and args[1] == 5) continue;
                    if (args.len == 3 and args[0] < 16 and args[1] == 3 and (args[2] == 5 or args[2] == 9 or args[2] >= 0xEB)) continue;
                    if (std.mem.eql(u8, args, &.{ 0x80, 1, 200 }) and std.mem.startsWith(u8, data[instruction.end..], &.{ 7, 0x80, 2, 32 })) continue;
                    if (std.mem.eql(u8, args, &.{ 0x80, 2, 32 }) and row.pc >= 4 and
                        std.mem.eql(u8, data[row.pc - 4 .. row.pc], &.{ 7, 0x80, 1, 200 })) continue;
                }
                if (motion != null and motion.?.manor_inn and args.len == 3 and
                    ((args[0] < 5 and args[1] == 0 and args[2] == 0) or
                        (args[0] == 0x42 and ((args[1] == 1 and args[2] == 6) or (args[1] == 2 and args[2] == 15))))) continue;
                if (motion != null and motion.?.night_inn and args.len == 3 and args[0] < 6 and
                    ((args[1] == 0 and args[2] == 0) or (args[1] == 3 and args[2] >= 0xDD))) continue;
                if (motion != null and motion.?.mansion_reunion and args.len == 3 and args[1] == 0 and args[2] == 0 and
                    args[0] < 5 and !targets.contains(row.pc)) continue;
                if (motion != null and (motion.?.mansion_reunion or motion.?.night_inn or motion.?.manor_inn or motion.?.hydra_return != null or motion.?.hideout_raid) and args.len == 3 and args[0] == 0x80 and args[1] <= 2 and args[1] >= 1) {
                    if (args[1] == 2 and i != 0 and graph.instructions[i - 1].row.op == 7 and graph.instructions[i - 1].end == row.pc and
                        std.mem.eql(u8, graph.instructions[i - 1].row.operands[0..2], &.{ 0x80, 1 })) continue;
                    const tail = sourceTail(data, instruction.end);
                    if (args[1] != 1 or tail.len < 4 or !std.mem.startsWith(u8, tail, &.{ 7, 0x80, 2 })) return error.UnsupportedScript;
                    var placement = try command(allocator, "place_hero");
                    try put(allocator, &placement, "x", integer(@as(i64, args[2]) * 8));
                    try put(allocator, &placement, "y", integer(@as(i64, tail[3]) * 8));
                    try add(allocator, &cmds, .{ .object = placement });
                    continue;
                }
                if (motion != null and motion.?.palace_library and !motion.?.interaction and
                    std.mem.eql(u8, args, &.{ 9, 0, 0 }) and
                    (std.mem.startsWith(u8, data[instruction.end..], &.{ 7, 9, 1 }) or
                        std.mem.startsWith(u8, data[instruction.end..], &.{ 0x41, 0xAE }))) continue;
                if (motion != null and motion.?.manor_recruit and !motion.?.interaction and args.len == 3 and args[0] < 0x40) {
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
                if (scripted != null and scripted.?.cast != null and args.len == 3 and args[2] == 0xFE and !targets.contains(row.pc)) {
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
                if (args[1] == 1 and i + 1 < graph.instructions.len) {
                    const next = graph.instructions[i + 1].row;
                    if (next.pc != instruction.end or next.op != 7 or next.operands.len != 3 or
                        next.operands[0] != args[0] or next.operands[1] != 2 or targets.contains(next.pc)) return error.UnsupportedScript;
                } else if (args[1] == 2 and i != 0) {
                    const prev = graph.instructions[i - 1];
                    if (prev.end != row.pc or prev.row.op != 7 or prev.row.operands.len != 3 or
                        prev.row.operands[0] != args[0] or prev.row.operands[1] != 1) return error.UnsupportedScript;
                } else if (!(motion.?.party_reunion and reunion_prize != null and args[1] == 0 and args[2] == 0)) return error.UnsupportedScript;
            },
            0x4B => {
                if (gregminster_opening and index == 37 and row.pc == 0x3B827 and std.mem.eql(u8, args, &.{ 0, 35, 6 })) {
                    var join = try command(allocator, "party_join");
                    try put(allocator, &join, "character", try str(allocator, motion.?.party_ids[35] orelse return error.UnsupportedScript));
                    try put(allocator, &join, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = join });
                    continue;
                }
                if (kobold_village and index == 10 and row.pc == 0x356C2 and std.mem.eql(u8, args, &.{ 0, 21, 22 })) {
                    const member = motion.?.party_ids[args[1]] orelse return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, "party_load", member);
                    var advance = try command(allocator, "advance_character");
                    try put(allocator, &advance, "character", try str(allocator, member));
                    try put(allocator, &advance, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = advance });
                    continue;
                }
                if (rematch and index == 3 and args.len == 3 and args[0] == 0 and
                    (args[1] == 48 or args[1] == 49) and args[2] == 28)
                {
                    const member = motion.?.party_ids[args[1]] orelse return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, "party_load", member);
                    var advance = try command(allocator, "advance_character");
                    try put(allocator, &advance, "character", try str(allocator, member));
                    try put(allocator, &advance, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = advance });
                    continue;
                }
                if (callback_scene == .mina_dance and std.mem.eql(u8, args, &.{ 0, 61, 13 })) {
                    const member = motion.?.party_ids[61] orelse return error.UnsupportedScript;
                    var join = try command(allocator, "party_join");
                    try put(allocator, &join, "character", try str(allocator, member));
                    try put(allocator, &join, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = join });
                    continue;
                }
                if (founding_council and (row.pc == 0x4004C or row.pc == 0x40199) and std.mem.eql(u8, args, &.{ 0, 4, 14 })) {
                    var join = try command(allocator, "party_join");
                    try put(allocator, &join, "character", .{ .string = "kirkis" });
                    try put(allocator, &join, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = join });
                    continue;
                }
                if (callback_scene == .kouan_rescue and std.mem.eql(u8, args, &.{ 0, 30, 17 }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x4A, 0, 30 }))
                {
                    const member = motion.?.party_ids[30] orelse return error.UnsupportedScript;
                    var join = try command(allocator, "party_join");
                    try put(allocator, &join, "character", try str(allocator, member));
                    try put(allocator, &join, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = join });
                    continue;
                }
                if ((motion != null and motion.?.staged_chest == .juppo and index == 8 and std.mem.eql(u8, args, &.{ 0, 39, 9 })) or
                    (callback_scene == .kimberly_letter and std.mem.eql(u8, args, &.{ 0, 45, 16 })) or
                    (callback_scene == .qlon_release and std.mem.eql(u8, args, &.{ 0, 28, 31 })) or
                    (callback_scene == .castle_founding and std.mem.eql(u8, args, &.{ 0, 26, 11 })) or
                    (callback_scene == .warriors_hix and std.mem.eql(u8, args, &.{ 0, 63, 37 })) or
                    (callback_scene == .moravia_kessler and std.mem.eql(u8, args, &.{ 0, 40, 15 })))
                {
                    var advance = try command(allocator, "advance_character");
                    try put(allocator, &advance, "character", try str(allocator, motion.?.party_ids[args[1]] orelse return error.UnsupportedScript));
                    try put(allocator, &advance, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = advance });
                    continue;
                }
                if ((callback_scene == .fortress_recruit and std.mem.eql(u8, args, &.{ 0, 19, 18 })) or
                    (callback_scene == .warriors_tengaar and std.mem.eql(u8, args, &.{ 0, 33, 41 })))
                {
                    const member = motion.?.party_ids[args[1]] orelse return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, "party_load", member);
                    var advance = try command(allocator, "advance_character");
                    try put(allocator, &advance, "character", try str(allocator, member));
                    try put(allocator, &advance, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = advance });
                    continue;
                }
                if ((toran_muster and index == 22 and std.mem.eql(u8, args, &.{ 0, 10, 47 })) or
                    (callback_scene == .scouting_recruit and std.mem.eql(u8, args, &.{ 0, 91, 20 })) or
                    (callback_scene == .scouting_growth and std.mem.eql(u8, args, &.{ 0, 68, 21 })))
                {
                    var join = try command(allocator, if (callback_scene == .scouting_growth) "advance_character" else "party_join");
                    try put(allocator, &join, "character", try str(allocator, motion.?.party_ids[args[1]] orelse return error.UnsupportedScript));
                    try put(allocator, &join, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = join });
                    continue;
                }
                const ctx = motion orelse return error.UnsupportedScript;
                if (callback_scene == .palace_recruit_debug and std.mem.eql(u8, args, &.{ 0, 8, 95 })) {
                    const member = ctx.party_ids[8] orelse return error.UnsupportedScript;
                    if (!std.mem.eql(u8, member, "hero")) return error.UnsupportedScript;
                    var join = try command(allocator, "party_join");
                    try put(allocator, &join, "character", try str(allocator, member));
                    try put(allocator, &join, "level_advances", integer(95));
                    try add(allocator, &cmds, .{ .object = join });
                    continue;
                }
                if (ctx.staged_chest == .reserve and index == 2 and std.mem.eql(u8, args, &.{ 0, 37, 39 })) {
                    const member = ctx.party_ids[37] orelse return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, "party_load", member);
                    var advance = try command(allocator, "advance_character");
                    try put(allocator, &advance, "character", try str(allocator, member));
                    try put(allocator, &advance, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = advance });
                    continue;
                }
                if ((ctx.guarded_choice == .challenge and index == 1 and !ctx.interaction and args.len == 3 and args[0] == 0) or
                    (ctx.scenery_scene == .teien_gate and index == 1 and std.mem.eql(u8, args, &.{ 0, 66, 46 })))
                {
                    var join = try command(allocator, "party_join");
                    const member = if (args[1] < ctx.party_ids.len) ctx.party_ids[args[1]] orelse return error.UnsupportedScript else return error.UnsupportedScript;
                    try put(allocator, &join, "character", try str(allocator, member));
                    try put(allocator, &join, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = join });
                    continue;
                }
                if (kaku_meg and std.mem.eql(u8, args, &.{ 0, 76, 15 })) {
                    if (args[1] >= ctx.party_ids.len) return error.UnsupportedScript;
                    var join = try command(allocator, "party_join");
                    try put(allocator, &join, "character", try str(allocator, ctx.party_ids[args[1]] orelse return error.UnsupportedScript));
                    try put(allocator, &join, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = join });
                    continue;
                }
                if (ruined_dock and std.mem.eql(u8, args, &.{ 0, 32, 9 }) and i > 0 and
                    graph.instructions[i - 1].row.op == 0x1F and graph.instructions[i - 1].end == row.pc)
                {
                    var advance = try command(allocator, "advance_character");
                    try put(allocator, &advance, "character", try str(allocator, "tai_ho"));
                    try put(allocator, &advance, "level_advances", integer(9));
                    try add(allocator, &cmds, .{ .object = advance });
                    continue;
                }
                if (valeria_return and std.mem.eql(u8, args, &.{ 1, 36, 2 })) {
                    if (valeria_recruit) {
                        var advance = try command(allocator, "advance_character");
                        try put(allocator, &advance, "character", try str(allocator, "valeria"));
                        try put(allocator, &advance, "level_advances", integer(2));
                        try put(allocator, &advance, "add_hero_level", boolean(true));
                        try add(allocator, &cmds, .{ .object = advance });
                    }
                    continue;
                }
                if (fortress_return and (std.mem.eql(u8, args, &.{ 0, 16, 44 }) or std.mem.eql(u8, args, &.{ 0, 42, 27 }))) {
                    if (args[1] >= ctx.party_ids.len) return error.UnsupportedScript;
                    const member = ctx.party_ids[args[1]] orelse return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, "party_load", member);
                    var advance = try command(allocator, "advance_character");
                    try put(allocator, &advance, "character", try str(allocator, member));
                    try put(allocator, &advance, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = advance });
                    continue;
                }
                if (harborCounterAlign(data, if (i + 1 < graph.instructions.len) graph.instructions[i + 1] else instruction)) continue;
                if (harbor_workshop and (std.mem.eql(u8, args, &.{ 0, 5, 22 }) or std.mem.eql(u8, args, &.{ 0, 13, 26 })) and i > 0 and
                    graph.instructions[i - 1].row.op == 0x45 and std.mem.eql(u8, graph.instructions[i - 1].row.operands, args[1..2]))
                {
                    if (args[1] >= ctx.party_ids.len) return error.UnsupportedScript;
                    const member = ctx.party_ids[args[1]] orelse return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, "party_load", member);
                    var advance = try command(allocator, "advance_character");
                    try put(allocator, &advance, "character", try str(allocator, member));
                    try put(allocator, &advance, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = advance });
                    continue;
                }
                if (args.len == 3 and args[1] < ctx.party_ids.len and i > 0 and
                    graph.instructions[i - 1].row.op == 0x45 and std.mem.eql(u8, graph.instructions[i - 1].row.operands, args[1..2]) and
                    ((std.mem.eql(u8, args, &.{ 0, 52, 34 }) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{ 0x24, 0x3A, 2, 0x25, 0x2E, 0xFB })) or
                        (dragon_recruit and std.mem.eql(u8, args, &.{ 0, 55, 36 }) and
                            std.mem.startsWith(u8, data[instruction.end..], &.{ 0x24, 0x3A, 3, 0x25, 0x2E, 0xFB })) or
                        (callback_scene == .castle_rescue_recruit and std.mem.eql(u8, args, &.{ 0, 107, 47 }) and
                            std.mem.startsWith(u8, data[instruction.end..], &.{ 0x24, 0x3A, 9, 0x25, 0x2E, 0xFB }))))
                {
                    var join = try command(allocator, "party_join");
                    try put(allocator, &join, "character", try str(allocator, ctx.party_ids[args[1]] orelse return error.UnsupportedScript));
                    try put(allocator, &join, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = join });
                    continue;
                }
                if ((ctx.later_castle and (std.mem.eql(u8, args, &.{ 0, 7, 18 }) or std.mem.eql(u8, args, &.{ 0, 23, 37 }))) or
                    (kalekka_return and std.mem.eql(u8, args, &.{ 0, 18, 18 }) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{ 3, 0, 71, 22, 0xFD })) or
                    (toran_phase == .depart and std.mem.eql(u8, args, &.{ 0, 38, 8 })))
                {
                    if (args[1] >= ctx.party_ids.len) return error.UnsupportedScript;
                    var advance = try command(allocator, "advance_character");
                    try put(allocator, &advance, "character", try str(allocator, ctx.party_ids[args[1]] orelse return error.UnsupportedScript));
                    try put(allocator, &advance, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = advance });
                    continue;
                }
                if (ctx.castle_muster and (std.mem.eql(u8, args, &.{ 0, 9, 11 }) or std.mem.eql(u8, args, &.{ 0, 75, 15 })) and
                    i != 0 and graph.instructions[i - 1].end == row.pc and graph.instructions[i - 1].row.op == 0x45 and
                    std.mem.eql(u8, graph.instructions[i - 1].row.operands, args[1..2]))
                {
                    const member = ctx.party_ids[args[1]] orelse return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, "party_load", member);
                    var advance = try command(allocator, "advance_character");
                    try put(allocator, &advance, "character", try str(allocator, member));
                    try put(allocator, &advance, "level_advances", integer(args[2]));
                    try add(allocator, &cmds, .{ .object = advance });
                    continue;
                }
                if (ctx.hideout_raid and std.mem.eql(u8, args, &.{ 0, 109, 5 })) {
                    var join = try command(allocator, "party_join");
                    try put(allocator, &join, "character", try str(allocator, "odessa"));
                    try put(allocator, &join, "level_advances", integer(5));
                    try add(allocator, &cmds, .{ .object = join });
                    continue;
                }
                if (ctx.manor_recruit and args.len == 3 and args[0] == 0 and args[1] < ctx.party_ids.len and i != 0 and !targets.contains(row.pc)) {
                    const prior = graph.instructions[i - 1];
                    if (prior.row.op == 0x45 and prior.end == row.pc and std.mem.eql(u8, prior.row.operands, args[1..2])) {
                        var cmd = try command(allocator, if (ctx.interaction) "advance_character" else "party_join");
                        try put(allocator, &cmd, "character", try str(allocator, ctx.party_ids[args[1]] orelse return error.UnsupportedScript));
                        if (args[2] != 0) try put(allocator, &cmd, "level_advances", integer(args[2]));
                        try add(allocator, &cmds, .{ .object = cmd });
                        continue;
                    }
                }
                if (ctx.count_join) |join| {
                    if (row.pc == join.join and !targets.contains(row.pc)) {
                        var recruit = try command(allocator, "party_join");
                        try put(allocator, &recruit, "character", try str(allocator, ctx.party_ids[join.member].?));
                        try put(allocator, &recruit, "level_advances", integer(args[2]));
                        try add(allocator, &cmds, .{ .object = recruit });
                        continue;
                    }
                }
                if (ctx.slot_join) |join| {
                    if (row.pc == join.pc + 2 and !targets.contains(row.pc)) {
                        const member = if (join.member < ctx.party_ids.len) ctx.party_ids[join.member] orelse return error.UnsupportedScript else return error.UnsupportedScript;
                        var cmd = try command(allocator, "party_join");
                        try put(allocator, &cmd, "character", try str(allocator, member));
                        try put(allocator, &cmd, "level_advances", integer(args[2]));
                        try add(allocator, &cmds, .{ .object = cmd });
                        continue;
                    }
                }
                if (!inn and !targets.contains(row.pc) and graphReserveTail(graph, i, ctx.party_ids)) continue;
                if (ctx.gate_reset and ctx.interaction and !targets.contains(row.pc) and graphFadeReserve(graph, i, ctx.party_ids)) continue;
                if (temporary != null and args.len == 3 and args[0] == 1 and args[1] < ctx.party_ids.len and
                    ctx.party_ids[args[1]] != null and i != 0 and !targets.contains(row.pc))
                {
                    const prev = graph.instructions[i - 1];
                    if (prev.end == row.pc and prev.row.op == 0x45 and std.mem.eql(u8, prev.row.operands, args[1..2]) and
                        std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})) continue;
                }
                // Only the legacy join with growth is admitted here; the
                // reserve, load-only and growth-only paths are distinct.
                if (args.len != 3 or args[0] != 0 or args[1] >= ctx.party_ids.len) return error.UnsupportedScript;
                if (i == 0 or i + 1 >= graph.instructions.len or targets.contains(row.pc)) return error.UnsupportedScript;
                const prev = graph.instructions[i - 1];
                const next = graph.instructions[i + 1].row;
                if (prev.end != row.pc or prev.row.op != 0x45 or !std.mem.eql(u8, prev.row.operands, args[1..2]) or
                    next.pc != instruction.end or (!(next.op == 0x32 and reviewedGraphMotion(next)) and
                    !(ctx.chest_room and graphFadeJoin(graph, i)) and !ctx.placed_fade_recruit and
                    !((ctx.recovery_room or ctx.town_recruit_scene) and ctx.interaction and graphRecoveryJoin(graph, i)))) return error.UnsupportedScript;
                const member = ctx.party_ids[args[1]] orelse return error.UnsupportedScript;
                const reserve_growth = ctx.reserve_growth_pc == row.pc;
                if (reserve_growth) {
                    var load = try command(allocator, "party_load");
                    try put(allocator, &load, "character", try str(allocator, member));
                    try add(allocator, &cmds, .{ .object = load });
                }
                var join = try command(allocator, if (reserve_growth) "advance_character" else "party_join");
                try put(allocator, &join, "character", try str(allocator, member));
                if (args[2] != 0) try put(allocator, &join, "level_advances", integer(args[2]));
                try add(allocator, &cmds, .{ .object = join });
            },
            0x1F => {
                if (required_member) |member| {
                    if (args.len != 1 or args[0] != @intFromBool(callback_scene == .lorimar_reply)) return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, "party_load", motion.?.party_ids[member] orelse return error.UnsupportedScript);
                    continue;
                }
                if (founding_council and (index == 3 or index == 6 or index == 13) and args.len == 2 and args[0] == 0xFF) {
                    try appendPartyChange(allocator, &cmds, "party_load", motion.?.party_ids[args[1]] orelse return error.UnsupportedScript);
                    continue;
                }
                if (callback_scene == .gregminster_muster and args.len == 2 and args[0] == 0xFF and
                    (args[1] == 35 or args[1] == 17))
                {
                    try appendPartyChange(allocator, &cmds, "party_load", motion.?.party_ids[args[1]] orelse return error.UnsupportedScript);
                    continue;
                }
                if (ruined_dock and std.mem.eql(u8, args, &.{0}) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x4B, 0, 32, 9 }))
                {
                    try appendPartyChange(allocator, &cmds, "party_load", "tai_ho");
                    continue;
                }
                if (valeria_return and std.mem.eql(u8, args, &.{0})) {
                    if (valeria_recruit) try appendPartyChange(allocator, &cmds, "party_load", "valeria");
                    continue;
                }
                if (motion != null and motion.?.later_castle and args.len == 2 and args[0] == 0xFF and
                    (args[1] == 15 or args[1] == 17 or args[1] == 21 or args[1] == 23 or args[1] == 35))
                {
                    if (antidoteMusterSite(data, row.pc, 2, 8))
                        try appendPartyChange(allocator, &cmds, "party_load", motion.?.party_ids[args[1]] orelse return error.UnsupportedScript);
                    continue;
                }
                if (motion != null and motion.?.capital_departure and std.mem.eql(u8, args, &.{0}) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x4A, 0, 35 })) continue;
                if (motion != null and motion.?.castle_muster and args[0] <= 1 and !targets.contains(row.pc)) continue;
                if (motion != null and motion.?.hideout_raid and args.len == 1 and !targets.contains(row.pc)) {
                    if (args[0] == 1 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x4B, 0, 109, 5 })) continue;
                    if (args[0] == 2 and std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 24, 32 })) {
                        try appendPartyChange(allocator, &cmds, "party_join", "viktor");
                        continue;
                    }
                }
                if (reunion_prize != null and args.len == 1 and args[0] <= 3 and !targets.contains(row.pc)) {
                    const members = [_][]const u8{ "ted", "gremio", "cleo", "pahn" };
                    try appendPartyChange(allocator, &cmds, "party_join", members[args[0]]);
                    continue;
                }
                const ctx = motion orelse return error.UnsupportedScript;
                if (ctx.harbor_briefing and !ctx.interaction and args.len == 2 and args[0] == 0xFF and
                    (args[1] == 15 or args[1] == 23)) continue;
                if (ctx.count_join) |join| {
                    if ((row.pc == join.control + 4 or row.pc == join.control + 5 or row.pc == join.alternate) and !targets.contains(row.pc)) continue;
                }
                const join = ctx.slot_join orelse return error.UnsupportedScript;
                if (row.pc != join.pc or targets.contains(row.pc)) return error.UnsupportedScript;
                var mark = try command(allocator, "recruit_mark_loaded");
                try put(allocator, &mark, "index", integer(join.member));
                try add(allocator, &cmds, .{ .object = mark });
            },
            0x4A => {
                const ctx = motion orelse return error.UnsupportedScript;
                if ((required_member != null and std.mem.eql(u8, args, &.{ 0, required_member.? })) or
                    (callback_scene == .gregminster_muster and args.len == 2 and args[0] == 0 and (args[1] == 35 or args[1] == 17)) or
                    (founding_council and (index == 3 or index == 13) and args[0] == 0))
                {
                    var payload = try command(allocator, "auxiliary_party_add");
                    try put(allocator, &payload, "character", integer(args[1]));
                    var action = try command(allocator, "area_action");
                    try put(allocator, &action, "area", .{ .object = payload });
                    try add(allocator, &cmds, .{ .object = action });
                    continue;
                }
                if (callback_scene == .qlon_release and args.len == 2 and args[0] == 1 and (args[1] == 35 or args[1] == 17)) {
                    var payload = try command(allocator, "auxiliary_party_remove");
                    try put(allocator, &payload, "character", integer(args[1]));
                    var action = try command(allocator, "area_action");
                    try put(allocator, &action, "area", .{ .object = payload });
                    try add(allocator, &cmds, .{ .object = action });
                    continue;
                }
                if (valeria_return and std.mem.eql(u8, args, &.{ 0, 36 })) {
                    if (valeria_recruit) {
                        var area = try command(allocator, "auxiliary_party_add");
                        try put(allocator, &area, "character", integer(36));
                        var action = try command(allocator, "area_action");
                        try put(allocator, &action, "area", area);
                        try add(allocator, &cmds, .{ .object = action });
                    }
                    continue;
                }
                if (ctx.later_castle and args.len == 2) {
                    if (args[0] == 1 and args[1] == 35) continue;
                    if (args[0] == 0 and (args[1] == 15 or args[1] == 17 or args[1] == 21 or args[1] == 23 or args[1] == 35)) {
                        if (i >= 2 and std.mem.eql(u8, graph.instructions[i - 1].row.operands, &.{ 0xFF, args[1] }) and
                            graph.instructions[i - 1].row.op == 0x1F and (args[1] == 17 or args[1] == 35) and
                            antidoteMusterSite(data, row.pc, 5, 11))
                        {
                            var area = try command(allocator, "auxiliary_party_add");
                            try put(allocator, &area, "character", integer(args[1]));
                            var action = try command(allocator, "area_action");
                            try put(allocator, &action, "area", area);
                            try add(allocator, &cmds, .{ .object = action });
                        }
                        continue;
                    }
                }
                if (ctx.capital_departure and std.mem.eql(u8, args, &.{ 0, 35 })) continue;
                if (ctx.castle_muster and !targets.contains(row.pc) and
                    (std.mem.eql(u8, args, &.{ 0, 36 }) or std.mem.eql(u8, args, &.{ 0, 35 }))) continue;
                if (ctx.harbor_briefing and !ctx.interaction and (std.mem.eql(u8, args, &.{ 0, 23 }) or std.mem.eql(u8, args, &.{ 0, 15 }))) continue;
                const join = ctx.count_join orelse return error.UnsupportedScript;
                if (row.pc != join.join - 3) return error.UnsupportedScript;
                var payload = try command(allocator, "auxiliary_party_add");
                try put(allocator, &payload, "character", integer(join.member));
                var action = try command(allocator, "area_action");
                try put(allocator, &action, "area", .{ .object = payload });
                try add(allocator, &cmds, .{ .object = action });
            },
            0x4C => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (callback_scene == .castle_founding and std.mem.eql(u8, args, &.{ 2, 0 })) {
                    try add(allocator, &cmds, .{ .object = try command(allocator, "party_restore") });
                    continue;
                }
                if (tea_scene and index == 6 and row.pc == 0x22FB3 and std.mem.eql(u8, args, &.{ 2, 255 })) {
                    try add(allocator, &cmds, .{ .object = try command(allocator, "party_restore") });
                    continue;
                }
                if (ctx.night_inn and !ctx.interaction and std.mem.eql(u8, args, &.{ 2, 0xFF }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 9, 0x10, 0xFD }))
                {
                    try add(allocator, &cmds, .{ .object = try command(allocator, "party_restore") });
                    continue;
                }
                if (ctx.palace_library and ctx.interaction and std.mem.eql(u8, args, &.{ 0, 1 }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 0x2F, 8, 0xFD })) continue;
                if (ctx.dock_upgrade and !ctx.interaction and std.mem.eql(u8, args, &.{ 2, 0 }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x45, 0xFF, 1, 0x45, 0xFF, 20, 0x45, 0xFF, 17, 0x20, 0xFF, 3, 0xFC })) continue;
                if (ctx.town_recruit_scene and !ctx.interaction and i == 1 and std.mem.eql(u8, args, &.{ 2, 0 })) continue;
                if (ctx.currency_choice and graphCurrencyCharge(graph, i)) {
                    var charge = try command(allocator, "money_edit");
                    try put(allocator, &charge, "parameter", integer(args[0]));
                    try put(allocator, &charge, "amount", integer(@as(u32, args[1]) * 100));
                    try add(allocator, &cmds, .{ .object = charge });
                    continue;
                }
                if (i == 0 or targets.contains(row.pc) or !graphReserveTail(graph, i - 1, ctx.party_ids)) return error.UnsupportedScript;
            },
            0x10 => {
                const ctx = motion orelse return error.UnsupportedScript;
                const x = args[0];
                const y = args[1];
                if (x < ctx.grid.width and y < ctx.grid.height and ctx.grid.cells[@as(usize, y) * ctx.grid.width + x] == 1) {
                    try appendGraphAlignment(allocator, &cmds, .{ .x = @as(i64, x) * 8, .y = @as(i64, y) * 8 });
                }
            },
            0x03 => {
                if (region.saradyTeaContinuation(data, graph.instructions[0].row.pc, row.pc)) |continuation| {
                    if (instruction.successors.len != 1 or instruction.successors[0] != continuation) return error.UnsupportedScript;
                    var jump = try command(allocator, "jump");
                    try put(allocator, &jump, "target", null);
                    try fixups.append(allocator, .{ .command_index = cmds.items.len, .source_pc = continuation });
                    try add(allocator, &cmds, .{ .object = jump });
                    continue;
                }
                const ctx = motion orelse return error.UnsupportedScript;
                if (ctx.scenery_scene == .teien_gate and (index == 3 or index == 16 or index == 17) and
                    std.mem.eql(u8, args, &.{ 0xFB, 9, 46, 95 }))
                {
                    const route = for (ctx.handoffs) |route| {
                        if (route.pc == row.pc) break route;
                    } else return error.UnsupportedScript;
                    var world = try command(allocator, "world_transition");
                    try put(allocator, &world, "destination", try str(allocator, route.target.destination));
                    try put(allocator, &world, "x", integer(@divExact(route.target.spawn.x, 8)));
                    try put(allocator, &world, "y", integer(@divExact(route.target.spawn.y, 8)));
                    try transitions.append(allocator, cmds.items.len);
                    try add(allocator, &cmds, .{ .object = world });
                    continue;
                }
                if (callback_scene == .hermitage_boat and std.mem.eql(u8, args, &.{ 0xFB, 10, 52, 85 })) {
                    const route = for (ctx.handoffs) |route| {
                        if (route.pc == row.pc) break route;
                    } else return error.UnsupportedScript;
                    var world = try command(allocator, "world_transition");
                    try put(allocator, &world, "destination", try str(allocator, route.target.destination));
                    try put(allocator, &world, "x", integer(@as(i64, args[2]) + 10));
                    try put(allocator, &world, "y", integer(@as(i64, args[3]) + 8));
                    try transitions.append(allocator, cmds.items.len);
                    try add(allocator, &cmds, .{ .object = world });
                    continue;
                }
                if (ctx.rikon and (index == 0 or index == 7) and std.mem.eql(u8, args, &.{ 0xFB, 10, 85, 15 })) {
                    const route = for (ctx.handoffs) |route| {
                        if (route.pc == row.pc) break route;
                    } else return error.UnsupportedScript;
                    var world = try command(allocator, "world_transition");
                    try put(allocator, &world, "destination", try str(allocator, route.target.destination));
                    try put(allocator, &world, "x", integer(@divExact(route.target.spawn.x, 8)));
                    try put(allocator, &world, "y", integer(@divExact(route.target.spawn.y, 8)));
                    try transitions.append(allocator, cmds.items.len);
                    try add(allocator, &cmds, .{ .object = world });
                    continue;
                }
                if ((boarding_choice or kaku_boarding) and args.len == 4 and std.mem.eql(u8, args[0..2], &.{ 0xFB, 9 })) {
                    var world = try command(allocator, "world_transition");
                    try put(allocator, &world, "destination", try str(allocator, world_maps.Region.j.roomId()));
                    try put(allocator, &world, "x", integer(args[2]));
                    try put(allocator, &world, "y", integer(args[3]));
                    try transitions.append(allocator, cmds.items.len);
                    try add(allocator, &cmds, .{ .object = world });
                    continue;
                }
                if (ending_battle and endingBattleHandoff(data, instruction)) {
                    var battle = try command(allocator, "battle");
                    try put(allocator, &battle, "battle", try str(allocator, "ending:main"));
                    try put(allocator, &battle, "defeat_ends_run", boolean(false));
                    try add(allocator, &cmds, .{ .object = battle });
                    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                    break;
                }
                if (ctx.hydra_return) |arrival| if (std.mem.eql(u8, args, &.{ 0xFC, 12, 0, 29, 18 })) {
                    var battle = try command(allocator, "battle");
                    try put(allocator, &battle, "battle", try str(allocator, "vzv_dir_194d8_1"));
                    try put(allocator, &battle, "defeat_ends_run", boolean(true));
                    try add(allocator, &cmds, .{ .object = battle });
                    try appendGraphAlignment(allocator, &cmds, arrival);
                    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                    break;
                };
                if (args[0] == 0xFD or (ctx.dock_upgrade and std.mem.eql(u8, args, &.{ 0xFC, 26, 5, 0xFF, 0xFF }) and graphCeremonyReturn(data, row.pc))) {
                    var branch = try command(allocator, "branch_castle_tier");
                    var tiers = array(allocator);
                    const first = cmds.items.len + 1;
                    for ([_]usize{ first, first + 2, first + 2 }) |target| try add(allocator, &tiers, integer(@intCast(target)));
                    try put(allocator, &branch, "targets", .{ .array = tiers });
                    try add(allocator, &cmds, .{ .object = branch });
                    var routes: usize = 0;
                    for (ctx.handoffs) |handoff| {
                        if (handoff.pc != row.pc) continue;
                        var transition = try command(allocator, "room_transition");
                        try put(allocator, &transition, "destination", try str(allocator, handoff.target.destination));
                        try put(allocator, &transition, "x", integer(handoff.target.spawn.x));
                        try put(allocator, &transition, "y", integer(handoff.target.spawn.y));
                        try put(allocator, &transition, "world_point", integer(handoff.point orelse return error.UnsupportedScript));
                        try add(allocator, &cmds, .{ .object = transition });
                        try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                        routes += 1;
                    }
                    if (routes != 2) return error.UnsupportedScript;
                    continue;
                }
                if (ctx.dock_upgrade and std.mem.eql(u8, args, &.{ 0xFB, 9, 100, 75 }) and row.pc >= 2 and
                    std.mem.eql(u8, data[row.pc - 2 .. row.pc], &.{ 0x42, 0x0C }))
                {
                    var world = try command(allocator, "world_transition");
                    try put(allocator, &world, "destination", try str(allocator, "world_j"));
                    try put(allocator, &world, "x", integer(args[2]));
                    try put(allocator, &world, "y", integer(args[3]));
                    try transitions.append(allocator, cmds.items.len);
                    try add(allocator, &cmds, .{ .object = world });
                    continue;
                }
                if (ctx.capital_departure and std.mem.eql(u8, args, &.{ 0xFB, 9, 108, 20 }) and row.pc >= 2 and
                    std.mem.eql(u8, data[row.pc - 2 .. row.pc], &.{ 0x42, 0x0C }))
                {
                    const from_choice = for (graph.instructions[0..i]) |prior| {
                        if (prior.row.op == 0x2F) break true;
                    } else false;
                    const route = for (ctx.handoffs) |route| {
                        if (route.pc == row.pc) break route;
                    } else return error.UnsupportedScript;
                    var world = try command(allocator, "world_transition");
                    try put(allocator, &world, "destination", try str(allocator, route.target.destination));
                    try put(allocator, &world, "x", integer(if (from_choice) args[2] else @divExact(route.target.spawn.x, 8)));
                    try put(allocator, &world, "y", integer(if (from_choice) args[3] else @divExact(route.target.spawn.y, 8)));
                    try transitions.append(allocator, cmds.items.len);
                    try add(allocator, &cmds, .{ .object = world });
                    continue;
                }
                if (ctx.gate_reset and !ctx.interaction and args[0] == 0xFE) {
                    var transition = try command(allocator, "world_transition");
                    try put(allocator, &transition, "retain_world_region", boolean(true));
                    try put(allocator, &transition, "x", integer(@as(i64, args[1]) + 10));
                    try put(allocator, &transition, "y", integer(@as(i64, args[2]) + 8));
                    try add(allocator, &cmds, .{ .object = transition });
                    continue;
                }
                if ((!ctx.interaction or toran_deck and args[0] == 0xFF) and (args[0] == 0xFF or args[0] == 0xFE) and
                    (std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) or
                        (gregminster_opening and (index == 43 or index == 44) and args[0] == 0xFF)))
                {
                    var transition = try command(allocator, "world_transition");
                    if (args[0] == 0xFF) {
                        try put(allocator, &transition, "return_to_entry", boolean(true));
                    } else {
                        try put(allocator, &transition, "retain_world_region", boolean(true));
                        try put(allocator, &transition, "x", integer(@as(i64, args[1]) + 10));
                        try put(allocator, &transition, "y", integer(@as(i64, args[2]) + 8));
                    }
                    try add(allocator, &cmds, .{ .object = transition });
                    continue;
                }
                for (ctx.handoffs) |handoff| {
                    if (handoff.pc != row.pc) continue;
                    var transition = try command(allocator, "room_transition");
                    try put(allocator, &transition, "destination", try str(allocator, handoff.target.destination));
                    try put(allocator, &transition, "x", integer(handoff.target.spawn.x));
                    try put(allocator, &transition, "y", integer(handoff.target.spawn.y));
                    if (handoff.point) |point_index| try put(allocator, &transition, "world_point", integer(point_index));
                    if (handoff.world_entry) |entry| try put(allocator, &transition, "world_entry", try str(allocator, entry));
                    const tier_exit = dragon_return or callback_scene == .qlon_release;
                    if (!tier_exit) try transitions.append(allocator, cmds.items.len);
                    try add(allocator, &cmds, .{ .object = transition });
                    if (tier_exit) try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                    break;
                } else {
                    const point_handoff = ctx.council and args.len == 5 and args[0] == 0xFC;
                    const destination = if (point_handoff) args[2] else if (args.len == 3 and args[0] < 0x80) args[0] else return error.UnsupportedScript;
                    const grid = (try destinationGrid(allocator, data, destination)) orelse return error.UnsupportedRoom;
                    defer grid.deinit(allocator);
                    const spawn = if (scripted) |arrival| blk: {
                        if (row.pc != arrival.warp_pc) return error.UnsupportedScript;
                        break :blk arrival.point;
                    } else grid.nearestWalkable(args[args.len - 2], args[args.len - 1]) orelse return error.UnsupportedRoom;
                    const inn_reset = ctx.manor_inn and manorInnReset(data, row.pc) and terminalSelfAlign(data, instruction, false);
                    if (destination == ctx.room_number and ((callback_scene == .fortress_recruit and std.mem.eql(u8, args, &.{ 2, 23, 23 })) or
                        (callback_scene == .lorimar_recruit and std.mem.eql(u8, args, &.{ 0, 35, 55 }))))
                    {
                        try appendGraphAlignment(allocator, &cmds, spawn);
                        try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                        continue;
                    }
                    if (destination == ctx.room_number and !(rockland_script and index == 22) and callback_scene != .siege_choice and callback_scene != .kirov_arrival and !constructorReload(data, classifier, graph, instruction) and
                        !(inn_reset and classifier != null) and
                        !(ctx.mansion_reunion and mansionReload(data, graph, instruction)))
                    {
                        if (!terminalSelfAlign(data, instruction, ctx.interaction) and !inn_reset and !harborCounterAlign(data, instruction) and
                            !councilSentinelAlignment(data, instruction) and
                            !(ctx.room_number == 6 and councilRoomSixReset(data, instruction))) return error.UnsupportedScript;
                        try appendGraphAlignment(allocator, &cmds, spawn);
                        try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                        continue;
                    }
                    var transition = try command(allocator, "room_transition");
                    try put(allocator, &transition, "destination", try str(allocator, try siblingRoomId(allocator, room, destination)));
                    try put(allocator, &transition, "x", integer(spawn.x));
                    try put(allocator, &transition, "y", integer(spawn.y));
                    if (point_handoff) try put(allocator, &transition, "world_point", integer(args[1]));
                    try transitions.append(allocator, cmds.items.len);
                    try add(allocator, &cmds, .{ .object = transition });
                }
            },
            0x0B, 0x17 => if (args[0] == 0x80) {
                speaker = 0;
            },
            0x12 => speaker = args[1],
            0x04, 0x1C => {
                const ref = graphTextRef(row);
                const tokens = try decodeTextTokens(allocator, data, try ref.resolve(data, record));
                if (tokens.len == 0) continue;
                var is_option = false;
                for (graph.instructions[i + 1 ..]) |next| {
                    if (targets.contains(next.row.pc)) break;
                    switch (next.row.op) {
                        0x04, 0x1C, 0x0B, 0x17, 0x12 => continue,
                        else => is_option = next.row.op == 5,
                    }
                    break;
                }
                if (is_option) {
                    if (pending_len == pending_rows.len) return error.InvalidText;
                    pending_rows[pending_len] = tokens;
                    pending_len += 1;
                    pending_speaker = speaker;
                } else {
                    const text_id = try internBodyText(allocator, dialogue.texts, room, try tokensValue(allocator, tokens));
                    try dialogue.emit(allocator, room, id, point, text_id, speaker, null, &cmds, &anchors);
                }
            },
            0x05 => {
                const policy: tokens_mod.MenuPolicy = if (inn) .inn else .ordinary;
                const count = policy.displayedCount(args[1]);
                if (count == 0 or count > 4 or pending_len == 0) return error.UnsupportedScript;
                if (count == 1) {
                    for (pending_rows[0..pending_len]) |tokens| {
                        const text_id = try internBodyText(allocator, dialogue.texts, room, try tokensValue(allocator, tokens));
                        try dialogue.emit(allocator, room, id, point, text_id, pending_speaker, null, &cmds, &anchors);
                    }
                } else {
                    const options = try mergeGraphMenu(allocator, pending_rows[0..pending_len], count, count < args[1]);
                    const text_id = try internBodyText(allocator, dialogue.texts, room, try tokensValue(allocator, options));
                    try dialogue.emit(allocator, room, id, point, text_id, if (pending_speaker != 0) pending_speaker else speaker, count, &cmds, &anchors);
                    // The original scene's choice is displayed, but this
                    // linear source span has no subsequent script switch.
                    if (callback_scene != .castle_battle and !(motion != null and motion.?.scenery_scene == .castle_relocation and index == 4) and
                        !(seika_school and row.pc == 0x21014)) last_choice = count;
                }
                pending_len = 0;
            },
            0x2F => {
                if ((dragon_return or callback_scene == .qlon_release) and i > 0 and graph.instructions[i - 1].callback == .castle_tier and
                    graph.instructions[i - 1].end == row.pc and instruction.successors.len == 4)
                {
                    if (pending_len != 0 or last_choice != null) return error.UnsupportedScript;
                    var branch = try command(allocator, "branch_castle_tier");
                    var slots = array(allocator);
                    for (instruction.successors[1..], 0..) |pc, slot| {
                        try add(allocator, &slots, integer(0));
                        try fixups.append(allocator, .{ .command_index = cmds.items.len, .source_pc = pc, .slot = slot });
                    }
                    try put(allocator, &branch, "targets", .{ .array = slots });
                    try add(allocator, &cmds, .{ .object = branch });
                    continue;
                }
                if (pending_grant) |grant| {
                    if (!std.mem.eql(u8, args, &.{ 0x82, 0xFC }) or instruction.successors.len != 2 or
                        pending_len != 0 or last_choice != null or instruction.successors[0] != instruction.end) return error.UnsupportedScript;
                    const failure = instruction.successors[0];
                    failed_grant = .{ .pc = failure, .message = grant.message orelse return error.UnsupportedScript };
                    try fixups.append(allocator, .{ .command_index = grant.command_index, .source_pc = failure, .key = "failure_target" });
                    var jump = try command(allocator, "jump");
                    try put(allocator, &jump, "target", null);
                    try fixups.append(allocator, .{ .command_index = cmds.items.len, .source_pc = instruction.successors[1] });
                    try add(allocator, &cmds, .{ .object = jump });
                    pending_grant = null;
                    continue;
                }
                if (i != 0 and graph.instructions[i - 1].end == row.pc) {
                    const query = graph.instructions[i - 1];
                    const operands = query.row.operands;
                    const kind: ?field_ast.CommandKind = switch (query.callback orelse .cursor_only) {
                        .party_member => .branch_party,
                        .party_full => if (operands[1] == 5) .branch_party_full else return error.UnsupportedScript,
                        .actor_side => .branch_actor_side,
                        .recruit_dead => .branch_recruit_dead,
                        .currency => if (motion != null and motion.?.currency_choice and graphCurrencySwitch(graph, i)) .branch_funds else return error.UnsupportedScript,
                        .story_mask => if (motion != null and motion.?.story_choice and graphStorySwitch(graph, i)) .branch_story_mask else return error.UnsupportedScript,
                        .party_count => if (callback_scene == .warriors_hix or (motion != null and motion.?.count_join != null and motion.?.count_join.?.callback == query.row.pc)) switch (operands[1]) {
                            2 => .branch_party_size,
                            5 => .branch_party_full,
                            else => return error.UnsupportedScript,
                        } else return error.UnsupportedScript,
                        else => null,
                    };
                    if (kind) |op| {
                        const arms: usize = if (op == .branch_party_size) 4 else 2;
                        if (pending_len != 0 or last_choice != null or args[0] != arms or instruction.successors.len != arms or instruction.successors[0] != instruction.end) return error.UnsupportedScript;
                        var branch = try command(allocator, @tagName(op));
                        switch (op) {
                            .branch_funds => try put(allocator, &branch, "amount", integer(@as(u32, operands[1]) * 100)),
                            .branch_story_mask => {
                                try put(allocator, &branch, "flag", try storyFlag(allocator, operands[1], operands[2]));
                            },
                            .branch_party, .branch_recruit_dead => try put(allocator, &branch, "index", integer(operands[1])),
                            .branch_actor_side => try put(allocator, &branch, "side", try str(allocator, switch (operands[2]) {
                                2 => "left",
                                3 => "right",
                                else => return error.UnsupportedScript,
                            })),
                            else => {},
                        }
                        var slots = array(allocator);
                        for (0..arms) |slot| {
                            const destination = instruction.successors[if (arms == 2) 1 - slot else slot];
                            try add(allocator, &slots, integer(0));
                            try fixups.append(allocator, .{ .command_index = cmds.items.len, .source_pc = destination, .slot = slot });
                        }
                        try put(allocator, &branch, "targets", .{ .array = slots });
                        try add(allocator, &cmds, .{ .object = branch });
                        continue;
                    }
                }
                const count = last_choice orelse return error.UnsupportedScript;
                const inn_arms = if (keyaki_night and std.mem.eql(u8, args, &.{ 0x82, 0xFC })) @as(usize, 2) else 3;
                if ((!inn and instruction.successors.len != count) or (inn and (count != 2 or instruction.successors.len != inn_arms))) return error.UnsupportedScript;
                last_choice = null;
                var branch = try command(allocator, "branch_choice");
                const at = cmds.items.len;
                if (count == 2) {
                    try put(allocator, &branch, "target", null);
                    try fixups.append(allocator, .{ .command_index = at, .source_pc = instruction.successors[1] });
                } else {
                    var slots = array(allocator);
                    for (instruction.successors[1..count], 0..) |pc, slot| {
                        try add(allocator, &slots, integer(0));
                        try fixups.append(allocator, .{ .command_index = at, .source_pc = pc, .slot = slot });
                    }
                    try put(allocator, &branch, "targets", .{ .array = slots });
                }
                try add(allocator, &cmds, .{ .object = branch });
                if (instruction.end != instruction.successors[0]) {
                    var jump = try command(allocator, "jump");
                    try put(allocator, &jump, "target", null);
                    try fixups.append(allocator, .{ .command_index = cmds.items.len, .source_pc = instruction.successors[0] });
                    try add(allocator, &cmds, .{ .object = jump });
                }
            },
            0x14, 0x23, 0x2D, 0x2E => {
                var jump = try command(allocator, "jump");
                try put(allocator, &jump, "target", null);
                try fixups.append(allocator, .{ .command_index = cmds.items.len, .source_pc = instruction.successors[0] });
                try add(allocator, &cmds, .{ .object = jump });
            },
            0x09, 0x29 => {
                if (args[1] == 0) return error.UnsupportedScript;
                if (motion != null and motion.?.crystal_gift == .grant_flag and row.op == 9 and
                    std.mem.eql(u8, args, &.{ 0x2F, 0x20 })) continue;
                var story = try command(allocator, if (row.op == 9) "story_or" else "story_andnot");
                try put(allocator, &story, "flag", try storyFlag(allocator, args[0], args[1]));
                try add(allocator, &cmds, .{ .object = story });
            },
            0x49 => {
                const ctx = motion orelse return error.UnsupportedScript;
                const crystal = ctx.crystal_gift != null and args.len == 1 and (args[0] == 0x95 or args[0] == 0x96);
                if (args.len == 2 and args[0] == 0xFD and ((kalekka_scroll and args[1] == 0xAD) or
                    (ctx.placed_fade_recruit and args[1] == 0x9B) or
                    (kalekka_seeds and args[1] >= 0xA1 and args[1] <= 0xA3) or
                    (harbor_trade and args[1] == scene_raw[4]) or
                    (args[1] == 0xAB and std.mem.startsWith(u8, scene_raw, &.{ 0x0B, 4, 0x12, 0, 86 }))))
                {
                    try appendInventoryEdit(allocator, &cmds, bindings, args[1], "take");
                } else if (args.len == 1 and pending_grant == null and (crystal or ((args[0] == 0x6C or
                    (args[0] == 0x6D and fortressChest(scene_raw)) or (harbor_trade and args[0] + @as(u16, 1) == scene_raw[4])) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x49, 0xFE, 2, 0x0C, 0x46, 0x0A, 5, 0x2F, 0x82, 0xFC, 0x43, 8, 0, 0xFD, 0xFC, 0xFD }))))
                {
                    var grant = try command(allocator, "chest_grant");
                    try put(allocator, &grant, "item_name", try str(allocator, bindings.get(args[0]) orelse return error.UnsupportedScript));
                    try put(allocator, &grant, "failure_target", null);
                    if (crystal and ctx.crystal_gift == .grant_flag) try put(allocator, &grant, "flag", try storyFlag(allocator, 0x2F, 0x20));
                    pending_grant = .{ .item = args[0], .command_index = cmds.items.len };
                    try add(allocator, &cmds, .{ .object = grant });
                } else if (args.len == 1 and (args[0] == 0xFE or (args[0] == 0xFF and ctx.crystal_gift == .separate_flag)) and pending_grant != null) {
                    const grant = &pending_grant.?;
                    const message = try internBodyText(allocator, dialogue.texts, room, try acquisitionTokens(allocator, ctx.main_body, grant.item));
                    grant.message = message;
                    try appendBoxDialogue(allocator, &cmds, &anchors, id, message, null, null);
                } else return error.UnsupportedScript;
            },
            0x0A => try appendReplyTiming(allocator, &cmds, .{ .ticks = args[0] }),
            0x47 => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (seika_school) {
                    if (index != 11 or !std.mem.eql(u8, args, &.{0}) or
                        try singleBattleDirectory(data, ctx.section, 0) != 0x3A2F8) return error.UnsupportedScript;
                    var battle = try command(allocator, "battle");
                    try put(allocator, &battle, "battle", try str(allocator, "vb1_school"));
                    try put(allocator, &battle, "defeat_ends_run", boolean(true));
                    try add(allocator, &cmds, .{ .object = battle });
                    continue;
                }
                if (kobold_village and index == 10 and row.pc == 0x35705 and std.mem.eql(u8, args, &.{ 0xFF, 0 })) {
                    var battle = try command(allocator, "battle");
                    try put(allocator, &battle, "battle", try str(allocator, "war:pannu_yakuta"));
                    try put(allocator, &battle, "defeat_ends_run", boolean(true));
                    try add(allocator, &cmds, .{ .object = battle });
                    continue;
                }
                if (ctx.scenery_scene == .prison_doors) {
                    const encounter = prisonBattle(index) orelse return error.UnsupportedScript;
                    if (ctx.interaction or !std.mem.eql(u8, args, &.{encounter.selector}) or
                        !std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) or
                        try singleBattleDirectory(data, ctx.section, encounter.selector) != encounter.directory) return error.UnsupportedScript;
                    var battle = try command(allocator, "battle");
                    try put(allocator, &battle, "battle", try str(allocator, try std.fmt.allocPrint(allocator, "vd5_dir_{x}_1", .{encounter.directory})));
                    try put(allocator, &battle, "defeat_ends_run", boolean(true));
                    try add(allocator, &cmds, .{ .object = battle });
                    continue;
                }
                if (ctx.scenery_scene == .rockland_mansion) {
                    const selector: u8 = switch (index) {
                        18, 19 => 0,
                        21 => 1,
                        else => return error.UnsupportedScript,
                    };
                    const directory: usize = if (selector == 0) 0x405B0 else 0x405E8;
                    if (ctx.interaction or !std.mem.eql(u8, args, &.{selector}) or
                        !std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) or
                        try singleBattleDirectory(data, ctx.section, selector) != directory) return error.UnsupportedScript;
                    var battle = try command(allocator, "battle");
                    try put(allocator, &battle, "battle", try str(allocator, if (selector == 0) "va2_rescue_pair" else "va2_rescue_squad"));
                    try put(allocator, &battle, "defeat_ends_run", boolean(true));
                    try add(allocator, &cmds, .{ .object = battle });
                    // Each squad's constructor requires its battle flag to be clear.
                    // Retire those residents after a victory, before field movement resumes.
                    if (i == 0) return error.UnsupportedScript;
                    const write_index = if (graph.instructions[i - 1].row.op == 0x0A and i >= 2) i - 2 else i - 1;
                    const write = graph.instructions[write_index].row;
                    if (write.op != 9 or write.operands.len != 2 or write.operands[0] != 46 or write.operands[1] == 0)
                        return error.UnsupportedScript;
                    const present = [_]u8{ 8, write.operands[0], write.operands[1], 6 };
                    for (ctx.entities, 0..) |resident, entity_index| {
                        if (!resident.constructsActor() or !std.mem.startsWith(u8, sourceTail(data, resident.stream_offsets[0]), &present)) continue;
                        const actor = try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ room, entity_index, resident.id });
                        var release = try command(allocator, "release_actor");
                        try put(allocator, &release, "actor", try str(allocator, actor));
                        try add(allocator, &cmds, .{ .object = release });
                    }
                    continue;
                }
                if (rockland_script and index >= 35) {
                    if (ctx.interaction or !std.mem.eql(u8, args, &.{0}) or
                        try singleBattleDirectory(data, ctx.section, 0) != 0x40604) return error.UnsupportedScript;
                    var battle = try command(allocator, "battle");
                    try put(allocator, &battle, "battle", try str(allocator, "va2_s0_e11"));
                    try put(allocator, &battle, "defeat_ends_run", boolean(true));
                    try add(allocator, &cmds, .{ .object = battle });
                    continue;
                }
                if (ctx.seifu_sequence) |phase| {
                    const seam = seifuBattle(phase) orelse return error.UnsupportedScript;
                    if (!std.mem.eql(u8, args, &.{seam.selector}) or ctx.interaction or
                        !std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) or
                        try singleBattleDirectory(data, ctx.section, seam.selector) != seam.directory) return error.UnsupportedScript;
                    var battle = try command(allocator, "battle");
                    try put(allocator, &battle, "battle", try str(allocator, seam.id));
                    try put(allocator, &battle, "defeat_ends_run", boolean(true));
                    try add(allocator, &cmds, .{ .object = battle });
                    if (phase == .ant_second) {
                        // The existing package restores the cast order after
                        // the solo Ted encounter, not as part of field opcode 47.
                        for ([_][]const u8{ "hero", "ted", "gremio", "pahn", "cleo", "ted" }, 0..) |member, j| {
                            try appendPartyChange(allocator, &cmds, if (j == 1) "party_leave" else "party_join", member);
                        }
                    }
                    const landing = ctx.grid.nearestWalkable(seam.x, seam.y) orelse return error.UnsupportedRoom;
                    if (landing.x != @as(i64, seam.x) * 8 or landing.y != @as(i64, seam.y) * 8) return error.UnsupportedRoom;
                    try appendGraphAlignment(allocator, &cmds, landing);
                    continue;
                }
                if (callback_scene == .scouting_battle and std.mem.eql(u8, args, &.{ 0xFF, 2 })) {
                    var battle = try command(allocator, "battle");
                    try put(allocator, &battle, "battle", try str(allocator, "war:scarleticia_pollen"));
                    try put(allocator, &battle, "defeat_ends_run", boolean(true));
                    try add(allocator, &cmds, .{ .object = battle });
                    continue;
                }
                if (ctx.battle_directory) |directory| {
                    const challenge = ctx.guarded_choice == .challenge and index == 3;
                    const selector: u8 = if (callback_scene == .kouan_rescue) 1 else 0;
                    if (!std.mem.eql(u8, args, &.{selector}) or
                        (!challenge and (ctx.interaction or !std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})))) return error.UnsupportedScript;
                    const stem = room[0 .. std.mem.lastIndexOf(u8, room, "_room_") orelse return error.UnsupportedScript];
                    var battle = try command(allocator, "battle");
                    const golem = ctx.staged_chest == .golem and index == 3;
                    if (golem and directory != 0x67554) return error.UnsupportedScript;
                    try put(allocator, &battle, "battle", try str(allocator, if (golem) "va4_golem" else try std.fmt.allocPrint(allocator, "{s}_dir_{x}_1", .{ stem, directory })));
                    if (callback_scene == .kirov_battle) {
                        try put(allocator, &battle, "defeat_target", integer(@intCast(cmds.items.len + 1)));
                        try add(allocator, &cmds, .{ .object = battle });
                        var restore = try command(allocator, "party_restore");
                        try put(allocator, &restore, "hp_only", boolean(true));
                        try add(allocator, &cmds, .{ .object = restore });
                        continue;
                    }
                    try put(allocator, &battle, "defeat_ends_run", boolean(true));
                    try add(allocator, &cmds, .{ .object = battle });
                    if (golem) {
                        const landing = ctx.grid.nearestWalkable(20, 20) orelse return error.UnsupportedRoom;
                        if (landing.x != 160 or landing.y != 160) return error.UnsupportedRoom;
                        try appendGraphAlignment(allocator, &cmds, landing);
                    }
                    continue;
                }
                if ((ctx.later_castle or callback_scene == .palace_war or founding_council) and args.len == 2 and args[0] == 0xFF) {
                    const name: []const u8 = switch (args[1]) {
                        1 => "war:garan",
                        3 => "war:scarleticia_antidote",
                        4 => "war:teo_before_fire_spear",
                        5 => "war:teo_fire_spear",
                        7 => "war:shasarazade",
                        8 => if (callback_scene == .palace_war) "war:gregminster" else return error.UnsupportedScript,
                        else => return error.UnsupportedScript,
                    };
                    var battle = try command(allocator, "battle");
                    try put(allocator, &battle, "battle", try str(allocator, name));
                    try put(allocator, &battle, "defeat_ends_run", boolean(true));
                    try add(allocator, &cmds, .{ .object = battle });
                    if (args[1] >= 4) {
                        const route = for (ctx.handoffs) |route| {
                            if (route.pc == row.pc) break route;
                        } else return error.UnsupportedScript;
                        var transition = try command(allocator, "room_transition");
                        try put(allocator, &transition, "destination", try str(allocator, route.target.destination));
                        try put(allocator, &transition, "x", integer(route.target.spawn.x));
                        try put(allocator, &transition, "y", integer(route.target.spawn.y));
                        try put(allocator, &transition, "world_entry", try str(allocator, route.world_entry orelse return error.UnsupportedScript));
                        try transitions.append(allocator, cmds.items.len);
                        try add(allocator, &cmds, .{ .object = transition });
                    }
                    continue;
                }
                if (ctx.checkpoint_departure and std.mem.eql(u8, args, &.{ 0xFF, 6 })) {
                    for (ctx.handoffs) |route| {
                        if (route.pc != row.pc) continue;
                        var battle = try command(allocator, "battle");
                        try put(allocator, &battle, "battle", try str(allocator, "war:northern_checkpoint"));
                        try put(allocator, &battle, "defeat_ends_run", boolean(true));
                        try add(allocator, &cmds, .{ .object = battle });
                        var transition = try command(allocator, "room_transition");
                        try put(allocator, &transition, "destination", try str(allocator, route.target.destination));
                        try put(allocator, &transition, "x", integer(route.target.spawn.x));
                        try put(allocator, &transition, "y", integer(route.target.spawn.y));
                        try put(allocator, &transition, "world_entry", try str(allocator, route.world_entry orelse return error.UnsupportedScript));
                        try transitions.append(allocator, cmds.items.len);
                        try add(allocator, &cmds, .{ .object = transition });
                        break;
                    } else return error.UnsupportedScript;
                    continue;
                }
                if ((!ctx.manor_recruit and !ctx.hideout_raid) or ctx.interaction or args.len != 1 or
                    !std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})) return error.UnsupportedScript;
                const directory = (try singleBattleDirectory(data, ctx.section, args[0])) orelse return error.UnsupportedScript;
                const stem = room[0 .. std.mem.lastIndexOf(u8, room, "_room_") orelse return error.UnsupportedScript];
                const encounter = if (ctx.hideout_raid) blk: {
                    // This formation has an established package ID rather
                    // than the generic one derived from its directory.
                    if (directory != 0x51EF8 or !std.mem.eql(u8, stem, "va3")) return error.UnsupportedScript;
                    break :blk "va3_raid";
                } else try std.fmt.allocPrint(allocator, "{s}_dir_{x}_1", .{ stem, directory });
                var battle = try command(allocator, "battle");
                try put(allocator, &battle, "battle", try str(allocator, encounter));
                try put(allocator, &battle, "defeat_ends_run", boolean(true));
                try add(allocator, &cmds, .{ .object = battle });
            },
            0x0E => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (!ctx.gate_reset or ctx.interaction or row.pc < 6 or
                    !std.mem.eql(u8, data[row.pc - 6 .. row.pc - 5], &.{9}) or
                    !std.mem.eql(u8, data[row.pc - 3 .. row.pc], &.{ 0x11, 0x80, 0 }) or
                    !std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0A, 5, 3 }) or targets.contains(row.pc)) return error.UnsupportedScript;
            },
            0x24, 0x25 => try appendFade(allocator, &cmds, row.op == 0x24),
            0x45 => {
                if (callback_scene == .fortress_leave and std.mem.eql(u8, args, &.{ 0xFF, 29 })) {
                    var toggle = try command(allocator, "recruit_toggle");
                    try put(allocator, &toggle, "index", integer(29));
                    try put(allocator, &toggle, "mask", integer(1));
                    try add(allocator, &cmds, .{ .object = toggle });
                    continue;
                }
                if (motion != null and motion.?.later_castle and args.len == 2 and args[0] == 0xFF and (args[1] == 20 or args[1] == 67)) {
                    var toggle = try command(allocator, "recruit_toggle");
                    try put(allocator, &toggle, "index", integer(args[1]));
                    try put(allocator, &toggle, "mask", integer(1));
                    try add(allocator, &cmds, .{ .object = toggle });
                    continue;
                }
                if (motion != null and motion.?.later_castle and args.len == 2 and args[0] == 0xFF and
                    (args[1] == 15 or args[1] == 20 or args[1] == 23 or args[1] == 67)) continue;
                if (motion != null and (motion.?.capital_departure or motion.?.checkpoint_departure) and args.len == 2 and
                    args[0] == 0xFF and (args[1] == 7 or args[1] == 17 or args[1] == 21 or args[1] == 27 or args[1] == 30)) continue;
                if (reunion_prize != null and std.mem.eql(u8, args, &.{ 0xFF, 6 })) continue;
                if (motion != null and motion.?.dock_upgrade and !motion.?.interaction and args.len == 2 and
                    args[0] == 0xFF and (args[1] == 1 or args[1] == 20 or args[1] == 17)) continue;
                if (args.len != 1 or args[0] >= 108) return error.UnsupportedScript;
                var toggle = try command(allocator, "recruit_toggle");
                try put(allocator, &toggle, "index", integer(args[0]));
                try add(allocator, &cmds, .{ .object = toggle });
            },
            0x46 => try appendReplyTiming(allocator, &cmds, .{ .wait = true }),
            // The shared HQ greeting request is validated against MAIN by
            // admission. The canonical packet does not emit its sound.
            0x41 => if (args[0] != 0x57 and !(motion != null and (args[0] == 0x96 or args[0] == 0x78))) {
                const ctx = motion orelse return error.UnsupportedScript;
                if (i == 0 and args[0] == 0x20 and std.mem.eql(u8, room, "vb5b1_room_1") and castleGateResetRequest(scene_raw, ctx.main_body)) continue;
                if (ctx.crystal_gift == .separate_flag and args[0] == 0x74) continue;
                if (ctx.flagged_scene == .chest_with_battle and args[0] == 6 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x47, 0, 0xFD })) continue;
                if (ctx.later_castle and switch (args[0]) {
                    6, 7, 8, 0x19, 0x20, 0x21, 0x28, 0x48, 0x4D, 0x50, 0xAF, 0xFA => true,
                    else => false,
                }) continue;
                if (ctx.capital_departure and (args[0] == 7 or args[0] == 0x18 or args[0] == 0x19 or args[0] == 0x56 or args[0] == 0x8B)) continue;
                if (tier_departure and (args[0] == 0x19 or args[0] == 0xA5 or args[0] == 3 or args[0] == 8)) continue;
                if (ctx.audience and ((ctx.interaction and args[0] == 0x40 and std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})) or
                    (!ctx.interaction and args[0] == 0x35 and std.mem.startsWith(u8, data[instruction.end..], &.{3})))) continue;
                if (ctx.town_performance and !targets.contains(row.pc) and
                    (args[0] == 7 or args[0] == 0x50 or args[0] == 0x36 or args[0] == 0x25 or (i == 0 and args[0] == 6))) continue;
                if (ctx.party_reunion and !ctx.interaction and args[0] == 0x25 and i == 1 and
                    graph.instructions[0].row.op == 0x24 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0A, 30, 3 })) continue;
                if (ctx.dock_upgrade and !ctx.interaction and i == 0 and args[0] == 0x60 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 0xE7, 0x80, 0x32 })) continue;
                if (ctx.dock_upgrade and !ctx.interaction and i == 0 and args[0] == 0x19 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0A, 0x19, 0x32 })) continue;
                if (ctx.manor_recruit and !targets.contains(row.pc) and
                    (args[0] == 0x53 or args[0] == 0x4F or args[0] == 0x89 or args[0] == 0x85 or args[0] == 0x33 or args[0] == 7)) continue;
                if (ctx.mansion_reunion and !ctx.interaction and !targets.contains(row.pc) and
                    (args[0] == 0x4A or args[0] == 6 or args[0] == 0x65)) continue;
                if (ctx.night_inn and !targets.contains(row.pc) and (args[0] == 0x4D or args[0] == 0x64 or args[0] == 0x65)) continue;
                if (ctx.manor_inn and (args[0] == 0x52 or args[0] == 6 or args[0] == 0x59 or args[0] == 0x53 or args[0] == 0x64)) continue;
                if (ctx.hideout_raid and (args[0] == 6 or args[0] == 7 or args[0] == 0x4B or args[0] == 0x50 or args[0] == 0x61 or args[0] == 0x9C)) continue;
                if (ctx.hydra_return != null and !ctx.interaction and switch (args[0]) {
                    3, 6, 0x4C, 0x5A, 0x67, 0x8B, 0x8C, 0x91, 0xDD...0xE4, 0xE6, 0xE8 => true,
                    else => false,
                }) continue;
                if (ctx.palace_library and !ctx.interaction) {
                    const next = sourceTail(data, instruction.end);
                    if (args[0] == 0xAE and next.len >= 5 and next[0] == 0x0A and
                        (next[1] == 4 or next[1] == 10) and std.mem.startsWith(u8, next[2..], &.{ 0x41, 0x10, 3 })) continue;
                    if (args[0] == 0xAE and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x41, 0x10, 3 })) continue;
                    if (args[0] == 0x10 and std.mem.startsWith(u8, data[instruction.end..], &.{3})) continue;
                }
                if (ctx.town_recruit_scene and !ctx.interaction and args[0] == 0x65 and
                    i != 0 and graph.instructions[i - 1].row.op == 0x11 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0A, 0x19, 0x25 })) continue;
                if (scripted) |arrival| {
                    if (args[0] == 0x64 and (row.pc + 2 == arrival.warp_pc or row.pc + 7 == arrival.warp_pc)) continue;
                    if (args[0] == 0x73 and arrival.cast != null and row.pc > arrival.cast.?.place_pc and row.pc < arrival.cast.?.release_pc and
                        std.mem.startsWith(u8, data[instruction.end..], &.{ 7, 0, 1, 0xFE, 7, 0, 2, 0xFE })) continue;
                }
                if (ctx.slot_join != null and (args[0] == 7 or args[0] == 0x52 or args[0] == 0x33)) continue;
                if (ctx.story_choice and args[0] == 0xEF and row.pc >= 6 and
                    std.mem.eql(u8, data[row.pc - 6 .. row.pc], &.{ 0, 0, 3, 20, 20, 2 })) continue;
                if (ctx.relocation) |relocation| {
                    if (ctx.story_choice and args[0] == 0xF3 and graphRelocationBody(data, instruction.end + 1, relocation)) continue;
                }
                const council_request = ctx.council and ((args[0] == 0x4D and row.pc >= 5 and isCouncilDismissal(data, row.pc - 5)) or
                    (args[0] == 0x50 and row.pc >= 3 and std.mem.eql(u8, data[row.pc - 3 .. row.pc], &.{ 0x11, 0x80, 2 })));
                const ceremony_request = ceremony and ((args[0] == 8 and graphCeremonyReturn(data, instruction.end)) or
                    (args[0] == 0x19 and i == 0 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0A, 0x19, 0x0B })) or
                    (ctx.counter and args[0] == 2 and graphCounterReturn(data, instruction.end + 2)));
                if (!council_request and !ceremony_request) {
                    const departure = ctx.departure orelse return error.UnsupportedScript;
                    if (args[0] != 0xAF or row.pc != departure.request_pc) return error.UnsupportedScript;
                }
            },
            0x20 => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (gregminster_opening and index == 39 and std.mem.eql(u8, args, &.{0x6C})) {
                    try appendPartyChange(allocator, &cmds, "party_leave", "ted");
                    continue;
                }
                if (ctx.rikon and index == 2 and args.len == 1 and (args[0] == 20 or args[0] == 67)) {
                    try appendPartyChange(allocator, &cmds, "party_leave", ctx.party_ids[args[0]] orelse return error.UnsupportedScript);
                    continue;
                }
                if (teo_duel and std.mem.eql(u8, args, &.{ 0xFE, 6 })) {
                    var leave = try command(allocator, "party_leave");
                    try put(allocator, &leave, "character", try str(allocator, ctx.party_ids[6] orelse return error.UnsupportedScript));
                    try put(allocator, &leave, "value", integer(1));
                    try add(allocator, &cmds, .{ .object = leave });
                    continue;
                }
                if (ctx.keyaki and index == 5 and std.mem.eql(u8, args, &.{109})) {
                    try appendPartyChange(allocator, &cmds, "party_leave", "odessa");
                    continue;
                }
                if (ctx.staged_chest == .neclord and index == 2 and std.mem.eql(u8, args, &.{35})) {
                    try appendPartyChange(allocator, &cmds, "party_leave", ctx.party_ids[35] orelse return error.UnsupportedScript);
                    continue;
                }
                if (callback_scene == .krin_departure and std.mem.eql(u8, args, &.{15})) {
                    const member = ctx.party_ids[15] orelse return error.UnsupportedScript;
                    if (!std.mem.eql(u8, member, "krin")) return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, "party_leave", member);
                    continue;
                }
                if (callback_scene == .bandit_intro and std.mem.eql(u8, args, &.{35})) {
                    try appendPartyChange(allocator, &cmds, "party_leave", ctx.party_ids[35] orelse return error.UnsupportedScript);
                    continue;
                }
                if ((callback_scene == .castle_founding or callback_scene == .gregminster_muster) and std.mem.eql(u8, args, &.{0xFF})) {
                    try add(allocator, &cmds, .{ .object = try command(allocator, "party_dismiss") });
                    continue;
                }
                if (ctx.seifu_sequence == .ant_second and args.len == 2 and args[0] == 0xFC) {
                    if (args[1] >= ctx.party_ids.len) return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, "party_leave", ctx.party_ids[args[1]] orelse return error.UnsupportedScript);
                    continue;
                }
                if (callback_scene == .manor_rune and std.mem.eql(u8, args, &.{6})) {
                    try appendPartyChange(allocator, &cmds, "party_leave", ctx.party_ids[6] orelse return error.UnsupportedScript);
                    continue;
                }
                if (callback_scene == .warriors_tengaar and std.mem.eql(u8, args, &.{35})) {
                    try appendPartyChange(allocator, &cmds, "party_leave", ctx.party_ids[35] orelse return error.UnsupportedScript);
                    continue;
                }
                if (callback_scene == .fortress_leave and std.mem.eql(u8, args, &.{29})) {
                    var leave = try command(allocator, "party_leave");
                    try put(allocator, &leave, "character", try str(allocator, ctx.party_ids[29] orelse return error.UnsupportedScript));
                    try put(allocator, &leave, "value", integer(1));
                    try add(allocator, &cmds, .{ .object = leave });
                    continue;
                }
                if (callback_scene == .seek_farewell and std.mem.eql(u8, args, &.{7})) {
                    const member = ctx.party_ids[7] orelse return error.UnsupportedScript;
                    if (!std.mem.eql(u8, member, "liukan")) return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, "party_leave", member);
                    continue;
                }
                if (ruined_council and std.mem.eql(u8, args, &.{17})) {
                    try appendPartyChange(allocator, &cmds, "party_leave", "flik");
                    continue;
                }
                if (ctx.later_castle) {
                    if (args.len == 1 and args[0] == 0xFF) {
                        const tail = data[instruction.end..];
                        if (std.mem.startsWith(u8, tail, &.{ 0x1F, 0xFF, 35, 0x4A, 0, 35, 0x1F, 0xFF, 17, 0x4A, 0, 17 }) or
                            kasumi_briefing)
                            try add(allocator, &cmds, .{ .object = try command(allocator, "party_dismiss") });
                        continue;
                    }
                    if (args.len == 1 and args[0] < ctx.party_ids.len) {
                        if (ctx.party_ids[args[0]]) |member| try appendPartyChange(allocator, &cmds, "party_leave", member);
                        continue;
                    }
                }
                if (ctx.capital_departure and std.mem.eql(u8, args, &.{0xFF}) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x30, 7, 9, 3, 10 })) continue;
                if (ctx.castle_muster and std.mem.eql(u8, args, &.{0xFD}) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x1F, 0, 0x1F, 1, 0x4A })) continue;
                if (ctx.mansion_reunion and !ctx.interaction and std.mem.eql(u8, args, &.{ 0xFC, 108 })) {
                    try appendPartyChange(allocator, &cmds, "party_leave", "ted");
                    continue;
                }
                if (ctx.manor_recruit and !ctx.interaction and args.len == 1 and args[0] < ctx.party_ids.len and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x25, 9 }))
                {
                    try appendPartyChange(allocator, &cmds, "party_leave", ctx.party_ids[args[0]] orelse return error.UnsupportedScript);
                    continue;
                }
                if (ctx.dock_upgrade and !ctx.interaction and std.mem.eql(u8, args, &.{0xFF}) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 3, 0xFC })) continue;
                if (ctx.party_reunion and ctx.interaction and args.len == 1) {
                    const member: []const u8 = switch (args[0]) {
                        1 => "cleo",
                        2 => "gremio",
                        6 => "pahn",
                        108 => "ted",
                        else => return error.UnsupportedScript,
                    };
                    try appendPartyChange(allocator, &cmds, "party_leave", member);
                } else if (!ctx.council or !isCouncilDismissal(data, row.pc)) return error.UnsupportedScript;
            },
            0x4F => {
                if (reunion_prize == null or !std.mem.eql(u8, args, &.{ 0, 23, 14 })) return error.UnsupportedScript;
            },
            0x2A => {
                if (motion != null and motion.?.hydra_return != null and !motion.?.interaction) continue;
                if (!(motion != null and motion.?.party_reunion and !motion.?.interaction and
                    std.mem.startsWith(u8, data[instruction.end..], &.{3}))) return error.UnsupportedScript;
            },
            0x08, 0x2B, 0x48 => {
                if (motion != null and motion.?.later_castle and row.op == 0x08 and args.len == 2 and args[0] <= 3 and args[1] == 5) continue;
                if (!(motion != null and motion.?.hydra_return != null and !motion.?.interaction and !targets.contains(row.pc) and
                    ((row.op == 8 and args.len == 2 and (args[0] == 0 or args[0] == 2) and (args[1] == 6 or args[1] == 12)) or
                        (row.op == 0x2B and args.len == 0) or
                        (row.op == 0x48 and args.len == 1 and (args[0] == 2 or args[0] == 4 or args[0] == 16))))) return error.UnsupportedScript;
            },
            0x3C => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (args.len == 1 and (callback_scene == .manor_ted_join and args[0] == 108 or
                    callback_scene == .manor_party_join and (args[0] == 6 or args[0] == 1)))
                {
                    const member = if (args[0] == 108) "ted" else ctx.party_ids[args[0]] orelse return error.UnsupportedScript;
                    try appendPartyChange(allocator, &cmds, "party_join", member);
                    continue;
                }
                if (!ctx.mansion_reunion or args.len != 1 or targets.contains(row.pc)) return error.UnsupportedScript;
                const member: []const u8 = switch (args[0]) {
                    108 => "ted",
                    2 => "gremio",
                    else => return error.UnsupportedScript,
                };
                try appendPartyChange(allocator, &cmds, "party_join", member);
            },
            0x26, 0x2C, 0x4D => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (ctx.flagged_scene == .moravia_chest and row.op == 0x4D and
                    (std.mem.eql(u8, args, &.{ 2, 0 }) or (args.len == 3 and args[0] == 3 and args[1] == 0 and args[2] <= 2))) continue;
                if (ctx.capital_departure and row.op == 0x4D and
                    ((args.len == 2 and args[0] <= 2 and (args[1] == 4 or args[1] == 7)) or
                        (args.len == 3 and args[0] == 3 and args[1] == 7 and args[2] <= 11))) continue;
                if (ctx.hideout_raid and !targets.contains(row.pc)) {
                    if (row.op == 0x26 and std.mem.eql(u8, args, &.{ 0, 0 })) continue;
                    if (row.op == 0x4D and ((args.len == 2 and args[0] == 2 and (args[1] == 14 or args[1] == 15)) or
                        (args.len == 3 and args[0] == 3 and (args[1] == 14 or args[1] == 15) and args[2] <= 7))) continue;
                }
                if (ctx.night_inn and row.op == 0x26 and args.len == 2 and args[0] == 8 and
                    (args[1] == 5 or args[1] == 7 or args[1] == 9)) continue;
                if (ctx.manor_inn and row.op == 0x26 and std.mem.eql(u8, args, &.{ 0, 1 })) continue;
                if (ctx.hydra_return != null and !ctx.interaction and !targets.contains(row.pc)) {
                    if (row.op == 0x26 and std.mem.eql(u8, args, &.{ 0, 18 })) continue;
                    if (row.op == 0x4D and ((args.len == 2 and args[0] <= 2 and args[1] >= 6 and args[1] <= 9) or
                        (args.len == 3 and args[0] == 3 and args[1] >= 7 and args[1] <= 14 and args[2] < 16))) continue;
                }
                if (!ctx.mansion_reunion or ctx.interaction or targets.contains(row.pc)) return error.UnsupportedScript;
                if (row.op == 0x26 and !(std.mem.eql(u8, args, &.{ 4, 0 }) or std.mem.eql(u8, args, &.{ 0, 18 }))) return error.UnsupportedScript;
                if (row.op == 0x4D and (args.len != 3 or args[0] != 3 or args[1] < 5 or args[1] > 10)) return error.UnsupportedScript;
            },
            0x06 => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (ctx.mansion_reunion and args.len == 4 and args[0] == 1 and args[1] < 5 and args[2] <= 3 and !targets.contains(row.pc)) continue;
                if (!ctx.palace_library or ctx.interaction or targets.contains(row.pc) or
                    !((args.len == 4 and args[0] == 1 and (args[1] == 9 or args[1] == 0x80)) or
                        (args.len == 7 and args[0] == 2 and args[1] == 0x80 and args[4] == 9))) return error.UnsupportedScript;
            },
            0x1E => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (!ctx.palace_library or ctx.interaction or !std.mem.startsWith(u8, data[instruction.end..], &.{ 9, 0, 8 })) return error.UnsupportedScript;
            },
            0x4E => {
                if (!kaku_boarding and (!dragon_flight or row.pc < 2 or !dragonTakeoff(data[row.pc - 2 ..]))) return error.UnsupportedScript;
                var action = try command(allocator, "auto_route");
                try put(allocator, &action, "value", integer(args[0]));
                try add(allocator, &cmds, .{ .object = action });
            },
            0x42 => {
                if (required_member) |member| {
                    if (args[0] == 5 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x42, 6 })) continue;
                    if (args[0] != 6 or i == 0 or !std.mem.eql(u8, data[graph.instructions[i - 1].row.pc..row.pc], &.{ 0x42, 5 })) return error.UnsupportedScript;
                    var select = try command(allocator, "party_select");
                    try put(allocator, &select, "parameter", integer(5));
                    try put(allocator, &select, "index", integer(member));
                    var required = array(allocator);
                    try add(allocator, &required, integer(member));
                    try put(allocator, &select, "required_party", .{ .array = required });
                    try add(allocator, &cmds, .{ .object = select });
                    continue;
                }
                if (rematch and row.pc == 0xC728 and std.mem.eql(u8, args, &.{0x0F})) {
                    try add(allocator, &cmds, .{ .object = try command(allocator, "soul_eater_advance") });
                    continue;
                }
                if (founding_council and index == 19 and row.pc == 0x40046 and std.mem.eql(u8, args, &.{6})) {
                    var selector = try command(allocator, "party_select");
                    try put(allocator, &selector, "parameter", integer(5));
                    try add(allocator, &cmds, .{ .object = selector });
                    continue;
                }
                const ctx = motion orelse return error.UnsupportedScript;
                if (ctx.staged_chest == .juppo and index == 8 and args[0] == 25) {
                    var mode = try command(allocator, "world_mode");
                    try put(allocator, &mode, "code", integer(args[0]));
                    try add(allocator, &cmds, .{ .object = mode });
                    continue;
                }
                if ((callback_scene == .dock_transfer or callback_scene == .dock_transfer_mode) and ceremony and args[0] == 20) {
                    if (callback_scene == .dock_transfer_mode) {
                        var mode = try command(allocator, "world_mode");
                        try put(allocator, &mode, "code", integer(20));
                        try add(allocator, &cmds, .{ .object = mode });
                    }
                    continue;
                }
                if (callback_scene == .manor_rune and std.mem.eql(u8, args, &.{14})) {
                    var grant = try command(allocator, "rune_grant");
                    try put(allocator, &grant, "character", try str(allocator, "hero"));
                    try put(allocator, &grant, "rune", try str(allocator, "soul_eater"));
                    try add(allocator, &cmds, .{ .object = grant });
                    continue;
                }
                if (ctx.interaction and args[0] == 20 and std.mem.startsWith(u8, scene_raw, &.{ 0x0B, 4, 0x12, 0, 38, 4, 0, 5, 2, 0x0C }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 3, 0xFC, 4, 0, 17, 43, 0xFD })) continue;
                if ((boarding_choice or callback_scene == .hermitage_boat or (ctx.rikon and (index == 0 or index == 7))) and args[0] == 12 or kaku_boarding and (args[0] == 12 or args[0] == 20)) {
                    var mode = try command(allocator, "world_mode");
                    try put(allocator, &mode, "code", integer(args[0]));
                    try add(allocator, &cmds, .{ .object = mode });
                    continue;
                }
                if (toran_phase == .reply and args[0] == 1) continue;
                if (toran_phase == .depart and (args[0] == 2 or args[0] == 20)) {
                    var mode = try command(allocator, "world_mode");
                    try put(allocator, &mode, "code", integer(args[0]));
                    try add(allocator, &cmds, .{ .object = mode });
                    continue;
                }
                if (dragon_flight and dragonTakeoff(data[row.pc..])) {
                    var mode = try command(allocator, "world_mode");
                    try put(allocator, &mode, "code", integer(args[0]));
                    try add(allocator, &cmds, .{ .object = mode });
                    continue;
                }
                if (ctx.later_castle and (args[0] == 0x14 or args[0] == 0x15)) continue;
                if (ctx.capital_departure and args[0] == 0x0C and std.mem.startsWith(u8, data[instruction.end..], &.{ 3, 0xFB, 9, 108, 20 })) {
                    for (graph.instructions[0..i]) |prior| {
                        if (prior.row.op != 0x2F) continue;
                        var mode = try command(allocator, "world_mode");
                        try put(allocator, &mode, "code", integer(12));
                        try add(allocator, &cmds, .{ .object = mode });
                        break;
                    }
                    continue;
                }
                if (tier_departure and args[0] == 0x14 and std.mem.startsWith(u8, data[instruction.end..], &.{0x24})) continue;
                if (ctx.hideout_raid and !ctx.interaction and args[0] == 0x0F and
                    std.mem.startsWith(u8, data[instruction.end..], &.{3}))
                {
                    try add(allocator, &cmds, .{ .object = try command(allocator, "soul_eater_advance") });
                    continue;
                }
                if (ctx.hydra_return != null and !ctx.interaction and !targets.contains(row.pc) and
                    (args[0] == 0x15 or args[0] == 0x17 or args[0] == 0x1C)) continue;
                if (ctx.dock_upgrade and !ctx.interaction and args[0] == 0x0C and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 3, 0xFB, 9, 100, 75 }))
                {
                    var mode = try command(allocator, "world_mode");
                    try put(allocator, &mode, "code", integer(args[0]));
                    try add(allocator, &cmds, .{ .object = mode });
                    continue;
                }
                if (ctx.dock_upgrade and !ctx.interaction and args[0] == 0x14 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 3, 0xFC })) continue;
                if (ctx.dock_upgrade and !ctx.interaction and args[0] == 0x14 and graphCeremonyReturn(data, row.pc + 7) and
                    std.mem.startsWith(u8, data[row.pc + 7 ..], &.{ 3, 0xFC, 26, 5, 0xFF, 0xFF }))
                {
                    var mode = try command(allocator, "world_mode");
                    try put(allocator, &mode, "code", integer(args[0]));
                    try add(allocator, &cmds, .{ .object = mode });
                    continue;
                }
                if (ctx.party_reunion and ctx.interaction and i == 0 and args[0] == 0x12) continue;
                if (scripted != null and scripted.?.cast != null and args[0] == 0x12 and i == 1 and !targets.contains(row.pc)) continue;
                if (ctx.count_join) |join| {
                    if (row.pc == join.control and !targets.contains(row.pc)) {
                        var select = try command(allocator, "party_select");
                        try put(allocator, &select, "parameter", integer(5));
                        try put(allocator, &select, "index", integer(join.member));
                        var required = array(allocator);
                        for (required_recruit_party) |member| try add(allocator, &required, integer(member));
                        try put(allocator, &select, "required_party", .{ .array = required });
                        try add(allocator, &cmds, .{ .object = select });
                        continue;
                    }
                    if (row.pc == join.control + 2 and !targets.contains(row.pc)) continue;
                }
                if (args[0] == 0x11) {
                    for (ctx.handoffs) |handoff| {
                        if (handoff.pc == instruction.end and handoff.world_entry != null) break;
                    } else return error.UnsupportedScript;
                } else if (!ceremony or !(graphCeremonyReturn(data, row.pc + 6) or (ctx.harbor_briefing and graphCeremonyReturn(data, row.pc + 7)) or
                    (ctx.counter and graphCounterReturn(data, instruction.end)))) return error.UnsupportedScript;
            },
            0x40 => {
                // The qualified departure's object operations are
                // source-only in Python; their two delays are retained.
                const ctx = motion orelse return error.UnsupportedScript;
                if (callback_scene == .lorimar_gate and std.mem.eql(u8, args, &.{ 0xFE, 1, 42, 11 }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x0F, 0 }))
                {
                    for ([_][]const u8{ "scenery_restore", "scenery_stage" }, 0..) |kind, slot| {
                        var update = try command(allocator, kind);
                        try put(allocator, &update, "scenery_object", integer(1 - @as(i64, @intCast(slot))));
                        try add(allocator, &cmds, .{ .object = update });
                    }
                    continue;
                }
                if (ctx.relocation) |relocation| {
                    if (ctx.story_choice and graphRelocationBody(data, row.pc, relocation)) {
                        try appendGraphRelocation(allocator, &cmds, relocation);
                        continue;
                    }
                }
                if (ctx.gate) |gate| {
                    if (row.pc == gate.write_pc + 2 and !targets.contains(row.pc)) continue;
                }
                const departure = ctx.departure orelse return error.UnsupportedScript;
                if ((row.pc != departure.request_pc + 2 and row.pc != departure.request_pc + 7) or
                    !std.mem.eql(u8, args, &.{ 0xFD, departure.scenery })) return error.UnsupportedScript;
            },
            0x0F => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (callback_scene == .lorimar_gate and row.pc >= 5 and
                    std.mem.eql(u8, data[row.pc - 5 .. instruction.end], &.{ 0x40, 0xFE, 1, 42, 11, 0x0F, 0 })) continue;
                if (kalekka_gate and args[0] == 0 and std.mem.startsWith(u8, data[instruction.end..], &.{ 0x32, 0, 3, 3, 2, 0, 5, 0x33, 0x37, 0x38 })) {
                    var stage = try command(allocator, "scenery_stage");
                    try put(allocator, &stage, "scenery_object", integer(0));
                    try add(allocator, &cmds, .{ .object = stage });
                    continue;
                }
                if (ctx.mansion_reunion and !ctx.interaction and !targets.contains(row.pc) and (args[0] == 39 or args[0] == 40)) continue;
                if (ctx.town_performance and !ctx.interaction and !targets.contains(row.pc) and args[0] == 0 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{ 0x11, 2, 3 })) continue;
                if (ctx.count_reward) |pc| if (row.pc == pc + 11 and !targets.contains(row.pc)) continue;
                if (ctx.relocation) |relocation| {
                    if (ctx.story_choice and row.pc >= 5 and graphRelocationBody(data, row.pc - 5, relocation) and !targets.contains(row.pc)) continue;
                }
                const gate = ctx.gate orelse return error.UnsupportedScript;
                if (row.pc != gate.write_pc or targets.contains(row.pc)) return error.UnsupportedScript;
            },
            0x30, 0x31 => {
                const ctx = motion orelse return error.UnsupportedScript;
                if (ctx.later_castle and !targets.contains(row.pc)) continue;
                if (ctx.capital_departure and !targets.contains(row.pc)) continue;
                if (ctx.hideout_raid and !targets.contains(row.pc)) continue;
                if (ctx.hydra_return != null and !ctx.interaction and !targets.contains(row.pc)) continue;
                if (ctx.night_inn and !targets.contains(row.pc)) continue;
                if (ctx.mansion_reunion and !ctx.interaction and !targets.contains(row.pc)) continue;
                if (ctx.manor_recruit and !ctx.interaction and !targets.contains(row.pc)) continue;
                if (ctx.dock_upgrade and !ctx.interaction and !targets.contains(row.pc)) {
                    if (row.op == 0x30 and std.mem.startsWith(u8, data[instruction.end..], &.{7})) continue;
                    if (row.op == 0x31 and std.mem.startsWith(u8, data[instruction.end..], &.{0x32})) continue;
                }
                if (ctx.reset_exit) continue;
                const relocation = ctx.relocation orelse return error.UnsupportedScript;
                if (!ctx.story_choice or targets.contains(row.pc)) return error.UnsupportedScript;
                const swap_pc = if (row.op == 0x30) instruction.end else if (row.pc >= 7) row.pc - 7 else return error.UnsupportedScript;
                if (!graphRelocationBody(data, swap_pc, relocation)) return error.UnsupportedScript;
            },
            0x43 => {
                if (callback_scene == .gregminster_muster and std.mem.eql(u8, args, &.{ 0xFF, 7 }) and gregminsterMusterSelector(data)) {
                    try add(allocator, &cmds, .{ .object = try command(allocator, "party_select") });
                    continue;
                }
                if (motion != null and motion.?.scenery_scene == .kwanda_resolution and index == 7 and std.mem.eql(u8, args, &.{ 0x80, 3 })) {
                    try dialogue.registerImage(allocator, 8);
                    var battle = try command(allocator, "battle");
                    try put(allocator, &battle, "battle", .{ .string = "duel:shu_kwanda" });
                    try put(allocator, &battle, "defeat_ends_run", boolean(true));
                    try add(allocator, &cmds, .{ .object = battle });
                    continue;
                }
                if (teo_duel and std.mem.eql(u8, args, &.{ 0x80, if (rematch) 4 else 3 })) {
                    // The rematch includes Hero's portrait metadata for
                    // the duel, not as an extra dialogue prefix.
                    if (rematch) try dialogue.registerImage(allocator, 8);
                    var battle = try command(allocator, "battle");
                    try put(allocator, &battle, "battle", try str(allocator, if (rematch) "duel:shu_teo" else "duel:pahn_teo"));
                    try put(allocator, &battle, "defeat_ends_run", boolean(rematch));
                    try add(allocator, &cmds, .{ .object = battle });
                    continue;
                }
                if (failed_grant != null and row.pc == failed_grant.?.pc and std.mem.eql(u8, args, &.{ 8, 0 })) {
                    const text_id = try internBodyText(allocator, dialogue.texts, room, try speakerTokens(allocator, "Carrying too many items."));
                    try appendBoxDialogue(allocator, &cmds, &anchors, id, text_id, point, null);
                    continue;
                }
                if (motion != null and (motion.?.later_castle or founding_council or (toran_welcome_hall and index == 11)) and args[0] == 0x80 and motion.?.interaction and
                    std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}))
                {
                    if (graphOverlayFacility(data, motion.?.main_body, args[1], motion.?.service_extents)) |facility| {
                        var service = try command(allocator, "service");
                        try put(allocator, &service, "facility", try str(allocator, facility));
                        try add(allocator, &cmds, .{ .object = service });
                        continue;
                    }
                }
                if (founding_council) {
                    if (index == 29 and std.mem.eql(u8, args, &.{ 0x80, 3 })) continue;
                    if ((row.pc == 0x3FE8B or row.pc == 0x3FEB5) and std.mem.eql(u8, args, &.{ 0xFF, 44 }) and
                        (try graphCallback(data, 44)) == 0x371C and laterCastleSelector(data, 44))
                    {
                        try add(allocator, &cmds, .{ .object = try command(allocator, "party_select") });
                        continue;
                    }
                }
                if (motion != null and motion.?.later_castle and std.mem.eql(u8, args, &.{ 0xFF, 0x2C }) and
                    row.pc >= 8 and std.mem.eql(u8, data[row.pc - 8 .. row.pc], &.{ 0x18, 0x46, 0x2F, 0x82, 0xFC, 0x29, 44, 2 }) and
                    laterCastleSelector(data, args[1]) and std.mem.startsWith(u8, data[instruction.end..], &.{ 0xFD, 0xFC, 0x29, 44, 2 }))
                {
                    try add(allocator, &cmds, .{ .object = try command(allocator, "party_select") });
                    continue;
                }
                if (motion != null and motion.?.later_castle and
                    (std.mem.eql(u8, args, &.{ 0x80, 3 }) or std.mem.eql(u8, args, &.{ 0x80, 0x2E }) or std.mem.eql(u8, args, &.{ 0xFF, 0x2C })) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})) continue;
                if (motion != null and motion.?.capital_departure and std.mem.eql(u8, args, &.{ 0xFF, 3 }) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{0xFD})) continue;
                if (motion != null and motion.?.harbor_briefing and !motion.?.interaction and
                    std.mem.eql(u8, args, &.{ 0xFF, 3 }) and std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}))
                {
                    // Reference leaves the briefing's overlay call source-only.
                } else if (args[0] == 6 and inn) {
                    var stay = try command(allocator, "inn_stay");
                    try put(allocator, &stay, "amount", integer(try innPrice(data, args[1])));
                    try add(allocator, &cmds, .{ .object = stay });
                } else if (allow_teleport and std.mem.eql(u8, args, &.{ 0xFF, 3 })) {
                    var service = try command(allocator, "service");
                    try put(allocator, &service, "facility", try str(allocator, "teleport"));
                    try add(allocator, &cmds, .{ .object = service });
                } else if (motion != null and motion.?.counter and args[0] == 0xFF and
                    (motion.?.interaction or motion.?.counter_menu or motion.?.counter_reply) and
                    std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) and graphCounterCallback(data, args[1]))
                {
                    // The reference retains the waits and branch arms,
                    // but does not emit a runtime service for these callbacks.
                } else if (motion != null and motion.?.headquarters and std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}) and
                    ((args[0] == 0x80 and !motion.?.interaction and graphHeroChoiceCallback(data, args[1])) or
                        (args[0] == 0xFF and motion.?.interaction and graphTerminalReplyCallback(data, args[1]))))
                {
                    // Canonical graph has no service for these wrappers.
                } else if (motion != null and motion.?.headquarters and motion.?.interaction and args[0] == 0x80 and
                    std.mem.startsWith(u8, data[instruction.end..], &.{0xFD}))
                {
                    if (graphOverlayFacility(data, motion.?.main_body, args[1], motion.?.service_extents)) |facility| {
                        var service = try command(allocator, "service");
                        try put(allocator, &service, "facility", try str(allocator, facility));
                        try add(allocator, &cmds, .{ .object = service });
                    } else if (!(owner != null and graphContinuationCallback(data, args[1], 12))) return error.UnsupportedScript;
                } else if (!(inn and std.mem.eql(u8, args, &.{ 7, 0xFF }))) {
                    try add(allocator, &cmds, try serviceCommand(allocator, data, args[0], args[1], bindings));
                }
            },
            0xFD => if (cmds.items.len != 0) {
                if (motion != null and motion.?.castle_muster and row.pc >= 9 and
                    std.mem.eql(u8, data[row.pc - 9 .. row.pc], &.{ 0x4A, 0, 36, 0x4A, 0, 35, 9, 18, 64 }))
                {
                    // Reference shortcut: enter the duel chamber directly
                    // after the briefing, rather than past the later boss.
                    const grid = (try destinationGrid(allocator, data, 14)) orelse return error.UnsupportedRoom;
                    defer grid.deinit(allocator);
                    const spawn = grid.nearestWalkable(36, 2) orelse return error.UnsupportedRoom;
                    var transition = try command(allocator, "room_transition");
                    try put(allocator, &transition, "destination", try str(allocator, try siblingRoomId(allocator, room, 14)));
                    try put(allocator, &transition, "x", integer(spawn.x));
                    try put(allocator, &transition, "y", integer(spawn.y));
                    try add(allocator, &cmds, .{ .object = transition });
                    continue;
                }
                if (motion != null and (motion.?.bathhouse or (founding_council and index == 28))) {
                    var service = try command(allocator, "service");
                    try put(allocator, &service, "facility", try str(allocator, "bathhouse"));
                    try add(allocator, &cmds, .{ .object = service });
                }
                if (seek_landing) {
                    const ctx = motion orelse return error.UnsupportedScript;
                    const table = try catalog_reader.vword(ctx.main_body, items.main_base, 0x80170064 + 4 * 5);
                    if (try catalog_reader.vword(ctx.main_body, items.main_base, table + 14) != 0x000E0000 or
                        try catalog_reader.vword(ctx.main_body, items.main_base, table + 18) != 0x0A13003E) return error.UnsupportedScript;
                    const landing = ctx.grid.nearestWalkable(19, 10) orelse return error.UnsupportedRoom;
                    if (landing.x != 152 or landing.y != 80) return error.UnsupportedRoom;
                    var place = try command(allocator, "place_hero");
                    try put(allocator, &place, "x", integer(landing.x));
                    try put(allocator, &place, "y", integer(landing.y));
                    try add(allocator, &cmds, .{ .object = place });
                } else if (island_reply) {
                    try appendGraphAlignment(allocator, &cmds, .{ .x = 184, .y = 144 });
                } else if (!castle_war) if (motion) |ctx| {
                    if (ctx.battle_directory == null) if (ctx.escape) |escape| try appendGraphAlignment(allocator, &cmds, escape);
                };
                try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
            },
            else => return error.UnsupportedScript,
        }
    }
    if (castle_war and cmds.items.len != 0 and
        std.mem.eql(u8, cmds.items[cmds.items.len - 1].object.get("kind").?.string, "jump"))
        try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    if (motion) |ctx| if (ctx.trace) |trace| trace.locate("lower_finalize", index, null, null);
    if (pending_len != 0 or last_choice != null or pending_grant != null or cmds.items.len == 0 or cmds.items.len > 512) return error.UnsupportedScript;
    try resolveBranchFixups(&cmds, &indices, fixups.items);
    try joinGraphTransitions(allocator, &cmds, transitions.items);
    if (cmds.items.len > 512) return error.UnsupportedScript;
    if (owner != null) for (anchors.items) |*anchor| {
        if ((harbor_trade or (motion != null and motion.?.crystal_gift != null)) and anchor.object.get("actor") != null) continue;
        _ = anchor.object.orderedRemove("point");
        try put(allocator, &anchor.object, "interaction_actor", boolean(true));
    };
    var compiled = try finishChoiceProgram(allocator, id, index, if (motion == null or motion.?.interaction) "interaction" else "none", conditions, selection, cmds, &anchors);
    if (owner) |actor| {
        var owners = array(allocator);
        try add(allocator, &owners, actor);
        try put(allocator, &compiled.program.object, "owner_actors", .{ .array = owners });
    }
    return compiled;
}
