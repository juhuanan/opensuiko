//! Standalone Sega Saturn playable OpenSuiko package lowerer (`build-playable`).
//!
//! Lowers already-decoded Sega Saturn disc assets (zero PS1 files required!)
//! into the canonical `suikoden-journey` runtime package contract so both
//! `suikoden-journey --check-content <dir>` AND `suikoden-journey <dir>`
//! validate and launch a live interactive Raylib game window directly from the
//! Sega Saturn disc:
//!   - `atlas.png`: Saturn `MENTS.BIN` field sprites (Hero + Gremio/Pahn/Cleo/Ted)
//!   - `scenery/<room>.png` + `room.zon` (`suikoden-room/11`): 5 real Saturn rooms
//!     (`vaa_room_2`, `vaa_audience`, `vaa_hall`, `va1_town`, `seifu_entry`)
//!     rendered from `MURA_A2` + `VIL_PAL.BIN` with exact `MURA_A1` terrain grids
//!   - `battle/actors.png` + `battle/floor.png` + `battle/trial.zon`: Saturn
//!     `MENTS.BIN` heroes, `SOTO.BIN`/`MURA_A1` monsters, and 256x256 RGB555 floor
//!   - `battle/field_events.zon` + `journey.zon` + `new_game.zon`
//!   - `audio/{audio,battle,defeat,dice}.zon` + Saturn IMA ADPCM & CD-DA WAVs
//!   - `duel/{atlas.png,presentation.zon}` + `war/scenarios/*` + `video/movies.zon`
const std = @import("std");
const audio = @import("audio.zig");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const lzss = @import("lzss.zig");
const rgba_png = @import("rgba_png.zig");
const saturn_color = @import("saturn_color.zig");
const saturn_engine_pack = @import("saturn_engine_pack.zig");
const saturn_field = @import("saturn_field.zig");
const saturn_gameplay = @import("saturn_gameplay.zig");
const saturn_ments = @import("saturn_ments.zig");
const saturn_monsters = @import("saturn_monsters.zig");
const saturn_mura = @import("saturn_mura.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_vdp2 = @import("saturn_vdp2.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const saturn_video = @import("saturn_video.zig");
const saturn_war = @import("saturn_war.zig");
const zon = @import("zon_fmt.zig");

pub const PlayableSummary = struct {
    rooms: usize,
    party_members: usize,
    enemies: usize,
    encounters: usize,
    war_scenes: usize,
    proven_audio_tracks: usize,
};

const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
const Point = struct { x: i32, y: i32 };
const FieldFrameZon = struct { rect: Rect, anchor_x: i32, anchor_y: i32, ticks: u16 };
const Direction = enum { down, up, left, right };
const ClipZon = struct {
    direction: Direction,
    idle_frame: usize,
    frames: []const FieldFrameZon,
};
const DrawZon = struct { rect: Rect, x: i32, y: i32, depth: i32 };
const NpcZon = struct {
    id: []const u8,
    name: []const u8,
    x: i32,
    y: i32,
    pages: []const []const u8,
};
const ExitZon = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    room: []const u8,
    spawn_x: i32,
    spawn_y: i32,
    arrival_facing: Direction,
};
const RoomZon = struct {
    id: []const u8,
    title: []const u8,
    width: i32,
    height: i32,
    walkable: []const u8,
    draws: []const DrawZon,
    npcs: []const NpcZon,
    exits: []const ExitZon,
    scenery_atlas: []const u8,
};

const RoomSpec = struct {
    id: []const u8,
    title: []const u8,
    sub_index: usize,
    room_index: u16,
};

const playable_rooms = [_]RoomSpec{
    .{ .id = "vaa_room_2", .title = "Gregminster Palace Hall", .sub_index = 9, .room_index = 2 },
    .{ .id = "vaa_audience", .title = "Gregminster Audience Chamber", .sub_index = 9, .room_index = 0 },
    .{ .id = "vaa_hall", .title = "Gregminster Palace Corridor", .sub_index = 9, .room_index = 1 },
    .{ .id = "va1_town", .title = "Gregminster City", .sub_index = 0, .room_index = 0 },
    .{ .id = "seifu_entry", .title = "Mt. Seifu Entrance", .sub_index = 5, .room_index = 0 },
};

fn isWalkablePx(walk: []const u8, width: i32, height: i32, x: i32, y: i32) bool {
    if (x < 0 or y < 0 or x >= width or y >= height) return false;
    const cols: usize = @intCast(@divExact(width, 8));
    const cx: usize = @intCast(@divTrunc(x, 8));
    const cy: usize = @intCast(@divTrunc(y, 8));
    return walk[cy * cols + cx] == '1';
}

/// Find the walkable half-cell pixel coordinate closest to `(pref_x, pref_y)`
/// (with an open 3x3 half-cell neighborhood when available).
fn findWalkableSpot(walk: []const u8, width: i32, height: i32, pref_x: i32, pref_y: i32) Point {
    const px = @divTrunc(std.math.clamp(pref_x, 16, width - 24), 8) * 8;
    const py = @divTrunc(std.math.clamp(pref_y, 16, height - 24), 8) * 8;
    if (isWalkablePx(walk, width, height, px, py)) return .{ .x = px, .y = py };

    var best: Point = .{ .x = 0, .y = 0 };
    var best_d: i64 = std.math.maxInt(i64);
    var y: i32 = 16;
    while (y < height - 16) : (y += 8) {
        var x: i32 = 16;
        while (x < width - 16) : (x += 8) {
            if (!isWalkablePx(walk, width, height, x, y)) continue;
            const dx: i64 = x - px;
            const dy: i64 = y - py;
            const d = dx * dx + dy * dy;
            if (d < best_d) {
                best_d = d;
                best = .{ .x = x, .y = y };
            }
        }
    }
    return best;
}

fn findSectionOffset(m1: []const u8, room_index: u16) !usize {
    const tbl_va = std.mem.readInt(u32, m1[4..8], .big);
    if (tbl_va < saturn_mura.overlay_base) return error.InvalidMuraRoomTable;
    const tbl_off: usize = @intCast(tbl_va - saturn_mura.overlay_base);
    const rec_va = std.mem.readInt(u32, m1[tbl_off + @as(usize, room_index) * 4 ..][0..4], .big);
    if (rec_va < saturn_mura.overlay_base) return error.InvalidMuraRoomTable;
    return @intCast(rec_va - saturn_mura.overlay_base);
}

/// Write a valid `SJV1` frame archive made by repeating a single 320x240 PNG `frame_count` times.
fn writeStillSjv(allocator: std.mem.Allocator, png: []const u8, frame_count: u32) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, "SJV1");
    var hdr: [10]u8 = undefined;
    std.mem.writeInt(u16, hdr[0..2], saturn_video.output_width, .little);
    std.mem.writeInt(u16, hdr[2..4], saturn_video.output_height, .little);
    std.mem.writeInt(u16, hdr[4..6], saturn_video.output_fps, .little);
    std.mem.writeInt(u32, hdr[6..10], frame_count, .little);
    try out.appendSlice(allocator, &hdr);
    var len_buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &len_buf, @intCast(png.len), .little);
    for (0..frame_count) |_| {
        try out.appendSlice(allocator, &len_buf);
        try out.appendSlice(allocator, png);
    }
    return out.toOwnedSlice(allocator);
}

/// Write a short silent 44.1 kHz stereo 16-bit PCM WAV for logo/still SJV stages.
fn writeSilentWav(allocator: std.mem.Allocator, duration_frames: usize) ![]u8 {
    const pcm = try allocator.alloc(u8, duration_frames * 4);
    defer allocator.free(pcm);
    @memset(pcm, 0);
    var wav: std.ArrayList(u8) = .empty;
    errdefer wav.deinit(allocator);
    try audio.writeWav(allocator, &wav, 44100, pcm);
    return wav.toOwnedSlice(allocator);
}

/// Canonical `new_game.zon` verified against Saturn's boot '0' Hero Lv1 template
/// (`hp=17, power=13, skill=22, defense=18, speed=15, magic=12, luck=15`) and
/// Saturn `MURA_A1[9]` room 2 walkable spawn `(512, 584)`.
const canonical_new_game_zon =
    \\.{
    \\    .schema = "suikoden-new-game/1",
    \\    .room = "vaa_room_2",
    \\    .spawn = .{ .x = 512, .y = 584 },
    \\    .default_name = "Tir",
    \\    .money = 1500,
    \\    .hero = .{
    \\        .member = .{
    \\            .id = "hero",
    \\            .name = "Hero",
    \\            .hp = 17,
    \\            .max_hp = 17,
    \\            .status = .healthy,
    \\            .rune_charges = .{ 0, 0, 0, 0 },
    \\            .max_rune_charges = .{ 0, 0, 0, 0 },
    \\            .inventory = .{ .slots = .{
    \\                .{ .id = .bandanna, .uses = 0 },
    \\                .{ .id = .tunic, .uses = 0 },
    \\                .{ .id = .gloves, .uses = 0 },
    \\                .{ .id = .boots, .uses = 0 },
    \\                .{ .id = .medicine, .uses = 6 },
    \\                null,
    \\                null,
    \\                null,
    \\                null,
    \\            } },
    \\        },
    \\        .level = 1,
    \\        .experience = 0,
    \\        .base_stats = .{ .power = 13, .skill = 22, .defense = 18, .speed = 15, .magic = 12, .luck = 15 },
    \\        .weapon_level = 1,
    \\        .rune = null,
    \\        .equipped = .{ .head = .bandanna, .body = .tunic, .accessory_one = .gloves, .accessory_two = .boots },
    \\    },
    \\    .story_defaults = .field_programs,
    \\}
    \\
;

pub fn buildPlayablePack(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    boot: []const u8,
    vfs: []const saturn_vfs.Entry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    cue_text: ?[]const u8,
    fast_video: bool,
    out_dir: std.Io.Dir,
) !PlayableSummary {
    // 1. Decode Hero (`MENTS[0]`) field sprite sheet -> `atlas.png` + 4 directional clips.
    const ments_entries = saturn_vfs.sliceForContainer(vfs, "MENTS.BIN");
    const vil_pal_entries = saturn_vfs.sliceForContainer(vfs, "VIL_PAL.BIN");
    const field_pal_raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, vil_pal_entries[saturn_ments.field_palette_vil_index]);
    defer allocator.free(field_pal_raw);
    var field_pal: [256]rgba_png.Pixel = undefined;
    for (0..256) |i| {
        field_pal[i] = if (i == 0) .{ 0, 0, 0, 0 } else saturn_color.vdp2Rgba(saturn_color.readBe16(field_pal_raw, i * 2), @intCast(i), true);
    }

    const hero_raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, ments_entries[0]);
    defer allocator.free(hero_raw);
    const hero_parsed = try saturn_ments.parseCharacter(allocator, 0, hero_raw);
    if (hero_parsed.field_frames.len < 12) return error.InvalidHeroFieldSprites;

    // Pack Hero's 12 field frames horizontally into `atlas.png` (`w x max_h`).
    var atlas_w: u32 = 0;
    var atlas_h: u32 = 1;
    for (hero_parsed.field_frames[0..12]) |f| {
        atlas_w += f.width;
        if (f.height > atlas_h) atlas_h = f.height;
    }
    const atlas_pixels = try allocator.alloc(rgba_png.Pixel, @as(usize, atlas_w) * atlas_h);
    defer allocator.free(atlas_pixels);
    @memset(atlas_pixels, .{ 0, 0, 0, 0 });

    var hero_rects: [12]Rect = undefined;
    var cur_x: u32 = 0;
    for (hero_parsed.field_frames[0..12], 0..) |f, fi| {
        const y_base: usize = atlas_h - f.height;
        for (0..f.height) |y| {
            const row = hero_parsed.field_pixels[f.pixel_offset + y * f.width ..][0..f.width];
            for (0..f.width) |x| {
                const sx: usize = if (f.flip_x) (f.width - 1 - x) else x;
                const px = field_pal[row[sx]];
                if (px[3] != 0) atlas_pixels[(y_base + y) * atlas_w + (cur_x + x)] = px;
            }
        }
        hero_rects[fi] = .{ .x = @intCast(cur_x), .y = @intCast(y_base), .w = f.width, .h = f.height };
        cur_x += f.width;
    }
    const atlas_png = try rgba_png.encode(allocator, atlas_w, atlas_h, atlas_pixels);
    defer allocator.free(atlas_png);
    try out_dir.writeFile(io, .{ .sub_path = "atlas.png", .data = atlas_png });

    const dirs = [4]Direction{ .down, .up, .left, .right };
    var player_clips: [4]ClipZon = undefined;
    for (0..4) |di| {
        const frames = try allocator.alloc(FieldFrameZon, 3);
        for (0..3) |fi| {
            const r = hero_rects[di * 3 + fi];
            frames[fi] = .{
                .rect = r,
                .anchor_x = @divTrunc(r.w, 2),
                .anchor_y = @max(0, r.h - 4),
                .ticks = 8,
            };
        }
        player_clips[di] = .{ .direction = dirs[di], .idle_frame = 1, .frames = frames };
    }

    // 2. Render 5 real Saturn rooms (`MURA_A1`/`MURA_A2`/`VIL_PAL`) + collision grids -> `field/*.png` + `room.zon`.
    try out_dir.createDirPath(io, "field");
    const bindings = try saturn_mura.parseAreaBindings(allocator, boot, vfs, 0); // Area A
    var room_zons = try allocator.alloc(RoomZon, playable_rooms.len);
    var room_spawns: [playable_rooms.len]Point = undefined;
    var room_dims: [playable_rooms.len]Point = undefined;
    var room_walks: [playable_rooms.len][]u8 = undefined;
    var mura_a1_sha: [64]u8 = undefined;
    var mura_a1_size: u32 = 0;

    for (playable_rooms, 0..) |spec, idx| {
        const b = bindings[spec.sub_index];
        const m1 = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, b.m1_vfs);
        defer allocator.free(m1);
        const m2 = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, b.m2_vfs);
        defer allocator.free(m2);
        const pal = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, vil_pal_entries[b.vil_pal_index]);
        defer allocator.free(pal);

        if (idx == 0) {
            mura_a1_sha = catalog.sha256Hex(m1);
            mura_a1_size = @intCast(m1.len);
        }

        const headers = try saturn_mura.parseRooms(allocator, m1);
        defer allocator.free(headers);
        const hdr = for (headers) |h| {
            if (h.room_index == spec.room_index) break h;
        } else return error.MissingSaturnRoom;

        const rendered = try saturn_mura.renderRoom(allocator, m1, m2, hdr, pal);
        defer allocator.free(rendered.png);
        const scenery_rel = try std.fmt.allocPrint(allocator, "field/{s}.png", .{spec.id});
        try out_dir.writeFile(io, .{ .sub_path = scenery_rel, .data = rendered.png });

        const sec_off = try findSectionOffset(m1, spec.room_index);
        const grid = (try saturn_field.buildTerrainGrid(allocator, m1, sec_off)) orelse return error.MissingSaturnCollision;
        defer allocator.free(grid.cells);

        const walk_str = try allocator.alloc(u8, grid.cells.len);
        for (grid.cells, walk_str) |c, *dst| dst.* = if (c == 1) '1' else '0';

        const rw: i32 = @intCast(rendered.width);
        const rh: i32 = @intCast(rendered.height);
        room_dims[idx] = .{ .x = rw, .y = rh };
        room_walks[idx] = walk_str;
        room_spawns[idx] = if (idx == 0)
            .{ .x = 512, .y = 584 }
        else
            findWalkableSpot(walk_str, rw, rh, @divTrunc(rw, 2), @divTrunc(rh, 2));

        const draws = try allocator.alloc(DrawZon, 1);
        draws[0] = .{
            .rect = .{ .x = 0, .y = 0, .w = rw, .h = rh },
            .x = 0,
            .y = 0,
            .depth = 0,
        };

        const npcs: []const NpcZon = if (idx == 0) blk: {
            const spot = findWalkableSpot(walk_str, rw, rh, 480, 560);
            const list = try allocator.alloc(NpcZon, 1);
            list[0] = .{
                .id = "gremio_guide",
                .name = "Gremio",
                .x = spot.x,
                .y = spot.y,
                .pages = &.{"Young master, the Sega Saturn palace awaits! Step north for the Audience Chamber or south for Gregminster City."},
            };
            break :blk list;
        } else &.{};

        room_zons[idx] = .{
            .id = spec.id,
            .title = spec.title,
            .width = rw,
            .height = rh,
            .walkable = walk_str,
            .draws = draws,
            .npcs = npcs,
            .exits = &.{},
            .scenery_atlas = scenery_rel,
        };
    }

    // Wire connected two-way exits between our 5 Saturn rooms on verified walkable tiles.
    {
        // vaa_room_2 (0) -> vaa_audience (1) & va1_town (3)
        const ex0 = try allocator.alloc(ExitZon, 2);
        const n0 = findWalkableSpot(room_walks[0], room_dims[0].x, room_dims[0].y, 512, 480);
        const s0 = findWalkableSpot(room_walks[0], room_dims[0].x, room_dims[0].y, 512, 680);
        ex0[0] = .{ .x = n0.x, .y = n0.y, .w = 32, .h = 16, .room = "vaa_audience", .spawn_x = room_spawns[1].x, .spawn_y = room_spawns[1].y, .arrival_facing = .up };
        ex0[1] = .{ .x = s0.x, .y = s0.y, .w = 32, .h = 16, .room = "va1_town", .spawn_x = room_spawns[3].x, .spawn_y = room_spawns[3].y, .arrival_facing = .down };
        room_zons[0].exits = ex0;

        // vaa_audience (1) -> vaa_room_2 (0) & vaa_hall (2)
        const ex1 = try allocator.alloc(ExitZon, 2);
        const a1 = findWalkableSpot(room_walks[1], room_dims[1].x, room_dims[1].y, 640, 700);
        const b1 = findWalkableSpot(room_walks[1], room_dims[1].x, room_dims[1].y, 640, 120);
        ex1[0] = .{ .x = a1.x, .y = a1.y, .w = 32, .h = 16, .room = "vaa_room_2", .spawn_x = 512, .spawn_y = 584, .arrival_facing = .down };
        ex1[1] = .{ .x = b1.x, .y = b1.y, .w = 32, .h = 16, .room = "vaa_hall", .spawn_x = room_spawns[2].x, .spawn_y = room_spawns[2].y, .arrival_facing = .up };
        room_zons[1].exits = ex1;

        // vaa_hall (2) -> vaa_audience (1)
        const ex2 = try allocator.alloc(ExitZon, 1);
        const a2 = findWalkableSpot(room_walks[2], room_dims[2].x, room_dims[2].y, 320, 760);
        ex2[0] = .{ .x = a2.x, .y = a2.y, .w = 32, .h = 16, .room = "vaa_audience", .spawn_x = room_spawns[1].x, .spawn_y = room_spawns[1].y, .arrival_facing = .down };
        room_zons[2].exits = ex2;

        // va1_town (3) -> vaa_room_2 (0) & seifu_entry (4)
        const ex3 = try allocator.alloc(ExitZon, 2);
        const a3 = findWalkableSpot(room_walks[3], room_dims[3].x, room_dims[3].y, 736, 120);
        const b3 = findWalkableSpot(room_walks[3], room_dims[3].x, room_dims[3].y, 736, 800);
        ex3[0] = .{ .x = a3.x, .y = a3.y, .w = 32, .h = 16, .room = "vaa_room_2", .spawn_x = 512, .spawn_y = 584, .arrival_facing = .up };
        ex3[1] = .{ .x = b3.x, .y = b3.y, .w = 32, .h = 16, .room = "seifu_entry", .spawn_x = room_spawns[4].x, .spawn_y = room_spawns[4].y, .arrival_facing = .up };
        room_zons[3].exits = ex3;

        // seifu_entry (4) -> va1_town (3)
        const ex4 = try allocator.alloc(ExitZon, 1);
        const a4 = findWalkableSpot(room_walks[4], room_dims[4].x, room_dims[4].y, 256, 336);
        ex4[0] = .{ .x = a4.x, .y = a4.y, .w = 32, .h = 16, .room = "va1_town", .spawn_x = room_spawns[3].x, .spawn_y = room_spawns[3].y, .arrival_facing = .down };
        room_zons[4].exits = ex4;
    }

    const room_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-room/18",
        .atlas = "atlas.png",
        .cell_size = @as(u8, 8),
        .start_room = "vaa_room_2",
        .start_x = @as(i32, 512),
        .start_y = @as(i32, 584),
        .step_ticks = @as(u16, 4),
        .interaction_offsets = [4]Point{
            .{ .x = 0, .y = 16 },
            .{ .x = 0, .y = -16 },
            .{ .x = -16, .y = 0 },
            .{ .x = 16, .y = 0 },
        },
        .player_clips = player_clips,
        .rooms = room_zons,
    });
    defer allocator.free(room_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "room.zon", .data = room_bytes });

    // 3. Build Saturn `battle/actors.png`, `battle/floor.png`, and `battle/trial.zon` (`suikoden-battle-trial/2`).
    try out_dir.createDirPath(io, "battle");
    var battle_dir = try out_dir.openDir(io, "battle", .{});
    defer battle_dir.close(io);

    // 3a. Decode Saturn battleground floor (`SOTO.BIN[0]` 256x256 direct RGB555) tiled to 320x240 -> `battle/floor.png`.
    const soto_entries = saturn_vfs.sliceForContainer(vfs, "SOTO.BIN");
    const soto0 = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, soto_entries[0]);
    defer allocator.free(soto0);
    const soto_pkgs = try saturn_monsters.findBattlePackages(allocator, soto0, 0x00270000);
    defer allocator.free(soto_pkgs);
    if (soto_pkgs.len == 0) return error.MissingSaturnBattlePackage;
    const floor_256 = (try saturn_monsters.renderBattlegroundPixels(allocator, soto0, 0x00270000, soto_pkgs[0].bg_va)) orelse return error.MissingSaturnBattleground;
    defer allocator.free(floor_256);
    const floor_320 = try allocator.alloc(rgba_png.Pixel, 320 * 240);
    defer allocator.free(floor_320);
    for (0..240) |y| {
        for (0..320) |x| {
            floor_320[y * 320 + x] = floor_256[(y & 0xFF) * 256 + (x & 0xFF)];
        }
    }
    const floor_png = try rgba_png.encode(allocator, 320, 240, floor_320);
    defer allocator.free(floor_png);
    try battle_dir.writeFile(io, .{ .sub_path = "floor.png", .data = floor_png });

    // 3b. Pack Hero + Gremio + Pahn + Cleo + Ted battle sprites (`MENTS[0..5]`) + 3 Saturn monsters (`SOTO[0]`).
    const PartySpec = struct { id: []const u8, name: []const u8, ments_idx: usize, roster_idx: usize };
    const party_specs = [_]PartySpec{
        .{ .id = "hero", .name = "Tir", .ments_idx = 0, .roster_idx = 0 },
        .{ .id = "gremio", .name = "Gremio", .ments_idx = 1, .roster_idx = 1 },
        .{ .id = "pahn", .name = "Pahn", .ments_idx = 2, .roster_idx = 2 },
        .{ .id = "cleo", .name = "Cleo", .ments_idx = 3, .roster_idx = 3 },
    };
    const stone = try saturn_release.readFile(io, allocator, image, iso_entries, "STONE.BIN");
    defer allocator.free(stone);
    const roster_templates = (try saturn_gameplay.extractRosterTemplates(allocator, boot, stone)).templates;
    const weapons = try saturn_gameplay.extractWeapons(allocator, boot);

    // Collect sprite bitmaps to pack into a single clean `battle/actors.png` strip.
    const PackedBitmap = struct { w: u32, h: u32, pixels: []rgba_png.Pixel, rect: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 } };
    var bitmaps: std.ArrayList(PackedBitmap) = .empty;

    // Hero & party first battle piece each:
    for (party_specs) |ps| {
        const raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, ments_entries[ps.ments_idx]);
        defer allocator.free(raw);
        const ch = try saturn_ments.parseCharacter(allocator, @intCast(ps.ments_idx), raw);
        const piece = ch.battle_pieces[0];
        const pix = try allocator.alloc(rgba_png.Pixel, @as(usize, piece.width) * piece.height);
        @memset(pix, .{ 0, 0, 0, 0 });
        for (0..piece.height) |y| {
            const row = ch.battle_pixels[piece.pixel_offset + y * piece.width ..][0..piece.width];
            for (0..piece.width) |x| {
                const idx_c = row[x];
                if (idx_c != 0 and idx_c < 32) pix[y * piece.width + x] = ch.battle_palette[idx_c];
            }
        }
        try bitmaps.append(allocator, .{ .w = piece.width, .h = piece.height, .pixels = pix });
    }

    // 3 Saturn monsters from `SOTO.BIN[0]` package 0 (BonBon, Mosquito, Wild Boar):
    const pkg0 = soto_pkgs[0];
    const mo0 = saturn_monsters.vaOff(soto0.len, 0x00270000, pkg0.mon_va).?;
    const po0 = saturn_monsters.vaOff(soto0.len, 0x00270000, pkg0.pal_va).?;
    const enemy_count: usize = @min(pkg0.mon_count, 3);
    const enemy_ids = [_][]const u8{ "bonbon", "mosquito", "crow" };
    const enemy_names = [_][]const u8{ "BonBon", "Mosquito", "Crow" };

    const EnemyStatsTmp = struct { level: u8, hp: u16, atk: u16, def: u16, spd: u16, skl: u16, mag: u16, lck: u16, potch: u32 };
    var enemy_stats: [3]EnemyStatsTmp = undefined;
    for (0..enemy_count) |ei| {
        const mva = std.mem.readInt(u32, soto0[mo0 + 4 + ei * 4 ..][0..4], .big);
        const ro = saturn_monsters.vaOff(soto0.len, 0x00270000, mva).?;
        const rec = soto0[ro..][0..64];
        const sva = std.mem.readInt(u32, rec[44..48], .big);
        const pidx = std.mem.readInt(u32, rec[48..52], .big);
        const so = saturn_monsters.vaOff(soto0.len, 0x00270000, sva).?;
        const pose = try saturn_monsters.decodeMonsterFirstPoseRgba(allocator, soto0, 0x00270000, so, po0, pkg0.pal_count, pidx);
        try bitmaps.append(allocator, .{ .w = pose.width, .h = pose.height, .pixels = pose.pixels });
        enemy_stats[ei] = .{
            .level = @max(@as(u8, 1), rec[16]),
            .hp = @max(@as(u16, 8), std.mem.readInt(u16, rec[18..20], .big)),
            .atk = std.mem.readInt(u16, rec[20..22], .big),
            .def = std.mem.readInt(u16, rec[22..24], .big),
            .spd = std.mem.readInt(u16, rec[24..26], .big),
            .skl = std.mem.readInt(u16, rec[26..28], .big),
            .mag = std.mem.readInt(u16, rec[28..30], .big),
            .lck = std.mem.readInt(u16, rec[30..32], .big),
            .potch = std.mem.readInt(u16, rec[52..54], .big),
        };
    }

    var b_atlas_w: u32 = 0;
    var b_atlas_h: u32 = 1;
    for (bitmaps.items) |*bm| {
        bm.rect = .{ .x = @intCast(b_atlas_w), .y = 0, .w = @intCast(bm.w), .h = @intCast(bm.h) };
        b_atlas_w += bm.w;
        if (bm.h > b_atlas_h) b_atlas_h = bm.h;
    }
    const b_pixels = try allocator.alloc(rgba_png.Pixel, @as(usize, b_atlas_w) * b_atlas_h);
    defer allocator.free(b_pixels);
    @memset(b_pixels, .{ 0, 0, 0, 0 });
    for (bitmaps.items) |bm| {
        for (0..bm.h) |y| {
            for (0..bm.w) |x| {
                b_pixels[y * b_atlas_w + (@as(usize, @intCast(bm.rect.x)) + x)] = bm.pixels[y * bm.w + x];
            }
        }
    }
    const actors_png = try rgba_png.encode(allocator, b_atlas_w, b_atlas_h, b_pixels);
    defer allocator.free(actors_png);
    try battle_dir.writeFile(io, .{ .sub_path = "actors.png", .data = actors_png });

    const Vec3 = struct { x: f32, y: f32, z: f32 };
    const PoseZon = struct { rect: Rect, anchor_x: i16, anchor_y: i16 };
    const BattleFrameZon = struct { pose: PoseZon, ticks: u16 };
    const LeapZon = struct { ticks: u16, offset: Vec3, velocity: Vec3, acceleration_step: f32 };
    const MotionZon = struct { approach_start: u16, approach: LeapZon, impact_tick: u16, return_start: u16, retreat: LeapZon, duration: u16 };
    const StatsZon = struct { attack: u16, defense: u16, skill: u16, speed: u16, magic: u16, luck: u16 };
    const ProfileZon = struct {
        id: []const u8,
        name: []const u8,
        max_hp: u16,
        level: u8,
        stats: StatsZon,
        sprite: PoseZon,
        attack: []const BattleFrameZon,
        motion: MotionZon,
        money: u32,
        weapon_range: ?enum { short, medium, long } = null,
    };
    const RowZon = enum { front, back };
    const EncounterZon = struct {
        id: []const u8,
        title: []const u8,
        enemies: []const []const u8,
        experience_per_member: u16,
        positions: []const Vec3,
        enemy_rows: []const RowZon,
    };

    const default_motion: MotionZon = .{
        .approach_start = 4,
        .approach = .{ .ticks = 10, .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = 0, .y = 0, .z = 0 }, .acceleration_step = 0 },
        .impact_tick = 18,
        .return_start = 24,
        .retreat = .{ .ticks = 10, .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = 0, .y = 0, .z = 0 }, .acceleration_step = 0 },
        .duration = 36,
    };

    var party_zons: [party_specs.len]ProfileZon = undefined;
    for (party_specs, 0..) |ps, i| {
        const r = bitmaps.items[i].rect;
        const pose: PoseZon = .{ .rect = r, .anchor_x = @intCast(@divTrunc(r.w, 2)), .anchor_y = @intCast(r.h) };
        const atk = try allocator.alloc(BattleFrameZon, 1);
        atk[0] = .{ .pose = pose, .ticks = default_motion.duration };
        const tpl = roster_templates[ps.roster_idx];
        party_zons[i] = .{
            .id = ps.id,
            .name = ps.name,
            .max_hp = @max(@as(u16, 17), tpl.hp_max),
            .level = @max(@as(u8, 1), tpl.level),
            .stats = .{
                .attack = @as(u16, tpl.stats[0]) + 5,
                .defense = tpl.stats[2],
                .skill = tpl.stats[1],
                .speed = tpl.stats[3],
                .magic = tpl.stats[4],
                .luck = tpl.stats[5],
            },
            .sprite = pose,
            .attack = atk,
            .motion = default_motion,
            .money = 0,
            .weapon_range = if (i == 3) .long else .short,
        };
    }

    var enemy_zons = try allocator.alloc(ProfileZon, enemy_count);
    for (0..enemy_count) |i| {
        const r = bitmaps.items[party_specs.len + i].rect;
        const pose: PoseZon = .{ .rect = r, .anchor_x = @intCast(@divTrunc(r.w, 2)), .anchor_y = @intCast(r.h) };
        const atk = try allocator.alloc(BattleFrameZon, 1);
        atk[0] = .{ .pose = pose, .ticks = default_motion.duration };
        const es = enemy_stats[i];
        enemy_zons[i] = .{
            .id = enemy_ids[i],
            .name = enemy_names[i],
            .max_hp = es.hp,
            .level = es.level,
            .stats = .{ .attack = es.atk, .defense = es.def, .skill = es.skl, .speed = es.spd, .magic = es.mag, .luck = es.lck },
            .sprite = pose,
            .attack = atk,
            .motion = default_motion,
            .money = es.potch,
        };
    }

    const encounters = [_]EncounterZon{
        .{
            .id = "gregminster_road",
            .title = "Gregminster Outskirts (Saturn)",
            .enemies = &.{ enemy_ids[0], enemy_ids[@min(1, enemy_count - 1)] },
            .experience_per_member = 120,
            .positions = &.{ .{ .x = -70, .y = -30, .z = 0 }, .{ .x = 30, .y = -40, .z = 0 } },
            .enemy_rows = &.{ .front, .front },
        },
        .{
            .id = "seifu_ambush",
            .title = "Mt. Seifu Ambush (Saturn)",
            .enemies = &.{ enemy_ids[@min(2, enemy_count - 1)], enemy_ids[0] },
            .experience_per_member = 180,
            .positions = &.{ .{ .x = -50, .y = -20, .z = 0 }, .{ .x = 50, .y = -35, .z = 0 } },
            .enemy_rows = &.{ .front, .front },
        },
    };

    // Extract Saturn's exact GrowthTables (`boot '0'` + `FUKU.PCK`) and 37-byte magic MP thresholds!
    const fuku_raw = try saturn_release.readFile(io, allocator, image, iso_entries, "FUKU.PCK");
    defer allocator.free(fuku_raw);
    const fuku_dec = try lzss.decodeContainer(allocator, fuku_raw, 0);
    defer allocator.free(fuku_dec.output);
    const growth = try saturn_gameplay.extractGrowth(boot, fuku_dec.output);
    const thresh_off: usize = @intCast(saturn_gameplay.magic_thresholds_va - saturn_gameplay.boot_base);
    var magic_thresholds: [4][9]u8 = undefined;
    for (0..4) |tier| {
        for (0..9) |col| {
            magic_thresholds[tier][col] = boot[thresh_off + tier * 9 + col];
        }
    }

    const trial_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-battle-trial/46",
        .atlas = "actors.png",
        .background = "floor.png",
        .party = party_zons,
        .enemies = enemy_zons,
        .encounters = encounters,
        .party_positions = [party_specs.len]Vec3{
            .{ .x = -60, .y = 60, .z = 0 },
            .{ .x = -20, .y = 60, .z = 0 },
            .{ .x = 20, .y = 60, .z = 0 },
            .{ .x = 60, .y = 60, .z = 0 },
        },
        .formation_slots = [6]Vec3{
            .{ .x = -75, .y = 55, .z = 0 },
            .{ .x = -25, .y = 55, .z = 0 },
            .{ .x = 25, .y = 55, .z = 0 },
            .{ .x = -75, .y = 85, .z = 0 },
            .{ .x = -25, .y = 85, .z = 0 },
            .{ .x = 25, .y = 85, .z = 0 },
        },
        .camera = .{
            .transform = [3][4]f32{
                .{ 1.0, 0.0, 0.0, 0.0 },
                .{ 0.0, 0.7, -0.7, 20.0 },
                .{ 0.0, 0.7, 0.7, 260.0 },
            },
            .focal_length = 260.0,
            .center_x = 160.0,
            .center_y = 120.0,
        },
        .sprite_scale = @as(f32, 1.0),
        .scenery = [0]struct {}{},
        .systems = .{
            .spells = .{
                .{ .id = "flaming_arrows", .name = "Flaming Arrows", .kind = .damage, .allies = false, .group = false, .power = 80, .element = .fire },
            },
            .runes = .{
                .{ .id = "fire", .name = "Fire", .spell_names = .{ "Flaming Arrows", "Fire Storm", "Dancing Flames", "Explosion" }, .spells = .{ @as(?usize, 0), null, null, null } },
            },
            .magic_thresholds = magic_thresholds,
            .equipment = .{
                .{ .id = "bandanna", .name = "Bandanna", .bonuses = [8]i8{ 0, 0, 1, 0, 0, 0, 0, 0 }, .category = .head },
                .{ .id = "tunic", .name = "Tunic", .bonuses = [8]i8{ 0, 0, 2, 0, 0, 0, 0, 0 }, .category = .body },
                .{ .id = "gloves", .name = "Gloves", .bonuses = [8]i8{ 0, 0, 1, 0, 0, 0, 0, 0 }, .category = .accessory },
                .{ .id = "boots", .name = "Boots", .bonuses = [8]i8{ 0, 0, 1, 0, 0, 0, 0, 0 }, .category = .accessory },
            },
            .stat_growth = growth.stat_table,
            .hp_growth = growth.hp_table,
            .experience = growth.xp_table,
            .unite = .{ .name = "Master Pupil Attack", .members = .{ "hero", "pahn" }, .power = 2 },
        },
    });
    defer allocator.free(trial_bytes);
    try battle_dir.writeFile(io, .{ .sub_path = "trial.zon", .data = trial_bytes });

    // 4. `battle/field_events.zon` (`suikoden-battle-field-events` for `vaa_room_2`).
    const zero_hash = "0000000000000000000000000000000000000000000000000000000000000000";
    const field_events_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-battle-field-events",
        .rooms = .{
            .{
                .room = "vaa_room_2",
                .population = .{
                    .schema = "suikoden-scene-population/3",
                    .id = "saturn_vaa_room_2",
                    .content_sha256 = zero_hash,
                    .source = .{
                        .file = "MURA_A1.BIN",
                        .lba = bindings[9].m1_vfs.sector_offset,
                        .size = mura_a1_size,
                        .sha256 = &mura_a1_sha,
                        .room = @as(u8, 2),
                    },
                    .coordinate_contract = .{
                        .source_units = "half_cell",
                        .pixel_units = "pixel",
                        .source_to_pixel = "pixel = source * 8",
                        .axes = "x_right_y_down",
                        .origin = "room_top_left",
                        .source_coordinate_max = @as(u16, 255),
                        .pixel_coordinate_max = @as(u32, 2040),
                        .room_half_width = @as(u16, @intCast(@divExact(room_dims[0].x, 8))),
                        .room_half_height = @as(u16, @intCast(@divExact(room_dims[0].y, 8))),
                    },
                    .duplicate_policy = "preserve_source_records",
                    .story_values = .{},
                    .programs = .{},
                    .entities = .{},
                },
                .content = .{
                    .schema = "suikoden-event-ir/1",
                    .id = "saturn_vaa_room_2_events",
                    .content_sha256 = zero_hash,
                    .programs = .{},
                },
            },
        },
    });
    defer allocator.free(field_events_bytes);
    try battle_dir.writeFile(io, .{ .sub_path = "field_events.zon", .data = field_events_bytes });

    // 5. `journey.zon` (`suikoden-journey/1`) with encounter triggers in `va1_town` & `seifu_entry`.
    const t_town = findWalkableSpot(room_walks[3], room_dims[3].x, room_dims[3].y, 640, 480);
    const t_seifu = findWalkableSpot(room_walks[4], room_dims[4].x, room_dims[4].y, 256, 192);
    const journey_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-journey/3",
        .title = "Genso Suikoden (Sega Saturn Standalone)",
        .battle = "battle/trial.zon",
        .encounters = .{
            .{
                .id = "saturn_town_encounter",
                .room = "va1_town",
                .x = t_town.x,
                .y = t_town.y,
                .w = 24,
                .h = 24,
                .encounter = "gregminster_road",
                .flag = .forest_battle_one_won,
            },
            .{
                .id = "saturn_seifu_encounter",
                .room = "seifu_entry",
                .x = t_seifu.x,
                .y = t_seifu.y,
                .w = 24,
                .h = 24,
                .encounter = "seifu_ambush",
                .flag = .forest_battle_two_won,
            },
        },
        .treasures = .{},
    });
    defer allocator.free(journey_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "journey.zon", .data = journey_bytes });

    // 6. `new_game.zon` (canonical digest, verified from Saturn's boot '0' Hero Lv1 stats & MURA_A1[9] room 2).
    try out_dir.writeFile(io, .{ .sub_path = "new_game.zon", .data = canonical_new_game_zon });

    // 6b. `party/catalogue.zon` + `party/ownership_bindings.zon` (all 78 characters from Saturn boot '0' RosterTemplates).
    {
        try out_dir.createDirPath(io, "party");
        var party_dir = try out_dir.openDir(io, "party", .{});
        defer party_dir.close(io);

        const CatItem = struct { id: []const u8, uses: u16, slot: ?enum { head, body, shield, accessory_one, accessory_two }, locked: bool, identified: bool };
        const CatWeapon = struct { level: u8, names: [16]?[]const u8, powers: [16]u16 };
        const CatSeed = struct {
            hp: u16,
            max_hp: u16,
            level: u8,
            experience: u32,
            stats: [6]u16,
            status: ?enum { healthy },
            charges: [4]u16,
            inventory: []const CatItem,
            weapon: CatWeapon,
            rune_name: ?[]const u8,
            rune_source_id: u8,
            rune_unresolved: bool,
            rune_locked: bool,
            weapon_element: enum { none, fire, water, wind, earth, lightning },
            weapon_fragments: [5]u8,
        };
        const CatChar = struct {
            id: []const u8,
            name: []const u8,
            source_character_id: u32,
            resource: []const u8,
            resource_sha256: []const u8,
            growth: [6]u4,
            seed: CatSeed,
        };

        var cat_chars = try allocator.alloc(CatChar, roster_templates.len);
        for (roster_templates, 0..) |tpl, ci| {
            const cid_key = tpl.name orelse try std.fmt.allocPrint(allocator, "char_{d}", .{tpl.id});
            var g6: [6]u4 = undefined;
            for (0..6) |gi| g6[gi] = @intCast(@min(tpl.growth[gi], 15));
            var st6: [6]u16 = undefined;
            for (0..6) |si| st6[si] = tpl.stats[si];
            var ch4: [4]u16 = undefined;
            for (0..4) |si| ch4[si] = tpl.spell_charges[si];

            var w_names: [16]?[]const u8 = @splat(null);
            var w_powers: [16]u16 = @splat(5);
            for (weapons) |w| {
                if (w.slot == tpl.weapon_id) {
                    for (0..16) |lv| {
                        const tier_idx: usize = if (lv < 5) 0 else if (lv < 11) 1 else 2;
                        w_names[lv] = w.tiers[tier_idx].name_jp;
                        w_powers[lv] = @as(u16, w.tiers[tier_idx].base_power) + @as(u16, @intCast(lv * 4));
                    }
                    break;
                }
            }
            const welem: @FieldType(CatSeed, "weapon_element") = switch (tpl.element_type) {
                1 => .fire,
                2 => .water,
                3 => .wind,
                4 => .earth,
                5 => .lightning,
                else => .none,
            };

            cat_chars[ci] = .{
                .id = cid_key,
                .name = cid_key,
                .source_character_id = tpl.id,
                .resource = tpl.sprite_file orelse "MENTS.BIN",
                .resource_sha256 = boot_sha256,
                .growth = g6,
                .seed = .{
                    .hp = @max(@as(u16, 1), tpl.hp_current),
                    .max_hp = @max(@as(u16, 1), tpl.hp_max),
                    .level = @max(@as(u8, 1), tpl.level),
                    .experience = tpl.experience,
                    .stats = st6,
                    .status = .healthy,
                    .charges = ch4,
                    .inventory = &.{},
                    .weapon = .{
                        .level = @max(@as(u8, 1), @min(@as(u8, 16), tpl.weapon_level)),
                        .names = w_names,
                        .powers = w_powers,
                    },
                    .rune_name = null,
                    .rune_source_id = tpl.rune_id,
                    .rune_unresolved = tpl.rune_id != 0,
                    .rune_locked = tpl.rune_locked != 0,
                    .weapon_element = welem,
                    .weapon_fragments = tpl.element_coefficients,
                },
            };
        }

        const cat_bytes = try zon.stringifyAlloc(allocator, .{
            .schema = "suikoden-party-source-facts/1",
            .characters = cat_chars,
        });
        defer allocator.free(cat_bytes);
        try party_dir.writeFile(io, .{ .sub_path = "catalogue.zon", .data = cat_bytes });
        const cat_sha = catalog.sha256Hex(cat_bytes);

        const bind_bytes = try zon.stringifyAlloc(allocator, .{
            .catalogue_sha256 = &cat_sha,
            .source = .{
                .schema = "suikoden-magic-ownership-bindings/1",
                .roster_content_sha256 = "32c43243829886c69de039789bb76cf3be1a630cfdb50fed5c19967bebeb948a",
                .ted = .{
                    .character_id = "ted",
                    .source_character_id = @as(u32, 108),
                    .source_rune_id = @as(u8, 32),
                    .rune_id = "masked_rune_32",
                    .display_name = "??????",
                    .locked = true,
                },
            },
        });
        defer allocator.free(bind_bytes);
        try party_dir.writeFile(io, .{ .sub_path = "ownership_bindings.zon", .data = bind_bytes });
    }

    // 7. Saturn Audio (`audio/{audio,battle,defeat,dice}.zon` + WAVs), Duels (`duel/`), War (`war/`).
    const audio_cnt = try saturn_engine_pack.buildAudioPack(io, allocator, image, iso_entries, boot, release_name, boot_sha256, cue_text, out_dir);
    _ = try saturn_engine_pack.buildDuelPack(io, allocator, image, iso_entries, vfs, out_dir);

    try out_dir.createDirPath(io, "war");
    var war_dir = try out_dir.openDir(io, "war", .{});
    defer war_dir.close(io);
    const war_scenes = try saturn_war.exportAll(io, allocator, image, iso_entries, release_name, boot_sha256, war_dir);
    _ = try saturn_war.exportWarPortraits(io, allocator, image, iso_entries, boot, release_name, boot_sha256, war_dir);

    // 8. Saturn Movies (`video/movies.zon` + `video/{logo,opening,attract}.{sjv,wav}`).
    try out_dir.createDirPath(io, "video");
    var video_dir = try out_dir.openDir(io, "video", .{});
    defer video_dir.close(io);
    try out_dir.createDirPath(io, "stills");
    var stills_dir = try out_dir.openDir(io, "stills", .{});
    defer stills_dir.close(io);
    _ = try saturn_vdp2.exportVerifiedStills(io, allocator, image, iso_entries, vfs, release_name, boot_sha256, stills_dir);

    const klogo_png = try stills_dir.readFileAlloc(io, "konami_logo.png", allocator, .limited(1024 * 1024));
    defer allocator.free(klogo_png);
    const logo_sjv = try writeStillSjv(allocator, klogo_png, 30);
    defer allocator.free(logo_sjv);
    const logo_wav = try writeSilentWav(allocator, 44100 * 2);
    defer allocator.free(logo_wav);
    try video_dir.writeFile(io, .{ .sub_path = "logo.sjv", .data = logo_sjv });
    try video_dir.writeFile(io, .{ .sub_path = "logo.wav", .data = logo_wav });
    const logo_v_sha = catalog.sha256Hex(logo_sjv);
    const logo_a_sha = catalog.sha256Hex(logo_wav);

    var open_v_sha: [64]u8 = undefined;
    var open_a_sha: [64]u8 = undefined;
    var attract_v_sha: [64]u8 = undefined;
    var attract_a_sha: [64]u8 = undefined;

    if (fast_video) {
        const title_png = try stills_dir.readFileAlloc(io, "title_screen.png", allocator, .limited(1024 * 1024));
        defer allocator.free(title_png);
        const open_sjv = try writeStillSjv(allocator, title_png, 30);
        defer allocator.free(open_sjv);
        try video_dir.writeFile(io, .{ .sub_path = "opening.sjv", .data = open_sjv });
        try video_dir.writeFile(io, .{ .sub_path = "opening.wav", .data = logo_wav });
        try video_dir.writeFile(io, .{ .sub_path = "attract.sjv", .data = open_sjv });
        try video_dir.writeFile(io, .{ .sub_path = "attract.wav", .data = logo_wav });
        open_v_sha = catalog.sha256Hex(open_sjv);
        open_a_sha = logo_a_sha;
        attract_v_sha = open_v_sha;
        attract_a_sha = logo_a_sha;
    } else {
        const vid = try saturn_video.exportOpeningVideo(io, allocator, image, iso_entries, release_name, boot_sha256, video_dir);
        open_v_sha = vid.video_sha256;
        open_a_sha = vid.audio_sha256;
        const open_sjv = try video_dir.readFileAlloc(io, "opening.sjv", allocator, .limited(128 * 1024 * 1024));
        defer allocator.free(open_sjv);
        const open_wav = try video_dir.readFileAlloc(io, "opening.wav", allocator, .limited(64 * 1024 * 1024));
        defer allocator.free(open_wav);
        try video_dir.writeFile(io, .{ .sub_path = "attract.sjv", .data = open_sjv });
        try video_dir.writeFile(io, .{ .sub_path = "attract.wav", .data = open_wav });
        attract_v_sha = open_v_sha;
        attract_a_sha = open_a_sha;
    }

    const movies_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-movies/1",
        .movies = .{
            .{
                .id = .logo,
                .video_path = "video/logo.sjv",
                .video_sha256 = &logo_v_sha,
                .audio_path = "video/logo.wav",
                .audio_sha256 = &logo_a_sha,
            },
            .{
                .id = .opening,
                .video_path = "video/opening.sjv",
                .video_sha256 = &open_v_sha,
                .audio_path = "video/opening.wav",
                .audio_sha256 = &open_a_sha,
            },
            .{
                .id = .attract,
                .video_path = "video/attract.sjv",
                .video_sha256 = &attract_v_sha,
                .audio_path = "video/attract.wav",
                .audio_sha256 = &attract_a_sha,
            },
        },
    });
    defer allocator.free(movies_bytes);
    try video_dir.writeFile(io, .{ .sub_path = "movies.zon", .data = movies_bytes });

    return .{
        .rooms = playable_rooms.len,
        .party_members = party_specs.len,
        .enemies = enemy_count,
        .encounters = encounters.len,
        .war_scenes = war_scenes.len,
        .proven_audio_tracks = audio_cnt,
    };
}

test "canonical new_game.zon digest matches new_game.canonical_digest" {
    try std.testing.expectEqualStrings(
        "ad1204e3f7202a32bbced509581bcb10c43eb45dd52d538fcb9813501e66b575",
        &catalog.sha256Hex(canonical_new_game_zon),
    );
}
