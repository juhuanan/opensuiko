//! Windows PC *Genso Suikoden II* (`Genso_Suikoden2`, Konami Shanghai Simplified
//! Chinese port) `suikoden2-journey/1` campaign compiler (`export-s2-journey`).
//!
//! Pure-Zig reader with zero raylib/platform imports:
//! - PE32 DLL export & section mapper (`area/*.dll`, `gamedata/*.dll`)
//! - `GSD2` archive reader (`ti.dat`, `image.dat`, `alp.dat`)
//! - RGB8/RGBA8 PNG decoder + LSB 1-bit `.alp` mask + box downsampler
//! - Full GBK (`CP936`) -> UTF-8 decoder with inline `0x05..0x09` / `0x0D` / `0x0E` controls
//! - 2D `dialogue_banks`, fork-aware `sliceEventScript`, static `0x0C` & `0x0D`/`0x23` exits
//! - 82-fighter `all.dll` `VARIA` + `table.dll` + Chinese `name/magi/bougu/embl.dll`
//! - `data/sound/seq/*.kss` MS-ADPCM BGM + `STAY.VAB` ADPCM SFX (`44100` Hz stereo)

const std = @import("std");
const audio = @import("compiler_shared").audio;
const avi_frames = @import("compiler_shared").avi_frames;
const rgba_png = @import("compiler_shared").rgba_png;
const s2_lzss = @import("compiler_shared").s2_lzss;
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
    schema: []const u8 = "suikoden2-pc-journey/1",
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

fn readU16(buf: []const u8, off: usize) ?u16 {
    if (off + 2 > buf.len) return null;
    return std.mem.readInt(u16, buf[off..][0..2], .little);
}

fn readU32(buf: []const u8, off: usize) ?u32 {
    if (off + 4 > buf.len) return null;
    return std.mem.readInt(u32, buf[off..][0..4], .little);
}

fn sha256Hex(bytes: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

fn hexEncode(allocator: std.mem.Allocator, bytes: []const u8) ![]u8 {
    const out = try allocator.alloc(u8, bytes.len * 2);
    const digits = "0123456789abcdef";
    for (bytes, 0..) |b, i| {
        out[i * 2] = digits[b >> 4];
        out[i * 2 + 1] = digits[b & 0xF];
    }
    return out;
}

fn hexDecodeBounded(buf: []u8, hex: []const u8) ?[]const u8 {
    if (hex.len % 2 != 0 or hex.len / 2 > buf.len) return null;
    return std.fmt.hexToBytes(buf, hex) catch null;
}

// ---------- PE32 DLL parser ----------

pub const PeDll = struct {
    pub const Section = struct { va: u32, size: u32, raw_off: u32, raw_size: u32 };
    bytes: []const u8,
    image_base: u32,
    export_rva: u32,
    sections: []const Section,

    pub fn parse(allocator: std.mem.Allocator, bytes: []const u8) !PeDll {
        if (bytes.len < 0x40 or bytes[0] != 'M' or bytes[1] != 'Z') return error.InvalidPeHeader;
        const pe = readU32(bytes, 0x3C) orelse return error.InvalidPeHeader;
        if (@as(usize, pe) + 24 + 128 > bytes.len or !std.mem.eql(u8, bytes[pe..][0..4], "PE\x00\x00"))
            return error.InvalidPeHeader;
        const nsec = readU16(bytes, pe + 6) orelse return error.InvalidPeHeader;
        const opt_sz = readU16(bytes, pe + 20) orelse return error.InvalidPeHeader;
        const image_base = readU32(bytes, pe + 24 + 28) orelse return error.InvalidPeHeader;
        const export_rva = readU32(bytes, pe + 24 + 96) orelse 0;
        const sec_off = @as(usize, pe) + 24 + opt_sz;
        if (sec_off + @as(usize, nsec) * 40 > bytes.len) return error.InvalidPeHeader;
        const secs = try allocator.alloc(Section, nsec);
        for (0..nsec) |i| {
            const s = sec_off + i * 40;
            const vsz = readU32(bytes, s + 8) orelse 0;
            const va = readU32(bytes, s + 12) orelse 0;
            const rsz = readU32(bytes, s + 16) orelse 0;
            const roff = readU32(bytes, s + 20) orelse 0;
            secs[i] = .{ .va = va, .size = @max(vsz, rsz), .raw_off = roff, .raw_size = rsz };
        }
        return .{ .bytes = bytes, .image_base = image_base, .export_rva = export_rva, .sections = secs };
    }

    pub fn rvaToOff(self: PeDll, rva: u32) ?usize {
        for (self.sections) |s| {
            if (rva >= s.va and rva < s.va +| s.size) {
                const rel = rva - s.va;
                if (rel < s.raw_size) {
                    const off = @as(usize, s.raw_off) + rel;
                    if (off < self.bytes.len) return off;
                }
                return null;
            }
        }
        return null;
    }

    pub fn vaToOff(self: PeDll, va: u32) ?usize {
        if (va < self.image_base) return null;
        return self.rvaToOff(va - self.image_base);
    }

    pub fn readCStringAtOff(self: PeDll, off: usize) []const u8 {
        if (off >= self.bytes.len) return "";
        const rel = std.mem.indexOfScalar(u8, self.bytes[off..], 0) orelse (self.bytes.len - off);
        return self.bytes[off .. off + rel];
    }

    pub fn findGetDataVa(self: PeDll) !u32 {
        if (self.export_rva == 0) return error.MissingExportDirectory;
        const eo = self.rvaToOff(self.export_rva) orelse return error.InvalidExportDirectory;
        const n_names = readU32(self.bytes, eo + 24) orelse return error.InvalidExportDirectory;
        const a_funcs = readU32(self.bytes, eo + 28) orelse return error.InvalidExportDirectory;
        const a_names = readU32(self.bytes, eo + 32) orelse return error.InvalidExportDirectory;
        const a_ords = readU32(self.bytes, eo + 36) orelse return error.InvalidExportDirectory;
        const fo = self.rvaToOff(a_funcs) orelse return error.InvalidExportDirectory;
        const no = self.rvaToOff(a_names) orelse return error.InvalidExportDirectory;
        const oo = self.rvaToOff(a_ords) orelse return error.InvalidExportDirectory;

        for (0..n_names) |i| {
            const nrva = readU32(self.bytes, no + i * 4) orelse continue;
            const noff = self.rvaToOff(nrva) orelse continue;
            const nm = self.readCStringAtOff(noff);
            if (!std.mem.eql(u8, nm, "GetData") and !std.mem.endsWith(u8, nm, "_GetData")) continue;
            const ord_i = readU16(self.bytes, oo + i * 2) orelse continue;
            const frva = readU32(self.bytes, fo + @as(usize, ord_i) * 4) orelse continue;
            const foff = self.rvaToOff(frva) orelse continue;
            const end = @min(self.bytes.len, foff + 64);
            const code = self.bytes[foff..end];
            var j: usize = 0;
            while (j + 6 <= code.len) : (j += 1) {
                if (code[j] == 0xB8 and code[j + 5] == 0xC3) {
                    const ptr = std.mem.readInt(u32, code[j + 1 ..][0..4], .little);
                    if (self.vaToOff(ptr) != null) return ptr;
                }
            }
        }
        return error.MissingGetDataExport;
    }
};

// ---------- GSD2 archive reader (`ti.dat`, `image.dat`, `alp.dat`) ----------

pub const Gsd2Pack = struct {
    pub const Entry = struct { offset: u32, size: u32 };
    file: std.Io.File,
    map: std.StringHashMapUnmanaged(Entry) = .empty,

    pub fn open(io: std.Io, arena: std.mem.Allocator, root: std.Io.Dir, sub_path: []const u8) !Gsd2Pack {
        var file = try root.openFile(io, sub_path, .{});
        errdefer file.close(io);
        var hdr: [12]u8 = undefined;
        if (try file.readPositionalAll(io, &hdr, 0) != 12) return error.InvalidGsd2Archive;
        if (!std.mem.eql(u8, hdr[0..4], "GSD2")) return error.InvalidGsd2Archive;
        const count = std.mem.readInt(u32, hdr[4..8], .little);
        const tbl_sz = std.mem.readInt(u32, hdr[8..12], .little);
        if (count == 0 or @as(u64, count) * 276 != tbl_sz) return error.InvalidGsd2Archive;
        const tbl = try arena.alloc(u8, tbl_sz);
        if (try file.readPositionalAll(io, tbl, 12) != tbl_sz) return error.InvalidGsd2Archive;

        var map: std.StringHashMapUnmanaged(Entry) = .empty;
        try map.ensureTotalCapacity(arena, count);
        for (0..count) |i| {
            const rec = tbl[i * 276 ..][0..276];
            const nul = std.mem.indexOfScalar(u8, rec[0..260], 0) orelse 260;
            const lower = try std.ascii.allocLowerString(arena, rec[0..nul]);
            const size = std.mem.readInt(u32, rec[260..264], .little);
            const offset = std.mem.readInt(u32, rec[272..276], .little);
            try map.put(arena, lower, .{ .offset = offset, .size = size });
        }
        return .{ .file = file, .map = map };
    }

    pub fn close(self: *Gsd2Pack, io: std.Io) void {
        self.file.close(io);
    }

    pub fn readOptional(self: *const Gsd2Pack, io: std.Io, allocator: std.mem.Allocator, name_lower: []const u8) !?[]u8 {
        const ent = self.map.get(name_lower) orelse return null;
        if (ent.size == 0) return null;
        const buf = try allocator.alloc(u8, ent.size);
        errdefer allocator.free(buf);
        if (try self.file.readPositionalAll(io, buf, ent.offset) != ent.size) return error.ShortGsd2Read;
        return buf;
    }

    pub fn readRequired(self: *const Gsd2Pack, io: std.Io, allocator: std.mem.Allocator, name_lower: []const u8) ![]u8 {
        return (try self.readOptional(io, allocator, name_lower)) orelse error.Gsd2EntryNotFound;
    }
};

// ---------- RGB8 + RGBA8 PNG decoder & box downsampler ----------

pub const DecodedPng = struct { width: u32, height: u32, pixels: []Pixel };

pub fn decodePngRgba(
    allocator: std.mem.Allocator,
    bytes: []const u8,
    magenta_transparent: bool,
) !DecodedPng {
    var input = std.Io.Reader.fixed(bytes);
    if (!std.mem.eql(u8, try input.take(8), "\x89PNG\r\n\x1a\n")) return error.InvalidPng;
    var compressed: std.ArrayList(u8) = .empty;
    defer compressed.deinit(allocator);
    var have_header = false;
    var width: u32 = 0;
    var height: u32 = 0;
    var color_type: u8 = 0;

    while (true) {
        const len = try input.takeInt(u32, .big);
        const kind = try input.take(4);
        const data = try input.take(len);
        var crc = std.hash.Crc32.init();
        crc.update(kind);
        crc.update(data);
        if (crc.final() != try input.takeInt(u32, .big)) return error.InvalidChunkChecksum;
        if (std.mem.eql(u8, kind, "IHDR")) {
            if (have_header or data.len != 13) return error.InvalidPng;
            width = std.mem.readInt(u32, data[0..4], .big);
            height = std.mem.readInt(u32, data[4..8], .big);
            if (width == 0 or height == 0 or width > 4096 or height > 4096) return error.InvalidImageSize;
            const bd = data[8];
            color_type = data[9];
            if (bd != 8 or (color_type != 2 and color_type != 6) or data[10] != 0 or data[11] != 0 or data[12] != 0)
                return error.UnsupportedPng;
            have_header = true;
        } else if (!have_header) {
            return error.InvalidPng;
        } else if (std.mem.eql(u8, kind, "IDAT")) {
            try compressed.appendSlice(allocator, data);
        } else if (std.mem.eql(u8, kind, "IEND")) {
            if (len != 0 or compressed.items.len == 0) return error.InvalidPng;
            break;
        }
    }

    const bpp: usize = if (color_type == 6) 4 else 3;
    const stride = @as(usize, width) * bpp;
    const row_buf = try allocator.alloc(u8, stride);
    defer allocator.free(row_buf);
    const prev_buf = try allocator.alloc(u8, stride);
    defer allocator.free(prev_buf);
    @memset(prev_buf, 0);

    const pixels = try allocator.alloc(Pixel, @as(usize, width) * height);
    errdefer allocator.free(pixels);

    const flate = std.compress.flate;
    const window = try allocator.alloc(u8, flate.max_window_len);
    defer allocator.free(window);
    var payload = std.Io.Reader.fixed(compressed.items);
    var stream = flate.Decompress.init(&payload, .zlib, window);

    for (0..height) |y| {
        const filter = try stream.reader.takeByte();
        if (filter > 4) return error.InvalidPngFilter;
        try stream.reader.readSliceAll(row_buf);
        if (filter != 0) {
            for (row_buf, 0..) |*byte, x| {
                const a: u16 = if (x >= bpp) row_buf[x - bpp] else 0;
                const b: u16 = if (y > 0) prev_buf[x] else 0;
                const c: u16 = if (y > 0 and x >= bpp) prev_buf[x - bpp] else 0;
                const pred: u8 = switch (filter) {
                    1 => @intCast(a),
                    2 => @intCast(b),
                    3 => @intCast((a + b) / 2),
                    4 => paeth: {
                        const pa = @abs(@as(i32, @intCast(b)) - @as(i32, @intCast(c)));
                        const pb = @abs(@as(i32, @intCast(a)) - @as(i32, @intCast(c)));
                        const pc = @abs(@as(i32, @intCast(a)) + @as(i32, @intCast(b)) - 2 * @as(i32, @intCast(c)));
                        break :paeth @intCast(if (pa <= pb and pa <= pc) a else if (pb <= pc) b else c);
                    },
                    else => unreachable,
                };
                byte.* +%= pred;
            }
        }
        for (0..width) |x| {
            const r = row_buf[x * bpp];
            const g = row_buf[x * bpp + 1];
            const b = row_buf[x * bpp + 2];
            const a = if (bpp == 4) row_buf[x * bpp + 3] else 255;
            if (magenta_transparent and r == 255 and g == 0 and b == 255) {
                pixels[y * width + x] = .{ 0, 0, 0, 0 };
            } else {
                pixels[y * width + x] = .{ r, g, b, a };
            }
        }
        @memcpy(prev_buf, row_buf);
    }

    return .{ .width = width, .height = height, .pixels = pixels };
}

fn downsampleBox(allocator: std.mem.Allocator, src: []const Pixel, sw: u32, sh: u32, dw: u32, dh: u32) ![]Pixel {
    const out = try allocator.alloc(Pixel, @as(usize, dw) * dh);
    for (0..dh) |dy| {
        const sy0: usize = (dy * sh) / dh;
        const sy1: usize = @max(sy0 + 1, ((dy + 1) * sh) / dh);
        for (0..dw) |dx| {
            const sx0: usize = (dx * sw) / dw;
            const sx1: usize = @max(sx0 + 1, ((dx + 1) * sw) / dw);
            var sr: u32 = 0;
            var sg: u32 = 0;
            var sb: u32 = 0;
            var sa: u32 = 0;
            var cnt: u32 = 0;
            for (sy0..sy1) |y| {
                for (sx0..sx1) |x| {
                    const p = src[y * sw + x];
                    sr += p[0];
                    sg += p[1];
                    sb += p[2];
                    sa += p[3];
                    cnt += 1;
                }
            }
            out[dy * dw + dx] = .{
                @intCast(sr / cnt),
                @intCast(sg / cnt),
                @intCast(sb / cnt),
                @intCast(sa / cnt),
            };
        }
    }
    return out;
}

fn cropFirstSprite(allocator: std.mem.Allocator, img: DecodedPng, cw: u32, ch: u32) !struct { w: u32, h: u32, pixels: []Pixel } {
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
    const out = try allocator.alloc(Pixel, @as(usize, sub_w) * sub_h);
    for (0..sub_h) |y| {
        const src = img.pixels[(by + @as(u32, @intCast(y))) * img.width + bx ..][0..sub_w];
        @memcpy(out[y * sub_w ..][0..sub_w], src);
    }
    return .{ .w = sub_w, .h = sub_h, .pixels = out };
}

fn cropCell(allocator: std.mem.Allocator, img: DecodedPng, gx: u32, gy: u32, cw: u32, ch: u32) !?[]Pixel {
    const ox = gx * cw;
    const oy = gy * ch;
    if (ox + cw > img.width or oy + ch > img.height) return null;
    var non_empty = false;
    const out = try allocator.alloc(Pixel, @as(usize, cw) * ch);
    for (0..ch) |y| {
        const src = img.pixels[(oy + @as(u32, @intCast(y))) * img.width + ox ..][0..cw];
        for (src) |px| if (px[3] != 0) {
            non_empty = true;
            break;
        };
        @memcpy(out[y * cw ..][0..cw], src);
    }
    if (!non_empty) {
        allocator.free(out);
        return null;
    }
    return out;
}

// ---------- GBK (CP936) decoder & inline dialogue cleaner ----------

pub fn decodeGbkToUtf8(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, raw.len * 2);

    var i: usize = 0;
    while (i < raw.len) {
        const b = raw[i];
        if (b < 0x80) {
            try out.append(allocator, b);
            i += 1;
            continue;
        }
        if (b >= 0x81 and b <= 0xFE and i + 1 < raw.len) {
            const t = raw[i + 1];
            if (t >= 0x40 and t <= 0xFE and t != 0x7F) {
                const ti: usize = if (t < 0x7F) (t - 0x40) else (t - 0x41);
                const cp = gbk_table[@as(usize, b - 0x81) * 190 + ti];
                if (cp != 0) {
                    var buf: [4]u8 = undefined;
                    if (std.unicode.utf8Encode(@intCast(cp), &buf)) |n| {
                        try out.appendSlice(allocator, buf[0..n]);
                    } else |_| {
                        try out.append(allocator, '?');
                    }
                    i += 2;
                    continue;
                }
            }
        }
        try out.append(allocator, '?');
        i += 1;
    }
    return out.toOwnedSlice(allocator);
}

pub fn decodePcS2Dialogue(allocator: std.mem.Allocator, buf: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var gbk_chunk: std.ArrayList(u8) = .empty;
    defer gbk_chunk.deinit(allocator);

    const flushGbk = struct {
        fn run(a: std.mem.Allocator, dst: *std.ArrayList(u8), src: *std.ArrayList(u8)) !void {
            if (src.items.len == 0) return;
            const utf8 = try decodeGbkToUtf8(a, src.items);
            defer a.free(utf8);
            try dst.appendSlice(a, utf8);
            src.clearRetainingCapacity();
        }
    }.run;

    var i: usize = 0;
    while (i < buf.len and i < 2048) {
        const b = buf[i];
        if (b == 0x00) break;
        if (b == 0x05 or b == 0x06 or b == 0x07 or b == 0x08 or b == 0x09) {
            try flushGbk(allocator, &out, &gbk_chunk);
            const arg: u8 = if (i + 1 < buf.len) buf[i + 1] else 0;
            if (b == 0x05 and arg == 0x00) {
                try out.appendSlice(allocator, "主人公");
            }
            i += @min(@as(usize, 2), buf.len - i);
            continue;
        }
        if (b == 0x0D) {
            try flushGbk(allocator, &out, &gbk_chunk);
            try out.appendSlice(allocator, "\n---\n");
            i += 1;
            continue;
        }
        if (b == 0x0E or b == '\n') {
            try flushGbk(allocator, &out, &gbk_chunk);
            try out.append(allocator, '\n');
            i += 1;
            continue;
        }
        if (b < 0x20) {
            try flushGbk(allocator, &out, &gbk_chunk);
            i += 1;
            continue;
        }
        if (b >= 0x81 and i + 1 < buf.len) {
            try gbk_chunk.appendSlice(allocator, buf[i .. i + 2]);
            i += 2;
            continue;
        }
        try gbk_chunk.append(allocator, b);
        i += 1;
    }
    try flushGbk(allocator, &out, &gbk_chunk);
    return out.toOwnedSlice(allocator);
}

// ---------- Area DLL decoding & room rendering ----------

pub fn isPcS2WorldDll(name: []const u8) bool {
    if (name.len != 6) return false;
    if (!std.ascii.eqlIgnoreCase(name[2..6], ".dll")) return false;
    const c0 = std.ascii.toLower(name[0]);
    const c1 = std.ascii.toLower(name[1]);
    return c0 == 'w' and ((c1 >= 'a' and c1 <= 'e') or (c1 >= 'g' and c1 <= 'k'));
}

pub fn isPcS2AreaDll(name: []const u8) bool {
    if (name.len != 8) return false;
    if (!std.ascii.eqlIgnoreCase(name[4..8], ".dll")) return false;
    const c0 = std.ascii.toLower(name[0]);
    const c1 = std.ascii.toLower(name[1]);
    return c0 == 'v' and c1 >= 'a' and c1 <= 'k' and
        std.ascii.isDigit(name[2]) and std.ascii.isDigit(name[3]);
}

pub fn areaRegionAndNumber(name: []const u8) ?struct { region: u8, area: u8 } {
    if (isPcS2WorldDll(name)) {
        const area: u8 = std.ascii.toLower(name[1]) - 'a';
        return .{ .region = 12, .area = area };
    }
    if (!isPcS2AreaDll(name)) return null;
    const reg: u8 = std.ascii.toLower(name[1]) - 'a' + 1;
    const num = std.fmt.parseInt(u8, name[2..4], 10) catch return null;
    if (num == 0) return null;
    return .{ .region = reg, .area = num };
}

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
    const stem = if (name.len > 4 and std.ascii.eqlIgnoreCase(name[name.len - 4 ..], ".dll"))
        name[0 .. name.len - 4]
    else
        name;
    const is_world = isPcS2WorldDll(name);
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
            for (ids) |id| if (std.ascii.eqlIgnoreCase(stem, id)) break :blk true;
            break :blk false;
        },
    };
}

fn nextObjectBound(bounds: []const usize, off: usize, max_len: usize, sec_len: usize) usize {
    const cap = @min(sec_len, off +| max_len);
    for (bounds) |b| if (b > off) return @min(b, cap);
    return cap;
}

pub fn sliceEventScript(bounds: []const usize, sec: []const u8, script_off: usize) ?[]const u8 {
    if (script_off == 0 or script_off >= sec.len) return null;
    const limit = nextObjectBound(bounds, script_off, 8192, sec.len);
    const end_rel = std.mem.lastIndexOf(u8, sec[script_off..limit], &.{ 0xFF, 0xFE }) orelse return null;
    return sec[script_off .. script_off + end_rel + 2];
}

const PcActorSpawn = struct { slot: u8, char_id: u16, x: i32, y: i32, facing: u8, visible: bool };
const PcSceneData = struct { scene_index: u8, room_idx: u8, encounter_gate: u16, actors: []PcActorSpawn, events: []S2EventsEntryZon };
const DecodedPcArea = struct {
    region: u8,
    area: u8,
    area_id: []const u8,
    pe: PeDll,
    room_ptrs: []usize,
    scenes: []PcSceneData,
    dialogues: [][]u8,
    dialogue_banks: [][][]u8,
};

fn decodePcArea(
    arena: std.mem.Allocator,
    raw: []const u8,
    name: []const u8,
) !DecodedPcArea {
    const reg_area = areaRegionAndNumber(name) orelse return error.InvalidS2AreaName;
    const pe = try PeDll.parse(arena, raw);
    const gd_va = try pe.findGetDataVa();
    const gd_off = pe.vaToOff(gd_va) orelse return error.InvalidGetDataPtr;

    const top0_va = readU32(raw, gd_off + 0) orelse return error.InvalidPcS2AreaHeader;
    const n_rooms = readU32(raw, gd_off + 4) orelse return error.InvalidPcS2AreaHeader;
    const room_tbl_va = readU32(raw, gd_off + 8) orelse return error.InvalidPcS2AreaHeader;
    if (n_rooms == 0 or n_rooms > 64) return error.InvalidPcS2AreaHeader;

    const top0_off = pe.vaToOff(top0_va) orelse return error.InvalidPcS2AreaHeader;
    const rtbl_off = pe.vaToOff(room_tbl_va) orelse return error.InvalidPcS2AreaHeader;
    var room_ptrs_list: std.ArrayList(usize) = .empty;
    for (0..n_rooms) |ri| {
        const rva = readU32(raw, rtbl_off + ri * 4) orelse break;
        const roff = pe.vaToOff(rva) orelse break;
        try room_ptrs_list.append(arena, roff);
    }
    if (room_ptrs_list.items.len == 0) return error.InvalidPcS2AreaHeader;
    const room_ptrs = try room_ptrs_list.toOwnedSlice(arena);

    const sc_tbl_va = readU32(raw, top0_off + 0) orelse 0;
    const dlg_va = readU32(raw, top0_off + 4) orelse 0;
    const sc_off_opt = pe.vaToOff(sc_tbl_va);
    const dlg_off_opt = pe.vaToOff(dlg_va);

    // Count scenes safely from `sc_tbl`.
    var n_scenes: usize = 0;
    if (sc_off_opt) |sc_off| {
        for (0..64) |si| {
            const base = sc_off + si * 24;
            if (base + 24 > raw.len) break;
            if (dlg_off_opt) |doff| if (doff > sc_off and base >= doff) break;
            if (top0_off > sc_off and base >= top0_off) break;
            const r_idx = raw[base];
            const ev_cnt = readU16(raw, base + 10) orelse break;
            const act_va = readU32(raw, base + 16) orelse break;
            const ev_va = readU32(raw, base + 20) orelse break;
            if (r_idx >= room_ptrs.len or ev_cnt > 512) break;
            if (ev_cnt > 0 and pe.vaToOff(ev_va) == null) break;
            if (ev_va != 0 and pe.vaToOff(ev_va) == null) break;
            if (act_va != 0 and pe.vaToOff(act_va) == null) break;
            n_scenes += 1;
        }
    }

    var bounds: std.ArrayList(usize) = .empty;
    for ([_]usize{ gd_off, top0_off, rtbl_off, raw.len }) |b| try bounds.append(arena, b);
    if (sc_off_opt) |b| try bounds.append(arena, b);
    if (dlg_off_opt) |b| try bounds.append(arena, b);
    for (room_ptrs) |rp| try bounds.append(arena, rp);
    if (sc_off_opt) |sc_off| {
        for (0..n_scenes) |si| {
            const base = sc_off + si * 24;
            const ev_cnt: usize = readU16(raw, base + 10) orelse 0;
            const act_va = readU32(raw, base + 16) orelse 0;
            const ev_va = readU32(raw, base + 20) orelse 0;
            if (pe.vaToOff(act_va)) |ao| try bounds.append(arena, ao);
            if (pe.vaToOff(ev_va)) |eo| {
                try bounds.append(arena, eo);
                for (0..ev_cnt) |ei| {
                    const eb = eo + ei * 12;
                    if (eb + 12 > raw.len) break;
                    const pva = readU32(raw, eb + 4) orelse break;
                    const sva = readU32(raw, eb + 8) orelse break;
                    if (pe.vaToOff(pva)) |po| try bounds.append(arena, po);
                    if (pe.vaToOff(sva)) |so| try bounds.append(arena, so);
                }
            }
        }
    }
    std.mem.sort(usize, bounds.items, {}, std.sort.asc(usize));

    // Parse 2D `dialogue_banks` (`dlg_off` -> `bank_ptr` -> `line_ptr` -> GBK).
    var dialogues_flat: std.ArrayList([]u8) = .empty;
    var dialogue_banks: [][][]u8 = &.{};
    if (dlg_off_opt) |dlg_off| {
        if (rtbl_off > dlg_off and rtbl_off - dlg_off <= 512) {
            const n_banks = (rtbl_off - dlg_off) / 4;
            var b_offs = try arena.alloc(?usize, n_banks);
            var valid_banks: usize = 0;
            for (0..n_banks) |bi| {
                const bva = readU32(raw, dlg_off + bi * 4) orelse 0;
                const bo = if (bva != 0) pe.vaToOff(bva) else null;
                b_offs[bi] = bo;
                if (bo) |o| {
                    try bounds.append(arena, o);
                    valid_banks += 1;
                }
            }
            if (valid_banks > 0) {
                std.mem.sort(usize, bounds.items, {}, std.sort.asc(usize));
                dialogue_banks = try arena.alloc([][]u8, n_banks);
                for (b_offs, 0..) |bo_opt, bi| {
                    const bo = bo_opt orelse {
                        dialogue_banks[bi] = &.{};
                        continue;
                    };
                    const limit = nextObjectBound(bounds.items, bo, 4096, raw.len);
                    var lines: std.ArrayList([]u8) = .empty;
                    var cur = bo;
                    while (cur + 4 <= limit and lines.items.len < 1024) : (cur += 4) {
                        const sp = readU32(raw, cur) orelse break;
                        if (sp == 0) break;
                        const so = pe.vaToOff(sp) orelse break;
                        const txt = try decodePcS2Dialogue(arena, raw[so..]);
                        try lines.append(arena, txt);
                        if (txt.len > 0) try dialogues_flat.append(arena, txt);
                    }
                    dialogue_banks[bi] = try lines.toOwnedSlice(arena);
                }
            }
        }
    }

    var scenes: std.ArrayList(PcSceneData) = .empty;
    if (sc_off_opt) |sc_off| {
        for (0..n_scenes) |si| {
            const base = sc_off + si * 24;
            const room_idx = raw[base];
            const enc_gate = readU16(raw, base + 2) orelse 0;
            const act_cnt: usize = @min(@as(usize, raw[base + 8]), 56);
            const ev_cnt: usize = @min(@as(usize, readU16(raw, base + 10) orelse 0), 512);
            const act_va = readU32(raw, base + 16) orelse 0;
            const ev_va = readU32(raw, base + 20) orelse 0;

            var actors: std.ArrayList(PcActorSpawn) = .empty;
            if (pe.vaToOff(act_va)) |ao| {
                for (0..act_cnt) |ai| {
                    const ab = ao + ai * 20;
                    if (ab + 20 > raw.len) break;
                    const cid = readU16(raw, ab + 6) orelse break;
                    const hx = readU16(raw, ab + 12) orelse 0;
                    const hy = readU16(raw, ab + 14) orelse 0;
                    try actors.append(arena, .{
                        .slot = @intCast(8 + ai),
                        .char_id = cid,
                        .x = @as(i32, hx) * 8,
                        .y = @as(i32, hy) * 8,
                        .facing = raw[ab + 8] & 3,
                        .visible = raw[ab + 1] != 0,
                    });
                }
            }

            var events: std.ArrayList(S2EventsEntryZon) = .empty;
            if (pe.vaToOff(ev_va)) |eo| {
                for (0..ev_cnt) |ei| {
                    const eb = eo + ei * 12;
                    if (eb + 12 > raw.len) break;
                    const trig = readU32(raw, eb) orelse break;
                    const pred_va = readU32(raw, eb + 4) orelse break;
                    const script_va = readU32(raw, eb + 8) orelse break;
                    const pred_off = pe.vaToOff(pred_va) orelse break;
                    const script_off = pe.vaToOff(script_va) orelse break;
                    if (trig > 0xFF) break;

                    const pred_limit = nextObjectBound(bounds.items, pred_off, 128, raw.len);
                    var pe_pos = pred_off;
                    while (pe_pos < pred_limit and raw[pe_pos] != 0xFF) : (pe_pos += 1) {}
                    if (pe_pos >= pred_limit or raw[pe_pos] != 0xFF) break;

                    const script_slice = sliceEventScript(bounds.items, raw, script_off) orelse break;
                    try events.append(arena, .{
                        .trigger_mask = @truncate(trig),
                        .predicate_hex = try hexEncode(arena, raw[pred_off .. pe_pos + 1]),
                        .script_hex = try hexEncode(arena, script_slice),
                    });
                }
            }

            try scenes.append(arena, .{
                .scene_index = @intCast(si),
                .room_idx = room_idx,
                .encounter_gate = enc_gate,
                .actors = try actors.toOwnedSlice(arena),
                .events = try events.toOwnedSlice(arena),
            });
        }
    }

    const stem = if (name.len > 4) name[0 .. name.len - 4] else name;
    const area_id = try std.ascii.allocUpperString(arena, stem);
    return .{
        .region = reg_area.region,
        .area = reg_area.area,
        .area_id = area_id,
        .pe = pe,
        .room_ptrs = room_ptrs,
        .scenes = try scenes.toOwnedSlice(arena),
        .dialogues = try dialogues_flat.toOwnedSlice(arena),
        .dialogue_banks = dialogue_banks,
    };
}

const RenderedPcRoom = struct {
    width: i32,
    height: i32,
    pixels: []Pixel,
    walkable: []u8,
};

fn loadPcTileSheet(
    io: std.Io,
    arena: std.mem.Allocator,
    img_key: []const u8,
    ti_pack: *const Gsd2Pack,
    img_pack: *const Gsd2Pack,
    alp_pack: *const Gsd2Pack,
) !?[]Pixel {
    // Format: `IMG|area_a\va01\va02_14_map.xml*0`
    const payload = if (std.mem.startsWith(u8, img_key, "IMG|")) img_key[4..] else img_key;
    const star = std.mem.indexOfScalar(u8, payload, '*') orelse return null;
    const rel_xml = payload[0..star];
    const idx = std.fmt.parseInt(usize, payload[star + 1 ..], 10) catch return null;
    const xml_pos = std.mem.indexOf(u8, rel_xml, ".xml") orelse return null;
    const txt_key = try std.fmt.allocPrint(arena, "\\{s}.txt", .{rel_xml[0..xml_pos]});
    const txt_lower = try std.ascii.allocLowerString(arena, txt_key);
    const txt_bytes = (try ti_pack.readOptional(io, arena, txt_lower)) orelse return null;

    var cur_line: usize = 0;
    var tex_stem: ?[]const u8 = null;
    var it = std.mem.splitScalar(u8, txt_bytes, '\n');
    while (it.next()) |raw_l| {
        const line = std.mem.trim(u8, raw_l, " \t\r\n");
        if (line.len == 0) continue;
        if (cur_line == idx) {
            tex_stem = line;
            break;
        }
        cur_line += 1;
    }
    const stem = tex_stem orelse return null;
    const png_key = try std.ascii.allocLowerString(arena, try std.fmt.allocPrint(arena, "\\{s}.png", .{stem}));
    const png_bytes = (try img_pack.readOptional(io, arena, png_key)) orelse return null;
    const dec = decodePngRgba(arena, png_bytes, true) catch return null;
    if (dec.width != 128 or dec.height != 128) return null;

    const alp_key = try std.ascii.allocLowerString(arena, try std.fmt.allocPrint(arena, "\\{s}.alp", .{stem}));
    if (try alp_pack.readOptional(io, arena, alp_key)) |alp| {
        if (alp.len == 2048) {
            for (0..128 * 128) |pi| {
                const bit = (alp[pi >> 3] >> @intCast(pi & 7)) & 1;
                if (bit != 0 and dec.pixels[pi][3] > 0) {
                    dec.pixels[pi][3] = 128;
                }
            }
        }
    }
    return dec.pixels;
}

fn renderPcRoom(
    io: std.Io,
    aa: std.mem.Allocator,
    pe: PeDll,
    r_off: usize,
    is_world_8x8: bool,
    ti_pack: *const Gsd2Pack,
    img_pack: *const Gsd2Pack,
    alp_pack: *const Gsd2Pack,
) !RenderedPcRoom {
    const raw = pe.bytes;
    if (r_off + 64 > raw.len) return error.InvalidPcS2RoomHeader;
    const width = readU16(raw, r_off + 0) orelse return error.InvalidPcS2RoomHeader;
    const height = readU16(raw, r_off + 2) orelse return error.InvalidPcS2RoomHeader;
    const nlayers = raw[r_off + 4];
    const lhdrs_va = readU32(raw, r_off + 8) orelse return error.InvalidPcS2RoomHeader;
    const n_pages = readU32(raw, r_off + 12) orelse return error.InvalidPcS2RoomHeader;
    const keys_va = readU32(raw, r_off + 20) orelse return error.InvalidPcS2RoomHeader;
    const ldata_va = readU32(raw, r_off + 24) orelse return error.InvalidPcS2RoomHeader;
    const coll_va = readU32(raw, r_off + 40) orelse 0;

    const tile_px: usize = if (is_world_8x8) 8 else 16;
    if (width == 0 or height == 0 or width > 4096 or height > 4096 or (width % tile_px) != 0 or (height % tile_px) != 0)
        return error.InvalidPcS2RoomDimensions;
    if (nlayers == 0 or nlayers > 16 or n_pages == 0 or n_pages > 64)
        return error.InvalidPcS2RoomHeader;

    const lhdrs_off = pe.vaToOff(lhdrs_va) orelse return error.InvalidPcS2RoomHeader;
    const keys_off = pe.vaToOff(keys_va) orelse return error.InvalidPcS2RoomHeader;
    const ldata_off = pe.vaToOff(ldata_va) orelse return error.InvalidPcS2RoomHeader;

    const sheets = try aa.alloc(?[]Pixel, n_pages);
    for (0..n_pages) |pi| {
        const kva = readU32(raw, keys_off + pi * 4) orelse {
            sheets[pi] = null;
            continue;
        };
        const ko = pe.vaToOff(kva) orelse {
            sheets[pi] = null;
            continue;
        };
        sheets[pi] = try loadPcTileSheet(io, aa, pe.readCStringAtOff(ko), ti_pack, img_pack, alp_pack);
    }

    const tw_room: usize = width / tile_px;
    const th_room: usize = height / tile_px;
    const LayerMeta = struct { z: u16, idx: usize, tw: usize, th: usize, tiles: ?[]const u8 };
    const layers = try aa.alloc(LayerMeta, nlayers);
    for (0..nlayers) |li| {
        const lho = pe.vaToOff(readU32(raw, lhdrs_off + li * 4) orelse 0) orelse return error.InvalidPcS2RoomHeader;
        const lw = readU16(raw, lho + 4) orelse width;
        const lh = readU16(raw, lho + 6) orelse height;
        const z = readU16(raw, lho + 10) orelse 0;
        const ltw: usize = if (lw > 0 and (lw % tile_px) == 0) lw / tile_px else tw_room;
        const lth: usize = if (lh > 0 and (lh % tile_px) == 0) lh / tile_px else th_room;
        var decoded_tiles: ?[]const u8 = null;
        if (pe.vaToOff(readU32(raw, ldata_off + li * 4) orelse 0)) |ld_off| {
            if (s2_lzss.decodeContainer(aa, raw, ld_off)) |dec| {
                if (dec.output.len == ltw * lth * 2) decoded_tiles = dec.output;
            } else |_| {}
        }
        layers[li] = .{ .z = z, .idx = li, .tw = ltw, .th = lth, .tiles = decoded_tiles };
    }

    const sortFn = struct {
        fn less(_: void, lhs: LayerMeta, rhs: LayerMeta) bool {
            if (lhs.z != rhs.z) return lhs.z > rhs.z;
            return lhs.idx < rhs.idx;
        }
    }.less;
    std.mem.sort(LayerMeta, layers, {}, sortFn);

    const pixels = try aa.alloc(Pixel, @as(usize, width) * height);
    @memset(pixels, .{ 0, 0, 0, 255 });

    for (layers, 0..) |layer, draw_ord| {
        const tmap = layer.tiles orelse continue;
        const draw_th = @min(th_room, layer.th);
        const draw_tw = @min(tw_room, layer.tw);
        for (0..draw_th) |ty| {
            for (0..draw_tw) |tx| {
                const k = ty * layer.tw + tx;
                const tid = std.mem.readInt(u16, tmap[k * 2 ..][0..2], .little);
                if (is_world_8x8) {
                    if ((tid & 0xF000) != 0) continue;
                } else {
                    if (tid == 0 or (tid & 0xF000) != 0) continue;
                }
                const sh_idx: usize = if (is_world_8x8) (tid >> 8) else (tid >> 6);
                const t_in: usize = if (is_world_8x8) (tid & 0xFF) else (tid & 0x3F);
                if (sh_idx >= sheets.len) continue;
                const sheet = sheets[sh_idx] orelse continue;
                const gx0: usize = if (is_world_8x8) (t_in & 15) * 8 else (t_in & 7) * 16;
                const gy0: usize = if (is_world_8x8) (t_in >> 4) * 8 else (t_in >> 3) * 16;
                for (0..tile_px) |py| {
                    const srow = (gy0 + py) * 128 + gx0;
                    const drow = (ty * tile_px + py) * width + tx * tile_px;
                    for (0..tile_px) |px| {
                        const sp = sheet[srow + px];
                        if (sp[3] == 0) continue;
                        const dst = &pixels[drow + px];
                        if (draw_ord > 0 and sp[3] < 200) {
                            dst[0] = @intCast(@min(@as(u16, 255), @as(u16, dst[0]) + @as(u16, sp[0]) / 2));
                            dst[1] = @intCast(@min(@as(u16, 255), @as(u16, dst[1]) + @as(u16, sp[1]) / 2));
                            dst[2] = @intCast(@min(@as(u16, 255), @as(u16, dst[2]) + @as(u16, sp[2]) / 2));
                            dst[3] = 255;
                        } else {
                            dst.* = .{ sp[0], sp[1], sp[2], 255 };
                        }
                    }
                }
            }
        }
    }

    const cw: usize = if (is_world_8x8) tw_room else tw_room * 2;
    const ch: usize = if (is_world_8x8) th_room else th_room * 2;
    const walkable = try aa.alloc(u8, cw * ch);
    @memset(walkable, '1');
    if (pe.vaToOff(coll_va)) |co| {
        var coll_sels: std.ArrayList([]const u8) = .empty;
        for (0..32) |ci| {
            const cva = readU32(raw, co + ci * 4) orelse break;
            const cp_off = pe.vaToOff(cva) orelse break;
            if (cp_off + 64 > raw.len) break;
            try coll_sels.append(aa, raw[cp_off .. cp_off + 64]);
        }
        if (coll_sels.items.len > 0) {
            if (is_world_8x8) {
                if (layers[0].tiles) |tmap| {
                    const raw_terrain = try aa.alloc(u8, cw * ch);
                    @memset(raw_terrain, '1');
                    const draw_th = @min(ch, layers[0].th);
                    const draw_tw = @min(cw, layers[0].tw);
                    for (0..draw_th) |ty| {
                        for (0..draw_tw) |tx| {
                            const tid = std.mem.readInt(u16, tmap[(ty * layers[0].tw + tx) * 2 ..][0..2], .little);
                            const page: usize = if ((tid & 0xF000) != 0) n_pages else (tid >> 8);
                            if (page >= coll_sels.items.len) continue;
                            const tile_idx: usize = tid & 0xFF;
                            const cbyte = coll_sels.items[page][tile_idx / 4];
                            const shift: u3 = @intCast(6 - (tile_idx % 4) * 2);
                            raw_terrain[ty * cw + tx] = if (((cbyte >> shift) & 1) == 0) '1' else '0';
                        }
                    }
                    for (0..ch) |y| {
                        const r = (y -| 1) * cw;
                        for (walkable[y * cw ..][0..cw], 0..) |*cell, x| {
                            const west = if (r + x == 0) '0' else raw_terrain[r + x - 1];
                            cell.* = if (west == '1' and raw_terrain[r + x] == '1') '1' else '0';
                        }
                    }
                }
            } else {
                for (layers) |layer| {
                    const tmap = layer.tiles orelse continue;
                    const draw_th = @min(th_room, layer.th);
                    const draw_tw = @min(tw_room, layer.tw);
                    for (0..draw_th) |ty| {
                        for (0..draw_tw) |tx| {
                            const tid = std.mem.readInt(u16, tmap[(ty * layer.tw + tx) * 2 ..][0..2], .little);
                            if (tid == 0) continue;
                            const is_coll_only = (tid & 0xF000) != 0;
                            const page_idx: usize = if (is_coll_only) n_pages else (tid >> 6);
                            const tile_in_page: usize = if (is_coll_only) ((tid & 0x0FFF) % 64) else (tid & 0x3F);
                            if (page_idx >= coll_sels.items.len) continue;
                            const cpage = coll_sels.items[page_idx];
                            const tcol = tile_in_page & 7;
                            const trow = (tile_in_page >> 3) & 7;
                            for (0..2) |qy| {
                                for (0..2) |qx| {
                                    const hx = tcol * 2 + qx;
                                    const hy = trow * 2 + qy;
                                    const cbyte = cpage[hy * 4 + (hx >> 2)];
                                    const shift: u3 = @intCast(6 - (hx & 3) * 2);
                                    const v: u8 = (cbyte >> shift) & 0x03;
                                    if ((v & 1) != 0) walkable[(ty * 2 + qy) * cw + (tx * 2 + qx)] = '0';
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    return .{ .width = width, .height = height, .pixels = pixels, .walkable = walkable };
}

// ---------- Warps, spawns, audio & gamedata helpers ----------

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
        return error.InvalidPcBgmWav;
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
    return error.InvalidPcBgmWav;
}

fn transcodeKssTrack(
    io: std.Io,
    allocator: std.mem.Allocator,
    seq_dir: std.Io.Dir,
    kss_name: []const u8,
    out_dir: std.Io.Dir,
    wav_name: []const u8,
    max_secs: []const u8,
) !?WavInfo {
    const kss_raw = seq_dir.readFileAlloc(io, kss_name, allocator, .limited(32 * 1024 * 1024)) catch return null;
    defer allocator.free(kss_raw);
    if (kss_raw.len < 44 or !std.mem.eql(u8, kss_raw[0..4], "RIFF")) return null;
    kss_raw[20] = 0x02; // Patch PC Konami `fmt_tag == 0` -> standard Microsoft ADPCM (`0x0002`)
    kss_raw[21] = 0x00;

    var tmp_buf: [160]u8 = undefined;
    const tmp_name = std.fmt.bufPrint(&tmp_buf, ".tmp-{s}.kss.wav", .{std.fs.path.basename(wav_name)}) catch ".tmp-bgm.kss.wav";
    try out_dir.writeFile(io, .{ .sub_path = tmp_name, .data = kss_raw });
    defer out_dir.deleteFile(io, tmp_name) catch {};
    avi_frames.runFfmpeg(allocator, io, out_dir, &.{
        "ffmpeg", "-y", "-loglevel", "error", "-t", max_secs, "-f", "wav", "-i", tmp_name, "-ar", "32000", "-ac", "2", "-acodec", "pcm_s16le", wav_name,
    }) catch return null;
    const wav = out_dir.readFileAlloc(io, wav_name, allocator, .limited(32 * 1024 * 1024)) catch return null;
    defer allocator.free(wav);
    return readWavInfo(wav) catch null;
}

pub const VabExtent = struct { offset: usize, size: usize };

pub fn parseStayVabSizes(allocator: std.mem.Allocator, vab: []const u8) ![]VabExtent {
    const hdr_off: usize = if (vab.len >= 32 and std.mem.eql(u8, vab[0..4], "pBAV"))
        0
    else if (vab.len >= 36 and std.mem.eql(u8, vab[4..8], "pBAV"))
        4
    else
        return error.InvalidVabHeader;

    const ps = readU16(vab, hdr_off + 18) orelse return error.InvalidVabHeader;
    const vs = readU16(vab, hdr_off + 22) orelse return error.InvalidVabHeader;
    const st_off = hdr_off + 32 + 128 * 16 + @as(usize, ps) * 512;
    const vb_off = st_off + 256 * 2;
    if (vb_off > vab.len) return error.InvalidVabHeader;

    var out: std.ArrayList(VabExtent) = .empty;
    var cursor = vb_off;
    for (1..@as(usize, vs) + 1) |vi| {
        if (vi >= 256) break;
        const sz_units = readU16(vab, st_off + vi * 2) orelse break;
        const byte_sz = @as(usize, sz_units) * 8;
        if (byte_sz == 0) continue;
        if (cursor + byte_sz > vab.len) break;
        try out.append(allocator, .{ .offset = cursor, .size = byte_sz });
        cursor += byte_sz;
    }
    return out.toOwnedSlice(allocator);
}

fn decodeAdpcmToStereo44kWav(allocator: std.mem.Allocator, adpcm: []const u8) ![]u8 {
    const samples = try audio.decodeAdpcm(allocator, adpcm);
    defer allocator.free(samples);
    if (samples.len == 0) return error.EmptyVabSfx;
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

fn readGamedataRecordString(arena: std.mem.Allocator, data: []const u8, off: usize, max_len: usize) ![]const u8 {
    if (off >= data.len) return "";
    const end = @min(data.len, off + max_len);
    const rel = std.mem.indexOfScalar(u8, data[off..end], 0) orelse (end - off);
    return decodeGbkToUtf8(arena, data[off .. off + rel]);
}

pub fn exportPcS2JourneyPackage(
    io: std.Io,
    gpa: std.mem.Allocator,
    game_dir_path: []const u8,
    out_path: []const u8,
    scope_raw: []const u8,
) !JourneySummary {
    var top_arena = std.heap.ArenaAllocator.init(gpa);
    defer top_arena.deinit();
    const arena = top_arena.allocator();

    const scope = try parseScope(arena, scope_raw);
    var game_dir = try std.Io.Dir.cwd().openDir(io, game_dir_path, .{});
    defer game_dir.close(io);
    var out_dir = try std.Io.Dir.cwd().createDirPathOpen(io, out_path, .{});
    defer out_dir.close(io);

    var ti_pack = try Gsd2Pack.open(io, arena, game_dir, "ti.dat");
    defer ti_pack.close(io);
    var img_pack = try Gsd2Pack.open(io, arena, game_dir, "image.dat");
    defer img_pack.close(io);
    var alp_pack = try Gsd2Pack.open(io, arena, game_dir, "alp.dat");
    defer alp_pack.close(io);

    // 1. Decode cast portraits, field animations, and battle sprites from `image.dat` & `gamedata/name.dll`.
    const name_dll_raw = try game_dir.readFileAlloc(io, "gamedata/name.dll", arena, .limited(2 * 1024 * 1024));
    const name_pe = try PeDll.parse(arena, name_dll_raw);
    const name_off = name_pe.vaToOff(try name_pe.findGetDataVa()) orelse return error.InvalidNameDll;
    const name_data = name_dll_raw[name_off..];

    const WeaponRange = enum { short, medium, long };
    const CastSpec = struct {
        id: []const u8,
        char_id: u16,
        varia_idx: usize,
        name_idx: usize,
        fallback_name: []const u8,
        face_key: []const u8,
        field_key: []const u8,
        walk_key: []const u8,
        battle_key: []const u8,
        range: WeaponRange,
    };
    const cast_specs = [_]CastSpec{
        .{ .id = "hero", .char_id = 1, .varia_idx = 1, .name_idx = 1, .fallback_name = "幻想", .face_key = "\\face_shu.png", .field_key = "\\fp_shu01_000.png", .walk_key = "\\fp_shu02_000.png", .battle_key = "\\ap_shu_000.png", .range = .short },
        .{ .id = "jowy", .char_id = 80, .varia_idx = 80, .name_idx = 80, .fallback_name = "乔伊", .face_key = "\\face_joi.png", .field_key = "\\fp_joi01_000.png", .walk_key = "\\fp_joi01_000.png", .battle_key = "\\u20_bp_joi01_000.png", .range = .medium },
        .{ .id = "nanami", .char_id = 47, .varia_idx = 18, .name_idx = 18, .fallback_name = "七美", .face_key = "\\face_nan.png", .field_key = "\\fp_nan01_000.png", .walk_key = "\\fp_nan01_000.png", .battle_key = "\\u36_bp_nan01_000.png", .range = .short },
        .{ .id = "viktor", .char_id = 74, .varia_idx = 3, .name_idx = 3, .fallback_name = "维克多", .face_key = "\\face_vic.png", .field_key = "\\fp_vic01_000.png", .walk_key = "\\fp_vic01_000.png", .battle_key = "\\fp_vic01_000.png", .range = .short },
        .{ .id = "flik", .char_id = 2, .varia_idx = 2, .name_idx = 2, .fallback_name = "弗里克", .face_key = "\\face_fri.png", .field_key = "\\fp_fri01_000.png", .walk_key = "\\fp_fri01_000.png", .battle_key = "\\u32_bp_fri01_000.png", .range = .short },
    };

    var cast_names: [cast_specs.len][]const u8 = undefined;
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
        const cn = try readGamedataRecordString(arena, name_data, cs.name_idx * 27, 27);
        cast_names[ci] = if (cn.len > 0) cn else cs.fallback_name;

        const fp_png = try decodePngRgba(arena, try img_pack.readRequired(io, arena, cs.field_key), true);
        const f_crop = try cropFirstSprite(arena, fp_png, 32, 48);
        const fr = try f_atlas.place(arena, f_crop.pixels, f_crop.w, f_crop.h);
        cast_sprites[ci] = .{ .rect = fr, .anchor_x = @divTrunc(fr.w, 2), .anchor_y = fr.h, .ticks = 8 };

        if (ci == 0) {
            const walk_png = try decodePngRgba(arena, try img_pack.readRequired(io, arena, cs.walk_key), true);
            for (0..4) |di| {
                var frames: std.ArrayList(Frame) = .empty;
                for (0..3) |fi| {
                    const col: u32 = @intCast(fi);
                    const row: u32 = @intCast(di % @max(@as(u32, 1), walk_png.height / 48));
                    if (try cropCell(arena, walk_png, col, row, 32, 48)) |cpx| {
                        const rect = try f_atlas.place(arena, cpx, 32, 48);
                        try frames.append(arena, .{ .rect = rect, .anchor_x = 16, .anchor_y = 48, .ticks = 8 });
                    }
                }
                if (frames.items.len == 0) try frames.append(arena, cast_sprites[0]);
                player_clips[di] = .{ .direction = dirs[di], .idle_frame = 0, .frames = try frames.toOwnedSlice(arena) };
            }
        }

        const face_png = try decodePngRgba(arena, try img_pack.readRequired(io, arena, cs.face_key), false);
        const face_64 = try downsampleBox(arena, face_png.pixels, face_png.width, face_png.height, 64, 64);
        cast_portraits[ci] = try f_atlas.place(arena, face_64, 64, 64);

        const bp_bytes = (try img_pack.readOptional(io, arena, cs.battle_key)) orelse (try img_pack.readRequired(io, arena, cs.field_key));
        const bp_png = try decodePngRgba(arena, bp_bytes, true);
        const b_crop = try cropFirstSprite(arena, bp_png, 48, 48);
        const br = try b_atlas.place(arena, b_crop.pixels, b_crop.w, b_crop.h);
        cast_battle_rects[ci] = br;
        var atk: std.ArrayList(FrameZon) = .empty;
        for (0..3) |fi| {
            if (try cropCell(arena, bp_png, @intCast(fi), 0, 48, 48)) |px| {
                const ar = try b_atlas.place(arena, px, 48, 48);
                try atk.append(arena, .{ .pose = .{ .rect = ar, .anchor_x = @intCast(@divTrunc(ar.w, 2)), .anchor_y = @intCast(ar.h) }, .ticks = if (fi == 0) 8 else 6 });
            }
        }
        if (atk.items.len == 0) {
            try atk.append(arena, .{ .pose = .{ .rect = br, .anchor_x = @intCast(@divTrunc(br.w, 2)), .anchor_y = @intCast(br.h) }, .ticks = 20 });
        }
        cast_battle_attacks[ci] = try atk.toOwnedSlice(arena);
    }

    try out_dir.writeFile(io, .{ .sub_path = "atlas.png", .data = try f_atlas.renderPng(arena) });
    var field_dir = try out_dir.createDirPathOpen(io, "field", .{});
    defer field_dir.close(io);
    var battle_dir = try out_dir.createDirPathOpen(io, "battle", .{});
    defer battle_dir.close(io);
    try battle_dir.writeFile(io, .{ .sub_path = "actors.png", .data = try b_atlas.renderPng(arena) });
    const floor_px = try arena.alloc(Pixel, 320 * 240);
    @memset(floor_px, .{ 44, 68, 48, 255 });
    try battle_dir.writeFile(io, .{ .sub_path = "floor.png", .data = try rgba_png.encode(arena, 320, 240, floor_px) });

    // 2. Scan `area/` DLLs, render scenes -> rooms, extract 2D `dialogue_banks` & warps.
    var area_dir = try game_dir.openDir(io, "area", .{ .iterate = true });
    defer area_dir.close(io);
    var area_names: std.ArrayList([]const u8) = .empty;
    var area_it = area_dir.iterate();
    while (try area_it.next(io)) |ent| {
        if (ent.kind != .file) continue;
        if (!isPcS2AreaDll(ent.name) and !isPcS2WorldDll(ent.name)) continue;
        if (!scopeIncludesArea(scope, ent.name)) continue;
        try area_names.append(arena, try arena.dupe(u8, ent.name));
    }
    std.mem.sort([]const u8, area_names.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.ascii.orderIgnoreCase(a, b) == .lt;
        }
    }.less);

    var built_rooms: std.ArrayList(BuiltRoom) = .empty;
    var ev_areas: std.ArrayList(S2EventsAreaZon) = .empty;
    var ev_rooms: std.ArrayList(S2EventsRoomZon) = .empty;
    var start_room_idx: ?usize = null;
    var areas_exported: usize = 0;
    var total_events: usize = 0;
    var total_dialogues: usize = 0;

    for (area_names.items) |dll_name| {
        var aa_impl = std.heap.ArenaAllocator.init(gpa);
        defer aa_impl.deinit();
        const aa = aa_impl.allocator();

        const is_world = isPcS2WorldDll(dll_name);
        const raw = try area_dir.readFileAlloc(io, dll_name, aa, .limited(8 * 1024 * 1024));
        const decoded = decodePcArea(aa, raw, dll_name) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => continue,
        };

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

        const RenderedGeom = struct { width: i32, height: i32, walkable: []const u8, atlas: []const u8, draws: []const Draw };
        var geom_cache: [64]?RenderedGeom = @splat(null);
        var added_any = false;

        for (decoded.scenes) |scene_data| {
            if (scene_data.room_idx >= decoded.room_ptrs.len or scene_data.room_idx >= geom_cache.len) continue;
            if (geom_cache[scene_data.room_idx] == null) {
                const rr = renderPcRoom(io, aa, decoded.pe, decoded.room_ptrs[scene_data.room_idx], is_world, &ti_pack, &img_pack, &alp_pack) catch continue;
                const png_name = if (is_world)
                    try std.fmt.allocPrint(aa, "s2_world_{c}.png", .{std.ascii.toLower(decoded.area_id[1])})
                else
                    try std.fmt.allocPrint(aa, "{s}_geom_{d}.png", .{ lower, scene_data.room_idx });
                try field_dir.writeFile(io, .{ .sub_path = png_name, .data = try rgba_png.encode(aa, @intCast(rr.width), @intCast(rr.height), rr.pixels) });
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
                    .facing = dirFromS2Code(act.facing),
                    .visible = act.visible,
                };
                for (cast_specs, 0..) |cs, ci| {
                    if (cs.char_id == act.char_id) {
                        dst.name = cast_names[ci];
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
                    .title = try std.fmt.allocPrint(arena, "{s} Room {d}", .{ decoded.area_id, scene_data.scene_index }),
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
        if (added_any) {
            areas_exported += 1;
        } else {
            _ = ev_areas.pop();
        }
    }

    if (built_rooms.items.len == 0) return error.NoPcS2RoomsExported;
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
    try out_dir.writeFile(io, .{ .sub_path = "room.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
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
    }) });

    // 4. Decode `all.dll` VARIA (0x77A), `table.dll`, `magi.dll`, `bougu.dll`, `embl.dll`.
    const all_dll = try game_dir.readFileAlloc(io, "gamedata/all.dll", arena, .limited(2 * 1024 * 1024));
    const all_sha = sha256Hex(all_dll);
    const all_pe = try PeDll.parse(arena, all_dll);
    const all_off = all_pe.vaToOff(try all_pe.findGetDataVa()) orelse return error.InvalidAllDll;
    const varia_off = all_off + 0x77A;

    const VariaRow = struct { level: u8, cur_hp: u16, max_hp: u16, stats: [7]u8, weapon_level: u8 };
    const readVaria = struct {
        fn get(b: []const u8, off: usize, idx: usize) VariaRow {
            if (off + (idx + 1) * 36 > b.len) {
                return .{ .level = 1, .cur_hp = 24, .max_hp = 24, .stats = .{ 13, 13, 13, 13, 14, 13, 14 }, .weapon_level = 1 };
            }
            const rec = b[off + idx * 36 ..][0..36];
            return .{
                .level = @max(@as(u8, 1), rec[0]),
                .cur_hp = @max(@as(u16, 15), std.mem.readInt(u16, rec[4..6], .little)),
                .max_hp = @max(@as(u16, 15), std.mem.readInt(u16, rec[6..8], .little)),
                .stats = rec[12..19].*,
                .weapon_level = @max(@as(u8, 1), @min(@as(u8, 16), rec[19])),
            };
        }
    }.get;
    const riou = readVaria(all_dll, varia_off, 1);

    const new_game_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-new-game/1",
        .room = start_room.id,
        .spawn = start_spawn,
        .default_name = "Riou",
        .money = @as(u32, 200),
        .hero = .{
            .member = .{
                .id = "hero",
                .name = cast_names[0],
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

    // 5. Emit `battle/trial.zon` (82 fighters + Chinese spells/runes/armor + TABLE curves).
    const tbl_dll = try game_dir.readFileAlloc(io, "gamedata/table.dll", arena, .limited(2 * 1024 * 1024));
    const tbl_pe = try PeDll.parse(arena, tbl_dll);
    const tbl_off = tbl_pe.vaToOff(try tbl_pe.findGetDataVa()) orelse return error.InvalidTableDll;
    var powers = [16]u16{ 5, 8, 12, 16, 22, 28, 36, 44, 54, 65, 78, 92, 108, 125, 145, 165 };
    if (tbl_off + 60 + 16 <= tbl_dll.len) {
        for (tbl_dll[tbl_off + 60 ..][0..16], 0..) |p, lvl| powers[lvl] = @max(@as(u16, 1), p);
    }

    const magi_dll = try game_dir.readFileAlloc(io, "gamedata/magi.dll", arena, .limited(2 * 1024 * 1024));
    const magi_pe = try PeDll.parse(arena, magi_dll);
    const magi_off = magi_pe.vaToOff(try magi_pe.findGetDataVa()) orelse return error.InvalidMagiDll;
    const sp_fire_raw = try readGamedataRecordString(arena, magi_dll, magi_off + 116, 24);
    const sp_fire = if (sp_fire_raw.len > 0) sp_fire_raw else "火箭";

    const bougu_dll = try game_dir.readFileAlloc(io, "gamedata/bougu.dll", arena, .limited(2 * 1024 * 1024));
    const bougu_pe = try PeDll.parse(arena, bougu_dll);
    const bougu_off = bougu_pe.vaToOff(try bougu_pe.findGetDataVa()) orelse return error.InvalidBouguDll;
    const eq_bandana_raw = try readGamedataRecordString(arena, bougu_dll, bougu_off + 128, 24);
    const eq_cap_raw = try readGamedataRecordString(arena, bougu_dll, bougu_off + 256, 24);
    const eq_bandana = if (eq_bandana_raw.len > 0) eq_bandana_raw else "头巾";
    const eq_cap = if (eq_cap_raw.len > 0) eq_cap_raw else "皮帽";

    const embl_dll = try game_dir.readFileAlloc(io, "gamedata/embl.dll", arena, .limited(2 * 1024 * 1024));
    const embl_pe = try PeDll.parse(arena, embl_dll);
    const embl_off = embl_pe.vaToOff(try embl_pe.findGetDataVa()) orelse return error.InvalidEmblDll;
    const rn_fire_raw = try readGamedataRecordString(arena, embl_dll, embl_off + 116, 24);
    const rn_water_raw = try readGamedataRecordString(arena, embl_dll, embl_off + 232, 24);
    const rn_fire = if (rn_fire_raw.len > 0) rn_fire_raw else "火的封印球";
    const rn_water = if (rn_water_raw.len > 0) rn_water_raw else "水的封印球";

    const Vec3 = struct { x: f32, y: f32, z: f32 };
    const LeapZon = struct { ticks: u16, offset: Vec3, velocity: Vec3, acceleration_step: f32 = 0 };
    const MotionZon = struct { approach_start: u16, approach: LeapZon, ready_tick: u16, impact_tick: u16, return_start: u16, retreat: LeapZon, duration: u16 };
    const default_motion: MotionZon = .{
        .approach_start = 0,
        .approach = .{ .ticks = 6, .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = -2, .y = 0, .z = 0 } },
        .ready_tick = 10,
        .impact_tick = 10,
        .return_start = 14,
        .retreat = .{ .ticks = 6, .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = 2, .y = 0, .z = 0 } },
        .duration = 20,
    };
    const WeaponZon = struct { initial_level: u8, names: [16][]const u8, powers: [16]u16, upgrade_costs: [16]u32 };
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
    const default_costs = [16]u32{ 0, 100, 200, 500, 1000, 2000, 3500, 6000, 9000, 13000, 18000, 25000, 34000, 45000, 60000, 80000 };

    var party_list: std.ArrayList(ProfileZon) = .empty;
    var core_cids: [85]bool = @splat(false);
    for (cast_specs, 0..) |cs, i| {
        core_cids[cs.varia_idx] = true;
        const v = readVaria(all_dll, varia_off, cs.varia_idx);
        const r = cast_battle_rects[i];
        try party_list.append(arena, .{
            .id = cs.id,
            .name = cast_names[i],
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
            .sprite = .{ .rect = r, .anchor_x = @intCast(@divTrunc(r.w, 2)), .anchor_y = @intCast(r.h) },
            .attack = cast_battle_attacks[i],
            .motion = default_motion,
            .weapon_range = cs.range,
            .weapon = .{ .initial_level = v.weapon_level, .names = @splat("武器"), .powers = powers, .upgrade_costs = default_costs },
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
        const v = readVaria(all_dll, varia_off, cid);
        const cname = try readGamedataRecordString(arena, name_data, cid * 27, 27);
        try party_list.append(arena, .{
            .id = try std.fmt.allocPrint(arena, "s2_char_{d:0>2}", .{cid}),
            .name = if (cname.len > 0) cname else "战士",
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
            .weapon = .{ .initial_level = v.weapon_level, .names = @splat("武器"), .powers = powers, .upgrade_costs = default_costs },
        });
    }

    const foe_pose: PoseZon = .{ .rect = cast_battle_rects[1], .anchor_x = @intCast(@divTrunc(cast_battle_rects[1].w, 2)), .anchor_y = @intCast(cast_battle_rects[1].h) };
    const foe_atk = try arena.dupe(FrameZon, &.{.{ .pose = foe_pose, .ticks = 20 }});
    const battle_enemies = [_]ProfileZon{.{
        .id = "highland_soldier",
        .name = "海兰德兵",
        .max_hp = 24,
        .level = 1,
        .stats = .{ .attack = 12, .defense = 8, .skill = 10, .speed = 9, .magic = 5, .luck = 8, .magic_defense = 6 },
        .sprite = foe_pose,
        .attack = foe_atk,
        .motion = default_motion,
        .money = 80,
    }};
    const RowZon = enum { front, back };
    const battle_encounters = [_]struct {
        id: []const u8,
        title: []const u8,
        enemies: []const []const u8,
        experience_per_member: u16,
        positions: []const Vec3,
        enemy_rows: []const RowZon,
    }{.{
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
    const additional_unites = [_]struct { name: []const u8, members: [2][]const u8, power: u16, recovery_rounds: u8 }{
        .{ .name = "Viktor & Flik", .members = .{ "viktor", "flik" }, .power = 2, .recovery_rounds = 0 },
    };
    try battle_dir.writeFile(io, .{ .sub_path = "trial.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-battle-trial/46",
        .atlas = "actors.png",
        .background = "floor.png",
        .party = party_list.items,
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
                .{ .id = "kindness_drops", .name = "慈雨露", .kind = .heal, .allies = true, .group = false, .power = 9999, .field_use = true, .full_heal = true },
            },
            .runes = .{
                .{ .id = "fire", .name = rn_fire, .spell_names = .{ sp_fire, "---", "---", "---" }, .spells = .{ @as(?usize, 0), null, null, null } },
                .{ .id = "water", .name = rn_water, .spell_names = .{ "慈雨露", "---", "---", "---" }, .spells = .{ @as(?usize, 1), null, null, null } },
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
    }) });

    // 6. Export PC BGM (`data/sound/seq/*.kss`) and SFX (`STAY.VAB`).
    var audio_dir = try out_dir.createDirPathOpen(io, "audio", .{});
    defer audio_dir.close(io);
    var bgm_dir = try audio_dir.createDirPathOpen(io, "bgm", .{});
    defer bgm_dir.close(io);
    var seq_dir = try game_dir.openDir(io, "data/sound/seq", .{ .iterate = true });
    defer seq_dir.close(io);

    var seq_names: std.ArrayList([]const u8) = .empty;
    var seq_it = seq_dir.iterate();
    while (try seq_it.next(io)) |ent| {
        if (ent.kind == .file and std.ascii.endsWithIgnoreCase(ent.name, ".kss")) {
            try seq_names.append(arena, try arena.dupe(u8, ent.name));
        }
    }
    std.mem.sort([]const u8, seq_names.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.ascii.orderIgnoreCase(a, b) == .lt;
        }
    }.less);

    const RegionBgmTrackZon = struct { id: []const u8, path: []const u8, title: []const u8, sample_rate: u32, frames: u32, loop_start_frame: u32, volume: u8 };
    const RoomTrack = struct { room: []const u8, track: []const u8 };
    var bgm_tracks: std.ArrayList(RegionBgmTrackZon) = .empty;
    var jukebox: std.ArrayList([]const u8) = .empty;

    for (seq_names.items) |kss_name| {
        if (bgm_tracks.items.len >= 18) break;
        const idx = bgm_tracks.items.len;
        const wname = try std.fmt.allocPrint(arena, "pc_s2_bgm_{d}.wav", .{idx});
        const info = (try transcodeKssTrack(io, gpa, seq_dir, kss_name, bgm_dir, wname, "120")) orelse continue;
        const tid = try std.fmt.allocPrint(arena, "pc_s2_bgm_{d}", .{idx});
        try bgm_tracks.append(arena, .{
            .id = tid,
            .path = try std.fmt.allocPrint(arena, "bgm/{s}", .{wname}),
            .title = try std.fmt.allocPrint(arena, "Genso Suikoden II Track {d}", .{idx + 1}),
            .sample_rate = info.rate,
            .frames = info.frames,
            .loop_start_frame = 0,
            .volume = 112,
        });
        if (jukebox.items.len < 16) try jukebox.append(arena, tid);
    }
    if (bgm_tracks.items.len == 0) return error.NoValidPcBgmTrack;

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
    try audio_dir.writeFile(io, .{ .sub_path = "region_bgm.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-region-bgm/1",
        .tracks = bgm_tracks.items,
        .rooms = bgm_rooms,
        .jukebox = jukebox.items,
    }) });

    if (try transcodeKssTrack(io, gpa, seq_dir, "j_3fgt.kss", audio_dir, "battle.wav", "90")) |bi| {
        if (try transcodeKssTrack(io, gpa, seq_dir, "sd_d01fgt.kss", audio_dir, "boss.wav", "90")) |bsi| {
            if (try transcodeKssTrack(io, gpa, seq_dir, "sd_g06fgt.kss", audio_dir, "victory.wav", "30")) |vi| {
                const btracks = [_]struct { id: enum { battle, boss, victory }, path: []const u8, sample_rate: u32, frames: u32, loop_start_frame: u32, volume: u8, sha256: []const u8 }{
                    .{ .id = .battle, .path = "battle.wav", .sample_rate = bi.rate, .frames = bi.frames, .loop_start_frame = 0, .volume = 112, .sha256 = &bi.sha256 },
                    .{ .id = .boss, .path = "boss.wav", .sample_rate = bsi.rate, .frames = bsi.frames, .loop_start_frame = 0, .volume = 112, .sha256 = &bsi.sha256 },
                    .{ .id = .victory, .path = "victory.wav", .sample_rate = vi.rate, .frames = vi.frames, .loop_start_frame = 0, .volume = 112, .sha256 = &vi.sha256 },
                };
                try audio_dir.writeFile(io, .{ .sub_path = "battle.zon", .data = try zon_fmt.stringifyAlloc(arena, .{ .schema = "suikoden-battle-audio/1", .tracks = &btracks }) });
            }
        }
    }
    if (try transcodeKssTrack(io, gpa, seq_dir, "sd_g06nnm.kss", audio_dir, "defeat.wav", "30")) |di| {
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

    const vab_bytes = try game_dir.readFileAlloc(io, "data/sound/vab_sdd_tkd_release/STAY.VAB", arena, .limited(4 * 1024 * 1024));
    const vab_extents = try parseStayVabSizes(arena, vab_bytes);
    if (vab_extents.len > 0) {
        var sfx_dir = try audio_dir.createDirPathOpen(io, "sfx", .{});
        defer sfx_dir.close(io);
        const SoundCueZon = struct { id: u16, path: []const u8, frames: u32, sha256: []const u8, bank: u8, program: u8, note: u8, retrigger: bool, restore_stream: bool };
        var cues: std.ArrayList(SoundCueZon) = .empty;
        const n_cues = @min(vab_extents.len, 24);
        for (0..n_cues) |ci| {
            const ext = vab_extents[ci];
            const wav = decodeAdpcmToStereo44kWav(gpa, vab_bytes[ext.offset .. ext.offset + ext.size]) catch continue;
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
        if (vab_extents.len > 0) {
            const ext0 = vab_extents[0];
            if (decodeAdpcmToStereo44kWav(gpa, vab_bytes[ext0.offset .. ext0.offset + ext0.size]) catch null) |w| {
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

    // 7. Emit `s2_events.zon`, `journey.zon`, `disc-source.zon`, and compatibility manifests.
    try out_dir.writeFile(io, .{ .sub_path = "s2_events.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-events/1",
        .areas = ev_areas.items,
        .rooms = ev_rooms.items,
    }) });

    try out_dir.writeFile(io, .{ .sub_path = "journey.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-journey/1",
        .title = "Genso Suikoden II (PC CN)",
        .battle = "battle/trial.zon",
        .encounters = [0]struct {}{},
        .treasures = [0]struct {}{},
        .new_game_sha256 = new_game_sha[0..],
        .special_battles = .{ .wars = &s2_war_ids, .duels = &s2_duel_ids, .endings = &s2_ending_ids },
    }) });

    try out_dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-disc-source/1",
        .release = "china_pc_s2",
        .boot_path = "gamedata/all.dll",
        .boot_sha256 = all_sha[0..],
    }) });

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
        .scope = scope_raw,
        .areas_exported = areas_exported,
        .rooms_exported = rooms_out.len,
        .events_exported = total_events,
        .dialogue_lines = total_dialogues,
        .bgm_tracks = bgm_tracks.items.len,
    };
}

const gbk_table = @import("pc_gbk_table.zig").gbk_table;

// ---------- Unit tests ----------

test "parseScope handles opening, chapter1, all, and area lists cleanly" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqual(Scope.opening, try parseScope(a, "opening"));
    try std.testing.expectEqual(Scope.chapter1, try parseScope(a, "chapter1"));
    try std.testing.expectEqual(Scope.all, try parseScope(a, "all"));
    try std.testing.expect(isPcS2AreaDll("va01.dll"));
    try std.testing.expect(!isPcS2AreaDll("va1.dll"));
    try std.testing.expect(isPcS2WorldDll("wa.dll"));
    try std.testing.expect(isPcS2WorldDll("wk.dll"));
    try std.testing.expect(!isPcS2WorldDll("wf.dll"));
    try std.testing.expect(!isPcS2WorldDll("va01.dll"));
    const wa = areaRegionAndNumber("wa.dll").?;
    try std.testing.expectEqual(@as(u8, 12), wa.region);
    try std.testing.expectEqual(@as(u8, 0), wa.area);
    const wk = areaRegionAndNumber("wk.dll").?;
    try std.testing.expectEqual(@as(u8, 12), wk.region);
    try std.testing.expectEqual(@as(u8, 10), wk.area);
    try std.testing.expect(scopeIncludesArea(.chapter1, "va01.dll"));
    try std.testing.expect(scopeIncludesArea(.chapter1, "wa.dll"));
    try std.testing.expect(scopeIncludesArea(.chapter1, "wb.dll"));
    try std.testing.expect(!scopeIncludesArea(.chapter1, "wc.dll"));
    try std.testing.expect(!scopeIncludesArea(.chapter1, "va17.dll"));
    try std.testing.expect(scopeIncludesArea(.all, "wk.dll"));
    const list = try parseScope(a, "va01, VA05, wa");
    try std.testing.expectEqual(@as(usize, 3), list.area_list.len);
    try std.testing.expect(scopeIncludesArea(list, "wa.dll"));
}

test "decodePcS2Dialogue converts GBK bytes and inline control codes cleanly" {
    const a = std.testing.allocator;
    // "你" (C4 E3) + 0x0D + "好" (BA C3) + 0x0E + 0x05 0x00 + 0x07 0x01 + "!" + 0x00
    const raw = [_]u8{ 0xC4, 0xE3, 0x0D, 0xBA, 0xC3, 0x0E, 0x05, 0x00, 0x07, 0x01, '!', 0x00 };
    const utf8 = try decodePcS2Dialogue(a, &raw);
    defer a.free(utf8);
    try std.testing.expectEqualStrings("你\n---\n好\n主人公!", utf8);
}

test "decodePngRgba decodes RGB8 with magenta colorkey and RGBA8 cleanly" {
    const a = std.testing.allocator;
    // Test RGBA8 round-trip through rgba_png.encode
    const px = [_]Pixel{ .{ 12, 34, 56, 255 }, .{ 255, 0, 255, 255 } };
    const encoded = try rgba_png.encode(a, 2, 1, &px);
    defer a.free(encoded);
    const dec = try decodePngRgba(a, encoded, true);
    defer a.free(dec.pixels);
    try std.testing.expectEqual(@as(u32, 2), dec.width);
    try std.testing.expectEqual(Pixel{ 12, 34, 56, 255 }, dec.pixels[0]);
    try std.testing.expectEqual(Pixel{ 0, 0, 0, 0 }, dec.pixels[1]);
}

test "sliceEventScript preserves fork scripts containing interior 0xFF 0xFE markers" {
    const fork_script = [_]u8{ 0x31, 0x02, 0x08, 0xFF, 0xFE, 0x08, 0xFF, 0xFE, 0x32, 0x20, 0x02, 0x00, 0x74, 0x79, 0xFF, 0xFE };
    var sec: [48]u8 = @splat(0);
    @memcpy(sec[8 .. 8 + fork_script.len], &fork_script);
    const bounds = [_]usize{ 8, 28, sec.len };
    const sliced = sliceEventScript(&bounds, &sec, 8).?;
    try std.testing.expectEqualSlices(u8, &fork_script, sliced);
}

test "parseStayVabSizes handles +4 prefix and pBAV VAG extents cleanly" {
    var vab: [4 + 32 + 128 * 16 + 1 * 512 + 256 * 2 + 32]u8 = @splat(0);
    @memcpy(vab[4..8], "pBAV");
    std.mem.writeInt(u16, vab[4 + 18 ..][0..2], 1, .little); // ps=1
    std.mem.writeInt(u16, vab[4 + 22 ..][0..2], 2, .little); // vs=2
    const st_off = 4 + 32 + 128 * 16 + 512;
    std.mem.writeInt(u16, vab[st_off + 2 ..][0..2], 2, .little); // 16 B
    std.mem.writeInt(u16, vab[st_off + 4 ..][0..2], 2, .little); // 16 B
    const exts = try parseStayVabSizes(std.testing.allocator, &vab);
    defer std.testing.allocator.free(exts);
    try std.testing.expectEqual(@as(usize, 2), exts.len);
    try std.testing.expectEqual(@as(usize, 16), exts[0].size);
    try std.testing.expectEqual(exts[0].offset + 16, exts[1].offset);
}
