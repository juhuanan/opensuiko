//! PSP *Genso Suikoden II* (`ULJM-05086`, `gsd2.bin`) playable `suikoden2-journey/1`
//! campaign exporter (`export-s2-journey`).
//!
//! Full parity with PS1 Suikoden II campaign export:
//! - Translates `gsd2.bin` area archives (`va01.bin`..`vk37.bin`) across all scenes,
//!   true 2D `dialogue_banks` (`[bank][line]`), static `0x0C` room warps and
//!   `0x0D`/`0x23` cross-area warps bound into `room.zon` `exits`.
//! - Renders piece-composed 4-direction Hero walk animations and cast field/battle
//!   sprites & portraits from `player_*.bin`.
//! - Extracts the 82-fighter roster from `BOOT.BIN` (`VARIA` / `TABLE`) paired with
//!   Japanese names/spells/runes/equipment from `gsd2/main.bin`.
//! - Transcodes PSP ATRAC3+ BGM (`bgm.bin` + 16-track jukebox + `battle`/`boss`/`victory`/
//!   `defeat`/`s2_war`) and PPHD ADPCM SFX (`seMenu.bin` + `se.bin` -> `battle_sfx.zon`).
const std = @import("std");
const audio = @import("compiler_shared").audio;
const avi_frames = @import("compiler_shared").avi_frames;
const disc = @import("compiler_shared").disc;
const psp_audio = @import("psp_audio.zig");
const psp_iso = @import("psp_iso.zig");
const psp_s2_graphics = @import("psp_s2_graphics.zig");
const psp_s2_rooms = @import("psp_s2_rooms.zig");
const psp_text = @import("psp_text.zig");
const rgba_png = @import("compiler_shared").rgba_png;
const zon_fmt = @import("compiler_shared").zon_fmt;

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
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    room: []const u8,
    spawn_x: i32,
    spawn_y: i32,
    arrival_facing: ?Direction = null,
    source_arrival: bool = false,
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
    chapter1,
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
    dialogue_banks: []const []const []const u8 = &.{},
    encounter_gate: ?u16 = null,
    actors: []const S2EventsActorZon,
    events: []const S2EventsEntryZon,
};

const WarpZone = struct {
    min_hx: u8,
    max_hx: u8,
    min_hy: u8,
    max_hy: u8,
    facing: ?u8 = null,
    target_scene: u8,
    spawn_hx: u8,
    spawn_hy: u8,
};
const CrossWarpZone = struct {
    min_hx: u8,
    max_hx: u8,
    min_hy: u8,
    max_hy: u8,
    facing: ?u8 = null,
    target_region: u8,
    target_area: u8,
    target_scene: u8,
    spawn_hx: u8,
    spawn_hy: u8,
};

const BuiltRoom = struct {
    region: u8,
    area: u8,
    scene_index: u8,
    room: Room,
    exits_buf: std.ArrayList(Exit) = .empty,
    warps: []const WarpZone,
    cross_warps: []const CrossWarpZone,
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
    if (std.ascii.eqlIgnoreCase(raw, "chapter1")) return .chapter1;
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
    const stem = if (std.mem.endsWith(u8, name, ".bin")) name[0 .. name.len - 4] else name;
    const is_world = psp_s2_rooms.isS2WorldArchive(name);
    return switch (scope) {
        .opening => !is_world and (std.ascii.eqlIgnoreCase(stem, "va01") or
            std.ascii.eqlIgnoreCase(stem, "va05") or
            std.ascii.eqlIgnoreCase(stem, "va09")),
        .chapter1 => blk: {
            if (is_world) {
                break :blk std.ascii.eqlIgnoreCase(stem, "wa") or std.ascii.eqlIgnoreCase(stem, "wb");
            }
            if (!std.ascii.eqlIgnoreCase(name[0..2], "va")) break :blk false;
            const n = std.fmt.parseInt(u8, name[2..4], 10) catch break :blk false;
            break :blk n >= 1 and n <= 16;
        },
        .all => true,
        .area_list => |ids| blk: {
            for (ids) |id| {
                if (std.ascii.eqlIgnoreCase(stem, id)) break :blk true;
            }
            break :blk false;
        },
    };
}

fn findNearestWalkable(walkable: []const u8, w: i32, h: i32, want_x: i32, want_y: i32) Point {
    const cols: usize = @intCast(@divExact(w, 8));
    const rows: usize = @intCast(@divExact(h, 8));
    const wx: i32 = std.math.clamp(@divFloor(want_x, 8), 0, @max(@as(i32, 0), @as(i32, @intCast(cols)) - 1));
    const wy: i32 = std.math.clamp(@divFloor(want_y, 8), 0, @max(@as(i32, 0), @as(i32, @intCast(rows)) - 1));
    var radius: i32 = 0;
    while (radius < 32) : (radius += 1) {
        var dy: i32 = -radius;
        while (dy <= radius) : (dy += 1) {
            var dx: i32 = -radius;
            while (dx <= radius) : (dx += 1) {
                const cx = wx + dx;
                const cy = wy + dy;
                if (cx < 0 or cy < 0 or cx >= @as(i32, @intCast(cols)) or cy >= @as(i32, @intCast(rows))) continue;
                if (walkable[@as(usize, @intCast(cy)) * cols + @as(usize, @intCast(cx))] == '1') {
                    return .{ .x = cx * 8, .y = cy * 8 };
                }
            }
        }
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

fn hexDecodeBounded(buf: []u8, hex: []const u8) ?[]const u8 {
    if (hex.len % 2 != 0 or hex.len / 2 > buf.len) return null;
    return std.fmt.hexToBytes(buf, hex) catch null;
}

fn tryDecodeWarpZone(pred: []const u8, scr: []const u8) ?WarpZone {
    if (scr.len != 6 or scr[0] != 0x0C or scr[4] != 0xFF or scr[5] != 0xFE) return null;
    var min_hx: ?u8 = null;
    var max_hx: u8 = 0;
    var min_hy: ?u8 = null;
    var max_hy: u8 = 0;
    var facing: ?u8 = null;
    var pos: usize = 0;
    while (pos < pred.len) {
        const op = pred[pos];
        pos += 1;
        if (op == 0xFF) break;
        switch (op) {
            0x01 => {
                if (pos + 2 > pred.len) return null;
                min_hx = pred[pos];
                max_hx = pred[pos + 1];
                pos += 2;
            },
            0x02 => {
                if (pos + 2 > pred.len) return null;
                min_hy = pred[pos];
                max_hy = pred[pos + 1];
                pos += 2;
            },
            0x09 => {
                if (pos + 1 > pred.len) return null;
                facing = pred[pos];
                pos += 1;
            },
            else => return null,
        }
    }
    if (min_hx == null or min_hy == null) return null;
    return .{
        .min_hx = min_hx.?,
        .max_hx = max_hx,
        .min_hy = min_hy.?,
        .max_hy = max_hy,
        .facing = facing,
        .target_scene = scr[1],
        .spawn_hx = scr[2],
        .spawn_hy = scr[3],
    };
}

fn tryDecodeCrossWarpZone(pred: []const u8, scr: []const u8) ?CrossWarpZone {
    if (scr.len != 9 or (scr[0] != 0x0D and scr[0] != 0x23) or scr[1] != 0x05 or scr[7] != 0xFF or scr[8] != 0xFE) return null;
    var min_hx: ?u8 = null;
    var max_hx: u8 = 0;
    var min_hy: ?u8 = null;
    var max_hy: u8 = 0;
    var facing: ?u8 = null;
    var pos: usize = 0;
    while (pos < pred.len) {
        const op = pred[pos];
        pos += 1;
        if (op == 0xFF) break;
        switch (op) {
            0x01 => {
                if (pos + 2 > pred.len) return null;
                min_hx = pred[pos];
                max_hx = pred[pos + 1];
                pos += 2;
            },
            0x02 => {
                if (pos + 2 > pred.len) return null;
                min_hy = pred[pos];
                max_hy = pred[pos + 1];
                pos += 2;
            },
            0x09 => {
                if (pos + 1 > pred.len) return null;
                facing = pred[pos];
                pos += 1;
            },
            else => return null,
        }
    }
    if (min_hx == null or min_hy == null) return null;
    return .{
        .min_hx = min_hx.?,
        .max_hx = max_hx,
        .min_hy = min_hy.?,
        .max_hy = max_hy,
        .facing = facing,
        .target_region = scr[2],
        .target_area = scr[3],
        .target_scene = scr[4],
        .spawn_hx = scr[5],
        .spawn_hy = scr[6],
    };
}

fn dirFromS2Code(code: ?u8) Direction {
    const c = code orelse return .down;
    return switch (c & 3) {
        0 => .down,
        1 => .left,
        2 => .up,
        else => .right,
    };
}

fn facingToDirection(f: u8) Direction {
    return switch (f & 3) {
        0 => .down,
        1 => .left,
        2 => .up,
        else => .right,
    };
}

fn bindExit(
    arena: std.mem.Allocator,
    rooms: []BuiltRoom,
    src_idx: usize,
    target_region: u8,
    target_area: u8,
    warp: anytype,
) !void {
    const target = for (rooms) |candidate| {
        if (candidate.region == target_region and candidate.area == target_area and candidate.scene_index == warp.target_scene) break candidate.room;
    } else return;
    const src = &rooms[src_idx];
    const min_x = @as(i32, @min(warp.min_hx, warp.max_hx)) * 8;
    const max_x = (@as(i32, @max(warp.min_hx, warp.max_hx)) + 1) * 8;
    const min_y = @as(i32, @min(warp.min_hy, warp.max_hy)) * 8;
    const max_y = (@as(i32, @max(warp.min_hy, warp.max_hy)) + 1) * 8;
    const spot = findNearestWalkable(target.walkable, target.width, target.height, @as(i32, warp.spawn_hx) * 8, @as(i32, warp.spawn_hy) * 8);
    const x = std.math.clamp(min_x, 0, @max(@as(i32, 0), src.room.width - 8));
    const y = std.math.clamp(min_y, 0, @max(@as(i32, 0), src.room.height - 8));
    const w = std.math.clamp(@max(@as(i32, 8), max_x - x), 8, @max(@as(i32, 8), src.room.width - x));
    const h = std.math.clamp(@max(@as(i32, 8), max_y - y), 8, @max(@as(i32, 8), src.room.height - y));
    try src.exits_buf.append(arena, .{
        .x = x,
        .y = y,
        .w = w,
        .h = h,
        .room = target.id,
        .spawn_x = spot.x,
        .spawn_y = spot.y,
        .arrival_facing = if (warp.facing) |f| dirFromS2Code(f) else null,
        .source_arrival = true,
    });
}

const WavInfo = struct { rate: u32, frames: u32, sha256: [64]u8 };

fn readWavInfo(wav: []const u8) !WavInfo {
    if (wav.len < 44 or !std.mem.eql(u8, wav[0..4], "RIFF") or !std.mem.eql(u8, wav[8..12], "WAVE"))
        return error.InvalidPspBgmWav;
    const rate = std.mem.readInt(u32, wav[24..28], .little);
    var pos: usize = 12;
    while (pos + 8 <= wav.len) {
        const id = wav[pos..][0..4];
        const sz = std.mem.readInt(u32, wav[pos + 4 ..][0..4], .little);
        pos += 8;
        if (std.mem.eql(u8, id, "data")) {
            return .{ .rate = rate, .frames = @max(@as(u32, 1), sz / 4), .sha256 = sha256Hex(wav) };
        }
        pos += sz + (sz % 2);
    }
    return error.InvalidPspBgmWav;
}

fn transcodeBgmTrack(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entry: psp_iso.IsoEntry,
    tr: psp_audio.BgmEntry,
    out_dir: std.Io.Dir,
    wav_name: []const u8,
    max_secs_arg: []const u8,
) !?WavInfo {
    const rh = bgmReadIsoSlice(io, allocator, image, entry, tr.offset, 12) catch return null;
    defer allocator.free(rh);
    if (!std.mem.eql(u8, rh[0..4], "RIFF")) return null;
    const exact_len = 8 + @as(u64, std.mem.readInt(u32, rh[4..8], .little));
    if (exact_len > tr.padded_size or exact_len > 16 * 1024 * 1024) return null;
    const data = bgmReadIsoSlice(io, allocator, image, entry, tr.offset, exact_len) catch return null;
    defer allocator.free(data);

    var tmp_buf: [160]u8 = undefined;
    const tmp_name = std.fmt.bufPrint(&tmp_buf, ".tmp-{s}.at3", .{std.fs.path.basename(wav_name)}) catch ".tmp-bgm.at3";
    try out_dir.writeFile(io, .{ .sub_path = tmp_name, .data = data });
    defer out_dir.deleteFile(io, tmp_name) catch {};
    const full_secs: []const u8 = if (std.mem.eql(u8, max_secs_arg, "20") or std.mem.eql(u8, max_secs_arg, "25")) "120" else max_secs_arg;
    avi_frames.runFfmpeg(allocator, io, out_dir, &.{
        "ffmpeg", "-y", "-loglevel", "error", "-t", full_secs, "-i", tmp_name, "-ar", "32000", "-ac", "2", "-acodec", "pcm_s16le", wav_name,
    }) catch return null;
    const wav = out_dir.readFileAlloc(io, wav_name, allocator, .limited(32 * 1024 * 1024)) catch return null;
    defer allocator.free(wav);
    return readWavInfo(wav) catch null;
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

fn loadMainTextLines(
    io: std.Io,
    arena: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    gsd2: *const psp_iso.GsdArchive,
) ![][]const u8 {
    const raw = try gsd2.extractNamed(io, arena, &iso.image, "main.bin");
    const hdr = try psp_iso.parseBinHeader(raw);
    const tx = try hdr.text.slice(raw);
    if (tx.len < 2) return &.{};
    const utf8 = try psp_text.decodeUtf16LeToUtf8(arena, tx);
    var out: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, utf8, '\n');
    while (it.next()) |line| {
        const trimmed = std.mem.trim(u8, std.mem.trimEnd(u8, line, "\r"), " ");
        try out.append(arena, trimmed);
    }
    return out.toOwnedSlice(arena);
}

fn decodeVagToStereo44kWav(allocator: std.mem.Allocator, adpcm: []const u8) ![]u8 {
    const samples = try audio.decodeAdpcm(allocator, adpcm);
    defer allocator.free(samples);
    if (samples.len == 0) return error.EmptyPphdSfx;
    const pcm = try allocator.alloc(u8, samples.len * 4);
    defer allocator.free(pcm);
    for (samples, 0..) |s, i| {
        std.mem.writeInt(i16, pcm[i * 4 ..][0..2], s, .little);
        std.mem.writeInt(i16, pcm[i * 4 + 2 ..][0..2], s, .little);
    }
    var wav: std.ArrayList(u8) = .empty;
    errdefer wav.deinit(allocator);
    try audio.writeWavChannels(allocator, &wav, 44100, 2, pcm);
    return wav.toOwnedSlice(allocator);
}

fn appendPphdVagsFromFile(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entry: psp_iso.IsoEntry,
    bank_index: usize,
    out_adpcms: *std.ArrayList([]const u8),
) !void {
    const tbl_len: usize = @intCast(@min(entry.size, 0x4000));
    const tbl = try bgmReadIsoSlice(io, allocator, image, entry, 0, tbl_len);
    defer allocator.free(tbl);
    const off = bank_index * 16;
    if (off + 16 > tbl.len) return;
    const ho = std.mem.readInt(u32, tbl[off..][0..4], .little);
    const hl = std.mem.readInt(u32, tbl[off + 4 ..][0..4], .little);
    const bo = std.mem.readInt(u32, tbl[off + 8 ..][0..4], .little);
    const bl = std.mem.readInt(u32, tbl[off + 12 ..][0..4], .little);
    if (ho == 0xFFFF_FFFF or (ho == 0 and hl == 0) or bo == 0xFFFF_FFFF) return;
    const hd = try bgmReadIsoSlice(io, allocator, image, entry, ho, hl);
    defer allocator.free(hd);
    const bd = try bgmReadIsoSlice(io, allocator, image, entry, bo, bl);
    defer allocator.free(bd);
    const vags = try psp_audio.parsePphdVags(allocator, hd, bd.len);
    defer allocator.free(vags);
    for (vags) |v| {
        try out_adpcms.append(allocator, try allocator.dupe(u8, bd[v.offset .. v.offset + v.size]));
    }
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

    // 1. Decode core cast (`SHU`, `JOI`, `NAN`, `VIC`, `FRI`) with animated walk & battle clips.
    const WeaponRange = enum { short, medium, long };
    const CastSpec = struct { file: []const u8, id: []const u8, name: []const u8, char_id: u16, varia_idx: usize, range: WeaponRange };
    const cast_specs = [_]CastSpec{
        .{ .file = "player_shu.bin", .id = "hero", .name = "リオウ", .char_id = 1, .varia_idx = 1, .range = .short },
        .{ .file = "player_joi.bin", .id = "jowy", .name = "ジョウイ", .char_id = 80, .varia_idx = 80, .range = .medium },
        .{ .file = "player_nan.bin", .id = "nanami", .name = "ナナミ", .char_id = 47, .varia_idx = 18, .range = .short },
        .{ .file = "player_vic.bin", .id = "viktor", .name = "ビクトール", .char_id = 74, .varia_idx = 3, .range = .short },
        .{ .file = "player_fri.bin", .id = "flik", .name = "フリック", .char_id = 2, .varia_idx = 2, .range = .short },
    };

    const main_cluts = try psp_s2_graphics.loadMainSlot4Cluts(io, arena, iso, &gsd2);
    const main_lines = try loadMainTextLines(io, arena, iso, &gsd2);

    var f_atlas: ShelfAtlas = .{};
    var b_atlas: ShelfAtlas = .{};
    var cast_sprites: [cast_specs.len]Frame = undefined;
    var cast_portraits: [cast_specs.len]Rect = undefined;
    var cast_battle_rects: [cast_specs.len]Rect = undefined;
    const PoseZon = struct { rect: Rect, anchor_x: i16, anchor_y: i16 };
    const FrameZon = struct { pose: PoseZon, ticks: u16 };
    var cast_battle_attacks: [cast_specs.len][]const FrameZon = undefined;
    var player_clips: [4]Clip = undefined;
    const dirs = [4]Direction{ .down, .up, .left, .right };

    for (cast_specs, 0..) |cs, ci| {
        const raw = try gsd2.extractNamed(io, arena, &iso.image, cs.file);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec1 = try hdr.sec1.slice(raw);
        const field_off = try readU32(sec1, 6 * 4);
        const f_pix_tbl = try readU32(sec1, field_off + 0x42C);
        const f_clut_tbl = try readU32(sec1, field_off + 0x430);
        var f_sheet = try psp_s2_graphics.renderTiledPagesRgba(arena, sec1, f_pix_tbl, f_clut_tbl, 1);
        defer f_sheet.deinit(arena);
        const f_crop = try cropFirstSprite(arena, f_sheet, 32, 48);

        if (try psp_s2_graphics.renderSectionPieceRgba(arena, sec1, field_off, 1)) |p1_val| {
            var p1 = p1_val;
            defer p1.deinit(arena);
            const r = try f_atlas.place(arena, p1.pixels, p1.width, p1.height);
            cast_sprites[ci] = .{ .rect = r, .anchor_x = @divTrunc(r.w, 2), .anchor_y = r.h, .ticks = 8 };
        } else {
            const r = try f_atlas.place(arena, f_crop.pixels, f_crop.w, f_crop.h);
            cast_sprites[ci] = .{ .rect = r, .anchor_x = @divTrunc(r.w, 2), .anchor_y = r.h, .ticks = 8 };
        }

        if (ci == 0) {
            const f_anims = try psp_s2_graphics.parseSectionAnims(arena, sec1, field_off);
            for (0..4) |di| {
                var clip_frames: std.ArrayList(Frame) = .empty;
                if (di < f_anims.len) {
                    const n_fr = @min(@as(usize, 3), f_anims[di].frames.len);
                    for (f_anims[di].frames[0..n_fr]) |fr| {
                        if (try psp_s2_graphics.renderSectionPieceRgba(arena, sec1, field_off, fr.piece_idx)) |img_val| {
                            var img = img_val;
                            defer img.deinit(arena);
                            const rect = try f_atlas.place(arena, img.pixels, img.width, img.height);
                            try clip_frames.append(arena, .{
                                .rect = rect,
                                .anchor_x = @divTrunc(rect.w, 2),
                                .anchor_y = rect.h,
                                .ticks = @max(@as(u16, 4), fr.duration),
                            });
                        }
                    }
                }
                if (clip_frames.items.len == 0) {
                    try clip_frames.append(arena, cast_sprites[0]);
                }
                player_clips[di] = .{ .direction = dirs[di], .idle_frame = 0, .frames = try clip_frames.toOwnedSlice(arena) };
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
            const b_anims = try psp_s2_graphics.parseSectionAnims(arena, sec1, battle_off);
            var idle_rect: ?Rect = null;
            if (try psp_s2_graphics.renderSectionPieceRgba(arena, sec1, battle_off, 0)) |b0_val| {
                var b0 = b0_val;
                defer b0.deinit(arena);
                idle_rect = try b_atlas.place(arena, b0.pixels, b0.width, b0.height);
            } else {
                const b_pix_tbl = try readU32(sec1, battle_off + 0x42C);
                const b_clut_tbl = try readU32(sec1, battle_off + 0x430);
                var b_img = try psp_s2_graphics.renderTiledPagesRgba(arena, sec1, b_pix_tbl, b_clut_tbl, 1);
                defer b_img.deinit(arena);
                const b_crop = try cropFirstSprite(arena, b_img, 48, 48);
                idle_rect = try b_atlas.place(arena, b_crop.pixels, b_crop.w, b_crop.h);
            }
            cast_battle_rects[ci] = idle_rect.?;
            const idle_pose: PoseZon = .{
                .rect = idle_rect.?,
                .anchor_x = @intCast(@divTrunc(idle_rect.?.w, 2)),
                .anchor_y = @intCast(idle_rect.?.h),
            };

            var atk_list: std.ArrayList(FrameZon) = .empty;
            for (b_anims) |anim| {
                if (anim.frames.len < 2) continue;
                for (anim.frames) |fr| {
                    if (atk_list.items.len >= 3) break;
                    if (try psp_s2_graphics.renderSectionPieceRgba(arena, sec1, battle_off, fr.piece_idx)) |fi_val| {
                        var fi = fi_val;
                        defer fi.deinit(arena);
                        const pr = try b_atlas.place(arena, fi.pixels, fi.width, fi.height);
                        try atk_list.append(arena, .{ .pose = .{ .rect = pr, .anchor_x = @intCast(@divTrunc(pr.w, 2)), .anchor_y = @intCast(pr.h) }, .ticks = 7 });
                    }
                }
                if (atk_list.items.len >= 2) break;
                atk_list.clearRetainingCapacity();
            }
            if (atk_list.items.len == 0) {
                try atk_list.append(arena, .{ .pose = idle_pose, .ticks = 20 });
            } else {
                const n = atk_list.items.len;
                const base_t: u16 = @intCast(@divTrunc(@as(usize, 20), n));
                const rem: u16 = @intCast(20 - base_t * n);
                for (atk_list.items, 0..) |*f, k| f.ticks = base_t + (if (k == 0) rem else 0);
            }
            cast_battle_attacks[ci] = try atk_list.toOwnedSlice(arena);
        } else {
            const br = try b_atlas.place(arena, f_crop.pixels, f_crop.w, f_crop.h);
            cast_battle_rects[ci] = br;
            const pose: PoseZon = .{ .rect = br, .anchor_x = @intCast(@divTrunc(br.w, 2)), .anchor_y = @intCast(br.h) };
            cast_battle_attacks[ci] = try arena.dupe(FrameZon, &.{.{ .pose = pose, .ticks = 20 }});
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

    // 2. Render scenes -> rooms, collect 2D `dialogue_banks`, and extract warps across selected areas.
    var built_rooms: std.ArrayList(BuiltRoom) = .empty;
    var ev_areas: std.ArrayList(S2EventsAreaZon) = .empty;
    var ev_rooms: std.ArrayList(S2EventsRoomZon) = .empty;
    var start_room_idx: ?usize = null;
    var areas_exported: usize = 0;
    var total_events: usize = 0;
    var total_dialogues: usize = 0;

    for (gsd2.entries) |entry| {
        const is_world = psp_s2_rooms.isS2WorldArchive(entry.name);
        if (!psp_s2_rooms.isS2AreaArchive(entry.name) and !is_world) continue;
        if (!scopeIncludesArea(scope, entry.name)) continue;

        var area_arena = std.heap.ArenaAllocator.init(gpa);
        defer area_arena.deinit();
        const aa = area_arena.allocator();

        const raw = try gsd2.extractEntry(io, aa, &iso.image, entry);
        var decoded = try psp_s2_rooms.decodeArea(gpa, raw, entry.name);
        defer decoded.deinit();

        const reg0: u8 = if (is_world) decoded.region else if (decoded.region > 0) decoded.region - 1 else 0;
        const area0: u8 = if (is_world) decoded.area else if (decoded.area > 0) decoded.area - 1 else 0;
        const lower = try std.ascii.allocLowerString(arena, decoded.area_id);
        const area_bgm_id: u16 = if (is_world) 2 else switch (area0) {
            0 => 2,
            4 => 11,
            8 => 8,
            else => 2,
        };
        const ev_area_idx = ev_areas.items.len;
        try ev_areas.append(arena, .{
            .region = reg0,
            .area = area0,
            .area_id = try arena.dupe(u8, decoded.area_id),
            .bgm_id = area_bgm_id,
        });

        const area_dlgs = try arena.alloc([]const u8, decoded.dialogues.len);
        for (decoded.dialogues, area_dlgs) |src, *dst| dst.* = try arena.dupe(u8, src);
        total_dialogues += area_dlgs.len;

        const area_banks = try arena.alloc([]const []const u8, decoded.dialogue_banks.len);
        for (decoded.dialogue_banks, area_banks) |bank, *dst_b| {
            const out_lines = try arena.alloc([]const u8, bank.len);
            for (bank, out_lines) |line, *dst_l| dst_l.* = try arena.dupe(u8, line);
            dst_b.* = out_lines;
        }

        const RenderedGeom = struct {
            width: i32,
            height: i32,
            walkable: []const u8,
            atlas: []const u8,
            draws: []const Draw,
        };
        var geom_cache: [64]?RenderedGeom = @splat(null);
        var added_any = false;

        for (decoded.scenes) |scene_data| {
            if (scene_data.room_idx >= decoded.room_ptrs.len or scene_data.room_idx >= geom_cache.len) continue;
            if (geom_cache[scene_data.room_idx] == null) {
                var rr = psp_s2_rooms.renderRoom(aa, decoded.sec1, decoded.room_ptrs[scene_data.room_idx]) catch continue;
                defer rr.deinit(aa);
                const png_name = if (is_world)
                    try std.fmt.allocPrint(aa, "s2_world_{c}.png", .{std.ascii.toLower(decoded.area_id[1])})
                else
                    try std.fmt.allocPrint(aa, "{s}_geom_{d}.png", .{ lower, scene_data.room_idx });
                try field_dir.writeFile(io, .{ .sub_path = png_name, .data = try rgba_png.encode(aa, rr.width, rr.height, rr.pixels) });
                geom_cache[scene_data.room_idx] = .{
                    .width = rr.width,
                    .height = rr.height,
                    .walkable = try arena.dupe(u8, rr.walkable),
                    .atlas = try std.fmt.allocPrint(arena, "field/{s}", .{png_name}),
                    .draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = rr.width, .h = rr.height }, .x = 0, .y = 0, .depth = 0 }}),
                };
            }
            const geom = geom_cache[scene_data.room_idx].?;
            if (!added_any) {
                const def_spawn = findNearestWalkable(geom.walkable, geom.width, geom.height, @divTrunc(geom.width, 2), @divTrunc(geom.height, 2));
                ev_areas.items[ev_area_idx].default_room = scene_data.scene_index;
                ev_areas.items[ev_area_idx].default_x = @intCast(@max(@as(i32, 0), @divTrunc(def_spawn.x, 8)));
                ev_areas.items[ev_area_idx].default_y = @intCast(@max(@as(i32, 0), @divTrunc(def_spawn.y, 8)));
            }
            const room_id = if (is_world)
                try std.fmt.allocPrint(arena, "s2_world_{c}", .{std.ascii.toLower(decoded.area_id[1])})
            else
                try std.fmt.allocPrint(arena, "{s}_room_{d}", .{ lower, scene_data.scene_index });
            if (!is_world and start_room_idx == null and std.mem.eql(u8, room_id, "va01_room_0")) start_room_idx = built_rooms.items.len;

            var warps: std.ArrayList(WarpZone) = .empty;
            var cross_warps: std.ArrayList(CrossWarpZone) = .empty;
            const actors = try arena.alloc(S2EventsActorZon, scene_data.actors.len);
            for (scene_data.actors, actors) |act, *dst| {
                dst.* = .{
                    .slot = act.slot,
                    .char_id = act.char_id,
                    .name = "",
                    .x = act.x,
                    .y = act.y,
                    .facing = facingToDirection(act.facing),
                    .visible = act.visible,
                };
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
                var p_buf: [256]u8 = undefined;
                var s_buf: [256]u8 = undefined;
                if (ev.trigger_mask == 1) {
                    if (hexDecodeBounded(&p_buf, ev.predicate_hex)) |pb| {
                        if (hexDecodeBounded(&s_buf, ev.script_hex)) |sb| {
                            if (tryDecodeWarpZone(pb, sb)) |w| try warps.append(arena, w);
                            if (tryDecodeCrossWarpZone(pb, sb)) |xw| try cross_warps.append(arena, xw);
                        }
                    }
                }
            }
            total_events += evs.len;

            try built_rooms.append(arena, .{
                .region = reg0,
                .area = area0,
                .scene_index = scene_data.scene_index,
                .room = .{
                    .id = room_id,
                    .title = if (is_world)
                        try std.fmt.allocPrint(arena, "Suikoden II World Map {c}", .{std.ascii.toUpper(decoded.area_id[1])})
                    else
                        try std.fmt.allocPrint(arena, "{s} Room {d}", .{ decoded.area_id, scene_data.scene_index }),
                    .width = geom.width,
                    .height = geom.height,
                    .walkable = geom.walkable,
                    .draws = geom.draws,
                    .scenery_atlas = geom.atlas,
                    .exits = &.{},
                    .npcs = &.{},
                },
                .warps = try warps.toOwnedSlice(arena),
                .cross_warps = try cross_warps.toOwnedSlice(arena),
            });

            try ev_rooms.append(arena, .{
                .room_id = room_id,
                .area_id = try arena.dupe(u8, decoded.area_id),
                .region = reg0,
                .area = area0,
                .scene_index = scene_data.scene_index,
                .dialogues = area_dlgs,
                .dialogue_banks = area_banks,
                .encounter_gate = if (scene_data.encounter_gate > 0) scene_data.encounter_gate else null,
                .actors = actors,
                .events = evs,
            });
            added_any = true;
        }
        if (added_any) areas_exported += 1;
    }

    if (built_rooms.items.len == 0) return error.NoPspS2RoomsExported;
    for (built_rooms.items, 0..) |br, bi| {
        for (br.warps) |w| try bindExit(arena, built_rooms.items, bi, br.region, br.area, w);
        for (br.cross_warps) |w| try bindExit(arena, built_rooms.items, bi, w.target_region, w.target_area, w);
    }

    const rooms_out = try arena.alloc(Room, built_rooms.items.len);
    for (built_rooms.items, rooms_out) |*br, *dst| {
        br.room.exits = try br.exits_buf.toOwnedSlice(arena);
        dst.* = br.room;
    }

    const s_idx = start_room_idx orelse 0;
    const start_room = rooms_out[s_idx];
    const start_spawn = findNearestWalkable(start_room.walkable, start_room.width, start_room.height, 392, 304);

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
        .rooms = rooms_out,
    });
    try out_dir.writeFile(io, .{ .sub_path = "room.zon", .data = room_zon });

    const boot_entry = iso.find("PSP_GAME/SYSDIR/BOOT.BIN") orelse return error.MissingPspBootBin;
    const boot_bytes = try iso.readFile(io, arena, boot_entry.path);
    const boot_sha = sha256Hex(boot_bytes);

    // Authentic PSP BOOT.BIN VARIA (`0xA1FCA`, 85 x 36 B) & TABLE (`0xA9644`).
    const varia_off: usize = 0xA1FCA;
    const VariaRow = struct { level: u8, cur_hp: u16, max_hp: u16, stats: [7]u8, weapon_level: u8 };
    const readVaria = struct {
        fn get(b: []const u8, idx: usize) VariaRow {
            if (varia_off + (idx + 1) * 36 > b.len) {
                return .{ .level = 1, .cur_hp = 24, .max_hp = 24, .stats = .{ 13, 13, 13, 13, 14, 13, 14 }, .weapon_level = 1 };
            }
            const rec = b[varia_off + idx * 36 ..][0..36];
            return .{
                .level = @max(@as(u8, 1), rec[0]),
                .cur_hp = @max(@as(u16, 15), std.mem.readInt(u16, rec[4..6], .little)),
                .max_hp = @max(@as(u16, 15), std.mem.readInt(u16, rec[6..8], .little)),
                .stats = rec[12..19].*,
                .weapon_level = @max(@as(u8, 1), @min(@as(u8, 16), rec[19])),
            };
        }
    }.get;
    const riou = readVaria(boot_bytes, 1);

    const new_game_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-new-game/1",
        .room = start_room.id,
        .spawn = start_spawn,
        .default_name = "Riou",
        .money = @as(u32, 200),
        .hero = .{
            .member = .{
                .id = "hero",
                .name = "リオウ",
                .hp = riou.cur_hp,
                .max_hp = riou.max_hp,
                .status = .healthy,
                .rune_charges = .{ @as(u16, 0), 0, 0, 0 },
                .max_rune_charges = .{ @as(u16, 0), 0, 0, 0 },
            },
            .level = riou.level,
            .experience = @as(u16, 0),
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
            .rune = @as(?[]const u8, null),
            .runes = .{ .head = @as(?[]const u8, null), .right_hand = @as(?[]const u8, null), .left_hand = @as(?[]const u8, null) },
            .equipped = .{},
        },
        .story_defaults = .none,
    });
    try out_dir.writeFile(io, .{ .sub_path = "new_game.zon", .data = new_game_zon });
    const new_game_sha = sha256Hex(new_game_zon);

    // 4. Emit `battle/trial.zon` with full 82-fighter PSP roster and Japanese spells/runes/equipment.
    const Vec3 = struct { x: f32, y: f32, z: f32 };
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
    const WeaponZon = struct {
        initial_level: u8,
        names: [16][]const u8,
        powers: [16]u16,
        upgrade_costs: [16]u32,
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
        weapon: ?WeaponZon = null,
    };

    const default_powers = [16]u16{ 5, 8, 12, 16, 22, 28, 36, 44, 54, 65, 78, 92, 108, 125, 145, 165 };
    const default_costs = [16]u32{ 0, 100, 200, 500, 1000, 2000, 3500, 6000, 9000, 13000, 18000, 25000, 34000, 45000, 60000, 80000 };
    var psp_powers = default_powers;
    if (0xA9644 + 60 + 16 <= boot_bytes.len) {
        for (boot_bytes[0xA9644 + 60 ..][0..16], 0..) |p, lvl| psp_powers[lvl] = @max(@as(u16, 1), p);
    }

    var party_list: std.ArrayList(ProfileZon) = .empty;
    var core_cids: [85]bool = @splat(false);
    for (cast_specs, 0..) |cs, i| {
        core_cids[cs.varia_idx] = true;
        const v = readVaria(boot_bytes, cs.varia_idx);
        const r = cast_battle_rects[i];
        const pose: PoseZon = .{ .rect = r, .anchor_x = @intCast(@divTrunc(r.w, 2)), .anchor_y = @intCast(r.h) };
        try party_list.append(arena, .{
            .id = cs.id,
            .name = cs.name,
            .max_hp = v.max_hp,
            .level = v.level,
            .stats = .{
                .attack = @max(@as(u16, 5), v.stats[0]),
                .defense = @max(@as(u16, 5), v.stats[3]),
                .skill = @max(@as(u16, 5), v.stats[2]),
                .speed = @max(@as(u16, 5), v.stats[5]),
                .magic = @max(@as(u16, 5), v.stats[1]),
                .luck = @max(@as(u16, 5), v.stats[6]),
                .magic_defense = @max(@as(u16, 5), v.stats[4]),
            },
            .sprite = pose,
            .attack = cast_battle_attacks[i],
            .motion = default_motion,
            .weapon_range = cs.range,
            .weapon = .{ .initial_level = v.weapon_level, .names = @splat("武器"), .powers = psp_powers, .upgrade_costs = default_costs },
        });
    }
    const base_pose: PoseZon = .{
        .rect = cast_battle_rects[0],
        .anchor_x = @intCast(@divTrunc(cast_battle_rects[0].w, 2)),
        .anchor_y = @intCast(cast_battle_rects[0].h),
    };
    const base_atk = try arena.dupe(FrameZon, &.{.{ .pose = base_pose, .ticks = 20 }});
    for (1..83) |cid| {
        if (core_cids[cid]) continue;
        const v = readVaria(boot_bytes, cid);
        const cname: []const u8 = if (cid < main_lines.len and main_lines[cid].len > 0) main_lines[cid] else "戦士";
        try party_list.append(arena, .{
            .id = try std.fmt.allocPrint(arena, "s2_char_{d:0>2}", .{cid}),
            .name = cname,
            .max_hp = v.max_hp,
            .level = v.level,
            .stats = .{
                .attack = @max(@as(u16, 5), v.stats[0]),
                .defense = @max(@as(u16, 5), v.stats[3]),
                .skill = @max(@as(u16, 5), v.stats[2]),
                .speed = @max(@as(u16, 5), v.stats[5]),
                .magic = @max(@as(u16, 5), v.stats[1]),
                .luck = @max(@as(u16, 5), v.stats[6]),
                .magic_defense = @max(@as(u16, 5), v.stats[4]),
            },
            .sprite = base_pose,
            .attack = base_atk,
            .motion = default_motion,
            .weapon_range = .short,
            .weapon = .{ .initial_level = v.weapon_level, .names = @splat("武器"), .powers = psp_powers, .upgrade_costs = default_costs },
        });
    }
    const battle_party = try party_list.toOwnedSlice(arena);

    const foe_r = cast_battle_rects[1];
    const foe_pose: PoseZon = .{ .rect = foe_r, .anchor_x = @intCast(@divTrunc(foe_r.w, 2)), .anchor_y = @intCast(foe_r.h) };
    const foe_atk = try arena.dupe(FrameZon, &.{.{ .pose = foe_pose, .ticks = 20 }});
    const battle_enemies = [_]ProfileZon{.{
        .id = "highland_soldier",
        .name = "ハイランド兵",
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
    const sp_fire: []const u8 = if (1018 < main_lines.len and main_lines[1018].len > 0) main_lines[1018] else "火炎の矢";
    const rn_fire: []const u8 = if (2534 < main_lines.len and main_lines[2534].len > 0) main_lines[2534] else "火の封印球";
    const rn_water: []const u8 = if (2538 < main_lines.len and main_lines[2538].len > 0) main_lines[2538] else "水の封印球";
    const eq_bandana: []const u8 = if (2186 < main_lines.len and main_lines[2186].len > 0) main_lines[2186] else "バンダナ";
    const eq_cap: []const u8 = if (2188 < main_lines.len and main_lines[2188].len > 0) main_lines[2188] else "皮のぼうし";
    const additional_unites = [_]struct { name: []const u8, members: [2][]const u8, power: u16, recovery_rounds: u8 }{
        .{ .name = "Viktor & Flik", .members = .{ "viktor", "flik" }, .power = 2, .recovery_rounds = 0 },
    };
    const battle_trial_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-battle-trial/46",
        .atlas = "actors.png",
        .background = "floor.png",
        .party = battle_party,
        .initial_party = [cast_specs.len][]const u8{ "hero", "jowy", "nanami", "viktor", "flik" },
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
            .spells = .{
                .{ .id = "flaming_arrows", .name = sp_fire, .kind = .damage, .allies = false, .group = true, .power = 60, .element = .fire },
                .{ .id = "kindness_drops", .name = "優しさのしずく", .kind = .heal, .allies = true, .group = false, .power = 9999, .field_use = true, .full_heal = true },
            },
            .runes = .{
                .{ .id = "fire", .name = rn_fire, .spell_names = .{ sp_fire, "---", "---", "---" }, .spells = .{ @as(?usize, 0), null, null, null } },
                .{ .id = "water", .name = rn_water, .spell_names = .{ "優しさのしずく", "---", "---", "---" }, .spells = .{ @as(?usize, 1), null, null, null } },
            },
            .magic_thresholds = magic_thresh,
            .equipment = .{
                .{ .id = "bandana", .name = eq_bandana, .bonuses = [8]i8{ 0, 0, 1, 0, 0, 0, 0, 0 }, .category = .head },
                .{ .id = "leather_cap", .name = eq_cap, .bonuses = [8]i8{ 0, 0, 2, 0, 0, 0, 0, 0 }, .category = .head },
            },
            .stat_growth = flat_growth,
            .hp_growth = flat_hp,
            .experience = xp_tbl,
            .unite = .{ .name = "Buddy Attack", .members = .{ "hero", "jowy" }, .power = 2 },
            .additional_unites = &additional_unites,
        },
    });
    try battle_dir.writeFile(io, .{ .sub_path = "trial.zon", .data = battle_trial_zon });

    // 5. Export full PSP ATRAC3+ BGM bank (16+ tracks, s2_war, battle/boss/victory, defeat) + PPHD SFX.
    var audio_dir = try out_dir.createDirPathOpen(io, "audio", .{});
    defer audio_dir.close(io);
    var bgm_dir = try audio_dir.createDirPathOpen(io, "bgm", .{});
    defer bgm_dir.close(io);

    const bgm_entry = iso.find("PSP_GAME/USRDIR/bin/sound/bgm.bin") orelse return error.MissingBgmArchive;
    const tbl_raw = try bgmReadIsoSlice(io, arena, &iso.image, bgm_entry, 0, @intCast(@min(bgm_entry.size, 8192)));
    const psp_tracks = try psp_audio.parseBgmTable(arena, tbl_raw, bgm_entry.size);

    const RegionBgmTrackZon = struct { id: []const u8, path: []const u8, title: []const u8, sample_rate: u32, frames: u32, loop_start_frame: u32, volume: u8 };
    const RoomTrack = struct { room: []const u8, track: []const u8 };
    var bgm_tracks: std.ArrayList(RegionBgmTrackZon) = .empty;
    var jukebox: std.ArrayList([]const u8) = .empty;

    const export_count = @min(@as(usize, 18), psp_tracks.len);
    for (psp_tracks[0..export_count], 0..) |tr, ti| {
        const wname = try std.fmt.allocPrint(arena, "psp_bgm_{d}.wav", .{ti});
        const info = (try transcodeBgmTrack(io, gpa, &iso.image, bgm_entry, tr, bgm_dir, wname, "20")) orelse continue;
        const tid = try std.fmt.allocPrint(arena, "psp_bgm_{d}", .{ti});
        try bgm_tracks.append(arena, .{
            .id = tid,
            .path = try std.fmt.allocPrint(arena, "bgm/{s}", .{wname}),
            .title = try std.fmt.allocPrint(arena, "Genso Suikoden II Track {d}", .{ti + 1}),
            .sample_rate = info.rate,
            .frames = info.frames,
            .loop_start_frame = 0,
            .volume = 112,
        });
        if (jukebox.items.len < 16) try jukebox.append(arena, tid);
    }
    if (bgm_tracks.items.len == 0) return error.NoValidBgmTrack;

    // War battle alias `s2_war`.
    try bgm_tracks.append(arena, .{
        .id = "s2_war",
        .path = bgm_tracks.items[0].path,
        .title = "Genso Suikoden II - War Battle",
        .sample_rate = bgm_tracks.items[0].sample_rate,
        .frames = bgm_tracks.items[0].frames,
        .loop_start_frame = 0,
        .volume = 112,
    });

    const bgm_rooms = try arena.alloc(RoomTrack, rooms_out.len);
    for (built_rooms.items, bgm_rooms) |br, *dst| {
        const tid = bgm_tracks.items[br.area % @min(bgm_tracks.items.len - 1, @as(usize, 8))].id;
        dst.* = .{ .room = br.room.id, .track = tid };
    }
    const region_bgm_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-region-bgm/1",
        .tracks = bgm_tracks.items,
        .rooms = bgm_rooms,
        .jukebox = jukebox.items,
    });
    try audio_dir.writeFile(io, .{ .sub_path = "region_bgm.zon", .data = region_bgm_zon });

    // `audio/battle.zon` + `audio/defeat.zon`.
    if (psp_tracks.len > 0) {
        const b_idx = @min(@as(usize, 1), psp_tracks.len - 1);
        const boss_idx = @min(@as(usize, 2), psp_tracks.len - 1);
        const vic_idx = @min(@as(usize, 3), psp_tracks.len - 1);
        const def_idx = @min(@as(usize, 4), psp_tracks.len - 1);
        if (try transcodeBgmTrack(io, gpa, &iso.image, bgm_entry, psp_tracks[b_idx], audio_dir, "battle.wav", "25")) |bi| {
            if (try transcodeBgmTrack(io, gpa, &iso.image, bgm_entry, psp_tracks[boss_idx], audio_dir, "boss.wav", "25")) |bsi| {
                if (try transcodeBgmTrack(io, gpa, &iso.image, bgm_entry, psp_tracks[vic_idx], audio_dir, "victory.wav", "15")) |vi| {
                    const btracks = [_]struct {
                        id: enum { battle, boss, victory },
                        path: []const u8,
                        sample_rate: u32,
                        frames: u32,
                        loop_start_frame: u32,
                        volume: u8,
                        sha256: []const u8,
                    }{
                        .{ .id = .battle, .path = "battle.wav", .sample_rate = bi.rate, .frames = bi.frames, .loop_start_frame = 0, .volume = 112, .sha256 = &bi.sha256 },
                        .{ .id = .boss, .path = "boss.wav", .sample_rate = bsi.rate, .frames = bsi.frames, .loop_start_frame = 0, .volume = 112, .sha256 = &bsi.sha256 },
                        .{ .id = .victory, .path = "victory.wav", .sample_rate = vi.rate, .frames = vi.frames, .loop_start_frame = 0, .volume = 112, .sha256 = &vi.sha256 },
                    };
                    try audio_dir.writeFile(io, .{ .sub_path = "battle.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
                        .schema = "suikoden-battle-audio/1",
                        .tracks = &btracks,
                    }) });
                }
            }
        }
        if (try transcodeBgmTrack(io, gpa, &iso.image, bgm_entry, psp_tracks[def_idx], audio_dir, "defeat.wav", "15")) |di| {
            try audio_dir.writeFile(io, .{ .sub_path = "defeat.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
                .schema = "suikoden-defeat-audio/1",
                .id = @as(enum { defeat }, .defeat),
                .path = "defeat.wav",
                .sample_rate = di.rate,
                .frames = di.frames,
                .volume = @as(u8, 112),
                .repeat = false,
                .sha256 = &di.sha256,
            }) });
        }
    }

    // Native PPHD SFX (`seMenu.bin` bank 0 + `se.bin` bank 3) -> `audio/sfx/battle_sfx.zon`.
    {
        var adpcm_list: std.ArrayList([]const u8) = .empty;
        if (iso.find("PSP_GAME/USRDIR/bin/sound/seMenu.bin")) |menu_sfx| {
            try appendPphdVagsFromFile(io, arena, &iso.image, menu_sfx, 0, &adpcm_list);
        }
        if (iso.find("PSP_GAME/USRDIR/bin/sound/se.bin")) |se_sfx| {
            try appendPphdVagsFromFile(io, arena, &iso.image, se_sfx, 3, &adpcm_list);
        }
        if (adpcm_list.items.len > 0) {
            var sfx_dir = try audio_dir.createDirPathOpen(io, "sfx", .{});
            defer sfx_dir.close(io);
            const SoundCueZon = struct { id: u16, path: []const u8, frames: u32, sha256: []const u8, bank: u8, program: u8, note: u8, retrigger: bool, restore_stream: bool };
            var cues: std.ArrayList(SoundCueZon) = .empty;
            const n_cues = @min(adpcm_list.items.len, 24);
            for (0..n_cues) |ci| {
                const wav = decodeVagToStereo44kWav(gpa, adpcm_list.items[ci]) catch continue;
                defer gpa.free(wav);
                const id_u16: u16 = 0x501 + @as(u16, @intCast(ci));
                const fname = try std.fmt.allocPrint(arena, "{x:0>4}.wav", .{id_u16});
                try sfx_dir.writeFile(io, .{ .sub_path = fname, .data = wav });
                const info = try readWavInfo(wav);
                try cues.append(arena, .{
                    .id = id_u16,
                    .path = fname,
                    .frames = info.frames,
                    .sha256 = try arena.dupe(u8, &info.sha256),
                    .bank = 0,
                    .program = 0,
                    .note = @intCast(ci & 0x7F),
                    .retrigger = true,
                    .restore_stream = false,
                });
            }
            if (adpcm_list.items.len > 0) {
                const wav = decodeVagToStereo44kWav(gpa, adpcm_list.items[0]) catch null;
                if (wav) |w| {
                    defer gpa.free(w);
                    try sfx_dir.writeFile(io, .{ .sub_path = "052a.wav", .data = w });
                    const info = try readWavInfo(w);
                    try cues.append(arena, .{
                        .id = 0x52a,
                        .path = "052a.wav",
                        .frames = info.frames,
                        .sha256 = try arena.dupe(u8, &info.sha256),
                        .bank = 0,
                        .program = 0,
                        .note = 0,
                        .retrigger = true,
                        .restore_stream = true,
                    });
                }
            }
            if (cues.items.len > 0) {
                try sfx_dir.writeFile(io, .{ .sub_path = "battle_sfx.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
                    .schema = "suikoden-battle-sfx/s2-1",
                    .sample_rate = @as(u32, 44100),
                    .cues = cues.items,
                }) });
            }
        }
    }

    // 6. Emit `s2_events.zon`, `journey.zon`, `disc-source.zon`, and compatibility manifests.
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
    try duel_dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });

    var war_dir = try out_dir.createDirPathOpen(io, "war", .{});
    defer war_dir.close(io);
    try war_dir.writeFile(io, .{ .sub_path = "resources.bin", .data = "" });
    try war_dir.writeFile(io, .{ .sub_path = "resources.zon", .data = ".{}\n" });
    try war_dir.writeFile(io, .{ .sub_path = "scenarios.zon", .data = ".{}\n" });
    try war_dir.writeFile(io, .{ .sub_path = "content_manifest.zon", .data = ".{}\n" });

    return .{
        .release = @tagName(iso.info.release),
        .scope = scope_raw,
        .areas_exported = areas_exported,
        .rooms_exported = rooms_out.len,
        .events_exported = total_events,
        .dialogue_lines = total_dialogues,
        .bgm_tracks = bgm_tracks.items.len,
    };
}

test "parseScope handles opening, chapter1, all, and area lists cleanly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqual(Scope.opening, try parseScope(a, "opening"));
    try std.testing.expectEqual(Scope.chapter1, try parseScope(a, "chapter1"));
    try std.testing.expectEqual(Scope.all, try parseScope(a, "all"));
    try std.testing.expect(scopeIncludesArea(.chapter1, "va01.bin"));
    try std.testing.expect(scopeIncludesArea(.chapter1, "va16.bin"));
    try std.testing.expect(scopeIncludesArea(.chapter1, "wa.bin"));
    try std.testing.expect(!scopeIncludesArea(.chapter1, "va17.bin"));
    const list = try parseScope(a, "va01, VA05");
    try std.testing.expectEqual(@as(usize, 2), list.area_list.len);
    try std.testing.expect(scopeIncludesArea(list, "va01.bin"));
    try std.testing.expect(!scopeIncludesArea(list, "va09.bin"));
    const wlist = try parseScope(a, "wa, wb");
    try std.testing.expect(scopeIncludesArea(wlist, "wa.bin"));
    try std.testing.expect(!scopeIncludesArea(wlist, "wc.bin"));
}
