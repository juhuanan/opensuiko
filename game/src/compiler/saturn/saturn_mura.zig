//! Sega Saturn area/room tilemap and scenery extractor (`MURA_<A..Z,N>1/2/3.BIN`
//! + `VIL_PAL.BIN`).
//!
//! Hardware-proven from boot `0` (load base 0x06004000):
//! - Master 13-area directory tables at:
//!     * 0x0605B63C: 13 pointers to `MURA_*1.BIN` VFS-entry pointer arrays (room overlays)
//!     * 0x0605B670: 13 pointers to `MURA_*2.BIN` VFS-entry pointer arrays (16x16 8bpp BG cells)
//!     * 0x0605B6A4: 13 pointers to `MURA_*3.BIN` VFS-entry pointer arrays (extra cells)
//!     * 0x0605CB6C: 13 pointers to per-sub-area `VIL_PAL.BIN` index byte arrays
//!   Area order: 0=A, 1=B, 2=C, 3=D, 4=E, 5=F, 6=G, 7=H, 8=I, 9=S, 10=D2, 11=Z, 12=N (Saturn-exclusive).
//! - Each `MURA_*1` sub-overlay loads at Saturn Low Work RAM 0x00200000:
//!     * +0x00: room_count (u32 BE)
//!     * +0x04: room_ptr_table_va (u32 BE, 0x0020001C)
//! - Each room record:
//!     * +0x00: width_tiles  (u16 BE)
//!     * +0x02: height_tiles (u16 BE)
//!     * +0x0C: layer0_va    (u32 BE -> w*h u16 BE VDP2 PNT into MURA_*2)
//!     * +0x10: layer1_va    (u32 BE -> optional w*h u16 BE overlay PNT)
//!     * +0x28: collision_va (u32 BE)
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const rgba_png = @import("compiler_shared").rgba_png;
const saturn_color = @import("saturn_color.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const area_count: usize = 13;
pub const area_m1_dir_va: u32 = 0x0605B63C;
pub const area_m2_dir_va: u32 = 0x0605B670;
pub const area_m3_dir_va: u32 = 0x0605B6A4;
pub const area_pal_dir_va: u32 = 0x0605CB6C;
pub const overlay_base: u32 = 0x00200000;

pub const area_labels = [area_count][]const u8{
    "A", "B", "C", "D", "E", "F", "G", "H", "I", "S", "D_alt", "Z", "N",
};

pub const AreaSubBinding = struct {
    area_index: u8,
    sub_index: u8,
    vil_pal_index: u8,
    m1_vfs: saturn_vfs.Entry,
    m2_vfs: saturn_vfs.Entry,
    m3_vfs: ?saturn_vfs.Entry = null,
};

fn vfsIndexFromPtr(va: u32) ?usize {
    if (va < saturn_vfs.table_va or va >= saturn_vfs.table_end_va) return null;
    if ((va - saturn_vfs.table_va) % saturn_vfs.record_stride != 0) return null;
    return @intCast((va - saturn_vfs.table_va) / saturn_vfs.record_stride);
}

/// Enumerate all `(MURA_*1, MURA_*2, MURA_*3)` sub-area bindings for a single area index (0..12).
pub fn parseAreaBindings(
    allocator: std.mem.Allocator,
    boot: []const u8,
    vfs: []const saturn_vfs.Entry,
    area_index: usize,
) ![]AreaSubBinding {
    if (area_index >= area_count) return error.InvalidSaturnAreaIndex;
    const base = saturn_release.japan_1_006_profile.boot_load_addr;
    const p1_va = std.mem.readInt(u32, boot[@intCast(area_m1_dir_va - base + area_index * 4)..][0..4], .big);
    const p2_va = std.mem.readInt(u32, boot[@intCast(area_m2_dir_va - base + area_index * 4)..][0..4], .big);
    const p3_va = std.mem.readInt(u32, boot[@intCast(area_m3_dir_va - base + area_index * 4)..][0..4], .big);
    const pp_va = std.mem.readInt(u32, boot[@intCast(area_pal_dir_va - base + area_index * 4)..][0..4], .big);
    const p1_off: usize = @intCast(p1_va - base);
    const p2_off: usize = @intCast(p2_va - base);
    const p3_off: usize = @intCast(p3_va - base);
    const pp_off: usize = @intCast(pp_va - base);

    var out: std.ArrayList(AreaSubBinding) = .empty;
    errdefer out.deinit(allocator);

    // Stop when the M1 pointer array leaves MURA_*1 entries or hits a non-VFS sentinel.
    var sub: usize = 0;
    while (p1_off + (sub + 1) * 4 <= boot.len and p2_off + (sub + 1) * 4 <= boot.len and sub < 64) : (sub += 1) {
        const v1 = std.mem.readInt(u32, boot[p1_off + sub * 4 ..][0..4], .big);
        const v2 = std.mem.readInt(u32, boot[p2_off + sub * 4 ..][0..4], .big);
        const idx1 = vfsIndexFromPtr(v1) orelse break;
        const idx2 = vfsIndexFromPtr(v2) orelse break;
        const e1 = vfs[idx1];
        const e2 = vfs[idx2];
        if (!std.mem.endsWith(u8, e1.container, "1.BIN") or !std.mem.endsWith(u8, e2.container, "2.BIN")) break;
        var m3_entry: ?saturn_vfs.Entry = null;
        if (p3_off + (sub + 1) * 4 <= boot.len) {
            const v3 = std.mem.readInt(u32, boot[p3_off + sub * 4 ..][0..4], .big);
            if (vfsIndexFromPtr(v3)) |idx3| {
                const e3 = vfs[idx3];
                if (std.mem.endsWith(u8, e3.container, "3.BIN")) m3_entry = e3;
            }
        }
        const pal_idx: u8 = if (pp_off + sub < boot.len) boot[pp_off + sub] else 0;
        try out.append(allocator, .{
            .area_index = @intCast(area_index),
            .sub_index = @intCast(sub),
            .vil_pal_index = pal_idx,
            .m1_vfs = e1,
            .m2_vfs = e2,
            .m3_vfs = m3_entry,
        });
    }
    return out.toOwnedSlice(allocator);
}

pub const RoomHeader = struct {
    room_index: u16,
    width_tiles: u16,
    height_tiles: u16,
    pal_index: u8,
    layer0_off: ?usize,
    layer1_off: ?usize,
    collision_off: ?usize,
};

fn overlayOffset(data_len: usize, va: u32) ?usize {
    if (va < overlay_base) return null;
    const off: usize = @intCast(va - overlay_base);
    return if (off < data_len) off else null;
}

pub fn parseRooms(allocator: std.mem.Allocator, m1: []const u8) ![]RoomHeader {
    if (m1.len < 0x20) return error.TruncatedMuraOverlay;
    const count = std.mem.readInt(u32, m1[0..4], .big);
    const tbl_va = std.mem.readInt(u32, m1[4..8], .big);
    const tbl_off = overlayOffset(m1.len, tbl_va) orelse return error.InvalidMuraRoomTable;
    if (count == 0 or count > 128 or tbl_off + count * 4 > m1.len) return error.InvalidMuraRoomTable;

    var out: std.ArrayList(RoomHeader) = .empty;
    errdefer out.deinit(allocator);

    for (0..count) |ri| {
        const rec_va = std.mem.readInt(u32, m1[tbl_off + ri * 4 ..][0..4], .big);
        const rec_off = overlayOffset(m1.len, rec_va) orelse continue;
        if (rec_off + 0x30 > m1.len) continue;
        const w_tiles = std.mem.readInt(u16, m1[rec_off..][0..2], .big);
        const h_tiles = std.mem.readInt(u16, m1[rec_off + 2 ..][0..2], .big);
        const pal_idx = m1[rec_off + 4];
        const l0 = overlayOffset(m1.len, std.mem.readInt(u32, m1[rec_off + 0x0C ..][0..4], .big));
        const l1 = overlayOffset(m1.len, std.mem.readInt(u32, m1[rec_off + 0x10 ..][0..4], .big));
        const col = overlayOffset(m1.len, std.mem.readInt(u32, m1[rec_off + 0x28 ..][0..4], .big));
        if (w_tiles == 0 or h_tiles == 0 or w_tiles > 256 or h_tiles > 256) continue;
        if (l0 == null and l1 == null) continue;
        try out.append(allocator, .{
            .room_index = @intCast(ri),
            .width_tiles = w_tiles,
            .height_tiles = h_tiles,
            .pal_index = pal_idx,
            .layer0_off = l0,
            .layer1_off = l1,
            .collision_off = col,
        });
    }
    return out.toOwnedSlice(allocator);
}

fn blitLayer(
    canvas: []rgba_png.Pixel,
    width_px: usize,
    m1: []const u8,
    pnt_off: usize,
    tw: usize,
    th: usize,
    cells: []const u8,
    palette: *const [256]rgba_png.Pixel,
    overlay: bool,
) void {
    const map_bytes = tw * th * 2;
    if (pnt_off + map_bytes > m1.len) return;
    for (0..th) |ty| {
        for (0..tw) |tx| {
            const pnt = saturn_color.readBe16(m1, pnt_off + (ty * tw + tx) * 2);
            if (overlay and pnt == 0) continue;
            const cell_off: usize = @as(usize, pnt & 0x7FFF) * 32;
            if (cell_off + 256 > cells.len) continue;
            const cell = cells[cell_off..][0..256];
            // MURA_*2 stores 16x16 8bpp cells as four 8x8 sub-tiles (TL, TR, BL, BR).
            for (0..4) |sub| {
                const sx: usize = (sub & 1) * 8;
                const sy: usize = (sub >> 1) * 8;
                const sub_tile = cell[sub * 64 ..][0..64];
                for (0..8) |py| {
                    const dst_row = (ty * 16 + sy + py) * width_px + tx * 16 + sx;
                    for (0..8) |px| {
                        const idx = sub_tile[py * 8 + px];
                        if (overlay and idx == 0) continue;
                        canvas[dst_row + px] = palette[idx];
                    }
                }
            }
        }
    }
}

pub fn renderRoom(
    allocator: std.mem.Allocator,
    m1: []const u8,
    m2: []const u8,
    room: RoomHeader,
    pal_bytes: []const u8,
) !struct { width: u32, height: u32, png: []u8 } {
    const tw: usize = room.width_tiles;
    const th: usize = room.height_tiles;
    const width: u32 = @intCast(tw * 16);
    const height: u32 = @intCast(th * 16);
    const canvas = try allocator.alloc(rgba_png.Pixel, @as(usize, width) * height);
    defer allocator.free(canvas);
    @memset(canvas, .{ 0, 0, 0, 0 });

    const pal0 = saturn_color.decodePalette256(pal_bytes[0..512], true);
    const pal1 = saturn_color.decodePalette256(pal_bytes[0..512], true);

    if (room.layer0_off) |l0| {
        blitLayer(canvas, width, m1, l0, tw, th, m2, &pal0, false);
    }
    if (room.layer1_off) |l1| {
        blitLayer(canvas, width, m1, l1, tw, th, m2, &pal1, true);
    }

    const png = try rgba_png.encode(allocator, width, height, canvas);
    return .{ .width = width, .height = height, .png = png };
}

pub const ExportSummary = struct {
    sub_areas: usize,
    rooms_exported: usize,
};

/// Export rendered room PNGs + `areas.zon` for selected area indices (or all 13).
pub fn exportAreas(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    boot: []const u8,
    vfs: []const saturn_vfs.Entry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    selected_areas: []const usize,
    out_dir: std.Io.Dir,
) !ExportSummary {
    const vil_entries = saturn_vfs.sliceForContainer(vfs, "VIL_PAL.BIN");
    var vil_cache = try allocator.alloc([]u8, vil_entries.len);
    defer {
        for (vil_cache) |b| allocator.free(b);
        allocator.free(vil_cache);
    }
    for (vil_entries, 0..) |ve, i| {
        vil_cache[i] = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, ve);
    }

    const ManifestRoom = struct {
        area: []const u8,
        area_index: u8,
        sub_index: u8,
        room_index: u16,
        m1_vfs_id: u16,
        m2_vfs_id: u16,
        pal_index: u8,
        width: u32,
        height: u32,
        has_layer1: bool,
        has_collision: bool,
        file: []const u8,
        png_sha256: []const u8,
    };
    const Manifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        rooms: []const ManifestRoom,
    };

    var manifest_rooms: std.ArrayList(ManifestRoom) = .empty;
    var sub_areas: usize = 0;

    for (selected_areas) |area_idx| {
        const bindings = try parseAreaBindings(allocator, boot, vfs, area_idx);
        defer allocator.free(bindings);
        const label = area_labels[area_idx];

        for (bindings) |b| {
            sub_areas += 1;
            const m1 = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, b.m1_vfs);
            defer allocator.free(m1);
            const m2 = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, b.m2_vfs);
            defer allocator.free(m2);
            const rooms = parseRooms(allocator, m1) catch continue;
            defer allocator.free(rooms);

            for (rooms) |room| {
                const pal_bytes = if (b.vil_pal_index < vil_cache.len and vil_cache[b.vil_pal_index].len >= 512)
                    vil_cache[b.vil_pal_index]
                else
                    vil_cache[0];
                const rendered = try renderRoom(allocator, m1, m2, room, pal_bytes);
                defer allocator.free(rendered.png);

                const fname = try std.fmt.allocPrint(allocator, "area_{s}_sub_{d:0>2}_room_{d:0>2}.png", .{
                    label, b.sub_index, room.room_index,
                });
                try out_dir.writeFile(io, .{ .sub_path = fname, .data = rendered.png });
                const sha = try allocator.dupe(u8, &catalog.sha256Hex(rendered.png));
                try manifest_rooms.append(allocator, .{
                    .area = label,
                    .area_index = b.area_index,
                    .sub_index = b.sub_index,
                    .room_index = room.room_index,
                    .m1_vfs_id = b.m1_vfs.id,
                    .m2_vfs_id = b.m2_vfs.id,
                    .pal_index = b.vil_pal_index,
                    .width = rendered.width,
                    .height = rendered.height,
                    .has_layer1 = room.layer1_off != null,
                    .has_collision = room.collision_off != null,
                    .file = fname,
                    .png_sha256 = sha,
                });
            }
        }
    }

    const manifest_bytes = try zon.stringifyAlloc(allocator, Manifest{
        .schema = "suikoden-saturn-areas/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .rooms = manifest_rooms.items,
    });
    defer allocator.free(manifest_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "areas.zon", .data = manifest_bytes });

    return .{ .sub_areas = sub_areas, .rooms_exported = manifest_rooms.items.len };
}

test "parseRooms reads room dimensions, palette index, and layer offsets" {
    var m1: [0x100]u8 = @splat(0);
    std.mem.writeInt(u32, m1[0..4], 1, .big); // 1 room
    std.mem.writeInt(u32, m1[4..8], overlay_base + 0x1C, .big); // table at +0x1C
    std.mem.writeInt(u32, m1[0x1C..0x20], overlay_base + 0x40, .big); // room 0 at +0x40
    std.mem.writeInt(u16, m1[0x40..0x42], 20, .big); // w=20
    std.mem.writeInt(u16, m1[0x42..0x44], 15, .big); // h=15
    m1[0x44] = 7; // pal_idx=7
    std.mem.writeInt(u32, m1[0x4C..0x50], overlay_base + 0x80, .big); // layer0 at +0x80

    const rooms = try parseRooms(std.testing.allocator, &m1);
    defer std.testing.allocator.free(rooms);
    try std.testing.expectEqual(@as(usize, 1), rooms.len);
    try std.testing.expectEqual(@as(u16, 20), rooms[0].width_tiles);
    try std.testing.expectEqual(@as(u16, 15), rooms[0].height_tiles);
    try std.testing.expectEqual(@as(u8, 7), rooms[0].pal_index);
    try std.testing.expectEqual(@as(?usize, 0x80), rooms[0].layer0_off);
}
