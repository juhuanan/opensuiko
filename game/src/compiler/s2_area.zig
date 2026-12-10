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
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const rgba_png = @import("rgba_png.zig");
const s2_lzss = @import("s2_lzss.zig");
const s2_text = @import("s2_text.zig");
const zon_fmt = @import("zon_fmt.zig");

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
                    const page_idx: usize = tid >> 6;
                    const tile_in_page: usize = tid & 0x3F;

                    if (page_idx < coll_sels.items.len) {
                        const cbyte = coll_sels.items[page_idx][tile_in_page];
                        if (cbyte != 0) {
                            const q0 = (cbyte >> 0) & 3;
                            const q1 = (cbyte >> 2) & 3;
                            const q2 = (cbyte >> 4) & 3;
                            const q3 = (cbyte >> 6) & 3;
                            if (q0 != 0) coll_grid[(ty * 2 + 0) * cw + (tx * 2 + 0)] = q0;
                            if (q1 != 0) coll_grid[(ty * 2 + 0) * cw + (tx * 2 + 1)] = q1;
                            if (q2 != 0) coll_grid[(ty * 2 + 1) * cw + (tx * 2 + 0)] = q2;
                            if (q3 != 0) coll_grid[(ty * 2 + 1) * cw + (tx * 2 + 1)] = q3;
                        }
                    }

                    if (page_idx >= npages) continue;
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

pub const RoomRender = struct {
    width: u16,
    height: u16,
    pixels: []Pixel,
    /// `(width / 8) * (height / 8)` ASCII `'1'` (walkable) / `'0'` (blocked).
    walkable: []u8,
};

/// Decode and render one room from a `V*.BIN` overlay, returning both its
/// RGBA8 scenery pixels and its `'1'`/`'0'` 8px half-cell walkability grid.
pub fn renderRoomByIndex(
    arena: std.mem.Allocator,
    data: []const u8,
    room_index: usize,
) !RoomRender {
    const base = try detectLoadBase(data);
    const hdr_ram = std.mem.readInt(u32, data[0..4], .little);
    const declared_rooms: usize = try readU32Ram(data, base, hdr_ram + 4);
    const rooms_tbl_ram = try readU32Ram(data, base, hdr_ram + 8);
    if (room_index >= declared_rooms) return error.InvalidRoomHeader;
    const room_ram = try readU32Ram(data, base, rooms_tbl_ram + @as(u32, @intCast(room_index * 4)));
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

    var coll_sels: std.ArrayList([]const u8) = .empty;
    if (coll_sel_ram >= base) {
        var ci: usize = 0;
        while (ci < 32) : (ci += 1) {
            const slot = coll_sel_ram + @as(u32, @intCast(ci * 4));
            if (slot - base + 4 > data.len) break;
            const c_ram = try readU32Ram(data, base, slot);
            if (c_ram == 0 or c_ram < base or c_ram - base + 64 > data.len) break;
            try coll_sels.append(arena, data[c_ram - base .. c_ram - base + 64]);
        }
    }

    const cluts = try arena.alloc([256]u16, ncluts);
    for (0..ncluts) |ci| {
        const c_ram = try readU32Ram(data, base, cluts_ram + @as(u32, @intCast(ci * 4)));
        const c_off = try ramToOffset(data, base, c_ram);
        for (0..256) |k| cluts[ci][k] = std.mem.readInt(u16, data[c_off + k * 2 ..][0..2], .little);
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
        for (0..ltw * lth) |ti| tiles[ti] = std.mem.readInt(u16, dec.output[ti * 2 ..][0..2], .little);
        layer_orders[li] = .{ .z = z, .idx = @intCast(li), .tw = ltw, .th = lth, .tiles = tiles };
    }
    std.mem.sort(LayerOrder, layer_orders, {}, layerBackToFront);

    const pixels = try arena.alloc(Pixel, @as(usize, width) * height);
    @memset(pixels, .{ 0, 0, 0, 255 });
    const cw: usize = tw * 2;
    const ch: usize = th * 2;
    const walkable = try arena.alloc(u8, cw * ch);
    @memset(walkable, '1');

    for (layer_orders) |layer| {
        const draw_th = @min(th, layer.th);
        const draw_tw = @min(tw, layer.tw);
        for (0..draw_th) |ty| {
            for (0..draw_tw) |tx| {
                const tid = layer.tiles[ty * layer.tw + tx];
                if (tid == 0) continue;
                const page_idx: usize = tid >> 6;
                const tile_in_page: usize = tid & 0x3F;
                if (page_idx < coll_sels.items.len) {
                    const cbyte = coll_sels.items[page_idx][tile_in_page];
                    if (cbyte != 0) {
                        if ((cbyte & 0x03) != 0) walkable[(ty * 2 + 0) * cw + (tx * 2 + 0)] = '0';
                        if ((cbyte & 0x0C) != 0) walkable[(ty * 2 + 0) * cw + (tx * 2 + 1)] = '0';
                        if ((cbyte & 0x30) != 0) walkable[(ty * 2 + 1) * cw + (tx * 2 + 0)] = '0';
                        if ((cbyte & 0xC0) != 0) walkable[(ty * 2 + 1) * cw + (tx * 2 + 1)] = '0';
                    }
                }
                if (page_idx >= npages) continue;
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
    return .{ .width = width, .height = height, .pixels = pixels, .walkable = walkable };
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
