//! Native Phase 2B-2b Enemy Special Actor compiler and full `unites.zon` assembler:
//! Ports all 9 remaining enemy special actor packs (`export_enemy_magic.py`,
//! `export_enemy_orders.py`, `export_enemy_rabbit.py`, `export_enemy_ninja.py`,
//! `export_enemy_dagon.py`, `export_enemy_whip_wolf.py`, `export_enemy_holly_fairy.py`,
//! `export_enemy_area_magic.py`, `export_enemy_regional.py`) plus the 78 party clip-3
//! animation resources, assembling the complete Unite actor packet
//! (`suikoden-unite-actors/40`) emitted as ZON.
const std = @import("std");
const battle_combat = @import("battle_combat_actors.zig");
const battle_ground = @import("battle_ground.zig");
const battle_unites = @import("battle_unites.zig");
const catalog = @import("catalog.zig");
const char_content = @import("character_content");
const characters = @import("characters.zig");
const disc = @import("disc.zig");
const ir = @import("battle_actor_ir.zig");
const items = @import("items.zig");
const zon = @import("zon_fmt.zig");

pub const main_base: u32 = ir.main_base;
pub const area_base: u32 = battle_combat.area_base;
pub const battle_bin_base: u32 = battle_combat.battle_bin_base;

pub const UpdateWindow = struct {
    launch_update: u32,
    contact_update: u32,
};

pub const FlareWindow = struct {
    launch_update: u32,
};

pub const TimedSound = struct {
    update: u32,
    id: u32,
};

pub const EnemyMagicEffect = struct {
    owner_wait_updates: u32,
    art_prepare_updates: u32,
    origin_offset: [3]i32,
    flight_offset_q12: [3]i32,
    projectile_size: u32,
    projectile_growth: u32,
    flight_updates: u32,
    flare_updates: u32,
    flare_grow_until: u32,
    flare_growth: u32,
    flare_shrink: i32,
    projectiles: []const UpdateWindow,
    flares: []const FlareWindow,
    damage_update: u32,
    cleanup_update: u32,
    reaction_update: u32,
    shock_size: u32,
    shock_updates: u32,
    sounds: []const TimedSound,
};

pub const EnemyMagicBinding = struct {
    id: []const u8,
    owner_program: []const u8,
    recipient_program: []const u8,
    selection_delay: u32,
    effect: EnemyMagicEffect,
    element: u32,
    target_rune_elements: [31]u32,
    fallback_element: u32,
};

pub const ClipKind = enum { flare, impact, projectile, golem_rock, golem_impact };

pub const CommanderBinding = struct {
    id: []const u8,
    order_program: []const u8,
    solo_program: ?[]const u8 = null,
    recipient_program: ?[]const u8 = null,
    selection_delay: u32,
};

pub const EnemyWaveBinding = struct {
    id: []const u8,
    owner_program: []const u8,
};

pub const LinePoolSpec = struct {
    count: u32,
    spawn_until: u32,
    radius: u32,
    speed_base: u32,
    speed_mod: u32,
    life_mod: u32,
    tail_frames: u32,
    stop_abs_x: u32,
    angle_y: i32,
    color: [3]u32,
};

pub const BeamSpec = struct {
    count: u32,
    clip: ClipKind,
    clip_period: u32,
    grow_until: u32,
    max_size: u32,
    size_step: u32,
    flight_start: u32,
    flight_updates: u32,
    reaction_update: u32,
    impact_clip: ClipKind,
    impact_period: u32,
    impact_loop_clear_update: u32,
    impact_end_update: u32,
    impact_size: u32,
};

pub const WaveBand = struct {
    radius: u32,
    height: i32,
    color: [3]u32,
};

pub const SirenWavesSpec = struct {
    active_until: u32,
    cycle_updates: u32,
    scale_step: u32,
    column_count: u32,
    column_delay_step: u32,
    reaction_scale: u32,
    reaction_updates: [8]u32,
    lower: WaveBand,
    upper: WaveBand,
    segments: u32,
    angle_y: i32,
    note_count: u32,
    note_delay_step: u32,
    note_turn_step: u32,
    note_local: [3]i32,
    note_poses: [4]u32,
    note_size: u32,
};

pub const GolemRocksSpec = struct {
    camera_pulse_until: u32,
    camera_pulse_z_q12: u32,
    launch_update: u32,
    flight_updates: u32,
    active_until: u32,
    draw_until: u32,
    sine_divisor: u32,
    flight_arc: u32,
    bounce_arc: u32,
    spin_step: u32,
    impact_enable_update: u32,
    reaction_update: u32,
    impact_end_update: u32,
    rock_clip: ClipKind,
    impact_clip: ClipKind,
    impact_duration: u32,
    size: u32,
};

pub const AreaMagicWorker = struct {
    origin_offset: [3]i32,
    target_z_offset: i32,
    art_prepare_updates: u32,
    damage_update: u32,
    cleanup_update: u32,
    sounds: []const TimedSound,
    line_pool: ?LinePoolSpec = null,
    beam: ?BeamSpec = null,
    waves: ?SirenWavesSpec = null,
    rocks: ?GolemRocksSpec = null,
};

pub const EnemyAreaMagicBinding = struct {
    id: []const u8,
    owner_program: []const u8,
    recipient_program: []const u8,
    wave_recipient_program: ?[]const u8 = null,
    group: bool,
    front_reject_below: u32,
    special_reject_below: u32,
    selection_delay: u32,
    first_callback_update: u32,
    warmup_updates: u32,
    ready_mailboxes: []const u32,
    worker: AreaMagicWorker,
    element: u32,
    target_rune_elements: [31]u32,
    fallback_element: u32,
    fallback_by_slot: bool,
};

pub const ShadowShape = struct {
    radius: u32,
    top_radius: u32,
    base_height: i32,
    height: i32,
    inner: [3]u32,
    outer: [3]u32,
};

pub const ShadowColumn = struct {
    segments: u32,
    radial_start_q12: u32,
    step_q12: u32,
    shape: ShadowShape,
};

pub const MirageVisual = struct {
    pose: u32,
    crop: [4]u32,
    copies: u32,
    modulation: u32,
    spread_step_q12: u32,
};

pub const EnemyRegionalBinding = struct {
    id: []const u8,
    target_row: enum { front, any_row },
    front_roll_threshold: u32,
    special_roll_threshold: ?u32 = null,
    special_delay_updates: ?u32 = null,
    special_hits: ?u32 = null,
    special_recipient_return: ?[]const u8 = null,
    shrink_step_q12: ?u32 = null,
    shrink_min_q12: ?u32 = null,
    shrink_spin_angle: ?u32 = null,
    expand_step_q12: ?u32 = null,
    expand_target_q12: ?u32 = null,
    direct_attack: ?bool = null,
    fade_updates: ?u32 = null,
    rear_triggers_special: ?bool = null,
    vanish_phase_updates: ?u32 = null,
    vanish_offset_q12: ?u32 = null,
    mirage_visual: ?MirageVisual = null,
    wait_100: ?bool = null,
    camera_shake_z_q12: ?u32 = null,
    shadow_column: ?ShadowColumn = null,
};

pub const FullUnitesPacket = struct {
    schema: []const u8,
    programs: ir.ProgramSet,
    animations: ir.AnimationSet,
    unites: []const battle_unites.UniteRecord,
    physical: []const battle_combat.PhysicalTechnique,
    counter: battle_combat.CounterSection,
    enemy_magic: EnemyMagicBinding,
    commander: CommanderBinding,
    group_orders: []const CommanderBinding,
    enemy_wave: EnemyWaveBinding,
    enemy_area_magic: []const EnemyAreaMagicBinding,
    enemy_regional: []const EnemyRegionalBinding,
};

fn readU16(data: []const u8, off: usize) u16 {
    return std.mem.readInt(u16, data[off..][0..2], .little);
}

fn readU32(data: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

fn readI32(data: []const u8, off: usize) i32 {
    return std.mem.readInt(i32, data[off..][0..4], .little);
}

fn ptrOff(data: []const u8, off: usize) !usize {
    const va = readU32(data, off);
    if (va < area_base) return error.InvalidAreaPointer;
    return @intCast(va - area_base);
}

fn uimm(data: []const u8, off: usize) u32 {
    return readU32(data, off) & 0xFFFF;
}

fn simm(data: []const u8, off: usize) i32 {
    const low: u16 = @truncate(readU32(data, off));
    return @as(i16, @bitCast(low));
}

fn readMainWord(main_body: []const u8, va: u32) !u32 {
    return catalog.vword(main_body, main_base, va);
}

fn readRawCamera(raw: []const u8, off: usize, updates: u32) battle_combat.CriticalCamera {
    var vals: [12]i32 = undefined;
    for (0..12) |k| vals[k] = readI32(raw, off + 4 * k);
    return .{
        .updates = updates,
        .target = .{
            .focus = .{ vals[0], vals[1], vals[2] },
            .angles = .{ vals[3], vals[4], vals[5] },
            .translation = .{ vals[6], vals[7], vals[8] },
            .scale = .{ vals[9], vals[10], vals[11] },
        },
    };
}

/// Port of `export_enemy_area_magic.resistance_selectors`.
pub fn resistanceSelectors(main_body: []const u8) ![31]u32 {
    var out: [31]u32 = undefined;
    for (1..32) |rune| {
        const pc = try readMainWord(main_body, 0x800C1414 + 4 * @as(u32, @intCast(rune - 1)));
        if (pc == 0x800F830C) {
            out[rune - 1] = 0;
        } else if (pc == 0x800F8308) {
            out[rune - 1] = (try readMainWord(main_body, pc)) & 0xFFFF;
        } else if (try readMainWord(main_body, pc) == 0x0803E0C3 and ((try readMainWord(main_body, pc + 4)) >> 16) == 0x3411) {
            out[rune - 1] = (try readMainWord(main_body, pc + 4)) & 0xFFFF;
        } else {
            return error.UnresolvedResistanceSelector;
        }
    }
    return out;
}

/// Port of `journey_battle.script_events` up to and including the first `op == 35`.
pub fn scriptDurationUntilOp35(res: ir.AnimResource, ops: []const ir.RawOp) !u32 {
    var clock: u32 = 0;
    var selected: i32 = 0;
    var selected_at: u32 = 0;
    var pending_end: u32 = 0;
    for (ops) |row| {
        switch (row.op) {
            4 => {
                selected = row.args[0];
                selected_at = clock;
            },
            23, 33 => {
                const dur: u32 = if (row.op == 33) @intCast(@max(@as(i32, 1), row.args[1])) else @intCast(row.args[1]);
                pending_end = clock + dur;
            },
            22 => {
                pending_end = clock + @as(u32, @intCast(row.args[0]));
            },
            30 => clock += 1,
            3 => clock += @as(u32, @intCast(@max(@as(i32, 1), row.args[0]))),
            21 => clock = @max(clock, pending_end),
            5 => {
                var found_clip: ?ir.AnimClip = null;
                for (res.clips) |c| {
                    if (c.id == @as(u16, @intCast(selected))) {
                        found_clip = c;
                        break;
                    }
                }
                const clip = found_clip orelse return error.MissingAnimClipForClock;
                if (clip.advances) {
                    if (clip.loop) return error.LoopingClipBlocksClock;
                    var dur: u32 = 0;
                    for (clip.frames) |f| dur += f.updates;
                    clock = @max(clock, selected_at + dur);
                }
            },
            35 => break,
            else => {},
        }
    }
    return clock;
}

fn compileAndAddProgram(
    arena: std.mem.Allocator,
    raw: []const u8,
    offset: usize,
    tab_off: ?usize,
    pid: []const u8,
    member_prefix: ?[]const u8,
    local_effects: []const ir.LocalEffect,
    member_resource: ?[]const u8,
    lib: *ir.ActorLibrary,
    selected_opt: ?*std.ArrayList(usize),
    use_stream: bool,
) ![]const ir.RawOp {
    const ops = if (use_stream)
        try ir.stream(arena, raw, offset, tab_off, area_base)
    else
        try ir.scriptAt(arena, raw, offset);
    const comp = try ir.compileOperations(arena, ops, member_prefix, local_effects, member_resource);
    if (comp.has_unsupported or comp.instructions == null) return error.UnloweredSpecialProgram;
    const ins = comp.instructions.?;
    try lib.addProgram(.{ .id = pid, .instructions = ins });
    if (selected_opt) |sel| {
        for (ins) |item| {
            if (item != .command) continue;
            switch (item.command) {
                .animation => |a| try battle_combat.appendUniqueUsize(arena, sel, a),
                .child => |c| if (member_resource) |mr| {
                    if (std.mem.eql(u8, c.resource, mr)) {
                        try battle_combat.appendUniqueUsize(arena, sel, c.animation);
                    }
                },
                else => {},
            }
        }
    }
    return ops;
}

fn compileAuxChildren(
    arena: std.mem.Allocator,
    main_body: []const u8,
    raw: []const u8,
    roots: []const ir.RootScript,
    prefix: []const u8,
    tab_va: ?u32,
    member_res: ?[]const u8,
    member_local: []const ir.LocalEffect,
    lib: *ir.ActorLibrary,
    selected_opt: ?*std.ArrayList(usize),
) !void {
    const children = try ir.auxiliaryScripts(arena, raw, main_body, roots, tab_va, area_base);
    for (children) |ch| {
        const is_member = std.mem.eql(u8, ch.resource, "member");
        const cname = try std.mem.replaceOwned(u8, arena, ch.id, ":", "_");
        const pid = try std.fmt.allocPrint(arena, "{s}/auxiliary/{s}", .{ prefix, cname });
        const comp = try ir.compileOperations(
            arena,
            ch.operations,
            if (is_member) prefix else null,
            if (is_member) member_local else &.{},
            if (is_member) member_res else null,
        );
        if (comp.has_unsupported or comp.instructions == null) return error.UnloweredSpecialChild;
        const ins = comp.instructions.?;
        try lib.addProgram(.{ .id = pid, .instructions = ins });
        if (is_member) {
            if (selected_opt) |sel| {
                for (ins) |item| {
                    if (item == .command and item.command == .animation) {
                        try battle_combat.appendUniqueUsize(arena, sel, item.command.animation);
                    }
                }
            }
        }
    }
}

fn buildEnemyMagic(
    arena: std.mem.Allocator,
    main_body: []const u8,
    files: *battle_combat.DiscFileCache,
    battle_bin: []const u8,
    lib: *ir.ActorLibrary,
    selectors: [31]u32,
) !EnemyMagicBinding {
    const raw_c = try files.get("DATA/06_AREA.C/C_DATA.BIN");
    const dir = try ptrOff(raw_c, try ptrOff(raw_c, try ptrOff(raw_c, 0) + 12));
    const rec = try ptrOff(raw_c, (try ptrOff(raw_c, dir + 12)) + 3 * 4);
    const sec_c = try ptrOff(raw_c, rec + 44);

    const owner_eff = [_]ir.LocalEffect{.{ .mode = 1, .slot = 6, .id = "kobold_magic" }};
    _ = try compileAndAddProgram(arena, raw_c, 0x800A3E84 - area_base, null, "kobold_type_3/magic_owner", null, &owner_eff, null, lib, null, true);
    _ = try compileAndAddProgram(arena, raw_c, 0x800A10CC - area_base, null, "kobold_type_3/magic_recipient", null, &.{}, null, lib, null, true);

    const k_res = try ir.animationResource(arena, "kobold_type_3", raw_c, &.{ 0, 1, 3, 13, 14, 15 }, sec_c, area_base, null, null);
    try lib.mergeResource(k_res);

    const eff1_off = try catalog.toOffset(battle_bin_base, readU32(battle_bin, 4), battle_bin.len);
    const count = uimm(raw_c, 0x800809BC - area_base);
    const first = uimm(raw_c, 0x80080964 - area_base);
    const spacing = uimm(raw_c, 0x800809AC - area_base);
    const flight = uimm(raw_c, 0x80080F64 - area_base);
    const dmg_upd = uimm(raw_c, 0x80080CBC - area_base);

    const projectiles = try arena.alloc(UpdateWindow, count);
    const flares = try arena.alloc(FlareWindow, count);
    const sounds = try arena.alloc(TimedSound, count + 1);
    sounds[0] = .{ .update = 1, .id = uimm(raw_c, 0x80080C04 - area_base) };
    const shot_snd = uimm(raw_c, 0x80080C44 - area_base);
    for (0..count) |i| {
        const iu: u32 = @intCast(i);
        projectiles[i] = .{ .launch_update = first + 1 + spacing * iu, .contact_update = first + spacing * iu + flight };
        flares[i] = .{ .launch_update = 1 + spacing * iu };
        sounds[i + 1] = .{ .update = first + 1 + spacing * iu, .id = shot_snd };
    }

    const flight_hi = uimm(raw_c, 0x80080B90 - area_base);
    const flight_lo = uimm(raw_c, 0x80080B94 - area_base);
    const flight_x_q12: i32 = @bitCast((flight_hi << 16) | flight_lo);
    const shrink_lo: u16 = @truncate(try readMainWord(main_body, 0x80120844));
    const shrink_val: i32 = -@as(i32, @as(i16, @bitCast(shrink_lo)));

    return .{
        .id = "kobold_type_3",
        .owner_program = "kobold_type_3/magic_owner",
        .recipient_program = "kobold_type_3/magic_recipient",
        .selection_delay = uimm(raw_c, 0x8008075C - area_base),
        .effect = .{
            .owner_wait_updates = uimm(raw_c, 0x800803C0 - area_base),
            .art_prepare_updates = battle_bin[eff1_off + 4],
            .origin_offset = .{ @intCast(uimm(raw_c, 0x80080954 - area_base)), 0, simm(raw_c, 0x80080984 - area_base) },
            .flight_offset_q12 = .{ flight_x_q12, 0, 0 },
            .projectile_size = uimm(raw_c, 0x80080960 - area_base),
            .projectile_growth = uimm(raw_c, 0x80080F54 - area_base),
            .flight_updates = flight,
            .flare_updates = uimm(raw_c, 0x80080C64 - area_base),
            .flare_grow_until = ((try readMainWord(main_body, 0x80120814)) & 0xFFFF) - 1,
            .flare_growth = (try readMainWord(main_body, 0x80120830)) & 0xFFFF,
            .flare_shrink = shrink_val,
            .projectiles = projectiles,
            .flares = flares,
            .damage_update = dmg_upd,
            .cleanup_update = dmg_upd + 1,
            .reaction_update = first + flight,
            .shock_size = uimm(raw_c, 0x80080FC0 - area_base),
            .shock_updates = 1,
            .sounds = sounds,
        },
        .element = uimm(raw_c, 0x80080CDC - area_base),
        .target_rune_elements = selectors,
        .fallback_element = 0,
    };
}

fn buildCommander(
    arena: std.mem.Allocator,
    main_body: []const u8,
    files: *battle_combat.DiscFileCache,
    lib: *ir.ActorLibrary,
) !CommanderBinding {
    const raw_b = try files.get("DATA/02_AREA.B/B_DATA.BIN");
    const rec: usize = 0x22208;
    const tab = try ptrOff(raw_b, rec + 40);
    const sec = try ptrOff(raw_b, rec + 44);
    const prefix = "commander/beast_commander";

    var selected: std.ArrayList(usize) = .empty;
    try selected.appendSlice(arena, &.{ 0, 1, 3 });

    const ops_order = try compileAndAddProgram(arena, raw_b, try ptrOff(raw_b, tab + 4), tab, "commander/beast_commander/order", prefix, &.{}, "beast_commander", lib, &selected, true);
    const ops_recip = try compileAndAddProgram(arena, raw_b, try ptrOff(raw_b, tab + 8), tab, "commander/beast_commander/recipient", prefix, &.{}, "beast_commander", lib, &selected, true);
    const ops_solo = try compileAndAddProgram(arena, raw_b, 0x22374, tab, "commander/beast_commander/solo", prefix, &.{}, "beast_commander", lib, &selected, true);

    const roots = [_]ir.RootScript{
        .{ .operations = ops_order },
        .{ .operations = ops_recip },
        .{ .operations = ops_solo },
    };
    try compileAuxChildren(arena, main_body, raw_b, &roots, prefix, @intCast(tab + area_base), "beast_commander", &.{}, lib, &selected);

    const res = try ir.animationResource(arena, "beast_commander", raw_b, selected.items, sec, area_base, null, null);
    try lib.mergeResource(res);

    return .{
        .id = "beast_commander",
        .order_program = "commander/beast_commander/order",
        .solo_program = "commander/beast_commander/solo",
        .recipient_program = "commander/beast_commander/recipient",
        .selection_delay = uimm(raw_b, 0x1340),
    };
}

const AppendLists = struct {
    enemies: *std.ArrayList(battle_combat.CounterEnemy),
    parry_defenders: *std.ArrayList(battle_combat.ParryDefender),
    melee_enemies: *std.ArrayList(battle_combat.MeleeEnemy),
    ranged_dodges: *std.ArrayList(battle_combat.DodgeBinding),
    party_melee_dodges: *std.ArrayList(battle_combat.DodgeBinding),
};

fn buildRabbit(
    arena: std.mem.Allocator,
    main_body: []const u8,
    files: *battle_combat.DiscFileCache,
    lib: *ir.ActorLibrary,
    lists: *AppendLists,
) !void {
    const raw_b = try files.get("DATA/02_AREA.B/B_DATA.BIN");
    const rec: usize = 0x1F748;
    const tab = try ptrOff(raw_b, rec + 40);
    const sec = try ptrOff(raw_b, rec + 44);
    const prefix = "melee/killer_rabbit";

    var selected: std.ArrayList(usize) = .empty;
    try selected.appendSlice(arena, &.{ 0, 1, 3, 11, 16 });

    const eff_ret = [_]ir.LocalEffect{.{ .mode = 1, .slot = 8, .id = "rabbit_return" }};
    const eff_proj = [_]ir.LocalEffect{.{ .mode = 1, .slot = 6, .id = "rabbit_projectile_spin" }};

    const ops_atk = try compileAndAddProgram(arena, raw_b, try ptrOff(raw_b, tab + 4), tab, "melee/killer_rabbit/attack", prefix, &eff_ret, null, lib, &selected, true);
    const ops_hrt = try compileAndAddProgram(arena, raw_b, try ptrOff(raw_b, tab + 8), tab, "melee/killer_rabbit/hurt", prefix, &eff_ret, null, lib, &selected, true);
    const ops_ret = try compileAndAddProgram(arena, raw_b, try ptrOff(raw_b, tab + 16), tab, "melee/killer_rabbit/return", prefix, &eff_ret, null, lib, &selected, true);
    _ = try compileAndAddProgram(arena, raw_b, 0x1F8F0, tab, "melee/killer_rabbit/projectile_owner", prefix, &eff_proj, null, lib, &selected, true);
    _ = try compileAndAddProgram(arena, raw_b, 0x1F92C, tab, "melee/killer_rabbit/projectile_child", prefix, &eff_proj, null, lib, &selected, true);

    const roots = [_]ir.RootScript{ .{ .operations = ops_atk }, .{ .operations = ops_hrt }, .{ .operations = ops_ret } };
    try compileAuxChildren(arena, main_body, raw_b, &roots, prefix, @intCast(tab + area_base), null, &.{}, lib, null);

    const res = try ir.animationResource(arena, "killer_rabbit", raw_b, selected.items, sec, area_base, null, null);
    try lib.mergeResource(res);

    try lists.melee_enemies.append(arena, .{
        .id = "killer_rabbit",
        .attack_program = "melee/killer_rabbit/attack",
        .hurt_program = "melee/killer_rabbit/hurt",
        .return_program = "melee/killer_rabbit/return",
        .projectile = .{
            .owner_program = "melee/killer_rabbit/projectile_owner",
            .child_program = "melee/killer_rabbit/projectile_child",
            .animation = 16,
            .position_z_q12 = -81920,
            .camera = readRawCamera(raw_b, 0x1F8C0, uimm(raw_b, 0x7C8)),
        },
    });
}

fn buildNinjaMaster(
    arena: std.mem.Allocator,
    main_body: []const u8,
    files: *battle_combat.DiscFileCache,
    lib: *ir.ActorLibrary,
    lists: *AppendLists,
) !void {
    const raw_z = try files.get("DATA/15_AREA.Z/Z_DATA.BIN");
    const rec: usize = 0x20788;
    const tab = try ptrOff(raw_z, rec + 40);
    const sec = try ptrOff(raw_z, rec + 44);
    const prefix = "melee/ninja_master";

    var selected: std.ArrayList(usize) = .empty;
    try selected.appendSlice(arena, &.{ 0, 1 });

    const ops_list = [_]struct { key: []const u8, off: usize }{
        .{ .key = "melee/ninja_master/ordinary/attack", .off = try ptrOff(raw_z, tab + 4) },
        .{ .key = "melee/ninja_master/ordinary/hurt", .off = try ptrOff(raw_z, tab + 8) },
        .{ .key = "melee/ninja_master/ordinary/return", .off = try ptrOff(raw_z, tab + 16) },
        .{ .key = "melee/ninja_master/special/owner", .off = 0x207E8 },
        .{ .key = "melee/ninja_master/special/recipient", .off = 0x208D4 },
        .{ .key = "melee/ninja_master/special/return", .off = 0x20A9C },
        .{ .key = "melee/ninja_master/defense/response", .off = try ptrOff(raw_z, tab + 12) },
        .{ .key = "melee/ninja_master/defense/strike", .off = try ptrOff(raw_z, tab + 20) },
    };
    var roots: [8]ir.RootScript = undefined;
    for (ops_list, 0..) |item, i| {
        const ops = try compileAndAddProgram(arena, raw_z, item.off, tab, item.key, prefix, &.{}, "ninja_master", lib, &selected, true);
        roots[i] = .{ .operations = ops };
    }
    try compileAuxChildren(arena, main_body, raw_z, &roots, prefix, @intCast(tab + area_base), "ninja_master", &.{}, lib, &selected);

    const res = try ir.animationResource(arena, "ninja_master", raw_z, selected.items, sec, area_base, null, null);
    try lib.mergeResource(res);

    try lists.enemies.append(arena, .{ .id = "ninja_master", .counterable = false, .attack_program = null, .return_program = null });
    try lists.melee_enemies.append(arena, .{
        .id = "ninja_master",
        .attack_program = "melee/ninja_master/ordinary/attack",
        .hurt_program = "melee/ninja_master/ordinary/hurt",
        .return_program = "melee/ninja_master/ordinary/return",
        .special = .{
            .attack_program = "melee/ninja_master/special/owner",
            .hurt_program = "melee/ninja_master/special/recipient",
            .return_program = "melee/ninja_master/special/return",
            .damage_numerator = 3,
            .damage_denominator = 2,
        },
    });
    try lists.parry_defenders.append(arena, .{
        .id = "ninja_master",
        .response_program = "melee/ninja_master/defense/response",
        .strike_program = "melee/ninja_master/defense/strike",
        .hurt_program = "melee/ninja_master/ordinary/hurt",
    });
    try lists.ranged_dodges.append(arena, .{ .id = "ninja_master", .response_program = "melee/ninja_master/defense/response" });
    try lists.party_melee_dodges.append(arena, .{ .id = "ninja_master", .response_program = "melee/ninja_master/defense/response" });
}

fn buildDagon(
    arena: std.mem.Allocator,
    main_body: []const u8,
    files: *battle_combat.DiscFileCache,
    lib: *ir.ActorLibrary,
    lists: *AppendLists,
) !void {
    const raw_g = try files.get("DATA/10_AREA.G/G_DATA.BIN");
    const rec: usize = 0x1E420;
    const tab = try ptrOff(raw_g, rec + 40);
    const sec = try ptrOff(raw_g, rec + 44);
    const prefix = "melee/dagon";
    const eff = [_]ir.LocalEffect{.{ .mode = 2, .slot = 5, .id = "recipient_spin" }};

    var selected: std.ArrayList(usize) = .empty;
    try selected.appendSlice(arena, &.{ 0, 1, 3 });

    const ops_list = [_]struct { key: []const u8, off: usize }{
        .{ .key = "melee/dagon/ordinary/attack", .off = try ptrOff(raw_g, tab + 4) },
        .{ .key = "melee/dagon/ordinary/hurt", .off = try ptrOff(raw_g, tab + 8) },
        .{ .key = "melee/dagon/ordinary/return", .off = try ptrOff(raw_g, tab + 16) },
        .{ .key = "melee/dagon/dodge/response", .off = try ptrOff(raw_g, tab + 12) },
        .{ .key = "melee/dagon/special/owner", .off = 0x1E548 },
        .{ .key = "melee/dagon/special/recipient", .off = 0x1E63C },
    };
    var roots: [6]ir.RootScript = undefined;
    for (ops_list, 0..) |item, i| {
        const ops = try compileAndAddProgram(arena, raw_g, item.off, tab, item.key, prefix, &eff, "dagon", lib, &selected, true);
        roots[i] = .{ .operations = ops };
    }
    try compileAuxChildren(arena, main_body, raw_g, &roots, prefix, @intCast(tab + area_base), "dagon", &.{}, lib, null);

    const res = try ir.animationResource(arena, "dagon", raw_g, selected.items, sec, area_base, null, null);
    try lib.mergeResource(res);

    try lists.enemies.append(arena, .{
        .id = "dagon",
        .counterable = true,
        .attack_program = "melee/dagon/ordinary/attack",
        .return_program = "melee/dagon/ordinary/return",
    });
    try lists.melee_enemies.append(arena, .{
        .id = "dagon",
        .attack_program = "melee/dagon/ordinary/attack",
        .hurt_program = "melee/dagon/ordinary/hurt",
        .return_program = "melee/dagon/ordinary/return",
        .special = .{
            .attack_program = "melee/dagon/special/owner",
            .hurt_program = "melee/dagon/special/recipient",
            .return_program = "melee/dagon/ordinary/return",
            .damage_numerator = 1,
            .damage_denominator = 2,
            .clear_contact_signal = false,
            .return_camera = readRawCamera(raw_g, 0x1E60C, uimm(raw_g, 0x1F4)),
        },
    });
    try lists.ranged_dodges.append(arena, .{ .id = "dagon", .response_program = "melee/dagon/dodge/response" });
    try lists.party_melee_dodges.append(arena, .{ .id = "dagon", .response_program = "melee/dagon/dodge/response" });
}

fn buildWhipWolf(
    arena: std.mem.Allocator,
    main_body: []const u8,
    files: *battle_combat.DiscFileCache,
    lib: *ir.ActorLibrary,
    lists: *AppendLists,
) ![]const CommanderBinding {
    const raw_e = try files.get("DATA/08_AREA.E/E_DATA.BIN");
    const rec: usize = 0x1EC7C;
    const tab = try ptrOff(raw_e, rec + 40);
    const sec = try ptrOff(raw_e, rec + 44);
    const prefix = "melee/whip_wolf";

    var selected: std.ArrayList(usize) = .empty;
    try selected.appendSlice(arena, &.{ 0, 1, 3 });

    const ops_list = [_]struct { key: []const u8, off: usize }{
        .{ .key = "melee/whip_wolf/attack", .off = try ptrOff(raw_e, tab + 4) },
        .{ .key = "melee/whip_wolf/hurt", .off = try ptrOff(raw_e, tab + 8) },
        .{ .key = "melee/whip_wolf/return", .off = try ptrOff(raw_e, tab + 16) },
        .{ .key = "melee/whip_wolf/dodge", .off = try ptrOff(raw_e, tab + 12) },
        .{ .key = "melee/whip_wolf/order", .off = 0x1ED74 },
    };
    var roots: [5]ir.RootScript = undefined;
    for (ops_list, 0..) |item, i| {
        const ops = try compileAndAddProgram(arena, raw_e, item.off, tab, item.key, prefix, &.{}, "whip_wolf", lib, &selected, true);
        roots[i] = .{ .operations = ops };
    }
    try compileAuxChildren(arena, main_body, raw_e, &roots, prefix, @intCast(tab + area_base), "whip_wolf", &.{}, lib, null);

    const res = try ir.animationResource(arena, "whip_wolf", raw_e, selected.items, sec, area_base, null, null);
    try lib.mergeResource(res);

    try lists.enemies.append(arena, .{ .id = "whip_wolf", .counterable = false, .attack_program = null, .return_program = null });
    try lists.melee_enemies.append(arena, .{
        .id = "whip_wolf",
        .attack_program = "melee/whip_wolf/attack",
        .hurt_program = "melee/whip_wolf/hurt",
        .return_program = "melee/whip_wolf/return",
    });
    try lists.ranged_dodges.append(arena, .{ .id = "whip_wolf", .response_program = "melee/whip_wolf/dodge" });
    try lists.party_melee_dodges.append(arena, .{ .id = "whip_wolf", .response_program = "melee/whip_wolf/dodge" });

    const orders = try arena.alloc(CommanderBinding, 1);
    orders[0] = .{
        .id = "whip_wolf",
        .order_program = "melee/whip_wolf/order",
        .solo_program = null,
        .recipient_program = null,
        .selection_delay = 60,
    };
    return orders;
}

fn buildHollyFairy(
    arena: std.mem.Allocator,
    main_body: []const u8,
    files: *battle_combat.DiscFileCache,
    lib: *ir.ActorLibrary,
    lists: *AppendLists,
) !EnemyWaveBinding {
    const raw_d = try files.get("DATA/07_AREA.D/D_DATA.BIN");
    const rec: usize = 0x207E0;
    const tab = try ptrOff(raw_d, rec + 40);
    const sec = try ptrOff(raw_d, rec + 44);
    const prefix = "melee/holly_fairy";

    var selected: std.ArrayList(usize) = .empty;
    try selected.appendSlice(arena, &.{ 0, 1, 3 });

    const ops_list = [_]struct { key: []const u8, off: usize }{
        .{ .key = "melee/holly_fairy/idle", .off = try ptrOff(raw_d, tab) },
        .{ .key = "melee/holly_fairy/attack", .off = try ptrOff(raw_d, tab + 4) },
        .{ .key = "melee/holly_fairy/hurt", .off = try ptrOff(raw_d, tab + 8) },
        .{ .key = "melee/holly_fairy/parry_response", .off = try ptrOff(raw_d, tab + 12) },
        .{ .key = "melee/holly_fairy/return", .off = try ptrOff(raw_d, tab + 16) },
        .{ .key = "melee/holly_fairy/parry_strike", .off = try ptrOff(raw_d, tab + 20) },
        .{ .key = "melee/holly_fairy/wave_owner", .off = 0x20938 },
    };
    var roots: [7]ir.RootScript = undefined;
    for (ops_list, 0..) |item, i| {
        const ops = try compileAndAddProgram(arena, raw_d, item.off, tab, item.key, prefix, &.{}, "holly_fairy", lib, &selected, true);
        roots[i] = .{ .operations = ops };
    }
    try compileAuxChildren(arena, main_body, raw_d, &roots, prefix, @intCast(tab + area_base), "holly_fairy", &.{}, lib, null);

    const res = try ir.animationResource(arena, "holly_fairy", raw_d, selected.items, sec, area_base, null, null);
    try lib.mergeResource(res);

    try lists.enemies.append(arena, .{
        .id = "holly_fairy",
        .counterable = true,
        .attack_program = "melee/holly_fairy/attack",
        .return_program = "melee/holly_fairy/return",
    });
    try lists.melee_enemies.append(arena, .{
        .id = "holly_fairy",
        .attack_program = "melee/holly_fairy/attack",
        .hurt_program = "melee/holly_fairy/hurt",
        .return_program = "melee/holly_fairy/return",
    });
    try lists.parry_defenders.append(arena, .{
        .id = "holly_fairy",
        .response_program = "melee/holly_fairy/parry_response",
        .strike_program = "melee/holly_fairy/parry_strike",
        .hurt_program = "melee/holly_fairy/hurt",
    });

    return .{ .id = "holly_fairy", .owner_program = "melee/holly_fairy/wave_owner" };
}

fn buildAreaMagic(
    arena: std.mem.Allocator,
    main_body: []const u8,
    files: *battle_combat.DiscFileCache,
    battle_bin: []const u8,
    lib: *ir.ActorLibrary,
    selectors: [31]u32,
    lists: *AppendLists,
) ![]const EnemyAreaMagicBinding {
    const AreaSpec = struct {
        id: []const u8,
        path: []const u8,
        record: usize,
        table: usize,
        section: usize,
        special: usize,
        slot: i16,
        thresh: u32,
        group: bool,
    };
    const specs = [_]AreaSpec{
        .{ .id = "sorcerer", .path = "DATA/08_AREA.E/E_DATA.BIN", .record = 0x2240c, .table = 0x2268c, .section = 0x22aa0, .special = 0x226f8, .slot = 6, .thresh = 51, .group = false },
        .{ .id = "siren", .path = "DATA/10_AREA.G/G_DATA.BIN", .record = 0x20e40, .table = 0x210c0, .section = 0x216c8, .special = 0x212e8, .slot = 10, .thresh = 51, .group = true },
        .{ .id = "earth_golem", .path = "DATA/11_AREA.H/H_DATA.BIN", .record = 0x236f4, .table = 0x23974, .section = 0x23d4c, .special = 0x23b4c, .slot = 8, .thresh = 71, .group = true },
    };

    const out = try arena.alloc(EnemyAreaMagicBinding, specs.len);
    for (specs, 0..) |sp, idx| {
        const raw = try files.get(sp.path);
        const prefix = try std.fmt.allocPrint(arena, "melee/{s}", .{sp.id});

        var local_arr: [3]ir.LocalEffect = undefined;
        var local_len: usize = 1;
        local_arr[0] = .{ .mode = 1, .slot = sp.slot, .id = "enemy_group_magic" };
        if (std.mem.eql(u8, sp.id, "siren")) {
            local_arr[local_len] = .{ .mode = 1, .slot = 8, .id = "camera_facing" };
            local_len += 1;
        }
        if (std.mem.eql(u8, sp.id, "earth_golem")) {
            local_arr[local_len] = .{ .mode = 1, .slot = 5, .id = "fixed_projectile" };
            local_len += 1;
        }
        const local = local_arr[0..local_len];

        var selected: std.ArrayList(usize) = .empty;
        try selected.appendSlice(arena, &.{ 0, 1, 3 });
        if (std.mem.eql(u8, sp.id, "siren")) try selected.appendSlice(arena, &.{ 13, 14, 15, 16 });

        const root_roles = [_]struct { role: []const u8, off: usize }{
            .{ .role = "idle", .off = try ptrOff(raw, sp.table) },
            .{ .role = "attack", .off = try ptrOff(raw, sp.table + 4) },
            .{ .role = "hurt", .off = try ptrOff(raw, sp.table + 8) },
            .{ .role = "dodge", .off = try ptrOff(raw, sp.table + 12) },
            .{ .role = "return", .off = try ptrOff(raw, sp.table + 16) },
            .{ .role = "special", .off = sp.special },
        };
        var roots: [6]ir.RootScript = undefined;
        for (root_roles, 0..) |rr, ri| {
            const pname = try std.fmt.allocPrint(arena, "{s}/{s}", .{ prefix, rr.role });
            const ops = try compileAndAddProgram(arena, raw, rr.off, sp.table, pname, prefix, local, sp.id, lib, &selected, true);
            roots[ri] = .{ .operations = ops };
        }
        const special_ops = roots[5].operations;

        if (std.mem.eql(u8, sp.id, "siren")) {
            _ = try compileAndAddProgram(arena, raw, 0x212d0, sp.table, "melee/siren/recipient_1", prefix, &.{}, null, lib, null, true);
            _ = try compileAndAddProgram(arena, raw, 0x21344, sp.table, "melee/siren/recipient_2", prefix, &.{}, null, lib, null, true);
        } else if (std.mem.eql(u8, sp.id, "sorcerer")) {
            _ = try compileAndAddProgram(arena, raw, 0x1e934, sp.table, "melee/sorcerer/recipient", prefix, &.{}, null, lib, null, true);
        } else {
            _ = try compileAndAddProgram(arena, raw, 0x1f4f0, sp.table, "melee/earth_golem/recipient", prefix, &.{}, null, lib, null, true);
        }

        try compileAuxChildren(arena, main_body, raw, &roots, prefix, @intCast(sp.table + area_base), sp.id, local, lib, &selected);

        const res = try ir.animationResource(arena, sp.id, raw, selected.items, sp.section, area_base, null, null);
        try lib.mergeResource(res);

        const first_cb = try scriptDurationUntilOp35(res, special_ops);

        var worker: AreaMagicWorker = undefined;
        var element: u32 = undefined;
        var fallback_element: u32 = undefined;
        var fallback_by_slot: bool = undefined;

        if (std.mem.eql(u8, sp.id, "sorcerer")) {
            const phase_0 = uimm(raw, 0xd54);
            const flight = uimm(raw, 0xdac);
            const phase_1 = uimm(raw, 0xdb4);
            const phase_2 = uimm(raw, 0xe20);
            const dmg_upd = phase_0 + phase_2;
            const bank1_off = try catalog.toOffset(battle_bin_base, readU32(battle_bin, 4), battle_bin.len);
            const snds = try arena.alloc(TimedSound, 2);
            snds[0] = .{ .update = 1, .id = uimm(raw, 0xce0) };
            snds[1] = .{ .update = phase_0 + 1, .id = uimm(raw, 0xda0) };
            worker = .{
                .origin_offset = .{ simm(raw, 0x954), simm(raw, 0x968), simm(raw, 0x980) },
                .target_z_offset = simm(raw, 0xc04),
                .art_prepare_updates = battle_bin[bank1_off + 4],
                .damage_update = dmg_upd,
                .cleanup_update = dmg_upd + 1,
                .sounds = snds,
                .line_pool = .{
                    .count = uimm(raw, 0xd38),
                    .spawn_until = uimm(raw, 0xcf0),
                    .radius = uimm(raw, 0xd30),
                    .speed_base = uimm(raw, 0x9c8),
                    .speed_mod = 64,
                    .life_mod = uimm(raw, 0xd30),
                    .tail_frames = 5,
                    .stop_abs_x = uimm(raw, 0x1234),
                    .angle_y = -1024,
                    .color = .{ 255, 64, 0 },
                },
                .beam = .{
                    .count = uimm(raw, 0x9c0),
                    .clip = .projectile,
                    .clip_period = 48,
                    .grow_until = 64,
                    .max_size = uimm(raw, 0x1068),
                    .size_step = uimm(raw, 0x1058),
                    .flight_start = phase_0 + 1,
                    .flight_updates = flight,
                    .reaction_update = phase_1 + 1,
                    .impact_clip = .impact,
                    .impact_period = 30,
                    .impact_loop_clear_update = phase_0 + phase_1 + 1,
                    .impact_end_update = 239,
                    .impact_size = uimm(raw, 0x998),
                },
            };
            element = uimm(raw, 0xe40);
            fallback_element = 1;
            fallback_by_slot = false;
        } else if (std.mem.eql(u8, sp.id, "siren")) {
            const active_until = uimm(raw, 0xed0);
            const phase_1 = uimm(raw, 0xef8);
            const dmg_upd = active_until + phase_1;
            worker = .{
                .origin_offset = .{ 0, 0, simm(raw, 0xb14) },
                .target_z_offset = 0,
                .art_prepare_updates = 0,
                .damage_update = dmg_upd,
                .cleanup_update = dmg_upd + 1,
                .sounds = &.{},
                .waves = .{
                    .active_until = active_until,
                    .cycle_updates = 65,
                    .scale_step = uimm(raw, 0x1024),
                    .column_count = uimm(raw, 0xdc8),
                    .column_delay_step = 16,
                    .reaction_scale = uimm(raw, 0x1198),
                    .reaction_updates = .{ 47, 63, 79, 95, 112, 128, 144, 160 },
                    .lower = .{ .radius = 180, .height = -300, .color = .{ 100, 144, 0 } },
                    .upper = .{ .radius = 120, .height = -200, .color = .{ 0, 0, 0 } },
                    .segments = 24,
                    .angle_y = -1024,
                    .note_count = uimm(raw, 0xe64),
                    .note_delay_step = 4,
                    .note_turn_step = uimm(raw, 0x10ac),
                    .note_local = .{ 180, 0, -300 },
                    .note_poses = .{ 14, 15, 16, 17 },
                    .note_size = 4096,
                },
            };
            element = uimm(raw, 0xf50);
            fallback_element = 0;
            fallback_by_slot = false;
        } else {
            const phase_0 = uimm(raw, 0x32d4);
            const phase_1 = uimm(raw, 0x3768);
            const flight = uimm(raw, 0x3400);
            const dmg_upd = phase_0 + phase_1;
            const bank6_off = try catalog.toOffset(battle_bin_base, readU32(battle_bin, 6 * 4), battle_bin.len);
            const snds = try arena.alloc(TimedSound, 2);
            snds[0] = .{ .update = 1, .id = uimm(raw, 0x32b8) };
            snds[1] = .{ .update = phase_0 + uimm(raw, 0x36d8) + 1, .id = uimm(raw, 0x36e0) };
            worker = .{
                .origin_offset = .{ 0, 0, simm(raw, 0x3108) },
                .target_z_offset = simm(raw, 0x33bc),
                .art_prepare_updates = battle_bin[bank6_off + 4],
                .damage_update = dmg_upd,
                .cleanup_update = dmg_upd + 2,
                .sounds = snds,
                .rocks = .{
                    .camera_pulse_until = dmg_upd - 1,
                    .camera_pulse_z_q12 = uimm(raw, 0x31a4),
                    .launch_update = phase_0 + 1,
                    .flight_updates = flight,
                    .active_until = dmg_upd,
                    .draw_until = dmg_upd + 1,
                    .sine_divisor = uimm(raw, 0x3404),
                    .flight_arc = 20,
                    .bounce_arc = 60,
                    .spin_step = uimm(raw, 0x3910),
                    .impact_enable_update = phase_0 + uimm(raw, 0x367c) + 1,
                    .reaction_update = phase_0 + uimm(raw, 0x36d8) + 1,
                    .impact_end_update = 147,
                    .rock_clip = .golem_rock,
                    .impact_clip = .golem_impact,
                    .impact_duration = 36,
                    .size = uimm(raw, 0x30e8),
                },
            };
            element = uimm(raw, 0x37ac);
            fallback_element = 0;
            fallback_by_slot = true;
        }

        const atk_p = try std.fmt.allocPrint(arena, "{s}/attack", .{prefix});
        const hrt_p = try std.fmt.allocPrint(arena, "{s}/hurt", .{prefix});
        const ret_p = try std.fmt.allocPrint(arena, "{s}/return", .{prefix});
        const ddg_p = try std.fmt.allocPrint(arena, "{s}/dodge", .{prefix});
        const spl_p = try std.fmt.allocPrint(arena, "{s}/special", .{prefix});

        try lists.enemies.append(arena, .{ .id = sp.id, .counterable = false, .attack_program = null, .return_program = null });
        try lists.melee_enemies.append(arena, .{ .id = sp.id, .attack_program = atk_p, .hurt_program = hrt_p, .return_program = ret_p });
        try lists.ranged_dodges.append(arena, .{ .id = sp.id, .response_program = ddg_p });
        try lists.party_melee_dodges.append(arena, .{ .id = sp.id, .response_program = ddg_p });

        const mailboxes: []const u32 = if (std.mem.eql(u8, sp.id, "siren")) &.{ 99, 100 } else &.{99};
        out[idx] = .{
            .id = sp.id,
            .owner_program = spl_p,
            .recipient_program = if (std.mem.eql(u8, sp.id, "siren")) "melee/siren/recipient_1" else try std.fmt.allocPrint(arena, "{s}/recipient", .{prefix}),
            .wave_recipient_program = if (std.mem.eql(u8, sp.id, "siren")) "melee/siren/recipient_2" else null,
            .group = sp.group,
            .front_reject_below = 51,
            .special_reject_below = sp.thresh,
            .selection_delay = if (std.mem.eql(u8, sp.id, "sorcerer")) 0 else 30,
            .first_callback_update = first_cb,
            .warmup_updates = if (std.mem.eql(u8, sp.id, "siren")) 20 else 0,
            .ready_mailboxes = mailboxes,
            .worker = worker,
            .element = element,
            .target_rune_elements = selectors,
            .fallback_element = fallback_element,
            .fallback_by_slot = fallback_by_slot,
        };
    }
    return out;
}

fn buildRegional(
    arena: std.mem.Allocator,
    main_body: []const u8,
    roster: []const char_content.SourceTemplate,
    files: *battle_combat.DiscFileCache,
    lib: *ir.ActorLibrary,
    lists: *AppendLists,
) ![]const EnemyRegionalBinding {
    const raw_d = try files.get("DATA/07_AREA.D/D_DATA.BIN");
    const raw_f = try files.get("DATA/09_AREA.F/F_DATA.BIN");
    const raw_h = try files.get("DATA/11_AREA.H/H_DATA.BIN");

    var regional_out = try arena.alloc(EnemyRegionalBinding, 4);

    // 1. D3 Creeper
    {
        const tab: usize = 0x24384;
        const sec: usize = 0x24894;
        const prefix = "melee/creeper";
        var selected: std.ArrayList(usize) = .empty;
        try selected.appendSlice(arena, &.{ 0, 1 });

        const ops_list = [_]struct { key: []const u8, off: usize }{
            .{ .key = "melee/creeper/attack", .off = try ptrOff(raw_d, tab + 4) },
            .{ .key = "melee/creeper/hurt", .off = try ptrOff(raw_d, tab + 8) },
            .{ .key = "melee/creeper/dodge", .off = try ptrOff(raw_d, tab + 12) },
            .{ .key = "melee/creeper/return", .off = try ptrOff(raw_d, tab + 16) },
            .{ .key = "melee/creeper/special", .off = 0x2447C },
            .{ .key = "melee/creeper/special_hurt", .off = 0x24578 },
            .{ .key = "melee/creeper/special_return", .off = 0x24598 },
        };
        var roots: [7]ir.RootScript = undefined;
        for (ops_list, 0..) |item, i| {
            const ops = try compileAndAddProgram(arena, raw_d, item.off, tab, item.key, prefix, &.{}, "creeper", lib, &selected, true);
            roots[i] = .{ .operations = ops };
        }
        try compileAuxChildren(arena, main_body, raw_d, &roots, prefix, @intCast(tab + area_base), "creeper", &.{}, lib, null);

        const extent_d = try ptrOff(raw_d, sec + 8);
        const res = try ir.animationResource(arena, "creeper", raw_d, selected.items, sec, area_base, null, extent_d);
        try lib.mergeResource(res);

        try lists.enemies.append(arena, .{
            .id = "creeper",
            .counterable = true,
            .attack_program = "melee/creeper/attack",
            .return_program = "melee/creeper/return",
        });
        try lists.melee_enemies.append(arena, .{
            .id = "creeper",
            .attack_program = "melee/creeper/attack",
            .hurt_program = "melee/creeper/hurt",
            .return_program = "melee/creeper/return",
            .special = .{ .attack_program = "melee/creeper/special", .hurt_program = "melee/creeper/special_hurt" },
        });
        try lists.ranged_dodges.append(arena, .{ .id = "creeper", .response_program = "melee/creeper/dodge" });
        try lists.party_melee_dodges.append(arena, .{ .id = "creeper", .response_program = "melee/creeper/dodge" });

        regional_out[0] = .{
            .id = "creeper",
            .target_row = .front,
            .front_roll_threshold = 51,
            .special_roll_threshold = 51,
            .special_delay_updates = 20,
            .special_hits = 3,
            .special_recipient_return = "melee/creeper/special_return",
            .shrink_step_q12 = 128,
            .shrink_min_q12 = 256,
            .shrink_spin_angle = 255,
            .expand_step_q12 = 128,
            .expand_target_q12 = 4096,
        };
    }

    // 2. F2 Shadow Man
    {
        const tab: usize = 0x22B18;
        const sec: usize = 0x22E78;
        const prefix = "melee/shadow_man";
        var selected: std.ArrayList(usize) = .empty;
        try selected.appendSlice(arena, &.{ 0, 1 });

        const eff_local = [_]ir.LocalEffect{.{ .mode = 1, .slot = 9, .id = "shadow_fade" }};
        const eff_owner = [_]ir.LocalEffect{.{ .mode = 2, .slot = 8, .id = "shadow_hurt" }};

        const ops_atk = try compileAndAddProgram(arena, raw_f, try ptrOff(raw_f, tab + 4), tab, "melee/shadow_man/attack", prefix, &eff_local, "shadow_man", lib, &selected, true);
        const ops_ddg = try compileAndAddProgram(arena, raw_f, try ptrOff(raw_f, tab + 12), tab, "melee/shadow_man/dodge", prefix, &eff_local, "shadow_man", lib, &selected, true);
        const ops_ret = try compileAndAddProgram(arena, raw_f, try ptrOff(raw_f, tab + 16), tab, "melee/shadow_man/return", prefix, &eff_local, "shadow_man", lib, &selected, true);
        // Shadow Man's hurt MUST use `scriptAt` (stopping at op 36 [4] -> tail_return)
        // and targets the recipient, so it does not add clips to `shadow_man`.
        const ops_hrt = try compileAndAddProgram(arena, raw_f, try ptrOff(raw_f, tab + 8), null, "melee/shadow_man/hurt", prefix, &eff_owner, "shadow_man", lib, null, false);

        const roots = [_]ir.RootScript{
            .{ .operations = ops_atk },
            .{ .operations = ops_ddg },
            .{ .operations = ops_ret },
            .{ .operations = ops_hrt },
        };
        try compileAuxChildren(arena, main_body, raw_f, &roots, prefix, @intCast(tab + area_base), "shadow_man", &.{}, lib, null);

        const res = try ir.animationResource(arena, "shadow_man", raw_f, selected.items, sec, area_base, null, null);
        try lib.mergeResource(res);

        try lists.enemies.append(arena, .{ .id = "shadow_man", .counterable = false, .attack_program = null, .return_program = null });
        try lists.melee_enemies.append(arena, .{
            .id = "shadow_man",
            .attack_program = "melee/shadow_man/attack",
            .hurt_program = "melee/shadow_man/hurt",
            .return_program = "melee/shadow_man/return",
        });
        try lists.ranged_dodges.append(arena, .{ .id = "shadow_man", .response_program = "melee/shadow_man/dodge" });
        try lists.party_melee_dodges.append(arena, .{ .id = "shadow_man", .response_program = "melee/shadow_man/dodge" });

        const step_q12 = uimm(raw_f, 0x21D8);
        const radial_start = uimm(raw_f, 0x20C0);
        regional_out[1] = .{
            .id = "shadow_man",
            .target_row = .front,
            .front_roll_threshold = 51,
            .direct_attack = true,
            .fade_updates = 80,
            .wait_100 = true,
            .camera_shake_z_q12 = 20480,
            .shadow_column = .{
                .segments = 32,
                .radial_start_q12 = radial_start,
                .step_q12 = step_q12,
                .shape = .{
                    .radius = 120,
                    .top_radius = 120,
                    .base_height = -5,
                    .height = 0,
                    .inner = .{ 128, 128, 128 },
                    .outer = .{ 0, 0, 0 },
                },
            },
        };
    }

    // 3 & 4. F3 Mirage & H2 Mirage
    const mirage_specs = [_]struct {
        id: []const u8,
        raw: []const u8,
        tab: usize,
        sec: usize,
        special_off: usize,
        special_hurt_off: usize,
        vanish_start: usize,
        wait_100: bool,
    }{
        .{ .id = "mirage_f", .raw = raw_f, .tab = 0x24B8C, .sec = 0x24F7C, .special_off = 0x24C40, .special_hurt_off = 0x24C98, .vanish_start = 0x25B0, .wait_100 = true },
        .{ .id = "mirage_h", .raw = raw_h, .tab = 0x21698, .sec = 0x21A84, .special_off = 0x21748, .special_hurt_off = 0x217A0, .vanish_start = 0xB28, .wait_100 = false },
    };

    const mirage_eff = [_]ir.LocalEffect{
        .{ .mode = 1, .slot = 6, .id = "mirage_vanish_left" },
        .{ .mode = 1, .slot = 8, .id = "mirage_fade" },
        .{ .mode = 1, .slot = 9, .id = "mirage_vanish_right" },
    };

    for (mirage_specs, 0..) |ms, mi| {
        const prefix = try std.fmt.allocPrint(arena, "melee/{s}", .{ms.id});
        var selected: std.ArrayList(usize) = .empty;
        try selected.appendSlice(arena, &.{ 0, 1 });

        const role_defs = [_]struct { role: []const u8, off: usize }{
            .{ .role = "attack", .off = try ptrOff(ms.raw, ms.tab + 4) },
            .{ .role = "hurt", .off = try ptrOff(ms.raw, ms.tab + 8) },
            .{ .role = "dodge", .off = try ptrOff(ms.raw, ms.tab + 12) },
            .{ .role = "return", .off = try ptrOff(ms.raw, ms.tab + 16) },
            .{ .role = "special", .off = ms.special_off },
            .{ .role = "special_hurt", .off = ms.special_hurt_off },
        };
        var roots: [6]ir.RootScript = undefined;
        for (role_defs, 0..) |rd, ri| {
            const pname = try std.fmt.allocPrint(arena, "{s}/{s}", .{ prefix, rd.role });
            const ops = try compileAndAddProgram(arena, ms.raw, rd.off, ms.tab, pname, prefix, &mirage_eff, ms.id, lib, &selected, true);
            roots[ri] = .{ .operations = ops };
        }
        try compileAuxChildren(arena, main_body, ms.raw, &roots, prefix, @intCast(ms.tab + area_base), ms.id, &.{}, lib, null);

        const res = try ir.animationResource(arena, ms.id, ms.raw, selected.items, ms.sec, area_base, null, null);
        try lib.mergeResource(res);

        const atk_p = try std.fmt.allocPrint(arena, "{s}/attack", .{prefix});
        const hrt_p = try std.fmt.allocPrint(arena, "{s}/hurt", .{prefix});
        const ddg_p = try std.fmt.allocPrint(arena, "{s}/dodge", .{prefix});
        const ret_p = try std.fmt.allocPrint(arena, "{s}/return", .{prefix});
        const spl_p = try std.fmt.allocPrint(arena, "{s}/special", .{prefix});
        const sph_p = try std.fmt.allocPrint(arena, "{s}/special_hurt", .{prefix});

        try lists.enemies.append(arena, .{ .id = ms.id, .counterable = false, .attack_program = null, .return_program = null });
        try lists.melee_enemies.append(arena, .{
            .id = ms.id,
            .attack_program = atk_p,
            .hurt_program = hrt_p,
            .return_program = ret_p,
            .special = .{ .attack_program = spl_p, .hurt_program = sph_p },
        });
        try lists.ranged_dodges.append(arena, .{ .id = ms.id, .response_program = ddg_p });
        try lists.party_melee_dodges.append(arena, .{ .id = ms.id, .response_program = ddg_p });

        const poses_off = try ptrOff(ms.raw, ms.sec + 16);
        const pose0 = try ptrOff(ms.raw, poses_off);
        regional_out[2 + mi] = .{
            .id = ms.id,
            .target_row = .any_row,
            .front_roll_threshold = 51,
            .rear_triggers_special = true,
            .vanish_phase_updates = 30,
            .vanish_offset_q12 = 131072,
            .mirage_visual = .{
                .pose = 0,
                .crop = .{ ms.raw[pose0 + 8], ms.raw[pose0 + 9], ms.raw[pose0 + 12], ms.raw[pose0 + 13] },
                .copies = uimm(ms.raw, ms.vanish_start + 0x2AC),
                .modulation = uimm(ms.raw, ms.vanish_start + 0x310),
                .spread_step_q12 = uimm(ms.raw, ms.vanish_start + 0x570),
            },
            .wait_100 = ms.wait_100,
        };
    }

    // 78 party character clip 3 animations (already compiled return scripts in Phase 2B-1).
    for (roster) |rec| {
        if (rec.name == null or rec.sprite_file == null) continue;
        const cid = try items.stableId(arena, rec.name.?);
        const ppath = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{rec.sprite_file.?});
        const raw = try files.get(ppath);
        const res = try ir.animationResource(arena, cid, raw, &.{3}, null, 0, null, null);
        try lib.mergeResource(res);
    }

    return regional_out;
}

pub fn compileFullUnites(
    arena: std.mem.Allocator,
    main_body: []const u8,
    roster: []const char_content.SourceTemplate,
    files: *battle_combat.DiscFileCache,
    battle_bin: []const u8,
) !FullUnitesPacket {
    var lib = ir.ActorLibrary.init(arena);
    errdefer lib.deinit();

    const unites_slice = try battle_unites.buildUnites(arena, main_body, roster, files, battle_bin, &lib);
    const p2b1 = try battle_combat.buildPhase2b1(arena, main_body, roster, files, battle_bin, &lib);

    var enemies_list: std.ArrayList(battle_combat.CounterEnemy) = .empty;
    try enemies_list.appendSlice(arena, p2b1.counter.enemies);
    var parry_def_list: std.ArrayList(battle_combat.ParryDefender) = .empty;
    try parry_def_list.appendSlice(arena, p2b1.counter.parries.defenders);
    var melee_enemies_list: std.ArrayList(battle_combat.MeleeEnemy) = .empty;
    try melee_enemies_list.appendSlice(arena, p2b1.counter.melee.enemies);
    var ranged_dodges_list: std.ArrayList(battle_combat.DodgeBinding) = .empty;
    try ranged_dodges_list.appendSlice(arena, p2b1.counter.ranged.dodges);
    var party_melee_dodges_list: std.ArrayList(battle_combat.DodgeBinding) = .empty;
    try party_melee_dodges_list.appendSlice(arena, p2b1.counter.party_melee.dodges);

    var lists: AppendLists = .{
        .enemies = &enemies_list,
        .parry_defenders = &parry_def_list,
        .melee_enemies = &melee_enemies_list,
        .ranged_dodges = &ranged_dodges_list,
        .party_melee_dodges = &party_melee_dodges_list,
    };

    const selectors = try resistanceSelectors(main_body);
    const enemy_magic = try buildEnemyMagic(arena, main_body, files, battle_bin, &lib, selectors);
    const commander = try buildCommander(arena, main_body, files, &lib);
    try buildRabbit(arena, main_body, files, &lib, &lists);
    try buildNinjaMaster(arena, main_body, files, &lib, &lists);
    try buildDagon(arena, main_body, files, &lib, &lists);
    const group_orders = try buildWhipWolf(arena, main_body, files, &lib, &lists);
    const enemy_wave = try buildHollyFairy(arena, main_body, files, &lib, &lists);
    const enemy_area_magic = try buildAreaMagic(arena, main_body, files, battle_bin, &lib, selectors, &lists);
    const enemy_regional = try buildRegional(arena, main_body, roster, files, &lib, &lists);

    const progs = try lib.sortedPrograms();
    const res = try lib.sortedResources();
    const prog_schema = try ir.programSchema(arena, progs, 13);

    var counter = p2b1.counter;
    counter.enemies = try enemies_list.toOwnedSlice(arena);
    counter.parries.defenders = try parry_def_list.toOwnedSlice(arena);
    counter.melee.enemies = try melee_enemies_list.toOwnedSlice(arena);
    counter.ranged.dodges = try ranged_dodges_list.toOwnedSlice(arena);
    counter.party_melee.dodges = try party_melee_dodges_list.toOwnedSlice(arena);

    return .{
        .schema = "suikoden-unite-actors/40",
        .programs = .{ .schema = prog_schema, .programs = progs },
        .animations = .{ .schema = "suikoden-actor-animations/1", .resources = res },
        .unites = unites_slice,
        .physical = p2b1.physical,
        .counter = counter,
        .enemy_magic = enemy_magic,
        .commander = commander,
        .group_orders = group_orders,
        .enemy_wave = enemy_wave,
        .enemy_area_magic = enemy_area_magic,
        .enemy_regional = enemy_regional,
    };
}

pub fn compileFullUnitesToDir(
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
    const packet = try compileFullUnites(arena, main.body, char_out.templates.templates, &files, battle_bin);

    const zon_bytes = try zon.stringifyAlloc(gpa, packet);
    defer gpa.free(zon_bytes);

    var out_dir = try std.Io.Dir.cwd().createDirPathOpen(io, out_dir_path, .{});
    defer out_dir.close(io);
    try out_dir.writeFile(io, .{ .sub_path = "unites.zon", .data = zon_bytes });
}

test "CommanderBinding and EnemyAreaMagicBinding preserve explicit nulls in ZON" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();

    const cmd = CommanderBinding{
        .id = "whip_wolf",
        .order_program = "melee/whip_wolf/order",
        .solo_program = null,
        .recipient_program = null,
        .selection_delay = 60,
    };
    const cs = try zon.stringifyAlloc(alloc, cmd);
    try std.testing.expect(std.mem.indexOf(u8, cs, ".solo_program = null") != null);
    try std.testing.expect(std.mem.indexOf(u8, cs, ".recipient_program = null") != null);

    const am = EnemyAreaMagicBinding{
        .id = "sorcerer",
        .owner_program = "melee/sorcerer/special",
        .recipient_program = "melee/sorcerer/recipient",
        .wave_recipient_program = null,
        .group = false,
        .front_reject_below = 51,
        .special_reject_below = 51,
        .selection_delay = 0,
        .first_callback_update = 32,
        .warmup_updates = 0,
        .ready_mailboxes = &.{99},
        .worker = .{
            .origin_offset = .{ 15, -15, -15 },
            .target_z_offset = 15,
            .art_prepare_updates = 10,
            .damage_update = 293,
            .cleanup_update = 294,
            .sounds = &.{},
        },
        .element = 6,
        .target_rune_elements = @splat(0),
        .fallback_element = 1,
        .fallback_by_slot = false,
    };
    const as = try zon.stringifyAlloc(alloc, am);
    try std.testing.expect(std.mem.indexOf(u8, as, ".wave_recipient_program = null") != null);
    try std.testing.expect(std.mem.indexOf(u8, as, ".waves = null") != null);
    try std.testing.expect(std.mem.indexOf(u8, as, ".rocks = null") != null);
}

test "scriptDurationUntilOp35 tracks wait durations up to callback install" {
    const res = ir.AnimResource{
        .id = "sorcerer",
        .pose_count = 1,
        .clips = &.{
            .{ .id = 13, .advances = true, .loop = false, .semitransparent = false, .frames = &.{.{ .pose = 0, .updates = 15, .attachment = .{ 0, 0 } }} },
            .{ .id = 14, .advances = true, .loop = false, .semitransparent = false, .frames = &.{.{ .pose = 0, .updates = 16, .attachment = .{ 0, 0 } }} },
        },
    };
    const ops = [_]ir.RawOp{
        .{ .op = 15, .args = &.{ 0, 1 } },
        .{ .op = 4, .args = &.{13} },
        .{ .op = 5, .args = &.{} },
        .{ .op = 4, .args = &.{14} },
        .{ .op = 5, .args = &.{} },
        .{ .op = 30, .args = &.{0} },
        .{ .op = 35, .args = &.{ 1, 6 } },
    };
    try std.testing.expectEqual(@as(u32, 32), try scriptDurationUntilOp35(res, &ops));
}
