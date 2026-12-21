//! Pure-Zig PSP *Genso Suikoden I* (`gsd1.bin` `va1.bin`..`vzv.bin`) room
//! tilemap renderer and `VILLAGE_WORK` event-script extractor.
//!
//! Verified statically across all 88 area archives on `ULJM-05086` v2.00:
//! - Each `v*.bin` Section 1 starts with a 32-byte header mirroring PS1 `VA*.BIN`:
//!     `u[0]`: room art chunk count
//!     `u[1]`: offset to `u[0]` room header pointers
//!     `u[2]`: offset to `VILLAGE_WORK` 16-byte room event records
//!             (`{ entities_off: u32, actor_count: u8, room_id: u8, flags: u16, text_idx_off: u32 }`)
//!     `u[4]`: service/argument pointer table
//!     `u[5]`: dialogue index pointer table
//! - Each renderable room header (`128` bytes):
//!     `r[0]`: `(map_h << 16) | map_w` (in 16x16 tiles)
//!     `r[7]`: `tile_count` (number of 16x16 tiles)
//!     `r[8] >> 16`: `clut_count` (number of 256-entry RGBA8888 CLUTs)
//!     `r[9]`: offset to linear 512-pixel-wide 8bpp tile atlas (`sx=(tid%32)*16, sy=(tid/32)*16`)
//!     `r[10]`: offset to `clut_count` u32 offsets -> 256-entry RGBA8888 CLUTs (`0x400` bytes each)
//!     `r[11]`: offset to `tile_count` u16 per-tile CLUT indices
//!     `r[12..15]`: 4 `map_w * map_h` u16 tilemap layers (alpha-composited bottom-to-top)
//! - Each `VILLAGE_WORK` actor record is 24 bytes (identical stride & bytecode to PS1),
//!   with `init_script_off` at `+16` and `talk_script_off` at `+20`.
const std = @import("std");
const psp_graphics = @import("psp_graphics.zig");
const psp_iso = @import("psp_iso.zig");
const psp_text = @import("psp_text.zig");
const rgba_png = @import("compiler_shared").rgba_png;
const zon = @import("compiler_shared").zon_fmt;

pub const tile_dim: u32 = 16;
pub const tile_sheet_width: u32 = 512;
pub const tiles_per_row: u32 = tile_sheet_width / tile_dim;
pub const max_map_dim: u32 = 256;
pub const actor_stride: usize = 24;

pub const RoomHeader = struct {
    map_w: u16,
    map_h: u16,
    tile_count: u32,
    clut_count: u16,
    tiles_off: u32,
    clut_table_off: u32,
    tile_clut_off: u32,
    layer_offs: [4]u32,
};

pub const ExportedRoom = struct {
    area: []const u8,
    room_chunk: u16,
    tiles_w: u16,
    tiles_h: u16,
    width_px: u32,
    height_px: u32,
    tile_count: u32,
    clut_count: u16,
    file: []const u8,
    png_sha256: [64]u8,
};

pub const ExportedEventRoom = struct {
    area: []const u8,
    slot: u16,
    room_id: u8,
    actor_count: u8,
    flags: u16,
    text_indices: u16,
    script_bytes: u32,
    script_sha256: [64]u8,
};

pub const RoomsSummary = struct {
    areas_processed: usize,
    rooms_rendered: usize,
};

pub const EventsSummary = struct {
    areas_processed: usize,
    event_rooms: usize,
    total_actors: usize,
    vb6_inn_verified: bool,
};

/// Canonical 38-byte PS1/PSP `vb6.bin` Room 7 Entity 2 innkeeper event bytecode prefix.
pub const vb6_inn_script_prefix = [_]u8{
    0x17, 0x00, 0x1c, 0x01, 0x01, 0x2c, 0x02, 0x18, 0x17, 0x80, 0x12, 0x01, 0x08,
    0x1c, 0x01, 0x01, 0x2e, 0x05, 0x00, 0x03, 0x01, 0x18, 0x46, 0x2f, 0x83, 0xfc,
    0xfb, 0x43, 0x06, 0x01, 0xfd, 0xfc, 0xfd, 0xfb, 0x43, 0x07, 0xff, 0xfd,
};

pub fn isAreaArchive(name: []const u8) bool {
    if (name.len < 6 or !std.mem.endsWith(u8, name, ".bin")) return false;
    if (name[0] != 'v') return false;
    // Exclude character files `vic.bin` and `vre.bin`.
    if (std.mem.eql(u8, name, "vic.bin") or std.mem.eql(u8, name, "vre.bin")) return false;
    return true;
}

pub fn parseRoomHeader(sec1: []const u8, off: u32) ?RoomHeader {
    const base: usize = off;
    if (base + 64 > sec1.len) return null;
    // `r[0]` stores the original PS1 room dimensions; `r[6]` stores the actual
    // PSP tilemap layer dimensions (widened to >= 30 tiles = 480px for 16:9).
    const ps1_dims = std.mem.readInt(u32, sec1[base..][0..4], .little);
    const psp_dims = std.mem.readInt(u32, sec1[base + 6 * 4 ..][0..4], .little);
    const dims = if (psp_dims != 0) psp_dims else ps1_dims;
    const mw: u16 = @intCast(dims & 0xFFFF);
    const mh: u16 = @intCast(dims >> 16);
    const tile_count = std.mem.readInt(u32, sec1[base + 7 * 4 ..][0..4], .little);
    const clut_word = std.mem.readInt(u32, sec1[base + 8 * 4 ..][0..4], .little);
    const clut_count: u16 = @intCast(clut_word >> 16);
    const tiles_off = std.mem.readInt(u32, sec1[base + 9 * 4 ..][0..4], .little);
    const clut_table_off = std.mem.readInt(u32, sec1[base + 10 * 4 ..][0..4], .little);
    const tile_clut_off = std.mem.readInt(u32, sec1[base + 11 * 4 ..][0..4], .little);
    var layer_offs: [4]u32 = undefined;
    for (0..4) |i| {
        layer_offs[i] = std.mem.readInt(u32, sec1[base + (12 + i) * 4 ..][0..4], .little);
    }
    if (mw == 0 or mh == 0 or mw > max_map_dim or mh > max_map_dim) return null;
    if (tile_count == 0 or clut_count == 0 or tiles_off == 0 or clut_table_off == 0 or tile_clut_off == 0 or layer_offs[0] == 0) {
        return null;
    }
    return .{
        .map_w = mw,
        .map_h = mh,
        .tile_count = tile_count,
        .clut_count = clut_count,
        .tiles_off = tiles_off,
        .clut_table_off = clut_table_off,
        .tile_clut_off = tile_clut_off,
        .layer_offs = layer_offs,
    };
}

fn alphaBlend(dst: rgba_png.Pixel, src: rgba_png.Pixel) rgba_png.Pixel {
    const sa: u32 = src[3];
    if (sa == 0) return dst;
    if (sa == 255 or dst[3] == 0) return src;
    const inv: u32 = 255 - sa;
    return .{
        @intCast((@as(u32, src[0]) * sa + @as(u32, dst[0]) * inv + 127) / 255),
        @intCast((@as(u32, src[1]) * sa + @as(u32, dst[1]) * inv + 127) / 255),
        @intCast((@as(u32, src[2]) * sa + @as(u32, dst[2]) * inv + 127) / 255),
        @intCast(@min(255, sa + (@as(u32, dst[3]) * inv + 127) / 255)),
    };
}

/// Render a PSP room's 4 tilemap layers into an RGBA8 PNG.
pub fn renderRoomPng(allocator: std.mem.Allocator, sec1: []const u8, rh: RoomHeader) ![]u8 {
    const clut_offs = try psp_graphics.readOffsetTable(allocator, sec1, rh.clut_table_off, rh.clut_count);
    defer allocator.free(clut_offs);

    const tile_clut_start: usize = rh.tile_clut_off;
    const tile_clut_bytes = try std.math.mul(usize, rh.tile_count, 2);
    if (tile_clut_start + tile_clut_bytes > sec1.len) return error.TileClutOutOfBounds;

    const width_px: u32 = @as(u32, rh.map_w) * tile_dim;
    const height_px: u32 = @as(u32, rh.map_h) * tile_dim;
    const pixels = try allocator.alloc(rgba_png.Pixel, try std.math.mul(usize, width_px, height_px));
    defer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 255 });

    const map_cells: usize = @as(usize, rh.map_w) * @as(usize, rh.map_h);
    const map_bytes = map_cells * 2;
    const tiles_base: usize = rh.tiles_off;

    for (rh.layer_offs) |loff| {
        if (loff == 0) continue;
        const lstart: usize = loff;
        if (lstart + map_bytes > sec1.len) continue;

        for (0..rh.map_h) |ty| {
            for (0..rh.map_w) |tx| {
                const cell_off = lstart + (ty * @as(usize, rh.map_w) + tx) * 2;
                const tid = std.mem.readInt(u16, sec1[cell_off..][0..2], .little);
                if (tid == 0 or tid >= rh.tile_count) continue;
                const cid = std.mem.readInt(u16, sec1[tile_clut_start + @as(usize, tid) * 2 ..][0..2], .little);
                if (cid >= rh.clut_count) continue;
                const co: usize = clut_offs[cid];
                if (co + psp_graphics.clut256_bytes > sec1.len) continue;

                const sx: usize = (@as(usize, tid) % tiles_per_row) * tile_dim;
                const sy: usize = (@as(usize, tid) / tiles_per_row) * tile_dim;
                const last_row_end = tiles_base + (sy + tile_dim - 1) * tile_sheet_width + sx + tile_dim;
                if (last_row_end > sec1.len) continue;

                for (0..tile_dim) |py| {
                    const src_row = sec1[tiles_base + (sy + py) * tile_sheet_width + sx ..][0..tile_dim];
                    const dst_row = pixels[(ty * tile_dim + py) * width_px + tx * tile_dim ..][0..tile_dim];
                    for (src_row, dst_row) |idx, *dst| {
                        const c = sec1[co + @as(usize, idx) * 4 ..][0..4];
                        dst.* = alphaBlend(dst.*, .{ c[0], c[1], c[2], c[3] });
                    }
                }
            }
        }
    }

    return try rgba_png.encode(allocator, width_px, height_px, pixels);
}

/// Export rendered room PNGs from PSP `gsd1.bin` area files. If `area_filter` is
/// non-null, only that area archive (e.g. `"va1.bin"`) is exported.
pub fn exportRooms(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_dir: []const u8,
    area_filter: ?[]const u8,
) !RoomsSummary {
    var gsd = try iso.openGsd(io, allocator, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    const rooms_dir = try std.fmt.allocPrint(allocator, "{s}/rooms", .{out_dir});
    defer allocator.free(rooms_dir);
    try cwd.createDirPath(io, rooms_dir);

    var manifest: std.ArrayList(ExportedRoom) = .empty;
    defer {
        for (manifest.items) |m| {
            allocator.free(m.area);
            allocator.free(m.file);
        }
        manifest.deinit(allocator);
    }

    var areas_processed: usize = 0;

    for (gsd.entries) |entry| {
        if (!isAreaArchive(entry.name)) continue;
        if (area_filter) |want| {
            if (!std.mem.eql(u8, entry.name, want)) continue;
        }
        const raw = try gsd.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec1 = try hdr.sec1.slice(raw);
        if (sec1.len < 32) continue;

        const rc = std.mem.readInt(u32, sec1[0..4], .little);
        const table_off = std.mem.readInt(u32, sec1[4..8], .little);
        if (rc == 0 or table_off == 0) continue;
        const room_offs = try psp_graphics.readOffsetTable(allocator, sec1, table_off, rc);
        defer allocator.free(room_offs);

        const stem = entry.name[0 .. entry.name.len - 4];
        const area_dir = try std.fmt.allocPrint(allocator, "{s}/rooms/{s}", .{ out_dir, stem });
        defer allocator.free(area_dir);
        try cwd.createDirPath(io, area_dir);

        for (room_offs, 0..) |ro, idx| {
            const rh = parseRoomHeader(sec1, ro) orelse continue;
            const png = try renderRoomPng(allocator, sec1, rh);
            defer allocator.free(png);

            const rel = try std.fmt.allocPrint(allocator, "rooms/{s}/room_{d:0>2}.png", .{ stem, idx });
            const full = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel });
            defer allocator.free(full);
            try cwd.writeFile(io, .{ .sub_path = full, .data = png });

            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(png, &digest, .{});
            try manifest.append(allocator, .{
                .area = try allocator.dupe(u8, stem),
                .room_chunk = @intCast(idx),
                .tiles_w = rh.map_w,
                .tiles_h = rh.map_h,
                .width_px = @as(u32, rh.map_w) * tile_dim,
                .height_px = @as(u32, rh.map_h) * tile_dim,
                .tile_count = rh.tile_count,
                .clut_count = rh.clut_count,
                .file = rel,
                .png_sha256 = std.fmt.bytesToHex(digest, .lower),
            });
        }
        areas_processed += 1;
    }

    const mpath = try std.fmt.allocPrint(allocator, "{s}/rooms/manifest.zon", .{out_dir});
    defer allocator.free(mpath);
    const mbytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-rooms/1",
        .areas_processed = areas_processed,
        .rooms = manifest.items,
    });
    defer allocator.free(mbytes);
    try cwd.writeFile(io, .{ .sub_path = mpath, .data = mbytes });

    return .{ .areas_processed = areas_processed, .rooms_rendered = manifest.items.len };
}

fn measureScriptBytes(sec1: []const u8, start: u32) usize {
    const s: usize = start;
    if (s == 0 or s >= sec1.len) return 0;
    const limit = @min(sec1.len, s + 4096);
    var pos = s;
    while (pos < limit) : (pos += 1) {
        if (sec1[pos] == 0xFD and pos + 1 < limit and (sec1[pos + 1] == 0xFD or sec1[pos + 1] == 0x00)) {
            return pos - s + 1;
        }
    }
    return limit - s;
}

/// Extract `VILLAGE_WORK` event room & actor metadata across all 88 PSP S1 area
/// files and verify exact `vb6.bin` innkeeper script parity with PS1.
pub fn exportEvents(io: std.Io, allocator: std.mem.Allocator, iso: *psp_iso.PspIso, out_dir: []const u8) !EventsSummary {
    var gsd = try iso.openGsd(io, allocator, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    const ev_dir = try std.fmt.allocPrint(allocator, "{s}/events", .{out_dir});
    defer allocator.free(ev_dir);
    try cwd.createDirPath(io, ev_dir);

    var manifest: std.ArrayList(ExportedEventRoom) = .empty;
    defer {
        for (manifest.items) |m| allocator.free(m.area);
        manifest.deinit(allocator);
    }

    var areas_processed: usize = 0;
    var total_actors: usize = 0;
    var vb6_inn_verified = false;

    for (gsd.entries) |entry| {
        if (!isAreaArchive(entry.name)) continue;
        const raw = try gsd.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec1 = try hdr.sec1.slice(raw);
        if (sec1.len < 32) continue;

        const events_off = std.mem.readInt(u32, sec1[8..12], .little);
        if (events_off == 0 or events_off >= sec1.len) continue;

        const stem = entry.name[0 .. entry.name.len - 4];
        var pos: usize = events_off;
        var slot: u16 = 0;
        while (pos + 16 <= sec1.len and slot < 64) : ({
            pos += 16;
            slot += 1;
        }) {
            const ent_off = std.mem.readInt(u32, sec1[pos..][0..4], .little);
            if (ent_off == 0 or ent_off < events_off or ent_off >= sec1.len) break;
            const actor_count = sec1[pos + 4];
            const room_id = sec1[pos + 5];
            const flags = std.mem.readInt(u16, sec1[pos + 6 ..][0..2], .little);
            const text_idx_off = std.mem.readInt(u32, sec1[pos + 12 ..][0..4], .little);

            var text_indices: u16 = 0;
            if (text_idx_off >= events_off and text_idx_off < sec1.len) {
                var tp: usize = text_idx_off;
                while (tp + 4 <= sec1.len and text_indices < 512) : (tp += 4) {
                    const idx_val = std.mem.readInt(u32, sec1[tp..][0..4], .little);
                    if (idx_val == 0) break;
                    text_indices += 1;
                }
            }

            var hasher = std.crypto.hash.sha2.Sha256.init(.{});
            var script_bytes: u32 = 0;
            for (0..actor_count) |ai| {
                const ao = @as(usize, ent_off) + ai * actor_stride;
                if (ao + actor_stride > sec1.len) break;
                const init_off = std.mem.readInt(u32, sec1[ao + 16 ..][0..4], .little);
                const talk_off = std.mem.readInt(u32, sec1[ao + 20 ..][0..4], .little);
                for ([_]u32{ init_off, talk_off }) |so| {
                    const slen = measureScriptBytes(sec1, so);
                    if (slen > 0) {
                        hasher.update(sec1[so .. so + slen]);
                        script_bytes += @intCast(slen);
                    }
                }
                if (std.mem.eql(u8, entry.name, "vb6.bin") and room_id == 7 and ai == 2) {
                    if (talk_off + vb6_inn_script_prefix.len <= sec1.len and
                        std.mem.eql(u8, sec1[talk_off .. talk_off + vb6_inn_script_prefix.len], &vb6_inn_script_prefix))
                    {
                        vb6_inn_verified = true;
                    }
                }
            }

            total_actors += actor_count;
            try manifest.append(allocator, .{
                .area = try allocator.dupe(u8, stem),
                .slot = slot,
                .room_id = room_id,
                .actor_count = actor_count,
                .flags = flags,
                .text_indices = text_indices,
                .script_bytes = script_bytes,
                .script_sha256 = std.fmt.bytesToHex(hasher.finalResult(), .lower),
            });
        }
        areas_processed += 1;
    }

    const mpath = try std.fmt.allocPrint(allocator, "{s}/events/manifest.zon", .{out_dir});
    defer allocator.free(mpath);
    const mbytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-events/1",
        .engine = "village_work",
        .areas_processed = areas_processed,
        .total_actors = total_actors,
        .vb6_inn_parity = vb6_inn_verified,
        .rooms = manifest.items,
    });
    defer allocator.free(mbytes);
    try cwd.writeFile(io, .{ .sub_path = mpath, .data = mbytes });

    return .{
        .areas_processed = areas_processed,
        .event_rooms = manifest.items.len,
        .total_actors = total_actors,
        .vb6_inn_verified = vb6_inn_verified,
    };
}

pub const NpcSummary = struct {
    areas_processed: usize,
    sheets_written: usize,
};

pub const ExportedNpcSheet = struct {
    area: []const u8,
    room_chunk: u16,
    npc_slot: u16,
    file: []const u8,
    png_sha256: [64]u8,
};

/// Export NPC field walking sprite sheets from `va*.bin` Room `r[22]` tables.
pub fn exportAreaNpcs(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_dir: []const u8,
    area_filter: ?[]const u8,
) !NpcSummary {
    var gsd = try iso.openGsd(io, allocator, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    const npcs_dir = try std.fmt.allocPrint(allocator, "{s}/npcs", .{out_dir});
    defer allocator.free(npcs_dir);
    try cwd.createDirPath(io, npcs_dir);

    var manifest: std.ArrayList(ExportedNpcSheet) = .empty;
    defer {
        for (manifest.items) |m| {
            allocator.free(m.area);
            allocator.free(m.file);
        }
        manifest.deinit(allocator);
    }
    var areas_processed: usize = 0;

    for (gsd.entries) |entry| {
        if (!isAreaArchive(entry.name)) continue;
        if (area_filter) |want| {
            if (!std.mem.eql(u8, entry.name, want)) continue;
        }
        const raw = try gsd.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const sec1 = try hdr.sec1.slice(raw);
        if (sec1.len < 32) continue;

        const rc = std.mem.readInt(u32, sec1[0..4], .little);
        const table_off = std.mem.readInt(u32, sec1[4..8], .little);
        if (rc == 0 or table_off == 0) continue;
        const room_offs = try psp_graphics.readOffsetTable(allocator, sec1, table_off, rc);
        defer allocator.free(room_offs);

        const stem = entry.name[0 .. entry.name.len - 4];
        var created_area = false;

        for (room_offs, 0..) |ro, ridx| {
            const base: usize = ro;
            if (base + 24 * 4 > sec1.len) continue;
            const npc_cnt = std.mem.readInt(u32, sec1[base + 21 * 4 ..][0..4], .little);
            const npc_tbl = std.mem.readInt(u32, sec1[base + 22 * 4 ..][0..4], .little);
            if (npc_cnt == 0 or npc_cnt > 64 or npc_tbl == 0 or npc_tbl + npc_cnt * 4 > sec1.len) continue;

            for (0..npc_cnt) |ni| {
                const n_off = std.mem.readInt(u32, sec1[npc_tbl + ni * 4 ..][0..4], .little);
                if (n_off == 0 or n_off + 10 * 4 > sec1.len) continue;
                const tag = std.mem.readInt(u32, sec1[n_off + 4 ..][0..4], .little);
                if ((tag & 0xFF00) != 0x8100) continue;
                const pix_tbl = std.mem.readInt(u32, sec1[n_off + 7 * 4 ..][0..4], .little);
                const clut_tbl = std.mem.readInt(u32, sec1[n_off + 8 * 4 ..][0..4], .little);
                if (pix_tbl == 0 or clut_tbl == 0 or pix_tbl + 4 > sec1.len or clut_tbl + 4 > sec1.len) continue;
                const po = std.mem.readInt(u32, sec1[pix_tbl..][0..4], .little);
                const co = std.mem.readInt(u32, sec1[clut_tbl..][0..4], .little);
                if (po == 0 or co == 0 or po + psp_graphics.page128_bytes > sec1.len or co + psp_graphics.clut256_bytes > sec1.len) continue;

                if (!created_area) {
                    const ad = try std.fmt.allocPrint(allocator, "{s}/npcs/{s}", .{ out_dir, stem });
                    defer allocator.free(ad);
                    try cwd.createDirPath(io, ad);
                    created_area = true;
                }
                const png = try psp_graphics.render8bppPng(
                    allocator,
                    sec1[po .. po + psp_graphics.page128_bytes],
                    psp_graphics.page128_dim,
                    psp_graphics.page128_dim,
                    psp_graphics.page128_dim,
                    sec1[co .. co + psp_graphics.clut256_bytes],
                );
                defer allocator.free(png);

                const rel = try std.fmt.allocPrint(allocator, "npcs/{s}/room_{d:0>2}_npc_{d:0>2}.png", .{ stem, ridx, ni });
                const full = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ out_dir, rel });
                defer allocator.free(full);
                try cwd.writeFile(io, .{ .sub_path = full, .data = png });

                var digest: [32]u8 = undefined;
                std.crypto.hash.sha2.Sha256.hash(png, &digest, .{});
                try manifest.append(allocator, .{
                    .area = try allocator.dupe(u8, stem),
                    .room_chunk = @intCast(ridx),
                    .npc_slot = @intCast(ni),
                    .file = rel,
                    .png_sha256 = std.fmt.bytesToHex(digest, .lower),
                });
            }
        }
        areas_processed += 1;
    }

    const mpath = try std.fmt.allocPrint(allocator, "{s}/npcs/manifest.zon", .{out_dir});
    defer allocator.free(mpath);
    const mbytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-npcs/1",
        .areas_processed = areas_processed,
        .sheets = manifest.items,
    });
    defer allocator.free(mbytes);
    try cwd.writeFile(io, .{ .sub_path = mpath, .data = mbytes });

    return .{ .areas_processed = areas_processed, .sheets_written = manifest.items.len };
}

test "renderRoomPng composites 512-wide tile sheet with per-tile RGBA8888 CLUTs" {
    const allocator = std.testing.allocator;
    // Build a minimal synthetic 1x1-tile room with 2 tiles (0=empty, 1=solid red)
    // and 1 CLUT + 1 layer.
    const tiles_off: usize = 0x100;
    const clut_table_off: usize = tiles_off + tile_sheet_width * tile_dim;
    const clut0_off: usize = clut_table_off + 4;
    const tile_clut_off: usize = clut0_off + psp_graphics.clut256_bytes;
    const layer0_off: usize = tile_clut_off + 4;
    const total_len: usize = layer0_off + 2;

    const sec1 = try allocator.alloc(u8, total_len);
    defer allocator.free(sec1);
    @memset(sec1, 0);

    // Tile 1 at (16, 0) in 512-wide sheet -> index 5
    for (0..tile_dim) |py| {
        @memset(sec1[tiles_off + py * tile_sheet_width + tile_dim ..][0..tile_dim], 5);
    }
    std.mem.writeInt(u32, sec1[clut_table_off..][0..4], @intCast(clut0_off), .little);
    sec1[clut0_off + 5 * 4 ..][0..4].* = .{ 200, 40, 20, 255 };
    std.mem.writeInt(u16, sec1[tile_clut_off + 2 ..][0..2], 0, .little);
    std.mem.writeInt(u16, sec1[layer0_off..][0..2], 1, .little);

    const rh: RoomHeader = .{
        .map_w = 1,
        .map_h = 1,
        .tile_count = 2,
        .clut_count = 1,
        .tiles_off = @intCast(tiles_off),
        .clut_table_off = @intCast(clut_table_off),
        .tile_clut_off = @intCast(tile_clut_off),
        .layer_offs = .{ @intCast(layer0_off), 0, 0, 0 },
    };
    const png = try renderRoomPng(allocator, sec1, rh);
    defer allocator.free(png);
    const decoded = try rgba_png.decode(allocator, png, tile_dim, tile_dim);
    defer allocator.free(decoded);
    try std.testing.expectEqual(rgba_png.Pixel{ 200, 40, 20, 255 }, decoded[0]);
    try std.testing.expectEqual(rgba_png.Pixel{ 200, 40, 20, 255 }, decoded[decoded.len - 1]);
}
