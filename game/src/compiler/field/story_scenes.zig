//! Campaign-specific scene detectors, story hooks, and source-pattern matchers.

const std = @import("std");
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const items = @import("../items.zig");
const region = @import("../region.zig");
const world_points = @import("../world_points.zig");
const wire = @import("../field_wire.zig");
const object = wire.object;
const array = wire.array;
const str = wire.str;
const integer = wire.integer;
const boolean = wire.boolean;
const storyFlag = wire.storyFlag;
const field_ast = @import("../field_ast.zig");
const tokens_mod = @import("../field_tokens.zig");
const speakerTokens = tokens_mod.speakerTokens;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const TermKind = pred_mod.TermKind;
const CoordinateAxis = pred_mod.CoordinateAxis;
const Predicate = pred_mod.Predicate;
const storyFlagTyped = pred_mod.storyFlagTyped;
const decodePredicate = pred_mod.decodePredicate;
const predicateValue = pred_mod.predicateValue;
const predicateRange = pred_mod.predicateRange;
const selectionTermsProjected = pred_mod.selectionTermsProjected;
const conditionTermFromValue = pred_mod.conditionTermFromValue;
const termFromValue = pred_mod.termFromValue;
const termsFromValues = pred_mod.termsFromValues;
const world_maps = @import("../world_maps.zig");
const common_mod = @import("common.zig");
const callbacks_mod = @import("callbacks.zig");
const last_item_id = common_mod.last_item_id;
const DirectWarp = common_mod.DirectWarp;
const WorldExit = common_mod.WorldExit;
const MenuTarget = common_mod.MenuTarget;
const SimpleInteraction = common_mod.SimpleInteraction;
const Compiled = common_mod.Compiled;
const TextRef = common_mod.TextRef;
const ReplyTiming = common_mod.ReplyTiming;
const RecruitLine = common_mod.RecruitLine;
const RecruitLines = common_mod.RecruitLines;
const ItemBindings = common_mod.ItemBindings;
const DialoguePool = common_mod.DialoguePool;
const Facility = common_mod.Facility;
const readU16 = common_mod.readU16;
const readU32 = common_mod.readU32;
const pointerAt = common_mod.pointerAt;
const sourceTail = common_mod.sourceTail;
const takeBytes = common_mod.takeBytes;
const callbackWords = common_mod.callbackWords;
const graphCallback = common_mod.graphCallback;
const reviewedWarpRequest = common_mod.reviewedWarpRequest;
const readTextRef = common_mod.readTextRef;
const takeRef = common_mod.takeRef;
const takeReplyTiming = common_mod.takeReplyTiming;
const appendReplyTiming = common_mod.appendReplyTiming;
const command = common_mod.command;
const commandWait = common_mod.commandWait;
const wireValue = common_mod.wireValue;
const put = common_mod.put;
const putDynamic = common_mod.putDynamic;
const add = common_mod.add;
const internBodyText = common_mod.internBodyText;
const bodyText = common_mod.bodyText;
const appendBoxDialogue = common_mod.appendBoxDialogue;
const finishChoiceProgram = common_mod.finishChoiceProgram;
const isDirectWarpPredicate = common_mod.isDirectWarpPredicate;
const gateInitializer = common_mod.gateInitializer;
const callbackScene = callbacks_mod.callbackScene;
const types_mod = @import("types.zig");
const RoomSpec = types_mod.RoomSpec;
const DiscoveredInteraction = types_mod.DiscoveredInteraction;
const Chest = types_mod.Chest;
const MoneyChest = types_mod.MoneyChest;
const CrystalGifts = types_mod.CrystalGifts;
const FloorMenuSource = types_mod.FloorMenuSource;
const BoatChoice = types_mod.BoatChoice;
const LocalChoice = types_mod.LocalChoice;
const RecruitOffer = types_mod.RecruitOffer;
const CountJoin = types_mod.CountJoin;
const SlotJoin = types_mod.SlotJoin;
const RecoveryArm = types_mod.RecoveryArm;
const RecoveryMenu = types_mod.RecoveryMenu;
const PartyDeparture = types_mod.PartyDeparture;
const FadePlacement = types_mod.FadePlacement;
const ServiceExtents = types_mod.ServiceExtents;
const TemporaryCast = types_mod.TemporaryCast;
const CounterMenu = types_mod.CounterMenu;
const GraphHandoff = types_mod.GraphHandoff;
const InitEffect = types_mod.InitEffect;
const InitEffects = types_mod.InitEffects;
const CameraTransfer = types_mod.CameraTransfer;
const DepartureSource = types_mod.DepartureSource;
const RecruitConversation = types_mod.RecruitConversation;
const OrdinaryCastScene = types_mod.OrdinaryCastScene;
const GuardedChoices = types_mod.GuardedChoices;
const SceneryScene = types_mod.SceneryScene;
const StagedChest = types_mod.StagedChest;
const SeifuSequence = types_mod.SeifuSequence;
const SeifuBattle = types_mod.SeifuBattle;
const FlaggedScene = types_mod.FlaggedScene;
const LinearSpatialReply = types_mod.LinearSpatialReply;
const CameraPush = types_mod.CameraPush;
const ShopCall = types_mod.ShopCall;
const SharedShopOffer = types_mod.SharedShopOffer;
const SharedShopEvent = types_mod.SharedShopEvent;
const SourceExtent = types_mod.SourceExtent;
const initializers_mod = @import("initializers.zig");
const sceneryStageSource = initializers_mod.sceneryStageSource;
const graphStageStream = initializers_mod.graphStageStream;
const wrappedSourceOnlyRequest = initializers_mod.wrappedSourceOnlyRequest;
const initializerActor = initializers_mod.initializerActor;
const sceneInitializerWithScenery = initializers_mod.sceneInitializerWithScenery;
const boundedAction = initializers_mod.boundedAction;
const queueActorTrack = initializers_mod.queueActorTrack;

pub fn teoDuelRoom(room: []const u8) bool {
    return std.mem.eql(u8, room, "vb7d_room_0") or std.mem.eql(u8, room, "vb7d_room_1");
}

pub fn teoDuelSource(data: []const u8, main_body: []const u8, number: u8, entries: []const catalog_reader.CatalogEntry) !bool {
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

pub fn destinationGrid(allocator: std.mem.Allocator, data: []const u8, room: u8) !?collision.Grid {
    const record = (try region.roomRecord(data, room)) orelse return null;
    const section = (try region.sectionOffset(data, record.section)) orelse return null;
    return try collision.loadGroundGrid(allocator, data, section);
}

pub fn directWarp(data: []const u8, main_body: []const u8, entity: region.Entity) error{ NotPlainEvent, UnsupportedPredicate, UnsupportedScript }!DirectWarp {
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
pub fn localWarpPrefix(raw: []const u8, main_body: []const u8) ?usize {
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

pub fn crossAreaSource(dirs: world_points.Directories, file: []const u8, point: u8) ?catalog_reader.CatalogEntry {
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

pub fn crossExitAlignment(allocator: std.mem.Allocator, grid: collision.Grid, data: []const u8, entity: region.Entity) !?collision.Point {
    return outsidePredicate(allocator, grid, (try decodePredicate(allocator, data, entity.stream_offsets[1])).terms);
}

pub fn outsidePredicate(allocator: std.mem.Allocator, grid: collision.Grid, terms: []const Term) !?collision.Point {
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

pub fn prefixedCrossExit(data: []const u8, main_body: []const u8, entity: region.Entity) ?struct { warp: DirectWarp, flag: ?[2]u8 } {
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

pub fn terminalWorldExit(data: []const u8, main_body: []const u8, entity: region.Entity) ?WorldExit {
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

pub fn terminalPointExit(data: []const u8, main_body: []const u8, entity: region.Entity) ?struct { operands: []const u8, delay: u8 } {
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

pub fn fixedDiceRoute(allocator: std.mem.Allocator, data: []const u8, entity: region.Entity, round: u8) !?DirectWarp {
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

pub fn alternateDiceProjection(data: []const u8, graph: region.FieldGraph) bool {
    const rows = graph.instructions;
    if (rows.len < 3 or rows[0].callback != .alternate_dice_setup or rows[1].callback != .alternate_dice_wait or
        !std.mem.eql(u8, rows[0].row.operands, &.{ 0x12, 3, 2, 0, 2 }) or
        !std.mem.eql(u8, rows[1].row.operands, &.{0x14}) or rows[0].end != rows[1].row.pc or rows[1].end != rows[2].row.pc) return false;
    return std.mem.startsWith(u8, data[rows[2].row.pc..], &.{ 3, 0, 12, 53, 0xFD }) or
        std.mem.startsWith(u8, data[rows[2].row.pc..], &.{ 0x29, 0xE9, 1, 3, 0xFC, 0x11, 0, 12, 51, 0xFD });
}

pub fn fortressChest(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xBB, 0x10, 0x29, 0xDC, 0x80, 0x49, 0x6D, 0x49, 0xFE, 2, 0x0C, 0x46, 0x0A, 5, 0x2F, 0x82, 0xFC, 0x43, 8, 0, 0xFD, 0xFC, 0xFD });
}

pub fn hallLocalPoint(warp: DirectWarp, destination: []const u8) bool {
    // Overlay slot 1 resolves the adjoining room, not a world-map entry.
    return warp.point == 1 and warp.room == 0 and warp.x == 51 and warp.y == 13 and
        std.mem.eql(u8, destination, "vi2_room_0");
}

pub fn discoveredInertProp(data: []const u8, entity: region.Entity) bool {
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

pub const chest_reward_tail = [_]u8{
    0x49, 0xFF, 0x02, 0x0C, 0x46, 0x0A, 5,
    0x2F, 0x82, 0xFC, 0x43, 8,    0,    0xFD,
    0xFC, 0xFD,
};

pub fn chestGuard(data: []const u8, entity: region.Entity) ?[2]u8 {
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
pub fn chestVectorExit(data: []const u8, main_body: []const u8, entity: region.Entity, scenery_count: usize) ?DirectWarp {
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

pub fn chestStoryProp(data: []const u8, entity: region.Entity, width: usize, height: usize) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        entity.x_half > 0 and entity.x_half < width and entity.y_half > 0 and entity.y_half < height and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        raw.len >= 4 and raw[0] == 9 and raw[2] != 0 and raw[3] == 0xFD;
}

pub fn discoveredMoneyChest(data: []const u8, entity: region.Entity) ?MoneyChest {
    const guard = chestGuard(data, entity) orelse return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 14 or !std.mem.startsWith(u8, raw, &.{ 9, guard[0], guard[1], 0x41, 0x74, 0x4C, 3 }) or
        !std.mem.eql(u8, raw[10..14], &.{ 2, 0x0C, 0x46, 0xFD })) return null;
    const amount = @as(i64, raw[7]) + @as(i64, raw[8]) * 100 + @as(i64, raw[9]) * 10000;
    return if (amount > 0) .{ .flag = guard, .amount = amount } else null;
}

pub fn chestRecruitGuard(data: []const u8, entity: region.Entity) ?u8 {
    if (entity.flags != 3 or entity.id == 0 or entity.id >= 108) return null;
    const id: u8 = @intCast(entity.id);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 0x11, id, 6 }) or
        guard.len < 5 or guard[0] != 0x14 or guard[1] != 0xFF or guard[2] == 0 or guard[3] != 5 or guard[4] != 6) return null;
    return id;
}

pub fn graphChestRecruit(data: []const u8, entity: region.Entity, graph: region.FieldGraph) bool {
    const id = chestRecruitGuard(data, entity) orelse return false;
    for (graph.instructions, 0..) |instruction, i| {
        if (instruction.row.op != 0x45 or i + 1 >= graph.instructions.len) continue;
        const track = graph.instructions[i + 1].row;
        if (instruction.row.operands[0] == id and instruction.end == track.pc and track.op == 0x32 and
            reviewedGraphMotion(track) and std.mem.startsWith(u8, data[graph.instructions[i + 1].end..], &.{ 0x33, 0x3A, track.operands[0], 0xFD })) return true;
    }
    return false;
}

// The two guarded interactions share a resident and a once-only mask.
// Check their complete grant and capacity branches, not just opcode 49.
pub fn crystalGiftRoom(data: []const u8, entities: []const region.Entity) ?CrystalGifts {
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

pub fn floorMenuSource(data: []const u8, entity: region.Entity) ?FloorMenuSource {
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

pub fn boatChoiceSource(data: []const u8, entity: region.Entity) ?BoatChoice {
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

pub fn kirinjiRewardRoom(data: []const u8, entities: []const region.Entity, scenery_count: u16) bool {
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

pub fn localChoiceSource(data: []const u8, entity: region.Entity) ?LocalChoice {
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

pub fn recruitLine(raw: *[]const u8, character: u8) ?RecruitLine {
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

pub fn recruitLines(raw: *[]const u8, character: u8) ?RecruitLines {
    var lines: RecruitLines = .{};
    while (recruitLine(raw, character)) |line| {
        if (lines.len == lines.entries.len) return null;
        lines.entries[lines.len] = line;
        lines.len += 1;
    }
    return if (lines.len != 0) lines else null;
}

pub fn recruitOfferSource(data: []const u8, entity: region.Entity) ?RecruitOffer {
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

pub fn graphCustomization(data: []const u8, graph: region.FieldGraph) ?Facility {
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

pub fn hasTeleportCallback(data: []const u8) !bool {
    const root = (try pointerAt(data, 0)) orelse return false;
    const table = (try pointerAt(data, root + 16)) orelse return false;
    const target = (try pointerAt(data, table + 12)) orelse return false;
    const signature = [_]u8{ 0xE8, 0xFF, 0xBD, 0x27, 0x14, 0, 0xBF, 0xAF, 0x10, 0, 0xB0, 0xAF, 0x21, 0x80, 0x80, 0, 0x1C, 0x80, 3, 0x3C, 0xC4, 0x9B, 0x63, 0x8C, 0x1B, 0x80, 2, 0x3C, 0, 0xA0, 0x42, 0x34 };
    return std.mem.startsWith(u8, data[target..], &signature);
}

pub fn graphHasTeleport(graph: region.FieldGraph, entity: region.Entity, data: []const u8) !bool {
    if (entity.id != 97) return false;
    for (graph.instructions) |instruction| {
        if (instruction.row.op == 0x43 and std.mem.eql(u8, instruction.row.operands, &.{ 0xFF, 3 }))
            return hasTeleportCallback(data);
    }
    return false;
}

pub fn graphHasInn(graph: region.FieldGraph) bool {
    for (graph.instructions) |instruction| {
        const row = instruction.row;
        if (row.op == 0x43 and row.operands[0] == 6) return true;
    }
    return false;
}

pub fn graphClosedInn(data: []const u8, entity: region.Entity) bool {
    // The reference replaces this terminal save-call reply with a
    // Hero-anchored closed-inn message. Other save calls are not omitted.
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return raw.len >= 12 and raw[0] == 0x17 and raw[1] < 0x40 and
        std.mem.startsWith(u8, raw[2..], &.{ 4, 1, 31, 2, 0x18, 0x46, 0x43, 7, 255, 0xFD });
}

pub fn graphStagedWarp(data: []const u8, main_body: []const u8, entity: region.Entity, scenery_count: u16) ?DirectWarp {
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

// Reward follows the party scene's Hero track and stages the same object
// as the initializer guarded by the reward's story write.
pub fn graphCountReward(data: []const u8, graph: region.FieldGraph, join: CountJoin, entities: []const region.Entity, count: usize) ?usize {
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

pub const required_recruit_party = [_]u8{ 2, 17, 20, 35, 67 };

// The reference emits an ordinary choice branch for the count result,
// then uses one compatibility party-selection request at both arms' join.
pub fn graphCountJoin(data: []const u8, entity: region.Entity, graph: region.FieldGraph, party_ids: []const ?[]const u8) ?CountJoin {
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
        result = .{ .callback = instruction.row.pc, .switch_pc = branch.row.pc, .control = branch.end + 9, .alternate = branch.end + 19, .join = join, .member = member };
    }
    return result;
}

pub fn greatForestGreeting(data: []const u8, start: usize) bool {
    return start == 0x348F4 and data.len >= 0x34941 and
        std.mem.eql(u8, &identity.sha256Hex(data[start..0x34941]), "e9e62dcb4d57b0cfe2ba06fd8ba62397d8821a6ecad9d8116d4e480076e04f80");
}

pub fn greatForestEntry(data: []const u8, main_body: []const u8, entities: []const region.Entity, room: []const u8) bool {
    if (!std.mem.eql(u8, room, "vb6_room_0") or entities.len != 10 or !wrappedSourceOnlyRequest(data, entities[6], room)) return false;
    const greeting = entities[7];
    return greeting.flags == 3 and greeting.id == 136 and
        std.mem.startsWith(u8, sourceTail(data, greeting.stream_offsets[1]), &.{ 0x0B, 30, 36, 0x0C, 37, 37, 7, 15, 8, 8, 15, 0x10, 6 }) and
        greatForestGreeting(data, greeting.stream_offsets[2] orelse return false) and
        std.mem.startsWith(u8, sourceTail(data, entities[0].stream_offsets[2]), &.{ 0x41, 0x6C, 3, 1, 3, 30, 0xFD }) and
        (catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x6C) catch return false) == 0x0445 and
        std.mem.startsWith(u8, sourceTail(data, entities[1].stream_offsets[2]), &.{ 9, 39, 16, 3, 0xFB, 1, 86, 85, 0xFD });
}

// This projection keeps the loaded bit and join, not the temporary cast.
// Slot zero is the first section binding, not a global character index.
pub fn graphSlotJoin(data: []const u8, section: usize, entity: region.Entity, graph: region.FieldGraph, cast: ?TemporaryCast) ?SlotJoin {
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

pub fn graphRecoveryMenu(data: []const u8, graph: region.FieldGraph) ?RecoveryMenu {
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

// Match the recruit update and the full descriptor cleanup before a
// party removal; mode 2 and the actor copies are not emitted by Python.
pub fn graphPartyDeparture(data: []const u8, entity: region.Entity, graph: region.FieldGraph, party_ids: []const ?[]const u8) ?PartyDeparture {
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

pub fn graphStoryClearExit(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 0 and entity.id == 0 and entity.stream_offsets[0] == null and
        isDirectWarpPredicate(sourceTail(data, entity.stream_offsets[1])) and
        raw.len >= 8 and raw[0] == 0x29 and raw[2] != 0 and raw[3] == 3 and raw[4] < 0x80 and raw[7] == 0xFD;
}

// Two reciprocal scenery swaps bracket a Hero placement. Only the
// source operations inside these verified fade blocks may be projected out.
pub fn graphFadePlacement(data: []const u8, graph: region.FieldGraph, count: usize, width: usize, height: usize) ?FadePlacement {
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

pub fn graphResetExit(data: []const u8, entity: region.Entity) ?[]const u8 {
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

pub fn graphCurrencySwitch(graph: region.FieldGraph, i: usize) bool {
    const rows = graph.instructions;
    if (i == 0 or i >= rows.len) return false;
    const call = rows[i - 1];
    const branch = rows[i];
    return call.callback == .currency and call.row.operands.len == 2 and call.row.operands[1] != 0 and call.end == branch.row.pc and
        branch.row.op == 0x2F and branch.row.operands.len != 0 and branch.row.operands[0] == 2 and branch.successors.len == 2 and branch.end == branch.successors[0];
}

pub fn graphStorySwitch(graph: region.FieldGraph, i: usize) bool {
    if (i == 0 or i >= graph.instructions.len) return false;
    const call = graph.instructions[i - 1];
    const branch = graph.instructions[i];
    return call.callback == .story_mask and call.row.operands.len == 3 and call.row.operands[2] != 0 and call.end == branch.row.pc and
        branch.row.op == 0x2F and branch.row.operands.len != 0 and branch.row.operands[0] == 2 and branch.successors.len == 2 and branch.end == branch.successors[0];
}

pub fn graphCurrencyCharge(graph: region.FieldGraph, i: usize) bool {
    if (i < 2 or !graphCurrencySwitch(graph, i - 1)) return false;
    const row = graph.instructions[i].row;
    const branch = graph.instructions[i - 1];
    return branch.end == row.pc and row.op == 0x4C and
        std.mem.eql(u8, row.operands, &.{ 1, graph.instructions[i - 2].row.operands[1] });
}

pub fn graphSavePoint(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x46, 0x43, 7, 0xFF, 0xFD });
}

pub fn simpleSavePoint(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        (std.mem.startsWith(u8, raw, &.{ 0x43, 7, 0xFF, 0xFD }) or
            std.mem.startsWith(u8, raw, &.{ 0x46, 0x43, 7, 0xFF, 0xFD }));
}

pub fn mansionSavePoint(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, raw, &.{ 0x17, 0x80, 0x12, 1, 8, 4, 1, 2, 2, 0x18, 0x46, 0x43, 7, 0xFF, 0xFD });
}

pub fn graphInventoryCast(graph: region.FieldGraph, party_ids: []const ?[]const u8, allow_story_prefix: bool) ?TemporaryCast {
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

pub fn graphTemporaryCast(graph: region.FieldGraph, party_ids: []const ?[]const u8, width: usize, height: usize) ?TemporaryCast {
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

pub fn graphCounterMenu(data: []const u8, entity: region.Entity) ?CounterMenu {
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

pub fn graphCoordinateReply(data: []const u8, entity: region.Entity) bool {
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

pub fn graphPartyProxy(data: []const u8, entity: region.Entity) bool {
    if (entity.flags != 0x802 or entity.id != 0) return false;
    const cls = sourceTail(data, entity.stream_offsets[0]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return cls.len >= 5 and cls[0] == 0x10 and cls[1] != 0 and
        std.mem.eql(u8, cls[2..5], &.{ 0x0F, cls[1], 6 }) and
        std.mem.startsWith(u8, guard, &.{ 0x10, cls[1], 0x0F, cls[1], 5, 6 }) and
        raw.len >= 7 and raw[0] == 0x0B and std.mem.eql(u8, raw[2..7], &.{ 0x12, 0, cls[1], 0x1C, 0 });
}

pub fn graphRecruitServiceProxy(data: []const u8, entity: region.Entity) bool {
    if (entity.flags != 0x802 or entity.id != 0) return false;
    const cls = sourceTail(data, entity.stream_offsets[0]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return cls.len >= 3 and cls[0] == 0x10 and cls[1] != 0 and cls[2] == 6 and
        std.mem.startsWith(u8, guard, &.{ 0x10, cls[1], 5, 6 }) and raw.len >= 4 and
        std.mem.startsWith(u8, raw, &.{ 0x43, 0x80 }) and raw[3] == 0xFD;
}

pub fn warriorsHouse(data: []const u8, entities: []const region.Entity) bool {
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

pub fn graphBathhouse(data: []const u8, entity: region.Entity) bool {
    if (entity.id != 95 or entity.flags & 1 == 0) return false;
    const cls = sourceTail(data, entity.stream_offsets[0]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return std.mem.startsWith(u8, cls, &.{ 0x10, 95, 0x0F, 95, 6 }) and raw.len >= 12 and raw[0] == 0x0B and
        std.mem.eql(u8, raw[2..7], &.{ 0x12, 0, 95, 0x1C, 0 }) and
        std.mem.eql(u8, raw[9..12], &.{ 2, 0x0C, 0xFD });
}

pub fn graphCeremonyReturn(data: []const u8, pc: usize) bool {
    return (pc >= 6 and std.mem.startsWith(u8, data[pc - 6 ..], &.{ 0x42, 0x14, 0x0A, 0x0F, 0x41, 8, 3, 0xFC })) or
        (pc >= 7 and std.mem.startsWith(u8, data[pc - 7 ..], &.{ 0x42, 0x14, 0x24, 0x0A, 0x0F, 0x41, 8, 3, 0xFC }));
}

pub fn graphCounterReturn(data: []const u8, pc: usize) bool {
    return pc >= 7 and std.mem.startsWith(u8, data[pc - 7 ..], &.{9}) and
        std.mem.startsWith(u8, data[pc - 4 ..], &.{ 0x41, 2, 0x42, 0x14, 3, 0xFC });
}

pub fn vz1DelayCallback(data: []const u8, index: u8) bool {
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

pub fn vz1DelayOnlyRoom(data: []const u8, main_body: []const u8, entities: []const region.Entity) bool {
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

pub fn graphServiceExtent(data: []const u8, main: []const u8, index: u8) ?SourceExtent {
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

pub fn graphOverlayFacility(data: []const u8, main: []const u8, index: u8, extents: ServiceExtents) ?[]const u8 {
    const extent = graphServiceExtent(data, main, index) orelse return null;
    inline for (.{ "storage", "tablet", "library" }) |name| {
        if (@field(extents, name)) |expected| {
            if (extent.lba == expected.lba and extent.size == expected.size) return name;
        }
    }
    return null;
}

pub fn graphTerminalReplyCallback(data: []const u8, index: u8) bool {
    const callback = (graphCallback(data, index) catch return false) orelse return false;
    const address_load = readU32(data, callback + 4) catch return false;
    return address_load >> 16 == 0x2442 and
        callbackWords(data, callback, &.{0x3C028005}) and
        callbackWords(data, callback + 8, &.{ 0xAC820494, 0x34020003, 0xA08204E0, 0xAC800498, 0x03E00008, 0x2402FFFF });
}

pub fn graphCounterCallback(data: []const u8, index: u8) bool {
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

pub fn graphContinuationCallback(data: []const u8, index: u8, slot: u16) bool {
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

pub fn graphHeroChoiceCallback(data: []const u8, index: u8) bool {
    const callback = (graphCallback(data, index) catch return false) orelse return false;
    return callbackWords(data, callback + 18 * 4, &.{0x244200C4}) and graphContinuationCallback(data, index, 0);
}

pub fn graphHeroChoiceTrack(args: []const u8) bool {
    return std.mem.eql(u8, args, &.{ 0x80, 1, 1, 2, 0, 5 }) or
        std.mem.eql(u8, args, &.{ 0x80, 1, 1, 5 }) or std.mem.eql(u8, args, &.{ 0x80, 1, 2, 5 });
}

pub fn rikonHarbor(data: []const u8, entities: []const region.Entity) bool {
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

// A plain reply cannot move its speaker into range. Keep the population
// record, but do not publish a program for this bounded unplaced reply.
pub fn sourceOnlyStagedReply(data: []const u8, entities: []const region.Entity, host: usize) bool {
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

/// Resolve the slot against the full constructor order, including inactive
/// reservations. Keep the first pump's effects in source order.
pub fn sceneInitializer(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, entities: []const region.Entity, entity: region.Entity, width: usize, height: usize) !?InitEffects {
    return sceneInitializerWithScenery(allocator, data, main_body, entities, entity, width, height, null, false);
}

pub fn gregminsterMusterSelector(data: []const u8) bool {
    return ((graphCallback(data, 7) catch return false) orelse return false) == 0x7C and
        callbackWords(data, 0x90, &.{ 0x244200E8, 0xAC820498, 0x8C621BC4, 0, 0x8C420048, 0, 0x0040F809, 0x3404005C }) and
        callbackWords(data, 0x230, &.{ 0x3C058005, 0x24A52B60, 0x0040F809 });
}

pub fn keyakiInnSource(data: []const u8, entities: []const region.Entity) bool {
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

pub fn cameraTransferSource(data: []const u8, entity: region.Entity) ?struct { delay: u8, flag: [2]u8, warp: DirectWarp, guarded: bool } {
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

pub fn compileCameraTransfer(allocator: std.mem.Allocator, transfer: CameraTransfer, id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands = array(allocator);
    try appendReplyTiming(allocator, &commands, .{ .ticks = transfer.delay });
    if (transfer.pan) |pan| {
        var camera = try command(allocator, "pan");
        try put(allocator, &camera, "dx", integer(pan.dx));
        try put(allocator, &camera, "dy", integer(pan.dy));
        try put(allocator, &camera, "updates", integer(pan.updates));
        var wait = try commandWait(allocator, "pan");
        try put(allocator, &wait, "id", try str(allocator, "pan"));
        try put(allocator, &camera, "wait", .{ .object = wait });
        try add(allocator, &commands, .{ .object = camera });
    }
    try appendReplyTiming(allocator, &commands, .{ .ticks = transfer.delay });
    var flag = try command(allocator, "story_or");
    try put(allocator, &flag, "flag", try storyFlag(allocator, transfer.flag[0], transfer.flag[1]));
    try add(allocator, &commands, .{ .object = flag });
    if (transfer.pan == null) {
        var jump = try command(allocator, "jump");
        try put(allocator, &jump, "target", integer(@as(i64, @intCast(commands.items.len)) + 2));
        try add(allocator, &commands, .{ .object = jump });
        try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
    }
    var transition = try command(allocator, "room_transition");
    try put(allocator, &transition, "destination", try str(allocator, transfer.target.destination));
    try put(allocator, &transition, "x", integer(transfer.target.spawn.x));
    try put(allocator, &transition, "y", integer(transfer.target.spawn.y));
    if (transfer.pan == null) try put(allocator, &transition, "world_point", integer(transfer.point));
    try add(allocator, &commands, .{ .object = transition });
    var anchors = array(allocator);
    return finishChoiceProgram(allocator, try str(allocator, id), transfer.entity, "none", conditions, selection, commands, &anchors);
}

// The question loop is shared by the council scenes. Require a reachable
// back-edge and three distinct two-way prompts, not just a dialogue count.
pub fn graphCouncil(graph: region.FieldGraph) bool {
    var prompts: usize = 0;
    var back: bool = false;
    for (graph.instructions) |instruction| {
        if (instruction.row.op == 0x2F and instruction.successors.len == 2) prompts += 1;
        if (instruction.row.op == 0x2D and std.mem.eql(u8, instruction.row.operands, &.{0xF9}) and
            instruction.successors.len == 1 and instruction.successors[0] < instruction.row.pc) back = true;
    }
    return prompts == 3 and back and graph.instructions.len != 0 and graph.instructions[0].row.op == 0x10;
}

pub fn isCouncilDismissal(data: []const u8, pc: usize) bool {
    return pc >= 3 and data[pc - 3] == 9 and
        std.mem.startsWith(u8, data[pc..], &.{ 0x20, 0xFF, 0x46, 0x0A, 0x0F, 0x41, 0x4D, 0x24, 0x0A, 0x0A, 3 });
}

pub fn councilSentinelAlignment(data: []const u8, instruction: region.FieldInstruction) bool {
    const pc = instruction.row.pc;
    const prelude = &.{ 0x20, 0xFF, 0x46, 0x0A, 0x0F, 0x41, 0x4D, 0x24, 0x0A, 0x0A };
    return pc >= prelude.len and instruction.successors.len == 0 and
        std.mem.startsWith(u8, data[pc..], &.{ 3, 0, 0xFF, 0xFF, 0xFD }) and
        std.mem.eql(u8, data[pc - prelude.len .. pc], prelude);
}

pub fn councilRoomSixReset(data: []const u8, instruction: region.FieldInstruction) bool {
    const pc = instruction.row.pc;
    return instruction.row.op == 3 and instruction.successors.len == 0 and pc >= 8 and
        std.mem.startsWith(u8, data[pc - 8 ..], &.{ 2, 0x0C, 9, 32, 1, 0x24, 0x0A, 15, 3, 6, 0xFF, 0xFF, 0xFD });
}

pub fn laterCastleCouncil(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.stream_offsets[0] != null and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 256)], &.{ 0x2F, 0x82, 0xFC, 0x20, 0xFF, 9, 29, 4, 3, 0xFA, 7, 2, 0, 0, 0, 0xFC }) != null;
}

pub fn antidoteMusterSite(data: []const u8, pc: usize, a: usize, b: usize) bool {
    const prefix = &.{ 0x20, 0xFF, 0x1F, 0xFF, 35, 0x4A, 0, 35, 0x1F, 0xFF, 17, 0x4A, 0, 17 };
    return (pc >= a and std.mem.startsWith(u8, data[pc - a ..], prefix)) or
        (pc >= b and std.mem.startsWith(u8, data[pc - b ..], prefix));
}

pub fn kasumiCastleBriefing(data: []const u8, start: usize) bool {
    const raw = data[start..];
    return std.mem.startsWith(u8, raw, &.{ 0x29, 0xE9, 64, 0x41, 0x50, 9, 0xE7, 64, 0x20, 0xFF }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 256)], &.{ 0x4B, 0, 23, 37 }) != null;
}

pub fn laterCastleSelector(data: []const u8, index: u8) bool {
    if (index != 44) return false;
    const root = (pointerAt(data, 0) catch return false) orelse return false;
    const imports = (pointerAt(data, root + 16) catch return false) orelse return false;
    const callback = (pointerAt(data, imports + 44 * 4) catch return false) orelse return false;
    return callbackWords(data, callback + 0x18, &.{ 0xAC820498, 0x8C621BC4, 0, 0x8C420048, 0, 0x0040F809, 0x3404005C });
}

pub fn laterCastleSetupGuard(guard: []const u8) bool {
    if (guard.len < 3 or (guard[0] != 7 and guard[0] != 8)) return false;
    return switch (guard[1]) {
        0xC2...0xC8, 0xCE, 0xD6, 0xE6...0xE8 => true,
        else => false,
    };
}

pub fn laterCastleSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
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
pub fn foundingSourceOnlyInitializer(data: []const u8, index: usize, entity: region.Entity) bool {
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

pub fn addFoundingAuthored(allocator: std.mem.Allocator, data: []const u8, section: usize, spec: RoomSpec, schema: []const u8, init_order: usize, dialogue: *DialoguePool, anchors: *std.json.Array, population: *std.json.Array, pop_programs: *std.json.Array, programs: *std.json.Array, story_indices: *[256]bool) !void {
    for ([_]bool{ spec.founding_overnight, spec.founding_prison_grants }, [_][]const u8{ "overnight", "rescue_council" }, 0..) |enabled, suffix, variant| {
        if (!enabled) continue;
        const rest = variant == 0;
        const index = population.items.len;
        const id = try str(allocator, try std.fmt.allocPrint(allocator, "{s}_{s}", .{ spec.id, suffix }));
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
        var found = object(allocator);
        if (rest) {
            var grid = try collision.loadGroundGrid(allocator, data, section);
            defer grid.deinit(allocator);
            for ([_]u8{ 28, 30 }) |y| {
                const xy = grid.nearestWalkable(10, y) orelse return error.UnsupportedRoom;
                if (xy.x != 80 or xy.y != @as(i64, y) * 8) return error.UnsupportedRoom;
            }
            var position = object(allocator);
            try put(allocator, &position, "source_x", integer(10));
            try put(allocator, &position, "source_y", integer(28));
            try put(allocator, &position, "x", integer(80));
            try put(allocator, &position, "y", integer(224));
            try put(allocator, &position, "placement", .{ .string = "placed" });
            try put(allocator, &found, "id", null);
            try put(allocator, &found, "source_order", null);
            try put(allocator, &found, "record_role", .{ .string = "event" });
            try put(allocator, &found, "position", .{ .object = position });
            try put(allocator, &found, "population_candidate", boolean(false));
            for ([_][]const u8{ "source_character_id", "resource_id", "resource_domain" }) |key| try putDynamic(allocator, &found, key, null);
            try put(allocator, &found, "classification", try predicateValue(allocator, .{ .present = true, .terms = &conditions }));
        } else {
            found = try population.items[42].object.clone(allocator);
        }
        try put(allocator, &found, "id", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_trigger", .{id.string})));
        try put(allocator, &found, "source_order", integer(@intCast(index)));
        try put(allocator, &found, "event_selection", try predicateValue(allocator, .{ .present = true, .terms = try terms.toOwnedSlice(allocator) }));
        try put(allocator, &found, "trigger", .{ .string = if (rest) "interaction" else "initialization" });
        try put(allocator, &found, "initialization_order", if (rest) .null else integer(@intCast(init_order)));
        var reference = object(allocator);
        try put(allocator, &reference, "reference", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_authored", .{id.string})));
        try put(allocator, &reference, "status", .{ .string = "resolved" });
        try put(allocator, &reference, "program_id", id);
        try put(allocator, &found, "event", .{ .object = reference });
        try add(allocator, population, .{ .object = found });
        var cmds = array(allocator);
        if (rest) {
            try authoredDialogue(allocator, dialogue, spec.id, id, &.{"Rest for the night?"}, false, &cmds, anchors);
            try authoredDialogue(allocator, dialogue, spec.id, id, &.{ "Rest now", "Later" }, true, &cmds, anchors);
            const branch = cmds.items.len;
            var choice = try command(allocator, "branch_choice");
            try put(allocator, &choice, "target", integer(0));
            try add(allocator, &cmds, .{ .object = choice });
            try appendFade(allocator, &cmds, true);
            try add(allocator, &cmds, .{ .object = try command(allocator, "party_restore") });
            for ([_]u8{ 19, 15 }, [_]u8{ 128, 2 }) |flag, mask| {
                var write = try command(allocator, "story_or");
                try put(allocator, &write, "flag", try storyFlag(allocator, flag, mask));
                try add(allocator, &cmds, .{ .object = write });
            }
            try appendFade(allocator, &cmds, false);
            try put(allocator, &cmds.items[branch], "target", integer(@intCast(cmds.items.len)));
            try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
        } else {
            cmds = for (programs.items) |resolved| {
                if (resolved.object.get("entity").?.integer == 42) break resolved.object.get("commands").?.array;
            } else return error.UnsupportedScript;
        }
        var no_anchors = array(allocator);
        var program = (try finishChoiceProgram(allocator, id, index, if (rest) "interaction" else "none", &conditions, &.{}, cmds, &no_anchors)).program;
        if (!rest) program.object.getPtr("entry").?.* = .{ .string = "initialization" };
        try add(allocator, programs, program);
        var link = object(allocator);
        try put(allocator, &link, "id", id);
        try put(allocator, &link, "namespace", .{ .string = schema });
        try put(allocator, &link, "content_id", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_field_events", .{spec.id})));
        try add(allocator, pop_programs, .{ .object = link });
    }
}

pub fn prisonGrantSource(data: []const u8, later: bool) bool {
    const sites: [4]usize = if (later) .{ 0x3C800, 0x3C851, 0x3C868, 0x3C8C5 } else .{ 0x2EC58, 0x2ECAB, 0x2ECC4, 0x2ED21 };
    for (sites, [_][]const u8{ &.{ 9, 230, 64 }, &.{ 0x50, 0, 0x5A }, &.{ 9, 230, 128 }, &.{ 0x50, 0, 0x57 } }) |pc, bytes| {
        if (!std.mem.startsWith(u8, sourceTail(data, pc), bytes)) return false;
    }
    return true;
}

pub fn addCastleRescue(allocator: std.mem.Allocator, data: []const u8, room: []const u8, schema: []const u8, bodies: *std.json.Array, anchors: *std.json.Array, actors: *std.json.Array, content_actors: *std.json.Array, population: *std.json.Array, pop_programs: *std.json.Array, programs: *std.json.Array, story_indices: *[256]bool) !void {
    // The reference adds an explicitly authored rescue overlay to these
    // rooms. Keep it separate from the decoded resident scripts.
    const founding = std.mem.eql(u8, room, "vb5a2_room_0");
    if (!founding and !prisonGrantSource(data, std.mem.eql(u8, room, "vb5c4_room_0"))) return error.UnsupportedScript;
    const council_entity: i64 = if (founding) 38 else 12;
    if (population.items.len <= council_entity) return error.UnsupportedRoom;
    const resident = population.items[@intCast(council_entity)].object;
    const advisor = for (actors.items) |actor| {
        if (actor.object.get("entity").?.integer == council_entity) break actor.object;
    } else return error.ArtClipMissing;
    const actor_id = if (founding) advisor.get("id").? else try str(allocator, try std.fmt.allocPrint(allocator, "{s}_rescue_advisor", .{room}));
    const resource = try str(allocator, try std.fmt.allocPrint(allocator, "{s}_field_events", .{room}));
    for ([_][]const u8{ "rescue_briefing", "prison_orders", "rescue_party" }, [_]u8{ 194, 195, 230 }, [_]u8{ 1, 8, 64 }, [_]u8{ 230, 230, 195 }, [_]u8{ 64, 128, 8 }, 0..) |suffix, required, mask, completed, blocked, step| {
        if (founding and step == 2) break;
        const expanded_advisor = !founding and step == 0;
        const index = population.items.len;
        const id = try str(allocator, try std.fmt.allocPrint(allocator, "{s}_{s}", .{ room, suffix }));
        var conditions = array(allocator);
        for ([_]u8{ required, completed }, [_]u8{ mask, blocked }, [_][]const u8{ "story_mask_set", "story_mask_clear" }) |flag, bits, kind| {
            var condition = try command(allocator, kind);
            try put(allocator, &condition, "flag", try storyFlag(allocator, flag, bits));
            try add(allocator, &conditions, .{ .object = condition });
            story_indices[flag] = true;
        }
        var event_selection = array(allocator);
        for (conditions.items) |term| try add(allocator, &event_selection, term);
        try add(allocator, &event_selection, .{ .object = try command(allocator, "interaction") });
        var classification: Predicate = .{ .present = false, .terms = &.{} };
        if (expanded_advisor) {
            var typed_terms: std.ArrayList(Term) = .empty;
            try typed_terms.append(allocator, try conditionTermFromValue(conditions.items[0]));
            try typed_terms.append(allocator, .{ .kind = .story_mask_clear, .flag = try storyFlagTyped(allocator, 230, 128) });
            classification = .{ .present = true, .terms = try typed_terms.toOwnedSlice(allocator) };
            var actor = object(allocator);
            try put(allocator, &actor, "id", actor_id);
            try put(allocator, &actor, "entity", integer(@intCast(index)));
            try put(allocator, &actor, "facing", advisor.get("facing").?);
            try put(allocator, &actor, "poses", advisor.get("poses").?);
            try add(allocator, actors, .{ .object = actor });
            var ir_actor = object(allocator);
            try put(allocator, &ir_actor, "id", actor_id);
            try add(allocator, content_actors, .{ .object = ir_actor });
        }
        var position = object(allocator);
        try put(allocator, &position, "source_x", integer(if (expanded_advisor) 58 else 0));
        try put(allocator, &position, "source_y", integer(if (expanded_advisor) 19 else 0));
        try put(allocator, &position, "x", integer(if (expanded_advisor) 464 else 0));
        try put(allocator, &position, "y", integer(if (expanded_advisor) 152 else 0));
        try put(allocator, &position, "placement", try str(allocator, if (expanded_advisor) "placed" else "not_applicable"));
        var event = object(allocator);
        try put(allocator, &event, "id", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_trigger", .{id.string})));
        try put(allocator, &event, "source_order", integer(@intCast(index)));
        try put(allocator, &event, "record_role", try str(allocator, if (expanded_advisor) "character" else "event"));
        try put(allocator, &event, "position", .{ .object = position });
        try put(allocator, &event, "population_candidate", boolean(expanded_advisor));
        for ([_][]const u8{ "source_character_id", "resource_id", "resource_domain" }) |key| {
            try putDynamic(allocator, &event, key, if (expanded_advisor) resident.get(key).? else .null);
        }
        try put(allocator, &event, "classification", try predicateValue(allocator, classification));
        var typed_selection: std.ArrayList(Term) = .empty;
        for (event_selection.items) |item| try typed_selection.append(allocator, try termFromValue(item));
        try put(allocator, &event, "event_selection", try predicateValue(allocator, .{ .present = true, .terms = try typed_selection.toOwnedSlice(allocator) }));
        try put(allocator, &event, "trigger", try str(allocator, "interaction"));
        try put(allocator, &event, "initialization_order", null);
        var reference = object(allocator);
        try put(allocator, &reference, "reference", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_authored", .{id.string})));
        try put(allocator, &reference, "status", try str(allocator, "resolved"));
        try put(allocator, &reference, "program_id", id);
        try put(allocator, &event, "event", .{ .object = reference });
        try add(allocator, population, .{ .object = event });

        var cmds = array(allocator);
        if (step == 2) {
            try add(allocator, &cmds, .{ .object = try command(allocator, "party_select") });
        } else {
            const lines = if (step == 0) "Take my letter to Antei.\nKimberly and Tesla can help us\nget inside Soniere Prison." else "The forged orders are ready.\nShow them to the prison guard.";
            for ([_][]const u8{ lines, "Make room for the papers,\nthen come see me again." }, 0..) |line, branch| {
                var tokens = array(allocator);
                for (line) |c| {
                    var glyph = try command(allocator, if (c == '\n') "newline" else "glyph");
                    if (c != '\n') try put(allocator, &glyph, "text", try str(allocator, &.{c}));
                    try add(allocator, &tokens, .{ .object = glyph });
                }
                const text_id = try internBodyText(allocator, bodies, room, .{ .array = tokens });
                const at = cmds.items.len;
                try appendBoxDialogue(allocator, &cmds, anchors, id, text_id, null, null);
                try put(allocator, &cmds.items[at], "actor", actor_id);
                try put(allocator, &anchors.items[anchors.items.len - 1], "actor", actor_id);
                if (branch == 0) {
                    const inventory: field_ast.InventoryEdit = .{
                        .give = if (step == 0) "mathiu_s_letter__source_90" else "fake_orders",
                        .failure_target = @intCast(cmds.items.len + 3),
                    };
                    var grant = try command(allocator, "shared_inventory_edit");
                    try put(allocator, &grant, "inventory", inventory);
                    try add(allocator, &cmds, .{ .object = grant });
                    var complete = try command(allocator, "story_or");
                    try put(allocator, &complete, "flag", conditions.items[1].object.get("flag").?);
                    try add(allocator, &cmds, .{ .object = complete });
                    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
                }
            }
        }
        try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
        var no_anchors = array(allocator);
        var program = (try finishChoiceProgram(allocator, id, index, "interaction", try termsFromValues(allocator, conditions.items), &.{}, cmds, &no_anchors)).program;
        if (expanded_advisor) {
            try put(allocator, &program.object, "owner_actor", actor_id);
        } else {
            var owners = array(allocator);
            try add(allocator, &owners, actor_id);
            try put(allocator, &program.object, "owner_actors", .{ .array = owners });
        }
        try add(allocator, programs, program);
        var link = object(allocator);
        try put(allocator, &link, "id", id);
        try put(allocator, &link, "namespace", try str(allocator, schema));
        try put(allocator, &link, "content_id", resource);
        try add(allocator, pop_programs, .{ .object = link });
    }
}

pub fn graphDepartureSource(data: []const u8, entity: region.Entity, scenery_count: usize) ?DepartureSource {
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

pub fn hasDepartureStage(data: []const u8, entities: []const region.Entity, count: usize, departure: DepartureSource) bool {
    for (entities) |entity| {
        const stages = graphStageStream(data, entity, count) orelse continue;
        if (std.mem.eql(u8, stages, &.{ 0x0F, departure.scenery }) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x11, departure.recruit, 6 })) return true;
    }
    return false;
}

pub fn appendGraphAlignment(allocator: std.mem.Allocator, cmds: *std.json.Array, point: collision.Point) !void {
    var align_cmd = try command(allocator, "align_hero");
    try put(allocator, &align_cmd, "x", integer(point.x));
    try put(allocator, &align_cmd, "y", integer(point.y));
    var wait = try commandWait(allocator, "alignment");
    try put(allocator, &wait, "id", try str(allocator, "alignment"));
    try put(allocator, &align_cmd, "wait", .{ .object = wait });
    try add(allocator, cmds, .{ .object = align_cmd });
}

pub fn graphOptionalGame(data: []const u8, entity: region.Entity) ?[]const u8 {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const id = std.math.cast(u8, entity.id) orelse return null;
    if (entity.id == 0 or entity.flags & 1 == 0 or raw.len < 17 or raw[0] != 0x0B or
        !std.mem.eql(u8, raw[2..7], &.{ 0x12, 0, id, 0x1C, 0 }) or
        !std.mem.eql(u8, raw[9..15], &.{ 2, 0x0C, 0x46, 0x24, 0x47, 0xFF }) or raw[16] != 0xFD) return null;
    return switch (raw[15]) {
        0x0B => "cup_game",
        0x0F => "card_game",
        else => null,
    };
}

pub fn graphGuardedGift(data: []const u8, entity: region.Entity) bool {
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

pub fn sameGraphTransition(a: std.json.Value, b: std.json.Value) bool {
    const a_entry = a.object.get("world_entry");
    const b_entry = b.object.get("world_entry");
    if (a_entry != null and b_entry != null) {
        if (!std.mem.eql(u8, a_entry.?.string, b_entry.?.string)) return false;
    } else if (a_entry != null or b_entry != null) return false;
    return std.mem.eql(u8, a.object.get("destination").?.string, b.object.get("destination").?.string) and
        a.object.get("x").?.integer == b.object.get("x").?.integer and a.object.get("y").?.integer == b.object.get("y").?.integer and
        (if (a.object.get("world_point")) |p| p.integer else null) == (if (b.object.get("world_point")) |p| p.integer else null);
}

pub fn graphBranchesForward(programs: []const std.json.Value) bool {
    for (programs) |program| {
        const cmds = program.object.get("commands").?.array.items;
        for (cmds, 0..) |cmd, i| {
            for ([_][]const u8{ "target", "escape_target", "defeat_target", "failure_target" }) |key| {
                if (cmd.object.get(key)) |target| {
                    if (target == .integer and target.integer <= i) return false;
                }
            }
            if (cmd.object.get("targets")) |targets| {
                for (targets.array.items) |target| if (target.integer <= i) return false;
            }
            if (cmd.object.get("inventory")) |inventory| {
                if (inventory.object.get("failure_target")) |target| if (target.integer <= i) return false;
            }
        }
    }
    return true;
}

pub fn joinGraphTransitions(allocator: std.mem.Allocator, cmds: *std.json.Array, transitions: []const usize) !void {
    if (transitions.len == 0 or (transitions.len == 1 and transitions[0] + 1 == cmds.items.len)) return;
    const transition = cmds.items[transitions[0]];
    const terminal = cmds.items.len;
    for (transitions) |at| {
        if (!sameGraphTransition(transition, cmds.items[at])) return error.UnsupportedScript;
    }
    for (transitions) |at| {
        var jump = try command(allocator, "jump");
        try put(allocator, &jump, "target", integer(@intCast(terminal)));
        cmds.items[at] = try wireValue(allocator, jump);
    }
    try add(allocator, cmds, transition);
}

pub fn reviewedGraphMotionFor(row: region.EventRow, temporary_slots: usize) bool {
    return reviewedGraphMotionWithReverse(row, temporary_slots, false);
}

pub fn reviewedGraphMotionWithReverse(row: region.EventRow, temporary_slots: usize, allow_reverse: bool) bool {
    return reviewedMotionBounded(row, temporary_slots, allow_reverse, 18);
}

pub fn reviewedMotionBounded(row: region.EventRow, temporary_slots: usize, allow_reverse: bool, max_track_bytes: usize) bool {
    const args = row.operands;
    const ordinary_actor = args.len > 0 and args[0] < 0x40;
    const temporary_actor = args.len > 0 and args[0] >= 0x40 and args[0] < 0x80 and args[0] - 0x40 < temporary_slots;
    return switch (row.op) {
        0x00 => std.mem.eql(u8, args, &.{ 0, 0x0A, 0x0A, 0x0C, 2 }),
        0x11 => (ordinary_actor or temporary_actor or args[0] == 0x80) and args[1] <= 3,
        0x32 => blk: {
            if (args.len < 4 or args.len > max_track_bytes or args.len % 2 != 0 or (!ordinary_actor and !temporary_actor) or args[args.len - 1] != 5) break :blk false;
            var p: usize = 1;
            var direction_seen = false;
            while (p + 1 < args.len) : (p += 2) {
                if (args[p + 1] > 127) break :blk false;
                switch (args[p]) {
                    0...3 => direction_seen = true,
                    4, 6 => {},
                    7 => if (!allow_reverse or !temporary_actor or !direction_seen or args[p + 1] == 0) break :blk false,
                    else => break :blk false,
                }
            }
            break :blk true;
        },
        0x33 => true,
        0x3A => args[0] < 0x40,
        else => false,
    };
}

pub fn reviewedGraphMotion(row: region.EventRow) bool {
    return reviewedGraphMotionFor(row, 0);
}

// A reserve recruit toggles the collection bit, applies the source
// reserve operation (and optionally a charge), then clears its actor.
// The legacy reference projects the toggle but not those two effects.
pub fn graphReserveTail(graph: region.FieldGraph, i: usize, party_ids: []const ?[]const u8) bool {
    const rows = graph.instructions;
    if (i == 0 or i + 3 >= rows.len) return false;
    const op = rows[i].row;
    const args = op.operands;
    if (op.op != 0x4B or args.len != 3 or args[0] != 1 or args[1] >= party_ids.len or party_ids[args[1]] == null) return false;
    const prev = rows[i - 1];
    if (prev.end != op.pc or prev.row.op != 0x45 or !std.mem.eql(u8, prev.row.operands, args[1..2])) return false;
    var track = i + 1;
    if (rows[track].row.op == 0x4C) {
        if (!std.mem.eql(u8, rows[track].row.operands, &.{ 1, 100 }) or track + 3 >= rows.len) return false;
        track += 1;
    }
    for (rows[i .. track + 2], rows[i + 1 .. track + 3]) |a, b| {
        if (a.end != b.row.pc) return false;
    }
    const step = rows[track].row;
    return step.op == 0x32 and reviewedGraphMotion(step) and rows[track + 1].row.op == 0x33 and
        rows[track + 2].row.op == 0x3A and std.mem.eql(u8, rows[track + 2].row.operands, step.operands[0..1]);
}

pub fn graphFadeJoin(graph: region.FieldGraph, i: usize) bool {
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
pub fn placedFadeRecruitRoom(data: []const u8, entities: []const region.Entity, owners: []const ?usize, programs: usize, exits: usize, has_chests: bool) bool {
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

// Both conversations build a transient party cast before a linear sequence
// of dialogue, alignment and recruitment. Match the full bounded stream
// before projecting its source-only cast choreography.
pub fn recruitConversation(data: []const u8, entities: []const region.Entity) ?RecruitConversation {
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

// The ordinary cast program is linear; check it in full and bind it to
// its original guard and resident before admitting the room composition.
pub fn ordinaryCastScene(data: []const u8, entities: []const region.Entity, index: usize) ?OrdinaryCastScene {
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

// Both rooms contain a guarded ordinary completion beside a fully
// resolved interaction choice and inherited replies. Their effects
// remain distinct; only the checked action spans receive special lowering.
pub fn guardedChoices(data: []const u8, entities: []const region.Entity, owners: []const ?usize) ?GuardedChoices {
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

pub fn graphRecoveryJoin(graph: region.FieldGraph, i: usize) bool {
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
pub fn townRehearsal(data: []const u8, entity: region.Entity) bool {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id != 0 and guard.len >= 7 and raw.len >= 8 and
        guard[0] == 7 and guard[2] != 0 and guard[3] == 8 and guard[1] == guard[4] and guard[5] != 0 and
        guard[6] == 6 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), guard[0..7]) and
        std.mem.startsWith(u8, raw, &.{ 9, guard[4], guard[5], 0x4C, 2, 0, 0x0B });
}

pub fn townParkedCallback(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id != 0 and entity.x_half >= 254 and entity.y_half >= 254 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6}) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        (std.mem.startsWith(u8, raw, &.{ 0x3D, 0x1B, 0, 0x0F, 0x3D, 0x1B, 0x0F, 1, 0xFD }) or
            std.mem.startsWith(u8, raw, &.{ 0x3D, 0x1B, 0x0F, 0, 0xFD }));
}

pub fn townParkingOnly(data: []const u8, entities: []const region.Entity, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (!gateInitializer(entity) or raw.len < 11 or
        !std.mem.startsWith(u8, raw, &.{ 0x30, 7, raw[2], 1, 0xFE, 7, raw[2], 2, 0xFE, 0x31, 0xFD })) return false;
    const index = initializerActor(entities, raw[2]) orelse return false;
    const id = std.math.cast(u8, entities[index].id) orelse return false;
    return std.mem.startsWith(u8, sourceTail(data, entities[index].stream_offsets[0]), &.{ 0x11, id, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x11, id });
}

pub fn fieldAudience(data: []const u8, entity: region.Entity) bool {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    var raw = sourceTail(data, entity.stream_offsets[2]);
    if (entity.flags != 3 or entity.id == 0 or guard.len < 7 or guard[0] != 7 or guard[2] == 0) return false;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x57 })) raw = raw[2..];
    if (raw.len < 21 or raw[0] != 9 or raw[1] != guard[1] or raw[2] == 0 or
        raw[3] != 0x11 or raw[4] >= 0x40 or raw[5] > 3 or raw[6] != 0x10) return false;
    return std.mem.startsWith(u8, raw[9..], &.{ 0x11, 0x80, 0, 0x3B, 3, 8, 21, 17, 0x36, 0x33, 0x0B });
}

pub fn audienceSourceOnly(data: []const u8, entity: region.Entity) bool {
    if (entity.x_half < 254 or entity.y_half < 254) return false;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return (entity.flags == 3 and entity.id != 0 and
        std.mem.startsWith(u8, raw, &.{ 0x41, 6, 0x1F, 0xFF, 35, 0x41, 6, 0x1F, 0xFF, 17, 0x41, 6, 0x1F, 0xFF, 2, 0xFD })) or
        (entity.flags == 2 and entity.id == 0 and std.mem.startsWith(u8, raw, &.{ 0x46, 0x43, 7, 0xFF, 0xFD }));
}

pub fn reviewedHeroTrack(row: region.EventRow) bool {
    if (row.op != 0x32 or row.operands.len > 18 or row.operands.len == 0 or row.operands[0] != 0x80) return false;
    var args: [18]u8 = undefined;
    @memcpy(args[0..row.operands.len], row.operands);
    args[0] = 0;
    var projected = row;
    projected.operands = args[0..row.operands.len];
    return reviewedGraphMotion(projected);
}

pub fn hydraTrack(row: region.EventRow) bool {
    const args = row.operands;
    if (row.op != 0x32 or args.len < 4 or args.len > 40 or args.len % 2 != 0 or
        !(args[0] < 16 or args[0] == 0x40 or args[0] == 0x41) or args[args.len - 1] != 5) return false;
    var i: usize = 1;
    while (i + 1 < args.len) : (i += 2) {
        if (!(args[i] <= 4 or args[i] == 6 or args[i] == 8 or args[i] == 10) or args[i + 1] > 127) return false;
    }
    return true;
}

pub fn townPerformance(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const class = sourceTail(data, entity.stream_offsets[0]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    if (entity.flags != 3 or entity.id == 0 or raw.len < 16 or class.len < 4 or guard.len < 8 or
        class[0] != 8 or class[2] == 0 or class[3] != 6 or guard[0] != 8 or guard[3] != 7 or
        guard[1] != guard[4] or !std.mem.startsWith(u8, guard[6..], &.{ 5, 6 })) return false;
    return raw[0] == 0x10 and raw[3] == 0x11 and raw[4] < 0x40 and raw[5] <= 3 and
        std.mem.startsWith(u8, raw[6..], &.{ 0x11, 0x80, 3, 0x3B, 3, 8, 2, 4, 0x36, 0x0B });
}

pub fn reunionDeparture(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id != 0 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 0x42, 0x12, 0x10 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 512)], &.{ 0x20, 2, 0x20, 1, 0x20, 6, 0x20, 108, 9, 2, 2, 0xFD }) != null;
}

pub fn harborBriefing(data: []const u8, entities: []const region.Entity, entity: region.Entity) bool {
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

pub fn dockUpgrade(data: []const u8, entity: region.Entity) bool {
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

pub fn authoredDialogue(allocator: std.mem.Allocator, dialogue: *DialoguePool, room: []const u8, id: std.json.Value, lines: []const []const u8, choice: bool, cmds: *std.json.Array, anchors: *std.json.Array) !void {
    var tokens = array(allocator);
    for (lines, 0..) |line, i| {
        if (i != 0) try add(allocator, &tokens, .{ .object = try command(allocator, "newline") });
        try tokens.appendSlice((try speakerTokens(allocator, line)).array.items);
    }
    const message = try internBodyText(allocator, dialogue.texts, room, .{ .array = tokens });
    try appendBoxDialogue(allocator, cmds, anchors, id, message, null, if (choice) lines.len else null);
}

// The authored intruder is optional. Match the reference's first complete
// battle package, rather than mixing metadata and art from two packages.
pub fn hasToranIntruderMedia(io: std.Io, allocator: std.mem.Allocator) !bool {
    const Id = struct { id: []const u8 };
    for ([_][]const u8{ "../kit/work/build/canonical/battle", "../kit/work/build/journey/battle" }) |path| {
        var dir = std.Io.Dir.cwd().openDir(io, path, .{}) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        defer dir.close(io);
        for ([_][]const u8{ "trial.json", "spells.json", "actors.png", "ground.png", "spell_effects.png" }) |name| {
            const stat = dir.statFile(io, name, .{}) catch |err| switch (err) {
                error.FileNotFound => break,
                else => return err,
            };
            if (stat.kind != .file) break;
        } else {
            const trial = try dir.readFileAlloc(io, "trial.json", allocator, .limited(64 * 1024 * 1024));
            const spells = try dir.readFileAlloc(io, "spells.json", allocator, .limited(64 * 1024 * 1024));
            const encounters = (try std.json.parseFromSlice(struct { encounters: []const Id }, allocator, trial, .{ .ignore_unknown_fields = true })).value.encounters;
            const hurt = (try std.json.parseFromSlice(struct { hurt_poses: []const Id }, allocator, spells, .{ .ignore_unknown_fields = true })).value.hurt_poses;
            for ([_][]const Id{ encounters, hurt }) |rows| {
                for (rows) |row| {
                    if (std.mem.eql(u8, row.id, "toran_intruder")) break;
                } else return false;
            }
            return true;
        }
    }
    return false;
}

pub fn appendToranIntruder(allocator: std.mem.Allocator, dialogue: *DialoguePool, room: []const u8, schema: []const u8, landing: collision.Point, anchors: *std.json.Array, entities: *std.json.Array, references: *std.json.Array, programs: *std.json.Array, story_indices: *[256]bool) !void {
    const id = try str(allocator, "vb5a1_room_0_intruder");
    var terms: std.ArrayList(Term) = .empty;
    for ([_]TermKind{ .story_mask_set, .story_mask_clear }, [_]u8{ 16, 32 }) |kind, mask| {
        try terms.append(allocator, .{ .kind = kind, .flag = try storyFlagTyped(allocator, 19, mask) });
    }
    for ([_]CoordinateAxis{ .x, .y }, [_]u8{ 8, 12 }, [_]u8{ 74, 49 }) |axis, first, last| {
        try terms.append(allocator, .{ .kind = .coordinate_range, .coordinate = .{ .axis = axis, .first = first, .last = last } });
    }
    const event = Predicate{ .present = true, .terms = terms.items };
    var cmds = array(allocator);
    try authoredDialogue(allocator, dialogue, room, id, &.{"The hall has emptied. Someone steps out of the shadows."}, false, &cmds, anchors);
    try add(allocator, &cmds, .{ .object = try command(allocator, "party_dismiss") });
    var battle = try command(allocator, "battle");
    try put(allocator, &battle, "battle", try str(allocator, "toran_intruder"));
    try put(allocator, &battle, "defeat_ends_run", boolean(true));
    try add(allocator, &cmds, .{ .object = battle });
    try authoredDialogue(allocator, dialogue, room, id, &.{"The intruder is gone. Rest upstairs while we keep watch."}, false, &cmds, anchors);
    var write = try command(allocator, "story_or");
    try put(allocator, &write, "flag", try storyFlag(allocator, 19, 96));
    try add(allocator, &cmds, .{ .object = write });
    var transition = try command(allocator, "room_transition");
    try put(allocator, &transition, "destination", try str(allocator, "vb5a2_room_0"));
    try put(allocator, &transition, "x", integer(landing.x));
    try put(allocator, &transition, "y", integer(landing.y));
    try add(allocator, &cmds, .{ .object = transition });
    var local_anchors = array(allocator);
    const compiled = try finishChoiceProgram(allocator, id, 51, "none", terms.items[0..2], try selectionTermsProjected(allocator, event, false), cmds, &local_anchors);

    var record = object(allocator);
    try put(allocator, &record, "id", try str(allocator, "vb5a1_room_0_intruder_trigger"));
    try put(allocator, &record, "source_order", integer(51));
    try put(allocator, &record, "record_role", try str(allocator, "event"));
    var position = object(allocator);
    for ([_][]const u8{ "source_x", "source_y", "x", "y" }) |key| try putDynamic(allocator, &position, key, integer(0));
    try put(allocator, &position, "placement", try str(allocator, "not_applicable"));
    try put(allocator, &record, "position", .{ .object = position });
    try put(allocator, &record, "population_candidate", boolean(false));
    for ([_][]const u8{ "source_character_id", "resource_id", "resource_domain" }) |key| try putDynamic(allocator, &record, key, null);
    try put(allocator, &record, "classification", try predicateValue(allocator, .{ .present = false, .terms = &.{} }));
    try put(allocator, &record, "event_selection", try predicateValue(allocator, event));
    try put(allocator, &record, "trigger", try str(allocator, "ordinary"));
    try put(allocator, &record, "initialization_order", null);
    var event_ref = object(allocator);
    try put(allocator, &event_ref, "reference", try str(allocator, "vb5a1_room_0_intruder_authored"));
    try put(allocator, &event_ref, "status", try str(allocator, "resolved"));
    try put(allocator, &event_ref, "program_id", id);
    try put(allocator, &record, "event", .{ .object = event_ref });
    var reference = object(allocator);
    try put(allocator, &reference, "id", id);
    try put(allocator, &reference, "namespace", try str(allocator, schema));
    try put(allocator, &reference, "content_id", try str(allocator, "vb5a1_room_0_field_events"));
    try add(allocator, entities, .{ .object = record });
    try add(allocator, references, .{ .object = reference });
    try add(allocator, programs, compiled.program);
    story_indices[15] = true;
    story_indices[19] = true;
}

pub fn kwandaCallback(instruction: region.FieldInstruction) bool {
    if (instruction.callback != .cursor_only) return false;
    return switch (instruction.row.pc) {
        0x3E504 => instruction.end == 0x3E50A and std.mem.eql(u8, instruction.row.operands, &.{ 7, 0, 255, 1, 2 }),
        0x3E50A => instruction.end == 0x3E50F and std.mem.eql(u8, instruction.row.operands, &.{ 13, 9, 33, 2 }),
        0x3E50F => instruction.end == 0x3E515 and std.mem.eql(u8, instruction.row.operands, &.{ 7, 1, 1, 1, 2 }),
        0x3E546 => instruction.end == 0x3E54B and std.mem.eql(u8, instruction.row.operands, &.{ 16, 0, 255, 5 }),
        else => false,
    };
}

pub fn compileKwandaChoice(a: std.mem.Allocator, data: []const u8, graph: region.FieldGraph, room: []const u8, id: std.json.Value, index: usize, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool) !Compiled {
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
    var cmds = array(a);
    var anchors = array(a);
    try authoredDialogue(a, dialogue, room, id, &.{ "The Black Rune is broken.", "What will you do with me?" }, false, &cmds, &anchors);
    try authoredDialogue(a, dialogue, room, id, &.{ "Execute Kwanda", "Recruit Kwanda" }, true, &cmds, &anchors);
    const branch = cmds.items.len;
    for ([_][]const u8{ "branch_choice", "story_or", "jump", "recruit_toggle" }, 0..) |kind, i| {
        var cmd = try command(a, kind);
        switch (i) {
            0 => try put(a, &cmd, "target", integer(@intCast(branch + 3))),
            1 => try put(a, &cmd, "flag", try storyFlag(a, 33, 2)),
            2 => try put(a, &cmd, "target", integer(@intCast(branch + 6))),
            3 => try put(a, &cmd, "index", integer(25)),
            else => unreachable,
        }
        try add(a, &cmds, .{ .object = cmd });
    }
    try appendPartyChange(a, &cmds, "party_load", "kwanda");
    var growth = try command(a, "advance_character");
    try put(a, &growth, "character", .{ .string = "kwanda" });
    try put(a, &growth, "level_advances", integer(29));
    try add(a, &cmds, .{ .object = growth });
    var resolved = try command(a, "story_or");
    try put(a, &resolved, "flag", try storyFlag(a, 19, 8));
    try add(a, &cmds, .{ .object = resolved });
    const grid = (try destinationGrid(a, data, 0)) orelse return error.UnsupportedRoom;
    defer grid.deinit(a);
    const spawn = grid.nearestWalkable(31, 48) orelse return error.UnsupportedRoom;
    var warp = try command(a, "room_transition");
    try put(a, &warp, "destination", .{ .string = "vc6_room_0" });
    try put(a, &warp, "x", integer(spawn.x));
    try put(a, &warp, "y", integer(spawn.y));
    try add(a, &cmds, .{ .object = warp });
    return finishChoiceProgram(a, id, index, "interaction", &guards, selection, cmds, &anchors);
}

pub fn appendSoniereEscape(allocator: std.mem.Allocator, graph: region.FieldGraph, routes: []const GraphHandoff, cmds: *std.json.Array) !void {
    try appendFade(allocator, cmds, true);
    var deposit = try command(allocator, "warehouse_deposit");
    try put(allocator, &deposit, "character", try str(allocator, "gremio"));
    try add(allocator, cmds, .{ .object = deposit });
    var leave = try command(allocator, "party_leave");
    try put(allocator, &leave, "character", try str(allocator, "gremio"));
    try put(allocator, &leave, "value", integer(1));
    try add(allocator, cmds, .{ .object = leave });
    for ([_]u8{ 2, 1, 6, 35, 3, 17 }) |member| {
        var toggle = try command(allocator, "recruit_toggle");
        try put(allocator, &toggle, "index", integer(member));
        try put(allocator, &toggle, "mask", integer(if (member == 2) 2 else 1));
        try add(allocator, cmds, .{ .object = toggle });
        if (member == 2) {
            try add(allocator, cmds, .{ .object = try command(allocator, "soul_eater_advance") });
            try add(allocator, cmds, .{ .object = try command(allocator, "party_dismiss") });
        }
    }
    for ([_]u8{ 38, 196 }, [_]u8{ 8, 4 }) |state, mask| {
        var write = try command(allocator, "story_or");
        try put(allocator, &write, "flag", try storyFlag(allocator, state, mask));
        try add(allocator, cmds, .{ .object = write });
    }
    var branch = try command(allocator, "branch_castle_tier");
    var targets = array(allocator);
    const first = cmds.items.len + 1;
    for (0..3) |i| try add(allocator, &targets, integer(@intCast(first + 2 * i)));
    try put(allocator, &branch, "targets", .{ .array = targets });
    try add(allocator, cmds, .{ .object = branch });
    var count: usize = 0;
    for (graph.instructions) |instruction| {
        if (instruction.row.op != 3) continue;
        const route = for (routes) |route| {
            if (route.pc == instruction.row.pc) break route;
        } else return error.UnsupportedScript;
        var arrival = try command(allocator, "room_transition");
        try put(allocator, &arrival, "destination", try str(allocator, route.target.destination));
        try put(allocator, &arrival, "x", integer(route.target.spawn.x));
        try put(allocator, &arrival, "y", integer(route.target.spawn.y));
        try add(allocator, cmds, .{ .object = arrival });
        try add(allocator, cmds, .{ .object = try command(allocator, "end_stream") });
        count += 1;
    }
    if (count != 3) return error.UnsupportedScript;
}

pub fn appendSoniereGate(allocator: std.mem.Allocator, data: []const u8, section: usize, graph: region.FieldGraph, opening: bool, cmds: *std.json.Array) !void {
    if (!opening) try appendGraphAlignment(allocator, cmds, .{ .x = 72, .y = 456 });
    try add(allocator, cmds, .{ .object = try command(allocator, "continue_tick") });
    var write = try command(allocator, if (opening) "story_or" else "story_andnot");
    try put(allocator, &write, "flag", try storyFlag(allocator, 0xC4, 8));
    try add(allocator, cmds, .{ .object = write });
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
        for ([_]u8{ args[1], hidden }, [_][]const u8{ "scenery_restore", "scenery_stage" }) |slot, kind| {
            if (!std.mem.eql(u8, data[table + 5 * @as(usize, slot) ..][0..2], args[2..4])) return error.UnsupportedScript;
            var update = try command(allocator, kind);
            try put(allocator, &update, "scenery_object", integer(slot));
            try add(allocator, cmds, .{ .object = update });
        }
        count += 1;
    }
    if (count != 2) return error.UnsupportedScript;
    try add(allocator, cmds, .{ .object = try command(allocator, "yield_tick") });
    try add(allocator, cmds, .{ .object = try command(allocator, "end_stream") });
}

pub fn dockSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return std.mem.startsWith(u8, raw, &.{ 0x30, 0x40, 0xFE, 1, 32, 41, 0x0F, 0, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x30, 0x40, 0xFE, 0, 32, 40, 0x0F, 1, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0x80, 1, 0xFF, 7, 0x80, 2, 0xFF, 0x26, 56, 7, 7, 0, 1, 52, 7, 0, 2, 21, 7, 7, 1, 72, 7, 7, 2, 34, 0x11, 7, 3, 7, 8, 1, 82, 7, 8, 2, 30, 0x31, 0xFD });
}

pub fn compileDockUpgrade(allocator: std.mem.Allocator, room: []const u8, program_id: []const u8, index: usize, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool) !Compiled {
    var cmds = array(allocator);
    var anchors = array(allocator);
    const id = try str(allocator, program_id);
    try authoredDialogue(allocator, dialogue, room, id, &.{ "Gen and Kamandol are ready to", "test the upgraded boat." }, false, &cmds, &anchors);
    try authoredDialogue(allocator, dialogue, room, id, &.{ "Take the boat out", "Leave it at the dock" }, true, &cmds, &anchors);
    const at = cmds.items.len;
    var choice = try command(allocator, "branch_choice");
    try put(allocator, &choice, "target", integer(0));
    try add(allocator, &cmds, .{ .object = choice });
    var pilot = try command(allocator, "branch_party");
    try put(allocator, &pilot, "index", integer(32));
    try put(allocator, &pilot, "targets", .{ .array = array(allocator) });
    try add(allocator, &cmds, .{ .object = pilot });
    const absent = cmds.items.len;
    try authoredDialogue(allocator, dialogue, room, id, &.{ "Bring Tai Ho along to pilot", "the new boat." }, false, &cmds, &anchors);
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    try put(allocator, &cmds.items[at], "target", integer(@intCast(cmds.items.len)));
    try authoredDialogue(allocator, dialogue, room, id, &.{ "The boat will be here when", "you are ready." }, false, &cmds, &anchors);
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    const branches = &cmds.items[at + 1].object.getPtr("targets").?.array;
    try add(allocator, branches, integer(@intCast(absent)));
    try add(allocator, branches, integer(@intCast(cmds.items.len)));
    try authoredDialogue(allocator, dialogue, room, id, &.{ "Tai Ho has the helm.", "Ready to launch." }, false, &cmds, &anchors);
    for ([_][2]u8{ .{ 231, 32 }, .{ 199, 1 } }) |flag| {
        var write = try command(allocator, "story_or");
        try put(allocator, &write, "flag", try storyFlag(allocator, flag[0], flag[1]));
        try add(allocator, &cmds, .{ .object = write });
    }
    for ([_]u8{ 67, 20 }) |member| {
        var toggle = try command(allocator, "recruit_toggle");
        try put(allocator, &toggle, "index", integer(member));
        try add(allocator, &cmds, .{ .object = toggle });
    }
    var action = try command(allocator, "area_action");
    var auxiliary = try command(allocator, "auxiliary_party_add");
    try put(allocator, &auxiliary, "character", integer(32));
    try put(allocator, &action, "area", .{ .object = auxiliary });
    try add(allocator, &cmds, .{ .object = action });
    var mode = try command(allocator, "world_mode");
    try put(allocator, &mode, "code", integer(12));
    try add(allocator, &cmds, .{ .object = mode });
    var world = try command(allocator, "world_transition");
    try put(allocator, &world, "destination", try str(allocator, "world_j"));
    try put(allocator, &world, "x", integer(100));
    try put(allocator, &world, "y", integer(75));
    try add(allocator, &cmds, .{ .object = world });
    return finishChoiceProgram(allocator, id, index, "interaction", conditions, selection, cmds, &anchors);
}

pub fn appendPartyChange(allocator: std.mem.Allocator, cmds: *std.json.Array, kind: []const u8, member: []const u8) !void {
    var cmd = try command(allocator, kind);
    try put(allocator, &cmd, "character", try str(allocator, member));
    try add(allocator, cmds, .{ .object = cmd });
}

pub fn manorRecruit(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 6 and entity.x_half == 0xFE and entity.y_half == 0xFE and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6}) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x10, 27, 19, 0x11, 0x80, 2, 0x11, 0, 0, 0x0B });
}

pub fn manorUnboundReply(data: []const u8, entity: region.Entity) bool {
    return entity.id == 0 and entity.flags == 3 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x0B, 2, 0x12, 0, 0, 0x1C, 0, 0, 0x8F, 2, 0x0C, 0xFD });
}

pub fn palaceLibrary(data: []const u8, entity: region.Entity) bool {
    const action = sourceTail(data, entity.stream_offsets[2]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        action.len >= 42 and std.mem.startsWith(u8, action, &.{ 0x10, 21, 38, 0x11, 0x80, 0, 0x11, 6, 2, 0x0B, 6, 0x12, 0, 113 }) and
        std.mem.indexOf(u8, action[14..42], &.{ 0x50, 1, 0x54 }) != null and
        std.mem.startsWith(u8, guard, &.{ 5, 7, 2, 4, 8, 2, 0x40, 6 });
}

pub fn mansionTedDeparture(data: []const u8, entity: region.Entity) bool {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id == 108 and entity.x_half == 254 and entity.y_half == 254 and
        std.mem.startsWith(u8, guard, &.{ 8, 0, 0x80, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 7, 0, 1, 35, 7, 0, 2, 16, 6, 1, 0, 2, 14 });
}

pub fn mansionReload(data: []const u8, graph: region.FieldGraph, instruction: region.FieldInstruction) bool {
    return graph.instructions.len > 8 and graph.instructions[0].row.op == 0x10 and
        std.mem.eql(u8, graph.instructions[0].row.operands, instruction.row.operands[1..]) and
        instruction.row.pc >= 3 and std.mem.eql(u8, data[instruction.row.pc - 3 .. instruction.row.pc], &.{ 0x24, 0x0A, 30 }) and
        terminalSelfAlign(data, instruction, false) and
        std.mem.startsWith(u8, sourceTail(data, graph.instructions[0].row.pc), &.{ 0x10, 10, 36, 0x11, 0x80, 3, 7, 0, 1, 10, 7, 0, 2, 36 });
}

pub fn nightInnScene(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 109 and entity.x_half == 254 and entity.y_half == 254 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 8, 9, 4, 7, 9, 2, 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x10, 38, 35, 0x11, 0x80, 3, 0x11, 0, 1, 9, 9, 4, 0x41, 0x4D });
}

pub fn saradyTeaPosition(data: []const u8, entity: region.Entity) ?[2]u8 {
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

pub fn nightInnPosition(data: []const u8, entity: region.Entity) ?[2]u8 {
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

pub fn nightInnHiddenReply(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 109 and entity.x_half == 254 and entity.y_half == 254 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x0B, 0, 0x12, 0, 109, 0x1C, 0, 0, 0x6B, 2, 0x0C, 0xFD });
}

pub fn manorInnInitializer(data: []const u8, entity: region.Entity) bool {
    return gateInitializer(entity) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 8, 13, 64, 7, 13, 32, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{
            0x30, 7,  0x80, 1,    12, 7,    0x80, 2, 15,
            0x34, 3,  2,    2,    12, 18,   1,    2, 12,
            12,   35, 0,    6,    12, 0x11, 0x80, 3, 0x11,
            3,    1,  0x31, 0xFD,
        });
}

pub fn manorInnReset(data: []const u8, pc: usize) bool {
    return pc >= 8 and std.mem.startsWith(u8, data[pc - 8 ..], &.{ 0x29, 47, 64, 0x29, 47, 128, 0x41, 0x64, 3 });
}

pub fn hydraScene(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 0 and entity.id == 0 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, raw, &.{ 7, 6, 1, 19, 7, 6, 2, 29, 0x3A, 0, 0x10, 19, 35 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 512)], &.{ 9, 25, 16, 0x2A, 3, 0xFC, 12, 0, 29, 18, 0xFD }) != null;
}

pub fn hydraSourceOnly(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return std.mem.startsWith(u8, raw, &.{ 0x30, 7, 7, 1, 19, 7, 7, 2, 29, 0x3A, 0, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{
            0x30, 0x26, 0, 18, 7,    0x80, 1,    19, 7, 0x80, 2,    35,   7, 7,  1, 19,
            7,    7,    2, 29, 0x3A, 0,    7,    8,  1, 17,   7,    8,    2, 32, 7, 9,
            1,    16,   7, 9,  2,    37,   0x4D, 3,  9, 2,    0x31, 0xFD,
        });
}

pub fn hydraArrival(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog_reader.CatalogEntry, data: []const u8, room: u8) !?collision.Point {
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

pub fn hideoutRaid(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 0x0203 and entity.id == 202 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x10, 14, 64, 0x11, 0x80, 3, 0x3B, 4, 8, 2, 1, 35, 0x34 });
}

pub fn hideoutViktor(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 0x0802 and entity.id == 0 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 7, 1, 8, 7, 32, 0x0F, 35, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0F, 35, 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x10, 37, 11, 0x11, 0x80, 0, 0x34, 2, 2, 2, 37, 11, 1, 2, 37, 11 });
}

pub fn hideoutSourceOnly(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return (entity.flags == 3 and (entity.id == 145 or entity.id == 200) and entity.x_half == 254 and entity.y_half == 254 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0F, 35, 5, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 0x10, 37, 11, 0x11, 0x80, 0, 0x34, 2, 2, 2, 37, 11, 1, 2, 37, 11 })) or
        (gateInitializer(entity) and std.mem.startsWith(u8, raw, &.{ 0x30, 7, 14, 1, 10, 7, 14, 2, 64, 7, 14, 0, 0, 0x41, 0x61, 0x31, 0xFD }));
}

pub fn hideoutReply(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 145 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x0B, 5, 4, 0, 24, 2, 0x0C, 0xFD });
}

pub fn appendHeroTrack(allocator: std.mem.Allocator, tracks: *std.json.Array, cmds: *std.json.Array, program_id: []const u8, row: region.EventRow) !void {
    const id = try std.fmt.allocPrint(allocator, "{s}_hero_track_{x:0>5}", .{ program_id, row.pc });
    try appendNamedHeroTrack(allocator, tracks, cmds, id, row.operands);
}

pub fn appendNamedHeroTrack(allocator: std.mem.Allocator, tracks: *std.json.Array, cmds: *std.json.Array, track_id: []const u8, data: []const u8) !void {
    if (data.len == 0 or data[0] != 0x80) return error.UnsupportedScript;
    try queueActorTrack(allocator, tracks, cmds, track_id, "hero", data);
    try add(allocator, cmds, .{ .object = try command(allocator, "wait_tracks") });
}

// The field packet keeps the switches' scenery operations and conveyor
// Hero tracks, but not the conveyor object-attachment and relocation
// operations. Check the entire local predicate/action/constructor block
// and scenery inputs before lowering either composition.
pub fn sceneryScene(data: []const u8, file: []const u8, number: u8, section: usize, record: region.RoomRecord, entities: []const region.Entity) !?SceneryScene {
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

pub fn prisonDoorPair(data: []const u8, section: usize, pc: usize) !?[2]u8 {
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

pub fn prisonBattle(index: usize) ?struct { selector: u8, directory: usize } {
    return switch (index) {
        1 => .{ .selector = 0, .directory = 0x5B5D4 },
        4 => .{ .selector = 1, .directory = 0x5B5F0 },
        7 => .{ .selector = 3, .directory = 0x5B628 },
        10 => .{ .selector = 4, .directory = 0x5B644 },
        else => null,
    };
}

pub fn compileVaultLock(allocator: std.mem.Allocator, dialogue: *DialoguePool, room: []const u8, id: std.json.Value, index: usize, conditions: []const Term, selection: []const field_ast.Selection, static: u16) !Compiled {
    // Existing reference projection: the story byte and plate checks
    // become one sequence command. The clue uses that same sequence.
    const combination = [_]u1{ 0, 1, 1, 0, 1, 0, 0, 1 };
    var cmds = array(allocator);
    var anchors = array(allocator);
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
        try add(allocator, &cmds, .{ .object = try command(allocator, "continue_tick") });
        if (index == 15) {
            var stage = try command(allocator, "scenery_stage");
            try put(allocator, &stage, "scenery_object", integer(static + 10));
            try add(allocator, &cmds, .{ .object = stage });
        } else {
            var pattern: u8 = 0;
            for (combination, 0..) |plate, i| pattern |= @as(u8, plate) << @as(u3, @intCast(i));
            var sequence = try command(allocator, "sequence_input");
            try put(allocator, &sequence, "flag", try storyFlag(allocator, 23, 255));
            try put(allocator, &sequence, "parameter", integer(pattern));
            try put(allocator, &sequence, "value", integer(@intFromBool(index == 10)));
            try add(allocator, &cmds, .{ .object = sequence });
        }
        var update = try command(allocator, "story_or");
        try put(allocator, &update, "flag", try storyFlag(allocator, 22, if (index == 15) 4 else 2));
        try add(allocator, &cmds, .{ .object = update });
    }
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    return finishChoiceProgram(allocator, id, index, if (index == 2) "interaction" else "none", conditions, selection, cmds, &anchors);
}

pub fn conveyorInit(data: []const u8, entity: region.Entity, count: u16, width: usize, height: usize) bool {
    if (!gateInitializer(entity)) return false;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return guard.len >= 4 and guard[0] == 7 and @popCount(guard[2]) == 1 and guard[3] == 6 and
        raw.len >= 8 and std.mem.startsWith(u8, raw, &.{ 0x30, 0x40, 0xFE }) and raw[3] < count and
        raw[4] < width and raw[5] < height and std.mem.eql(u8, raw[6..8], &.{ 0x31, 0xFD });
}

pub fn appendedSceneryInit(allocator: std.mem.Allocator, data: []const u8, entity: region.Entity, static: u16, templates: u16, stage_static: bool) !?[]const InitEffect {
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

pub fn rocklandScript(data: []const u8, room: []const u8, index: usize, start: usize) bool {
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

pub fn rocklandCupGame(data: []const u8, room: []const u8, entity: region.Entity) bool {
    return std.mem.eql(u8, room, "va2_room_0") and entity.id == 103 and entity.flags == 7 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{
            0x0B, 13,   0x12, 0, 103,  4, 0, 19, 2,  0x0C, 0x46, 0x41, 6, 0x24, 0x0A, 7,
            0x47, 0xFF, 11,   3, 0xFC, 1, 0, 55, 67, 0xFD,
        });
}

pub fn singleBattleDirectory(data: []const u8, section: usize, selector: u8) !?usize {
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

// A standard chest with a separate, bounded staged scene. Check the
// ordinary entry, cast and companion interaction before projecting it.
pub fn stagedChestSource(data: []const u8, entities: []const region.Entity) ?StagedChest {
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
pub fn terminalChestBattleSource(data: []const u8, entities: []const region.Entity, index: usize) ?usize {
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
pub fn terminalTrackBattleSource(data: []const u8, entities: []const region.Entity, index: usize) bool {
    const entity = entities[index];
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const class = sourceTail(data, entity.stream_offsets[0]);
    if (entity.flags != 3 or entity.id != 122) return false;
    if (entities.len == 8 and index >= 3 and callbackScene(sourceTail(data, entities[2].stream_offsets[2])) == .capital_patrol_warning) {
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

pub fn seifuEntrancePrep(data: []const u8, main_body: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity) or !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{6})) return false;
    const action = sourceTail(data, entity.stream_offsets[2]);
    if (std.mem.startsWith(u8, action, &.{ 0x41, 0x30, 0xFD })) return reviewedWarpRequest(main_body, 0x30);
    if (!std.mem.startsWith(u8, action, &.{ 0x42, 0x11, 0xFD })) return false;
    return callbackWords(main_body, 0x80171718 + 4 * 0x42 - items.main_base, &.{0x801398F8}) and
        callbackWords(main_body, 0x800C1B04 - items.main_base, &.{0x80141AF8}) and
        callbackWords(main_body, 0x80141AF8 - items.main_base, &.{ 0x3C038018, 0x8C63DB24, 0, 0x906201B6, 0, 0x34420002, 0x08050713, 0xA06201B6 });
}

pub fn seifuSequence(data: []const u8, entity: region.Entity, room: u8) ?SeifuSequence {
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

pub fn seifuBattle(phase: SeifuSequence) ?SeifuBattle {
    return switch (phase) {
        .ant_first => .{ .selector = 0, .directory = 0x5BDF8, .id = "va7_r9_b0", .x = 40, .y = 22 },
        .ant_second => .{ .selector = 1, .directory = 0x5BE14, .id = "va7_r9_b1", .x = 31, .y = 23 },
        .bandits => .{ .selector = 0, .directory = 0x5BE4C, .id = "va7_r13_b0", .x = 27, .y = 29 },
        .bosses => .{ .selector = 1, .directory = 0x5BE30, .id = "va7_r13_b1", .x = 27, .y = 27 },
        .entrance, .summit_return, .ant_reply, .bandit_reply => null,
    };
}

pub fn kirovBattleDirectory(data: []const u8, section: usize) !?usize {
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

// These records are recognized by both their guards and action streams.
// An entity flag alone does not establish its role, actor binding or effects.
pub fn flaggedScene(data: []const u8, entity: region.Entity) ?FlaggedScene {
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

pub fn flagBattleSource(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog_reader.CatalogEntry, data: []const u8, section: usize, file: []const u8, selector: u8) !?usize {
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

pub fn castleGateResetRequest(raw: []const u8, main_body: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x41, 0x20, 0x29, 0x2D, 8, 0xFD }) and
        (catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * 0x20) catch return false) == 0x0203;
}

pub fn castleGateResetRoom(data: []const u8, main_body: []const u8, room: []const u8, entities: []const region.Entity) bool {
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

pub fn castleRoomMaskSetter(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    return entity.flags == 8 and entity.id == 0 and entity.stream_offsets[0] == null and
        raw.len >= 4 and raw[0] == 0x16 and raw[1] == 0 and (raw[2] == 1 or raw[2] == 2) and raw[3] == 0xFD and
        std.mem.startsWith(u8, guard, &.{ 0x0A, 0, raw[2], 0x0B }) and
        guard.len >= 11 and std.mem.eql(u8, guard[6..11], &.{ 0x0C, 32, 32, 4, 0 }) and guard.len >= 12 and guard[11] == 6;
}

// Match the constructor and event together; high flag bits are not a
// general license to treat a record as an ordinary NPC or prop.
pub fn reviewedFlaggedInteraction(data: []const u8, entity: region.Entity) bool {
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

pub fn kalekkaSeedProxy(data: []const u8, entity: region.Entity) bool {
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

pub fn islandFlightExit(data: []const u8, instruction: region.FieldInstruction) bool {
    const pc = instruction.row.pc;
    return instruction.row.op == 3 and std.mem.eql(u8, instruction.row.operands, &.{ 0xFC, 9, 0, 132, 22 }) and
        pc >= 5 and std.mem.eql(u8, data[pc - 5 .. pc], &.{ 0x41, 7, 0x47, 0xFF, 9 });
}

pub fn palaceDoorReturn(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 110 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0, 0x10, 8, 0, 0x20, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 6, 2, 0x80, 2, 0x16, 0, 2, 0x16, 7, 0, 0, 0, 3, 0xFC, 0, 0, 101, 7, 0xFD });
}

pub fn endingBattleHandoff(data: []const u8, instruction: region.FieldInstruction) bool {
    const pc = instruction.row.pc;
    return instruction.row.op == 3 and pc >= 5 and std.mem.eql(u8, data[pc - 5 .. pc], &.{ 0x41, 0x1D, 0x24, 0x0A, 0x5A }) and
        std.mem.startsWith(u8, data[pc..], &.{ 3, 0xFC, 9, 0, 0, 0, 0xFD, 0xFD });
}

pub fn valeriaReturn(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x10, 23, 34, 7, 0, 1, 23, 7, 0, 2, 17, 0x32, 0, 2, 12, 5, 0x33 });
}

pub fn fortressDeparture(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x45, 30, 0x45, 21, 0x45, 27, 0x41, 0x32, 0x0B, 0, 0x12, 0, 16 });
}

pub fn dragonTakeoff(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x42, 13, 0x4E, 1, 3, 0xFE, 14, 60, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x42, 13, 0x4E, 0, 3, 0xFE, 67, 43, 0xFD });
}

pub fn seekValleyLanding(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xD1, 0x10, 0x1B, 0, 0x32, 0x80, 4, 2, 0, 4, 5, 0x33 }) or
        std.mem.startsWith(u8, raw, &.{ 9, 0xD1, 1, 9, 0xD1, 0x10, 0x1B, 0, 0x32, 0x80, 4, 2, 0, 4, 5, 0x33 });
}

pub fn dragonCastleReturn(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xDC, 0x40, 0x10, 28, 42, 0x11, 0x80, 3, 0x11, 4, 1, 0x0B, 4, 0x12, 0, 29 });
}

pub fn dragonDenSourceOnlyInit(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0, 1, 25, 7, 0, 2, 25, 7, 0x80, 1, 25, 7, 0x80, 2, 22, 0x26, 6, 29, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0, 1, 25, 7, 0, 2, 48, 0x31, 0xFD });
}

pub fn toranDeparturePhase(raw: []const u8) ?enum { fight, reply, depart } {
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 40, 47, 0x10, 25, 47, 0x10, 25, 42, 0x11, 0x80, 0, 0x3B, 5, 8, 2, 1, 35, 3, 0x36 })) return .fight;
    if (std.mem.startsWith(u8, raw, &.{ 9, 12, 0x80, 0x0B, 0x43, 0x12, 0, 3, 0x1C, 0, 0, 7, 2, 0x0C, 0x0A, 5, 0x11, 0x40, 1 })) return .reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x0A, 5, 0x11, 0x40, 1, 0x0B, 0x40, 0x12, 0, 2, 0x1C, 0, 0, 15 })) return .depart;
    return null;
}

pub fn toranDeckReturn(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 0x0603 and entity.id == 255 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 3, 0xFF, 0xFD, 0, 0x10, 40, 47 });
}

pub fn ruinedDockTrap(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 0 and entity.id == 0 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0B, 16, 16, 0x0C, 21, 21, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 3, 1, 24, 76, 0xFD });
}

pub fn ruinedDockArrival(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 12, 32, 0x10, 17, 27, 0x3B, 5, 8, 2, 1, 35, 3, 0x36, 0x33 });
}

pub fn toranMusterRoom(room: []const u8) bool {
    return std.mem.eql(u8, room, "vb5bg_room_2") or std.mem.eql(u8, room, "vb5cg_room_2");
}

pub fn toranMusterSourceOnlyInit(room: []const u8, index: usize) bool {
    // Room admission pins the exact guard and action for these records.
    const parking: usize = if (std.mem.eql(u8, room, "vb5cg_room_2")) 10 else 14;
    return index == parking or index == 16 or index == 17 or index == 19;
}

pub fn castleDockUnboundReply(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 4 and entity.x_half == 255 and entity.y_half == 255 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 15, 2, 8, 15, 4, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x10, 17, 38, 0x11, 0x80, 2, 0x0A, 5, 0x0B, 0xFF, 0x12, 0, 4 });
}

pub fn castleDockScene(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 230, 2, 0, 0, 2, 10, 23, 3, 0x1C, 0, 2, 0 });
}

pub fn castleDockRescue(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x41, 0x50, 0x10, 17, 36, 0x11, 0x80, 2, 0x0B, 0xFF, 0x12, 0, 4, 0x1C });
}

pub fn sceneDelayRequest(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x41, 0x98, 0x0A, 10, 0x11, 0, 2, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x41, 0x98, 0x0A, 10, 0x11, 5, 2, 0xFD });
}

pub fn palaceSourceOnlyInit(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x30, 0x41, 0x10, 7, 0x80, 1, 138, 7, 0x80, 2, 254, 0x3A, 4, 0x3A, 5, 7, 5, 5, 0x26, 119, 9, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x30, 0x41, 0x10, 0x31, 0xFD });
}

pub fn palaceFlightScene(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x10, 128, 26, 0x11, 128, 1, 0x11, 4, 3 }) or
        std.mem.startsWith(u8, raw, &.{ 0x17, 4, 0x12, 1, 19, 0x1C, 1, 2, 0x4C, 2, 0x18, 0x46 }) or
        std.mem.startsWith(u8, raw, &.{ 0x10, 39, 23, 7, 7, 1, 39, 7, 7, 2, 23 }) or
        std.mem.startsWith(u8, raw, &.{ 7, 0x80, 1, 138, 7, 0x80, 2, 2, 7, 5, 1, 138 }) or
        std.mem.startsWith(u8, raw, &.{ 6, 2, 128, 2, 77, 6, 2, 77, 0x41, 6, 7, 6, 0, 0, 3, 10, 23, 7, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x24, 0x41, 0xAE, 0x0A, 10, 0x41, 0x11, 3, 1, 35, 103, 0xFD });
}

pub fn kakuStagehand(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 0x0504 and entity.id == 180 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 8, 43, 32, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 37, 128, 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x0B, 0x80, 4, 0, 12, 2, 0x0C, 0, 0, 10, 10, 13 });
}

pub fn ruinedCapitalCouncil(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x10, 7, 16, 0x10, 29, 19, 7, 9, 1, 29, 7, 9, 2, 19, 0x4D, 3, 9, 0 });
}

pub fn ruinedCapitalBattle(entity: region.Entity, raw: []const u8) bool {
    return entity.flags == 3 and entity.id == 122 and (std.mem.startsWith(u8, raw, &.{ 0x32, 0, 4, 4, 3, 27, 2, 0, 5, 0x33, 9, 26, 0x80, 0x47, 0, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x32, 1, 4, 4, 1, 19, 2, 0, 5, 0x33, 9, 27, 1, 0x47, 0, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x32, 2, 4, 4, 3, 27, 2, 0, 5, 0x32, 3, 4, 4, 3, 27, 2, 0, 5, 0x33, 9, 27, 2, 0x47, 0, 0xFD }));
}

pub fn kakuBoarding(raw: []const u8) bool {
    const track = [_]u8{ 2, 5, 1, 0, 5 };
    return std.mem.startsWith(u8, raw, &.{ 0x0B, 3, 0x12, 0, 32, 0x1C, 0, 0, 38, 2, 0x0C, 0x46 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 128)], &([_]u8{ 0x32, 3 } ++ track ++ [_]u8{ 0x32, 4 } ++ track ++ [_]u8{ 0x32, 0x80 } ++ track ++
            [_]u8{ 0x33, 0x0A, 5, 0x42, 12, 0x42, 20, 0x4E, 4, 3, 0xFB, 9, 119, 75, 0xFD })) != null;
}

pub fn appendKakuBoardingTrack(allocator: std.mem.Allocator, tracks: *std.json.Array, cmds: *std.json.Array, room: []const u8, program_id: []const u8, args: []const u8) !void {
    if (args.len != 6 or !std.mem.eql(u8, args[1..], &.{ 2, 5, 1, 0, 5 })) return error.UnsupportedScript;
    const actor = switch (args[0]) {
        3 => try std.fmt.allocPrint(allocator, "{s}_actor_21_032", .{room}),
        4 => try std.fmt.allocPrint(allocator, "{s}_actor_22_038", .{room}),
        128 => "hero",
        else => return error.UnsupportedScript,
    };
    var commands = array(allocator);
    for ([_][]const u8{ "down", "right" }, [_]u8{ 5, 0 }) |direction, cells| {
        var step = try command(allocator, "move");
        try put(allocator, &step, "direction", try str(allocator, direction));
        try put(allocator, &step, "cells", integer(cells));
        try add(allocator, &commands, .{ .object = step });
    }
    try add(allocator, &commands, .{ .object = try command(allocator, "finish") });
    const id = try str(allocator, try std.fmt.allocPrint(allocator, "{s}_boarding_{d}", .{ program_id, args[0] }));
    var track = object(allocator);
    try put(allocator, &track, "id", id);
    try put(allocator, &track, "actor", try str(allocator, actor));
    try put(allocator, &track, "commands", .{ .array = commands });
    try add(allocator, tracks, .{ .object = track });
    var queue = try command(allocator, "queue_track");
    try put(allocator, &queue, "track", id);
    try add(allocator, cmds, .{ .object = queue });
}

pub fn gregminsterReturnPhase(raw: []const u8) ?enum { fight, depart } {
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x19, 0x10, 23, 16, 0x3B, 3, 8, 35, 17, 0x36, 0x33, 0x0A, 15 })) return .fight;
    if (std.mem.startsWith(u8, raw, &.{ 0x3B, 3, 8, 35, 17, 0x36, 0x33, 0x0A, 10, 0x0B, 0, 0x12, 0, 117 })) return .depart;
    return null;
}

pub fn harborCounterAlign(data: []const u8, instruction: region.FieldInstruction) bool {
    const pc = instruction.row.pc;
    return terminalSelfAlign(data, instruction, false) and
        std.mem.eql(u8, instruction.row.operands, &.{ 0, 39, 37 }) and pc >= 6 and
        std.mem.eql(u8, data[pc - 6 .. pc], &.{ 0x45, 54, 0x4B, 2, 54, 4 });
}

pub fn islandArrival(data: []const u8, entity: region.Entity) bool {
    return gateInitializer(entity) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 2, 4, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x30, 7, 0x80, 1, 23, 7, 0x80, 2, 0xFE, 0x26, 0, 0, 0x31, 0xFD });
}

pub fn islandSourceOnlyInitializer(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const action = sourceTail(data, entity.stream_offsets[2]);
    return std.mem.startsWith(u8, action, &.{ 0x30, 0x3A, 0, 0x3A, 1, 0x26, 1, 4, 0x31, 0xFD }) or
        std.mem.startsWith(u8, action, &.{ 0x41, 0x60, 0xFD });
}

pub fn harborSailingChoice(data: []const u8, entity: region.Entity) ?[2]u8 {
    // The reference uses a dedicated projection: the FB label search can
    // otherwise land inside the FC/FB-family warp's operand bytes.
    const action = sourceTail(data, entity.stream_offsets[2]);
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0B, 26, 28, 0x0C, 67, 72, 4, 1, 6 }) or
        !std.mem.startsWith(u8, action, &.{ 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 1, 3, 0x1C, 1, 1, 4, 5, 0, 2, 1, 0x18, 0x2F, 0x82, 0xFB, 0x42, 0x0C, 3, 0xFB, 9, 47, 13, 0xFB, 0xFD })) return null;
    return action[26..28].*;
}

pub fn appendManorPlacement(allocator: std.mem.Allocator, cmds: *std.json.Array, room: []const u8, entities: []const region.Entity, slot: u8, x: u8, y: u8) !void {
    const index = initializerActor(entities, slot) orelse return error.UnsupportedScript;
    var place = try command(allocator, "place_actor");
    try put(allocator, &place, "actor", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ room, index, entities[index].id })));
    try put(allocator, &place, "x", integer(@as(i64, x) * 8));
    try put(allocator, &place, "y", integer(@as(i64, y) * 8));
    try add(allocator, cmds, .{ .object = place });
}

pub fn graphFadeReserve(graph: region.FieldGraph, i: usize, party_ids: []const ?[]const u8) bool {
    const rows = graph.instructions;
    if (i == 0 or i + 4 >= rows.len) return false;
    const args = rows[i].row.operands;
    if (rows[i].row.op != 0x4B or args.len != 3 or args[0] != 1 or args[2] == 0 or args[1] >= party_ids.len or party_ids[args[1]] == null) return false;
    for (rows[i - 1 .. i + 4], rows[i .. i + 5]) |a, b| if (a.end != b.row.pc) return false;
    return rows[i - 1].row.op == 0x45 and std.mem.eql(u8, rows[i - 1].row.operands, args[1..2]) and
        rows[i + 1].row.op == 0x24 and rows[i + 2].row.op == 0x3A and rows[i + 2].row.operands[0] < 0x40 and
        rows[i + 3].row.op == 0x25 and rows[i + 4].row.op == 0x2E;
}

/// Compatibility projection for the late, party-gated recruit. Opcode
/// 4B/00 alone is not evidence for a reserve load: ordinary joins use it
/// too. Require the visibility predicate, four distinct prerequisites
/// and the full recruit/actor cleanup tail.
pub fn graphReserveGrowth(data: []const u8, entity: region.Entity, graph: region.FieldGraph) ?usize {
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
            instruction.end != track.row.pc or track.row.op != 0x32 or !reviewedGraphMotion(track.row) or
            track.end != wait.row.pc or wait.row.op != 0x33 or wait.end != release.row.pc or release.row.op != 0x3A or
            !std.mem.eql(u8, release.row.operands, track.row.operands[0..1]) or
            release.end != rows[i + 4].row.pc or rows[i + 4].row.op != 0xFD) continue;
        return instruction.row.pc;
    }
    return null;
}

pub fn graphPointExit(data: []const u8, entity: region.Entity) ?[]const u8 {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or raw.len < 10 or
        !std.mem.startsWith(u8, raw, &.{ 0x42, 0x11, 3, 0xFA }) or raw[9] != 0xFD or
        guard.len < 7 or guard[0] != 0x0B or guard[3] != 0x0C or guard[6] != 6) return null;
    return raw[3..9];
}

pub fn graphPointExitInitializer(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    return entity.flags == 0x10 and entity.id == 0 and entity.stream_offsets[0] == null and
        entity.x_half == 0 and entity.y_half == 0 and std.mem.startsWith(u8, raw, &.{ 0x30, 0x42, 0x12, 0x31, 0xFD }) and
        guard.len >= 4 and guard[0] == 7 and guard[2] != 0 and guard[3] == 6;
}

/// A complete linear talk stream, optionally followed by one built-in service.
/// Qualify box framing here rather than letting the graph lowerer's legacy
/// projection silently discard arbitrary box or actor instructions.
pub fn simpleInteraction(graph: region.FieldGraph) ?SimpleInteraction {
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
pub fn sonyaDialogueReply(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{
        0x0B, 0, 0x12, 0, 10,  4, 0, 2, 2, 0x0C, 0x46, 0x11, 2, 3,
        0x17, 2, 0x12, 1, 110, 4, 1, 3, 2, 0x18, 0xFD,
    }) or std.mem.startsWith(u8, raw, &.{ 0x0B, 0, 0x12, 0, 10, 4, 0, 0, 2, 0x0C, 0x16, 5, 2, 0xFD });
}

// Both replies fire from a coordinate guard, show one box, and project
// the exit from the trigger rectangle as an ordinary Hero alignment.
pub fn linearSpatialReplyRoom(data: []const u8, entities: []const region.Entity, index: usize) ?LinearSpatialReply {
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

pub fn randomRecruitReply(data: []const u8, entity: region.Entity) bool {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return (entity.flags == 1 or entity.flags == 7) and entity.id != 0 and guard.len >= 6 and
        guard[0] == 0x10 and guard[1] < 108 and std.mem.startsWith(u8, guard[2..], &.{ 0x15, 2, 5, 6 }) and
        raw.len >= 12 and raw[0] == 0x0B and raw[2] == 0x12 and raw[3] == 0 and raw[4] == entity.id and
        raw[5] == 0x1C and raw[6] == 0 and std.mem.eql(u8, raw[9..12], &.{ 2, 0x0C, 0xFD });
}

pub fn cameraPushSource(data: []const u8, main_body: []const u8, entity: region.Entity) ?CameraPush {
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

pub fn koboldVillage(room: []const u8) bool {
    return std.mem.eql(u8, room, "vb6_room_6");
}

pub fn koboldVillageSource(data: []const u8, record: region.RoomRecord, entities: []const region.Entity) bool {
    // Pin the room predicates, streams and constructors, plus the shared
    // VB6 initializer and idle actor pointers they reference.
    return entities.len == 36 and record.entity_off == 0x3572C and data.len >= 0x35A8C and
        std.mem.eql(u8, &identity.sha256Hex(data[0x35084..0x35A8C]), "5dcc499c02fa013eae6c519e3a9cdcf03f7cfddf5607f7c38f185df761ca9cdc") and
        std.mem.eql(u8, &identity.sha256Hex(data[0x34830..0x3484D]), "9df755befb9585123fa28941dd9bc78fa1d392c06f7cdfd950cfc39da4f0c2c7");
}

pub fn inheritedRecruitReply(data: []const u8, entity: region.Entity, owner: region.Entity) ?TextRef {
    if (entity.id != owner.id or entity.flags != 3 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 })) return null;
    var raw = sourceTail(data, entity.stream_offsets[2]);
    const reply = recruitLine(&raw, @intCast(owner.id)) orelse return null;
    return if (reply.speaker == owner.id and takeBytes(&raw, &.{0xFD})) reply.text else null;
}

pub fn compileRecruitReply(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, reply: TextRef, room: []const u8, owner_index: usize, owner: region.Entity, index: usize, program_id: []const u8, texts: *std.json.Array) !Compiled {
    const id = try str(allocator, program_id);
    var cmds = array(allocator);
    var anchors = array(allocator);
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, reply, room, texts), .{ .x = 0, .y = 0 }, null);
    const anchor = &anchors.items[0].object;
    _ = anchor.orderedRemove("point");
    try put(allocator, anchor, "interaction_actor", boolean(true));
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    var compiled = try finishChoiceProgram(allocator, id, index, "interaction", &.{}, &.{}, cmds, &anchors);
    var owners = array(allocator);
    try add(allocator, &owners, try str(allocator, try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ room, owner_index, owner.id })));
    try put(allocator, &compiled.program.object, "owner_actors", .{ .array = owners });
    return compiled;
}

pub fn boundedService(data: []const u8, entity: region.Entity) ?u8 {
    if (!((entity.flags == 3 and entity.id != 0 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6})) or
        (entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null)) or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 })) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return if (raw.len >= 4 and raw[0] == 0x43 and raw[1] == 3 and raw[3] == 0xFD) raw[2] else null;
}

pub fn recruitShopGreeting(data: []const u8, entity: region.Entity, character: u8) ?struct { line: RecruitLine, service: u8 } {
    if (character != 70 or entity.flags != 2 or entity.id != 0 or entity.stream_offsets[0] != null or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x11, character, 5, 6 })) return null;
    var raw = sourceTail(data, entity.stream_offsets[2]);
    const line = recruitLine(&raw, character) orelse return null;
    if (!takeBytes(&raw, &.{ 0x46, 0x43, 3 }) or raw.len < 2 or raw[1] != 0xFD) return null;
    return .{ .line = line, .service = raw[0] };
}

pub fn recruitResident(data: []const u8, entity: region.Entity, character: u8) bool {
    if (character != 70 or entity.flags != 3 or !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) return false;
    const classifier = sourceTail(data, entity.stream_offsets[0]);
    return (entity.id == character and (entity.stream_offsets[0] == null or std.mem.startsWith(u8, classifier, &.{ 0x11, character, 6 }))) or
        (entity.id == 146 and std.mem.startsWith(u8, classifier, &.{ 0x10, character, 6 }));
}

pub fn takeShopCall(raw: *[]const u8) ?ShopCall {
    if (raw.len < 3 or raw.*[0] != 0x43 or raw.*[1] < 2 or raw.*[1] > 5) return null;
    const service: ShopCall = .{ .selector = raw.*[1], .index = raw.*[2] };
    raw.* = raw.*[3..];
    return service;
}

pub fn sharedShopOffer(data: []const u8, entity: region.Entity) ?SharedShopOffer {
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
    var decline_item: ?u8 = null;
    const service = switch (character) {
        87 => null,
        96 => blk: {
            // The Python projection retains removal but omits this 4C form.
            if (!takeBytes(&raw, &.{ 0x49, 0xFD, 0x9A, 0x4C, 0, 1 })) return null;
            decline_item = 0x9A;
            break :blk null;
        },
        else => takeShopCall(&raw) orelse return null,
    };
    if (std.mem.indexOfScalar(u8, decline_label[0 .. decline_label.len - raw.len], 0xFB) != null or !takeBytes(&raw, &.{ 0xFB, 0xFD })) return null;
    return .{ .character = character, .greeting = greeting, .preliminary = preliminary, .options = options, .accept = accept, .pre_accept = pre_accept, .post_accept = post_accept, .recruitment = recruitment, .decline = decline, .pre_decline = pre_decline, .service_wait = service_wait, .service = service, .accept_item = accept_item, .decline_item = decline_item, .fade = fade, .reload = reload };
}

pub fn sharedShopCompanion(data: []const u8, entity: region.Entity, character: u8) ?SharedShopEvent {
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

pub fn sharedShopResident(data: []const u8, entity: region.Entity, character: u8) bool {
    if (character == 72 or entity.flags != 3 or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) return false;
    const classifier = sourceTail(data, entity.stream_offsets[0]);
    return (entity.id == character and std.mem.startsWith(u8, classifier, &.{ 0x11, character, 6 })) or
        ((entity.id == 119 or entity.id == 146) and std.mem.startsWith(u8, classifier, &.{ 0x10, character, 6 }));
}

pub fn appendInventoryTake(allocator: std.mem.Allocator, cmds: *std.json.Array, bindings: *const ItemBindings, item: u8) !void {
    return appendInventoryEdit(allocator, cmds, bindings, item, "take");
}

pub fn appendInventoryEdit(allocator: std.mem.Allocator, cmds: *std.json.Array, bindings: *const ItemBindings, item: u8, verb: []const u8) !void {
    const tag = bindings.get(item) orelse return error.UnsupportedScript;
    var inventory: field_ast.InventoryEdit = .{ .failure_target = @intCast(cmds.items.len + 1) };
    if (std.mem.eql(u8, verb, "take")) inventory.take = tag else inventory.give = tag;
    // Canonical projection: success and failure both advance to the next command.
    var edit = try command(allocator, "shared_inventory_edit");
    try put(allocator, &edit, "inventory", inventory);
    try add(allocator, cmds, .{ .object = edit });
}

pub fn appendFade(allocator: std.mem.Allocator, cmds: *std.json.Array, fade_out: bool) !void {
    var fade = try command(allocator, if (fade_out) "fade_out" else "fade_in");
    if (fade_out) {
        try put(allocator, &fade, "blend_mode", integer(2));
        try put(allocator, &fade, "draw_slot", integer(10));
    }
    var wait = try commandWait(allocator, "fade");
    try put(allocator, &wait, "id", try str(allocator, "fade"));
    try put(allocator, &fade, "wait", .{ .object = wait });
    try add(allocator, cmds, .{ .object = fade });
}

pub fn discoveredInteraction(data: []const u8, entity: region.Entity, allow_flag7: bool) ?DiscoveredInteraction {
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

pub fn applyDirectWarpApproach(spec: RoomSpec, index: usize, event: Predicate) !void {
    // Canonical parity only: Python SOUTH_EXIT_APPROACH extends these
    // triggers one row toward reachable floor.
    if (spec.direct_warps.len == 0 or index != 0) return;
    const approach: i64 = if (spec.graph_kouan_rescue) 42 else if (std.mem.eql(u8, spec.file, "DATA/01_AREA.A/VAA.BIN")) switch (spec.number) {
        7 => 72,
        8 => 162,
        else => return,
    } else return;
    if (event.terms.len < 2) return error.UnsupportedPredicate;
    const y_range = event.terms[1].coordinate orelse return error.UnsupportedPredicate;
    if (y_range.first != approach + 1) return error.UnsupportedPredicate;
    event.terms[1].coordinate.?.first = @intCast(approach);
}

pub fn resolveBoatTarget(io: std.Io, allocator: std.mem.Allocator, image: anytype, catalog: []const catalog_reader.CatalogEntry, main_body: []const u8, menu: BoatChoice) !?MenuTarget {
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

pub fn resolveMenuTarget(io: std.Io, allocator: std.mem.Allocator, image: anytype, directories: world_points.Directories, rooms: []const region.RoomRef, file: []const u8, warp: DirectWarp) !?MenuTarget {
    const dest = crossAreaSource(directories, file, warp.point.?) orelse return null;
    const target = for (rooms) |ref| {
        if (ref.room == warp.room and std.mem.eql(u8, ref.file, dest.path)) break ref;
    } else return null;
    const data = try image.extract(io, allocator, dest.lba, dest.size);
    defer allocator.free(data);
    const grid = (try destinationGrid(allocator, data, warp.room)) orelse return null;
    defer grid.deinit(allocator);
    return .{
        .destination = target.id,
        .spawn = grid.nearestWalkable(warp.x, warp.y) orelse return null,
    };
}

pub fn resolveGraphWorldTarget(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog_reader.CatalogEntry, operands: []const u8) !?MenuTarget {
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

pub fn validRetainedWorldExit(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog_reader.CatalogEntry, directories: world_points.Directories, file: []const u8, operands: []const u8) !bool {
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

pub fn resolveGraphPointExit(io: std.Io, allocator: std.mem.Allocator, image: anytype, directories: world_points.Directories, rooms: []const region.RoomRef, pc: usize, operands: []const u8) !?GraphHandoff {
    if (operands.len != 6 or operands[0] != 0xFA) return null;
    if (operands[1] >= directories.len) return null;
    const world = world_points.regionFor(operands[1]);
    // Region I has a field directory but no world map. Its story
    // handoff must not publish a world-map entry.
    if (world == null and !std.mem.eql(u8, operands, &.{ 0xFA, 8, 0, 0, 23, 23 })) return null;
    const directory = directories[operands[1]];
    const point = operands[2];
    if (point >= directory.field_sources.len or (world != null and point >= directory.points.len)) return null;
    const dest = directory.field_sources[point] orelse return null;
    const target = for (rooms) |ref| {
        if (ref.room == operands[3] and std.mem.eql(u8, ref.file, dest.path)) break ref;
    } else return null;
    const data = try image.extract(io, allocator, dest.lba, dest.size);
    defer allocator.free(data);
    const grid = (try destinationGrid(allocator, data, target.room)) orelse return null;
    defer grid.deinit(allocator);
    return .{
        .pc = pc,
        .point = null,
        .world_entry = if (world) |map| try std.fmt.allocPrint(allocator, "{s}_point_{d}", .{ map.roomId(), point }) else null,
        .target = .{ .destination = target.id, .spawn = clampedTravelSpawn(grid, operands[4], operands[5]) orelse return null },
    };
}

pub fn clampedTravelSpawn(grid: collision.Grid, x: u8, y: u8) ?collision.Point {
    const px = if (x >= 254) @as(i64, @intCast(grid.width)) * 4 else @as(i64, x) * 8;
    const py = if (y >= 254) @as(i64, @intCast(grid.height)) * 4 else @as(i64, y) * 8;
    return grid.nearestWalkablePixels(px, py);
}

pub fn tierDeparturePrelude(data: []const u8, graph: region.FieldGraph) bool {
    const rows = graph.instructions;
    if (rows.len < 3 or !std.mem.startsWith(u8, data[rows[0].row.pc..], &.{ 0x41, 0x19, 0x41, 0xA5, 0x0A, 0x19 })) return false;
    return std.mem.startsWith(u8, data[rows[rows.len - 1].row.pc..], &.{ 3, 0xFD, 3, 2, 0xFF, 0xFF, 0xFD });
}

pub fn castleMuster(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id == 4 and
        std.mem.startsWith(u8, raw, &.{ 0x0A, 5, 0x32, 1, 4, 1, 3, 3, 0, 1, 5, 0x33 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 512)], &.{ 0x37, 0x38, 3, 0xFA, 1, 24, 0, 17, 38, 0xFD }) != null;
}

pub fn capitalTierDeparture(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id == 115 and
        std.mem.startsWith(u8, raw, &.{ 0x41, 0x19, 9, 0xD6, 0x10, 0x10, 43, 29, 0x10, 41, 29 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 1024)], &.{ 9, 31, 64, 0x45, 17, 0x45, 21, 0x45, 7, 3, 0xFD, 0, 0, 16, 43, 0xFD }) != null;
}

pub fn checkpointTierDeparture(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 0 and entity.id == 0 and
        std.mem.startsWith(u8, raw, &.{ 0x45, 0xFF, 30, 0x45, 0xFF, 21, 0x45, 0xFF, 27 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 512)], &.{ 9, 29, 16, 3, 0xFD, 4, 0, 31, 25, 0xFD }) != null;
}

pub fn castleMusterWithoutArt(data: []const u8, entity: region.Entity) bool {
    return castleMuster(data, entity) or (entity.flags == 3 and (entity.id == 2 or entity.id == 14) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD}));
}

pub fn resolveCastleTier(io: std.Io, allocator: std.mem.Allocator, image: anytype, directories: world_points.Directories, rooms: []const region.RoomRef, main_body: []const u8, pc: usize, operands: []const u8) !?[2]GraphHandoff {
    if (operands.len != 5 or operands[0] != 0xFD) return null;
    const bases = try catalog_reader.vword(main_body, items.main_base, 0x801716D8);
    var routes: [2]GraphHandoff = undefined;
    for (&routes, [_]u5{ 8, 16 }) |*route, shift| {
        const point = std.math.add(u8, @truncate(bases >> shift), operands[1]) catch return null;
        route.* = (try resolveGraphPointExit(io, allocator, image, directories, rooms, pc, &.{ 0xFA, 1, point, operands[2], operands[3], operands[4] })) orelse return null;
        route.point = point;
        route.world_entry = null;
    }
    return routes;
}

pub fn siblingRoomId(allocator: std.mem.Allocator, room: []const u8, number: u8) ![]const u8 {
    const prefix = room[0 .. std.mem.lastIndexOf(u8, room, "_room_") orelse return error.UnsupportedRoom];
    return std.fmt.allocPrint(allocator, "{s}_room_{d}", .{ prefix, number });
}

pub fn terminalSelfAlign(data: []const u8, instruction: region.FieldInstruction, interaction: bool) bool {
    const row = instruction.row;
    // This is the reference's ordinary-scene alignment projection. A
    // same-room interaction may intentionally reload actor constructors.
    return !interaction and row.op == 3 and row.operands.len == 3 and row.operands[0] < 0x80 and row.operands[1] < 254 and row.operands[2] < 254 and
        instruction.successors.len == 0 and std.mem.startsWith(u8, sourceTail(data, instruction.end), &.{0xFD});
}

// MAIN's local request has no same-room bypass. Do not project it to alignment
// when a preceding story write can retire the interaction's own constructor.
pub fn constructorReload(data: []const u8, classifier_pc: ?usize, graph: region.FieldGraph, instruction: region.FieldInstruction) bool {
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

pub fn packetValue(allocator: std.mem.Allocator, value: anytype) !std.json.Value {
    const bytes = try std.json.Stringify.valueAlloc(allocator, value, .{ .emit_null_optional_fields = false });
    defer allocator.free(bytes);
    return std.json.parseFromSliceLeaky(std.json.Value, allocator, bytes, .{ .allocate = .alloc_always });
}
