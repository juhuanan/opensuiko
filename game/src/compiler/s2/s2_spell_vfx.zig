//! Native Suikoden II Rune Spell VFX extractor (`CDROM/180_MAGI/BUFF0/MD0_*.BIN`).
//!
//! Decodes real 4bpp/8bpp PS1 LZSS sprite pages, RGB555 CLUTs, and sprite
//! piece descriptors from the disc's `180_MAGI` spell overlays (`base = 0x8002B000`)
//! using `s2_duels.parseRelocatedSection`, packs them into `battle/spell_effects.png`,
//! and emits a schema-valid `battle/spells.zon` (`suikoden-spell-scenes/53`)
//! consumed directly by the shared battle spell renderer (`battle_spell_view.zig`).
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const rgba_png = @import("compiler_shared").rgba_png;
const s2_duels = @import("s2_duels.zig");
const zon = @import("compiler_shared").zon_fmt;

const Pixel = rgba_png.Pixel;
pub const overlay_base: u32 = 0x8002b000;

pub const SpellSpec = struct {
    magi_id: u16,
    name: []const u8,
    overlay_stem: []const u8,
    group: bool,
    wash_rgb: [3]u8,
};

/// Canonical 1-to-1 mapping from `CDROM/280_GAME/MAGI.BIN` spell ordinals
/// (`s2_magi_{id}`) to their `CDROM/180_MAGI/BUFF0/MD0_*.BIN` VFX overlays.
pub const canonical_spells = [_]SpellSpec{
    // Fire (1..5)
    .{ .magi_id = 1, .name = "Flaming Arrows", .overlay_stem = "MD0_FIR1", .group = true, .wash_rgb = .{ 80, 28, 8 } },
    .{ .magi_id = 2, .name = "Fire Wall", .overlay_stem = "MD0_FIR2", .group = true, .wash_rgb = .{ 96, 36, 10 } },
    .{ .magi_id = 3, .name = "Dancing Flames", .overlay_stem = "MD0_FIR3", .group = true, .wash_rgb = .{ 110, 40, 12 } },
    .{ .magi_id = 4, .name = "Explosion", .overlay_stem = "MD0_FIR4", .group = true, .wash_rgb = .{ 120, 48, 16 } },
    .{ .magi_id = 5, .name = "Final Flame", .overlay_stem = "MD0_FIR5", .group = true, .wash_rgb = .{ 127, 52, 18 } },
    // Water (6..10)
    .{ .magi_id = 6, .name = "Kindness Drops", .overlay_stem = "MD0_WAT1", .group = false, .wash_rgb = .{ 16, 48, 96 } },
    .{ .magi_id = 7, .name = "Protect Mist", .overlay_stem = "MD0_WAT2", .group = true, .wash_rgb = .{ 20, 56, 104 } },
    .{ .magi_id = 8, .name = "Kindness Rain", .overlay_stem = "MD0_WAT3", .group = true, .wash_rgb = .{ 24, 64, 112 } },
    .{ .magi_id = 9, .name = "Silent Lake", .overlay_stem = "MD0_WAT4", .group = true, .wash_rgb = .{ 18, 52, 108 } },
    .{ .magi_id = 10, .name = "Mother Ocean", .overlay_stem = "MD0_WAT5", .group = false, .wash_rgb = .{ 28, 72, 120 } },
    // Wind (11..15)
    .{ .magi_id = 11, .name = "Wind of Sleep", .overlay_stem = "MD0_WIN1", .group = true, .wash_rgb = .{ 24, 72, 56 } },
    .{ .magi_id = 12, .name = "Healing Wind", .overlay_stem = "MD0_WIN2", .group = false, .wash_rgb = .{ 32, 88, 64 } },
    .{ .magi_id = 13, .name = "The Shredding", .overlay_stem = "MD0_WIN3", .group = true, .wash_rgb = .{ 36, 96, 72 } },
    .{ .magi_id = 14, .name = "Storm Warning", .overlay_stem = "MD0_WIN4", .group = false, .wash_rgb = .{ 44, 100, 84 } },
    .{ .magi_id = 15, .name = "Shining Wind", .overlay_stem = "MD0_WIN5", .group = true, .wash_rgb = .{ 52, 112, 92 } },
    // Earth (16..20)
    .{ .magi_id = 16, .name = "Clay Guardian", .overlay_stem = "MD0_EAT1", .group = false, .wash_rgb = .{ 68, 52, 24 } },
    .{ .magi_id = 17, .name = "Revenge Earth", .overlay_stem = "MD0_EAT2", .group = false, .wash_rgb = .{ 76, 56, 26 } },
    .{ .magi_id = 18, .name = "Canopy Defense", .overlay_stem = "MD0_EAT3", .group = true, .wash_rgb = .{ 64, 64, 28 } },
    .{ .magi_id = 19, .name = "Earthquake", .overlay_stem = "MD0_EAT4", .group = true, .wash_rgb = .{ 92, 68, 32 } },
    .{ .magi_id = 20, .name = "Guardian Earth", .overlay_stem = "MD0_EAT5", .group = true, .wash_rgb = .{ 84, 72, 36 } },
    // Lightning (21..25)
    .{ .magi_id = 21, .name = "Angry Blow", .overlay_stem = "MD0_THU1", .group = false, .wash_rgb = .{ 64, 72, 112 } },
    .{ .magi_id = 22, .name = "Thunder Runner", .overlay_stem = "MD0_THU2", .group = true, .wash_rgb = .{ 72, 84, 120 } },
    .{ .magi_id = 23, .name = "Bolt of Wrath", .overlay_stem = "MD0_THU3", .group = false, .wash_rgb = .{ 84, 96, 127 } },
    .{ .magi_id = 24, .name = "Thor Shot", .overlay_stem = "MD0_THU4", .group = false, .wash_rgb = .{ 96, 104, 127 } },
    .{ .magi_id = 25, .name = "Thunder Storm", .overlay_stem = "MD0_THU5", .group = false, .wash_rgb = .{ 108, 112, 127 } },
    // Darkness / Soul Eater (26..29)
    .{ .magi_id = 26, .name = "Finger of Death", .overlay_stem = "MD0_DAR1", .group = false, .wash_rgb = .{ 56, 16, 80 } },
    .{ .magi_id = 27, .name = "Black Shadow", .overlay_stem = "MD0_DAR2", .group = true, .wash_rgb = .{ 64, 18, 92 } },
    .{ .magi_id = 28, .name = "Hell", .overlay_stem = "MD0_DAR3", .group = true, .wash_rgb = .{ 76, 20, 104 } },
    .{ .magi_id = 29, .name = "Judgment", .overlay_stem = "MD0_DAR4", .group = false, .wash_rgb = .{ 88, 24, 116 } },
    // Resurrection (30..33)
    .{ .magi_id = 30, .name = "Scolding", .overlay_stem = "MD0_HOL1", .group = false, .wash_rgb = .{ 96, 88, 48 } },
    .{ .magi_id = 31, .name = "Yell", .overlay_stem = "MD0_HOL2", .group = false, .wash_rgb = .{ 104, 96, 56 } },
    .{ .magi_id = 32, .name = "Charm Arrow", .overlay_stem = "MD0_HOL3", .group = true, .wash_rgb = .{ 112, 104, 64 } },
    .{ .magi_id = 33, .name = "Scream", .overlay_stem = "MD0_HOL4", .group = true, .wash_rgb = .{ 120, 112, 72 } },
    // Bright Shield (34..37)
    .{ .magi_id = 34, .name = "Great Blessing", .overlay_stem = "MD0_SHI1", .group = true, .wash_rgb = .{ 104, 104, 72 } },
    .{ .magi_id = 35, .name = "Shining Light", .overlay_stem = "MD0_SHI2", .group = true, .wash_rgb = .{ 116, 112, 84 } },
    .{ .magi_id = 36, .name = "Battle Oath", .overlay_stem = "MD0_SHI3", .group = true, .wash_rgb = .{ 120, 116, 88 } },
    .{ .magi_id = 37, .name = "Forgiver Sign", .overlay_stem = "MD0_SHI4", .group = false, .wash_rgb = .{ 127, 124, 96 } },
    // Black Sword (38..41)
    .{ .magi_id = 38, .name = "Flash Judgment", .overlay_stem = "MD0_SWO1", .group = false, .wash_rgb = .{ 88, 16, 36 } },
    .{ .magi_id = 39, .name = "Twinkling Blade", .overlay_stem = "MD0_SWO2", .group = true, .wash_rgb = .{ 96, 20, 44 } },
    .{ .magi_id = 40, .name = "Piercing One", .overlay_stem = "MD0_SWO3", .group = false, .wash_rgb = .{ 108, 24, 52 } },
    .{ .magi_id = 41, .name = "Hungry Friend", .overlay_stem = "MD0_SWO4", .group = true, .wash_rgb = .{ 120, 28, 60 } },
    // Blinking (42..44)
    .{ .magi_id = 42, .name = "Ready!", .overlay_stem = "MD0_BLN1", .group = false, .wash_rgb = .{ 80, 48, 108 } },
    .{ .magi_id = 43, .name = "Set!", .overlay_stem = "MD0_BLN2", .group = true, .wash_rgb = .{ 92, 56, 116 } },
    .{ .magi_id = 44, .name = "Go!", .overlay_stem = "MD0_BLN3", .group = true, .wash_rgb = .{ 104, 64, 124 } },
    // Gate (45..48)
    .{ .magi_id = 45, .name = "Open Gate", .overlay_stem = "MD0_GAT1", .group = true, .wash_rgb = .{ 48, 36, 112 } },
    .{ .magi_id = 46, .name = "Pale Gate", .overlay_stem = "MD0_GAT2", .group = true, .wash_rgb = .{ 64, 48, 120 } },
    .{ .magi_id = 47, .name = "Empty World", .overlay_stem = "MD0_GAT3", .group = true, .wash_rgb = .{ 72, 56, 127 } },
    .{ .magi_id = 48, .name = "Open Gate II", .overlay_stem = "MD0_GAT4", .group = true, .wash_rgb = .{ 88, 64, 127 } },
};

pub const SpellVfxSummary = struct {
    overlays_decoded: usize = 0,
    spells_compiled: usize = 0,
    pieces_packed: usize = 0,
    atlas_width: u32 = 0,
    atlas_height: u32 = 0,
};

const EntryZon = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    dx: i16,
    dy: i16,
};

const RgbZon = struct { u8, u8, u8 };

const SampleZon = struct {
    visible: bool = true,
    piece: ?u16 = null,
    position: [3]i32 = .{ 0, 0, 0 },
    scale: [3]i32 = .{ 4096, 4096, 4096 },
    size: i32 = 4096,
    tint: RgbZon = .{ 127, 127, 127 },
};

const ObjectZon = struct {
    anchor: enum { target, each_target },
    track: u16 = 0,
    start: u16 = 0,
    blend: enum { additive } = .additive,
};

const ProgramZon = struct {
    group: bool,
    impact: u16,
    duration: u16,
    initial_draws: u8 = 0,
    tracks: []const []const SampleZon,
    objects: []const ObjectZon,
    cameras: [0]struct {} = .{},
    meshes: [0]struct {} = .{},
    wash: []const RgbZon,
    wash_blend: enum { additive } = .additive,
};

const SpellZon = struct {
    id: []const u8,
    name: []const u8,
    program: ProgramZon,
};

const ShelfAtlas = struct {
    width: u32 = 1024,
    pixels: std.ArrayList(Pixel) = .empty,
    cur_x: u32 = 0,
    cur_y: u32 = 0,
    row_h: u32 = 0,

    fn deinit(self: *ShelfAtlas, allocator: std.mem.Allocator) void {
        self.pixels.deinit(allocator);
    }

    fn ensureHeight(self: *ShelfAtlas, allocator: std.mem.Allocator, h: u32) !void {
        const needed: usize = @as(usize, self.width) * @as(usize, h);
        if (self.pixels.items.len < needed) {
            const old = self.pixels.items.len;
            try self.pixels.resize(allocator, needed);
            @memset(self.pixels.items[old..needed], .{ 0, 0, 0, 0 });
        }
    }

    fn place(self: *ShelfAtlas, allocator: std.mem.Allocator, src: []const Pixel, src_w: u32, src_h: u32) !EntryZon {
        // Clamp dimensions to battle_spell_scene_packet contract (w <= 256, h <= 128).
        const w: u32 = @min(src_w, 256);
        const h: u32 = @min(src_h, 128);
        if (self.cur_x + w > self.width) {
            self.cur_x = 0;
            self.cur_y += self.row_h;
            self.row_h = 0;
        }
        try self.ensureHeight(allocator, self.cur_y + h);
        const ox = self.cur_x;
        const oy = self.cur_y;
        const crop_x = (src_w - w) / 2;
        const crop_y = (src_h - h) / 2;
        for (0..h) |py| {
            for (0..w) |px| {
                self.pixels.items[(oy + py) * self.width + (ox + px)] = src[(crop_y + py) * src_w + (crop_x + px)];
            }
        }
        self.cur_x += w;
        if (h > self.row_h) self.row_h = h;
        return .{
            .x = @intCast(ox),
            .y = @intCast(oy),
            .w = @intCast(w),
            .h = @intCast(h),
            .dx = -@as(i16, @intCast(w / 2)),
            .dy = -@as(i16, @intCast(h / 2)),
        };
    }

    fn finalHeight(self: *const ShelfAtlas) u32 {
        return @max(@as(u32, 16), self.cur_y + self.row_h);
    }
};

fn findMagiOverlay(entries: []const catalog.CatalogEntry, stem: []const u8) ?catalog.CatalogEntry {
    for (entries) |e| {
        if (e.dir) continue;
        if (!std.mem.startsWith(u8, e.path, "CDROM/180_MAGI/")) continue;
        const base = std.fs.path.basename(e.path);
        if (base.len == stem.len + 4 and std.ascii.eqlIgnoreCase(base[0..stem.len], stem) and std.ascii.eqlIgnoreCase(base[stem.len..], ".BIN")) {
            return e;
        }
    }
    return null;
}

fn hasVisiblePixels(pixels: []const Pixel) bool {
    var count: usize = 0;
    for (pixels) |p| {
        if (p[3] != 0) {
            count += 1;
            if (count >= 8) return true;
        }
    }
    return false;
}

/// Extract S2 native rune spell VFX from `CDROM/180_MAGI/` into
/// `battle_dir/spell_effects.png` and `battle_dir/spells.zon`.
pub fn exportSpellVfx(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    magi_raw: ?[]const u8,
    battle_dir: std.Io.Dir,
) !SpellVfxSummary {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var atlas: ShelfAtlas = .{};
    defer atlas.deinit(gpa);

    var entry_list: std.ArrayList(EntryZon) = .empty;
    var piece_list: std.ArrayList([]const u16) = .empty;
    var spell_list: std.ArrayList(SpellZon) = .empty;
    var overlays_decoded: usize = 0;

    for (canonical_spells) |spec| {
        const file_entry = findMagiOverlay(entries, spec.overlay_stem) orelse continue;
        if (file_entry.size == 0 or file_entry.size > 512 * 1024) continue;

        var ov_arena = std.heap.ArenaAllocator.init(gpa);
        defer ov_arena.deinit();
        const oa = ov_arena.allocator();

        const raw = image.extract(io, oa, file_entry.lba, file_entry.size) catch continue;
        const sec_offs = s2_duels.findSectionOffsets(oa, raw, overlay_base) catch continue;
        if (sec_offs.len == 0) continue;

        var spell_pieces: std.ArrayList(u16) = .empty;
        for (sec_offs) |so| {
            if (spell_pieces.items.len >= 6) break;
            var sec = s2_duels.parseRelocatedSection(oa, raw, overlay_base, so) catch continue;
            defer sec.deinit(oa);
            if (sec.pieces.len == 0) continue;
            const stride: usize = @max(@as(usize, 1), sec.pieces.len / 6);
            var pi: usize = 0;
            while (pi < sec.pieces.len and spell_pieces.items.len < 6) : (pi += stride) {
                const img_opt = sec.renderPieceRgba(oa, pi) catch null;
                const img = img_opt orelse continue;
                if (img.width == 0 or img.height == 0 or !hasVisiblePixels(img.pixels)) continue;
                const rect = try atlas.place(gpa, img.pixels, img.width, img.height);
                const eidx: u16 = @intCast(entry_list.items.len);
                try entry_list.append(arena, rect);
                const pidx: u16 = @intCast(piece_list.items.len);
                const one = try arena.dupe(u16, &.{eidx});
                try piece_list.append(arena, one);
                try spell_pieces.append(arena, pidx);
            }
        }
        if (spell_pieces.items.len == 0) continue;
        overlays_decoded += 1;

        const duration: u16 = 48;
        const impact: u16 = 24;
        const samples = try arena.alloc(SampleZon, duration);
        const washes = try arena.alloc(RgbZon, duration);
        for (0..duration) |t| {
            const frame_i = (t * spell_pieces.items.len) / duration;
            const p_idx = spell_pieces.items[@min(frame_i, spell_pieces.items.len - 1)];
            // Grow into impact peak, then hold and fade out cleanly.
            const dist: u32 = if (t <= impact) @intCast(impact - t) else @intCast(t - impact);
            const intensity: u32 = if (dist >= impact) 0 else (impact - dist);
            const scale_q12: i32 = 3072 + @as(i32, @intCast((intensity * 2048) / impact));
            const tint_v: u8 = @intCast(@min(@as(u32, 127), 48 + (intensity * 79) / impact));
            samples[t] = .{
                .visible = true,
                .piece = p_idx,
                .position = .{ 0, 0, -@as(i32, @intCast((t * 16) / duration)) },
                .scale = .{ scale_q12, scale_q12, 4096 },
                .size = scale_q12,
                .tint = .{ tint_v, tint_v, tint_v },
            };
            washes[t] = .{
                @intCast((@as(u32, spec.wash_rgb[0]) * intensity) / impact),
                @intCast((@as(u32, spec.wash_rgb[1]) * intensity) / impact),
                @intCast((@as(u32, spec.wash_rgb[2]) * intensity) / impact),
            };
        }
        const is_group: bool = blk_grp: {
            if (magi_raw) |magi| {
                const stride = 64;
                const off = @as(usize, spec.magi_id) * stride;
                if (off + stride <= magi.len) {
                    const tgt = magi[off + 54];
                    const is_ally = (tgt == 0x10 or tgt == 0x30 or tgt == 0x50);
                    break :blk_grp if (is_ally) (tgt == 0x50) else (tgt == 0x60 or tgt == 0xe0);
                }
            }
            break :blk_grp spec.group;
        };
        const tracks = try arena.dupe([]const SampleZon, &.{samples});
        const objects = try arena.dupe(ObjectZon, &.{.{
            .anchor = if (is_group) .each_target else .target,
            .track = 0,
            .start = 0,
            .blend = .additive,
        }});
        try spell_list.append(arena, .{
            .id = try std.fmt.allocPrint(arena, "s2_magi_{d}", .{spec.magi_id}),
            .name = spec.name,
            .program = .{
                .group = is_group,
                .impact = impact,
                .duration = duration,
                .initial_draws = 0,
                .tracks = tracks,
                .objects = objects,
                .wash = washes,
                .wash_blend = .additive,
            },
        });
    }

    // Also decode S2 Unite VFX (`CDROM/170_UNIT/`) & Monster Special Effects (`CDROM/190_MEFE/`)
    // when present on disc, packing bounded representative animation pieces into the shared atlas.
    const ExtraDir = struct { prefix: []const u8, id_prefix: []const u8, wash: [3]u8, limit: usize };
    const extra_dirs = [_]ExtraDir{
        .{ .prefix = "CDROM/170_UNIT/", .id_prefix = "s2_unit_", .wash = .{ 112, 92, 40 }, .limit = 16 },
        .{ .prefix = "CDROM/190_MEFE/", .id_prefix = "s2_mefe_", .wash = .{ 96, 42, 88 }, .limit = 16 },
    };
    for (extra_dirs) |ed| {
        var added: usize = 0;
        for (entries) |e| {
            if (added >= ed.limit) break;
            if (e.dir or !std.mem.startsWith(u8, e.path, ed.prefix) or !std.mem.endsWith(u8, e.path, ".BIN")) continue;
            if (e.size == 0 or e.size > 512 * 1024) continue;
            var ov_arena = std.heap.ArenaAllocator.init(gpa);
            defer ov_arena.deinit();
            const oa = ov_arena.allocator();
            const raw = image.extract(io, oa, e.lba, e.size) catch continue;
            const sec_offs = s2_duels.findSectionOffsets(oa, raw, overlay_base) catch continue;
            if (sec_offs.len == 0) continue;

            var pieces_buf: std.ArrayList(u16) = .empty;
            for (sec_offs) |so| {
                if (pieces_buf.items.len >= 4) break;
                var sec = s2_duels.parseRelocatedSection(oa, raw, overlay_base, so) catch continue;
                defer sec.deinit(oa);
                if (sec.pieces.len == 0) continue;
                const stride: usize = @max(@as(usize, 1), sec.pieces.len / 4);
                var pi: usize = 0;
                while (pi < sec.pieces.len and pieces_buf.items.len < 4) : (pi += stride) {
                    const img = (sec.renderPieceRgba(oa, pi) catch null) orelse continue;
                    if (img.width == 0 or img.height == 0 or !hasVisiblePixels(img.pixels)) continue;
                    const rect = try atlas.place(gpa, img.pixels, img.width, img.height);
                    const eidx: u16 = @intCast(entry_list.items.len);
                    try entry_list.append(arena, rect);
                    const pidx: u16 = @intCast(piece_list.items.len);
                    try piece_list.append(arena, try arena.dupe(u16, &.{eidx}));
                    try pieces_buf.append(arena, pidx);
                }
            }
            if (pieces_buf.items.len == 0) continue;
            overlays_decoded += 1;
            added += 1;

            const base_name = std.fs.path.basename(e.path);
            const stem = base_name[0 .. base_name.len - 4];
            const duration: u16 = 36;
            const impact: u16 = 18;
            const samples = try arena.alloc(SampleZon, duration);
            const washes = try arena.alloc(RgbZon, duration);
            for (0..duration) |t| {
                const fi = (t * pieces_buf.items.len) / duration;
                const pidx = pieces_buf.items[@min(fi, pieces_buf.items.len - 1)];
                const dist: u32 = if (t <= impact) @intCast(impact - t) else @intCast(t - impact);
                const intensity: u32 = if (dist >= impact) 0 else (impact - dist);
                const scale_q12: i32 = 3072 + @as(i32, @intCast((intensity * 2048) / impact));
                const tv: u8 = @intCast(@min(@as(u32, 127), 48 + (intensity * 79) / impact));
                samples[t] = .{
                    .visible = true,
                    .piece = pidx,
                    .position = .{ 0, 0, -@as(i32, @intCast((t * 12) / duration)) },
                    .scale = .{ scale_q12, scale_q12, 4096 },
                    .size = scale_q12,
                    .tint = .{ tv, tv, tv },
                };
                washes[t] = .{
                    @intCast((@as(u32, ed.wash[0]) * intensity) / impact),
                    @intCast((@as(u32, ed.wash[1]) * intensity) / impact),
                    @intCast((@as(u32, ed.wash[2]) * intensity) / impact),
                };
            }
            try spell_list.append(arena, .{
                .id = try std.fmt.allocPrint(arena, "{s}{s}", .{ ed.id_prefix, stem }),
                .name = try arena.dupe(u8, stem),
                .program = .{
                    .group = true,
                    .impact = impact,
                    .duration = duration,
                    .initial_draws = 0,
                    .tracks = try arena.dupe([]const SampleZon, &.{samples}),
                    .objects = try arena.dupe(ObjectZon, &.{.{ .anchor = .target, .track = 0, .start = 0, .blend = .additive }}),
                    .wash = washes,
                    .wash_blend = .additive,
                },
            });
        }
    }

    if (spell_list.items.len == 0 or entry_list.items.len == 0) return .{};

    const atlas_h = atlas.finalHeight();
    try atlas.ensureHeight(gpa, atlas_h);
    const png_bytes = try rgba_png.encode(gpa, atlas.width, atlas_h, atlas.pixels.items[0 .. @as(usize, atlas.width) * atlas_h]);
    defer gpa.free(png_bytes);
    try battle_dir.writeFile(io, .{ .sub_path = "spell_effects.png", .data = png_bytes });

    const spells_zon = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-spell-scenes/53",
        .atlas = "spell_effects.png",
        .entries = entry_list.items,
        .pieces = piece_list.items,
        .spells = spell_list.items,
    });
    try battle_dir.writeFile(io, .{ .sub_path = "spells.zon", .data = spells_zon });

    return .{
        .overlays_decoded = overlays_decoded,
        .spells_compiled = spell_list.items.len,
        .pieces_packed = piece_list.items.len,
        .atlas_width = atlas.width,
        .atlas_height = atlas_h,
    };
}

test "canonical_spells covers all 48 core S2 rune spells with unique magi IDs" {
    try std.testing.expectEqual(@as(usize, 48), canonical_spells.len);
    for (canonical_spells, 0..) |s, i| {
        try std.testing.expectEqual(@as(u16, @intCast(i + 1)), s.magi_id);
        try std.testing.expect(std.mem.startsWith(u8, s.overlay_stem, "MD0_"));
    }
}
