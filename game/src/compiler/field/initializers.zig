//! Room, actor, and scenery initializer detectors and compilers.

const std = @import("std");
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const items = @import("../items.zig");
const region = @import("../region.zig");
const wire = @import("../field_wire.zig");
const object = wire.object;
const array = wire.array;
const str = wire.str;
const integer = wire.integer;
const boolean = wire.boolean;
const storyFlag = wire.storyFlag;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const common = @import("common.zig");
const callbacks = @import("callbacks.zig");
const DirectWarp = common.DirectWarp;
const Compiled = common.Compiled;
const readU16 = common.readU16;
const pointerAt = common.pointerAt;
const sourceTail = common.sourceTail;
const callbackWords = common.callbackWords;
const reviewedWarpRequest = common.reviewedWarpRequest;
const command = common.command;
const put = common.put;
const add = common.add;
const finishChoiceProgram = common.finishChoiceProgram;
const isDirectWarpPredicate = common.isDirectWarpPredicate;
const gateInitializer = common.gateInitializer;
const siegeInitGuard = callbacks.siegeInitGuard;
const types_mod = @import("types.zig");
const RoomSpec = types_mod.RoomSpec;
const SceneryStage = types_mod.SceneryStage;
const ScriptedArrival = types_mod.ScriptedArrival;
const GateReset = types_mod.GateReset;
const GateSwap = types_mod.GateSwap;
const SceneryRelocation = types_mod.SceneryRelocation;
const TemporaryCast = types_mod.TemporaryCast;
const SceneryGate = types_mod.SceneryGate;
const InitEffect = types_mod.InitEffect;
const InitEffects = types_mod.InitEffects;

pub fn kirovSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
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

pub fn warriorsSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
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

pub fn castleClutInit(data: []const u8, entity: region.Entity) ?usize {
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

pub fn lorimarGateStage(data: []const u8, entity: region.Entity, count: usize, width: usize, height: usize) ?[]const u8 {
    if (count < 2 or !gateInitializer(entity)) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    if (guard.len == 0 or (guard[0] != 7 and guard[0] != 8)) return null;
    const swap = gateSwapWithGuard(data, entity, count, width, height, guard[0]) orelse return null;
    if (swap.flag != 0xCA or swap.mask != 1 or swap.body[4] != 42 or swap.body[5] != 11 or
        @max(swap.body[3], swap.body[7]) != 1) return null;
    return swap.body[6..8];
}

pub fn fortressSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
    return gateInitializer(entity) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 7, 0xD1, 2, 8, 0xD0, 0x10, 6 }) and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{ 0x30, 0x11, 2, 3, 0x11, 4, 1, 0x31, 0xFD });
}

pub fn scoutingSourceOnly(data: []const u8, entity: region.Entity) bool {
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

pub fn lateToranSourceOnlyInitializer(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return (std.mem.startsWith(u8, guard, &.{ 7, 0xC3, 8, 8, 0xE6, 0x80, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 0x30, 7, 2, 1, 0xFE, 7, 2, 2, 0xFE, 0x31, 0xFD })) or
        (std.mem.startsWith(u8, guard, &.{ 7, 30, 0x80, 8, 31, 1, 6 }) and
            std.mem.startsWith(u8, raw, &.{ 0x30, 0x3A, 0x80, 0x26, 4, 0, 0x3A, 0, 0x3A, 1, 0x3A, 2, 7, 3, 1, 23, 7, 3, 2, 8, 7, 4, 1, 19, 7, 4, 2, 13, 7, 5, 1, 27, 7, 5, 2, 13, 0x31, 0xFD }));
}

pub fn castleBattleSourceOnlyInitializer(data: []const u8, entity: region.Entity) bool {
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

pub fn appendGraphHeroPlacement(allocator: std.mem.Allocator, grid: collision.Grid, cmds: *std.json.Array, x: u8, y: u8) !void {
    const cell = grid.nearestWalkable(x, y) orelse return error.UnsupportedRoom;
    if (cell.x != @as(i64, x) * 8 or cell.y != @as(i64, y) * 8) return error.UnsupportedScript;
    var placement = try command(allocator, "place_hero");
    try put(allocator, &placement, "x", integer(cell.x));
    try put(allocator, &placement, "y", integer(cell.y));
    try add(allocator, cmds, .{ .object = placement });
}

pub fn sceneryStageSource(data: []const u8, entity: region.Entity) ?SceneryStage {
    if (entity.flags != 0x10 or entity.id != 0 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    const predicate = sourceTail(data, entity.stream_offsets[1]);
    if (predicate.len < 4 or (predicate[0] != 7 and predicate[0] != 8) or predicate[2] == 0 or predicate[3] != 6) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 5 or raw[0] != 0x30 or raw[1] != 0x0F or !std.mem.eql(u8, raw[3..5], &.{ 0x31, 0xFD })) return null;
    return .{ .guard = predicate[0..3].*, .object = raw[2] };
}

pub fn compileSceneryStage(allocator: std.mem.Allocator, index: usize, program_id: []const u8, conditions: []const Term, object_index: u8) !Compiled {
    var cmds = array(allocator);
    var anchors = array(allocator);
    try add(allocator, &cmds, .{ .object = try command(allocator, "continue_tick") });
    var stage = try command(allocator, "scenery_stage");
    try put(allocator, &stage, "scenery_object", integer(object_index));
    try add(allocator, &cmds, .{ .object = stage });
    try add(allocator, &cmds, .{ .object = try command(allocator, "yield_tick") });
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    var compiled = try finishChoiceProgram(allocator, try str(allocator, program_id), index, "none", conditions, &.{}, cmds, &anchors);
    compiled.program.object.getPtr("entry").?.* = try str(allocator, "initialization");
    return compiled;
}

pub fn graphStageStream(data: []const u8, entity: region.Entity, count: usize) ?[]const u8 {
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

pub fn compileGraphStages(allocator: std.mem.Allocator, index: usize, program_id: []const u8, conditions: []const Term, stages: []const u8) !Compiled {
    var cmds = array(allocator);
    var anchors = array(allocator);
    try add(allocator, &cmds, .{ .object = try command(allocator, "continue_tick") });
    var offset: usize = 1;
    while (offset < stages.len) : (offset += 2) {
        var stage = try command(allocator, "scenery_stage");
        try put(allocator, &stage, "scenery_object", integer(stages[offset]));
        try add(allocator, &cmds, .{ .object = stage });
    }
    try add(allocator, &cmds, .{ .object = try command(allocator, "yield_tick") });
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    var compiled = try finishChoiceProgram(allocator, try str(allocator, program_id), index, "none", conditions, &.{}, cmds, &anchors);
    compiled.program.object.getPtr("entry").?.* = try str(allocator, "initialization");
    return compiled;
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

pub fn gateSwap(data: []const u8, entity: region.Entity, count: usize, width: usize, height: usize) ?GateSwap {
    const init = gateInitializer(entity);
    if (!init and (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null)) return null;
    return gateSwapWithGuard(data, entity, count, width, height, if (init) 7 else 8);
}

pub fn gateSwapWithGuard(data: []const u8, entity: region.Entity, count: usize, width: usize, height: usize, guard_op: u8) ?GateSwap {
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

pub fn graphStoryInit(data: []const u8, entity: region.Entity) ?[2]u8 {
    if (!gateInitializer(entity)) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (guard.len < 4 or guard[0] != 7 or guard[2] == 0 or guard[3] != 6 or
        raw.len < 6 or !std.mem.startsWith(u8, raw, &.{ 0x30, 9 }) or raw[3] == 0 or
        !std.mem.eql(u8, raw[4..6], &.{ 0x31, 0xFD })) return null;
    return raw[2..4].*;
}

pub fn standaloneStoryInit(data: []const u8, entity: region.Entity) ?[2]u8 {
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
pub fn coordinateSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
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

pub fn wrappedSourceOnlyRequest(data: []const u8, entity: region.Entity, room: []const u8) bool {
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

pub fn compileGraphStoryInit(allocator: std.mem.Allocator, index: usize, program_id: []const u8, conditions: []const Term, flag: [2]u8) !Compiled {
    return compileStoryInitializer(allocator, index, program_id, conditions, flag, true);
}

pub fn compileStoryInitializer(allocator: std.mem.Allocator, index: usize, program_id: []const u8, conditions: []const Term, flag: [2]u8, pumped: bool) !Compiled {
    var cmds = array(allocator);
    var anchors = array(allocator);
    if (pumped) try add(allocator, &cmds, .{ .object = try command(allocator, "continue_tick") });
    var write = try command(allocator, "story_or");
    try put(allocator, &write, "flag", try storyFlag(allocator, flag[0], flag[1]));
    try add(allocator, &cmds, .{ .object = write });
    if (pumped) try add(allocator, &cmds, .{ .object = try command(allocator, "yield_tick") });
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    var compiled = try finishChoiceProgram(allocator, try str(allocator, program_id), index, "none", conditions, &.{}, cmds, &anchors);
    compiled.program.object.getPtr("entry").?.* = try str(allocator, "initialization");
    return compiled;
}

pub fn graphSceneryRelocation(data: []const u8, entities: []const region.Entity, section: usize, count: usize) !?SceneryRelocation {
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

pub fn graphRelocationBody(data: []const u8, pc: usize, relocation: SceneryRelocation) bool {
    return pc >= 6 and pc <= data.len and std.mem.eql(u8, data[pc - 6 .. pc], &.{ 9, relocation.flag[0], relocation.flag[1], 0x41, 0xF3, 0x30 }) and
        std.mem.startsWith(u8, data[pc..], &relocation.swap) and
        std.mem.startsWith(u8, data[pc + relocation.swap.len ..], &.{0x31});
}

pub fn appendGraphRelocation(allocator: std.mem.Allocator, cmds: *std.json.Array, relocation: SceneryRelocation) !void {
    var append_cmd = try command(allocator, "scenery_append");
    try put(allocator, &append_cmd, "scenery_object", integer(@intCast(relocation.append_index)));
    try add(allocator, cmds, .{ .object = append_cmd });
    var stage = try command(allocator, "scenery_stage");
    try put(allocator, &stage, "scenery_object", integer(relocation.swap[6]));
    try add(allocator, cmds, .{ .object = stage });
}

pub fn compileGraphRelocationInit(allocator: std.mem.Allocator, index: usize, program_id: []const u8, conditions: []const Term, relocation: SceneryRelocation) !Compiled {
    var cmds = array(allocator);
    var anchors = array(allocator);
    try add(allocator, &cmds, .{ .object = try command(allocator, "continue_tick") });
    try appendGraphRelocation(allocator, &cmds, relocation);
    try add(allocator, &cmds, .{ .object = try command(allocator, "yield_tick") });
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    var compiled = try finishChoiceProgram(allocator, try str(allocator, program_id), index, "none", conditions, &.{}, cmds, &anchors);
    compiled.program.object.getPtr("entry").?.* = try str(allocator, "initialization");
    return compiled;
}

/// The reference keeps the flag and surrounding choice, but projects
/// neither the paired initializers nor the in-stream scenery swap.
pub fn graphSceneryGate(data: []const u8, entities: []const region.Entity, count: usize, width: usize, height: usize) ?SceneryGate {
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

pub fn graphDeferredActorInit(data: []const u8, entity: region.Entity, entities: []const region.Entity, width: usize, height: usize) bool {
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

pub fn initializerActor(entities: []const region.Entity, selector: u8) ?usize {
    if (selector >= 0x40) return null;
    var slot: usize = 0;
    for (entities, 0..) |candidate, i| {
        if (candidate.flags & 0x101 == 0 or candidate.stream_offsets[0] == null) continue;
        if (slot == selector) return if (candidate.id != 0 and candidate.flags & ~@as(u16, 7) == 0) i else null;
        slot += 1;
    }
    return null;
}

pub fn initializerGuardCovers(classifier: []const u8, guard: []const u8) bool {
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

pub fn gregminsterMusterStage(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{
        0x30, 7, 0x80, 1,   101, 7, 0x80, 2,   120, 7, 0, 1,  103, 7, 0, 2,   123,  7,    1, 1, 98, 7, 1, 2, 125,
        7,    2, 1,    102, 7,   2, 2,    127, 7,   3, 1, 99, 7,   3, 2, 127, 0x31, 0xFD,
    });
}

pub fn sceneInitializerWithScenery(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, entities: []const region.Entity, entity: region.Entity, width: usize, height: usize, scenery: ?u16, conditional_staging: bool) !?InitEffects {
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
            if (entities[i].flags & 4 != 0 or !std.mem.startsWith(u8, sourceTail(data, entities[i].stream_offsets[0]), &.{6})) return null;
            result.positioned.unset(i);
            try result.effects.append(allocator, .{ .actor_park = @intCast(i) });
            try result.effects.append(allocator, .{ .actor_motion = .{ .entity = @intCast(i), .increment = 0 } });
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

pub fn compileSceneInitializer(allocator: std.mem.Allocator, spec: RoomSpec, entities: []const region.Entity, effects: []const InitEffect, index: usize, id: []const u8, conditions: []const Term) !Compiled {
    var commands = array(allocator);
    try add(allocator, &commands, .{ .object = try command(allocator, "continue_tick") });
    for (effects) |effect| {
        const row = switch (effect) {
            .story => |flag| blk: {
                var row = try command(allocator, if (flag.set) "story_or" else "story_andnot");
                try put(allocator, &row, "flag", try storyFlag(allocator, flag.index, flag.mask));
                break :blk row;
            },
            .hero, .camera => |point| blk: {
                var row = try command(allocator, if (effect == .camera) "set_camera" else if (spec.camera_transfer != null and spec.camera_transfer.?.pan != null) "set_hero_display" else "place_hero");
                try put(allocator, &row, "x", integer(point.x));
                try put(allocator, &row, "y", integer(point.y));
                break :blk row;
            },
            .actor_axis, .actor_point, .actor_facing, .actor_motion, .actor_park => blk: {
                var row = try command(allocator, switch (effect) {
                    .actor_axis, .actor_point, .actor_park => "place_actor",
                    .actor_facing => "actor_transition",
                    .actor_motion => "actor_motion",
                    else => unreachable,
                });
                const actor = switch (effect) {
                    .actor_point => |placement| target: {
                        try put(allocator, &row, "x", integer(placement.point.x));
                        try put(allocator, &row, "y", integer(placement.point.y));
                        break :target placement.entity;
                    },
                    .actor_axis => |axis| target: {
                        if (axis.x_axis) try put(allocator, &row, "x", integer(@as(i64, axis.cell) * 8)) else try put(allocator, &row, "y", integer(@as(i64, axis.cell) * 8));
                        if (axis.if_constructed) try put(allocator, &row, "if_actor_constructed", boolean(true));
                        break :target axis.entity;
                    },
                    .actor_facing => |facing| target: {
                        try put(allocator, &row, "transition", integer(facing.transition));
                        if (facing.if_constructed) try put(allocator, &row, "if_actor_constructed", boolean(true));
                        break :target facing.entity;
                    },
                    .actor_motion => |motion| target: {
                        try put(allocator, &row, "value", integer(motion.increment));
                        break :target motion.entity;
                    },
                    .actor_park => |target| blk2: {
                        try put(allocator, &row, "x", integer(0xFE * 8));
                        try put(allocator, &row, "y", integer(0xFE * 8));
                        break :blk2 target;
                    },
                    else => unreachable,
                };
                try put(allocator, &row, "actor", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ spec.id, actor, entities[actor].id })));
                break :blk row;
            },
            .hero_facing => |transition| blk: {
                var row = try command(allocator, "actor_transition");
                try put(allocator, &row, "actor", try str(allocator, "hero"));
                try put(allocator, &row, "transition", integer(transition));
                break :blk row;
            },
            .scenery_stage, .scenery_append => blk: {
                const stage = effect == .scenery_stage;
                var row = try command(allocator, if (stage) "scenery_stage" else "scenery_append");
                try put(allocator, &row, "scenery_object", integer(if (stage) effect.scenery_stage else effect.scenery_append));
                break :blk row;
            },
        };
        try add(allocator, &commands, .{ .object = row });
    }
    try add(allocator, &commands, .{ .object = try command(allocator, "yield_tick") });
    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
    var anchors = array(allocator);
    var compiled = try finishChoiceProgram(allocator, try str(allocator, id), index, "none", conditions, &.{}, commands, &anchors);
    compiled.program.object.getPtr("entry").?.* = try str(allocator, "initialization");
    return compiled;
}

pub fn boundedAction(data: []const u8, entity: region.Entity, len: usize, digest: []const u8) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return raw.len >= len and std.mem.eql(u8, &identity.sha256Hex(raw[0..len]), digest);
}

pub fn queueActorTrack(allocator: std.mem.Allocator, tracks: *std.json.Array, cmds: *std.json.Array, track_id: []const u8, actor: []const u8, data: []const u8) !void {
    if (data.len < 2 or data.len % 2 != 0 or data[data.len - 1] != 5) return error.UnsupportedScript;
    var commands = array(allocator);
    var i: usize = 1;
    while (i + 1 < data.len) : (i += 2) {
        const op = data[i];
        const value = data[i + 1];
        var sub = try command(allocator, switch (op) {
            0...3 => "move",
            4 => if (value < 255) "set_motion" else return error.UnsupportedScript,
            6 => if (value == 0) "hop" else "hold",
            7 => if (value != 0) "advance" else return error.UnsupportedScript,
            else => return error.UnsupportedScript,
        });
        if (op < 4) {
            const directions = [_][]const u8{ "up", "right", "down", "left" };
            try put(allocator, &sub, "direction", try str(allocator, directions[op]));
            try put(allocator, &sub, "cells", integer(value));
        } else if (op == 4) {
            try put(allocator, &sub, "motion", integer(value));
        } else if (op == 6 and value != 0) {
            try put(allocator, &sub, "updates", integer(@as(i64, value) * 5));
        } else if (op == 7) try put(allocator, &sub, "cells", integer(value));
        try add(allocator, &commands, .{ .object = sub });
    }
    try add(allocator, &commands, .{ .object = try command(allocator, "finish") });
    const id = try str(allocator, track_id);
    var track = object(allocator);
    try put(allocator, &track, "id", id);
    try put(allocator, &track, "actor", try str(allocator, actor));
    try put(allocator, &track, "commands", .{ .array = commands });
    try add(allocator, tracks, .{ .object = track });
    var queue = try command(allocator, "queue_track");
    try put(allocator, &queue, "track", id);
    try add(allocator, cmds, .{ .object = queue });
}
