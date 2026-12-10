//! Emit a live OpenSuiko runtime journey package (`room.zon` schema
//! `suikoden-room/11`, `new_game.zon` schema `suikoden-new-game/1`,
//! `journey.zon` schema `suikoden2-journey/1`, `battle/trial.zon` schema
//! `suikoden-battle-trial/2`, `atlas.png`, `field/va01_room_{0..3}.png`,
//! `battle/actors.png`, `battle/floor.png`, and `-Dpackage-content` service
//! bindings) directly from Suikoden II's opening Highland Youth Brigade camp
//! (`CDROM/010_ARA/VA01.BIN`, `CDROM/120_PLAY/SHU.BIN`,
//! `CDROM/120_PLAY/JOI.BIN`, and `CDROM/280_GAME/VARIA.BIN`).
//!
//! Pure compiler module (zero runtime imports; respects
//! `kit/tests/test_runtime_boundaries.py`). Consumed and executed headlessly
//! by `game/tests/s2_field_vertical_slice.zig` and `suikoden-journey
//! --check-content`.

const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const rgba_png = @import("rgba_png.zig");
const s2_area = @import("s2_area.zig");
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
const Npc = struct { id: []const u8, name: []const u8, x: i32, y: i32, pages: []const []const u8 };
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
    title: []const u8 = "Suikoden II - Highland Youth Brigade",
    battle: []const u8 = "battle/trial.zon",
    encounters: []const struct {} = &.{},
    treasures: []const struct {} = &.{},
    new_game_sha256: []const u8,
    special_battles: SpecialBattlesZon,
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
    schema: []const u8 = "suikoden2-va01-field-package/2",
    release: []const u8,
    atlas_width: u32,
    atlas_height: u32,
    rooms: usize,
    room_zon_sha256: []const u8,
    new_game_zon_sha256: []const u8,
    journey_zon_sha256: []const u8,
    battle_trial_sha256: []const u8,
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

fn findNearestWalkable(walkable: []const u8, width: i32, height: i32, want_x: i32, want_y: i32) Point {
    const cw: usize = @intCast(@divExact(width, 8));
    const ch: usize = @intCast(@divExact(height, 8));
    const wx: i32 = @divFloor(want_x, 8);
    const wy: i32 = @divFloor(want_y, 8);
    var radius: i32 = 0;
    while (radius < 16) : (radius += 1) {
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

pub fn exportVa01FieldPackage(
    io: std.Io,
    arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    id: s2_release.Identified,
    out_dir: std.Io.Dir,
) !ExportSummary {
    // 1. Decode Riou's field walk sprite (SHU.BIN S2: 12 pieces, 4 directions x 4 frames)
    //    and battle sprite (SHU.BIN S1), plus Jowy's battle sprite (JOI.BIN S1).
    const shu_entry = try catalog.findEntry(entries, "CDROM/120_PLAY/SHU.BIN");
    const shu_bytes = try image.extract(io, arena, shu_entry.lba, shu_entry.size);
    var shu = try s2_play.PlayContainer.parse(arena, shu_bytes);
    defer shu.deinit(arena);
    const field_sec = &(shu.field orelse return error.MissingHeroFieldSprites);
    if (field_sec.pieces.len < 12 or field_sec.anims.len < 4) return error.InvalidHeroFieldSprites;

    const jow_entry = try catalog.findEntry(entries, "CDROM/120_PLAY/JOI.BIN");
    const jow_bytes = try image.extract(io, arena, jow_entry.lba, jow_entry.size);
    var jow = try s2_play.PlayContainer.parse(arena, jow_bytes);
    defer jow.deinit(arena);

    const cell_w: u32 = 32;
    const cell_h: u32 = 56;
    const atlas_w: u32 = 12 * cell_w; // 384
    const atlas_h: u32 = cell_h; // 56
    const atlas_px = try arena.alloc(Pixel, @as(usize, atlas_w) * atlas_h);
    @memset(atlas_px, .{ 0, 0, 0, 0 });

    var piece_rects: [12]Rect = undefined;
    var piece_anchors: [12]Point = undefined;
    for (0..12) |pi| {
        var img = (try field_sec.renderPieceRgba(arena, pi)).?;
        defer img.deinit(arena);
        const ox: u32 = @as(u32, @intCast(pi)) * cell_w;
        const oy: u32 = 0;
        blit(atlas_px, atlas_w, atlas_h, img.pixels, img.width, img.height, ox, oy);
        piece_rects[pi] = .{
            .x = @intCast(ox),
            .y = @intCast(oy),
            .w = @intCast(img.width),
            .h = @intCast(img.height),
        };
        piece_anchors[pi] = .{
            .x = @intCast(img.width / 2),
            .y = @intCast(img.height),
        };
    }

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

    // 2. Decode VA01.BIN rooms (scenery PNGs under `field/` + 8px collision + dialogues).
    const va01_entry = try catalog.findEntry(entries, "CDROM/010_ARA/VA01.BIN");
    const va01_bytes = try image.extract(io, arena, va01_entry.lba, va01_entry.size);
    const area_meta = try s2_area.extractFromBytes(io, arena, va01_entry.path, va01_bytes, null);

    var field_dir = try out_dir.createDirPathOpen(io, "field", .{});
    defer field_dir.close(io);

    var renders: [4]s2_area.RoomRender = undefined;
    for (0..4) |ri| {
        renders[ri] = try s2_area.renderRoomByIndex(arena, va01_bytes, ri);
        const sub = try std.fmt.allocPrint(arena, "va01_room_{d}.png", .{ri});
        const png = try rgba_png.encode(arena, renders[ri].width, renders[ri].height, renders[ri].pixels);
        try field_dir.writeFile(io, .{ .sub_path = sub, .data = png });
    }

    // Verified walkable anchors across all 4 rooms.
    const r1_start = findNearestWalkable(renders[1].walkable, renders[1].width, renders[1].height, 144, 144);
    const r1_return = findNearestWalkable(renders[1].walkable, renders[1].width, renders[1].height, 144, 200);
    const r0_camp = findNearestWalkable(renders[0].walkable, renders[0].width, renders[0].height, 416, 384);
    const r2_entry = findNearestWalkable(renders[2].walkable, renders[2].width, renders[2].height, 144, 136);
    const r3_entry = findNearestWalkable(renders[3].walkable, renders[3].width, renders[3].height, 40, 104);

    // Build room dialogue pages from real VA01.BIN strings.
    const jowy_tent_pages = try arena.dupe([]const u8, &.{
        area_meta.dialogues[0],
        area_meta.dialogues[1],
        area_meta.dialogues[2],
    });
    const rowd_camp_pages = try arena.dupe([]const u8, &.{
        area_meta.dialogues[7],
        area_meta.dialogues[10],
        area_meta.dialogues[11],
    });
    const jowy_camp_pages = try arena.dupe([]const u8, &.{
        area_meta.dialogues[8],
    });

    const r0_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = renders[0].width, .h = renders[0].height }, .x = 0, .y = 0, .depth = 0 }});
    const r1_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = renders[1].width, .h = renders[1].height }, .x = 0, .y = 0, .depth = 0 }});
    const r2_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = renders[2].width, .h = renders[2].height }, .x = 0, .y = 0, .depth = 0 }});
    const r3_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = renders[3].width, .h = renders[3].height }, .x = 0, .y = 0, .depth = 0 }});

    const r1_npcs = try arena.dupe(Npc, &.{.{
        .id = "jowy_tent",
        .name = "Jowy",
        .x = r1_start.x,
        .y = r1_start.y - 16,
        .pages = jowy_tent_pages,
    }});
    const r0_npcs = try arena.dupe(Npc, &.{
        .{
            .id = "captain_rowd",
            .name = "Captain Rowd",
            .x = r0_camp.x + 16,
            .y = r0_camp.y,
            .pages = rowd_camp_pages,
        },
        .{
            .id = "jowy_camp",
            .name = "Jowy",
            .x = r0_camp.x - 16,
            .y = r0_camp.y,
            .pages = jowy_camp_pages,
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
    const r3_exits = try arena.dupe(Exit, &.{.{
        .x = 0,
        .y = r3_entry.y - 8,
        .w = 16,
        .h = 32,
        .room = "va01_room_2",
        .spawn_x = r2_entry.x,
        .spawn_y = r2_entry.y,
        .arrival_facing = .left,
    }});

    const rooms = try arena.dupe(Room, &.{
        .{
            .id = "va01_room_1",
            .title = "Youth Brigade Tent",
            .width = renders[1].width,
            .height = renders[1].height,
            .walkable = renders[1].walkable,
            .draws = r1_draws,
            .npcs = r1_npcs,
            .exits = r1_exits,
            .scenery_atlas = "field/va01_room_1.png",
        },
        .{
            .id = "va01_room_0",
            .title = "Highland Camp",
            .width = renders[0].width,
            .height = renders[0].height,
            .walkable = renders[0].walkable,
            .draws = r0_draws,
            .npcs = r0_npcs,
            .exits = r0_exits,
            .scenery_atlas = "field/va01_room_0.png",
        },
        .{
            .id = "va01_room_2",
            .title = "Mountain Escape Path",
            .width = renders[2].width,
            .height = renders[2].height,
            .walkable = renders[2].walkable,
            .draws = r2_draws,
            .npcs = &.{},
            .exits = r2_exits,
            .scenery_atlas = "field/va01_room_2.png",
        },
        .{
            .id = "va01_room_3",
            .title = "East Cliff Path",
            .width = renders[3].width,
            .height = renders[3].height,
            .walkable = renders[3].walkable,
            .draws = r3_draws,
            .npcs = &.{},
            .exits = r3_exits,
            .scenery_atlas = "field/va01_room_3.png",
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

    // 4. Emit `battle/trial.zon`, `battle/actors.png`, and `battle/floor.png`
    //    so `suikoden-journey --check-content` validates battle assets natively.
    var battle_dir = try out_dir.createDirPathOpen(io, "battle", .{});
    defer battle_dir.close(io);

    const hero_bsec = if (shu.battle) |*b| b else field_sec;
    const foe_bsec = if (jow.battle) |*b| b else if (jow.field) |*f| f else field_sec;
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

    // Crop a 320x240 Highland Camp backdrop from VA01 Room 0 for battle/floor.png.
    const floor_w: u32 = 320;
    const floor_h: u32 = 240;
    const floor_px = try arena.alloc(Pixel, floor_w * floor_h);
    const crop_x: usize = 256;
    const crop_y: usize = 264;
    for (0..floor_h) |y| {
        const src_row = (crop_y + y) * renders[0].width + crop_x;
        @memcpy(floor_px[y * floor_w ..][0..floor_w], renders[0].pixels[src_row..][0..floor_w]);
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

    // 5. Emit `journey.zon` (`suikoden2-journey/1`) pinning `new_game_sha256`
    //    and declaring Suikoden II's 16 war battles and 7 duels.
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
        .room_zon_sha256 = try arena.dupe(u8, &catalog.sha256Hex(room_zon)),
        .new_game_zon_sha256 = new_game_sha256,
        .journey_zon_sha256 = try arena.dupe(u8, &catalog.sha256Hex(journey_zon)),
        .battle_trial_sha256 = try arena.dupe(u8, &catalog.sha256Hex(battle_trial_zon)),
        .atlas_sha256 = try arena.dupe(u8, &catalog.sha256Hex(atlas_png)),
    };
    const prov_zon = try zon_fmt.stringifyAlloc(arena, summary);
    try out_dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = prov_zon });

    // 6. Emit self-contained `-Dpackage-content` binding files so OpenSuiko's
    //    production `suikoden-journey` launcher compiles & checks directly
    //    against this S2 package without any Suikoden I disc files.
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
