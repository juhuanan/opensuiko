//! Sega Saturn duel fighter & backdrop extractor (`IKKI.BIN`, 3 duels).
//!
//! Hardware-proven from `IKKI.BIN` VFS entries 441..443 (load base 0x0606E000):
//!   - IKKI[0] = `shu_kwanda` (Hero 50 poses vs Kwanda 42 poses), descriptor table +0x1F790
//!   - IKKI[1] = `pahn_teo`   (Pahn 42 poses vs Teo 42 poses),    descriptor table +0x26560
//!   - IKKI[2] = `shu_teo`    (Hero 50 poses vs Teo 42 poses),    descriptor table +0x279BC
//!
//! Each descriptor table holds 5 big-endian SH-2 pointers:
//!   [0]: backdrop LZSS container (8bpp 8x8 tiles)
//!   [1]: backdrop 512-byte 16-bit PNT (256 u16 BE entries, stride 2 = 64 B 8x8 tile)
//!   [2]: backdrop 512-byte 256-color BGR555 palette
//!   [3]: fighter 0 sprite descriptor (same schema as MENTS.BIN battle sprites,
//!        with 0x0606E000-relocated pointers: pose_count, anim_count, pixel_lzss_va,
//!        pixel_uncomp_size, piece_table_va -> pal_va + sequential (w, h) byte pairs)
//!   [4]: fighter 1 sprite descriptor
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const lzss = @import("lzss.zig");
const rgba_png = @import("rgba_png.zig");
const saturn_color = @import("saturn_color.zig");
const saturn_ments = @import("saturn_ments.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("zon_fmt.zig");

pub const overlay_base: u32 = 0x0606E000;
pub const expected_duels: usize = 3;

pub const DuelSpec = struct {
    duel_index: usize,
    id: []const u8,
    fighters: [2][]const u8,
    table_off: usize,
};

pub const duel_specs = [expected_duels]DuelSpec{
    .{ .duel_index = 0, .id = "shu_kwanda", .fighters = .{ "hero", "kwanda" }, .table_off = 0x1F790 },
    .{ .duel_index = 1, .id = "pahn_teo", .fighters = .{ "pahn", "teo" }, .table_off = 0x26560 },
    .{ .duel_index = 2, .id = "shu_teo", .fighters = .{ "hero", "teo" }, .table_off = 0x279BC },
};

fn vaOff(len: usize, va: u32) !usize {
    if (va < overlay_base) return error.InvalidDuelPointer;
    const off: usize = @intCast(va - overlay_base);
    if (off >= len) return error.InvalidDuelPointer;
    return off;
}

pub const ParsedFighter = struct {
    pose_count: u16,
    palette: [32]rgba_png.Pixel,
    pieces: []saturn_ments.BattlePiece,
    pixels: []u8,
};

pub fn parseFighter(allocator: std.mem.Allocator, overlay: []const u8, desc_va: u32) !ParsedFighter {
    const desc_off = try vaOff(overlay.len, desc_va);
    if (desc_off + 24 > overlay.len) return error.InvalidDuelDescriptor;

    const pose_count = std.mem.readInt(u16, overlay[desc_off..][0..2], .big);
    const pix_off = try vaOff(overlay.len, std.mem.readInt(u32, overlay[desc_off + 4 ..][0..4], .big));
    const pix_uncomp = std.mem.readInt(u32, overlay[desc_off + 8 ..][0..4], .big);
    const pt_off = try vaOff(overlay.len, std.mem.readInt(u32, overlay[desc_off + 12 ..][0..4], .big));
    const pal_off = try vaOff(overlay.len, std.mem.readInt(u32, overlay[pt_off..][0..4], .big));
    if (pal_off + 64 > overlay.len) return error.InvalidDuelPalette;

    var palette: [32]rgba_png.Pixel = undefined;
    for (0..32) |i| {
        const word = saturn_color.readBe16(overlay, pal_off + i * 2);
        palette[i] = if (i == 0) .{ 0, 0, 0, 0 } else saturn_color.vdp1Rgba(word);
    }

    const dec = try lzss.decodeContainer(allocator, overlay, pix_off);
    errdefer allocator.free(dec.output);
    if (dec.output.len != pix_uncomp) return error.DuelPixelSizeMismatch;

    var pieces: std.ArrayList(saturn_ments.BattlePiece) = .empty;
    errdefer pieces.deinit(allocator);
    var cursor: usize = 0;
    var pair_off: usize = pt_off + 4;
    while (cursor < pix_uncomp and pair_off + 2 <= overlay.len) : (pair_off += 2) {
        const w: u16 = overlay[pair_off];
        const h: u16 = overlay[pair_off + 1];
        if (w == 0 or h == 0) break;
        const bytes = @as(usize, w) * @as(usize, h);
        if (cursor + bytes > pix_uncomp) return error.DuelPieceOverflow;
        try pieces.append(allocator, .{ .width = w, .height = h, .pixel_offset = cursor });
        cursor += bytes;
    }
    if (cursor != pix_uncomp) return error.DuelPieceCoverageMismatch;

    return .{
        .pose_count = pose_count,
        .palette = palette,
        .pieces = try pieces.toOwnedSlice(allocator),
        .pixels = dec.output,
    };
}

/// Decode a duel backdrop (`bg_lzss` + `bg_pnt` + `bg_pal`).
/// The decoded bank holds 65,536 bytes (256x256 8bpp tiles / 32x32 8x8 tiles
/// or 16x16 16x16 cells). We infer exact tile grid dimensions from the decoded
/// byte count and PNT stride (`2` = 64 B 8x8 tiles -> 32x16 / 16x16).
pub fn decodeBackdrop(
    allocator: std.mem.Allocator,
    overlay: []const u8,
    bg_lzss_va: u32,
    bg_pnt_va: u32,
    bg_pal_va: u32,
) !struct { width: u32, height: u32, decoded_bytes: usize, png: []u8 } {
    const lz_off = try vaOff(overlay.len, bg_lzss_va);
    const pnt_off = try vaOff(overlay.len, bg_pnt_va);
    const pal_off = try vaOff(overlay.len, bg_pal_va);
    if (pnt_off + 512 > overlay.len or pal_off + 512 > overlay.len) return error.InvalidDuelBackdrop;

    const dec = try lzss.decodeContainer(allocator, overlay, lz_off);
    defer allocator.free(dec.output);
    const palette = saturn_color.decodePalette256(overlay[pal_off..][0..512], false);

    // Each of the 256 PNT entries addresses an 8x8 tile at `(entry & 0x7FFF) * 32`
    // (64 B per 8x8 tile -> 16,384 B for 256 tiles) or a 16x16 cell (65,536 B).
    if (dec.output.len >= 65536) {
        // 32x8 grid of VDP2 2x2 (16x16 px) 8bpp cells = 512x128 panoramic sky.
        const tw: usize = 32;
        const th: usize = 8;
        const w: u32 = tw * 16;
        const h: u32 = th * 16;
        const canvas = try allocator.alloc(rgba_png.Pixel, @as(usize, w) * h);
        defer allocator.free(canvas);
        for (0..th) |ty| {
            for (0..tw) |tx| {
                const cell = dec.output[(ty * tw + tx) * 256 ..][0..256];
                for (0..4) |sub| {
                    const sx: usize = (sub & 1) * 8;
                    const sy: usize = (sub >> 1) * 8;
                    const sub_tile = cell[sub * 64 ..][0..64];
                    for (0..8) |py| {
                        const row = (ty * 16 + sy + py) * w + tx * 16 + sx;
                        for (0..8) |px| canvas[row + px] = palette[sub_tile[py * 8 + px]];
                    }
                }
            }
        }
        return .{ .width = w, .height = h, .decoded_bytes = dec.output.len, .png = try rgba_png.encode(allocator, w, h, canvas) };
    }

    // 16x16 tiles of 8x8 (128x128) addressed via bg_pnt
    const tw: usize = 16;
    const th: usize = 16;
    const w: u32 = tw * 8;
    const h: u32 = th * 8;
    const canvas = try allocator.alloc(rgba_png.Pixel, @as(usize, w) * h);
    defer allocator.free(canvas);
    @memset(canvas, .{ 0, 0, 0, 255 });
    for (0..th) |ty| {
        for (0..tw) |tx| {
            const pnt = saturn_color.readBe16(overlay, pnt_off + (ty * tw + tx) * 2);
            const tile_off: usize = @as(usize, pnt & 0x7FFF) * 32;
            if (tile_off + 64 > dec.output.len) continue;
            const tile = dec.output[tile_off..][0..64];
            for (0..8) |py| {
                const row = (ty * 8 + py) * w + tx * 8;
                for (0..8) |px| canvas[row + px] = palette[tile[py * 8 + px]];
            }
        }
    }
    return .{ .width = w, .height = h, .decoded_bytes = dec.output.len, .png = try rgba_png.encode(allocator, w, h, canvas) };
}

pub const ExportedDuel = struct {
    id: []const u8,
    fighter0_pieces: usize,
    fighter1_pieces: usize,
    backdrop_width: u32,
    backdrop_height: u32,
    backdrop_decoded_bytes: usize,
};

pub fn exportAll(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    vfs: []const saturn_vfs.Entry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) ![]ExportedDuel {
    const ikki_entries = saturn_vfs.sliceForContainer(vfs, "IKKI.BIN");
    if (ikki_entries.len != expected_duels) return error.UnexpectedDuelCount;

    const results = try allocator.alloc(ExportedDuel, expected_duels);
    errdefer allocator.free(results);

    const ManifestFighter = struct {
        id: []const u8,
        pose_count: u16,
        piece_count: usize,
        width: u32,
        height: u32,
        file: []const u8,
        png_sha256: []const u8,
    };
    const ManifestDuel = struct {
        id: []const u8,
        vfs_id: u16,
        backdrop_file: []const u8,
        backdrop_width: u32,
        backdrop_height: u32,
        backdrop_decoded_bytes: usize,
        backdrop_sha256: []const u8,
        fighters: [2]ManifestFighter,
    };
    const Manifest = struct {
        schema: []const u8,
        art_origin: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        duels: []const ManifestDuel,
    };

    const mduels = try allocator.alloc(ManifestDuel, expected_duels);

    for (duel_specs, 0..) |spec, i| {
        const ovl = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, ikki_entries[spec.duel_index]);
        defer allocator.free(ovl);

        const bg_lzss_va = std.mem.readInt(u32, ovl[spec.table_off..][0..4], .big);
        const bg_pnt_va = std.mem.readInt(u32, ovl[spec.table_off + 4 ..][0..4], .big);
        const bg_pal_va = std.mem.readInt(u32, ovl[spec.table_off + 8 ..][0..4], .big);
        const f0_va = std.mem.readInt(u32, ovl[spec.table_off + 12 ..][0..4], .big);
        const f1_va = std.mem.readInt(u32, ovl[spec.table_off + 16 ..][0..4], .big);

        const bg = try decodeBackdrop(allocator, ovl, bg_lzss_va, bg_pnt_va, bg_pal_va);
        defer allocator.free(bg.png);
        const bg_name = try std.fmt.allocPrint(allocator, "{s}_backdrop.png", .{spec.id});
        try out_dir.writeFile(io, .{ .sub_path = bg_name, .data = bg.png });
        const bg_sha = try allocator.dupe(u8, &catalog.sha256Hex(bg.png));

        var mfighters: [2]ManifestFighter = undefined;
        var f_piece_counts: [2]usize = .{ 0, 0 };
        for ([2]u32{ f0_va, f1_va }, 0..) |f_va, side| {
            const parsed = try parseFighter(allocator, ovl, f_va);
            defer {
                allocator.free(parsed.pieces);
                allocator.free(parsed.pixels);
            }
            const strip = try saturn_ments.renderBattleStrip(allocator, parsed.pieces, parsed.pixels, &parsed.palette);
            defer allocator.free(strip.png);
            const fname = try std.fmt.allocPrint(allocator, "{s}_{s}.png", .{ spec.id, spec.fighters[side] });
            try out_dir.writeFile(io, .{ .sub_path = fname, .data = strip.png });
            const fsha = try allocator.dupe(u8, &catalog.sha256Hex(strip.png));
            f_piece_counts[side] = parsed.pieces.len;
            mfighters[side] = .{
                .id = spec.fighters[side],
                .pose_count = parsed.pose_count,
                .piece_count = parsed.pieces.len,
                .width = strip.width,
                .height = strip.height,
                .file = fname,
                .png_sha256 = fsha,
            };
        }

        mduels[i] = .{
            .id = spec.id,
            .vfs_id = ikki_entries[spec.duel_index].id,
            .backdrop_file = bg_name,
            .backdrop_width = bg.width,
            .backdrop_height = bg.height,
            .backdrop_decoded_bytes = bg.decoded_bytes,
            .backdrop_sha256 = bg_sha,
            .fighters = mfighters,
        };
        results[i] = .{
            .id = spec.id,
            .fighter0_pieces = f_piece_counts[0],
            .fighter1_pieces = f_piece_counts[1],
            .backdrop_width = bg.width,
            .backdrop_height = bg.height,
            .backdrop_decoded_bytes = bg.decoded_bytes,
        };
    }

    const manifest_bytes = try zon.stringifyAlloc(allocator, Manifest{
        .schema = "suikoden-saturn-duels/1",
        .art_origin = "saturn-extracted-duel-art/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .duels = mduels,
    });
    defer allocator.free(manifest_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "duels.zon", .data = manifest_bytes });

    return results;
}

test "vaOff rejects pointers below overlay_base or beyond length" {
    try std.testing.expectEqual(@as(usize, 0x100), try vaOff(0x200, overlay_base + 0x100));
    try std.testing.expectError(error.InvalidDuelPointer, vaOff(0x200, overlay_base - 4));
    try std.testing.expectError(error.InvalidDuelPointer, vaOff(0x200, overlay_base + 0x200));
}
