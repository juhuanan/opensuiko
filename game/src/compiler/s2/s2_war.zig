//! Suikoden II (`CDROM/290_WAR/WAR_01..16.BIN`) tactical war sprite extractor.
//!
//! All 16 `WAR_01..16.BIN` overlays load at Buffer 1 base `0x8010DC50` and
//! embed 11..12 relocated 32-byte `c/d/e/f` 4bpp tactical unit/effect sprite
//! sections (same container layout as `CDROM/120_PLAY` and `CDROM/260_IKKI`).

const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const rgba_png = @import("compiler_shared").rgba_png;
const s2_area = @import("s2_area.zig");
const s2_duels = @import("s2_duels.zig");
const zon_fmt = @import("compiler_shared").zon_fmt;

pub const Pixel = rgba_png.Pixel;
pub const war_base: u32 = s2_area.buffer1_base;

pub const WarSectionRecord = struct {
    offset: usize,
    pages: u8,
    cluts: u8,
    pieces: usize,
    anims: u16,
};

pub const WarFileRecord = struct {
    path: []const u8,
    sections: []const WarSectionRecord,
    pieces_rendered: usize,
};

pub const WarManifest = struct {
    schema: []const u8 = "suikoden2-war/1",
    origin: []const u8 = "s2-extracted-war-art/1",
    files: usize,
    sections_total: usize,
    pieces_rendered: usize,
    rgba_sha256: []const u8,
    records: []const WarFileRecord,
};

fn entryPathLessThan(_: void, a: catalog.CatalogEntry, b: catalog.CatalogEntry) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

fn blitPixels(dst: []Pixel, dst_w: u32, dst_h: u32, src: []const Pixel, src_w: u32, src_h: u32, ox: u32, oy: u32) void {
    for (0..src_h) |y| {
        const dy = oy + @as(u32, @intCast(y));
        if (dy >= dst_h) continue;
        for (0..src_w) |x| {
            const dx = ox + @as(u32, @intCast(x));
            if (dx >= dst_w) continue;
            const px = src[y * src_w + x];
            if (px[3] != 0) dst[dy * dst_w + dx] = px;
        }
    }
}

pub fn extractToDir(
    io: std.Io,
    gpa: std.mem.Allocator,
    out_arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir: std.Io.Dir,
) !WarManifest {
    var war_entries: std.ArrayList(catalog.CatalogEntry) = .empty;
    defer war_entries.deinit(gpa);
    for (entries) |entry| {
        if (!entry.dir and std.mem.startsWith(u8, entry.path, "CDROM/290_WAR/WAR_") and std.mem.endsWith(u8, entry.path, ".BIN")) {
            try war_entries.append(gpa, entry);
        }
    }
    std.mem.sort(catalog.CatalogEntry, war_entries.items, {}, entryPathLessThan);

    const records = try out_arena.alloc(WarFileRecord, war_entries.items.len);
    var sections_total: usize = 0;
    var pieces_rendered_total: usize = 0;
    var combined = std.crypto.hash.sha2.Sha256.init(.{});

    // Contact sheet of WAR_01.BIN's unit/sprite sections (piece 0 of each section, up to 12 cols x 1 row of 64x64).
    const cell_w: u32 = 64;
    const cell_h: u32 = 64;
    const sheet_cols: u32 = 12;
    const sheet_w: u32 = sheet_cols * cell_w;
    const sheet_h: u32 = cell_h;
    const sheet = try out_arena.alloc(Pixel, @as(usize, sheet_w) * sheet_h);
    @memset(sheet, .{ 22, 26, 36, 255 });

    for (war_entries.items, 0..) |entry, file_idx| {
        var file_arena = std.heap.ArenaAllocator.init(gpa);
        defer file_arena.deinit();
        const fa = file_arena.allocator();

        const data = try image.extract(io, fa, entry.lba, entry.size);
        const offsets = try s2_duels.findSectionOffsets(fa, data, war_base);
        const sec_recs = try out_arena.alloc(WarSectionRecord, offsets.len);
        var file_rendered: usize = 0;

        for (offsets, 0..) |so, si| {
            var sec = try s2_duels.parseRelocatedSection(fa, data, war_base, so);
            defer sec.deinit(fa);
            sections_total += 1;
            sec_recs[si] = .{
                .offset = so,
                .pages = sec.c_count,
                .cluts = sec.d_count,
                .pieces = sec.pieces.len,
                .anims = sec.anim_count,
            };
            for (0..sec.pieces.len) |pi| {
                if (try sec.renderPieceRgba(fa, pi)) |img| {
                    defer fa.free(img.pixels);
                    file_rendered += 1;
                    pieces_rendered_total += 1;
                    var dims: [8]u8 = undefined;
                    std.mem.writeInt(u32, dims[0..4], img.width, .little);
                    std.mem.writeInt(u32, dims[4..8], img.height, .little);
                    combined.update(entry.path);
                    combined.update(&dims);
                    combined.update(std.mem.sliceAsBytes(img.pixels));

                    if (file_idx == 0 and pi == 0 and si < sheet_cols) {
                        const ox: u32 = @as(u32, @intCast(si)) * cell_w + (if (img.width < cell_w) (cell_w - img.width) / 2 else 0);
                        const oy: u32 = if (img.height < cell_h) (cell_h - img.height) else 0;
                        blitPixels(sheet, sheet_w, sheet_h, img.pixels, img.width, img.height, ox, oy);
                    }
                }
            }
        }
        records[file_idx] = .{
            .path = try out_arena.dupe(u8, entry.path),
            .sections = sec_recs,
            .pieces_rendered = file_rendered,
        };
    }

    const rgba_sha = try out_arena.dupe(u8, &std.fmt.bytesToHex(combined.finalResult(), .lower));
    const manifest = WarManifest{
        .files = war_entries.items.len,
        .sections_total = sections_total,
        .pieces_rendered = pieces_rendered_total,
        .rgba_sha256 = rgba_sha,
        .records = records,
    };

    const png = try rgba_png.encode(out_arena, sheet_w, sheet_h, sheet);
    try out_dir.writeFile(io, .{ .sub_path = "war01_units_contact.png", .data = png });
    const zon_bytes = try zon_fmt.stringifyAlloc(out_arena, manifest);
    try out_dir.writeFile(io, .{ .sub_path = "war.zon", .data = zon_bytes });

    return .{
        .files = manifest.files,
        .sections_total = manifest.sections_total,
        .pieces_rendered = manifest.pieces_rendered,
        .rgba_sha256 = rgba_sha,
        .records = &.{},
    };
}

test "war_base matches Buffer 1 0x8010DC50" {
    try std.testing.expectEqual(@as(u32, 0x8010DC50), war_base);
}
