//! PSP *Genso Suikoden II* (`ULJM-05086`, `gsd2.bin`) playable `suikoden2-journey/1`
//! campaign exporter (`export-s2-journey`).
//!
//! Translates PSP `gsd2.bin` area rooms (`va01.bin`..`vk37.bin`), cleaned UTF-8
//! Japanese dialogues, Event VM programs, character sprites & portraits (`player_*.bin`),
//! and decoded ATRAC3+ BGM into a standalone package accepted by `suikoden-journey`.
const std = @import("std");
const avi_frames = @import("avi_frames.zig");
const disc = @import("disc.zig");
const psp_audio = @import("psp_audio.zig");
const psp_iso = @import("psp_iso.zig");
const psp_s2_graphics = @import("psp_s2_graphics.zig");
const psp_s2_rooms = @import("psp_s2_rooms.zig");
const rgba_png = @import("rgba_png.zig");
const zon_fmt = @import("zon_fmt.zig");

const Pixel = rgba_png.Pixel;
pub const Direction = enum { down, up, left, right };
pub const Point = struct { x: i32, y: i32 };
pub const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
pub const Frame = struct { rect: Rect, anchor_x: i32, anchor_y: i32, ticks: u16 = 8 };
pub const Clip = struct { direction: Direction, idle_frame: usize = 0, frames: []const Frame };
pub const Draw = struct { rect: Rect, x: i32, y: i32, depth: i32 = 0 };
pub const Npc = struct {
    id: []const u8,
    name: []const u8,
    x: i32,
    y: i32,
    facing: Direction = .down,
    sprite: Frame,
    portrait: ?Rect = null,
    dialogue: []const []const u8,
};
pub const Exit = struct {
    room: []const u8,
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    spawn: Point,
    facing: Direction = .down,
    destination: ?[]const u8 = null,
};
pub const Room = struct {
    id: []const u8,
    title: []const u8,
    width: i32,
    height: i32,
    walkable: []const u8,
    draws: []const Draw,
    scenery_atlas: []const u8,
    exits: []const Exit,
    npcs: []const Npc,
};

pub const Scope = union(enum) {
    opening,
    all,
    area_list: []const []const u8,
};

pub const JourneySummary = struct {
    schema: []const u8 = "suikoden2-psp-journey/1",
    release: []const u8,
    scope: []const u8,
    areas_exported: usize,
    rooms_exported: usize,
    events_exported: usize,
    dialogue_lines: usize,
    bgm_tracks: usize,
};

const s2_war_ids = [_][]const u8{
    "kalekka_harbor",
    "mercenary_fort",
    "toto_retreat",
    "muse_highland",
    "muse_retreat",
};
const s2_duel_ids = [_][]const u8{ "shu_kwanda", "pahn_teo", "shu_teo" };
const s2_ending_ids = [_][]const u8{"main"};

const S2EventsAreaZon = struct {
    region: u8,
    area: u8,
    area_id: []const u8,
    default_room: u8 = 0,
    default_x: u16 = 0,
    default_y: u16 = 0,
    bgm_id: u16 = 0,
};
const S2EventsActorZon = struct {
    slot: u8,
    char_id: u16,
    name: []const u8,
    x: i32,
    y: i32,
    facing: Direction = .down,
    visible: bool = false,
    sprite: ?Frame = null,
    portrait: ?Rect = null,
};
const S2EventsEntryZon = struct {
    trigger_mask: u8,
    predicate_hex: []const u8,
    script_hex: []const u8,
};
const S2EventsRoomZon = struct {
    room_id: []const u8,
    area_id: []const u8,
    region: u8,
    area: u8,
    scene_index: u8,
    dialogues: []const []const u8 = &.{},
    actors: []const S2EventsActorZon,
    events: []const S2EventsEntryZon,
};

const ShelfAtlas = struct {
    const max_dim: u32 = 4096;
    const Item = struct { x: u32, y: u32, w: u32, h: u32, pixels: []const Pixel };
    items: std.ArrayList(Item) = .empty,
    cur_x: u32 = 0,
    cur_y: u32 = 0,
    row_h: u32 = 0,
    used_w: u32 = 0,
    used_h: u32 = 0,

    fn place(self: *ShelfAtlas, arena: std.mem.Allocator, px: []const Pixel, w: u32, h: u32) !Rect {
        if (w == 0 or h == 0 or w > max_dim or h > max_dim) return error.InvalidAtlasItem;
        if (self.cur_x + w > max_dim) {
            self.cur_x = 0;
            self.cur_y += self.row_h;
            self.row_h = 0;
        }
        if (self.cur_y + h > max_dim) return error.AtlasFull;
        const x = self.cur_x;
        const y = self.cur_y;
        try self.items.append(arena, .{ .x = x, .y = y, .w = w, .h = h, .pixels = try arena.dupe(Pixel, px) });
        self.cur_x += w;
        if (h > self.row_h) self.row_h = h;
        self.used_w = @max(self.used_w, self.cur_x);
        self.used_h = @max(self.used_h, self.cur_y + self.row_h);
        return .{ .x = @intCast(x), .y = @intCast(y), .w = @intCast(w), .h = @intCast(h) };
    }

    fn renderPng(self: *const ShelfAtlas, arena: std.mem.Allocator) ![]u8 {
        const w = @max(@as(u32, 64), self.used_w);
        const h = @max(@as(u32, 64), self.used_h);
        const canvas = try arena.alloc(Pixel, @as(usize, w) * h);
        @memset(canvas, .{ 0, 0, 0, 0 });
        for (self.items.items) |it| {
            for (0..it.h) |row| {
                const dst = canvas[(it.y + @as(u32, @intCast(row))) * w + it.x ..][0..it.w];
                const src = it.pixels[row * it.w ..][0..it.w];
                @memcpy(dst, src);
            }
        }
        return rgba_png.encode(arena, w, h, canvas);
    }
};

pub fn parseScope(arena: std.mem.Allocator, raw: []const u8) !Scope {
    if (std.ascii.eqlIgnoreCase(raw, "opening")) return .opening;
    if (std.ascii.eqlIgnoreCase(raw, "all")) return .all;
    var list: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, raw, ',');
    while (it.next()) |tok| {
        const trimmed = std.mem.trim(u8, tok, " \t\r\n");
        if (trimmed.len > 0) try list.append(arena, trimmed);
    }
    if (list.items.len == 0) return error.InvalidArguments;
    return .{ .area_list = try list.toOwnedSlice(arena) };
}

fn scopeIncludesArea(scope: Scope, name: []const u8) bool {
    const stem = name[0..4];
    return switch (scope) {
        .opening => std.ascii.eqlIgnoreCase(stem, "va01") or
            std.ascii.eqlIgnoreCase(stem, "va05") or
            std.ascii.eqlIgnoreCase(stem, "va09"),
        .all => true,
        .area_list => |ids| blk: {
            for (ids) |id| {
                if (std.ascii.eqlIgnoreCase(stem, id)) break :blk true;
            }
            break :blk false;
        },
    };
}

fn findWalkableStart(walkable: []const u8, w: i32, h: i32) Point {
    const cols: usize = @intCast(@divExact(w, 8));
    const rows: usize = @intCast(@divExact(h, 8));
    const mid_c = cols / 2;
    const mid_r = rows / 2;
    if (mid_r < rows and mid_c < cols and walkable[mid_r * cols + mid_c] == '1') {
        return .{ .x = @intCast(mid_c * 8), .y = @intCast(mid_r * 8) };
    }
    for (walkable, 0..) |cell, idx| {
        if (cell == '1') return .{ .x = @intCast((idx % cols) * 8), .y = @intCast((idx / cols) * 8) };
    }
    return .{ .x = 0, .y = 0 };
}

fn cropFirstSprite(arena: std.mem.Allocator, img: psp_s2_graphics.RgbaImage, cw: u32, ch: u32) !struct { w: u32, h: u32, pixels: []Pixel } {
    const sub_w = @min(cw, img.width);
    const sub_h = @min(ch, img.height);
    var bx: u32 = 0;
    var by: u32 = 0;
    outer: for (0..img.height / sub_h) |gy| {
        for (0..img.width / sub_w) |gx| {
            const ox: u32 = @intCast(gx * sub_w);
            const oy: u32 = @intCast(gy * sub_h);
            for (0..sub_h) |y| {
                const row = img.pixels[(oy + @as(u32, @intCast(y))) * img.width + ox ..][0..sub_w];
                for (row) |px| if (px[3] != 0) {
                    bx = ox;
                    by = oy;
                    break :outer;
                };
            }
        }
    }
    const out = try arena.alloc(Pixel, @as(usize, sub_w) * sub_h);
    for (0..sub_h) |y| {
        const src = img.pixels[(by + @as(u32, @intCast(y))) * img.width + bx ..][0..sub_w];
        const dst = out[y * sub_w ..][0..sub_w];
        @memcpy(dst, src);
    }
    return .{ .w = sub_w, .h = sub_h, .pixels = out };
}

fn readU32(buf: []const u8, off: usize) !u32 {
    if (off + 4 > buf.len) return error.UnexpectedEof;
    return std.mem.readInt(u32, buf[off..][0..4], .little);
}

fn sha256Hex(bytes: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

const WavInfo = struct { rate: u32, frames: u32 };

fn readWavFrames(wav: []const u8) !WavInfo {
    if (wav.len < 44 or !std.mem.eql(u8, wav[0..4], "RIFF") or !std.mem.eql(u8, wav[8..12], "WAVE"))
        return error.InvalidPspBgmWav;
    const rate = std.mem.readInt(u32, wav[24..28], .little);
    var pos: usize = 12;
    while (pos + 8 <= wav.len) {
        const id = wav[pos..][0..4];
        const sz = std.mem.readInt(u32, wav[pos + 4 ..][0..4], .little);
        pos += 8;
        if (std.mem.eql(u8, id, "data")) {
            return .{ .rate = rate, .frames = @max(@as(u32, 1), sz / 4) };
        }
        pos += sz + (sz % 2);
    }
    return error.InvalidPspBgmWav;
}

fn exportFirstBgmWav(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    bgm_dir: std.Io.Dir,
    wav_name: []const u8,
) !WavInfo {
    const entry = iso.find("PSP_GAME/USRDIR/bin/sound/bgm.bin") orelse return error.MissingBgmArchive;
    const table_raw = try bgmReadIsoSlice(io, allocator, &iso.image, entry, 0, 8192);
    defer allocator.free(table_raw);
    const tracks = try psp_audio.parseBgmTable(allocator, table_raw, entry.size);
    defer allocator.free(tracks);

    for (tracks) |tr| {
        const rh = try bgmReadIsoSlice(io, allocator, &iso.image, entry, tr.offset, 12);
        defer allocator.free(rh);
        if (!std.mem.eql(u8, rh[0..4], "RIFF")) continue;
        const exact_len = 8 + @as(u64, std.mem.readInt(u32, rh[4..8], .little));
        if (exact_len > tr.padded_size or exact_len > 16 * 1024 * 1024) continue;
        const data = try bgmReadIsoSlice(io, allocator, &iso.image, entry, tr.offset, exact_len);
        defer allocator.free(data);

        try bgm_dir.writeFile(io, .{ .sub_path = "tmp.at3", .data = data });
        defer bgm_dir.deleteFile(io, "tmp.at3") catch {};
        try avi_frames.runFfmpeg(allocator, io, bgm_dir, &.{
            "ffmpeg", "-y", "-loglevel", "error", "-i", "tmp.at3", "-ar", "44100", "-ac", "2", "-acodec", "pcm_s16le", wav_name,
        });
        const wav = try bgm_dir.readFileAlloc(io, wav_name, allocator, .limited(32 * 1024 * 1024));
        defer allocator.free(wav);
        const info = try readWavFrames(wav);
        return info;
    }
    return error.NoValidBgmTrack;
}

fn bgmReadIsoSlice(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    file: psp_iso.IsoEntry,
    rel_off: u64,
    len: u64,
) ![]u8 {
    if (rel_off + len > file.size) return error.IsoReadOutOfBounds;
    const sec_sz = disc.logical_payload_bytes;
    const start_lba = file.lba + rel_off / sec_sz;
    const lead: usize = @intCast(rel_off % sec_sz);
    const raw = try image.extract(io, allocator, start_lba, @intCast(lead + len));
    defer allocator.free(raw);
    return allocator.dupe(u8, raw[lead .. lead + @as(usize, @intCast(len))]);
}

pub fn exportS2JourneyPackage(
    io: std.Io,
    gpa: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_path: []const u8,
    scope_raw: []const u8,
) !JourneySummary {
    var top_arena = std.heap.ArenaAllocator.init(gpa);
    defer top_arena.deinit();
    const arena = top_arena.allocator();

    const scope = try parseScope(arena, scope_raw);
    var out_dir = try std.Io.Dir.cwd().createDirPathOpen(io, out_path, .{});
    defer out_dir.close(io);

    var gsd2 = try iso.openGsd(io, arena, psp_s2_rooms.gsd2_iso_path);
    defer gsd2.deinit();

    // 1. Decode PSP core cast (field sprite + 64x64 portrait + battle sheet) into atlases.
    const WeaponRange = enum { short, medium, long };
    const CastSpec = struct { file: []const u8, id: []const u8, name: []const u8, char_id: u16, range: WeaponRange };
    const cast_specs = [_]CastSpec{
        .{ .file = "player_shu.bin", .id = "hero", .name = "Riou", .char_id = 1, .range = .short },
        .{ .file = "player_joi.bin", .id = "jowy", .name = "Jowy", .char_id = 80, .range = .medium },
        .{ .file = "player_nan.bin", .id = "nanami", .name = "Nanami", .char_id = 47, .range = .short },
        .{ .file = "player_vic.bin", .id = "viktor", .name = "Viktor", .char_id = 74, .range = .short },
        .{ .file = "player_fri.bin", .id = "flik", .name = "Flik", .char_id = 2, .range = .short },
    };

    const main_cluts = try psp_s2_graphics.loadMainSlot4Cluts(io, arena, iso, &gsd2);
    var f_atlas: ShelfAtlas = .{};
    var b_atlas: ShelfAtlas = .{};
    var cast_sprites: [cast_specs.len]Frame = undefined;
    var cast_portraits: [cast_specs.len]Rect = undefined;
    var cast_battle_rects: [cast_specs.len]Rect = undefined;
    var player_clips: [4]Clip = undefined;
    const dirs = [4]Direction{ .down, .up, .left, .right };

    for (cast_specs, 0..) |cs, ci| {
        const raw = try gsd2.extractNamed(io, arena, &iso.image, cs.file);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec1 = try hdr.sec1.slice(raw);
        const field_off = try readU32(sec1, 6 * 4);
        const f_pix_tbl = try readU32(sec1, field_off + 0x42C);
        const f_clut_tbl = try readU32(sec1, field_off + 0x430);
        var f_img = try psp_s2_graphics.renderTiledPagesRgba(arena, sec1, f_pix_tbl, f_clut_tbl, 1);
        defer f_img.deinit(arena);
        const cropped = try cropFirstSprite(arena, f_img, 32, 48);
        const f_rect = try f_atlas.place(arena, cropped.pixels, cropped.w, cropped.h);
        cast_sprites[ci] = .{ .rect = f_rect, .anchor_x = @divTrunc(f_rect.w, 2), .anchor_y = f_rect.h, .ticks = 8 };
        if (ci == 0) {
            for (dirs, 0..) |d, di| {
                const one = try arena.dupe(Frame, &.{cast_sprites[0]});
                player_clips[di] = .{ .direction = d, .idle_frame = 0, .frames = one };
            }
        }

        const portrait_off = try readU32(sec1, 7 * 4);
        const char_id = try readU32(sec1, 0);
        const p_px = sec1[portrait_off .. portrait_off + 64 * 64];
        const clut_idx = psp_s2_graphics.resolvePlayerPortraitClut(char_id, p_px, main_cluts.cluts);
        const p_rgba = try psp_s2_graphics.renderPortraitRgba(arena, p_px, main_cluts.cluts[clut_idx]);
        cast_portraits[ci] = try f_atlas.place(arena, p_rgba, 64, 64);

        const battle_off = try readU32(sec1, 2 * 4);
        if (battle_off != 0 and @as(usize, battle_off) + 0x434 <= sec1.len) {
            const b_pix_tbl = try readU32(sec1, battle_off + 0x42C);
            const b_clut_tbl = try readU32(sec1, battle_off + 0x430);
            var b_img = try psp_s2_graphics.renderTiledPagesRgba(arena, sec1, b_pix_tbl, b_clut_tbl, 1);
            defer b_img.deinit(arena);
            const b_crop = try cropFirstSprite(arena, b_img, 48, 48);
            cast_battle_rects[ci] = try b_atlas.place(arena, b_crop.pixels, b_crop.w, b_crop.h);
        } else {
            cast_battle_rects[ci] = try b_atlas.place(arena, cropped.pixels, cropped.w, cropped.h);
        }
    }

    const atlas_png = try f_atlas.renderPng(arena);
    try out_dir.writeFile(io, .{ .sub_path = "atlas.png", .data = atlas_png });

    var field_dir = try out_dir.createDirPathOpen(io, "field", .{});
    defer field_dir.close(io);
    var battle_dir = try out_dir.createDirPathOpen(io, "battle", .{});
    defer battle_dir.close(io);

    try battle_dir.writeFile(io, .{ .sub_path = "actors.png", .data = try b_atlas.renderPng(arena) });
    const floor_px = try arena.alloc(Pixel, 320 * 240);
    @memset(floor_px, .{ 44, 68, 48, 255 });
    try battle_dir.writeFile(io, .{ .sub_path = "floor.png", .data = try rgba_png.encode(arena, 320, 240, floor_px) });

    // 2. Render rooms and collect Event VM tables across selected areas.
    var rooms_out: std.ArrayList(Room) = .empty;
    var ev_areas: std.ArrayList(S2EventsAreaZon) = .empty;
    var ev_rooms: std.ArrayList(S2EventsRoomZon) = .empty;
    var start_room_idx: ?usize = null;
    var areas_exported: usize = 0;
    var total_events: usize = 0;
    var total_dialogues: usize = 0;

    for (gsd2.entries) |entry| {
        if (!psp_s2_rooms.isS2AreaArchive(entry.name)) continue;
        if (!scopeIncludesArea(scope, entry.name)) continue;

        var area_arena = std.heap.ArenaAllocator.init(gpa);
        defer area_arena.deinit();
        const aa = area_arena.allocator();

        const raw = try gsd2.extractEntry(io, aa, &iso.image, entry);
        var decoded = try psp_s2_rooms.decodeArea(gpa, raw, entry.name);
        defer decoded.deinit();

        const lower = try std.ascii.allocLowerString(arena, decoded.area_id);
        try ev_areas.append(arena, .{
            .region = decoded.region,
            .area = decoded.area,
            .area_id = try arena.dupe(u8, decoded.area_id),
        });

        const area_dlgs = try arena.alloc([]const u8, decoded.dialogues.len);
        for (decoded.dialogues, area_dlgs) |src, *dst| dst.* = try arena.dupe(u8, src);
        total_dialogues += area_dlgs.len;

        var added_any = false;
        for (decoded.room_ptrs, 0..) |rp, ri| {
            var rr = psp_s2_rooms.renderRoom(aa, decoded.sec1, rp) catch continue;
            defer rr.deinit(aa);

            const room_id = try std.fmt.allocPrint(arena, "{s}_room_{d}", .{ lower, ri });
            const png_name = try std.fmt.allocPrint(aa, "{s}.png", .{room_id});
            try field_dir.writeFile(io, .{ .sub_path = png_name, .data = try rgba_png.encode(aa, rr.width, rr.height, rr.pixels) });

            const draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = rr.width, .h = rr.height }, .x = 0, .y = 0, .depth = 0 }});
            if (start_room_idx == null and std.mem.eql(u8, room_id, "va01_room_0")) start_room_idx = rooms_out.items.len;

            try rooms_out.append(arena, .{
                .id = room_id,
                .title = try std.fmt.allocPrint(arena, "{s} Room {d}", .{ decoded.area_id, ri }),
                .width = rr.width,
                .height = rr.height,
                .walkable = try arena.dupe(u8, rr.walkable),
                .draws = draws,
                .scenery_atlas = try std.fmt.allocPrint(arena, "field/{s}", .{png_name}),
                .exits = &.{},
                .npcs = &.{},
            });

            const scene_data: psp_s2_rooms.SceneData = if (ri < decoded.scenes.len) decoded.scenes[ri] else .{ .scene_index = @intCast(ri), .actors = &.{}, .events = &.{} };
            const actors = try arena.alloc(S2EventsActorZon, scene_data.actors.len);
            for (scene_data.actors, actors) |act, *dst| {
                dst.* = .{ .slot = act.slot, .char_id = act.char_id, .name = "", .x = act.x, .y = act.y };
                for (cast_specs, 0..) |cs, ci| {
                    if (cs.char_id == act.char_id) {
                        dst.name = cs.name;
                        dst.sprite = cast_sprites[ci];
                        dst.portrait = cast_portraits[ci];
                        break;
                    }
                }
            }
            const evs = try arena.alloc(S2EventsEntryZon, scene_data.events.len);
            for (scene_data.events, evs) |ev, *dst| {
                dst.* = .{
                    .trigger_mask = ev.trigger_mask,
                    .predicate_hex = try arena.dupe(u8, ev.predicate_hex),
                    .script_hex = try arena.dupe(u8, ev.script_hex),
                };
            }
            total_events += evs.len;

            try ev_rooms.append(arena, .{
                .room_id = room_id,
                .area_id = try arena.dupe(u8, decoded.area_id),
                .region = decoded.region,
                .area = decoded.area,
                .scene_index = @intCast(ri),
                .dialogues = area_dlgs,
                .actors = actors,
                .events = evs,
            });
            added_any = true;
        }
        if (added_any) areas_exported += 1;
    }

    if (rooms_out.items.len == 0) return error.NoPspS2RoomsExported;
    const s_idx = start_room_idx orelse 0;
    const start_room = rooms_out.items[s_idx];
    const start_spawn = findWalkableStart(start_room.walkable, start_room.width, start_room.height);

    // 3. Emit `room.zon` and `new_game.zon`.
    const room_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-room/18",
        .atlas = "atlas.png",
        .currency_label = "Potch",
        .cell_size = @as(u8, 8),
        .start_room = start_room.id,
        .start_x = start_spawn.x,
        .start_y = start_spawn.y,
        .step_ticks = @as(u16, 8),
        .interaction_offsets = .{
            Point{ .x = 0, .y = 16 },
            .{ .x = 0, .y = -16 },
            .{ .x = -16, .y = 0 },
            .{ .x = 16, .y = 0 },
        },
        .player_clips = player_clips,
        .rooms = rooms_out.items,
    });
    try out_dir.writeFile(io, .{ .sub_path = "room.zon", .data = room_zon });

    const new_game_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-new-game/1",
        .room = start_room.id,
        .spawn = start_spawn,
        .default_name = "Riou",
        .money = @as(u32, 0),
        .hero = .{
            .member = .{
                .id = "hero",
                .name = "Riou",
                .hp = @as(u16, 25),
                .max_hp = @as(u16, 25),
                .status = .healthy,
                .rune_charges = .{ @as(u16, 0), 0, 0, 0 },
                .max_rune_charges = .{ @as(u16, 0), 0, 0, 0 },
            },
            .level = @as(u8, 1),
            .experience = @as(u16, 0),
            .base_stats = .{
                .power = @as(u16, 14),
                .skill = @as(u16, 14),
                .defense = @as(u16, 10),
                .speed = @as(u16, 13),
                .magic = @as(u16, 8),
                .luck = @as(u16, 10),
                .magic_defense = @as(u16, 9),
            },
            .weapon_level = @as(u8, 1),
            .rune = @as(?[]const u8, null),
            .runes = .{ .head = @as(?[]const u8, null), .right_hand = @as(?[]const u8, null), .left_hand = @as(?[]const u8, null) },
            .equipped = .{},
        },
        .story_defaults = .none,
    });
    try out_dir.writeFile(io, .{ .sub_path = "new_game.zon", .data = new_game_zon });
    const new_game_sha = sha256Hex(new_game_zon);

    // 4. Emit `battle/trial.zon`.
    const Vec3 = struct { x: f32, y: f32, z: f32 };
    const PoseZon = struct { rect: Rect, anchor_x: i16, anchor_y: i16 };
    const FrameZon = struct { pose: PoseZon, ticks: u16 };
    const LeapZon = struct { ticks: u16, offset: Vec3, velocity: Vec3, acceleration_step: f32 = 0 };
    const MotionZon = struct {
        approach_start: u16,
        approach: LeapZon,
        ready_tick: u16,
        impact_tick: u16,
        return_start: u16,
        retreat: LeapZon,
        duration: u16,
    };
    const default_motion: MotionZon = .{
        .approach_start = 0,
        .approach = .{ .ticks = 6, .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = -2, .y = 0, .z = 0 } },
        .ready_tick = 10,
        .impact_tick = 10,
        .return_start = 14,
        .retreat = .{ .ticks = 6, .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = 2, .y = 0, .z = 0 } },
        .duration = 20,
    };
    const ProfileZon = struct {
        id: []const u8,
        name: []const u8,
        max_hp: u16,
        level: u8,
        stats: struct { attack: u16, defense: u16, skill: u16, speed: u16, magic: u16, luck: u16, magic_defense: u16 },
        sprite: PoseZon,
        attack: []const FrameZon,
        motion: MotionZon,
        money: u32 = 0,
        weapon_range: ?WeaponRange = null,
    };
    var battle_party: [cast_specs.len]ProfileZon = undefined;
    for (cast_specs, 0..) |cs, i| {
        const r = cast_battle_rects[i];
        const pose: PoseZon = .{ .rect = r, .anchor_x = @intCast(@divTrunc(r.w, 2)), .anchor_y = @intCast(r.h) };
        const atk = try arena.dupe(FrameZon, &.{.{ .pose = pose, .ticks = 20 }});
        battle_party[i] = .{
            .id = cs.id,
            .name = cs.name,
            .max_hp = 25,
            .level = 1,
            .stats = .{ .attack = 14, .defense = 10, .skill = 14, .speed = 13, .magic = 8, .luck = 10, .magic_defense = 9 },
            .sprite = pose,
            .attack = atk,
            .motion = default_motion,
            .weapon_range = cs.range,
        };
    }
    const foe_r = cast_battle_rects[1];
    const foe_pose: PoseZon = .{ .rect = foe_r, .anchor_x = @intCast(@divTrunc(foe_r.w, 2)), .anchor_y = @intCast(foe_r.h) };
    const foe_atk = try arena.dupe(FrameZon, &.{.{ .pose = foe_pose, .ticks = 20 }});
    const battle_enemies = [_]ProfileZon{.{
        .id = "highland_soldier",
        .name = "Highland Soldier",
        .max_hp = 24,
        .level = 1,
        .stats = .{ .attack = 12, .defense = 8, .skill = 10, .speed = 9, .magic = 5, .luck = 8, .magic_defense = 6 },
        .sprite = foe_pose,
        .attack = foe_atk,
        .motion = default_motion,
        .money = 80,
    }};
    const RowZon = enum { front, back };
    const EncounterZon = struct {
        id: []const u8,
        title: []const u8,
        enemies: []const []const u8,
        experience_per_member: u16,
        positions: []const Vec3,
        enemy_rows: []const RowZon,
    };
    const battle_encounters = [_]EncounterZon{.{
        .id = "s2_enc_0",
        .title = "Highland Camp Ambush",
        .enemies = &.{"highland_soldier"},
        .experience_per_member = 40,
        .positions = &.{.{ .x = -120, .y = 0, .z = 0 }},
        .enemy_rows = &.{.front},
    }};
    const flat_growth: [48]u32 = @splat(512);
    const flat_hp: [48]u32 = @splat(1024);
    const xp_tbl = [30]u32{ 1, 2, 3, 5, 7, 10, 15, 20, 30, 50, 70, 90, 120, 160, 200, 400, 900, 1600, 2600, 3900, 5100, 6000, 6900, 7500, 8000, 8500, 9000, 9300, 9700, 10000 };
    const magic_thresh: [4][9]u8 = .{
        .{ 1, 10, 20, 35, 50, 65, 80, 95, 110 },
        .{ 15, 30, 45, 60, 75, 90, 105, 120, 135 },
        .{ 30, 50, 70, 90, 110, 130, 150, 170, 190 },
        .{ 50, 75, 100, 125, 150, 175, 200, 225, 250 },
    };
    const battle_trial_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-battle-trial/46",
        .atlas = "actors.png",
        .background = "floor.png",
        .party = battle_party,
        .enemies = battle_enemies,
        .encounters = battle_encounters,
        .party_positions = [cast_specs.len]Vec3{
            .{ .x = 120, .y = 0, .z = -40 },
            .{ .x = 120, .y = 0, .z = 0 },
            .{ .x = 120, .y = 0, .z = 40 },
            .{ .x = 170, .y = 0, .z = -20 },
            .{ .x = 170, .y = 0, .z = 20 },
        },
        .formation_slots = [6]Vec3{
            .{ .x = 120, .y = 0, .z = -40 },
            .{ .x = 120, .y = 0, .z = 0 },
            .{ .x = 120, .y = 0, .z = 40 },
            .{ .x = 170, .y = 0, .z = -40 },
            .{ .x = 170, .y = 0, .z = 0 },
            .{ .x = 170, .y = 0, .z = 40 },
        },
        .camera = .{
            .transform = [3][4]f32{ .{ 1, 0, 0, 0 }, .{ 0, 1, 0, 0 }, .{ 0, 0, 1, 320 } },
            .focal_length = @as(f32, 256),
            .center_x = @as(f32, 160),
            .center_y = @as(f32, 120),
        },
        .sprite_scale = @as(f32, 1.0),
        .scenery = [0]struct {}{},
        .systems = .{
            .spells = .{.{ .id = "flaming_arrows", .name = "Flaming Arrows", .kind = .damage, .allies = false, .group = false, .power = 80, .element = .fire }},
            .runes = .{.{ .id = "fire", .name = "Fire", .spell_names = .{ "Flaming Arrows", "Fire Storm", "Dancing Flames", "Explosion" }, .spells = .{ @as(?usize, 0), null, null, null } }},
            .magic_thresholds = magic_thresh,
            .equipment = [0]struct {}{},
            .stat_growth = flat_growth,
            .hp_growth = flat_hp,
            .experience = xp_tbl,
            .unite = .{ .name = "Buddy Attack", .members = .{ "hero", "jowy" }, .power = 2 },
        },
    });
    try battle_dir.writeFile(io, .{ .sub_path = "trial.zon", .data = battle_trial_zon });

    // 5. Export first real PSP S2 ATRAC3+ track as WAV -> `audio/region_bgm.zon`.
    var audio_dir = try out_dir.createDirPathOpen(io, "audio", .{});
    defer audio_dir.close(io);
    var bgm_dir = try audio_dir.createDirPathOpen(io, "bgm", .{});
    defer bgm_dir.close(io);
    const wav_info = try exportFirstBgmWav(io, arena, iso, bgm_dir, "psp_s2_bgm.wav");
    const RoomTrack = struct { room: []const u8, track: []const u8 };
    const bgm_rooms = try arena.alloc(RoomTrack, rooms_out.items.len);
    for (rooms_out.items, bgm_rooms) |r, *dst| dst.* = .{ .room = r.id, .track = "psp_s2_bgm" };
    const region_bgm_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-region-bgm/1",
        .tracks = .{.{
            .id = "psp_s2_bgm",
            .path = "bgm/psp_s2_bgm.wav",
            .title = "Genso Suikoden II (PSP)",
            .sample_rate = wav_info.rate,
            .frames = wav_info.frames,
            .loop_start_frame = 0,
            .volume = @as(u8, 112),
        }},
        .rooms = bgm_rooms,
    });
    try audio_dir.writeFile(io, .{ .sub_path = "region_bgm.zon", .data = region_bgm_zon });

    // 6. Emit `s2_events.zon`, `journey.zon`, `disc-source.zon`, and compatibility dirs.
    const s2_events_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-events/1",
        .areas = ev_areas.items,
        .rooms = ev_rooms.items,
    });
    try out_dir.writeFile(io, .{ .sub_path = "s2_events.zon", .data = s2_events_zon });

    const journey_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-journey/1",
        .title = "Genso Suikoden II (PSP)",
        .battle = "battle/trial.zon",
        .encounters = [0]struct {}{},
        .treasures = [0]struct {}{},
        .new_game_sha256 = new_game_sha[0..],
        .special_battles = .{ .wars = &s2_war_ids, .duels = &s2_duel_ids, .endings = &s2_ending_ids },
    });
    try out_dir.writeFile(io, .{ .sub_path = "journey.zon", .data = journey_zon });

    const boot_entry = iso.find("PSP_GAME/SYSDIR/BOOT.BIN") orelse return error.MissingPspBootBin;
    const boot_bytes = try iso.readFile(io, arena, boot_entry.path);
    const boot_sha = sha256Hex(boot_bytes);
    const disc_source_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-disc-source/1",
        .release = @tagName(iso.info.release),
        .boot_path = boot_entry.path,
        .boot_sha256 = boot_sha[0..],
    });
    try out_dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = disc_source_zon });

    var services_dir = try out_dir.createDirPathOpen(io, "services", .{});
    defer services_dir.close(io);
    try services_dir.writeFile(io, .{ .sub_path = "inn.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-inn/1",
        .room = "va01_inn_unused",
        .npc = "innkeeper",
        .price_per_member = 10,
        .choices = .{ "Rest", "Cancel" },
        .insufficient_funds = "Not enough potch.",
    }) });
    try services_dir.writeFile(io, .{ .sub_path = "items.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-items/1",
        .room = "va01_shop_unused",
        .npc = "shopkeeper",
        .greeting = "Supplies for the Allied Army.",
        .medicine = .{ .name = "Medicine", .price = 100, .uses = 6, .heal_hp = 100 },
        .stock = .{.medicine},
    }) });

    var duel_dir = try out_dir.createDirPathOpen(io, "duel", .{});
    defer duel_dir.close(io);
    try duel_dir.writeFile(io, .{ .sub_path = "duels.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-duel-package/1",
        .executable_sha256 = boot_sha[0..],
        .commands = .{ .attack, .defend, .wild_attack },
        .programs = [0]struct {}{},
    }) });

    var war_dir = try out_dir.createDirPathOpen(io, "war", .{});
    defer war_dir.close(io);
    try war_dir.writeFile(io, .{ .sub_path = "resources.bin", .data = "" });
    try war_dir.writeFile(io, .{ .sub_path = "resources.zon", .data = ".{}\n" });
    try war_dir.writeFile(io, .{ .sub_path = "scenarios.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-war-deployment/1",
        .executable_sha256 = boot_sha[0..],
        .scenarios = [0]struct {}{},
    }) });
    try war_dir.writeFile(io, .{ .sub_path = "content_manifest.zon", .data = ".{}\n" });

    return .{
        .release = @tagName(iso.info.release),
        .scope = scope_raw,
        .areas_exported = areas_exported,
        .rooms_exported = rooms_out.items.len,
        .events_exported = total_events,
        .dialogue_lines = total_dialogues,
        .bgm_tracks = 1,
    };
}

test "parseScope handles opening, all, and area lists cleanly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqual(Scope.opening, try parseScope(a, "opening"));
    try std.testing.expectEqual(Scope.all, try parseScope(a, "all"));
    const list = try parseScope(a, "va01, VA05");
    try std.testing.expectEqual(@as(usize, 2), list.area_list.len);
    try std.testing.expect(scopeIncludesArea(list, "va01.bin"));
    try std.testing.expect(!scopeIncludesArea(list, "va09.bin"));
}
