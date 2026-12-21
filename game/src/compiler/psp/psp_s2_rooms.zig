//! Pure-Zig PSP *Genso Suikoden II* (`gsd2.bin` `va01.bin`..`vk37.bin`) room
//! tilemap renderer, half-cell collision grid, Event VM script extractor,
//! and cleaned UTF-8 Japanese dialogue decoder.
//!
//! Verified across all 226 `v*.bin` area archives in `ULJM-05086` v2.00:
//! - Room header table at `sec1[0x08]` (`u32[declared_rooms]`).
//! - Each room header (`>= 0xC0` B):
//!     `+0x00`: `u16 width_px`, `+0x02`: `u16 height_px`
//!     `+0x08`: `layer_hdrs_off` (24-byte headers, `u16 z` @ `+10`, `u16 w_px` @ `+4`, `u16 h_px` @ `+6`)
//!     `+0x18`: `ps1_layer_data_off` (PS1 LZSS tilemap pointer table, paired with `coll_sel` @ `+0x28`)
//!     `+0x68`: `clut_count`, `+0x6C`: `sheet_count`, `+0x70`: `layer_count`
//!     `+0x94`: `sheet_tbl` (`0x40000`-byte linear 512x512 8bpp sheets)
//!     `+0x98`: `b0_offs_ptr` (`index`), `+0x9C`: `clut_tbl` (`256 * RGBA8888`)
//!     `+0xA0`: `b1_offs_ptr` (`pal`), `+0xA4`: `b2_offs_ptr` (`han`)
//!     `+0xA8..0xBD`: `sz0, sz1, sz2, off0, off1, off2` (gzip-compressed pre-baked layer tables)
//! - Scene table from `u32 @ 0x30`: `sc_tbl` (`24`-byte descriptors, `act_off = sc[4]`, `ev_off = sc[5]`).
const std = @import("std");
const psp_iso = @import("psp_iso.zig");
const psp_text = @import("psp_text.zig");
const rgba_png = @import("compiler_shared").rgba_png;
const s2_lzss = @import("compiler_shared").s2_lzss;
const zon = @import("compiler_shared").zon_fmt;

pub const gsd2_iso_path = "PSP_GAME/USRDIR/bin/gsd2.bin";
pub const Pixel = rgba_png.Pixel;

pub const RenderedRoom = struct {
    width: u16,
    height: u16,
    nlayers: u8,
    sheets: u32,
    cluts: u32,
    pixels: []Pixel,
    walkable: []u8,

    pub fn deinit(self: *RenderedRoom, a: std.mem.Allocator) void {
        a.free(self.pixels);
        a.free(self.walkable);
    }
};

pub const ActorSpawn = struct {
    slot: u8,
    char_id: u16,
    x: i32,
    y: i32,
    facing: u8 = 0,
    visible: bool = true,
};

pub const EventEntry = struct {
    trigger_mask: u8,
    predicate_hex: []const u8,
    script_hex: []const u8,
};

pub const SceneData = struct {
    scene_index: u8,
    room_idx: u8 = 0,
    encounter_gate: u16 = 0,
    actors: []ActorSpawn,
    events: []EventEntry,
};

pub const DecodedArea = struct {
    region: u8,
    area: u8,
    area_id: []const u8,
    sec1: []const u8,
    room_ptrs: []u32,
    scenes: []SceneData,
    dialogues: [][]u8,
    dialogue_banks: [][][]u8,
    raw: []u8,
    arena: std.heap.ArenaAllocator,

    pub fn deinit(self: *DecodedArea) void {
        self.arena.deinit();
    }
};

pub const ExportedS2Room = struct {
    area: []const u8,
    room_index: u16,
    width_px: u16,
    height_px: u16,
    layers: u8,
    sheets: u32,
    cluts: u32,
    file: []const u8,
    png_sha256: [64]u8,
};

pub const S2RoomsSummary = struct {
    areas_processed: usize,
    rooms_rendered: usize,
};

pub fn isS2AreaArchive(name: []const u8) bool {
    if (name.len != 8 or name[0] != 'v' or !std.mem.endsWith(u8, name, ".bin")) return false;
    if (name[1] < 'a' or name[1] > 'k') return false;
    return std.ascii.isDigit(name[2]) and std.ascii.isDigit(name[3]);
}

pub fn isS2WorldArchive(name: []const u8) bool {
    if (name.len != 6 or name[0] != 'w' or !std.mem.endsWith(u8, name, ".bin")) return false;
    return name[1] >= 'a' and name[1] <= 'j' and name[1] != 'f';
}

pub fn areaRegionAndNumber(name: []const u8) ?struct { region: u8, area: u8 } {
    if (isS2WorldArchive(name)) {
        return .{ .region = 12, .area = name[1] - 'a' };
    }
    if (!isS2AreaArchive(name)) return null;
    const area_num = std.fmt.parseInt(u8, name[2..4], 10) catch return null;
    return .{ .region = (name[1] - 'a') + 1, .area = area_num };
}

fn readU16(buf: []const u8, off: usize) ?u16 {
    if (off + 2 > buf.len) return null;
    return std.mem.readInt(u16, buf[off..][0..2], .little);
}

fn readU32(buf: []const u8, off: usize) ?u32 {
    if (off + 4 > buf.len) return null;
    return std.mem.readInt(u32, buf[off..][0..4], .little);
}

pub fn cleanPspDialogue(allocator: std.mem.Allocator, raw_line: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < raw_line.len) {
        // `♂㈱` (UTF-8: e2 99 82 e3 88 b1) is PSP S2's Hero name token.
        if (i + 6 <= raw_line.len and std.mem.eql(u8, raw_line[i .. i + 6], "\xe2\x99\x82\xe3\x88\xb1")) {
            try out.appendSlice(allocator, "\xe3\x83\xaa\xe3\x82\xaa\xe3\x82\xa6"); // リオウ
            i += 6;
            continue;
        }
        // `∠` (UTF-8: e2 88 a0) is newline within page.
        if (i + 3 <= raw_line.len and std.mem.eql(u8, raw_line[i .. i + 3], "\xe2\x88\xa0")) {
            try out.append(allocator, '\n');
            i += 3;
            continue;
        }
        // `∨` (UTF-8: e2 88 a8) is page break.
        if (i + 3 <= raw_line.len and std.mem.eql(u8, raw_line[i .. i + 3], "\xe2\x88\xa8")) {
            try out.appendSlice(allocator, "\n---\n");
            i += 3;
            continue;
        }
        // `◎<char>` (UTF-8: e2 97 8e + 1 ASCII byte) is pause/control code.
        if (i + 3 <= raw_line.len and std.mem.eql(u8, raw_line[i .. i + 3], "\xe2\x97\x8e")) {
            i += 3;
            if (i < raw_line.len and raw_line[i] < 0x80) i += 1;
            continue;
        }
        try out.append(allocator, raw_line[i]);
        i += 1;
    }
    return try out.toOwnedSlice(allocator);
}

fn hexEncode(allocator: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const out = try allocator.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |b, idx| {
        out[idx * 2 ..][0..2].* = std.fmt.bytesToHex([_]u8{b}, .lower);
    }
    return out;
}

pub fn renderRoom(allocator: std.mem.Allocator, sec1: []const u8, rh: u32) !RenderedRoom {
    const base: usize = rh;
    if (base + 0xC0 > sec1.len) return error.InvalidPspS2RoomHeader;

    const width = readU16(sec1, base + 0x00) orelse return error.InvalidPspS2RoomHeader;
    const height = readU16(sec1, base + 0x02) orelse return error.InvalidPspS2RoomHeader;
    const layer_hdrs_off = readU32(sec1, base + 0x08) orelse return error.InvalidPspS2RoomHeader;
    const ps1_layer_data_off = readU32(sec1, base + 0x18) orelse return error.InvalidPspS2RoomHeader;
    const coll_sel_off = readU32(sec1, base + 0x28) orelse return error.InvalidPspS2RoomHeader;
    const clut_count = readU32(sec1, base + 0x68) orelse return error.InvalidPspS2RoomHeader;
    const sheet_count = readU32(sec1, base + 0x6C) orelse return error.InvalidPspS2RoomHeader;
    const nlayers = readU32(sec1, base + 0x70) orelse return error.InvalidPspS2RoomHeader;
    const sheet_tbl = readU32(sec1, base + 0x94) orelse return error.InvalidPspS2RoomHeader;
    const b0_offs_ptr = readU32(sec1, base + 0x98) orelse return error.InvalidPspS2RoomHeader;
    const clut_tbl = readU32(sec1, base + 0x9C) orelse return error.InvalidPspS2RoomHeader;
    const b1_offs_ptr = readU32(sec1, base + 0xA0) orelse return error.InvalidPspS2RoomHeader;
    const b2_offs_ptr = readU32(sec1, base + 0xA4) orelse return error.InvalidPspS2RoomHeader;

    const sz0 = readU32(sec1, base + 0xA8) orelse return error.InvalidPspS2RoomHeader;
    const sz1 = readU32(sec1, base + 0xAC) orelse return error.InvalidPspS2RoomHeader;
    const sz2 = readU32(sec1, base + 0xB0) orelse return error.InvalidPspS2RoomHeader;
    const off0 = readU32(sec1, base + 0xB4) orelse return error.InvalidPspS2RoomHeader;
    const off1 = readU32(sec1, base + 0xB8) orelse return error.InvalidPspS2RoomHeader;
    const off2 = readU32(sec1, base + 0xBC) orelse return error.InvalidPspS2RoomHeader;

    if (width == 0 or height == 0 or width > 4096 or height > 4096 or (width % 8) != 0 or (height % 8) != 0)
        return error.InvalidPspS2RoomDimensions;
    if (nlayers == 0 or nlayers > 8 or sheet_count == 0 or sheet_count > 16 or clut_count == 0 or clut_count > 512)
        return error.InvalidPspS2RoomHeader;
    if (@as(usize, off0) + sz0 > sec1.len or @as(usize, off1) + sz1 > sec1.len or @as(usize, off2) + sz2 > sec1.len)
        return error.InvalidPspS2RoomBounds;

    const b0 = try psp_iso.inflateGzip(allocator, sec1[off0 .. off0 + sz0]);
    defer allocator.free(b0);
    const b1 = try psp_iso.inflateGzip(allocator, sec1[off1 .. off1 + sz1]);
    defer allocator.free(b1);
    const b2 = try psp_iso.inflateGzip(allocator, sec1[off2 .. off2 + sz2]);
    defer allocator.free(b2);

    const is_world_8x8 = (b0.len == (@as(usize, width) / 8) * (@as(usize, height) / 8) * 2);
    if (!is_world_8x8 and ((width % 16) != 0 or (height % 16) != 0))
        return error.InvalidPspS2RoomDimensions;
    const tile_px: usize = if (is_world_8x8) 8 else 16;

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const sheet_offs = try a.alloc(u32, sheet_count);
    for (0..sheet_count) |si| {
        const s_off = readU32(sec1, @as(usize, sheet_tbl) + si * 4) orelse return error.InvalidPspS2RoomHeader;
        if (@as(usize, s_off) + 0x40000 > sec1.len) return error.InvalidPspS2RoomBounds;
        sheet_offs[si] = s_off;
    }
    const clut_offs = try a.alloc(u32, clut_count);
    for (0..clut_count) |ci| {
        const c_off = readU32(sec1, @as(usize, clut_tbl) + ci * 4) orelse return error.InvalidPspS2RoomHeader;
        if (@as(usize, c_off) + 0x400 > sec1.len) return error.InvalidPspS2RoomBounds;
        clut_offs[ci] = c_off;
    }

    // Extract per-layer base pointers relative to each table's minimum pointer
    // so both <=64KB and >64KB layer tables index identically.
    const LayerMeta = struct {
        z: u16,
        idx: usize,
        tw: usize,
        th: usize,
        p0: usize,
        p1: usize,
        p2: usize,
    };
    const layers = try a.alloc(LayerMeta, nlayers);
    var min0: u32 = std.math.maxInt(u32);
    var min1: u32 = std.math.maxInt(u32);
    var min2: u32 = std.math.maxInt(u32);
    const r0_vals = try a.alloc(u32, nlayers);
    const r1_vals = try a.alloc(u32, nlayers);
    const r2_vals = try a.alloc(u32, nlayers);

    for (0..nlayers) |li| {
        r0_vals[li] = readU32(sec1, @as(usize, b0_offs_ptr) + li * 4) orelse return error.InvalidPspS2RoomHeader;
        r1_vals[li] = readU32(sec1, @as(usize, b1_offs_ptr) + li * 4) orelse return error.InvalidPspS2RoomHeader;
        r2_vals[li] = readU32(sec1, @as(usize, b2_offs_ptr) + li * 4) orelse return error.InvalidPspS2RoomHeader;
        min0 = @min(min0, r0_vals[li]);
        min1 = @min(min1, r1_vals[li]);
        min2 = @min(min2, r2_vals[li]);
    }

    const tw_room: usize = width / tile_px;
    const th_room: usize = height / tile_px;
    for (0..nlayers) |li| {
        const lho = readU32(sec1, @as(usize, layer_hdrs_off) + li * 4) orelse return error.InvalidPspS2RoomHeader;
        const lw_px = readU16(sec1, @as(usize, lho) + 4) orelse width;
        const lh_px = readU16(sec1, @as(usize, lho) + 6) orelse height;
        const z = readU16(sec1, @as(usize, lho) + 10) orelse 0;
        const ltw: usize = if (lw_px > 0 and (lw_px % tile_px) == 0) lw_px / tile_px else tw_room;
        const lth: usize = if (lh_px > 0 and (lh_px % tile_px) == 0) lh_px / tile_px else th_room;
        layers[li] = .{
            .z = z,
            .idx = li,
            .tw = ltw,
            .th = lth,
            .p0 = @intCast(r0_vals[li] - min0),
            .p1 = @intCast(r1_vals[li] - min1),
            .p2 = @intCast(r2_vals[li] - min2),
        };
    }

    const sortFn = struct {
        fn less(_: void, lhs: LayerMeta, rhs: LayerMeta) bool {
            if (lhs.z != rhs.z) return lhs.z > rhs.z;
            return lhs.idx < rhs.idx;
        }
    }.less;
    std.mem.sort(LayerMeta, layers, {}, sortFn);

    const pixels = try allocator.alloc(Pixel, @as(usize, width) * height);
    errdefer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 255 });

    for (layers) |layer| {
        const draw_th = @min(th_room, layer.th);
        const draw_tw = @min(tw_room, layer.tw);
        for (0..draw_th) |ty| {
            for (0..draw_tw) |tx| {
                const k = ty * layer.tw + tx;
                if (layer.p0 + k * 2 + 2 > b0.len or layer.p1 + k * 2 + 2 > b1.len or layer.p2 + k >= b2.len) continue;
                const tid = std.mem.readInt(u16, b0[layer.p0 + k * 2 ..][0..2], .little);
                if (!is_world_8x8 and tid == 0) continue;
                const cid = std.mem.readInt(u16, b1[layer.p1 + k * 2 ..][0..2], .little);
                const abr = b2[layer.p2 + k];
                const sh_idx = if (is_world_8x8) (tid >> 12) else (tid >> 10);
                const t_in = if (is_world_8x8) (tid & 4095) else (tid & 1023);
                if (sh_idx >= sheet_offs.len or cid >= clut_offs.len) continue;
                const sheet = sec1[sheet_offs[sh_idx] .. sheet_offs[sh_idx] + 0x40000];
                const clut = sec1[clut_offs[cid] .. clut_offs[cid] + 0x400];
                const gx0: usize = if (is_world_8x8) (t_in & 63) * 8 else (t_in & 31) * 16;
                const gy0: usize = if (is_world_8x8) (t_in >> 6) * 8 else (t_in >> 5) * 16;

                for (0..tile_px) |py| {
                    const src_row = (gy0 + py) * 512 + gx0;
                    const dst_row = (ty * tile_px + py) * width + tx * tile_px;
                    for (0..tile_px) |px| {
                        const cidx = sheet[src_row + px];
                        if (cidx == 0) continue;
                        const c = @as(usize, cidx) * 4;
                        const alpha = clut[c + 3];
                        if (alpha == 0) continue;
                        const r = clut[c + 0];
                        const g = clut[c + 1];
                        const b = clut[c + 2];
                        const dst = &pixels[dst_row + px];
                        if (abr < 4 and alpha < 200) {
                            dst[0] = @intCast(@min(@as(u16, 255), @as(u16, dst[0]) + @as(u16, r) / 2));
                            dst[1] = @intCast(@min(@as(u16, 255), @as(u16, dst[1]) + @as(u16, g) / 2));
                            dst[2] = @intCast(@min(@as(u16, 255), @as(u16, dst[2]) + @as(u16, b) / 2));
                            dst[3] = 255;
                        } else {
                            dst.* = .{ r, g, b, 255 };
                        }
                    }
                }
            }
        }
    }

    // Build 8x8 half-cell walkability grid from coll_sel (+0x28) + PS1 LZSS tilemaps (+0x18).
    const cw: usize = if (is_world_8x8) tw_room else tw_room * 2;
    const ch: usize = if (is_world_8x8) th_room else th_room * 2;
    const walkable = try allocator.alloc(u8, cw * ch);
    errdefer allocator.free(walkable);
    @memset(walkable, '1');

    if (coll_sel_off > 0 and coll_sel_off < sec1.len and ps1_layer_data_off > 0 and ps1_layer_data_off < sec1.len) {
        var coll_sels: std.ArrayList([]const u8) = .empty;
        for (0..32) |ci| {
            const cptr = readU32(sec1, @as(usize, coll_sel_off) + ci * 4) orelse break;
            if (cptr == 0 or @as(usize, cptr) + 64 > sec1.len) break;
            try coll_sels.append(a, sec1[cptr .. cptr + 64]);
        }
        const ps1_npages = readU32(sec1, base + 0x0C) orelse 0;
        if (coll_sels.items.len > 0) {
            if (is_world_8x8) {
                const raw_terrain = try a.alloc(u8, cw * ch);
                @memset(raw_terrain, '1');
                const ld_off = readU32(sec1, @as(usize, ps1_layer_data_off)) orelse 0;
                if (ld_off > 0 and ld_off < sec1.len) {
                    if (s2_lzss.decodeContainer(a, sec1, ld_off)) |dec| {
                        if (dec.output.len == cw * ch * 2) {
                            for (raw_terrain, 0..) |*cell, idx| {
                                const tid = std.mem.readInt(u16, dec.output[idx * 2 ..][0..2], .little);
                                const page: usize = if ((tid & 0xF000) != 0) ps1_npages else (tid >> 8);
                                if (page >= coll_sels.items.len) continue;
                                const tile_idx: usize = tid & 0xFF;
                                const cbyte = coll_sels.items[page][tile_idx / 4];
                                const shift: u3 = @intCast(6 - (tile_idx % 4) * 2);
                                cell.* = if (((cbyte >> shift) & 1) == 0) '1' else '0';
                            }
                            for (0..ch) |y| {
                                const r = (y -| 1) * cw;
                                for (walkable[y * cw ..][0..cw], 0..) |*cell, x| {
                                    const west = if (r + x == 0) '0' else raw_terrain[r + x - 1];
                                    cell.* = if (west == '1' and raw_terrain[r + x] == '1') '1' else '0';
                                }
                            }
                        }
                    } else |_| {}
                }
            } else {
                for (layers) |layer| {
                    const ld_off = readU32(sec1, @as(usize, ps1_layer_data_off) + layer.idx * 4) orelse continue;
                    if (ld_off == 0 or ld_off >= sec1.len) continue;
                    const dec = s2_lzss.decodeContainer(a, sec1, ld_off) catch continue;
                    const map_tiles = layer.tw * layer.th;
                    if (dec.output.len != map_tiles * 2) continue;
                    const draw_th = @min(th_room, layer.th);
                    const draw_tw = @min(tw_room, layer.tw);
                    for (0..draw_th) |ty| {
                        for (0..draw_tw) |tx| {
                            const tid = std.mem.readInt(u16, dec.output[(ty * layer.tw + tx) * 2 ..][0..2], .little);
                            if (tid == 0) continue;
                            const is_coll_only = (tid & 0xF000) != 0;
                            const page_idx: usize = if (is_coll_only) ps1_npages else (tid >> 6);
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

    return .{
        .width = width,
        .height = height,
        .nlayers = @intCast(nlayers),
        .sheets = sheet_count,
        .cluts = clut_count,
        .pixels = pixels,
        .walkable = walkable,
    };
}

pub fn decodeArea(allocator: std.mem.Allocator, raw: []u8, name: []const u8) !DecodedArea {
    const reg_area = areaRegionAndNumber(name) orelse return error.InvalidS2AreaName;
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const a = arena.allocator();

    const hdr = try psp_iso.parseBinHeader(raw);
    const sec1 = try hdr.sec1.slice(raw);
    if (sec1.len < 48) return error.InvalidPspS2AreaHeader;

    const top0 = readU32(sec1, 0) orelse return error.InvalidPspS2AreaHeader;
    const n_rooms = readU32(sec1, 4) orelse return error.InvalidPspS2AreaHeader;
    const room_tbl = readU32(sec1, 8) orelse return error.InvalidPspS2AreaHeader;
    if (n_rooms == 0 or n_rooms > 64 or @as(usize, room_tbl) + n_rooms * 4 > sec1.len)
        return error.InvalidPspS2AreaHeader;

    const room_ptrs = try a.alloc(u32, n_rooms);
    for (0..n_rooms) |ri| {
        room_ptrs[ri] = readU32(sec1, @as(usize, room_tbl) + ri * 4) orelse return error.InvalidPspS2AreaHeader;
    }

    // Parse area dialogues from the UTF-16LE text section (preserving 1-based line indices).
    var dialogues: std.ArrayList([]u8) = .empty;
    var raw_lines: std.ArrayList([]const u8) = .empty;
    if (hdr.text.length >= 2) {
        const tx_bytes = try hdr.text.slice(raw);
        const utf8_all = try psp_text.decodeUtf16LeToUtf8(a, tx_bytes);
        var line_it = std.mem.splitScalar(u8, utf8_all, '\n');
        while (line_it.next()) |raw_l| {
            const no_cr = std.mem.trimEnd(u8, raw_l, "\r");
            try raw_lines.append(a, no_cr);
            const cleaned = try cleanPspDialogue(a, no_cr);
            if (cleaned.len > 0) try dialogues.append(a, cleaned);
        }
    }

    // Parse scenes and 2D dialogue_banks from top0 (`[0]=sc_tbl, [1]=dlg_off, [2]=n_scenes`).
    var scenes: std.ArrayList(SceneData) = .empty;
    var dialogue_banks: [][][]u8 = &.{};
    if (top0 > 0 and @as(usize, top0) + 12 <= sec1.len) {
        const sc_tbl = readU32(sec1, top0 + 0) orelse 0;
        const dlg_off = readU32(sec1, top0 + 4) orelse 0;
        const n_scenes = readU32(sec1, top0 + 8) orelse 0;
        if (dlg_off > 0 and dlg_off < room_tbl and room_tbl <= sec1.len) {
            dialogue_banks = try parseDialogueBanks(a, sec1, dlg_off, room_tbl, raw_lines.items);
        }
        if (sc_tbl > 0 and n_scenes > 0 and n_scenes <= 64 and @as(usize, sc_tbl) + n_scenes * 24 <= sec1.len) {
            var bounds: std.ArrayList(usize) = .empty;
            for ([_]u32{ top0, sc_tbl, dlg_off, room_tbl }) |b| {
                if (b > 0 and b <= sec1.len) try bounds.append(a, b);
            }
            for (room_ptrs) |rp| {
                if (rp > 0 and rp <= sec1.len) try bounds.append(a, rp);
            }
            try bounds.append(a, sec1.len);
            for (0..n_scenes) |si| {
                const base = @as(usize, sc_tbl) + si * 24;
                const ev_cnt: usize = @min(@as(usize, readU16(sec1, base + 10) orelse 0), 256);
                const act_off = readU32(sec1, base + 16) orelse 0;
                const ev_off = readU32(sec1, base + 20) orelse 0;
                if (act_off > 0 and act_off <= sec1.len) try bounds.append(a, act_off);
                if (ev_off > 0 and ev_off <= sec1.len) {
                    try bounds.append(a, ev_off);
                    for (0..ev_cnt) |ei| {
                        const eb = @as(usize, ev_off) + ei * 12;
                        if (eb + 12 > sec1.len) break;
                        const pred_off = readU32(sec1, eb + 4) orelse break;
                        const script_off = readU32(sec1, eb + 8) orelse break;
                        if (pred_off > 0 and pred_off < sec1.len) try bounds.append(a, pred_off);
                        if (script_off > 0 and script_off < sec1.len) try bounds.append(a, script_off);
                    }
                }
            }
            std.mem.sort(usize, bounds.items, {}, std.sort.asc(usize));

            for (0..n_scenes) |si| {
                const base = @as(usize, sc_tbl) + si * 24;
                const room_idx = sec1[base];
                const enc_gate = readU16(sec1, base + 2) orelse 0;
                const act_cnt: usize = @min(@as(usize, sec1[base + 8]), 56);
                const ev_cnt: usize = @min(@as(usize, readU16(sec1, base + 10) orelse 0), 256);
                const act_off = readU32(sec1, base + 16) orelse 0;
                const ev_off = readU32(sec1, base + 20) orelse 0;

                var actors: std.ArrayList(ActorSpawn) = .empty;
                if (act_off > 0 and act_off < sec1.len) {
                    for (0..act_cnt) |ai| {
                        const ab = @as(usize, act_off) + ai * 20;
                        if (ab + 20 > sec1.len) break;
                        const cid = readU16(sec1, ab + 6) orelse break;
                        const hx = readU16(sec1, ab + 12) orelse 0;
                        const hy = readU16(sec1, ab + 14) orelse 0;
                        try actors.append(a, .{
                            .slot = @intCast(8 + ai),
                            .char_id = cid,
                            .x = @as(i32, hx) * 8,
                            .y = @as(i32, hy) * 8,
                            .facing = sec1[ab + 8] & 3,
                            .visible = sec1[ab + 1] != 0,
                        });
                    }
                }

                var events: std.ArrayList(EventEntry) = .empty;
                if (ev_off > 0 and ev_off < sec1.len) {
                    for (0..ev_cnt) |ei| {
                        const eb = @as(usize, ev_off) + ei * 12;
                        if (eb + 12 > sec1.len) break;
                        const trig = readU32(sec1, eb) orelse break;
                        const pred_off = readU32(sec1, eb + 4) orelse break;
                        const script_off = readU32(sec1, eb + 8) orelse break;
                        if (trig > 0xFF or pred_off == 0 or pred_off >= sec1.len or script_off == 0 or script_off >= sec1.len) break;

                        const pred_limit = nextObjectBound(bounds.items, pred_off, 128, sec1.len);
                        var pe: usize = pred_off;
                        while (pe < pred_limit and sec1[pe] != 0xFF) : (pe += 1) {}
                        if (pe >= pred_limit or sec1[pe] != 0xFF) break;

                        const script_slice = sliceEventScript(bounds.items, sec1, script_off) orelse break;

                        try events.append(a, .{
                            .trigger_mask = @truncate(trig),
                            .predicate_hex = try hexEncode(a, sec1[pred_off .. pe + 1]),
                            .script_hex = try hexEncode(a, script_slice),
                        });
                    }
                }

                try scenes.append(a, .{
                    .scene_index = @intCast(si),
                    .room_idx = room_idx,
                    .encounter_gate = enc_gate,
                    .actors = try actors.toOwnedSlice(a),
                    .events = try events.toOwnedSlice(a),
                });
            }
        }
    }

    const stem = name[0 .. name.len - 4];
    const area_id = try std.ascii.allocUpperString(a, stem);

    return .{
        .region = reg_area.region,
        .area = reg_area.area,
        .area_id = area_id,
        .sec1 = sec1,
        .room_ptrs = room_ptrs,
        .scenes = try scenes.toOwnedSlice(a),
        .dialogues = try dialogues.toOwnedSlice(a),
        .dialogue_banks = dialogue_banks,
        .raw = raw,
        .arena = arena,
    };
}

fn nextObjectBound(bounds: []const usize, off: usize, max_len: usize, sec_len: usize) usize {
    const cap = @min(sec_len, off +| max_len);
    for (bounds) |b| {
        if (b > off) return @min(b, cap);
    }
    return cap;
}

pub fn sliceEventScript(bounds: []const usize, sec1: []const u8, script_off: usize) ?[]const u8 {
    if (script_off == 0 or script_off >= sec1.len) return null;
    const limit = nextObjectBound(bounds, script_off, 8192, sec1.len);
    const end_rel = std.mem.lastIndexOf(u8, sec1[script_off..limit], &.{ 0xFF, 0xFE }) orelse return null;
    return sec1[script_off .. script_off + end_rel + 2];
}

pub fn parseDialogueBanks(
    a: std.mem.Allocator,
    sec1: []const u8,
    dlg_off: u32,
    room_tbl: u32,
    raw_lines: []const []const u8,
) ![][][]u8 {
    if (dlg_off >= room_tbl or room_tbl > sec1.len) return &.{};
    var min_target: u32 = room_tbl;
    var scan: u32 = dlg_off;
    while (scan + 4 <= min_target) : (scan += 4) {
        const ptr = readU32(sec1, scan) orelse break;
        if (ptr == 0) continue;
        if (ptr > dlg_off and ptr < room_tbl and (ptr % 4) == 0) {
            if (ptr < min_target) min_target = ptr;
        }
    }
    const bank_count: usize = @min(@as(usize, 128), @as(usize, min_target - dlg_off) / 4);
    if (bank_count == 0) return &.{};

    var uniq: std.ArrayList(u32) = .empty;
    for (0..bank_count) |bi| {
        const bp = readU32(sec1, @as(usize, dlg_off) + bi * 4) orelse 0;
        if (bp > dlg_off and bp < room_tbl and (bp % 4) == 0) {
            var seen = false;
            for (uniq.items) |u| if (u == bp) {
                seen = true;
                break;
            };
            if (!seen) try uniq.append(a, bp);
        }
    }
    try uniq.append(a, room_tbl);
    std.mem.sort(u32, uniq.items, {}, std.sort.asc(u32));

    const banks = try a.alloc([][]u8, bank_count);
    for (0..bank_count) |bi| {
        const bp = readU32(sec1, @as(usize, dlg_off) + bi * 4) orelse 0;
        if (bp <= dlg_off or bp >= room_tbl or (bp % 4) != 0) {
            banks[bi] = &.{};
            continue;
        }
        const next_ptr: u32 = for (uniq.items) |u| {
            if (u > bp) break u;
        } else room_tbl;
        var entries_cnt = @as(usize, next_ptr - bp) / 4;
        while (entries_cnt > 0) {
            const tail = readU32(sec1, @as(usize, bp) + (entries_cnt - 1) * 4) orelse 0;
            if (tail != 0) break;
            entries_cnt -= 1;
        }
        const lines = try a.alloc([]u8, entries_cnt);
        for (0..entries_cnt) |li| {
            const lid = readU32(sec1, @as(usize, bp) + li * 4) orelse 0;
            if (lid >= 1 and lid <= raw_lines.len) {
                lines[li] = try cleanPspDialogue(a, raw_lines[lid - 1]);
            } else {
                lines[li] = try a.dupe(u8, "");
            }
        }
        banks[bi] = lines;
    }
    return banks;
}

pub fn exportS2Rooms(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_dir: []const u8,
    area_filter: ?[]const u8,
) !S2RoomsSummary {
    const cwd = std.Io.Dir.cwd();
    const rooms_root = try std.fmt.allocPrint(allocator, "{s}/s2/rooms", .{out_dir});
    defer allocator.free(rooms_root);
    try cwd.createDirPath(io, rooms_root);

    var gsd2 = try iso.openGsd(io, allocator, gsd2_iso_path);
    defer gsd2.deinit();

    var records: std.ArrayList(ExportedS2Room) = .empty;
    defer {
        for (records.items) |r| {
            allocator.free(r.area);
            allocator.free(r.file);
        }
        records.deinit(allocator);
    }

    var areas_processed: usize = 0;
    var rooms_rendered: usize = 0;

    for (gsd2.entries) |entry| {
        if (!isS2AreaArchive(entry.name)) continue;
        if (area_filter) |f| {
            if (!std.ascii.eqlIgnoreCase(entry.name, f) and
                !std.ascii.eqlIgnoreCase(entry.name[0..4], f)) continue;
        }
        const raw = try gsd2.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(raw);
        var decoded = decodeArea(allocator, raw, entry.name) catch continue;
        defer decoded.deinit();

        const stem = entry.name[0..4];
        const adir = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ rooms_root, stem });
        defer allocator.free(adir);
        try cwd.createDirPath(io, adir);

        for (decoded.room_ptrs, 0..) |rp, ri| {
            var rr = renderRoom(allocator, decoded.sec1, rp) catch continue;
            defer rr.deinit(allocator);
            const png = try rgba_png.encode(allocator, rr.width, rr.height, rr.pixels);
            defer allocator.free(png);

            const rel = try std.fmt.allocPrint(allocator, "s2/rooms/{s}/room_{d:0>2}.png", .{ stem, ri });
            errdefer allocator.free(rel);
            const full = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel });
            defer allocator.free(full);
            try cwd.writeFile(io, .{ .sub_path = full, .data = png });

            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(png, &digest, .{});
            try records.append(allocator, .{
                .area = try allocator.dupe(u8, stem),
                .room_index = @intCast(ri),
                .width_px = rr.width,
                .height_px = rr.height,
                .layers = rr.nlayers,
                .sheets = rr.sheets,
                .cluts = rr.cluts,
                .file = rel,
                .png_sha256 = std.fmt.bytesToHex(digest, .lower),
            });
            rooms_rendered += 1;
        }
        areas_processed += 1;
    }

    const mpath = try std.fmt.allocPrint(allocator, "{s}/manifest.zon", .{rooms_root});
    defer allocator.free(mpath);
    const mbytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden2-psp-rooms/1",
        .areas_processed = areas_processed,
        .rooms = records.items,
    });
    defer allocator.free(mbytes);
    try cwd.writeFile(io, .{ .sub_path = mpath, .data = mbytes });

    return .{ .areas_processed = areas_processed, .rooms_rendered = rooms_rendered };
}

test "isS2AreaArchive recognizes v[a-k]NN.bin and rejects non-areas" {
    try std.testing.expect(isS2AreaArchive("va01.bin"));
    try std.testing.expect(isS2AreaArchive("vk37.bin"));
    try std.testing.expect(!isS2AreaArchive("va1.bin"));
    try std.testing.expect(!isS2AreaArchive("war_00.bin"));
    try std.testing.expect(!isS2AreaArchive("player_shu.bin"));
}

test "isS2WorldArchive recognizes w[a-j].bin and maps region 12 world areas" {
    try std.testing.expect(isS2WorldArchive("wa.bin"));
    try std.testing.expect(isS2WorldArchive("wj.bin"));
    try std.testing.expect(!isS2WorldArchive("wf.bin"));
    try std.testing.expect(!isS2WorldArchive("wk.bin"));
    try std.testing.expect(!isS2WorldArchive("va01.bin"));
    const wa = areaRegionAndNumber("wa.bin").?;
    try std.testing.expectEqual(@as(u8, 12), wa.region);
    try std.testing.expectEqual(@as(u8, 0), wa.area);
    const wj = areaRegionAndNumber("wj.bin").?;
    try std.testing.expectEqual(@as(u8, 12), wj.region);
    try std.testing.expectEqual(@as(u8, 9), wj.area);
}

test "cleanPspDialogue expands hero token and newlines cleanly" {
    const a = std.testing.allocator;
    const raw = "\xe2\x99\x82\xe3\x88\xb1!\xe2\x88\xa0\xe2\x97\x8e" ++ "3\xe2\x88\xa8" ++ "OK";
    const cleaned = try cleanPspDialogue(a, raw);
    defer a.free(cleaned);
    try std.testing.expectEqualStrings("\xe3\x83\xaa\xe3\x82\xaa\xe3\x82\xa6!\n\n---\nOK", cleaned);
}

test "parseDialogueBanks resolves 1-based line indices, aliased pointers, and empty slots" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var sec1: [96]u8 = @splat(0);
    const w32 = struct {
        fn put(buf: []u8, off: usize, v: u32) void {
            std.mem.writeInt(u32, buf[off..][0..4], v, .little);
        }
    }.put;
    // dlg_off=16: bank0->32, bank1->0, bank2->32 (alias), bank3->44; room_tbl=60
    w32(&sec1, 16, 32);
    w32(&sec1, 20, 0);
    w32(&sec1, 24, 32);
    w32(&sec1, 28, 44);
    w32(&sec1, 32, 1);
    w32(&sec1, 36, 2);
    w32(&sec1, 40, 0); // trailing alignment pad
    w32(&sec1, 44, 3);

    const raw_lines = [_][]const u8{ "First\xe2\x88\xa8Page", "Second", "Third" };
    const banks = try parseDialogueBanks(a, &sec1, 16, 60, &raw_lines);
    try std.testing.expectEqual(@as(usize, 4), banks.len);
    try std.testing.expectEqual(@as(usize, 2), banks[0].len);
    try std.testing.expectEqualStrings("First\n---\nPage", banks[0][0]);
    try std.testing.expectEqualStrings("Second", banks[0][1]);
    try std.testing.expectEqual(@as(usize, 0), banks[1].len);
    try std.testing.expectEqual(@as(usize, 2), banks[2].len);
    try std.testing.expectEqualStrings("Third", banks[3][0]);
}

test "sliceEventScript preserves 0x31 fork scripts containing interior 0xFF 0xFE markers" {
    const fork_script = [_]u8{ 0x31, 0x02, 0x08, 0xFF, 0xFE, 0x08, 0xFF, 0xFE, 0x32, 0x20, 0x02, 0x00, 0x74, 0x79, 0xFF, 0xFE };
    const next_script = [_]u8{ 0x18, 0x08, 0x01, 0x00, 0xFF, 0xFE };
    var sec1: [64]u8 = @splat(0);
    @memcpy(sec1[10 .. 10 + fork_script.len], &fork_script);
    @memcpy(sec1[30 .. 30 + next_script.len], &next_script);
    const bounds = [_]usize{ 10, 30, sec1.len };
    const s0 = sliceEventScript(&bounds, &sec1, 10).?;
    const s1 = sliceEventScript(&bounds, &sec1, 30).?;
    try std.testing.expectEqualSlices(u8, &fork_script, s0);
    try std.testing.expectEqualSlices(u8, &next_script, s1);
}
