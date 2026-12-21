//! Suikoden II (`CDROM/010_ARA/VA01.BIN` and general `V*.BIN` area overlays)
//! room tilemap, collision, dialogue, actor spawn, and Event VM script extractor.
//!
//! Proven against `CDROM/010_ARA/VA01.BIN` (Buffer 1 base `0x8010DC50`) and
//! `SLUS_009.58` Event VM pump loop (`0x8009DCE0..0x8009DDC0`, dispatch table
//! `@0x800ECBF8`, 117 slots / 115 active handlers, `0xFF 0xFE` terminator):
//! - Room struct (64 B):
//!     +0x00 u16 width_px, +0x02 u16 height_px, +0x04 u8 layer_count,
//!     +0x08 u32 layer_hdrs_ptr (each 24 B, u16 z @ +10),
//!     +0x0C u32 page_count, +0x10 u32 page_abr_ptr (PS1 ABR: 4=opaque, 2=B-F),
//!     +0x14 u32 pages_ptr (LZSS -> 16,384 B = 128x128 8bpp),
//!     +0x18 u32 layer_data_ptr (LZSS -> (w/16)*(h/16)*2 B of u16 tile IDs),
//!     +0x1C u32 clut_count, +0x20 u32 cluts_ptr (256 x u16 RGB555 each),
//!     +0x24 u32 clut_sel_ptr (64 B per page, 1 byte per 16x16 tile),
//!     +0x28 u32 coll_sel_ptr (64 B per page, 4 x 2-bit 8x8 quadrant flags;
//!           may include trailing collision-only pages beyond `page_count`).

const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const rgba_png = @import("compiler_shared").rgba_png;
const s2_lzss = @import("compiler_shared").s2_lzss;
const s2_play = @import("s2_play.zig");
const s2_text = @import("s2_text.zig");
const zon_fmt = @import("compiler_shared").zon_fmt;

pub const Pixel = rgba_png.Pixel;

pub const buffer1_base: u32 = 0x8010DC50;
pub const buffer2_base: u32 = 0x8015DC50;
pub const tile_page_bytes: usize = 16384;

pub const Error = error{
    InvalidAreaHeader,
    InvalidOverlayPointer,
    InvalidRoomHeader,
    UnexpectedTilePageSize,
    UnexpectedLayerMapSize,
};

pub const ActorSpawn = struct {
    char_id: u16,
    x: u16,
    y: u16,
    flags: u16,
};

pub const EventProgram = struct {
    index: usize,
    trigger_flags: u32,
    predicate_hex: []const u8,
    script_hex: []const u8,
};

pub const RoomManifest = struct {
    index: usize,
    png_file: []const u8,
    width: u16,
    height: u16,
    layers: u8,
    pages: u32,
    cluts: u32,
    collision_w: u16,
    collision_h: u16,
    blocked_half_cells: usize,
    spawn_x: u16,
    spawn_y: u16,
    actors: []const ActorSpawn,
    events: []const EventProgram,
    rgba_sha256: []const u8,
};

pub const NpcSlot = struct {
    char_id: u32,
    has_sprite: bool,
    has_portrait: bool,
    flags: u32,
};

pub const AreaManifest = struct {
    schema: []const u8 = "suikoden2-area/1",
    origin: []const u8 = "s2-extracted-area/1",
    source_path: []const u8,
    load_base: u32,
    room_count: usize,
    npc_slots: []const NpcSlot,
    dialogues: []const []const u8,
    rooms: []const RoomManifest,
    combined_rgba_sha256: []const u8,
};

pub const AreaSweepSummary = struct {
    schema: []const u8 = "suikoden2-areas-sweep/1",
    areas_total: usize,
    areas_decoded: usize,
    rooms_decoded: usize,
    layers_decoded: usize,
    dialogues_total: usize,
    combined_rgba_sha256: []const u8,
};

pub fn detectLoadBase(data: []const u8) Error!u32 {
    if (data.len < 4) return error.InvalidAreaHeader;
    const entry = std.mem.readInt(u32, data[0..4], .little);
    if (entry >= buffer2_base and entry - buffer2_base < data.len) return buffer2_base;
    if (entry >= buffer1_base and entry - buffer1_base < data.len) return buffer1_base;
    return error.InvalidAreaHeader;
}

fn ramToOffset(data: []const u8, base: u32, ram: u32) Error!usize {
    if (ram < base) return error.InvalidOverlayPointer;
    const off: usize = ram - base;
    if (off >= data.len) return error.InvalidOverlayPointer;
    return off;
}

fn readU32Ram(data: []const u8, base: u32, ram: u32) Error!u32 {
    const off = try ramToOffset(data, base, ram);
    if (off + 4 > data.len) return error.InvalidOverlayPointer;
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

fn readU16Ram(data: []const u8, base: u32, ram: u32) Error!u16 {
    const off = try ramToOffset(data, base, ram);
    if (off + 2 > data.len) return error.InvalidOverlayPointer;
    return std.mem.readInt(u16, data[off..][0..2], .little);
}

pub fn blendPsxAbr(dst: [3]u8, src: [3]u8, abr: u8) [3]u8 {
    return switch (abr) {
        0 => .{
            @intCast((@as(u16, dst[0]) + src[0]) >> 1),
            @intCast((@as(u16, dst[1]) + src[1]) >> 1),
            @intCast((@as(u16, dst[2]) + src[2]) >> 1),
        },
        1 => .{
            @intCast(@min(255, @as(u16, dst[0]) + src[0])),
            @intCast(@min(255, @as(u16, dst[1]) + src[1])),
            @intCast(@min(255, @as(u16, dst[2]) + src[2])),
        },
        2 => .{
            @intCast(if (dst[0] > src[0]) dst[0] - src[0] else 0),
            @intCast(if (dst[1] > src[1]) dst[1] - src[1] else 0),
            @intCast(if (dst[2] > src[2]) dst[2] - src[2] else 0),
        },
        3 => .{
            @intCast(@min(255, @as(u16, dst[0]) + (src[0] >> 2))),
            @intCast(@min(255, @as(u16, dst[1]) + (src[1] >> 2))),
            @intCast(@min(255, @as(u16, dst[2]) + (src[2] >> 2))),
        },
        else => src,
    };
}

const LayerOrder = struct {
    z: u16,
    idx: u8,
    tw: usize,
    th: usize,
    tiles: []const u16,
};

fn layerBackToFront(_: void, a: LayerOrder, b: LayerOrder) bool {
    if (a.z != b.z) return a.z > b.z;
    return a.idx > b.idx;
}

fn hexAlloc(allocator: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const alphabet = "0123456789abcdef";
    const out = try allocator.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |b, i| {
        out[i * 2] = alphabet[b >> 4];
        out[i * 2 + 1] = alphabet[b & 0x0F];
    }
    return out;
}

/// Slice an Event VM bytecode or predicate stream up to and including its
/// `0xFF 0xFE` terminator (verified at `SLUS_009.58 @0x8009DD04`), bounded by
/// `max_len` bytes.
pub fn sliceVmStream(data: []const u8, start: usize, max_len: usize) []const u8 {
    const limit = @min(data.len, start + max_len);
    var i = start;
    while (i + 1 < limit) : (i += 1) {
        if (data[i] == 0xFF and data[i + 1] == 0xFE) {
            return data[start .. i + 2];
        }
    }
    return data[start..limit];
}

pub fn extractToDir(
    io: std.Io,
    arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    iso_path: []const u8,
    out_dir: std.Io.Dir,
) !AreaManifest {
    const entry = try catalog.findEntry(entries, iso_path);
    const data = try image.extract(io, arena, entry.lba, entry.size);
    return extractFromBytes(io, arena, iso_path, data, out_dir);
}

pub fn extractFromBytes(
    io: std.Io,
    arena: std.mem.Allocator,
    source_path: []const u8,
    data: []const u8,
    out_dir: ?std.Io.Dir,
) !AreaManifest {
    const base = try detectLoadBase(data);
    const hdr_ram = std.mem.readInt(u32, data[0..4], .little);
    const hdr0 = try readU32Ram(data, base, hdr_ram + 0);
    const declared_rooms: usize = try readU32Ram(data, base, hdr_ram + 4);
    const rooms_tbl_ram = try readU32Ram(data, base, hdr_ram + 8);
    const npc_count: usize = try readU32Ram(data, base, hdr_ram + 16);
    const npc_tbl_ram = try readU32Ram(data, base, hdr_ram + 20);
    if (declared_rooms == 0 or declared_rooms > 64) return error.InvalidAreaHeader;

    // Count valid room-graphics pointers in hdr[2]: some areas declare more
    // logical room scenes than unique room-graphics structs, terminating the
    // pointer run with non-RAM camera/lighting words (e.g. 0x03140000).
    var room_ptrs: std.ArrayList(u32) = .empty;
    for (0..declared_rooms) |ri| {
        const ptr_ram = rooms_tbl_ram + @as(u32, @intCast(ri * 4));
        if (ptr_ram < base or ptr_ram - base + 4 > data.len) break;
        const rr = try readU32Ram(data, base, ptr_ram);
        if (rr < base or rr - base + 64 > data.len) break;
        try room_ptrs.append(arena, rr);
    }
    const room_count = room_ptrs.items.len;
    if (room_count == 0) return error.InvalidAreaHeader;

    // NPC slots at hdr[5] (16 B each: char_id, sprite_sec, portrait_ptr, flags).
    var npc_slots: []NpcSlot = &.{};
    if (npc_count > 0 and npc_count <= 256 and npc_tbl_ram >= base and npc_tbl_ram - base + npc_count * 16 <= data.len) {
        npc_slots = try arena.alloc(NpcSlot, npc_count);
        for (0..npc_count) |i| {
            const nr = npc_tbl_ram + @as(u32, @intCast(i * 16));
            npc_slots[i] = .{
                .char_id = try readU32Ram(data, base, nr + 0),
                .has_sprite = (try readU32Ram(data, base, nr + 4)) != 0,
                .has_portrait = (try readU32Ram(data, base, nr + 8)) != 0,
                .flags = try readU32Ram(data, base, nr + 12),
            };
        }
    }

    // Scene/dialogue header at hdr[0]: [0]=room_scenes_ptr, [1]=dlg_and_rooms_ptr.
    var room_scenes_ram: u32 = 0;
    var dialogues: std.ArrayList([]const u8) = .empty;
    if (hdr0 >= base and hdr0 - base + 8 <= data.len) {
        room_scenes_ram = try readU32Ram(data, base, hdr0 + 0);
        const dlg_hdr_ram = try readU32Ram(data, base, hdr0 + 4);
        if (dlg_hdr_ram >= base and dlg_hdr_ram - base + 4 <= data.len) {
            const dlg_tbl_ram = try readU32Ram(data, base, dlg_hdr_ram + 0);
            if (dlg_tbl_ram >= base and dlg_tbl_ram - base + 4 <= data.len) {
                var cur = dlg_tbl_ram;
                while (cur + 4 <= base + @as(u32, @intCast(data.len))) : (cur += 4) {
                    const ptr = try readU32Ram(data, base, cur);
                    if (ptr < base or ptr >= dlg_tbl_ram) break;
                    const fo = try ramToOffset(data, base, ptr);
                    const decoded = try s2_text.decodeAlloc(arena, data[fo..@min(data.len, fo + 512)], .{ .dialogue_controls = true });
                    try dialogues.append(arena, decoded);
                }
            }
        }
    }

    const room_manifests = try arena.alloc(RoomManifest, room_count);
    var combined_hash = std.crypto.hash.sha2.Sha256.init(.{});

    for (room_ptrs.items, 0..) |room_ram, ri| {
        const width = try readU16Ram(data, base, room_ram + 0);
        const height = try readU16Ram(data, base, room_ram + 2);
        if (width == 0 or height == 0 or (width % 16) != 0 or (height % 16) != 0) return error.InvalidRoomHeader;
        const tw: usize = width / 16;
        const th: usize = height / 16;

        const room_off = try ramToOffset(data, base, room_ram);
        const nlayers: u8 = data[room_off + 4];
        const layer_hdrs_ram = try readU32Ram(data, base, room_ram + 8);
        const npages: usize = try readU32Ram(data, base, room_ram + 12);
        const abr_ram = try readU32Ram(data, base, room_ram + 16);
        const pages_ram = try readU32Ram(data, base, room_ram + 20);
        const layer_data_ram = try readU32Ram(data, base, room_ram + 24);
        const ncluts: usize = try readU32Ram(data, base, room_ram + 28);
        const cluts_ram = try readU32Ram(data, base, room_ram + 32);
        const clut_sel_ram = try readU32Ram(data, base, room_ram + 36);
        const coll_sel_ram = try readU32Ram(data, base, room_ram + 40);

        const abr_off = try ramToOffset(data, base, abr_ram);
        if (abr_off + npages > data.len) return error.InvalidRoomHeader;
        const abrs = data[abr_off .. abr_off + npages];

        const pages = try arena.alloc([]const u8, npages);
        const clut_sels = try arena.alloc([]const u8, npages);
        for (0..npages) |pi| {
            const p_ram = try readU32Ram(data, base, pages_ram + @as(u32, @intCast(pi * 4)));
            const dec = try s2_lzss.decodeContainer(arena, data, try ramToOffset(data, base, p_ram));
            if (dec.output.len != tile_page_bytes) return error.UnexpectedTilePageSize;
            pages[pi] = dec.output;

            const cs_ram = try readU32Ram(data, base, clut_sel_ram + @as(u32, @intCast(pi * 4)));
            const cs_off = try ramToOffset(data, base, cs_ram);
            if (cs_off + 64 > data.len) return error.InvalidRoomHeader;
            clut_sels[pi] = data[cs_off .. cs_off + 64];
        }

        // Collision tables at room+0x28: null-terminated pointer array (may have
        // trailing collision-only pages beyond `npages`, as in VA01 Room 1 page 6).
        var coll_sels: std.ArrayList([]const u8) = .empty;
        if (coll_sel_ram >= base) {
            var ci: usize = 0;
            while (ci < 32) : (ci += 1) {
                const slot = coll_sel_ram + @as(u32, @intCast(ci * 4));
                if (slot - base + 4 > data.len) break;
                const c_ram = try readU32Ram(data, base, slot);
                if (c_ram == 0 or c_ram < base or c_ram - base + 64 > data.len) break;
                const c_off: usize = c_ram - base;
                try coll_sels.append(arena, data[c_off .. c_off + 64]);
            }
        }

        const cluts = try arena.alloc([256]u16, ncluts);
        for (0..ncluts) |ci| {
            const c_ram = try readU32Ram(data, base, cluts_ram + @as(u32, @intCast(ci * 4)));
            const c_off = try ramToOffset(data, base, c_ram);
            if (c_off + 512 > data.len) return error.InvalidRoomHeader;
            for (0..256) |k| {
                cluts[ci][k] = std.mem.readInt(u16, data[c_off + k * 2 ..][0..2], .little);
            }
        }

        const layer_orders = try arena.alloc(LayerOrder, nlayers);
        for (0..nlayers) |li| {
            const lh_ram = try readU32Ram(data, base, layer_hdrs_ram + @as(u32, @intCast(li * 4)));
            const ld_ram = try readU32Ram(data, base, layer_data_ram + @as(u32, @intCast(li * 4)));
            const lw = try readU16Ram(data, base, lh_ram + 4);
            const lh_px = try readU16Ram(data, base, lh_ram + 6);
            const ltw: usize = if (lw > 0 and (lw % 16) == 0) lw / 16 else tw;
            const lth: usize = if (lh_px > 0 and (lh_px % 16) == 0) lh_px / 16 else th;
            const z = try readU16Ram(data, base, lh_ram + 10);
            const dec = try s2_lzss.decodeContainer(arena, data, try ramToOffset(data, base, ld_ram));
            if (dec.output.len != ltw * lth * 2) return error.UnexpectedLayerMapSize;
            const tiles = try arena.alloc(u16, ltw * lth);
            for (0..ltw * lth) |ti| {
                tiles[ti] = std.mem.readInt(u16, dec.output[ti * 2 ..][0..2], .little);
            }
            layer_orders[li] = .{ .z = z, .idx = @intCast(li), .tw = ltw, .th = lth, .tiles = tiles };
        }
        std.mem.sort(LayerOrder, layer_orders, {}, layerBackToFront);

        // Render room RGBA8 scenery + build 8x8 half-cell collision grid.
        const pixels = try arena.alloc(Pixel, @as(usize, width) * height);
        @memset(pixels, .{ 0, 0, 0, 255 });
        const cw: usize = tw * 2;
        const ch: usize = th * 2;
        const coll_grid = try arena.alloc(u8, cw * ch);
        @memset(coll_grid, 0);

        for (layer_orders) |layer| {
            const draw_th = @min(th, layer.th);
            const draw_tw = @min(tw, layer.tw);
            for (0..draw_th) |ty| {
                for (0..draw_tw) |tx| {
                    const tid = layer.tiles[ty * layer.tw + tx];
                    if (tid == 0) continue;
                    const is_coll_only = (tid & 0xF000) != 0;
                    const page_idx: usize = if (is_coll_only) npages else (tid >> 6);
                    const tile_in_page: usize = if (is_coll_only) ((tid & 0x0FFF) % 64) else (tid & 0x3F);

                    if (page_idx < coll_sels.items.len) {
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
                                if (v != 0) coll_grid[(ty * 2 + qy) * cw + (tx * 2 + qx)] |= v;
                            }
                        }
                    }

                    if (is_coll_only or page_idx >= npages) continue;
                    const page = pages[page_idx];
                    const abr = abrs[page_idx];
                    const clut_idx = clut_sels[page_idx][tile_in_page];
                    if (clut_idx >= ncluts) continue;
                    const clut = &cluts[clut_idx];
                    const tex_u: usize = (tile_in_page & 7) * 16;
                    const tex_v: usize = ((tile_in_page >> 3) & 7) * 16;
                    for (0..16) |py| {
                        const src_row = (tex_v + py) * 128 + tex_u;
                        const dst_row = (ty * 16 + py) * width + tx * 16;
                        for (0..16) |px| {
                            const idx = page[src_row + px];
                            if (idx == 0) continue;
                            const word = clut[idx];
                            if (word == 0) continue;
                            const sr: u8 = @intCast((word & 31) * 255 / 31);
                            const sg: u8 = @intCast(((word >> 5) & 31) * 255 / 31);
                            const sb: u8 = @intCast(((word >> 10) & 31) * 255 / 31);
                            const dst = &pixels[dst_row + px];
                            if (abr < 4 and (word & 0x8000) != 0) {
                                const b = blendPsxAbr(.{ dst[0], dst[1], dst[2] }, .{ sr, sg, sb }, abr);
                                dst.* = .{ b[0], b[1], b[2], 255 };
                            } else {
                                dst.* = .{ sr, sg, sb, 255 };
                            }
                        }
                    }
                }
            }
        }

        var blocked_half_cells: usize = 0;
        for (coll_grid) |c| {
            if (c != 0) blocked_half_cells += 1;
        }

        var spawn_x: u16 = 0;
        var spawn_y: u16 = 0;
        var actors: std.ArrayList(ActorSpawn) = .empty;
        var events: std.ArrayList(EventProgram) = .empty;
        if (room_scenes_ram >= base and room_scenes_ram - base + (ri + 1) * 24 <= data.len) {
            const sc_ram = room_scenes_ram + @as(u32, @intCast(ri * 24));
            spawn_x = try readU16Ram(data, base, sc_ram + 8);
            spawn_y = try readU16Ram(data, base, sc_ram + 10);
            const actors_ram = try readU32Ram(data, base, sc_ram + 16);
            const events_ram = try readU32Ram(data, base, sc_ram + 20);
            const next_events_ram: u32 = if (ri + 1 < declared_rooms and room_scenes_ram - base + (ri + 2) * 24 <= data.len)
                try readU32Ram(data, base, room_scenes_ram + @as(u32, @intCast((ri + 1) * 24)) + 20)
            else
                room_scenes_ram;

            if (actors_ram >= base and actors_ram - base < data.len) {
                const actors_end_ram: u32 = if (ri + 1 < declared_rooms and room_scenes_ram - base + (ri + 2) * 24 <= data.len)
                    try readU32Ram(data, base, room_scenes_ram + @as(u32, @intCast((ri + 1) * 24)) + 16)
                else
                    actors_ram;
                if (actors_end_ram > actors_ram and actors_end_ram - base <= data.len) {
                    var a_cur = actors_ram;
                    while (a_cur + 20 <= actors_end_ram) : (a_cur += 20) {
                        const f0 = try readU16Ram(data, base, a_cur + 0);
                        if (f0 == 0 or f0 == 0xFFFF) break;
                        try actors.append(arena, .{
                            .flags = f0,
                            .char_id = try readU16Ram(data, base, a_cur + 6),
                            .x = try readU16Ram(data, base, a_cur + 12),
                            .y = try readU16Ram(data, base, a_cur + 14),
                        });
                    }
                }
            }

            if (events_ram >= base and next_events_ram > events_ram and next_events_ram - base <= data.len) {
                const ev_cnt = @min((next_events_ram - events_ram) / 12, 256);
                for (0..ev_cnt) |ei| {
                    const e_ram = events_ram + @as(u32, @intCast(ei * 12));
                    const trig = try readU32Ram(data, base, e_ram + 0);
                    const pred_ram = try readU32Ram(data, base, e_ram + 4);
                    const scr_ram = try readU32Ram(data, base, e_ram + 8);
                    const pred_bytes = if (pred_ram >= base and pred_ram - base < data.len)
                        sliceVmStream(data, pred_ram - base, 64)
                    else
                        &[_]u8{};
                    const scr_bytes = if (scr_ram >= base and scr_ram - base < data.len)
                        sliceVmStream(data, scr_ram - base, 512)
                    else
                        &[_]u8{};
                    try events.append(arena, .{
                        .index = ei,
                        .trigger_flags = trig,
                        .predicate_hex = try hexAlloc(arena, pred_bytes),
                        .script_hex = try hexAlloc(arena, scr_bytes),
                    });
                }
            }
        }

        const png_name = try std.fmt.allocPrint(arena, "room_{d}.png", .{ri});
        if (out_dir) |dir| {
            const png_bytes = try rgba_png.encode(arena, width, height, pixels);
            try dir.writeFile(io, .{ .sub_path = png_name, .data = png_bytes });
        }

        const rgba_bytes = std.mem.sliceAsBytes(pixels);
        const room_sha = try arena.dupe(u8, &catalog.sha256Hex(rgba_bytes));
        combined_hash.update(png_name);
        combined_hash.update(rgba_bytes);

        room_manifests[ri] = .{
            .index = ri,
            .png_file = png_name,
            .width = width,
            .height = height,
            .layers = nlayers,
            .pages = @intCast(npages),
            .cluts = @intCast(ncluts),
            .collision_w = @intCast(cw),
            .collision_h = @intCast(ch),
            .blocked_half_cells = blocked_half_cells,
            .spawn_x = spawn_x,
            .spawn_y = spawn_y,
            .actors = try actors.toOwnedSlice(arena),
            .events = try events.toOwnedSlice(arena),
            .rgba_sha256 = room_sha,
        };
    }

    const manifest = AreaManifest{
        .source_path = source_path,
        .load_base = base,
        .room_count = room_count,
        .npc_slots = npc_slots,
        .dialogues = try dialogues.toOwnedSlice(arena),
        .rooms = room_manifests,
        .combined_rgba_sha256 = try arena.dupe(u8, &std.fmt.bytesToHex(combined_hash.finalResult(), .lower)),
    };
    if (out_dir) |dir| {
        const zon_bytes = try zon_fmt.stringifyAlloc(arena, manifest);
        try dir.writeFile(io, .{ .sub_path = "area.zon", .data = zon_bytes });
    }
    return manifest;
}

fn entryPathLessThan(_: void, a: catalog.CatalogEntry, b: catalog.CatalogEntry) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

fn isRegionAreaPath(path: []const u8) bool {
    if (!std.mem.startsWith(u8, path, "CDROM/") or !std.mem.endsWith(u8, path, ".BIN")) return false;
    const slash = std.mem.lastIndexOfScalar(u8, path, '/') orelse return false;
    const dir_part = path[6..slash];
    if (std.mem.indexOf(u8, dir_part, "_AR") == null) return false;
    const file_part = path[slash + 1 ..];
    return file_part.len > 4 and file_part[0] == 'V';
}

/// Decode and render every `CDROM/*_AR*/V*.BIN` area overlay across all 11
/// regions (233 areas, 537 rooms), validating every tile page, layer map, CLUT,
/// collision grid, and dialogue table.
pub fn sweepAllAreas(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir: ?std.Io.Dir,
) !AreaSweepSummary {
    var area_entries: std.ArrayList(catalog.CatalogEntry) = .empty;
    defer area_entries.deinit(gpa);
    for (entries) |entry| {
        if (!entry.dir and isRegionAreaPath(entry.path)) {
            try area_entries.append(gpa, entry);
        }
    }
    std.mem.sort(catalog.CatalogEntry, area_entries.items, {}, entryPathLessThan);

    var decoded: usize = 0;
    var rooms_total: usize = 0;
    var layers_total: usize = 0;
    var dialogues_total: usize = 0;
    var combined = std.crypto.hash.sha2.Sha256.init(.{});

    for (area_entries.items) |entry| {
        var area_arena = std.heap.ArenaAllocator.init(gpa);
        defer area_arena.deinit();
        const a = area_arena.allocator();
        const data = try image.extract(io, a, entry.lba, entry.size);
        const manifest = try extractFromBytes(io, a, entry.path, data, null);
        decoded += 1;
        rooms_total += manifest.room_count;
        dialogues_total += manifest.dialogues.len;
        for (manifest.rooms) |rm| layers_total += rm.layers;
        combined.update(entry.path);
        combined.update(manifest.combined_rgba_sha256);
    }

    const summary = AreaSweepSummary{
        .areas_total = area_entries.items.len,
        .areas_decoded = decoded,
        .rooms_decoded = rooms_total,
        .layers_decoded = layers_total,
        .dialogues_total = dialogues_total,
        .combined_rgba_sha256 = try gpa.dupe(u8, &std.fmt.bytesToHex(combined.finalResult(), .lower)),
    };
    if (out_dir) |dir| {
        const zon_bytes = try zon_fmt.stringifyAlloc(gpa, summary);
        defer gpa.free(zon_bytes);
        try dir.writeFile(io, .{ .sub_path = "areas_sweep.zon", .data = zon_bytes });
    }
    return summary;
}

pub const PropPiece = struct {
    width: u16,
    height: u16,
    offset_x: i16,
    offset_y: i16,
    pixels: []Pixel,
};

pub const PropFrame = struct {
    piece_index: u16,
    ticks: u16,
};

pub const RoomProp = struct {
    /// Anchor position in room pixel coordinates (`u16 * 8`).
    x: i32,
    y: i32,
    depth: i32,
    frames: []const PropFrame,
};

pub const RoomRender = struct {
    width: u16,
    height: u16,
    /// Opaque ground layers + semi-transparent blended props (`depth = 0`).
    bg_pixels: []Pixel,
    /// Transparent RGBA overhead canopy layers (`depth = 4096`, e.g. tree tops & tent roofs).
    fg_pixels: []Pixel,
    /// `(width / 8) * (height / 8)` ASCII `'1'` (walkable) / `'0'` (blocked).
    walkable: []u8,
    ordinary_actor_anchors: ?[]const u8 = null,
    /// Decoded opaque room prop pieces (`+0x34`) for per-prop Y-depth sorting & animation.
    prop_pieces: []const ?PropPiece = &.{},
    /// Opaque room prop placements (`+0x3C`) with per-prop Y-depth and animation frames.
    props: []const RoomProp = &.{},
};

pub const AreaNpcSprite = struct {
    width: u32,
    height: u32,
    pixels: []Pixel,
};

/// Decode a 64x64 8bpp portrait for an area overlay's embedded NPC slot
/// (`hdr+0x14`, e.g. Captain Rowd `char_id = 145` or Prince Luca `140` in `VA01.BIN`).
pub fn renderAreaNpcPortrait(
    arena: std.mem.Allocator,
    data: []const u8,
    char_id: u32,
    bank: *const s2_play.PortraitBank,
) ![s2_play.portrait_bytes]Pixel {
    const base = try detectLoadBase(data);
    const hdr_ram = std.mem.readInt(u32, data[0..4], .little);
    const npc_count: usize = try readU32Ram(data, base, hdr_ram + 16);
    const npc_tbl_ram = try readU32Ram(data, base, hdr_ram + 20);
    var portrait_ram: u32 = 0;
    for (0..npc_count) |i| {
        const entry_ram = npc_tbl_ram + @as(u32, @intCast(i * 16));
        const cid = try readU32Ram(data, base, entry_ram + 0);
        if (cid == char_id) {
            portrait_ram = try readU32Ram(data, base, entry_ram + 8);
            break;
        }
    }
    if (portrait_ram == 0 or char_id > 255) return error.InvalidAreaHeader;
    const dec = try s2_lzss.decodeContainer(arena, data, try ramToOffset(data, base, portrait_ram));
    return bank.renderPortrait(@intCast(char_id), dec.output) catch return error.InvalidAreaHeader;
}

/// Decode one piece from an area overlay's embedded NPC sprite table (`hdr+0x14`),
/// e.g. Captain Rowd (`char_id = 145`), Prince Luca (`140`), or Highland Soldier
/// (`65121`) inside `VA01.BIN`.
pub fn renderAreaNpcPiece(
    arena: std.mem.Allocator,
    data: []const u8,
    char_id: u32,
    piece_index: usize,
) !AreaNpcSprite {
    const base = try detectLoadBase(data);
    const hdr_ram = std.mem.readInt(u32, data[0..4], .little);
    const npc_count: usize = try readU32Ram(data, base, hdr_ram + 16);
    const npc_tbl_ram = try readU32Ram(data, base, hdr_ram + 20);
    var sprite_ram: u32 = 0;
    for (0..npc_count) |i| {
        const entry_ram = npc_tbl_ram + @as(u32, @intCast(i * 16));
        const cid = try readU32Ram(data, base, entry_ram + 0);
        if (cid == char_id) {
            sprite_ram = try readU32Ram(data, base, entry_ram + 4);
            break;
        }
    }
    if (sprite_ram == 0) return error.InvalidAreaHeader;

    const sec_off = try ramToOffset(data, base, sprite_ram);
    const e_cnt: usize = try readU16Ram(data, base, sprite_ram + 0);
    const c_cnt: usize = data[sec_off + 4];
    const d_flags: u8 = data[sec_off + 5];
    const is_4bpp = (d_flags & 0x20) != 0;
    const d_cnt: usize = d_flags & 0x1F;
    const c_tab = try readU32Ram(data, base, sprite_ram + 16);
    const d_tab = try readU32Ram(data, base, sprite_ram + 20);
    const e_tab = try readU32Ram(data, base, sprite_ram + 24);
    if (piece_index >= e_cnt or c_cnt == 0 or d_cnt == 0) return error.InvalidAreaHeader;

    const pages = try arena.alloc([]const u8, c_cnt);
    for (0..c_cnt) |pi| {
        const p_ram = try readU32Ram(data, base, c_tab + @as(u32, @intCast(pi * 4)));
        const dec = try s2_lzss.decodeContainer(arena, data, try ramToOffset(data, base, p_ram));
        pages[pi] = dec.output;
    }

    const cluts = try arena.alloc([16]u16, d_cnt);
    for (0..d_cnt) |ci| {
        const cl_ram = try readU32Ram(data, base, d_tab + @as(u32, @intCast(ci * 4)));
        const cl_off = try ramToOffset(data, base, cl_ram);
        for (0..16) |k| cluts[ci][k] = std.mem.readInt(u16, data[cl_off + k * 2 ..][0..2], .little);
    }

    const e_ram = e_tab + @as(u32, @intCast(piece_index * 20));
    const sp_cnt: usize = try readU16Ram(data, base, e_ram + 0);
    const sp_ptr = try readU32Ram(data, base, e_ram + 8);
    if (sp_cnt == 0 or sp_ptr == 0) return error.InvalidAreaHeader;

    var min_x: i32 = std.math.maxInt(i32);
    var min_y: i32 = std.math.maxInt(i32);
    var max_x: i32 = std.math.minInt(i32);
    var max_y: i32 = std.math.minInt(i32);
    for (0..sp_cnt) |si| {
        const so = try ramToOffset(data, base, sp_ptr + @as(u32, @intCast(si * 12)));
        const dx: i32 = std.mem.readInt(i16, data[so + 0 ..][0..2], .little);
        const dy: i32 = std.mem.readInt(i16, data[so + 2 ..][0..2], .little);
        const sw: i32 = @as(i32, data[so + 6]) + 1;
        const sh: i32 = @as(i32, data[so + 7]) + 1;
        min_x = @min(min_x, dx);
        min_y = @min(min_y, dy);
        max_x = @max(max_x, dx + sw);
        max_y = @max(max_y, dy + sh);
    }
    const out_w: u32 = @intCast(max_x - min_x);
    const out_h: u32 = @intCast(max_y - min_y);
    const pixels = try arena.alloc(Pixel, @as(usize, out_w) * out_h);
    @memset(pixels, .{ 0, 0, 0, 0 });

    for (0..sp_cnt) |si| {
        const so = try ramToOffset(data, base, sp_ptr + @as(u32, @intCast(si * 12)));
        const dx: i32 = std.mem.readInt(i16, data[so + 0 ..][0..2], .little);
        const dy: i32 = std.mem.readInt(i16, data[so + 2 ..][0..2], .little);
        const u: usize = data[so + 4];
        const v: usize = data[so + 5];
        const sw: usize = @as(usize, data[so + 6]) + 1;
        const sh: usize = @as(usize, data[so + 7]) + 1;
        const pg_idx: usize = data[so + 8];
        const cl_idx: usize = data[so + 9];
        const flg: u8 = data[so + 10];
        if (pg_idx >= c_cnt or cl_idx >= d_cnt) continue;
        const page = pages[pg_idx];
        const clut = &cluts[cl_idx];
        const hflip = (flg & 0x02) != 0;
        const vflip = (flg & 0x01) != 0;
        for (0..sh) |sy| {
            const ry = if (vflip) sh - 1 - sy else sy;
            const dst_y: usize = @intCast(dy - min_y + @as(i32, @intCast(sy)));
            for (0..sw) |sx| {
                const rx = if (hflip) sw - 1 - sx else sx;
                const dst_x: usize = @intCast(dx - min_x + @as(i32, @intCast(sx)));
                const idx: usize = if (is_4bpp) blk: {
                    const byte_off = (v + ry) * 64 + ((u + rx) >> 1);
                    if (byte_off >= page.len) break :blk 0;
                    const byte = page[byte_off];
                    break :blk if (((u + rx) & 1) != 0) (byte >> 4) else (byte & 0x0F);
                } else blk: {
                    const byte_off = (v + ry) * 128 + (u + rx);
                    if (byte_off >= page.len) break :blk 0;
                    break :blk page[byte_off];
                };
                if (idx == 0 or idx >= 16) continue;
                const word = clut[idx];
                if (word == 0) continue;
                pixels[dst_y * out_w + dst_x] = .{
                    @intCast((word & 31) * 255 / 31),
                    @intCast(((word >> 5) & 31) * 255 / 31),
                    @intCast(((word >> 10) & 31) * 255 / 31),
                    255,
                };
            }
        }
    }
    return .{ .width = out_w, .height = out_h, .pixels = pixels };
}

/// Decode and render one room from a `V*.BIN` overlay with hardware-exact
/// `SLUS_009.58` layer ordering (`L(n-1)..L0`), background/foreground split
/// (`room+5`), embedded room props (`+0x34`/`+0x38`/`+0x3C`), and 2D 16x16
/// half-cell collision bitmap (`0x80099858..0x80099B64`).
pub fn renderRoomByIndex(
    arena: std.mem.Allocator,
    data: []const u8,
    room_index: usize,
) !RoomRender {
    return renderFieldRoom(arena, data, room_index, .diagnostic_tiles);
}

pub fn renderCampaignRoom(arena: std.mem.Allocator, data: []const u8, room_index: usize) !RoomRender {
    return renderFieldRoom(arena, data, room_index, .default_hero);
}

/// Scene selector is a native byte indexing a separate graphics table at
/// V header +8. For example VE12's only logical scene selects graphics 4.
pub fn renderSceneGeometry(arena: std.mem.Allocator, data: []const u8, graphics_index: usize, default_hero: bool) !RoomRender {
    const base = try detectLoadBase(data);
    const graphics = try sceneGeometry(data, base, graphics_index);
    return renderFieldGeometry(arena, data, base, graphics, if (default_hero) .default_hero else .diagnostic_tiles, false);
}

/// Same scenery/portable navigation as the existing campaign renderer. Also
/// retain compact retail scripted-motion anchors when plain source geometry
/// is available. Ineligible motion does not make field graphics disappear.
pub fn renderCampaignScene(arena: std.mem.Allocator, data: []const u8, graphics_index: usize, default_hero: bool, native: bool) !RoomRender {
    if (!native) return renderSceneGeometry(arena, data, graphics_index, default_hero);
    const base = try detectLoadBase(data);
    const graphics = try sceneGeometry(data, base, graphics_index);
    return renderFieldGeometry(arena, data, base, graphics, if (default_hero) .default_hero else .diagnostic_tiles, true);
}

fn fits(data: []const u8, base: u32, ram: u32, bytes: usize) bool {
    if (ram & 3 != 0 or ram < base) return false;
    const offset: usize = ram - base;
    return offset <= data.len and bytes <= data.len - offset;
}

fn sceneGeometry(data: []const u8, base: u32, index: usize) !u32 {
    if (data.len < 4 or index > std.math.maxInt(u8)) return error.InvalidRoomHeader;
    const header = std.mem.readInt(u32, data[0..4], .little);
    if (!fits(data, base, header, 36)) return error.InvalidAreaHeader;
    const head: usize = header - base;
    const table = try readU32Ram(data, base, header + 8);
    if (!fits(data, base, table, 4)) return error.InvalidRoomHeader;
    const table_off: usize = table - base;

    // Stop before any known following top-level object: scene descriptor
    // run, its pointer pair, root header, or another header-owned table.
    // Unpointed packed tables can follow too; validate the contiguous
    // row run structurally and never jump over the first invalid row.
    var stop = data.len;
    if (head > table_off) stop = head;
    for ([_]usize{ 0, 12, 20, 24, 28, 32 }) |field| {
        const p = try readU32Ram(data, base, header + @as(u32, @intCast(field)));
        if (fits(data, base, p, 4) and p > table) stop = @min(stop, p - base);
        if (field == 0 and fits(data, base, p, 4)) {
            const scenes = try readU32Ram(data, base, p);
            if (fits(data, base, scenes, 24) and scenes > table) stop = @min(stop, scenes - base);
        }
    }
    for (0..index + 1) |i| {
        const row = table_off + i * 4;
        if (row + 4 > stop) return error.InvalidRoomHeader;
        const desc = std.mem.readInt(u32, data[row..][0..4], .little);
        if (!fits(data, base, desc, 64)) return error.InvalidRoomHeader;
        if (desc > table) {
            stop = @min(stop, desc - base);
            if (row + 4 > stop) return error.InvalidRoomHeader;
        }
        const bytes = data[desc - base ..][0..64];
        const width = std.mem.readInt(u16, bytes[0..2], .little);
        const height = std.mem.readInt(u16, bytes[2..4], .little);
        const layers = bytes[4];
        const pages = std.mem.readInt(u32, bytes[12..16], .little);
        const cluts = std.mem.readInt(u32, bytes[28..32], .little);
        if (width == 0 or height == 0 or width % 16 != 0 or height % 16 != 0 or
            layers == 0 or layers > 16 or bytes[5] > layers or pages == 0 or pages > 256 or cluts == 0 or cluts > 256)
            return error.InvalidRoomHeader;
        for ([_]struct { field: u8, length: usize }{
            .{ .field = 8, .length = @as(usize, layers) * 4 },
            .{ .field = 16, .length = pages },
            .{ .field = 20, .length = 4 * @as(usize, pages) },
            .{ .field = 24, .length = @as(usize, layers) * 4 },
            .{ .field = 32, .length = 4 * @as(usize, cluts) },
            .{ .field = 36, .length = 4 * @as(usize, pages) },
        }) |ref| {
            if (!fits(data, base, std.mem.readInt(u32, bytes[ref.field..][0..4], .little), ref.length))
                return error.InvalidRoomHeader;
        }
        if (i == index) return desc;
    }
    unreachable;
}

const CollisionView = enum { diagnostic_tiles, default_hero };

/// 0x80099858: 16px field tiles have four 8px quadrants. At the west room
/// edge the second hero probe is x=-8: signed division selects map tile 0,
/// with quadrant -1 in *that tile's atlas*, not a neighboring map tile.
fn fieldWall(page: []const u8, tile: usize, qx: i32, qy: usize) bool {
    const ax = @as(i32, @intCast(2 * (tile % 8))) + qx;
    const ay = 2 * (tile / 8) + qy;
    if (ax < 0) return false; // native byte >> 8 is zero
    const x: usize = @intCast(ax);
    const shift: u3 = @intCast(6 - (x % 4) * 2);
    return (page[ay * 4 + x / 4] >> shift) & 1 != 0;
}

/// On the ordinary ground plane, the native type-1 hero tests BOTH shoe
/// positions on the row eight pixels above the field anchor (0x8009a2bc..a3b4).
/// Elevated/scripted actor-flag changes and dynamic actors are not this grid.
fn fillHeroRow(out: []u8, raw: []const u8, west: u8) void {
    for (out, 0..) |*cell, x| {
        const left = if (x == 0) west else raw[x - 1];
        cell.* = if (left == '1' and raw[x] == '1') '1' else '0';
    }
}

fn heroAnchorGrid(allocator: std.mem.Allocator, ground: []const u8, columns: usize, west: []const u8) ![]u8 {
    if (columns == 0 or ground.len % columns != 0 or west.len != ground.len / columns) return error.InvalidGroundDimensions;
    const grid = try allocator.alloc(u8, ground.len);
    for (0..west.len) |y| {
        const row = y -| 1;
        fillHeroRow(grid[y * columns ..][0..columns], ground[row * columns ..][0..columns], west[row]);
    }
    return grid;
}

fn packMotionGround(a: std.mem.Allocator, ground: []const u8, columns: usize, west: []const u8) ![]const u8 {
    if (columns == 0 or ground.len % columns != 0 or west.len != ground.len / columns or ground.len % 4 != 0)
        return error.InvalidGroundDimensions;
    const packed_anchors = try a.alloc(u8, ground.len / 4);
    for (packed_anchors, 0..) |*out, index| {
        var bits: u4 = 0;
        for (0..4) |bit| {
            const i = 4 * index + bit;
            const x = i % columns;
            const y = (i / columns) -| 1;
            const row = ground[y * columns ..][0..columns];
            if (row[x] == '1' and (if (x == 0) west[y] else row[x - 1]) == '1')
                bits |= @as(u4, 1) << @as(u2, @intCast(bit));
        }
        out.* = "0123456789abcdef"[bits];
    }
    return packed_anchors;
}

test "scripted motion mask retains both native shoes without exporting a second byte per cell" {
    const a = std.testing.allocator;
    const raw = "1011" ++ "1111" ++ "0000";
    const anchors = try packMotionGround(a, raw, 4, "011");
    defer a.free(anchors);
    try std.testing.expectEqualStrings("88f", anchors);
}

test "field hero probes both shoes one row above, including signed west-edge tile quadrant" {
    var page: [64]u8 = @splat(0);
    page[0] = 0b00010000; // atlas quadrant 1: tile 1's west probe, not its quadrant 0
    try std.testing.expect(fieldWall(&page, 1, -1, 0));
    try std.testing.expect(!fieldWall(&page, 0, -1, 0));
    try std.testing.expect(!fieldWall(&page, 1, 0, 0));
    try std.testing.expectError(error.InvalidGroundDimensions, heroAnchorGrid(std.testing.allocator, "1111", 0, "1"));
    try std.testing.expectError(error.InvalidGroundDimensions, heroAnchorGrid(std.testing.allocator, "1111", 2, "1"));
    const anchors = try heroAnchorGrid(std.testing.allocator, "1011" ++ "1111" ++ "0000", 4, "011");
    defer std.testing.allocator.free(anchors);
    try std.testing.expectEqualStrings("0001" ++ "0001" ++ "1111", anchors);
}

fn renderFieldRoom(arena: std.mem.Allocator, data: []const u8, room_index: usize, view: CollisionView) !RoomRender {
    const base = try detectLoadBase(data);
    const hdr_ram = std.mem.readInt(u32, data[0..4], .little);
    const declared_rooms: usize = try readU32Ram(data, base, hdr_ram + 4);
    const rooms_tbl_ram = try readU32Ram(data, base, hdr_ram + 8);
    if (room_index >= declared_rooms) return error.InvalidRoomHeader;
    const room_ram = try readU32Ram(data, base, rooms_tbl_ram + @as(u32, @intCast(room_index * 4)));
    return renderFieldGeometry(arena, data, base, room_ram, view, false);
}

fn renderFieldGeometry(arena: std.mem.Allocator, data: []const u8, base: u32, room_ram: u32, view: CollisionView, capture_motion: bool) !RoomRender {
    const width = try readU16Ram(data, base, room_ram + 0);
    const height = try readU16Ram(data, base, room_ram + 2);
    if (width == 0 or height == 0 or (width % 16) != 0 or (height % 16) != 0) return error.InvalidRoomHeader;
    const tw: usize = width / 16;
    const th: usize = height / 16;

    const room_off = try ramToOffset(data, base, room_ram);
    const nlayers: u8 = data[room_off + 4];
    const bg_split: u8 = data[room_off + 5];
    const layer_hdrs_ram = try readU32Ram(data, base, room_ram + 8);
    const npages: usize = try readU32Ram(data, base, room_ram + 12);
    const abr_ram = try readU32Ram(data, base, room_ram + 16);
    const pages_ram = try readU32Ram(data, base, room_ram + 20);
    const layer_data_ram = try readU32Ram(data, base, room_ram + 24);
    const ncluts: usize = try readU32Ram(data, base, room_ram + 28);
    const cluts_ram = try readU32Ram(data, base, room_ram + 32);
    const clut_sel_ram = try readU32Ram(data, base, room_ram + 36);
    const coll_sel_ram = try readU32Ram(data, base, room_ram + 40);
    const prop_sec_ram = try readU32Ram(data, base, room_ram + 52);
    const prop_count: usize = try readU32Ram(data, base, room_ram + 56);
    const prop_list_ram = try readU32Ram(data, base, room_ram + 60);

    const abr_off = try ramToOffset(data, base, abr_ram);
    const abrs = data[abr_off .. abr_off + npages];

    const pages = try arena.alloc([]const u8, npages);
    const clut_sels = try arena.alloc([]const u8, npages);
    for (0..npages) |pi| {
        const p_ram = try readU32Ram(data, base, pages_ram + @as(u32, @intCast(pi * 4)));
        const dec = try s2_lzss.decodeContainer(arena, data, try ramToOffset(data, base, p_ram));
        if (dec.output.len != tile_page_bytes) return error.UnexpectedTilePageSize;
        pages[pi] = dec.output;
        const cs_ram = try readU32Ram(data, base, clut_sel_ram + @as(u32, @intCast(pi * 4)));
        const cs_off = try ramToOffset(data, base, cs_ram);
        clut_sels[pi] = data[cs_off .. cs_off + 64];
    }

    // 8009B46C / 8009BAB0 read this exact count. Nonempty rectangles
    // can change the endpoint, height or flags, independently of tile walls.
    var plain_motion = capture_motion and data[room_off + 44] == 0 and width <= 4096 and height <= 4096;
    var collision_end = coll_sel_ram == 0;
    var coll_sels: std.ArrayList([]const u8) = .empty;
    if (coll_sel_ram >= base) {
        var ci: usize = 0;
        while (ci < 32) : (ci += 1) {
            const slot = coll_sel_ram + @as(u32, @intCast(ci * 4));
            if (slot - base + 4 > data.len) break;
            const c_ram = try readU32Ram(data, base, slot);
            if (c_ram == 0) {
                collision_end = true;
                break;
            }
            if (c_ram < base or c_ram - base + 64 > data.len) break;
            try coll_sels.append(arena, data[c_ram - base .. c_ram - base + 64]);
        }
    }

    plain_motion = plain_motion and collision_end;

    const cluts = try arena.alloc([256]u16, ncluts);
    for (0..ncluts) |ci| {
        const c_ram = try readU32Ram(data, base, cluts_ram + @as(u32, @intCast(ci * 4)));
        const c_off = try ramToOffset(data, base, c_ram);
        for (0..256) |k| cluts[ci][k] = std.mem.readInt(u16, data[c_off + k * 2 ..][0..2], .little);
    }

    const LayerDecoded = struct {
        idx: u8,
        mode: u8,
        tw: usize,
        th: usize,
        tiles: []u16,
    };
    const decoded_layers = try arena.alloc(LayerDecoded, nlayers);
    for (0..nlayers) |li| {
        const lh_ram = try readU32Ram(data, base, layer_hdrs_ram + @as(u32, @intCast(li * 4)));
        const lh_off = try ramToOffset(data, base, lh_ram);
        const ld_ram = try readU32Ram(data, base, layer_data_ram + @as(u32, @intCast(li * 4)));
        const lw = try readU16Ram(data, base, lh_ram + 4);
        const lh_px = try readU16Ram(data, base, lh_ram + 6);
        const ltw: usize = if (lw > 0 and (lw % 16) == 0) lw / 16 else tw;
        const lth: usize = if (lh_px > 0 and (lh_px % 16) == 0) lh_px / 16 else th;
        const mode: u8 = data[lh_off + 9];
        if (mode == 0 and li + 1 >= bg_split and (data[lh_off + 8] != 0 or lw != width or lh_px != height)) {
            if (view == .default_hero) return error.UnsupportedGroundLayer;
            plain_motion = false;
        }
        const dec = try s2_lzss.decodeContainer(arena, data, try ramToOffset(data, base, ld_ram));
        if (dec.output.len != ltw * lth * 2) return error.UnexpectedLayerMapSize;
        const tiles = try arena.alloc(u16, ltw * lth);
        for (0..ltw * lth) |ti| tiles[ti] = std.mem.readInt(u16, dec.output[ti * 2 ..][0..2], .little);
        decoded_layers[li] = .{ .idx = @intCast(li), .mode = mode, .tw = ltw, .th = lth, .tiles = tiles };
    }

    const bg_pixels = try arena.alloc(Pixel, @as(usize, width) * height);
    @memset(bg_pixels, .{ 0, 0, 0, 255 });
    const fg_pixels = try arena.alloc(Pixel, @as(usize, width) * height);
    @memset(fg_pixels, .{ 0, 0, 0, 0 });
    const cw: usize = tw * 2;
    const ch: usize = th * 2;
    const walkable = try arena.alloc(u8, cw * ch);
    @memset(walkable, '1');
    const west = try arena.alloc(u8, if (view == .default_hero) ch else 0);
    @memset(west, '1');
    // Diagnostics use their existing grid untouched. On a qualified room
    // derive the separate two-shoe ground mask from the same native layers.
    const motion_ground = if (plain_motion and view != .default_hero) try arena.alloc(u8, cw * ch) else walkable;
    const motion_west = if (plain_motion and view != .default_hero) try arena.alloc(u8, ch) else west;
    @memset(motion_ground, '1');
    @memset(motion_west, '1');

    // Source tile flags: 0x80099858. The ground-plane hero ignores foreground
    // and parallax layers (0x8009a268..a2b4). Draw independently back-to-front:
    //   - `li + 1 < bg_split` (and `mode == 0`) -> overhead foreground (`fg_pixels`)
    //   - `li + 1 >= bg_split` (and `mode == 0`) -> ground background (`bg_pixels`)
    //   - `mode != 0` (parallax sky backdrop) -> skipped from foreground/ground
    var rev: usize = nlayers;
    while (rev > 0) {
        rev -= 1;
        const layer = decoded_layers[rev];
        const is_foreground = layer.mode == 0 and (@as(u16, layer.idx) + 1 < bg_split);
        const draw_th = @min(th, layer.th);
        const draw_tw = @min(tw, layer.tw);
        for (0..draw_th) |ty| {
            for (0..draw_tw) |tx| {
                const tid = layer.tiles[ty * layer.tw + tx];
                if (tid == 0 and view == .diagnostic_tiles and !plain_motion) continue;
                const is_coll_only = (tid & 0xF000) != 0;
                const page_idx: usize = if (is_coll_only) npages else (tid >> 6);
                const tile_in_page: usize = if (is_coll_only) ((tid & 0x0FFF) % 64) else (tid & 0x3F);

                if (layer.mode == 0 and page_idx < coll_sels.items.len) {
                    const portable = if (view == .default_hero) !is_foreground else tid != 0;
                    const motion = plain_motion and !is_foreground and view != .default_hero;
                    const cpage = coll_sels.items[page_idx];
                    for (0..2) |qy| {
                        const row = ty * 2 + qy;
                        if ((view == .default_hero and portable or motion) and tx == 0 and fieldWall(cpage, tile_in_page, -1, qy))
                            motion_west[row] = '0';
                        for (0..2) |qx| {
                            if (!fieldWall(cpage, tile_in_page, @intCast(qx), qy)) continue;
                            const cell = row * cw + tx * 2 + qx;
                            if (portable) walkable[cell] = '0';
                            if (motion) motion_ground[cell] = '0';
                        }
                    }
                } else if (plain_motion and layer.mode == 0 and !is_foreground and coll_sel_ram != 0) {
                    // A referenced page with no checked collision material
                    // is not a proven open tile. Don't change diagnostics.
                    plain_motion = false;
                }

                if (tid == 0 or is_coll_only or layer.mode != 0 or page_idx >= npages) continue;
                const page = pages[page_idx];
                const abr = abrs[page_idx];
                const clut_idx = clut_sels[page_idx][tile_in_page];
                if (clut_idx >= ncluts) continue;
                const clut = &cluts[clut_idx];
                const tex_u: usize = (tile_in_page & 7) * 16;
                const tex_v: usize = ((tile_in_page >> 3) & 7) * 16;
                const target = if (is_foreground) fg_pixels else bg_pixels;
                for (0..16) |py| {
                    const src_row = (tex_v + py) * 128 + tex_u;
                    const dst_row = (ty * 16 + py) * width + tx * 16;
                    for (0..16) |px| {
                        const idx = page[src_row + px];
                        if (idx == 0) continue;
                        const word = clut[idx];
                        if (word == 0) continue;
                        const sr: u8 = @intCast((word & 31) * 255 / 31);
                        const sg: u8 = @intCast(((word >> 5) & 31) * 255 / 31);
                        const sb: u8 = @intCast(((word >> 10) & 31) * 255 / 31);
                        const dst = &target[dst_row + px];
                        if (abr < 4 and (word & 0x8000) != 0) {
                            if (is_foreground) {
                                // Semi-transparent overhead pixels blend against ground when drawn on BG.
                                const bg = &bg_pixels[dst_row + px];
                                const b = blendPsxAbr(.{ bg[0], bg[1], bg[2] }, .{ sr, sg, sb }, abr);
                                bg.* = .{ b[0], b[1], b[2], 255 };
                            } else {
                                const b = blendPsxAbr(.{ dst[0], dst[1], dst[2] }, .{ sr, sg, sb }, abr);
                                dst.* = .{ b[0], b[1], b[2], 255 };
                            }
                        } else {
                            dst.* = .{ sr, sg, sb, 255 };
                        }
                    }
                }
            }
        }
    }

    // Process embedded room props (`+0x34` sprite bank, `+0x38` count, `+0x3C` 10-byte placements):
    //   - Opaque props (`prop_abr >= 4`) are emitted as individual Y-depth-sorted,
    //     multi-frame animated `RoomProp` entries so the player walks naturally behind
    //     and in front of crates, torches, cauldrons, beds, tables, and campfire flames!
    //   - Semi-transparent props (`prop_abr < 4`, e.g. additive candle halos / doorway light)
    //     blend directly onto `bg_pixels` with hardware-exact PS1 ABR math.
    var prop_pieces: []?PropPiece = &.{};
    var props_list: std.ArrayList(RoomProp) = .empty;
    if (prop_sec_ram >= base and prop_list_ram >= base and prop_count > 0) {
        const e_cnt: usize = try readU16Ram(data, base, prop_sec_ram + 0);
        const f_cnt: usize = try readU16Ram(data, base, prop_sec_ram + 2);
        const e_tab = try readU32Ram(data, base, prop_sec_ram + 24);
        const f_tab = try readU32Ram(data, base, prop_sec_ram + 28);

        prop_pieces = try arena.alloc(?PropPiece, e_cnt);
        @memset(prop_pieces, null);

        // Pre-decode opaque pieces into standalone RGBA bounding boxes.
        for (0..e_cnt) |pi| {
            const e_ram = e_tab + @as(u32, @intCast(pi * 20));
            const sp_cnt: usize = try readU16Ram(data, base, e_ram + 0);
            const sp_ptr = try readU32Ram(data, base, e_ram + 8);
            if (sp_cnt == 0 or sp_ptr < base) continue;
            var min_x: i32 = std.math.maxInt(i32);
            var min_y: i32 = std.math.maxInt(i32);
            var max_x: i32 = std.math.minInt(i32);
            var max_y: i32 = std.math.minInt(i32);
            for (0..sp_cnt) |si| {
                const so = try ramToOffset(data, base, sp_ptr + @as(u32, @intCast(si * 12)));
                const dx: i32 = std.mem.readInt(i16, data[so + 0 ..][0..2], .little);
                const dy: i32 = std.mem.readInt(i16, data[so + 2 ..][0..2], .little);
                const sw: i32 = @as(i32, data[so + 6]) + 1;
                const sh: i32 = @as(i32, data[so + 7]) + 1;
                min_x = @min(min_x, dx);
                min_y = @min(min_y, dy);
                max_x = @max(max_x, dx + sw);
                max_y = @max(max_y, dy + sh);
            }
            if (max_x <= min_x or max_y <= min_y) continue;
            const pw: u16 = @intCast(max_x - min_x);
            const ph: u16 = @intCast(max_y - min_y);
            const px_buf = try arena.alloc(Pixel, @as(usize, pw) * ph);
            @memset(px_buf, .{ 0, 0, 0, 0 });
            for (0..sp_cnt) |si| {
                const so = try ramToOffset(data, base, sp_ptr + @as(u32, @intCast(si * 12)));
                const dx: i32 = std.mem.readInt(i16, data[so + 0 ..][0..2], .little);
                const dy: i32 = std.mem.readInt(i16, data[so + 2 ..][0..2], .little);
                const u: usize = data[so + 4];
                const v: usize = data[so + 5];
                const sw: usize = @as(usize, data[so + 6]) + 1;
                const sh: usize = @as(usize, data[so + 7]) + 1;
                const pg_idx: usize = data[so + 8];
                const cl_idx: usize = data[so + 9];
                const flg: u8 = data[so + 10];
                if (pg_idx >= npages or cl_idx >= ncluts) continue;
                const page = pages[pg_idx];
                const clut = &cluts[cl_idx];
                const hflip = (flg & 0x02) != 0;
                const vflip = (flg & 0x01) != 0;
                for (0..sh) |sy| {
                    const ry = if (vflip) sh - 1 - sy else sy;
                    const dst_y: usize = @intCast(dy - min_y + @as(i32, @intCast(sy)));
                    for (0..sw) |sx| {
                        const rx = if (hflip) sw - 1 - sx else sx;
                        const dst_x: usize = @intCast(dx - min_x + @as(i32, @intCast(sx)));
                        const pidx_byte = page[(v + ry) * 128 + (u + rx)];
                        if (pidx_byte == 0) continue;
                        const word = clut[pidx_byte];
                        if (word == 0) continue;
                        px_buf[dst_y * pw + dst_x] = .{
                            @intCast((word & 31) * 255 / 31),
                            @intCast(((word >> 5) & 31) * 255 / 31),
                            @intCast(((word >> 10) & 31) * 255 / 31),
                            255,
                        };
                    }
                }
            }
            prop_pieces[pi] = .{
                .width = pw,
                .height = ph,
                .offset_x = @intCast(min_x),
                .offset_y = @intCast(min_y),
                .pixels = px_buf,
            };
        }

        for (0..prop_count) |oi| {
            const oo = try ramToOffset(data, base, prop_list_ram + @as(u32, @intCast(oi * 10)));
            if (oo + 10 > data.len) break;
            const ox: i32 = @as(i32, std.mem.readInt(u16, data[oo + 0 ..][0..2], .little)) * 8;
            const oy: i32 = @as(i32, std.mem.readInt(u16, data[oo + 2 ..][0..2], .little)) * 8;
            const anim_id: usize = data[oo + 4];
            const prop_abr: u8 = data[oo + 6];
            if (anim_id >= f_cnt) continue;
            const f_ram = f_tab + @as(u32, @intCast(anim_id * 8));
            const frame_cnt: usize = try readU16Ram(data, base, f_ram + 0);
            const fptr = try readU32Ram(data, base, f_ram + 4);
            if (frame_cnt == 0 or fptr < base) continue;

            if (prop_abr < 4) {
                // Semi-transparent blended prop (glow/shadow): bake frame 0 with PS1 ABR onto bg_pixels.
                const pidx: usize = data[try ramToOffset(data, base, fptr)];
                if (pidx >= e_cnt) continue;
                const e_ram = e_tab + @as(u32, @intCast(pidx * 20));
                const sp_cnt: usize = try readU16Ram(data, base, e_ram + 0);
                const sp_ptr = try readU32Ram(data, base, e_ram + 8);
                if (sp_cnt == 0 or sp_ptr < base) continue;
                for (0..sp_cnt) |si| {
                    const so = try ramToOffset(data, base, sp_ptr + @as(u32, @intCast(si * 12)));
                    const dx: i32 = std.mem.readInt(i16, data[so + 0 ..][0..2], .little);
                    const dy: i32 = std.mem.readInt(i16, data[so + 2 ..][0..2], .little);
                    const u: usize = data[so + 4];
                    const v: usize = data[so + 5];
                    const sw: usize = @as(usize, data[so + 6]) + 1;
                    const sh: usize = @as(usize, data[so + 7]) + 1;
                    const pg_idx: usize = data[so + 8];
                    const cl_idx: usize = data[so + 9];
                    const flg: u8 = data[so + 10];
                    if (pg_idx >= npages or cl_idx >= ncluts) continue;
                    const page = pages[pg_idx];
                    const clut = &cluts[cl_idx];
                    const hflip = (flg & 0x02) != 0;
                    const vflip = (flg & 0x01) != 0;
                    for (0..sh) |sy| {
                        const ry = if (vflip) sh - 1 - sy else sy;
                        const yy = oy + dy + @as(i32, @intCast(sy));
                        if (yy < 0 or yy >= height) continue;
                        const row_off = @as(usize, @intCast(yy)) * width;
                        for (0..sw) |sx| {
                            const rx = if (hflip) sw - 1 - sx else sx;
                            const xx = ox + dx + @as(i32, @intCast(sx));
                            if (xx < 0 or xx >= width) continue;
                            const pidx_byte = page[(v + ry) * 128 + (u + rx)];
                            if (pidx_byte == 0) continue;
                            const word = clut[pidx_byte];
                            if (word == 0) continue;
                            const sr: u8 = @intCast((word & 31) * 255 / 31);
                            const sg: u8 = @intCast(((word >> 5) & 31) * 255 / 31);
                            const sb: u8 = @intCast(((word >> 10) & 31) * 255 / 31);
                            const dst = &bg_pixels[row_off + @as(usize, @intCast(xx))];
                            if ((word & 0x8000) != 0) {
                                const b = blendPsxAbr(.{ dst[0], dst[1], dst[2] }, .{ sr, sg, sb }, prop_abr);
                                dst.* = .{ b[0], b[1], b[2], 255 };
                            } else {
                                dst.* = .{ sr, sg, sb, 255 };
                            }
                        }
                    }
                }
                continue;
            }

            // Opaque prop: emit structured Y-depth-sorted (and optionally animated) prop entry!
            const clamped_frames = @min(frame_cnt, 16);
            var frames_buf: std.ArrayList(PropFrame) = .empty;
            for (0..clamped_frames) |fi| {
                const foff = try ramToOffset(data, base, fptr + @as(u32, @intCast(fi * 4)));
                const pidx: usize = data[foff];
                const dur: u16 = if (data[foff + 1] == 0) 8 else data[foff + 1];
                if (pidx >= e_cnt or prop_pieces[pidx] == null) continue;
                try frames_buf.append(arena, .{ .piece_index = @intCast(pidx), .ticks = dur });
            }
            if (frames_buf.items.len > 0) {
                try props_list.append(arena, .{
                    .x = ox,
                    .y = oy,
                    .depth = @divFloor(oy, 8),
                    .frames = try frames_buf.toOwnedSlice(arena),
                });
            }
        }
    }

    const ordinary_actor_anchors = if (plain_motion) try packMotionGround(arena, motion_ground, cw, motion_west) else null;
    return .{
        .width = width,
        .height = height,
        .bg_pixels = bg_pixels,
        .fg_pixels = fg_pixels,
        .walkable = if (view == .default_hero) try heroAnchorGrid(arena, walkable, cw, west) else walkable,
        .ordinary_actor_anchors = ordinary_actor_anchors,
        .prop_pieces = prop_pieces,
        .props = try props_list.toOwnedSlice(arena),
    };
}

test "blendPsxAbr implements all four PS1 GPU semi-transparency modes" {
    try std.testing.expectEqual([3]u8{ 60, 80, 100 }, blendPsxAbr(.{ 100, 120, 140 }, .{ 20, 40, 60 }, 0));
    try std.testing.expectEqual([3]u8{ 255, 160, 200 }, blendPsxAbr(.{ 200, 120, 140 }, .{ 100, 40, 60 }, 1));
    try std.testing.expectEqual([3]u8{ 80, 0, 80 }, blendPsxAbr(.{ 100, 30, 140 }, .{ 20, 50, 60 }, 2));
    try std.testing.expectEqual([3]u8{ 125, 130, 155 }, blendPsxAbr(.{ 100, 120, 140 }, .{ 100, 40, 60 }, 3));
    try std.testing.expectEqual([3]u8{ 20, 40, 60 }, blendPsxAbr(.{ 100, 120, 140 }, .{ 20, 40, 60 }, 4));
}

test "sliceVmStream stops cleanly at the 0xFF 0xFE Event VM terminator" {
    const stream = [_]u8{ 0x2E, 0x65, 0x05, 0x35, 0x2F, 0xFF, 0xFE, 0x00, 0xAA };
    const sliced = sliceVmStream(&stream, 0, 64);
    try std.testing.expectEqualSlices(u8, stream[0..7], sliced);
}

test "detectLoadBase distinguishes Buffer 1 and Buffer 2 S2 overlays" {
    var b1: [0x20]u8 = @splat(0);
    std.mem.writeInt(u32, b1[0..4], buffer1_base + 0x10, .little);
    try std.testing.expectEqual(buffer1_base, try detectLoadBase(&b1));

    var b2: [0x20]u8 = @splat(0);
    std.mem.writeInt(u32, b2[0..4], buffer2_base + 0x10, .little);
    try std.testing.expectEqual(buffer2_base, try detectLoadBase(&b2));
}

test "retail start ground admits both original shoes at the exact spawn but not one cell south" {
    const a = std.testing.allocator;
    const path = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_START_AREA") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    var ar = std.heap.ArenaAllocator.init(a);
    defer ar.deinit();
    const b = ar.allocator();
    const data = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, b, .limited(1024 * 1024));
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &hash, .{});
    try std.testing.expectEqualStrings("ce93b626e0c55e95aee4269cb6f11e8dd362283b205e9b1c4b0becd075ccb1ab", &std.fmt.bytesToHex(hash, .lower));
    const room = try renderCampaignRoom(b, data, 0);
    const old = try renderRoomByIndex(b, data, 0);
    const columns: usize = room.width / 8;
    const spawn: usize = (304 / 8) * columns + 392 / 8;
    try std.testing.expectEqual(@as(u8, '0'), old.walkable[spawn]);
    try std.testing.expectEqual(@as(u8, '1'), room.walkable[spawn]);
    try std.testing.expectEqual(@as(u8, '0'), room.walkable[spawn + columns]);
    std.crypto.hash.sha2.Sha256.hash(room.walkable, &hash, .{});
    try std.testing.expectEqualStrings("e8cc63f7e7f1a008f8e990176e7fa13f1c8dff6e80e0fc6af65bf9286db95577", &std.fmt.bytesToHex(hash, .lower));
}

test "scene geometry extends beyond the logical count but never past a native table boundary" {
    const base = buffer1_base;
    var data: [512]u8 = @splat(0);
    // Two valid graphics slots for one logical scene. A third pointer
    // resembling a good descriptor sits at the next known object.
    for ([_][2]u32{
        .{ 0, base + 32 },   .{ 32, base + 116 },  .{ 36, 1 },           .{ 40, base + 72 },
        .{ 52, base + 80 },  .{ 72, base + 160 },  .{ 76, base + 160 },  .{ 80, base + 160 },
        .{ 116, base + 92 }, .{ 160, 0x00100010 }, .{ 164, 0x00000101 }, .{ 168, base + 300 },
        .{ 172, 1 },         .{ 176, base + 304 }, .{ 180, base + 308 }, .{ 184, base + 312 },
        .{ 188, 1 },         .{ 192, base + 316 }, .{ 196, base + 320 },
    }) |kv| std.mem.writeInt(u32, data[kv[0]..][0..4], kv[1], .little);
    try std.testing.expectEqual(base + 160, try sceneGeometry(&data, base, 1));
    try std.testing.expectError(error.InvalidRoomHeader, sceneGeometry(&data, base, 2));
    try std.testing.expectError(error.InvalidRoomHeader, sceneGeometry(&data, base, 256));
    // Missing first row cannot rebase to the second; a mere in-image
    // pointer is not evidence of the requisite descriptor structure.
    data[72..76].* = @splat(0);
    try std.testing.expectError(error.InvalidRoomHeader, sceneGeometry(&data, base, 1));
    std.mem.writeInt(u32, data[72..76], base + 340, .little);
    try std.testing.expectError(error.InvalidRoomHeader, sceneGeometry(&data, base, 0));
    data[40..44].* = @splat(0);
    try std.testing.expectError(error.InvalidRoomHeader, sceneGeometry(&data, base, 0));
}
