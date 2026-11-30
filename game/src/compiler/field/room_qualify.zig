//! Graph-room qualification and war/exit resolution (`qualifyGraphRoom`).

const std = @import("std");
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const items = @import("../items.zig");
const region = @import("../region.zig");
const world_points = @import("../world_points.zig");
const field_art = @import("../field_art_input.zig");
const pred_mod = @import("../field_predicates.zig");
const decodePredicate = pred_mod.decodePredicate;
const decodePredicateProjected = pred_mod.decodePredicateProjected;
const hasInteraction = pred_mod.hasInteraction;
const common = @import("common.zig");
const callbacks = @import("callbacks.zig");
const DirectWarp = common.DirectWarp;
const CrossExit = common.CrossExit;
const WorldExit = common.WorldExit;
const BlockerTrace = common.BlockerTrace;
const SimpleInteraction = common.SimpleInteraction;
const readU16 = common.readU16;
const readU32 = common.readU32;
const sourceTail = common.sourceTail;
const callbackWords = common.callbackWords;
const graphCallback = common.graphCallback;
const reviewedWarpRequest = common.reviewedWarpRequest;
const gateInitializer = common.gateInitializer;
const hallDeparture = callbacks.hallDeparture;
const CallbackScene = callbacks.CallbackScene;
const callbackScene = callbacks.callbackScene;
const galleryExitPrefix = callbacks.galleryExitPrefix;
const lorimarProjection = callbacks.lorimarProjection;
const fortressProjection = callbacks.fortressProjection;
const moraviaRecruit = callbacks.moraviaRecruit;
const siegeProjection = callbacks.siegeProjection;
const siegeInitGuard = callbacks.siegeInitGuard;
const callbackSceneSourceOnly = callbacks.callbackSceneSourceOnly;
const hallDepartureCallback = callbacks.hallDepartureCallback;
const types_mod = @import("types.zig");
const PointExit = types_mod.PointExit;
const RoomSpec = types_mod.RoomSpec;
const CounterMenu = types_mod.CounterMenu;
const GraphHandoff = types_mod.GraphHandoff;
const InitEffect = types_mod.InitEffect;
const CameraTransfer = types_mod.CameraTransfer;
const OrdinaryCastScene = types_mod.OrdinaryCastScene;
const StagedChest = types_mod.StagedChest;
const SeifuSequence = types_mod.SeifuSequence;
const LinearSpatialReply = types_mod.LinearSpatialReply;
const initializers_mod = @import("initializers.zig");
const kirovSourceOnlyInit = initializers_mod.kirovSourceOnlyInit;
const warriorsSourceOnlyInit = initializers_mod.warriorsSourceOnlyInit;
const castleClutInit = initializers_mod.castleClutInit;
const lorimarGateStage = initializers_mod.lorimarGateStage;
const fortressSourceOnlyInit = initializers_mod.fortressSourceOnlyInit;
const scoutingSourceOnly = initializers_mod.scoutingSourceOnly;
const lateToranSourceOnlyInitializer = initializers_mod.lateToranSourceOnlyInitializer;
const castleBattleSourceOnlyInitializer = initializers_mod.castleBattleSourceOnlyInitializer;
const graphStageStream = initializers_mod.graphStageStream;
const gateSwap = initializers_mod.gateSwap;
const graphGateReset = initializers_mod.graphGateReset;
const gateResetExit = initializers_mod.gateResetExit;
const graphStoryInit = initializers_mod.graphStoryInit;
const standaloneStoryInit = initializers_mod.standaloneStoryInit;
const coordinateSourceOnlyInit = initializers_mod.coordinateSourceOnlyInit;
const wrappedSourceOnlyRequest = initializers_mod.wrappedSourceOnlyRequest;
const graphSceneryRelocation = initializers_mod.graphSceneryRelocation;
const graphRelocationBody = initializers_mod.graphRelocationBody;
const graphSceneryGate = initializers_mod.graphSceneryGate;
const graphDeferredActorInit = initializers_mod.graphDeferredActorInit;
const initializerActor = initializers_mod.initializerActor;
const sceneInitializerWithScenery = initializers_mod.sceneInitializerWithScenery;
const boundedAction = initializers_mod.boundedAction;
const story_scenes_mod = @import("story_scenes.zig");
const teoDuelRoom = story_scenes_mod.teoDuelRoom;
const teoDuelSource = story_scenes_mod.teoDuelSource;
const destinationGrid = story_scenes_mod.destinationGrid;
const directWarp = story_scenes_mod.directWarp;
const crossAreaSource = story_scenes_mod.crossAreaSource;
const crossExitAlignment = story_scenes_mod.crossExitAlignment;
const prefixedCrossExit = story_scenes_mod.prefixedCrossExit;
const terminalWorldExit = story_scenes_mod.terminalWorldExit;
const terminalPointExit = story_scenes_mod.terminalPointExit;
const fixedDiceRoute = story_scenes_mod.fixedDiceRoute;
const alternateDiceProjection = story_scenes_mod.alternateDiceProjection;
const hallLocalPoint = story_scenes_mod.hallLocalPoint;
const discoveredChest = story_scenes_mod.discoveredChest;
const chestVectorExit = story_scenes_mod.chestVectorExit;
const chestStoryProp = story_scenes_mod.chestStoryProp;
const discoveredMoneyChest = story_scenes_mod.discoveredMoneyChest;
const graphChestRecruit = story_scenes_mod.graphChestRecruit;
const crystalGiftRoom = story_scenes_mod.crystalGiftRoom;
const kirinjiRewardRoom = story_scenes_mod.kirinjiRewardRoom;
const graphCustomization = story_scenes_mod.graphCustomization;
const graphHasTeleport = story_scenes_mod.graphHasTeleport;
const graphHasInn = story_scenes_mod.graphHasInn;
const graphClosedInn = story_scenes_mod.graphClosedInn;
const graphStagedWarp = story_scenes_mod.graphStagedWarp;
const graphCountReward = story_scenes_mod.graphCountReward;
const graphCountJoin = story_scenes_mod.graphCountJoin;
const greatForestEntry = story_scenes_mod.greatForestEntry;
const graphSlotJoin = story_scenes_mod.graphSlotJoin;
const graphRecoveryMenu = story_scenes_mod.graphRecoveryMenu;
const graphPartyDeparture = story_scenes_mod.graphPartyDeparture;
const graphStoryClearExit = story_scenes_mod.graphStoryClearExit;
const graphFadePlacement = story_scenes_mod.graphFadePlacement;
const graphResetExit = story_scenes_mod.graphResetExit;
const graphCurrencySwitch = story_scenes_mod.graphCurrencySwitch;
const graphStorySwitch = story_scenes_mod.graphStorySwitch;
const graphSavePoint = story_scenes_mod.graphSavePoint;
const simpleSavePoint = story_scenes_mod.simpleSavePoint;
const graphInventoryCast = story_scenes_mod.graphInventoryCast;
const graphTemporaryCast = story_scenes_mod.graphTemporaryCast;
const graphCounterMenu = story_scenes_mod.graphCounterMenu;
const graphCoordinateReply = story_scenes_mod.graphCoordinateReply;
const graphPartyProxy = story_scenes_mod.graphPartyProxy;
const graphRecruitServiceProxy = story_scenes_mod.graphRecruitServiceProxy;
const warriorsHouse = story_scenes_mod.warriorsHouse;
const graphCeremonyReturn = story_scenes_mod.graphCeremonyReturn;
const graphCounterReturn = story_scenes_mod.graphCounterReturn;
const vz1DelayOnlyRoom = story_scenes_mod.vz1DelayOnlyRoom;
const graphOverlayFacility = story_scenes_mod.graphOverlayFacility;
const graphCounterCallback = story_scenes_mod.graphCounterCallback;
const rikonHarbor = story_scenes_mod.rikonHarbor;
const sourceOnlyStagedReply = story_scenes_mod.sourceOnlyStagedReply;
const gregminsterMusterSelector = story_scenes_mod.gregminsterMusterSelector;
const keyakiInnSource = story_scenes_mod.keyakiInnSource;
const cameraTransferSource = story_scenes_mod.cameraTransferSource;
const graphCouncil = story_scenes_mod.graphCouncil;
const councilSentinelAlignment = story_scenes_mod.councilSentinelAlignment;
const councilRoomSixReset = story_scenes_mod.councilRoomSixReset;
const laterCastleCouncil = story_scenes_mod.laterCastleCouncil;
const kasumiCastleBriefing = story_scenes_mod.kasumiCastleBriefing;
const laterCastleSetupGuard = story_scenes_mod.laterCastleSetupGuard;
const laterCastleSourceOnlyInit = story_scenes_mod.laterCastleSourceOnlyInit;
const foundingSourceOnlyInitializer = story_scenes_mod.foundingSourceOnlyInitializer;
const prisonGrantSource = story_scenes_mod.prisonGrantSource;
const graphDepartureSource = story_scenes_mod.graphDepartureSource;
const hasDepartureStage = story_scenes_mod.hasDepartureStage;
const graphOptionalGame = story_scenes_mod.graphOptionalGame;
const graphReserveTail = story_scenes_mod.graphReserveTail;
const graphFadeJoin = story_scenes_mod.graphFadeJoin;
const placedFadeRecruitRoom = story_scenes_mod.placedFadeRecruitRoom;
const recruitConversation = story_scenes_mod.recruitConversation;
const ordinaryCastScene = story_scenes_mod.ordinaryCastScene;
const guardedChoices = story_scenes_mod.guardedChoices;
const graphRecoveryJoin = story_scenes_mod.graphRecoveryJoin;
const townRehearsal = story_scenes_mod.townRehearsal;
const townParkedCallback = story_scenes_mod.townParkedCallback;
const townParkingOnly = story_scenes_mod.townParkingOnly;
const fieldAudience = story_scenes_mod.fieldAudience;
const audienceSourceOnly = story_scenes_mod.audienceSourceOnly;
const townPerformance = story_scenes_mod.townPerformance;
const reunionDeparture = story_scenes_mod.reunionDeparture;
const harborBriefing = story_scenes_mod.harborBriefing;
const dockUpgrade = story_scenes_mod.dockUpgrade;
const hasToranIntruderMedia = story_scenes_mod.hasToranIntruderMedia;
const kwandaCallback = story_scenes_mod.kwandaCallback;
const dockSourceOnlyInit = story_scenes_mod.dockSourceOnlyInit;
const manorRecruit = story_scenes_mod.manorRecruit;
const manorUnboundReply = story_scenes_mod.manorUnboundReply;
const palaceLibrary = story_scenes_mod.palaceLibrary;
const mansionTedDeparture = story_scenes_mod.mansionTedDeparture;
const nightInnScene = story_scenes_mod.nightInnScene;
const saradyTeaPosition = story_scenes_mod.saradyTeaPosition;
const nightInnPosition = story_scenes_mod.nightInnPosition;
const nightInnHiddenReply = story_scenes_mod.nightInnHiddenReply;
const manorInnInitializer = story_scenes_mod.manorInnInitializer;
const manorInnReset = story_scenes_mod.manorInnReset;
const hydraScene = story_scenes_mod.hydraScene;
const hydraSourceOnly = story_scenes_mod.hydraSourceOnly;
const hydraArrival = story_scenes_mod.hydraArrival;
const hideoutRaid = story_scenes_mod.hideoutRaid;
const hideoutViktor = story_scenes_mod.hideoutViktor;
const hideoutSourceOnly = story_scenes_mod.hideoutSourceOnly;
const hideoutReply = story_scenes_mod.hideoutReply;
const sceneryScene = story_scenes_mod.sceneryScene;
const prisonDoorPair = story_scenes_mod.prisonDoorPair;
const conveyorInit = story_scenes_mod.conveyorInit;
const appendedSceneryInit = story_scenes_mod.appendedSceneryInit;
const rocklandScript = story_scenes_mod.rocklandScript;
const singleBattleDirectory = story_scenes_mod.singleBattleDirectory;
const stagedChestSource = story_scenes_mod.stagedChestSource;
const terminalChestBattleSource = story_scenes_mod.terminalChestBattleSource;
const terminalTrackBattleSource = story_scenes_mod.terminalTrackBattleSource;
const seifuEntrancePrep = story_scenes_mod.seifuEntrancePrep;
const seifuSequence = story_scenes_mod.seifuSequence;
const seifuBattle = story_scenes_mod.seifuBattle;
const kirovBattleDirectory = story_scenes_mod.kirovBattleDirectory;
const flaggedScene = story_scenes_mod.flaggedScene;
const flagBattleSource = story_scenes_mod.flagBattleSource;
const castleGateResetRoom = story_scenes_mod.castleGateResetRoom;
const castleRoomMaskSetter = story_scenes_mod.castleRoomMaskSetter;
const reviewedFlaggedInteraction = story_scenes_mod.reviewedFlaggedInteraction;
const kalekkaSeedProxy = story_scenes_mod.kalekkaSeedProxy;
const islandFlightExit = story_scenes_mod.islandFlightExit;
const palaceDoorReturn = story_scenes_mod.palaceDoorReturn;
const endingBattleHandoff = story_scenes_mod.endingBattleHandoff;
const valeriaReturn = story_scenes_mod.valeriaReturn;
const fortressDeparture = story_scenes_mod.fortressDeparture;
const seekValleyLanding = story_scenes_mod.seekValleyLanding;
const dragonCastleReturn = story_scenes_mod.dragonCastleReturn;
const dragonDenSourceOnlyInit = story_scenes_mod.dragonDenSourceOnlyInit;
const toranDeckReturn = story_scenes_mod.toranDeckReturn;
const ruinedDockTrap = story_scenes_mod.ruinedDockTrap;
const ruinedDockArrival = story_scenes_mod.ruinedDockArrival;
const toranMusterRoom = story_scenes_mod.toranMusterRoom;
const toranMusterSourceOnlyInit = story_scenes_mod.toranMusterSourceOnlyInit;
const castleDockUnboundReply = story_scenes_mod.castleDockUnboundReply;
const castleDockScene = story_scenes_mod.castleDockScene;
const castleDockRescue = story_scenes_mod.castleDockRescue;
const palaceSourceOnlyInit = story_scenes_mod.palaceSourceOnlyInit;
const kakuStagehand = story_scenes_mod.kakuStagehand;
const ruinedCapitalCouncil = story_scenes_mod.ruinedCapitalCouncil;
const kakuBoarding = story_scenes_mod.kakuBoarding;
const gregminsterReturnPhase = story_scenes_mod.gregminsterReturnPhase;
const harborCounterAlign = story_scenes_mod.harborCounterAlign;
const islandArrival = story_scenes_mod.islandArrival;
const islandSourceOnlyInitializer = story_scenes_mod.islandSourceOnlyInitializer;
const harborSailingChoice = story_scenes_mod.harborSailingChoice;
const graphFadeReserve = story_scenes_mod.graphFadeReserve;
const graphReserveGrowth = story_scenes_mod.graphReserveGrowth;
const graphPointExit = story_scenes_mod.graphPointExit;
const graphPointExitInitializer = story_scenes_mod.graphPointExitInitializer;
const simpleInteraction = story_scenes_mod.simpleInteraction;
const sonyaDialogueReply = story_scenes_mod.sonyaDialogueReply;
const linearSpatialReplyRoom = story_scenes_mod.linearSpatialReplyRoom;
const randomRecruitReply = story_scenes_mod.randomRecruitReply;
const cameraPushSource = story_scenes_mod.cameraPushSource;
const koboldVillage = story_scenes_mod.koboldVillage;
const koboldVillageSource = story_scenes_mod.koboldVillageSource;
const resolveMenuTarget = story_scenes_mod.resolveMenuTarget;
const resolveGraphWorldTarget = story_scenes_mod.resolveGraphWorldTarget;
const validRetainedWorldExit = story_scenes_mod.validRetainedWorldExit;
const resolveGraphPointExit = story_scenes_mod.resolveGraphPointExit;
const tierDeparturePrelude = story_scenes_mod.tierDeparturePrelude;
const castleMuster = story_scenes_mod.castleMuster;
const capitalTierDeparture = story_scenes_mod.capitalTierDeparture;
const checkpointTierDeparture = story_scenes_mod.checkpointTierDeparture;
const resolveCastleTier = story_scenes_mod.resolveCastleTier;
const siblingRoomId = story_scenes_mod.siblingRoomId;
const constructorReload = story_scenes_mod.constructorReload;
const terminalSelfAlign = story_scenes_mod.terminalSelfAlign;
const primitives_mod = @import("primitives.zig");
const innPrice = primitives_mod.innPrice;

pub fn resolveCheckpointWar(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog_reader.CatalogEntry, directories: world_points.Directories, rooms: []const region.RoomRef, pc: usize) !?GraphHandoff {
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

pub fn resolveLaterCastleWar(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog_reader.CatalogEntry, directories: world_points.Directories, rooms: []const region.RoomRef, pc: usize, mode: u8) !?GraphHandoff {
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

/// Admit the shared dialogue pass only when every source record is handled.
/// This first composition supports interaction programs, inherited actors,
/// inert FD streams and local coordinate exits. Other room types continue
/// through the previously verified lowerers.
pub fn qualifySeikaSchool(data: []const u8, main_body: []const u8, record: region.RoomRecord, entities: []const region.Entity, present: *const [256]bool, spec: *RoomSpec, warps: []?DirectWarp, owners: []?usize) bool {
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
    spec.kind = .local_choice_transition;
    spec.direct_warps = warps[0..count];
    spec.graph_owners = owners[0..count];
    spec.graph_dialogue = true;
    spec.graph_motion = true;
    spec.qualified_entities = &.{ 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 16, 18, 19, 23, 26 };
    return true;
}

pub fn qualifyGraphRoom(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, record: region.RoomRecord, entities: []const region.Entity, present: *const [256]bool, spec: *RoomSpec, warps: []?DirectWarp, owners: []?usize, programs: []u8, clips: field_art.ClipIndex, directories: world_points.Directories, io: std.Io, image: anytype, rooms: []const region.RoomRef, entries: []const catalog_reader.CatalogEntry) !bool {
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
        spec.kind = .local_choice_transition;
        spec.direct_warps = warps[0..entities.len];
        spec.graph_owners = owners[0..entities.len];
        spec.graph_dialogue = true;
        spec.graph_motion = true;
        spec.graph_gregminster_opening = true;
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
            !std.mem.eql(u8, graphOverlayFacility(data, main_body, 0x2C, spec.service_extents) orelse "", "storage"))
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
        spec.kind = .local_choice_transition;
        spec.direct_warps = warps[0..entities.len];
        spec.graph_owners = owners[0..entities.len];
        spec.graph_dialogue = true;
        spec.graph_motion = true;
        spec.graph_scenery = true;
        spec.toran_welcome_hall = true;
        for (entries) |entry| {
            if (entry.dir or !std.mem.eql(u8, entry.path, "DATA/02_AREA.B/VB5A2.BIN")) continue;
            if (try hasToranIntruderMedia(io, allocator)) {
                const upstairs = try image.extract(io, allocator, entry.lba, entry.size);
                const grid = (try destinationGrid(allocator, upstairs, 0)) orelse return error.UnsupportedRoom;
                defer grid.deinit(allocator);
                for ([_]usize{ 28, 30 }) |y| {
                    if (grid.width <= 10 or grid.height <= y or grid.cells[y * grid.width + 10] != 1)
                        return BlockerTrace.reject(spec.trace, "toran_intruder_approach");
                }
                spec.toran_intruder_landing = .{ .x = 80, .y = 240 };
            }
            break;
        }
        spec.qualified_entities = &.{ 5, 7, 8, 9, 10, 11, 13, 15, 16, 17, 18, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 50 };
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
        spec.kind = .local_choice_transition;
        spec.direct_warps = warps[0..entities.len];
        spec.graph_owners = owners[0..entities.len];
        spec.graph_dialogue = true;
        spec.graph_motion = true;
        spec.graph_vz1_delay_only = true;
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
    const final_court = court: {
        if (!std.mem.eql(u8, spec.id, "vac_room_16") or entities.len != 15) break :court false;
        const init = entities[0];
        break :court gateInitializer(init) and
            std.mem.startsWith(u8, sourceTail(data, init.stream_offsets[1]), &.{ 7, 26, 8, 8, 44, 8, 6 }) and
            init.stream_offsets[1] == entities[1].stream_offsets[1] and
            std.mem.startsWith(u8, sourceTail(data, init.stream_offsets[2]), &.{ 0x30, 7, 0x80, 1, 0xFF, 7, 0x80, 2, 0xFF, 0x26, 82, 8, 0x41, 0x28, 0x31, 0xFD }) and
            callbackScene(sourceTail(data, entities[1].stream_offsets[2])) == .final_court_council and
            callbackScene(sourceTail(data, entities[4].stream_offsets[2])) == .final_court_departure and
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
        for (entities[13..15], guards) |entity, guard| {
            if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), guard) or
                callbackScene(sourceTail(data, entity.stream_offsets[2])) != .kouan_rescue) break :kouan false;
        }
        break :kouan callbackScene(sourceTail(data, entities[5].stream_offsets[2])) == .kouan_guard_scene and
            boundedAction(data, entities[4], 0x3A, "7007b333cb0f424eb9a2bf8b9c744e186e8a5abe83ac86b6e3fd7706aca4a5e4") and
            boundedAction(data, entities[10], 0x19, "9f0eb4634dd0219f138a7760aa36ea1874c4e2cb7f40a956ce1f2de62857c911");
    };
    const kimberly_letter = std.mem.eql(u8, spec.id, "vd1_room_1") and entities.len == 6 and
        entities[0].id == 45 and entities[0].flags == 3 and
        std.mem.startsWith(u8, sourceTail(data, entities[0].stream_offsets[0]), &.{ 8, 0xC3, 4, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entities[0].stream_offsets[1]), &.{ 7, 0xE6, 0x40, 8, 0xC3, 4, 5, 6 }) and
        callbackScene(sourceTail(data, entities[0].stream_offsets[2])) == .kimberly_letter;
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
                callbackScene(data[pc..]) != .palace_debrief) break :palace false;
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
        callbackScene(sourceTail(data, entities[2].stream_offsets[2])) == .milich_town_choice and
        callbackScene(sourceTail(data, entities[12].stream_offsets[2])) == .milich_town_reply;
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
        break :dance callbackScene(sourceTail(data, entities[0].stream_offsets[2])) == .mina_departure and
            callbackScene(sourceTail(data, entities[2].stream_offsets[2])) == .mina_dance and
            callbackScene(sourceTail(data, entities[3].stream_offsets[2])) == .mina_dance and
            reviewedWarpRequest(main_body, 0x39);
    };
    const callback_scene_room = if (mina_dance) CallbackScene.mina_dance else if (milich_town) CallbackScene.milich_town_choice else if (palace_debrief) CallbackScene.palace_debrief else if (kimberly_letter) CallbackScene.kimberly_letter else if (kouan_rescue) CallbackScene.kouan_rescue else if (final_court) CallbackScene.final_court_council else if (warriors_house) CallbackScene.warriors_house else for (entities) |entity| {
        const scene = callbackScene(sourceTail(data, entity.stream_offsets[2])) orelse continue;
        if (scene == .gregminster_muster and std.mem.eql(u8, spec.id, "vac_room_0") and entities.len == 21 and gregminsterMusterSelector(data)) break scene;
        if (scene == .palace_war and std.mem.eql(u8, spec.id, "vaad_room_0") and entities.len == 38 and
            try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0xF2) == 0x081E) break scene;
        if (scene == .kouan_exterior and std.mem.eql(u8, spec.id, "vb3_room_0") and entities.len == 21 and
            reviewedWarpRequest(main_body, 0x33) and reviewedWarpRequest(main_body, 0x59) and
            try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x85) == 0x0518) break scene;
        if (scene == .seika_entrance and try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x4E) == 0x0427) break scene;
        if (scene == .kalekka_watch and entities.len == 3 and
            callbackScene(sourceTail(data, entities[0].stream_offsets[2])) == scene and
            callbackScene(sourceTail(data, entities[1].stream_offsets[2])) == scene and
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
    const entrance = for (entities) |entity| {
        if (marked_entrance != null and callbackScene(sourceTail(data, entity.stream_offsets[2])) == marked_entrance) break marked_entrance;
    } else null;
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
    var has_recruit_effect = false;
    var has_world_exit = false;
    var has_point_handoff = false;
    var has_tier_departure = false;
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
        if (milich_town and index == 14) continue;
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
                .{ .actor_park = 10 },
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
        const conditional_staging = (later_castle and laterCastleSetupGuard(init_guard)) or (siege and siegeInitGuard(init_guard)) or (rikon and index == 15) or (founding_council and index == 40);
        if (try sceneInitializerWithScenery(allocator, data, main_body, entities, entity, width, height, if (has_mansion_reunion or capital_departure) static_scenery else null, conditional_staging)) |init| {
            for (init.effects.items) |effect| {
                const actor = switch (effect) {
                    .actor_park => |target| target,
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
                spec.kind = .local_choice_transition;
                spec.direct_warps = warps[0..entities.len];
                spec.graph_owners = owners[0..entities.len];
                spec.graph_dialogue = true;
                spec.scene_initializers = scene_inits;
                spec.initializer_presentation = true;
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
    for (entities, 0..) |entity, index| {
        if (spec.trace) |trace| trace.locate("qualify_entity", index, entity.stream_offsets[2], null);
        const start = entity.stream_offsets[2] orelse return BlockerTrace.reject(spec.trace, "no_action_stream");
        // Temporary setup and unplaced replies remain source-only. The
        // initializer still positions the e25 actor independently.
        if (keyaki and (index == 7 or index == 13 or index == 16 or index == 23 or index == 25)) continue;
        if (milich_town and (index == 0 or index == 14)) continue;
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
        if (castleDockUnboundReply(data, entity)) continue;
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
            !(callback_scene_room == .castle_rescue_battle and entity.flags == 0x802 and callbackScene(data[start..]) == .castle_rescue_exit_warning) and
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
            if (terminalTrackBattleSource(data, entities, index)) terminal_track_battles += 1;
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
                callbackScene(sourceTail(data, actor.stream_offsets[2])) == .siege_greeting and
                (callbackScene(data[start..]) == .siege_choice or std.mem.startsWith(u8, data[start..], &.{ 0x0B, 3, 0x12, 0, 108, 0x1C, 0, 0, 79, 2, 0x0C, 0x46, 0xFD }));
            if (!initialized and !siege_reply and !(tigerwolf and host != index and actor.id == 111 and actor.x_half == 254 and actor.y_half == 254 and
                callbackScene(sourceTail(data, actor.stream_offsets[2])) == .tigerwolf_meeting and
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
        if (callbackScene(data[start..]) == .bandit_door and !reviewedWarpRequest(main_body, data[start + 7]))
            return BlockerTrace.reject(spec.trace, "bandit_gate_request_changed");
        var failure_pc = start;
        const graph = region.fieldGraphProjected(allocator, data, start, 512, if (spec.trace != null) &failure_pc else null, later_castle) catch |err| {
            if (spec.trace) |trace| trace.locate("qualify_graph", index, failure_pc, if (failure_pc < data.len) data[failure_pc] else null);
            return err;
        };
        defer graph.deinit(allocator);
        const alternate_dice = !interaction and entity.flags == 0 and entity.id == 0 and
            entity.stream_offsets[0] == null and alternateDiceProjection(data, graph);
        if (alternate_dice) alternate_dice_routes += 1;
        for (graph.instructions, 0..) |instruction, callback_index| {
            switch (instruction.callback orelse continue) {
                .castle_tier => if ((!dragonCastleReturn(data[start..]) and callbackScene(data[start..]) != .soniere_escape and callbackScene(data[start..]) != .qlon_release) or
                    !std.mem.startsWith(u8, data[instruction.end..], &.{ 0x2F, 4, 0xFB, 0xFC, 0xF9 }))
                    return BlockerTrace.reject(spec.trace, "castle_tier_callback_context"),
                .cursor_only, .dice_setup, .dice_wait, .alternate_dice_setup, .alternate_dice_wait => {
                    if (scenery_scene == .kwanda_resolution and index == 4 and kwandaCallback(instruction)) continue;
                    if (teo_duel and spec.number == 1 and index == 3 and instruction.row.pc == 0xC70C and instruction.callback == .cursor_only) continue;
                    if (early_manor and callbackScene(data[start..]) == .manor_rune and callbackSceneSourceOnly(.manor_rune, instruction)) continue;
                    if (lorimar and lorimarProjection(callbackScene(data[start..])) and instruction.callback == .cursor_only) continue;
                    if (interaction and callbackScene(data[start..]) == .hermitage_abduction and instruction.callback == .cursor_only) continue;
                    if (moravia_gates and interaction and moraviaRecruit(callbackScene(data[start..])) and instruction.callback == .cursor_only) continue;
                    if (siege and !interaction and siegeProjection(callbackScene(data[start..])) and instruction.callback == .cursor_only) continue;
                    if (scouting and !interaction and callbackScene(data[start..]) == .scouting_party and instruction.callback == .cursor_only) continue;
                    if (callback_scene_room == .dragon_grass and !interaction and callbackScene(data[start..]) == .dragon_grass and instruction.callback == .cursor_only) continue;
                    if (if (!interaction) callbackScene(data[start..]) else null) |scene| {
                        if (callbackSceneSourceOnly(scene, instruction)) continue;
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
            if (graphCountJoin(data, entity, graph, spec.graph_party_ids)) |join| {
                has_count_join = true;
                if (graphInventoryCast(graph, spec.graph_party_ids, true)) |cast| {
                    if (cast.release_pc < join.join and graphCountReward(data, graph, join, entities, static_scenery) != null) has_count_reward = true;
                }
            }
        }
        if (interaction and graphPartyDeparture(data, entity, graph, spec.graph_party_ids) != null) has_party_departure = true;
        if (!interaction and graphStoryClearExit(data, entity)) has_story_clear_exit = true;
        if (interaction and graphRecoveryMenu(data, graph) != null) has_recovery = true;
        if (interaction and graphChestRecruit(data, entity, graph)) has_chest_recruit = true;
        if (interaction and entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
            graphFadePlacement(data, graph, static_scenery, width, height) != null) has_fade_placement = true;
        if (relocation != null and !interaction) {
            if (graphResetExit(data, entity)) |masks| {
                if (reset_masks) |prior| {
                    if (!std.mem.eql(u8, masks, prior)) return false;
                } else reset_masks = masks;
                var offset: usize = 0;
                while (offset < masks.len) : (offset += 3) {
                    if (masks[offset + 1] == relocation.?.flag[0] and masks[offset + 2] & relocation.?.flag[1] != 0) return false;
                }
            }
        }
        has_reserve_growth = has_reserve_growth or (interaction and graphReserveGrowth(data, entity, graph) != null);
        const inventory_cast = graphInventoryCast(graph, spec.graph_party_ids, false);
        const temporary = graphTemporaryCast(graph, spec.graph_party_ids, width, height);
        has_temporary = has_temporary or temporary != null;
        const slot_join = if (interaction) graphSlotJoin(data, section, entity, graph, temporary) else null;
        if (!interaction) {
            if (graphDepartureSource(data, entity, static_scenery)) |departure| {
                if (!present[departure.destination] or departure.destination == spec.number or
                    !hasDepartureStage(data, entities, static_scenery, departure) or
                    try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0xAF) != 0x0548) return false;
                has_departure = true;
            }
        }
        if (graphCustomization(data, graph)) |facility| {
            if (!spec.facilities.contains(facility) or host != index) return false;
            customization = true;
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
            if (row.op == 0x45) has_recruit_effect = true;
            if (row.op == 0x32) has_motion = true;
            if (!interaction and row.op == 7) placement_owner = index;
            if (row.op == 0x4B and args.len == 3 and args[0] == 0) has_join = true;
            if (row.op == 0x4B and graphFadeJoin(graph, graph_index)) has_fade_join = true;
            if (interaction and row.op == 0x4B and graphFadeReserve(graph, graph_index, spec.graph_party_ids)) has_fade_reserve = true;
            if (interaction and row.op == 0x4B and graphRecoveryJoin(graph, graph_index)) has_recovery_join = true;
            if (interaction and row.op == 0x2F and graphCurrencySwitch(graph, graph_index)) has_currency = true;
            if (!interaction and row.op == 0x2F and graphStorySwitch(graph, graph_index)) has_story_callback = true;
            if (!interaction and row.op == 0x40 and relocation != null and graphRelocationBody(data, row.pc, relocation.?)) has_relocation_body = true;
            if (interaction and row.op == 0x43 and args[0] == 2) has_shop = true;
            if (row.op == 0x4B and graphReserveTail(graph, graph_index, spec.graph_party_ids)) has_reserve = true;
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
                    if (!interaction and callbackScene(data[start..]) == .village_departure) {
                        if (route.world_entry != null or !std.mem.eql(u8, route.target.destination, "vi1_room_0")) return false;
                        try handoffs.append(allocator, route);
                        continue;
                    }
                    if (!interaction and callbackScene(data[start..]) == .soniere_escape) {
                        route.world_entry = null;
                        try handoffs.append(allocator, route);
                        continue;
                    }
                    if (!interaction and callbackScene(data[start..]) == .late_village_choice) {
                        if (!std.mem.eql(u8, args, &.{ 0xFA, 4, 1, 23, 24, 19 }) or
                            !std.mem.eql(u8, route.target.destination, "ve2_room_23")) return false;
                        try handoffs.append(allocator, route);
                        continue;
                    }
                    if (!interaction and callbackScene(data[start..]) == .dragon_grass) {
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
                    if (dragonCastleReturn(data[start..]) or callbackScene(data[start..]) == .qlon_release) {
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
                    try handoffs.appendSlice(allocator, &routes);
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
                    if (callbackScene(data[start..]) == .late_toran_departure and route.room == 1) {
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
                    (fortress_search and fortressProjection(callbackScene(data[start..])) and std.mem.eql(u8, args, &.{ 0xFC, 0, 8, 2, 46 })) or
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
                if (destination == spec.number and !(index == 22 and rocklandScript(data, spec.id, index, start)) and region.saradyTeaContinuation(data, start, row.pc) == null and callbackScene(data[start..]) != .siege_choice and callbackScene(data[start..]) != .fortress_recruit and callbackScene(data[start..]) != .lorimar_recruit and callbackScene(data[start..]) != .kirov_arrival and !terminalSelfAlign(data, instruction, interaction) and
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
        spec.kind = .local_choice_transition;
        spec.direct_warps = warps[0..entities.len];
        spec.graph_owners = owners[0..entities.len];
        spec.qualified_entities = programs[0..program_count];
        spec.graph_dialogue = true;
        spec.graph_motion = true;
        spec.scene_initializers = scene_inits;
        spec.staged_actors = staged_actors;
        spec.initializer_presentation = init_presentation;
        spec.graph_handoffs = handoffs.items;
        return true;
    }
    if (scenery_scene == .kwanda_resolution and (!has_choice or has_inherited_reply or has_chests or !has_scene_init or
        warp_count != 1 or warps[0] == null or warps[0].?.room != 16 or scene_inits[1].len != 2 or
        scene_inits[5].len != 2 or scene_inits[10].len != 2 or
        !std.mem.eql(u8, programs[0..program_count], &.{ 2, 4, 6, 7, 9 })))
        return BlockerTrace.reject(spec.trace, "kwanda_resolution_composition");
    if (teo_duel and (!has_choice or warp_count != 0 or has_scene_init or
        handoffs.items.len != @as(usize, if (spec.number == 0) 4 else 2) or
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
    if (milich_town and (!has_choice or !has_inherited_reply or camera_pushes != 16 or warp_count != 8 or program_count != 30))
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
        spec.founding_overnight = try hasToranIntruderMedia(io, allocator);
    }
    if (graph_scenery and callback_scene_room == null and scenery_scene != .kwanda_resolution and !kaku_boarding and !harbor_scene and !kalekka_gate and !customization and !teleport and !has_departure and !story_relocation and !simple_scene and !has_dock_upgrade and !capital_departure and !kirinji_reward) return BlockerTrace.reject(spec.trace, "scenery_composition");
    spec.kind = .local_choice_transition;
    spec.direct_warps = warps[0..entities.len];
    spec.graph_owners = owners[0..entities.len];
    spec.qualified_entities = programs[0..program_count];
    spec.graph_dialogue = true;
    if (has_cross_exit) spec.companion_cross = cross_exits;
    if (has_terminal_world) spec.world_exits = world_exits;
    if (has_point_exit) spec.point_exits = point_exits;
    if (has_scene_init) {
        spec.scene_initializers = scene_inits;
        spec.staged_actors = staged_actors;
        spec.initializer_presentation = init_presentation;
    }
    spec.camera_composition = camera_scene;
    spec.graph_milich_town = milich_town;
    if (simple_scene) spec.simple_composition = if (simple_service) .service else .dialogue;
    spec.graph_scenery = graph_scenery;
    spec.graph_customization = customization;
    spec.graph_teleport = teleport;
    spec.graph_motion = keyaki or rikon or motion or gregminster_inn or forest_map_room or castle_gate_composition or scenery_scene != null;
    spec.graph_scenery_scene = scenery_scene;
    spec.graph_closed_inn = closed_inn;
    spec.graph_keyaki = keyaki;
    spec.graph_departure = has_departure;
    spec.graph_crystal_gifts = crystal_gifts;
    spec.graph_counter = counter_room;
    spec.graph_temporary = has_temporary;
    spec.graph_recruit_effect = has_recruit_effect;
    spec.graph_reserve_growth = has_reserve_growth;
    spec.graph_chests = has_chests;
    spec.graph_staged_chest = staged_chest;
    spec.graph_rikon = rikon;
    spec.graph_currency_chest = currency_chest;
    spec.graph_money_chest = money_chest or (simple_scene and has_money_chest);
    spec.graph_party_departure = party_departure;
    spec.graph_recovery = recovery;
    spec.graph_relocation = if (story_relocation) relocation else null;
    spec.graph_fade_placement = has_fade_placement;
    spec.graph_town_recruit_scene = town_recruit_scene;
    spec.graph_audience = audience;
    spec.graph_town_performance = performance;
    spec.graph_party_reunion = party_reunion;
    spec.graph_harbor_briefing = has_harbor_briefing;
    spec.graph_dock_upgrade = has_dock_upgrade;
    spec.graph_manor_recruit = has_manor_recruit;
    spec.graph_palace_library = has_palace_library;
    spec.graph_mansion_reunion = has_mansion_reunion;
    spec.graph_night_inn = has_night_inn;
    spec.graph_manor_inn = has_manor_inn;
    spec.graph_kirinji_reward = kirinji_reward;
    spec.graph_kouan_rescue = kouan_rescue;
    spec.graph_mina_dance = mina_dance;
    spec.graph_hydra_return = hydra_return;
    spec.graph_hideout_raid = has_hideout_raid;
    spec.graph_castle_muster = has_castle_muster;
    spec.graph_capital_departure = capital_departure;
    spec.graph_later_castle = later_castle;
    spec.graph_founding_council = founding_council;
    if (founding_council) for (entries) |entry| {
        if (!std.mem.endsWith(u8, entry.path, "/VB5B3.BIN")) continue;
        const witness = try image.extract(io, allocator, entry.lba, entry.size);
        defer allocator.free(witness);
        if (!prisonGrantSource(witness, false)) return false;
        spec.founding_prison_grants = true;
        break;
    };
    spec.graph_checkpoint_departure = checkpoint_departure;
    spec.graph_flagged_scene = flagged_scene;
    spec.graph_ending_battle = ending_battle;
    spec.graph_final_court = final_court;
    spec.graph_warriors_house = warriors_house;
    spec.graph_toran_departure = toran_departure;
    spec.graph_dragon_return = dragon_return;
    spec.graph_castle_dock = castle_dock;
    spec.graph_late_toran_departure = late_toran_departure;
    spec.graph_ruined_dock = ruined_dock;
    spec.graph_ruined_capital = ruined_capital;
    spec.graph_alternate_dice = alternate_dice_room;
    spec.graph_hall_departure = hall_departure;
    spec.graph_late_village = callback_scene_room == .late_village_arrival;
    spec.graph_hermitage = hermitage;
    spec.graph_soniere_escape = soniere_escape;
    spec.graph_scouting = scouting;
    spec.graph_qlon = qlon;
    spec.graph_lorimar = lorimar;
    spec.graph_warriors = warriors;
    spec.graph_kirov = kirov;
    spec.graph_early_manor = early_manor;
    spec.graph_gallery_rehearsal = gallery;
    spec.graph_seek_back_exit = seek_back_exit;
    spec.graph_early_inn_visit = callback_scene_room == .inn_early_reply;
    spec.graph_forest_gate = callback_scene_room == .forest_gate;
    spec.graph_manor_departure = manor_departure;
    spec.graph_pannu_search = callback_scene_room == .pannu_search;
    spec.graph_kalekka_watch = callback_scene_room == .kalekka_watch;
    spec.graph_moravia_gates = moravia_gates;
    spec.graph_valeria_return = for (entities) |entity| {
        if (valeriaReturn(sourceTail(data, entity.stream_offsets[2]))) break true;
    } else false;
    spec.graph_battle_directory = battle_directory;
    spec.graph_track_battle_directory = track_battle_directory;
    spec.graph_linear_spatial_reply = linear_spatial_reply;
    spec.graph_placed_fade_recruit = placed_fade_recruit;
    spec.graph_recruit_conversation = recruit_conversation;
    spec.graph_ordinary_cast_scene = ordinary_cast_scene;
    spec.graph_guarded_choices = guarded_choices;
    spec.graph_guarded_challenge = guarded_challenge;
    spec.graph_seifu = seifu_room;
    spec.graph_castle_gate_reset = castle_gate_composition;
    spec.graph_gate = scenery_gate;
    spec.graph_gate_reset = gate_reset;
    spec.graph_count_join = count_join;
    spec.graph_count_reward = count_reward;
    spec.graph_handoffs = handoffs.items;
    return true;
}
