//! Emit a live OpenSuiko runtime journey package directly from Suikoden II's
//! opening arc (`CDROM/010_ARA/VA01.BIN` Highland Camp, `VA09.BIN` Waterfall
//! Cliff Overlook, `VA05.BIN` Genkaku's Dojo / Kyaro Hills,
//! `CDROM/120_PLAY/{SHU,JOI,NAN,VIC,FRI}.BIN`, `CDROM/280_GAME/VARIA.BIN`,
//! and `CDROM/010_ARA/{CYUTON,YAKUSO1,KYARO}.SDD` KDT1 BGM):
//!   - `room.zon` (`suikoden-room/11`, 6 connected rooms, 8px collision, visible
//!     depth-sorted NPC sprites, and cleaned real dialogues)
//!   - `new_game.zon` (`suikoden-new-game/1`, Riou from `VARIA.BIN` with 7th
//!     stat `magic_defense` and 3-slot `runes`)
//!   - `journey.zon` (`suikoden2-journey/1`, pinning `new_game_sha256` and
//!     declaring all 16 S2 wars & 7 S2 duels)
//!   - `battle/trial.zon` (`suikoden-battle-trial/2`) + `battle/actors.png` +
//!     `battle/floor.png`
//!   - `atlas.png` (Riou 12 walk frames + Jowy, Nanami, Viktor, Flik sprites)
//!   - `field/va01_room_{0..3}.png`, `field/va09_room_0.png`, `field/va05_room_0.png`
//!   - `audio/region_bgm.zon` (`suikoden-region-bgm/1`) + 3 real synthesized
//!     KDT1/pBAV stereo WAV tracks under `audio/bgm/`
//!   - Self-contained `-Dpackage-content` bindings (`services/*`, `duel/*`,
//!     `war/*`, `disc-source.zon`)
//!
//! Pure compiler module (zero runtime imports; respects
//! `kit/tests/test_runtime_boundaries.py`).

const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const rgba_png = @import("rgba_png.zig");
const s2_area = @import("s2_area.zig");
const s2_kdt2 = @import("s2_kdt2.zig");
const s2_play = @import("s2_play.zig");
const s2_release = @import("s2_release.zig");
const s2_tables = @import("s2_tables.zig");
const zon_fmt = @import("zon_fmt.zig");

const Pixel = rgba_png.Pixel;

const Direction = enum { down, up, left, right };
const Point = struct { x: i32, y: i32 };
const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
const Frame = struct { rect: Rect, anchor_x: i32, anchor_y: i32, ticks: u16 };
const Clip = struct { direction: Direction, idle_frame: usize, frames: []const Frame };
const Draw = struct { rect: Rect, x: i32, y: i32, depth: i32 };
const Npc = struct {
    id: []const u8,
    name: []const u8,
    x: i32,
    y: i32,
    pages: []const []const u8,
    sprite: ?Frame = null,
};
const Exit = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    room: []const u8,
    spawn_x: i32,
    spawn_y: i32,
    arrival_facing: ?Direction = null,
};
const Room = struct {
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
const FieldPackageZon = struct {
    schema: []const u8 = "suikoden-room/11",
    atlas: []const u8 = "atlas.png",
    cell_size: u8 = 8,
    start_room: []const u8,
    start_x: i32,
    start_y: i32,
    step_ticks: u16 = 8,
    interaction_offsets: [4]Point = .{
        .{ .x = 0, .y = 16 },
        .{ .x = 0, .y = -16 },
        .{ .x = -16, .y = 0 },
        .{ .x = 16, .y = 0 },
    },
    player_clips: [4]Clip,
    rooms: []const Room,
};

const BaseStatsZon = struct {
    power: u8,
    skill: u8,
    defense: u8,
    speed: u8,
    magic: u8,
    luck: u8,
    magic_defense: u8,
};
const OpeningRunesZon = struct {
    head: ?[]const u8 = null,
    right_hand: ?[]const u8 = null,
    left_hand: ?[]const u8 = null,
};
const EquipmentZon = struct {};
const MemberZon = struct {
    id: []const u8,
    name: []const u8,
    hp: u16,
    max_hp: u16,
    status: enum { healthy } = .healthy,
    rune_charges: [4]u16 = .{ 0, 0, 0, 0 },
    max_rune_charges: [4]u16 = .{ 0, 0, 0, 0 },
};
const HeroZon = struct {
    member: MemberZon,
    level: u8,
    experience: u16 = 0,
    base_stats: BaseStatsZon,
    weapon_level: u8,
    rune: ?[]const u8 = null,
    runes: OpeningRunesZon = .{},
    equipped: EquipmentZon = .{},
};
const NewGameZon = struct {
    schema: []const u8 = "suikoden-new-game/1",
    room: []const u8,
    spawn: Point,
    default_name: []const u8,
    money: u32,
    hero: HeroZon,
    story_defaults: enum { field_programs, none } = .none,
};

const Vec3 = struct { x: f32, y: f32, z: f32 };
const BattlePose = struct { rect: Rect, anchor_x: i16, anchor_y: i16 };
const BattleFrame = struct { pose: BattlePose, ticks: u16 };
const BattleLeap = struct {
    offset: Vec3,
    velocity: Vec3,
    acceleration_step: f32 = 0,
    ticks: u16,
};
const BattleMotion = struct {
    approach_start: u16,
    approach: BattleLeap,
    impact_tick: u16,
    return_start: u16,
    retreat: BattleLeap,
    duration: u16,
};
const BattleStats = struct {
    attack: u16,
    defense: u16,
    skill: u16,
    speed: u16,
    magic: u16,
    luck: u16,
    magic_defense: u16,
};
const BattleProfile = struct {
    id: []const u8,
    name: []const u8,
    max_hp: u16,
    level: u8,
    stats: BattleStats,
    sprite: BattlePose,
    attack: []const BattleFrame,
    motion: ?BattleMotion = null,
};
const BattleEncounter = struct {
    id: []const u8,
    title: []const u8,
    enemies: []const []const u8,
    experience_per_member: u16,
    positions: []const Vec3,
};
const BattleCamera = struct {
    transform: [3][4]f32,
    focal_length: f32,
    center_x: f32,
    center_y: f32,
};
const BattleTrialZon = struct {
    schema: []const u8 = "suikoden-battle-trial/2",
    atlas: []const u8 = "actors.png",
    background: []const u8 = "floor.png",
    party: []const BattleProfile,
    enemies: []const BattleProfile,
    encounters: []const BattleEncounter,
    party_positions: []const Vec3,
    formation_slots: [6]Vec3,
    camera: BattleCamera,
    sprite_scale: f32 = 1.0,
    scenery: []const struct { sprite: BattlePose, position: Vec3 } = &.{},
};

const SpecialBattlesZon = struct {
    wars: []const []const u8,
    duels: []const []const u8,
    endings: []const []const u8,
};
const JourneyZon = struct {
    schema: []const u8 = "suikoden2-journey/1",
    title: []const u8 = "Suikoden II - Opening Arc (Camp -> Cliff -> Kyaro)",
    battle: []const u8 = "battle/trial.zon",
    encounters: []const struct {} = &.{},
    treasures: []const struct {} = &.{},
    new_game_sha256: []const u8,
    special_battles: SpecialBattlesZon,
};

const RegionBgmTrackZon = struct {
    id: []const u8,
    path: []const u8,
    title: []const u8,
    sample_rate: u32,
    frames: u32,
    loop_start_frame: u32,
    volume: u8,
};
const RegionBgmRoomZon = struct {
    room: []const u8,
    track: []const u8,
};
const RegionBgmZon = struct {
    schema: []const u8 = "suikoden-region-bgm/1",
    tracks: []const RegionBgmTrackZon,
    rooms: []const RegionBgmRoomZon,
};

const s2_war_ids = [_][]const u8{
    "war_01", "war_02", "war_03", "war_04",
    "war_05", "war_06", "war_07", "war_08",
    "war_09", "war_10", "war_11", "war_12",
    "war_13", "war_14", "war_15", "war_16",
};
const s2_duel_ids = [_][]const u8{
    "idat_00", "idat_01", "idat_02", "idat_03",
    "idat_04", "idat_05", "idat_06",
};
const s2_ending_ids = [_][]const u8{"main"};

pub const ExportSummary = struct {
    schema: []const u8 = "suikoden2-va01-field-package/3",
    release: []const u8,
    atlas_width: u32,
    atlas_height: u32,
    rooms: usize,
    bgm_tracks: usize,
    room_zon_sha256: []const u8,
    new_game_zon_sha256: []const u8,
    journey_zon_sha256: []const u8,
    battle_trial_sha256: []const u8,
    region_bgm_sha256: []const u8,
    atlas_sha256: []const u8,
};

fn blit(dst: []Pixel, dst_w: u32, dst_h: u32, src: []const Pixel, src_w: u32, src_h: u32, ox: u32, oy: u32) void {
    for (0..src_h) |y| {
        const dy = oy + @as(u32, @intCast(y));
        if (dy >= dst_h) continue;
        for (0..src_w) |x| {
            const dx = ox + @as(u32, @intCast(x));
            if (dx >= dst_w) continue;
            const px = src[y * src_w + x];
            if (px[3] != 0) dst[dy * dst_w + dx] = px;
        }
    }
}

fn findFirstNonEmptyPiece(sec: *const s2_play.Section) usize {
    for (sec.pieces, 0..) |piece, idx| {
        if (piece.subpieces.len > 0) return idx;
    }
    return 0;
}

/// Replace `{hero}` with `"Riou"`, strip `{pause:N}` and `<XX>` control tags,
/// and split on Suikoden II's `\n---\n` page-break marker into clean RPG pages.
pub fn cleanDialoguePages(
    allocator: std.mem.Allocator,
    raw_lines: []const []const u8,
) ![]const []const u8 {
    var pages: std.ArrayList([]const u8) = .empty;
    for (raw_lines) |raw| {
        var chunks = std.mem.splitSequence(u8, raw, "\n---\n");
        while (chunks.next()) |chunk| {
            var buf: std.ArrayList(u8) = .empty;
            var i: usize = 0;
            while (i < chunk.len) {
                if (std.mem.startsWith(u8, chunk[i..], "{hero}")) {
                    try buf.appendSlice(allocator, "Riou");
                    i += "{hero}".len;
                } else if (std.mem.startsWith(u8, chunk[i..], "{pause:")) {
                    if (std.mem.indexOfScalarPos(u8, chunk, i, '}')) |end| {
                        i = end + 1;
                    } else {
                        i += 1;
                    }
                } else if (chunk[i] == '<' and i + 3 < chunk.len and chunk[i + 3] == '>') {
                    i += 4;
                } else {
                    try buf.append(allocator, chunk[i]);
                    i += 1;
                }
            }
            const trimmed = std.mem.trim(u8, buf.items, " \t\r\n");
            if (trimmed.len > 0) {
                try pages.append(allocator, try allocator.dupe(u8, trimmed));
            }
        }
    }
    return pages.toOwnedSlice(allocator);
}

fn findNearestWalkable(walkable: []const u8, width: i32, height: i32, want_x: i32, want_y: i32) Point {
    const cw: usize = @intCast(@divExact(width, 8));
    const ch: usize = @intCast(@divExact(height, 8));
    const wx: i32 = @divFloor(want_x, 8);
    const wy: i32 = @divFloor(want_y, 8);
    var radius: i32 = 0;
    while (radius < 32) : (radius += 1) {
        var dy: i32 = -radius;
        while (dy <= radius) : (dy += 1) {
            var dx: i32 = -radius;
            while (dx <= radius) : (dx += 1) {
                const cx = wx + dx;
                const cy = wy + dy;
                if (cx < 0 or cy < 0 or cx >= @as(i32, @intCast(cw)) or cy >= @as(i32, @intCast(ch))) continue;
                if (walkable[@as(usize, @intCast(cy)) * cw + @as(usize, @intCast(cx))] == '1') {
                    return .{ .x = cx * 8, .y = cy * 8 };
                }
            }
        }
    }
    return .{ .x = want_x, .y = want_y };
}

fn loadPlayContainer(
    io: std.Io,
    arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    path: []const u8,
) !s2_play.PlayContainer {
    const entry = try catalog.findEntry(entries, path);
    const bytes = try image.extract(io, arena, entry.lba, entry.size);
    return s2_play.PlayContainer.parse(arena, bytes);
}

fn packStandingSprite(
    arena: std.mem.Allocator,
    atlas_px: []Pixel,
    atlas_w: u32,
    atlas_h: u32,
    cell_index: u32,
    cell_w: u32,
    container: *const s2_play.PlayContainer,
) !Frame {
    const sec = if (container.field) |*f| f else &(container.battle orelse return error.MissingHeroFieldSprites);
    // Piece 1 is the front-facing standing pose in standard 12-piece S2 field sheets.
    const piece_idx: usize = if (sec.pieces.len > 1 and sec.pieces[1].subpieces.len > 0) 1 else findFirstNonEmptyPiece(sec);
    var img = (try sec.renderPieceRgba(arena, piece_idx)).?;
    defer img.deinit(arena);
    const ox: u32 = cell_index * cell_w;
    blit(atlas_px, atlas_w, atlas_h, img.pixels, img.width, img.height, ox, 0);
    return .{
        .rect = .{ .x = @intCast(ox), .y = 0, .w = @intCast(img.width), .h = @intCast(img.height) },
        .anchor_x = @intCast(img.width / 2),
        .anchor_y = @intCast(img.height),
        .ticks = 8,
    };
}

fn synthesizeBgmTrack(
    io: std.Io,
    arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    bgm_dir: std.Io.Dir,
    sdd_disc_path: []const u8,
    track_id: []const u8,
    wav_filename: []const u8,
    title: []const u8,
) !RegionBgmTrackZon {
    const sample_rate: u32 = 22050;
    const entry = try catalog.findEntry(entries, sdd_disc_path);
    const sdd_bytes = try image.extract(io, arena, entry.lba, entry.size);
    const seqs = try s2_kdt2.parseAllSequences(arena, sdd_bytes);
    if (seqs.len == 0) return error.InvalidKdt1Header;
    const wav = try s2_kdt2.synthesizeToWav(arena, sdd_bytes, &seqs[0], sample_rate, 20);
    try bgm_dir.writeFile(io, .{ .sub_path = wav_filename, .data = wav });
    const data_bytes: u32 = if (wav.len > 44) @intCast(wav.len - 44) else 0;
    const frames: u32 = @max(1, data_bytes / 4);
    return .{
        .id = track_id,
        .path = try std.fmt.allocPrint(arena, "bgm/{s}", .{wav_filename}),
        .title = title,
        .sample_rate = sample_rate,
        .frames = frames,
        .loop_start_frame = 0,
        .volume = 112,
    };
}

pub fn exportVa01FieldPackage(
    io: std.Io,
    arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    id: s2_release.Identified,
    out_dir: std.Io.Dir,
) !ExportSummary {
    // 1. Decode opening cast field & battle sprites from CDROM/120_PLAY/.
    var shu = try loadPlayContainer(io, arena, image, entries, "CDROM/120_PLAY/SHU.BIN");
    defer shu.deinit(arena);
    var joi = try loadPlayContainer(io, arena, image, entries, "CDROM/120_PLAY/JOI.BIN");
    defer joi.deinit(arena);
    var nan = try loadPlayContainer(io, arena, image, entries, "CDROM/120_PLAY/NAN.BIN");
    defer nan.deinit(arena);
    var vic = try loadPlayContainer(io, arena, image, entries, "CDROM/120_PLAY/VIC.BIN");
    defer vic.deinit(arena);
    var fri = try loadPlayContainer(io, arena, image, entries, "CDROM/120_PLAY/FRI.BIN");
    defer fri.deinit(arena);

    const field_sec = &(shu.field orelse return error.MissingHeroFieldSprites);
    if (field_sec.pieces.len < 12 or field_sec.anims.len < 4) return error.InvalidHeroFieldSprites;

    const cell_w: u32 = 32;
    const cell_h: u32 = 56;
    const atlas_cells: u32 = 16; // 0..11 Riou walk + 12 Jowy + 13 Nanami + 14 Viktor + 15 Flik
    const atlas_w: u32 = atlas_cells * cell_w; // 512
    const atlas_h: u32 = cell_h; // 56
    const atlas_px = try arena.alloc(Pixel, @as(usize, atlas_w) * atlas_h);
    @memset(atlas_px, .{ 0, 0, 0, 0 });

    var piece_rects: [12]Rect = undefined;
    var piece_anchors: [12]Point = undefined;
    for (0..12) |pi| {
        var img = (try field_sec.renderPieceRgba(arena, pi)).?;
        defer img.deinit(arena);
        const ox: u32 = @as(u32, @intCast(pi)) * cell_w;
        blit(atlas_px, atlas_w, atlas_h, img.pixels, img.width, img.height, ox, 0);
        piece_rects[pi] = .{
            .x = @intCast(ox),
            .y = 0,
            .w = @intCast(img.width),
            .h = @intCast(img.height),
        };
        piece_anchors[pi] = .{
            .x = @intCast(img.width / 2),
            .y = @intCast(img.height),
        };
    }

    const jowy_sprite = try packStandingSprite(arena, atlas_px, atlas_w, atlas_h, 12, cell_w, &joi);
    const nanami_sprite = try packStandingSprite(arena, atlas_px, atlas_w, atlas_h, 13, cell_w, &nan);
    const viktor_sprite = try packStandingSprite(arena, atlas_px, atlas_w, atlas_h, 14, cell_w, &vic);
    const flik_sprite = try packStandingSprite(arena, atlas_px, atlas_w, atlas_h, 15, cell_w, &fri);

    const dirs = [4]Direction{ .down, .up, .left, .right };
    var clips: [4]Clip = undefined;
    for (0..4) |di| {
        const anim = field_sec.anims[di];
        const frames = try arena.alloc(Frame, anim.frames.len);
        for (anim.frames, 0..) |af, fi| {
            const p = af.piece_idx;
            frames[fi] = .{
                .rect = piece_rects[p],
                .anchor_x = piece_anchors[p].x,
                .anchor_y = piece_anchors[p].y,
                .ticks = if (af.duration == 0) 8 else af.duration,
            };
        }
        clips[di] = .{ .direction = dirs[di], .idle_frame = 1, .frames = frames };
    }

    const atlas_png = try rgba_png.encode(arena, atlas_w, atlas_h, atlas_px);
    try out_dir.writeFile(io, .{ .sub_path = "atlas.png", .data = atlas_png });

    // 2. Decode 3 opening Suikoden II areas: VA01 (Camp), VA09 (Cliff), VA05 (Genkaku's Dojo).
    const va01_entry = try catalog.findEntry(entries, "CDROM/010_ARA/VA01.BIN");
    const va01_bytes = try image.extract(io, arena, va01_entry.lba, va01_entry.size);
    const va01_meta = try s2_area.extractFromBytes(io, arena, va01_entry.path, va01_bytes, null);

    const va09_entry = try catalog.findEntry(entries, "CDROM/010_ARA/VA09.BIN");
    const va09_bytes = try image.extract(io, arena, va09_entry.lba, va09_entry.size);
    const va09_meta = try s2_area.extractFromBytes(io, arena, va09_entry.path, va09_bytes, null);

    const va05_entry = try catalog.findEntry(entries, "CDROM/010_ARA/VA05.BIN");
    const va05_bytes = try image.extract(io, arena, va05_entry.lba, va05_entry.size);
    const va05_meta = try s2_area.extractFromBytes(io, arena, va05_entry.path, va05_bytes, null);

    var field_dir = try out_dir.createDirPathOpen(io, "field", .{});
    defer field_dir.close(io);

    var va01_renders: [4]s2_area.RoomRender = undefined;
    for (0..4) |ri| {
        va01_renders[ri] = try s2_area.renderRoomByIndex(arena, va01_bytes, ri);
        const sub = try std.fmt.allocPrint(arena, "va01_room_{d}.png", .{ri});
        const png = try rgba_png.encode(arena, va01_renders[ri].width, va01_renders[ri].height, va01_renders[ri].pixels);
        try field_dir.writeFile(io, .{ .sub_path = sub, .data = png });
    }

    const va09_render = try s2_area.renderRoomByIndex(arena, va09_bytes, 0);
    try field_dir.writeFile(io, .{
        .sub_path = "va09_room_0.png",
        .data = try rgba_png.encode(arena, va09_render.width, va09_render.height, va09_render.pixels),
    });

    const va05_render = try s2_area.renderRoomByIndex(arena, va05_bytes, 0);
    try field_dir.writeFile(io, .{
        .sub_path = "va05_room_0.png",
        .data = try rgba_png.encode(arena, va05_render.width, va05_render.height, va05_render.pixels),
    });

    // Verified walkable anchors across all 6 rooms.
    const r1_start = findNearestWalkable(va01_renders[1].walkable, va01_renders[1].width, va01_renders[1].height, 144, 144);
    const r1_return = findNearestWalkable(va01_renders[1].walkable, va01_renders[1].width, va01_renders[1].height, 144, 200);
    const r0_camp = findNearestWalkable(va01_renders[0].walkable, va01_renders[0].width, va01_renders[0].height, 416, 384);
    const r2_entry = findNearestWalkable(va01_renders[2].walkable, va01_renders[2].width, va01_renders[2].height, 144, 136);
    const r3_entry = findNearestWalkable(va01_renders[3].walkable, va01_renders[3].width, va01_renders[3].height, 40, 104);
    const r9_cliff = findNearestWalkable(va09_render.walkable, va09_render.width, va09_render.height, 496, 896);
    const r5_kyaro = findNearestWalkable(va05_render.walkable, va05_render.width, va05_render.height, 368, 800);

    // Clean real decoded dialogue pages from VA01, VA09, and VA05.
    const jowy_tent_pages = try cleanDialoguePages(arena, &.{
        va01_meta.dialogues[0],
        va01_meta.dialogues[1],
        va01_meta.dialogues[2],
    });
    const rowd_camp_pages = try cleanDialoguePages(arena, &.{
        va01_meta.dialogues[7],
        va01_meta.dialogues[10],
        va01_meta.dialogues[11],
    });
    const jowy_camp_pages = try cleanDialoguePages(arena, &.{
        va01_meta.dialogues[8],
    });
    const jowy_cliff_pages = try cleanDialoguePages(arena, &.{
        va09_meta.dialogues[36],
        va09_meta.dialogues[41],
        va09_meta.dialogues[43],
    });
    const nanami_kyaro_pages = try cleanDialoguePages(arena, &.{
        va05_meta.dialogues[8],
        va05_meta.dialogues[11],
        va05_meta.dialogues[15],
    });
    const viktor_kyaro_pages = try cleanDialoguePages(arena, &.{
        va05_meta.dialogues[2],
        va05_meta.dialogues[5],
    });
    const flik_kyaro_pages = try cleanDialoguePages(arena, &.{
        va05_meta.dialogues[6],
    });

    const r0_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = va01_renders[0].width, .h = va01_renders[0].height }, .x = 0, .y = 0, .depth = 0 }});
    const r1_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = va01_renders[1].width, .h = va01_renders[1].height }, .x = 0, .y = 0, .depth = 0 }});
    const r2_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = va01_renders[2].width, .h = va01_renders[2].height }, .x = 0, .y = 0, .depth = 0 }});
    const r3_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = va01_renders[3].width, .h = va01_renders[3].height }, .x = 0, .y = 0, .depth = 0 }});
    const r9_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = va09_render.width, .h = va09_render.height }, .x = 0, .y = 0, .depth = 0 }});
    const r5_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = va05_render.width, .h = va05_render.height }, .x = 0, .y = 0, .depth = 0 }});

    const r1_npcs = try arena.dupe(Npc, &.{.{
        .id = "jowy_tent",
        .name = "Jowy",
        .x = r1_start.x,
        .y = r1_start.y - 16,
        .pages = jowy_tent_pages,
        .sprite = jowy_sprite,
    }});
    const r0_npcs = try arena.dupe(Npc, &.{
        .{
            .id = "captain_rowd",
            .name = "Captain Rowd",
            .x = r0_camp.x + 16,
            .y = r0_camp.y,
            .pages = rowd_camp_pages,
            .sprite = flik_sprite,
        },
        .{
            .id = "jowy_camp",
            .name = "Jowy",
            .x = r0_camp.x - 16,
            .y = r0_camp.y,
            .pages = jowy_camp_pages,
            .sprite = jowy_sprite,
        },
    });
    const r9_npcs = try arena.dupe(Npc, &.{.{
        .id = "jowy_cliff",
        .name = "Jowy",
        .x = r9_cliff.x,
        .y = r9_cliff.y - 16,
        .pages = jowy_cliff_pages,
        .sprite = jowy_sprite,
    }});
    const r5_npcs = try arena.dupe(Npc, &.{
        .{
            .id = "nanami_kyaro",
            .name = "Nanami",
            .x = r5_kyaro.x,
            .y = r5_kyaro.y - 16,
            .pages = nanami_kyaro_pages,
            .sprite = nanami_sprite,
        },
        .{
            .id = "viktor_kyaro",
            .name = "Viktor",
            .x = r5_kyaro.x - 24,
            .y = r5_kyaro.y,
            .pages = viktor_kyaro_pages,
            .sprite = viktor_sprite,
        },
        .{
            .id = "flik_kyaro",
            .name = "Flik",
            .x = r5_kyaro.x + 24,
            .y = r5_kyaro.y,
            .pages = flik_kyaro_pages,
            .sprite = flik_sprite,
        },
    });

    const r1_exits = try arena.dupe(Exit, &.{.{
        .x = 128,
        .y = 224,
        .w = 48,
        .h = 16,
        .room = "va01_room_0",
        .spawn_x = r0_camp.x,
        .spawn_y = r0_camp.y,
        .arrival_facing = .down,
    }});
    const r0_exits = try arena.dupe(Exit, &.{
        .{
            .x = r0_camp.x - 8,
            .y = r0_camp.y - 32,
            .w = 24,
            .h = 16,
            .room = "va01_room_1",
            .spawn_x = r1_return.x,
            .spawn_y = r1_return.y,
            .arrival_facing = .up,
        },
        .{
            .x = r0_camp.x + 48,
            .y = r0_camp.y - 8,
            .w = 16,
            .h = 32,
            .room = "va01_room_2",
            .spawn_x = r2_entry.x,
            .spawn_y = r2_entry.y,
            .arrival_facing = .right,
        },
    });
    const r2_exits = try arena.dupe(Exit, &.{
        .{
            .x = r2_entry.x - 24,
            .y = r2_entry.y - 8,
            .w = 16,
            .h = 32,
            .room = "va01_room_0",
            .spawn_x = r0_camp.x,
            .spawn_y = r0_camp.y,
            .arrival_facing = .left,
        },
        .{
            .x = r2_entry.x + 24,
            .y = r2_entry.y - 8,
            .w = 16,
            .h = 32,
            .room = "va01_room_3",
            .spawn_x = r3_entry.x,
            .spawn_y = r3_entry.y,
            .arrival_facing = .right,
        },
    });
    const r3_exits = try arena.dupe(Exit, &.{
        .{
            .x = 0,
            .y = r3_entry.y - 8,
            .w = 16,
            .h = 32,
            .room = "va01_room_2",
            .spawn_x = r2_entry.x,
            .spawn_y = r2_entry.y,
            .arrival_facing = .left,
        },
        .{
            .x = r3_entry.x + 24,
            .y = r3_entry.y - 8,
            .w = 16,
            .h = 32,
            .room = "va09_room_0",
            .spawn_x = r9_cliff.x,
            .spawn_y = r9_cliff.y,
            .arrival_facing = .up,
        },
    });
    const r9_exits = try arena.dupe(Exit, &.{
        .{
            .x = r9_cliff.x - 16,
            .y = r9_cliff.y + 32,
            .w = 32,
            .h = 16,
            .room = "va01_room_3",
            .spawn_x = r3_entry.x,
            .spawn_y = r3_entry.y,
            .arrival_facing = .left,
        },
        .{
            .x = r9_cliff.x - 16,
            .y = r9_cliff.y - 40,
            .w = 32,
            .h = 16,
            .room = "va05_room_0",
            .spawn_x = r5_kyaro.x,
            .spawn_y = r5_kyaro.y,
            .arrival_facing = .up,
        },
    });
    const r5_exits = try arena.dupe(Exit, &.{.{
        .x = r5_kyaro.x - 16,
        .y = r5_kyaro.y + 40,
        .w = 32,
        .h = 16,
        .room = "va09_room_0",
        .spawn_x = r9_cliff.x,
        .spawn_y = r9_cliff.y,
        .arrival_facing = .down,
    }});

    const rooms = try arena.dupe(Room, &.{
        .{
            .id = "va01_room_1",
            .title = "Youth Brigade Tent",
            .width = va01_renders[1].width,
            .height = va01_renders[1].height,
            .walkable = va01_renders[1].walkable,
            .draws = r1_draws,
            .npcs = r1_npcs,
            .exits = r1_exits,
            .scenery_atlas = "field/va01_room_1.png",
        },
        .{
            .id = "va01_room_0",
            .title = "Highland Camp",
            .width = va01_renders[0].width,
            .height = va01_renders[0].height,
            .walkable = va01_renders[0].walkable,
            .draws = r0_draws,
            .npcs = r0_npcs,
            .exits = r0_exits,
            .scenery_atlas = "field/va01_room_0.png",
        },
        .{
            .id = "va01_room_2",
            .title = "Mountain Escape Path",
            .width = va01_renders[2].width,
            .height = va01_renders[2].height,
            .walkable = va01_renders[2].walkable,
            .draws = r2_draws,
            .npcs = &.{},
            .exits = r2_exits,
            .scenery_atlas = "field/va01_room_2.png",
        },
        .{
            .id = "va01_room_3",
            .title = "East Cliff Path",
            .width = va01_renders[3].width,
            .height = va01_renders[3].height,
            .walkable = va01_renders[3].walkable,
            .draws = r3_draws,
            .npcs = &.{},
            .exits = r3_exits,
            .scenery_atlas = "field/va01_room_3.png",
        },
        .{
            .id = "va09_room_0",
            .title = "Waterfall Cliff Overlook",
            .width = va09_render.width,
            .height = va09_render.height,
            .walkable = va09_render.walkable,
            .draws = r9_draws,
            .npcs = r9_npcs,
            .exits = r9_exits,
            .scenery_atlas = "field/va09_room_0.png",
        },
        .{
            .id = "va05_room_0",
            .title = "Genkaku's Dojo (Kyaro Hills)",
            .width = va05_render.width,
            .height = va05_render.height,
            .walkable = va05_render.walkable,
            .draws = r5_draws,
            .npcs = r5_npcs,
            .exits = r5_exits,
            .scenery_atlas = "field/va05_room_0.png",
        },
    });

    const pkg = FieldPackageZon{
        .start_room = "va01_room_1",
        .start_x = r1_start.x,
        .start_y = r1_start.y,
        .player_clips = clips,
        .rooms = rooms,
    };
    const room_zon = try zon_fmt.stringifyAlloc(arena, pkg);
    try out_dir.writeFile(io, .{ .sub_path = "room.zon", .data = room_zon });

    // 3. Emit `new_game.zon` from Riou's real CDROM/280_GAME/VARIA.BIN record[1],
    //    including Suikoden II's 7th stat (`magic_defense`) and 3-slot `runes`.
    const varia_entry = try catalog.findEntry(entries, "CDROM/280_GAME/VARIA.BIN");
    const varia_bytes = try image.extract(io, arena, varia_entry.lba, varia_entry.size);
    const varia = try s2_tables.parseVariaInitial(arena, varia_bytes);
    const riou = varia[1];
    const seed = NewGameZon{
        .room = "va01_room_1",
        .spawn = r1_start,
        .default_name = "Riou",
        .money = 0,
        .hero = .{
            .member = .{
                .id = "hero",
                .name = "Riou",
                .hp = riou.cur_hp,
                .max_hp = riou.max_hp,
            },
            .level = riou.level,
            .base_stats = .{
                .power = riou.stats[0],
                .skill = riou.stats[2],
                .defense = riou.stats[3],
                .speed = riou.stats[5],
                .magic = riou.stats[1],
                .luck = riou.stats[6],
                .magic_defense = riou.stats[4],
            },
            .weapon_level = riou.weapon_level,
        },
    };
    const new_game_zon = try zon_fmt.stringifyAlloc(arena, seed);
    try out_dir.writeFile(io, .{ .sub_path = "new_game.zon", .data = new_game_zon });
    const new_game_sha256 = try arena.dupe(u8, &catalog.sha256Hex(new_game_zon));

    // 4. Emit `battle/trial.zon`, `battle/actors.png`, and `battle/floor.png`.
    var battle_dir = try out_dir.createDirPathOpen(io, "battle", .{});
    defer battle_dir.close(io);

    const hero_bsec = if (shu.battle) |*b| b else field_sec;
    const foe_bsec = if (joi.battle) |*b| b else if (joi.field) |*f| f else field_sec;
    var hero_bimg = (try hero_bsec.renderPieceRgba(arena, findFirstNonEmptyPiece(hero_bsec))).?;
    defer hero_bimg.deinit(arena);
    var foe_bimg = (try foe_bsec.renderPieceRgba(arena, findFirstNonEmptyPiece(foe_bsec))).?;
    defer foe_bimg.deinit(arena);

    const b_atlas_w: u32 = hero_bimg.width + foe_bimg.width;
    const b_atlas_h: u32 = @max(hero_bimg.height, foe_bimg.height);
    const b_atlas_px = try arena.alloc(Pixel, @as(usize, b_atlas_w) * b_atlas_h);
    @memset(b_atlas_px, .{ 0, 0, 0, 0 });
    blit(b_atlas_px, b_atlas_w, b_atlas_h, hero_bimg.pixels, hero_bimg.width, hero_bimg.height, 0, 0);
    blit(b_atlas_px, b_atlas_w, b_atlas_h, foe_bimg.pixels, foe_bimg.width, foe_bimg.height, hero_bimg.width, 0);
    const b_actors_png = try rgba_png.encode(arena, b_atlas_w, b_atlas_h, b_atlas_px);
    try battle_dir.writeFile(io, .{ .sub_path = "actors.png", .data = b_actors_png });

    const floor_w: u32 = 320;
    const floor_h: u32 = 240;
    const floor_px = try arena.alloc(Pixel, floor_w * floor_h);
    const crop_x: usize = 256;
    const crop_y: usize = 264;
    for (0..floor_h) |y| {
        const src_row = (crop_y + y) * va01_renders[0].width + crop_x;
        @memcpy(floor_px[y * floor_w ..][0..floor_w], va01_renders[0].pixels[src_row..][0..floor_w]);
    }
    const floor_png = try rgba_png.encode(arena, floor_w, floor_h, floor_px);
    try battle_dir.writeFile(io, .{ .sub_path = "floor.png", .data = floor_png });

    const hero_pose = BattlePose{
        .rect = .{ .x = 0, .y = 0, .w = @intCast(hero_bimg.width), .h = @intCast(hero_bimg.height) },
        .anchor_x = @intCast(hero_bimg.width / 2),
        .anchor_y = @intCast(hero_bimg.height),
    };
    const foe_pose = BattlePose{
        .rect = .{ .x = @intCast(hero_bimg.width), .y = 0, .w = @intCast(foe_bimg.width), .h = @intCast(foe_bimg.height) },
        .anchor_x = @intCast(foe_bimg.width / 2),
        .anchor_y = @intCast(foe_bimg.height),
    };
    const hero_attack_frames = try arena.dupe(BattleFrame, &.{
        .{ .pose = hero_pose, .ticks = 20 },
    });
    const hero_motion = BattleMotion{
        .approach_start = 0,
        .approach = .{ .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = -2, .y = 0, .z = 0 }, .ticks = 6 },
        .impact_tick = 10,
        .return_start = 14,
        .retreat = .{ .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = 2, .y = 0, .z = 0 }, .ticks = 6 },
        .duration = 20,
    };
    const battle_party = try arena.dupe(BattleProfile, &.{.{
        .id = "hero",
        .name = "Riou",
        .max_hp = riou.max_hp,
        .level = riou.level,
        .stats = .{
            .attack = riou.stats[0],
            .defense = riou.stats[3],
            .skill = riou.stats[2],
            .speed = riou.stats[5],
            .magic = riou.stats[1],
            .luck = riou.stats[6],
            .magic_defense = riou.stats[4],
        },
        .sprite = hero_pose,
        .attack = hero_attack_frames,
        .motion = hero_motion,
    }});
    const battle_enemies = try arena.dupe(BattleProfile, &.{.{
        .id = "highland_ambush",
        .name = "Highland Soldier",
        .max_hp = 20,
        .level = 1,
        .stats = .{
            .attack = 10,
            .defense = 8,
            .skill = 10,
            .speed = 9,
            .magic = 5,
            .luck = 8,
            .magic_defense = 6,
        },
        .sprite = foe_pose,
        .attack = &.{},
    }});
    const battle_encounters = try arena.dupe(BattleEncounter, &.{.{
        .id = "va01_camp_ambush",
        .title = "Highland Camp Ambush",
        .enemies = try arena.dupe([]const u8, &.{"highland_ambush"}),
        .experience_per_member = 40,
        .positions = try arena.dupe(Vec3, &.{.{ .x = -120, .y = 0, .z = 0 }}),
    }});
    const battle_trial = BattleTrialZon{
        .party = battle_party,
        .enemies = battle_enemies,
        .encounters = battle_encounters,
        .party_positions = try arena.dupe(Vec3, &.{.{ .x = 120, .y = 0, .z = 0 }}),
        .formation_slots = .{
            .{ .x = 120, .y = 0, .z = -40 },
            .{ .x = 120, .y = 0, .z = 0 },
            .{ .x = 120, .y = 0, .z = 40 },
            .{ .x = 170, .y = 0, .z = -40 },
            .{ .x = 170, .y = 0, .z = 0 },
            .{ .x = 170, .y = 0, .z = 40 },
        },
        .camera = .{
            .transform = .{
                .{ 1, 0, 0, 0 },
                .{ 0, 1, 0, 0 },
                .{ 0, 0, 1, 320 },
            },
            .focal_length = 256,
            .center_x = 160,
            .center_y = 120,
        },
    };
    const battle_trial_zon = try zon_fmt.stringifyAlloc(arena, battle_trial);
    try battle_dir.writeFile(io, .{ .sub_path = "trial.zon", .data = battle_trial_zon });

    // 5. Synthesize 3 real Suikoden II KDT1/pBAV BGM tracks and emit `audio/region_bgm.zon`.
    var audio_dir = try out_dir.createDirPathOpen(io, "audio", .{});
    defer audio_dir.close(io);
    var bgm_dir = try audio_dir.createDirPathOpen(io, "bgm", .{});
    defer bgm_dir.close(io);

    const camp_track = try synthesizeBgmTrack(io, arena, image, entries, bgm_dir, "CDROM/010_ARA/CYUTON.SDD", "s2_camp", "va01_camp.wav", "Highland Youth Brigade Camp");
    const promise_track = try synthesizeBgmTrack(io, arena, image, entries, bgm_dir, "CDROM/010_ARA/YAKUSO1.SDD", "s2_promise", "va09_promise.wav", "The Promise");
    const kyaro_track = try synthesizeBgmTrack(io, arena, image, entries, bgm_dir, "CDROM/010_ARA/KYARO.SDD", "s2_kyaro", "va05_kyaro.wav", "Kyaro Town");

    const bgm_tracks = try arena.dupe(RegionBgmTrackZon, &.{ camp_track, promise_track, kyaro_track });
    const bgm_rooms = try arena.dupe(RegionBgmRoomZon, &.{
        .{ .room = "va01_room_1", .track = "s2_camp" },
        .{ .room = "va01_room_0", .track = "s2_camp" },
        .{ .room = "va01_room_2", .track = "s2_camp" },
        .{ .room = "va01_room_3", .track = "s2_camp" },
        .{ .room = "va09_room_0", .track = "s2_promise" },
        .{ .room = "va05_room_0", .track = "s2_kyaro" },
    });
    const region_bgm_zon = try zon_fmt.stringifyAlloc(arena, RegionBgmZon{
        .tracks = bgm_tracks,
        .rooms = bgm_rooms,
    });
    try audio_dir.writeFile(io, .{ .sub_path = "region_bgm.zon", .data = region_bgm_zon });

    // 6. Emit `journey.zon` (`suikoden2-journey/1`).
    const journey_manifest = JourneyZon{
        .new_game_sha256 = new_game_sha256,
        .special_battles = .{
            .wars = &s2_war_ids,
            .duels = &s2_duel_ids,
            .endings = &s2_ending_ids,
        },
    };
    const journey_zon = try zon_fmt.stringifyAlloc(arena, journey_manifest);
    try out_dir.writeFile(io, .{ .sub_path = "journey.zon", .data = journey_zon });

    const summary = ExportSummary{
        .release = @tagName(id.id),
        .atlas_width = atlas_w,
        .atlas_height = atlas_h,
        .rooms = rooms.len,
        .bgm_tracks = bgm_tracks.len,
        .room_zon_sha256 = try arena.dupe(u8, &catalog.sha256Hex(room_zon)),
        .new_game_zon_sha256 = new_game_sha256,
        .journey_zon_sha256 = try arena.dupe(u8, &catalog.sha256Hex(journey_zon)),
        .battle_trial_sha256 = try arena.dupe(u8, &catalog.sha256Hex(battle_trial_zon)),
        .region_bgm_sha256 = try arena.dupe(u8, &catalog.sha256Hex(region_bgm_zon)),
        .atlas_sha256 = try arena.dupe(u8, &catalog.sha256Hex(atlas_png)),
    };
    const prov_zon = try zon_fmt.stringifyAlloc(arena, summary);
    try out_dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = prov_zon });

    // 7. Emit self-contained `-Dpackage-content` binding files.
    const disc_source_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-disc-source/1",
        .release = @tagName(id.id),
        .boot_path = id.boot_path,
        .boot_sha256 = @as([]const u8, &id.boot_sha256),
    });
    try out_dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = disc_source_zon });

    var services_dir = try out_dir.createDirPathOpen(io, "services", .{});
    defer services_dir.close(io);
    const inn_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-inn/1",
        .room = "va01_inn",
        .npc = "innkeeper",
        .price_per_member = 10,
        .choices = .{ "Rest", "Cancel" },
        .insufficient_funds = "Not enough potch.",
    });
    try services_dir.writeFile(io, .{ .sub_path = "inn.zon", .data = inn_zon });

    const items_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-items/1",
        .room = "va01_room_0",
        .npc = "jowy_camp",
        .greeting = "Supplies for the Youth Brigade.",
        .medicine = .{
            .name = "Medicine",
            .price = 100,
            .uses = 6,
            .heal_hp = 100,
        },
        .stock = .{.medicine},
    });
    try services_dir.writeFile(io, .{ .sub_path = "items.zon", .data = items_zon });

    var duel_dir = try out_dir.createDirPathOpen(io, "duel", .{});
    defer duel_dir.close(io);
    try duel_dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });

    var war_dir = try out_dir.createDirPathOpen(io, "war", .{});
    defer war_dir.close(io);
    try war_dir.writeFile(io, .{ .sub_path = "resources.bin", .data = "" });
    try war_dir.writeFile(io, .{ .sub_path = "resources.zon", .data = ".{}\n" });
    try war_dir.writeFile(io, .{ .sub_path = "scenarios.zon", .data = ".{}\n" });
    try war_dir.writeFile(io, .{ .sub_path = "content_manifest.zon", .data = ".{}\n" });

    return summary;
}

test "findNearestWalkable picks the exact cell when open or steps onto the closest open cell" {
    const grid = "0000" ++ "0100" ++ "0000" ++ "0000";
    try std.testing.expectEqual(Point{ .x = 8, .y = 8 }, findNearestWalkable(grid, 32, 32, 8, 8));
    try std.testing.expectEqual(Point{ .x = 8, .y = 8 }, findNearestWalkable(grid, 32, 32, 0, 0));
}

test "cleanDialoguePages substitutes hero name, strips control tags, and splits pages" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const pages = try cleanDialoguePages(arena.allocator(), &.{
        "<06><01>\"Hey {hero}!{pause:2}\n---\nAre you okay?\"",
    });
    try std.testing.expectEqual(@as(usize, 2), pages.len);
    try std.testing.expectEqualStrings("\"Hey Riou!", pages[0]);
    try std.testing.expectEqualStrings("Are you okay?\"", pages[1]);
}
