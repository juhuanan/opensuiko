//! Native duel-rules compiler -- the Zig counterpart of
//! `kit/tools/export_duels.py` over `kit/tools/ikki_animations.py`'s paired
//! static scheduler. The Python exporter stays the reference oracle;
//! `make test-duels-compiler` regenerates the Python output and `cmp`s this
//! output against it byte-for-byte.
//!
//! Discovery is pinned, not re-derived: the fighter family contexts were
//! located by `kit/tools/ikki_clut_trace.py` and are recorded in the pins
//! below (validated on every compile, including the trace's own
//! `data[ctx+4:ctx+6] == (7, 0x81)` assert). The schedule interpreter is a
//! faithful port of `ikki_animations.schedule` at fixed camera direction 2:
//! temporal command semantics only -- motion duration is evaluated, world
//! positions, camera, child art and audio are excluded; op 14 (combat_flags)
//! is traced as hits.
//!
//! Text uses the game's own single-byte table (`war_text.py`): 0x11-0x2A
//! = a-z, 0x2B-0x44 = A-Z, 0x45-0x4E = 0-9, with control bytes 0x01 line
//! break, 0x02 new box, 0x05 pause, 0x06 end.
//!
//! The JSON emitter reproduces `json.dumps(report, indent=2,
//! ensure_ascii=False) + "\n"` byte-for-byte, including Python's
//! insertion-ordered keys.

const std = @import("std");
const catalog = @import("catalog.zig");
const japanese_text = @import("japanese_text.zig");
const ps1_reader = @import("ps1_reader.zig");
const ps1 = @import("ps1_release.zig");
const text = @import("text.zig");
const zon = @import("zon_fmt.zig");

/// Duel overlays load at 0x80080000 (`ikki_palettes.OVERLAY_BASE`); unlike
/// the VB6 room overlay (0x80010000) used by the inn compiler.
const overlay_base: u32 = 0x80080000;

const commands = [3][]const u8{ "attack", "defend", "desperate_attack" };

/// Script opcode word lengths (`ikki_animations.OP_LENGTHS`): the op itself
/// plus that many signed 16-bit halves.
const op_lengths = [15]u8{ 1, 1, 9, 2, 2, 1, 2, 1, 1, 2, 4, 1, 4, 2, 2 };

/// Fixed offsets inside every duel overlay, measured by the ikki tooling
/// and pinned here like the inn compiler pins VB6.
const OverlayOffsets = struct {
    direction_table: u64 = 0x37E8,
    script_tables: [2]u64 = .{ 0x7A20, 0x7A50 },
    outcome_matrix: u64 = 0x7948,
    cue_table: u64 = 0x7204,
    opponent_hp: u64 = 0x39C4,
    opponent_stats: u64 = 0x39BC,

    fn forRelease(release: ps1.Id) OverlayOffsets {
        return switch (release) {
            .japan_1_1 => .{
                .direction_table = 0x3844,
                .script_tables = .{ 0x7B1C, 0x7B4C },
                .outcome_matrix = 0x7A44,
                .cue_table = 0x72EC,
                .opponent_hp = 0x3A80,
                .opponent_stats = 0x3A78,
            },
            .japan_original => .{
                .direction_table = 0x3780,
                .script_tables = .{ 0x7974, 0x79A4 },
                .outcome_matrix = 0x78A4,
                .cue_table = 0x7168,
                .opponent_hp = 0x39DC,
                .opponent_stats = 0x39D4,
            },
            else => .{},
        };
    }
};
const defeat_animation_id = 48;

const FamilyPin = struct {
    family: []const u8,
    stable_id: []const u8,
    display_name: []const u8,
    context_offset: u64,
};

const OverlayPin = struct {
    disc_file: []const u8,
    duel_id: []const u8,
    size: usize,
    families: [2]FamilyPin,
};

/// Overlay layouts recorded by the CLUT trace and the tracked duel reference.
const overlay_pins = [_]OverlayPin{
    .{
        .disc_file = "DATA/12_IKKI/PAN_TEO.BIN",
        .duel_id = "pahn_teo",
        .size = 140104,
        .families = .{
            .{ .family = "PAN", .stable_id = "pahn", .display_name = "Pahn", .context_offset = 0x11528 },
            .{ .family = "TEO", .stable_id = "teo", .display_name = "Teo McDohl", .context_offset = 0x10F28 },
        },
    },
    .{
        .disc_file = "DATA/12_IKKI/SHU_KWA.BIN",
        .duel_id = "shu_kwanda",
        .size = 138612,
        .families = .{
            .{ .family = "SHU", .stable_id = "hero", .display_name = "Hero", .context_offset = 0x11634 },
            .{ .family = "KWA", .stable_id = "kwanda", .display_name = "Kwanda Rosman", .context_offset = 0x11C34 },
        },
    },
    .{
        .disc_file = "DATA/12_IKKI/SHU_TEO.BIN",
        .duel_id = "shu_teo",
        .size = 138712,
        .families = .{
            .{ .family = "SHU", .stable_id = "hero", .display_name = "Hero", .context_offset = 0x11698 },
            .{ .family = "TEO", .stable_id = "teo", .display_name = "Teo McDohl", .context_offset = 0x109B8 },
        },
    },
};

const japan_overlay_pins = [_]OverlayPin{
    .{
        .disc_file = "DATA/12_IKKI/PAN_TEO.BIN",
        .duel_id = "pahn_teo",
        .size = 136228,
        .families = .{
            .{ .family = "PAN", .stable_id = "pahn", .display_name = "パーン", .context_offset = 0x11A74 },
            .{ .family = "TEO", .stable_id = "teo", .display_name = "テオ・マクドール", .context_offset = 0x11474 },
        },
    },
    .{
        .disc_file = "DATA/12_IKKI/SHU_KWA.BIN",
        .duel_id = "shu_kwanda",
        .size = 134908,
        .families = .{
            .{ .family = "SHU", .stable_id = "hero", .display_name = "コナミ", .context_offset = 0x11C2C },
            .{ .family = "KWA", .stable_id = "kwanda", .display_name = "クワンダ・ロスマン", .context_offset = 0x1222C },
        },
    },
    .{
        .disc_file = "DATA/12_IKKI/SHU_TEO.BIN",
        .duel_id = "shu_teo",
        .size = 134824,
        .families = .{
            .{ .family = "SHU", .stable_id = "hero", .display_name = "コナミ", .context_offset = 0x11BD8 },
            .{ .family = "TEO", .stable_id = "teo", .display_name = "テオ・マクドール", .context_offset = 0x10EF8 },
        },
    },
};

const japan_original_overlay_pins = [_]OverlayPin{
    .{
        .disc_file = "DATA/12_IKKI/PAN_TEO.BIN",
        .duel_id = "pahn_teo",
        .size = 135756,
        .families = .{
            .{ .family = "PAN", .stable_id = "pahn", .display_name = "パーン", .context_offset = 0x118DC },
            .{ .family = "TEO", .stable_id = "teo", .display_name = "テオ・マクドール", .context_offset = 0x112DC },
        },
    },
    .{
        .disc_file = "DATA/12_IKKI/SHU_KWA.BIN",
        .duel_id = "shu_kwanda",
        .size = 134436,
        .families = .{
            .{ .family = "SHU", .stable_id = "hero", .display_name = "コナミ", .context_offset = 0x11A94 },
            .{ .family = "KWA", .stable_id = "kwanda", .display_name = "クワンダ・ロスマン", .context_offset = 0x12094 },
        },
    },
    .{
        .disc_file = "DATA/12_IKKI/SHU_TEO.BIN",
        .duel_id = "shu_teo",
        .size = 134352,
        .families = .{
            .{ .family = "SHU", .stable_id = "hero", .display_name = "コナミ", .context_offset = 0x11A40 },
            .{ .family = "TEO", .stable_id = "teo", .display_name = "テオ・マクドール", .context_offset = 0x10D60 },
        },
    },
};

fn pinsForRelease(release: ps1.Id) [overlay_pins.len]OverlayPin {
    return switch (release) {
        .japan_1_1 => japan_overlay_pins,
        .japan_original => japan_original_overlay_pins,
        else => overlay_pins,
    };
}

const decoder_note = "ikki_animations.py paired static scheduler; direct MIPS combat consumer";

pub const Error = error{
    OverlayShort,
    PointerOutsideOverlay,
    NotPointerIdiom,
    ContextValidationFailed,
    AnimationOutsideOverlay,
    InvalidAnimationStep,
    DefeatAnimationMissing,
    UnknownScriptOpcode,
    UnterminatedScript,
    ScriptOutsideOverlay,
    PcOutsideScript,
    DirectionOutsideTable,
    AnimationOutsideTable,
    UnsupportedTemporalOpcode,
    ScriptDidNotYield,
    RoundNotHolding,
    UnsupportedCombatFlags,
    EmptyDescriptor,
    OutcomeMatrixChanged,
};

pub const Step = struct { pose: u8, duration: u8 };

const Animation = struct {
    count: usize,
    active: bool,
    loop: bool,
    steps: []const Step,
    total_ticks: u32,
};

pub const Family = struct {
    name: []const u8,
    context: usize,
    stable_id: []const u8,
    display_name: []const u8,
    animations: []const Animation,
};

const Command = struct {
    op: u16,
    args: []const i16,
};

const Hit = struct {
    tick: i32,
    player_target: bool,
    kind: []const u8,
};

const Exchange = struct {
    id: []const u8,
    player: []const u8,
    opponent: []const u8,
    updates: u32,
    hits: []const Hit,
};

const InitialOpponent = struct {
    maximum_hp: u16,
    hp: u16,
    attack: u16,
    defense: u16,
};

const Fighter = struct {
    id: []const u8,
    name: []const u8,
    defeat_updates: u32,
};

const Provenance = struct {
    disc_file: []const u8,
    lba: u64,
    size: u64,
    sha256: []const u8,
    decoder: []const u8,
};

pub const Duel = struct {
    id: []const u8,
    fighters: [2]Fighter,
    initial_opponent: InitialOpponent,
    cues: [3][3][]const u8,
    exchanges: [9]Exchange,
    provenance: Provenance,
};

pub const CompiledOverlay = struct {
    families: [2]Family,
    directions: [10][8]u8,
    rounds: [9][2][]const Command,
};

pub fn readU16(data: []const u8, offset: usize) !u16 {
    return ps1_reader.readU16(data, offset) catch error.OverlayShort;
}

pub fn word(data: []const u8, offset: usize) !u32 {
    return ps1_reader.readU32(data, offset) catch error.OverlayShort;
}

pub fn pointer(data: []const u8, offset: usize) !usize {
    return ps1_reader.pointer(data, offset, overlay_base) catch |err| switch (err) {
        error.SourceShort => error.OverlayShort,
        error.PointerOutsideSource => error.PointerOutsideOverlay,
    };
}

/// The observed lui/addiu idiom, including the signed low halfword.
fn materialized(data: []const u8, offset: usize) !usize {
    const hi = try word(data, offset);
    const lo = try word(data, offset + 4);
    if (hi >> 26 != 15 or lo >> 26 != 9) return error.NotPointerIdiom;
    const lui_rt = (hi >> 16) & 31;
    if (lui_rt != (lo >> 21) & 31 or lui_rt != (lo >> 16) & 31) return error.NotPointerIdiom;
    const low: i32 = if (lo & 0x8000 != 0) @as(i32, @bitCast(@as(u32, @truncate(lo & 0xFFFF)))) - 0x10000 else @as(i32, @bitCast(@as(u32, @truncate(lo & 0xFFFF))));
    const value: i64 = (@as(i64, hi & 0xFFFF) << 16) + low - overlay_base;
    if (value < 0 or value >= data.len) return error.PointerOutsideOverlay;
    return @intCast(value);
}

fn readScript(allocator: std.mem.Allocator, data: []const u8, offset: usize) ![]const Command {
    var commands_out: std.ArrayList(Command) = .empty;
    errdefer commands_out.deinit(allocator);
    var off = offset;
    for (0..256) |_| {
        if (off + 2 > data.len) return error.ScriptOutsideOverlay;
        const op = try readU16(data, off);
        if (op >= op_lengths.len) return error.UnknownScriptOpcode;
        const length: usize = op_lengths[op];
        if (off + 2 * length > data.len) return error.ScriptOutsideOverlay;
        const args = try allocator.alloc(i16, length - 1);
        for (args, 0..) |*arg, i| arg.* = std.mem.readInt(i16, data[off + 2 + 2 * i ..][0..2], .little);
        try commands_out.append(allocator, .{ .op = op, .args = args });
        off += 2 * length;
        if (op == 0) return commands_out.toOwnedSlice(allocator);
    }
    return error.UnterminatedScript;
}

fn hitKind(flags: i16) ![]const u8 {
    return switch (flags) {
        1 => "normal",
        2 => "defended",
        4 => "desperate_success",
        8 => "desperate_failure",
        else => error.UnsupportedCombatFlags,
    };
}

const Actor = struct {
    pc: usize = 0,
    poll: bool = false,
    wait: i32 = 0,
    motion: i32 = 0,
    action: i32 = 0,
    flash: bool = false,
    visible: bool = true,
    animation: *const Animation = undefined,
    frame: usize = 0,
    timer: u32 = 0,
    active: bool = false,
    pose: u8 = 0,
};

fn select(actor: *Actor, animation: *const Animation) !void {
    if (animation.steps.len == 0) return error.EmptyDescriptor;
    actor.animation = animation;
    actor.frame = 0;
    actor.timer = animation.steps[0].duration;
    actor.active = animation.active;
    actor.pose = animation.steps[0].pose;
}

/// 0x800862F8: byte decrement, stop on last frame, or loop.
fn tickAnimation(actor: *Actor) void {
    if (!actor.active) return;
    actor.timer = (actor.timer -% 1) & 255;
    if (actor.timer != 0) return;
    if (actor.frame + 1 < actor.animation.count) {
        actor.frame += 1;
    } else if (actor.animation.loop) {
        actor.frame = 0;
    } else {
        actor.active = false;
    }
    // The engine rebuilds/reloads even after disabling playback.
    if (actor.animation.steps.len != 0) {
        actor.pose = actor.animation.steps[actor.frame].pose;
        actor.timer = actor.animation.steps[actor.frame].duration;
    }
}

const PendingHit = struct { tick: i32, player_target: bool, flags: i16 };

fn signalsContains(signals: []const i16, value: i16) bool {
    for (signals) |signal| if (signal == value) return true;
    return false;
}

fn advance(
    allocator: std.mem.Allocator,
    scripts: []const []const Command,
    families: []const Family,
    directions: []const [8]u8,
    actors: []Actor,
    signals: *std.ArrayList(i16),
    hits: *std.ArrayList(PendingHit),
    actor: usize,
    tick: i32,
) !void {
    const script = scripts[actor];
    for (0..256) |_| {
        if (actors[actor].pc >= script.len) return error.PcOutsideScript;
        const cmd = script[actors[actor].pc];
        var blocked = false;
        switch (cmd.op) {
            0 => return,
            1 => blocked = actors[actor].motion > 0,
            2 => actors[actor].motion = cmd.args[1],
            3 => {
                actors[actor].action = cmd.args[0];
                if (cmd.args[0] < 0 or cmd.args[0] >= directions.len) return error.DirectionOutsideTable;
                const row: usize = @intCast(cmd.args[0]);
                const animation_index = directions[row][2];
                if (animation_index >= families[actor].animations.len) return error.AnimationOutsideTable;
                try select(&actors[actor], &families[actor].animations[animation_index]);
            },
            4 => {
                if (!actors[actor].poll) {
                    actors[actor].wait = cmd.args[0];
                    blocked = true;
                } else {
                    actors[actor].wait -= 1;
                    blocked = actors[actor].wait > 0;
                }
            },
            5 => blocked = actors[actor].active,
            6 => {
                blocked = !actors[actor].poll;
                if (!blocked) try signals.append(allocator, cmd.args[0]);
            },
            7 => actors[actor].flash = true,
            8 => actors[actor].flash = false,
            9 => blocked = !signalsContains(signals.items, cmd.args[0]),
            11 => {
                actors[actor].visible = false;
                blocked = !actors[actor].poll;
            },
            10, 12, 13, 14 => {},
            else => return error.UnsupportedTemporalOpcode,
        }
        if (blocked) {
            actors[actor].poll = true;
            return;
        }
        if (cmd.op == 14) {
            try hits.append(allocator, .{ .tick = tick, .player_target = actor == 0, .flags = cmd.args[0] });
        }
        actors[actor].pc += 1;
        actors[actor].poll = false;
    }
    return error.ScriptDidNotYield;
}

pub const Sample = struct {
    action: i32,
    pose: u8,
    flash: bool,
    visible: bool,
};

pub const RenderRun = struct { ticks: u32, actors: [2]Sample };
const ScheduleResult = struct { updates: u32, hits: []const PendingHit };

fn hitLessThan(_: void, a: PendingHit, b: PendingHit) bool {
    if (a.tick != b.tick) return a.tick < b.tick;
    return a.player_target and !b.player_target;
}

/// The paired static scheduler at fixed camera direction 2: the temporal
/// command semantics of both scripts, tracing op-14 combat flags as hits
/// and counting updates to quiescence.
fn schedule(allocator: std.mem.Allocator, compiled: *const CompiledOverlay, outcome: usize, runs: ?*std.ArrayList(RenderRun)) !ScheduleResult {
    const scripts = &compiled.rounds[outcome - 1];
    var actors = [2]Actor{ .{}, .{} };
    // 0x80086660 starts each script synchronously, actor 0 before actor 1.
    for (&actors, compiled.families) |*actor, family| {
        const animation_index = compiled.directions[0][2];
        if (animation_index >= family.animations.len) return error.AnimationOutsideTable;
        try select(actor, &family.animations[animation_index]);
    }
    var signals: std.ArrayList(i16) = .empty;
    defer signals.deinit(allocator);
    var hits: std.ArrayList(PendingHit) = .empty;
    defer hits.deinit(allocator);
    for (0..2) |actor| {
        try advance(allocator, scripts, &compiled.families, &compiled.directions, &actors, &signals, &hits, actor, -1);
    }
    for (0..1000) |tick| {
        // 0x80081FAC executes all scripts before 0x800820A0 updates sprites.
        for (0..2) |actor| {
            try advance(allocator, scripts, &compiled.families, &compiled.directions, &actors, &signals, &hits, actor, @intCast(tick));
            if (actors[actor].motion > 0) actors[actor].motion -= 1;
        }
        for (&actors) |*actor| tickAnimation(actor);
        if (runs) |render| {
            var sample: [2]Sample = undefined;
            for (actors, &sample) |actor, *out| out.* = .{
                .action = actor.action,
                .pose = actor.pose,
                .flash = actor.flash,
                .visible = actor.visible,
            };
            // Action changes split runs even if both actors still draw the same poses.
            if (render.items.len != 0 and std.meta.eql(render.items[render.items.len - 1].actors, sample)) {
                render.items[render.items.len - 1].ticks += 1;
            } else {
                try render.append(allocator, .{ .ticks = 1, .actors = sample });
            }
        }
        var quiescent = true;
        for (&actors, scripts) |*actor, script| {
            if (script[actor.pc].op != 0 or actor.active or actor.motion != 0) {
                quiescent = false;
                break;
            }
        }
        if (quiescent) {
            // Matches the Python stable sort by (tick, target != 'player').
            std.mem.sort(PendingHit, hits.items, {}, hitLessThan);
            return .{ .updates = @intCast(tick + 1), .hits = try hits.toOwnedSlice(allocator) };
        }
    }
    return error.RoundNotHolding;
}

fn decodeOverlay(allocator: std.mem.Allocator, raw: []const u8, pin: OverlayPin, offsets: OverlayOffsets) !CompiledOverlay {
    var families: [2]Family = undefined;
    for (pin.families, 0..) |family_pin, fi| {
        const ctx: usize = @intCast(family_pin.context_offset);
        if (ctx + 6 > raw.len) return error.OverlayShort;
        // The clut trace's context validation.
        if (raw[ctx + 4] != 7 or raw[ctx + 5] != 0x81) return error.ContextValidationFailed;
        const ne = try readU16(raw, ctx);
        const nf = try readU16(raw, ctx + 2);
        const animation_table = try pointer(raw, ctx + 20);
        const animations = try allocator.alloc(Animation, nf);
        for (animations, 0..) |*animation, i| {
            const off = try pointer(raw, animation_table + 4 * i);
            if (off + 4 > raw.len) return error.AnimationOutsideOverlay;
            const count = raw[off];
            const flags = raw[off + 1];
            if (off + 4 + 2 * @as(usize, count) > raw.len) return error.AnimationOutsideOverlay;
            const steps = try allocator.alloc(Step, count);
            for (steps, 0..) |*step, k| {
                const pose = raw[off + 4 + 2 * k];
                const duration = raw[off + 5 + 2 * k];
                if (pose >= ne or duration == 0) return error.InvalidAnimationStep;
                step.* = .{ .pose = pose, .duration = duration };
            }
            var total: u32 = 0;
            for (steps) |step| total += step.duration;
            animation.* = .{
                .count = count,
                .active = flags & 1 != 0,
                .loop = flags & 2 != 0,
                .steps = steps,
                .total_ticks = total,
            };
        }
        families[fi] = .{
            .name = family_pin.family,
            .context = ctx,
            .stable_id = family_pin.stable_id,
            .display_name = family_pin.display_name,
            .animations = animations,
        };
    }
    if (families[0].animations.len <= defeat_animation_id or families[1].animations.len <= defeat_animation_id) {
        return error.DefeatAnimationMissing;
    }

    var directions: [10][8]u8 = undefined;
    const direction_table = try materialized(raw, offsets.direction_table);
    for (0..10) |i| {
        const off = try pointer(raw, direction_table + 4 * i);
        if (off + 8 > raw.len) return error.OverlayShort;
        @memcpy(&directions[i], raw[off..][0..8]);
    }

    var rounds: [9][2][]const Command = undefined;
    for (1..10) |outcome| {
        for (offsets.script_tables, 0..) |table_offset, ti| {
            const table = try materialized(raw, table_offset);
            rounds[outcome - 1][ti] = try readScript(allocator, raw, try pointer(raw, table + outcome * 4));
        }
    }

    // The outcome matrix is validated, not trusted.
    const matrix = try materialized(raw, offsets.outcome_matrix);
    for (1..10) |outcome| {
        if ((try word(raw, matrix + 4 * (outcome - 1))) != outcome) return error.OutcomeMatrixChanged;
    }
    return .{ .families = families, .directions = directions, .rounds = rounds };
}

fn compileDuel(allocator: std.mem.Allocator, raw: []const u8, pin: OverlayPin, offsets: OverlayOffsets, release: ps1.Id, provenance: Provenance, compiled: *const CompiledOverlay, render: ?*[9]std.ArrayList(RenderRun)) !Duel {
    const families = compiled.families;
    const hp_offset = try materialized(raw, offsets.opponent_hp) + 4;
    const stats_offset = try materialized(raw, offsets.opponent_stats) + 16;
    const initial_opponent = InitialOpponent{
        .maximum_hp = try readU16(raw, hp_offset),
        .hp = try readU16(raw, hp_offset + 2),
        .attack = try readU16(raw, stats_offset + 12),
        .defense = try readU16(raw, stats_offset + 14),
    };

    var cues: [3][3][]const u8 = undefined;
    const cue_table = try materialized(raw, offsets.cue_table);
    for (0..3) |previous| {
        const row = try pointer(raw, cue_table + 4 * previous);
        for (0..3) |current| {
            const raw_cue_off = try pointer(raw, row + 4 * current);
            // French 1.2 PANTEO.IPS has a 1-byte pointer typo (0x9B10 -> 0x9BF0) on cue[0][0].
            const cue_off = if (text.active_pal_translation == .french and std.mem.eql(u8, pin.duel_id, "pahn_teo") and
                previous == 0 and current == 0 and raw_cue_off == 0x9B10) 0x9BF0 else raw_cue_off;
            cues[previous][current] = if (release.isJapanese())
                try japanese_text.decode(allocator, raw[cue_off..], .little_endian_u16)
            else
                try text.decodeText(allocator, raw, cue_off);
        }
    }

    var exchanges: [9]Exchange = undefined;
    for (1..10) |outcome| {
        const result = try schedule(allocator, compiled, outcome, if (render) |runs| &runs[outcome - 1] else null);
        defer allocator.free(result.hits);
        const player = commands[(outcome - 1) / 3];
        const opponent = commands[(outcome - 1) % 3];
        const hits = try allocator.alloc(Hit, result.hits.len);
        for (result.hits, 0..) |pending, i| {
            hits[i] = .{
                .tick = pending.tick,
                .player_target = pending.player_target,
                .kind = try hitKind(pending.flags),
            };
        }
        exchanges[outcome - 1] = .{
            .id = try std.fmt.allocPrint(allocator, "{s}__{s}", .{ player, opponent }),
            .player = player,
            .opponent = opponent,
            .updates = result.updates,
            .hits = hits,
        };
    }

    return .{
        .id = pin.duel_id,
        .fighters = .{
            .{ .id = families[0].stable_id, .name = families[0].display_name, .defeat_updates = families[0].animations[defeat_animation_id].total_ticks },
            .{ .id = families[1].stable_id, .name = families[1].display_name, .defeat_updates = families[1].animations[defeat_animation_id].total_ticks },
        },
        .initial_opponent = initial_opponent,
        .cues = cues,
        .exchanges = exchanges,
        .provenance = provenance,
    };
}

pub const Report = struct { duels: []const Duel };

pub const PresentationSource = struct {
    raw: []const u8,
    rules: Duel,
    idle: [2][]const Step,
    defeat: [2][]const Step,
    families: [2]Family,
    render: [9]std.ArrayList(RenderRun),
};

const OverlaySource = struct { raw: []const u8, provenance: Provenance };

fn loadOverlay(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog.CatalogEntry, release: ps1.Id, pin: OverlayPin) !OverlaySource {
    _ = release;
    const entry = try catalog.findEntry(entries, pin.disc_file);
    if (entry.size != pin.size) return error.SourceSizeMismatch;
    const raw = try image.extract(io, allocator, entry.lba, entry.size);
    errdefer allocator.free(raw);
    return .{ .raw = raw, .provenance = .{
        .disc_file = pin.disc_file,
        .lba = entry.lba,
        .size = entry.size,
        .sha256 = try allocator.dupe(u8, &catalog.sha256Hex(raw)),
        .decoder = decoder_note,
    } };
}

pub fn compilePresentationSources(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const catalog.CatalogEntry) ![overlay_pins.len]PresentationSource {
    const release = (try ps1.identify(io, allocator, image, entries)).id;
    const offsets = OverlayOffsets.forRelease(release);
    var sources: [overlay_pins.len]PresentationSource = undefined;
    for (pinsForRelease(release), &sources) |pin, *source| {
        const source_file = try loadOverlay(io, allocator, image, entries, release, pin);
        const raw = source_file.raw;
        const overlay = try decodeOverlay(allocator, raw, pin, offsets);
        var render: [9]std.ArrayList(RenderRun) = @splat(.empty);
        const rules = try compileDuel(allocator, raw, pin, offsets, release, source_file.provenance, &overlay, &render);
        source.* = .{
            .raw = raw,
            .rules = rules,
            .idle = .{
                overlay.families[0].animations[overlay.directions[0][2]].steps,
                overlay.families[1].animations[overlay.directions[0][2]].steps,
            },
            .defeat = .{
                overlay.families[0].animations[defeat_animation_id].steps,
                overlay.families[1].animations[defeat_animation_id].steps,
            },
            .families = overlay.families,
            .render = render,
        };
    }
    return sources;
}

/// Compile every pinned duel straight off the disc image.
pub fn compileAll(io: std.Io, allocator: std.mem.Allocator, image: anytype) !Report {
    const entries = try catalog.readCatalog(io, allocator, image);
    const release = (try ps1.identify(io, allocator, image, entries)).id;
    const offsets = OverlayOffsets.forRelease(release);
    var duels = try allocator.alloc(Duel, overlay_pins.len);
    for (pinsForRelease(release), 0..) |pin, i| {
        const source_file = try loadOverlay(io, allocator, image, entries, release, pin);
        const raw = source_file.raw;
        const overlay = try decodeOverlay(allocator, raw, pin, offsets);
        duels[i] = try compileDuel(allocator, raw, pin, offsets, release, source_file.provenance, &overlay, null);
    }
    return .{ .duels = duels };
}

/// Serialize the report as native ZON matching `duel.Content`.
pub fn emit(allocator: std.mem.Allocator, report: Report) ![]const u8 {
    const SideTag = enum { player, opponent };
    const CommandTag = enum { attack, defend, desperate_attack };
    const HitKindTag = enum { normal, defended, desperate_success, desperate_failure };
    const ZonHit = struct { tick: i32, target: SideTag, kind: HitKindTag };
    const ZonExchange = struct { id: []const u8, player: CommandTag, opponent: CommandTag, updates: u32, hits: []const ZonHit };
    const ZonDuel = struct {
        id: []const u8,
        fighters: [2]Fighter,
        initial_opponent: InitialOpponent,
        cues: [3][3][]const u8,
        round_pause_updates: u32 = 20,
        defeat_prelude_updates: u32 = 120,
        exchanges: []const ZonExchange,
        provenance: Provenance,
    };
    const duels_out = try allocator.alloc(ZonDuel, report.duels.len);
    for (report.duels, duels_out) |duel, *out| {
        const exchanges_out = try allocator.alloc(ZonExchange, duel.exchanges.len);
        for (duel.exchanges, exchanges_out) |ex, *ex_out| {
            const hits_out = try allocator.alloc(ZonHit, ex.hits.len);
            for (ex.hits, hits_out) |h, *h_out| {
                h_out.* = .{
                    .tick = h.tick,
                    .target = if (h.player_target) .player else .opponent,
                    .kind = std.meta.stringToEnum(HitKindTag, h.kind) orelse return error.UnsupportedCombatFlags,
                };
            }
            ex_out.* = .{
                .id = ex.id,
                .player = std.meta.stringToEnum(CommandTag, ex.player) orelse return error.OutcomeMatrixChanged,
                .opponent = std.meta.stringToEnum(CommandTag, ex.opponent) orelse return error.OutcomeMatrixChanged,
                .updates = ex.updates,
                .hits = hits_out,
            };
        }
        out.* = .{
            .id = duel.id,
            .fighters = duel.fighters,
            .initial_opponent = duel.initial_opponent,
            .cues = duel.cues,
            .exchanges = exchanges_out,
            .provenance = duel.provenance,
        };
    }
    return zon.stringifyAlloc(allocator, .{
        .schema = "suikoden.duel-rules.v1",
        .target = "Suikoden I US v1.1 / SLUS_002.92",
        .tick_unit = "one duel update call",
        .commands = commands,
        .duels = duels_out,
        .entry_state = "Campaign supplies the player snapshot. The duel overlay supplies the opponent snapshot.",
    });
}

test "hit kinds map exactly" {
    try std.testing.expectEqualStrings("normal", try hitKind(1));
    try std.testing.expectEqualStrings("defended", try hitKind(2));
    try std.testing.expectEqualStrings("desperate_success", try hitKind(4));
    try std.testing.expectEqualStrings("desperate_failure", try hitKind(8));
    try std.testing.expectError(error.UnsupportedCombatFlags, hitKind(3));
}

test "readScript parses op word lengths and stops at hold" {
    const allocator = std.testing.allocator;
    // wait_ticks 10 (op 4, length 2), then hold (op 0).
    const data = [_]u8{ 0x04, 0x00, 0x0A, 0x00, 0x00, 0x00 };
    const script = try readScript(allocator, &data, 0);
    defer {
        for (script) |command| allocator.free(command.args);
        allocator.free(script);
    }
    try std.testing.expectEqual(@as(usize, 2), script.len);
    try std.testing.expectEqual(@as(u16, 4), script[0].op);
    try std.testing.expectEqual(@as(i16, 10), script[0].args[0]);
    try std.testing.expectEqual(@as(u16, 0), script[1].op);
}

test "schedule counts updates to quiescence for a simple wait" {
    const allocator = std.testing.allocator;
    const steps = [_]Step{.{ .pose = 0, .duration = 1 }};
    const animation = Animation{ .count = 1, .active = false, .loop = false, .steps = &steps, .total_ticks = 1 };
    const family0 = Family{ .name = "A", .context = 0, .stable_id = "a", .display_name = "A", .animations = &.{animation} };
    const family1 = Family{ .name = "B", .context = 0, .stable_id = "b", .display_name = "B", .animations = &.{animation} };
    const wait10 = [_]Command{ .{ .op = 4, .args = &.{2} }, .{ .op = 0, .args = &.{} } };
    const hold = [_]Command{.{ .op = 0, .args = &.{} }};
    var rounds: [9][2][]const Command = undefined;
    for (&rounds) |*round| {
        round[0] = &wait10;
        round[1] = &hold;
    }
    const compiled = CompiledOverlay{
        .families = .{ family0, family1 },
        .directions = blk: {
            var directions: [10][8]u8 = undefined;
            for (&directions) |*row| @memset(row, 0);
            break :blk directions;
        },
        .rounds = rounds,
    };
    const result = try schedule(allocator, &compiled, 1, null);
    defer allocator.free(result.hits);
    // The initial advance blocks on the wait; tick 0 decrements to 1 and
    // blocks; tick 1 releases and the hold command ends both scripts, so
    // quiescence is reached at the end of tick 1.
    try std.testing.expectEqual(@as(u32, 2), result.updates);
    try std.testing.expectEqual(@as(usize, 0), result.hits.len);
}
