//! Native PS1 battle camera, GTE fixed-point projection, ground tilesets,
//! height-field floor rasterizer, and battle directory/formation placement.
//!
//! Python reference oracles:
//!   kit/tools/battle_mock.py          (sin/cos table, camera matrix, mesh, rasterizer)
//!   kit/tools/battle_placement.py     (directory encounters, party spawns, battlefield layout)
//!   kit/tools/export_battle_trial.py  (world_a ground_tiles)
//!   kit/tools/export_va2_battle.py    (_build_ground 512xN strip builder)
const std = @import("std");
const area_art = @import("area_art.zig");
const lzss = @import("lzss.zig");
const ps1_color = @import("ps1_color.zig");
const ps1_reader = @import("ps1_reader.zig");
const ps1 = @import("ps1_release.zig");

pub const main_base: u32 = 0x800C0800;
pub const area_base: u32 = 0x80080000;
pub const battle_cam_state2_va: u32 = 0x8016D7AC;
pub const sin_cos_table_va: u32 = 0x801725BC;
pub const party_origin_va: u32 = 0x8016B80C;
pub const party_offsets_va: u32 = 0x8016B81C;

pub const ground_span: f64 = 1024.0;
pub const ground_edge_pad: f64 = 64.0;
pub const proj_h_base: f64 = 1024.0;
pub const screen_w: u16 = 320;
pub const screen_h: u16 = 240;

pub const WorldVec = struct {
    x: i32,
    y: i32,
    z: i32,
};

pub const GroundMesh = struct {
    across: u16,
    down: u16,
    vertices: []WorldVec,
    tiles: []u16,
};

pub const EncounterSlot = struct {
    slot: u8,
    enemy_id: u8,
    world: WorldVec,
    stats_offset: usize,
    flags: u16,
};

pub const DirectoryEncounter = struct {
    index: usize,
    descriptor_offset: usize,
    slots: []EncounterSlot,
};

pub const SceneryPlacement = struct {
    descriptor: i16,
    world: WorldVec,
};

pub const Camera = struct {
    transform: [3][4]f64,
    focal_length: f64,
    center_x: u16,
    center_y: u16,
};

const readU16 = ps1_reader.readU16;
const readI16 = ps1_reader.readI16;
const readU32 = ps1_reader.readU32;
const readI32 = ps1_reader.readI32;

pub fn ptr(data: []const u8, off: usize, base: u32) !usize {
    return ps1_reader.pointer(data, off, base);
}

pub fn ptrOpt(data: []const u8, off: usize, base: u32) !?usize {
    if (try readU32(data, off) == 0) return null;
    return try ptr(data, off, base);
}

/// 12-bit-turn (sin, cos) lookup reproducing 0x8014FCB4's even/odd fold.
pub fn sinCosLookup(main_body: []const u8, theta: i32) !struct { sin: i32, cos: i32 } {
    return sinCosLookupForLayout(main_body, theta, .reference);
}

pub fn sinCosLookupForLayout(main_body: []const u8, theta: i32, layout: ps1.MainLayout) !struct { sin: i32, cos: i32 } {
    const base_off: usize = @intCast(layout.sin_cos_table - main_base);
    if (theta >= 0) {
        const idx: usize = @intCast(theta & 0xFFF);
        const s = try readI16(main_body, base_off + idx * 4);
        const c = try readI16(main_body, base_off + idx * 4 + 2);
        return .{ .sin = s, .cos = c };
    }
    const idx: usize = @intCast((-theta) & 0xFFF);
    const s = try readI16(main_body, base_off + idx * 4);
    const c = try readI16(main_body, base_off + idx * 4 + 2);
    return .{ .sin = -@as(i32, s), .cos = c };
}

/// Port of 0x8014FCB4(angles, matrix): 3 angles -> 9 Q12 matrix elements.
pub fn rotMatrix(main_body: []const u8, angles: [3]i32) ![9]i32 {
    return rotMatrixForLayout(main_body, angles, .reference);
}

pub fn rotMatrixForLayout(main_body: []const u8, angles: [3]i32, layout: ps1.MainLayout) ![9]i32 {
    const sc0 = try sinCosLookupForLayout(main_body, angles[0], layout);
    const sc1 = try sinCosLookupForLayout(main_body, angles[1], layout);
    const sc2 = try sinCosLookupForLayout(main_body, angles[2], layout);
    const s0: i64 = sc0.sin;
    const c0: i64 = sc0.cos;
    const s1: i64 = sc1.sin;
    const neg_s1: i64 = -s1;
    const c1: i64 = sc1.cos;
    const s2: i64 = sc2.sin;
    const c2: i64 = sc2.cos;

    var m: [9]i32 = undefined;
    m[2] = @intCast(s1);
    m[5] = @intCast((-(c1 * s0)) >> 12);
    m[8] = @intCast((c1 * c0) >> 12);
    m[0] = @intCast((c2 * c1) >> 12);
    m[1] = @intCast((-(s2 * c1)) >> 12);
    const t8a = (c2 * neg_s1) >> 12;
    m[3] = @intCast(((s2 * c0) >> 12) - ((t8a * s0) >> 12));
    m[6] = @intCast(((s2 * s0) >> 12) + ((t8a * c0) >> 12));
    const t8b = (s2 * neg_s1) >> 12;
    m[4] = @intCast(((c2 * c0) >> 12) + ((t8b * s0) >> 12));
    m[7] = @intCast(((c2 * s0) >> 12) - ((t8b * c0) >> 12));
    return m;
}

/// Port of 0x8014F3EC(matrix, vec): column-wise Q12 scaling.
pub fn scaleMatrix(m: [9]i32, d: [3]i32) [9]i32 {
    var out: [9]i32 = undefined;
    for (0..3) |i| {
        for (0..3) |j| {
            out[i * 3 + j] = @intCast((@as(i64, m[i * 3 + j]) * @as(i64, d[j])) >> 12);
        }
    }
    return out;
}

pub fn cameraBlock(main_body: []const u8, va: u32) ![12]i32 {
    const off: usize = @intCast(va - main_base);
    var out: [12]i32 = undefined;
    for (0..12) |i| {
        out[i] = (try readI32(main_body, off + i * 4)) >> 12;
    }
    return out;
}

pub fn battleCamera(main_body: []const u8) !struct { r: [9]i32, tr: [3]i32, block: [12]i32 } {
    return battleCameraForLayout(main_body, .reference);
}

pub fn battleCameraForLayout(main_body: []const u8, layout: ps1.MainLayout) !struct { r: [9]i32, tr: [3]i32, block: [12]i32 } {
    const b = try cameraBlock(main_body, layout.data(battle_cam_state2_va));
    const r = scaleMatrix(try rotMatrixForLayout(main_body, .{ b[3], b[4], b[5] }, layout), .{ b[9], b[10], b[11] });
    return .{ .r = r, .tr = .{ b[6], b[7], b[8] }, .block = b };
}

pub fn canonicalCamera(main_body: []const u8) !Camera {
    return canonicalCameraForLayout(main_body, .reference);
}

pub fn canonicalCameraForLayout(main_body: []const u8, layout: ps1.MainLayout) !Camera {
    const cam = try battleCameraForLayout(main_body, layout);
    var transform: [3][4]f64 = undefined;
    for (0..3) |i| {
        for (0..3) |j| {
            transform[i][j] = @as(f64, @floatFromInt(cam.r[i * 3 + j])) / 4096.0;
        }
        transform[i][3] = @floatFromInt(cam.tr[i]);
    }
    return .{
        .transform = transform,
        .focal_length = ((proj_h_base * 1.6) * 0.9) * 0.8,
        .center_x = 368,
        .center_y = 244,
    };
}

pub fn canonicalSpriteScale(main_body: []const u8) !f64 {
    return canonicalSpriteScaleForLayout(main_body, .reference);
}

pub fn canonicalSpriteScaleForLayout(main_body: []const u8, layout: ps1.MainLayout) !f64 {
    const b = try cameraBlock(main_body, layout.data(battle_cam_state2_va));
    const scale_q12 = @divTrunc(b[9] << 10, b[8]);
    return ((@as(f64, @floatFromInt(scale_q12)) / 4096.0 * 1.6) * 0.9) * 0.8;
}

pub fn projectPoint(r: [9]i32, tr: [3]i32, p: WorldVec, proj_h: f64, width: u16, height: u16) ?struct { x: f64, y: f64, depth: f64 } {
    var view: [3]i64 = undefined;
    const pv = [3]i64{ p.x, p.y, p.z };
    for (0..3) |i| {
        const acc = (@as(i64, tr[i]) << 12) +
            @as(i64, r[i * 3 + 0]) * pv[0] +
            @as(i64, r[i * 3 + 1]) * pv[1] +
            @as(i64, r[i * 3 + 2]) * pv[2];
        view[i] = acc >> 12;
    }
    if (view[2] <= 1) return null;
    const depth: f64 = @floatFromInt(view[2]);
    return .{
        .x = @as(f64, @floatFromInt(width)) / 2.0 + proj_h * @as(f64, @floatFromInt(view[0])) / depth,
        .y = @as(f64, @floatFromInt(height)) / 2.0 + proj_h * @as(f64, @floatFromInt(view[1])) / depth,
        .depth = depth,
    };
}

pub fn partyWorldPositions(main_body: []const u8) ![6]WorldVec {
    return partyWorldPositionsForLayout(main_body, .reference);
}

pub fn partyWorldPositionsForLayout(main_body: []const u8, layout: ps1.MainLayout) ![6]WorldVec {
    const orig_off: usize = @intCast(layout.data(party_origin_va) - main_base);
    const ox = try readI32(main_body, orig_off);
    const oy = try readI32(main_body, orig_off + 4);
    const tab_off: usize = @intCast(layout.data(party_offsets_va) - main_base);
    var out: [6]WorldVec = undefined;
    for (1..7) |actor| {
        const tx = try readI16(main_body, tab_off + actor * 6);
        const ty = try readI16(main_body, tab_off + actor * 6 + 2);
        const tz = try readI16(main_body, tab_off + actor * 6 + 4);
        out[actor - 1] = .{ .x = tx + ox, .y = ty + oy, .z = tz };
    }
    return out;
}

pub fn areaDirectory(data: []const u8, base: u32) !struct { directory: usize, selectors: usize, enemy_table: usize } {
    const desc = try ptr(data, 0, base);
    const res = try ptr(data, desc + 0x0C, base);
    const directory = try ptr(data, res, base);
    const selectors = try ptr(data, directory + 8, base);
    const enemy_table = try ptr(data, directory + 12, base);
    return .{ .directory = directory, .selectors = selectors, .enemy_table = enemy_table };
}

pub fn scriptedDirectory(data: []const u8, section: usize, selector: usize, base: u32) !usize {
    if (selector >= 0xFE) return error.SpecialForcedBattleSelector;
    const count = try readU32(data, section + 0x1C);
    if (count > 255) return error.InvalidContextCount;
    const table = try ptr(data, section + 0x20, base);
    return ptr(data, table + 4 * (@as(usize, @intCast(count)) + selector), base);
}

pub fn directoryEncounters(allocator: std.mem.Allocator, data: []const u8, directory: usize, base: u32) ![]DirectoryEncounter {
    const selectors = try ptr(data, directory + 8, base);
    const enemy_table = try ptr(data, directory + 12, base);
    const count = try readU32(data, selectors);
    if (count == 0 or count > 255) return error.InvalidEncounterCount;

    const out = try allocator.alloc(DirectoryEncounter, count);
    var initialized: usize = 0;
    errdefer {
        for (out[0..initialized]) |enc| allocator.free(enc.slots);
        allocator.free(out);
    }

    for (1..count + 1) |idx| {
        const enc = try ptr(data, selectors + 4 * idx, base);
        const aux = try ptr(data, enc + 0x14, base);
        const positions = try ptr(data, aux, base);
        if (enc + 10 > data.len) return error.SourceShort;
        const roster = data[enc + 4 .. enc + 10];
        var non_zero: u32 = 0;
        for (roster) |eid| if (eid != 0) {
            non_zero += 1;
        };
        if (non_zero != try readU32(data, enc)) return error.EncounterCountMismatch;

        var slots: std.ArrayList(EncounterSlot) = .empty;
        errdefer slots.deinit(allocator);
        for (roster, 0..) |enemy_id, slot_idx| {
            if (enemy_id == 0) continue;
            const tx = try readI16(data, positions + 6 * slot_idx);
            const ty = try readI16(data, positions + 6 * slot_idx + 2);
            const tz = try readI16(data, positions + 6 * slot_idx + 4);
            const stats = try ptr(data, enemy_table + 4 * @as(usize, enemy_id), base);
            const flags = try readU16(data, stats + 0x26);
            const dz: i32 = if (flags & 0x20 != 0) 10 else 0;
            try slots.append(allocator, .{
                .slot = @intCast(slot_idx),
                .enemy_id = enemy_id,
                .world = .{ .x = @as(i32, tx) - 128, .y = ty, .z = @as(i32, tz) - dz },
                .stats_offset = stats,
                .flags = flags,
            });
        }
        out[idx - 1] = .{
            .index = idx,
            .descriptor_offset = enc,
            .slots = try slots.toOwnedSlice(allocator),
        };
        initialized += 1;
    }
    return out;
}

pub fn directoryScenery(allocator: std.mem.Allocator, data: []const u8, directory: usize, base: u32) !struct { section: usize, placements: []SceneryPlacement } {
    const sc_sec = try ptrOpt(data, directory + 4, base) orelse return error.MissingBattlefieldScenery;
    const records = try ptr(data, directory + 20, base);
    const count = try readI16(data, records);
    if (count < 0 or records + 8 + @as(usize, @intCast(count)) * 8 > data.len) return error.InvalidBattlefieldScenery;
    const placements = try allocator.alloc(SceneryPlacement, @intCast(count));
    for (placements, 0..) |*pl, i| {
        const off = records + 8 + i * 8;
        pl.* = .{
            .descriptor = try readI16(data, off),
            .world = .{
                .x = try readI16(data, off + 2),
                .y = try readI16(data, off + 4),
                .z = try readI16(data, off + 6),
            },
        };
    }
    return .{ .section = sc_sec, .placements = placements };
}

pub fn groundMesh(allocator: std.mem.Allocator, data: []const u8, directory: usize, base: u32) !GroundMesh {
    const section = try ptr(data, directory, base);
    if (section + 0x18 > data.len) return error.SourceShort;
    const across = try readU16(data, section);
    const down = try readU16(data, section + 2);
    if (across == 0 or across > 64 or down == 0 or down > 64) return error.InvalidGroundDimensions;

    const tile_map = try ptr(data, section + 20, base);
    const height_map = try ptr(data, directory + 16, base);

    const tile_count = @as(usize, across) * down;
    const tiles = try allocator.alloc(u16, tile_count);
    errdefer allocator.free(tiles);
    for (tiles, 0..) |*t, i| {
        t.* = try readU16(data, tile_map + i * 2);
    }

    const vx_count = (@as(usize, across) + 1) * (@as(usize, down) + 1);
    const vertices = try allocator.alloc(WorldVec, vx_count);
    errdefer allocator.free(vertices);

    const step_x = ground_span / @as(f64, @floatFromInt(across));
    const step_y = ground_span / @as(f64, @floatFromInt(down));
    const start_x = -ground_span / 2.0 - ground_edge_pad;
    const start_y = -ground_span / 2.0 - ground_edge_pad;

    for (0..down + 1) |row| {
        for (0..across + 1) |col| {
            const idx = row * (@as(usize, across) + 1) + col;
            const z = try readI16(data, height_map + idx * 2);
            const wx: i32 = @intFromFloat(@round(start_x + @as(f64, @floatFromInt(col)) * step_x));
            const wy: i32 = @intFromFloat(@round(start_y + @as(f64, @floatFromInt(row)) * step_y));
            vertices[idx] = .{ .x = wx, .y = wy, .z = z };
        }
    }

    return .{ .across = across, .down = down, .vertices = vertices, .tiles = tiles };
}

fn rgb555Opaque(word: u16) area_art.Pixel {
    return ps1_color.opaquePixel(word);
}

const GroundResources = struct {
    section: usize,
    across: u16,
    down: u16,
    pages: [][]u8,
    palettes: []?[256]u16,
    selectors: [][16]u8,
    mesh: GroundMesh,

    fn deinit(self: *GroundResources, allocator: std.mem.Allocator) void {
        for (self.pages) |p| allocator.free(p);
        allocator.free(self.pages);
        allocator.free(self.palettes);
        allocator.free(self.selectors);
        allocator.free(self.mesh.vertices);
        allocator.free(self.mesh.tiles);
    }
};

fn loadGroundResources(allocator: std.mem.Allocator, data: []const u8, directory: usize, base: u32) !GroundResources {
    const section = try ptr(data, directory, base);
    if (section + 0x18 > data.len) return error.SourceShort;
    const across = try readU16(data, section);
    const down = try readU16(data, section + 2);
    const c_count = data[section + 4];
    const d_flags = data[section + 5];
    const pal_count = d_flags & 63;
    if (across == 0 or across > 64 or down == 0 or down > 64 or c_count == 0 or pal_count == 0) {
        return error.InvalidGroundHeader;
    }

    const page_table = try ptr(data, section + 8, base);
    const pal_table = try ptr(data, section + 12, base);
    const sel_table = try ptr(data, section + 16, base);

    const mesh = try groundMesh(allocator, data, directory, base);
    errdefer {
        allocator.free(mesh.vertices);
        allocator.free(mesh.tiles);
    }

    const pages = try allocator.alloc([]u8, c_count);
    @memset(pages, &.{});
    errdefer {
        for (pages) |p| if (p.len > 0) allocator.free(p);
        allocator.free(pages);
    }
    for (pages, 0..) |*pg, i| {
        const poff = try ptr(data, page_table + 4 * i, base);
        const container = try lzss.decodeContainer(allocator, data, poff);
        errdefer allocator.free(container.output);
        if (container.output.len != 16384) return error.InvalidGroundPageSize;
        pg.* = container.output;
    }

    const words_per_pal: usize = if (d_flags & 0xC0 != 0) 32 else 256;
    const palettes = try allocator.alloc(?[256]u16, pal_count);
    errdefer allocator.free(palettes);
    for (palettes, 0..) |*slot, i| {
        const poff = try ptrOpt(data, pal_table + 4 * i, base);
        if (poff) |off| {
            if (off + words_per_pal * 2 > data.len) return error.SourceShort;
            var words: [256]u16 = @splat(0);
            for (0..words_per_pal) |k| {
                words[k] = try readU16(data, off + k * 2);
            }
            slot.* = words;
        } else {
            slot.* = null;
        }
    }

    const selectors = try allocator.alloc([16]u8, c_count);
    errdefer allocator.free(selectors);
    for (selectors, 0..) |*sel, i| {
        const soff = try ptr(data, sel_table + 4 * i, base);
        if (soff + 16 > data.len) return error.SourceShort;
        @memcpy(sel, data[soff .. soff + 16]);
    }

    for (mesh.tiles) |code| {
        const p = code >> 4;
        const t = code & 15;
        if (p >= c_count) return error.TilePageOutOfRange;
        const pid = selectors[p][t];
        if (pid >= pal_count or palettes[pid] == null) return error.TilePaletteMissing;
    }

    return .{
        .section = section,
        .across = across,
        .down = down,
        .pages = pages,
        .palettes = palettes,
        .selectors = selectors,
        .mesh = mesh,
    };
}

/// Build the `world_a` 512x512 cell-arranged terrain texture (`export_battle_trial.ground_tiles`).
pub fn buildWorldAGround(allocator: std.mem.Allocator, data: []const u8, directory: usize, base: u32) !struct { image: area_art.RgbaImage, mesh: GroundMesh } {
    var res = try loadGroundResources(allocator, data, directory, base);
    errdefer res.deinit(allocator);

    const w: u16 = res.across * 32;
    const h: u16 = res.down * 32;
    var img = try area_art.RgbaImage.init(allocator, w, h, .{ 0, 0, 0, 255 });
    errdefer img.deinit(allocator);

    for (res.mesh.tiles, 0..) |code, cell| {
        const page = code >> 4;
        const tile = code & 15;
        const pal = res.palettes[res.selectors[page][tile]].?;
        const dst_bx = (cell % res.across) * 32;
        const dst_by = (cell / res.across) * 32;
        const src_bx = (tile & 3) * 32;
        const src_by = (tile >> 2) * 32;
        const page_bytes = res.pages[page];
        for (0..32) |y| {
            for (0..32) |x| {
                const idx = page_bytes[(src_by + y) * 128 + src_bx + x];
                img.pixels[(dst_by + y) * w + dst_bx + x] = rgb555Opaque(pal[idx]);
            }
        }
    }

    const mesh = res.mesh;
    // Free temporary pages/palettes/selectors while keeping mesh slices for caller
    for (res.pages) |p| allocator.free(p);
    allocator.free(res.pages);
    allocator.free(res.palettes);
    allocator.free(res.selectors);
    return .{ .image = img, .mesh = mesh };
}

/// Build the 512 x max(4, pages)*32 tile-code strip (`export_va2_battle._build_ground`).
pub fn buildStripGround(allocator: std.mem.Allocator, data: []const u8, directory: usize, base: u32) !struct { image: area_art.RgbaImage, mesh: GroundMesh } {
    var res = try loadGroundResources(allocator, data, directory, base);
    errdefer res.deinit(allocator);

    var used_set = std.AutoHashMap(u16, void).init(allocator);
    defer used_set.deinit();
    for (res.mesh.tiles) |t| try used_set.put(t, {});

    const rows: usize = @max(@as(usize, 4), res.pages.len);
    const h: u16 = @intCast(rows * 32);
    var img = try area_art.RgbaImage.init(allocator, 512, h, .{ 0, 0, 0, 255 });
    errdefer img.deinit(allocator);

    for (0..rows * 16) |code_usize| {
        const code: u16 = @intCast(code_usize);
        const page_idx = code >> 4;
        const tile_idx = code & 15;
        if (page_idx >= res.pages.len) continue;
        const pal_idx = res.selectors[page_idx][tile_idx];
        const pal = (if (pal_idx < res.palettes.len) res.palettes[pal_idx] else null) orelse {
            if (!used_set.contains(code)) continue;
            return error.MissingStripTilePalette;
        };
        const dst_x = (code_usize % 16) * 32;
        const dst_y = (code_usize / 16) * 32;
        const src_x = @as(usize, tile_idx & 3) * 32;
        const src_y = @as(usize, tile_idx >> 2) * 32;
        const page_bytes = res.pages[page_idx];
        for (0..32) |y| {
            for (0..32) |x| {
                const pix = page_bytes[(src_y + y) * 128 + src_x + x];
                img.pixels[(dst_y + y) * 512 + dst_x + x] = rgb555Opaque(pal[pix]);
            }
        }
    }

    const mesh = res.mesh;
    for (res.pages) |p| allocator.free(p);
    allocator.free(res.pages);
    allocator.free(res.palettes);
    allocator.free(res.selectors);
    return .{ .image = img, .mesh = mesh };
}

/// Rasterize the 320x240 battle floor matching `battle_mock.render_ground`.
pub fn renderFloor(
    allocator: std.mem.Allocator,
    terrain: area_art.RgbaImage,
    mesh: GroundMesh,
    main_body: []const u8,
    proj_h: f64,
    off_x: f64,
    off_y: f64,
) !area_art.RgbaImage {
    return renderFloorForLayout(allocator, terrain, mesh, main_body, proj_h, off_x, off_y, .reference);
}

pub fn renderFloorForLayout(
    allocator: std.mem.Allocator,
    terrain: area_art.RgbaImage,
    mesh: GroundMesh,
    main_body: []const u8,
    proj_h: f64,
    off_x: f64,
    off_y: f64,
    layout: ps1.MainLayout,
) !area_art.RgbaImage {
    const cam = try battleCameraForLayout(main_body, layout);
    var out = try area_art.RgbaImage.init(allocator, screen_w, screen_h, .{ 0, 0, 0, 255 });
    errdefer out.deinit(allocator);
    const zbuf = try allocator.alloc(f64, @as(usize, screen_w) * screen_h);
    defer allocator.free(zbuf);
    @memset(zbuf, 0.0);

    const ProjPt = struct { x: f64, y: f64, d: f64 };
    const projected = try allocator.alloc(?ProjPt, mesh.vertices.len);
    defer allocator.free(projected);
    for (mesh.vertices, projected) |v, *dst| {
        if (projectPoint(cam.r, cam.tr, v, proj_h, screen_w, screen_h)) |p| {
            dst.* = .{ .x = p.x + off_x, .y = p.y + off_y, .d = p.depth };
        } else {
            dst.* = null;
        }
    }

    const sw: f64 = @floatFromInt(terrain.width);
    const sh: f64 = @floatFromInt(terrain.height);
    const cell_x = sw / @as(f64, @floatFromInt(mesh.across));
    const cell_y = sh / @as(f64, @floatFromInt(mesh.down));
    const sw_i: i64 = @intCast(terrain.width);
    const sh_i: i64 = @intCast(terrain.height);

    const rasterTri = struct {
        fn run(
            out_img: area_art.RgbaImage,
            zb: []f64,
            src_img: area_art.RgbaImage,
            max_u: i64,
            max_v: i64,
            pts: [3]?ProjPt,
            uvs: [3][2]f64,
        ) void {
            var p: [3]ProjPt = undefined;
            for (pts, 0..) |maybe, idx| {
                const q = maybe orelse return;
                if (q.d <= 1.0) return;
                p[idx] = q;
            }
            const min_fx = @min(p[0].x, @min(p[1].x, p[2].x));
            const max_fx = @max(p[0].x, @max(p[1].x, p[2].x));
            const min_fy = @min(p[0].y, @min(p[1].y, p[2].y));
            const max_fy = @max(p[0].y, @max(p[1].y, p[2].y));
            if (max_fx < 0.0 or min_fx >= @as(f64, screen_w) or max_fy < 0.0 or min_fy >= @as(f64, screen_h)) return;
            const minx_i: i64 = @max(@as(i64, 0), @as(i64, @intFromFloat(@floor(@max(min_fx, -1.0)))));
            const maxx_i: i64 = @min(@as(i64, screen_w) - 1, @as(i64, @intFromFloat(@floor(@min(max_fx, @as(f64, screen_w))))) + 1);
            const miny_i: i64 = @max(@as(i64, 0), @as(i64, @intFromFloat(@floor(@max(min_fy, -1.0)))));
            const maxy_i: i64 = @min(@as(i64, screen_h) - 1, @as(i64, @intFromFloat(@floor(@min(max_fy, @as(f64, screen_h))))) + 1);
            if (minx_i > maxx_i or miny_i > maxy_i) return;
            const minx: usize = @intCast(minx_i);
            const maxx: usize = @intCast(maxx_i);
            const miny: usize = @intCast(miny_i);
            const maxy: usize = @intCast(maxy_i);

            const det = (p[1].y - p[2].y) * (p[0].x - p[2].x) + (p[2].x - p[1].x) * (p[0].y - p[2].y);
            if (@abs(det) < 1e-9) return;

            for (miny..maxy + 1) |py| {
                const gy = @as(f64, @floatFromInt(py)) + 0.5;
                for (minx..maxx + 1) |px| {
                    const gx = @as(f64, @floatFromInt(px)) + 0.5;
                    const l0 = ((p[1].y - p[2].y) * (gx - p[2].x) + (p[2].x - p[1].x) * (gy - p[2].y)) / det;
                    const l1 = ((p[2].y - p[0].y) * (gx - p[2].x) + (p[0].x - p[2].x) * (gy - p[2].y)) / det;
                    const l2 = 1.0 - l0 - l1;
                    if (l0 < -1e-6 or l1 < -1e-6 or l2 < -1e-6) continue;

                    const iw = l0 / p[0].d + l1 / p[1].d + l2 / p[2].d;
                    const zidx = py * screen_w + px;
                    if (iw <= zb[zidx]) continue;

                    const u = (l0 * uvs[0][0] / p[0].d + l1 * uvs[1][0] / p[1].d + l2 * uvs[2][0] / p[2].d) / iw;
                    const v = (l0 * uvs[0][1] / p[0].d + l1 * uvs[1][1] / p[1].d + l2 * uvs[2][1] / p[2].d) / iw;
                    if (!std.math.isFinite(u) or !std.math.isFinite(v)) continue;
                    const iu: usize = @intCast(std.math.clamp(@as(i64, @intFromFloat(@trunc(u))), @as(i64, 0), max_u));
                    const iv: usize = @intCast(std.math.clamp(@as(i64, @intFromFloat(@trunc(v))), @as(i64, 0), max_v));

                    const sp = src_img.pixels[iv * src_img.width + iu];
                    out_img.pixels[zidx] = .{ sp[0], sp[1], sp[2], 255 };
                    zb[zidx] = iw;
                }
            }
        }
    };

    const stride: usize = @as(usize, mesh.across) + 1;
    for (0..mesh.down) |row| {
        for (0..mesh.across) |col| {
            const tu0 = @as(f64, @floatFromInt(col)) * cell_x;
            const tv0 = @as(f64, @floatFromInt(row)) * cell_y;
            const tu1 = @as(f64, @floatFromInt(col + 1)) * cell_x;
            const tv1 = @as(f64, @floatFromInt(row + 1)) * cell_y;
            const c00 = projected[row * stride + col];
            const c10 = projected[row * stride + col + 1];
            const c11 = projected[(row + 1) * stride + col + 1];
            const c01 = projected[(row + 1) * stride + col];
            rasterTri.run(out, zbuf, terrain, sw_i - 1, sh_i - 1, .{ c00, c10, c11 }, .{ .{ tu0, tv0 }, .{ tu1, tv0 }, .{ tu1, tv1 } });
            rasterTri.run(out, zbuf, terrain, sw_i - 1, sh_i - 1, .{ c00, c11, c01 }, .{ .{ tu0, tv0 }, .{ tu1, tv1 }, .{ tu0, tv1 } });
        }
    }
    return out;
}

test "camera constants and ground mesh pad math" {
    try std.testing.expectEqual(@as(f64, 1024.0), ground_span);
    try std.testing.expectEqual(@as(f64, 64.0), ground_edge_pad);
}
