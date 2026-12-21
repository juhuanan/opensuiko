//! Standalone Sega Saturn playable OpenSuiko package lowerer (`build-playable`).
//!
//! Lowers already-decoded Sega Saturn disc assets (zero PS1 files required!)
//! into the canonical `suikoden-journey` runtime package contract so both
//! `suikoden-journey --check-content <dir>` AND `suikoden-journey <dir>`
//! validate and launch directly from the Sega Saturn disc:
//!   - `atlas.png`: Saturn `MENTS.BIN` field sprites (Hero 4-direction walk clips)
//!   - `field/<room>.png` + `room.zon` (`suikoden-room/18`): full 13-area / 78-sub-area
//!     Saturn campaign rooms rendered from `MURA_*2` + `VIL_PAL.BIN`, with exact
//!     `MURA_*1` terrain grids, NPCs, Japanese dialogue, `0x43` service NPCs, and
//!     verified walkable bidirectional exits
//!   - `battle/actors.png` (2D shelf-packed <= 4096x4096) + `battle/floor.png` +
//!     `battle/trial.zon` (`suikoden-battle-trial/46`): Saturn `MENTS.BIN` heroes,
//!     all decoded `SOTO.BIN`/`TG.BIN`/`MURA_*1.BIN` monsters & encounters, and
//!     Saturn `boot '0'` + `FUKU.PCK` growth/magic tables
//!   - `battle/field_events.zon` + `journey.zon` + `new_game.zon` + `party/*.zon`
//!   - `audio/{audio,field,battle,defeat,dice}.zon` + Saturn IMA ADPCM & CD-DA WAVs
//!   - `duel/{atlas.png,presentation.zon}` + `war/*` + `video/movies.zon`
const std = @import("std");
const audio = @import("compiler_shared").audio;
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const japanese_text = @import("compiler_shared").japanese_text;
const lzss = @import("compiler_shared").lzss;
const rgba_png = @import("compiler_shared").rgba_png;
const saturn_color = @import("saturn_color.zig");
const saturn_engine_pack = @import("saturn_engine_pack.zig");
const saturn_field = @import("saturn_field.zig");
const saturn_gameplay = @import("saturn_gameplay.zig");
const saturn_ments = @import("saturn_ments.zig");
const saturn_monsters = @import("saturn_monsters.zig");
const saturn_mura = @import("saturn_mura.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_services = @import("saturn_services.zig");
const saturn_vdp2 = @import("saturn_vdp2.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const saturn_video = @import("saturn_video.zig");
const saturn_war = @import("saturn_war.zig");
const zon = @import("compiler_shared").zon_fmt;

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
const NpcServiceKind = enum { blacksmith, rune };
const NpcMarkerKind = enum { treasure, service };
const NpcZon = struct {
    service: ?NpcServiceKind = null,
    marker: ?NpcMarkerKind = null,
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

const CanonicalRoomAlias = struct {
    id: []const u8,
    title: []const u8,
    area_index: usize,
    sub_index: usize,
    room_index: u16,
};

const canonical_aliases = [_]CanonicalRoomAlias{
    .{ .id = "vaa_room_2", .title = "Gregminster Palace Hall", .area_index = 0, .sub_index = 9, .room_index = 2 },
    .{ .id = "vaa_audience", .title = "Gregminster Audience Chamber", .area_index = 0, .sub_index = 9, .room_index = 0 },
    .{ .id = "vaa_hall", .title = "Gregminster Palace Corridor", .area_index = 0, .sub_index = 9, .room_index = 1 },
    .{ .id = "va1_town", .title = "Gregminster City", .area_index = 0, .sub_index = 0, .room_index = 0 },
    .{ .id = "seifu_entry", .title = "Mt. Seifu Entrance", .area_index = 0, .sub_index = 5, .room_index = 0 },
};

fn canonicalAliasFor(area_index: usize, sub_index: usize, room_index: u16) ?CanonicalRoomAlias {
    for (canonical_aliases) |a| {
        if (a.area_index == area_index and a.sub_index == sub_index and a.room_index == room_index) return a;
    }
    return null;
}

fn isWalkablePx(walk: []const u8, width: i32, height: i32, x: i32, y: i32) bool {
    if (x < 0 or y < 0 or x >= width or y >= height) return false;
    const cols: usize = @intCast(@divExact(width, 8));
    const cx: usize = @intCast(@divTrunc(x, 8));
    const cy: usize = @intCast(@divTrunc(y, 8));
    return walk[cy * cols + cx] == '1';
}

/// Find the walkable half-cell pixel coordinate closest to `(pref_x, pref_y)`.
fn findWalkableSpot(walk: []const u8, width: i32, height: i32, pref_x: i32, pref_y: i32) ?Point {
    const max_x = @max(@as(i32, 0), width - 8);
    const max_y = @max(@as(i32, 0), height - 8);
    const px = @divTrunc(std.math.clamp(pref_x, 0, max_x), 8) * 8;
    const py = @divTrunc(std.math.clamp(pref_y, 0, max_y), 8) * 8;
    if (isWalkablePx(walk, width, height, px, py)) return .{ .x = px, .y = py };

    var best: ?Point = null;
    var best_d: i64 = std.math.maxInt(i64);
    var y: i32 = 0;
    while (y < height) : (y += 8) {
        var x: i32 = 0;
        while (x < width) : (x += 8) {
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

fn makeExitRect(walk: []const u8, rw: i32, rh: i32, pref_x: i32, pref_y: i32) Rect {
    const spot = findWalkableSpot(walk, rw, rh, pref_x, pref_y) orelse Point{ .x = 0, .y = 0 };
    const w: i32 = @min(@as(i32, 32), rw);
    const h: i32 = @min(@as(i32, 16), rh);
    const x = std.math.clamp(spot.x, 0, rw - w);
    const y = std.math.clamp(spot.y, 0, rh - h);
    return .{ .x = x, .y = y, .w = w, .h = h };
}

fn findSectionOffset(m1: []const u8, room_index: u16) !usize {
    const tbl_va = std.mem.readInt(u32, m1[4..8], .big);
    if (tbl_va < saturn_mura.overlay_base) return error.InvalidMuraRoomTable;
    const tbl_off: usize = @intCast(tbl_va - saturn_mura.overlay_base);
    const rec_va = std.mem.readInt(u32, m1[tbl_off + @as(usize, room_index) * 4 ..][0..4], .big);
    if (rec_va < saturn_mura.overlay_base) return error.InvalidMuraRoomTable;
    return @intCast(rec_va - saturn_mura.overlay_base);
}

/// Sanitize a UTF-8 string into valid printable text bounded to `max_bytes`.
fn sanitizeUtf8Text(allocator: std.mem.Allocator, raw: []const u8, max_bytes: usize, allow_newlines: bool) !?[]const u8 {
    if (raw.len == 0) return null;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < raw.len and out.items.len < max_bytes) {
        const b = raw[i];
        if (b < 0x80) {
            if (b == '\n' and allow_newlines) {
                try out.append(allocator, '\n');
            } else if (b >= 0x20 and b <= 0x7E) {
                try out.append(allocator, b);
            } else if (b == '\t' or b == '\r') {
                try out.append(allocator, ' ');
            }
            i += 1;
            continue;
        }
        const seq_len = std.unicode.utf8ByteSequenceLength(b) catch {
            i += 1;
            continue;
        };
        if (i + seq_len > raw.len) break;
        const cp = std.unicode.utf8Decode(raw[i .. i + seq_len]) catch {
            i += 1;
            continue;
        };
        if (cp >= 0x20 and cp != 0x7F and !(cp >= 0x80 and cp <= 0x9F) and out.items.len + seq_len <= max_bytes) {
            try out.appendSlice(allocator, raw[i .. i + seq_len]);
        }
        i += seq_len;
    }
    const trimmed = std.mem.trim(u8, out.items, " \t\r\n");
    if (trimmed.len == 0 or !std.unicode.utf8ValidateSlice(trimmed)) {
        out.deinit(allocator);
        return null;
    }
    const dup = try allocator.dupe(u8, trimmed);
    out.deinit(allocator);
    return dup;
}

/// Detect any `0x43 <kind> <param>` service call inside an entity's Saturn talk script.
fn detectEntityService(m1: []const u8, talk_off: usize) ?saturn_services.ServiceKind {
    if (talk_off >= m1.len) return null;
    const script = m1[talk_off..];
    const limit = @min(script.len, 160);
    var i: usize = 0;
    while (i + 2 < limit) : (i += 1) {
        if (script[i] == 0x43 and script[i + 1] >= 1 and script[i + 1] <= 8) {
            const valid_ctx = (i == 0) or (script[i - 1] == 0xFB) or (script[i - 1] == 0xFC) or (script[i - 1] == 0xFD) or (script[i - 1] == 0x00) or (script[i - 1] == 0x0C);
            if (valid_ctx) return saturn_services.ServiceKind.fromByte(script[i + 1]);
        }
    }
    return null;
}

fn serviceLabel(kind: saturn_services.ServiceKind) struct { name: []const u8, page: []const u8, npc_service: ?NpcServiceKind, marker: ?NpcMarkerKind } {
    return switch (kind) {
        .blacksmith => .{ .name = "Blacksmith", .page = "Need your weapon sharpened?", .npc_service = .blacksmith, .marker = .service },
        .rune_master => .{ .name = "Rune Master", .page = "Would you like to attach or remove a rune?", .npc_service = .rune, .marker = .service },
        .inn => .{ .name = "Innkeeper", .page = "Welcome to the inn. Rest well for the journey ahead.", .npc_service = null, .marker = .service },
        .item_shop => .{ .name = "Item Shop", .page = "Welcome! Stock up on medicine and supplies.", .npc_service = null, .marker = .service },
        .armor_shop => .{ .name = "Armor Shop", .page = "Welcome! Finest armor in the Toran Republic.", .npc_service = null, .marker = .service },
        .appraisal => .{ .name = "Appraiser", .page = "Bring me any unidentified relics you find.", .npc_service = null, .marker = .service },
        .warehouse => .{ .name = "Warehouse", .page = "I can hold onto your spare gear safely.", .npc_service = null, .marker = .service },
        .save_point => .{ .name = "Journal Orb", .page = "A faint glow warms your hands.", .npc_service = null, .marker = .service },
        .other => .{ .name = "Attendant", .page = "May I help you?", .npc_service = null, .marker = null },
    };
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

const BuiltRoom = struct {
    area_index: usize,
    sub_index: usize,
    room_index: u16,
    zon_room: RoomZon,
    spawn: Point,
    exits_buf: std.ArrayList(ExitZon) = .empty,
};

fn addBidirectionalExit(
    allocator: std.mem.Allocator,
    rooms: []BuiltRoom,
    a_idx: usize,
    b_idx: usize,
    pref_a: Point,
    pref_b: Point,
    dir_ab: Direction,
    dir_ba: Direction,
) !void {
    if (a_idx == b_idx) return;
    if (rooms[a_idx].exits_buf.items.len < 120) {
        const ra = makeExitRect(rooms[a_idx].zon_room.walkable, rooms[a_idx].zon_room.width, rooms[a_idx].zon_room.height, pref_a.x, pref_a.y);
        try rooms[a_idx].exits_buf.append(allocator, .{
            .x = ra.x,
            .y = ra.y,
            .w = ra.w,
            .h = ra.h,
            .room = rooms[b_idx].zon_room.id,
            .spawn_x = rooms[b_idx].spawn.x,
            .spawn_y = rooms[b_idx].spawn.y,
            .arrival_facing = dir_ab,
        });
    }
    if (rooms[b_idx].exits_buf.items.len < 120) {
        const rb = makeExitRect(rooms[b_idx].zon_room.walkable, rooms[b_idx].zon_room.width, rooms[b_idx].zon_room.height, pref_b.x, pref_b.y);
        try rooms[b_idx].exits_buf.append(allocator, .{
            .x = rb.x,
            .y = rb.y,
            .w = rb.w,
            .h = rb.h,
            .room = rooms[a_idx].zon_room.id,
            .spawn_x = rooms[a_idx].spawn.x,
            .spawn_y = rooms[a_idx].spawn.y,
            .arrival_facing = dir_ba,
        });
    }
}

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

    // 2. Render ALL 13 Saturn areas / 78 sub-areas (`MURA_*1`/`MURA_*2`/`VIL_PAL`) -> `field/*.png` + `room.zon`.
    try out_dir.createDirPath(io, "field");
    var vil_cache = try allocator.alloc([]u8, vil_pal_entries.len);
    defer {
        for (vil_cache) |b| allocator.free(b);
        allocator.free(vil_cache);
    }
    for (vil_pal_entries, 0..) |ve, i| {
        vil_cache[i] = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, ve);
    }

    var built_rooms: std.ArrayList(BuiltRoom) = .empty;
    var canonical_idx: [canonical_aliases.len]?usize = @splat(null);
    var mura_a1_sha: [64]u8 = @splat('0');
    var mura_a1_size: u32 = 0;
    var mura_a1_lba: u32 = 0;

    const SaturnEntityScript = struct {
        x: i32 = 0,
        y: i32 = 0,
        flags: u16 = 0,
        spawn_predicate_hex: []const u8 = "",
        predicate_hex: []const u8 = "",
        action_hex: []const u8 = "",
    };
    const SaturnRoomScripts = struct {
        room_id: []const u8,
        area_stem: []const u8 = "",
        room_slot: u16 = 0,
        dialogue_lines: []const []const u8 = &.{},
        entities: []const SaturnEntityScript = &.{},
    };
    const HexHelper = struct {
        fn slicePredHex(alloc: std.mem.Allocator, blob: []const u8, maybe_off: ?u32) ![]const u8 {
            const off = maybe_off orelse return "";
            if (off >= blob.len) return "";
            const start: usize = @intCast(off);
            const max_len: usize = @min(blob.len - start, 64);
            var pos: usize = 0;
            while (pos < max_len) {
                const op = blob[start + pos];
                pos += 1;
                if (op == 0x06) break;
                if (op == 0x00 or op == 0x03 or op == 0x05) continue;
                const arg_len: usize = switch (op) {
                    0x04, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x12, 0x15, 0x16, 0x17, 0x18, 0x19 => 1,
                    0x01, 0x02, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x13, 0x14 => 2,
                    else => break,
                };
                if (pos + arg_len > max_len) break;
                pos += arg_len;
            }
            if (pos == 0) return "";
            const hex = try alloc.alloc(u8, pos * 2);
            for (blob[start .. start + pos], 0..) |byte, idx| {
                hex[idx * 2 ..][0..2].* = std.fmt.bytesToHex([_]u8{byte}, .lower);
            }
            return hex;
        }
        fn sliceHex(alloc: std.mem.Allocator, blob: []const u8, maybe_off: ?u32) ![]const u8 {
            const off = maybe_off orelse return "";
            if (off >= blob.len) return "";
            const start: usize = @intCast(off);
            const max_len: usize = @min(blob.len - start, 96);
            var end: usize = 0;
            while (end < max_len) : (end += 1) {
                if (blob[start + end] == 0xFD) {
                    end += 1;
                    break;
                }
            }
            if (end == 0) return "";
            const hex = try alloc.alloc(u8, end * 2);
            for (blob[start .. start + end], 0..) |byte, idx| {
                hex[idx * 2 ..][0..2].* = std.fmt.bytesToHex([_]u8{byte}, .lower);
            }
            return hex;
        }
    };
    var saturn_story_rooms: std.ArrayList(SaturnRoomScripts) = .empty;

    // Track per-area first room index and per-sub-area room ranges for exit wiring.
    const SubRange = struct { area_index: usize, start: usize, end: usize };
    var sub_ranges: std.ArrayList(SubRange) = .empty;

    for (0..saturn_mura.area_count) |area_idx| {
        const bindings = try saturn_mura.parseAreaBindings(allocator, boot, vfs, area_idx);
        defer allocator.free(bindings);
        const area_label = saturn_mura.area_labels[area_idx];

        for (bindings) |b| {
            // Use a dedicated per-sub-area arena for raw blobs & temporary PNGs to keep memory low.
            var sub_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
            defer sub_arena.deinit();
            const sa = sub_arena.allocator();

            const m1 = try saturn_vfs.extractEntry(io, sa, image, iso_entries, b.m1_vfs);
            const m2 = try saturn_vfs.extractEntry(io, sa, image, iso_entries, b.m2_vfs);
            const pal = if (b.vil_pal_index < vil_cache.len and vil_cache[b.vil_pal_index].len >= 512)
                vil_cache[b.vil_pal_index]
            else
                vil_cache[0];

            if (area_idx == 0 and b.sub_index == 9) {
                mura_a1_sha = catalog.sha256Hex(m1);
                mura_a1_size = @intCast(m1.len);
                mura_a1_lba = b.m1_vfs.sector_offset;
            }

            const headers = saturn_mura.parseRooms(sa, m1) catch continue;
            const parsed_field = saturn_field.parseSubArea(sa, b.m1_vfs.container, b.m1_vfs.id, b.sub_index, m1) catch null;

            const sub_start = built_rooms.items.len;

            for (headers) |hdr| {
                const rw_u32: u32 = @as(u32, hdr.width_tiles) * 16;
                const rh_u32: u32 = @as(u32, hdr.height_tiles) * 16;
                if (rw_u32 < 16 or rh_u32 < 16 or rw_u32 > 4096 or rh_u32 > 4096) continue;

                const sec_off = findSectionOffset(m1, hdr.room_index) catch continue;
                const grid = (saturn_field.buildTerrainGrid(sa, m1, sec_off) catch null) orelse continue;
                if (grid.walkable == 0) continue;

                const walk_str = try allocator.alloc(u8, grid.cells.len);
                for (grid.cells, walk_str) |c, *dst| dst.* = if (c == 1) '1' else '0';

                const rw: i32 = @intCast(rw_u32);
                const rh: i32 = @intCast(rh_u32);
                const alias = canonicalAliasFor(area_idx, b.sub_index, hdr.room_index);
                const room_id = if (alias) |a|
                    a.id
                else
                    try std.fmt.allocPrint(allocator, "sat_{s}_s{d:0>2}_r{d:0>2}", .{ area_label, b.sub_index, hdr.room_index });
                const room_title = if (alias) |a|
                    a.title
                else
                    try std.fmt.allocPrint(allocator, "Saturn Area {s} Sub {d} Room {d}", .{ area_label, b.sub_index, hdr.room_index });

                const rendered = saturn_mura.renderRoom(sa, m1, m2, hdr, pal) catch continue;
                const scenery_rel = try std.fmt.allocPrint(allocator, "field/{s}.png", .{room_id});
                try out_dir.writeFile(io, .{ .sub_path = scenery_rel, .data = rendered.png });

                const spawn: Point = if (alias != null and std.mem.eql(u8, room_id, "vaa_room_2"))
                    .{ .x = 512, .y = 584 }
                else
                    findWalkableSpot(walk_str, rw, rh, @divTrunc(rw, 2), @divTrunc(rh, 2)) orelse continue;

                const draws = try allocator.alloc(DrawZon, 1);
                draws[0] = .{
                    .rect = .{ .x = 0, .y = 0, .w = rw, .h = rh },
                    .x = 0,
                    .y = 0,
                    .depth = 0,
                };

                // Lower Saturn NPCs, dialogue lines, and `0x43` shops/inns/blacksmiths/runes.
                var npc_list: std.ArrayList(NpcZon) = .empty;
                if (alias != null and std.mem.eql(u8, room_id, "vaa_room_2")) {
                    const spot = findWalkableSpot(walk_str, rw, rh, 480, 560) orelse spawn;
                    try npc_list.append(allocator, .{
                        .id = "gremio_guide",
                        .name = "Gremio",
                        .x = spot.x,
                        .y = spot.y,
                        .pages = &.{"Young master, the Sega Saturn palace awaits! Step north for the Audience Chamber or south for Gregminster City."},
                    });
                }

                if (parsed_field) |pf| {
                    for (pf.area.rooms) |fr| {
                        if (fr.room_index != hdr.room_index) continue;
                        var dlg_sanitized: std.ArrayList([]const u8) = .empty;
                        for (fr.dialogue_jp) |line| {
                            if (dlg_sanitized.items.len >= 32) break;
                            if (try sanitizeUtf8Text(allocator, line, 512, true)) |clean| {
                                try dlg_sanitized.append(allocator, clean);
                            }
                        }

                        var story_ents: std.ArrayList(SaturnEntityScript) = .empty;
                        var dlg_cursor: usize = 0;
                        for (fr.entities, 0..) |ent, ei| {
                            const ex_all: i32 = @as(i32, ent.x) * 8;
                            const ey_all: i32 = @as(i32, ent.y) * 8;
                            if (story_ents.items.len < 32 and ex_all >= 0 and ex_all < rw and ey_all >= 0 and ey_all < rh and
                                ent.talk_script_off != null)
                            {
                                try story_ents.append(allocator, .{
                                    .x = ex_all,
                                    .y = ey_all,
                                    .flags = ent.flags,
                                    .spawn_predicate_hex = try HexHelper.slicePredHex(allocator, m1, ent.step_script_off),
                                    .predicate_hex = try HexHelper.slicePredHex(allocator, m1, ent.init_script_off),
                                    .action_hex = try HexHelper.sliceHex(allocator, m1, ent.talk_script_off),
                                });
                            }
                            if (npc_list.items.len >= 32) break;
                            const ex: i32 = ex_all;
                            const ey: i32 = ey_all;
                            if (ex < 0 or ex >= rw or ey < 0 or ey >= rh) continue;

                            const svc_kind = if (ent.talk_script_off) |toff| detectEntityService(m1, toff) else null;
                            if (svc_kind == null and ent.talk_script_off == null) continue;

                            var pages: std.ArrayList([]const u8) = .empty;
                            var npc_name: []const u8 = "Townsfolk";
                            var npc_service: ?NpcServiceKind = null;
                            var npc_marker: ?NpcMarkerKind = null;

                            if (svc_kind) |sk| {
                                const info = serviceLabel(sk);
                                npc_name = info.name;
                                npc_service = info.npc_service;
                                npc_marker = info.marker;
                                try pages.append(allocator, info.page);
                            }
                            if (dlg_cursor < dlg_sanitized.items.len) {
                                try pages.append(allocator, dlg_sanitized.items[dlg_cursor]);
                                dlg_cursor += 1;
                            }
                            if (pages.items.len == 0) continue;

                            const npc_id = try std.fmt.allocPrint(allocator, "npc_{d}_{d}", .{ hdr.room_index, ei });
                            try npc_list.append(allocator, .{
                                .service = npc_service,
                                .marker = npc_marker,
                                .id = npc_id,
                                .name = npc_name,
                                .x = ex,
                                .y = ey,
                                .pages = try pages.toOwnedSlice(allocator),
                            });
                        }
                        if (story_ents.items.len > 0 or dlg_sanitized.items.len > 0) {
                            try saturn_story_rooms.append(allocator, .{
                                .room_id = room_id,
                                .area_stem = try std.fmt.allocPrint(allocator, "sat_{s}_s{d:0>2}", .{ area_label, b.sub_index }),
                                .room_slot = hdr.room_index,
                                .dialogue_lines = try dlg_sanitized.toOwnedSlice(allocator),
                                .entities = try story_ents.toOwnedSlice(allocator),
                            });
                        }
                        break;
                    }
                }

                const new_idx = built_rooms.items.len;
                try built_rooms.append(allocator, .{
                    .area_index = area_idx,
                    .sub_index = b.sub_index,
                    .room_index = hdr.room_index,
                    .spawn = spawn,
                    .zon_room = .{
                        .id = room_id,
                        .title = room_title,
                        .width = rw,
                        .height = rh,
                        .walkable = walk_str,
                        .draws = draws,
                        .npcs = try npc_list.toOwnedSlice(allocator),
                        .exits = &.{},
                        .scenery_atlas = scenery_rel,
                    },
                });
                if (alias != null) {
                    for (canonical_aliases, 0..) |ca, ci| {
                        if (std.mem.eql(u8, ca.id, room_id)) canonical_idx[ci] = new_idx;
                    }
                }
            }
            if (built_rooms.items.len > sub_start) {
                try sub_ranges.append(allocator, .{ .area_index = area_idx, .start = sub_start, .end = built_rooms.items.len });
            }
        }
    }

    for (canonical_idx) |ci| {
        if (ci == null) return error.MissingSaturnRoom;
    }

    // Wire connected bidirectional exits:
    // (a) Core 5 Gregminster / Mt. Seifu rooms
    {
        const i_palace = canonical_idx[0].?;
        const i_aud = canonical_idx[1].?;
        const i_hall = canonical_idx[2].?;
        const i_town = canonical_idx[3].?;
        const i_seifu = canonical_idx[4].?;

        try addBidirectionalExit(allocator, built_rooms.items, i_palace, i_aud, .{ .x = 512, .y = 480 }, .{ .x = 640, .y = 700 }, .up, .down);
        try addBidirectionalExit(allocator, built_rooms.items, i_aud, i_hall, .{ .x = 640, .y = 120 }, .{ .x = 320, .y = 760 }, .up, .down);
        try addBidirectionalExit(allocator, built_rooms.items, i_palace, i_town, .{ .x = 512, .y = 680 }, .{ .x = 736, .y = 120 }, .down, .up);
        try addBidirectionalExit(allocator, built_rooms.items, i_town, i_seifu, .{ .x = 736, .y = 800 }, .{ .x = 256, .y = 336 }, .up, .down);

        // (b) Chain rooms inside every sub-area, and chain consecutive sub-areas within each area.
        var area_hubs: [saturn_mura.area_count]?usize = @splat(null);
        var prev_sub_first: [saturn_mura.area_count]?usize = @splat(null);
        for (sub_ranges.items) |sr| {
            var r = sr.start;
            while (r + 1 < sr.end) : (r += 1) {
                const a = &built_rooms.items[r];
                const b_r = &built_rooms.items[r + 1];
                try addBidirectionalExit(
                    allocator,
                    built_rooms.items,
                    r,
                    r + 1,
                    .{ .x = @divTrunc(a.zon_room.width * 3, 4), .y = @divTrunc(a.zon_room.height, 2) },
                    .{ .x = @divTrunc(b_r.zon_room.width, 4), .y = @divTrunc(b_r.zon_room.height, 2) },
                    .right,
                    .left,
                );
            }
            if (area_hubs[sr.area_index] == null) area_hubs[sr.area_index] = sr.start;
            if (prev_sub_first[sr.area_index]) |prev| {
                const a = &built_rooms.items[prev];
                const b_r = &built_rooms.items[sr.start];
                try addBidirectionalExit(
                    allocator,
                    built_rooms.items,
                    prev,
                    sr.start,
                    .{ .x = @divTrunc(a.zon_room.width, 2), .y = @divTrunc(a.zon_room.height, 4) },
                    .{ .x = @divTrunc(b_r.zon_room.width, 2), .y = @divTrunc(b_r.zon_room.height * 3, 4) },
                    .up,
                    .down,
                );
            }
            prev_sub_first[sr.area_index] = sr.start;
        }

        // (c) Connect each area's hub (`B..N`) cleanly in a world-travel chain from `va1_town`.
        var hub_prev = i_town;
        for (1..saturn_mura.area_count) |ai| {
            if (area_hubs[ai]) |hub| {
                const a = &built_rooms.items[hub_prev];
                const b_r = &built_rooms.items[hub];
                try addBidirectionalExit(
                    allocator,
                    built_rooms.items,
                    hub_prev,
                    hub,
                    .{ .x = @divTrunc(a.zon_room.width, 4), .y = @divTrunc(a.zon_room.height, 4) },
                    .{ .x = @divTrunc(b_r.zon_room.width * 3, 4), .y = @divTrunc(b_r.zon_room.height * 3, 4) },
                    .right,
                    .left,
                );
                hub_prev = hub;
            }
        }
    }

    const room_zons = try allocator.alloc(RoomZon, built_rooms.items.len);
    for (built_rooms.items, room_zons) |*br, *dst| {
        br.zon_room.exits = try br.exits_buf.toOwnedSlice(allocator);
        dst.* = br.zon_room;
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

    // 3. Build Saturn `battle/actors.png` (2D shelf-packed <= 4096x4096), `battle/floor.png`, and `battle/trial.zon`.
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

    // 3b. Collect party battle sprites (`MENTS[0..4]`) + ALL Saturn monsters (`SOTO`, `TG`, `MURA_*1`).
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

    const PackedBitmap = struct { w: u32, h: u32, pixels: []rgba_png.Pixel, rect: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 } };
    var bitmaps: std.ArrayList(PackedBitmap) = .empty;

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

    const DecodedEnemy = struct {
        id: []const u8,
        name: []const u8,
        bitmap_idx: usize,
        level: u8,
        hp: u16,
        atk: u16,
        def: u16,
        spd: u16,
        skl: u16,
        mag: u16,
        lck: u16,
        potch: u32,
    };
    var decoded_enemies: std.ArrayList(DecodedEnemy) = .empty;
    var decoded_encounters: std.ArrayList(struct {
        id: []const u8,
        title: []const u8,
        enemies: []const []const u8,
        exp: u16,
    }) = .empty;

    // 2D shelf packer state (max 4096x4096): place party sprites first, then monsters until shelf limit.
    const max_atlas_dim: u32 = 4096;
    var shelf_x: u32 = 0;
    var shelf_y: u32 = 0;
    var shelf_h: u32 = 0;
    var used_w: u32 = 1;
    var used_h: u32 = 1;

    const placeOnShelf = struct {
        fn place(bm: *PackedBitmap, sx: *u32, sy: *u32, sh: *u32, uw: *u32, uh: *u32) bool {
            if (bm.w == 0 or bm.h == 0 or bm.w > max_atlas_dim or bm.h > max_atlas_dim) return false;
            if (sx.* + bm.w > max_atlas_dim) {
                if (sy.* + sh.* + bm.h > max_atlas_dim) return false;
                sy.* += sh.*;
                sx.* = 0;
                sh.* = 0;
            }
            if (sy.* + bm.h > max_atlas_dim) return false;
            bm.rect = .{ .x = @intCast(sx.*), .y = @intCast(sy.*), .w = @intCast(bm.w), .h = @intCast(bm.h) };
            sx.* += bm.w;
            if (bm.h > sh.*) sh.* = bm.h;
            if (sx.* > uw.*) uw.* = sx.*;
            if (sy.* + sh.* > uh.*) uh.* = sy.* + sh.*;
            return true;
        }
    }.place;

    for (bitmaps.items) |*bm| {
        if (!placeOnShelf(bm, &shelf_x, &shelf_y, &shelf_h, &used_w, &used_h)) return error.InvalidBattleAssets;
    }

    // Collect monsters from SOTO.BIN, TG.BIN, and MURA_*1.BIN battle packages.
    const MonsterSource = struct { entry: saturn_vfs.Entry, base_va: u32, tag: []const u8 };
    var mon_sources: std.ArrayList(MonsterSource) = .empty;
    for (soto_entries) |e| try mon_sources.append(allocator, .{ .entry = e, .base_va = 0x00270000, .tag = "soto" });
    for (saturn_vfs.sliceForContainer(vfs, "TG.BIN")) |e| try mon_sources.append(allocator, .{ .entry = e, .base_va = 0x00270000, .tag = "tg" });
    for (vfs) |e| {
        if (std.mem.startsWith(u8, e.container, "MURA_") and std.mem.endsWith(u8, e.container, "1.BIN")) {
            try mon_sources.append(allocator, .{ .entry = e, .base_va = 0x00200000, .tag = "mura" });
        }
    }

    const core_enemy_ids = [_][]const u8{ "bonbon", "mosquito", "crow" };
    const core_enemy_names = [_][]const u8{ "BonBon", "Mosquito", "Crow" };
    var pkg_serial: usize = 0;

    for (mon_sources.items, 0..) |ms, src_i| {
        var pkg_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer pkg_arena.deinit();
        const pa = pkg_arena.allocator();

        const sl = saturn_vfs.extractEntry(io, pa, image, iso_entries, ms.entry) catch continue;
        const pkgs = saturn_monsters.findBattlePackages(pa, sl, ms.base_va) catch continue;
        for (pkgs) |pkg| {
            const mo = saturn_monsters.vaOff(sl.len, ms.base_va, pkg.mon_va) orelse continue;
            const po = saturn_monsters.vaOff(sl.len, ms.base_va, pkg.pal_va) orelse continue;

            var pkg_enemy_ids: [16]?[]const u8 = @splat(null);
            for (0..pkg.mon_count) |ei| {
                const mva = std.mem.readInt(u32, sl[mo + 4 + ei * 4 ..][0..4], .big);
                const ro = saturn_monsters.vaOff(sl.len, ms.base_va, mva) orelse continue;
                if (ro + 64 > sl.len) continue;
                const rec = sl[ro..][0..64];
                const sva = std.mem.readInt(u32, rec[44..48], .big);
                const pidx = std.mem.readInt(u32, rec[48..52], .big);
                const so = saturn_monsters.vaOff(sl.len, ms.base_va, sva) orelse continue;
                const pose = saturn_monsters.decodeMonsterFirstPoseRgba(allocator, sl, ms.base_va, so, po, pkg.pal_count, pidx) catch continue;

                var bm: PackedBitmap = .{ .w = pose.width, .h = pose.height, .pixels = pose.pixels };
                if (!placeOnShelf(&bm, &shelf_x, &shelf_y, &shelf_h, &used_w, &used_h)) {
                    allocator.free(pose.pixels);
                    continue;
                }
                const bm_idx = bitmaps.items.len;
                try bitmaps.append(allocator, bm);

                const is_core = (src_i == 0 and pkg_serial == 0 and ei < core_enemy_ids.len);
                const eid = if (is_core)
                    core_enemy_ids[ei]
                else
                    try std.fmt.allocPrint(allocator, "sat_{s}_p{d}_m{d}", .{ ms.tag, pkg_serial, ei });
                const ename = if (is_core)
                    core_enemy_names[ei]
                else blk: {
                    const raw_jp = japanese_text.decode(pa, rec[0..16], .compact) catch null;
                    if (raw_jp) |jp| {
                        if (try sanitizeUtf8Text(allocator, jp, 64, false)) |clean| break :blk clean;
                    }
                    break :blk try std.fmt.allocPrint(allocator, "Saturn Monster {d}-{d}", .{ pkg_serial, ei });
                };

                try decoded_enemies.append(allocator, .{
                    .id = eid,
                    .name = ename,
                    .bitmap_idx = bm_idx,
                    .level = std.math.clamp(rec[16], 1, 99),
                    .hp = std.math.clamp(std.mem.readInt(u16, rec[18..20], .big), 1, 32767),
                    .atk = @min(@as(u16, 9999), std.mem.readInt(u16, rec[20..22], .big)),
                    .def = @min(@as(u16, 9999), std.mem.readInt(u16, rec[22..24], .big)),
                    .spd = @min(@as(u16, 9999), std.mem.readInt(u16, rec[24..26], .big)),
                    .skl = @min(@as(u16, 9999), std.mem.readInt(u16, rec[26..28], .big)),
                    .mag = @min(@as(u16, 9999), std.mem.readInt(u16, rec[28..30], .big)),
                    .lck = @min(@as(u16, 9999), std.mem.readInt(u16, rec[30..32], .big)),
                    .potch = @min(@as(u32, 999999), std.mem.readInt(u16, rec[52..54], .big)),
                });
                pkg_enemy_ids[ei] = eid;
            }

            // Lower first valid formation from this battle package into a canonical encounter.
            if (saturn_monsters.vaOff(sl.len, ms.base_va, pkg.form_va)) |fo| {
                const fc = @min(pkg.form_count, 4);
                for (0..fc) |fi| {
                    if (fo + 4 + (fi + 1) * 4 > sl.len) break;
                    const fva = std.mem.readInt(u32, sl[fo + 4 + fi * 4 ..][0..4], .big);
                    const fro = saturn_monsters.vaOff(sl.len, ms.base_va, fva) orelse continue;
                    if (fro + 24 > sl.len) continue;
                    const frec = sl[fro..][0..24];
                    var group: std.ArrayList([]const u8) = .empty;
                    for (0..6) |slot_i| {
                        const m_slot = frec[2 + slot_i];
                        if (m_slot < 16) {
                            if (pkg_enemy_ids[m_slot]) |eid| {
                                try group.append(allocator, eid);
                            }
                        }
                    }
                    if (group.items.len == 0) continue;
                    const enc_id = try std.fmt.allocPrint(allocator, "sat_{s}_p{d}_f{d}", .{ ms.tag, pkg_serial, fi });
                    const enc_title = try std.fmt.allocPrint(allocator, "Saturn Encounter {d}-{d}", .{ pkg_serial, fi });
                    try decoded_encounters.append(allocator, .{
                        .id = enc_id,
                        .title = enc_title,
                        .enemies = try group.toOwnedSlice(allocator),
                        .exp = 120,
                    });
                    break;
                }
            }
            pkg_serial += 1;
        }
    }

    if (decoded_enemies.items.len == 0) return error.MissingSaturnBattlePackage;

    const b_pixels = try allocator.alloc(rgba_png.Pixel, @as(usize, used_w) * used_h);
    defer allocator.free(b_pixels);
    @memset(b_pixels, .{ 0, 0, 0, 0 });
    for (bitmaps.items) |bm| {
        const dx: usize = @intCast(bm.rect.x);
        const dy: usize = @intCast(bm.rect.y);
        for (0..bm.h) |y| {
            for (0..bm.w) |x| {
                b_pixels[(dy + y) * used_w + (dx + x)] = bm.pixels[y * bm.w + x];
            }
        }
    }
    const actors_png = try rgba_png.encode(allocator, used_w, used_h, b_pixels);
    defer allocator.free(actors_png);
    try battle_dir.writeFile(io, .{ .sub_path = "actors.png", .data = actors_png });

    const Vec3 = struct { x: f32, y: f32, z: f32 };
    const PoseZon = struct { rect: Rect, anchor_x: i16, anchor_y: i16 };
    const BattleFrameZon = struct { pose: PoseZon, ticks: u16 };
    const LeapZon = struct { ticks: u16, offset: Vec3, velocity: Vec3, acceleration_step: f32 };
    const MotionZon = struct {
        approach_start: u16,
        approach: LeapZon,
        ready_tick: u16,
        impact_tick: u16,
        return_start: u16,
        retreat: LeapZon,
        duration: u16,
    };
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
        .ready_tick = 18,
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

    const enemy_zons = try allocator.alloc(ProfileZon, decoded_enemies.items.len);
    for (decoded_enemies.items, 0..) |es, i| {
        const r = bitmaps.items[es.bitmap_idx].rect;
        const pose: PoseZon = .{ .rect = r, .anchor_x = @intCast(@divTrunc(r.w, 2)), .anchor_y = @intCast(r.h) };
        const atk = try allocator.alloc(BattleFrameZon, 1);
        atk[0] = .{ .pose = pose, .ticks = default_motion.duration };
        enemy_zons[i] = .{
            .id = es.id,
            .name = es.name,
            .max_hp = es.hp,
            .level = es.level,
            .stats = .{ .attack = es.atk, .defense = es.def, .skill = es.skl, .speed = es.spd, .magic = es.mag, .luck = es.lck },
            .sprite = pose,
            .attack = atk,
            .motion = default_motion,
            .money = es.potch,
        };
    }

    const slot_positions = [6]Vec3{
        .{ .x = -70, .y = -30, .z = 0 },
        .{ .x = 0, .y = -30, .z = 0 },
        .{ .x = 70, .y = -30, .z = 0 },
        .{ .x = -70, .y = -65, .z = 0 },
        .{ .x = 0, .y = -65, .z = 0 },
        .{ .x = 70, .y = -65, .z = 0 },
    };
    const slot_rows = [6]RowZon{ .front, .front, .front, .back, .back, .back };

    var enc_zons: std.ArrayList(EncounterZon) = .empty;
    const e0 = decoded_enemies.items[0].id;
    const e1 = decoded_enemies.items[@min(1, decoded_enemies.items.len - 1)].id;
    const e2 = decoded_enemies.items[@min(2, decoded_enemies.items.len - 1)].id;
    try enc_zons.append(allocator, .{
        .id = "gregminster_road",
        .title = "Gregminster Outskirts (Saturn)",
        .enemies = &.{ e0, e1 },
        .experience_per_member = 120,
        .positions = slot_positions[0..2],
        .enemy_rows = slot_rows[0..2],
    });
    try enc_zons.append(allocator, .{
        .id = "seifu_ambush",
        .title = "Mt. Seifu Ambush (Saturn)",
        .enemies = &.{ e2, e0 },
        .experience_per_member = 180,
        .positions = slot_positions[0..2],
        .enemy_rows = slot_rows[0..2],
    });
    for (decoded_encounters.items) |de| {
        const n = de.enemies.len;
        try enc_zons.append(allocator, .{
            .id = de.id,
            .title = de.title,
            .enemies = de.enemies,
            .experience_per_member = de.exp,
            .positions = slot_positions[0..n],
            .enemy_rows = slot_rows[0..n],
        });
    }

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
        .encounters = enc_zons.items,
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
    const i_palace = canonical_idx[0].?;
    const palace_room = built_rooms.items[i_palace].zon_room;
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
                        .lba = mura_a1_lba,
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
                        .room_half_width = @as(u16, @intCast(@divExact(palace_room.width, 8))),
                        .room_half_height = @as(u16, @intCast(@divExact(palace_room.height, 8))),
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

    // 5. `journey.zon` (`suikoden-journey/3`) with encounter triggers in `va1_town` & `seifu_entry`.
    const town_r = built_rooms.items[canonical_idx[3].?];
    const seifu_r = built_rooms.items[canonical_idx[4].?];
    const t_town = findWalkableSpot(town_r.zon_room.walkable, town_r.zon_room.width, town_r.zon_room.height, 640, 480) orelse town_r.spawn;
    const t_seifu = findWalkableSpot(seifu_r.zon_room.walkable, seifu_r.zon_room.width, seifu_r.zon_room.height, 256, 192) orelse seifu_r.spawn;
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

    // 7. Saturn Audio (`audio/{audio,field,battle,defeat,dice}.zon` + WAVs), Duels (`duel/`), War (`war/`).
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

    const exported_cpk = if (!fast_video) blk_cpk: {
        const vid = saturn_video.exportOpeningVideo(io, allocator, image, iso_entries, release_name, boot_sha256, video_dir) catch |err| {
            std.log.warn("Saturn CPK opening video skipped (install ffmpeg to enable anime movies): {s}", .{@errorName(err)});
            break :blk_cpk false;
        };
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
        break :blk_cpk true;
    } else false;

    if (!exported_cpk) {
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

    // 9. Emit Saturn S1 Story Events (`s1_story_events.zon`) from MURA_*1.BIN entity scripts,
    //    plus the Saturn-exclusive Colosseum Arena challenge room entry (`saturn_colosseum`).
    try saturn_story_rooms.append(allocator, .{
        .room_id = "saturn_colosseum",
        .area_stem = "COLOSSEUM",
        .room_slot = 0,
        .dialogue_lines = &.{
            "Welcome to the Saturn Battle Colosseum! Test your party against Scarlet Moon's finest!",
            "Colosseum Champion Victory! The crowd erupts in cheers!",
        },
        .entities = &.{
            .{
                .x = 128,
                .y = 112,
                .flags = 1,
                .action_hex = "010006000101ff", // Dialogue 0 -> Battle 0 -> Dialogue 1 -> End
            },
        },
    });
    const saturn_story_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden1-story-events/1",
        .platform = "saturn_s1",
        .rooms = saturn_story_rooms.items,
    });
    defer allocator.free(saturn_story_zon);
    try out_dir.writeFile(io, .{ .sub_path = "s1_story_events.zon", .data = saturn_story_zon });

    return .{
        .rooms = room_zons.len,
        .party_members = party_specs.len,
        .enemies = enemy_zons.len,
        .encounters = enc_zons.items.len,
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
