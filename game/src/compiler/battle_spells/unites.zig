//! Unite recipient reactions and the Beauty, Flash and Warriors scene programs.
const std = @import("std");
const battle_art = @import("../battle_art.zig");
const battle_combat = @import("../battle_combat_actors.zig");
const battle_unites = @import("../battle_unites.zig");
const catalog = @import("../catalog.zig");
const fx = @import("scene_tools.zig");
const packet = @import("packet.zig");
const ps1 = @import("../ps1_release.zig");

const battle_bin_base = battle_combat.battle_bin_base;
const beauty_camera_va: u32 = 0x8016CC1C;

fn scriptAtOps(arena: std.mem.Allocator, data: []const u8, index: usize) ![]battle_art.ScriptOp {
    const tab = try catalog.readU32(data, 32);
    const off = try catalog.readU32(data, tab + 4 * index);
    return battle_art.scriptAt(arena, data, off);
}

fn compileReactionProgram(
    arena: std.mem.Allocator,
    record: u8,
    variant: u8,
    ops: []const battle_art.ScriptOp,
    initial_wait: bool,
    inherited_lock: bool,
    has_flip_binding: bool,
    pending_handoff: *std.AutoHashMap(u8, void),
    consumed_handoff: bool,
) !packet.UniteReaction {
    // Compute operation_ticks & duration matching `journey_battle.script_events([], ops, initial_movement_wait=initial_wait)`
    var clock: u32 = 0;
    var pending_end: u32 = 0;
    const op_ticks = try arena.alloc(u32, ops.len);
    for (ops, 0..) |op_item, i| {
        op_ticks[i] = clock;
        const op = op_item.op;
        const args = op_item.args;
        if (op == 23 or op == 33) {
            const d: u32 = if (op == 33) @intCast(@max(@as(i16, 1), args[1])) else @intCast(args[1]);
            pending_end = clock + d + @intFromBool(initial_wait and clock == 0);
        } else if (op == 22) {
            pending_end = clock + @as(u32, @intCast(args[0])) + @intFromBool(initial_wait and clock == 0);
        } else if (op == 30) {
            clock += 1;
        } else if (op == 3) {
            clock += @intCast(@max(@as(i16, 1), args[0]));
        } else if (op == 21) {
            clock = @max(clock, pending_end);
        }
    }
    var duration: u16 = @intCast(clock - 1);

    var acquired = inherited_lock or consumed_handoff;
    var held = acquired;
    for (ops, op_ticks) |op_item, tick| {
        if ((op_item.op == 15 or op_item.op == 16) and op_item.args.len >= 2 and op_item.args[0] == 0 and (op_item.args[1] & 8) != 0) {
            const at = if (tick > 0) tick - 1 else 0;
            if (op_item.op == 15) {
                if (at != 0) return error.UnboundRecipientLockInterval;
                acquired = true;
                held = true;
            } else {
                if (held and at != duration) return error.UnboundRecipientLockRelease;
                held = false;
            }
        }
    }
    var retain_lock = false;
    if (held) {
        if (((record == 17 and variant == 1) or (record == 27 and variant == 1) or (record == 29 and variant == 1)) and !pending_handoff.contains(record)) {
            try pending_handoff.put(record, {});
            retain_lock = true;
        } else {
            return error.UnreleasedRecipientLock;
        }
    }

    var flip_val: ?packet.ReactionFlip = null;
    var pulse_list: std.ArrayList(packet.ReactionPulse) = .empty;
    if (has_flip_binding) {
        var install_tick: ?u16 = null;
        var shake_tick: ?u16 = null;
        var stop_tick: ?u16 = null;
        for (ops, op_ticks) |op_item, tick| {
            if (op_item.op == 35 and install_tick == null) install_tick = @intCast(tick);
            if (op_item.op == 30 and op_item.args.len >= 1) {
                if (op_item.args[0] == 1 and shake_tick == null) shake_tick = @intCast(tick);
                if (op_item.args[0] == 99) stop_tick = @intCast(tick);
            }
        }
        flip_val = .{ .start = install_tick.? - 1, .stop = stop_tick.? - 1 };
        try pulse_list.append(arena, .{ .at = shake_tick.? - 1, .delta_q12 = 20480 });
        try pulse_list.append(arena, .{ .at = shake_tick.? + 1, .delta_q12 = -20480 });
    }

    var poses: std.ArrayList(packet.ReactionPoseEvent) = .empty;
    var white: std.ArrayList(packet.ReactionWhiteEvent) = .empty;
    var offsets: std.ArrayList(packet.ReactionOffsetEvent) = .empty;
    var motions: std.ArrayList(packet.ReactionMotion) = .empty;
    var impacts: std.ArrayList(packet.ReactionImpactEvent) = .empty;
    var colors: std.ArrayList(packet.ReactionColorEvent) = .empty;
    var statuses: std.ArrayList(packet.ReactionStatusEvent) = .empty;
    var signals: std.ArrayList(packet.ReactionSignalEvent) = .empty;
    var sounds: std.ArrayList(packet.ReactionSoundEvent) = .empty;

    var cycle_row: ?u8 = null;
    var cycle_period: ?u16 = null;
    var cycle_start: ?u16 = null;
    var cycle_stop: ?u16 = null;
    var blocker: ?[]const u8 = null;
    var has_any_op35 = false;
    for (ops) |op_item| if (op_item.op == 35) {
        has_any_op35 = true;
        break;
    };

    for (ops, op_ticks) |op_item, tick| {
        const at: u16 = @intCast(if (tick > 0) tick - 1 else 0);
        const code = op_item.op;
        const args = op_item.args;
        if (code == 35 and has_flip_binding and args.len == 2 and args[0] == 0 and args[1] == 8) {
            continue;
        } else if (code == 42 and args.len == 4 and args[0] == 3 and args[1] == 0 and (args[2] == 1 or args[2] == 4) and args[3] >= 1 and args[3] <= 1000) {
            if (record == 30 and variant == 2 and !has_any_op35) continue;
            cycle_row = @intCast(args[2]);
            cycle_period = @intCast(args[3]);
        } else if (code == 35 and args.len == 2 and args[0] == 0 and args[1] == 13 and cycle_row != null and cycle_start == null) {
            cycle_start = at;
        } else if (code == 30 and args.len == 1 and args[0] == 99 and cycle_start != null and cycle_stop == null) {
            cycle_stop = at;
        } else if (code == 33 and args.len == 5 and args[0] == 3) {
            try motions.append(arena, .{
                .at = at,
                .updates = @intCast(@max(@as(i16, 1), args[1])),
                .home = true,
                .linear = true,
                .offset_q12 = .{ @as(i32, args[2]) * 4096, @as(i32, args[3]) * 4096, @as(i32, args[4]) * 4096 },
                .velocity_q12 = .{ 0, 0, 0 },
                .linear_offset = true,
            });
        } else if (code == 33 or code == 35 or code == 42) {
            blocker = "callback-owned reaction motion/animation";
        } else if (code == 4) {
            try poses.append(arena, .{ .at = at, .animation = @intCast(args[0]) });
        } else if (code == 34) {
            try sounds.append(arena, .{ .at = at, .id = @bitCast(args[0]) });
        } else if (code == 38 or code == 39) {
            try white.append(arena, .{ .at = at, .enabled = (code == 38) });
        } else if (code == 41) {
            try colors.append(arena, .{ .at = at, .rgb = .{ @intCast(args[0]), @intCast(args[1]), @intCast(args[2]) } });
        } else if (code == 40) {
            try statuses.append(arena, .{ .at = at, .kind = .enemy_sleep, .failure_percent = @intCast(args[1]) });
        } else if (code == 26 or code == 27) {
            try signals.append(arena, .{ .at = at, .bits = @bitCast(args[1]), .set = (code == 26) });
        } else if (code == 25) {
            try offsets.append(arena, .{ .at = at, .offset = .{ args[1], args[2] } });
        } else if (code == 23) {
            const mode = args[0];
            try motions.append(arena, .{
                .at = at,
                .updates = @intCast(args[1]),
                .home = (mode == 3),
                .linear = false,
                .offset_q12 = .{ @as(i32, args[2]) * 4096, @as(i32, args[3]) * 4096, @as(i32, args[4]) * 4096 },
                .velocity_q12 = .{ @as(i32, args[5]) * 2048, @as(i32, args[6]) * 2048, @as(i32, args[7]) * 2048 },
                .absolute = (mode == 0),
            });
        } else if (code == 22) {
            try motions.append(arena, .{
                .at = at,
                .updates = @intCast(args[0]),
                .home = true,
                .linear = true,
                .offset_q12 = .{ 0, 0, 0 },
                .velocity_q12 = .{ 0, 0, 0 },
            });
        } else if (code == 24) {
            const anim: u8 = @intCast(args[1]);
            const child = args[2];
            try impacts.append(arena, .{
                .at = at,
                .animation = anim,
                .offset = .{ args[3], args[4], args[5] },
                .centered = (child != 13),
            });
        }
    }

    var palette_cycle: ?packet.ReactionPaletteCycle = null;
    if (cycle_row) |row| {
        palette_cycle = .{ .row = row, .period = cycle_period.?, .start = cycle_start.?, .stop = cycle_stop.? };
    }

    if (blocker != null) {
        poses.clearRetainingCapacity();
        white.clearRetainingCapacity();
        offsets.clearRetainingCapacity();
        motions.clearRetainingCapacity();
        impacts.clearRetainingCapacity();
        flip_val = null;
        pulse_list.clearRetainingCapacity();
        colors.clearRetainingCapacity();
        statuses.clearRetainingCapacity();
        signals.clearRetainingCapacity();
        palette_cycle = null;
        sounds.clearRetainingCapacity();
    } else {
        var latest: i32 = -1;
        for (poses.items) |ev| latest = @max(latest, ev.at);
        for (white.items) |ev| latest = @max(latest, ev.at);
        for (offsets.items) |ev| latest = @max(latest, ev.at);
        for (motions.items) |ev| latest = @max(latest, ev.at);
        for (impacts.items) |ev| latest = @max(latest, ev.at);
        for (colors.items) |ev| latest = @max(latest, ev.at);
        for (signals.items) |ev| latest = @max(latest, ev.at);
        for (pulse_list.items) |ev| latest = @max(latest, ev.at);
        for (sounds.items) |ev| latest = @max(latest, ev.at);
        if (latest >= 0) duration = @max(duration, @as(u16, @intCast(latest + 1)));
    }

    return .{
        .record = record,
        .variant = variant,
        .duration = duration,
        .poses = try poses.toOwnedSlice(arena),
        .white = try white.toOwnedSlice(arena),
        .offsets = try offsets.toOwnedSlice(arena),
        .motions = try motions.toOwnedSlice(arena),
        .impacts = try impacts.toOwnedSlice(arena),
        .blocker = blocker,
        .locks_target = acquired,
        .retain_lock = retain_lock,
        .flip = flip_val,
        .focus_z_pulses = try pulse_list.toOwnedSlice(arena),
        .colors = try colors.toOwnedSlice(arena),
        .status_attempts = try statuses.toOwnedSlice(arena),
        .signals = try signals.toOwnedSlice(arena),
        .sounds = try sounds.toOwnedSlice(arena),
        .palette_cycle = palette_cycle,
    };
}

pub fn buildUniteReactions(
    arena: std.mem.Allocator,
    files: *battle_combat.DiscFileCache,
) ![]packet.UniteReaction {
    const Spec = struct {
        record: u8,
        variant: u8 = 0,
        bin: []const u8,
        script: usize,
        initial_wait: bool = true,
        inherited_lock: bool = false,
        flip: bool = false,
        truncate_at_op29: bool = false,
        prepend_hurt_white: bool = false,
    };
    const base_specs = [_]Spec{
        .{ .record = 0, .bin = "DATA/04_PLAY/GRE.BIN", .script = 15 },
        .{ .record = 1, .bin = "DATA/04_PLAY/YAM.BIN", .script = 15 },
        .{ .record = 2, .bin = "DATA/04_PLAY/KIL.BIN", .script = 15 },
        .{ .record = 3, .bin = "DATA/04_PLAY/KIL.BIN", .script = 16 },
        .{ .record = 4, .bin = "DATA/04_PLAY/ANJ.BIN", .script = 15 },
        .{ .record = 5, .bin = "DATA/04_PLAY/MAA.BIN", .script = 15 },
        .{ .record = 6, .bin = "DATA/04_PLAY/CRI.BIN", .script = 15 },
        .{ .record = 7, .bin = "DATA/04_PLAY/GRN.BIN", .script = 15 },
        .{ .record = 7, .variant = 1, .bin = "DATA/04_PLAY/FRI.BIN", .script = 15 },
        .{ .record = 8, .bin = "DATA/04_PLAY/KAS.BIN", .script = 16 },
        .{ .record = 8, .variant = 1, .bin = "DATA/04_PLAY/KAM.BIN", .script = 15, .initial_wait = false, .flip = true },
        .{ .record = 9, .variant = 1, .bin = "DATA/04_PLAY/CRE.BIN", .script = 15, .initial_wait = false },
        .{ .record = 10, .bin = "DATA/04_PLAY/KAI.BIN", .script = 15 },
        .{ .record = 11, .bin = "DATA/04_PLAY/GON.BIN", .script = 15 },
        .{ .record = 12, .bin = "DATA/04_PLAY/MRI.BIN", .script = 15 },
        .{ .record = 13, .bin = "DATA/04_PLAY/CAM.BIN", .script = 15 },
        .{ .record = 13, .variant = 1, .bin = "DATA/04_PLAY/GEN.BIN", .script = 15, .initial_wait = false },
        .{ .record = 14, .bin = "DATA/04_PLAY/JUP.BIN", .script = 12 },
        .{ .record = 15, .variant = 1, .bin = "DATA/04_PLAY/TEN.BIN", .script = 15, .initial_wait = true },
        .{ .record = 16, .bin = "DATA/04_PLAY/AIL.BIN", .script = 16 },
        .{ .record = 17, .variant = 1, .bin = "DATA/04_PLAY/BAL.BIN", .script = 10 },
        .{ .record = 17, .variant = 2, .bin = "DATA/04_PLAY/SID.BIN", .script = 15 },
        .{ .record = 18, .bin = "DATA/04_PLAY/SAS.BIN", .script = 15 },
        .{ .record = 19, .bin = "DATA/04_PLAY/KIL.BIN", .script = 15 },
        .{ .record = 20, .bin = "DATA/04_PLAY/KIL.BIN", .script = 15 },
        .{ .record = 21, .bin = "DATA/04_PLAY/MAA.BIN", .script = 15 },
        .{ .record = 22, .bin = "DATA/04_PLAY/MOS.BIN", .script = 15 },
        .{ .record = 23, .bin = "DATA/04_PLAY/MAA.BIN", .script = 15 },
        .{ .record = 24, .bin = "DATA/04_PLAY/MAA.BIN", .script = 15 },
        .{ .record = 25, .variant = 1, .bin = "DATA/04_PLAY/CRE.BIN", .script = 15, .initial_wait = false },
        .{ .record = 26, .bin = "DATA/04_PLAY/FUU.BIN", .script = 15 },
        .{ .record = 26, .variant = 1, .bin = "DATA/04_PLAY/COB.BIN", .script = 15 },
        .{ .record = 28, .bin = "DATA/04_PLAY/KAS.BIN", .script = 16 },
        .{ .record = 28, .variant = 1, .bin = "DATA/04_PLAY/KAS.BIN", .script = 15, .initial_wait = false, .flip = true },
        .{ .record = 30, .variant = 1, .bin = "DATA/04_PLAY/REP.BIN", .script = 15 },
        .{ .record = 30, .variant = 2, .bin = "DATA/04_PLAY/AIL.BIN", .script = 15 },
        .{ .record = 30, .variant = 3, .bin = "DATA/04_PLAY/SYY.BIN", .script = 15 },
        .{ .record = 31, .bin = "DATA/04_PLAY/SHU.BIN", .script = 15 },
        // Martial arts (record 29 variants 1, 2)
        .{ .record = 29, .variant = 1, .bin = "DATA/04_PLAY/EIK.BIN", .script = 11 },
        .{ .record = 29, .variant = 2, .bin = "DATA/04_PLAY/EIK.BIN", .script = 12, .prepend_hurt_white = true },
        // Beat 'em up (record 27 variants 1, 0)
        .{ .record = 27, .variant = 1, .bin = "DATA/04_PLAY/PAN.BIN", .script = 15, .inherited_lock = true, .truncate_at_op29 = true },
        .{ .record = 27, .variant = 0, .bin = "DATA/04_PLAY/BEL.BIN", .script = 12 },
    };

    var list: std.ArrayList(packet.UniteReaction) = .empty;
    var handoff = std.AutoHashMap(u8, void).init(arena);
    for (base_specs) |sp| {
        const raw = try files.get(sp.bin);
        var ops = try scriptAtOps(arena, raw, sp.script);
        if (sp.truncate_at_op29) {
            for (ops, 0..) |o, oi| {
                if (o.op == 29) {
                    ops = ops[0..oi];
                    break;
                }
            }
        }
        const consumed_handoff = ((sp.record == 17 and sp.variant == 2) or (sp.record == 27 and sp.variant == 0) or (sp.record == 29 and sp.variant == 2)) and handoff.remove(sp.record);
        var r = try compileReactionProgram(arena, sp.record, sp.variant, ops, sp.initial_wait, sp.inherited_lock, sp.flip, &handoff, consumed_handoff);
        if (sp.prepend_hurt_white) {
            const p_new = try arena.alloc(packet.ReactionPoseEvent, r.poses.len + 1);
            p_new[0] = .{ .at = 0, .animation = 1 };
            @memcpy(p_new[1..], r.poses);
            r.poses = p_new;
            const w_new = try arena.alloc(packet.ReactionWhiteEvent, r.white.len + 1);
            w_new[0] = .{ .at = 0, .enabled = true };
            @memcpy(w_new[1..], r.white);
            r.white = w_new;
        }
        try list.append(arena, r);
    }
    return list.toOwnedSlice(arena);
}

pub fn buildUniteScenes(
    arena: std.mem.Allocator,
    main_body: []const u8,
    battle_bin: []const u8,
    wave_rows: []const u16,
    pieces: []const []const u16,
    sec1_map: []const usize,
    sec7_map: []const usize,
) ![]packet.SceneEntry {
    return buildUniteScenesForLayout(arena, main_body, battle_bin, wave_rows, pieces, sec1_map, sec7_map, .reference);
}

pub fn buildUniteScenesForLayout(
    arena: std.mem.Allocator,
    main_body: []const u8,
    battle_bin: []const u8,
    wave_rows: []const u16,
    pieces: []const []const u16,
    sec1_map: []const usize,
    sec7_map: []const usize,
    layout: ps1.MainLayout,
) ![]packet.SceneEntry {
    // 1. Beauty Attack
    const beauty_prog = blk: {
        const sec7_off = try catalog.readU32(battle_bin, 7 * 4) - battle_bin_base;
        const ft7 = try catalog.readU32(battle_bin, sec7_off + 20) - battle_bin_base;
        const anim13_off = try catalog.readU32(battle_bin, ft7 + 13 * 4) - battle_bin_base;
        const fcnt = battle_bin[anim13_off];
        var heart_seq: std.ArrayList(packet.CompactSample) = .empty;
        for (0..fcnt) |j| {
            const pose_idx = battle_bin[anim13_off + 4 + 2 * j];
            const raw_ticks = battle_bin[anim13_off + 5 + 2 * j];
            const ticks: usize = if (raw_ticks == 0) 256 else raw_ticks;
            const mapped_piece: u16 = @intCast(sec7_map[pose_idx]);
            for (0..ticks) |_| {
                try heart_seq.append(arena, .{ .piece = mapped_piece });
            }
        }
        var transforms = try arena.alloc(packet.CompactSample, 226);
        var wave = try arena.alloc(?packet.ScreenSample, 226);
        for (0..226) |u| {
            const ui: i32 = @intCast(u);
            const rise: i32 = @min(ui, 64);
            const fade: i32 = @min(@max(ui - 192, 0), 32);
            transforms[u] = .{
                .piece = null,
                .position = .{ -2 * rise * 4096, 0, -40 * 4096 },
                .scale = .{ 64 * rise, 64 * rise, 64 * rise },
                .angles = .{ 0, 0, 16 * @max(0, @min(ui, 224) - 64) },
                .size = 1365 + 64 * rise - 128 * fade,
            };
            if (u < 1 or u >= 224) {
                wave[u] = null;
                continue;
            }
            const phase: i32 = @mod(ui, 200);
            const verts = try arena.alloc([4][2]i16, 64);
            for (0..64) |li| {
                const l: i32 = @intCast(li);
                const top = (battle_unites.effectSineForLayout(main_body, @divTrunc((4 * l + phase) << 12, 200), layout) * 50) >> 12;
                const bottom = (battle_unites.effectSineForLayout(main_body, @divTrunc((4 * l + phase + 3) << 12, 200), layout) * 50) >> 12;
                verts[li] = .{
                    .{ @intCast(top - 100), @intCast(l * 4) },
                    .{ @intCast(top + 420), @intCast(l * 4) },
                    .{ @intCast(bottom - 100), @intCast(l * 4 + 4) },
                    .{ @intCast(bottom + 420), @intCast(l * 4 + 4) },
                };
            }
            wave[u] = .{
                .vertices = verts,
                .tint = 0,
                .rgb = .{
                    @intCast((5120 * rise - 10240 * fade) >> 12),
                    @intCast((3072 * rise - 6144 * fade) >> 12),
                    @intCast((3072 * rise - 6144 * fade) >> 12),
                },
            };
        }
        const objs = try arena.alloc(packet.SceneObject, 30);
        for (0..30) |i| {
            objs[i] = .{
                .anchor = .world,
                .track = 0,
                .piece_track = 1,
                .particle_index = @intCast(i),
                .start = 1,
            };
        }
        const osc = try arena.alloc(i32, 128);
        for (0..128) |i| osc[i] = 30 * battle_unites.effectSineForLayout(main_body, @intCast(32 * i), layout);
        const b_cam = try battle_unites.readInterpretedCameraBlock(main_body, layout.data(beauty_camera_va));
        const tracks = try arena.alloc([]const packet.CompactSample, 2);
        tracks[0] = transforms;
        tracks[1] = try heart_seq.toOwnedSlice(arena);
        const cams = try arena.alloc(packet.CameraEvent, 1);
        cams[0] = .{ .at = 2, .updates = 60, .target = fx.cameraTarget(b_cam) };
        const wash = try arena.alloc([3]u16, 226);
        @memset(wash, .{ 0, 0, 0 });
        const sls = try arena.alloc(packet.ScreenLayer, 1);
        sls[0] = .{ .entries = wave_rows, .samples = wave, .copies = 2 };
        break :blk packet.SceneProgram{
            .group = true,
            .impact = 224,
            .duration = 225,
            .initial_draws = 150,
            .tracks = tracks,
            .objects = objs,
            .cameras = cams,
            .meshes = &.{},
            .wash = wash,
            .wash_blend = .additive,
            .screen_layers = sls,
            .emitter = .{
                .kind = .seeded_spheres,
                .start = 1,
                .loop_stop = 64,
                .spawn_stop = 192,
                .stop = 224,
                .count = 30,
                .radius = 150,

                .scale_track = 0,
                .life_max = 47,
                .initial_warmup = 32,
                .initial_phase = 64,
                .oscillation = osc,
                .color = .{ 127, 127, 127 },
            },
        };
    };

    // 2. Flash Attack (3 columns at 0x800FBEE0)
    const flash_prog = blk: {
        var gaps: [64]u16 = undefined;
        gaps[0] = 0;
        for (0..63) |idx| {
            const i: i32 = @intCast(idx);
            gaps[idx + 1] = @intCast((0x190000 - 0x3200 * (i + 1)) >> 12);
        }
        var samples = try arena.alloc(packet.CompactSample, 64);
        for (0..64) |age| {
            samples[age] = .{
                .angles = .{ 0, 0, @intCast(96 * age) },
            };
        }
        const shape = packet.ColumnShape{
            .radius = 800,
            .top_radius = 0,
            .base_height = -100,
            .height = 0,
            .inner = .{ 80, 80, 80 },
            .outer = .{ 16, 16, 16 },
        };
        const shapes = try arena.alloc(packet.ColumnShape, 64);
        @memset(shapes, shape);
        const origins = [3][3]i32{ .{ 0, -30, -40 }, .{ 0, 10, -40 }, .{ 0, 30, -40 } };
        var meshes = try arena.alloc(packet.SceneMesh, 3);
        const gaps_heap = try arena.dupe(u16, &gaps);
        for (origins, 0..) |orig, i| {
            meshes[i] = .{
                .kind = .column,
                .anchor = .world,
                .origin = orig,
                .track = 0,
                .start = 1,
                .stop = 64,
                .radius = 800,
                .segments = 10,
                .blend = .additive,
                .inner = .{ 80, 80, 80 },
                .outer = .{ 16, 16, 16 },
                .animated_angles = true,
                .segment_gaps = gaps_heap,
                .shape_samples = shapes,
            };
        }
        var swash = try arena.alloc(?[3]u16, 193);
        @memset(swash, null);
        for (64..192) |u| {
            const c: u16 = if (u <= 128) 255 else @intCast((0xFF000 - 0x3FC0 * @as(i32, @intCast(u - 128))) >> 12);
            swash[u] = .{ c, c, c };
        }
        const wash = try arena.alloc([3]u16, 194);
        @memset(wash, .{ 0, 0, 0 });
        const tracks = try arena.alloc([]const packet.CompactSample, 1);
        tracks[0] = samples;
        const sws = try arena.alloc(packet.ScreenWash, 1);
        sws[0] = .{ .depth = 7, .blend = .additive, .colors = swash };
        break :blk packet.SceneProgram{
            .group = false,
            .impact = 161,
            .duration = 193,
            .initial_draws = 0,
            .tracks = tracks,
            .objects = &.{},
            .cameras = &.{},
            .meshes = meshes,
            .wash = wash,
            .wash_blend = .additive,
            .screen_washes = sws,
        };
    };

    // 3. Warriors Attack
    const warriors_prog = blk: {
        const sec1_off = try catalog.readU32(battle_bin, 1 * 4) - battle_bin_base;
        const ft1 = try catalog.readU32(battle_bin, sec1_off + 20) - battle_bin_base;
        const anim6_off = try catalog.readU32(battle_bin, ft1 + 6 * 4) - battle_bin_base;
        const fcnt = battle_bin[anim6_off];
        var anim6_pieces: std.ArrayList(u16) = .empty;
        for (0..fcnt) |j| {
            const p_id = battle_bin[anim6_off + 4 + 2 * j];
            const raw_ticks = battle_bin[anim6_off + 5 + 2 * j];
            const ticks: usize = if (raw_ticks == 0) 256 else raw_ticks;
            const mp: u16 = @intCast(sec1_map[p_id]);
            for (0..ticks) |_| try anim6_pieces.append(arena, mp);
        }
        const ring_piece: u16 = @intCast(sec1_map[30]);
        var tracks = try arena.alloc([]const packet.CompactSample, 9);
        var objects = try arena.alloc(packet.SceneObject, 9);
        for (0..8) |i| {
            const angle: i32 = @intCast(512 * i);
            var tr = try arena.alloc(packet.CompactSample, 96);
            tr[0] = .{ .piece = null };
            for (1..96) |age| {
                const ai: i32 = @intCast(age);
                tr[age] = .{
                    .piece = ring_piece,
                    .angles = .{ 0, 0, angle + 64 * ai },
                    .scale = .{ 1 + 64 * @min(ai, 64), 4096, 4096 },
                };
            }
            tracks[i] = tr;
            objects[i] = .{
                .anchor = .caster,
                .track = @intCast(i),
                .start = 1,
                .position = .{ 30 * 4096, 0, 0 },
            };
        }
        var imp_tr = try arena.alloc(packet.CompactSample, anim6_pieces.items.len);
        imp_tr[0] = .{ .piece = null };
        for (anim6_pieces.items[1..], 1..) |p, idx| imp_tr[idx] = .{ .piece = p };
        tracks[8] = imp_tr;
        objects[8] = .{ .anchor = .target, .track = 8, .start = 81 };
        const wash = try arena.alloc([3]u16, 130);
        @memset(wash, .{ 0, 0, 0 });
        _ = pieces;
        break :blk packet.SceneProgram{
            .group = false,
            .impact = 128,
            .duration = 129,
            .initial_draws = 0,
            .tracks = tracks,
            .objects = objects,
            .cameras = &.{},
            .meshes = &.{},
            .wash = wash,
            .wash_blend = .additive,
        };
    };

    const scenes = try arena.alloc(packet.SceneEntry, 3);
    scenes[0] = .{ .id = "beauty", .name = "Beauty Attack", .program = beauty_prog, .blocker = null };
    scenes[1] = .{ .id = "flash", .name = "Flash Attack", .program = flash_prog, .blocker = null };
    scenes[2] = .{ .id = "warriors", .name = "Warriors Attack", .program = warriors_prog, .blocker = null };
    return scenes;
}
