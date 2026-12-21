//! Sega Saturn playable character sprite extractor (`MENTS.BIN`, 78 entries).
//!
//! Each of the 78 VFS entries in `MENTS.BIN` carries the exact PS1 `04_PLAY`
//! character ID at byte 0 (`cid`), followed by:
//!   +0x000: cid (u8) + compact Japanese name (0x0F-terminated)
//!   +0x020: battle_script_table_off (u32 BE)
//!   +0x024: battle_sprite_hdr_off   (u32 BE)
//!   +0x028: field_sprite_hdr_off    (u32 BE)
//!   +0x02C: face_portrait_lzss_off  (u32 BE) -> 56x64 8bpp LZSS portrait
//!   +0x030: battle_palette          (32 x u16 BE VDP1 BGR555, 64 bytes)
//!
//! Battle sprite section (`battle_sprite_hdr_off`):
//!   +0x00: pose_count (u16 BE)
//!   +0x02: anim_count (u16 BE)
//!   +0x04: pixel_lzss_off (u32 BE) -> LZSS container decoding to `pixel_uncomp_size`
//!   +0x08: pixel_uncomp_size (u32 BE)
//!   +0x0C: piece_table_off (u32 BE): +0 palette_off (u32 BE), +4 sequential `(w, h)` u8 pairs
//!   +0x10: pose_ptr_table_off (u32 BE): `pose_count` x u32 BE offsets to pose records
//!   +0x14: anim_ptr_table_off (u32 BE)
//!
//! Field sprite section (`field_sprite_hdr_off`):
//!   +0x00: frame_table_off (u32 BE) -> count (u16 BE), count x u16 flags, count x 16-byte frame descriptors
//!          Frame descriptor: { offset_div8: u16 BE, pad: u16, w: u16 BE, h: u16 BE, pad2: u16, flags: u16 BE (0x10=flipX), ax: i16 BE, ay: i16 BE }
//!   +0x04: anim_table_off (u32 BE)
//!   +0x08: pixel_lzss_off (u32 BE) -> LZSS container of 8bpp linear frames
//!   Palette: shared 256-color field character palette `VIL_PAL.BIN[2]` (VFS ID 81, uploaded to CRAM 0x25F00000 at boot 0x060076D4, matching `field_hdr+0x10 == 0x25F00000`).
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const lzss = @import("compiler_shared").lzss;
const rgba_png = @import("compiler_shared").rgba_png;
const saturn_color = @import("saturn_color.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const expected_count: usize = 78;
pub const field_palette_vil_index: usize = 2;

pub const BattlePiece = struct {
    width: u16,
    height: u16,
    pixel_offset: usize,
};

pub const FieldFrame = struct {
    pixel_offset: usize,
    width: u16,
    height: u16,
    flip_x: bool,
    anchor_x: i16,
    anchor_y: i16,
};

pub const ParsedCharacter = struct {
    index: u16,
    source_character_id: u8,
    battle_palette: [32]rgba_png.Pixel,
    battle_pieces: []BattlePiece,
    battle_pixels: []u8,
    field_frames: []FieldFrame,
    field_pixels: []u8,
};

pub fn parseCharacter(allocator: std.mem.Allocator, index: u16, data: []const u8) !ParsedCharacter {
    if (data.len < 0x74) return error.TruncatedMentsEntry;
    const cid = data[0];
    const bh = std.mem.readInt(u32, data[0x24..0x28], .big);
    const fh = std.mem.readInt(u32, data[0x28..0x2C], .big);
    if (bh + 24 > data.len or fh + 12 > data.len) return error.InvalidMentsHeader;

    const pix_off = std.mem.readInt(u32, data[bh + 4 ..][0..4], .big);
    const pix_uncomp = std.mem.readInt(u32, data[bh + 8 ..][0..4], .big);
    const piece_tbl_off = std.mem.readInt(u32, data[bh + 12 ..][0..4], .big);
    const pose_ptr_off = std.mem.readInt(u32, data[bh + 16 ..][0..4], .big);
    if (piece_tbl_off + 4 > data.len or pose_ptr_off > data.len) return error.InvalidMentsHeader;

    const pal_off = std.mem.readInt(u32, data[piece_tbl_off..][0..4], .big);
    if (pal_off + 64 > data.len) return error.InvalidMentsPalette;
    var battle_palette: [32]rgba_png.Pixel = undefined;
    for (0..32) |i| {
        const word = saturn_color.readBe16(data, pal_off + i * 2);
        battle_palette[i] = if (i == 0) .{ 0, 0, 0, 0 } else saturn_color.vdp1Rgba(word);
    }

    const battle_dec = try lzss.decodeContainer(allocator, data, pix_off);
    errdefer allocator.free(battle_dec.output);
    if (battle_dec.output.len != pix_uncomp) return error.BattlePixelSizeMismatch;

    // Parse sequential `(w, h)` byte pairs starting at `piece_tbl_off + 4`
    // until accumulated pixel bytes match `pix_uncomp`.
    var pieces: std.ArrayList(BattlePiece) = .empty;
    errdefer pieces.deinit(allocator);
    var cursor: usize = 0;
    var pair_off: usize = piece_tbl_off + 4;
    while (cursor < pix_uncomp and pair_off + 2 <= data.len) : (pair_off += 2) {
        const w: u16 = data[pair_off];
        const h: u16 = data[pair_off + 1];
        if (w == 0 or h == 0) break;
        const bytes = @as(usize, w) * @as(usize, h);
        if (cursor + bytes > pix_uncomp) return error.BattlePieceOverflow;
        try pieces.append(allocator, .{ .width = w, .height = h, .pixel_offset = cursor });
        cursor += bytes;
    }
    if (cursor != pix_uncomp) return error.BattlePieceCoverageMismatch;

    // Parse field walking frames.
    const f_frame_off = std.mem.readInt(u32, data[fh..][0..4], .big);
    const f_pix_off = std.mem.readInt(u32, data[fh + 8 ..][0..4], .big);
    if (f_frame_off + 2 > data.len) return error.InvalidMentsFieldHeader;

    const field_dec = try lzss.decodeContainer(allocator, data, f_pix_off);
    errdefer allocator.free(field_dec.output);

    const frame_count: usize = saturn_color.readBe16(data, f_frame_off);
    const desc_start = f_frame_off + 2 + frame_count * 2;
    if (desc_start + frame_count * 16 > data.len) return error.InvalidMentsFieldTable;

    const field_frames = try allocator.alloc(FieldFrame, frame_count);
    errdefer allocator.free(field_frames);
    for (0..frame_count) |fi| {
        const rec = data[desc_start + fi * 16 ..][0..16];
        const off_div8: usize = saturn_color.readBe16(rec, 0);
        const w = saturn_color.readBe16(rec, 4);
        const h = saturn_color.readBe16(rec, 6);
        const flags = saturn_color.readBe16(rec, 10);
        const ax = std.mem.readInt(i16, rec[12..14], .big);
        const ay = std.mem.readInt(i16, rec[14..16], .big);
        const px_off = off_div8 * 8;
        if (px_off + @as(usize, w) * @as(usize, h) > field_dec.output.len) return error.FieldFrameOutOfBounds;
        field_frames[fi] = .{
            .pixel_offset = px_off,
            .width = w,
            .height = h,
            .flip_x = (flags & 0x10) != 0,
            .anchor_x = ax,
            .anchor_y = ay,
        };
    }

    return .{
        .index = index,
        .source_character_id = cid,
        .battle_palette = battle_palette,
        .battle_pieces = try pieces.toOwnedSlice(allocator),
        .battle_pixels = battle_dec.output,
        .field_frames = field_frames,
        .field_pixels = field_dec.output,
    };
}

/// Render a horizontal strip PNG of all battle pieces for one character.
pub fn renderBattleStrip(
    allocator: std.mem.Allocator,
    pieces: []const BattlePiece,
    pixels: []const u8,
    palette: *const [32]rgba_png.Pixel,
) !struct { width: u32, height: u32, png: []u8 } {
    var total_w: u32 = 0;
    var max_h: u32 = 1;
    for (pieces) |p| {
        total_w += p.width;
        if (p.height > max_h) max_h = p.height;
    }
    if (total_w == 0) return error.EmptyBattleSprite;

    const canvas = try allocator.alloc(rgba_png.Pixel, @as(usize, total_w) * max_h);
    defer allocator.free(canvas);
    @memset(canvas, .{ 0, 0, 0, 0 });

    var x_off: usize = 0;
    for (pieces) |p| {
        const y_base: usize = max_h - p.height; // bottom-align feet
        for (0..p.height) |y| {
            const src_row = pixels[p.pixel_offset + y * p.width ..][0..p.width];
            const dst_row = canvas[(y_base + y) * total_w + x_off ..][0..p.width];
            for (src_row, dst_row) |idx, *dst| {
                if (idx >= 32) return error.BattlePixelIndexOutOfRange;
                dst.* = palette[idx];
            }
        }
        x_off += p.width;
    }

    const png = try rgba_png.encode(allocator, total_w, max_h, canvas);
    return .{ .width = total_w, .height = max_h, .png = png };
}

/// Render a horizontal strip PNG of all field walking frames for one character.
pub fn renderFieldStrip(
    allocator: std.mem.Allocator,
    frames: []const FieldFrame,
    pixels: []const u8,
    palette: *const [256]rgba_png.Pixel,
) !struct { width: u32, height: u32, png: []u8 } {
    var total_w: u32 = 0;
    var max_h: u32 = 1;
    for (frames) |f| {
        total_w += f.width;
        if (f.height > max_h) max_h = f.height;
    }
    if (total_w == 0) return error.EmptyFieldSprite;

    const canvas = try allocator.alloc(rgba_png.Pixel, @as(usize, total_w) * max_h);
    defer allocator.free(canvas);
    @memset(canvas, .{ 0, 0, 0, 0 });

    var x_off: usize = 0;
    for (frames) |f| {
        const y_base: usize = max_h - f.height;
        for (0..f.height) |y| {
            const src_row = pixels[f.pixel_offset + y * f.width ..][0..f.width];
            const dst_row = canvas[(y_base + y) * total_w + x_off ..][0..f.width];
            for (0..f.width) |x| {
                const sx = if (f.flip_x) (f.width - 1 - x) else x;
                dst_row[x] = palette[src_row[sx]];
            }
        }
        x_off += f.width;
    }

    const png = try rgba_png.encode(allocator, total_w, max_h, canvas);
    return .{ .width = total_w, .height = max_h, .png = png };
}

pub const ExportSummary = struct {
    character_count: usize,
    total_battle_pieces: usize,
    total_field_frames: usize,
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
) !ExportSummary {
    const vil_entries = saturn_vfs.sliceForContainer(vfs, "VIL_PAL.BIN");
    if (field_palette_vil_index >= vil_entries.len) return error.MissingFieldPalette;
    const field_pal_bytes = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, vil_entries[field_palette_vil_index]);
    defer allocator.free(field_pal_bytes);
    if (field_pal_bytes.len < 512) return error.InvalidFieldPalette;
    const field_palette = saturn_color.decodePalette256(field_pal_bytes, true);

    const ments_entries = saturn_vfs.sliceForContainer(vfs, "MENTS.BIN");
    if (ments_entries.len != expected_count) return error.UnexpectedMentsCount;

    try out_dir.createDirPath(io, "battle");
    try out_dir.createDirPath(io, "field");
    var battle_dir = try out_dir.openDir(io, "battle", .{});
    defer battle_dir.close(io);
    var field_dir = try out_dir.openDir(io, "field", .{});
    defer field_dir.close(io);

    const ManifestPiece = struct { width: u16, height: u16 };
    const ManifestFieldFrame = struct { width: u16, height: u16, flip_x: bool, anchor_x: i16, anchor_y: i16 };
    const ManifestChar = struct {
        index: u16,
        vfs_id: u16,
        source_character_id: u8,
        battle_file: []const u8,
        battle_width: u32,
        battle_height: u32,
        battle_sha256: []const u8,
        battle_pieces: []const ManifestPiece,
        field_file: []const u8,
        field_width: u32,
        field_height: u32,
        field_sha256: []const u8,
        field_frames: []const ManifestFieldFrame,
    };
    const Manifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        field_palette_source: []const u8,
        field_palette_sha256: []const u8,
        characters: []const ManifestChar,
    };

    const chars_meta = try allocator.alloc(ManifestChar, ments_entries.len);
    var total_battle_pieces: usize = 0;
    var total_field_frames: usize = 0;

    for (ments_entries, 0..) |entry, i| {
        const raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, entry);
        defer allocator.free(raw);
        const parsed = try parseCharacter(allocator, @intCast(i), raw);
        defer {
            allocator.free(parsed.battle_pieces);
            allocator.free(parsed.battle_pixels);
            allocator.free(parsed.field_frames);
            allocator.free(parsed.field_pixels);
        }

        const b_strip = try renderBattleStrip(allocator, parsed.battle_pieces, parsed.battle_pixels, &parsed.battle_palette);
        defer allocator.free(b_strip.png);
        const b_name = try std.fmt.allocPrint(allocator, "char_{d:0>2}_cid_{d:0>3}.png", .{ i, parsed.source_character_id });
        try battle_dir.writeFile(io, .{ .sub_path = b_name, .data = b_strip.png });
        const b_sha = try allocator.dupe(u8, &catalog.sha256Hex(b_strip.png));

        const f_strip = try renderFieldStrip(allocator, parsed.field_frames, parsed.field_pixels, &field_palette);
        defer allocator.free(f_strip.png);
        const f_name = try std.fmt.allocPrint(allocator, "char_{d:0>2}_cid_{d:0>3}.png", .{ i, parsed.source_character_id });
        try field_dir.writeFile(io, .{ .sub_path = f_name, .data = f_strip.png });
        const f_sha = try allocator.dupe(u8, &catalog.sha256Hex(f_strip.png));

        const mp = try allocator.alloc(ManifestPiece, parsed.battle_pieces.len);
        for (parsed.battle_pieces, mp) |p, *dst| dst.* = .{ .width = p.width, .height = p.height };
        const mf = try allocator.alloc(ManifestFieldFrame, parsed.field_frames.len);
        for (parsed.field_frames, mf) |f, *dst| dst.* = .{
            .width = f.width,
            .height = f.height,
            .flip_x = f.flip_x,
            .anchor_x = f.anchor_x,
            .anchor_y = f.anchor_y,
        };

        total_battle_pieces += parsed.battle_pieces.len;
        total_field_frames += parsed.field_frames.len;

        chars_meta[i] = .{
            .index = @intCast(i),
            .vfs_id = entry.id,
            .source_character_id = parsed.source_character_id,
            .battle_file = try std.fmt.allocPrint(allocator, "battle/{s}", .{b_name}),
            .battle_width = b_strip.width,
            .battle_height = b_strip.height,
            .battle_sha256 = b_sha,
            .battle_pieces = mp,
            .field_file = try std.fmt.allocPrint(allocator, "field/{s}", .{f_name}),
            .field_width = f_strip.width,
            .field_height = f_strip.height,
            .field_sha256 = f_sha,
            .field_frames = mf,
        };
    }

    const field_pal_sha = catalog.sha256Hex(field_pal_bytes);
    const manifest_bytes = try zon.stringifyAlloc(allocator, Manifest{
        .schema = "suikoden-saturn-sprites/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .field_palette_source = "VIL_PAL.BIN[2]",
        .field_palette_sha256 = &field_pal_sha,
        .characters = chars_meta,
    });
    defer allocator.free(manifest_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "sprites.zon", .data = manifest_bytes });

    return .{
        .character_count = ments_entries.len,
        .total_battle_pieces = total_battle_pieces,
        .total_field_frames = total_field_frames,
    };
}

test "renderBattleStrip and renderFieldStrip honor transparency, bottom-alignment, and flip_x" {
    var bpal: [32]rgba_png.Pixel = @splat(.{ 0, 0, 0, 0 });
    bpal[1] = .{ 255, 0, 0, 255 };
    const pieces = [_]BattlePiece{
        .{ .width = 2, .height = 2, .pixel_offset = 0 },
        .{ .width = 2, .height = 3, .pixel_offset = 4 },
    };
    const bpixels = [_]u8{ 1, 0, 0, 1, 1, 1, 0, 0, 1, 0 };
    const bstrip = try renderBattleStrip(std.testing.allocator, &pieces, &bpixels, &bpal);
    defer std.testing.allocator.free(bstrip.png);
    try std.testing.expectEqual(@as(u32, 4), bstrip.width);
    try std.testing.expectEqual(@as(u32, 3), bstrip.height);

    var fpal: [256]rgba_png.Pixel = @splat(.{ 0, 0, 0, 0 });
    fpal[2] = .{ 0, 255, 0, 255 };
    const frames = [_]FieldFrame{
        .{ .pixel_offset = 0, .width = 2, .height = 2, .flip_x = false, .anchor_x = 0, .anchor_y = 0 },
        .{ .pixel_offset = 0, .width = 2, .height = 2, .flip_x = true, .anchor_x = 0, .anchor_y = 0 },
    };
    const fpixels = [_]u8{ 2, 0, 0, 2 };
    const fstrip = try renderFieldStrip(std.testing.allocator, &frames, &fpixels, &fpal);
    defer std.testing.allocator.free(fstrip.png);
    try std.testing.expectEqual(@as(u32, 4), fstrip.width);
    try std.testing.expectEqual(@as(u32, 2), fstrip.height);
}
