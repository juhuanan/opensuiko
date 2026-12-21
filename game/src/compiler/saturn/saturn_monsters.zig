//! Standalone Sega Saturn Bestiary & Monster Sprite Extractor (`SOTO.BIN` world
//! battles, `TG.BIN` Saturn-exclusive Coliseum/Arena battles, and all 40
//! `MURA_*1.BIN` dungeon & boss battle packages = 177 monster entries!).
//!
//! Hardware-proven unified battle package format (load base `0x00270000` for
//! `SOTO.BIN`/`TG.BIN`, `0x00200000` for `MURA_*1.BIN`):
//!   - `+0x08`: `formation_table_va` -> `[count u32 BE]` + `count` pointers to
//!     24-byte encounter group records (`enemy_count`, `monster_slots[6]`, `weight`).
//!   - `+0x0C`: `monster_table_va` -> `[count u32 BE]` + `count` pointers to
//!     64-byte monster stat records (`name_jp`, `level`, `hp`, `attack`, `defense`,
//!     `speed`, `skill`, `magic`, `luck`, `sprite_va` @+44, `palette_slot` @+48,
//!     `potch` @+52, 3 drops @+54..+60).
//!   - `+0x1C`: `palette_table_va` -> `[pal_count u32 BE]` + `pal_count` pointers
//!     to 32-color (64 B) / 64-color (128 B) BGR555 palettes.
//!   - Monster sprite descriptor (`sprite_va`):
//!     `[0..2]` pose_count, `[2..4]` anim_count, `[4..8]` pixel_lzss_va,
//!     `[24..26]` tile_count, `[28..32]` dims_va -> `tile_count` x `(w, h)` bytes.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const lzss = @import("compiler_shared").lzss;
const rgba_png = @import("compiler_shared").rgba_png;
const saturn_color = @import("saturn_color.zig");
const saturn_gameplay = @import("saturn_gameplay.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

pub fn vaOff(len: usize, base: u32, va: u32) ?usize {
    if (va < base) return null;
    const off: usize = @intCast(va - base);
    if (off >= len) return null;
    return off;
}

pub const MonsterDrop = struct { item_id: u8, rate: u8 };

pub const ExportedMonster = struct {
    package_index: u16,
    slot: u8,
    source_kind: []const u8,
    container: []const u8,
    vfs_id: u16,
    name_jp: []const u8,
    level: u8,
    hp: u16,
    attack: u16,
    defense: u16,
    speed: u16,
    skill: u16,
    magic: u16,
    luck: u16,
    potch: u16,
    drops: []const MonsterDrop,
    frame_count: u16,
    strip_width: u32,
    strip_height: u32,
    sprite_file: []const u8,
    sprite_sha256: []const u8,
};

pub const MonstersSummary = struct {
    packages: usize,
    battlegrounds: usize,
    world_monsters: usize,
    coliseum_monsters: usize,
    dungeon_monsters: usize,
    total_monsters: usize,
};

pub const FoundPackage = struct {
    off: usize,
    bg_va: u32,
    form_va: u32,
    mon_va: u32,
    pal_va: u32,
    mon_count: usize,
    form_count: usize,
    pal_count: usize,
};

pub fn findBattlePackages(allocator: std.mem.Allocator, sl: []const u8, base: u32) ![]FoundPackage {
    var seen = std.AutoHashMap(u32, void).init(allocator);
    defer seen.deinit();
    var out: std.ArrayList(FoundPackage) = .empty;

    var off: usize = 0;
    while (off + 32 <= sl.len) : (off += 4) {
        const f_va = std.mem.readInt(u32, sl[off + 8 ..][0..4], .big);
        const m_va = std.mem.readInt(u32, sl[off + 12 ..][0..4], .big);
        const p_va = std.mem.readInt(u32, sl[off + 0x1C ..][0..4], .big);
        if (seen.contains(m_va)) continue;
        const fo = vaOff(sl.len, base, f_va) orelse continue;
        const mo = vaOff(sl.len, base, m_va) orelse continue;
        const po = vaOff(sl.len, base, p_va) orelse continue;
        if (fo + 8 > sl.len or mo + 8 > sl.len or po + 8 > sl.len) continue;
        const fc = std.mem.readInt(u32, sl[fo..][0..4], .big);
        const mc = std.mem.readInt(u32, sl[mo..][0..4], .big);
        const pc = std.mem.readInt(u32, sl[po..][0..4], .big);
        if (fc == 0 or fc > 32 or mc == 0 or mc > 16 or pc == 0 or pc > 16) continue;
        if (mo + 4 + mc * 4 > sl.len or po + 4 + pc * 4 > sl.len) continue;

        var ok = true;
        for (0..mc) |mi| {
            const mrec_va = std.mem.readInt(u32, sl[mo + 4 + mi * 4 ..][0..4], .big);
            const ro = vaOff(sl.len, base, mrec_va) orelse {
                ok = false;
                break;
            };
            if (ro + 64 > sl.len) {
                ok = false;
                break;
            }
            const lv = sl[ro + 16];
            const sva = std.mem.readInt(u32, sl[ro + 44 ..][0..4], .big);
            const pidx = std.mem.readInt(u32, sl[ro + 48 ..][0..4], .big);
            if (lv == 0 or lv > 99 or pidx > 15) {
                ok = false;
                break;
            }
            const so = vaOff(sl.len, base, sva) orelse {
                ok = false;
                break;
            };
            if (so + 32 > sl.len) {
                ok = false;
                break;
            }
            const np = std.mem.readInt(u16, sl[so..][0..2], .big);
            const na = std.mem.readInt(u16, sl[so + 2 ..][0..2], .big);
            const lz_va = std.mem.readInt(u32, sl[so + 4 ..][0..4], .big);
            if (np == 0 or np > 64 or na == 0 or na > 64 or vaOff(sl.len, base, lz_va) == null) {
                ok = false;
                break;
            }
        }
        if (ok) {
            try seen.put(m_va, {});
            try out.append(allocator, .{
                .off = off,
                .bg_va = std.mem.readInt(u32, sl[off..][0..4], .big),
                .form_va = f_va,
                .mon_va = m_va,
                .pal_va = p_va,
                .mon_count = mc,
                .form_count = fc,
                .pal_count = pc,
            });
        }
    }
    return out.toOwnedSlice(allocator);
}

fn renderMonsterStrip(
    allocator: std.mem.Allocator,
    sl: []const u8,
    base: u32,
    sprite_off: usize,
    pal_tbl_off: usize,
    pal_count: usize,
    pal_slot: u32,
) !struct { frames: u16, width: u32, height: u32, png: []u8 } {
    const lz_va = std.mem.readInt(u32, sl[sprite_off + 4 ..][0..4], .big);
    const nt = std.mem.readInt(u16, sl[sprite_off + 24 ..][0..2], .big);
    const dims_va = std.mem.readInt(u32, sl[sprite_off + 28 ..][0..4], .big);
    const lz_off = vaOff(sl.len, base, lz_va) orelse return error.InvalidMonsterSprite;
    const d_off = vaOff(sl.len, base, dims_va) orelse return error.InvalidMonsterSprite;
    if (nt == 0 or nt > 64 or d_off + @as(usize, nt) * 2 > sl.len) return error.InvalidMonsterSprite;

    const dec = try lzss.decodeContainer(allocator, sl, lz_off);
    defer allocator.free(dec.output);

    // Resolve palette: index into pal_ptrs (clamped safely to last entry if sub-palette offset).
    const first_pva = std.mem.readInt(u32, sl[pal_tbl_off + 4 ..][0..4], .big);
    const first_po = vaOff(sl.len, base, first_pva) orelse return error.InvalidMonsterPalette;
    const chosen_po: usize = if (pal_slot < pal_count) blk: {
        const pva = std.mem.readInt(u32, sl[pal_tbl_off + 4 + pal_slot * 4 ..][0..4], .big);
        break :blk vaOff(sl.len, base, pva) orelse first_po;
    } else blk: {
        const sub = first_po + @as(usize, pal_slot) * 64;
        break :blk if (sub + 64 <= sl.len) sub else first_po;
    };

    var pal: [64]rgba_png.Pixel = @splat(.{ 0, 0, 0, 0 });
    const avail_cols: usize = @min(64, (sl.len - chosen_po) / 2);
    for (1..avail_cols) |ci| {
        const raw_c = std.mem.readInt(u16, sl[chosen_po + ci * 2 ..][0..2], .big);
        pal[ci] = saturn_color.vdp2Rgba(raw_c, @intCast(ci), true);
    }

    var w_tot: u32 = 0;
    var h_max: u32 = 0;
    var valid_frames: u16 = 0;
    for (0..nt) |fi| {
        const w: u32 = sl[d_off + fi * 2];
        const h: u32 = sl[d_off + fi * 2 + 1];
        if (w == 0 or h == 0) continue;
        w_tot += w;
        if (h > h_max) h_max = h;
        valid_frames += 1;
    }
    if (w_tot == 0 or h_max == 0) return error.EmptyMonsterSprite;

    const pixels = try allocator.alloc(rgba_png.Pixel, @as(usize, w_tot) * h_max);
    defer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 0 });

    var x0: usize = 0;
    var cur: usize = 0;
    for (0..nt) |fi| {
        const w: usize = sl[d_off + fi * 2];
        const h: usize = sl[d_off + fi * 2 + 1];
        if (w == 0 or h == 0) continue;
        const y_base: usize = @as(usize, h_max) - h;
        for (0..h) |y| {
            for (0..w) |x| {
                const idx: usize = if (cur < dec.output.len) dec.output[cur] else 0;
                cur += 1;
                if (idx < pal.len) pixels[(y_base + y) * w_tot + (x0 + x)] = pal[idx];
            }
        }
        x0 += w;
    }

    return .{
        .frames = valid_frames,
        .width = w_tot,
        .height = h_max,
        .png = try rgba_png.encode(allocator, w_tot, h_max, pixels),
    };
}

pub const MonsterPoseRgba = struct {
    width: u32,
    height: u32,
    pixels: []rgba_png.Pixel,
};

/// Decode the first non-empty pose of a Saturn monster as raw RGBA pixels for atlas packing.
pub fn decodeMonsterFirstPoseRgba(
    allocator: std.mem.Allocator,
    sl: []const u8,
    base: u32,
    sprite_off: usize,
    pal_tbl_off: usize,
    pal_count: usize,
    pal_slot: u32,
) !MonsterPoseRgba {
    const lz_va = std.mem.readInt(u32, sl[sprite_off + 4 ..][0..4], .big);
    const nt = std.mem.readInt(u16, sl[sprite_off + 24 ..][0..2], .big);
    const dims_va = std.mem.readInt(u32, sl[sprite_off + 28 ..][0..4], .big);
    const lz_off = vaOff(sl.len, base, lz_va) orelse return error.InvalidMonsterSprite;
    const d_off = vaOff(sl.len, base, dims_va) orelse return error.InvalidMonsterSprite;
    if (nt == 0 or nt > 64 or d_off + @as(usize, nt) * 2 > sl.len) return error.InvalidMonsterSprite;

    const dec = try lzss.decodeContainer(allocator, sl, lz_off);
    defer allocator.free(dec.output);

    const first_pva = std.mem.readInt(u32, sl[pal_tbl_off + 4 ..][0..4], .big);
    const first_po = vaOff(sl.len, base, first_pva) orelse return error.InvalidMonsterPalette;
    const chosen_po: usize = if (pal_slot < pal_count) blk: {
        const pva = std.mem.readInt(u32, sl[pal_tbl_off + 4 + pal_slot * 4 ..][0..4], .big);
        break :blk vaOff(sl.len, base, pva) orelse first_po;
    } else blk: {
        const sub = first_po + @as(usize, pal_slot) * 64;
        break :blk if (sub + 64 <= sl.len) sub else first_po;
    };

    var pal: [64]rgba_png.Pixel = @splat(.{ 0, 0, 0, 0 });
    const avail_cols: usize = @min(64, (sl.len - chosen_po) / 2);
    for (1..avail_cols) |ci| {
        const raw_c = std.mem.readInt(u16, sl[chosen_po + ci * 2 ..][0..2], .big);
        pal[ci] = saturn_color.vdp2Rgba(raw_c, @intCast(ci), true);
    }

    var cur: usize = 0;
    for (0..nt) |fi| {
        const w: usize = sl[d_off + fi * 2];
        const h: usize = sl[d_off + fi * 2 + 1];
        if (w == 0 or h == 0) continue;
        const pixels = try allocator.alloc(rgba_png.Pixel, w * h);
        @memset(pixels, .{ 0, 0, 0, 0 });
        for (0..h) |y| {
            for (0..w) |x| {
                const idx: usize = if (cur < dec.output.len) dec.output[cur] else 0;
                cur += 1;
                if (idx < pal.len) pixels[y * w + x] = pal[idx];
            }
        }
        return .{ .width = @intCast(w), .height = @intCast(h), .pixels = pixels };
    }
    return error.EmptyMonsterSprite;
}

/// Decode a Saturn battleground floor descriptor (`battle_pkg[+0x00]`) as raw
/// `256x256` RGBA pixels (`saturn_color.vdp2Rgba`).
pub fn renderBattlegroundPixels(allocator: std.mem.Allocator, sl: []const u8, base: u32, bg_va: u32) !?[]rgba_png.Pixel {
    const bo = vaOff(sl.len, base, bg_va) orelse return null;
    if (bo + 16 > sl.len) return null;
    const lz_va = std.mem.readInt(u32, sl[bo..][0..4], .big);
    const map_va = std.mem.readInt(u32, sl[bo + 8 ..][0..4], .big);
    const flg = std.mem.readInt(u32, sl[bo + 12 ..][0..4], .big);
    const tile_cnt: usize = flg >> 24;
    if (tile_cnt == 0 or tile_cnt > 128) return null;
    const lz_off = vaOff(sl.len, base, lz_va) orelse return null;
    const map_off = vaOff(sl.len, base, map_va) orelse return null;
    if (map_off + 256 * 2 > sl.len) return null;

    const dec = lzss.decodeContainer(allocator, sl, lz_off) catch return null;
    defer allocator.free(dec.output);
    if (dec.output.len < tile_cnt * 512) return null;

    const pixels = try allocator.alloc(rgba_png.Pixel, 256 * 256);
    @memset(pixels, .{ 0, 0, 0, 255 });

    for (0..16) |ty| {
        for (0..16) |tx| {
            const idx_raw = std.mem.readInt(u16, sl[map_off + (ty * 16 + tx) * 2 ..][0..2], .big);
            const ti: usize = idx_raw & 0xFF;
            if (ti >= tile_cnt) continue;
            const tile = dec.output[ti * 512 ..][0..512];
            for (0..16) |y| {
                for (0..16) |x| {
                    const c = std.mem.readInt(u16, tile[(y * 16 + x) * 2 ..][0..2], .big);
                    pixels[(ty * 16 + y) * 256 + (tx * 16 + x)] = saturn_color.vdp2Rgba(c, 1, false);
                }
            }
        }
    }
    return pixels;
}

/// Decode a Saturn battleground floor descriptor (`battle_pkg[+0x00]`):
/// LZSS-compressed 16x16 direct RGB555 tiles (`512 B` each, count in `flg >> 24`)
/// assembled via the 16x16 `u16 BE` tilemap at `+8` into a 256x256 arena PNG.
pub fn renderBattleground(allocator: std.mem.Allocator, sl: []const u8, base: u32, bg_va: u32) !?[]u8 {
    const pixels = (try renderBattlegroundPixels(allocator, sl, base, bg_va)) orelse return null;
    defer allocator.free(pixels);
    return try rgba_png.encode(allocator, 256, 256, pixels);
}

pub fn exportAll(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    vfs: []const saturn_vfs.Entry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) !MonstersSummary {
    var exported: std.ArrayList(ExportedMonster) = .empty;
    var pkg_idx: u16 = 0;
    var bg_cnt: usize = 0;
    var world_cnt: usize = 0;
    var col_cnt: usize = 0;
    var dung_cnt: usize = 0;

    for (vfs) |entry| {
        if (entry.byte_size == 0) continue;
        const kind: ?struct { label: []const u8, base: u32 } = if (std.mem.eql(u8, entry.container, "SOTO.BIN"))
            .{ .label = "world", .base = 0x00270000 }
        else if (std.mem.eql(u8, entry.container, "TG.BIN"))
            .{ .label = "coliseum", .base = 0x00270000 }
        else if (std.mem.startsWith(u8, entry.container, "MURA_") and std.mem.endsWith(u8, entry.container, "1.BIN"))
            .{ .label = "dungeon", .base = 0x00200000 }
        else
            null;
        const k = kind orelse continue;

        const raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, entry);
        defer allocator.free(raw);

        const pkgs = try findBattlePackages(allocator, raw, k.base);
        defer allocator.free(pkgs);

        for (pkgs) |pkg| {
            if (try renderBattleground(allocator, raw, k.base, pkg.bg_va)) |bg_png| {
                defer allocator.free(bg_png);
                const bg_name = try std.fmt.allocPrint(allocator, "bg_{s}_p{d:0>2}.png", .{ k.label, pkg_idx });
                defer allocator.free(bg_name);
                try out_dir.writeFile(io, .{ .sub_path = bg_name, .data = bg_png });
                bg_cnt += 1;
            }
            const mo = vaOff(raw.len, k.base, pkg.mon_va).?;
            const po = vaOff(raw.len, k.base, pkg.pal_va).?;
            for (0..pkg.mon_count) |mi| {
                const mva = std.mem.readInt(u32, raw[mo + 4 + mi * 4 ..][0..4], .big);
                const ro = vaOff(raw.len, k.base, mva).?;
                const rec = raw[ro..][0..64];
                const sva = std.mem.readInt(u32, rec[44..48], .big);
                const pidx = std.mem.readInt(u32, rec[48..52], .big);
                const so = vaOff(raw.len, k.base, sva).?;

                const strip = renderMonsterStrip(allocator, raw, k.base, so, po, pkg.pal_count, pidx) catch continue;
                defer allocator.free(strip.png);

                const fname = try std.fmt.allocPrint(allocator, "{s}_p{d:0>2}_m{d:0>2}.png", .{ k.label, pkg_idx, mi });
                try out_dir.writeFile(io, .{ .sub_path = fname, .data = strip.png });
                const sha = try allocator.dupe(u8, &catalog.sha256Hex(strip.png));

                var drops: std.ArrayList(MonsterDrop) = .empty;
                for (0..3) |di| {
                    const iid = rec[54 + di * 2];
                    const rate = rec[55 + di * 2];
                    if (iid != 0 and rate != 0) try drops.append(allocator, .{ .item_id = iid, .rate = rate });
                }

                try exported.append(allocator, .{
                    .package_index = pkg_idx,
                    .slot = @intCast(mi),
                    .source_kind = k.label,
                    .container = entry.container,
                    .vfs_id = entry.id,
                    .name_jp = try saturn_gameplay.decodeSaturnCompactName(allocator, rec[0..16]),
                    .level = rec[16],
                    .hp = std.mem.readInt(u16, rec[18..20], .big),
                    .attack = std.mem.readInt(u16, rec[20..22], .big),
                    .defense = std.mem.readInt(u16, rec[22..24], .big),
                    .speed = std.mem.readInt(u16, rec[24..26], .big),
                    .skill = std.mem.readInt(u16, rec[26..28], .big),
                    .magic = std.mem.readInt(u16, rec[28..30], .big),
                    .luck = std.mem.readInt(u16, rec[30..32], .big),
                    .potch = std.mem.readInt(u16, rec[52..54], .big),
                    .drops = try drops.toOwnedSlice(allocator),
                    .frame_count = strip.frames,
                    .strip_width = strip.width,
                    .strip_height = strip.height,
                    .sprite_file = fname,
                    .sprite_sha256 = sha,
                });
                if (std.mem.eql(u8, k.label, "world")) {
                    world_cnt += 1;
                } else if (std.mem.eql(u8, k.label, "coliseum")) {
                    col_cnt += 1;
                } else {
                    dung_cnt += 1;
                }
            }
            pkg_idx += 1;
        }
    }

    const bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-monsters/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .package_count = pkg_idx,
        .battlegrounds_exported = bg_cnt,
        .world_monsters = world_cnt,
        .coliseum_monsters = col_cnt,
        .dungeon_monsters = dung_cnt,
        .total_monsters = exported.items.len,
        .monsters = exported.items,
    });
    defer allocator.free(bytes);
    try out_dir.writeFile(io, .{ .sub_path = "monsters.zon", .data = bytes });

    return .{
        .packages = pkg_idx,
        .battlegrounds = bg_cnt,
        .world_monsters = world_cnt,
        .coliseum_monsters = col_cnt,
        .dungeon_monsters = dung_cnt,
        .total_monsters = exported.items.len,
    };
}

/// Extract `MAHOU.BIN` (all 74 64x64 4bpp rune spell effect sprites, including
/// Fire/Water/Lightning/Wind/Earth/Soul Eater kanji) into a 10x8 atlas PNG
/// (`spell_effects.png`) + `spells.zon`.
pub fn exportSpellEffects(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) !usize {
    const raw = try saturn_release.readFile(io, allocator, image, iso_entries, "MAHOU.BIN");
    defer allocator.free(raw);
    const dec = try lzss.decodeContainer(allocator, raw, 0);
    defer allocator.free(dec.output);

    const tile_w: u32 = 64;
    const tile_h: u32 = 64;
    const tile_bytes: usize = tile_w * tile_h / 2; // 2048 B per 64x64 4bpp tile
    const tile_count: usize = dec.output.len / tile_bytes;
    if (tile_count == 0) return error.InvalidSpellArchive;

    const cols: u32 = 10;
    const rows: u32 = @intCast((tile_count + cols - 1) / cols);
    const atlas_w: u32 = cols * tile_w;
    const atlas_h: u32 = rows * tile_h;
    const pixels = try allocator.alloc(rgba_png.Pixel, atlas_w * atlas_h);
    defer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 0 });

    for (0..tile_count) |k| {
        const cx: u32 = @intCast((k % cols) * tile_w);
        const cy: u32 = @intCast((k / cols) * tile_h);
        const tile = dec.output[k * tile_bytes ..][0..tile_bytes];
        for (0..tile_h) |y| {
            for (0..tile_w) |x| {
                const b = tile[y * (tile_w / 2) + (x >> 1)];
                const nib: u8 = if ((x & 1) == 0) (b >> 4) else (b & 0x0F);
                if (nib == 0) continue;
                const v: u8 = nib * 17;
                pixels[(cy + y) * atlas_w + (cx + x)] = .{ v, v, v, 255 };
            }
        }
    }

    const png = try rgba_png.encode(allocator, atlas_w, atlas_h, pixels);
    defer allocator.free(png);
    try out_dir.writeFile(io, .{ .sub_path = "spell_effects.png", .data = png });

    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-spell-effects/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .source_file = "MAHOU.BIN",
        .decoded_bytes = dec.output.len,
        .tile_width = tile_w,
        .tile_height = tile_h,
        .tile_count = tile_count,
        .atlas_width = atlas_w,
        .atlas_height = atlas_h,
        .atlas_file = "spell_effects.png",
        .atlas_sha256 = catalog.sha256Hex(png),
    });
    defer allocator.free(manifest);
    try out_dir.writeFile(io, .{ .sub_path = "spells.zon", .data = manifest });
    return tile_count;
}

test "vaOff validates both 0x00270000 and 0x00200000 battle bases" {
    try std.testing.expectEqual(@as(?usize, 0x100), vaOff(0x1000, 0x00270000, 0x00270100));
    try std.testing.expectEqual(@as(?usize, 0x100), vaOff(0x1000, 0x00200000, 0x00200100));
    try std.testing.expectEqual(@as(?usize, null), vaOff(0x1000, 0x00270000, 0x0026FFFF));
}
