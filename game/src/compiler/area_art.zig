//! Room scenery, map layer, sprite, and field-scenery-model art compiler.
//!
//! Ports `area_scene.py`, `area_tile_materials.py`, `area_animate.py`,
//! `field_scenery.py`, and the rendering/packing primitives of
//! `export_first_room.py`, `export_opening_scene.py`, and
//! `compose_canonical_art.py`.
const std = @import("std");
const collision = @import("field_collision.zig");
const lzss = @import("lzss.zig");
const png = @import("rgba_png.zig");
const region = @import("region.zig");
const vram_mod = @import("psx_vram.zig");

pub const Pixel = png.Pixel;
pub const PsxVram = vram_mod.PsxVram;

const ram_base: u32 = 0x80010000;
const max_map_dim: usize = 256;
const max_contexts: usize = 32;
const max_atlases_per_context: usize = 64;
const atlas_x0: usize = 320;
const atlas_slot_w: usize = 64;
const atlas_slot_h: usize = 128;
const palette_y0: usize = 480;
const npc_clut_x: usize = 256;
const npc_row0: usize = 0x1E0;
pub const ground_depth_origin: i32 = 256;

pub const Rect = struct {
    x: u32,
    y: u32,
    w: u32,
    h: u32,
};

pub const RgbaImage = struct {
    width: u32,
    height: u32,
    pixels: []Pixel,

    pub fn init(allocator: std.mem.Allocator, width: u32, height: u32, fill: Pixel) !RgbaImage {
        const pixels = try allocator.alloc(Pixel, @as(usize, width) * height);
        @memset(pixels, fill);
        return .{ .width = width, .height = height, .pixels = pixels };
    }

    pub fn deinit(self: *RgbaImage, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }

    pub fn paste(self: *RgbaImage, src: RgbaImage, dx: u32, dy: u32) void {
        std.debug.assert(dx + src.width <= self.width and dy + src.height <= self.height);
        for (0..src.height) |y| {
            const dst_row = self.pixels[(@as(usize, dy) + y) * self.width + dx ..][0..src.width];
            const src_row = src.pixels[y * src.width ..][0..src.width];
            @memcpy(dst_row, src_row);
        }
    }

    /// Exact integer Porter-Duff source-over matching Pillow's `Image.alpha_composite`.
    pub fn alphaComposite(self: *RgbaImage, src: RgbaImage, dx: i32, dy: i32) !void {
        if (dx < 0 or dy < 0 or
            @as(u64, @intCast(dx)) + src.width > self.width or
            @as(u64, @intCast(dy)) + src.height > self.height)
        {
            return error.CompositeOutOfBounds;
        }
        const ux: usize = @intCast(dx);
        const uy: usize = @intCast(dy);
        for (0..src.height) |sy| {
            const dst_row = self.pixels[(uy + sy) * self.width + ux ..][0..src.width];
            const src_row = src.pixels[sy * src.width ..][0..src.width];
            for (dst_row, src_row) |*d, s| {
                const sa: u32 = s[3];
                if (sa == 0) continue;
                const da: u32 = d[3];
                if (sa == 255 or da == 0) {
                    d.* = s;
                    continue;
                }
                const blend: u32 = da * (255 - sa);
                const out_a255: u32 = sa * 255 + blend;
                const out_a: u8 = @intCast((out_a255 + 127) / 255);
                const half = out_a255 / 2;
                inline for (0..3) |c| {
                    const tmp: u32 = @as(u32, s[c]) * sa * 255 + @as(u32, d[c]) * blend;
                    d[c] = @intCast((tmp + half) / out_a255);
                }
                d[3] = out_a;
            }
        }
    }
};

pub const ShelfAtlas = struct {
    image: RgbaImage,
    reserved: ?PackRegion = null,
    x: u32 = 0,
    y: u32 = 0,
    row_height: u32 = 0,

    pub fn init(allocator: std.mem.Allocator, width: u32, height: u32) !ShelfAtlas {
        return .{ .image = try RgbaImage.init(allocator, width, height, .{ 0, 0, 0, 0 }) };
    }

    pub fn deinit(self: *ShelfAtlas, allocator: std.mem.Allocator) void {
        self.image.deinit(allocator);
    }

    pub fn add(self: *ShelfAtlas, src: RgbaImage) !Rect {
        if (self.x + src.width > self.image.width) {
            self.x = 0;
            self.y += self.row_height;
            self.row_height = 0;
        }
        if (src.width > self.image.width or self.y + src.height > self.image.height) {
            return error.AtlasCapacityExceeded;
        }
        const rect: Rect = .{ .x = self.x, .y = self.y, .w = src.width, .h = src.height };
        if (self.reserved) |r| {
            if (rect.x < r.x1 and rect.x + rect.w > r.x0 and rect.y < r.y1 and rect.y + rect.h > r.y0)
                return error.OverlappingAtlasRegion;
        }
        self.image.paste(src, self.x, self.y);
        self.x += src.width + 1;
        self.row_height = @max(self.row_height, src.height + 1);
        return rect;
    }

    pub fn croppedPixels(self: *const ShelfAtlas) struct { width: u32, height: u32, pixels: []const Pixel } {
        const h = @max(@as(u32, 1), self.y + self.row_height);
        return .{
            .width = self.image.width,
            .height = h,
            .pixels = self.image.pixels[0 .. @as(usize, self.image.width) * h],
        };
    }
};

pub const PackRegion = struct {
    x0: u32,
    y0: u32,
    x1: u32,
    y1: u32,
};

const PackKey = struct {
    w: u32,
    h: u32,
    digest: [32]u8,
};

pub const RectPacker = struct {
    atlas: *RgbaImage,
    regions: []const PackRegion,
    region_idx: usize = 0,
    x: u32,
    y: u32,
    row_h: u32 = 0,
    cache: std.AutoHashMap(PackKey, Rect),

    pub fn init(allocator: std.mem.Allocator, atlas: *RgbaImage, regions: []const PackRegion) RectPacker {
        return .{
            .atlas = atlas,
            .regions = regions,
            .x = regions[0].x0,
            .y = regions[0].y0,
            .cache = std.AutoHashMap(PackKey, Rect).init(allocator),
        };
    }

    pub fn deinit(self: *RectPacker) void {
        self.cache.deinit();
    }

    pub fn add(self: *RectPacker, src: RgbaImage, dedup: bool) !Rect {
        var key: PackKey = undefined;
        if (dedup) {
            key.w = src.width;
            key.h = src.height;
            std.crypto.hash.sha2.Sha256.hash(std.mem.sliceAsBytes(src.pixels), &key.digest, .{});
            if (self.cache.get(key)) |cached| return cached;
        }
        while (self.region_idx < self.regions.len) {
            const reg = self.regions[self.region_idx];
            if (self.x + src.width > reg.x1) {
                self.x = reg.x0;
                self.y += self.row_h;
                self.row_h = 0;
            }
            if (self.y + src.height <= reg.y1 and self.x + src.width <= reg.x1) {
                const rect: Rect = .{ .x = self.x, .y = self.y, .w = src.width, .h = src.height };
                self.atlas.paste(src, self.x, self.y);
                self.x += src.width + 1;
                self.row_h = @max(self.row_h, src.height + 1);
                if (dedup) try self.cache.put(key, rect);
                return rect;
            }
            self.region_idx += 1;
            if (self.region_idx < self.regions.len) {
                const next = self.regions[self.region_idx];
                self.x = next.x0;
                self.y = next.y0;
                self.row_h = 0;
            }
        }
        return error.CanonicalAtlasExhausted;
    }
};

pub fn rgb555Pixel(word: u16, semi_transparent: bool) Pixel {
    if (word == 0) return .{ 0, 0, 0, 0 };
    const r: u8 = @intCast((word & 0x1F) * 255 / 31);
    const g: u8 = @intCast(((word >> 5) & 0x1F) * 255 / 31);
    const b: u8 = @intCast(((word >> 10) & 0x1F) * 255 / 31);
    const a: u8 = if (semi_transparent and (word & 0x8000 != 0)) 128 else 255;
    return .{ r, g, b, a };
}

fn readU16(data: []const u8, off: usize) !u16 {
    if (off + 2 > data.len) return error.SourceShort;
    return std.mem.readInt(u16, data[off..][0..2], .little);
}

fn readU32(data: []const u8, off: usize) !u32 {
    if (off + 4 > data.len) return error.SourceShort;
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

pub fn ptrAt(data: []const u8, off: usize) ?usize {
    if (off + 4 > data.len) return null;
    const addr = std.mem.readInt(u32, data[off..][0..4], .little);
    if (addr < ram_base) return null;
    const target: usize = @intCast(addr - ram_base);
    if (target >= data.len) return null;
    return target;
}

pub fn sectionOffset(data: []const u8, index: u8) ?usize {
    const root = ptrAt(data, 0) orelse return null;
    const sectab = ptrAt(data, root + 4) orelse return null;
    return ptrAt(data, sectab + 4 * @as(usize, index));
}

pub const RoomRecord = struct {
    index: u8,
    record_off: usize,
    entity_off: ?usize,
    entity_count: u8,
    section: u8,
    flags: u16,
    byte7: u8,
    byte8: u8,
    byte9: u8,
};

pub fn roomRecord(data: []const u8, index: u8) ?RoomRecord {
    const root = ptrAt(data, 0) orelse return null;
    const rtab = ptrAt(data, root + 8) orelse return null;
    const off = rtab + @as(usize, index) * 16;
    if (off + 16 > data.len) return null;
    const sec_idx = data[off + 5];
    const so = sectionOffset(data, sec_idx) orelse return null;
    if (so + 0x28 > data.len) return null;
    const w = std.mem.readInt(u16, data[so..][0..2], .little);
    const h = std.mem.readInt(u16, data[so + 2 ..][0..2], .little);
    if (w == 0 or w > max_map_dim or h == 0 or h > max_map_dim) return null;
    const ent_off = ptrAt(data, off);
    const count = data[off + 4];
    if (count != 0 and ent_off == null) return null;
    return .{
        .index = index,
        .record_off = off,
        .entity_off = ent_off,
        .entity_count = count,
        .section = sec_idx,
        .flags = std.mem.readInt(u16, data[off + 6 ..][0..2], .little),
        .byte7 = data[off + 7],
        .byte8 = data[off + 8],
        .byte9 = data[off + 9],
    };
}

pub const LzssCache = struct {
    allocator: std.mem.Allocator,
    pages: std.AutoHashMap(usize, []u8),

    pub fn init(allocator: std.mem.Allocator) LzssCache {
        return .{ .allocator = allocator, .pages = std.AutoHashMap(usize, []u8).init(allocator) };
    }

    pub fn deinit(self: *LzssCache) void {
        var it = self.pages.valueIterator();
        while (it.next()) |buf| self.allocator.free(buf.*);
        self.pages.deinit();
    }

    pub fn decodePage(self: *LzssCache, data: []const u8, offset: usize) ![]const u8 {
        if (self.pages.get(offset)) |cached| return cached;
        const container = try lzss.decodeContainer(self.allocator, data, offset);
        const decoded = container.output;
        errdefer self.allocator.free(decoded);
        if (decoded.len != 16384) return error.InvalidAtlasPageSize;
        try self.pages.put(offset, decoded);
        return decoded;
    }
};

pub fn atlasSlotGeometry(slot: usize) struct { x: usize, y: usize, fold: usize } {
    const x = atlas_x0 + atlas_slot_w * (5 * (slot / 20) + (slot % 5));
    const y = atlas_slot_h * ((slot % 20) / 5);
    const fold = 128 * (((slot % 20) / 5) % 2);
    return .{ .x = x, .y = y, .fold = fold };
}

pub fn loadSceneMaterials(data: []const u8, sec: usize, cache: *LzssCache) !struct { vram: PsxVram, slot_start: usize } {
    var vram = try PsxVram.init(cache.allocator);
    errdefer vram.deinit(cache.allocator);
    const atlas_base: usize = data[sec + 4];
    const palette_base: usize = data[sec + 5];
    var slot_start: usize = atlas_base;

    const ctx_count = try readU32(data, sec + 0x1C);
    if (ctx_count > 0 and ctx_count <= max_contexts) {
        if (ptrAt(data, sec + 0x20)) |ctx_arr| {
            for (0..ctx_count) |ci| {
                const off = ptrAt(data, ctx_arr + 4 * ci) orelse continue;
                const natlas: usize = data[off + 4];
                const pal_byte = data[off + 5];
                if (natlas > max_atlases_per_context) return error.ImplausibleAtlasCount;
                if (pal_byte & 0xC0 != 0) continue; // 32-colour NPC branch
                slot_start += natlas;
                const npal: usize = pal_byte;
                const atab = ptrAt(data, off + 8);
                const ptab = ptrAt(data, off + 12);
                for (0..natlas) |i| {
                    const bo = if (atab) |t| ptrAt(data, t + 4 * i) else null;
                    if (bo == null) continue;
                    const raw = try cache.decodePage(data, bo.?);
                    const slot = atlas_base + i;
                    const geom = atlasSlotGeometry(slot);
                    try vram.uploadRect(geom.x, geom.y, atlas_slot_w, atlas_slot_h, raw);
                }
                for (0..npal) |i| {
                    const po = if (ptab) |t| ptrAt(data, t + 4 * i) else null;
                    if (po == null) continue;
                    if (po.? + 512 > data.len) return error.SourceShort;
                    const row = palette_y0 + ((palette_base + i) & 0xFF);
                    try vram.uploadRect(0, row, 256, 1, data[po.? .. po.? + 512]);
                }
            }
        }
    }
    return .{ .vram = vram, .slot_start = slot_start };
}

pub fn secondaryTag(byte8: u8) i32 {
    if (byte8 & 0x80 != 0) return 0x100;
    if (byte8 & 0x08 != 0) return 0x1FF;
    return 0x00A;
}

pub fn sceneryTag(order: u8, byte7: u8) i32 {
    if (order == 0) return if (byte7 & 0x8 != 0) 0x1FE else 0x1FF;
    if (order == 1) return 0xFF;
    return order;
}

const MapMaterial = struct {
    atlas: []const u8,
    palette_le: []const u8,
};

fn loadMapMaterials(allocator: std.mem.Allocator, data: []const u8, sec: usize, codes: []const u16, cache: *LzssCache) !std.AutoHashMap(u16, ?MapMaterial) {
    const count: usize = data[sec + 4];
    const pal_count: usize = data[sec + 5];
    const ctab = ptrAt(data, sec + 8) orelse return error.MissingSectionMaterialTables;
    const dtab = ptrAt(data, sec + 0x0C) orelse return error.MissingSectionMaterialTables;
    const etab = ptrAt(data, sec + 0x10) orelse return error.MissingSectionMaterialTables;
    var out = std.AutoHashMap(u16, ?MapMaterial).init(allocator);
    errdefer out.deinit();
    for (codes) |code| {
        const bi = code / 64;
        const si = code % 64;
        if (bi >= count) return error.TileCodeExceedsAtlasTable;
        const bo = ptrAt(data, ctab + 4 * bi) orelse {
            try out.put(code, null);
            continue;
        };
        const raw = try cache.decodePage(data, bo);
        const eo = ptrAt(data, etab + 4 * bi) orelse return error.MissingSectionMaterialTables;
        if (eo + si >= data.len) return error.SourceShort;
        const pi = data[eo + si];
        if (pi >= pal_count) return error.TileSelectsInvalidPalette;
        const po = ptrAt(data, dtab + 4 * @as(usize, pi)) orelse return error.MissingSectionMaterialTables;
        if (po + 512 > data.len) return error.SourceShort;
        try out.put(code, .{ .atlas = raw, .palette_le = data[po .. po + 512] });
    }
    return out;
}

fn mapLayerImage(
    allocator: std.mem.Allocator,
    data: []const u8,
    map_off: usize,
    w: usize,
    h: usize,
    mats: *const std.AutoHashMap(u16, ?MapMaterial),
    semi_transparent: bool,
) !RgbaImage {
    var img = try RgbaImage.init(allocator, @intCast(w * 16), @intCast(h * 16), .{ 0, 0, 0, 0 });
    errdefer img.deinit(allocator);
    const total = w * h;
    for (0..total) |j| {
        const code = try readU16(data, map_off + j * 2);
        const mat_opt = mats.get(code) orelse return error.MissingMapMaterial;
        const mat = mat_opt orelse return error.MissingMapMaterial;
        const si = code % 64;
        const sx = (si % 8) * 16;
        const sy = (si / 8) * 16;
        const tx = (j % w) * 16;
        const ty = (j / w) * 16;
        for (0..16) |y| {
            const src_base = (sy + y) * 128 + sx;
            const dst_row = img.pixels[(ty + y) * img.width + tx ..][0..16];
            for (0..16) |x| {
                const idx = mat.atlas[src_base + x];
                const word = std.mem.readInt(u16, mat.palette_le[@as(usize, idx) * 2 ..][0..2], .little);
                dst_row[x] = rgb555Pixel(word, semi_transparent);
            }
        }
    }
    return img;
}

const DescriptorSheet = struct {
    descriptor: usize,
    sheet_index: u8,
    duration: u8,
    sheet: usize,
    vertices: u8,
    anchor_x: u8,
    anchor_y: u8,
};

pub fn descriptorSheet(data: []const u8, ctx_off: usize, kind: u8, frame: usize) ?DescriptorSheet {
    const dtab = ptrAt(data, ctx_off + 0x14) orelse return null;
    const stab = ptrAt(data, ctx_off + 0x10) orelse return null;
    const desc = ptrAt(data, dtab + 4 * @as(usize, kind)) orelse return null;
    const pair_off = desc + 4 + 2 * frame;
    if (pair_off + 2 > data.len) return null;
    const sheet_index = data[pair_off];
    const duration = data[pair_off + 1];
    const sheet = ptrAt(data, stab + 4 * @as(usize, sheet_index)) orelse return null;
    if (sheet + 8 > data.len) return null;
    return .{
        .descriptor = desc,
        .sheet_index = sheet_index,
        .duration = duration,
        .sheet = sheet,
        .vertices = data[sheet],
        .anchor_x = data[sheet + 4],
        .anchor_y = data[sheet + 5],
    };
}

const AnimEntry = struct {
    kind: u8,
    durations: []u8,
};

fn frameTable(allocator: std.mem.Allocator, data: []const u8, sec: usize) ![]AnimEntry {
    const ctx_count = try readU32(data, sec + 0x1C);
    if (ctx_count == 0 or ctx_count > max_contexts) return &.{};
    const ctx_arr = ptrAt(data, sec + 0x20) orelse return &.{};
    const ctx0 = ptrAt(data, ctx_arr) orelse return &.{};
    const dtab = ptrAt(data, ctx0 + 0x14) orelse return &.{};
    const records = try collision.sceneryRecords(allocator, data, sec);
    defer if (records.len > 0) allocator.free(records);

    var seen_kinds: [256]bool = @splat(false);
    for (records) |rec| seen_kinds[rec.kind] = true;

    var out: std.ArrayList(AnimEntry) = .empty;
    errdefer {
        for (out.items) |item| allocator.free(item.durations);
        out.deinit(allocator);
    }
    for (0..256) |k| {
        if (!seen_kinds[k]) continue;
        const desc = ptrAt(data, dtab + 4 * k) orelse continue;
        if (desc >= data.len) continue;
        const n: usize = data[desc];
        if (n < 2) continue;
        if (desc + 4 + 2 * n > data.len) return error.SourceShort;
        const durations = try allocator.alloc(u8, n);
        for (0..n) |f| {
            durations[f] = @max(@as(u8, 1), data[desc + 5 + 2 * f]);
        }
        try out.append(allocator, .{ .kind = @intCast(k), .durations = durations });
    }
    return out.toOwnedSlice(allocator);
}

const SceneryPrim = struct {
    object: usize,
    kind: u8,
    vertex: usize,
    left: i32,
    top: i32,
    w: u8,
    h: u8,
    tag: i32,
    semi_transparent: bool,
    hflip: bool,
    vflip: bool,
    words: []u16,
};

fn sceneryPrimitives(
    allocator: std.mem.Allocator,
    data: []const u8,
    sec: usize,
    rec: RoomRecord,
    vram: *const PsxVram,
    frame: usize,
    object_records: []const collision.SceneryRecord,
) ![]SceneryPrim {
    const ctx_count = try readU32(data, sec + 0x1C);
    if (ctx_count == 0 or ctx_count > max_contexts) return &.{};
    const ctx_arr = ptrAt(data, sec + 0x20) orelse return &.{};
    const ctx0 = ptrAt(data, ctx_arr) orelse return &.{};
    const atlas_base: usize = data[sec + 4];
    const palette_base: usize = data[sec + 5];

    var prims: std.ArrayList(SceneryPrim) = .empty;
    errdefer {
        for (prims.items) |p| allocator.free(p.words);
        prims.deinit(allocator);
    }

    for (object_records) |s| {
        const info = descriptorSheet(data, ctx0, s.kind, frame) orelse return error.UnresolvedScenery;
        const semi_transparent = (data[info.descriptor + 1] & 4) != 0;
        const tag = sceneryTag(s.order, rec.byte7);
        for (0..info.vertices) |j| {
            const o = info.sheet + 8 + 8 * j;
            if (o + 8 > data.len) return error.SourceShort;
            const vx = data[o];
            const vy = data[o + 1];
            const cell = data[o + 2];
            const uv = data[o + 3];
            const w = data[o + 4];
            const h = data[o + 5];
            const pal = data[o + 6];
            const flags = data[o + 7];
            if (w == 0 or h == 0) continue;
            if (flags & ~@as(u8, 3) != 0) return error.UnsupportedSceneryFlags;
            const slot = atlas_base + cell;
            const geom = atlasSlotGeometry(slot);
            const u: usize = @as(usize, uv & 15) * 8;
            const v: usize = geom.fold + @as(usize, uv >> 4) * 8;
            const clut_row = palette_y0 + ((palette_base + pal) & 0xFF);
            const tp = try vram_mod.texpageEncode(geom.x, 256 * ((slot % 20) / 10), .tp_8bit);
            const words = try allocator.alloc(u16, @as(usize, w) * h);
            errdefer allocator.free(words);
            for (0..h) |dy| {
                for (0..w) |dx| {
                    const idx = vram.sampleTexel(tp, (u + dx) & 255, (v + dy) & 255);
                    words[dy * w + dx] = vram.getWord(idx, clut_row);
                }
            }
            try prims.append(allocator, .{
                .object = s.index,
                .kind = s.kind,
                .vertex = j,
                .left = @as(i32, s.x_half) * 8 + @as(i32, vx) - @as(i32, info.anchor_x),
                .top = @as(i32, s.y_half) * 8 + @as(i32, vy) - @as(i32, info.anchor_y),
                .w = w,
                .h = h,
                .tag = tag,
                .semi_transparent = semi_transparent,
                .hflip = (flags & 2) != 0,
                .vflip = (flags & 1) != 0,
                .words = words,
            });
        }
    }
    return prims.toOwnedSlice(allocator);
}

fn primToTile(allocator: std.mem.Allocator, p: SceneryPrim) !RgbaImage {
    var img = try RgbaImage.init(allocator, p.w, p.h, .{ 0, 0, 0, 0 });
    errdefer img.deinit(allocator);
    for (0..p.h) |y| {
        const sy = if (p.vflip) p.h - 1 - y else y;
        for (0..p.w) |x| {
            const sx = if (p.hflip) p.w - 1 - x else x;
            const word = p.words[sy * p.w + sx];
            img.pixels[y * p.w + x] = rgb555Pixel(word, p.semi_transparent);
        }
    }
    return img;
}

pub const DrawFrame = struct {
    rect: Rect,
    x: i32,
    y: i32,
    ticks: u16,
};

pub const DrawEntry = struct {
    rect: Rect,
    x: i32,
    y: i32,
    depth: i32,
    scenery_object: ?usize = null,
    frames: []const DrawFrame = &.{},
};

const ObjVertexKey = struct {
    object: usize,
    vertex: usize,
};

const KindFrameKey = struct {
    kind: u8,
    frame: usize,
};

pub fn roomDraws(
    allocator: std.mem.Allocator,
    data: []const u8,
    room_index: u8,
    atlas: *ShelfAtlas,
    bind_scenery: bool,
    cache: *LzssCache,
) ![]DrawEntry {
    const rec = roomRecord(data, room_index) orelse return error.MissingRoomRecord;
    const sec = sectionOffset(data, rec.section) orelse return error.MissingSection;
    var mat = try loadSceneMaterials(data, sec, cache);
    defer mat.vram.deinit(cache.allocator);

    const pw: usize = try readU16(data, sec);
    const ph: usize = try readU16(data, sec + 2);
    const pm_off = ptrAt(data, sec + 0x14);
    const comp = sectionOffset(data, rec.byte9);
    var cw: usize = pw;
    var ch: usize = ph;
    const sm_off = ptrAt(data, sec + 0x18);
    if (comp) |comp_sec| {
        if (comp_sec + 4 <= data.len and sm_off != null) {
            const cd_w: usize = try readU16(data, comp_sec);
            const cd_h: usize = try readU16(data, comp_sec + 2);
            if (cd_w >= 1 and cd_w <= max_map_dim and cd_h >= 1 and cd_h <= max_map_dim) {
                const comp_primary = ptrAt(data, comp_sec + 0x14);
                if (comp_primary == sm_off or (comp_primary == null and sm_off.? < comp_sec)) {
                    cw = cd_w;
                    ch = cd_h;
                }
            }
        }
    }

    var code_set = std.AutoHashMap(u16, void).init(allocator);
    defer code_set.deinit();
    var sm_code_set = std.AutoHashMap(u16, void).init(allocator);
    defer sm_code_set.deinit();
    const has_pm = pm_off != null and pm_off.? + pw * ph * 2 <= data.len;
    const has_sm = sm_off != null and sm_off.? + cw * ch * 2 <= data.len;
    if (has_pm) {
        for (0..pw * ph) |j| {
            const c = try readU16(data, pm_off.? + j * 2);
            try code_set.put(c, {});
        }
    }
    if (has_sm) {
        for (0..cw * ch) |j| {
            const c = try readU16(data, sm_off.? + j * 2);
            try sm_code_set.put(c, {});
            try code_set.put(c, {});
        }
    }
    var union_codes: std.ArrayList(u16) = .empty;
    defer union_codes.deinit(allocator);
    var it_u = code_set.keyIterator();
    while (it_u.next()) |k| try union_codes.append(allocator, k.*);
    var mats = try loadMapMaterials(allocator, data, sec, union_codes.items, cache);
    defer mats.deinit();

    var sm_mats_opt: ?std.AutoHashMap(u16, ?MapMaterial) = null;
    defer if (sm_mats_opt) |*m| m.deinit();
    if (has_sm and comp != null and comp.? != sec) {
        var sm_codes: std.ArrayList(u16) = .empty;
        defer sm_codes.deinit(allocator);
        var it_s = sm_code_set.keyIterator();
        while (it_s.next()) |k| try sm_codes.append(allocator, k.*);
        if (loadMapMaterials(allocator, data, comp.?, sm_codes.items, cache)) |loaded| {
            sm_mats_opt = loaded;
        } else |_| {}
    }

    var draws: std.ArrayList(DrawEntry) = .empty;
    errdefer {
        for (draws.items) |d| if (d.frames.len > 0) allocator.free(d.frames);
        draws.deinit(allocator);
    }

    if (has_pm) {
        var layer = try mapLayerImage(allocator, data, pm_off.?, pw, ph, &mats, false);
        defer layer.deinit(allocator);
        const rect = try atlas.add(layer);
        try draws.append(allocator, .{ .rect = rect, .x = 0, .y = 0, .depth = ground_depth_origin - 0x1FE });
    }
    if (has_sm) {
        const sm_mats_ptr = if (sm_mats_opt) |*m| m else &mats;
        var layer = try mapLayerImage(allocator, data, sm_off.?, cw, ch, sm_mats_ptr, true);
        defer layer.deinit(allocator);
        const rect = try atlas.add(layer);
        try draws.append(allocator, .{ .rect = rect, .x = 0, .y = 0, .depth = ground_depth_origin - secondaryTag(rec.byte8) });
    }

    const base_objects = try collision.sceneryRecords(allocator, data, sec);
    defer if (base_objects.len > 0) allocator.free(base_objects);
    const frame0 = try sceneryPrimitives(allocator, data, sec, rec, &mat.vram, 0, base_objects);
    var prims: std.ArrayList(SceneryPrim) = .empty;
    defer {
        for (prims.items) |p| allocator.free(p.words);
        prims.deinit(allocator);
    }
    try prims.appendSlice(allocator, frame0);
    allocator.free(frame0);

    var keys = std.AutoHashMap(ObjVertexKey, void).init(allocator);
    defer keys.deinit();
    for (prims.items) |p| try keys.put(.{ .object = p.object, .vertex = p.vertex }, {});

    const animations = try frameTable(allocator, data, sec);
    defer {
        for (animations) |a| allocator.free(a.durations);
        if (animations.len > 0) allocator.free(animations);
    }
    var anim_map = std.AutoHashMap(u8, []const u8).init(allocator);
    defer anim_map.deinit();
    for (animations) |a| try anim_map.put(a.kind, a.durations);

    var scenery_frames = std.AutoHashMap(KindFrameKey, std.AutoHashMap(ObjVertexKey, SceneryPrim)).init(allocator);
    defer {
        var it_f = scenery_frames.valueIterator();
        while (it_f.next()) |m| {
            var it_p = m.valueIterator();
            while (it_p.next()) |p| allocator.free(p.words);
            m.deinit();
        }
        scenery_frames.deinit();
    }

    for (animations) |anim| {
        var kind_objects: std.ArrayList(collision.SceneryRecord) = .empty;
        defer kind_objects.deinit(allocator);
        for (base_objects) |obj| if (obj.kind == anim.kind) try kind_objects.append(allocator, obj);

        for (0..anim.durations.len) |frame| {
            const kf: KindFrameKey = .{ .kind = anim.kind, .frame = frame };
            const candidates = try sceneryPrimitives(allocator, data, sec, rec, &mat.vram, frame, kind_objects.items);
            defer allocator.free(candidates);
            var f_map = std.AutoHashMap(ObjVertexKey, SceneryPrim).init(allocator);
            errdefer f_map.deinit();
            for (candidates) |cand| {
                try f_map.put(.{ .object = cand.object, .vertex = cand.vertex }, cand);
                const ovk: ObjVertexKey = .{ .object = cand.object, .vertex = cand.vertex };
                if (!keys.contains(ovk)) {
                    const copy_words = try allocator.dupe(u16, cand.words);
                    var copy_prim = cand;
                    copy_prim.words = copy_words;
                    try prims.append(allocator, copy_prim);
                    try keys.put(ovk, {});
                }
            }
            try scenery_frames.put(kf, f_map);
        }
    }

    const SortCtx = struct {
        fn less(_: void, a: SceneryPrim, b: SceneryPrim) bool {
            if (a.tag != b.tag) return a.tag > b.tag;
            if (a.object != b.object) return a.object < b.object;
            return a.vertex < b.vertex;
        }
    };
    std.mem.sort(SceneryPrim, prims.items, {}, SortCtx.less);

    var hidden_rect: ?Rect = null;
    for (prims.items) |p| {
        var tile = try primToTile(allocator, p);
        defer tile.deinit(allocator);
        const rect = try atlas.add(tile);
        var entry: DrawEntry = .{
            .rect = rect,
            .x = p.left,
            .y = p.top,
            .depth = ground_depth_origin - p.tag,
            .scenery_object = if (bind_scenery) p.object else null,
        };
        if (anim_map.get(p.kind)) |durations| {
            const frames = try allocator.alloc(DrawFrame, durations.len);
            errdefer allocator.free(frames);
            for (durations, 0..) |ticks, frame| {
                const f_map = scenery_frames.get(.{ .kind = p.kind, .frame = frame }).?;
                if (f_map.get(.{ .object = p.object, .vertex = p.vertex })) |variant| {
                    if (variant.tag != p.tag) return error.AnimatedSceneryChangesDepth;
                    var vtile = try primToTile(allocator, variant);
                    defer vtile.deinit(allocator);
                    frames[frame] = .{
                        .rect = try atlas.add(vtile),
                        .x = variant.left,
                        .y = variant.top,
                        .ticks = ticks,
                    };
                } else {
                    if (hidden_rect == null) {
                        var empty_tile = try RgbaImage.init(allocator, 1, 1, .{ 0, 0, 0, 0 });
                        defer empty_tile.deinit(allocator);
                        hidden_rect = try atlas.add(empty_tile);
                    }
                    frames[frame] = .{
                        .rect = hidden_rect.?,
                        .x = entry.x,
                        .y = entry.y,
                        .ticks = ticks,
                    };
                }
            }
            entry.frames = frames;
        }
        try draws.append(allocator, entry);
    }

    return draws.toOwnedSlice(allocator);
}

// --- Field scenery model & template binding (field_scenery.py) -----------

pub const SceneryObjectModel = struct {
    x: u16,
    y: u16,
    width_cells: u8,
    height_cells: u8,
    layer: u8,
    collides: bool,
    mask: []const u8,
};

pub const SceneryModel = struct {
    // Required runtime-visible field; no default so compact ZON keeps it.
    schema: []const u8,
    columns: usize,
    rows: usize,
    initial_count: usize,
    terrain: []const u8,
    objects: []const SceneryObjectModel,
};

pub const Relocation = struct {
    index: usize,
    x: u8,
    y: u8,
};

pub fn roomTemplates(allocator: std.mem.Allocator, data: []const u8, room_index: u8) ![]u8 {
    const rec = try region.roomRecord(data, room_index) orelse return error.MissingRoomRecord;
    const entities = try region.roomEntities(allocator, data, rec);
    defer if (entities.len > 0) allocator.free(entities);
    var seen: [256]bool = @splat(false);
    for (entities) |ent| {
        const pc = ent.stream_offsets[2] orelse continue;
        if (ent.flags & 0x10 == 0) continue;
        const rows = try region.decodeStream(allocator, data, pc, 64);
        defer allocator.free(rows);
        for (rows) |row| {
            if (row.op == 0x3E and row.operands.len >= 1) {
                seen[row.operands[0]] = true;
            }
            if (row.op == 0x31 or row.op == 0xFD) break;
        }
    }
    var out: std.ArrayList(u8) = .empty;
    for (0..256) |i| if (seen[i]) try out.append(allocator, @intCast(i));
    return out.toOwnedSlice(allocator);
}

pub fn roomRelocations(allocator: std.mem.Allocator, data: []const u8, room_index: u8) ![]Relocation {
    if (room_index != 5) return &.{};
    const rec = try region.roomRecord(data, room_index) orelse return &.{};
    const entities = try region.roomEntities(allocator, data, rec);
    defer if (entities.len > 0) allocator.free(entities);
    if (entities.len <= 4 or entities[4].stream_offsets[2] != 0x5BEF8) return &.{};
    const expected = [_]u8{ 0x30, 0x40, 0xFE, 0x01, 0x14, 0x02, 0x0F, 0x00, 0x31, 0xFD };
    if (0x5BEF8 + expected.len > data.len or !std.mem.eql(u8, data[0x5BEF8..][0..expected.len], &expected)) {
        return error.AlternateDoorwayInitializerChanged;
    }
    const out = try allocator.alloc(Relocation, 1);
    out[0] = .{ .index = expected[3], .x = expected[4], .y = expected[5] };
    return out;
}

pub fn exportSceneryModel(
    allocator: std.mem.Allocator,
    data: []const u8,
    room_index: u8,
    templates: []const u8,
    relocations: []const Relocation,
) !SceneryModel {
    const rec = roomRecord(data, room_index) orelse return error.MissingRoomRecord;
    const sec = sectionOffset(data, rec.section) orelse return error.MissingSection;
    const base_records = try collision.sceneryRecords(allocator, data, sec);
    defer if (base_records.len > 0) allocator.free(base_records);

    var records: std.ArrayList(collision.SceneryRecord) = .empty;
    defer records.deinit(allocator);
    try records.appendSlice(allocator, base_records);
    const initial_count = base_records.len;

    for (templates) |t| {
        var trec = try collision.sceneryTemplate(data, sec, t);
        trec.index = records.items.len;
        try records.append(allocator, trec);
    }
    for (relocations) |rel| {
        var rrec = records.items[rel.index];
        rrec.index = records.items.len;
        rrec.x_half = rel.x;
        rrec.y_half = rel.y;
        try records.append(allocator, rrec);
    }

    const columns: usize = @as(usize, try readU16(data, sec)) * 2;
    const rows: usize = @as(usize, try readU16(data, sec + 2)) * 2;
    const terrain = try allocator.alloc(u8, columns * rows);
    errdefer allocator.free(terrain);
    const hex = "0123456789abcdef";
    for (0..rows) |y| {
        for (0..columns) |x| {
            terrain[y * columns + x] = if (x < columns - 1 and y < rows - 1)
                hex[@intCast(try collision.terrainQuery(data, sec, x, y))]
            else
                'f';
        }
    }

    const objs = try collision.loadSceneryForRecords(allocator, data, sec, records.items);
    defer if (objs.len > 0) allocator.free(objs);
    const out_objs = try allocator.alloc(SceneryObjectModel, objs.len);
    errdefer allocator.free(out_objs);
    for (objs, out_objs) |obj, *dst| {
        const mask_str = try allocator.alloc(u8, obj.mask.len);
        for (obj.mask, mask_str) |v, *ch| ch.* = '0' + v;
        dst.* = .{
            .x = @as(u16, obj.x_half) * 8,
            .y = @as(u16, obj.y_half) * 8,
            .width_cells = @intCast(obj.width),
            .height_cells = @intCast(obj.height),
            .layer = obj.level,
            .collides = obj.order != 0 and obj.order != 1,
            .mask = mask_str,
        };
    }
    return .{
        .schema = "suikoden-field-scenery/1",
        .columns = columns,
        .rows = rows,
        .initial_count = initial_count,
        .terrain = terrain,
        .objects = out_objs,
    };
}

pub fn bindExistingTemplateDraws(
    allocator: std.mem.Allocator,
    data: []const u8,
    room_index: u8,
    templates: []const u8,
    relocations: []const Relocation,
    draws: *std.ArrayList(DrawEntry),
) !void {
    if (templates.len == 0 and relocations.len == 0) return;
    const rec = roomRecord(data, room_index) orelse return error.MissingRoomRecord;
    const sec = sectionOffset(data, rec.section) orelse return error.MissingSection;
    const static_recs = try collision.sceneryRecords(allocator, data, sec);
    defer if (static_recs.len > 0) allocator.free(static_recs);

    var by_object = std.AutoHashMap(usize, std.ArrayList(usize)).init(allocator);
    defer {
        var it = by_object.valueIterator();
        while (it.next()) |list| list.deinit(allocator);
        by_object.deinit();
    }
    for (draws.items, 0..) |d, di| {
        if (d.scenery_object) |oid| {
            const gop = try by_object.getOrPut(oid);
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            try gop.value_ptr.append(allocator, di);
        }
    }

    var donors = std.AutoHashMap(u8, collision.SceneryRecord).init(allocator);
    defer donors.deinit();
    for (static_recs) |obj| {
        if (by_object.get(obj.index)) |pieces| {
            if (pieces.items.len > 0 and !donors.contains(obj.kind)) {
                try donors.put(obj.kind, obj);
            }
        }
    }

    const Binding = struct { obj: collision.SceneryRecord, donor: ?collision.SceneryRecord };
    var bindings: std.ArrayList(Binding) = .empty;
    defer bindings.deinit(allocator);
    for (templates) |t| {
        const tobj = try collision.sceneryTemplate(data, sec, t);
        try bindings.append(allocator, .{ .obj = tobj, .donor = donors.get(tobj.kind) });
    }
    for (relocations) |rel| {
        const donor = static_recs[rel.index];
        if (!by_object.contains(donor.index)) return error.RelocatedSceneryHasNoSourceDraw;
        var moved = donor;
        moved.x_half = rel.x;
        moved.y_half = rel.y;
        try bindings.append(allocator, .{ .obj = moved, .donor = donor });
    }

    for (bindings.items, static_recs.len..) |b, object_id| {
        if (by_object.contains(object_id)) continue;
        const donor = b.donor orelse continue;
        const dx: i32 = (@as(i32, b.obj.x_half) - @as(i32, donor.x_half)) * 8;
        const dy: i32 = (@as(i32, b.obj.y_half) - @as(i32, donor.y_half)) * 8;
        const depth = ground_depth_origin - sceneryTag(b.obj.order, rec.byte7);
        const piece_indices = by_object.get(donor.index).?.items;
        for (piece_indices) |di| {
            const src = draws.items[di];
            var bound = src;
            bound.x += dx;
            bound.y += dy;
            bound.depth = depth;
            bound.scenery_object = object_id;
            if (src.frames.len > 0) {
                const new_frames = try allocator.alloc(DrawFrame, src.frames.len);
                for (src.frames, new_frames) |f, *nf| {
                    nf.* = f;
                    nf.x += dx;
                    nf.y += dy;
                }
                bound.frames = new_frames;
            }
            try draws.append(allocator, bound);
        }
    }
}

// --- NPCs, Portraits & Hero Clips ----------------------------------------

pub const NpcBinding = struct {
    preserve_anchor: bool = false,
    index: usize,
    cid: u8,
    record: usize,
    context: usize,
    atlas_slot: usize,
    clut_row: usize,
    clut_x: usize,
    palette_count: usize,
};

pub fn loadNpcContexts(
    allocator: std.mem.Allocator,
    data: []const u8,
    sec: usize,
    vram: *PsxVram,
    slot_start: usize,
    cache: *LzssCache,
) ![]NpcBinding {
    const tab = ptrAt(data, sec + 0x34) orelse return &.{};
    const arr = ptrAt(data, sec + 0x20) orelse return &.{};

    // Python's `character_bindings` keys by `cid` (last entry wins), then `load_npc_contexts`
    // iterates the deduplicated bindings in ascending record `index` order.
    const RawBind = struct {
        index: usize,
        cid: u8,
        record: usize,
        context: usize,
    };
    var by_cid: [256]?RawBind = @splat(null);
    for (0..max_contexts) |j| {
        const rp = ptrAt(data, tab + 4 * j) orelse break;
        const word = try readU32(data, rp);
        if (word & 0xFFFFFF00 != 0) break;
        const cid: u8 = @intCast(word & 0xFF);
        const ctx = ptrAt(data, arr + 4 * (j + 1)) orelse break;
        by_cid[cid] = .{ .index = j, .cid = cid, .record = rp, .context = ctx };
    }
    var ordered_buf: [256]RawBind = undefined;
    var ordered_len: usize = 0;
    for (by_cid) |maybe| {
        if (maybe) |rb| {
            ordered_buf[ordered_len] = rb;
            ordered_len += 1;
        }
    }
    const ordered = ordered_buf[0..ordered_len];
    std.mem.sort(RawBind, ordered, {}, struct {
        fn less(_: void, a: RawBind, b: RawBind) bool {
            return a.index < b.index;
        }
    }.less);

    var bindings: std.ArrayList(NpcBinding) = .empty;
    errdefer bindings.deinit(allocator);
    var slot = slot_start;
    var row: usize = npc_row0;

    for (ordered) |rb| {
        const ctx = rb.context;
        if (ctx + 16 > data.len) return error.SourceShort;
        const natlas: usize = data[ctx + 4];
        if (natlas > max_atlases_per_context) return error.ImplausibleNpcAtlasCount;
        const atab = ptrAt(data, ctx + 8);
        const ptab = ptrAt(data, ctx + 12);
        var slot_for: ?usize = null;
        for (0..natlas) |i| {
            const bo = if (atab) |t| ptrAt(data, t + 4 * i) else null;
            if (bo == null) continue;
            const raw = try cache.decodePage(data, bo.?);
            const geom = atlasSlotGeometry(slot);
            try vram.uploadRect(geom.x, geom.y, atlas_slot_w, atlas_slot_h, raw);
            if (slot_for == null) slot_for = slot;
            slot += 1;
        }
        const flags5 = data[ctx + 5];
        const count: usize = flags5 & 0x3F;
        if (count == 0 or count > 32) return error.UnsupportedCharacterPaletteBank;
        const clut_x: usize = if (flags5 & 0xC0 != 0) npc_clut_x else 0;
        var pal_loaded: usize = 0;
        for (0..count) |palette| {
            const po = if (ptab) |t| ptrAt(data, t + 4 * palette) else null;
            if (po == null or po.? + 64 > data.len) {
                if ((flags5 & 0xC0 == 0) and pal_loaded > 0) break;
                return error.MissingCharacterPalette;
            }
            try vram.uploadRect(clut_x, row + palette, 32, 1, data[po.? .. po.? + 64]);
            pal_loaded += 1;
        }
        try bindings.append(allocator, .{
            .index = rb.index,
            .cid = rb.cid,
            .record = rb.record,
            .context = ctx,
            .atlas_slot = slot_for orelse 0,
            .clut_row = row,
            .clut_x = clut_x,
            .palette_count = pal_loaded,
        });
        row += pal_loaded;
    }
    return bindings.toOwnedSlice(allocator);
}

pub const ClipFrame = struct {
    rect: Rect,
    anchor_x: u8,
    anchor_y: u8,
    ticks: u16,
};

pub const Clip = struct {
    direction: ?[]const u8 = null,
    variant: ?u8 = null,
    idle_frame: usize,
    flags: ?u8 = null,
    frames: []const ClipFrame,
};

pub const IdlePose = struct {
    image: RgbaImage,
    anchor_x: u8,
    anchor_y: u8,
    ticks: u16,
};

pub fn renderIdlePose(
    allocator: std.mem.Allocator,
    data: []const u8,
    bind: NpcBinding,
    vram: *const PsxVram,
    variant: u8,
) !?IdlePose {
    const dtab = ptrAt(data, bind.context + 20) orelse return null;
    const desc = ptrAt(data, dtab + @as(usize, variant) * 4) orelse return null;
    if (desc >= data.len) return null;
    const count = data[desc];
    if (count == 0 or count > 64) return null;
    const idle: usize = if (count > 1) 1 else 0;
    return renderNpcFrame(allocator, data, bind, vram, variant, idle);
}

pub fn renderNpcFrame(allocator: std.mem.Allocator, data: []const u8, bind: NpcBinding, vram: *const PsxVram, variant: u8, frame: usize) !?IdlePose {
    const info = descriptorSheet(data, bind.context, variant, frame) orelse return null;
    if (frame >= data[info.descriptor]) return null;
    const sheet = info.sheet;
    var width: usize = data[sheet + 2];
    var height: usize = data[sheet + 3];
    const ax = data[sheet + 4];
    const ay = data[sheet + 5];
    if (bind.preserve_anchor) {
        width = @max(width, ax);
        height = @max(height, ay);
    }
    for (0..info.vertices) |i| {
        const o = sheet + 8 + 8 * i;
        if (o + 8 > data.len) return null;
        width = @max(width, @as(usize, data[o]) + data[o + 4]);
        height = @max(height, @as(usize, data[o + 1]) + data[o + 5]);
    }
    if (width == 0 or width > 128 or height == 0 or height > 128) return null;

    var img = try RgbaImage.init(allocator, @intCast(width), @intCast(height), .{ 0, 0, 0, 0 });
    errdefer img.deinit(allocator);
    for (0..info.vertices) |i| {
        const o = sheet + 8 + 8 * i;
        const px_off = data[o];
        const py_off = data[o + 1];
        const cell = data[o + 2];
        const uv = data[o + 3];
        const w = data[o + 4];
        const h = data[o + 5];
        const palette = data[o + 6];
        const flags = data[o + 7];
        if (palette >= bind.palette_count or flags & ~@as(u8, 3) != 0) {
            img.deinit(allocator);
            return null;
        }
        const slot = bind.atlas_slot + cell;
        const geom = atlasSlotGeometry(slot);
        const u: usize = @as(usize, uv & 15) * 8;
        const v: usize = geom.fold + @as(usize, uv >> 4) * 8;
        const tp = try vram_mod.texpageEncode(geom.x, 256 * ((slot % 20) / 10), .tp_8bit);

        var piece = try RgbaImage.init(allocator, w, h, .{ 0, 0, 0, 0 });
        defer piece.deinit(allocator);
        for (0..h) |py| {
            const dy = if (flags & 1 != 0) h - 1 - py else py;
            for (0..w) |px| {
                const dx = if (flags & 2 != 0) w - 1 - px else px;
                const texel = vram.sampleTexel(tp, (u + px) & 255, (v + py) & 255);
                const word = vram.getWord(bind.clut_x + (texel & 31), bind.clut_row + palette);
                piece.pixels[dy * w + dx] = rgb555Pixel(word, false);
            }
        }
        try img.alphaComposite(piece, px_off, py_off);
    }
    return .{
        .image = img,
        .anchor_x = @min(ax, @as(u8, @intCast(width))),
        .anchor_y = @min(ay, @as(u8, @intCast(height))),
        .ticks = if (info.duration == 0) 256 else info.duration,
    };
}

pub fn characterClips(
    allocator: std.mem.Allocator,
    data: []const u8,
    bind: NpcBinding,
    vram: *const PsxVram,
    atlas: *ShelfAtlas,
) ![]Clip {
    const dtab = ptrAt(data, bind.context + 20) orelse return error.MissingOpeningActorVariant;
    var clips = try allocator.alloc(Clip, 4);
    errdefer allocator.free(clips);
    for (0..4) |variant| {
        const desc = ptrAt(data, dtab + variant * 4) orelse return error.MissingOpeningActorVariant;
        if (desc + 2 > data.len) return error.SourceShort;
        const count: usize = data[desc];
        if (count == 0 or count > 64) return error.InvalidOpeningActorSequence;
        var frames = try allocator.alloc(ClipFrame, count);
        errdefer allocator.free(frames);
        for (0..count) |frame| {
            const info = descriptorSheet(data, bind.context, @intCast(variant), frame) orelse return error.MissingOpeningActorFrame;
            const sheet = info.sheet;
            var width: usize = data[sheet + 2];
            var height: usize = data[sheet + 3];
            const ax = data[sheet + 4];
            const ay = data[sheet + 5];
            for (0..info.vertices) |i| {
                const o = sheet + 8 + 8 * i;
                if (o + 8 > data.len) return error.SourceShort;
                width = @max(width, @as(usize, data[o]) + data[o + 4]);
                height = @max(height, @as(usize, data[o + 1]) + data[o + 5]);
            }
            var img = try RgbaImage.init(allocator, @intCast(width), @intCast(height), .{ 0, 0, 0, 0 });
            defer img.deinit(allocator);
            for (0..info.vertices) |i| {
                const o = sheet + 8 + 8 * i;
                const px_off = data[o];
                const py_off = data[o + 1];
                const cell = data[o + 2];
                const uv = data[o + 3];
                const w = data[o + 4];
                const h = data[o + 5];
                const palette = data[o + 6];
                const flags = data[o + 7];
                if (palette >= bind.palette_count or flags & ~@as(u8, 3) != 0) return error.UnsupportedOpeningActorPiece;
                if (@as(usize, px_off) + w > width or @as(usize, py_off) + h > height) return error.PieceExceedsSheet;
                const slot = bind.atlas_slot + cell;
                const geom = atlasSlotGeometry(slot);
                const u: usize = @as(usize, uv & 15) * 8;
                const v: usize = geom.fold + @as(usize, uv >> 4) * 8;
                const tp = try vram_mod.texpageEncode(geom.x, 256 * ((slot % 20) / 10), .tp_8bit);
                var piece = try RgbaImage.init(allocator, w, h, .{ 0, 0, 0, 0 });
                defer piece.deinit(allocator);
                for (0..h) |py| {
                    const dy = if (flags & 1 != 0) h - 1 - py else py;
                    for (0..w) |px| {
                        const dx = if (flags & 2 != 0) w - 1 - px else px;
                        const texel = vram.sampleTexel(tp, (u + px) & 255, (v + py) & 255);
                        const word = vram.getWord(bind.clut_x + (texel & 31), bind.clut_row + palette);
                        piece.pixels[dy * w + dx] = rgb555Pixel(word, false);
                    }
                }
                try img.alphaComposite(piece, px_off, py_off);
            }
            frames[frame] = .{
                .rect = try atlas.add(img),
                .anchor_x = ax,
                .anchor_y = ay,
                .ticks = if (info.duration == 0) 256 else info.duration,
            };
        }
        clips[variant] = .{
            .variant = @intCast(variant),
            .idle_frame = if (count > 1) 1 else 0,
            .flags = data[desc + 1],
            .frames = frames,
        };
    }
    return clips;
}

pub fn playFieldClips(allocator: std.mem.Allocator, data: []const u8, atlas: anytype) ![4]Clip {
    const sec = try readU32(data, 0x28);
    const e_count = try readU16(data, sec);
    const f_count = try readU16(data, sec + 2);
    const c_count = data[sec + 4];
    const d_flags = data[sec + 5];
    if ((d_flags & 0x3F) != 1) return error.HeroS2RequiresOnePalette;
    if (f_count != 4) return error.HeroS2RequiresFourClips;

    const c_tab = try readU32(data, sec + 8);
    const d_tab = try readU32(data, sec + 12);
    const e_tab = try readU32(data, sec + 16);
    const f_tab = try readU32(data, sec + 20);

    const pal_off = try readU32(data, d_tab);
    if (pal_off + 64 > data.len) return error.SourceShort;
    var palette: [32]u16 = undefined;
    for (&palette, 0..) |*word, i| {
        word.* = std.mem.readInt(u16, data[pal_off + i * 2 ..][0..2], .little);
    }

    const planes = try allocator.alloc([]u8, c_count);
    @memset(planes, &.{});
    defer {
        for (planes) |p| if (p.len > 0) allocator.free(p);
        allocator.free(planes);
    }
    for (planes, 0..) |*plane, i| {
        const blob_off = try readU32(data, c_tab + i * 4);
        const container = try lzss.decodeContainer(allocator, data, blob_off);
        const decoded = container.output;
        if (decoded.len != 16384) {
            allocator.free(decoded);
            return error.InvalidHeroAtlasSize;
        }
        plane.* = decoded;
    }

    const Pose = struct { rect: Rect, anchor_x: u8, anchor_y: u8 };
    const poses = try allocator.alloc(Pose, e_count);
    defer allocator.free(poses);
    for (poses, 0..) |*pose, i| {
        const off = try readU32(data, e_tab + i * 4);
        if (off + 8 > data.len) return error.SourceShort;
        const nv = data[off];
        const w = data[off + 2];
        const h = data[off + 3];
        const ax = data[off + 4];
        const ay = data[off + 5];
        var img = try RgbaImage.init(allocator, w, h, .{ 0, 0, 0, 0 });
        defer img.deinit(allocator);
        for (0..nv) |j| {
            const po = off + 8 + j * 8;
            if (po + 8 > data.len) return error.SourceShort;
            const x_off = data[po];
            const y_off = data[po + 1];
            const slot_delta = data[po + 2];
            const tile = data[po + 3];
            const pw = data[po + 4];
            const ph = data[po + 5];
            const pal_delta = data[po + 6];
            const flags = data[po + 7];
            if (pal_delta != 0 or flags & ~@as(u8, 3) != 0) return error.UnsupportedHeroSprite;
            const ox = @as(usize, tile & 15) * 8;
            const oy = @as(usize, tile >> 4) * 8;
            if (ox + pw > 128 or oy + ph > 128) return error.UnsupportedHeroSprite;
            if (@as(usize, x_off) + pw > w or @as(usize, y_off) + ph > h) return error.HeroPieceExceedsPose;
            const plane = planes[slot_delta];
            var part = try RgbaImage.init(allocator, pw, ph, .{ 0, 0, 0, 0 });
            defer part.deinit(allocator);
            for (0..ph) |py| {
                const dy = if (flags & 1 != 0) ph - 1 - py else py;
                for (0..pw) |px| {
                    const dx = if (flags & 2 != 0) pw - 1 - px else px;
                    const idx = plane[(oy + py) * 128 + ox + px];
                    if (idx >= palette.len) return error.HeroIndexOutsidePalette;
                    part.pixels[dy * pw + dx] = rgb555Pixel(palette[idx], false);
                }
            }
            try img.alphaComposite(part, x_off, y_off);
        }
        const rect = if (@TypeOf(atlas) == *ShelfAtlas) try atlas.add(img) else try atlas.add(img, true);
        pose.* = .{ .rect = rect, .anchor_x = ax, .anchor_y = ay };
    }

    const directions = [4][]const u8{ "down", "up", "left", "right" };
    var clips: [4]Clip = undefined;
    for (0..4) |dir_idx| {
        const off = try readU32(data, f_tab + dir_idx * 4);
        if (off + 4 > data.len) return error.SourceShort;
        const count = data[off];
        const flags = data[off + 1];
        if (flags & ~@as(u8, 3) != 0) return error.UnsupportedFieldClipFlags;
        if (off + 4 + @as(usize, count) * 2 > data.len) return error.SourceShort;
        const frames = try allocator.alloc(ClipFrame, count);
        for (0..count) |k| {
            const pose_idx = data[off + 4 + k * 2];
            const duration = data[off + 5 + k * 2];
            if (pose_idx >= poses.len) return error.InvalidFieldPose;
            const p = poses[pose_idx];
            frames[k] = .{
                .rect = p.rect,
                .anchor_x = p.anchor_x,
                .anchor_y = p.anchor_y,
                .ticks = if (duration == 0) 256 else duration,
            };
        }
        clips[dir_idx] = .{
            .direction = directions[dir_idx],
            .idle_frame = if (count > 1) 1 else 0,
            .flags = if (flags != 3) flags else null,
            .frames = frames,
        };
    }
    return clips;
}

test "alphaComposite matches Pillow integer formula for semi-transparent layers" {
    const allocator = std.testing.allocator;
    var dst = try RgbaImage.init(allocator, 1, 1, .{ 100, 150, 200, 255 });
    defer dst.deinit(allocator);
    var src = try RgbaImage.init(allocator, 1, 1, .{ 200, 50, 100, 128 });
    defer src.deinit(allocator);
    try dst.alphaComposite(src, 0, 0);
    // blend = 255 * 127 = 32385; out_a255 = 128*255 + 32385 = 65025; out_a = 255
    // r: (200*32640 + 100*32385 + 32512) / 65025 = 150
    try std.testing.expectEqual(Pixel{ 150, 100, 150, 255 }, dst.pixels[0]);
}

test "RectPacker deduplicates identical images and advances shelves" {
    const allocator = std.testing.allocator;
    var atlas = try RgbaImage.init(allocator, 16, 16, .{ 0, 0, 0, 0 });
    defer atlas.deinit(allocator);
    var packer = RectPacker.init(allocator, &atlas, &.{.{ .x0 = 0, .y0 = 0, .x1 = 10, .y1 = 16 }});
    defer packer.deinit();

    var tile = try RgbaImage.init(allocator, 4, 4, .{ 255, 0, 0, 255 });
    defer tile.deinit(allocator);
    const r1 = try packer.add(tile, true);
    const r2 = try packer.add(tile, true);
    try std.testing.expectEqual(r1, r2);
    const r3 = try packer.add(tile, false);
    try std.testing.expectEqual(Rect{ .x = 5, .y = 0, .w = 4, .h = 4 }, r3);
    const r4 = try packer.add(tile, false);
    try std.testing.expectEqual(Rect{ .x = 0, .y = 5, .w = 4, .h = 4 }, r4);
}
