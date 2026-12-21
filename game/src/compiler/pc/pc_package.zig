//! Pure-Zig standalone bootable package compiler for Suikoden PC ISOs.
//!
//! Compiles a complete, zero-PS1-disc `suikoden-journey` content directory
//! directly from a JP, CN, or KR PC ISO:
//!   - `room.zon` (`suikoden-room/11`) + `field/<room>.png` composited from
//!     PC area DLL tilemaps (`pc_area_dll.zig`) + `.DAT` collision + `.CBM` tilesets
//!   - `atlas.png` (PC `DATA/CHARA/HERO.CBM` 4-direction walk clips + 9-slice UI window)
//!   - `ui.zon` (`suikoden-ui-font/2` UTF-8 CJK mode)
//!   - `new_game.zon` (`suikoden-new-game/pc-1` with native UTF-8 Hero name)
//!   - `journey.zon` (`suikoden-journey/1`)
//!   - `battle/trial.zon` (`suikoden-battle-trial/2`) + `battle/actors.png` + `battle/floor.png`
//!     compiled from `DATADLL.DLL` + `FDATA/PLAYER` + `FDATA/MONSTER` + `FDATA/G`
//!   - `duel/atlas.png` + `duel/presentation.zon` (`pc-extracted-duel-art/1`)
//!   - `war/scenarios/*.png` + `war/war.zon` (9 scenarios + 8 unit sheets)
//!   - `audio/{battle,defeat,dice,field,audio}.zon` + `audio/*.wav`
const std = @import("std");
const pc_area_dll = @import("pc_area_dll.zig");
const pc_avi = @import("pc_avi.zig");
const pc_dat = @import("pc_dat.zig");
const pc_datadll = @import("pc_datadll.zig");
const pc_iso = @import("pc_iso.zig");
const pc_pack = @import("pc_pack.zig");
const pc_szdd = @import("pc_szdd.zig");
const pc_text = @import("pc_text.zig");
const pc_world_map = @import("pc_world_map.zig");
const pc_z2 = @import("pc_z2.zig");
const rgba_png = @import("compiler_shared").rgba_png;
const zon = @import("compiler_shared").zon_fmt;
const Pixel = rgba_png.Pixel;

pub const CompileResult = struct {
    rooms: usize,
    houses: usize,
    world_maps: usize,
    npcs: usize,
    story_messages: usize,
    start_room: []const u8,
    start_x: i32,
    start_y: i32,
    party: usize,
    enemies: usize,
    war_scenarios: usize,
    has_movie: bool,
};

const AreaSpec = struct {
    id_prefix: []const u8,
    dll_name: []const u8,
};

// Core bootable PC areas (Gregminster Palace, Gregminster Town, Rockland, Kaku, Kobold Village).
const boot_areas = [_]AreaSpec{
    .{ .id_prefix = "gregcast", .dll_name = "GREGCAST.DLL" },
    .{ .id_prefix = "gregtown", .dll_name = "GREGTOWN.DLL" },
    .{ .id_prefix = "rockland", .dll_name = "ROCKLAND.DLL" },
    .{ .id_prefix = "kaku", .dll_name = "KAKU.DLL" },
    .{ .id_prefix = "koboruto", .dll_name = "KOBORUTO.DLL" },
};

fn blitRect(dst: []Pixel, dst_w: usize, src: []const Pixel, src_w: usize, sx: usize, sy: usize, w: usize, h: usize, dx: usize, dy: usize, color_key: ?Pixel) void {
    for (0..h) |y| {
        for (0..w) |x| {
            const p = src[(sy + y) * src_w + (sx + x)];
            if (color_key) |ck| {
                if (p[0] == ck[0] and p[1] == ck[1] and p[2] == ck[2]) continue;
            }
            dst[(dy + y) * dst_w + (dx + x)] = p;
        }
    }
}

fn fillRect(dst: []Pixel, dst_w: usize, x: usize, y: usize, w: usize, h: usize, color: Pixel) void {
    for (0..h) |dy| {
        const row = (y + dy) * dst_w + x;
        @memset(dst[row .. row + w], color);
    }
}

fn findFirstWalkable(walkable: []const u8, width_px: u32, height_px: u32) ?struct { x: i32, y: i32 } {
    const cols: usize = width_px / 8;
    const rows: usize = height_px / 8;
    // Prefer a point near the center of the room for clean visual framing.
    const cy = rows / 2;
    const cx = cols / 2;
    var best: ?struct { x: i32, y: i32, dist: usize } = null;
    for (2..rows -| 2) |y| {
        for (2..cols -| 2) |x| {
            if (walkable[y * cols + x] != '1') continue;
            // Ensure 2x2 open cells around the spawn so movement is immediately comfortable.
            if (walkable[y * cols + x + 1] != '1' or walkable[(y + 1) * cols + x] != '1') continue;
            const dx = if (x >= cx) x - cx else cx - x;
            const dy = if (y >= cy) y - cy else cy - y;
            const d = dx + dy;
            if (best == null or d < best.?.dist) {
                best = .{ .x = @intCast(x * 8), .y = @intCast(y * 8), .dist = d };
            }
        }
    }
    if (best) |b| return .{ .x = b.x, .y = b.y };
    for (0..rows) |y| for (0..cols) |x| {
        if (walkable[y * cols + x] == '1') return .{ .x = @intCast(x * 8), .y = @intCast(y * 8) };
    };
    return null;
}

fn emitAtlasAndUi(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !void {
    const hero_raw = try iso.read(io, allocator, "DATA/CHARA/HERO.CBM");
    defer allocator.free(hero_raw);
    const hero = try pc_szdd.decodeCbm(allocator, hero_raw);
    defer hero.deinit(allocator);
    if (hero.width < 72 or hero.height < 192) return error.InvalidHeroSheet;

    const atlas_w: u32 = 256;
    const atlas_h: u32 = 256;
    const pixels = try allocator.alloc(Pixel, @as(usize, atlas_w) * atlas_h);
    defer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 0 });

    // Top-left pixel of HERO.CBM is the sheet background color key.
    const ck = hero.pixels[0];
    blitRect(pixels, atlas_w, hero.pixels, hero.width, 0, 0, 72, 192, 0, 0, ck);

    // Draw clean 9-slice classic Suikoden blue window pieces (12x12 each) at y=200.
    const bg: Pixel = .{ 16, 30, 84, 240 };
    const border: Pixel = .{ 210, 218, 232, 255 };
    const inner: Pixel = .{ 96, 114, 168, 255 };
    for (0..9) |i| {
        const px = i * 12;
        fillRect(pixels, atlas_w, px, 200, 12, 12, bg);
        if (i != 0) {
            fillRect(pixels, atlas_w, px, 200, 12, 2, border);
            fillRect(pixels, atlas_w, px, 202, 12, 1, inner);
        }
    }

    const atlas_png = try rgba_png.encode(allocator, atlas_w, atlas_h, pixels);
    defer allocator.free(atlas_png);
    try out_dir.writeFile(io, .{ .sub_path = "atlas.png", .data = atlas_png });

    const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
    const WindowRole = enum { center, top_left, top_right, bottom_left, bottom_right, top, bottom, left, right };
    const WindowPiece = struct { role: WindowRole, rect: Rect };
    const Glyph = struct { character: []const u8, rect: ?Rect, advance: i16 };

    const roles = [_]WindowRole{ .center, .top_left, .top_right, .bottom_left, .bottom_right, .top, .bottom, .left, .right };
    var pieces: [9]WindowPiece = undefined;
    for (roles, &pieces, 0..) |role, *piece, i| {
        piece.* = .{ .role = role, .rect = .{ .x = @intCast(i * 12), .y = 200, .w = 12, .h = 12 } };
    }
    const ui_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-ui-font/2",
        .glyphs = &[_]Glyph{},
        .window = &pieces,
    });
    try out_dir.writeFile(io, .{ .sub_path = "ui.zon", .data = ui_zon });
}

const EncounterCandidate = struct {
    id: []const u8,
    enemy_level_sum: u16,
};

fn emitBattleAssets(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *pc_iso.PcIso,
    tables: pc_datadll.Tables,
    out_dir: std.Io.Dir,
) !struct { party: usize, enemies: usize, first_encounter: []const u8, candidates: []const EncounterCandidate } {
    try out_dir.createDirPath(io, "battle");

    // 1. Floor (320x240 tiled from PC FDATA/G/BA1_1P.ZIC)
    const g_raw = try iso.read(io, allocator, "FDATA/G/BA1_1P.ZIC");
    defer allocator.free(g_raw);
    const g_img = try pc_z2.decodeZ2(allocator, g_raw);
    defer g_img.deinit(allocator);
    const g_px = try g_img.frame.renderRgba(allocator, false);
    defer allocator.free(g_px);

    const floor_w: u32 = 320;
    const floor_h: u32 = 240;
    const floor_px = try allocator.alloc(Pixel, @as(usize, floor_w) * floor_h);
    defer allocator.free(floor_px);
    for (0..floor_h) |y| {
        const sy = y % g_img.frame.tex_h;
        for (0..floor_w) |x| {
            const sx = x % g_img.frame.tex_w;
            floor_px[y * floor_w + x] = g_px[sy * g_img.frame.tex_w + sx];
        }
    }
    const floor_png = try rgba_png.encode(allocator, floor_w, floor_h, floor_px);
    defer allocator.free(floor_png);
    try out_dir.writeFile(io, .{ .sub_path = "battle/floor.png", .data = floor_png });

    // 2. Pack initial 6 PC party fighters + up to 48 PC monsters with multi-frame `.ZAC`
    //    attack animations into `battle/actors.png` (2048x2048 -> 16x16 = 256 cells of 128x128).
    const atlas_w: u32 = 2048;
    const atlas_h: u32 = 2048;
    const cells_per_row: usize = atlas_w / 128;
    const max_cells: usize = cells_per_row * (atlas_h / 128);
    const atlas_px = try allocator.alloc(Pixel, @as(usize, atlas_w) * atlas_h);
    defer allocator.free(atlas_px);
    @memset(atlas_px, .{ 0, 0, 0, 0 });

    const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
    const Pose = struct { rect: Rect, anchor_x: i32, anchor_y: i32 };
    const Frame = struct { pose: Pose, ticks: u16 };
    const Vec3 = struct { x: f32, y: f32, z: f32 };
    const Leap = struct { ticks: u16, offset: Vec3, velocity: Vec3 };
    const Motion = struct { approach_start: u16, approach: Leap, impact_tick: u16, return_start: u16, retreat: Leap, duration: u16 };
    const Stats = struct { attack: i32, defense: i32, skill: i32, speed: i32, magic: i32, luck: i32 };
    const Profile = struct {
        id: []const u8,
        name: []const u8,
        max_hp: i32,
        level: u8,
        stats: Stats,
        sprite: Pose,
        attack: []const Frame,
        motion: Motion,
    };

    const makeMotion = struct {
        fn build(total_ticks: u16) Motion {
            const dur = @max(total_ticks, 12);
            const approach_t: u16 = @max(@min(dur / 3, 8), 2);
            const retreat_t: u16 = @max(@min(dur / 3, 8), 2);
            const impact_t: u16 = @max(approach_t, dur / 2);
            const return_t: u16 = @min(@max(impact_t, dur - retreat_t), dur - retreat_t);
            return .{
                .approach_start = 0,
                .approach = .{ .ticks = approach_t, .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = 0, .y = 0, .z = 0 } },
                .impact_tick = impact_t,
                .return_start = return_t,
                .retreat = .{ .ticks = retreat_t, .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = 0, .y = 0, .z = 0 } },
                .duration = dur,
            };
        }
    }.build;

    const party_specs = [_]struct { key: []const u8, stem: []const u8, datadll_idx: usize }{
        .{ .key = "hero", .stem = "SHU", .datadll_idx = 121 },
        .{ .key = "gremio", .stem = "GRE", .datadll_idx = 36 },
        .{ .key = "pahn", .stem = "PAN", .datadll_idx = 73 },
        .{ .key = "cleo", .stem = "CRE", .datadll_idx = 35 },
        .{ .key = "viktor", .stem = "VIC", .datadll_idx = 78 },
        .{ .key = "camille", .stem = "KAM", .datadll_idx = 24 },
    };

    var party_profiles: [party_specs.len]Profile = undefined;
    var cell_idx: usize = 0;
    for (party_specs, &party_profiles) |sp, *out_p| {
        const zac_path = try std.fmt.allocPrint(allocator, "FDATA/PLAYER/{s}.ZAC", .{sp.stem});
        const zdc_path = try std.fmt.allocPrint(allocator, "FDATA/PLAYER/{s}.ZDC", .{sp.stem});
        const zac_raw = try iso.read(io, allocator, zac_path);
        defer allocator.free(zac_raw);
        const zac = try pc_z2.decodeZac(allocator, zac_raw);
        defer zac.deinit(allocator);
        const zdc_raw = try iso.read(io, allocator, zdc_path);
        defer allocator.free(zdc_raw);
        const zdc = try pc_z2.decodeZdcDescriptor(allocator, zdc_raw);
        defer zdc.deinit(allocator);

        // Pack up to 4 real animation frames from the fighter's `.ZAC` (idle + 3 attack frames).
        const pack_count = @min(zac.frames.len, 4);
        var packed_poses: [4]Pose = undefined;
        for (0..pack_count) |fi| {
            const fr = zac.frames[fi];
            const px = try fr.renderRgba(allocator, true);
            defer allocator.free(px);
            const cx = (cell_idx % cells_per_row) * 128;
            const cy = (cell_idx / cells_per_row) * 128;
            const fw = @min(fr.tex_w, 128);
            const fh = @min(fr.tex_h, 128);
            blitRect(atlas_px, atlas_w, px, fr.tex_w, 0, 0, fw, fh, cx, cy, null);
            cell_idx += 1;
            const ax: i32 = if (fi < zdc.frames.len) @intCast(@min(zdc.frames[fi].anchor_x, fw)) else @intCast(fw / 2);
            const ay: i32 = if (fi < zdc.frames.len) @intCast(@min(zdc.frames[fi].anchor_y, fh)) else @intCast(fh - 8);
            packed_poses[fi] = .{
                .rect = .{ .x = @intCast(cx), .y = @intCast(cy), .w = fw, .h = fh },
                .anchor_x = ax,
                .anchor_y = ay,
            };
        }
        const idle_pose = packed_poses[0];
        const atk_count = if (pack_count > 1) pack_count else 1;
        const atk = try allocator.alloc(Frame, atk_count);
        var total_ticks: u16 = 0;
        for (0..atk_count) |fi| {
            const t: u16 = if (atk_count == 1) 16 else 6;
            atk[fi] = .{ .pose = packed_poses[fi], .ticks = t };
            total_ticks += t;
        }

        const has_row = sp.datadll_idx < tables.characters.len;
        const name = if (has_row and tables.characters[sp.datadll_idx].name.len > 0)
            tables.characters[sp.datadll_idx].name
        else
            sp.key;
        const level: u8 = if (has_row) @max(tables.characters[sp.datadll_idx].init_level, 1) else 5;
        const st = if (has_row) tables.characters[sp.datadll_idx].init_stats else [8]u8{ 28, 18, 20, 20, 18, 16, 0, 0 };
        out_p.* = .{
            .id = sp.key,
            .name = name,
            .max_hp = @max(@as(i32, level) * 14 + 30, 40),
            .level = level,
            .stats = .{
                .attack = @max(@as(i32, st[0]) + 10, 12),
                .defense = @max(@as(i32, st[2]) + 8, 8),
                .skill = @max(@as(i32, st[1]), 8),
                .speed = @max(@as(i32, st[3]), 8),
                .magic = @max(@as(i32, st[4]), 8),
                .luck = @max(@as(i32, st[5]), 8),
            },
            .sprite = idle_pose,
            .attack = atk,
            .motion = makeMotion(total_ticks),
        };
    }

    var enemy_list: std.ArrayList(Profile) = .empty;
    for (tables.monsters) |m| {
        if (enemy_list.items.len >= 48 or cell_idx + 3 > max_cells) break;
        if (m.sprite_stem.len == 0) continue;
        var upper_stem: [16]u8 = undefined;
        const slen = @min(m.sprite_stem.len, upper_stem.len);
        for (m.sprite_stem[0..slen], 0..) |c, i| upper_stem[i] = std.ascii.toUpper(c);
        const zac_path = try std.fmt.allocPrint(allocator, "FDATA/MONSTER/{s}.ZAC", .{upper_stem[0..slen]});
        const zac_entry = iso.find(zac_path) orelse continue;
        const zac_raw = try iso.readEntry(io, allocator, zac_entry);
        defer allocator.free(zac_raw);
        const zac = try pc_z2.decodeZac(allocator, zac_raw);
        defer zac.deinit(allocator);
        if (zac.frames.len == 0) continue;

        // Pack up to 3 animation frames per monster (idle + 2 attack frames).
        const pack_count = @min(zac.frames.len, 3);
        var m_poses: [3]Pose = undefined;
        for (0..pack_count) |fi| {
            const fr = zac.frames[fi];
            const px = try fr.renderRgba(allocator, true);
            defer allocator.free(px);
            const cx = (cell_idx % cells_per_row) * 128;
            const cy = (cell_idx / cells_per_row) * 128;
            const fw = @min(fr.tex_w, 128);
            const fh = @min(fr.tex_h, 128);
            blitRect(atlas_px, atlas_w, px, fr.tex_w, 0, 0, fw, fh, cx, cy, null);
            cell_idx += 1;
            m_poses[fi] = .{
                .rect = .{ .x = @intCast(cx), .y = @intCast(cy), .w = fw, .h = fh },
                .anchor_x = @intCast(fw / 2),
                .anchor_y = @intCast(fh - 8),
            };
        }

        const eid = try std.fmt.allocPrint(allocator, "pc_mon_{d}", .{m.index});
        const atk = try allocator.alloc(Frame, pack_count);
        var total_ticks: u16 = 0;
        for (0..pack_count) |fi| {
            const t: u16 = if (pack_count == 1) 16 else 6;
            atk[fi] = .{ .pose = m_poses[fi], .ticks = t };
            total_ticks += t;
        }
        try enemy_list.append(allocator, .{
            .id = eid,
            .name = if (m.name.len > 0) m.name else eid,
            .max_hp = std.math.clamp(@as(i32, m.hp), 10, 9999),
            .level = @intCast(@max(@min(m.level, 99), 1)),
            .stats = .{
                .attack = std.math.clamp(@as(i32, m.stats[0]), 5, 999),
                .defense = std.math.clamp(@as(i32, m.stats[1]), 1, 999),
                .skill = std.math.clamp(@as(i32, m.stats[3]), 5, 999),
                .speed = std.math.clamp(@as(i32, m.stats[2]), 5, 999),
                .magic = std.math.clamp(@as(i32, m.stats[4]), 5, 999),
                .luck = std.math.clamp(@as(i32, m.stats[5]), 5, 999),
            },
            .sprite = m_poses[0],
            .attack = atk,
            .motion = makeMotion(total_ticks),
        });
    }

    const actors_png = try rgba_png.encode(allocator, atlas_w, atlas_h, atlas_px);
    defer allocator.free(actors_png);
    try out_dir.writeFile(io, .{ .sub_path = "battle/actors.png", .data = actors_png });

    const Position = struct { x: f32, y: f32, z: f32 };
    const Encounter = struct { id: []const u8, title: []const u8, enemies: []const []const u8, experience_per_member: u16, positions: []const Position };
    const Scenery = struct { sprite: Pose, position: Position };

    const party_pos = [6]Position{
        .{ .x = -1.5, .y = 0.0, .z = -2.0 },
        .{ .x = 0.0, .y = 0.0, .z = -2.0 },
        .{ .x = 1.5, .y = 0.0, .z = -2.0 },
        .{ .x = -1.5, .y = 0.0, .z = -3.2 },
        .{ .x = 0.0, .y = 0.0, .z = -3.2 },
        .{ .x = 1.5, .y = 0.0, .z = -3.2 },
    };
    const pos1 = [_]Position{.{ .x = 0.0, .y = 0.0, .z = 2.0 }};
    const pos2 = [_]Position{ .{ .x = -1.2, .y = 0.0, .z = 2.0 }, .{ .x = 1.2, .y = 0.0, .z = 2.0 } };
    const pos3 = [_]Position{ .{ .x = -1.6, .y = 0.0, .z = 2.0 }, .{ .x = 0.0, .y = 0.0, .z = 2.4 }, .{ .x = 1.6, .y = 0.0, .z = 2.0 } };

    const e0 = enemy_list.items[0];
    const e1 = enemy_list.items[@min(1, enemy_list.items.len - 1)];
    const e2 = enemy_list.items[@min(2, enemy_list.items.len - 1)];
    const e3 = enemy_list.items[@min(3, enemy_list.items.len - 1)];

    const g0 = [_][]const u8{e0.id};
    const g1 = [_][]const u8{ e1.id, e1.id };
    const g2 = [_][]const u8{ e2.id, e0.id, e2.id };
    const g3 = [_][]const u8{ e3.id, e1.id };
    const encounters = [_]Encounter{
        .{ .id = "pc_enc_0", .title = e0.name, .enemies = &g0, .experience_per_member = 20, .positions = &pos1 },
        .{ .id = "pc_enc_1", .title = e1.name, .enemies = &g1, .experience_per_member = 35, .positions = &pos2 },
        .{ .id = "pc_enc_2", .title = e2.name, .enemies = &g2, .experience_per_member = 50, .positions = &pos3 },
        .{ .id = "pc_enc_3", .title = e3.name, .enemies = &g3, .experience_per_member = 40, .positions = &pos2 },
    };
    const candidates = try allocator.alloc(EncounterCandidate, encounters.len);
    candidates[0] = .{ .id = "pc_enc_0", .enemy_level_sum = e0.level };
    candidates[1] = .{ .id = "pc_enc_1", .enemy_level_sum = @as(u16, e1.level) * 2 };
    candidates[2] = .{ .id = "pc_enc_2", .enemy_level_sum = @as(u16, e2.level) * 2 + e0.level };
    candidates[3] = .{ .id = "pc_enc_3", .enemy_level_sum = @as(u16, e3.level) + e1.level };

    const trial_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-battle-trial/46",
        .atlas = "actors.png",
        .background = "floor.png",
        .party = &party_profiles,
        .enemies = enemy_list.items,
        .encounters = &encounters,
        .party_positions = &party_pos,
        .formation_slots = party_pos,
        .camera = .{
            .transform = [3][4]f32{
                .{ 1, 0, 0, 0 },
                .{ 0, 0.9, -0.4, 2.0 },
                .{ 0, 0.4, 0.9, 8.0 },
            },
            .focal_length = 256.0,
            .center_x = 160.0,
            .center_y = 120.0,
        },
        .sprite_scale = @as(f32, 1.0),
        .scenery = &[_]Scenery{},
    });
    try out_dir.writeFile(io, .{ .sub_path = "battle/trial.zon", .data = trial_zon });

    return .{ .party = party_profiles.len, .enemies = enemy_list.items.len, .first_encounter = "pc_enc_0", .candidates = candidates };
}

fn emitSpellScenes(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *pc_iso.PcIso,
    out_dir: std.Io.Dir,
) !usize {
    const atlas_w: u32 = 2048;
    const atlas_h: u32 = 1024;
    const cells_per_row: usize = atlas_w / 128; // 16
    const max_cells: usize = cells_per_row * (atlas_h / 128); // 128
    const atlas_px = try allocator.alloc(Pixel, @as(usize, atlas_w) * atlas_h);
    defer allocator.free(atlas_px);
    @memset(atlas_px, .{ 0, 0, 0, 0 });

    const EntryRec = struct { x: i32, y: i32, w: i32, h: i32, dx: i32, dy: i32 };
    const SampleRec = struct {
        visible: bool = true,
        piece: ?u16 = null,
        position: [3]i32 = .{ 0, 0, 0 },
        scale: [3]i32 = .{ 4096, 4096, 4096 },
        angles: [3]i32 = .{ 0, 0, 0 },
        node_angles: [3]i32 = .{ 0, 0, 1 },
        size: i32 = 4096,
        tint: [3]u8 = .{ 127, 127, 127 },
    };
    const AnchorKind = enum { target };
    const BlendKind = enum { additive };
    const ObjRec = struct { anchor: AnchorKind = .target, track: u16 = 0, blend: BlendKind = .additive };
    const EmptyStruct = struct {};
    const ProgRec = struct {
        impact: u16,
        duration: u16,
        initial_draws: u8 = 0,
        tracks: []const []const SampleRec,
        objects: []const ObjRec,
        cameras: []const EmptyStruct = &.{},
        meshes: []const EmptyStruct = &.{},
        wash: []const [3]u16,
        wash_blend: BlendKind = .additive,
    };
    const SpellRec = struct {
        id: []const u8,
        name: []const u8,
        program: ProgRec,
    };

    var entries: std.ArrayList(EntryRec) = .empty;
    var pieces: std.ArrayList([]const u16) = .empty;
    var spells: std.ArrayList(SpellRec) = .empty;
    var cell_idx: usize = 0;

    for (iso.entries) |entry| {
        if (spells.items.len >= 32 or cell_idx + 4 > max_cells) break;
        if (!std.mem.startsWith(u8, entry.path, "FDATA/MAGIC/") or !std.mem.endsWith(u8, entry.path, ".ZAC")) continue;
        const raw = iso.readEntry(io, allocator, entry) catch continue;
        defer allocator.free(raw);
        const zac = pc_z2.decodeZac(allocator, raw) catch continue;
        defer zac.deinit(allocator);
        if (zac.frames.len == 0) continue;

        const base_name = entry.path["FDATA/MAGIC/".len .. entry.path.len - 4];
        const lower_id = try allocator.alloc(u8, "pc_magic_".len + base_name.len);
        @memcpy(lower_id[0.."pc_magic_".len], "pc_magic_");
        for (base_name, 0..) |c, ci| lower_id["pc_magic_".len + ci] = std.ascii.toLower(c);

        const pack_n = @min(zac.frames.len, 4);
        const first_piece: u16 = @intCast(pieces.items.len);
        for (0..pack_n) |fi| {
            const fr = zac.frames[fi];
            const px = try fr.renderRgba(allocator, true);
            defer allocator.free(px);
            const fw = @min(fr.tex_w, 128);
            const fh = @min(fr.tex_h, 128);
            if (fw == 0 or fh == 0) continue;
            const cx = (cell_idx % cells_per_row) * 128;
            const cy = (cell_idx / cells_per_row) * 128;
            blitRect(atlas_px, atlas_w, px, fr.tex_w, 0, 0, fw, fh, cx, cy, null);
            cell_idx += 1;

            const e_idx: u16 = @intCast(entries.items.len);
            try entries.append(allocator, .{
                .x = @intCast(cx),
                .y = @intCast(cy),
                .w = @intCast(fw),
                .h = @intCast(fh),
                .dx = -@as(i32, @intCast(fw / 2)),
                .dy = -@as(i32, @intCast(fh / 2)),
            });
            const p = try allocator.alloc(u16, 1);
            p[0] = e_idx;
            try pieces.append(allocator, p);
        }
        const packed_frames: usize = pieces.items.len - first_piece;
        if (packed_frames == 0) continue;

        const dur: u16 = @intCast(packed_frames * 6);
        const samples = try allocator.alloc(SampleRec, dur);
        for (0..dur) |t| {
            const f_off: u16 = @intCast(@min(t / 6, packed_frames - 1));
            samples[t] = .{ .piece = first_piece + f_off };
        }
        const tracks = try allocator.alloc([]const SampleRec, 1);
        tracks[0] = samples;
        const objs = try allocator.alloc(ObjRec, 1);
        objs[0] = .{};
        const wash = try allocator.alloc([3]u16, dur);
        @memset(wash, .{ 0, 0, 0 });

        try spells.append(allocator, .{
            .id = lower_id,
            .name = base_name,
            .program = .{
                .impact = @max(dur / 2, 1),
                .duration = dur,
                .tracks = tracks,
                .objects = objs,
                .wash = wash,
            },
        });
    }
    if (spells.items.len == 0) return 0;

    const png = try rgba_png.encode(allocator, atlas_w, atlas_h, atlas_px);
    defer allocator.free(png);
    try out_dir.writeFile(io, .{ .sub_path = "battle/spell_effects.png", .data = png });

    const spells_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-spell-scenes/53",
        .atlas = "spell_effects.png",
        .entries = entries.items,
        .pieces = pieces.items,
        .spells = spells.items,
    });
    try out_dir.writeFile(io, .{ .sub_path = "battle/spells.zon", .data = spells_zon });
    return spells.items.len;
}

fn emitPartyCatalogue(
    io: std.Io,
    allocator: std.mem.Allocator,
    tables: pc_datadll.Tables,
    out_dir: std.Io.Dir,
) !void {
    try out_dir.createDirPath(io, "party");
    const Slot = enum { head, body, shield, accessory };
    const CatItem = struct { id: []const u8, uses: u16, slot: ?Slot, locked: bool, identified: bool };
    const CatWeapon = struct { level: u8, names: [16]?[]const u8, powers: [16]u16 };
    const CatStatus = enum { healthy };
    const WeaponElement = enum { none };
    const CatSeed = struct {
        hp: u16,
        max_hp: u16,
        level: u8,
        experience: u32,
        stats: [6]u16,
        status: ?CatStatus,
        charges: [4]u16,
        inventory: []const CatItem,
        weapon: CatWeapon,
        rune_name: ?[]const u8,
        rune_source_id: u8,
        rune_unresolved: bool,
        rune_locked: bool,
        weapon_element: WeaponElement,
        weapon_fragments: [5]u8,
    };
    const CatChar = struct {
        id: []const u8,
        name: []const u8,
        source_character_id: u32,
        growth: [6]u4,
        seed: CatSeed,
    };

    const named_ids = [_]struct { id: []const u8, datadll_idx: usize }{
        .{ .id = "hero", .datadll_idx = 121 },
        .{ .id = "gremio", .datadll_idx = 36 },
        .{ .id = "pahn", .datadll_idx = 73 },
        .{ .id = "cleo", .datadll_idx = 35 },
        .{ .id = "viktor", .datadll_idx = 78 },
        .{ .id = "camille", .datadll_idx = 24 },
        .{ .id = "ted", .datadll_idx = 69 },
    };

    var chars: [78]CatChar = undefined;
    var used: [160]bool = @splat(false);
    var out_idx: usize = 0;

    const buildEntry = struct {
        fn make(alloc: std.mem.Allocator, tbls: pc_datadll.Tables, id: []const u8, dd_idx: usize) !CatChar {
            const has = dd_idx < tbls.characters.len;
            const c = if (has) tbls.characters[dd_idx] else undefined;
            const name = if (has and c.name.len > 0) c.name else id;
            const lv: u8 = if (has) @max(c.init_level, 1) else 1;
            const hp: u16 = @intCast(@max(@as(u32, lv) * 14 + 30, 30));
            const st = if (has) c.init_stats else [8]u8{ 15, 15, 15, 15, 12, 12, 0, 0 };
            var growth: [6]u4 = @splat(2);
            if (has) {
                for (0..6) |g| growth[g] = @intCast(@min(c.growth[g], 15));
            }
            var wnames: [16]?[]const u8 = @splat(null);
            var wpowers: [16]u16 = undefined;
            for (0..16) |lvl| {
                wpowers[lvl] = @intCast(5 + (lvl + 1) * 8);
                if (dd_idx < tbls.weapons.len) {
                    const w = tbls.weapons[dd_idx];
                    wnames[lvl] = if (lvl + 1 >= w.tier3_level and w.tier3_name.len > 0)
                        w.tier3_name
                    else if (lvl + 1 >= w.tier2_level and w.tier2_name.len > 0)
                        w.tier2_name
                    else if (w.tier1_name.len > 0)
                        w.tier1_name
                    else
                        "Weapon";
                } else {
                    wnames[lvl] = "Weapon";
                }
            }
            _ = alloc;
            return .{
                .id = id,
                .name = name,
                .source_character_id = @intCast(dd_idx),
                .growth = growth,
                .seed = .{
                    .hp = hp,
                    .max_hp = hp,
                    .level = lv,
                    .experience = 0,
                    .stats = .{ st[0], st[1], st[2], st[3], st[4], st[5] },
                    .status = .healthy,
                    .charges = .{ 0, 0, 0, 0 },
                    .inventory = &.{},
                    .weapon = .{ .level = if (has) @max(@min(c.init_weapon_level, 16), 1) else 1, .names = wnames, .powers = wpowers },
                    .rune_name = null,
                    .rune_source_id = 0,
                    .rune_unresolved = false,
                    .rune_locked = std.mem.eql(u8, id, "ted"),
                    .weapon_element = .none,
                    .weapon_fragments = .{ 0, 0, 0, 0, 0 },
                },
            };
        }
    }.make;

    for (named_ids) |n| {
        chars[out_idx] = try buildEntry(allocator, tables, n.id, n.datadll_idx);
        if (n.datadll_idx < used.len) used[n.datadll_idx] = true;
        out_idx += 1;
    }
    var dd_i: usize = 0;
    while (out_idx < chars.len) : (dd_i += 1) {
        if (dd_i < used.len and used[dd_i]) continue;
        const cid = try std.fmt.allocPrint(allocator, "pc_char_{d}", .{dd_i});
        chars[out_idx] = try buildEntry(allocator, tables, cid, dd_i);
        out_idx += 1;
    }

    const cat_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-party-source-facts/1",
        .characters = &chars,
    });
    try out_dir.writeFile(io, .{ .sub_path = "party/catalogue.zon", .data = cat_zon });

    const cat_sha = pc_iso.sha256Hex(cat_zon);
    const bind_zon = try zon.stringifyAlloc(allocator, .{
        .catalogue_sha256 = &cat_sha,
        .source = .{
            .schema = "suikoden-magic-ownership-bindings/pc-1",
            .roster_content_sha256 = &cat_sha,
            .ted = .{
                .character_id = "ted",
                .source_character_id = @as(u32, 69),
                .source_rune_id = @as(u8, 32),
                .rune_id = "masked_rune_32",
                .display_name = "??????",
                .locked = true,
            },
        },
    });
    try out_dir.writeFile(io, .{ .sub_path = "party/ownership_bindings.zon", .data = bind_zon });
}

fn emitTitleAndDice(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !void {
    // 1. Title screen media (`title/*.png` + `title/title.wav` + `title/title.zon`)
    try out_dir.createDirPath(io, "title");
    const title_imgs = [_]struct { src: []const u8, dst: []const u8 }{
        .{ .src = "DATA/WALL/GSKG0.CBM", .dst = "title/water.png" },
        .{ .src = "DATA/DRAFLY/CLOUD.CBM", .dst = "title/clouds.png" },
        .{ .src = "DATA/CHARA/HERO.CBM", .dst = "title/hero_spin.png" },
        .{ .src = "DATA/WALL/LOGOFRAME.CBM", .dst = "title/logo.png" },
        .{ .src = "DATA/WALL/NOLOGO.CBM", .dst = "title/push_start.png" },
        .{ .src = "DATA/ENDING/THE_END.CBM", .dst = "title/copyright.png" },
    };
    for (title_imgs) |spec| {
        const raw = iso.read(io, allocator, spec.src) catch continue;
        defer allocator.free(raw);
        const bmp = pc_szdd.decodeCbm(allocator, raw) catch continue;
        defer bmp.deinit(allocator);
        const png = try rgba_png.encode(allocator, bmp.width, bmp.height, bmp.pixels);
        defer allocator.free(png);
        try out_dir.writeFile(io, .{ .sub_path = spec.dst, .data = png });
    }
    const title_wav = try iso.read(io, allocator, "DATA/MUSIC/43.WAV");
    defer allocator.free(title_wav);
    try out_dir.writeFile(io, .{ .sub_path = "title/title.wav", .data = title_wav });
    const title_sha = pc_iso.sha256Hex(title_wav);
    const title_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-title/1",
        .release = @tagName(iso.info.release),
        .music_source = "DATA/MUSIC/43.WAV",
        .music_sha256 = &title_sha,
    });
    try out_dir.writeFile(io, .{ .sub_path = "title/title.zon", .data = title_zon });

    // 2. Kaku Chinchirorin Dice presentation (`dice/faces.png`, `dice/portraits.png`, `dice/presentation.zon`)
    try out_dir.createDirPath(io, "dice");
    const faces_w: u32 = 96;
    const faces_h: u32 = 16;
    const faces_px = try allocator.alloc(Pixel, @as(usize, faces_w) * faces_h);
    defer allocator.free(faces_px);
    @memset(faces_px, .{ 255, 255, 255, 255 });
    for (0..6) |fi| {
        const dpath = try std.fmt.allocPrint(allocator, "DATA/DICE/DICE{d}.ZIM", .{fi + 1});
        if (iso.read(io, allocator, dpath)) |draw| {
            defer allocator.free(draw);
            if (pc_z2.decodeZ2(allocator, draw)) |zimg| {
                defer zimg.deinit(allocator);
                const px = try zimg.frame.renderRgba(allocator, false);
                defer allocator.free(px);
                const w = @min(zimg.frame.tex_w, 16);
                const h = @min(zimg.frame.tex_h, 16);
                blitRect(faces_px, faces_w, px, zimg.frame.tex_w, 0, 0, w, h, fi * 16, 0, null);
            } else |_| {}
        } else |_| {}
    }
    const faces_png = try rgba_png.encode(allocator, faces_w, faces_h, faces_px);
    defer allocator.free(faces_png);
    try out_dir.writeFile(io, .{ .sub_path = "dice/faces.png", .data = faces_png });

    const port_w: u32 = 128;
    const port_h: u32 = 64;
    const port_px = try allocator.alloc(Pixel, @as(usize, port_w) * port_h);
    defer allocator.free(port_px);
    @memset(port_px, .{ 0, 0, 0, 255 });
    for ([_][]const u8{ "DATA/CHARA/FACE/TAI.CBM", "DATA/CHARA/FACE/HERO.CBM" }, 0..) |ppath, pi| {
        if (iso.read(io, allocator, ppath)) |praw| {
            defer allocator.free(praw);
            if (pc_szdd.decodeCbm(allocator, praw)) |pbmp| {
                defer pbmp.deinit(allocator);
                const w = @min(pbmp.width, 64);
                const h = @min(pbmp.height, 64);
                blitRect(port_px, port_w, pbmp.pixels, pbmp.width, 0, 0, w, h, pi * 64, 0, null);
            } else |_| {}
        } else |_| {}
    }
    const port_png = try rgba_png.encode(allocator, port_w, port_h, port_px);
    defer allocator.free(port_png);
    try out_dir.writeFile(io, .{ .sub_path = "dice/portraits.png", .data = port_png });

    const TokenKind = enum { glyph, newline, page, player_name };
    const Token = struct { kind: TokenKind, text: ?[]const u8 = null, value: ?u16 = null };
    const TextMsg = struct { id: []const u8, tokens: []const Token };
    const makeAscii = struct {
        fn run(alloc: std.mem.Allocator, id: []const u8, s: []const u8) !TextMsg {
            const toks = try alloc.alloc(Token, s.len);
            for (s, toks) |ch, *dst| {
                if (ch == '\n') {
                    dst.* = .{ .kind = .newline };
                } else {
                    const g = try alloc.alloc(u8, 1);
                    g[0] = ch;
                    dst.* = .{ .kind = .glyph, .text = g };
                }
            }
            return .{ .id = id, .tokens = toks };
        }
    }.run;

    const DiceRect = struct { x: i32, y: i32, width: i32, height: i32 };
    const DiceFace = struct { id: u3, x: u8, y: u8, width: u8, height: u8, vertices: [4]u3 };
    const DicePose = struct { center_x: i16, center_y: i16, angles: [3]i16 };
    const PortraitRole = enum { opponent, hero };
    const DicePortrait = struct { role: PortraitRole, x: i32, y: i32, width: i32, height: i32, screen: DiceRect, mirror: bool, depth_key: u8 };
    const Pace = struct { normal: u8, pressed: u8 };

    const dice_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-dice-presentation/8",
        .faces = [6]DiceFace{
            .{ .id = 1, .x = 0, .y = 0, .width = 16, .height = 16, .vertices = .{ 0, 1, 2, 3 } },
            .{ .id = 2, .x = 16, .y = 0, .width = 16, .height = 16, .vertices = .{ 4, 5, 6, 7 } },
            .{ .id = 3, .x = 32, .y = 0, .width = 16, .height = 16, .vertices = .{ 0, 1, 5, 4 } },
            .{ .id = 4, .x = 48, .y = 0, .width = 16, .height = 16, .vertices = .{ 2, 3, 7, 6 } },
            .{ .id = 5, .x = 64, .y = 0, .width = 16, .height = 16, .vertices = .{ 0, 3, 7, 4 } },
            .{ .id = 6, .x = 80, .y = 0, .width = 16, .height = 16, .vertices = .{ 1, 2, 6, 5 } },
        },
        .model = .{
            .vertices = [8][3]i16{
                .{ -10, -10, -10 }, .{ 10, -10, -10 }, .{ 10, 10, -10 }, .{ -10, 10, -10 },
                .{ -10, -10, 10 },  .{ 10, -10, 10 },  .{ 10, 10, 10 },  .{ -10, 10, 10 },
            },
            .coordinate_divisor = @as(i16, 10),
            .depth_origin = @as(i16, 200),
        },
        .initial_poses = [3]DicePose{
            .{ .center_x = 136, .center_y = 128, .angles = .{ 0, 0, 0 } },
            .{ .center_x = 160, .center_y = 128, .angles = .{ 0, 1024, 0 } },
            .{ .center_x = 184, .center_y = 128, .angles = .{ 1024, 0, 0 } },
        },
        .portraits = [2]DicePortrait{
            .{ .role = .opponent, .x = 0, .y = 0, .width = 64, .height = 64, .screen = .{ .x = 4, .y = 23, .width = 64, .height = 64 }, .mirror = true, .depth_key = 1 },
            .{ .role = .hero, .x = 64, .y = 0, .width = 64, .height = 64, .screen = .{ .x = 4, .y = 163, .width = 64, .height = 64 }, .mirror = true, .depth_key = 1 },
        },
        .settled_angles = [6][3]i16{
            .{ 0, 0, 0 },     .{ 0, 2048, 0 }, .{ 1024, 0, 0 },
            .{ -1024, 0, 0 }, .{ 0, 1024, 0 }, .{ 0, -1024, 0 },
        },
        .entry_messages = .{
            .rules_question = try makeAscii(allocator, "rules_question", "Need rules?"),
            .rules = try makeAscii(allocator, "rules", "Roll 3 dice."),
            .fixed_notice = try makeAscii(allocator, "fixed_notice", "Let's roll."),
        },
        .result_messages = .{
            .player_hands = [6]TextMsg{
                try makeAscii(allocator, "p1", "1!"), try makeAscii(allocator, "p2", "2!"),
                try makeAscii(allocator, "p3", "3!"), try makeAscii(allocator, "p4", "4!"),
                try makeAscii(allocator, "p5", "5!"), try makeAscii(allocator, "p6", "6!"),
            },
            .dealer_hands = [6]TextMsg{
                try makeAscii(allocator, "d1", "1!"), try makeAscii(allocator, "d2", "2!"),
                try makeAscii(allocator, "d3", "3!"), try makeAscii(allocator, "d4", "4!"),
                try makeAscii(allocator, "d5", "5!"), try makeAscii(allocator, "d6", "6!"),
            },
            .escaped = try makeAscii(allocator, "escaped", "Piss!"),
            .straight_receive = try makeAscii(allocator, "str_recv", "4-5-6!"),
            .straight_pay = try makeAscii(allocator, "str_pay", "1-2-3!"),
            .storm_pay = try makeAscii(allocator, "stm_pay", "Storm!"),
            .storm_receive = try makeAscii(allocator, "stm_recv", "Storm!"),
            .zero_score = try makeAscii(allocator, "zero", "No score."),
            .player_turn = try makeAscii(allocator, "pturn", "Your roll."),
            .dealer_turn = try makeAscii(allocator, "dturn", "My roll."),
            .farewell = try makeAscii(allocator, "bye", "See you."),
            .player_win = try makeAscii(allocator, "pwin", "You win!"),
            .dealer_win = try makeAscii(allocator, "dwin", "I win!"),
            .draw = try makeAscii(allocator, "draw", "Draw."),
            .bankrupt = try makeAscii(allocator, "broke", "Out of potch."),
            .tie_notice = try makeAscii(allocator, "tie", "Tie."),
            .player_straight_pay = try makeAscii(allocator, "pstr_pay", "1-2-3!"),
            .player_straight_receive = try makeAscii(allocator, "pstr_recv", "4-5-6!"),
        },
        .hud = .{ .box = .{ .x = 170, .y = 190, .width = 112, .height = 24 }, .bet_label = "BET     ", .money_label = "MONEY   ", .number_columns = @as(u8, 6) },
        .cursor = .{ .offsets = [4][2]i16{ .{ 0, 0 }, .{ 0, 0 }, .{ -6, 8 }, .{ 6, 8 } }, .colors = [4][3]u8{ .{ 255, 0, 0 }, .{ 255, 0, 0 }, .{ 0, 0, 0 }, .{ 0, 0, 0 } } },
        .entry_layout = .{
            .box = .{ .x = 82, .y = 34, .width = 240, .height = 48 },
            .transition_ticks = @as(u8, 14),
            .choices = .{ .x = 80, .y = 190, .width = 40, .height = 24, .text = " YES\n NO" },
            .pacing = [3]Pace{ .{ .normal = 1, .pressed = 0 }, .{ .normal = 3, .pressed = 1 }, .{ .normal = 5, .pressed = 2 } },
        },
    });
    try out_dir.writeFile(io, .{ .sub_path = "dice/presentation.zon", .data = dice_zon });
}

const RoomEventSeed = struct {
    room_id: []const u8,
    dll_name: []const u8,
    width: i32,
    height: i32,
    spawn_x: i32,
    spawn_y: i32,
    messages: []const []const u8,
};

fn emitFieldEvents(
    io: std.Io,
    allocator: std.mem.Allocator,
    seeds: []const RoomEventSeed,
    first_encounter: []const u8,
    out_dir: std.Io.Dir,
) !void {
    if (seeds.len == 0) return;
    const hash = "0000000000000000000000000000000000000000000000000000000000000000";
    const Storage = enum { scenario };
    const StoryValuePop = struct { id: []const u8, storage: Storage, byte_index: u8 };
    const StoryValueIr = struct { id: []const u8, storage: Storage, byte_index: u8, initial: u8 };
    const PopProgram = struct { id: []const u8, namespace: []const u8, content_id: []const u8 };
    const FlagRef = struct { id: []const u8, mask: u8 };
    const Axis = enum { x, y };
    const Coord = struct { axis: Axis, first: u8, last: u8 };
    const TermKind = enum { story_mask_clear, coordinate_range };
    const Term = struct { kind: TermKind, flag: ?FlagRef = null, coordinate: ?Coord = null };
    const PtrState = enum { null, present };
    const TriggerKind = enum { ordinary };
    const StatusKind = enum { resolved };
    const RoleKind = enum { event };
    const PlacementKind = enum { not_applicable };
    const WaitKind = enum { box_closed, text };
    const WaitRef = struct { kind: WaitKind, id: []const u8 };
    const CmdKind = enum { open_box, text, wait_for_accept, close_box, story_or, battle, end_stream };
    const Cmd = struct {
        kind: CmdKind,
        box: ?u8 = null,
        text: ?[]const u8 = null,
        requires: ?WaitRef = null,
        wait: ?WaitRef = null,
        flag: ?FlagRef = null,
        battle: ?[]const u8 = null,
    };
    const IrTrigger = enum { none };
    const IrProg = struct { id: []const u8, entity: u8, entry: TriggerKind, trigger: IrTrigger, conditions: []const Term, commands: []const Cmd };
    const TokKind = enum { glyph, newline };
    const Tok = struct { kind: TokKind, text: ?[]const u8 = null };
    const TextRec = struct { id: []const u8, tokens: []const Tok };
    const AnchorPoint = struct { x: i32, y: i32 };
    const AnchorRec = struct { program: []const u8, command: usize, box: u8, point: AnchorPoint };
    const PaceCfg = struct { normal_pace: u8, pressed_pace: u8 };
    const SpeedKind = enum { normal };
    const EmptyStr = []const u8;
    const EmptyStruct = struct {};

    const tokenizeUtf8 = struct {
        fn run(alloc: std.mem.Allocator, s: []const u8) ![]const Tok {
            var toks: std.ArrayList(Tok) = .empty;
            const view = std.unicode.Utf8View.init(s) catch return toks.toOwnedSlice(alloc);
            var it = view.iterator();
            while (it.nextCodepointSlice()) |cp_slice| {
                if (toks.items.len >= 320) break;
                if (cp_slice.len == 1 and cp_slice[0] == '\n') {
                    try toks.append(alloc, .{ .kind = .newline });
                } else {
                    try toks.append(alloc, .{ .kind = .glyph, .text = cp_slice });
                }
            }
            return toks.toOwnedSlice(alloc);
        }
    }.run;

    const DialogueRec = struct {
        schema: []const u8,
        content_sha256: []const u8,
        anchors: []const AnchorRec,
        texts: []const TextRec,
        prefixes: []const EmptyStruct,
        images: []const EmptyStruct,
        descriptor_changes: []const EmptyStruct,
        configuration: [3]PaceCfg,
        default_speed: SpeedKind,
    };
    const PopEntity = struct {
        id: []const u8,
        source_order: u16,
        record_role: RoleKind,
        population_candidate: bool,
        source_character_id: ?u16,
        resource_id: ?u16,
        resource_domain: ?EmptyStr,
        position: struct { source_x: i32, source_y: i32, x: i32, y: i32, placement: PlacementKind },
        classification: struct { pointer_state: PtrState, terms: []const Term },
        event_selection: struct { pointer_state: PtrState, terms: []const Term },
        trigger: TriggerKind,
        initialization_order: ?u16,
        event: struct { reference: []const u8, status: StatusKind, program_id: []const u8 },
    };
    const RoomEventPacket = struct {
        room: []const u8,
        dialogue: ?DialogueRec,
        population: struct {
            schema: []const u8,
            id: []const u8,
            content_sha256: []const u8,
            source: struct { file: []const u8, lba: u32, size: u32, sha256: []const u8, room: u16 },
            coordinate_contract: struct {
                source_units: []const u8,
                pixel_units: []const u8,
                source_to_pixel: []const u8,
                axes: []const u8,
                origin: []const u8,
                source_coordinate_max: u16,
                pixel_coordinate_max: u16,
                room_half_width: u16,
                room_half_height: u16,
            },
            duplicate_policy: []const u8,
            story_values: []const StoryValuePop,
            programs: []const PopProgram,
            entities: []const PopEntity,
        },
        content: struct {
            schema: []const u8,
            id: []const u8,
            content_sha256: []const u8,
            story_values: []const StoryValueIr,
            texts: []const TextRec,
            programs: []const IrProg,
        },
    };

    var rooms_out: std.ArrayList(RoomEventPacket) = .empty;
    for (seeds, 0..) |seed, si| {
        const half_w: u16 = @intCast(@divTrunc(seed.width, 8));
        const half_h: u16 = @intCast(@divTrunc(seed.height, 8));
        const trig_x: u8 = @intCast(@min(@max(@divTrunc(seed.spawn_x, 8), 1), @min(half_w -| 1, 250)));
        const trig_y: u8 = @intCast(@min(@max(@divTrunc(seed.spawn_y, 8) -| 2, 1), @min(half_h -| 1, 250)));
        const flag_byte: u8 = @intCast(1 + (si % 30));
        const flag_id = try std.fmt.allocPrint(allocator, "scenario_{d:0>4}", .{flag_byte});
        const prog_id = try std.fmt.allocPrint(allocator, "pc_story_{s}", .{seed.room_id});
        const content_id = try std.fmt.allocPrint(allocator, "pc_events_{s}", .{seed.room_id});
        const ent_id = try std.fmt.allocPrint(allocator, "pc_trigger_{s}", .{seed.room_id});
        const pop_id = try std.fmt.allocPrint(allocator, "pc_pop_{s}", .{seed.room_id});
        const ref_id = try std.fmt.allocPrint(allocator, "pc_stream_{s}", .{seed.room_id});

        // Build up to 3 localized UTF-8 dialogue lines from this area's extracted `MessageOut` scripts!
        var text_recs: std.ArrayList(TextRec) = .empty;
        for (seed.messages) |msg| {
            if (text_recs.items.len >= 3) break;
            const toks = try tokenizeUtf8(allocator, msg);
            if (toks.len == 0) continue;
            const tid = try std.fmt.allocPrint(allocator, "{s}_m{d}", .{ seed.room_id, text_recs.items.len });
            try text_recs.append(allocator, .{ .id = tid, .tokens = toks });
        }

        var cmds: std.ArrayList(Cmd) = .empty;
        var dialogue_opt: ?DialogueRec = null;
        const texts_slice = try text_recs.toOwnedSlice(allocator);
        if (texts_slice.len > 0) {
            try cmds.append(allocator, .{ .kind = .open_box, .box = 0, .requires = .{ .kind = .box_closed, .id = "box_0" } });
            for (texts_slice) |tr| {
                try cmds.append(allocator, .{ .kind = .text, .box = 0, .text = tr.id, .wait = .{ .kind = .text, .id = tr.id } });
                try cmds.append(allocator, .{ .kind = .wait_for_accept });
            }
            try cmds.append(allocator, .{ .kind = .close_box, .box = 0 });
            const anchors = try allocator.alloc(AnchorRec, 1);
            anchors[0] = .{
                .program = prog_id,
                .command = 0,
                .box = 0,
                .point = .{
                    .x = std.math.clamp(@divTrunc(seed.spawn_x, 8) * 8, 0, 2040),
                    .y = std.math.clamp(@divTrunc(seed.spawn_y, 8) * 8, 0, 2040),
                },
            };
            dialogue_opt = .{
                .schema = "suikoden-field-dialogue/pc-1",
                .content_sha256 = hash,
                .anchors = anchors,
                .texts = texts_slice,
                .prefixes = &.{},
                .images = &.{},
                .descriptor_changes = &.{},
                .configuration = @splat(.{ .normal_pace = 3, .pressed_pace = 1 }),
                .default_speed = .normal,
            };
        }
        try cmds.append(allocator, .{ .kind = .story_or, .flag = .{ .id = flag_id, .mask = 2 } });
        if (si == 0) {
            try cmds.append(allocator, .{ .kind = .battle, .battle = first_encounter });
        }
        try cmds.append(allocator, .{ .kind = .story_or, .flag = .{ .id = flag_id, .mask = 1 } });
        try cmds.append(allocator, .{ .kind = .end_stream });

        const sv_pop = try allocator.alloc(StoryValuePop, 1);
        sv_pop[0] = .{ .id = flag_id, .storage = .scenario, .byte_index = flag_byte };
        const sv_ir = try allocator.alloc(StoryValueIr, 1);
        sv_ir[0] = .{ .id = flag_id, .storage = .scenario, .byte_index = flag_byte, .initial = 0 };
        const p_progs = try allocator.alloc(PopProgram, 1);
        p_progs[0] = .{ .id = prog_id, .namespace = "suikoden-event-ir/1", .content_id = content_id };
        const sel_terms = try allocator.alloc(Term, 3);
        sel_terms[0] = .{ .kind = .story_mask_clear, .flag = .{ .id = flag_id, .mask = 2 } };
        sel_terms[1] = .{ .kind = .coordinate_range, .coordinate = .{ .axis = .x, .first = trig_x, .last = trig_x } };
        sel_terms[2] = .{ .kind = .coordinate_range, .coordinate = .{ .axis = .y, .first = trig_y, .last = trig_y } };
        const ents = try allocator.alloc(PopEntity, 1);
        ents[0] = .{
            .id = ent_id,
            .source_order = 0,
            .record_role = .event,
            .population_candidate = false,
            .source_character_id = null,
            .resource_id = null,
            .resource_domain = null,
            .position = .{ .source_x = 0, .source_y = 0, .x = 0, .y = 0, .placement = .not_applicable },
            .classification = .{ .pointer_state = .null, .terms = &.{} },
            .event_selection = .{ .pointer_state = .present, .terms = sel_terms },
            .trigger = .ordinary,
            .initialization_order = null,
            .event = .{ .reference = ref_id, .status = .resolved, .program_id = prog_id },
        };
        const ir_progs = try allocator.alloc(IrProg, 1);
        ir_progs[0] = .{
            .id = prog_id,
            .entity = 0,
            .entry = .ordinary,
            .trigger = .none,
            .conditions = &.{},
            .commands = try cmds.toOwnedSlice(allocator),
        };

        try rooms_out.append(allocator, .{
            .room = seed.room_id,
            .dialogue = dialogue_opt,
            .population = .{
                .schema = "suikoden-scene-population/2",
                .id = pop_id,
                .content_sha256 = hash,
                .source = .{ .file = seed.dll_name, .lba = 0, .size = 1, .sha256 = hash, .room = 0 },
                .coordinate_contract = .{
                    .source_units = "half_cell",
                    .pixel_units = "pixel",
                    .source_to_pixel = "pixel = source * 8",
                    .axes = "x_right_y_down",
                    .origin = "room_top_left",
                    .source_coordinate_max = 255,
                    .pixel_coordinate_max = 2040,
                    .room_half_width = half_w,
                    .room_half_height = half_h,
                },
                .duplicate_policy = "preserve_source_records",
                .story_values = sv_pop,
                .programs = p_progs,
                .entities = ents,
            },
            .content = .{
                .schema = "suikoden-event-ir/1",
                .id = content_id,
                .content_sha256 = hash,
                .story_values = sv_ir,
                .texts = texts_slice,
                .programs = ir_progs,
            },
        });
    }

    const fe_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-battle-field-events",
        .rooms = rooms_out.items,
    });
    try out_dir.writeFile(io, .{ .sub_path = "battle/field_events.zon", .data = fe_zon });
}

const RoomBgmAssign = struct {
    room: []const u8,
    track_id: u8,
};

fn emitRegionBgmAndSfx(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *pc_iso.PcIso,
    room_bgms: []const RoomBgmAssign,
    out_dir: std.Io.Dir,
) !void {
    // 1. `audio/region_bgm.zon` (`suikoden-region-bgm/1`) + `audio/bgm/track_<id>.wav` + 16 Kasios jukebox tracks!
    try out_dir.createDirPath(io, "audio/bgm");
    const TrackRec = struct {
        id: []const u8,
        path: []const u8,
        sample_rate: u32,
        frames: u32,
        loop_start_frame: u32 = 0,
        volume: u8 = 127,
        title: ?[]const u8 = null,
    };
    const RoomRec = struct { room: []const u8, track: []const u8 };

    var seen: [128]bool = @splat(false);
    var tracks: std.ArrayList(TrackRec) = .empty;
    var jukebox_ids: [16][]const u8 = undefined;

    const addTrack = struct {
        fn run(
            io_ctx: std.Io,
            alloc: std.mem.Allocator,
            iso_ctx: *pc_iso.PcIso,
            dir: std.Io.Dir,
            seen_arr: *[128]bool,
            out: *std.ArrayList(TrackRec),
            tid: u8,
            title: ?[]const u8,
        ) ![]const u8 {
            const key = try std.fmt.allocPrint(alloc, "pc_bgm_{d}", .{tid});
            if (seen_arr[tid]) return key;
            const src = try std.fmt.allocPrint(alloc, "DATA/MUSIC/{d}.WAV", .{tid});
            const raw = try iso_ctx.read(io_ctx, alloc, src);
            defer alloc.free(raw);
            const info = try pc_pack.parseWavInfo(raw);
            const rel = try std.fmt.allocPrint(alloc, "bgm/track_{d}.wav", .{tid});
            const full = try std.fmt.allocPrint(alloc, "audio/{s}", .{rel});
            try dir.writeFile(io_ctx, .{ .sub_path = full, .data = raw });
            seen_arr[tid] = true;
            try out.append(alloc, .{
                .id = key,
                .path = rel,
                .sample_rate = info.sample_rate,
                .frames = info.frames,
                .title = title,
            });
            return key;
        }
    }.run;

    for (pc_pack.jukebox_tracks, 0..) |jb, ji| {
        jukebox_ids[ji] = try addTrack(io, allocator, iso, out_dir, &seen, &tracks, jb.id, jb.title);
    }

    var rooms_out: std.ArrayList(RoomRec) = .empty;
    for (room_bgms) |rb| {
        const key = addTrack(io, allocator, iso, out_dir, &seen, &tracks, rb.track_id, null) catch continue;
        try rooms_out.append(allocator, .{ .room = rb.room, .track = key });
    }

    const rbgm_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-region-bgm/1",
        .tracks = tracks.items,
        .rooms = rooms_out.items,
        .jukebox = &jukebox_ids,
    });
    try out_dir.writeFile(io, .{ .sub_path = "audio/region_bgm.zon", .data = rbgm_zon });

    // 2. `audio/sfx/battle_sfx.zon` (`suikoden-battle-sfx/pc-1`) + real PC WAV SFX from `DATA/SOUND/*.WAV`.
    try out_dir.createDirPath(io, "audio/sfx");
    const CueRec = struct {
        id: u16,
        path: []const u8,
        bank: u8 = 0,
        program: u8 = 0,
        note: u8 = 60,
        frames: u32,
        sha256: []const u8,
        retrigger: bool = false,
        restore_stream: bool = false,
    };
    const sfx_specs = [_]struct { id: u16, src: []const u8, restore: bool }{
        .{ .id = 0x501, .src = "DATA/SOUND/110.WAV", .restore = false }, // window_open / dice_box_open
        .{ .id = 0x502, .src = "DATA/SOUND/111.WAV", .restore = false },
        .{ .id = 0x503, .src = "DATA/SOUND/112.WAV", .restore = false },
        .{ .id = 0x52a, .src = "DATA/SOUND/113.WAV", .restore = true }, // dice_win / stream_restore_cue
        .{ .id = 0x5a1, .src = "DATA/SOUND/114.WAV", .restore = false }, // dice_landing
    };
    var cues: std.ArrayList(CueRec) = .empty;
    var sfx_rate: u32 = 22050;
    for (sfx_specs) |sp| {
        const raw = iso.read(io, allocator, sp.src) catch continue;
        defer allocator.free(raw);
        const info = pc_pack.parseWavInfo(raw) catch continue;
        sfx_rate = info.sample_rate;
        const fname = try std.fmt.allocPrint(allocator, "{x:0>4}.wav", .{sp.id});
        const full = try std.fmt.allocPrint(allocator, "audio/sfx/{s}", .{fname});
        try out_dir.writeFile(io, .{ .sub_path = full, .data = raw });
        const sha = try allocator.dupe(u8, &pc_iso.sha256Hex(raw));
        try cues.append(allocator, .{
            .id = sp.id,
            .path = fname,
            .bank = if (sp.id == 0x5a1) 2 else 0,
            .frames = @max(@min(info.frames, 48000 * 29), 1),
            .sha256 = sha,
            .retrigger = false,
            .restore_stream = sp.restore,
        });
    }
    if (cues.items.len > 0) {
        const sfx_zon = try zon.stringifyAlloc(allocator, .{
            .schema = "suikoden-battle-sfx/pc-1",
            .sample_rate = sfx_rate,
            .cues = cues.items,
        });
        try out_dir.writeFile(io, .{ .sub_path = "audio/sfx/battle_sfx.zon", .data = sfx_zon });
    }
}

/// Compile a standalone bootable `suikoden-journey` package straight from a PC ISO.
/// When `full_world` is false, compiles the 5 core early areas + `FIELD_A` (~29 rooms).
/// When `full_world` is true, compiles all 59 area DLLs + all 10 `FIELD_A..K` (~331 rooms).
/// When `include_movie` is true and `OPENING.AVI` is present, exports `video/opening.sjv`.
pub fn compilePackage(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir, full_world: bool, include_movie: bool) !CompileResult {
    const enc = pc_text.Encoding.fromRelease(iso.info.release);

    // 1. Parse DATADLL.DLL tables (with native UTF-8 text!)
    const dd_raw = try iso.read(io, allocator, "DATADLL.DLL");
    defer allocator.free(dd_raw);
    const tables = try pc_datadll.parseTables(allocator, dd_raw, enc);

    // 2. Emit atlas.png (PC HERO.CBM + 9-slice UI) and ui.zon (`suikoden-ui-font/2`)
    try emitAtlasAndUi(io, allocator, iso, out_dir);

    // 3. Build area list: core `boot_areas` first (so `gregcast_r0` is always start_room),
    //    then optionally every remaining root area DLL on the ISO when `full_world == true`.
    var area_list: std.ArrayList(AreaSpec) = .empty;
    for (boot_areas) |a| try area_list.append(allocator, a);
    if (full_world) {
        for (iso.entries) |entry| {
            if (pc_area_dll.isNonAreaDll(entry.path)) continue;
            var already = false;
            for (boot_areas) |b| if (std.mem.eql(u8, b.dll_name, entry.path)) {
                already = true;
                break;
            };
            if (already) continue;
            const stem = entry.path[0 .. entry.path.len - 4];
            const lower = try allocator.alloc(u8, stem.len);
            for (stem, lower) |c, *dst| dst.* = std.ascii.toLower(c);
            try area_list.append(allocator, .{ .id_prefix = lower, .dll_name = entry.path });
        }
    }

    // 4. Compile real PC rooms from `area_list` (DLL tilemaps + .DAT collision + .CBM tilesets + houses + NPCs)
    try out_dir.createDirPath(io, "field");
    const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
    const Draw = struct { rect: Rect, x: i32, y: i32, depth: i32 };
    const NpcService = enum { blacksmith, rune };
    const NpcMarker = enum { treasure, service };
    const Npc = struct {
        service: ?NpcService = null,
        marker: ?NpcMarker = null,
        id: []const u8,
        name: []const u8,
        x: i32,
        y: i32,
        pages: []const []const u8,
    };
    const AreaScriptRec = struct {
        area: []const u8,
        dll: []const u8,
        inn_price: ?u32,
        shop_count: usize,
        messages: []const []const u8,
    };
    const Exit = struct { x: i32, y: i32, w: i32, h: i32, room: []const u8, spawn_x: i32, spawn_y: i32 };
    const RoomRec = struct {
        id: []const u8,
        title: []const u8,
        width: i32,
        height: i32,
        walkable: []const u8,
        draws: []const Draw,
        npcs: []const Npc,
        exits: []const Exit,
        scenery_atlas: []const u8,
    };

    var room_list: std.ArrayList(RoomRec) = .empty;
    var room_spawns: std.ArrayList(struct { x: i32, y: i32 }) = .empty;
    var room_dat_exits: std.ArrayList([]const [2]i32) = .empty;
    var room_entrances: std.ArrayList([]const pc_dat.EntranceRecord) = .empty;
    var room_event_seeds: std.ArrayList(RoomEventSeed) = .empty;
    var room_bgms: std.ArrayList(RoomBgmAssign) = .empty;
    var script_list: std.ArrayList(AreaScriptRec) = .empty;
    var start_room: []const u8 = "";
    var start_x: i32 = 0;
    var start_y: i32 = 0;
    var total_houses: usize = 0;
    var total_npcs: usize = 0;
    var total_story_msgs: usize = 0;

    const npc_label: []const u8 = switch (iso.info.release) {
        .japan_pc, .unknown_pc => "村人",
        .china_pc => "村民",
        .korea_pc => "주민",
    };

    for (area_list.items) |area| {
        const dll_raw = iso.read(io, allocator, area.dll_name) catch continue;
        defer allocator.free(dll_raw);
        const binding = pc_area_dll.extractAreaBinding(allocator, area.dll_name, dll_raw, null, enc) catch continue;
        if (binding.story_messages.len > 0 or binding.inn_price != null or binding.shop_count > 0) {
            try script_list.append(allocator, .{
                .area = area.id_prefix,
                .dll = area.dll_name,
                .inn_price = binding.inn_price,
                .shop_count = binding.shop_count,
                .messages = binding.story_messages,
            });
            total_story_msgs += binding.story_messages.len;
        }
        const dat_raw = iso.read(io, allocator, binding.dat_path) catch continue;
        defer allocator.free(dat_raw);
        const dat = pc_dat.parse(allocator, dat_raw) catch continue;
        if (dat.tile_cbm.len == 0) continue;
        const tile_path = try pc_area_dll.normalizeDataPath(allocator, dat.tile_cbm);
        const tile_raw = iso.read(io, allocator, tile_path) catch continue;
        defer allocator.free(tile_raw);
        const tileset = pc_szdd.decodeCbm(allocator, tile_raw) catch continue;
        defer tileset.deinit(allocator);

        var parts_sheet: ?pc_szdd.BmpImage = null;
        defer if (parts_sheet) |ps| ps.deinit(allocator);
        if (dat.parts_cbm.len > 0) {
            if (pc_area_dll.normalizeDataPath(allocator, dat.parts_cbm)) |parts_path| {
                if (iso.read(io, allocator, parts_path)) |parts_raw| {
                    defer allocator.free(parts_raw);
                    parts_sheet = pc_szdd.decodeCbm(allocator, parts_raw) catch null;
                } else |_| {}
            } else |_| {}
        }

        for (binding.rooms) |layers| {
            if (layers.room_index >= dat.rooms.len) continue;
            const rendered = pc_area_dll.renderRoom(allocator, dll_raw, dat, layers.room_index, layers, tileset, parts_sheet, dat.color_key, enc) catch continue;
            defer allocator.free(rendered.pixels);
            if (rendered.width_px == 0 or rendered.height_px == 0 or rendered.width_px > 4096 or rendered.height_px > 4096) continue;
            const spawn = findFirstWalkable(rendered.walkable, rendered.width_px, rendered.height_px) orelse continue;

            const rid = try std.fmt.allocPrint(allocator, "{s}_r{d}", .{ area.id_prefix, layers.room_index });

            // Attach extracted `CExtraChara` NPCs to room 0 and blit their real PC `DATA/CHARA/*.CBM` standing sprites!
            var npc_list: std.ArrayList(Npc) = .empty;
            if (layers.room_index == 0) {
                for (binding.npcs, 0..) |nb, ni| {
                    if (npc_list.items.len >= 64) break;
                    const nx: i32 = @as(i32, nb.cell_x) * 8;
                    const ny: i32 = @as(i32, nb.cell_y) * 8;
                    if (nx < 0 or nx >= @as(i32, @intCast(rendered.width_px)) or ny < 0 or ny >= @as(i32, @intCast(rendered.height_px))) continue;
                    // Blit standing NPC sprite (frame 1 = x=24, y=0, 24x48) if available on ISO.
                    if (nb.sprite_cbm.len > 0) {
                        var upper_sp: [64]u8 = undefined;
                        const slen = @min(nb.sprite_cbm.len, upper_sp.len);
                        for (nb.sprite_cbm[0..slen], 0..) |c, idx_c| upper_sp[idx_c] = if (c == '\\') '/' else std.ascii.toUpper(c);
                        if (std.fmt.allocPrint(allocator, "DATA/CHARA/{s}", .{upper_sp[0..slen]})) |sp_path| {
                            if (iso.read(io, allocator, sp_path)) |sp_raw| {
                                defer allocator.free(sp_raw);
                                if (pc_szdd.decodeCbm(allocator, sp_raw)) |sp_img| {
                                    defer sp_img.deinit(allocator);
                                    if (sp_img.width >= 48 and sp_img.height >= 48) {
                                        const dx_i = nx - 3;
                                        const dy_i = ny - 36;
                                        const ck = sp_img.pixels[0];
                                        for (0..48) |sy| {
                                            const py = dy_i + @as(i32, @intCast(sy));
                                            if (py < 0 or py >= @as(i32, @intCast(rendered.height_px))) continue;
                                            for (0..24) |sx| {
                                                const px = dx_i + @as(i32, @intCast(sx));
                                                if (px < 0 or px >= @as(i32, @intCast(rendered.width_px))) continue;
                                                const pix = sp_img.pixels[sy * sp_img.width + (24 + sx)];
                                                if (pix[0] == ck[0] and pix[1] == ck[1] and pix[2] == ck[2]) continue;
                                                rendered.pixels[@as(usize, @intCast(py)) * rendered.width_px + @as(usize, @intCast(px))] = pix;
                                            }
                                        }
                                    }
                                } else |_| {}
                            } else |_| {}
                        } else |_| {}
                    }
                    const nid = try std.fmt.allocPrint(allocator, "{s}_npc_{d}", .{ rid, ni });
                    const svc: ?NpcService = if (std.mem.eql(u8, rid, "gregtown_r0") and ni == 3)
                        .rune
                    else if (std.mem.eql(u8, rid, "gregtown_r0") and ni == 4)
                        .blacksmith
                    else
                        null;
                    try npc_list.append(allocator, .{
                        .service = svc,
                        .marker = if (svc != null) .service else null,
                        .id = nid,
                        .name = npc_label,
                        .x = nx,
                        .y = ny,
                        .pages = nb.pages,
                    });
                }
                total_npcs += npc_list.items.len;
            }

            const png_rel = try std.fmt.allocPrint(allocator, "field/{s}.png", .{rid});
            const png = try rgba_png.encode(allocator, rendered.width_px, rendered.height_px, rendered.pixels);
            defer allocator.free(png);
            try out_dir.writeFile(io, .{ .sub_path = png_rel, .data = png });

            if (start_room.len == 0) {
                start_room = rid;
                start_x = spawn.x;
                start_y = spawn.y;
            }

            const draws = try allocator.alloc(Draw, 1);
            draws[0] = .{
                .rect = .{ .x = 0, .y = 0, .w = @intCast(rendered.width_px), .h = @intCast(rendered.height_px) },
                .x = 0,
                .y = 0,
                .depth = -100,
            };
            try room_list.append(allocator, .{
                .id = rid,
                .title = if (rendered.title_utf8.len > 0) rendered.title_utf8 else rid,
                .width = @intCast(rendered.width_px),
                .height = @intCast(rendered.height_px),
                .walkable = rendered.walkable,
                .draws = draws,
                .npcs = try npc_list.toOwnedSlice(allocator),
                .exits = &.{},
                .scenery_atlas = png_rel,
            });
            try room_spawns.append(allocator, .{ .x = spawn.x, .y = spawn.y });
            const dat_room = dat.rooms[layers.room_index];
            const pts = try allocator.alloc([2]i32, dat_room.exits.len);
            for (dat_room.exits, pts) |ex, *pt| {
                const ex_px: i32 = @as(i32, std.mem.readInt(u16, ex.raw[4..6], .little)) * 8;
                const ey_px: i32 = @as(i32, std.mem.readInt(u16, ex.raw[6..8], .little)) * 8;
                pt.* = .{ ex_px, ey_px };
            }
            try room_dat_exits.append(allocator, pts);
            const entrances_copy = try allocator.alloc(pc_dat.EntranceRecord, dat_room.entrances.len);
            for (dat_room.entrances, entrances_copy) |en, *dst| {
                dst.* = en;
                dst.target_path = try allocator.dupe(u8, en.target_path);
                dst.entry_cells = try allocator.dupe([3]u16, en.entry_cells);
                dst.return_cells = try allocator.dupe([3]u16, en.return_cells);
            }
            try room_entrances.append(allocator, entrances_copy);
            const default_bgm: u8 = if (std.mem.eql(u8, area.id_prefix, "gregcast"))
                109
            else if (std.mem.eql(u8, area.id_prefix, "gregtown"))
                44
            else if (std.mem.eql(u8, area.id_prefix, "rockland"))
                46
            else if (std.mem.eql(u8, area.id_prefix, "kaku"))
                51
            else if (std.mem.eql(u8, area.id_prefix, "koboruto"))
                54
            else
                44;
            try room_bgms.append(allocator, .{ .room = rid, .track_id = binding.bgm_id orelse default_bgm });
            if (layers.room_index == 0 and rendered.width_px <= 2040 and rendered.height_px <= 2040 and (binding.story_messages.len > 0 or room_event_seeds.items.len == 0)) {
                try room_event_seeds.append(allocator, .{
                    .room_id = rid,
                    .dll_name = area.dll_name,
                    .width = @intCast(rendered.width_px),
                    .height = @intCast(rendered.height_px),
                    .spawn_x = spawn.x,
                    .spawn_y = spawn.y,
                    .messages = binding.story_messages,
                });
            }
        }

        // Compile all `CHouse` / `CShop` interiors belonging to this area (including interior `CExtraChara` NPCs)!
        for (binding.houses, 0..) |house, hi| {
            const hdat_raw = iso.read(io, allocator, house.dat_path) catch continue;
            defer allocator.free(hdat_raw);
            const hdat = pc_dat.parse(allocator, hdat_raw) catch continue;
            if (hdat.rooms.len == 0) continue;
            const hlayers: pc_area_dll.RoomTileLayers = .{
                .room_index = 0,
                .layer0_va = house.layer0_va,
                .layer1_va = house.layer1_va,
                .dist_va = 0,
            };
            const rendered = pc_area_dll.renderRoom(allocator, dll_raw, hdat, 0, hlayers, tileset, parts_sheet, dat.color_key, enc) catch continue;
            defer allocator.free(rendered.pixels);
            if (rendered.width_px == 0 or rendered.height_px == 0 or rendered.width_px > 4096 or rendered.height_px > 4096) continue;
            const spawn = findFirstWalkable(rendered.walkable, rendered.width_px, rendered.height_px) orelse continue;

            const rid = try std.fmt.allocPrint(allocator, "{s}_h{d}", .{ area.id_prefix, hi });
            var h_npcs: std.ArrayList(Npc) = .empty;
            for (house.npcs, 0..) |nb, ni| {
                if (h_npcs.items.len >= 32) break;
                const nx: i32 = @as(i32, nb.cell_x) * 8;
                const ny: i32 = @as(i32, nb.cell_y) * 8;
                if (nx < 0 or nx >= @as(i32, @intCast(rendered.width_px)) or ny < 0 or ny >= @as(i32, @intCast(rendered.height_px))) continue;
                if (nb.sprite_cbm.len > 0) {
                    var upper_sp: [64]u8 = undefined;
                    const slen = @min(nb.sprite_cbm.len, upper_sp.len);
                    for (nb.sprite_cbm[0..slen], 0..) |c, idx_c| upper_sp[idx_c] = if (c == '\\') '/' else std.ascii.toUpper(c);
                    if (std.fmt.allocPrint(allocator, "DATA/CHARA/{s}", .{upper_sp[0..slen]})) |sp_path| {
                        if (iso.read(io, allocator, sp_path)) |sp_raw| {
                            defer allocator.free(sp_raw);
                            if (pc_szdd.decodeCbm(allocator, sp_raw)) |sp_img| {
                                defer sp_img.deinit(allocator);
                                if (sp_img.width >= 48 and sp_img.height >= 48) {
                                    const dx_i = nx - 3;
                                    const dy_i = ny - 36;
                                    const ck = sp_img.pixels[0];
                                    for (0..48) |sy| {
                                        const py = dy_i + @as(i32, @intCast(sy));
                                        if (py < 0 or py >= @as(i32, @intCast(rendered.height_px))) continue;
                                        for (0..24) |sx| {
                                            const px = dx_i + @as(i32, @intCast(sx));
                                            if (px < 0 or px >= @as(i32, @intCast(rendered.width_px))) continue;
                                            const pix = sp_img.pixels[sy * sp_img.width + (24 + sx)];
                                            if (pix[0] == ck[0] and pix[1] == ck[1] and pix[2] == ck[2]) continue;
                                            rendered.pixels[@as(usize, @intCast(py)) * rendered.width_px + @as(usize, @intCast(px))] = pix;
                                        }
                                    }
                                }
                            } else |_| {}
                        } else |_| {}
                    } else |_| {}
                }
                const nid = try std.fmt.allocPrint(allocator, "{s}_npc_{d}", .{ rid, ni });
                try h_npcs.append(allocator, .{ .id = nid, .name = npc_label, .x = nx, .y = ny, .pages = nb.pages });
            }
            total_npcs += h_npcs.items.len;

            const png_rel = try std.fmt.allocPrint(allocator, "field/{s}.png", .{rid});
            const png = try rgba_png.encode(allocator, rendered.width_px, rendered.height_px, rendered.pixels);
            defer allocator.free(png);
            try out_dir.writeFile(io, .{ .sub_path = png_rel, .data = png });

            const draws = try allocator.alloc(Draw, 1);
            draws[0] = .{
                .rect = .{ .x = 0, .y = 0, .w = @intCast(rendered.width_px), .h = @intCast(rendered.height_px) },
                .x = 0,
                .y = 0,
                .depth = -100,
            };
            try room_list.append(allocator, .{
                .id = rid,
                .title = if (rendered.title_utf8.len > 0) rendered.title_utf8 else rid,
                .width = @intCast(rendered.width_px),
                .height = @intCast(rendered.height_px),
                .walkable = rendered.walkable,
                .draws = draws,
                .npcs = try h_npcs.toOwnedSlice(allocator),
                .exits = &.{},
                .scenery_atlas = png_rel,
            });
            try room_spawns.append(allocator, .{ .x = spawn.x, .y = spawn.y });
            const hroom = hdat.rooms[0];
            const pts = try allocator.alloc([2]i32, hroom.exits.len);
            for (hroom.exits, pts) |ex, *pt| {
                const ex_px: i32 = @as(i32, std.mem.readInt(u16, ex.raw[4..6], .little)) * 8;
                const ey_px: i32 = @as(i32, std.mem.readInt(u16, ex.raw[6..8], .little)) * 8;
                pt.* = .{ ex_px, ey_px };
            }
            try room_dat_exits.append(allocator, pts);
            try room_entrances.append(allocator, &.{});
            const h_bgm: u8 = binding.bgm_id orelse if (std.mem.eql(u8, area.id_prefix, "gregtown"))
                44
            else if (std.mem.eql(u8, area.id_prefix, "rockland"))
                46
            else if (std.mem.eql(u8, area.id_prefix, "kaku"))
                51
            else
                54;
            try room_bgms.append(allocator, .{ .room = rid, .track_id = h_bgm });
            total_houses += 1;
        }
    }
    if (room_list.items.len == 0) return error.NoPcRoomsCompiled;

    // 4b. Compile Overworld Map regions (`FIELD_A.DLL` for `compile-package`, all 10 `FIELD_A..K.DLL` for `compile-world`).
    const world_title: []const u8 = switch (iso.info.release) {
        .japan_pc, .unknown_pc => "ワールドマップ",
        .china_pc => "世界地圖",
        .korea_pc => "월드맵",
    };
    const WorldLocList = struct { room_idx: usize, locations: []const pc_world_map.LocationTrigger };
    var world_locs: std.ArrayList(WorldLocList) = .empty;
    var total_world_maps: usize = 0;

    const world_dlls = if (full_world)
        &[_][]const u8{ "FIELD_A.DLL", "FIELD_B.DLL", "FIELD_C.DLL", "FIELD_D.DLL", "FIELD_E.DLL", "FIELD_F.DLL", "FIELD_G.DLL", "FIELD_H.DLL", "FIELD_J.DLL", "FIELD_K.DLL" }
    else
        &[_][]const u8{"FIELD_A.DLL"};

    for (world_dlls) |wdll| {
        const wraw = iso.read(io, allocator, wdll) catch continue;
        defer allocator.free(wraw);
        const wb = pc_world_map.extractWorldMap(allocator, wdll, wraw) catch continue;
        const traw = iso.read(io, allocator, wb.tileset_path) catch continue;
        defer allocator.free(traw);
        const wtiles = pc_szdd.decodeCbm(allocator, traw) catch continue;
        defer wtiles.deinit(allocator);
        const wrend = pc_world_map.renderWorldMap(allocator, wraw, wb, wtiles) catch continue;
        defer allocator.free(wrend.pixels);
        const wspawn = findFirstWalkable(wrend.walkable, wrend.width_px, wrend.height_px) orelse continue;

        const png_rel = try std.fmt.allocPrint(allocator, "field/{s}.png", .{wb.id});
        const png = try rgba_png.encode(allocator, wrend.width_px, wrend.height_px, wrend.pixels);
        defer allocator.free(png);
        try out_dir.writeFile(io, .{ .sub_path = png_rel, .data = png });

        const draws = try allocator.alloc(Draw, 1);
        draws[0] = .{
            .rect = .{ .x = 0, .y = 0, .w = @intCast(wrend.width_px), .h = @intCast(wrend.height_px) },
            .x = 0,
            .y = 0,
            .depth = -100,
        };
        const w_idx = room_list.items.len;
        try room_list.append(allocator, .{
            .id = wb.id,
            .title = world_title,
            .width = @intCast(wrend.width_px),
            .height = @intCast(wrend.height_px),
            .walkable = wrend.walkable,
            .draws = draws,
            .npcs = &.{},
            .exits = &.{},
            .scenery_atlas = png_rel,
        });
        try room_spawns.append(allocator, .{ .x = wspawn.x, .y = wspawn.y });
        try room_dat_exits.append(allocator, &.{});
        try room_entrances.append(allocator, &.{});
        try room_bgms.append(allocator, .{ .room = wb.id, .track_id = if (std.mem.eql(u8, wb.id, "field_a")) 30 else 31 });
        try world_locs.append(allocator, .{ .room_idx = w_idx, .locations = wb.locations });
        total_world_maps += 1;
    }

    // Wire real `.DAT` transitions:
    //  1) Gregminster Palace consecutive rooms (`gregcast_r0..r10`) and `gregcast_r0` <-> `gregtown_r0`
    //  2) Village `.DAT` `EntranceRecord`s (`entry_cells` -> `CHouse`/`CShop` interior, and house exit -> village `return_cells`)!
    const findIndex = struct {
        fn run(rooms: []const RoomRec, id: []const u8) ?usize {
            for (rooms, 0..) |r, idx| if (std.mem.eql(u8, r.id, id)) return idx;
            return null;
        }
    }.run;
    const isWalkableAt = struct {
        fn run(room: RoomRec, px: i32, py: i32) bool {
            if (px < 0 or py < 0 or px >= room.width or py >= room.height) return false;
            const cols: usize = @intCast(@divTrunc(room.width, 8));
            const cx: usize = @intCast(@divTrunc(px, 8));
            const cy: usize = @intCast(@divTrunc(py, 8));
            return room.walkable[cy * cols + cx] == '1';
        }
    }.run;

    var room_exits_lists = try allocator.alloc(std.ArrayList(Exit), room_list.items.len);
    for (room_exits_lists) |*l| l.* = .empty;

    for (room_list.items, 0..) |room, idx| {
        const pts = room_dat_exits.items[idx];
        if (std.mem.startsWith(u8, room.id, "gregcast_r")) {
            if (pts.len >= 2 and idx + 1 < room_list.items.len and std.mem.startsWith(u8, room_list.items[idx + 1].id, "gregcast_r")) {
                const x = std.math.clamp(pts[1][0] - 8, 0, room.width - 16);
                const y = std.math.clamp(pts[1][1] - 8, 0, room.height - 16);
                try room_exits_lists[idx].append(allocator, .{
                    .x = x,
                    .y = y,
                    .w = 16,
                    .h = 16,
                    .room = room_list.items[idx + 1].id,
                    .spawn_x = room_spawns.items[idx + 1].x,
                    .spawn_y = room_spawns.items[idx + 1].y,
                });
            }
            if (pts.len >= 1) {
                const target_idx: ?usize = if (idx > 0 and std.mem.startsWith(u8, room_list.items[idx - 1].id, "gregcast_r"))
                    idx - 1
                else if (std.mem.eql(u8, room.id, "gregcast_r0"))
                    findIndex(room_list.items, "gregtown_r0")
                else
                    null;
                if (target_idx) |ti| {
                    const x = std.math.clamp(pts[0][0] - 8, 0, room.width - 16);
                    const y = std.math.clamp(pts[0][1] - 8, 0, room.height - 16);
                    try room_exits_lists[idx].append(allocator, .{
                        .x = x,
                        .y = y,
                        .w = 16,
                        .h = 16,
                        .room = room_list.items[ti].id,
                        .spawn_x = room_spawns.items[ti].x,
                        .spawn_y = room_spawns.items[ti].y,
                    });
                }
            }
        }

        // Village -> House entrances from `.DAT` `EntranceRecord`s!
        // Byte 0 of `target_path` is the 1-based house index (`1..N`) within this area.
        const area_prefix_end = std.mem.lastIndexOf(u8, room.id, "_r") orelse continue;
        const area_prefix = room.id[0..area_prefix_end];
        for (room_entrances.items[idx], 0..) |en, ei| {
            if (en.entry_cells.len == 0) continue;
            const house_idx: usize = if (en.target_path.len > 0 and en.target_path[0] >= 1 and en.target_path[0] <= 32)
                @as(usize, en.target_path[0] - 1)
            else
                ei;
            const hid = try std.fmt.allocPrint(allocator, "{s}_h{d}", .{ area_prefix, house_idx });
            const hi = findIndex(room_list.items, hid) orelse continue;
            const cell = en.entry_cells[0];
            const ex_x = std.math.clamp(@as(i32, cell[0]) * 8, 0, room.width - 16);
            const ex_y = std.math.clamp(@as(i32, cell[1]) * 8, 0, room.height - 16);
            if (room_exits_lists[idx].items.len < 120) {
                try room_exits_lists[idx].append(allocator, .{
                    .x = ex_x,
                    .y = ex_y,
                    .w = 16,
                    .h = 16,
                    .room = room_list.items[hi].id,
                    .spawn_x = room_spawns.items[hi].x,
                    .spawn_y = room_spawns.items[hi].y,
                });
            }
            // Add return exit inside the house back to this village doorway!
            if (room_exits_lists[hi].items.len == 0) {
                const hpts = room_dat_exits.items[hi];
                const hroom = room_list.items[hi];
                const hx = if (hpts.len > 0) std.math.clamp(hpts[0][0] - 8, 0, hroom.width - 16) else @divTrunc(hroom.width, 2);
                const hy = if (hpts.len > 0) std.math.clamp(hpts[0][1] - 8, 0, hroom.height - 16) else hroom.height - 16;
                var rx = room_spawns.items[idx].x;
                var ry = room_spawns.items[idx].y;
                if (en.return_cells.len > 0) {
                    const cand_x = @as(i32, en.return_cells[0][0]) * 8;
                    const cand_y = @as(i32, en.return_cells[0][1]) * 8;
                    if (isWalkableAt(room, cand_x, cand_y)) {
                        rx = cand_x;
                        ry = cand_y;
                    }
                }
                try room_exits_lists[hi].append(allocator, .{
                    .x = hx,
                    .y = hy,
                    .w = 16,
                    .h = 16,
                    .room = room.id,
                    .spawn_x = rx,
                    .spawn_y = ry,
                });
            }
        }
    }

    // Wire two-way Overworld (`FIELD_*`) <-> Town/Dungeon (`*_r0`) transitions using `GSWIN.DLL` target IDs!
    for (world_locs.items) |wl| {
        const wroom = room_list.items[wl.room_idx];
        for (wl.locations) |loc| {
            const prefix = pc_world_map.targetIdToAreaPrefix(loc.target_id) orelse continue;
            const target_id = try std.fmt.allocPrint(allocator, "{s}_r0", .{prefix});
            const ti = findIndex(room_list.items, target_id) orelse continue;
            const lx = std.math.clamp(loc.tile_x * 16, 0, wroom.width - 16);
            const ly = std.math.clamp(loc.tile_y * 16, 0, wroom.height - 16);
            const lw = std.math.clamp(loc.tile_w * 16, 16, wroom.width - lx);
            const lh = std.math.clamp(loc.tile_h * 16, 16, wroom.height - ly);
            if (room_exits_lists[wl.room_idx].items.len < 120) {
                try room_exits_lists[wl.room_idx].append(allocator, .{
                    .x = lx,
                    .y = ly,
                    .w = lw,
                    .h = lh,
                    .room = room_list.items[ti].id,
                    .spawn_x = room_spawns.items[ti].x,
                    .spawn_y = room_spawns.items[ti].y,
                });
            }
            // Add an exit from the town's `.DAT` outer exit (e.g. south gate) back onto the overworld right below its icon!
            const tpts = room_dat_exits.items[ti];
            if (tpts.len > 0 and !std.mem.startsWith(u8, room_list.items[ti].id, "gregcast_r") and room_exits_lists[ti].items.len < 120) {
                const troom = room_list.items[ti];
                const tx = std.math.clamp(tpts[0][0] - 8, 0, troom.width - 16);
                const ty = std.math.clamp(tpts[0][1] - 8, 0, troom.height - 16);
                var wx = room_spawns.items[wl.room_idx].x;
                var wy = room_spawns.items[wl.room_idx].y;
                // Find a walkable tile right next to the town icon on the overworld.
                const offsets = [_][2]i32{ .{ 0, lh }, .{ 0, -16 }, .{ lw, 0 }, .{ -16, 0 } };
                for (offsets) |off| {
                    const cx = lx + off[0];
                    const cy = ly + off[1];
                    if (isWalkableAt(wroom, cx, cy)) {
                        wx = cx;
                        wy = cy;
                        break;
                    }
                }
                try room_exits_lists[ti].append(allocator, .{
                    .x = tx,
                    .y = ty,
                    .w = 16,
                    .h = 16,
                    .room = wroom.id,
                    .spawn_x = wx,
                    .spawn_y = wy,
                });
            }
        }
    }

    for (room_list.items, room_exits_lists) |*room, *el| {
        if (el.items.len > 0) room.exits = try el.toOwnedSlice(allocator);
    }

    const ClipDir = enum { down, up, left, right };
    const ClipFrame = struct { rect: Rect, anchor_x: i32, anchor_y: i32, ticks: u16 };
    const Clip = struct { direction: ClipDir, idle_frame: usize, frames: [4]ClipFrame };
    const dirs = [_]ClipDir{ .down, .up, .left, .right };
    var player_clips: [4]Clip = undefined;
    for (dirs, &player_clips, 0..) |dir, *clip, row| {
        const y: i32 = @intCast(row * 48);
        const f0: ClipFrame = .{ .rect = .{ .x = 0, .y = y, .w = 24, .h = 48 }, .anchor_x = 3, .anchor_y = 36, .ticks = 10 };
        const f1: ClipFrame = .{ .rect = .{ .x = 24, .y = y, .w = 24, .h = 48 }, .anchor_x = 3, .anchor_y = 36, .ticks = 10 };
        const f2: ClipFrame = .{ .rect = .{ .x = 48, .y = y, .w = 24, .h = 48 }, .anchor_x = 3, .anchor_y = 36, .ticks = 10 };
        clip.* = .{ .direction = dir, .idle_frame = 1, .frames = .{ f0, f1, f2, f1 } };
    }
    const Point = struct { x: i32, y: i32 };
    const room_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-room/18",
        .atlas = "atlas.png",
        .cell_size = @as(i32, 8),
        .start_room = start_room,
        .start_x = start_x,
        .start_y = start_y,
        .step_ticks = @as(u16, 6),
        .interaction_offsets = [4]Point{ .{ .x = 0, .y = 16 }, .{ .x = 0, .y = -8 }, .{ .x = -8, .y = 0 }, .{ .x = 16, .y = 0 } },
        .player_clips = &player_clips,
        .rooms = room_list.items,
    });
    try out_dir.writeFile(io, .{ .sub_path = "room.zon", .data = room_zon });

    // 4. Emit battle/trial.zon + battle/actors.png + battle/floor.png + battle/spells.zon + party/catalogue.zon + battle/field_events.zon + title/* + dice/*
    const bat = try emitBattleAssets(io, allocator, iso, tables, out_dir);
    _ = try emitSpellScenes(io, allocator, iso, out_dir);
    try emitPartyCatalogue(io, allocator, tables, out_dir);
    try emitFieldEvents(io, allocator, room_event_seeds.items, bat.first_encounter, out_dir);
    try emitTitleAndDice(io, allocator, iso, out_dir);

    // 5. Emit journey.zon (`suikoden-journey/1`) with PC overworld `field_encounters` (`rate=8`, `counter_threshold=5` per `FIELD_A.DLL @ 0x100013c6..0x100013e7`)!
    const EncTrigger = struct { id: []const u8, room: []const u8, x: i32, y: i32, w: i32, h: i32, encounter: []const u8, flag: enum { forest_battle_one_won } };
    const EmptyTr = struct { npc: []const u8, room: []const u8, item: enum { medicine }, uses: u8, flag: enum { forest_treasure_needle } };
    const FieldEncRoom = struct { room: []const u8, rate: u8, counter_threshold: u8, candidates: []const EncounterCandidate };
    var fe_rooms: std.ArrayList(FieldEncRoom) = .empty;
    for (world_locs.items) |wl| {
        try fe_rooms.append(allocator, .{
            .room = room_list.items[wl.room_idx].id,
            .rate = 8,
            .counter_threshold = 5,
            .candidates = bat.candidates,
        });
    }
    const enc_room = room_list.items[room_list.items.len - 1];
    const journey_encs = [_]EncTrigger{
        .{
            .id = "pc_first_trigger",
            .room = enc_room.id,
            .x = 0,
            .y = 0,
            .w = @min(enc_room.width, 16),
            .h = @min(enc_room.height, 16),
            .encounter = bat.first_encounter,
            .flag = .forest_battle_one_won,
        },
    };
    const journey_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-journey/3",
        .title = room_list.items[0].title,
        .battle = "battle/trial.zon",
        .encounters = &journey_encs,
        .treasures = &[_]EmptyTr{},
        .field_encounters = if (fe_rooms.items.len > 0) .{
            .schema = "suikoden-field-movement-encounters/1",
            .rooms = fe_rooms.items,
        } else null,
    });
    try out_dir.writeFile(io, .{ .sub_path = "journey.zon", .data = journey_zon });

    // 5b. Emit `scripts/story_dialogue.zon` (`suikoden-pc-scripts/1`: localized `MessageOut` dialogue + inn prices + shop counts).
    try out_dir.createDirPath(io, "scripts");
    const scripts_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-scripts/1",
        .release = @tagName(iso.info.release),
        .area_count = script_list.items.len,
        .total_messages = total_story_msgs,
        .areas = script_list.items,
    });
    try out_dir.writeFile(io, .{ .sub_path = "scripts/story_dialogue.zon", .data = scripts_zon });

    // 5c. Emit `tables/shops.zon` (`suikoden-pc-shops/1`: all `arDouguyaData` item shops + `arBouguyaData` armor shops with localized names & prices).
    try out_dir.createDirPath(io, "tables");
    const ShopOffer = struct { item_id: u32, name: []const u8, price: u32 };
    const VillageShop = struct { village_id: usize, village: []const u8, offers: []const ShopOffer };
    const buildShops = struct {
        fn run(alloc: std.mem.Allocator, rows: []const pc_datadll.ShopStockRow, items: []const pc_datadll.ItemRow) ![]VillageShop {
            var out: std.ArrayList(VillageShop) = .empty;
            for (rows) |row| {
                const offers = try alloc.alloc(ShopOffer, row.items.len);
                for (row.items, offers) |iid, *off| {
                    if (iid < items.len) {
                        off.* = .{ .item_id = iid, .name = items[iid].name, .price = items[iid].price };
                    } else {
                        off.* = .{ .item_id = iid, .name = "", .price = 0 };
                    }
                }
                const vname = if (row.village_id < pc_world_map.village_prefixes.len)
                    pc_world_map.village_prefixes[row.village_id]
                else
                    "unknown";
                try out.append(alloc, .{ .village_id = row.village_id, .village = vname, .offers = offers });
            }
            return out.toOwnedSlice(alloc);
        }
    }.run;
    const shops_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-shops/1",
        .release = @tagName(iso.info.release),
        .item_shops = try buildShops(allocator, tables.item_shops, tables.items),
        .armor_shops = try buildShops(allocator, tables.armor_shops, tables.items),
    });
    try out_dir.writeFile(io, .{ .sub_path = "tables/shops.zon", .data = shops_zon });

    // 6. Emit new_game.zon (`suikoden-new-game/pc-1`)
    const default_name: []const u8 = switch (iso.info.release) {
        .japan_pc, .unknown_pc => "主人公",
        .china_pc => "主角",
        .korea_pc => "주인공",
    };
    const Slot = struct { id: enum { medicine }, uses: u8 };
    const new_game_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-new-game/pc-1",
        .room = start_room,
        .spawn = Point{ .x = start_x, .y = start_y },
        .default_name = default_name,
        .money = @as(u32, 100),
        .hero = .{
            .member = .{
                .id = "hero",
                .name = default_name,
                .hp = @as(i32, 30),
                .max_hp = @as(i32, 30),
                .status = @as(enum { healthy }, .healthy),
                .rune_charges = [4]u8{ 0, 0, 0, 0 },
                .max_rune_charges = [4]u8{ 0, 0, 0, 0 },
                .inventory = .{ .slots = [9]?Slot{ null, null, null, null, null, null, null, null, null } },
            },
            .level = @as(u8, 1),
            .experience = @as(u16, 0),
            .base_stats = .{ .power = @as(u8, 13), .skill = @as(u8, 22), .defense = @as(u8, 18), .speed = @as(u8, 15), .magic = @as(u8, 12), .luck = @as(u8, 15) },
            .weapon_level = @as(u8, 1),
            .rune = @as(?[]const u8, null),
            .equipped = .{},
        },
        .story_defaults = @as(enum { field_programs, none }, .field_programs),
    });
    try out_dir.writeFile(io, .{ .sub_path = "new_game.zon", .data = new_game_zon });

    // 7. Emit Duels, War PNGs, Audio (including `audio/field.zon`, `audio/region_bgm.zon` + 16 jukebox tracks, and `audio/sfx/battle_sfx.zon`)!
    _ = try pc_pack.exportDuels(io, allocator, iso, out_dir);
    const war_count = try pc_pack.exportWar(io, allocator, iso, out_dir);
    _ = try pc_pack.exportAudio(io, allocator, iso, out_dir);
    try emitRegionBgmAndSfx(io, allocator, iso, room_bgms.items, out_dir);

    // Emit `audio/field.zon` (`suikoden-field-audio/pc-1`) referencing all 8 proven PC field WAVs (including `lakeshore` = 96.WAV)!
    const FieldTrackId = enum { area_b, ruins, lakeshore, headquarters, founding, infiltration, mansion, wheel };
    const FieldTrackEntry = struct { id: FieldTrackId, path: []const u8, sample_rate: u32, frames: u32, loop_start_frame: u32 = 0, volume: u8 = 127, sha256: []const u8 };
    const field_specs = [_]struct { id: FieldTrackId, src: []const u8, name: []const u8 }{
        .{ .id = .area_b, .src = "DATA/MUSIC/51.WAV", .name = "area_b.wav" },
        .{ .id = .ruins, .src = "DATA/MUSIC/53.WAV", .name = "ruins.wav" },
        .{ .id = .lakeshore, .src = "DATA/MUSIC/96.WAV", .name = "lakeshore.wav" },
        .{ .id = .headquarters, .src = "DATA/MUSIC/42.WAV", .name = "headquarters.wav" },
        .{ .id = .founding, .src = "DATA/MUSIC/37.WAV", .name = "founding.wav" },
        .{ .id = .infiltration, .src = "DATA/MUSIC/89.WAV", .name = "infiltration.wav" },
        .{ .id = .mansion, .src = "DATA/MUSIC/52.WAV", .name = "mansion.wav" },
        .{ .id = .wheel, .src = "DATA/MUSIC/79.WAV", .name = "wheel.wav" },
    };
    var field_entries: [field_specs.len]FieldTrackEntry = undefined;
    for (field_specs, &field_entries) |sp, *fe| {
        const raw = try iso.read(io, allocator, sp.src);
        defer allocator.free(raw);
        const info = try pc_pack.parseWavInfo(raw);
        const sha = try allocator.dupe(u8, &pc_iso.sha256Hex(raw));
        fe.* = .{ .id = sp.id, .path = sp.name, .sample_rate = info.sample_rate, .frames = info.frames, .sha256 = sha };
    }
    const field_audio_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-field-audio/pc-1",
        .tracks = &field_entries,
    });
    try out_dir.writeFile(io, .{ .sub_path = "audio/field.zon", .data = field_audio_zon });

    // 8.5 Emit PC S1 Story Events (`s1_story_events.zon`) binding real PC rooms and decoded dialogues
    // onto the unified `s1_story_runtime` campaign progression engine.
    {
        const PcStoryEnt = struct {
            x: i32 = 0,
            y: i32 = 0,
            flags: u16 = 0,
            predicate_hex: []const u8 = "",
            init_hex: []const u8 = "",
            talk_hex: []const u8 = "",
            step_hex: []const u8 = "",
        };
        const PcStoryRoom = struct {
            room_id: []const u8,
            area_stem: []const u8 = "",
            room_slot: u16 = 0,
            dialogue_lines: []const []const u8 = &.{},
            entities: []const PcStoryEnt = &.{},
        };
        var pc_story_rooms: std.ArrayList(PcStoryRoom) = .empty;
        for (room_list.items, 0..) |rm, ridx| {
            var lines: std.ArrayList([]const u8) = .empty;
            var ents: std.ArrayList(PcStoryEnt) = .empty;
            for (rm.npcs) |npc| {
                for (npc.pages) |pg| {
                    if (lines.items.len < 32 and pg.len > 0) try lines.append(allocator, pg);
                }
                if (ents.items.len < 16 and lines.items.len > 0) {
                    const line_idx: u8 = @intCast((lines.items.len - 1) & 0xFF);
                    const talk_hex = try std.fmt.allocPrint(allocator, "09{x:0>2}0100{x:0>2}00000000fd", .{ @as(u8, @intCast(ridx & 0xFF)), line_idx });
                    try ents.append(allocator, .{
                        .x = npc.x,
                        .y = npc.y,
                        .talk_hex = talk_hex,
                    });
                }
            }
            if (lines.items.len > 0 or ents.items.len > 0) {
                try pc_story_rooms.append(allocator, .{
                    .room_id = rm.id,
                    .area_stem = "pc_s1",
                    .room_slot = @intCast(ridx),
                    .dialogue_lines = try lines.toOwnedSlice(allocator),
                    .entities = try ents.toOwnedSlice(allocator),
                });
            }
        }
        const pc_story_zon = try zon.stringifyAlloc(allocator, .{
            .schema = "suikoden1-story-events/1",
            .platform = "pc_s1",
            .rooms = pc_story_rooms.items,
        });
        try out_dir.writeFile(io, .{ .sub_path = "s1_story_events.zon", .data = pc_story_zon });
    }

    // 8. Optionally emit opening movie (`video/opening.sjv` + `video/opening.wav`) when `DATA/VIDEO/OPENING.AVI` is on the ISO.
    var has_movie = false;
    if (include_movie and iso.find("DATA/VIDEO/OPENING.AVI") != null) {
        _ = try pc_avi.exportOpeningMovie(io, allocator, iso, out_dir);
        has_movie = true;
    }

    return .{
        .rooms = room_list.items.len,
        .houses = total_houses,
        .world_maps = total_world_maps,
        .npcs = total_npcs,
        .story_messages = total_story_msgs,
        .start_room = start_room,
        .start_x = start_x,
        .start_y = start_y,
        .party = bat.party,
        .enemies = bat.enemies,
        .war_scenarios = war_count,
        .has_movie = has_movie,
    };
}
