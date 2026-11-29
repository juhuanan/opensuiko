//! Shared native PS1 battle actor-script bytecode decoder & IR compiler.
//!
//! Ports the shared IR, auxiliary-script tracer, tail-dispatch streamer, and
//! animation resource builder from:
//!   kit/tools/export_unite_programs.py (`compile_operations`, `animation_resource`, `program_schema`)
//!   kit/tools/export_physical_runes.py (`stream`, `merge_libraries`)
//!   kit/tools/battle_unite_camera.py   (`animation_frames`, `auxiliary_scripts`)
const std = @import("std");
const actor_script = @import("actor_script.zig");
const battle_art = @import("battle_art.zig");
const zon = @import("zon_fmt.zig");

pub const main_base: u32 = 0x800C0800;
pub const shared_aux_table_va: u32 = 0x8016C208;

pub const RawOp = struct {
    op: u16,
    args: []const i16,
};

pub const Target = enum { self, owner };
pub const MotionAnchor = enum { absolute, self, owner, home };
pub const MotionKind = enum { jump, linear, snap };
pub const CameraChannel = enum { angles, translation, scale, focus };
pub const Anchor3 = enum { absolute, self, owner };
pub const ChildHome = enum { spawn, parent_owner };
pub const EffectBinding = enum { shared, self, owner };
pub const StatusKind = enum { poison, balloon, accuracy_reduced, sleep, rune_blocked };

pub const TargetBits = struct {
    target: Target,
    bits: u32,
};

pub const PaletteCycle = struct {
    variants: [3]i32,
    updates: i32,
};

pub const MotionCmd = struct {
    anchor: MotionAnchor,
    updates: i32,
    offset: [3]i32,
    velocity_q12: [3]i32,
    kind: MotionKind = .jump,
};

pub const ChildCmd = struct {
    program: []const u8,
    resource: []const u8,
    animation: i32,
    owner: Target = .self,
    home: ChildHome = .spawn,
    draw_record: bool = false,
    offset: [3]i32,
};

pub const FlagBits = struct {
    bits: u32,
    set: bool,
};

pub const HighlightCmd = struct {
    target: Target,
    bits: u32,
    set: bool,
};

pub const StatusCmd = struct {
    kind: StatusKind,
    threshold_percent: i32,
};

pub const EffectCmd = struct {
    id: []const u8,
    binding: EffectBinding,
};

pub const OffsetsCmd = struct {
    anchor: Anchor3,
    value: [2]i32,
    from_sprite: bool = false,
    immediate: bool = false,
};

pub const CameraCmd = struct {
    channel: CameraChannel,
    anchor: Anchor3 = .absolute,
    updates: i32,
    value_q12: [3]i32,
};

pub const Wait = union(enum) {
    animation_done: void,
    movement_done: void,
    signal_set: TargetBits,
    signal_clear: TargetBits,
    shared_value: i32,
    highlight_clear: TargetBits,
};

pub const Command = union(enum) {
    teardown: void,
    animation: i32,
    palette_cycle: PaletteCycle,
    translucent: bool,
    visible: bool,
    motion: MotionCmd,
    resume_motion: i32,
    child: ChildCmd,
    signal_set: TargetBits,
    signal_clear: TargetBits,
    shared_value: i32,
    record_flags: FlagBits,
    highlight: HighlightCmd,
    release_actor: bool,
    hold_coordinator_dispatch: bool,
    tail_return: bool,
    recovery: i32,
    status: StatusCmd,
    sound: i32,
    effect: EffectCmd,
    reset_draw: bool,
    color: [3]u16,
    offsets: OffsetsCmd,
    camera: CameraCmd,
};

pub const Instruction = union(enum) {
    halt: void,
    delay: i32,
    wait: Wait,
    command: Command,
};

pub const Program = struct {
    id: []const u8,
    instructions: []const Instruction,
};

pub const ProgramSet = struct {
    schema: []const u8,
    programs: []const Program,
};

pub const AnimFrame = struct {
    pose: u16,
    updates: u16,
    attachment: [2]i32,
};

pub const AnimClip = struct {
    id: u16,
    advances: bool,
    loop: bool,
    semitransparent: bool,
    frames: []const AnimFrame,
};

pub const AnimResource = struct {
    id: []const u8,
    pose_count: u16,
    clips: []const AnimClip,
};

pub const AnimationSet = struct {
    schema: []const u8,
    resources: []const AnimResource,
};

pub const LocalEffect = struct {
    mode: u8,
    slot: i16,
    id: []const u8,
};

pub const CompiledProgram = struct {
    instructions: ?[]const Instruction,
    has_unsupported: bool,
    effects: []const []const u8,
};

fn readU16(data: []const u8, off: usize) !u16 {
    if (off + 2 > data.len) return error.SourceShort;
    return std.mem.readInt(u16, data[off..][0..2], .little);
}

fn readI16(data: []const u8, off: usize) !i16 {
    if (off + 2 > data.len) return error.SourceShort;
    return std.mem.readInt(i16, data[off..][0..2], .little);
}

fn readU32(data: []const u8, off: usize) !u32 {
    if (off + 4 > data.len) return error.SourceShort;
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

/// Port of `journey_battle.script_at`: decode until terminal op 0/1/2/36.
pub fn scriptAt(allocator: std.mem.Allocator, data: []const u8, cursor_in: usize) ![]RawOp {
    if (cursor_in >= data.len) return error.ActorScriptOutsideSource;
    var ops: std.ArrayList(RawOp) = .empty;
    errdefer ops.deinit(allocator);
    var cursor = cursor_in;
    for (0..512) |_| {
        const op = try readU16(data, cursor);
        if (op == 0 or op == 1 or op == 2) {
            try ops.append(allocator, .{ .op = op, .args = &.{} });
            return ops.toOwnedSlice(allocator);
        }
        if (op == 36) {
            const args = try allocator.alloc(i16, 1);
            args[0] = try readI16(data, cursor + 2);
            try ops.append(allocator, .{ .op = op, .args = args });
            return ops.toOwnedSlice(allocator);
        }
        const length: usize = if (op == 42) blk: {
            const cnt = try readI16(data, cursor + 2);
            if (cnt < 0) return error.NegativeInlineOperandCount;
            break :blk 2 + @as(usize, @intCast(cnt));
        } else if (op < actor_script.op_len_hw.len) blk: {
            break :blk actor_script.op_len_hw[op] orelse return error.UnsupportedActorScript;
        } else return error.UnsupportedActorScript;

        const args = try allocator.alloc(i16, length - 1);
        for (args, 0..) |*dst, i| dst.* = try readI16(data, cursor + 2 + i * 2);
        try ops.append(allocator, .{ .op = op, .args = args });
        cursor += 2 * length;
    }
    return error.UnterminatedActorScript;
}

/// Port of `export_physical_runes.stream`: follow tail op 36 dispatches via `table`.
pub fn stream(
    allocator: std.mem.Allocator,
    raw: []const u8,
    offset_in: usize,
    table_off_opt: ?usize,
    base: u32,
) ![]RawOp {
    var ops: std.ArrayList(RawOp) = .empty;
    errdefer ops.deinit(allocator);
    var seen = std.AutoHashMap(usize, void).init(allocator);
    defer seen.deinit();

    var offset = offset_in;
    while (true) {
        if (seen.contains(offset)) return error.CyclicActorTailDispatch;
        try seen.put(offset, {});
        const rows = try scriptAt(allocator, raw, offset);
        const is_tail = rows.len > 0 and rows[rows.len - 1].op == 36;
        const body_rows = if (is_tail) rows[0 .. rows.len - 1] else rows;
        try ops.appendSlice(allocator, body_rows);
        if (ops.items.len > 512) return error.ActorProgramBudgetExceeded;
        if (!is_tail) break;
        const idx = rows[rows.len - 1].args[0];
        const tab = table_off_opt orelse return error.UnboundActorTailDispatch;
        if (idx < 0 or idx >= 128) return error.UnboundActorTailDispatch;
        const ptr_off = tab + 4 * @as(usize, @intCast(idx));
        if (ptr_off + 4 > raw.len) return error.UnboundActorTailDispatch;
        const target = try readU32(raw, ptr_off);
        if (target < base) return error.UnboundActorTailDispatch;
        offset = @intCast(target - base);
    }
    return ops.toOwnedSlice(allocator);
}

pub const AuxScript = struct {
    id: []const u8,
    resource: []const u8,
    script: usize,
    operations: []const RawOp,
};

pub const RootScript = struct {
    operations: []const RawOp,
};

/// Port of `battle_unite_camera.auxiliary_scripts`: BFS over op 24 children.
pub fn auxiliaryScripts(
    allocator: std.mem.Allocator,
    data: []const u8,
    main_body: []const u8,
    primary: []const RootScript,
    table_va_opt: ?u32,
    base: u32,
) ![]AuxScript {
    const Pending = struct {
        identifier: []const u8,
        resource: []const u8,
        index: usize,
    };
    const member_table: u32 = table_va_opt orelse try readU32(data, 32);

    var definitions: std.ArrayList(AuxScript) = .empty;
    var seen = std.StringHashMap(void).init(allocator);
    defer seen.deinit();
    var pending: std.ArrayList(Pending) = .empty;

    const enqueue = struct {
        fn add(alloc: std.mem.Allocator, q: *std.ArrayList(Pending), ops: []const RawOp, resource: []const u8) !void {
            for (ops) |row| {
                if (row.op != 24) continue;
                const flags = row.args[0];
                const script_i = row.args[2];
                if (script_i < 0) return error.NegativeAuxScriptIndex;
                const script_idx: usize = @intCast(script_i);
                const selected = if (flags & 1 != 0) resource else "shared";
                const ident = try std.fmt.allocPrint(alloc, "{s}:{d}", .{ selected, script_idx });
                try q.append(alloc, .{ .identifier = ident, .resource = selected, .index = script_idx });
            }
        }
    }.add;

    for (primary) |p| try enqueue(allocator, &pending, p.operations, "member");

    var head: usize = 0;
    while (head < pending.items.len) : (head += 1) {
        const item = pending.items[head];
        if (seen.contains(item.identifier)) continue;
        try seen.put(item.identifier, {});

        const is_member = std.mem.eql(u8, item.resource, "member");
        const src_data = if (is_member) data else main_body;
        const src_base = if (is_member) base else main_base;
        const src_table = if (is_member) member_table else shared_aux_table_va;
        if (src_table < src_base) return error.InvalidAuxTable;
        const ptr_off: usize = @as(usize, @intCast(src_table - src_base)) + 4 * item.index;
        const cursor_va = try readU32(src_data, ptr_off);
        if (cursor_va < src_base) return error.InvalidAuxScriptPtr;
        const cursor_off: usize = @intCast(cursor_va - src_base);
        const ops = try scriptAt(allocator, src_data, cursor_off);

        try definitions.append(allocator, .{
            .id = item.identifier,
            .resource = item.resource,
            .script = item.index,
            .operations = ops,
        });
        try enqueue(allocator, &pending, ops, item.resource);
    }
    return definitions.toOwnedSlice(allocator);
}

fn isHalt(ins: Instruction) bool {
    return ins == .halt;
}

/// Port of `export_unite_programs.compile_operations`.
pub fn compileOperations(
    allocator: std.mem.Allocator,
    operations: []const RawOp,
    member_prefix_opt: ?[]const u8,
    local_effects: []const LocalEffect,
    member_resource_opt: ?[]const u8,
) !CompiledProgram {
    const anchors4 = [4]MotionAnchor{ .absolute, .self, .owner, .home };
    const anchors3 = [3]Anchor3{ .absolute, .self, .owner };
    var instructions: std.ArrayList(Instruction) = .empty;
    var unsupported = false;
    var effect_list: std.ArrayList([]const u8) = .empty;
    var effect_set = std.StringHashMap(void).init(allocator);
    defer effect_set.deinit();

    const addEffect = struct {
        fn run(alloc: std.mem.Allocator, list: *std.ArrayList([]const u8), set: *std.StringHashMap(void), id: []const u8) !void {
            if (!set.contains(id)) {
                try set.put(id, {});
                try list.append(alloc, id);
            }
        }
    }.run;

    for (operations, 0..) |row, index| {
        if (instructions.items.len > 0 and isHalt(instructions.items[instructions.items.len - 1])) {
            unsupported = true;
            break;
        }
        const op = row.op;
        const args = row.args;
        var cmd_opt: ?Command = null;

        if (op == 0 or op == 1) {
            try instructions.append(allocator, .halt);
        } else if (op == 2) {
            try instructions.append(allocator, .{ .command = .teardown });
            try instructions.append(allocator, .halt);
        } else if (op == 3 and args[0] >= 0 and args[0] <= 32767) {
            try instructions.append(allocator, .{ .delay = args[0] });
        } else if (op == 4) {
            cmd_opt = .{ .animation = args[0] };
        } else if (op == 42 and args.len == 4 and args[0] == 3 and args[2] >= 0 and args[2] <= 4 and args[3] >= 1 and args[3] <= 1000 and blk: {
            var found_match = false;
            for (operations[index + 1 ..]) |nxt| {
                if (nxt.op == 35 or nxt.op == 42) {
                    found_match = nxt.args.len == 2 and nxt.args[0] == 0 and nxt.args[1] == 13;
                    break;
                }
            }
            break :blk found_match;
        }) {
            const base_v: i32 = args[2];
            cmd_opt = .{ .palette_cycle = .{ .variants = .{ base_v, base_v + 1, base_v + 2 }, .updates = args[3] } };
        } else if (op == 6) {
            cmd_opt = .{ .translucent = (args[0] & 255) != 0 };
        } else if (op == 8) {
            cmd_opt = .{ .visible = args[0] != 0 };
        } else if (op == 5 or op == 21) {
            try instructions.append(allocator, .{ .wait = if (op == 5) .animation_done else .movement_done });
        } else if (op == 23 and args[0] >= 0 and args[0] < 4 and args[1] >= 2 and args[1] <= 1000) {
            cmd_opt = .{ .motion = .{
                .anchor = anchors4[@intCast(args[0])],
                .updates = args[1],
                .offset = .{ args[2], args[3], args[4] },
                .velocity_q12 = .{ @as(i32, args[5]) * 2048, @as(i32, args[6]) * 2048, @as(i32, args[7]) * 2048 },
            } };
        } else if (op == 33 and args[0] >= 0 and args[0] < 4 and args[1] <= 1000) {
            cmd_opt = .{ .motion = .{
                .anchor = anchors4[@intCast(args[0])],
                .updates = @max(@as(i32, 1), args[1]),
                .offset = .{ args[2], args[3], args[4] },
                .velocity_q12 = .{ 0, 0, 0 },
                .kind = if (args[1] <= 0) .snap else .linear,
            } };
        } else if (op == 22 and args[0] >= 1 and args[0] <= 1000) {
            cmd_opt = .{ .motion = .{
                .anchor = .home,
                .updates = args[0],
                .offset = .{ 0, 0, 0 },
                .velocity_q12 = .{ 0, 0, 0 },
                .kind = .linear,
            } };
        } else if (op == 37 and member_prefix_opt != null and
            (std.mem.eql(u8, member_prefix_opt.?, "melee/wild_boar") or
                std.mem.eql(u8, member_prefix_opt.?, "melee/vc1_death_boar_2987c") or
                std.mem.eql(u8, member_prefix_opt.?, "melee/vc3_death_boar_366fc")) and
            args.len == 1 and args[0] == 10)
        {
            cmd_opt = .{ .resume_motion = args[0] };
        } else if (op == 24 and member_prefix_opt != null and (args[0] & ~@as(i16, 15)) == 0 and args[1] >= 0 and args[2] >= 0) {
            const flags = args[0];
            const anim = args[1];
            const scr = args[2];
            const kind = if (flags & 1 != 0) "member" else "shared";
            const prog = try std.fmt.allocPrint(allocator, "{s}/auxiliary/{s}_{d}", .{ member_prefix_opt.?, kind, scr });
            const res = if (flags & 1 != 0) (member_resource_opt orelse member_prefix_opt.?) else "shared_impacts";
            cmd_opt = .{ .child = .{
                .program = prog,
                .resource = res,
                .animation = anim,
                .owner = if (flags & 4 != 0) .owner else .self,
                .home = if (flags & 8 != 0) .parent_owner else .spawn,
                .draw_record = (flags & 2) != 0,
                .offset = .{ args[3], args[4], args[5] },
            } };
        } else if ((op >= 26 and op <= 29) and (args[0] == 0 or args[0] == 1)) {
            const bits: u32 = @intCast(@as(u16, @bitCast(args[1])));
            const mask: TargetBits = .{ .target = if (args[0] == 0) .self else .owner, .bits = bits };
            const is_set = (op == 26 or op == 28);
            if (op == 28 or op == 29) {
                try instructions.append(allocator, .{ .wait = if (is_set) .{ .signal_set = mask } else .{ .signal_clear = mask } });
            } else {
                cmd_opt = if (is_set) .{ .signal_set = mask } else .{ .signal_clear = mask };
            }
        } else if (op == 30 or op == 31) {
            if (op == 31) {
                try instructions.append(allocator, .{ .wait = .{ .shared_value = args[0] } });
            } else {
                cmd_opt = .{ .shared_value = args[0] };
            }
        } else if (op == 13 or op == 14) {
            const bits: u32 = @intCast(@as(u16, @bitCast(args[0])) & 255);
            cmd_opt = .{ .record_flags = .{ .bits = bits, .set = (op == 13) } };
        } else if ((op == 15 or op == 16) and (args[0] == 0 or args[0] == 1)) {
            const bits: u32 = @intCast(@as(u16, @bitCast(args[1])) & 255);
            cmd_opt = .{ .highlight = .{ .target = if (args[0] == 1) .owner else .self, .bits = bits, .set = (op == 15) } };
        } else if (op == 44 and (args[0] == 0 or args[0] == 1) and args[1] >= 0 and args[1] <= 255) {
            try instructions.append(allocator, .{ .wait = .{ .highlight_clear = .{
                .target = if (args[0] != 0) .owner else .self,
                .bits = @intCast(args[1]),
            } } });
        } else if (op == 9 and args.len == 1 and args[0] == 0) {
            cmd_opt = .{ .release_actor = true };
        } else if (op == 9 and args.len == 1 and args[0] == 5 and member_prefix_opt != null) {
            cmd_opt = .{ .hold_coordinator_dispatch = true };
        } else if (op == 36 and args.len == 1 and args[0] == 4 and member_prefix_opt != null) {
            try instructions.append(allocator, .{ .command = .{ .tail_return = true } });
            try instructions.append(allocator, .halt);
        } else if (op == 40 and args.len == 2 and args[0] == 7 and args[1] == 100) {
            cmd_opt = .{ .recovery = 2 };
        } else if (op == 40 and args.len == 2 and (args[0] == 0 or args[0] == 1 or args[0] == 4 or args[0] == 5 or args[0] == 6) and args[1] >= 0 and args[1] <= 100) {
            const kind: StatusKind = switch (args[0]) {
                0 => .poison,
                1 => .balloon,
                4 => .accuracy_reduced,
                5 => .sleep,
                6 => .rune_blocked,
                else => unreachable,
            };
            cmd_opt = .{ .status = .{ .kind = kind, .threshold_percent = args[1] } };
        } else if (op == 34 and args[0] >= 0) {
            cmd_opt = .{ .sound = args[0] };
        } else if (op == 35 and args[0] == 1 and findLocalEffect(local_effects, 1, args[1]) != null) {
            const eff_id = findLocalEffect(local_effects, 1, args[1]).?;
            try addEffect(allocator, &effect_list, &effect_set, eff_id);
            cmd_opt = .{ .effect = .{ .id = eff_id, .binding = .self } };
        } else if (op == 35 and args[0] == 2 and findLocalEffect(local_effects, 2, args[1]) != null) {
            const eff_id = findLocalEffect(local_effects, 2, args[1]).?;
            try addEffect(allocator, &effect_list, &effect_set, eff_id);
            cmd_opt = .{ .effect = .{ .id = eff_id, .binding = .owner } };
        } else if (op == 35 and args[0] == 0 and args[1] >= 0) {
            const eff_id = switch (args[1]) {
                1 => "aimed_projectile",
                2 => "spinning_projectile",
                4 => "blue_afterimages",
                8 => "airborne_recipient",
                10 => "decoy_retaliation",
                13 => "palette_cycle",
                else => try std.fmt.allocPrint(allocator, "unbound_shared_actor_effect_{d}", .{args[1]}),
            };
            try addEffect(allocator, &effect_list, &effect_set, eff_id);
            cmd_opt = .{ .effect = .{ .id = eff_id, .binding = .shared } };
        } else if (op == 38 or op == 39) {
            cmd_opt = .{ .reset_draw = (op == 39) };
        } else if (op == 41 and args.len == 3) {
            cmd_opt = .{ .color = .{
                @intCast(@as(u16, @bitCast(args[0])) & 255),
                @intCast(@as(u16, @bitCast(args[1])) & 255),
                @intCast(@as(u16, @bitCast(args[2])) & 255),
            } };
        } else if (op == 43 and args[0] >= 0 and args[0] < 3) {
            cmd_opt = .{ .offsets = .{
                .anchor = anchors3[@intCast(args[0])],
                .value = .{ args[1], args[2] },
            } };
        } else if (op == 25 and (args[0] == 0 or args[0] == 1 or args[0] == 2)) {
            cmd_opt = .{ .offsets = .{
                .anchor = if (args[0] == 2) .owner else .absolute,
                .value = if (args[0] == 1) .{ args[1], args[2] } else .{ 0, 0 },
                .from_sprite = (args[0] == 2),
                .immediate = true,
            } };
        } else if ((op == 17 or op == 18 or op == 19) and args[0] > 0 and args[0] <= 1000) {
            const chan: CameraChannel = switch (op) {
                17 => .angles,
                18 => .translation,
                19 => .scale,
                else => unreachable,
            };
            cmd_opt = .{ .camera = .{
                .channel = chan,
                .updates = args[0],
                .value_q12 = .{ @as(i32, args[1]) * 4096, @as(i32, args[2]) * 4096, @as(i32, args[3]) * 4096 },
            } };
        } else if (op == 20 and args[0] >= 0 and args[0] < 3 and args[1] > 0 and args[1] <= 1000) {
            cmd_opt = .{ .camera = .{
                .channel = .focus,
                .anchor = anchors3[@intCast(args[0])],
                .updates = args[1],
                .value_q12 = .{ args[2], args[3], if (args[0] == 0) args[4] else 0 },
            } };
        } else {
            unsupported = true;
        }

        if (cmd_opt) |cmd| {
            try instructions.append(allocator, .{ .command = cmd });
        }
    }

    if (instructions.items.len == 0 or !isHalt(instructions.items[instructions.items.len - 1])) {
        unsupported = true;
    }

    std.mem.sort([]const u8, effect_list.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.less);

    return .{
        .instructions = if (unsupported) null else try instructions.toOwnedSlice(allocator),
        .has_unsupported = unsupported,
        .effects = try effect_list.toOwnedSlice(allocator),
    };
}

fn findLocalEffect(effects: []const LocalEffect, mode: u8, slot: i16) ?[]const u8 {
    for (effects) |e| {
        if (e.mode == mode and e.slot == slot) return e.id;
    }
    return null;
}

/// Port of `export_unite_programs.animation_resource`.
pub fn animationResource(
    allocator: std.mem.Allocator,
    identifier: []const u8,
    raw: []const u8,
    selected_in: []const usize,
    section_opt: ?usize,
    base: u32,
    pose_table_end_opt: ?usize,
    animation_table_end_opt: ?usize,
) !AnimResource {
    const section = section_opt orelse @as(usize, try readU32(raw, 36));
    if (section + 24 > raw.len) return error.AnimationSectionOutsideSource;

    var anim_count: usize = try readU16(raw, section + 2);
    const ft_va = try readU32(raw, section + 20);
    if (ft_va < base) return error.InvalidAnimTable;
    const ft: usize = @intCast(ft_va - base);
    if (animation_table_end_opt) |ate| {
        if (ft + 4 * anim_count > ate or ate > raw.len or (ate - ft) % 4 != 0 or (ate - ft) / 4 > 256) {
            return error.InvalidAnimTableExtent;
        }
        anim_count = (ate - ft) / 4;
    }
    if (ft + 4 * anim_count > raw.len) return error.AnimTableOutsideSource;

    var pose_count: usize = try readU16(raw, section);
    const et_va = try readU32(raw, section + 16);
    if (et_va < base) return error.InvalidPoseTable;
    const et: usize = @intCast(et_va - base);
    if (pose_table_end_opt) |pte| {
        if (et + 4 * pose_count > pte or pte > raw.len or (pte - et) % 4 != 0 or (pte - et) / 4 > 256) {
            return error.InvalidPoseTableExtent;
        }
        pose_count = (pte - et) / 4;
    }
    if (pose_count == 0 or et + 4 * pose_count > raw.len) return error.InvalidPoseTable;

    // Sort and dedup selected animation indices
    const sorted_sel = try allocator.dupe(usize, selected_in);
    std.mem.sort(usize, sorted_sel, {}, std.sort.asc(usize));
    var dedup_sel: std.ArrayList(usize) = .empty;
    for (sorted_sel) |s| {
        if (dedup_sel.items.len == 0 or dedup_sel.items[dedup_sel.items.len - 1] != s) {
            try dedup_sel.append(allocator, s);
        }
    }

    var clips = try allocator.alloc(AnimClip, dedup_sel.items.len);
    for (dedup_sel.items, 0..) |idx, ci| {
        if (idx >= anim_count) return error.UnboundAnimationIndex;
        const off_va = try readU32(raw, ft + 4 * idx);
        if (off_va < base) return error.InvalidAnimOffset;
        const off: usize = @intCast(off_va - base);
        if (off >= raw.len) return error.InvalidAnimOffset;
        const length: usize = @max(@as(usize, 1), raw[off]);
        if (off + 4 + 2 * length > raw.len) return error.InvalidAnimFrames;
        const flags = raw[off + 1];
        const frames = try allocator.alloc(AnimFrame, length);
        for (0..length) |k| {
            const pose = raw[off + 4 + 2 * k];
            const updates = raw[off + 5 + 2 * k];
            if (pose >= pose_count) return error.UnboundAnimationPose;
            const e_va = try readU32(raw, et + 4 * @as(usize, pose));
            if (e_va < base) return error.InvalidPosePtr;
            const entry: usize = @intCast(e_va - base);
            if (entry + 8 > raw.len) return error.InvalidPoseHeader;
            frames[k] = .{
                .pose = pose,
                .updates = if (updates == 0) 256 else updates,
                .attachment = .{
                    @as(i32, raw[entry + 6]) - @as(i32, raw[entry + 4]),
                    @as(i32, raw[entry + 7]) - @as(i32, raw[entry + 5]),
                },
            };
        }
        clips[ci] = .{
            .id = @intCast(idx),
            .advances = (flags & 1) != 0,
            .loop = (flags & 2) != 0,
            .semitransparent = (flags & 4) != 0,
            .frames = frames,
        };
    }

    return .{
        .id = identifier,
        .pose_count = @intCast(pose_count),
        .clips = clips,
    };
}

/// Port of `export_unite_programs.program_schema`.
pub fn programSchema(allocator: std.mem.Allocator, programs: []const Program, legacy: u32) ![]const u8 {
    var version = legacy;
    for (programs) |prog| {
        for (prog.instructions) |ins| {
            if (ins != .command) continue;
            switch (ins.command) {
                .hold_coordinator_dispatch, .tail_return => version = @max(version, 13),
                .color => version = @max(version, 12),
                .resume_motion => version = @max(version, 9),
                .status => |st| {
                    const req: u32 = if (st.kind == .balloon or st.kind == .sleep) 11 else 10;
                    version = @max(version, req);
                },
                else => {},
            }
        }
    }
    return std.fmt.allocPrint(allocator, "suikoden-actor-programs/{d}", .{version});
}

pub const ActorLibrary = struct {
    allocator: std.mem.Allocator,
    programs: std.StringHashMap(Program),
    resources: std.StringHashMap(AnimResource),

    pub fn init(allocator: std.mem.Allocator) ActorLibrary {
        return .{
            .allocator = allocator,
            .programs = std.StringHashMap(Program).init(allocator),
            .resources = std.StringHashMap(AnimResource).init(allocator),
        };
    }

    pub fn deinit(self: *ActorLibrary) void {
        self.programs.deinit();
        self.resources.deinit();
    }

    pub fn addProgram(self: *ActorLibrary, prog: Program) !void {
        if (!self.programs.contains(prog.id)) {
            try self.programs.put(prog.id, prog);
        }
    }

    /// Merge `resource` into library, matching `export_physical_runes.merge_libraries`.
    pub fn mergeResource(self: *ActorLibrary, incoming: AnimResource) !void {
        if (self.resources.getPtr(incoming.id)) |existing| {
            if (existing.pose_count != incoming.pose_count) {
                if (!std.mem.eql(u8, incoming.id, "shared_impacts") or
                    !((existing.pose_count == 82 and incoming.pose_count == 98) or
                        (existing.pose_count == 98 and incoming.pose_count == 82)))
                {
                    return error.ConflictingActorPoseTable;
                }
                existing.pose_count = 98;
            }
            var clip_map = std.AutoHashMap(u16, AnimClip).init(self.allocator);
            defer clip_map.deinit();
            for (existing.clips) |c| try clip_map.put(c.id, c);
            for (incoming.clips) |c| {
                if (!clip_map.contains(c.id)) {
                    try clip_map.put(c.id, c);
                }
            }
            var merged: std.ArrayList(AnimClip) = .empty;
            var it = clip_map.valueIterator();
            while (it.next()) |c| try merged.append(self.allocator, c.*);
            std.mem.sort(AnimClip, merged.items, {}, struct {
                fn less(_: void, a: AnimClip, b: AnimClip) bool {
                    return a.id < b.id;
                }
            }.less);
            existing.clips = try merged.toOwnedSlice(self.allocator);
        } else {
            try self.resources.put(incoming.id, incoming);
        }
    }

    pub fn sortedPrograms(self: *const ActorLibrary) ![]const Program {
        var out: std.ArrayList(Program) = .empty;
        var it = self.programs.valueIterator();
        while (it.next()) |p| try out.append(self.allocator, p.*);
        std.mem.sort(Program, out.items, {}, struct {
            fn less(_: void, a: Program, b: Program) bool {
                return std.mem.order(u8, a.id, b.id) == .lt;
            }
        }.less);
        return out.toOwnedSlice(self.allocator);
    }

    pub fn sortedResources(self: *const ActorLibrary) ![]const AnimResource {
        var out: std.ArrayList(AnimResource) = .empty;
        var it = self.resources.valueIterator();
        while (it.next()) |r| try out.append(self.allocator, r.*);
        std.mem.sort(AnimResource, out.items, {}, struct {
            fn less(_: void, a: AnimResource, b: AnimResource) bool {
                return std.mem.order(u8, a.id, b.id) == .lt;
            }
        }.less);
        return out.toOwnedSlice(self.allocator);
    }
};

test "compileOperations lowers common actor opcodes matching Python IR" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();

    const ops = [_]RawOp{
        .{ .op = 15, .args = &.{ 0, 1 } },
        .{ .op = 4, .args = &.{-1} },
        .{ .op = 23, .args = &.{ 2, 10, 5, 0, 0, 1, -2, 0 } },
        .{ .op = 21, .args = &.{} },
        .{ .op = 35, .args = &.{ 0, 4 } },
        .{ .op = 41, .args = &.{ 255, 64, 64 } },
        .{ .op = 1, .args = &.{} },
    };
    const res = try compileOperations(alloc, &ops, "test/actor", &.{}, null);
    try std.testing.expect(!res.has_unsupported);
    try std.testing.expectEqual(@as(usize, 7), res.instructions.?.len);
    try std.testing.expectEqualStrings("blue_afterimages", res.effects[0]);

    const s = try zon.stringifyAlloc(alloc, Program{ .id = "p", .instructions = res.instructions.? });
    // The ZON pretty-printer wraps long inline arrays across lines, so compare
    // against a whitespace-collapsed rendering rather than exact layout.
    var compact: std.ArrayList(u8) = .empty;
    var tokens = std.mem.tokenizeAny(u8, s, " \t\r\n");
    while (tokens.next()) |token| {
        if (compact.items.len != 0) try compact.append(alloc, ' ');
        try compact.appendSlice(alloc, token);
    }
    const flat = compact.items;
    try std.testing.expect(std.mem.indexOf(u8, flat, ".color = .{ 255, 64, 64") != null);
    try std.testing.expect(std.mem.indexOf(u8, flat, ".velocity_q12 = .{ 2048, -4096, 0") != null);
    try std.testing.expect(std.mem.indexOf(u8, flat, ".wait = .movement_done") != null);
}

test "ActorLibrary merges clips and shared_impacts pose_count upgrade" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();

    var lib = ActorLibrary.init(alloc);
    defer lib.deinit();
    try lib.mergeResource(.{ .id = "shared_impacts", .pose_count = 82, .clips = &.{
        .{ .id = 5, .advances = true, .loop = false, .semitransparent = false, .frames = &.{} },
    } });
    try lib.mergeResource(.{ .id = "shared_impacts", .pose_count = 98, .clips = &.{
        .{ .id = 2, .advances = false, .loop = false, .semitransparent = false, .frames = &.{} },
        .{ .id = 5, .advances = true, .loop = false, .semitransparent = false, .frames = &.{} },
    } });
    const resources = try lib.sortedResources();
    try std.testing.expectEqual(@as(usize, 1), resources.len);
    try std.testing.expectEqual(@as(u16, 98), resources[0].pose_count);
    try std.testing.expectEqual(@as(usize, 2), resources[0].clips.len);
    try std.testing.expectEqual(@as(u16, 2), resources[0].clips[0].id);
    try std.testing.expectEqual(@as(u16, 5), resources[0].clips[1].id);
}
