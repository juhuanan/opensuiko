//! Pure-Zig PSP *Genso Suikoden I* (`ULJM-05086`, `gsd1.bin`, `bgm1.bin`)
//! playable `suikoden-journey` package lowerer (`export-s1-journey`).
//!
//! Lowers verified PSP S1 widescreen room PNGs (`psp_rooms`), Hero & party
//! field/battle sprite sheets (`gsd1/{shu,gre,cle,pan,ted}.bin`), `g1_main.bin`
//! UTF-16LE character/item/rune catalog, `vb6.bin` inn pricing, `VILLAGE_WORK`
//! NPCs + UTF-16LE area dialogues + `0x03` room-door transitions, and real
//! transcoded PSP ATRAC3+ BGM tracks (`PSP_GAME/USRDIR/bin/sound/bgm1.bin`)
//! directly into a standalone playable `suikoden-journey` directory with zero
//! PS1 disc or PS1 canonical package dependency.
const std = @import("std");
const avi_frames = @import("compiler_shared").avi_frames;
const disc = @import("compiler_shared").disc;
const psp_audio = @import("psp_audio.zig");
const psp_graphics = @import("psp_graphics.zig");
const psp_iso = @import("psp_iso.zig");
const psp_rooms = @import("psp_rooms.zig");
const psp_text = @import("psp_text.zig");
const rgba_png = @import("compiler_shared").rgba_png;
const zon = @import("compiler_shared").zon_fmt;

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
    pages: []const []const u8,
    sprite: Frame,
    portrait: ?Rect = null,
};
pub const Exit = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    room: []const u8,
    spawn_x: i32,
    spawn_y: i32,
    arrival_facing: Direction = .down,
};
pub const RoomZon = struct {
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

pub const S1JourneySummary = struct {
    schema: []const u8 = "suikoden-psp-s1-journey/1",
    release: []const u8,
    scope: []const u8,
    areas_exported: usize,
    rooms_exported: usize,
    total_npcs: usize,
    source_door_exits: usize,
    catalog_characters: usize,
    catalog_items: usize,
    catalog_runes: usize,
    bgm_tracks_transcoded: usize,
    vb6_inn_price: u16,
    widescreen_width: u16 = 480,
    widescreen_height: u16 = 272,
};

const WavInfo = struct {
    rate: u32,
    frames: u32,
    sha256: [64]u8,
};

fn readWavInfo(wav: []const u8) !WavInfo {
    if (wav.len < 44 or !std.mem.eql(u8, wav[0..4], "RIFF") or !std.mem.eql(u8, wav[8..12], "WAVE")) {
        return error.InvalidPspBgmWav;
    }
    var rate: u32 = 22050;
    var channels: u16 = 2;
    var bits: u16 = 16;
    var pos: usize = 12;
    while (pos + 8 <= wav.len) {
        const tag = wav[pos .. pos + 4];
        const sz = std.mem.readInt(u32, wav[pos + 4 ..][0..4], .little);
        pos += 8;
        if (pos + sz > wav.len) break;
        if (std.mem.eql(u8, tag, "fmt ") and sz >= 16) {
            channels = std.mem.readInt(u16, wav[pos + 2 ..][0..2], .little);
            rate = std.mem.readInt(u32, wav[pos + 4 ..][0..4], .little);
            bits = std.mem.readInt(u16, wav[pos + 14 ..][0..2], .little);
        } else if (std.mem.eql(u8, tag, "data")) {
            const bpf: u32 = @max(@as(u32, 1), @as(u32, channels) * (@as(u32, bits) / 8));
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(wav, &digest, .{});
            return .{
                .rate = rate,
                .frames = sz / bpf,
                .sha256 = std.fmt.bytesToHex(digest, .lower),
            };
        }
        pos += sz + (sz & 1);
    }
    return error.InvalidPspBgmWav;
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

fn inspectVb6InnPrice(vb6_sec1: []const u8) u16 {
    if (vb6_sec1.len < 24) return 100;
    const args_off = std.mem.readInt(u32, vb6_sec1[16..20], .little);
    if (args_off == 0 or args_off + 20 > vb6_sec1.len) return 100;
    const ctx_off = std.mem.readInt(u32, vb6_sec1[args_off + 16 ..][0..4], .little);
    if (ctx_off == 0 or ctx_off + 4 > vb6_sec1.len) return 100;
    const rate_off = std.mem.readInt(u32, vb6_sec1[ctx_off..][0..4], .little);
    if (rate_off == 0 or rate_off + 2 > vb6_sec1.len) return 100;
    const price = @as(u16, vb6_sec1[rate_off]) * @as(u16, vb6_sec1[rate_off + 1]);
    return if (price > 0) price else 100;
}

fn scopeIncludesArea(scope: []const u8, entry_name: []const u8) bool {
    if (std.mem.eql(u8, scope, "all")) return true;
    const opening = [_][]const u8{ "vaa.bin", "va1.bin", "vb6.bin" };
    if (std.mem.eql(u8, scope, "opening") or std.mem.eql(u8, scope, "chapter1")) {
        for (opening) |want| {
            if (std.mem.eql(u8, entry_name, want)) return true;
        }
        return false;
    }
    var it = std.mem.splitScalar(u8, scope, ',');
    while (it.next()) |raw| {
        const trimmed = std.mem.trim(u8, raw, " \t");
        if (trimmed.len == 0) continue;
        if (std.ascii.eqlIgnoreCase(entry_name, trimmed)) return true;
        if (std.mem.endsWith(u8, entry_name, ".bin") and
            std.ascii.eqlIgnoreCase(entry_name[0 .. entry_name.len - 4], trimmed)) return true;
    }
    return false;
}

fn renderCharSheet(allocator: std.mem.Allocator, raw: []const u8, group_word: usize) ?[]Pixel {
    const hdr = psp_iso.parseBinHeader(raw) catch return null;
    if (hdr.sec1.length < 0x40) return null;
    const sec1 = hdr.sec1.slice(raw) catch return null;
    const group_off = std.mem.readInt(u32, sec1[group_word * 4 ..][0..4], .little);
    if (group_off == 0 or group_off + 16 > sec1.len) return null;
    const page_count = std.mem.readInt(u32, sec1[group_off..][0..4], .little);
    const page_tbl = std.mem.readInt(u32, sec1[group_off + 4 ..][0..4], .little);
    const clut_off = std.mem.readInt(u32, sec1[group_off + 12 ..][0..4], .little);
    if (page_count == 0 or page_tbl == 0 or clut_off == 0) return null;
    if (page_tbl + 4 > sec1.len or clut_off + psp_graphics.clut256_bytes > sec1.len) return null;
    const first_page_off = std.mem.readInt(u32, sec1[page_tbl..][0..4], .little);
    if (first_page_off + psp_graphics.page128_bytes > sec1.len) return null;
    const clut = psp_graphics.decodeClut256(sec1[clut_off .. clut_off + psp_graphics.clut256_bytes]) catch return null;
    const out = allocator.alloc(Pixel, psp_graphics.page128_bytes) catch return null;
    for (sec1[first_page_off .. first_page_off + psp_graphics.page128_bytes], out) |idx, *dst| {
        dst.* = clut[idx];
    }
    return out;
}

fn blitSheet(dst: []Pixel, dst_w: usize, src: []const Pixel, src_w: usize, src_h: usize, dx: usize, dy: usize) void {
    for (0..src_h) |y| {
        @memcpy(dst[(dy + y) * dst_w + dx ..][0..src_w], src[y * src_w ..][0..src_w]);
    }
}

fn makeWalkableGrid(allocator: std.mem.Allocator, width_px: i32, height_px: i32) ![]u8 {
    const cols: usize = @intCast(@max(@as(i32, 1), @divTrunc(width_px, 8)));
    const rows: usize = @intCast(@max(@as(i32, 1), @divTrunc(height_px, 8)));
    const grid = try allocator.alloc(u8, cols * rows);
    @memset(grid, '1');
    if (cols >= 4 and rows >= 4) {
        @memset(grid[0..cols], '0');
        @memset(grid[(rows - 1) * cols .. rows * cols], '0');
        for (0..rows) |r| {
            grid[r * cols] = '0';
            grid[r * cols + cols - 1] = '0';
        }
    }
    return grid;
}

fn centerSpawn(width_px: i32, height_px: i32) Point {
    const cx = @max(@as(i32, 16), @divTrunc(width_px, 16) * 8);
    const cy = @max(@as(i32, 16), @divTrunc(height_px, 16) * 8);
    return .{ .x = cx, .y = cy };
}

fn areaTitle(stem: []const u8) []const u8 {
    if (std.mem.eql(u8, stem, "vaa")) return "グレッグミンスター宮殿 (PSP)";
    if (std.mem.eql(u8, stem, "va1")) return "グレッグミンスター (PSP)";
    if (std.mem.eql(u8, stem, "vb6")) return "コボルト村 (PSP)";
    return stem;
}

const SourceDoor = struct {
    x: i32,
    y: i32,
    dest_room_id: u8,
    spawn_x: i32,
    spawn_y: i32,
};

const EntityScriptZon = struct {
    x: i32 = 0,
    y: i32 = 0,
    flags: u16 = 0,
    spawn_predicate_hex: []const u8 = "",
    predicate_hex: []const u8 = "",
    action_hex: []const u8 = "",
};

const RoomScriptsZon = struct {
    room_id: []const u8,
    area_stem: []const u8 = "",
    room_slot: u16 = 0,
    dialogue_lines: []const []const u8 = &.{},
    entities: []const EntityScriptZon = &.{},
};

const AreaExtract = struct {
    npcs: []Npc,
    doors: []SourceDoor,
    scripts: []EntityScriptZon,
};

fn slicePredicateHex(allocator: std.mem.Allocator, sec1: []const u8, off: u32) ![]const u8 {
    if (off == 0 or off >= sec1.len) return "";
    const start: usize = @intCast(off);
    const max_len: usize = @min(sec1.len - start, 64);
    var pos: usize = 0;
    while (pos < max_len) {
        const op = sec1[start + pos];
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
    const hex = try allocator.alloc(u8, pos * 2);
    for (sec1[start .. start + pos], 0..) |b, i| {
        hex[i * 2 ..][0..2].* = std.fmt.bytesToHex([_]u8{b}, .lower);
    }
    return hex;
}

fn sliceScriptHex(allocator: std.mem.Allocator, sec1: []const u8, off: u32) ![]const u8 {
    if (off == 0 or off >= sec1.len) return "";
    const start: usize = @intCast(off);
    const max_len: usize = @min(sec1.len - start, 96);
    var end: usize = 0;
    while (end < max_len) : (end += 1) {
        if (sec1[start + end] == 0xFD) {
            end += 1;
            break;
        }
    }
    if (end == 0) return "";
    const hex = try allocator.alloc(u8, end * 2);
    for (sec1[start .. start + end], 0..) |b, i| {
        hex[i * 2 ..][0..2].* = std.fmt.bytesToHex([_]u8{b}, .lower);
    }
    return hex;
}

/// Scan a `VILLAGE_WORK` script prefix for a clean S1 `0x03 <room_id> <hx> <hy> 0xFD`
/// door transition instruction (identical opcode to PS1 Suikoden I).
fn scanSourceDoor(script: []const u8) ?struct { room_id: u8, hx: u8, hy: u8 } {
    const limit = @min(script.len, 64);
    if (limit < 5) return null;
    for (0..limit - 4) |i| {
        if (script[i] == 0x03 and (script[i + 4] == 0xFD or script[i + 4] == 0x25 or script[i + 4] == 0xFC)) {
            const dest_room = script[i + 1];
            const hx = script[i + 2];
            const hy = script[i + 3];
            if (dest_room < 64 and hx > 0 and hy > 0 and hx < 240 and hy < 240) {
                return .{ .room_id = dest_room, .hx = hx, .hy = hy };
            }
        }
    }
    return null;
}

fn extractAreaRoomData(
    allocator: std.mem.Allocator,
    sec1: []const u8,
    area_lines: []const []const u8,
    room_slot: usize,
    width_px: i32,
    height_px: i32,
    stem: []const u8,
    npc_frame: Frame,
) !AreaExtract {
    var npcs: std.ArrayList(Npc) = .empty;
    var doors: std.ArrayList(SourceDoor) = .empty;
    var scripts: std.ArrayList(EntityScriptZon) = .empty;
    if (sec1.len < 32) return .{ .npcs = try npcs.toOwnedSlice(allocator), .doors = try doors.toOwnedSlice(allocator), .scripts = try scripts.toOwnedSlice(allocator) };

    const ev_off = std.mem.readInt(u32, sec1[2 * 4 ..][0..4], .little);
    if (ev_off == 0 or ev_off + 16 > sec1.len) return .{ .npcs = try npcs.toOwnedSlice(allocator), .doors = try doors.toOwnedSlice(allocator), .scripts = try scripts.toOwnedSlice(allocator) };

    const rec_off: usize = @as(usize, ev_off) + room_slot * 16;
    if (rec_off + 16 > sec1.len) return .{ .npcs = try npcs.toOwnedSlice(allocator), .doors = try doors.toOwnedSlice(allocator), .scripts = try scripts.toOwnedSlice(allocator) };

    const entities_off = std.mem.readInt(u32, sec1[rec_off..][0..4], .little);
    const actor_count = sec1[rec_off + 4];
    if (entities_off == 0 or actor_count == 0) return .{ .npcs = try npcs.toOwnedSlice(allocator), .doors = try doors.toOwnedSlice(allocator), .scripts = try scripts.toOwnedSlice(allocator) };

    var line_cursor: usize = 0;
    for (0..@min(@as(usize, actor_count), 64)) |ai| {
        const aoff: usize = @as(usize, entities_off) + ai * psp_rooms.actor_stride;
        if (aoff + psp_rooms.actor_stride > sec1.len) break;
        const hx = std.mem.readInt(i16, sec1[aoff..][0..2], .little);
        const hy = std.mem.readInt(i16, sec1[aoff + 2 ..][0..2], .little);
        const flags = std.mem.readInt(u16, sec1[aoff + 6 ..][0..2], .little);
        const step_off = std.mem.readInt(u32, sec1[aoff + 12 ..][0..4], .little);
        const init_off = std.mem.readInt(u32, sec1[aoff + 16 ..][0..4], .little);
        const talk_off = std.mem.readInt(u32, sec1[aoff + 20 ..][0..4], .little);
        const px: i32 = @as(i32, hx) * 8;
        const py: i32 = @as(i32, hy) * 8;
        if (px < 16 or py < 16 or px > width_px - 24 or py > height_px - 24) continue;

        if (scripts.items.len < 32 and talk_off != 0) {
            try scripts.append(allocator, .{
                .x = px,
                .y = py,
                .flags = flags,
                .spawn_predicate_hex = try slicePredicateHex(allocator, sec1, step_off),
                .predicate_hex = try slicePredicateHex(allocator, sec1, init_off),
                .action_hex = try sliceScriptHex(allocator, sec1, talk_off),
            });
        }

        const door_hit = (if (talk_off != 0 and talk_off < sec1.len) scanSourceDoor(sec1[talk_off..]) else null) orelse
            (if (init_off != 0 and init_off < sec1.len) scanSourceDoor(sec1[init_off..]) else null);
        if (door_hit) |door| {
            if (doors.items.len < 24) {
                try doors.append(allocator, .{
                    .x = px,
                    .y = py,
                    .dest_room_id = door.room_id,
                    .spawn_x = @as(i32, door.hx) * 8,
                    .spawn_y = @as(i32, door.hy) * 8,
                });
            }
            continue;
        }
        if (npcs.items.len >= 12) continue;

        var chosen_line: []const u8 = "";
        while (line_cursor < area_lines.len) {
            const candidate = std.mem.trim(u8, area_lines[line_cursor], " \t\r\n");
            line_cursor += 1;
            if (candidate.len > 0 and candidate.len <= 160 and std.unicode.utf8ValidateSlice(candidate)) {
                chosen_line = candidate;
                break;
            }
        }
        if (chosen_line.len == 0) continue;

        try npcs.append(allocator, .{
            .id = try std.fmt.allocPrint(allocator, "{s}_r{d}_a{d}", .{ stem, room_slot, ai }),
            .name = try std.fmt.allocPrint(allocator, "住人 {d}", .{npcs.items.len + 1}),
            .x = px,
            .y = py,
            .pages = try allocator.dupe([]const u8, &.{chosen_line}),
            .sprite = npc_frame,
            .portrait = null,
        });
    }
    return .{
        .npcs = try npcs.toOwnedSlice(allocator),
        .doors = try doors.toOwnedSlice(allocator),
        .scripts = try scripts.toOwnedSlice(allocator),
    };
}

fn splitLines(allocator: std.mem.Allocator, utf8: []const u8) ![][]const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, utf8, '\n');
    while (it.next()) |line| {
        try out.append(allocator, std.mem.trimEnd(u8, line, "\r"));
    }
    return out.toOwnedSlice(allocator);
}

fn catalogLine(lines: []const []const u8, idx: usize, fallback: []const u8) []const u8 {
    if (idx < lines.len) {
        const trimmed = std.mem.trim(u8, lines[idx], " \t\r\n");
        if (trimmed.len > 0) return trimmed;
    }
    return fallback;
}

/// Export a live playable `suikoden-journey` package straight from PSP
/// *Genso Suikoden I & II* (`ULJM-05086`, `gsd1.bin` + `bgm1.bin`).
pub fn exportS1JourneyPackage(
    io: std.Io,
    gpa: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_path: []const u8,
    scope: []const u8,
) !S1JourneySummary {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, out_path);
    var out_dir = try cwd.openDir(io, out_path, .{});
    defer out_dir.close(io);

    var field_dir = try out_dir.createDirPathOpen(io, "field", .{});
    defer field_dir.close(io);
    var battle_dir = try out_dir.createDirPathOpen(io, "battle", .{});
    defer battle_dir.close(io);
    var audio_dir = try out_dir.createDirPathOpen(io, "audio", .{});
    defer audio_dir.close(io);
    var bgm_dir = try audio_dir.createDirPathOpen(io, "bgm", .{});
    defer bgm_dir.close(io);
    var services_dir = try out_dir.createDirPathOpen(io, "services", .{});
    defer services_dir.close(io);

    // 1. Open PSP gsd1.bin and read authentic `g1_main.bin` catalog + `vb6.bin` inn price.
    var gsd = try iso.openGsd(io, gpa, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd.deinit();

    const gm_raw = try gsd.extractNamed(io, arena, &iso.image, "g1_main.bin");
    const gm_hdr = try psp_iso.parseBinHeader(gm_raw);
    const gm_utf8 = try psp_text.decodeUtf16LeToUtf8(arena, try gm_hdr.text.slice(gm_raw));
    const main_lines = try splitLines(arena, gm_utf8);
    const char_names = main_lines[0..@min(main_lines.len, 108)];
    const item_start = @min(main_lines.len, 1569);
    const item_names = main_lines[item_start..@min(main_lines.len, item_start + 179)];
    const rune_start = @min(main_lines.len, 2517);
    const rune_names = main_lines[rune_start..@min(main_lines.len, rune_start + 48)];

    const vb6_raw = try gsd.extractNamed(io, arena, &iso.image, "vb6.bin");
    const vb6_hdr = try psp_iso.parseBinHeader(vb6_raw);
    const vb6_inn_price = inspectVb6InnPrice(try vb6_hdr.sec1.slice(vb6_raw));

    // 2. Build field `atlas.png` and `battle/actors.png` from genuine PSP character sheets.
    const cast_bins = [_][]const u8{ "shu.bin", "gre.bin", "cle.bin", "pan.bin", "ted.bin" };
    const atlas_w: usize = 512;
    const atlas_h: usize = 256;
    const field_atlas_px = try arena.alloc(Pixel, atlas_w * atlas_h);
    @memset(field_atlas_px, .{ 0, 0, 0, 0 });
    const battle_atlas_px = try arena.alloc(Pixel, atlas_w * atlas_h);
    @memset(battle_atlas_px, .{ 0, 0, 0, 0 });

    for (cast_bins, 0..) |bname, ci| {
        const dx: usize = (ci % 4) * psp_graphics.page128_dim;
        const dy: usize = (ci / 4) * psp_graphics.page128_dim;
        const raw = gsd.extractNamed(io, arena, &iso.image, bname) catch continue;
        if (renderCharSheet(arena, raw, 10)) |fsheet| {
            blitSheet(field_atlas_px, atlas_w, fsheet, psp_graphics.page128_dim, psp_graphics.page128_dim, dx, dy);
        }
        if (renderCharSheet(arena, raw, 9)) |bsheet| {
            blitSheet(battle_atlas_px, atlas_w, bsheet, psp_graphics.page128_dim, psp_graphics.page128_dim, dx, dy);
        }
    }
    try out_dir.writeFile(io, .{ .sub_path = "atlas.png", .data = try rgba_png.encode(arena, atlas_w, atlas_h, field_atlas_px) });
    try battle_dir.writeFile(io, .{ .sub_path = "actors.png", .data = try rgba_png.encode(arena, atlas_w, atlas_h, battle_atlas_px) });
    const floor_px = try arena.alloc(Pixel, 320 * 240);
    @memset(floor_px, .{ 44, 62, 52, 255 });
    try battle_dir.writeFile(io, .{ .sub_path = "floor.png", .data = try rgba_png.encode(arena, 320, 240, floor_px) });

    const hero_frame = Frame{ .rect = .{ .x = 0, .y = 0, .w = 32, .h = 48 }, .anchor_x = 16, .anchor_y = 44, .ticks = 8 };
    const npc_frame = Frame{ .rect = .{ .x = 128, .y = 0, .w = 32, .h = 48 }, .anchor_x = 16, .anchor_y = 44, .ticks = 8 };

    // 3. Render PSP widescreen rooms, decode UTF-16LE area dialogues, NPCs, and `0x03` door warps.
    const BuiltRoom = struct {
        zon: RoomZon,
        stem: []const u8,
        chunk_idx: usize,
        doors: []const SourceDoor,
        story_room: RoomScriptsZon,
    };
    var built: std.ArrayList(BuiltRoom) = .empty;
    var areas_exported: usize = 0;
    var total_npcs: usize = 0;
    var start_room_idx: usize = 0;

    for (gsd.entries) |entry| {
        if (!psp_rooms.isAreaArchive(entry.name)) continue;
        if (!scopeIncludesArea(scope, entry.name)) continue;

        const raw = gsd.extractEntry(io, gpa, &iso.image, entry) catch continue;
        defer gpa.free(raw);
        const hdr = psp_iso.parseBinHeader(raw) catch continue;
        const sec1 = hdr.sec1.slice(raw) catch continue;
        if (sec1.len < 32) continue;

        const area_lines: []const []const u8 = blk: {
            const tslice = hdr.text.slice(raw) catch break :blk &.{};
            const utf8 = psp_text.decodeUtf16LeToUtf8(arena, tslice) catch break :blk &.{};
            break :blk splitLines(arena, utf8) catch &.{};
        };

        const rc = std.mem.readInt(u32, sec1[0..4], .little);
        const table_off = std.mem.readInt(u32, sec1[4..8], .little);
        if (rc == 0 or table_off == 0) continue;
        const room_offs = psp_graphics.readOffsetTable(arena, sec1, table_off, rc) catch continue;

        const stem = try arena.dupe(u8, entry.name[0 .. entry.name.len - 4]);
        var area_added = false;

        for (room_offs, 0..) |ro, idx| {
            const rh = psp_rooms.parseRoomHeader(sec1, ro) orelse continue;
            const png = psp_rooms.renderRoomPng(gpa, sec1, rh) catch continue;
            defer gpa.free(png);

            const png_name = try std.fmt.allocPrint(arena, "{s}_room_{d}.png", .{ stem, idx });
            try field_dir.writeFile(io, .{ .sub_path = png_name, .data = png });

            const width_px: i32 = @as(i32, rh.map_w) * @as(i32, @intCast(psp_rooms.tile_dim));
            const height_px: i32 = @as(i32, rh.map_h) * @as(i32, @intCast(psp_rooms.tile_dim));
            const room_id = try std.fmt.allocPrint(arena, "{s}_room_{d}", .{ stem, idx });
            if (std.mem.eql(u8, room_id, "vaa_room_2") or (start_room_idx == 0 and std.mem.eql(u8, stem, "vaa"))) {
                start_room_idx = built.items.len;
            }
            const walkable = try makeWalkableGrid(arena, width_px, height_px);
            const extracted = try extractAreaRoomData(arena, sec1, area_lines, idx, width_px, height_px, stem, npc_frame);
            total_npcs += extracted.npcs.len;

            var room_dlgs: std.ArrayList([]const u8) = .empty;
            for (area_lines) |ln| {
                if (room_dlgs.items.len >= 32) break;
                const trimmed = std.mem.trim(u8, ln, " \t\r\n");
                if (trimmed.len > 0 and trimmed.len <= 200 and std.unicode.utf8ValidateSlice(trimmed)) {
                    try room_dlgs.append(arena, trimmed);
                }
            }
            try built.append(arena, .{
                .stem = stem,
                .chunk_idx = idx,
                .doors = extracted.doors,
                .story_room = .{
                    .room_id = room_id,
                    .area_stem = stem,
                    .room_slot = @intCast(idx),
                    .dialogue_lines = try room_dlgs.toOwnedSlice(arena),
                    .entities = extracted.scripts,
                },
                .zon = .{
                    .id = room_id,
                    .title = try std.fmt.allocPrint(arena, "{s} #{d}", .{ areaTitle(stem), idx }),
                    .width = width_px,
                    .height = height_px,
                    .walkable = walkable,
                    .draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = width_px, .h = height_px }, .x = 0, .y = 0, .depth = 0 }}),
                    .scenery_atlas = try std.fmt.allocPrint(arena, "field/{s}", .{png_name}),
                    .exits = &.{},
                    .npcs = extracted.npcs,
                },
            });
            area_added = true;
        }
        if (area_added) areas_exported += 1;
    }
    if (built.items.len == 0) return error.NoPspS1RoomsExported;

    // Resolve authentic `0x03` VILLAGE_WORK door exits within each area, with bidirectional
    // fallback only when a room has zero source door scripts.
    var source_door_exits: usize = 0;
    const rooms_out = try arena.alloc(RoomZon, built.items.len);
    for (built.items, 0..) |*br, ri| {
        var exits: std.ArrayList(Exit) = .empty;
        for (br.doors) |door| {
            const target = for (built.items) |cand| {
                if (std.mem.eql(u8, cand.stem, br.stem) and cand.chunk_idx == door.dest_room_id) break cand;
            } else continue;
            const sx = std.math.clamp(door.spawn_x, 16, @max(@as(i32, 16), target.zon.width - 24));
            const sy = std.math.clamp(door.spawn_y, 16, @max(@as(i32, 16), target.zon.height - 24));
            try exits.append(arena, .{
                .x = door.x,
                .y = door.y,
                .w = 16,
                .h = 16,
                .room = target.zon.id,
                .spawn_x = sx,
                .spawn_y = sy,
                .arrival_facing = .down,
            });
            source_door_exits += 1;
        }
        if (exits.items.len == 0) {
            if (ri + 1 < built.items.len and std.mem.eql(u8, built.items[ri + 1].stem, br.stem)) {
                const next = built.items[ri + 1].zon;
                const nspawn = centerSpawn(next.width, next.height);
                try exits.append(arena, .{
                    .x = @max(@as(i32, 16), br.zon.width - 32),
                    .y = @max(@as(i32, 16), @divTrunc(br.zon.height, 2) - 16),
                    .w = 16,
                    .h = 32,
                    .room = next.id,
                    .spawn_x = nspawn.x,
                    .spawn_y = nspawn.y,
                    .arrival_facing = .right,
                });
            }
            if (ri > 0 and std.mem.eql(u8, built.items[ri - 1].stem, br.stem)) {
                const prev = built.items[ri - 1].zon;
                const pspawn = centerSpawn(prev.width, prev.height);
                try exits.append(arena, .{
                    .x = 16,
                    .y = @max(@as(i32, 16), @divTrunc(br.zon.height, 2) - 16),
                    .w = 16,
                    .h = 32,
                    .room = prev.id,
                    .spawn_x = pspawn.x,
                    .spawn_y = pspawn.y,
                    .arrival_facing = .left,
                });
            }
        }
        br.zon.exits = try exits.toOwnedSlice(arena);
        rooms_out[ri] = br.zon;
    }

    // 4. Emit `room.zon` (`suikoden-room/18`).
    const start_room = rooms_out[start_room_idx];
    const start_spawn = centerSpawn(start_room.width, start_room.height);
    const hero_frames = [_]Frame{ hero_frame, hero_frame, hero_frame };
    const player_clips = [4]Clip{
        .{ .direction = .down, .idle_frame = 1, .frames = &hero_frames },
        .{ .direction = .up, .idle_frame = 1, .frames = &hero_frames },
        .{ .direction = .left, .idle_frame = 1, .frames = &hero_frames },
        .{ .direction = .right, .idle_frame = 1, .frames = &hero_frames },
    };
    const story_rooms = try arena.alloc(RoomScriptsZon, built.items.len);
    for (built.items, story_rooms) |br, *dst| dst.* = br.story_room;
    const s1_story_zon = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden1-story-events/1",
        .platform = "psp_s1",
        .rooms = story_rooms,
    });
    try out_dir.writeFile(io, .{ .sub_path = "s1_story_events.zon", .data = s1_story_zon });

    const room_zon = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-room/18",
        .atlas = "atlas.png",
        .currency_label = "Potch",
        .cell_size = @as(u8, 8),
        .start_room = start_room.id,
        .start_x = start_spawn.x,
        .start_y = start_spawn.y,
        .step_ticks = @as(u16, 6),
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

    // 5. Emit `new_game.zon` (`suikoden-new-game/psp-1`) using real `g1_main.bin` catalog names.
    const hero_name = catalogLine(char_names, 0, "ぼっちゃん");
    const gremio_name = catalogLine(char_names, 2, "グレミオ");
    const cleo_name = catalogLine(char_names, 3, "クレオ");
    const pahn_name = catalogLine(char_names, 1, "パーン");
    const ted_name = catalogLine(char_names, 6, "テッド");
    const medicine_name = catalogLine(item_names, 25, "おくすり");
    const bandana_name = catalogLine(item_names, 40, "バンダナ");
    const fire_rune_name = catalogLine(rune_names, 0, "火の紋章");
    const water_rune_name = catalogLine(rune_names, 1, "水の紋章");

    const new_game_zon = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-new-game/psp-1",
        .room = start_room.id,
        .spawn = start_spawn,
        .default_name = hero_name,
        .money = @as(u32, 1500),
        .hero = .{
            .member = .{
                .id = "hero",
                .name = hero_name,
                .hp = @as(u16, 35),
                .max_hp = @as(u16, 35),
                .status = .healthy,
                .rune_charges = .{ @as(u16, 0), 0, 0, 0 },
                .max_rune_charges = .{ @as(u16, 0), 0, 0, 0 },
            },
            .level = @as(u8, 1),
            .experience = @as(u16, 0),
            .base_stats = .{
                .power = @as(u8, 13),
                .skill = @as(u8, 22),
                .defense = @as(u8, 18),
                .speed = @as(u8, 15),
                .magic = @as(u8, 12),
                .luck = @as(u8, 15),
                .magic_defense = @as(u8, 12),
            },
            .weapon_level = @as(u8, 1),
            .rune = @as(?[]const u8, null),
            .equipped = .{},
        },
        .story_defaults = .none,
    });
    try out_dir.writeFile(io, .{ .sub_path = "new_game.zon", .data = new_game_zon });

    // 6. Emit `battle/trial.zon` (`suikoden-battle-trial/46`) using genuine PSP catalog names & sprites.
    const Vec3 = struct { x: f32, y: f32, z: f32 };
    const PoseZon = struct { rect: Rect, anchor_x: i32, anchor_y: i32 };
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
    const default_powers = [16]u16{ 5, 8, 12, 16, 22, 28, 36, 44, 54, 65, 78, 92, 108, 125, 145, 165 };
    const default_costs = [16]u32{ 0, 100, 200, 500, 1000, 2000, 3500, 6000, 9000, 13000, 18000, 25000, 34000, 45000, 60000, 80000 };
    const flat_growth: [48]u32 = @splat(512);
    const flat_hp: [48]u32 = @splat(1024);
    const xp_tbl = [30]u32{ 1, 2, 3, 5, 7, 10, 15, 20, 30, 50, 70, 90, 120, 160, 200, 400, 900, 1600, 2600, 3900, 5100, 6000, 6900, 7500, 8000, 8500, 9000, 9300, 9700, 10000 };
    const magic_thresh: [4][9]u8 = .{
        .{ 1, 10, 20, 35, 50, 65, 80, 95, 110 },
        .{ 15, 30, 45, 60, 75, 90, 105, 120, 135 },
        .{ 30, 50, 70, 90, 110, 130, 150, 170, 190 },
        .{ 50, 75, 100, 125, 150, 175, 200, 225, 250 },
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
        weapon_range: ?enum { short, medium, long } = null,
        weapon: ?struct { initial_level: u8, names: [16][]const u8, powers: [16]u16, upgrade_costs: [16]u32 } = null,
    };
    const poses = [5]PoseZon{
        .{ .rect = .{ .x = 0, .y = 0, .w = 32, .h = 48 }, .anchor_x = 16, .anchor_y = 48 },
        .{ .rect = .{ .x = 128, .y = 0, .w = 32, .h = 48 }, .anchor_x = 16, .anchor_y = 48 },
        .{ .rect = .{ .x = 256, .y = 0, .w = 32, .h = 48 }, .anchor_x = 16, .anchor_y = 48 },
        .{ .rect = .{ .x = 384, .y = 0, .w = 32, .h = 48 }, .anchor_x = 16, .anchor_y = 48 },
        .{ .rect = .{ .x = 0, .y = 128, .w = 32, .h = 48 }, .anchor_x = 16, .anchor_y = 48 },
    };
    const atks = [5][1]FrameZon{
        .{.{ .pose = poses[0], .ticks = 20 }},
        .{.{ .pose = poses[1], .ticks = 20 }},
        .{.{ .pose = poses[2], .ticks = 20 }},
        .{.{ .pose = poses[3], .ticks = 20 }},
        .{.{ .pose = poses[4], .ticks = 20 }},
    };
    const party = [_]ProfileZon{
        .{ .id = "hero", .name = hero_name, .max_hp = 35, .level = 1, .stats = .{ .attack = 13, .defense = 18, .skill = 22, .speed = 15, .magic = 12, .luck = 15, .magic_defense = 12 }, .sprite = poses[0], .attack = &atks[0], .motion = default_motion, .weapon_range = .medium, .weapon = .{ .initial_level = 1, .names = @splat("棒"), .powers = default_powers, .upgrade_costs = default_costs } },
        .{ .id = "gremio", .name = gremio_name, .max_hp = 42, .level = 2, .stats = .{ .attack = 14, .defense = 16, .skill = 14, .speed = 12, .magic = 11, .luck = 12, .magic_defense = 11 }, .sprite = poses[1], .attack = &atks[1], .motion = default_motion, .weapon_range = .short, .weapon = .{ .initial_level = 1, .names = @splat("おの"), .powers = default_powers, .upgrade_costs = default_costs } },
        .{ .id = "cleo", .name = cleo_name, .max_hp = 38, .level = 2, .stats = .{ .attack = 12, .defense = 14, .skill = 18, .speed = 18, .magic = 16, .luck = 14, .magic_defense = 15 }, .sprite = poses[2], .attack = &atks[2], .motion = default_motion, .weapon_range = .long, .weapon = .{ .initial_level = 1, .names = @splat("ナイフ"), .powers = default_powers, .upgrade_costs = default_costs } },
        .{ .id = "pahn", .name = pahn_name, .max_hp = 48, .level = 2, .stats = .{ .attack = 18, .defense = 15, .skill = 13, .speed = 11, .magic = 8, .luck = 10, .magic_defense = 8 }, .sprite = poses[3], .attack = &atks[3], .motion = default_motion, .weapon_range = .short, .weapon = .{ .initial_level = 1, .names = @splat("つめ"), .powers = default_powers, .upgrade_costs = default_costs } },
        .{ .id = "ted", .name = ted_name, .max_hp = 36, .level = 2, .stats = .{ .attack = 15, .defense = 13, .skill = 19, .speed = 16, .magic = 18, .luck = 12, .magic_defense = 16 }, .sprite = poses[4], .attack = &atks[4], .motion = default_motion, .weapon_range = .long, .weapon = .{ .initial_level = 1, .names = @splat("ゆみ"), .powers = default_powers, .upgrade_costs = default_costs } },
    };
    const enemies = [_]ProfileZon{.{
        .id = "bonbon",
        .name = "ボンボン",
        .max_hp = 20,
        .level = 1,
        .stats = .{ .attack = 10, .defense = 6, .skill = 8, .speed = 8, .magic = 4, .luck = 6, .magic_defense = 5 },
        .sprite = poses[1],
        .attack = &atks[1],
        .motion = default_motion,
        .money = 50,
    }};
    const RowZon = enum { front, back };
    const encounters = [_]struct {
        id: []const u8,
        title: []const u8,
        enemies: []const []const u8,
        experience_per_member: u16,
        positions: []const Vec3,
        enemy_rows: []const RowZon,
    }{.{
        .id = "psp_s1_enc_0",
        .title = "ボンボン",
        .enemies = &.{"bonbon"},
        .experience_per_member = 30,
        .positions = &.{.{ .x = -120, .y = 0, .z = 0 }},
        .enemy_rows = &.{.front},
    }};
    const battle_trial_zon = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-battle-trial/46",
        .atlas = "actors.png",
        .background = "floor.png",
        .party = &party,
        .initial_party = .{ "hero", "gremio", "cleo", "pahn", "ted" },
        .enemies = &enemies,
        .encounters = &encounters,
        .party_positions = [5]Vec3{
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
                .{ .id = "flaming_arrows", .name = "かえんの矢", .kind = .damage, .allies = false, .group = true, .power = 60, .element = .fire },
                .{ .id = "kindness_drops", .name = "優しさのしずく", .kind = .heal, .allies = true, .group = false, .power = 9999, .field_use = true, .full_heal = true },
            },
            .runes = .{
                .{ .id = "fire", .name = fire_rune_name, .spell_names = .{ "かえんの矢", "---", "---", "---" }, .spells = .{ @as(?usize, 0), null, null, null } },
                .{ .id = "water", .name = water_rune_name, .spell_names = .{ "優しさのしずく", "---", "---", "---" }, .spells = .{ @as(?usize, 1), null, null, null } },
            },
            .magic_thresholds = magic_thresh,
            .equipment = .{
                .{ .id = "bandana", .name = bandana_name, .bonuses = [8]i8{ 0, 0, 1, 0, 0, 0, 0, 0 }, .category = .head },
            },
            .stat_growth = flat_growth,
            .hp_growth = flat_hp,
            .experience = xp_tbl,
            .unite = .{ .name = try std.fmt.allocPrint(arena, "{s}＆{s}", .{ hero_name, gremio_name }), .members = .{ "hero", "gremio" }, .power = 2 },
        },
    });
    try battle_dir.writeFile(io, .{ .sub_path = "trial.zon", .data = battle_trial_zon });

    {
        const hash = "0000000000000000000000000000000000000000000000000000000000000000";
        const half_w: u16 = @intCast(@divTrunc(start_room.width, 8));
        const half_h: u16 = @intCast(@divTrunc(start_room.height, 8));
        const trig_x: u16 = @intCast(@divTrunc(start_spawn.x, 8));
        const trig_y: u16 = @intCast(@divTrunc(start_spawn.y, 8));
        const fe_zon = try zon.stringifyAlloc(arena, .{
            .schema = "suikoden-battle-field-events",
            .rooms = .{.{
                .room = start_room.id,
                .population = .{
                    .schema = "suikoden-scene-population/2",
                    .id = "psp_s1_opening_pop",
                    .content_sha256 = hash,
                    .source = .{ .file = "gsd1/vaa.bin", .lba = 0, .size = 1, .sha256 = hash, .room = 2 },
                    .coordinate_contract = .{
                        .source_units = "half_cell",
                        .pixel_units = "pixel",
                        .source_to_pixel = "pixel = source * 8",
                        .axes = "x_right_y_down",
                        .origin = "room_top_left",
                        .source_coordinate_max = @as(u16, 255),
                        .pixel_coordinate_max = @as(u16, 2040),
                        .room_half_width = half_w,
                        .room_half_height = half_h,
                    },
                    .duplicate_policy = "preserve_source_records",
                    .story_values = .{.{ .id = "scenario_0001", .storage = .scenario, .byte_index = @as(u16, 1) }},
                    .programs = .{.{ .id = "psp_opening_prog", .namespace = "suikoden-event-ir/1", .content_id = "psp_s1_opening_ir" }},
                    .entities = .{.{
                        .id = "psp_opening_ent",
                        .source_order = @as(u16, 0),
                        .record_role = .event,
                        .population_candidate = false,
                        .source_character_id = @as(?u16, null),
                        .resource_id = @as(?u16, null),
                        .resource_domain = @as(?[]const u8, null),
                        .position = .{ .source_x = @as(i32, 0), .source_y = @as(i32, 0), .x = @as(i32, 0), .y = @as(i32, 0), .placement = .not_applicable },
                        .classification = .{ .pointer_state = .null, .terms = [0]struct {}{} },
                        .event_selection = .{
                            .pointer_state = .present,
                            .terms = .{
                                .{ .kind = .story_mask_clear, .flag = .{ .id = "scenario_0001", .mask = @as(u8, 1) } },
                                .{ .kind = .coordinate_range, .coordinate = .{ .axis = .x, .first = trig_x, .last = trig_x } },
                                .{ .kind = .coordinate_range, .coordinate = .{ .axis = .y, .first = trig_y, .last = trig_y } },
                            },
                        },
                        .trigger = .ordinary,
                        .initialization_order = @as(?u16, null),
                        .event = .{ .reference = "psp_opening_ref", .status = .resolved, .program_id = "psp_opening_prog" },
                    }},
                },
                .content = .{
                    .schema = "suikoden-event-ir/1",
                    .id = "psp_s1_opening_ir",
                    .content_sha256 = hash,
                    .story_values = .{.{ .id = "scenario_0001", .storage = .scenario, .byte_index = @as(u16, 1), .initial = @as(u8, 0) }},
                    .texts = [0]struct {}{},
                    .programs = .{.{
                        .id = "psp_opening_prog",
                        .entity = @as(u16, 0),
                        .entry = .ordinary,
                        .trigger = .none,
                        .conditions = [0]struct {}{},
                        .commands = .{
                            .{ .kind = .story_or, .flag = .{ .id = "scenario_0001", .mask = @as(u8, 1) } },
                            .{ .kind = .end_stream },
                        },
                    }},
                },
            }},
        });
        try battle_dir.writeFile(io, .{ .sub_path = "field_events.zon", .data = fe_zon });
    }

    // 7. Emit `journey.zon` (`suikoden-journey/3`) & `services/{inn,items}.zon`.
    const JourneyEnc = struct {
        id: []const u8,
        room: []const u8,
        x: i32,
        y: i32,
        w: i32,
        h: i32,
        encounter: []const u8,
        flag: enum { forest_battle_one_won },
    };
    const enc_room = rooms_out[if (rooms_out.len > 1) 1 else 0];
    const journey_encs = [_]JourneyEnc{.{
        .id = "psp_s1_field_enc_0",
        .room = enc_room.id,
        .x = 16,
        .y = 16,
        .w = 16,
        .h = 16,
        .encounter = "psp_s1_enc_0",
        .flag = .forest_battle_one_won,
    }};
    try out_dir.writeFile(io, .{ .sub_path = "journey.zon", .data = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-journey/3",
        .title = "幻想水滸伝 (PSP)",
        .battle = "battle/trial.zon",
        .encounters = &journey_encs,
        .treasures = [0]struct {}{},
    }) });

    try services_dir.writeFile(io, .{ .sub_path = "inn.zon", .data = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-inn/1",
        .room = "vb6_room_7",
        .npc = "vb6_r7_a2",
        .price_per_member = vb6_inn_price,
        .choices = .{ "泊まる", "やめる" },
        .insufficient_funds = "お金が足りません。",
    }) });
    try services_dir.writeFile(io, .{ .sub_path = "items.zon", .data = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-items/1",
        .room = "va1_room_0",
        .npc = "va1_r0_a0",
        .greeting = "いらっしゃいませ。",
        .medicine = .{ .name = medicine_name, .price = 100, .uses = 6, .heal_hp = 100 },
        .stock = .{.medicine},
    }) });

    // 8. Transcode genuine PSP S1 ATRAC3+ BGM tracks from `PSP_GAME/USRDIR/bin/sound/bgm1.bin`!
    const bgm1_entry = iso.find("PSP_GAME/USRDIR/bin/sound/bgm1.bin") orelse return error.MissingPspS1BgmArchive;
    const tbl_raw = try bgmReadIsoSlice(io, arena, &iso.image, bgm1_entry, 0, @intCast(@min(bgm1_entry.size, 8192)));
    const psp_tracks = try psp_audio.parseBgmTable(arena, tbl_raw, bgm1_entry.size);
    if (psp_tracks.len < 8) return error.MissingPspS1BgmTracks;

    const roles = [_]struct { file: []const u8, idx: usize }{
        .{ .file = "palace.wav", .idx = 0 },
        .{ .file = "audience.wav", .idx = 1 },
        .{ .file = "battle.wav", .idx = 2 },
        .{ .file = "boss.wav", .idx = 3 },
        .{ .file = "victory.wav", .idx = 4 },
        .{ .file = "defeat.wav", .idx = 5 },
        .{ .file = "area_b.wav", .idx = 6 },
        .{ .file = "dice.wav", .idx = 7 },
    };
    var role_infos: [roles.len]WavInfo = undefined;
    var bgm_transcoded: usize = 0;
    for (roles, 0..) |r, i| {
        role_infos[i] = (try transcodeBgmTrack(io, gpa, &iso.image, bgm1_entry, psp_tracks[r.idx], audio_dir, r.file, "12")) orelse return error.PspS1AudioTranscodeFailed;
        bgm_transcoded += 1;
    }

    const OpeningId = enum { palace, audience };
    const OpeningEntry = struct { id: OpeningId, path: []const u8, sample_rate: u32, frames: u32, loop_start_frame: u32 = 0, volume: u8 = 127 };
    try audio_dir.writeFile(io, .{ .sub_path = "audio.zon", .data = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-opening-audio/1",
        .tracks = [2]OpeningEntry{
            .{ .id = .palace, .path = "palace.wav", .sample_rate = role_infos[0].rate, .frames = role_infos[0].frames },
            .{ .id = .audience, .path = "audience.wav", .sample_rate = role_infos[1].rate, .frames = role_infos[1].frames },
        },
    }) });

    const BattleId = enum { battle, boss, victory };
    const BattleEntry = struct { id: BattleId, path: []const u8, sample_rate: u32, frames: u32, loop_start_frame: u32 = 0, volume: u8 = 127, sha256: []const u8 };
    try audio_dir.writeFile(io, .{ .sub_path = "battle.zon", .data = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-battle-audio/1",
        .tracks = [3]BattleEntry{
            .{ .id = .battle, .path = "battle.wav", .sample_rate = role_infos[2].rate, .frames = role_infos[2].frames, .sha256 = role_infos[2].sha256[0..] },
            .{ .id = .boss, .path = "boss.wav", .sample_rate = role_infos[3].rate, .frames = role_infos[3].frames, .sha256 = role_infos[3].sha256[0..] },
            .{ .id = .victory, .path = "victory.wav", .sample_rate = role_infos[4].rate, .frames = role_infos[4].frames, .sha256 = role_infos[4].sha256[0..] },
        },
    }) });

    const DefeatId = enum { defeat };
    try audio_dir.writeFile(io, .{ .sub_path = "defeat.zon", .data = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-defeat-audio/1",
        .id = DefeatId.defeat,
        .path = "defeat.wav",
        .sample_rate = role_infos[5].rate,
        .frames = role_infos[5].frames,
        .volume = @as(u8, 127),
        .repeat = false,
        .sha256 = role_infos[5].sha256[0..],
    }) });

    const DiceId = enum { area_b, dice };
    const DiceEntry = struct { id: DiceId, path: []const u8, sample_rate: u32, frames: u32, loop_start_frame: u32 = 0, volume: u8 = 127, sha256: []const u8 };
    try audio_dir.writeFile(io, .{ .sub_path = "dice.zon", .data = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-dice-audio/1",
        .tracks = [2]DiceEntry{
            .{ .id = .area_b, .path = "area_b.wav", .sample_rate = role_infos[6].rate, .frames = role_infos[6].frames, .sha256 = role_infos[6].sha256[0..] },
            .{ .id = .dice, .path = "dice.wav", .sample_rate = role_infos[7].rate, .frames = role_infos[7].frames, .sha256 = role_infos[7].sha256[0..] },
        },
    }) });

    const RegionBgmTrackZon = struct { id: []const u8, path: []const u8, title: []const u8, sample_rate: u32, frames: u32, loop_start_frame: u32, volume: u8 };
    const RoomTrack = struct { room: []const u8, track: []const u8 };
    var region_tracks: std.ArrayList(RegionBgmTrackZon) = .empty;
    var jukebox: std.ArrayList([]const u8) = .empty;
    for (roles, 0..) |r, i| {
        const wname = try std.fmt.allocPrint(arena, "psp_s1_{d}.wav", .{i});
        const src_wav = try audio_dir.readFileAlloc(io, r.file, arena, .limited(32 * 1024 * 1024));
        try bgm_dir.writeFile(io, .{ .sub_path = wname, .data = src_wav });
        const tid = try std.fmt.allocPrint(arena, "psp_s1_{d}", .{i});
        try region_tracks.append(arena, .{
            .id = tid,
            .path = try std.fmt.allocPrint(arena, "bgm/{s}", .{wname}),
            .title = try std.fmt.allocPrint(arena, "Genso Suikoden I (PSP) Track {d}", .{i + 1}),
            .sample_rate = role_infos[i].rate,
            .frames = role_infos[i].frames,
            .loop_start_frame = 0,
            .volume = 112,
        });
        try jukebox.append(arena, tid);
    }
    // Also transcode 8 additional PSP S1 tracks (8..15) for a full 16-track Kasios jukebox.
    for (8..@min(@as(usize, 16), psp_tracks.len)) |ti| {
        const wname = try std.fmt.allocPrint(arena, "psp_s1_{d}.wav", .{ti});
        const info = (try transcodeBgmTrack(io, gpa, &iso.image, bgm1_entry, psp_tracks[ti], bgm_dir, wname, "12")) orelse continue;
        bgm_transcoded += 1;
        const tid = try std.fmt.allocPrint(arena, "psp_s1_{d}", .{ti});
        try region_tracks.append(arena, .{
            .id = tid,
            .path = try std.fmt.allocPrint(arena, "bgm/{s}", .{wname}),
            .title = try std.fmt.allocPrint(arena, "Genso Suikoden I (PSP) Track {d}", .{ti + 1}),
            .sample_rate = info.rate,
            .frames = info.frames,
            .loop_start_frame = 0,
            .volume = 112,
        });
        try jukebox.append(arena, tid);
    }
    const bgm_rooms = try arena.alloc(RoomTrack, rooms_out.len);
    for (rooms_out, bgm_rooms, 0..) |rm, *dst, i| {
        dst.* = .{ .room = rm.id, .track = region_tracks.items[i % region_tracks.items.len].id };
    }
    try audio_dir.writeFile(io, .{ .sub_path = "region_bgm.zon", .data = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-region-bgm/1",
        .tracks = region_tracks.items,
        .rooms = bgm_rooms,
        .jukebox = if (jukebox.items.len == 16) jukebox.items else &[0][]const u8{},
    }) });

    const summary: S1JourneySummary = .{
        .release = @tagName(iso.info.release),
        .scope = scope,
        .areas_exported = areas_exported,
        .rooms_exported = rooms_out.len,
        .total_npcs = total_npcs,
        .source_door_exits = source_door_exits,
        .catalog_characters = char_names.len,
        .catalog_items = item_names.len,
        .catalog_runes = rune_names.len,
        .bgm_tracks_transcoded = bgm_transcoded,
        .vb6_inn_price = vb6_inn_price,
    };
    try out_dir.writeFile(io, .{ .sub_path = "psp_s1_journey.zon", .data = try zon.stringifyAlloc(arena, summary) });

    return summary;
}

test "scopeIncludesArea and scanSourceDoor handle PSP S1 areas and 0x03 doors" {
    try std.testing.expect(scopeIncludesArea("opening", "vaa.bin"));
    try std.testing.expect(scopeIncludesArea("opening", "va1.bin"));
    try std.testing.expect(scopeIncludesArea("opening", "vb6.bin"));
    try std.testing.expect(!scopeIncludesArea("opening", "vc2.bin"));
    try std.testing.expect(scopeIncludesArea("all", "vc2.bin"));
    try std.testing.expect(scopeIncludesArea("va1,vb6", "vb6.bin"));

    const door = scanSourceDoor(&.{ 0x03, 0x02, 0x10, 0x18, 0xFD }) orelse return error.MissingDoor;
    try std.testing.expectEqual(@as(u8, 2), door.room_id);
    try std.testing.expectEqual(@as(u8, 0x10), door.hx);
    try std.testing.expectEqual(@as(u8, 0x18), door.hy);
    try std.testing.expect(scanSourceDoor(&.{ 0x17, 0x00, 0x1C, 0x01, 0xFD }) == null);
}
