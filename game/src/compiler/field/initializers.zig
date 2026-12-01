//! Scene initializers, scenery stage sources, and room setup helpers.
const std = @import("std");
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const items = @import("../items.zig");
const region = @import("../region.zig");
const command_builder = @import("../field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const CommandList = std.ArrayList(CommandBuilder);
const room_dialogue = @import("../field_dialogue_pool.zig");
const DialogueAnchors = room_dialogue.DialogueAnchors;
const DialoguePool = room_dialogue.DialoguePool;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const storyFlagTyped = pred_mod.storyFlagTyped;
const event_schema = @import("event_runtime").schema;

const types_mod = @import("types.zig");
const common_mod = @import("common.zig");
const Compiled = types_mod.Compiled;
const DepartureSource = types_mod.DepartureSource;
const EventPrograms = types_mod.EventPrograms;
const EventTracks = types_mod.EventTracks;
const GraphMotion = types_mod.GraphMotion;
const InitEffect = types_mod.InitEffect;
const InitEffects = types_mod.InitEffects;
const PopulationEntities = types_mod.PopulationEntities;
const PopulationPrograms = types_mod.PopulationPrograms;
const RoomSpec = types_mod.RoomSpec;
const SceneryGate = types_mod.SceneryGate;
const SceneryRelocation = types_mod.SceneryRelocation;
const SceneryScene = types_mod.SceneryScene;
const StagedChest = types_mod.StagedChest;
const command = types_mod.command;
const population_types = types_mod.population_types;
const appendFade = common_mod.appendFade;
const appendHeroTrack = common_mod.appendHeroTrack;
const appendNamedHeroTrack = common_mod.appendNamedHeroTrack;
const authoredDialogue = common_mod.authoredDialogue;
const boundedAction = common_mod.boundedAction;
const callbackWords = common_mod.callbackWords;
const discoveredChest = common_mod.discoveredChest;
const finishChoiceProgram = common_mod.finishChoiceProgram;
const gateInitializer = common_mod.gateInitializer;
const gateSwapWithGuard = common_mod.gateSwapWithGuard;
const graphCallback = common_mod.graphCallback;
const initializerActor = common_mod.initializerActor;
const pointerAt = common_mod.pointerAt;
const readU16 = common_mod.readU16;
const simpleSavePoint = common_mod.simpleSavePoint;
const sourceTail = common_mod.sourceTail;
const storyFlagEdit = common_mod.storyFlagEdit;
const toranFacing = common_mod.toranFacing;
const toranNightActor = common_mod.toranNightActor;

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

pub fn siegeInitGuard(guard: []const u8) bool {
    return std.mem.startsWith(u8, guard, &.{ 7, 0xD3, 8, 8, 0xD3, 0x10, 6 });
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

pub fn compileSceneryStages(allocator: std.mem.Allocator, spec: RoomSpec, entities: []const region.Entity, index: usize, id: []const u8, conditions: []const Term, stages: []const u8) !Compiled {
    const effects = try allocator.alloc(InitEffect, stages.len / 2);
    defer allocator.free(effects);
    for (effects, 0..) |*effect, i| effect.* = .{ .scenery_stage = stages[i * 2 + 1] };
    return compileSceneInitializer(allocator, spec, entities, effects, index, id, conditions, .tick);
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

/// Resolve the slot against the full constructor order, including inactive
/// reservations. Keep the first pump's effects in source order.
pub fn sceneInitializer(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, entities: []const region.Entity, entity: region.Entity, width: usize, height: usize) !?InitEffects {
    return sceneInitializerWithScenery(allocator, data, main_body, entities, entity, width, height, null, false);
}

pub fn gregminsterMusterStage(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{
        0x30, 7, 0x80, 1,   101, 7, 0x80, 2,   120, 7, 0, 1,  103, 7, 0, 2,   123,  7,    1, 1, 98, 7, 1, 2, 125,
        7,    2, 1,    102, 7,   2, 2,    127, 7,   3, 1, 99, 7,   3, 2, 127, 0x31, 0xFD,
    });
}

pub fn gregminsterMusterSelector(data: []const u8) bool {
    return ((graphCallback(data, 7) catch return false) orelse return false) == 0x7C and
        callbackWords(data, 0x90, &.{ 0x244200E8, 0xAC820498, 0x8C621BC4, 0, 0x8C420048, 0, 0x0040F809, 0x3404005C }) and
        callbackWords(data, 0x230, &.{ 0x3C058005, 0x24A52B60, 0x0040F809 });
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

pub fn toranNightInitializers(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, entities: []const region.Entity, record: region.RoomRecord) ![]const []const InitEffect {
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

pub fn compileSceneInitializer(allocator: std.mem.Allocator, spec: RoomSpec, entities: []const region.Entity, effects: []const InitEffect, index: usize, id: []const u8, conditions: []const Term, timing: enum { tick, immediate }) !Compiled {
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

pub fn addFoundingAuthored(allocator: std.mem.Allocator, data: []const u8, section: usize, spec: RoomSpec, init_order: usize, dialogue: *DialoguePool, anchors: *DialogueAnchors, population: *PopulationEntities, pop_programs: *PopulationPrograms, programs: *EventPrograms, story_indices: *[256]bool) !void {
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

pub fn hasDepartureStage(data: []const u8, entities: []const region.Entity, count: usize, departure: DepartureSource) bool {
    for (entities) |entity| {
        const stages = graphStageStream(data, entity, count) orelse continue;
        if (std.mem.eql(u8, stages, &.{ 0x0F, departure.scenery }) and
            std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x11, departure.recruit, 6 })) return true;
    }
    return false;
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

pub fn dockSourceOnlyInit(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return std.mem.startsWith(u8, raw, &.{ 0x30, 0x40, 0xFE, 1, 32, 41, 0x0F, 0, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x30, 0x40, 0xFE, 0, 32, 40, 0x0F, 1, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0x80, 1, 0xFF, 7, 0x80, 2, 0xFF, 0x26, 56, 7, 7, 0, 1, 52, 7, 0, 2, 21, 7, 7, 1, 72, 7, 7, 2, 34, 0x11, 7, 3, 7, 8, 1, 82, 7, 8, 2, 30, 0x31, 0xFD });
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

pub fn hideoutSourceOnly(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return (entity.flags == 3 and (entity.id == 145 or entity.id == 200) and entity.x_half == 254 and entity.y_half == 254 and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x0F, 35, 5, 6 }) and
        std.mem.startsWith(u8, raw, &.{ 0x10, 37, 11, 0x11, 0x80, 0, 0x34, 2, 2, 2, 37, 11, 1, 2, 37, 11 })) or
        (gateInitializer(entity) and std.mem.startsWith(u8, raw, &.{ 0x30, 7, 14, 1, 10, 7, 14, 2, 64, 7, 14, 0, 0, 0x41, 0x61, 0x31, 0xFD }));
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

pub fn dragonDenSourceOnlyInit(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0, 1, 25, 7, 0, 2, 25, 7, 0x80, 1, 25, 7, 0x80, 2, 22, 0x26, 6, 29, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0, 1, 25, 7, 0, 2, 48, 0x31, 0xFD });
}

pub fn toranMusterSourceOnlyInit(room: []const u8, index: usize) bool {
    // Room admission pins the exact guard and action for these records.
    const parking: usize = if (std.mem.eql(u8, room, "vb5cg_room_2")) 10 else 14;
    return index == parking or index == 16 or index == 17 or index == 19;
}

pub fn palaceSourceOnlyInit(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x30, 0x41, 0x10, 7, 0x80, 1, 138, 7, 0x80, 2, 254, 0x3A, 4, 0x3A, 5, 7, 5, 5, 0x26, 119, 9, 0x31, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x30, 0x41, 0x10, 0x31, 0xFD });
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

pub fn kakuBoarding(raw: []const u8) bool {
    const track = [_]u8{ 2, 5, 1, 0, 5 };
    return std.mem.startsWith(u8, raw, &.{ 0x0B, 3, 0x12, 0, 32, 0x1C, 0, 0, 38, 2, 0x0C, 0x46 }) and
        std.mem.indexOf(u8, raw[0..@min(raw.len, 128)], &([_]u8{ 0x32, 3 } ++ track ++ [_]u8{ 0x32, 4 } ++ track ++ [_]u8{ 0x32, 0x80 } ++ track ++
            [_]u8{ 0x33, 0x0A, 5, 0x42, 12, 0x42, 20, 0x4E, 4, 3, 0xFB, 9, 119, 75, 0xFD })) != null;
}

pub fn appendKakuBoardingTrack(allocator: std.mem.Allocator, tracks: *EventTracks, cmds: *CommandList, room: []const u8, program_id: []const u8, args: []const u8) !void {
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

pub fn gregminsterReturnPhase(raw: []const u8) ?enum { fight, depart } {
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x19, 0x10, 23, 16, 0x3B, 3, 8, 35, 17, 0x36, 0x33, 0x0A, 15 })) return .fight;
    if (std.mem.startsWith(u8, raw, &.{ 0x3B, 3, 8, 35, 17, 0x36, 0x33, 0x0A, 10, 0x0B, 0, 0x12, 0, 117 })) return .depart;
    return null;
}

pub fn islandSourceOnlyInitializer(data: []const u8, entity: region.Entity) bool {
    if (!gateInitializer(entity)) return false;
    const action = sourceTail(data, entity.stream_offsets[2]);
    return std.mem.startsWith(u8, action, &.{ 0x30, 0x3A, 0, 0x3A, 1, 0x26, 1, 4, 0x31, 0xFD }) or
        std.mem.startsWith(u8, action, &.{ 0x41, 0x60, 0xFD });
}

pub fn lowerSceneryDevice(allocator: std.mem.Allocator, data: []const u8, room: []const u8, program_id: []const u8, index: usize, ctx: *const GraphMotion, instruction: region.FieldInstruction, is_target: bool, cmds: *CommandList) !bool {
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
