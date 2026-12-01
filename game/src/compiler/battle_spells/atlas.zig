//! Assign spell bitmap and entry IDs, then pack their rectangles in export order.
const std = @import("std");
const area_art = @import("../area_art.zig");
const spell_resources = @import("../spell_resources.zig");

const EntryRecord = struct {
    bitmap: usize,
    dx: i32,
    dy: i32,
    w: u32,
    h: u32,
    x: u32 = 0,
    y: u32 = 0,
};

pub const SpellAtlasPacker = struct {
    arena: std.mem.Allocator,
    images: std.ArrayList(area_art.RgbaImage) = .empty,
    entries: std.ArrayList(EntryRecord) = .empty,
    bitmap_by_hash: std.AutoHashMap(BitmapKey, usize),
    entry_by_geom: std.AutoHashMap(EntryGeom, u16),

    const BitmapKey = struct {
        w: u32,
        h: u32,
        hash: [32]u8,
    };

    const EntryGeom = struct {
        bitmap: usize,
        dx: i32,
        dy: i32,
    };

    pub fn init(arena: std.mem.Allocator) SpellAtlasPacker {
        return .{
            .arena = arena,
            .bitmap_by_hash = std.AutoHashMap(BitmapKey, usize).init(arena),
            .entry_by_geom = std.AutoHashMap(EntryGeom, u16).init(arena),
        };
    }

    fn hashRgba(img: area_art.RgbaImage) BitmapKey {
        var h: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(std.mem.sliceAsBytes(img.pixels), &h, .{});
        return .{ .w = img.width, .h = img.height, .hash = h };
    }

    pub fn addDedupSpellEntry(self: *SpellAtlasPacker, img: area_art.RgbaImage, dx: i32, dy: i32) !u16 {
        const key = hashRgba(img);
        const bmp = if (self.bitmap_by_hash.get(key)) |existing|
            existing
        else blk: {
            const idx = self.images.items.len;
            try self.images.append(self.arena, img);
            try self.bitmap_by_hash.put(key, idx);
            break :blk idx;
        };
        const geom = EntryGeom{ .bitmap = bmp, .dx = dx, .dy = dy };
        if (self.entry_by_geom.get(geom)) |eid| return eid;
        const eid: u16 = @intCast(self.entries.items.len);
        try self.entries.append(self.arena, .{
            .bitmap = bmp,
            .dx = dx,
            .dy = dy,
            .w = img.width,
            .h = img.height,
        });
        try self.entry_by_geom.put(geom, eid);
        return eid;
    }

    pub fn addRawBitmap(self: *SpellAtlasPacker, img: area_art.RgbaImage, dx: i32, dy: i32) !u16 {
        const bmp = self.images.items.len;
        try self.images.append(self.arena, img);
        const eid: u16 = @intCast(self.entries.items.len);
        try self.entries.append(self.arena, .{
            .bitmap = bmp,
            .dx = dx,
            .dy = dy,
            .w = img.width,
            .h = img.height,
        });
        return eid;
    }

    /// Pack all entry bitmaps into a compacted 4096-wide RGBA atlas matching `_compact_spell_atlas`.
    pub fn packCompactAtlas(self: *SpellAtlasPacker) !area_art.RgbaImage {
        const count = self.entries.items.len;
        const order = try self.arena.alloc(usize, count);
        for (order, 0..) |*dst, i| dst.* = i;
        std.mem.sort(usize, order, self.entries.items, struct {
            fn less(ents: []const EntryRecord, a: usize, b: usize) bool {
                const ea = ents[a];
                const eb = ents[b];
                if (ea.h != eb.h) return ea.h > eb.h;
                if (ea.w != eb.w) return ea.w > eb.w;
                return a < b;
            }
        }.less);

        var shelf = try area_art.ShelfAtlas.init(self.arena, 4096, 4096);
        for (order) |ei| {
            var e = &self.entries.items[ei];
            const img = self.images.items[e.bitmap];
            const rect = try shelf.add(img);
            e.x = rect.x;
            e.y = rect.y;
        }
        const cropped = shelf.croppedPixels();
        return .{
            .width = cropped.width,
            .height = cropped.height,
            .pixels = @constCast(cropped.pixels),
        };
    }
};

pub fn imgFromSpellCrop(alloc: std.mem.Allocator, simg: spell_resources.Image) !area_art.RgbaImage {
    const out = try area_art.RgbaImage.init(alloc, @intCast(simg.width), @intCast(simg.height), .{ 0, 0, 0, 0 });
    @memcpy(out.pixels, simg.pixels);
    return out;
}

pub fn cropSubImage(alloc: std.mem.Allocator, src: area_art.RgbaImage, sx: u32, sy: u32, sw: u32, sh: u32) !area_art.RgbaImage {
    const out = try area_art.RgbaImage.init(alloc, sw, sh, .{ 0, 0, 0, 0 });
    for (0..sh) |y| {
        const srow = src.pixels[(sy + @as(u32, @intCast(y))) * src.width + sx ..][0..sw];
        const drow = out.pixels[y * sw ..][0..sw];
        @memcpy(drow, srow);
    }
    return out;
}
