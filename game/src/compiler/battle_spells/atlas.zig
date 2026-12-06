//! Assign spell bitmap and entry IDs, then pack their rectangles in export order.
const std = @import("std");
const area_art = @import("../area_art.zig");
const SpellAtlasEntry = @import("packet.zig").SpellAtlasEntry;

pub const SpellAtlasPacker = struct {
    arena: std.mem.Allocator,
    entries: std.MultiArrayList(struct { image: area_art.RgbaImage, placement: SpellAtlasEntry }) = .empty,
    spell_entries: std.AutoHashMapUnmanaged(EntryKey, u16) = .empty,

    const EntryKey = struct { w: u32, h: u32, dx: i32, dy: i32, hash: [32]u8 };

    pub fn addDedupSpellEntry(self: *SpellAtlasPacker, img: area_art.RgbaImage, dx: i32, dy: i32) !u16 {
        var key = EntryKey{ .w = img.width, .h = img.height, .dx = dx, .dy = dy, .hash = undefined };
        std.crypto.hash.sha2.Sha256.hash(std.mem.sliceAsBytes(img.pixels), &key.hash, .{});
        const slot = try self.spell_entries.getOrPut(self.arena, key);
        if (slot.found_existing) return slot.value_ptr.*;
        errdefer _ = self.spell_entries.remove(key);
        slot.value_ptr.* = try self.addRawBitmap(img, dx, dy);
        return slot.value_ptr.*;
    }

    pub fn addRawBitmap(self: *SpellAtlasPacker, img: area_art.RgbaImage, dx: i32, dy: i32) !u16 {
        const id: u16 = @intCast(self.entries.len);
        try self.entries.append(self.arena, .{
            .image = img,
            .placement = .{ .x = 0, .y = 0, .w = img.width, .h = img.height, .dx = dx, .dy = dy },
        });
        return id;
    }

    /// Pack all entry bitmaps into a compacted 4096-wide RGBA atlas matching `_compact_spell_atlas`.
    pub fn packCompactAtlas(self: *SpellAtlasPacker) !area_art.RgbaImage {
        const placements = self.entries.items(.placement);
        const order = try self.arena.alloc(usize, placements.len);
        for (order, 0..) |*dst, i| dst.* = i;
        std.mem.sort(usize, order, placements, struct {
            fn less(ents: []const SpellAtlasEntry, a: usize, b: usize) bool {
                const ea = ents[a];
                const eb = ents[b];
                if (ea.h != eb.h) return ea.h > eb.h;
                if (ea.w != eb.w) return ea.w > eb.w;
                return a < b;
            }
        }.less);

        var shelf = try area_art.ShelfAtlas.init(self.arena, 4096, 4096);
        for (order) |ei| {
            const rect = try shelf.add(self.entries.items(.image)[ei]);
            placements[ei].x = rect.x;
            placements[ei].y = rect.y;
        }
        const cropped = shelf.croppedPixels();
        return .{
            .width = cropped.width,
            .height = cropped.height,
            .pixels = @constCast(cropped.pixels),
        };
    }
};

pub fn cropSubImage(alloc: std.mem.Allocator, src: area_art.RgbaImage, sx: u32, sy: u32, sw: u32, sh: u32) !area_art.RgbaImage {
    const out = try area_art.RgbaImage.init(alloc, sw, sh, .{ 0, 0, 0, 0 });
    for (0..sh) |y| {
        const srow = src.pixels[(sy + @as(u32, @intCast(y))) * src.width + sx ..][0..sw];
        const drow = out.pixels[y * sw ..][0..sw];
        @memcpy(drow, srow);
    }
    return out;
}
