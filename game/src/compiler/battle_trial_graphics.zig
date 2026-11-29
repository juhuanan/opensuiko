//! Native Phase 2B-3 Battle Trial Unite Graphics, Party Unite Scenes & Atlas Compactor:
//!
//! Computes:
//! 1. `party[*].unite_scenes` (13 non-VM Unite records across 22 party members),
//! 2. Complete `unite_graphics` (182 entries: 110 `record = null` + 72 `record != null`),
//!    including `ordinary`, `white`, `flash`, `trail` (8-age RGB555 blue snapshots),
//!    and `pieces` (`individual_pieces` decomposition),
//! 3. `repackAtlas`: SHA-256 deduplicated shelf-atlas compaction fitting `<= 4096 x 4096`.
const std = @import("std");
const area_art = @import("area_art.zig");
const battle_actor_ir = @import("battle_actor_ir.zig");
const battle_art = @import("battle_art.zig");
const battle_combat = @import("battle_combat_actors.zig");
const battle_enemy_specials = @import("battle_enemy_specials.zig");
const battle_ground = @import("battle_ground.zig");
const battle_sections = @import("battle_sections.zig");
const battle_unites = @import("battle_unites.zig");
const char_content = @import("character_content");
const items = @import("items.zig");
const preparation = @import("preparation.zig");
const zon = @import("zon_fmt.zig");

pub const main_base: u32 = battle_unites.main_base;
pub const area_base: u32 = battle_combat.area_base;
pub const white_palette_va: u32 = 0x8016B8A8;
pub const cast_script_va: u32 = 0x8016C194;

pub const TimedPoseFrame = struct {
    pose: battle_art.PackedPose,
    ticks: u16,
    source_pose: ?usize = null,
};

pub const MotionStage = struct {
    start: u32,
    home: bool,
    leap: battle_art.Leap,
};

pub const UniteMotion = struct {
    approach_start: u32,
    approach: battle_art.Leap,
    stages: []const MotionStage,
    impact_tick: u32,
    ready_tick: u32,
    return_start: u32,
    retreat: battle_art.Leap,
    duration: u32,
};

pub const CameraChannel = enum { focus, angles, translation, scale };
pub const CameraBinding = enum { absolute, actor, target };

pub const CameraRequest = struct {
    at: u32,
    updates: u32,
    channel: CameraChannel,
    binding: CameraBinding,
    target_q12: [3]i32,
};

pub const ScreenOffset = struct {
    start: u32,
    updates: u32,
    target: bool,
    value: [2]i16,
};

pub const TrailTrack = struct {
    start: u32,
    stop: u32,
    poses: []battle_art.PackedPose,
};

pub const UniteTrack = struct {
    attack: []TimedPoseFrame,
    motion: UniteMotion,
    camera: []const CameraRequest,
    start_after: u16 = 0,
    reaction_on_hit: bool = false,
    screen_offsets: []const ScreenOffset = &.{},
    trail: ?TrailTrack = null,
};

pub const UniteScene = struct {
    record: u32,
    track: UniteTrack,
};

pub const UniteGraphicPose = struct {
    id: usize,
    sprite: battle_art.PackedPose,
    ordinary: ?battle_art.PackedPose = null,
    white: ?battle_art.PackedPose = null,
    flash: ?[3]battle_art.PackedPose = null,
    trail: ?[8]battle_art.PackedPose = null,
    pieces: ?[]battle_art.PackedPose = null,
};

pub const UniteGraphic = struct {
    id: []const u8,
    record: ?u32 = null,
    poses: []UniteGraphicPose,
};

/// Repack every reachable `PackedPose` bitmap from `src_atlas` into a fresh
/// SHA-256 deduplicated shelf atlas bounded by `4096 x 4096`, updating each
/// unique `PackedPose.rect` in place.
pub fn repackAtlas(
    gpa: std.mem.Allocator,
    src_atlas: *const battle_art.SpriteAtlas,
    pose_ptrs: []*battle_art.PackedPose,
) !battle_art.SpriteAtlas {
    var dst = try battle_art.SpriteAtlas.init(gpa, 4096, 4096);
    errdefer dst.deinit();

    var seen = std.AutoHashMap(usize, void).init(gpa);
    defer seen.deinit();

    var pixel_buf: std.ArrayList(area_art.Pixel) = .empty;
    defer pixel_buf.deinit(gpa);

    const src_img = src_atlas.shelf.image;
    for (pose_ptrs) |ptr| {
        const key = @intFromPtr(ptr);
        if (seen.contains(key)) continue;
        try seen.put(key, {});

        const r = ptr.rect;
        if (r.w == 0 or r.h == 0 or r.x + r.w > src_img.width or r.y + r.h > src_img.height) {
            return error.InvalidSourceAtlasRect;
        }
        const need: usize = @as(usize, r.w) * @as(usize, r.h);
        try pixel_buf.resize(gpa, need);
        for (0..r.h) |row| {
            const src_off = (@as(usize, r.y) + row) * @as(usize, src_img.width) + @as(usize, r.x);
            @memcpy(pixel_buf.items[row * r.w .. (row + 1) * r.w], src_img.pixels[src_off .. src_off + r.w]);
        }
        const crop = area_art.RgbaImage{ .width = r.w, .height = r.h, .pixels = pixel_buf.items };
        ptr.rect = try dst.add(crop);
    }
    return dst;
}

fn readU16(data: []const u8, off: usize) u16 {
    return std.mem.readInt(u16, data[off..][0..2], .little);
}

fn readU32(data: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

fn decodeActorSection(
    a: std.mem.Allocator,
    ident: []const u8,
    kind: []const u8,
    raw: []const u8,
    section: usize,
    base: u32,
    opts: battle_art.SectionOpts,
) !battle_art.SectionArt {
    return battle_art.decodeSectionArt(a, raw, section, base, opts) catch |err| {
        const nf_hdr = readU16(raw, section + 2);
        std.log.err("decodeSectionArt failed: ident={s} kind={s} err={s} nf_hdr={d} extent={any} anims={any}", .{
            ident, kind, @errorName(err), nf_hdr, opts.animation_table_end, opts.animation_indices,
        });
        return err;
    };
}

fn decodeVmAnimations(
    arena: std.mem.Allocator,
    data: []const u8,
    section: usize,
    base: u32,
) ![][]battle_art.AnimPair {
    const nf: usize = readU16(data, section + 2);
    const ft: usize = @intCast(readU32(data, section + 20) - base);
    const ne: usize = readU16(data, section);
    const anims = try arena.alloc([]battle_art.AnimPair, nf);
    for (0..nf) |i| {
        const off: usize = @intCast(readU32(data, ft + 4 * i) - base);
        const raw_cnt: usize = data[off];
        const cnt: usize = if (raw_cnt == 0) 1 else raw_cnt;
        if (off + 4 + cnt * 2 > data.len) {
            anims[i] = &.{};
            continue;
        }
        const pairs = try arena.alloc(battle_art.AnimPair, cnt);
        var valid = true;
        for (pairs, 0..) |*pr, k| {
            const raw_pid = data[off + 4 + k * 2];
            if (@as(usize, raw_pid) >= ne) {
                valid = false;
                break;
            }
            pr.* = .{ .pose = raw_pid, .ticks = data[off + 5 + k * 2] };
        }
        anims[i] = if (valid) pairs else &.{};
    }
    return anims;
}

fn scriptEvents(
    allocator: std.mem.Allocator,
    animations: []const []battle_art.AnimPair,
    ops: []const battle_art.ScriptOp,
) !struct { duration: u32, op_ticks: []u32 } {
    var clock: u32 = 0;
    var selected: usize = 0;
    var selected_at: u32 = 0;
    var pending_end: u32 = 0;
    const op_ticks = try allocator.alloc(u32, ops.len);
    for (ops, 0..) |op_item, i| {
        op_ticks[i] = clock;
        const op = op_item.op;
        const args = op_item.args;
        if (op == 4) {
            selected = @intCast(args[0]);
            selected_at = clock;
        } else if (op == 23 or op == 33) {
            const d: u32 = if (op == 33) @intCast(@max(@as(i16, 1), args[1])) else @intCast(args[1]);
            pending_end = clock + d;
        } else if (op == 22) {
            pending_end = clock + @as(u32, @intCast(args[0]));
        } else if (op == 30) {
            clock += 1;
        } else if (op == 3) {
            clock += @as(u32, @intCast(@max(@as(i16, 1), args[0])));
        } else if (op == 21) {
            clock = @max(clock, pending_end);
        } else if (op == 5) {
            if (selected >= animations.len or animations[selected].len == 0) return error.MissingAnimationForClock;
            var anim_sum: u32 = 0;
            for (animations[selected]) |pair| anim_sum += if (pair.ticks == 0) 256 else pair.ticks;
            clock = @max(clock, selected_at + anim_sum);
        } else if (op == 2) {
            break;
        }
    }
    return .{ .duration = clock, .op_ticks = op_ticks };
}

fn cameraRequests(
    arena: std.mem.Allocator,
    animations: []const []battle_art.AnimPair,
    ops: []const battle_art.ScriptOp,
) ![]const CameraRequest {
    const ev = try scriptEvents(arena, animations, ops);
    var list: std.ArrayList(CameraRequest) = .empty;
    for (ev.op_ticks, ops) |at, op_item| {
        const op = op_item.op;
        const args = op_item.args;
        if (op != 17 and op != 18 and op != 19 and op != 20) continue;
        if (op == 20) {
            const mode = args[0];
            if (mode < 0 or mode > 2) return error.UnsupportedCameraFocusBinding;
            const binding: CameraBinding = switch (mode) {
                0 => .absolute,
                1 => .actor,
                2 => .target,
                else => unreachable,
            };
            try list.append(arena, .{
                .at = at,
                .updates = @intCast(args[1]),
                .channel = .focus,
                .binding = binding,
                .target_q12 = .{ args[2], args[3], if (mode == 0) args[4] else 0 },
            });
        } else {
            const channel: CameraChannel = switch (op) {
                17 => .angles,
                18 => .translation,
                19 => .scale,
                else => unreachable,
            };
            try list.append(arena, .{
                .at = at,
                .updates = @intCast(args[0]),
                .channel = channel,
                .binding = .absolute,
                .target_q12 = .{
                    @as(i32, args[1]) * 4096,
                    @as(i32, args[2]) * 4096,
                    @as(i32, args[3]) * 4096,
                },
            });
        }
    }
    return list.toOwnedSlice(arena);
}

fn screenOffsets(
    arena: std.mem.Allocator,
    animations: []const []battle_art.AnimPair,
    ops: []const battle_art.ScriptOp,
) ![]const ScreenOffset {
    const ev = try scriptEvents(arena, animations, ops);
    var end: u32 = 0;
    var list: std.ArrayList(ScreenOffset) = .empty;
    for (ev.op_ticks, ops) |at, op_item| {
        if (op_item.op == 23) {
            end = at + @as(u32, @intCast(op_item.args[1]));
        } else if (op_item.op == 43) {
            const mode = op_item.args[0];
            if ((mode != 0 and mode != 2) or at >= end) return error.UnboundScreenOffset;
            try list.append(arena, .{
                .start = at,
                .updates = end - at,
                .target = mode == 2,
                .value = .{ op_item.args[1], op_item.args[2] },
            });
        }
    }
    return list.toOwnedSlice(arena);
}

const TrailBinding = struct {
    start: u32,
    stop: u32,
    pose: usize,
};

fn findTrailBindings(
    arena: std.mem.Allocator,
    animations: []const []battle_art.AnimPair,
    ops: []const battle_art.ScriptOp,
    initial_animation: usize,
) ![]const TrailBinding {
    const ev = try scriptEvents(arena, animations, ops);
    var selected: usize = initial_animation;
    var mailbox: ?i16 = null;
    var active_start: ?u32 = null;
    var active_pose: usize = 0;
    var list: std.ArrayList(TrailBinding) = .empty;
    for (ev.op_ticks, ops) |at, op_item| {
        const op = op_item.op;
        const args = op_item.args;
        if (op == 4) {
            selected = @intCast(args[0]);
        } else if (op == 30) {
            mailbox = args[0];
            if (active_start) |s| {
                if (mailbox.? != 99) return error.UnboundTrailLifetime;
                try list.append(arena, .{ .start = s, .stop = at, .pose = active_pose });
                active_start = null;
            }
        } else if (op == 35) {
            if (args[0] != 0 or args[1] != 4 or (mailbox orelse -1) != 0 or active_start != null) {
                return error.UnboundTrailLifetime;
            }
            active_start = at;
            active_pose = animations[selected][0].pose;
        }
    }
    if (active_start != null) return error.UnboundTrailLifetime;
    for (list.items) |*b| {
        for (ev.op_ticks, ops) |at, op_item| {
            if (at > b.start) break;
            if (op_item.op == 4) b.pose = animations[@intCast(op_item.args[0])][0].pose;
        }
    }
    return list.toOwnedSlice(arena);
}

fn exportBluePoses(
    arena: std.mem.Allocator,
    pose: battle_art.DecodedPose,
    atlas: *battle_art.SpriteAtlas,
) ![8]battle_art.PackedPose {
    var out: [8]battle_art.PackedPose = undefined;
    for (0..8) |age| {
        const tinted = try battle_art.tintBlueTrailPose(arena, pose, age);
        out[age] = try atlas.packPose(tinted);
    }
    return out;
}

fn evalTrack(
    arena: std.mem.Allocator,
    poses: []const ?battle_art.DecodedPose,
    animations: []const []battle_art.AnimPair,
    atlas: *battle_art.SpriteAtlas,
    ops: []const battle_art.ScriptOp,
    packed_cache: *std.AutoHashMap(usize, battle_art.PackedPose),
) !struct {
    frames: []TimedPoseFrame,
    stages: []MotionStage,
    impact: ?u32,
    duration: u32,
} {
    var clock: u32 = 0;
    var selected: usize = 0;
    var selected_at: u32 = 0;
    var pending_end: u32 = 0;
    var impact: ?u32 = null;
    var frames: std.ArrayList(TimedPoseFrame) = .empty;
    var stages: std.ArrayList(MotionStage) = .empty;

    for (ops) |op_item| {
        const op = op_item.op;
        const args = op_item.args;
        if (op == 4) {
            selected = @intCast(args[0]);
            selected_at = clock;
        } else if (op == 23) {
            const mode = args[0];
            const dur = args[1];
            if ((mode != 2 and mode != 3) or dur < 2) return error.UnsupportedTrialLeap;
            try stages.append(arena, .{
                .start = clock,
                .home = mode == 3,
                .leap = .{
                    .ticks = dur,
                    .acceleration_step = 1.0 / 4096.0,
                    .offset = .{ .x = args[2], .y = args[3], .z = args[4] },
                    .velocity = .{
                        .x = @as(f64, @floatFromInt(args[5])) / 2.0,
                        .y = @as(f64, @floatFromInt(args[6])) / 2.0,
                        .z = @as(f64, @floatFromInt(args[7])) / 2.0,
                    },
                },
            });
            pending_end = clock + @as(u32, @intCast(dur));
        } else if (op == 26 and args[0] == 0 and (args[1] == 2 or args[1] == 8)) {
            impact = clock;
        }

        const ticks: u32 = switch (op) {
            30 => 1,
            3 => @intCast(args[0]),
            21 => if (pending_end > clock) pending_end - clock else 0,
            5 => blk: {
                var sum: u32 = 0;
                for (animations[selected]) |pair| sum += if (pair.ticks == 0) 256 else pair.ticks;
                const target_end = selected_at + sum;
                break :blk if (target_end > clock) target_end - clock else 0;
            },
            else => 0,
        };

        for (0..ticks) |_| {
            var elapsed = clock - selected_at;
            var pose_idx = animations[selected][animations[selected].len - 1].pose;
            for (animations[selected]) |pair| {
                const dur: u32 = if (pair.ticks == 0) 256 else pair.ticks;
                if (elapsed < dur) {
                    pose_idx = pair.pose;
                    break;
                }
                elapsed -= dur;
            }
            const gop = try packed_cache.getOrPut(pose_idx);
            if (!gop.found_existing) {
                gop.value_ptr.* = try atlas.packPose(poses[pose_idx].?);
            }
            if (frames.items.len > 0 and
                frames.items[frames.items.len - 1].source_pose.? == pose_idx and
                frames.items[frames.items.len - 1].ticks < 256)
            {
                frames.items[frames.items.len - 1].ticks += 1;
            } else {
                try frames.append(arena, .{
                    .pose = gop.value_ptr.*,
                    .ticks = 1,
                    .source_pose = pose_idx,
                });
            }
            clock += 1;
        }
    }
    return .{
        .frames = try frames.toOwnedSlice(arena),
        .stages = try stages.toOwnedSlice(arena),
        .impact = impact,
        .duration = clock,
    };
}

fn isNonVmTrackRecord(rec: u32) bool {
    return switch (rec) {
        0, 1, 4, 5, 7, 11, 12, 18, 21, 22, 23, 24, 26 => true,
        else => false,
    };
}

fn buildMemberTrack(
    arena: std.mem.Allocator,
    main_body: []const u8,
    play_raw: []const u8,
    rec: u32,
    atlas: *battle_art.SpriteAtlas,
) !UniteTrack {
    const sec_off = readU32(play_raw, 36);
    const table_off = readU32(play_raw, 32);
    const ops9 = try battle_art.scriptAt(arena, play_raw, readU32(play_raw, table_off + 9 * 4));
    const ret_va: u32 = if (rec == 1) battle_unites.common_fisherman_return_va else battle_unites.common_unite_return_va;
    const ret_ops = try battle_art.scriptAt(arena, main_body, @intCast(ret_va - main_base));

    var selected: std.ArrayList(usize) = .empty;
    var seen_anim = std.AutoHashMap(usize, void).init(arena);
    const addAnim = struct {
        fn add(a: std.mem.Allocator, lst: *std.ArrayList(usize), sm: *std.AutoHashMap(usize, void), idx: usize) !void {
            if (!sm.contains(idx)) {
                try sm.put(idx, {});
                try lst.append(a, idx);
            }
        }
    }.add;
    try addAnim(arena, &selected, &seen_anim, 0);
    for (ops9) |op_item| if (op_item.op == 4 and op_item.args[0] >= 0) {
        try addAnim(arena, &selected, &seen_anim, @intCast(op_item.args[0]));
    };
    for (ret_ops) |op_item| if (op_item.op == 4 and op_item.args[0] >= 0) {
        try addAnim(arena, &selected, &seen_anim, @intCast(op_item.args[0]));
    };

    var art = try battle_art.decodeSectionArt(arena, play_raw, sec_off, 0, .{
        .animation_indices = selected.items,
        .selected_poses_only = true,
    });
    defer art.deinit(arena);

    const combined = try arena.alloc(battle_art.ScriptOp, ops9.len + ret_ops.len);
    @memcpy(combined[0..ops9.len], ops9);
    @memcpy(combined[ops9.len..], ret_ops);

    var pcache1 = std.AutoHashMap(usize, battle_art.PackedPose).init(arena);
    const phase1 = try evalTrack(arena, art.poses, art.animations, atlas, ops9, &pcache1);
    var pcache2 = std.AutoHashMap(usize, battle_art.PackedPose).init(arena);
    const full = try evalTrack(arena, art.poses, art.animations, atlas, combined, &pcache2);

    const cam = try cameraRequests(arena, art.animations, ops9);
    const tbinds = try findTrailBindings(arena, art.animations, ops9, 0);
    if (tbinds.len != 1) return error.ExpectedSingleScriptTrailBinding;
    const blue = try exportBluePoses(arena, art.poses[tbinds[0].pose].?, atlas);
    const trail_poses = try arena.dupe(battle_art.PackedPose, &blue);

    const is_blacksmith = (rec == 5 or (rec >= 21 and rec <= 24));
    const offsets: []const ScreenOffset = if (is_blacksmith) try screenOffsets(arena, art.animations, combined) else &.{};

    return .{
        .attack = full.frames,
        .motion = .{
            .approach_start = full.stages[0].start,
            .approach = full.stages[0].leap,
            .stages = phase1.stages,
            .impact_tick = phase1.impact.?,
            .ready_tick = phase1.duration,
            .return_start = full.stages[full.stages.len - 1].start,
            .retreat = full.stages[full.stages.len - 1].leap,
            .duration = full.duration,
        },
        .camera = cam,
        .screen_offsets = offsets,
        .trail = .{
            .start = tbinds[0].start,
            .stop = tbinds[0].stop,
            .poses = trail_poses,
        },
    };
}

/// Build `unite_scenes` map (`party_id -> []UniteScene`) across all 13 non-VM Unite records.
pub fn buildPartyUniteScenes(
    arena: std.mem.Allocator,
    main_body: []const u8,
    templates: []const char_content.SourceTemplate,
    files: *battle_combat.DiscFileCache,
    unites: []const battle_unites.UniteRecord,
    atlas: *battle_art.SpriteAtlas,
) !std.StringHashMap([]UniteScene) {
    var play_by_id = std.StringHashMap([]const u8).init(arena);
    for (templates) |tpl| {
        const sid = try items.stableId(arena, tpl.name.?);
        const path = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{tpl.sprite_file.?});
        try play_by_id.put(sid, path);
    }

    // Group Blacksmith base tracks by actor ID so records 5, 21..24 share one decode/pack pass.
    var track_cache = std.StringHashMap(UniteTrack).init(arena);
    var scenes_by_party = std.StringHashMap(std.ArrayList(UniteScene)).init(arena);

    for (unites) |u| {
        if (!isNonVmTrackRecord(u.record)) continue;
        for (u.members) |m| {
            const cache_key = try std.fmt.allocPrint(arena, "{s}:{d}", .{
                m.id,
                @as(u32, if (u.record == 1) 1 else if (u.record == 5 or (u.record >= 21 and u.record <= 24)) 5 else u.record),
            });
            const base_track = if (track_cache.get(cache_key)) |cached| cached else blk: {
                const raw = try files.get(play_by_id.get(m.id).?);
                const t = try buildMemberTrack(arena, main_body, raw, u.record, atlas);
                try track_cache.put(cache_key, t);
                break :blk t;
            };
            var member_track = base_track;
            member_track.start_after = m.start_after;
            member_track.reaction_on_hit = m.reaction_on_hit;

            const gop = try scenes_by_party.getOrPut(m.id);
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            try gop.value_ptr.append(arena, .{ .record = u.record, .track = member_track });
        }
    }

    var result = std.StringHashMap([]UniteScene).init(arena);
    var it = scenes_by_party.iterator();
    while (it.next()) |kv| {
        try result.put(kv.key_ptr.*, try kv.value_ptr.toOwnedSlice(arena));
    }
    return result;
}

const EnemyArtSource = struct {
    id: []const u8,
    path: []const u8,
    native_id: ?u8 = null,
    fixed_sec: ?usize = null,
    has_extent: bool = false,
    is_special_13: bool = false,
    has_special_white_hurt: bool = false,
    inclusive_anims_10_12: bool = false,
};

const enemy_art_sources = [_]EnemyArtSource{
    .{ .id = "bonbon", .path = "DATA/01_AREA.A/A_DATA.BIN", .native_id = 1 },
    .{ .id = "mosquito", .path = "DATA/01_AREA.A/A_DATA.BIN", .native_id = 2 },
    .{ .id = "crow", .path = "DATA/01_AREA.A/A_DATA.BIN", .native_id = 3 },
    .{ .id = "wild_boar", .path = "DATA/01_AREA.A/A_DATA.BIN", .native_id = 4 },
    .{ .id = "red_soldier_ant", .path = "DATA/01_AREA.A/A_DATA.BIN", .native_id = 5 },
    .{ .id = "killer_rabbit", .path = "DATA/02_AREA.B/B_DATA.BIN", .native_id = 1, .is_special_13 = true },
    .{ .id = "flying_squirrel", .path = "DATA/02_AREA.B/B_DATA.BIN", .native_id = 2 },
    .{ .id = "beast_commander", .path = "DATA/02_AREA.B/B_DATA.BIN", .native_id = 3, .is_special_13 = true },
    .{ .id = "roc", .path = "DATA/02_AREA.B/B_DATA.BIN", .native_id = 4 },
    .{ .id = "kobold_type_1", .path = "DATA/06_AREA.C/C_DATA.BIN", .native_id = 1 },
    .{ .id = "kobold_type_2", .path = "DATA/06_AREA.C/C_DATA.BIN", .native_id = 2 },
    .{ .id = "kobold_type_3", .path = "DATA/06_AREA.C/C_DATA.BIN", .native_id = 3 },
    .{ .id = "strong_arm", .path = "DATA/06_AREA.C/C_DATA.BIN", .native_id = 4 },
    .{ .id = "holly_fairy", .path = "DATA/07_AREA.D/D_DATA.BIN", .native_id = 1, .is_special_13 = true, .has_special_white_hurt = true },
    .{ .id = "mad_ivy", .path = "DATA/07_AREA.D/D_DATA.BIN", .native_id = 2, .inclusive_anims_10_12 = true },
    .{ .id = "creeper", .path = "DATA/07_AREA.D/D_DATA.BIN", .fixed_sec = 0x24894, .has_extent = true, .is_special_13 = true },
    .{ .id = "whip_wolf", .path = "DATA/08_AREA.E/E_DATA.BIN", .native_id = 1, .is_special_13 = true, .has_special_white_hurt = true },
    .{ .id = "sorcerer", .path = "DATA/08_AREA.E/E_DATA.BIN", .fixed_sec = 0x22AA0, .is_special_13 = true, .has_special_white_hurt = true },
    .{ .id = "hell_hound", .path = "DATA/08_AREA.E/E_DATA.BIN", .native_id = 3 },
    .{ .id = "grave_master", .path = "DATA/08_AREA.E/E_DATA.BIN", .native_id = 4 },
    .{ .id = "ivy", .path = "DATA/09_AREA.F/F_DATA.BIN", .native_id = 1, .inclusive_anims_10_12 = true },
    .{ .id = "shadow_man", .path = "DATA/09_AREA.F/F_DATA.BIN", .fixed_sec = 0x22E78, .is_special_13 = true },
    .{ .id = "mirage_f", .path = "DATA/09_AREA.F/F_DATA.BIN", .fixed_sec = 0x24F7C, .is_special_13 = true },
    .{ .id = "dagon", .path = "DATA/10_AREA.G/G_DATA.BIN", .native_id = 1, .is_special_13 = true, .has_special_white_hurt = true },
    .{ .id = "grizzly_bear", .path = "DATA/10_AREA.G/G_DATA.BIN", .native_id = 2 },
    .{ .id = "siren", .path = "DATA/10_AREA.G/G_DATA.BIN", .fixed_sec = 0x216C8, .is_special_13 = true, .has_special_white_hurt = true },
    .{ .id = "rabbit_bird", .path = "DATA/11_AREA.H/H_DATA.BIN", .native_id = 1, .has_extent = true },
    .{ .id = "mirage_h", .path = "DATA/11_AREA.H/H_DATA.BIN", .fixed_sec = 0x21A84, .is_special_13 = true },
    .{ .id = "earth_golem", .path = "DATA/11_AREA.H/H_DATA.BIN", .fixed_sec = 0x23D4C, .is_special_13 = true, .has_special_white_hurt = true },
    .{ .id = "ninja_master", .path = "DATA/15_AREA.Z/Z_DATA.BIN", .native_id = 1, .is_special_13 = true, .has_special_white_hurt = true },
    .{ .id = "simurgh", .path = "DATA/15_AREA.Z/Z_DATA.BIN", .native_id = 2 },
    .{ .id = "orc", .path = "DATA/15_AREA.Z/Z_DATA.BIN", .native_id = 3 },
};

const ActorSectionLoc = struct {
    id: []const u8,
    raw: []const u8,
    section: usize,
    base: u32,
    extent: ?usize,
    is_special_13: bool = false,
    has_special_white_hurt: bool = false,
    inclusive_anims_10_12: bool = false,
};

const PoseVariantsReq = struct {
    white: std.AutoHashMap(usize, void),
    trail: std.AutoHashMap(usize, void),
    pieces: std.AutoHashMap(usize, void),
    ordinary: std.AutoHashMap(usize, void),
    flash: std.AutoHashMap(usize, void),

    fn init(alloc: std.mem.Allocator) PoseVariantsReq {
        return .{
            .white = std.AutoHashMap(usize, void).init(alloc),
            .trail = std.AutoHashMap(usize, void).init(alloc),
            .pieces = std.AutoHashMap(usize, void).init(alloc),
            .ordinary = std.AutoHashMap(usize, void).init(alloc),
            .flash = std.AutoHashMap(usize, void).init(alloc),
        };
    }
};

fn walkProgramVariants(
    arena: std.mem.Allocator,
    progs: *const std.StringHashMap(battle_actor_ir.Program),
    res_map: *const std.StringHashMap(battle_actor_ir.AnimResource),
    reqs: *std.StringHashMap(PoseVariantsReq),
    visited: *std.StringHashMap(void),
    prog_id: []const u8,
    ident: []const u8,
    init_anim: usize,
    white_variants: bool,
    secondary: bool,
    allow_secondary: bool,
    record_trails: bool,
    record_ordinary: bool,
) !void {
    if (std.mem.eql(u8, ident, "shared_impacts")) return;
    const visit_key = try std.fmt.allocPrint(arena, "{s}|{s}|{d}|{}|{}|{}|{}|{}", .{
        prog_id, ident, init_anim, white_variants, secondary, allow_secondary, record_trails, record_ordinary,
    });
    if (visited.contains(visit_key)) return;
    try visited.put(visit_key, {});

    const prog = progs.get(prog_id) orelse return;
    const res = res_map.get(ident) orelse return;

    const gop = try reqs.getOrPut(ident);
    if (!gop.found_existing) gop.value_ptr.* = PoseVariantsReq.init(arena);
    const req = gop.value_ptr;

    var clip_by_id = std.AutoHashMap(u16, []const battle_actor_ir.AnimFrame).init(arena);
    for (res.clips) |c| try clip_by_id.put(c.id, c.frames);

    var anim: usize = init_anim;
    var drawing_white = false;

    const selectClip = struct {
        fn sel(
            r: *PoseVariantsReq,
            cb: *const std.AutoHashMap(u16, []const battle_actor_ir.AnimFrame),
            a: usize,
            dw: bool,
            sec: bool,
            ord: bool,
        ) !void {
            if (cb.get(@intCast(a))) |frames| {
                for (frames) |f| {
                    if (dw) try r.white.put(f.pose, {});
                    if (sec) try r.pieces.put(f.pose, {});
                    if (ord) try r.ordinary.put(f.pose, {});
                }
            }
        }
    }.sel;

    try selectClip(req, &clip_by_id, anim, drawing_white, secondary and allow_secondary, record_ordinary);
    for (prog.instructions) |inst| {
        if (inst != .command) continue;
        const cmd = inst.command;
        switch (cmd) {
            .animation => |a| {
                anim = @intCast(a);
                try selectClip(req, &clip_by_id, anim, drawing_white, secondary and allow_secondary, record_ordinary);
            },
            .reset_draw => |rd| {
                if (white_variants) {
                    drawing_white = !rd;
                    try selectClip(req, &clip_by_id, anim, drawing_white, secondary and allow_secondary, record_ordinary);
                }
            },
            .effect => |eff| {
                if (record_trails and std.mem.eql(u8, eff.id, "blue_afterimages")) {
                    if (clip_by_id.get(@intCast(anim))) |frames| {
                        if (frames.len > 0) try req.trail.put(frames[0].pose, {});
                    }
                }
            },
            .child => |ch| {
                try walkProgramVariants(
                    arena,
                    progs,
                    res_map,
                    reqs,
                    visited,
                    ch.program,
                    ch.resource,
                    @intCast(ch.animation),
                    white_variants,
                    ch.draw_record,
                    allow_secondary,
                    record_trails,
                    record_ordinary,
                );
            },
            else => {},
        }
    }
}

fn isVmOnlySeven(id: []const u8) bool {
    const list = [_][]const u8{ "liukan", "fukien", "kai", "eileen", "lepant", "tengaar", "hix" };
    for (list) |x| if (std.mem.eql(u8, id, x)) return true;
    return false;
}

fn hasCastPlus14Override(id: []const u8) bool {
    const list = [_][]const u8{ "hero", "liukan", "fukien", "kai", "lepant", "hix" };
    for (list) |x| if (std.mem.eql(u8, id, x)) return true;
    return false;
}

fn isRecNonnullExcluded(rec: u32) bool {
    return switch (rec) {
        0, 1, 10, 15, 16, 31 => true,
        else => false,
    };
}

fn hasInclusiveVmSprite(id: []const u8) bool {
    const list = [_][]const u8{ "liukan", "fukien", "eileen", "lepant", "hix" };
    for (list) |x| if (std.mem.eql(u8, id, x)) return true;
    return false;
}

fn sortedPoseList(arena: std.mem.Allocator, map: *const std.AutoHashMap(usize, void)) ![]usize {
    const out = try arena.alloc(usize, map.count());
    var i: usize = 0;
    var it = map.keyIterator();
    while (it.next()) |k| {
        out[i] = k.*;
        i += 1;
    }
    std.mem.sort(usize, out, {}, std.sort.asc(usize));
    return out;
}

fn addProgAnims(
    progs: *const std.StringHashMap(battle_actor_ir.Program),
    prog_name: ?[]const u8,
    id: []const u8,
    anims_set: *std.AutoHashMap(usize, void),
) !void {
    const pn = prog_name orelse return;
    const prog = progs.get(pn) orelse return;
    for (prog.instructions) |inst| {
        if (inst == .command) {
            if (inst.command == .animation) {
                try anims_set.put(@intCast(inst.command.animation), {});
            } else if (inst.command == .child and std.mem.eql(u8, inst.command.child.resource, id)) {
                try anims_set.put(@intCast(inst.command.child.animation), {});
            }
        }
    }
}

fn buildOpeningReactionPoses(
    arena: std.mem.Allocator,
    raw: []const u8,
    id: []const u8,
    packet: battle_enemy_specials.FullUnitesPacket,
    progs: *const std.StringHashMap(battle_actor_ir.Program),
    req: ?*const PoseVariantsReq,
    atlas: *battle_art.SpriteAtlas,
) ![]UniteGraphicPose {
    var react_anims = std.AutoHashMap(usize, void).init(arena);
    try react_anims.put(1, {});
    if (!std.mem.eql(u8, id, "ted")) {
        for (packet.counter.melee.party_reactions) |pr| {
            if (std.mem.eql(u8, pr.id, id)) {
                try addProgAnims(progs, pr.response_program, id, &react_anims);
                try addProgAnims(progs, pr.return_program, id, &react_anims);
            }
        }
        for (packet.counter.defenders) |d| {
            if (std.mem.eql(u8, d.id, id)) {
                try addProgAnims(progs, d.response_program, id, &react_anims);
                try addProgAnims(progs, d.strike_program, id, &react_anims);
            }
        }
    }
    var ranged_anims = std.AutoHashMap(usize, void).init(arena);
    for (packet.counter.ranged.attackers) |atk| {
        if (std.mem.eql(u8, atk.id, id)) {
            try ranged_anims.put(0, {});
            try addProgAnims(progs, atk.attack_program, id, &ranged_anims);
            try addProgAnims(progs, atk.return_program, id, &ranged_anims);
        }
    }

    const bs = try battle_sections.decodePlay(arena, raw);
    var react_poses = std.AutoHashMap(usize, void).init(arena);
    var all_poses = std.AutoHashMap(usize, void).init(arena);
    var ait = react_anims.keyIterator();
    while (ait.next()) |ai| {
        if (ai.* < bs.animations.len) {
            for (bs.animations[ai.*].pairs) |pair| {
                try react_poses.put(pair.pose, {});
                try all_poses.put(pair.pose, {});
            }
        }
    }
    var ranged_only_anims = std.AutoHashMap(usize, void).init(arena);
    var rit = ranged_anims.keyIterator();
    while (rit.next()) |ai| {
        try ranged_only_anims.put(ai.*, {});
        if (ai.* < bs.animations.len) {
            for (bs.animations[ai.*].pairs) |pair| try all_poses.put(pair.pose, {});
        }
    }
    const ranged_anim_list = try sortedPoseList(arena, &ranged_only_anims);
    const ranged_art = if (ranged_anim_list.len > 0)
        try battle_art.decodeSectionArt(arena, raw, readU32(raw, 36), 0, .{
            .animation_indices = ranged_anim_list,
            .selected_poses_only = true,
            .axis_aligned_packet = true,
        })
    else
        null;

    const pose_ids = try sortedPoseList(arena, &all_poses);
    const out = try arena.alloc(UniteGraphicPose, pose_ids.len);
    for (pose_ids, out) |pid, *dst| {
        const packed_p = if (!react_poses.contains(pid) and ranged_art != null and ranged_art.?.poses[pid] != null)
            try atlas.packPose(ranged_art.?.poses[pid].?)
        else blk: {
            const bp = bs.poses[pid];
            const img = try area_art.RgbaImage.init(arena, bp.width, bp.height, .{ 0, 0, 0, 0 });
            @memcpy(std.mem.sliceAsBytes(img.pixels), bp.rgba);
            break :blk try atlas.packPose(.{ .image = img, .anchor_x = bp.anchor_x, .anchor_y = bp.anchor_y });
        };
        const want_pieces = if (req) |r| r.pieces.contains(pid) else false;
        dst.* = .{
            .id = pid,
            .sprite = packed_p,
            .pieces = if (want_pieces) blk: {
                const decoded = try battle_art.decodePosePieces(arena, raw, readU32(raw, 36), 0, pid, false);
                const pcs = try arena.alloc(battle_art.PackedPose, decoded.len);
                for (decoded, pcs) |dp, *pdst| pdst.* = try atlas.packPose(dp);
                break :blk pcs;
            } else null,
        };
    }
    return out;
}

fn deriveUnitePrimaryScripts(
    arena: std.mem.Allocator,
    u: battle_unites.UniteRecord,
    m: battle_unites.UniteMember,
) ![]const usize {
    if (u.record == 27 or u.record == 29) {
        if (std.mem.eql(u8, m.id, "pahn")) return &.{ 9, 10, 11, 13 };
        return &.{ 9, 10, 11 };
    }
    var list: std.ArrayList(usize) = .empty;
    for (m.programs) |pname| {
        if (std.mem.lastIndexOfScalar(u8, pname, '_')) |idx| {
            if (std.fmt.parseInt(usize, pname[idx + 1 ..], 10)) |script_id| {
                if (std.mem.indexOfScalar(usize, list.items, script_id) == null) {
                    try list.append(arena, script_id);
                }
            } else |_| {}
        }
    }
    if (list.items.len == 0) return &.{9};
    return list.toOwnedSlice(arena);
}

/// Build all 182 `unite_graphics` entries (110 `record = null` + 72 `record != null`)
/// directly from disc + `packet`.
pub fn buildUniteGraphics(
    arena: std.mem.Allocator,
    main_body: []const u8,
    templates: []const char_content.SourceTemplate,
    early_ids: []const []const u8,
    late_ids: []const []const u8,
    files: *battle_combat.DiscFileCache,
    packet: battle_enemy_specials.FullUnitesPacket,
    atlas: *battle_art.SpriteAtlas,
) ![]UniteGraphic {
    // 1. Read white palette & flash rows 1..3 from MAIN.EXE
    const pal_base: usize = @intCast(white_palette_va - main_base);
    var white_pal: [32]u16 = undefined;
    var flash_pals: [3][32]u16 = undefined;
    for (0..32) |i| {
        white_pal[i] = std.mem.readInt(u16, main_body[pal_base + i * 2 ..][0..2], .little);
    }
    for (0..3) |row| {
        const off = pal_base + 64 * (row + 1);
        for (0..32) |i| {
            flash_pals[row][i] = std.mem.readInt(u16, main_body[off + i * 2 ..][0..2], .little);
        }
    }

    // 2. Index packet programs & resources
    var progs = std.StringHashMap(battle_actor_ir.Program).init(arena);
    for (packet.programs.programs) |p| try progs.put(p.id, p);
    var res_map = std.StringHashMap(battle_actor_ir.AnimResource).init(arena);
    for (packet.animations.resources) |r| try res_map.put(r.id, r);

    var party_play = std.StringHashMap([]const u8).init(arena);
    var early_set = std.StringHashMap(void).init(arena);
    var opening_set = std.StringHashMap(void).init(arena);
    for (early_ids) |id| try early_set.put(id, {});
    for (late_ids) |id| try opening_set.put(id, {});
    for (templates) |tpl| {
        const sid = try items.stableId(arena, tpl.name.?);
        const path = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{tpl.sprite_file.?});
        try party_play.put(sid, path);
    }

    var enemy_loc = std.StringHashMap(ActorSectionLoc).init(arena);
    var enemy_19_set = std.StringHashMap(void).init(arena);
    var special_13_set = std.StringHashMap(void).init(arena);
    for (enemy_art_sources) |es| {
        const raw = try files.get(es.path);
        const sec = if (es.fixed_sec) |fs| fs else blk: {
            const dir = try battle_ground.areaDirectory(raw, area_base);
            const rec_off = try battle_ground.ptr(raw, dir.enemy_table + 4 * @as(usize, es.native_id.?), area_base);
            break :blk try battle_ground.ptr(raw, rec_off + 44, area_base);
        };
        const extent: ?usize = if (es.has_extent) try battle_ground.ptr(raw, sec + 8, area_base) else null;
        try enemy_loc.put(es.id, .{
            .id = es.id,
            .raw = raw,
            .section = sec,
            .base = area_base,
            .extent = extent,
            .is_special_13 = es.is_special_13,
            .has_special_white_hurt = es.has_special_white_hurt,
            .inclusive_anims_10_12 = es.inclusive_anims_10_12,
        });
        if (es.is_special_13) {
            try special_13_set.put(es.id, {});
        } else {
            try enemy_19_set.put(es.id, {});
        }
    }

    // 3. Walk IR programs to resolve exact white, trail, pieces, ordinary requirements for rec_null.
    var reqs = std.StringHashMap(PoseVariantsReq).init(arena);
    var visited = std.StringHashMap(void).init(arena);

    // Non-vm7 early_ids (46) & enemy_19
    for (packet.physical) |t| {
        if (t.id == .clone) {
            for (early_ids) |mid| if (!isVmOnlySeven(mid)) {
                try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, t.owner_program, mid, 0, false, false, true, true, true);
            };
        } else {
            for (t.members) |mid| if (early_set.contains(mid) and !isVmOnlySeven(mid)) {
                try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, t.owner_program, mid, 0, false, false, true, true, true);
            };
            for (early_ids) |rid| if (!isVmOnlySeven(rid)) {
                try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, t.recipient_program, rid, 0, false, false, true, false, true);
            };
            for (enemy_art_sources) |es| if (!es.is_special_13) {
                try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, t.recipient_program, es.id, 0, false, false, true, false, true);
            };
        }
        if (t.auxiliary) |aux| {
            if (early_set.contains(aux.resource) and !isVmOnlySeven(aux.resource)) {
                try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, aux.program, aux.resource, aux.animation, false, false, true, true, true);
            }
        }
    }

    // Counter defenders / parries / melee / cooperation
    const ctr = packet.counter;
    for (ctr.defenders) |d| {
        const is_vm7 = isVmOnlySeven(d.id);
        const ord = early_set.contains(d.id);
        if (!is_vm7) {
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, d.response_program, d.id, 0, true, false, true, true, ord);
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, d.strike_program, d.id, 0, true, false, true, true, ord);
        } else {
            // vm7: contribute ordinary from counter response/strike only
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, d.response_program, d.id, 0, false, false, true, false, ord);
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, d.strike_program, d.id, 0, false, false, true, false, ord);
        }
    }
    for (ctr.parries.defenders) |p| {
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, p.response_program, p.id, 0, true, false, true, true, true);
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, p.strike_program, p.id, 0, true, false, true, true, true);
        for (ctr.parries.attackers) |atk| {
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, p.hurt_program, atk.id, 0, !isVmOnlySeven(atk.id), false, true, false, true);
        }
    }
    for (ctr.parries.attackers) |atk| {
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, atk.attack_program, atk.id, 0, true, false, true, true, true);
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, atk.return_program, atk.id, 0, true, false, true, true, true);
    }
    for (ctr.enemies) |ce| {
        if (ce.attack_program) |ap| try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, ap, ce.id, 0, true, false, true, true, !special_13_set.contains(ce.id));
        if (ce.return_program) |rp| try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, rp, ce.id, 0, true, false, true, true, !special_13_set.contains(ce.id));
    }
    for (ctr.melee.enemies) |me| {
        const is_spec = special_13_set.contains(me.id);
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, me.attack_program, me.id, 0, true, false, true, true, !is_spec);
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, me.return_program, me.id, 0, true, false, true, true, !is_spec);
        if (!is_spec) {
            for (early_ids) |pid| if (!isVmOnlySeven(pid)) {
                try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, me.hurt_program, pid, 0, true, false, true, false, true);
            };
        } else if (enemy_loc.get(me.id).?.has_special_white_hurt) {
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, me.hurt_program, me.id, 0, true, false, true, false, false);
        }
        if (me.projectile) |pr| {
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, pr.child_program, me.id, pr.animation, true, true, true, true, !is_spec);
        }
        if (me.special) |sp| {
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, sp.attack_program, me.id, 0, true, false, true, true, true);
            if (!is_spec) {
                for (early_ids) |pid| if (!isVmOnlySeven(pid)) {
                    try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, sp.hurt_program, pid, 0, true, false, true, false, true);
                };
            }
        }
    }
    for (ctr.melee.party_reactions) |pr| {
        if (early_set.contains(pr.id)) {
            const wv = !isVmOnlySeven(pr.id);
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, pr.response_program, pr.id, 0, wv, false, true, false, true);
            if (pr.return_program) |rp| try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, rp, pr.id, 0, wv, false, true, false, true);
        }
    }
    {
        const coop = ctr.cooperation;
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, coop.fallback_program, coop.id, 0, true, false, true, true, true);
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, coop.approach_program, coop.id, 0, true, false, true, true, true);
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, coop.lift_program, coop.id, 0, true, false, true, true, true);
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, coop.launch_program, coop.id, 0, true, false, true, true, true);
    }

    // Ranged & party_melee attackers + dodges
    for ([2]battle_combat.AttackerFamily{ ctr.ranged, ctr.party_melee }) |fam| {
        for (fam.attackers) |atk| {
            const is_open = opening_set.contains(atk.id);
            const is_vm7 = isVmOnlySeven(atk.id);
            const wv = !is_open and !is_vm7;
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, atk.attack_program, atk.id, 0, wv, false, true, !is_open and !is_vm7, !is_open);
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, atk.return_program, atk.id, 0, wv, false, true, !is_open and !is_vm7, !is_open);
            if (!is_open and !is_vm7) {
                for (enemy_art_sources) |es| if (!es.is_special_13) {
                    try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, atk.hurt_program, es.id, 0, true, false, true, false, true);
                    try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, atk.critical_hurt_program, es.id, 0, true, false, true, false, true);
                };
            }
        }
        for (fam.dodges) |ddg| {
            if (enemy_loc.contains(ddg.id)) {
                const is_spec = enemy_loc.get(ddg.id).?.is_special_13;
                const allow_w = !is_spec or enemy_loc.get(ddg.id).?.has_special_white_hurt;
                try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, ddg.response_program, ddg.id, 0, allow_w, false, true, !is_spec, !is_spec);
            }
        }
    }

    // Enemy specials (magic, commander, orders, wave, area magic, regional)
    try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, packet.enemy_magic.owner_program, packet.enemy_magic.id, 0, true, false, true, true, true);
    for (early_ids) |pid| if (!isVmOnlySeven(pid)) {
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, packet.enemy_magic.recipient_program, pid, 0, true, false, true, false, true);
    };
    try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, packet.commander.order_program, packet.commander.id, 0, true, false, true, true, false);
    if (packet.commander.solo_program) |sp| try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, sp, packet.commander.id, 0, true, false, true, true, false);
    for (packet.group_orders) |go| {
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, go.order_program, go.id, 0, true, false, true, true, false);
        if (go.solo_program) |sp| try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, sp, go.id, 0, true, false, true, true, false);
    }
    try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, packet.enemy_wave.owner_program, packet.enemy_wave.id, 0, true, false, true, true, false);
    for (packet.enemy_area_magic) |am| {
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, am.owner_program, am.id, 0, true, false, true, true, false);
    }
    for (packet.enemy_regional) |er| {
        if (progs.contains(try std.fmt.allocPrint(arena, "melee/{s}/special", .{er.id}))) {
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, try std.fmt.allocPrint(arena, "melee/{s}/special", .{er.id}), er.id, 0, true, false, true, true, false);
        }
        if (progs.contains(try std.fmt.allocPrint(arena, "melee/{s}/special/owner", .{er.id}))) {
            try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, try std.fmt.allocPrint(arena, "melee/{s}/special/owner", .{er.id}), er.id, 0, true, false, true, true, false);
        }
    }
    // Special enemy white for sorcerer/siren/earth_golem/ninja_master
    if (enemy_loc.get("ninja_master") != null) {
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, "melee/ninja_master/special/recipient", "ninja_master", 0, true, false, true, false, false);
    }
    if (enemy_loc.get("siren") != null) {
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, "melee/siren/recipient_2", "siren", 0, true, false, true, false, false);
    }
    if (enemy_loc.get("earth_golem") != null) {
        try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, "melee/earth_golem/recipient", "earth_golem", 0, true, false, true, false, false);
    }

    // Unite programs -> trails for early non-vm7 (non-VM records use findTrailBindings later instead of blue_afterimages order)
    for (packet.unites) |u| {
        const is_non_vm = isNonVmTrackRecord(u.record);
        for (u.members) |m| {
            const is_vm7 = isVmOnlySeven(m.id);
            if (!is_non_vm) {
                for (m.programs) |mp| {
                    if (std.mem.eql(u8, mp, "gen/unite_9")) continue;
                    try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, mp, m.id, 0, u.record == 31, false, false, !is_vm7, false);
                }
            }
            if (u.return_program) |rp| {
                if (!is_vm7 and early_set.contains(m.id)) {
                    try walkProgramVariants(arena, &progs, &res_map, &reqs, &visited, rp, m.id, 0, false, false, false, true, false);
                }
            }
        }
    }
    // Explicit VM Unite adjustments matching canonical `export_unite_review`:
    // - Master-Pupil `hero/unite_11` gives `hero` white across all selected rec 31 poses [0,1,4..12], `kai` [0,1,4..11]
    // - Flash/Couple/Warriors `{liukan, fukien, kai, eileen, lepant, tengaar, hix}` trails & eileen/tengaar ranged white
    // - Lepant flash across `[0,1,4..11]`
    {
        const addReq = struct {
            fn get(a: std.mem.Allocator, rmap: *std.StringHashMap(PoseVariantsReq), k: []const u8) !*PoseVariantsReq {
                const g = try rmap.getOrPut(k);
                if (!g.found_existing) g.value_ptr.* = PoseVariantsReq.init(a);
                return g.value_ptr;
            }
        }.get;
        const hero_r = try addReq(arena, &reqs, "hero");
        for ([_]usize{ 0, 1, 4, 5, 6, 7, 8, 9, 10, 11, 12 }) |p| try hero_r.white.put(p, {});
        for ([_]usize{ 0, 1, 2, 4, 5, 6, 7, 8, 9 }) |p| try hero_r.ordinary.put(p, {});

        const kai_r = try addReq(arena, &reqs, "kai");
        for ([_]usize{ 0, 1, 4, 5, 6, 7, 8, 9, 10, 11 }) |p| try kai_r.white.put(p, {});
        try kai_r.trail.put(4, {});

        try (try addReq(arena, &reqs, "liukan")).trail.put(5, {});
        try (try addReq(arena, &reqs, "fukien")).trail.put(4, {});
        const eileen_r = try addReq(arena, &reqs, "eileen");
        try eileen_r.trail.put(0, {});
        try eileen_r.white.put(9, {});
        for ([_]usize{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 13 }) |p| try eileen_r.ordinary.put(p, {});

        const lepant_r = try addReq(arena, &reqs, "lepant");
        try lepant_r.trail.put(4, {});
        try lepant_r.white.put(1, {});
        try lepant_r.ordinary.put(2, {});
        for ([_]usize{ 0, 1, 4, 5, 6, 7, 8, 9, 10, 11 }) |p| try lepant_r.flash.put(p, {});

        // Non-VM unite trails via findTrailBindings (e.g. gen/sansuke pose 4 rather than anim-4 pose 0)
        for (packet.unites) |u| {
            if (!isNonVmTrackRecord(u.record)) continue;
            for (u.members) |m| {
                const raw_m = try files.get(party_play.get(m.id).?);
                const m_sec = readU32(raw_m, 36);
                const m_tab = readU32(raw_m, 32);
                const m_anims = try decodeVmAnimations(arena, raw_m, m_sec, 0);
                const ops9 = try battle_art.scriptAt(arena, raw_m, readU32(raw_m, m_tab + 9 * 4));
                const tb = try findTrailBindings(arena, m_anims, ops9, 0);
                const mr = try addReq(arena, &reqs, m.id);
                for (tb) |b| try mr.trail.put(b.pose, {});
            }
        }

        const tengaar_r = try addReq(arena, &reqs, "tengaar");
        try tengaar_r.trail.put(0, {});
        try tengaar_r.white.put(8, {});
        for ([_]usize{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 15 }) |p| try tengaar_r.ordinary.put(p, {});

        try (try addReq(arena, &reqs, "hix")).trail.put(4, {});
    }

    // Precompute shared cast ops & common return ops so ActorCache knows every valid selected animation.
    const cast_ops = try battle_art.scriptAt(arena, main_body, @intCast(cast_script_va - main_base));
    const ret_unite_ops = try battle_art.scriptAt(arena, main_body, @intCast(battle_unites.common_unite_return_va - main_base));
    const ret_fish_ops = try battle_art.scriptAt(arena, main_body, @intCast(battle_unites.common_fisherman_return_va - main_base));

    // 4. Cache decoded Art per actor ID so every rec_null and rec_nonnull pose is fast.
    const ActorCache = struct {
        raw: []const u8,
        section: usize,
        base: u32,
        extent: ?usize,
        selected_anims: []usize,
        incl_anims: []usize,
        axis: ?battle_art.SectionArt = null,
        inclusive: ?battle_art.SectionArt = null,
        white_art: ?battle_art.SectionArt = null,
        white_incl_art: ?battle_art.SectionArt = null,
        flash_arts: [3]?battle_art.SectionArt = .{ null, null, null },
        flash_incl_arts: [3]?battle_art.SectionArt = .{ null, null, null },
        axis_packed: std.AutoHashMap(usize, battle_art.PackedPose),
        incl_packed: std.AutoHashMap(usize, battle_art.PackedPose),
        white_packed: std.AutoHashMap(usize, battle_art.PackedPose),
        white_incl_packed: std.AutoHashMap(usize, battle_art.PackedPose),
        flash_packed: std.AutoHashMap(usize, [3]battle_art.PackedPose),
        flash_incl_packed: std.AutoHashMap(usize, [3]battle_art.PackedPose),
        trail_packed: std.AutoHashMap(usize, [8]battle_art.PackedPose),
        trail_incl_packed: std.AutoHashMap(usize, [8]battle_art.PackedPose),
        pieces_packed: std.AutoHashMap(usize, []battle_art.PackedPose),
    };
    var caches = std.StringHashMap(*ActorCache).init(arena);
    const getCache = struct {
        fn collectAnims(
            a: std.mem.Allocator,
            raw: []const u8,
            is_party: bool,
            ident: []const u8,
            rmap: *const std.StringHashMap(battle_actor_ir.AnimResource),
            pkt: battle_enemy_specials.FullUnitesPacket,
            c_ops: []const battle_art.ScriptOp,
            ru_ops: []const battle_art.ScriptOp,
            rf_ops: []const battle_art.ScriptOp,
            el: *const std.StringHashMap(ActorSectionLoc),
        ) !struct { selected: []usize, incl: []usize } {
            var aset = std.AutoHashMap(usize, void).init(a);
            try aset.put(0, {});
            if (rmap.get(ident)) |res| {
                for (res.clips) |c| try aset.put(c.id, {});
            } else {
                try aset.put(1, {});
            }
            if (is_party and rmap.contains(ident)) {
                for (c_ops) |op| if (op.op == 4 and op.args[0] >= 0) try aset.put(@intCast(op.args[0]), {});
                const tab = readU32(raw, 32);
                for ([2]usize{ 1, 4 }) |si| {
                    const ops = try battle_art.scriptAt(a, raw, readU32(raw, tab + si * 4));
                    for (ops) |op| if (op.op == 4 and op.args[0] >= 0) try aset.put(@intCast(op.args[0]), {});
                }
                for (pkt.unites) |u| {
                    for (u.members) |m| if (std.mem.eql(u8, m.id, ident)) {
                        for (try deriveUnitePrimaryScripts(a, u, m)) |si| {
                            const ops = try battle_art.scriptAt(a, raw, readU32(raw, tab + si * 4));
                            for (ops) |op| if (op.op == 4 and op.args[0] >= 0) try aset.put(@intCast(op.args[0]), {});
                        }
                        if (u.return_program != null) {
                            const rops = if (std.mem.eql(u8, u.return_program.?, "common/fisherman_return")) rf_ops else ru_ops;
                            for (rops) |op| if (op.op == 4 and op.args[0] >= 0) try aset.put(@intCast(op.args[0]), {});
                        }
                    };
                }
                if (std.mem.eql(u8, ident, "ronnie")) try aset.put(18, {});
            }
            const sel = try sortedPoseList(a, &aset);
            if (el.get(ident)) |loc| {
                if (loc.inclusive_anims_10_12) {
                    const incl_10_12 = try a.dupe(usize, &.{ 10, 11, 12 });
                    return .{ .selected = sel, .incl = incl_10_12 };
                }
            }
            return .{ .selected = sel, .incl = sel };
        }

        fn get(
            a: std.mem.Allocator,
            cmap: *std.StringHashMap(*ActorCache),
            fcache: *battle_combat.DiscFileCache,
            pp: *const std.StringHashMap([]const u8),
            el: *const std.StringHashMap(ActorSectionLoc),
            rmap: *const std.StringHashMap(battle_actor_ir.AnimResource),
            pkt: battle_enemy_specials.FullUnitesPacket,
            c_ops: []const battle_art.ScriptOp,
            ru_ops: []const battle_art.ScriptOp,
            rf_ops: []const battle_art.ScriptOp,
            ident: []const u8,
        ) !*ActorCache {
            if (cmap.get(ident)) |c| return c;
            const c = try a.create(ActorCache);
            if (pp.get(ident)) |path| {
                const raw = try fcache.get(path);
                const anims = try collectAnims(a, raw, true, ident, rmap, pkt, c_ops, ru_ops, rf_ops, el);
                c.* = .{
                    .raw = raw,
                    .section = readU32(raw, 36),
                    .base = 0,
                    .extent = null,
                    .selected_anims = anims.selected,
                    .incl_anims = anims.incl,
                    .axis_packed = std.AutoHashMap(usize, battle_art.PackedPose).init(a),
                    .incl_packed = std.AutoHashMap(usize, battle_art.PackedPose).init(a),
                    .white_packed = std.AutoHashMap(usize, battle_art.PackedPose).init(a),
                    .white_incl_packed = std.AutoHashMap(usize, battle_art.PackedPose).init(a),
                    .flash_packed = std.AutoHashMap(usize, [3]battle_art.PackedPose).init(a),
                    .flash_incl_packed = std.AutoHashMap(usize, [3]battle_art.PackedPose).init(a),
                    .trail_packed = std.AutoHashMap(usize, [8]battle_art.PackedPose).init(a),
                    .trail_incl_packed = std.AutoHashMap(usize, [8]battle_art.PackedPose).init(a),
                    .pieces_packed = std.AutoHashMap(usize, []battle_art.PackedPose).init(a),
                };
            } else if (el.get(ident)) |loc| {
                const anims = try collectAnims(a, loc.raw, false, ident, rmap, pkt, c_ops, ru_ops, rf_ops, el);
                c.* = .{
                    .raw = loc.raw,
                    .section = loc.section,
                    .base = loc.base,
                    .extent = loc.extent,
                    .selected_anims = anims.selected,
                    .incl_anims = anims.incl,
                    .axis_packed = std.AutoHashMap(usize, battle_art.PackedPose).init(a),
                    .incl_packed = std.AutoHashMap(usize, battle_art.PackedPose).init(a),
                    .white_packed = std.AutoHashMap(usize, battle_art.PackedPose).init(a),
                    .white_incl_packed = std.AutoHashMap(usize, battle_art.PackedPose).init(a),
                    .flash_packed = std.AutoHashMap(usize, [3]battle_art.PackedPose).init(a),
                    .flash_incl_packed = std.AutoHashMap(usize, [3]battle_art.PackedPose).init(a),
                    .trail_packed = std.AutoHashMap(usize, [8]battle_art.PackedPose).init(a),
                    .trail_incl_packed = std.AutoHashMap(usize, [8]battle_art.PackedPose).init(a),
                    .pieces_packed = std.AutoHashMap(usize, []battle_art.PackedPose).init(a),
                };
            } else {
                return error.MissingActorSource;
            }
            try cmap.put(ident, c);
            return c;
        }
    }.get;

    const getAxisPose = struct {
        fn get(a: std.mem.Allocator, ident: []const u8, ac: *ActorCache, at: *battle_art.SpriteAtlas, p: usize) !battle_art.PackedPose {
            if (ac.axis_packed.get(p)) |v| return v;
            if (ac.axis == null) {
                ac.axis = try decodeActorSection(a, ident, "axis", ac.raw, ac.section, ac.base, .{
                    .animation_indices = ac.selected_anims,
                    .selected_poses_only = true,
                    .axis_aligned_packet = true,
                    .animation_table_end = ac.extent,
                });
            }
            const pk = try at.packPose(ac.axis.?.poses[p].?);
            try ac.axis_packed.put(p, pk);
            return pk;
        }
    }.get;

    const getInclPose = struct {
        fn get(a: std.mem.Allocator, ident: []const u8, ac: *ActorCache, at: *battle_art.SpriteAtlas, p: usize) !battle_art.PackedPose {
            if (ac.incl_packed.get(p)) |v| return v;
            if (ac.inclusive == null) {
                ac.inclusive = try decodeActorSection(a, ident, "incl", ac.raw, ac.section, ac.base, .{
                    .animation_indices = ac.incl_anims,
                    .selected_poses_only = true,
                    .axis_aligned_packet = false,
                    .animation_table_end = ac.extent,
                });
            }
            const pk = try at.packPose(ac.inclusive.?.poses[p].?);
            try ac.incl_packed.put(p, pk);
            return pk;
        }
    }.get;

    const getWhitePose = struct {
        fn get(a: std.mem.Allocator, ident: []const u8, ac: *ActorCache, at: *battle_art.SpriteAtlas, wp: [32]u16, p: usize, axis_aligned: bool) !battle_art.PackedPose {
            const pmap = if (axis_aligned) &ac.white_packed else &ac.white_incl_packed;
            if (pmap.get(p)) |v| return v;
            const art_slot = if (axis_aligned) &ac.white_art else &ac.white_incl_art;
            if (art_slot.* == null) {
                art_slot.* = try decodeActorSection(a, ident, "white", ac.raw, ac.section, ac.base, .{
                    .animation_indices = ac.selected_anims,
                    .selected_poses_only = true,
                    .axis_aligned_packet = axis_aligned,
                    .palette_override = wp,
                    .animation_table_end = ac.extent,
                });
            }
            const pk = try at.packPose(art_slot.*.?.poses[p].?);
            try pmap.put(p, pk);
            return pk;
        }
    }.get;

    const getFlashPose = struct {
        fn get(a: std.mem.Allocator, ident: []const u8, ac: *ActorCache, at: *battle_art.SpriteAtlas, fp: [3][32]u16, p: usize, axis_aligned: bool) ![3]battle_art.PackedPose {
            const pmap = if (axis_aligned) &ac.flash_packed else &ac.flash_incl_packed;
            if (pmap.get(p)) |v| return v;
            const arts_slot = if (axis_aligned) &ac.flash_arts else &ac.flash_incl_arts;
            var out: [3]battle_art.PackedPose = undefined;
            for (0..3) |ri| {
                if (arts_slot[ri] == null) {
                    arts_slot[ri] = try decodeActorSection(a, ident, "flash", ac.raw, ac.section, ac.base, .{
                        .animation_indices = ac.selected_anims,
                        .selected_poses_only = true,
                        .axis_aligned_packet = axis_aligned,
                        .palette_override = fp[ri],
                        .animation_table_end = ac.extent,
                    });
                }
                out[ri] = try at.packPose(arts_slot[ri].?.poses[p].?);
            }
            try pmap.put(p, out);
            return out;
        }
    }.get;

    const getTrailPose = struct {
        fn get(a: std.mem.Allocator, ident: []const u8, ac: *ActorCache, at: *battle_art.SpriteAtlas, p: usize, incl: bool) ![8]battle_art.PackedPose {
            const tmap = if (incl) &ac.trail_incl_packed else &ac.trail_packed;
            if (tmap.get(p)) |v| return v;
            const dec = if (incl) blk: {
                if (ac.inclusive == null) {
                    ac.inclusive = try decodeActorSection(a, ident, "trail_incl", ac.raw, ac.section, ac.base, .{
                        .animation_indices = ac.incl_anims,
                        .selected_poses_only = true,
                        .axis_aligned_packet = false,
                        .animation_table_end = ac.extent,
                    });
                }
                break :blk ac.inclusive.?.poses[p].?;
            } else blk: {
                if (ac.axis == null) {
                    ac.axis = try decodeActorSection(a, ident, "trail_axis", ac.raw, ac.section, ac.base, .{
                        .animation_indices = ac.selected_anims,
                        .selected_poses_only = true,
                        .axis_aligned_packet = true,
                        .animation_table_end = ac.extent,
                    });
                }
                break :blk ac.axis.?.poses[p].?;
            };
            const tr = try exportBluePoses(a, dec, at);
            try tmap.put(p, tr);
            return tr;
        }
    }.get;

    const getPieces = struct {
        fn get(a: std.mem.Allocator, ac: *ActorCache, at: *battle_art.SpriteAtlas, p: usize) ![]battle_art.PackedPose {
            if (ac.pieces_packed.get(p)) |v| return v;
            const decoded = try battle_art.decodePosePieces(a, ac.raw, ac.section, ac.base, p, false);
            const out = try a.alloc(battle_art.PackedPose, decoded.len);
            for (decoded, out) |dp, *dst| dst.* = try at.packPose(dp);
            try ac.pieces_packed.put(p, out);
            return out;
        }
    }.get;

    // 5. Build all 110 rec_null entries + all 72 rec_nonnull entries
    var ug_list: std.ArrayList(UniteGraphic) = .empty;

    var rec_null_ids: std.ArrayList([]const u8) = .empty;
    for (early_ids) |id| try rec_null_ids.append(arena, id);
    for (late_ids) |id| try rec_null_ids.append(arena, id);
    for (enemy_art_sources) |es| try rec_null_ids.append(arena, es.id);
    std.mem.sort([]const u8, rec_null_ids.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);

    for (rec_null_ids.items) |ident| {
        const ac = try getCache(arena, &caches, files, &party_play, &enemy_loc, &res_map, packet, cast_ops, ret_unite_ops, ret_fish_ops, ident);
        const r = reqs.getPtr(ident);
        if (opening_set.contains(ident)) {
            const open_poses = try buildOpeningReactionPoses(arena, ac.raw, ident, packet, &progs, if (r) |rp| rp else null, atlas);
            try ug_list.append(arena, .{ .id = ident, .record = null, .poses = open_poses });
            continue;
        }

        const pose_ids: []usize = blk: {
            var pset = std.AutoHashMap(usize, void).init(arena);
            const res = res_map.get(ident) orelse return error.MissingResourceForGraphic;
            for (res.clips) |c| for (c.frames) |f| try pset.put(f.pose, {});
            if (hasCastPlus14Override(ident)) {
                var aset = std.AutoHashMap(usize, void).init(arena);
                for (cast_ops) |op| if (op.op == 4 and op.args[0] >= 0) try aset.put(@intCast(op.args[0]), {});
                const tab = readU32(ac.raw, 32);
                for ([2]usize{ 1, 4 }) |slot| {
                    const ops = try battle_art.scriptAt(arena, ac.raw, readU32(ac.raw, tab + slot * 4));
                    for (ops) |op| if (op.op == 4 and op.args[0] >= 0) try aset.put(@intCast(op.args[0]), {});
                }
                const al = try sortedPoseList(arena, &aset);
                if (ac.axis == null) {
                    ac.axis = try battle_art.decodeSectionArt(arena, ac.raw, ac.section, ac.base, .{
                        .animation_indices = ac.selected_anims,
                        .selected_poses_only = true,
                        .axis_aligned_packet = true,
                        .animation_table_end = ac.extent,
                    });
                }
                for (al) |ai| {
                    if (ai < ac.axis.?.animations.len) {
                        for (ac.axis.?.animations[ai]) |pair| try pset.put(pair.pose, {});
                    }
                }
            }
            break :blk try sortedPoseList(arena, &pset);
        };

        const has_ordinary_set = (early_set.contains(ident) or enemy_19_set.contains(ident));
        const clip3_only: std.AutoHashMap(usize, void) = blk: {
            var non_c3 = std.AutoHashMap(usize, void).init(arena);
            var only_c3 = std.AutoHashMap(usize, void).init(arena);
            if (res_map.get(ident)) |res| {
                for (res.clips) |c| if (c.id != 3) for (c.frames) |f| try non_c3.put(f.pose, {});
                for (res.clips) |c| if (c.id == 3) for (c.frames) |f| {
                    if (!non_c3.contains(f.pose)) try only_c3.put(f.pose, {});
                };
            }
            break :blk only_c3;
        };

        const eloc = enemy_loc.get(ident);
        const ivy_incl_poses: std.AutoHashMap(usize, void) = blk: {
            var s = std.AutoHashMap(usize, void).init(arena);
            if (eloc != null and eloc.?.inclusive_anims_10_12) {
                const res = res_map.get(ident).?;
                for (res.clips) |c| if (c.id == 10 or c.id == 11 or c.id == 12) for (c.frames) |f| try s.put(f.pose, {});
            }
            break :blk s;
        };

        const vm_only_poses: std.AutoHashMap(usize, void) = blk: {
            var s = std.AutoHashMap(usize, void).init(arena);
            if (hasInclusiveVmSprite(ident)) {
                if (ac.inclusive == null) {
                    ac.inclusive = try battle_art.decodeSectionArt(arena, ac.raw, ac.section, ac.base, .{
                        .animation_indices = ac.incl_anims,
                        .selected_poses_only = true,
                        .axis_aligned_packet = false,
                        .animation_table_end = ac.extent,
                    });
                }
                const inc_anims = ac.inclusive.?.animations;
                if (0 < inc_anims.len) {
                    for (inc_anims[0]) |pair| try s.put(pair.pose, {});
                }
                for (cast_ops) |op| if (op.op == 4 and op.args[0] >= 0) {
                    const ai: usize = @intCast(op.args[0]);
                    if (ai < inc_anims.len) for (inc_anims[ai]) |pair| try s.put(pair.pose, {});
                };
                const tab = readU32(ac.raw, 32);
                for ([2]usize{ 1, 4 }) |si| {
                    const ops = try battle_art.scriptAt(arena, ac.raw, readU32(ac.raw, tab + si * 4));
                    for (ops) |op| if (op.op == 4 and op.args[0] >= 0) {
                        const ai: usize = @intCast(op.args[0]);
                        if (ai < inc_anims.len) for (inc_anims[ai]) |pair| try s.put(pair.pose, {});
                    };
                }
                for (packet.unites) |u| {
                    for (u.members) |m| if (std.mem.eql(u8, m.id, ident)) {
                        for (try deriveUnitePrimaryScripts(arena, u, m)) |sc_idx| {
                            const ops = try battle_art.scriptAt(arena, ac.raw, readU32(ac.raw, tab + sc_idx * 4));
                            for (ops) |op| if (op.op == 4 and op.args[0] >= 0) {
                                const ai: usize = @intCast(op.args[0]);
                                if (ai < inc_anims.len) for (inc_anims[ai]) |pair| try s.put(pair.pose, {});
                            };
                        }
                        if (u.return_program) |rp| {
                            const rops = if (std.mem.eql(u8, rp, "common/fisherman_return")) ret_fish_ops else ret_unite_ops;
                            for (rops) |op| if (op.op == 4 and op.args[0] >= 0) {
                                const ai: usize = @intCast(op.args[0]);
                                if (ai < inc_anims.len) for (inc_anims[ai]) |pair| try s.put(pair.pose, {});
                            };
                        }
                    };
                }
            }
            break :blk s;
        };

        const poses = try arena.alloc(UniteGraphicPose, pose_ids.len);
        for (pose_ids, poses) |pid, *dst| {
            const use_incl = ivy_incl_poses.contains(pid) or vm_only_poses.contains(pid);
            const sp = if (use_incl)
                try getInclPose(arena, ident, ac, atlas, pid)
            else
                try getAxisPose(arena, ident, ac, atlas, pid);

            const ord: ?battle_art.PackedPose = if (has_ordinary_set) blk: {
                if (hasCastPlus14Override(ident)) {
                    if (r != null and r.?.ordinary.contains(pid)) break :blk try getAxisPose(arena, ident, ac, atlas, pid);
                    break :blk null;
                }
                if (clip3_only.contains(pid)) break :blk null;
                break :blk try getAxisPose(arena, ident, ac, atlas, pid);
            } else null;

            const wh: ?battle_art.PackedPose = if (r != null and r.?.white.contains(pid))
                try getWhitePose(arena, ident, ac, atlas, white_pal, pid, true)
            else
                null;

            const fl: ?[3]battle_art.PackedPose = if (r != null and r.?.flash.contains(pid))
                try getFlashPose(arena, ident, ac, atlas, flash_pals, pid, !use_incl)
            else
                null;

            const tr: ?[8]battle_art.PackedPose = if (r != null and r.?.trail.contains(pid))
                try getTrailPose(arena, ident, ac, atlas, pid, use_incl)
            else
                null;

            const pcs: ?[]battle_art.PackedPose = if (r != null and r.?.pieces.contains(pid))
                try getPieces(arena, ac, atlas, pid)
            else
                null;

            dst.* = .{
                .id = pid,
                .sprite = sp,
                .ordinary = ord,
                .white = wh,
                .flash = fl,
                .trail = tr,
                .pieces = pcs,
            };
        }
        try ug_list.append(arena, .{ .id = ident, .record = null, .poses = poses });
    }

    // 6. All 72 rec_nonnull entries (`packet.unites` except `{0, 1, 10, 15, 16, 31}`)
    for (packet.unites) |u| {
        if (isRecNonnullExcluded(u.record)) continue;
        for (u.members, 0..) |m, mi| {
            const ident = m.id;
            const ac = try getCache(arena, &caches, files, &party_play, &enemy_loc, &res_map, packet, cast_ops, ret_unite_ops, ret_fish_ops, ident);
            const is_ax_nonnull = std.mem.eql(u8, ident, "humphrey") or std.mem.eql(u8, ident, "sonya");
            const use_incl = !is_ax_nonnull;
            if (is_ax_nonnull and ac.axis == null) {
                ac.axis = try decodeActorSection(arena, ident, "rec_nonnull", ac.raw, ac.section, ac.base, .{
                    .animation_indices = ac.selected_anims,
                    .selected_poses_only = true,
                    .axis_aligned_packet = true,
                    .animation_table_end = ac.extent,
                });
            }
            const tab = readU32(ac.raw, 32);
            const prim_scripts = try deriveUnitePrimaryScripts(arena, u, m);

            // Detect white (`krin` rec 6 except pose 10, `varkas` rec 17), flash (`lepant`), and trail across unite scripts
            const vm_anims = try decodeVmAnimations(arena, ac.raw, ac.section, ac.base);
            const has_white = (u.record == 6 and std.mem.eql(u8, ident, "krin")) or (u.record == 17 and std.mem.eql(u8, ident, "varkas"));
            const has_flash = std.mem.eql(u8, ident, "lepant");
            var trail_pose_set = std.AutoHashMap(usize, void).init(arena);
            for (prim_scripts) |si| {
                const ops = try battle_art.scriptAt(arena, ac.raw, readU32(ac.raw, tab + si * 4));
                var saw_trail_sig = false;
                for (ops) |op| {
                    if (op.op == 35 and op.args.len >= 2 and op.args[0] == 0 and op.args[1] == 4) saw_trail_sig = true;
                }
                if (saw_trail_sig) {
                    const init_a: usize = if (u.record == 27 and std.mem.eql(u8, ident, "ronnie") and si == 11) 18 else 0;
                    const tbinds = try findTrailBindings(arena, vm_anims, ops, init_a);
                    for (tbinds) |tb| try trail_pose_set.put(tb.pose, {});
                }
            }

            // Collect exact `rec_nonnull` poses via unites IR programs + ranged arrow/special non-clip3 resources
            var pset = std.AutoHashMap(usize, void).init(arena);
            const addIrProgPoses = struct {
                fn run(
                    self_fn: *const anyopaque,
                    pr_map: *const std.StringHashMap(battle_actor_ir.Program),
                    rs_map: *const std.StringHashMap(battle_actor_ir.AnimResource),
                    sv: *std.StringHashMap(void),
                    a_inst: std.mem.Allocator,
                    pname: []const u8,
                    res_name: []const u8,
                    ps: *std.AutoHashMap(usize, void),
                ) !void {
                    _ = self_fn;
                    const key = try std.fmt.allocPrint(a_inst, "{s}|{s}", .{ pname, res_name });
                    if (sv.contains(key)) return;
                    try sv.put(key, {});
                    const pg = pr_map.get(pname) orelse return;
                    const rs = rs_map.get(res_name) orelse return;
                    if (rs.clips.len > 0) {
                        for (rs.clips) |c| if (c.id == 0) for (c.frames) |f| try ps.put(f.pose, {});
                    }
                    for (pg.instructions) |inst| {
                        if (inst != .command) continue;
                        switch (inst.command) {
                            .animation => |a| for (rs.clips) |c| if (c.id == @as(u16, @intCast(a))) for (c.frames) |f| try ps.put(f.pose, {}),
                            .child => |ch| {
                                if (std.mem.eql(u8, ch.resource, res_name)) {
                                    for (rs.clips) |c| if (c.id == @as(u16, @intCast(ch.animation))) for (c.frames) |f| try ps.put(f.pose, {});
                                }
                            },
                            else => {},
                        }
                    }
                }
            }.run;
            var sv = std.StringHashMap(void).init(arena);
            if (m.entry_program) |ep| {
                try addIrProgPoses(&addIrProgPoses, &progs, &res_map, &sv, arena, ep, ident, &pset);
            } else {
                for (m.programs) |mp| try addIrProgPoses(&addIrProgPoses, &progs, &res_map, &sv, arena, mp, ident, &pset);
            }
            if (m.loop_program) |lp| try addIrProgPoses(&addIrProgPoses, &progs, &res_map, &sv, arena, lp, ident, &pset);
            if (u.return_program) |rp| try addIrProgPoses(&addIrProgPoses, &progs, &res_map, &sv, arena, rp, ident, &pset);
            if (u.transition) |tr| {
                for (tr.dispatches) |d| if (d.member == @as(u32, @intCast(mi))) {
                    try addIrProgPoses(&addIrProgPoses, &progs, &res_map, &sv, arena, d.program, ident, &pset);
                };
            }
            if (u.record == 2 or u.record == 19 or u.record == 20) {
                for (packet.counter.ranged.attackers) |ratk| if (std.mem.eql(u8, ratk.id, ident)) {
                    try addIrProgPoses(&addIrProgPoses, &progs, &res_map, &sv, arena, ratk.attack_program, ident, &pset);
                };
            }
            if (u.record == 14 or u.record == 27 or u.record == 29) {
                if (res_map.get(ident)) |res| {
                    for (res.clips) |c| {
                        // Exclude KO/revival clips (3, and 2 except pahn where beat_entry/unite_10 includes clip 2)
                        // and ranged-only clips (17, 20, 21 on juppo/meg) added outside unite_review.
                        if (c.id == 3 or (c.id == 2 and !std.mem.eql(u8, ident, "pahn")) or c.id == 17 or c.id == 20 or c.id == 21) continue;
                        for (c.frames) |f| try pset.put(f.pose, {});
                    }
                }
            }
            const pids = try sortedPoseList(arena, &pset);
            const poses = try arena.alloc(UniteGraphicPose, pids.len);
            for (pids, poses) |pid, *dst| {
                dst.* = .{
                    .id = pid,
                    .sprite = if (use_incl)
                        try getInclPose(arena, ident, ac, atlas, pid)
                    else
                        try getAxisPose(arena, ident, ac, atlas, pid),
                    .white = if (has_white and !(u.record == 6 and pid == 10)) try getWhitePose(arena, ident, ac, atlas, white_pal, pid, false) else null,
                    .flash = if (has_flash) try getFlashPose(arena, ident, ac, atlas, flash_pals, pid, false) else null,
                    .trail = if (trail_pose_set.contains(pid)) try getTrailPose(arena, ident, ac, atlas, pid, use_incl) else null,
                };
            }
            try ug_list.append(arena, .{ .id = ident, .record = u.record, .poses = poses });
        }
    }

    return ug_list.toOwnedSlice(arena);
}

test "repackAtlas deduplicates identical bitmaps and crops tightly" {
    const gpa = std.testing.allocator;
    var src = try battle_art.SpriteAtlas.init(gpa, 128, 128);
    defer src.deinit();

    var im_a = try area_art.RgbaImage.init(gpa, 16, 16, .{ 10, 20, 30, 255 });
    defer im_a.deinit(gpa);
    var im_b = try area_art.RgbaImage.init(gpa, 16, 16, .{ 40, 50, 60, 255 });
    defer im_b.deinit(gpa);

    var p1 = try src.packPose(.{ .image = im_a, .anchor_x = 1, .anchor_y = 2 });
    var p2 = try src.packPose(.{ .image = im_a, .anchor_x = 3, .anchor_y = 4 });
    var p3 = try src.packPose(.{ .image = im_b, .anchor_x = 5, .anchor_y = 6 });

    var ptrs = [_]*battle_art.PackedPose{ &p1, &p2, &p3 };
    var dst = try repackAtlas(gpa, &src, &ptrs);
    defer dst.deinit();

    try std.testing.expectEqual(p1.rect, p2.rect);
    try std.testing.expect(!std.meta.eql(p1.rect, p3.rect));
    const cropped = dst.shelf.croppedPixels();
    try std.testing.expectEqual(@as(u32, 4096), cropped.width);
    try std.testing.expectEqual(@as(u32, 17), cropped.height);
    try std.testing.expectEqual(@as(u32, 34), dst.shelf.x);
}

test "UniteGraphicPose serializes to ZON with typed optionals" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const p = battle_art.PackedPose{ .rect = .{ .x = 0, .y = 0, .w = 32, .h = 64 }, .anchor_x = 12, .anchor_y = 40 };
    const pose = UniteGraphicPose{ .id = 4, .sprite = p, .white = p };
    const serialized = try zon.stringifyAlloc(a, pose);
    try std.testing.expect(std.mem.indexOf(u8, serialized, ".white =") != null);
    try std.testing.expect(std.mem.indexOf(u8, serialized, ".ordinary = null") != null);
}
