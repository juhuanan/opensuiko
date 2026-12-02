//! Room exit, warp, arrival coordinate, and tier-departure helpers.
const std = @import("std");
const script_match = @import("../field_script_match.zig");
const matchesAction = common_mod.matchesAction;
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const items = @import("../items.zig");
const region = @import("../region.zig");
const world_points = @import("../world_points.zig");
const field_ast = @import("../field_ast.zig");
const command_builder = @import("../field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const CommandList = std.ArrayList(CommandBuilder);
const room_dialogue = @import("../field_dialogue_pool.zig");
const DialogueAnchors = room_dialogue.DialogueAnchors;
const TextList = room_dialogue.TextList;
const internBodyText = room_dialogue.internBodyText;
const appendBoxDialogue = room_dialogue.appendBoxDialogue;
const tokens_mod = @import("../field_tokens.zig");
const speakerTokens = tokens_mod.speakerTokens;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const Predicate = pred_mod.Predicate;
const decodePredicate = pred_mod.decodePredicate;
const predicateRange = pred_mod.predicateRange;
const world_maps = @import("../world_maps.zig");

const types_mod = @import("types.zig");
const common_mod = @import("common.zig");
const ArrivalCoordinates = types_mod.ArrivalCoordinates;
const BoatChoice = types_mod.BoatChoice;
const Compiled = types_mod.Compiled;
const CrossExit = types_mod.CrossExit;
const DirectWarp = types_mod.DirectWarp;
const GateReset = types_mod.GateReset;
const GraphHandoff = types_mod.GraphHandoff;
const MenuTarget = types_mod.MenuTarget;
const PointExit = types_mod.PointExit;
const RoomSpec = types_mod.RoomSpec;
const ScriptedArrival = types_mod.ScriptedArrival;
const TemporaryCast = types_mod.TemporaryCast;
const TokenList = types_mod.TokenList;
const WorldExit = types_mod.WorldExit;
const command = types_mod.command;
const appendHeroAlignment = common_mod.appendHeroAlignment;
const appendReplyTiming = common_mod.appendReplyTiming;
const callbackWords = common_mod.callbackWords;
const destinationGrid = common_mod.destinationGrid;
const finishChoiceProgram = common_mod.finishChoiceProgram;
const gateInitializer = common_mod.gateInitializer;
const initializerActor = common_mod.initializerActor;
const isDirectWarpPredicate = common_mod.isDirectWarpPredicate;
const makeProgram = common_mod.makeProgram;
const readU16 = common_mod.readU16;
const readU32 = common_mod.readU32;
const roomTransition = common_mod.roomTransition;
const sourceTail = common_mod.sourceTail;
const storyFlagEdit = common_mod.storyFlagEdit;
const worldTransition = common_mod.worldTransition;

pub fn returnToWorld(retained: ?collision.Point) CommandBuilder {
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
pub fn compileRoomTransition(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, destination_grid: collision.Grid) !Compiled {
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

pub fn reviewedWarpRequest(main_body: []const u8, selector: u8) bool {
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

pub fn compileCrossExit(allocator: std.mem.Allocator, exit: CrossExit, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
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

pub fn compilePointExit(allocator: std.mem.Allocator, exit: PointExit, index: usize, id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands: CommandList = .empty;
    try appendReplyTiming(allocator, &commands, .{ .ticks = exit.delay });
    const route = exit.handoff;
    var transition = roomTransition(route.target.destination, route.target.spawn);
    transition.set(.world_entry, route.world_entry.?);
    try commands.append(allocator, transition);
    var anchors: DialogueAnchors = .empty;
    return finishChoiceProgram(allocator, id, index, .none, conditions, selection, commands, &anchors);
}

pub fn compileWorldExit(allocator: std.mem.Allocator, exit: WorldExit, index: usize, id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands: CommandList = .empty;
    for (exit.flags[0..exit.flag_count]) |flag| {
        try commands.append(allocator, try storyFlagEdit(allocator, .set, flag[0], flag[1]));
    }
    try commands.append(allocator, returnToWorld(exit.retained));
    var anchors: DialogueAnchors = .empty;
    return finishChoiceProgram(allocator, id, index, .none, conditions, selection, commands, &anchors);
}

pub fn galleryExitPrefix(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x32, 0x80, 6, 0, 6, 1, 6, 0, 4, 1, 0, 1, 5, 0x33, 3 });
}

pub fn hallArrival(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xD3, 0x20, 0x10, 19, 34, 0x11, 0x80, 0, 0x11, 0, 2 });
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

pub fn arrivalPlacement(data: []const u8, allocator: std.mem.Allocator, warp: DirectWarp) !?collision.Point {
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

pub fn scriptedArrival(data: []const u8, main_body: []const u8, allocator: std.mem.Allocator, graph: region.FieldGraph, entity: region.Entity, party_ids: []const ?[]const u8) !?ScriptedArrival {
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

pub fn gateResetExit(data: []const u8, entity: region.Entity, reset: GateReset) ?[]const u8 {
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

pub fn graphStoryClearExit(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 0 and entity.id == 0 and entity.stream_offsets[0] == null and
        isDirectWarpPredicate(sourceTail(data, entity.stream_offsets[1])) and
        raw.len >= 8 and raw[0] == 0x29 and raw[2] != 0 and raw[3] == 3 and raw[4] < 0x80 and raw[7] == 0xFD;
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
    for ([_]struct { usize, script_match.Rule }{
        .{ 0, .{ .opening = &.{ 23, 128, 18, 1, 8 }, .shape = .{ .choices = 1, .transfers = 1 }, .cues = &.{
            .{ .op = .dialogue_page, .operands = &.{ 1, 2, 4 } },
            .{ .op = .set_story, .operands = &.{ 193, 32 } },
            .{ .op = .transfer, .operands = &.{ 251, 10, 85, 15 } },
        } } },
        .{ 1, .{ .opening = &.{ 9, 193, 16, 41, 193, 32 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
            .{ .op = .clear_story, .operands = &.{ 193, 64 } },
            .{ .op = .speaker, .operands = &.{ 0, 2 } },
            .{ .op = .transfer, .operands = &.{ 0, 48, 54 } },
        } } },
        .{ 2, .{ .opening = &.{ 9, 193, 1, 80, 1, 176 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
            .{ .op = .party_leave, .operands = &.{20} },
            .{ .op = .speaker, .operands = &.{ 0, 2 } },
            .{ .op = .transfer, .operands = &.{ 4, 5, 12 } },
        } } },
        .{ 5, .{ .opening = &.{ 9, 193, 4, 16, 48, 40 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 0, 20 } },
            .{ .op = .dialogue_page, .operands = &.{ 0, 0, 20 } },
            .{ .op = .party_join, .operands = &.{1} },
        } } },
        .{ 7, .{ .opening = &.{ 9, 193, 8, 23, 128 }, .shape = .{ .choices = 1, .transfers = 1 }, .cues = &.{
            .{ .op = .speaker, .operands = &.{ 1, 8 } },
            .{ .op = .dialogue_page, .operands = &.{ 1, 2, 4 } },
            .{ .op = .transfer, .operands = &.{ 251, 10, 85, 15 } },
        } } },
        .{ 15, .{ .opening = &.{ 48, 7, 10, 1, 254 }, .cues = &.{
            .{ .op = .actor_parameter, .operands = &.{ 12, 2, 254 } },
            .{ .op = .end_setup, .operands = &.{} },
        } } },
        .{ 16, .{ .opening = &.{ 17, 128, 0, 41, 161, 32 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
            .{ .op = .clear_story, .operands = &.{ 161, 64 } },
            .{ .op = .transfer, .operands = &.{ 251, 3, 110, 72 } },
        } } },
    }) |witness| {
        if (!matchesAction(data, entities[witness[0]], witness[1])) return false;
    }
    return true;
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

pub fn harborSailingChoice(data: []const u8, entity: region.Entity) ?[2]u8 {
    // The reference uses a dedicated projection: the FB label search can
    // otherwise land inside the FC/FB-family warp's operand bytes.
    const action = sourceTail(data, entity.stream_offsets[2]);
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0B, 26, 28, 0x0C, 67, 72, 4, 1, 6 }) or
        !std.mem.startsWith(u8, action, &.{ 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 1, 3, 0x1C, 1, 1, 4, 5, 0, 2, 1, 0x18, 0x2F, 0x82, 0xFB, 0x42, 0x0C, 3, 0xFB, 9, 47, 13, 0xFB, 0xFD })) return null;
    return action[26..28].*;
}

pub fn compileHarborSailingChoice(allocator: std.mem.Allocator, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, landing: [2]u8, texts: *TextList) !Compiled {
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

pub fn applyDirectWarpApproach(spec: RoomSpec, index: usize, event: Predicate) !void {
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
    return roomArrival(io, allocator, image, rooms, dest, warp.room, warp.x, warp.y, .source_cell);
}

pub fn roomArrival(io: std.Io, allocator: std.mem.Allocator, image: anytype, rooms: []const region.RoomRef, dest: catalog_reader.CatalogEntry, number: u8, x: u8, y: u8, coordinates: ArrivalCoordinates) !?MenuTarget {
    const target = for (rooms) |ref| {
        if (ref.room == number and std.mem.eql(u8, ref.file, dest.path)) break ref;
    } else return null;
    const data = try image.extract(io, allocator, dest.lba, dest.size);
    defer allocator.free(data);
    const grid = (try destinationGrid(allocator, data, number)) orelse return null;
    defer grid.deinit(allocator);
    return .{ .destination = target.id, .spawn = coordinates.spawn(grid, x, y) orelse return null };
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

pub fn resolveCastleTier(io: std.Io, allocator: std.mem.Allocator, image: anytype, directories: world_points.Directories, rooms: []const region.RoomRef, main_body: []const u8, pc: usize, operands: []const u8) !?[]const GraphHandoff {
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
    const path: []const u8, const start: usize, const end: usize = switch (mode) {
        4 => .{ "/WAR_TEO1.BIN", 0x1627C, 0x162CC },
        5 => .{ "/WAR_TEO2.BIN", 0x16458, 0x164AC },
        7 => .{ "/WAR_SHAS.BIN", 0x16CD0, 0x16D24 },
        8 => .{ "/WAR_LAST.BIN", 0x16CD0, 0x16D20 },
        else => return null,
    };
    const source = for (entries) |entry| {
        if (!entry.dir and std.mem.endsWith(u8, entry.path, path)) break entry;
    } else return null;
    const data = try image.extract(io, allocator, source.lba, source.size);
    defer allocator.free(data);
    if (end > data.len) return null;
    const args = warReturnTransfer(data[start..end]) orelse return null;
    return resolveGraphPointExit(io, allocator, image, directories, rooms, pc, &args);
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

pub fn compileQualifiedWarp(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, explicit_grid: ?collision.Grid) !Compiled {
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

fn warReturnTransfer(body: []const u8) ?[6]u8 {
    if (body.len < 8 or body.len % 4 != 0) return null;
    var values: [32]?u8 = @splat(null);
    values[0] = 0;
    var pointers: std.StaticBitSet(32) = .empty;
    var args: [6]u8 = .{ 0xFA, 0, 0, 0, 0, 0 };
    var written: std.StaticBitSet(6) = .empty;
    const words = body.len / 4;
    for (0..words) |i| {
        const word = std.mem.readInt(u32, body[4 * i ..][0..4], .little);
        const opcode = word >> 26;
        const base: u5 = @truncate(word >> 21);
        const reg: u5 = @truncate(word >> 16);
        const operand: u16 = @truncate(word);
        if ((i == words - 2 and opcode != 2) or (i == words - 1 and word != 0xA4620006)) return null;
        switch (opcode) {
            0 => if (word != 0) return null,
            2 => if (i != words - 2) return null,
            0x0D, 0x0F, 0x23 => {
                if (reg == 0) return null;
                values[reg] = if (opcode == 0x0D and base == 0) std.math.cast(u8, operand) else null;
                pointers.setValue(reg, opcode == 0x23 and operand == 0xDB24);
            },
            0x28, 0x29 => {
                const index: usize = switch (operand) {
                    0, 1 => if (opcode == 0x28) operand + 2 else return null,
                    2 => if (opcode == 0x28) 1 else return null,
                    4 => if (opcode == 0x29) 4 else return null,
                    6 => if (opcode == 0x29) 5 else return null,
                    else => return null,
                };
                if (!pointers.isSet(base) or written.isSet(index)) return null;
                args[index] = values[reg] orelse return null;
                written.set(index);
            },
            0x2B => if (base != 1) return null, // Mode-specific completion flag.
            else => return null,
        }
    }
    return if (written.count() == 5) args else null;
}
