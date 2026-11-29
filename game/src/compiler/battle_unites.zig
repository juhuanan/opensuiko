//! Native Phase 2B-2a Battle Unite Actor compiler:
//! Compiles all 32 Unite attack controller records, member/auxiliary/common
//! return actor IR programs, Beat'em up and Martial arts stage overrides, and
//! selected character animation resources directly from the disc.
//!
//! Python reference oracles:
//!   kit/tools/export_unite_programs.py
//!   kit/tools/battle_unite_camera.py
//!   kit/tools/unite_beat_controller.py
//!   kit/tools/unite_martial_controller.py
//!   kit/tools/unite_trick_controller.py
//!   kit/tools/unite_linked_controllers.py
const std = @import("std");
const battle_combat = @import("battle_combat_actors.zig");
const battle_ground = @import("battle_ground.zig");
const catalog = @import("catalog.zig");
const char_content = @import("character_content");
const characters = @import("characters.zig");
const disc = @import("disc.zig");
const ir = @import("battle_actor_ir.zig");
const item_tables = @import("item_tables.zig");
const items = @import("items.zig");
const zon = @import("zon_fmt.zig");

pub const main_base: u32 = items.main_base;
pub const sine_table_va: u32 = 0x801765BC;
pub const common_unite_return_va: u32 = 0x8016D214;
pub const common_fisherman_return_va: u32 = 0x8016D258;
pub const bandit_hit_camera_va: u32 = 0x8016D2A0;
pub const unite_action_table_va: u32 = 0x8016D2D0;

pub const CameraTarget = struct {
    focus: [3]i32,
    angles: [3]i32,
    translation: [3]i32,
    scale: [3]i32,
};

pub const HitCamera = struct {
    target: CameraTarget,
    updates: u32,
};

pub const FanBinding = struct {
    animation: u32,
    rolls: [5]i32,
    node_angles: [3]i32,
    velocity_q12: i32,
    anchor_z: i32,
    signal: u32,
};

pub const UniteMember = struct {
    id: []const u8,
    programs: []const []const u8,
    entry_program: ?[]const u8 = null,
    loop_program: ?[]const u8 = null,
    deferred_entry: bool = false,
    start_after: u16 = 0,
    reaction_on_hit: bool = false,
    reaction_variant: u8 = 0,
    reaction_group: bool = false,
    hit_camera: ?HitCamera = null,
    fan: ?FanBinding = null,
};

pub const TransitionDispatch = struct {
    member: u32,
    program: []const u8,
};

pub const UniteTransition = struct {
    trigger_member: u32,
    signal: u32,
    dispatches: []const TransitionDispatch,
};

pub const OrbitSound = struct {
    at: u32,
    id: u32,
};

pub const OrbitSpec = struct {
    anchor_member: u32,
    hold_updates: u32,
    divisor: u32,
    base_z_q12: i32,
    heights_q12: []const i32,
    sounds: []const OrbitSound,
};

pub const ControllerMode = enum { beauty, owner_clock, orbit };

pub const UniteController = struct {
    mode: ControllerMode = .beauty,
    return_at: ?u32 = null,
    vfx: []const u8,
    trigger_member: u32,
    signal: u32,
    recipient_at: u32,
    recipient_variant: u32,
    recipient_rolls: []const i32,
    damage_at: u32,
    cleanup_at: u32,
    orbit: ?OrbitSpec = null,
};

pub const BeatChild = struct {
    program: []const u8,
    resource: []const u8,
    animation: u32,
    owner: enum { self, owner } = .self,
    home: enum { spawn, parent_owner } = .spawn,
    draw_record: bool,
    offset: [3]i32,
};

pub const TargetQueue = struct {
    recipient_return: u32,
    damage: u32,
    cleanup: u32,
};

pub const UniteRecord = struct {
    record: u32,
    name: []const u8,
    members: []UniteMember,
    return_program: ?[]const u8 = null,
    transition: ?UniteTransition = null,
    embedded_returns: ?bool = null,
    dispatch_after: ?u32 = null,
    damage_member: ?u32 = null,
    damage_signal: ?u32 = null,
    damage_target_signal: ?u32 = null,
    damage_reaction: ?bool = null,
    controller: ?UniteController = null,
    wave_heights: ?[]const i32 = null,
    impact_effect: ?u32 = null,
    assist_after_damage: ?bool = null,
    beat_child: ?BeatChild = null,
    target_queue: ?TargetQueue = null,
};

pub const Phase2b2aPacket = struct {
    programs: ir.ProgramSet,
    animations: ir.AnimationSet,
    unites: []const UniteRecord,
};

const ReturnKind = enum { none, unite, fisherman };

const MemberScriptSpec = struct {
    member_id: u8,
    scripts: []const u8,
};

const UniteSpec = struct {
    members: []const MemberScriptSpec,
    return_kind: ReturnKind,
};

const unite_record_specs = [32]UniteSpec{
    // 0: Talisman attack (Pahn, Gremio)
    .{ .members = &.{ .{ .member_id = 6, .scripts = &.{9} }, .{ .member_id = 2, .scripts = &.{9} } }, .return_kind = .unite },
    // 1: Fisherman attack (Tai Ho, Yam Koo)
    .{ .members = &.{ .{ .member_id = 32, .scripts = &.{9} }, .{ .member_id = 38, .scripts = &.{9} } }, .return_kind = .fisherman },
    // 2: Wild arrow attack (Kirkis, Sylvina)
    .{ .members = &.{ .{ .member_id = 4, .scripts = &.{10} }, .{ .member_id = 9, .scripts = &.{10} } }, .return_kind = .fisherman },
    // 3: Elf attack (Kirkis, Stallion, Sylvina)
    .{ .members = &.{ .{ .member_id = 4, .scripts = &.{11} }, .{ .member_id = 75, .scripts = &.{11} }, .{ .member_id = 9, .scripts = &.{11} } }, .return_kind = .unite },
    // 4: Pirate attack (Anji, Kanak, Leonardo)
    .{ .members = &.{ .{ .member_id = 11, .scripts = &.{9} }, .{ .member_id = 43, .scripts = &.{9} }, .{ .member_id = 41, .scripts = &.{9} } }, .return_kind = .unite },
    // 5: Blacksmith attack (Maas, Moose, Meese, Mace)
    .{ .members = &.{ .{ .member_id = 70, .scripts = &.{9} }, .{ .member_id = 72, .scripts = &.{9} }, .{ .member_id = 69, .scripts = &.{9} }, .{ .member_id = 71, .scripts = &.{9} } }, .return_kind = .unite },
    // 6: Bumpy attack (Krin, Humphrey)
    .{ .members = &.{ .{ .member_id = 15, .scripts = &.{ 10, 11 } }, .{ .member_id = 21, .scripts = &.{9} } }, .return_kind = .unite },
    // 7: Pretty boy attack (Flik, Alen, Grenseal)
    .{ .members = &.{ .{ .member_id = 17, .scripts = &.{9} }, .{ .member_id = 48, .scripts = &.{9} }, .{ .member_id = 49, .scripts = &.{9} } }, .return_kind = .unite },
    // 8: Pretty girl attack (Camille, Tengaar, Kasumi)
    .{ .members = &.{ .{ .member_id = 3, .scripts = &.{9} }, .{ .member_id = 33, .scripts = &.{ 11, 12 } }, .{ .member_id = 23, .scripts = &.{10} } }, .return_kind = .none },
    // 9: Beauty attack (Cleo, Eileen, Valeria)
    .{ .members = &.{ .{ .member_id = 1, .scripts = &.{10} }, .{ .member_id = 0, .scripts = &.{10} }, .{ .member_id = 36, .scripts = &.{10} } }, .return_kind = .unite },
    // 10: Flash attack (Liukan, Fukien, Kai)
    .{ .members = &.{ .{ .member_id = 7, .scripts = &.{9} }, .{ .member_id = 18, .scripts = &.{9} }, .{ .member_id = 91, .scripts = &.{9} } }, .return_kind = .fisherman },
    // 11: Kobold attack (Kuromimi, Gon)
    .{ .members = &.{ .{ .member_id = 14, .scripts = &.{9} }, .{ .member_id = 80, .scripts = &.{9} } }, .return_kind = .unite },
    // 12: Dragon Knight attack (Futch, Milia)
    .{ .members = &.{ .{ .member_id = 19, .scripts = &.{9} }, .{ .member_id = 29, .scripts = &.{9} } }, .return_kind = .unite },
    // 13: Fatal attack (Gen, Kamandol)
    .{ .members = &.{ .{ .member_id = 20, .scripts = &.{9} }, .{ .member_id = 67, .scripts = &.{9} } }, .return_kind = .unite },
    // 14: Trick attack (Meg, Juppo)
    .{ .members = &.{ .{ .member_id = 76, .scripts = &.{11} }, .{ .member_id = 39, .scripts = &.{11} } }, .return_kind = .unite },
    // 15: Warriors attack (Tengaar, Hix)
    .{ .members = &.{ .{ .member_id = 33, .scripts = &.{10} }, .{ .member_id = 63, .scripts = &.{9} } }, .return_kind = .unite },
    // 16: Couple attack (Eileen, Lepant)
    .{ .members = &.{ .{ .member_id = 0, .scripts = &.{11} }, .{ .member_id = 30, .scripts = &.{ 9, 10 } } }, .return_kind = .unite },
    // 17: Bandit attack (Varkas, Sydonia)
    .{ .members = &.{ .{ .member_id = 12, .scripts = &.{ 9, 10 } }, .{ .member_id = 31, .scripts = &.{10} } }, .return_kind = .none },
    // 18: Carpenter attack (Gen, Sansuke)
    .{ .members = &.{ .{ .member_id = 20, .scripts = &.{9} }, .{ .member_id = 95, .scripts = &.{9} } }, .return_kind = .unite },
    // 19: Wild arrow attack (Kirkis, Rubi)
    .{ .members = &.{ .{ .member_id = 4, .scripts = &.{10} }, .{ .member_id = 51, .scripts = &.{10} } }, .return_kind = .fisherman },
    // 20: Wild arrow attack (Kirkis, Stallion)
    .{ .members = &.{ .{ .member_id = 4, .scripts = &.{10} }, .{ .member_id = 75, .scripts = &.{10} } }, .return_kind = .fisherman },
    // 21: Blacksmith attack (Maas, Moose, Meese, Mace+Hero)
    .{ .members = &.{ .{ .member_id = 70, .scripts = &.{9} }, .{ .member_id = 72, .scripts = &.{9} }, .{ .member_id = 69, .scripts = &.{9} }, .{ .member_id = 5, .scripts = &.{9} } }, .return_kind = .unite },
    // 22: Blacksmith attack (Mose, Moose, Meese, Mace)
    .{ .members = &.{ .{ .member_id = 5, .scripts = &.{9} }, .{ .member_id = 72, .scripts = &.{9} }, .{ .member_id = 69, .scripts = &.{9} }, .{ .member_id = 71, .scripts = &.{9} } }, .return_kind = .unite },
    // 23: Blacksmith attack (Maas, Mose, Meese, Mace)
    .{ .members = &.{ .{ .member_id = 70, .scripts = &.{9} }, .{ .member_id = 5, .scripts = &.{9} }, .{ .member_id = 69, .scripts = &.{9} }, .{ .member_id = 71, .scripts = &.{9} } }, .return_kind = .unite },
    // 24: Blacksmith attack (Maas, Moose, Mose, Mace)
    .{ .members = &.{ .{ .member_id = 70, .scripts = &.{9} }, .{ .member_id = 72, .scripts = &.{9} }, .{ .member_id = 5, .scripts = &.{9} }, .{ .member_id = 71, .scripts = &.{9} } }, .return_kind = .unite },
    // 25: Beauty attack (Cleo, Eileen, Sonya)
    .{ .members = &.{ .{ .member_id = 1, .scripts = &.{10} }, .{ .member_id = 0, .scripts = &.{10} }, .{ .member_id = 10, .scripts = &.{10} } }, .return_kind = .unite },
    // 26: Kobold \x5b 1 attack (Kuromimi, Fu Su Lu, Gon)
    .{ .members = &.{ .{ .member_id = 14, .scripts = &.{9} }, .{ .member_id = 65, .scripts = &.{9} }, .{ .member_id = 80, .scripts = &.{9} } }, .return_kind = .unite },
    // 27: Beat'em up attack (Pahn, Ronnie)
    .{ .members = &.{ .{ .member_id = 6, .scripts = &.{ 10, 11 } }, .{ .member_id = 13, .scripts = &.{9} } }, .return_kind = .none },
    // 28: Ninja attack (Kasumi, Fuma, Kage)
    .{ .members = &.{ .{ .member_id = 23, .scripts = &.{13} }, .{ .member_id = 55, .scripts = &.{ 10, 11 } }, .{ .member_id = 22, .scripts = &.{ 10, 11 } } }, .return_kind = .none },
    // 29: Martial arts attack (Eikei, Pahn, Morgan)
    .{ .members = &.{ .{ .member_id = 66, .scripts = &.{ 9, 10, 12 } }, .{ .member_id = 6, .scripts = &.{11} }, .{ .member_id = 52, .scripts = &.{9} } }, .return_kind = .unite },
    // 30: Lepant family attack (Lepant, Eileen, Sheena)
    .{ .members = &.{ .{ .member_id = 30, .scripts = &.{11} }, .{ .member_id = 0, .scripts = &.{12} }, .{ .member_id = 62, .scripts = &.{9} } }, .return_kind = .unite },
    // 31: Master pupil attack (Hero, Kai)
    .{ .members = &.{ .{ .member_id = 8, .scripts = &.{ 10, 11 } }, .{ .member_id = 91, .scripts = &.{ 10, 11 } } }, .return_kind = .unite },
};

fn readU16(data: []const u8, off: usize) u16 {
    return std.mem.readInt(u16, data[off..][0..2], .little);
}

fn readU32(data: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

fn readI16(data: []const u8, off: usize) i16 {
    return std.mem.readInt(i16, data[off..][0..2], .little);
}

fn readI32(data: []const u8, off: usize) i32 {
    return std.mem.readInt(i32, data[off..][0..4], .little);
}

/// Port of `export_spell_scenes.effect_sine`.
pub fn effectSine(main_body: []const u8, angle_in: i32) i32 {
    var angle = angle_in & 4095;
    const sign: i32 = if (angle > 2048) -1 else 1;
    if (angle > 2048) angle -= 2048;
    const index: usize = @intCast(if (angle <= 1024) angle else 2048 - angle);
    const off: usize = @intCast(sine_table_va - main_base + 2 * @as(u32, @intCast(index)));
    return sign * @as(i32, readI16(main_body, off));
}

/// Port of `export_spell_scenes.interpreted_block`.
pub fn readInterpretedCameraBlock(main_body: []const u8, va: u32) !CameraTarget {
    if (va < main_base) return error.InvalidCameraBlockAddress;
    const off: usize = @intCast(va - main_base);
    if (off + 48 > main_body.len) return error.CameraBlockOutOfBounds;
    return .{
        .focus = .{ readI32(main_body, off + 0) >> 12, readI32(main_body, off + 4) >> 12, readI32(main_body, off + 8) >> 12 },
        .angles = .{ readI32(main_body, off + 12) >> 12, readI32(main_body, off + 16) >> 12, readI32(main_body, off + 20) >> 12 },
        .translation = .{ readI32(main_body, off + 24) >> 12, readI32(main_body, off + 28) >> 12, readI32(main_body, off + 32) >> 12 },
        .scale = .{ readI32(main_body, off + 36) >> 12, readI32(main_body, off + 40) >> 12, readI32(main_body, off + 44) >> 12 },
    };
}

fn returnVa(kind: ReturnKind) ?u32 {
    return switch (kind) {
        .none => null,
        .unite => common_unite_return_va,
        .fisherman => common_fisherman_return_va,
    };
}

fn returnName(kind: ReturnKind) ?[]const u8 {
    return switch (kind) {
        .none => null,
        .unite => "common/unite_return",
        .fisherman => "common/fisherman_return",
    };
}

const CharEntry = struct {
    id: []const u8,
    sprite_file: []const u8,
};

const AnimRequest = struct {
    native_id: u8,
    id: []const u8,
    sprite_file: []const u8,
    anims: std.ArrayList(usize),
};

fn addRequestedAnim(arena: std.mem.Allocator, map: *std.AutoHashMap(u8, AnimRequest), native_id: u8, anim: i32) !void {
    const req = map.getPtr(native_id) orelse return error.MissingCharacterAnimRequest;
    try battle_combat.appendUniqueUsize(arena, &req.anims, anim);
}

fn addProgramAnimOps(
    arena: std.mem.Allocator,
    map: *std.AutoHashMap(u8, AnimRequest),
    native_id: u8,
    ops: []const ir.RawOp,
) !void {
    for (ops) |row| {
        if (row.op == 4) {
            try addRequestedAnim(arena, map, native_id, row.args[0]);
        } else if (row.op == 24 and (row.args[0] & 1) != 0) {
            try addRequestedAnim(arena, map, native_id, row.args[1]);
        }
    }
}

pub fn buildUnites(
    arena: std.mem.Allocator,
    main_body: []const u8,
    roster: []const char_content.SourceTemplate,
    files: *battle_combat.DiscFileCache,
    battle_bin: []const u8,
    lib: *ir.ActorLibrary,
) ![]UniteRecord {
    const tables = (try item_tables.compileFromMainBody(arena, main_body)).tables;

    var chars = std.AutoHashMap(u8, CharEntry).init(arena);
    for (roster) |rec| {
        if (rec.name == null or rec.sprite_file == null or rec.id > 255) continue;
        const stable = try items.stableId(arena, rec.name.?);
        const sf = rec.sprite_file.?;
        try chars.put(@intCast(rec.id), .{ .id = stable, .sprite_file = sf });
    }

    var req_map = std.AutoHashMap(u8, AnimRequest).init(arena);

    var unites_out: [32]UniteRecord = undefined;
    for (0..32) |r_idx| {
        const spec = unite_record_specs[r_idx];
        const table_rec = tables.unites[r_idx];

        // Cross-check disc action handler & member IDs against recovered table.
        const action_off: usize = @intCast(unite_action_table_va + 4 * @as(u32, table_rec.unite_id) - main_base);
        if (readU32(main_body, action_off) < main_base) return error.InvalidUniteActionHandler;
        if (table_rec.members.len != spec.members.len) return error.UniteMemberCountMismatch;
        for (table_rec.members, spec.members) |tm, sm| {
            if (tm != sm.member_id) return error.UniteMemberIdMismatch;
        }

        var members_out = try arena.alloc(UniteMember, spec.members.len);
        for (spec.members, 0..) |mspec, m_idx| {
            const ce = chars.get(mspec.member_id) orelse return error.UnknownUniteMemberId;
            if (!req_map.contains(mspec.member_id)) {
                var init_anims: std.ArrayList(usize) = .empty;
                try init_anims.append(arena, 0);
                try req_map.put(mspec.member_id, .{
                    .native_id = mspec.member_id,
                    .id = ce.id,
                    .sprite_file = ce.sprite_file,
                    .anims = init_anims,
                });
            }

            const ppath = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{ce.sprite_file});
            const raw = try files.get(ppath);
            const tab = readU32(raw, 32);

            var primary_ids: std.ArrayList([]const u8) = .empty;
            var roots: std.ArrayList(ir.RootScript) = .empty;

            for (mspec.scripts) |scr| {
                const off = readU32(raw, tab + 4 * @as(u32, scr));
                const ops = try ir.scriptAt(arena, raw, off);
                try roots.append(arena, .{ .operations = ops });

                const pid = try std.fmt.allocPrint(arena, "{s}/unite_{d}", .{ ce.id, scr });
                try addProgramAnimOps(arena, &req_map, mspec.member_id, ops);
                const comp = try ir.compileOperations(arena, ops, ce.id, &.{}, null);
                if (comp.instructions) |ins| {
                    try lib.addProgram(.{ .id = pid, .instructions = ins });
                }
                try primary_ids.append(arena, pid);
            }

            const aux_list = try ir.auxiliaryScripts(arena, raw, main_body, roots.items, null, 0);
            for (aux_list) |ch| {
                const is_member = std.mem.eql(u8, ch.resource, "member");
                if (is_member) {
                    try addProgramAnimOps(arena, &req_map, mspec.member_id, ch.operations);
                }
                const cname = try std.mem.replaceOwned(u8, arena, ch.id, ":", "_");
                const pid = try std.fmt.allocPrint(arena, "{s}/auxiliary/{s}", .{ ce.id, cname });
                const comp = try ir.compileOperations(arena, ch.operations, if (is_member) ce.id else null, &.{}, null);
                if (comp.instructions) |ins| {
                    try lib.addProgram(.{ .id = pid, .instructions = ins });
                }
            }

            members_out[m_idx] = .{
                .id = ce.id,
                .programs = try primary_ids.toOwnedSlice(arena),
            };
        }

        if (returnVa(spec.return_kind)) |rva| {
            const ret_ops = try ir.scriptAt(arena, main_body, @intCast(rva - main_base));
            for (spec.members) |mspec| {
                for (ret_ops) |row| {
                    if (row.op == 4) {
                        try addRequestedAnim(arena, &req_map, mspec.member_id, row.args[0]);
                    }
                }
            }
        }

        unites_out[r_idx] = .{
            .record = @intCast(r_idx),
            .name = table_rec.name,
            .members = members_out,
            .return_program = returnName(spec.return_kind),
        };
    }

    // Common return programs (`common/unite_return`, `common/fisherman_return`).
    for ([2]struct { va: u32, id: []const u8 }{
        .{ .va = common_unite_return_va, .id = "common/unite_return" },
        .{ .va = common_fisherman_return_va, .id = "common/fisherman_return" },
    }) |ret_item| {
        const ops = try ir.scriptAt(arena, main_body, @intCast(ret_item.va - main_base));
        const comp = try ir.compileOperations(arena, ops, null, &.{}, null);
        const ins = comp.instructions orelse return error.UnloweredCommonReturn;
        try lib.addProgram(.{ .id = ret_item.id, .instructions = ins });
    }

    // Precompute Beauty (128 rolls), Warriors (32 heights), and Trick (50 heights) tables.
    const beauty_rolls = try arena.alloc(i32, 128);
    for (0..128) |age| {
        beauty_rolls[age] = @divTrunc(effectSine(main_body, @as(i32, @intCast(age)) * 64), 16);
    }

    const trick_heights = try arena.alloc(i32, 50);
    for (0..50) |i| {
        const s = @as(i32, @intCast(@abs(effectSine(main_body, @as(i32, @intCast(i)) * 128))));
        trick_heights[i] = -@divTrunc(s * 30, 4096);
    }

    const warriors_heights = try arena.alloc(i32, 32);
    for (0..32) |age| {
        warriors_heights[age] = 40 * effectSine(main_body, @as(i32, @intCast(age)) * 64);
    }

    const wild_arrow_rolls = [5]i32{ 340, 170, 0, -170, -340 };
    const wild_arrow_angles = [3]i32{ 0, 0, 400 };
    const wild_arrow_fan: FanBinding = .{
        .animation = 17,
        .rolls = wild_arrow_rolls,
        .node_angles = wild_arrow_angles,
        .velocity_q12 = -49152,
        .anchor_z = -40,
        .signal = 16,
    };

    // Simple primary_startup pairs/triples: records 0, 1, 3, 4, 11, 12, 18.
    for ([_]usize{ 0, 1, 3, 4, 11, 12, 18 }) |ri| {
        unites_out[ri].dispatch_after = 1;
    }

    // Wild arrow: records 2, 19, 20.
    for ([_]usize{ 2, 19, 20 }) |ri| {
        unites_out[ri].dispatch_after = 1;
        unites_out[ri].damage_member = 1;
        unites_out[ri].members[0].reaction_on_hit = true;
        unites_out[ri].members[0].reaction_group = true;
        for (unites_out[ri].members, unite_record_specs[ri].members) |*m, ms| {
            m.fan = wild_arrow_fan;
            try addRequestedAnim(arena, &req_map, ms.member_id, 17);
        }
    }

    // Blacksmith: records 5, 21, 22, 23, 24.
    for ([_]usize{ 5, 21, 22, 23, 24 }) |ri| {
        unites_out[ri].dispatch_after = 2;
        for (0..3) |mi| unites_out[ri].members[mi].reaction_on_hit = true;
        unites_out[ri].members[1].start_after = 45;
        unites_out[ri].members[2].start_after = 90;
        unites_out[ri].members[3].start_after = 135;
    }

    // Record 6: Bumpy attack.
    {
        var u = &unites_out[6];
        u.dispatch_after = 1;
        u.embedded_returns = false;
        u.damage_member = 0;
        u.damage_signal = 16;
        u.transition = .{
            .trigger_member = 1,
            .signal = 2,
            .dispatches = &.{.{ .member = 0, .program = "krin/unite_11" }},
        };
        u.members[0].entry_program = "krin/unite_10";
        u.members[0].reaction_on_hit = true; // variant 0 omitted
        u.members[1].entry_program = "humphrey/unite_9";
        u.members[1].start_after = 80;
    }

    // Record 7: Pretty boy attack.
    {
        var u = &unites_out[7];
        u.dispatch_after = 1;
        for (0..2) |mi| {
            u.members[mi].reaction_on_hit = true;
            u.members[mi].reaction_variant = 1;
        }
    }

    // Record 8: Pretty girl attack.
    {
        var u = &unites_out[8];
        u.dispatch_after = 1;
        u.embedded_returns = true;
        u.damage_member = 1;
        u.damage_signal = 2;
        u.transition = .{
            .trigger_member = 2,
            .signal = 16,
            .dispatches = &.{.{ .member = 1, .program = "tengaar/unite_12" }},
        };
        u.members[0].entry_program = "camille/unite_9";
        u.members[0].reaction_on_hit = true;
        u.members[0].reaction_variant = 1;
        u.members[1].entry_program = "tengaar/unite_11";
        u.members[2].entry_program = "kasumi/unite_10";
    }

    // Records 9, 25: Beauty attack.
    for ([_]usize{ 9, 25 }) |ri| {
        unites_out[ri].dispatch_after = 1;
        unites_out[ri].damage_reaction = false;
        unites_out[ri].controller = .{
            .vfx = "beauty",
            .trigger_member = 0,
            .signal = 16,
            .recipient_at = 65,
            .recipient_variant = 1,
            .recipient_rolls = beauty_rolls,
            .damage_at = 224,
            .cleanup_at = 225,
        };
    }

    // Record 10: Flash attack.
    {
        var u = &unites_out[10];
        u.dispatch_after = 1;
        u.controller = .{
            .mode = .owner_clock,
            .return_at = 192,
            .vfx = "flash",
            .trigger_member = 0,
            .signal = 16,
            .recipient_at = 0,
            .recipient_variant = 0,
            .recipient_rolls = &.{},
            .damage_at = 161,
            .cleanup_at = 193,
        };
    }

    // Record 13: Fatal attack.
    {
        var u = &unites_out[13];
        u.dispatch_after = 1;
        u.embedded_returns = false;
        u.damage_member = 1;
        u.damage_signal = 2;
        u.transition = .{
            .trigger_member = 1,
            .signal = 16,
            .dispatches = &.{.{ .member = 0, .program = "gen/unite_9" }},
        };
        u.members[0].entry_program = "gen/unite_9";
        u.members[0].deferred_entry = true;
        u.members[0].reaction_on_hit = true;
        u.members[0].reaction_variant = 1;
        u.members[1].entry_program = "kamandol/unite_9";
    }

    // Record 14: Trick attack.
    {
        var u = &unites_out[14];
        u.dispatch_after = 1;
        u.wave_heights = trick_heights;
        for (u.members) |*m| {
            m.entry_program = m.programs[0];
        }
        try addRequestedAnim(arena, &req_map, 39, 19);
    }

    // Record 15: Warriors attack.
    {
        var u = &unites_out[15];
        u.dispatch_after = 1;
        u.damage_reaction = false;
        u.controller = .{
            .mode = .orbit,
            .vfx = "warriors",
            .trigger_member = 0,
            .signal = 16,
            .recipient_at = 81,
            .recipient_variant = 1,
            .recipient_rolls = &.{},
            .damage_at = 128,
            .cleanup_at = 129,
            .orbit = .{
                .anchor_member = 1,
                .hold_updates = 64,
                .divisor = 16,
                .base_z_q12 = -245760,
                .heights_q12 = warriors_heights,
                .sounds = &.{
                    .{ .at = 1, .id = 2079 },
                    .{ .at = 65, .id = 1316 },
                    .{ .at = 81, .id = 1313 },
                },
            },
        };
    }

    // Record 16: Couple attack.
    {
        var u = &unites_out[16];
        u.dispatch_after = 1;
        u.damage_member = 1;
        u.impact_effect = 6;
        u.transition = .{
            .trigger_member = 0,
            .signal = 16,
            .dispatches = &.{.{ .member = 1, .program = "lepant/unite_10" }},
        };
        u.members[0].entry_program = "eileen/unite_11";
        u.members[1].entry_program = "lepant/unite_9";
    }

    // Record 17: Bandit attack.
    {
        var u = &unites_out[17];
        u.dispatch_after = 1;
        u.embedded_returns = true;
        u.damage_target_signal = 2;
        u.damage_reaction = false;
        u.transition = .{
            .trigger_member = 0,
            .signal = 16,
            .dispatches = &.{.{ .member = 1, .program = "sydonia/unite_10" }},
        };
        u.members[0].entry_program = "varkas/unite_9";
        u.members[0].reaction_on_hit = true;
        u.members[0].reaction_variant = 1;
        u.members[0].hit_camera = .{
            .target = try readInterpretedCameraBlock(main_body, bandit_hit_camera_va),
            .updates = 30,
        };
        u.members[1].entry_program = "sydonia/unite_10";
        u.members[1].deferred_entry = true;
        u.members[1].reaction_on_hit = true;
        u.members[1].reaction_variant = 2;
    }

    // Record 26: Kobold \x5b 1 attack.
    {
        var u = &unites_out[26];
        u.dispatch_after = 1;
        u.assist_after_damage = true;
        u.members[0].reaction_on_hit = true;
        u.members[0].reaction_variant = 1;
    }

    // Record 27: Beat'em up attack.
    {
        const pan_raw = try files.get("DATA/04_PLAY/PAN.BIN");
        const bel_raw = try files.get("DATA/04_PLAY/BEL.BIN");
        const beat_stages = [_]struct {
            raw: []const u8,
            native_id: u8,
            char_id: []const u8,
            script: u32,
            prog_id: []const u8,
        }{
            .{ .raw = pan_raw, .native_id = 6, .char_id = "pahn", .script = 10, .prog_id = "pahn/beat_entry" },
            .{ .raw = bel_raw, .native_id = 13, .char_id = "ronnie", .script = 9, .prog_id = "ronnie/beat_entry" },
            .{ .raw = bel_raw, .native_id = 13, .char_id = "ronnie", .script = 10, .prog_id = "ronnie/beat_followup" },
            .{ .raw = bel_raw, .native_id = 13, .char_id = "ronnie", .script = 11, .prog_id = "ronnie/beat_child" },
        };
        for (beat_stages) |st| {
            const tab = readU32(st.raw, 32);
            const off = readU32(st.raw, tab + 4 * st.script);
            const ops = try ir.scriptAt(arena, st.raw, off);
            const comp = try ir.compileOperations(arena, ops, st.char_id, &.{}, null);
            if (comp.has_unsupported or comp.instructions == null) return error.UnloweredBeatStage;
            try lib.addProgram(.{ .id = st.prog_id, .instructions = comp.instructions.? });
            for (ops) |row| {
                if (row.op == 4) try addRequestedAnim(arena, &req_map, st.native_id, row.args[0]);
            }
        }
        try addRequestedAnim(arena, &req_map, 13, 18);

        var u = &unites_out[27];
        u.return_program = null;
        u.dispatch_after = 1;
        u.embedded_returns = true;
        u.damage_member = 1;
        u.beat_child = .{
            .program = "ronnie/beat_child",
            .resource = "ronnie",
            .animation = 18,
            .owner = .self,
            .home = .parent_owner,
            .draw_record = false,
            .offset = .{ -10, 0, -20 },
        };
        u.transition = .{
            .trigger_member = 0,
            .signal = 16,
            .dispatches = &.{.{ .member = 1, .program = "ronnie/beat_followup" }},
        };
        u.members[0].programs = &.{"pahn/beat_entry"};
        u.members[0].entry_program = "pahn/beat_entry";
        u.members[0].reaction_on_hit = true;
        u.members[0].reaction_variant = 1;
        u.members[1].programs = &.{ "ronnie/beat_entry", "ronnie/beat_followup" };
        u.members[1].entry_program = "ronnie/beat_entry";
    }

    // Record 28: Ninja attack.
    {
        var u = &unites_out[28];
        u.dispatch_after = 1;
        u.embedded_returns = true;
        u.transition = .{
            .trigger_member = 0,
            .signal = 16,
            .dispatches = &.{
                .{ .member = 1, .program = "fuma/unite_11" },
                .{ .member = 2, .program = "kage/unite_11" },
            },
        };
        u.members[0].entry_program = "kasumi/unite_13";
        u.members[0].reaction_on_hit = true;
        u.members[0].reaction_variant = 1;
        u.members[1].entry_program = "fuma/unite_10";
        u.members[2].entry_program = "kage/unite_10";
    }

    // Record 29: Martial arts attack.
    {
        const eik_raw = try files.get("DATA/04_PLAY/EIK.BIN");
        const eik_tab = readU32(eik_raw, 32);
        const strike_ops = try ir.scriptAt(arena, eik_raw, readU32(eik_raw, eik_tab + 4 * 10));

        const martial_specs = [_]struct {
            native_id: u8,
            setup_script: u32,
        }{
            .{ .native_id = 66, .setup_script = 9 },
            .{ .native_id = 6, .setup_script = 11 },
            .{ .native_id = 52, .setup_script = 9 },
        };
        var u = &unites_out[29];
        u.return_program = "common/unite_return";
        u.dispatch_after = 1;
        u.damage_reaction = false;
        u.target_queue = .{ .recipient_return = 80, .damage = 140, .cleanup = 200 };

        for (martial_specs, 0..) |ms, mi| {
            const ce = chars.get(ms.native_id) orelse return error.UnknownUniteMemberId;
            const mpath = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{ce.sprite_file});
            const mraw = try files.get(mpath);
            const mtab = readU32(mraw, 32);
            const setup_ops = try ir.scriptAt(arena, mraw, readU32(mraw, mtab + 4 * ms.setup_script));

            const setup_name = try std.fmt.allocPrint(arena, "{s}/martial_setup", .{ce.id});
            const strike_name = try std.fmt.allocPrint(arena, "{s}/martial_strike", .{ce.id});

            for ([2]struct { name: []const u8, ops: []const ir.RawOp }{
                .{ .name = setup_name, .ops = setup_ops },
                .{ .name = strike_name, .ops = strike_ops },
            }) |stage| {
                const comp = try ir.compileOperations(arena, stage.ops, ce.id, &.{}, null);
                if (comp.has_unsupported or comp.instructions == null) return error.UnloweredMartialStage;
                try lib.addProgram(.{ .id = stage.name, .instructions = comp.instructions.? });
                for (stage.ops) |row| {
                    if (row.op == 4) try addRequestedAnim(arena, &req_map, ms.native_id, row.args[0]);
                }
            }

            const progs = try arena.alloc([]const u8, 2);
            progs[0] = setup_name;
            progs[1] = strike_name;
            u.members[mi].programs = progs;
            u.members[mi].entry_program = setup_name;
            u.members[mi].loop_program = strike_name;
        }
    }

    // Record 30: Lepant family attack.
    {
        var u = &unites_out[30];
        u.dispatch_after = 1;
        u.damage_target_signal = 16;
        u.damage_reaction = false;
        for (0..3) |mi| {
            u.members[mi].reaction_on_hit = true;
            u.members[mi].reaction_variant = @intCast(mi + 1);
        }
    }

    // Record 31: Master pupil attack.
    {
        var u = &unites_out[31];
        u.dispatch_after = 1;
        for (u.members) |*m| {
            m.entry_program = try std.fmt.allocPrint(arena, "{s}/unite_10", .{m.id});
            m.loop_program = try std.fmt.allocPrint(arena, "{s}/unite_11", .{m.id});
        }
    }

    // Emit character animation resources sorted by native character ID (matching Python).
    var req_list: std.ArrayList(AnimRequest) = .empty;
    var req_it = req_map.valueIterator();
    while (req_it.next()) |r| try req_list.append(arena, r.*);
    std.mem.sort(AnimRequest, req_list.items, {}, struct {
        fn less(_: void, a: AnimRequest, b: AnimRequest) bool {
            return a.native_id < b.native_id;
        }
    }.less);

    for (req_list.items) |req| {
        const ppath = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{req.sprite_file});
        const raw = try files.get(ppath);
        const res = try ir.animationResource(arena, req.id, raw, req.anims.items, null, 0, null, null);
        try lib.mergeResource(res);
    }

    // Emit shared_impacts if any program child references it.
    var shared_anims: std.ArrayList(usize) = .empty;
    var prog_it = lib.programs.valueIterator();
    while (prog_it.next()) |prog| {
        for (prog.instructions) |ins| {
            if (ins == .command and ins.command == .child and
                std.mem.eql(u8, ins.command.child.resource, "shared_impacts"))
            {
                try battle_combat.appendUniqueUsize(arena, &shared_anims, ins.command.child.animation);
            }
        }
    }
    if (shared_anims.items.len > 0) {
        const sec0 = try catalog.toOffset(battle_combat.battle_bin_base, try catalog.readU32(battle_bin, 0), battle_bin.len);
        const shared_res = try ir.animationResource(arena, "shared_impacts", battle_bin, shared_anims.items, sec0, battle_combat.battle_bin_base, null, null);
        try lib.mergeResource(shared_res);
    }

    return try arena.dupe(UniteRecord, &unites_out);
}

pub fn compilePhase2b2aToDir(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *disc.Image,
    catalog_bytes: []const u8,
    out_dir_path: []const u8,
) !void {
    if (std.mem.indexOf(u8, out_dir_path, "kit/work/accepted") != null or
        std.mem.indexOf(u8, out_dir_path, "assets_zig") != null)
    {
        return error.RefusedStagingWrite;
    }

    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const entries = try catalog.parseCatalog(arena, catalog_bytes);
    const slus = try catalog.loadSlus(io, arena, image, entries);
    const main = try catalog.loadMain(io, arena, image, entries);
    const play_resources = try catalog.loadPlayResources(io, arena, image, entries);
    const char_out = try characters.compileFromImages(arena, slus, main.body, play_resources);

    var files = battle_combat.DiscFileCache.init(io, gpa, image, entries);
    defer files.deinit();

    const battle_bin = try files.get("DATA/00_INIT/BATTLE.BIN");

    var lib = ir.ActorLibrary.init(arena);
    defer lib.deinit();

    const unites_slice = try buildUnites(arena, main.body, char_out.templates.templates, &files, battle_bin, &lib);
    const progs = try lib.sortedPrograms();
    const res = try lib.sortedResources();
    const prog_schema = try ir.programSchema(arena, progs, 8);

    const packet: Phase2b2aPacket = .{
        .programs = .{ .schema = prog_schema, .programs = progs },
        .animations = .{ .schema = "suikoden-actor-animations/1", .resources = res },
        .unites = unites_slice,
    };

    const zon_bytes = try zon.stringifyAlloc(gpa, packet);
    defer gpa.free(zon_bytes);

    var out_dir = try std.Io.Dir.cwd().createDirPathOpen(io, out_dir_path, .{});
    defer out_dir.close(io);
    try out_dir.writeFile(io, .{ .sub_path = "unites_2b2a.zon", .data = zon_bytes });
}

test "unite_record_specs covers all 32 Unite attacks" {
    try std.testing.expectEqual(@as(usize, 32), unite_record_specs.len);
    for (unite_record_specs) |spec| {
        try std.testing.expect(spec.members.len >= 2 and spec.members.len <= 4);
    }
}

test "UniteRecord serializes cleanly to ZON" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();

    var members = [_]UniteMember{
        .{ .id = "pahn", .programs = &.{"pahn/unite_9"} },
    };
    const rec: UniteRecord = .{
        .record = 8,
        .name = "Pretty girl attack",
        .members = &members,
        .return_program = null,
        .dispatch_after = 1,
    };
    const s = try zon.stringifyAlloc(alloc, rec);
    try std.testing.expect(std.mem.indexOf(u8, s, ".return_program = null") != null);
    try std.testing.expect(std.mem.indexOf(u8, s, ".dispatch_after = 1") != null);
}
