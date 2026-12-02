//! Story-specific scene recognizers and lowering helpers.
const std = @import("std");
const script_match = @import("../field_script_match.zig");
const roomActionLayout = common_mod.roomActionLayout;
const matchesAction = common_mod.matchesAction;
const zon_load = @import("zon_load");
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const items = @import("../items.zig");
const region = @import("../region.zig");
const field_ast = @import("../field_ast.zig");
const callback_scenes = @import("../field_callback_scenes.zig");
const CallbackScene = callback_scenes.Scene;
const choreography = @import("../field_graph_choreography.zig");
const command_builder = @import("../field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const CommandList = std.ArrayList(CommandBuilder);
const CommandKind = field_ast.CommandKind;
const ServiceKind = @typeInfo(@FieldType(field_ast.Command, "facility")).optional.child;
const AreaAction = @typeInfo(@FieldType(field_ast.Command, "area")).optional.child;
const AreaBuilder = command_builder.Record(AreaAction);
const InventoryBuilder = command_builder.Record(field_ast.InventoryEdit);
const room_dialogue = @import("../field_dialogue_pool.zig");
const DialogueAnchors = room_dialogue.DialogueAnchors;
const TextList = room_dialogue.TextList;
const internBodyText = room_dialogue.internBodyText;
const appendBoxDialogue = room_dialogue.appendBoxDialogue;
const DialoguePool = room_dialogue.DialoguePool;
const tokens_mod = @import("../field_tokens.zig");
const speakerTokens = tokens_mod.speakerTokens;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const Predicate = pred_mod.Predicate;
const storyFlagTyped = pred_mod.storyFlagTyped;
const event_schema = @import("event_runtime").schema;

const types_mod = @import("types.zig");
const common_mod = @import("common.zig");
const exits_mod = @import("exits.zig");
const initializers_mod = @import("initializers.zig");
const ActionRoom = types_mod.ActionRoom;
const ActorList = types_mod.ActorList;
const Compiled = types_mod.Compiled;
const CountJoin = types_mod.CountJoin;
const CounterMenu = types_mod.CounterMenu;
const CrystalGifts = types_mod.CrystalGifts;
const DepartureSource = types_mod.DepartureSource;
const DirectWarp = types_mod.DirectWarp;
const EventActors = types_mod.EventActors;
const EventPrograms = types_mod.EventPrograms;
const Facility = types_mod.Facility;
const FadePlacement = types_mod.FadePlacement;
const FlaggedScene = types_mod.FlaggedScene;
const GateReset = types_mod.GateReset;
const GraphHandoff = types_mod.GraphHandoff;
const GraphMotion = types_mod.GraphMotion;
const GraphService = types_mod.GraphService;
const GuardedChoices = types_mod.GuardedChoices;
const LinearSpatialReply = types_mod.LinearSpatialReply;
const MenuTarget = types_mod.MenuTarget;
const OrdinaryCastScene = types_mod.OrdinaryCastScene;
const PartyDeparture = types_mod.PartyDeparture;
const PlacementCell = types_mod.PlacementCell;
const PopulationEntities = types_mod.PopulationEntities;
const PopulationPrograms = types_mod.PopulationPrograms;
const QualifiedAction = types_mod.QualifiedAction;
const RecruitConversation = types_mod.RecruitConversation;
const RoomGraph = types_mod.RoomGraph;
const SceneryRelocation = types_mod.SceneryRelocation;
const SeifuBattle = types_mod.SeifuBattle;
const SeifuSequence = types_mod.SeifuSequence;
const ServiceExtents = types_mod.ServiceExtents;
const SimpleInteraction = types_mod.SimpleInteraction;
const SlotJoin = types_mod.SlotJoin;
const SourceExtent = types_mod.SourceExtent;
const TemporaryCast = types_mod.TemporaryCast;
const TokenList = types_mod.TokenList;
const command = types_mod.command;
const population_types = types_mod.population_types;
const required_recruit_party = types_mod.required_recruit_party;
const appendFade = common_mod.appendFade;
const appendFieldBattle = common_mod.appendFieldBattle;
const appendHeroAlignment = common_mod.appendHeroAlignment;
const appendPartyChange = common_mod.appendPartyChange;
const appendWarHandoff = common_mod.appendWarHandoff;
const authoredDialogue = common_mod.authoredDialogue;
const callbackWords = common_mod.callbackWords;
const chestGuard = common_mod.chestGuard;
const destinationGrid = common_mod.destinationGrid;
const discoveredChest = common_mod.discoveredChest;
const finishChoiceProgram = common_mod.finishChoiceProgram;
const fortressChest = common_mod.fortressChest;
const gateInitializer = common_mod.gateInitializer;
const gateSwap = common_mod.gateSwap;
const graphCallback = common_mod.graphCallback;
const graphClosedInn = common_mod.graphClosedInn;
const graphCustomization = common_mod.graphCustomization;
const graphRecoveryMenu = common_mod.graphRecoveryMenu;
const handoffAt = common_mod.handoffAt;
const initializerActor = common_mod.initializerActor;
const pointerAt = common_mod.pointerAt;
const readU16 = common_mod.readU16;
const readU32 = common_mod.readU32;
const roomTransition = common_mod.roomTransition;
const sceneryStageSource = common_mod.sceneryStageSource;
const sourceTail = common_mod.sourceTail;
const startsWithAny = common_mod.startsWithAny;
const storyFlagEdit = common_mod.storyFlagEdit;
const takeBytes = common_mod.takeBytes;
const worldTransition = common_mod.worldTransition;
const wrappedSourceOnlyRequest = common_mod.wrappedSourceOnlyRequest;
const graphResetExit = exits_mod.graphResetExit;
const reviewedWarpRequest = exits_mod.reviewedWarpRequest;
const terminalSelfAlign = exits_mod.terminalSelfAlign;
const toranDeparturePhase = exits_mod.toranDeparturePhase;
const gregminsterReturnPhase = initializers_mod.gregminsterReturnPhase;

pub fn teoDuelRoom(room: []const u8) bool {
    return std.mem.eql(u8, room, "vb7d_room_0") or std.mem.eql(u8, room, "vb7d_room_1");
}

pub fn teoDuelSource(data: []const u8, main_body: []const u8, number: u8, record: region.RoomRecord, entities: []const region.Entity, entries: []const catalog_reader.CatalogEntry) !bool {
    if (number > 1) return false;
    const entity_count: usize = if (number == 0) 22 else 13;
    if (entities.len != entity_count or !roomActionLayout(data, record, entities, 0xBF2C, entity_count)) return false;
    const requests: []const u8 = if (number == 0) &.{0x59} else &.{ 0x4F, 0x4C };
    for (entities) |entity| {
        if (gateInitializer(entity) and !region.sourceOnlyStaging(sourceTail(data, entity.stream_offsets[2]), .{ .main_requests = requests })) return false;
    }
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

pub fn hallDeparture(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xD3, 0x80, 0x0B, 5, 0x1C, 0, 0, 0x24, 2, 0x0C, 0x46 });
}

pub fn hallLocalPoint(warp: DirectWarp, destination: []const u8) bool {
    // Overlay slot 1 resolves the adjoining room, not a world-map entry.
    return warp.point == 1 and warp.room == 0 and warp.x == 51 and warp.y == 13 and
        std.mem.eql(u8, destination, "vi2_room_0");
}

pub fn hallDepartureCallback(instruction: region.FieldInstruction) bool {
    // The reference retains the dialogue and exit, not either callback's
    // actor/camera playback. The graph decoder has verified both bodies.
    return instruction.callback == .cursor_only and
        (std.mem.eql(u8, instruction.row.operands, &.{ 0x0E, 12, 14 }) or
            std.mem.eql(u8, instruction.row.operands, &.{ 0x19, 5, 12, 11, 6, 20, 11 }));
}

/// Combine contiguous X/Y writes to the same actor. The Y instruction may
/// be skipped only when every path to it also executes the X instruction.
pub fn pairedPlacement(graph: region.FieldGraph, i: usize, targets: *const std.AutoHashMap(usize, void)) !?PlacementCell {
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

pub fn appendGraphHeroPlacement(allocator: std.mem.Allocator, grid: collision.Grid, cmds: *CommandList, x: u8, y: u8) !void {
    const cell = grid.nearestWalkable(x, y) orelse return error.UnsupportedRoom;
    if (cell.x != @as(i64, x) * 8 or cell.y != @as(i64, y) * 8) return error.UnsupportedScript;
    var placement = command(.place_hero);
    placement.set(.x, @intCast(cell.x));
    placement.set(.y, @intCast(cell.y));
    try cmds.append(allocator, placement);
}

pub fn compileFixedDiceRoute(allocator: std.mem.Allocator, target: MenuTarget, index: usize, id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands: CommandList = .empty;
    try commands.append(allocator, command(.fixed_dice));
    try commands.append(allocator, roomTransition(target.destination, target.spawn));
    var anchors: DialogueAnchors = .empty;
    return finishChoiceProgram(allocator, id, index, .none, conditions, selection, commands, &anchors);
}

pub fn identifyEntityScenes(allocator: std.mem.Allocator, data: []const u8, entities: []const region.Entity) ![]?CallbackScene {
    const scenes = try allocator.alloc(?CallbackScene, entities.len);
    errdefer allocator.free(scenes);
    for (entities, scenes) |entity, *scene| {
        scene.* = if (entity.stream_offsets[2]) |start| try callback_scenes.identify(allocator, data, start) else null;
    }
    return scenes;
}

pub fn graphEntryScene(allocator: std.mem.Allocator, data: []const u8, graph: region.FieldGraph, entity: region.Entity, entry_scene: ?CallbackScene) !?CallbackScene {
    const first = graph.instructions[0].row.pc;
    if (entity.stream_offsets[2] == first) return entry_scene;
    return callback_scenes.identify(allocator, data, first);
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

pub fn kirinjiRewardRoom(data: []const u8, entities: []const region.Entity, scenery_count: u16, action: ?QualifiedAction) bool {
    if (entities.len != 3) return false;
    const reward = entities[1];
    if (reward.flags != 2 or reward.id != 0 or reward.x_half != 19 or reward.y_half != 16 or
        reward.stream_offsets[0] != null or
        !std.mem.startsWith(u8, sourceTail(data, reward.stream_offsets[1]), &.{ 8, 13, 16, 5, 6 })) return false;
    const stage = sceneryStageSource(data, entities[2]) orelse return false;
    if (!std.mem.eql(u8, &stage.guard, &.{ 7, 13, 16 }) or stage.object != 12 or stage.object >= scenery_count) return false;
    const graph = (action orelse return false).graph;
    const rows = graph.instructions;
    // The prop hide introduces the reward conversation. Verify the reward
    // request and its one-time story bit at the end of that conversation.
    if (rows.len < 4 or rows[2].row.op != 0x0F or !std.mem.eql(u8, rows[2].row.operands, &.{12})) return false;
    const grant, const flag, const done = rows[rows.len - 3 ..][0..3].*;
    return grant.row.op == 0x50 and std.mem.eql(u8, grant.row.operands, &.{ 0, 0xAF }) and
        flag.row.op == 9 and std.mem.eql(u8, flag.row.operands, &.{ 13, 16 }) and done.row.op == 0xFD;
}

pub fn compileGraphCustomization(allocator: std.mem.Allocator, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool, facility: Facility) !Compiled {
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

// A six-member party gets a dismissal prompt before the two paths rejoin.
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
        result = .{ .callback = instruction.row.pc, .control = branch.end + 9, .alternate = branch.end + 19, .join = join, .member = member };
    }
    return result;
}

pub fn graphGateReset(data: []const u8, entities: []const region.Entity, count: usize, width: usize, height: usize) ?GateReset {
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

pub fn greatForestGreeting(graph: region.FieldGraph) bool {
    const rows = graph.instructions;
    if (rows.len < 3 or rows[0].row.op != 0x10 or !std.mem.eql(u8, rows[0].row.operands, &.{ 33, 35 })) return false;
    const write = rows[rows.len - 2];
    const done = rows[rows.len - 1];
    return write.row.op == 9 and std.mem.eql(u8, write.row.operands, &.{ 15, 16 }) and done.row.op == 0xFD and
        graph.hasInstruction(0x12, &.{ 0, 4 }) and graph.hasInstruction(0x1C, &.{ 0, 0, 2 });
}

pub fn greatForestEntry(data: []const u8, main_body: []const u8, entities: []const region.Entity, room: []const u8, actions: []const ?QualifiedAction) bool {
    if (!std.mem.eql(u8, room, "vb6_room_0") or entities.len != 10 or !wrappedSourceOnlyRequest(data, entities[6], room)) return false;
    const greeting = entities[7];
    return greeting.flags == 3 and greeting.id == 136 and
        std.mem.startsWith(u8, sourceTail(data, greeting.stream_offsets[1]), &.{ 0x0B, 30, 36, 0x0C, 37, 37, 7, 15, 8, 8, 15, 0x10, 6 }) and
        greatForestGreeting((actions[7] orelse return false).graph) and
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

pub fn graphRelocationBody(data: []const u8, pc: usize, relocation: SceneryRelocation) bool {
    return pc >= 6 and pc <= data.len and std.mem.eql(u8, data[pc - 6 .. pc], &.{ 9, relocation.flag[0], relocation.flag[1], 0x41, 0xF3, 0x30 }) and
        std.mem.startsWith(u8, data[pc..], &relocation.swap) and
        std.mem.startsWith(u8, data[pc + relocation.swap.len ..], &.{0x31});
}

pub fn graphSavePoint(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x46, 0x43, 7, 0xFF, 0xFD });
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

pub fn graphOverlayFacility(data: []const u8, main: []const u8, index: u8, extents: ServiceExtents) ?ServiceKind {
    const extent = graphServiceExtent(data, main, index) orelse return null;
    inline for (.{ "storage", "tablet", "library" }) |name| {
        if (@field(extents, name)) |expected| {
            if (extent.lba == expected.lba and extent.size == expected.size) return @field(ServiceKind, name);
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
    for ([_]struct { usize, script_match.Rule }{
        .{ 4, .{ .opening = &.{ 48, 7, 10, 1, 36 }, .cues = &.{
            .{ .op = .actor_parameter, .operands = &.{ 10, 2, 30 } },
            .{ .op = .actor_release, .operands = &.{0} },
            .{ .op = .end_setup, .operands = &.{} },
        } } },
        .{ 5, .{ .opening = &.{ 65, 89, 16, 31, 30 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 0, 2 } },
            .{ .op = .party_leave, .operands = &.{109} },
            .{ .op = .set_story, .operands = &.{ 9, 32 } },
        } } },
        .{ 7, .{ .opening = &.{ 48, 17, 128, 2 }, .cues = &.{
            .{ .op = .actor_placement, .operands = &.{ 3, 2, 0, 28, 34, 1, 0, 31, 37, 35, 0, 34, 34 } },
            .{ .op = .end_setup, .operands = &.{} },
        } } },
        .{ 8, .{ .opening = &.{ 10, 20, 17, 64, 1 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 0, 35 } },
            .{ .op = .dialogue_page, .operands = &.{ 0, 2, 39 } },
            .{ .op = .set_story, .operands = &.{ 10, 4 } },
        } } },
        .{ 9, .{ .opening = &.{ 16, 53, 10, 17, 128, 0 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 0, 1 } },
            .{ .op = .set_story, .operands = &.{ 6, 64 } },
            .{ .op = .transfer, .operands = &.{ 1, 37, 9 } },
        } } },
        .{ 11, .{ .opening = &.{ 23, 0, 28, 1, 0, 3 }, .shape = .{ .choices = 2, .ends = 3 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 0, 2 } },
            .{ .op = .dialogue_page, .operands = &.{ 0, 0, 28 } },
            .{ .op = .set_story, .operands = &.{ 6, 32 } },
        } } },
        .{ 15, .{ .opening = &.{ 17, 1, 2, 11, 1 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 1, 1 } },
            .{ .op = .dialogue_page, .operands = &.{ 1, 0, 30 } },
            .{ .op = .actor_track_batch, .operands = &.{ 128, 0, 3, 5 } },
        } } },
    }) |w| {
        if (!matchesAction(data, entities[w[0]], w[1])) return false;
    }
    return true;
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

pub fn prisonGrantSource(data: []const u8, later: bool) bool {
    const sites: [4]usize = if (later) .{ 0x3C800, 0x3C851, 0x3C868, 0x3C8C5 } else .{ 0x2EC58, 0x2ECAB, 0x2ECC4, 0x2ED21 };
    for (sites, [_][]const u8{ &.{ 9, 230, 64 }, &.{ 0x50, 0, 0x5A }, &.{ 9, 230, 128 }, &.{ 0x50, 0, 0x57 } }) |pc, bytes| {
        if (!std.mem.startsWith(u8, sourceTail(data, pc), bytes)) return false;
    }
    return true;
}

pub fn addCastleRescue(allocator: std.mem.Allocator, data: []const u8, room: []const u8, bodies: *TextList, anchors: *DialogueAnchors, actors: *ActorList, content_actors: *EventActors, population: *PopulationEntities, pop_programs: *PopulationPrograms, programs: *EventPrograms, story_indices: *[256]bool) !void {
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

pub fn graphOptionalGame(data: []const u8, entity: region.Entity) ?ServiceKind {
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

pub fn partyMember(ids: []const ?[]const u8, index: u8) ![]const u8 {
    if (index >= ids.len) return error.UnsupportedScript;
    return ids[index] orelse error.UnsupportedScript;
}

// MAIN 0x80139134 looks up the member. Mode zero reads an unsigned count at
// 0x8013916C, advances that record and calls its finalizer at 0x80139200.
// The advance_character command represents positive counts through 99.
pub fn fixedCharacterGrowth(args: []const u8, party_ids: []const ?[]const u8) !CommandBuilder {
    if (args.len != 3 or args[0] != 0 or args[2] == 0 or args[2] > 99)
        return error.UnsupportedScript;
    const member = try partyMember(party_ids, args[1]);
    return .from(.{ .kind = .advance_character, .character = member, .level_advances = args[2] });
}

pub fn appendPartyLoadAndGrowth(allocator: std.mem.Allocator, cmds: *CommandList, args: []const u8, party_ids: []const ?[]const u8) !void {
    const growth = try fixedCharacterGrowth(args, party_ids);
    try appendPartyChange(allocator, cmds, .party_load, growth.value.character.?);
    try cmds.append(allocator, growth);
}

// These existing recruit sequences also project a party change into the packet.
pub fn fixedGrowthJoin(graph: region.FieldGraph, i: usize, ctx: *const GraphMotion, is_target: bool) bool {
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

pub fn reserveRecruit(graph: region.FieldGraph, i: usize, party_ids: []const ?[]const u8) ?[]const u8 {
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
pub fn graphReserveTail(graph: region.FieldGraph, i: usize, party_ids: []const ?[]const u8) bool {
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

pub fn releasesRecruitedActor(graph: region.FieldGraph, i: usize, party_ids: []const ?[]const u8) bool {
    const rows = graph.instructions;
    if (i < 2 or rows[i].row.op != 0x3A) return false;
    if (rows[i - 1].row.op == 0x24) return graphFadeReserve(graph, i - 2, party_ids);
    if (i < 3 or rows[i - 1].row.op != 0x33) return false;
    const growth = if (rows[i - 3].row.op == 0x4C and i >= 4) i - 4 else i - 3;
    return graphReserveTail(graph, growth, party_ids);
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
    if (actor.id == 34 and entities.len == 2 and
        std.mem.startsWith(u8, guard, &.{ 7, 0xC3, 4, 8, 0xC3, 8, 5, 6 }) and
        std.mem.startsWith(u8, class, &.{ 7, 0xC3, 4, 8, 0xC3, 8, 6 }) and
        matchesAction(data, actor, .{ .opening = &.{ 9, 195, 8, 16, 23, 21 }, .cues = &.{
            .{ .op = .recruit, .operands = &.{34} },
            .{ .op = .speaker, .operands = &.{ 0, 2 } },
            .{ .op = .dialogue_page, .operands = &.{ 0, 0, 42 } },
        } })) return .retreat;
    if (actor.id != 24 or entities.len != 3 or
        !std.mem.startsWith(u8, guard, &.{ 7, 0xC7, 0x20, 8, 0xC8, 1, 5, 6 }) or
        !std.mem.startsWith(u8, class, &.{ 7, 0xC7, 0x20, 8, 0xC8, 1, 6 }) or
        !matchesAction(data, actor, .{ .opening = &.{ 65, 83, 9, 200, 1 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 0, 24 } },
            .{ .op = .recruit, .operands = &.{24} },
            .{ .op = .transfer, .operands = &.{ 0, 28, 60 } },
        } })) return null;
    const recruit = entities[1];
    if (recruit.flags != 3 or recruit.id != 102 or
        !std.mem.startsWith(u8, sourceTail(data, recruit.stream_offsets[0]), &.{ 0x11, 102, 0x14, 0xFF, 3, 7, 0xA2, 2, 7, 0xA2, 4, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, recruit.stream_offsets[1]), &.{ 5, 6 }) or
        !matchesAction(data, recruit, .{ .opening = &.{ 11, 1, 18, 0, 102 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 0, 102 } },
            .{ .op = .recruit, .operands = &.{102} },
            .{ .op = .item_award, .operands = &.{ 0, 102, 12 } },
        } })) return null;
    return .return_to_town;
}

// The ordinary cast program is linear; check it in full and bind it to
// its original guard and resident before admitting the room composition.
pub fn ordinaryCastScene(data: []const u8, entities: []const region.Entity, index: usize) ?OrdinaryCastScene {
    const actor = entities[index];
    const guard = sourceTail(data, actor.stream_offsets[1]);
    if (actor.flags == 0 and actor.id == 0 and actor.x_half == 0 and actor.y_half == 0 and actor.stream_offsets[0] == null) {
        if (entities.len == 7 and index == 4 and
            std.mem.startsWith(u8, guard, &.{ 7, 8, 0x40, 8, 8, 0x80, 6 }) and
            matchesAction(data, actor, .{ .opening = &.{ 16, 29, 25, 17, 128, 2 }, .cues = &.{
                .{ .op = .speaker, .operands = &.{ 1, 2 } },
                .{ .op = .dialogue_page, .operands = &.{ 1, 0, 70 } },
                .{ .op = .set_story, .operands = &.{ 8, 128 } },
            } })) return .sarady_arrival;
        if (entities.len == 11 and index >= 2 and index <= 4) {
            const shape: struct { guard: []const u8, action: script_match.Rule } = switch (index) {
                2 => .{ .guard = &.{ 0x0B, 26, 36, 0x0C, 19, 19, 7, 10, 8, 8, 10, 16, 6 }, .action = .{ .opening = &.{ 50, 0, 3, 3, 0, 0, 5 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
                    .{ .op = .speaker, .operands = &.{ 1, 117 } },
                    .{ .op = .dialogue_page, .operands = &.{ 1, 0, 109 } },
                    .{ .op = .transfer, .operands = &.{ 2, 23, 7 } },
                } } },
                3 => .{ .guard = &.{ 0x0B, 26, 36, 0x0C, 19, 19, 8, 33, 64, 8, 10, 8, 6 }, .action = .{ .opening = &.{ 50, 0, 3, 3, 0, 0, 5 }, .cues = &.{
                    .{ .op = .dialogue_box, .operands = &.{ 1, 0 } },
                    .{ .op = .actor_track_batch, .operands = &.{ 1, 3, 3, 2, 0, 5 } },
                } } },
                4 => .{ .guard = &.{ 0x0B, 28, 34, 0x0C, 21, 21, 8, 33, 64, 7, 10, 16, 6 }, .action = .{ .opening = &.{ 50, 0, 3, 2, 5 }, .cues = &.{
                    .{ .op = .dialogue_box, .operands = &.{ 1, 0 } },
                    .{ .op = .actor_track_batch, .operands = &.{ 1, 3, 2, 2, 0, 5 } },
                } } },
                else => unreachable,
            };
            if (std.mem.startsWith(u8, guard, shape.guard) and matchesAction(data, actor, shape.action)) return .kwaba_gate;
            return null;
        }
    }
    if (entities.len == 8 and index >= 3 and index <= 5 and actor.flags == 0 and actor.id == 0 and
        actor.x_half == 0 and actor.y_half == 0 and actor.stream_offsets[0] == null)
    {
        const shape: struct { guard: []const u8, action: script_match.Rule } = switch (index) {
            3 => .{ .guard = &.{ 0x0B, 8, 22, 0x0C, 24, 24, 7, 14, 8, 8, 14, 16, 8, 14, 32, 6 }, .action = .{ .opening = &.{ 16, 15, 24, 59, 4, 8, 2, 1, 35 }, .cues = &.{
                .{ .op = .end_setup, .operands = &.{} },
                .{ .op = .speaker, .operands = &.{ 0, 1 } },
                .{ .op = .dialogue_box, .operands = &.{ 0, 4 } },
            } } },
            4 => .{ .guard = &.{ 0x0B, 8, 22, 0x0C, 24, 24, 7, 14, 8, 8, 14, 16, 7, 14, 32, 6 }, .action = .{ .opening = &.{ 16, 15, 24, 59, 4, 8, 2, 1, 35 }, .cues = &.{
                .{ .op = .end_setup, .operands = &.{} },
                .{ .op = .speaker, .operands = &.{ 1, 2 } },
                .{ .op = .dialogue_box, .operands = &.{ 1, 3 } },
            } } },
            5 => .{ .guard = &.{ 0x0B, 8, 22, 0x0C, 24, 24, 7, 14, 8, 7, 14, 16, 8, 14, 32, 8, 46, 64, 6 }, .action = .{ .opening = &.{ 16, 15, 24, 59, 4, 8, 2, 1, 35 }, .cues = &.{
                .{ .op = .speaker, .operands = &.{ 1, 2 } },
                .{ .op = .dialogue_box, .operands = &.{ 1, 7 } },
                .{ .op = .set_story, .operands = &.{ 46, 64 } },
            } } },
            else => unreachable,
        };
        if (std.mem.startsWith(u8, guard, shape.guard) and matchesAction(data, actor, shape.action)) return .kouan_storehouse;
        return null;
    }
    if (!std.mem.startsWith(u8, sourceTail(data, actor.stream_offsets[0]), &.{6})) return null;
    if (entities.len == 3 and index == 2 and actor.flags == 3 and actor.id == 14 and actor.x_half == 254 and actor.y_half == 254 and
        std.mem.startsWith(u8, guard, &.{ 0x0B, 26, 26, 0x0C, 26, 31, 8, 0x10, 4, 7, 0x10, 2, 6 }) and
        matchesAction(data, actor, .{ .opening = &.{ 16, 16, 25, 7, 0, 1, 24 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 0, 14 } },
            .{ .op = .dialogue_page, .operands = &.{ 0, 0, 2 } },
            .{ .op = .set_story, .operands = &.{ 16, 4 } },
        } })) return .forest;
    if (entities.len == 6 and index == 1 and actor.flags == 7 and actor.id == 125 and actor.x_half == 13 and actor.y_half == 17 and
        std.mem.startsWith(u8, guard, &.{ 8, 0x25, 0x20, 0x0E, 76, 6 }) and
        matchesAction(data, actor, .{ .opening = &.{ 16, 23, 18, 50, 0, 4, 4, 0, 5, 1 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 0, 76 } },
            .{ .op = .dialogue_box, .operands = &.{ 0, 45 } },
            .{ .op = .set_story, .operands = &.{ 37, 32 } },
        } })) return .party_visit;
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
        matchesAction(data, entities[1], .{ .opening = &.{ 11, 0, 18, 0, 11 }, .cues = &.{
            .{ .op = .recruit, .operands = &.{43} },
            .{ .op = .item_award, .operands = &.{ 0, 43, 36 } },
            .{ .op = .set_story, .operands = &.{ 37, 2 } },
        } }) and
        matchesAction(data, entities[2], .{ .opening = &.{ 11, 0, 18, 0, 11 }, .cues = &.{
            .{ .op = .dialogue_page, .operands = &.{ 0, 0, 15 } },
            .{ .op = .clear_story, .operands = &.{ 37, 4 } },
        } }) and
        matchesAction(data, entities[3], .{ .opening = &.{ 16, 23, 24, 17, 128, 0 }, .shape = .{ .choices = 1, .ends = 2 }, .cues = &.{
            .{ .op = .battle, .operands = &.{0} },
            .{ .op = .set_story, .operands = &.{ 45, 32 } },
            .{ .op = .speaker, .operands = &.{ 0, 11 } },
        } })) return .challenge;
    if (entities.len != 11 or owners[5] != 4 or owners[6] != 4 or owners[7] != 4 or owners[9] != 8 or
        entities[4].flags != 3 or entities[4].id != 125 or entities[8].flags != 3 or entities[8].id != 84 or
        !std.mem.startsWith(u8, sourceTail(data, entities[5].stream_offsets[1]), &.{ 0x11, 54, 7, 0xA3, 0x10, 0x17, 0xA0, 5, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[8].stream_offsets[1]), &.{ 7, 0xA3, 0x40, 8, 0xA3, 0x80, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entities[9].stream_offsets[1]), &.{ 5, 6 }) or
        !matchesAction(data, entities[5], .{ .opening = &.{ 65, 150, 73, 253, 160 }, .shape = .{ .choices = 1, .ends = 2 }, .cues = &.{
            .{ .op = .dialogue_page, .operands = &.{ 1, 2, 19 } },
        } }) or
        !matchesAction(data, entities[8], .{ .opening = &.{ 11, 2, 18, 0, 84 }, .cues = &.{
            .{ .op = .set_story, .operands = &.{ 163, 128 } },
            .{ .op = .speaker, .operands = &.{ 0, 84 } },
            .{ .op = .recruit, .operands = &.{84} },
        } }) or
        !matchesAction(data, entities[9], .{ .opening = &.{ 11, 2, 18, 0, 84 }, .cues = &.{
            .{ .op = .dialogue_page, .operands = &.{ 0, 2, 30 } },
            .{ .op = .set_story, .operands = &.{ 163, 32 } },
            .{ .op = .battle, .operands = &.{ 255, 15 } },
        } })) return null;
    for (entities[1..4]) |inn| {
        if (inn.flags != 2 or inn.id != 0 or inn.stream_offsets[0] != null or
            !std.mem.startsWith(u8, sourceTail(data, inn.stream_offsets[1]), &.{ 5, 6 }) or
            !matchesAction(data, inn, .{ .opening = &.{ 23, 128, 4, 1, 4 }, .shape = .{ .choices = 1, .ends = 3 }, .cues = &.{
                .{ .op = .speaker, .operands = &.{ 1, 8 } },
                .{ .op = .dialogue_box, .operands = &.{ 1, 5 } },
            } })) return null;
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

pub fn townParkedCallback(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 3 and entity.id != 0 and entity.x_half >= 254 and entity.y_half >= 254 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6}) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        (std.mem.startsWith(u8, raw, &.{ 0x3D, 0x1B, 0, 0x0F, 0x3D, 0x1B, 0x0F, 1, 0xFD }) or
            std.mem.startsWith(u8, raw, &.{ 0x3D, 0x1B, 0x0F, 0, 0xFD }));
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

pub fn dockUpgrade(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (entity.flags != 3 or entity.id != 20 or entity.x_half != 255 or entity.y_half != 255 or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0xE7, 0x10, 8, 0xE7, 0x20, 5, 6 }) or
        !std.mem.startsWith(u8, raw, &.{ 0x10, 0x12, 0x2A, 0x11, 0x80, 2 }) or raw.len < 0xAB) return false;
    return region.isDevelopedDockPartyQuery(data) and
        std.mem.indexOf(u8, raw[0x40..0x60], &.{ 0x2F, 0x82, 0xFC, 0x3D, 3, 32, 0x2F, 2, 0xF8, 9, 0xE7, 0x20, 9, 0xC7, 1, 0x45, 0x43, 0x45, 0x14, 0x4A, 0, 32 }) != null and
        std.mem.indexOf(u8, raw[0x77..0x80], &.{ 0x42, 0x0C, 3, 0xFB, 9, 100, 75 }) != null and
        std.mem.indexOf(u8, raw[0x44..0xAB], &.{ 0x3D, 3, 32, 0x2F, 2, 0xFF }) != null;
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

pub fn compileKwandaChoice(a: std.mem.Allocator, data: []const u8, graph: region.FieldGraph, room: []const u8, id: []const u8, index: usize, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool) !Compiled {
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

pub fn appendSoniereEscape(allocator: std.mem.Allocator, graph: region.FieldGraph, routes: []const GraphHandoff, cmds: *CommandList) !void {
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

pub fn appendSoniereGate(allocator: std.mem.Allocator, data: []const u8, section: usize, graph: region.FieldGraph, opening: bool, cmds: *CommandList) !void {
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

pub fn compileDockUpgrade(allocator: std.mem.Allocator, room: []const u8, program_id: []const u8, index: usize, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool) !Compiled {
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

pub fn manorInnReset(data: []const u8, pc: usize) bool {
    return pc >= 8 and std.mem.startsWith(u8, data[pc - 8 ..], &.{ 0x29, 47, 64, 0x29, 47, 128, 0x41, 0x64, 3 });
}

pub fn hydraScene(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 0 and entity.id == 0 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, raw, &.{ 7, 6, 1, 19, 7, 6, 2, 29, 0x3A, 0, 0x10, 19, 35 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 512)], &.{ 9, 25, 16, 0x2A, 3, 0xFC, 12, 0, 29, 18, 0xFD }) != null;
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

pub fn hideoutReply(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 145 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x0B, 5, 4, 0, 24, 2, 0x0C, 0xFD });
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

pub fn compileVaultLock(allocator: std.mem.Allocator, dialogue: *DialoguePool, room: []const u8, id: []const u8, index: usize, conditions: []const Term, selection: []const field_ast.Selection, static: u16) !Compiled {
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

pub fn rocklandScript(room: []const u8, index: usize, graph: region.FieldGraph) bool {
    if (!std.mem.eql(u8, room, "va2_room_0")) return false;
    const rows = graph.instructions;
    if (rows.len < 3 or rows[0].row.op != 0x10) return false;
    const last = rows[rows.len - 1];
    switch (index) {
        22, 23, 32 => {
            const flag: u8 = switch (index) {
                22 => 4,
                23 => 0x20,
                32 => 8,
                else => unreachable,
            };
            const write = rows[rows.len - 2];
            if (write.row.op != 9 or !std.mem.eql(u8, write.row.operands, &.{ 7, flag }) or
                write.successors.len != 1 or write.successors[0] != last.row.pc) return false;
            if (index == 22) return last.row.op == 3 and std.mem.eql(u8, last.row.operands, &.{ 0, 36, 24 });
            return last.row.op == 0xFD;
        },
        35...37 => {
            if (last.row.op != 0xFD or rows.len < 5) return false;
            for (rows[0 .. rows.len - 4], 0..) |choice, i| {
                if (choice.row.op != 0x2F or !std.mem.eql(u8, choice.row.operands, &.{ 0x82, 0xFC }) or choice.successors.len != 2) continue;
                const close, const write, const battle, const done = rows[i + 1 ..][0..4].*;
                if (choice.successors[0] == close.row.pc and close.row.op == 0x46 and
                    write.row.pc == close.end and write.row.op == 9 and std.mem.eql(u8, write.row.operands, &.{ 0x22, 8 }) and
                    battle.row.pc == write.end and battle.row.op == 0x47 and std.mem.eql(u8, battle.row.operands, &.{0}) and
                    done.row.pc == battle.end and done.row.op == 0xFD) return true;
            }
            return false;
        },
        else => return false,
    }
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
pub fn terminalTrackBattleSource(data: []const u8, entities: []const region.Entity, scenes: []const ?CallbackScene, index: usize) bool {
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
        const guard = sourceTail(data, entity.stream_offsets[1]);
        if (entity.stream_offsets[2] == 0x24918 and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 6, 0xFF, 1, 0 }) and
            std.mem.startsWith(u8, guard, &.{ 0x0B, 28, 28, 0x0C, 36, 40, 7, 3, 0x20, 8, 3, 0x40, 6 }) and
            matchesAction(data, entity, .{ .opening = &.{ 16, 16, 32, 59, 5, 8, 2, 108, 6, 1 }, .cues = &.{
                .{ .op = .speaker, .operands = &.{ 0, 114 } },
                .{ .op = .dialogue_page, .operands = &.{ 0, 0, 35 } },
                .{ .op = .set_story, .operands = &.{ 3, 64 } },
            } }))
            return .entrance;
        if (entity.stream_offsets[2] == 0x249C4 and entity.stream_offsets[0] == null and
            std.mem.startsWith(u8, guard, &.{ 7, 4, 1, 8, 24, 0x80, 6 }) and
            matchesAction(data, entity, .{ .opening = &.{ 50, 128, 2, 3, 3, 3, 2, 4, 3, 14 }, .cues = &.{
                .{ .op = .speaker, .operands = &.{ 1, 114 } },
                .{ .op = .dialogue_page, .operands = &.{ 1, 0, 94 } },
                .{ .op = .set_story, .operands = &.{ 24, 128 } },
            } }))
            return .summit_return;
        return null;
    }
    if (entity.flags != 0 or entity.id != 0 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    const pc = entity.stream_offsets[2] orelse return null;
    const shape: struct { phase: SeifuSequence, guard: [13]u8, action: script_match.Rule } = switch (room) {
        9 => switch (pc) {
            0x24F80 => .{ .phase = .ant_first, .guard = .{ 7, 3, 0x20, 0x0B, 42, 43, 0x0C, 22, 22, 8, 3, 0x80, 6 }, .action = .{ .opening = &.{ 16, 31, 20, 77, 0, 5 }, .cues = &.{
                .{ .op = .actor_motion, .operands = &.{ 2, 5 } },
                .{ .op = .battle, .operands = &.{0} },
            } } },
            0x24F8C => .{ .phase = .ant_second, .guard = .{ 7, 3, 0x20, 0x0B, 31, 31, 0x0C, 20, 20, 8, 3, 0x80, 6 }, .action = .{ .opening = &.{ 50, 128, 0, 0, 4, 1, 7, 3, 5 }, .shape = .{ .choices = 1 }, .cues = &.{
                .{ .op = .speaker, .operands = &.{ 0, 108 } },
                .{ .op = .party_leave, .operands = &.{ 252, 6 } },
                .{ .op = .battle, .operands = &.{1} },
            } } },
            0x250D8 => .{ .phase = .ant_reply, .guard = .{ 7, 3, 0x20, 0x0B, 31, 31, 0x0C, 23, 23, 8, 3, 0x80, 6 }, .action = .{ .opening = &.{ 10, 20, 11, 0 }, .cues = &.{
                .{ .op = .speaker, .operands = &.{ 1, 114 } },
                .{ .op = .dialogue_page, .operands = &.{ 1, 0, 50 } },
                .{ .op = .set_story, .operands = &.{ 3, 128 } },
            } } },
            else => return null,
        },
        13 => switch (pc) {
            0x25400 => .{ .phase = .bandits, .guard = .{ 7, 3, 0x20, 0x0B, 25, 25, 0x0C, 40, 40, 8, 4, 1, 6 }, .action = .{ .opening = &.{ 50, 128, 0, 11, 1, 2, 0, 0, 5 }, .cues = &.{
                .{ .op = .speaker, .operands = &.{ 1, 114 } },
                .{ .op = .dialogue_page, .operands = &.{ 1, 0, 60 } },
                .{ .op = .battle, .operands = &.{0} },
            } } },
            0x255B0 => .{ .phase = .bosses, .guard = .{ 7, 3, 0x20, 0x0B, 27, 27, 0x0C, 29, 29, 8, 4, 1, 6 }, .action = .{ .opening = &.{ 11, 0, 18, 0, 12 }, .cues = &.{
                .{ .op = .speaker, .operands = &.{ 1, 31 } },
                .{ .op = .dialogue_page, .operands = &.{ 1, 0, 62 } },
                .{ .op = .battle, .operands = &.{1} },
            } } },
            0x25620 => .{ .phase = .bandit_reply, .guard = .{ 7, 3, 0x20, 0x0B, 27, 27, 0x0C, 27, 27, 8, 4, 1, 6 }, .action = .{ .opening = &.{ 65, 48, 50, 9, 6, 2, 6, 0, 6, 2 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
                .{ .op = .speaker, .operands = &.{ 1, 114 } },
                .{ .op = .set_story, .operands = &.{ 4, 1 } },
                .{ .op = .transfer, .operands = &.{ 0, 38, 19 } },
            } } },
            else => return null,
        },
        else => return null,
    };
    if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &shape.guard) or !matchesAction(data, entity, shape.action)) return null;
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
        for ([_]struct { id: u16, guard: []const u8, raw: []const u8, scene: FlaggedScene }{
            .{ .id = 200, .guard = &.{ 8, 35, 8, 0x0B, 40, 42, 0x0C, 26, 26, 6 }, .raw = &.{ 7, 0, 1, 41, 7, 0, 2, 11, 0x10, 41, 15, 9, 35, 8, 0x47, 0, 0xFD }, .scene = .scripted_battle },
            .{ .id = 201, .guard = &.{ 0x0C, 0, 31, 8, 35, 32, 6 }, .raw = &.{ 0x10, 31, 31, 0x11, 0x80, 0, 9, 35, 32, 0x47, 0, 0xFD }, .scene = .scripted_battle },
            .{ .id = 188, .guard = &.{ 7, 209, 1, 8, 209, 128, 0x0B, 35, 41, 0x0C, 10, 22, 6 }, .raw = &.{ 9, 209, 128, 0x10, 39, 16, 0x11, 0x80, 3, 0x0B, 0x80, 0x12, 0, 17, 0x1C, 0, 0, 30, 2, 0x0C, 0x46, 0x41, 6, 0x47, 0, 0xFD }, .scene = .chest_with_battle },
            .{ .id = 184, .guard = &.{ 7, 0xD6, 2, 8, 0xD6, 0x80, 0x0B, 16, 22, 0x0C, 34, 36, 6 }, .raw = &.{ 9, 0xD6, 0x80, 0x10, 19, 34, 0x11, 0x80, 2, 0x0B, 0x80, 0x12, 0, 35, 0x1C, 0, 0, 49, 2, 0x0C, 0x46, 0x41, 6, 0x47, 0, 0xFD }, .scene = .chest_with_battle },
            .{ .id = 199, .guard = &.{ 5, 6 }, .raw = &.{ 0x0B, 0, 4, 0, 0, 2, 0x0C, 0xFD }, .scene = .moravia_chest },
        }) |entry| {
            if (entity.id == entry.id and std.mem.startsWith(u8, guard, entry.guard) and std.mem.startsWith(u8, raw, entry.raw)) return entry.scene;
        }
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
        0x0403 => entity.id == 255 and startsWithAny(class, &.{
            &.{ 6, 0xFF, 0, 0 },
            &.{ 7, 1, 0x40, 8, 2, 0x40, 6, 0xFF },
        }) and std.mem.startsWith(u8, guard, &.{ 5, 6 }) and sceneDelayRequest(action),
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

pub fn endingBattleHandoff(data: []const u8, instruction: region.FieldInstruction) bool {
    const pc = instruction.row.pc;
    return instruction.row.op == 3 and pc >= 5 and std.mem.eql(u8, data[pc - 5 .. pc], &.{ 0x41, 0x1D, 0x24, 0x0A, 0x5A }) and
        std.mem.startsWith(u8, data[pc..], &.{ 3, 0xFC, 9, 0, 0, 0, 0xFD, 0xFD });
}

pub fn toranMusterRoom(room: []const u8) bool {
    return std.mem.eql(u8, room, "vb5bg_room_2") or std.mem.eql(u8, room, "vb5cg_room_2");
}

pub fn castleDockKirkis(data: []const u8, entity: region.Entity) bool {
    return entity.flags == 3 and entity.id == 4 and entity.x_half == 255 and entity.y_half == 255 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 7, 15, 2, 8, 15, 4, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        castleDockRescue(sourceTail(data, entity.stream_offsets[2]));
}

pub fn castleDockScene(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 230, 2, 0, 0, 2, 10, 23, 3, 0x1C, 0, 2, 0 });
}

pub fn castleDockRescue(raw: []const u8) bool {
    return startsWithAny(raw, &.{
        &.{ 0x41, 0x50, 0x10, 17, 36, 0x11, 0x80, 2, 0x0B, 0xFF, 0x12, 0, 4, 0x1C },
        &.{ 0x10, 17, 38, 0x11, 0x80, 2, 0x0A, 5, 0x0B, 0xFF, 0x12, 0, 4, 0x1C },
    });
}

pub fn sceneDelayRequest(raw: []const u8) bool {
    return startsWithAny(raw, &.{
        &.{ 0x41, 0x98, 0x0A, 10, 0x11, 0, 2, 0xFD },
        &.{ 0x41, 0x98, 0x0A, 10, 0x11, 5, 2, 0xFD },
    });
}

pub fn palaceFlightScene(raw: []const u8) bool {
    return startsWithAny(raw, &.{
        &.{ 0x10, 128, 26, 0x11, 128, 1, 0x11, 4, 3 },
        &.{ 0x17, 4, 0x12, 1, 19, 0x1C, 1, 2, 0x4C, 2, 0x18, 0x46 },
        &.{ 0x10, 39, 23, 7, 7, 1, 39, 7, 7, 2, 23 },
        &.{ 7, 0x80, 1, 138, 7, 0x80, 2, 2, 7, 5, 1, 138 },
        &.{ 6, 2, 128, 2, 77, 6, 2, 77, 0x41, 6, 7, 6, 0, 0, 3, 10, 23, 7, 0xFD },
        &.{ 0x24, 0x41, 0xAE, 0x0A, 10, 0x41, 0x11, 3, 1, 35, 103, 0xFD },
    });
}

pub fn ruinedCapitalBattle(entity: region.Entity, raw: []const u8) bool {
    return entity.flags == 3 and entity.id == 122 and startsWithAny(raw, &.{
        &.{ 0x32, 0, 4, 4, 3, 27, 2, 0, 5, 0x33, 9, 26, 0x80, 0x47, 0, 0xFD },
        &.{ 0x32, 1, 4, 4, 1, 19, 2, 0, 5, 0x33, 9, 27, 1, 0x47, 0, 0xFD },
        &.{ 0x32, 2, 4, 4, 3, 27, 2, 0, 5, 0x32, 3, 4, 4, 3, 27, 2, 0, 5, 0x33, 9, 27, 2, 0x47, 0, 0xFD },
    });
}

pub fn appendManorPlacement(allocator: std.mem.Allocator, cmds: *CommandList, room: []const u8, entities: []const region.Entity, slot: u8, x: u8, y: u8) !void {
    const index = initializerActor(entities, slot) orelse return error.UnsupportedScript;
    var place = command(.place_actor);
    place.set(.actor, try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ room, index, entities[index].id }));
    place.set(.x, @intCast(@as(i64, x) * 8));
    place.set(.y, @intCast(@as(i64, y) * 8));
    try cmds.append(allocator, place);
}

pub fn graphFadeReserve(graph: region.FieldGraph, i: usize, party_ids: []const ?[]const u8) bool {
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
            instruction.end != track.row.pc or track.row.op != 0x32 or !choreography.reviewedMotion(track.row, .{}) or
            track.end != wait.row.pc or wait.row.op != 0x33 or wait.end != release.row.pc or release.row.op != 0x3A or
            !std.mem.eql(u8, release.row.operands, track.row.operands[0..1]) or
            release.end != rows[i + 4].row.pc or rows[i + 4].row.op != 0xFD) continue;
        return instruction.row.pc;
    }
    return null;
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

pub fn koboldVillage(room: []const u8) bool {
    return std.mem.eql(u8, room, "vb6_room_6");
}

pub fn koboldVillageSource(data: []const u8, record: region.RoomRecord, entities: []const region.Entity) bool {
    if (entities.len != 36 or record.entity_off != 0x3572C or !roomActionLayout(data, record, entities, 0x35084, 16)) return false;
    const movement = entities[28];
    return gateInitializer(movement) and
        std.mem.startsWith(u8, sourceTail(data, movement.stream_offsets[1]), &.{ 8, 17, 16, 7, 17, 4, 6 }) and
        region.sourceOnlyStaging(sourceTail(data, movement.stream_offsets[2]), .{ .actor_tracks = true });
}

pub fn lowerFieldBattle(allocator: std.mem.Allocator, data: []const u8, room: []const u8, index: usize, graph: region.FieldGraph, i: usize, ctx: *const GraphMotion, callback_scene: ?CallbackScene, cmds: *CommandList, transitions: *std.ArrayList(usize)) !void {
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
    if (index >= 35 and rocklandScript(room, index, graph)) {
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
pub fn compileStoryOverride(allocator: std.mem.Allocator, data: []const u8, room: []const u8, id: []const u8, index: usize, graph: region.FieldGraph, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool, ctx: *const GraphMotion, callback_scene: ?CallbackScene) !?Compiled {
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

pub fn lowerCastleRelocation(allocator: std.mem.Allocator, data: []const u8, room: []const u8, index: usize, ctx: *const GraphMotion, instruction: region.FieldInstruction, cmds: *CommandList) !bool {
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

pub fn lowerPrisonDoor(allocator: std.mem.Allocator, data: []const u8, section: usize, row: region.EventRow, cmds: *CommandList) !bool {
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

pub fn battleDirectoryFor(self: *const RoomGraph, data: []const u8, entities: []const region.Entity, scenes: []const ?CallbackScene, index: usize) ?usize {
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
pub fn identifyGraphService(data: []const u8, graph: region.FieldGraph) GraphService {
    if (graphRecoveryMenu(data, graph)) |menu| return .{ .recovery = menu };
    if (graphCustomization(data, graph)) |facility| return .{ .customization = facility };
    return .none;
}
pub fn inspectQualifiedAction(data: []const u8, graph: region.FieldGraph, room: ActionRoom, index: usize) QualifiedAction {
    const entity = room.entities[index];
    const temporary = graphTemporaryCast(graph, room.party_ids, room.half_width, room.half_height);
    const join = graphCountJoin(data, entity, graph, room.party_ids);
    return .{
        .graph = graph,
        .service = identifyGraphService(data, graph),
        .reset_exit_masks = graphResetExit(data, entity),
        .temporary = temporary,
        .slot_join = graphSlotJoin(data, room.section, entity, graph, temporary),
        .count_join = join,
        .count_reward = if (join) |j| graphCountReward(data, graph, j, room.entities, room.scenery_count) else null,
        .departure = graphPartyDeparture(data, entity, graph, room.party_ids),
        .reserve_growth_pc = graphReserveGrowth(data, entity, graph),
    };
}
