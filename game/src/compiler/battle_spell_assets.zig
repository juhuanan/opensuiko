//! Native Phase 2C-1 Spell Scene Assets & Reaction Compiler:
//! Decodes all BATTLE.BIN spell section entries/pieces, status icons & anchors,
//! needle burst, enemy magic art, 141 hurt poses (A_DATA + counter/special +
//! VA2 + route/disc + toran_intruder + 7 support party), physical white poses,
//! all 11 unite impacts, all 42 unite reactions, and the 3 unite scenes
//! (beauty, flash, warriors), packing into `spell_effects.png` and `spells.zon`.
//!
//! Python reference oracles:
//!   kit/tools/export_spell_scenes.py
//!   kit/tools/battle_status_art.py
//!   kit/tools/export_enemy_magic.py
//!   kit/tools/unite_reaction_assets.py
//!   kit/tools/unite_scene_{beauty,flash,warriors}.py
//!   kit/tools/export_va2_battle.py / kit/tools/export_route_battles.py
const std = @import("std");
const area_art = @import("area_art.zig");
const battle_art = @import("battle_art.zig");
const battle_combat = @import("battle_combat_actors.zig");
const battle_enemy_specials = @import("battle_enemy_specials.zig");
const battle_ground = @import("battle_ground.zig");
const char_content = @import("character_content");
const item_tables = @import("item_tables.zig");
const items = @import("items.zig");
const png = @import("rgba_png.zig");
const banks = @import("battle_spells/banks.zig");
const atlas = @import("battle_spells/atlas.zig");
const SpellAtlasPacker = atlas.SpellAtlasPacker;
const spell_resources = @import("spell_resources.zig");
const spell_scenes = @import("battle_spell_scenes.zig");
const Image = @import("battle_spells/mips.zig").Image;
const packet = @import("battle_spells/packet.zig");
const zon_fmt = @import("zon_fmt.zig");

const main_base = items.main_base;
const area_base = battle_ground.area_base;
const battle_bin_base = battle_combat.battle_bin_base;
const white_palette_va: u32 = 0x8016B8A8;
const unites = @import("battle_spells/unites.zig");

pub const HurtEnemySource = struct {
    id: []const u8,
    path: []const u8,
    base: u32,
    rec_off: usize,
    anim_indices: ?[]const usize = null,
    va2_single_frame: bool = false,
};

fn readU16(data: []const u8, off: usize) u16 {
    return std.mem.readInt(u16, data[off..][0..2], .little);
}

fn readU32(data: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

pub fn reactionPalettes(main_body: []const u8, rows: [3]usize) [3][32]u16 {
    var out: [3][32]u16 = undefined;
    const base_off: usize = @intCast(white_palette_va - main_base);
    for (rows, 0..) |r, ri| {
        const off = base_off + 64 * r;
        for (0..32) |i| {
            out[ri][i] = readU16(main_body, off + i * 2);
        }
    }
    return out;
}

pub fn whitePalette(main_body: []const u8) [32]u16 {
    var out: [32]u16 = undefined;
    const base_off: usize = @intCast(white_palette_va - main_base);
    for (0..32) |i| out[i] = readU16(main_body, base_off + i * 2);
    return out;
}

const InitialEnemySpec = struct {
    id: []const u8,
    path: []const u8,
    native_id: ?u8 = null,
    fixed_rec: ?usize = null,
    anim_indices: ?[]const usize = null,
};

const a_data_path = "DATA/01_AREA.A/A_DATA.BIN";

const initial_32_enemies = [_]InitialEnemySpec{
    // 5 A_DATA enemies (matching `ENEMY_IDS` dict order in Python)
    .{ .id = "bonbon", .path = a_data_path, .native_id = 1 },
    .{ .id = "wild_boar", .path = a_data_path, .native_id = 4 },
    .{ .id = "crow", .path = a_data_path, .native_id = 3 },
    .{ .id = "red_soldier_ant", .path = a_data_path, .native_id = 5 },
    .{ .id = "mosquito", .path = a_data_path, .native_id = 2 },
    // 27 counter / special / regional enemies (recipient_resources order)
    .{ .id = "killer_rabbit", .path = "DATA/02_AREA.B/B_DATA.BIN", .native_id = 1 },
    .{ .id = "flying_squirrel", .path = "DATA/02_AREA.B/B_DATA.BIN", .native_id = 2 },
    .{ .id = "beast_commander", .path = "DATA/02_AREA.B/B_DATA.BIN", .native_id = 3 },
    .{ .id = "roc", .path = "DATA/02_AREA.B/B_DATA.BIN", .native_id = 4 },
    .{ .id = "kobold_type_1", .path = "DATA/06_AREA.C/C_DATA.BIN", .native_id = 1 },
    .{ .id = "kobold_type_2", .path = "DATA/06_AREA.C/C_DATA.BIN", .native_id = 2 },
    .{ .id = "kobold_type_3", .path = "DATA/06_AREA.C/C_DATA.BIN", .native_id = 3 },
    .{ .id = "strong_arm", .path = "DATA/06_AREA.C/C_DATA.BIN", .native_id = 4 },
    .{ .id = "holly_fairy", .path = "DATA/07_AREA.D/D_DATA.BIN", .native_id = 1 },
    .{ .id = "mad_ivy", .path = "DATA/07_AREA.D/D_DATA.BIN", .native_id = 2 },
    .{ .id = "creeper", .path = "DATA/07_AREA.D/D_DATA.BIN", .native_id = 3 },
    .{ .id = "whip_wolf", .path = "DATA/08_AREA.E/E_DATA.BIN", .native_id = 1 },
    .{ .id = "sorcerer", .path = "DATA/08_AREA.E/E_DATA.BIN", .native_id = 2 },
    .{ .id = "hell_hound", .path = "DATA/08_AREA.E/E_DATA.BIN", .native_id = 3 },
    .{ .id = "grave_master", .path = "DATA/08_AREA.E/E_DATA.BIN", .native_id = 4 },
    .{ .id = "ivy", .path = "DATA/09_AREA.F/F_DATA.BIN", .native_id = 1 },
    .{ .id = "shadow_man", .path = "DATA/09_AREA.F/F_DATA.BIN", .native_id = 2 },
    .{ .id = "mirage_f", .path = "DATA/09_AREA.F/F_DATA.BIN", .native_id = 3 },
    .{ .id = "dagon", .path = "DATA/10_AREA.G/G_DATA.BIN", .native_id = 1 },
    .{ .id = "grizzly_bear", .path = "DATA/10_AREA.G/G_DATA.BIN", .native_id = 2 },
    .{ .id = "siren", .path = "DATA/10_AREA.G/G_DATA.BIN", .native_id = 3 },
    .{ .id = "rabbit_bird", .path = "DATA/11_AREA.H/H_DATA.BIN", .native_id = 1 },
    .{ .id = "mirage_h", .path = "DATA/11_AREA.H/H_DATA.BIN", .native_id = 2 },
    .{ .id = "earth_golem", .path = "DATA/11_AREA.H/H_DATA.BIN", .native_id = 3 },
    .{ .id = "ninja_master", .path = "DATA/15_AREA.Z/Z_DATA.BIN", .native_id = 1 },
    .{ .id = "simurgh", .path = "DATA/15_AREA.Z/Z_DATA.BIN", .native_id = 2 },
    .{ .id = "orc", .path = "DATA/15_AREA.Z/Z_DATA.BIN", .native_id = 3 },
};

const IdleFlashDeferred = struct {
    hurt_index: usize,
    raw: []const u8,
    section_off: usize,
    atab_off: usize,
    base: u32,
    anim_indices: ?[]const usize,
    anim0: []const battle_art.AnimPair,
    anim0_flags: u8,
};

fn routeKnockoutTicks(
    arena: std.mem.Allocator,
    raw: []const u8,
    atab_off: usize,
    base: u32,
    animations: []const []const battle_art.AnimPair,
) !u16 {
    if (atab_off + 32 > raw.len) return 12;
    const raw_ptr = readU32(raw, atab_off + 7 * 4);
    if (raw_ptr < base) return 12;
    const off: usize = @intCast(raw_ptr - base);
    const ops = battle_art.scriptAt(arena, raw, off) catch return 12;
    defer {
        for (ops) |o| arena.free(o.args);
        arena.free(ops);
    }
    var total: i32 = 0;
    var selected: i32 = 3;
    for (ops) |op_item| {
        if (op_item.op == 4 and op_item.args.len > 0) {
            selected = op_item.args[0];
        } else if (op_item.op == 5 and selected >= 0 and @as(usize, @intCast(selected)) < animations.len) {
            for (animations[@intCast(selected)]) |fr| {
                total += if (fr.ticks == 0) 256 else @as(i32, fr.ticks);
            }
        } else if (op_item.op == 3 and op_item.args.len > 0) {
            total += op_item.args[0];
        } else if (op_item.op == 23 and op_item.args.len >= 2) {
            total += op_item.args[1];
        } else if (op_item.op == 30) {
            total += 1;
        }
    }
    return @intCast(@max(@as(i32, 3), total));
}

fn buildEnemyHurtPose(
    arena: std.mem.Allocator,
    packer: *SpellAtlasPacker,
    raw: []const u8,
    id: []const u8,
    base: u32,
    rec_off: usize,
    anim_indices: ?[]const usize,
    flash_pals: [3][32]u16,
    white_pal: [32]u16,
    shock_pals: [3][32]u16,
    ko_last_frame: bool,
    defer_idle_flash: bool,
    deferred_list: ?*std.ArrayList(IdleFlashDeferred),
    hurt_list: *std.ArrayList(packet.HurtPose),
) !void {
    const atab_off: usize = @intCast(readU32(raw, rec_off + 40) - base);
    const sec_off: usize = @intCast(readU32(raw, rec_off + 44) - base);
    const poses_art = try battle_art.decodeEnemyArtOpts(arena, raw, sec_off, atab_off, base, anim_indices, false);
    if (poses_art.animations[1].len == 0 or poses_art.animations[3].len == 0) return error.MissingHurtOrKnockoutTrack;

    const hurt_idx = poses_art.animations[1][0].pose;
    const idle_idx = poses_art.animations[0][0].pose;
    const ko_idx = if (ko_last_frame)
        poses_art.animations[3][poses_art.animations[3].len - 1].pose
    else
        poses_art.animations[3][0].pose;

    const et_off: usize = @intCast(readU32(raw, sec_off + 16) - base);
    const ft_off: usize = @intCast(readU32(raw, sec_off + 20) - base);
    const hurt_off: usize = @intCast(readU32(raw, et_off + 4 * hurt_idx) - base);
    const idle_off: usize = @intCast(readU32(raw, et_off + 4 * idle_idx) - base);
    const anim0_off: usize = @intCast(readU32(raw, ft_off + 0) - base);
    const anim0_flags = raw[anim0_off + 1];

    const center: [2]i16 = .{
        @as(i16, @intCast(raw[hurt_off + 2] / 2)) - (@as(i16, raw[hurt_off + 4]) - @as(i16, raw[hurt_off + 8])),
        @as(i16, @intCast(raw[hurt_off + 3] / 2)) - (@as(i16, raw[hurt_off + 5]) - @as(i16, raw[hurt_off + 9])),
    };
    const idle_center: [2]i16 = .{
        @as(i16, @intCast(raw[idle_off + 2] / 2)) - (@as(i16, raw[idle_off + 4]) - @as(i16, raw[idle_off + 8])),
        @as(i16, @intCast(raw[idle_off + 3] / 2)) - (@as(i16, raw[idle_off + 5]) - @as(i16, raw[idle_off + 9])),
    };
    const raw_att_x: i16 = @as(i16, raw[hurt_off + 6]) - @as(i16, raw[hurt_off + 4]);
    const raw_att_y: i16 = @as(i16, raw[hurt_off + 7]) - @as(i16, raw[hurt_off + 5]);
    const imp_x: i16 = @as(i16, @intCast(@mod(raw_att_x + 128, 256))) - 128;
    const imp_y: i16 = @as(i16, @intCast(@mod(raw_att_y + 128, 256))) - 128;

    const hurt_dp = poses_art.poses[hurt_idx].?;
    const entry_id = try packer.addRawBitmap(hurt_dp.image, -@as(i32, hurt_dp.anchor_x), -@as(i32, hurt_dp.anchor_y));

    var flash_entries: [3]u16 = undefined;
    var flash_arts: [3]battle_art.SectionArt = undefined;
    for (flash_pals, 0..) |pal, i| {
        const fart = try decodeEnemyPalArt(arena, raw, sec_off, atab_off, base, anim_indices, pal);
        flash_arts[i] = fart;
        const vp = fart.poses[hurt_idx].?;
        flash_entries[i] = try packer.addRawBitmap(vp.image, -@as(i32, hurt_dp.anchor_x), -@as(i32, hurt_dp.anchor_y));
    }

    const white_art = try decodeEnemyPalArt(arena, raw, sec_off, atab_off, base, anim_indices, white_pal);
    const wp = white_art.poses[hurt_idx].?;
    const white_entry = try packer.addRawBitmap(wp.image, -@as(i32, wp.anchor_x), -@as(i32, wp.anchor_y));

    var shock_entries: [3]u16 = undefined;
    for (shock_pals, 0..) |pal, i| {
        const sart = try decodeEnemyPalArt(arena, raw, sec_off, atab_off, base, anim_indices, pal);
        const sp = sart.poses[hurt_idx].?;
        shock_entries[i] = try packer.addRawBitmap(sp.image, -@as(i32, sp.anchor_x), -@as(i32, sp.anchor_y));
    }

    const ko_ticks: u16 = if (ko_last_frame)
        try routeKnockoutTicks(arena, raw, atab_off, base, poses_art.animations)
    else
        @intCast(try battle_art.knockoutTicksAt(arena, raw, atab_off, base));
    const ko_dp = poses_art.poses[ko_idx].?;
    const ko_entry = try packer.addRawBitmap(ko_dp.image, -@as(i32, ko_dp.anchor_x), -@as(i32, ko_dp.anchor_y));

    const idle_flash: ?packet.IdleFlash = if (defer_idle_flash) null else try buildIdleFlash(
        arena,
        packer,
        poses_art.poses,
        flash_arts,
        poses_art.animations[0],
        anim0_flags,
    );

    const h_idx = hurt_list.items.len;
    try hurt_list.append(arena, .{
        .id = id,
        .entry = entry_id,
        .center = center,
        .idle_center = idle_center,
        .sprite_height = raw[idle_off + 3],
        .impact_offset = .{ imp_x, imp_y },
        .white_entry = white_entry,
        .flash_entries = flash_entries,
        .shock_entries = shock_entries,
        .knockout = .{ .entry = ko_entry, .duration = ko_ticks },
        .idle_flash = idle_flash,
        .source_attachment = .{ raw_att_x, raw_att_y },
    });

    if (defer_idle_flash) {
        try deferred_list.?.append(arena, .{
            .hurt_index = h_idx,
            .raw = raw,
            .section_off = sec_off,
            .atab_off = atab_off,
            .base = base,
            .anim_indices = anim_indices,
            .anim0 = poses_art.animations[0],
            .anim0_flags = anim0_flags,
        });
    }
}

fn decodeEnemyPalArt(
    arena: std.mem.Allocator,
    raw: []const u8,
    sec_off: usize,
    atab_off: usize,
    base: u32,
    anim_indices: ?[]const usize,
    pal: [32]u16,
) !battle_art.SectionArt {
    if (battle_art.decodeSectionArt(arena, raw, sec_off, base, .{
        .selected_poses_only = (anim_indices != null),
        .animation_indices = anim_indices,
        .axis_aligned_packet = false,
        .palette_override = pal,
    })) |ok| {
        return ok;
    } else |err| switch (err) {
        error.UnsupportedBattlePieceSampling, error.UnsupportedPacketFootprint, error.AnimationPoseMissing => {
            var aset = std.AutoHashMap(usize, void).init(arena);
            const nf = readU16(raw, sec_off + 2);
            if (anim_indices) |list| {
                for (list) |ai| try aset.put(ai, {});
            } else {
                for ([3]usize{ 0, 1, 3 }) |b| if (b < nf) try aset.put(b, {});
                for ([2]usize{ 1, 4 }) |slot| {
                    const p = readU32(raw, atab_off + 4 * slot);
                    if (p >= base) {
                        const rel: usize = @intCast(p - base);
                        if (rel < raw.len) {
                            if (battle_art.scriptAt(arena, raw, rel)) |ops| {
                                for (ops) |op| if (op.op == 4 and op.args.len > 0 and op.args[0] >= 0) {
                                    const aid: usize = @intCast(op.args[0]);
                                    if (aid < nf) try aset.put(aid, {});
                                };
                            } else |_| {}
                        }
                    }
                }
            }
            const used = try arena.alloc(usize, aset.count());
            var it = aset.keyIterator();
            var i: usize = 0;
            while (it.next()) |k| {
                used[i] = k.*;
                i += 1;
            }
            std.mem.sort(usize, used, {}, std.sort.asc(usize));
            return battle_art.decodeSectionArt(arena, raw, sec_off, base, .{
                .selected_poses_only = true,
                .animation_indices = used,
                .axis_aligned_packet = false,
                .palette_override = pal,
            });
        },
        else => return err,
    }
}

fn buildIdleFlash(
    arena: std.mem.Allocator,
    packer: *SpellAtlasPacker,
    normal_poses: []?battle_art.DecodedPose,
    flash_arts: [3]battle_art.SectionArt,
    anim0: []const battle_art.AnimPair,
    anim0_flags: u8,
) !packet.IdleFlash {
    const Mapped = struct { vars: [3]u16, normal: u16 };
    var by_pose = std.AutoHashMap(usize, Mapped).init(arena);
    for (anim0) |pair| {
        const sp_idx = pair.pose;
        if (by_pose.contains(sp_idx)) continue;
        var v_ids: [3]u16 = undefined;
        for (0..3) |ri| {
            const vp = flash_arts[ri].poses[sp_idx].?;
            v_ids[ri] = try packer.addRawBitmap(vp.image, -@as(i32, vp.anchor_x), -@as(i32, vp.anchor_y));
        }
        const np = normal_poses[sp_idx].?;
        const norm_id = try packer.addRawBitmap(np.image, -@as(i32, np.anchor_x), -@as(i32, np.anchor_y));
        try by_pose.put(sp_idx, .{ .vars = v_ids, .normal = norm_id });
    }
    const advances = (anim0_flags & 1) != 0;
    const loop = if (advances) (anim0_flags & 2) != 0 else false;
    const frames = try arena.alloc(packet.IdleFlashFrame, anim0.len);
    for (anim0, frames) |pair, *dst| {
        const m = by_pose.get(pair.pose).?;
        dst.* = .{
            .ticks = pair.ticks,
            .entries = m.vars,
            .normal = m.normal,
        };
    }
    return .{ .advances = advances, .loop = loop, .frames = frames };
}

pub const SpellsPackage = struct {
    spells_zon: []const u8,
    spell_effects_png: []const u8,
};

fn appendImpactClips(
    arena: std.mem.Allocator,
    packer: *SpellAtlasPacker,
    art: battle_art.SectionArt,
    entries: *std.AutoHashMap(usize, u16),
    impacts: *std.ArrayList(packet.UniteImpact),
    animations: []const usize,
) !void {
    var missing = std.AutoHashMap(usize, void).init(arena);
    for (animations) |animation| {
        for (art.animations[animation]) |frame| {
            if (!entries.contains(frame.pose)) try missing.put(frame.pose, {});
        }
    }
    for (try sortedPoseIds(arena, &missing)) |pose_id| {
        const pose = art.poses[pose_id].?;
        const entry = try packer.addRawBitmap(pose.image, -@as(i32, pose.anchor_x), -@as(i32, pose.anchor_y));
        try entries.put(pose_id, entry);
    }
    for (animations) |animation| {
        const frames = art.animations[animation];
        const out = try arena.alloc(packet.StatusFrame, frames.len);
        for (frames, out) |frame, *dst| {
            dst.* = .{ .entry = entries.get(frame.pose).?, .ticks = if (frame.ticks == 0) 256 else frame.ticks };
        }
        try impacts.append(arena, .{ .id = @intCast(animation), .frames = out });
    }
}

fn sortedPoseIds(arena: std.mem.Allocator, poses: *const std.AutoHashMap(usize, void)) ![]usize {
    const ids = try arena.alloc(usize, poses.count());
    var it = poses.keyIterator();
    for (ids) |*id| id.* = it.next().?.*;
    std.mem.sort(usize, ids, {}, std.sort.asc(usize));
    return ids;
}

const StatusArt = struct {
    icons: [8]packet.StatusIcon,
    anchors: []const packet.StatusAnchor,
    needle_burst: [2]packet.StatusFrame,
    magic_anchors: []const packet.MagicAnchor,
};

fn statusAnimation(image: Image, target: u32) !usize {
    // The animation ID is in the delay slot of the jump to the status sprite routine.
    for (0..16) |index| {
        const pc = std.math.add(u32, target, @intCast(4 * index)) catch return error.InvalidMainAddress;
        if (try image.word(pc) == 0x08038189) {
            const delay_slot = std.math.add(u32, pc, 4) catch return error.InvalidMainAddress;
            return (try image.word(delay_slot)) & 0xffff;
        }
    }
    return error.UnresolvedStatusAnimation;
}

fn buildStatusArt(
    arena: std.mem.Allocator,
    packer: *SpellAtlasPacker,
    main_body: []const u8,
    battle_bin: []const u8,
    sec0_off: usize,
    templates: []const char_content.SourceTemplate,
    files: *battle_combat.DiscFileCache,
) !StatusArt {
    const image = Image{ .body = main_body };
    var status_selected: [8]usize = undefined;
    for (&status_selected, 0..) |*animation, index| {
        const target = try image.word(0x800C11B4 + @as(u32, @intCast(4 * index)));
        animation.* = statusAnimation(image, target) catch |err| {
            std.log.err("status icon {d}, callback 0x{X}: {s}", .{ index, target, @errorName(err) });
            return err;
        };
    }
    const status_anims_all = status_selected ++ [_]usize{5};
    const status_art = try battle_art.decodeSectionArt(arena, battle_bin, sec0_off, battle_bin_base, .{
        .animation_indices = &status_anims_all,
        .selected_poses_only = true,
        .axis_aligned_packet = true,
    });
    var sym_poses = std.AutoHashMap(usize, void).init(arena);
    for (status_selected) |sa| for (status_art.animations[sa]) |pr| try sym_poses.put(pr.pose, {});
    var burst_only = std.AutoHashMap(usize, void).init(arena);
    for (status_art.animations[5]) |pr| if (!sym_poses.contains(pr.pose)) try burst_only.put(pr.pose, {});

    const sym_sorted = try sortedPoseIds(arena, &sym_poses);
    const burst_sorted = try sortedPoseIds(arena, &burst_only);
    var st_pose_to_entry = std.AutoHashMap(usize, u16).init(arena);
    for (sym_sorted) |p| {
        const dp = status_art.poses[p].?;
        try st_pose_to_entry.put(p, try packer.addRawBitmap(dp.image, -@as(i32, dp.anchor_x), -@as(i32, dp.anchor_y)));
    }
    for (burst_sorted) |p| {
        const dp = status_art.poses[p].?;
        try st_pose_to_entry.put(p, try packer.addRawBitmap(dp.image, -@as(i32, dp.anchor_x), -@as(i32, dp.anchor_y)));
    }
    const status_kinds = [8]packet.StatusKind{ .poison, .balloon_one, .balloon_two, .balloon_three, .accuracy_reduced, .sleep, .rune_blocked, .recovery };
    var status_icons: [8]packet.StatusIcon = undefined;
    for (status_kinds, status_selected, 0..) |sk, sa, i| {
        const frames = try arena.alloc(packet.StatusFrame, status_art.animations[sa].len);
        for (status_art.animations[sa], frames) |pr, *dst| {
            dst.* = .{ .entry = st_pose_to_entry.get(pr.pose).?, .ticks = if (pr.ticks == 0) 256 else pr.ticks };
        }
        status_icons[i] = .{ .status = sk, .frames = frames };
    }
    var needle_burst: [2]packet.StatusFrame = undefined;
    for (status_art.animations[5], 0..) |pr, i| {
        needle_burst[i] = .{ .entry = st_pose_to_entry.get(pr.pose).?, .ticks = pr.ticks };
    }

    var status_anchors = try arena.alloc(packet.StatusAnchor, templates.len);
    var magic_anchors = try arena.alloc(packet.MagicAnchor, templates.len);
    for (templates, 0..) |tpl, ti| {
        const sid = try items.stableId(arena, tpl.name.?);
        const path = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{tpl.sprite_file.?});
        const actor = try files.get(path);
        const sec = readU32(actor, 36);
        const cnt = readU16(actor, sec);
        const et = readU32(actor, sec + 16);
        const ft = readU32(actor, sec + 20);
        const offsets = try arena.alloc([2]i16, cnt);
        const centers = try arena.alloc(i16, cnt);
        for (0..cnt) |pi| {
            const poff = readU32(actor, et + 4 * pi);
            offsets[pi] = .{
                @as(i16, actor[poff + 6]) - @as(i16, actor[poff + 4]),
                @as(i16, actor[poff + 7]) - @as(i16, actor[poff + 5]),
            };
            centers[pi] = @as(i16, @intCast(actor[poff + 2] / 2)) - @as(i16, actor[poff + 4]) + @as(i16, actor[poff + 8]);
        }
        const neutral = actor[readU32(actor, ft + 0) + 4];
        const hurt = actor[readU32(actor, ft + 4) + 4];
        status_anchors[ti] = .{ .id = sid, .idle_pose = neutral, .hurt_pose = hurt, .offsets = offsets };
        magic_anchors[ti] = .{ .id = sid, .centers_x = centers };
    }
    return .{ .icons = status_icons, .anchors = status_anchors, .needle_burst = needle_burst, .magic_anchors = magic_anchors };
}

fn buildEnemyMagic(
    arena: std.mem.Allocator,
    packer: *SpellAtlasPacker,
    archive: *const spell_resources.Archive,
    spell_banks: *const banks.Banks,
    anchors: []const packet.MagicAnchor,
) !packet.EnemyMagicArt {
    const sec1 = archive.sections[1];
    var magic_used = std.AutoHashMap(usize, void).init(arena);
    const em_specs = [3]struct { id: packet.MagicClipKind, anim: usize }{
        .{ .id = .flare, .anim = 1 },
        .{ .id = .impact, .anim = 6 },
        .{ .id = .projectile, .anim = 11 },
    };
    for (em_specs) |ems| for (sec1.animations[ems.anim].frames) |fr| try magic_used.put(fr.piece, {});
    const magic_used_sorted = try sortedPoseIds(arena, &magic_used);
    var magic_pose_to_entry = std.AutoHashMap(usize, u16).init(arena);
    for (magic_used_sorted) |pi| {
        const piece = sec1.pieces[pi];
        const en = piece.entries[0];
        const img = try atlas.imgFromSpellCrop(arena, try archive.crop(arena, 1, en));
        const dx: i32 = @as(i32, en.bytes[0]) - @as(i32, piece.header[4]);
        const dy: i32 = @as(i32, en.bytes[1]) - @as(i32, piece.header[5]);
        try magic_pose_to_entry.put(pi, try packer.addRawBitmap(img, dx, dy));
    }
    const magic_clips = try arena.alloc(packet.MagicClip, 5);
    for (em_specs, 0..) |ems, ci| {
        const sfr = sec1.animations[ems.anim].frames;
        const mfr = try arena.alloc(packet.MagicFrame, sfr.len);
        for (sfr, mfr) |sf, *dst| dst.* = .{ .entry = magic_pose_to_entry.get(sf.piece).?, .updates = sf.ticks };
        magic_clips[ci] = .{ .id = ems.id, .frames = mfr };
    }
    const sec6 = archive.sections[6];
    for ([2]struct { id: packet.MagicClipKind, anim: usize }{ .{ .id = .golem_rock, .anim = 1 }, .{ .id = .golem_impact, .anim = 2 } }, 3..) |gspec, ci| {
        const sfr = sec6.animations[gspec.anim].frames;
        const mfr = try arena.alloc(packet.MagicFrame, sfr.len);
        for (sfr, mfr) |sf, *dst| dst.* = .{ .entry = spell_banks.pieces[spell_banks.section6[sf.piece]][0], .updates = sf.ticks };
        magic_clips[ci] = .{ .id = gspec.id, .frames = mfr };
    }
    return .{ .anchors = anchors, .clips = magic_clips };
}

pub fn buildSpellsPackage(
    arena: std.mem.Allocator,
    main_body: []const u8,
    templates: []const char_content.SourceTemplate,
    files: *battle_combat.DiscFileCache,
    va2_sources: []const HurtEnemySource,
    route_disc_sources: []const HurtEnemySource,
) !SpellsPackage {
    const battle_bin = try files.get("DATA/00_INIT/BATTLE.BIN");
    const archive = try spell_resources.decode(arena, battle_bin);
    const item_out = try item_tables.compileFromMainBody(arena, main_body);
    var packer = SpellAtlasPacker.init(arena);
    const spell_banks = try banks.prepare(arena, main_body, &archive, &item_out.tables.spell_names, &packer);

    // Hurt poses (`32` initial enemies, deferring idle_flash) + `7` support party members
    const flash_pals = reactionPalettes(main_body, .{ 1, 2, 3 });
    const shock_pals = reactionPalettes(main_body, .{ 4, 5, 6 });
    const white_pal = whitePalette(main_body);

    var hurt_list: std.ArrayList(packet.HurtPose) = .empty;
    var deferred_idle: std.ArrayList(IdleFlashDeferred) = .empty;
    var hurt_by_id = std.StringHashMap(usize).init(arena);

    for (initial_32_enemies) |spec| {
        const raw = try files.get(spec.path);
        const rec_off = if (spec.fixed_rec) |fr| fr else blk: {
            const dir = try battle_ground.areaDirectory(raw, area_base);
            break :blk try battle_ground.ptr(raw, dir.enemy_table + 4 * @as(usize, spec.native_id.?), area_base);
        };
        try hurt_by_id.put(spec.id, hurt_list.items.len);
        try buildEnemyHurtPose(arena, &packer, raw, spec.id, area_base, rec_off, spec.anim_indices, flash_pals, white_pal, shock_pals, false, true, &deferred_idle, &hurt_list);
    }

    const support_party = [_]struct { native_id: u32, id: []const u8 }{
        .{ .native_id = 8, .id = "hero" },
        .{ .native_id = 2, .id = "gremio" },
        .{ .native_id = 6, .id = "pahn" },
        .{ .native_id = 35, .id = "viktor" },
        .{ .native_id = 38, .id = "yam_koo" },
        .{ .native_id = 32, .id = "tai_ho" },
        .{ .native_id = 70, .id = "maas" },
    };
    var tpl_by_id = std.AutoHashMap(u32, char_content.SourceTemplate).init(arena);
    for (templates) |t| try tpl_by_id.put(t.id, t);
    for (support_party) |sp| {
        const tpl = tpl_by_id.get(sp.native_id).?;
        const path = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{tpl.sprite_file.?});
        const actor = try files.get(path);
        const sec = readU32(actor, 36);
        const art = try battle_art.decodeSectionArt(arena, actor, sec, 0, .{});
        const w_art = try battle_art.decodeSectionArt(arena, actor, sec, 0, .{ .palette_override = white_pal });
        const idle_idx = art.animations[0][0].pose;
        const hurt_idx = art.animations[1][0].pose;
        const et_off = readU32(actor, sec + 16);
        const hurt_off = readU32(actor, et_off + 4 * hurt_idx);
        const att_x: i16 = @as(i16, actor[hurt_off + 6]) - @as(i16, actor[hurt_off + 4]);
        const att_y: i16 = @as(i16, actor[hurt_off + 7]) - @as(i16, actor[hurt_off + 5]);
        const imp_x: i16 = @as(i16, @intCast(@mod(att_x + 128, 256))) - 128;
        const imp_y: i16 = @as(i16, @intCast(@mod(att_y + 128, 256))) - 128;

        const ip = art.poses[idle_idx].?;
        const wp = w_art.poses[idle_idx].?;
        const entry_id = try packer.addRawBitmap(ip.image, -@as(i32, ip.anchor_x), -@as(i32, ip.anchor_y));
        const white_id = try packer.addRawBitmap(wp.image, -@as(i32, ip.anchor_x), -@as(i32, ip.anchor_y));

        const hp = art.poses[hurt_idx].?;
        const hwp = w_art.poses[hurt_idx].?;
        const u_entry = try packer.addRawBitmap(hp.image, -@as(i32, hp.anchor_x), -@as(i32, hp.anchor_y));
        const uw_entry = try packer.addRawBitmap(hwp.image, -@as(i32, hp.anchor_x), -@as(i32, hp.anchor_y));

        try hurt_by_id.put(sp.id, hurt_list.items.len);
        try hurt_list.append(arena, .{
            .id = sp.id,
            .entry = entry_id,
            .white_entry = white_id,
            .unite_entry = u_entry,
            .unite_white_entry = uw_entry,
            .impact_offset = .{ imp_x, imp_y },
            .source_attachment = .{ att_x, att_y },
        });
    }

    // Unite impacts (initial `0, 1, 2, 18, 19`, saving `clip 3` unique poses for later)
    const sec0_off = readU32(battle_bin, 0) - battle_bin_base;
    const ft0 = readU32(battle_bin, sec0_off + 20) - battle_bin_base;
    const nf0 = readU16(battle_bin, sec0_off + 2);
    var pose_end0: usize = battle_bin.len;
    for (0..nf0) |i| pose_end0 = @min(pose_end0, readU32(battle_bin, ft0 + 4 * i) - battle_bin_base);

    const sec0_anims = [_]usize{ 0, 1, 2, 3, 6, 13, 14, 17, 18, 19, 20 };
    const imp_art = try battle_art.decodeSectionArt(arena, battle_bin, sec0_off, battle_bin_base, .{
        .animation_indices = &sec0_anims,
        .selected_poses_only = true,
        .axis_aligned_packet = false,
        .pose_table_end = pose_end0,
    });
    var imp_pose_to_entry = std.AutoHashMap(usize, u16).init(arena);
    var unite_impacts_list: std.ArrayList(packet.UniteImpact) = .empty;
    try appendImpactClips(arena, &packer, imp_art, &imp_pose_to_entry, &unite_impacts_list, &.{ 0, 1, 2, 18, 19 });

    // Physical white poses (`roc` & `kobold_type_2`)
    var phys_white: [2]packet.PhysicalWhitePose = undefined;
    for ([2]struct { path: []const u8, native: usize, id: []const u8 }{
        .{ .path = "DATA/02_AREA.B/B_DATA.BIN", .native = 4, .id = "roc" },
        .{ .path = "DATA/06_AREA.C/C_DATA.BIN", .native = 2, .id = "kobold_type_2" },
    }, 0..) |pw, i| {
        const raw = try files.get(pw.path);
        const dir = try battle_ground.areaDirectory(raw, area_base);
        const rec_off = try battle_ground.ptr(raw, dir.enemy_table + 4 * pw.native, area_base);
        const sec_off = try battle_ground.ptr(raw, rec_off + 44, area_base);
        const normal = try battle_art.decodeSectionArt(arena, raw, sec_off, area_base, .{ .animation_indices = &.{1}, .selected_poses_only = true });
        const white = try battle_art.decodeSectionArt(arena, raw, sec_off, area_base, .{ .animation_indices = &.{1}, .selected_poses_only = true, .palette_override = white_pal });
        const p_idx = normal.animations[1][0].pose;
        const wd = white.poses[p_idx].?;
        const eid = try packer.addRawBitmap(wd.image, -@as(i32, normal.poses[p_idx].?.anchor_x), -@as(i32, normal.poses[p_idx].?.anchor_y));
        phys_white[i] = .{ .id = pw.id, .entry = eid };
    }

    const status = try buildStatusArt(arena, &packer, main_body, battle_bin, sec0_off, templates, files);
    const enemy_magic_art = try buildEnemyMagic(arena, &packer, &archive, &spell_banks, status.magic_anchors);

    // Initial 32 enemies `idle_flash` entries (placed right after `enemy_magic_art`!)
    for (deferred_idle.items) |di| {
        const nart = try battle_art.decodeEnemyArtOpts(arena, di.raw, di.section_off, di.atab_off, di.base, di.anim_indices, false);
        var farts: [3]battle_art.SectionArt = undefined;
        for (flash_pals, 0..) |pal, ri| {
            farts[ri] = try decodeEnemyPalArt(arena, di.raw, di.section_off, di.atab_off, di.base, di.anim_indices, pal);
        }
        hurt_list.items[di.hurt_index].idle_flash = try buildIdleFlash(arena, &packer, nart.poses, farts, di.anim0, di.anim0_flags);
    }

    // Late impact images (`clip 3`) + Couple `clip 6` + `clip 13` (ordinary_dust) + `14, 17, 20` (party_melee)
    try appendImpactClips(arena, &packer, imp_art, &imp_pose_to_entry, &unite_impacts_list, &.{3});

    // Couple `clip 6` (BATTLE.BIN section 1 animation 6)
    {
        const sfr = archive.sections[1].animations[6].frames;
        const cfr = try arena.alloc(packet.StatusFrame, sfr.len);
        for (sfr, cfr) |sf, *dst| dst.* = .{ .entry = spell_banks.pieces[spell_banks.section1[sf.piece]][0], .ticks = sf.ticks };
        try unite_impacts_list.append(arena, .{ .id = 6, .frames = cfr });
    }

    // Append `clip 13` first (`add_ordinary_dust`), then sorted `{14, 17, 20}` (`add_party_melee_assets`)
    var dust_p2e = std.AutoHashMap(usize, u16).init(arena);
    try appendImpactClips(arena, &packer, imp_art, &dust_p2e, &unite_impacts_list, &.{13});
    var melee_p2e = std.AutoHashMap(usize, u16).init(arena);
    try appendImpactClips(arena, &packer, imp_art, &melee_p2e, &unite_impacts_list, &.{ 14, 17, 20 });

    // Append VA2 (`empire_soldier_1..3`), route + discovered disc enemies, and `toran_intruder`
    for (va2_sources) |src| {
        if (hurt_by_id.contains(src.id)) continue;
        const raw = try files.get(src.path);
        try hurt_by_id.put(src.id, hurt_list.items.len);
        try buildEnemyHurtPose(arena, &packer, raw, src.id, src.base, src.rec_off, src.anim_indices, flash_pals, white_pal, shock_pals, false, false, null, &hurt_list);
    }
    for (route_disc_sources) |src| {
        if (hurt_by_id.contains(src.id)) continue;
        const raw = try files.get(src.path);
        try hurt_by_id.put(src.id, hurt_list.items.len);
        try buildEnemyHurtPose(arena, &packer, raw, src.id, src.base, src.rec_off, src.anim_indices, flash_pals, white_pal, shock_pals, true, false, null, &hurt_list);
    }
    if (hurt_by_id.get("vh1_ninja_63074")) |donor_idx| {
        var intr = hurt_list.items[donor_idx];
        intr.id = "toran_intruder";
        try hurt_list.append(arena, intr);
    }

    // Unite reactions (42 records) & 11. Unite scenes (beauty, flash, warriors)
    const reactions = try unites.buildUniteReactions(arena, files);
    const unite_scenes = try unites.buildUniteScenes(arena, main_body, battle_bin, &spell_banks.beauty_wave_rows, spell_banks.pieces, spell_banks.section1, spell_banks.section7);

    for (&spell_banks.inputs, spell_banks.entries) |input, *entry| {
        entry.program = try spell_scenes.buildSpellProgram(arena, main_body, input);
        entry.blocker = if (entry.program != null) null else "object_choreography_not_exported";
    }

    // Pack `spell_effects.png` (`<= 4096 x 4096`) and encode `spells.zon` + PNG
    var spell_img = try packer.packCompactAtlas();
    defer spell_img.deinit(arena);
    const spell_png = try png.encode(arena, spell_img.width, spell_img.height, spell_img.pixels);

    const atlas_entries = try arena.alloc(packet.SpellAtlasEntry, packer.entries.items.len);
    for (packer.entries.items, atlas_entries) |src, *dst| {
        dst.* = .{ .x = src.x, .y = src.y, .w = src.w, .h = src.h, .dx = src.dx, .dy = src.dy };
    }
    const doc = packet.SpellsDocument{
        .schema = "suikoden-spell-scenes/53",
        .needle_burst = status.needle_burst,
        .enemy_magic_art = enemy_magic_art,
        .status_icons = status.icons,
        .status_anchors = status.anchors,
        .unite_scenes = unite_scenes,
        .hurt_poses = hurt_list.items,
        .unite_impacts = unite_impacts_list.items,
        .unite_reactions = reactions,
        .physical_white_poses = phys_white,
        .atlas = "spell_effects.png",
        .entries = atlas_entries,
        .pieces = spell_banks.pieces,
        .spells = spell_banks.entries,
    };
    const zon_bytes = try zon_fmt.stringifyDenseAlloc(arena, doc);
    return .{
        .spells_zon = zon_bytes,
        .spell_effects_png = spell_png,
    };
}

test "SpellsDocument emits its top-level fields in compact ZON" {
    const frames = [_]packet.StatusFrame{.{ .entry = 0, .ticks = 1 }};
    const icons = [8]packet.StatusIcon{
        .{ .status = .poison, .frames = &frames },
        .{ .status = .balloon_one, .frames = &frames },
        .{ .status = .balloon_two, .frames = &frames },
        .{ .status = .balloon_three, .frames = &frames },
        .{ .status = .accuracy_reduced, .frames = &frames },
        .{ .status = .sleep, .frames = &frames },
        .{ .status = .rune_blocked, .frames = &frames },
        .{ .status = .recovery, .frames = &frames },
    };
    const doc = packet.SpellsDocument{
        .schema = "suikoden-spell-scenes/53",
        .needle_burst = .{ .{ .entry = 0, .ticks = 1 }, .{ .entry = 1, .ticks = 2 } },
        .enemy_magic_art = .{ .anchors = &.{}, .clips = &.{} },
        .status_icons = icons,
        .status_anchors = &.{},
        .unite_scenes = &.{},
        .hurt_poses = &.{},
        .unite_impacts = &.{},
        .unite_reactions = &.{},
        .physical_white_poses = .{ .{ .id = "roc", .entry = 0 }, .{ .id = "kobold_type_2", .entry = 0 } },
        .atlas = "spell_effects.png",
        .entries = &.{},
        .pieces = &.{},
        .spells = &.{},
    };
    const bytes = try zon_fmt.stringifyCompactAlloc(std.testing.allocator, doc);
    defer std.testing.allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".schema = \"suikoden-spell-scenes/53\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".atlas = \"spell_effects.png\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".needle_burst = ") != null);
}

test "status animation requires the jump and its delay slot in the callback" {
    var body: [68]u8 = @splat(0);
    const image = Image{ .body = &body, .base = 0 };
    try std.testing.expectError(error.UnresolvedStatusAnimation, statusAnimation(image, 0));
    std.mem.writeInt(u32, body[60..64], 0x08038189, .little);
    std.mem.writeInt(u32, body[64..68], 0x24040006, .little);
    try std.testing.expectEqual(@as(usize, 6), try statusAnimation(image, 0));
    try std.testing.expectError(error.InvalidMainAddress, statusAnimation(.{ .body = body[0..64], .base = 0 }, 0));
}
