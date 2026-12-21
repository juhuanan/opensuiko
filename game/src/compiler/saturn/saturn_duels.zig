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
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const lzss = @import("compiler_shared").lzss;
const rgba_png = @import("compiler_shared").rgba_png;
const saturn_color = @import("saturn_color.zig");
const saturn_ments = @import("saturn_ments.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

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

pub const op_lengths = [15]u8{ 1, 1, 9, 2, 2, 1, 2, 1, 1, 2, 4, 1, 4, 2, 2 };
pub const defeat_animation_id: usize = 48;
pub const exchange_ids = [9][]const u8{
    "attack__attack",
    "attack__defend",
    "attack__desperate_attack",
    "defend__attack",
    "defend__defend",
    "defend__desperate_attack",
    "desperate_attack__attack",
    "desperate_attack__defend",
    "desperate_attack__desperate_attack",
};

pub const AnimStep = struct { pose: u8, duration: u8 };
pub const Animation = struct {
    count: u8,
    active: bool,
    loop: bool,
    steps: []const AnimStep,
    total_ticks: u32,
};

pub const ScriptCmd = struct { op: u16, args: []const i16 };

pub const Sample = struct {
    action: i32,
    pose: u8,
    flash: bool,
    visible: bool,
};

pub const RenderRun = struct { ticks: u32, actors: [2]Sample };

pub const DuelHit = struct {
    tick: i32,
    target: []const u8,
    kind: []const u8,
};

pub const OpponentStats = struct {
    maximum_hp: u16,
    hp: u16,
    attack: u16,
    defense: u16,
};

pub const CompiledExchange = struct {
    id: []const u8,
    updates: u32,
    hits: []const DuelHit,
    runs: []const RenderRun,
};

pub const CompiledDuel = struct {
    id: []const u8,
    fighters: [2][]const u8,
    initial_opponent: OpponentStats,
    idle: [2][]const AnimStep,
    defeat: [2][]const AnimStep,
    defeat_updates: [2]u32,
    exchanges: [9]CompiledExchange,
};

fn readScriptBe(allocator: std.mem.Allocator, ovl: []const u8, start: usize) ![]const ScriptCmd {
    var out: std.ArrayList(ScriptCmd) = .empty;
    var off = start;
    for (0..256) |_| {
        if (off + 2 > ovl.len) return error.ScriptOutsideOverlay;
        const op = std.mem.readInt(u16, ovl[off..][0..2], .big);
        if (op >= op_lengths.len) return error.UnknownScriptOpcode;
        const len: usize = op_lengths[op];
        if (off + 2 * len > ovl.len) return error.ScriptOutsideOverlay;
        const args = try allocator.alloc(i16, len - 1);
        for (args, 0..) |*a, i| a.* = std.mem.readInt(i16, ovl[off + 2 + 2 * i ..][0..2], .big);
        try out.append(allocator, .{ .op = op, .args = args });
        off += 2 * len;
        if (op == 0) return out.toOwnedSlice(allocator);
    }
    return error.UnterminatedScript;
}

fn hitKind(flags: i16) ![]const u8 {
    return switch (flags) {
        1 => "normal",
        2 => "defended",
        4 => "desperate_success",
        8 => "desperate_failure",
        else => error.UnsupportedCombatFlags,
    };
}

const VmActor = struct {
    pc: usize = 0,
    poll: bool = false,
    wait: i32 = 0,
    motion: i32 = 0,
    action: i32 = 0,
    flash: bool = false,
    visible: bool = true,
    animation: *const Animation = undefined,
    frame: usize = 0,
    timer: u32 = 0,
    active: bool = false,
    pose: u8 = 0,
};

fn selectAnim(actor: *VmActor, anim: *const Animation) !void {
    if (anim.steps.len == 0) return error.EmptyDuelAnimation;
    actor.animation = anim;
    actor.frame = 0;
    actor.timer = anim.steps[0].duration;
    actor.active = anim.active;
    actor.pose = anim.steps[0].pose;
}

fn tickAnim(actor: *VmActor) void {
    if (!actor.active) return;
    actor.timer = (actor.timer -% 1) & 255;
    if (actor.timer != 0) return;
    if (actor.frame + 1 < actor.animation.count) {
        actor.frame += 1;
    } else if (actor.animation.loop) {
        actor.frame = 0;
    } else {
        actor.active = false;
    }
    if (actor.animation.steps.len != 0) {
        actor.pose = actor.animation.steps[actor.frame].pose;
        actor.timer = actor.animation.steps[actor.frame].duration;
    }
}

fn signalsHas(sigs: []const i16, v: i16) bool {
    for (sigs) |s| if (s == v) return true;
    return false;
}

const PendingHit = struct { tick: i32, player_target: bool, flags: i16 };

fn advanceVm(
    allocator: std.mem.Allocator,
    scripts: *const [2][]const ScriptCmd,
    anims: *const [2][]const Animation,
    dirs: *const [10][8]u8,
    actors: *[2]VmActor,
    signals: *std.ArrayList(i16),
    hits: *std.ArrayList(PendingHit),
    side: usize,
    tick: i32,
) !void {
    const script = scripts[side];
    for (0..256) |_| {
        if (actors[side].pc >= script.len) return error.PcOutsideScript;
        const cmd = script[actors[side].pc];
        var blocked = false;
        switch (cmd.op) {
            0 => return,
            1 => blocked = actors[side].motion > 0,
            2 => actors[side].motion = cmd.args[1],
            3 => {
                actors[side].action = cmd.args[0];
                if (cmd.args[0] < 0 or cmd.args[0] >= dirs.len) return error.DirectionOutsideTable;
                const aidx = dirs[@intCast(cmd.args[0])][2];
                if (aidx >= anims[side].len) return error.AnimationOutsideTable;
                try selectAnim(&actors[side], &anims[side][aidx]);
            },
            4 => {
                if (!actors[side].poll) {
                    actors[side].wait = cmd.args[0];
                    blocked = true;
                } else {
                    actors[side].wait -= 1;
                    blocked = actors[side].wait > 0;
                }
            },
            5 => blocked = actors[side].active,
            6 => {
                blocked = !actors[side].poll;
                if (!blocked) try signals.append(allocator, cmd.args[0]);
            },
            7 => actors[side].flash = true,
            8 => actors[side].flash = false,
            9 => blocked = !signalsHas(signals.items, cmd.args[0]),
            11 => {
                actors[side].visible = false;
                blocked = !actors[side].poll;
            },
            10, 12, 13, 14 => {},
            else => return error.UnsupportedTemporalOpcode,
        }
        if (blocked) {
            actors[side].poll = true;
            return;
        }
        if (cmd.op == 14) {
            try hits.append(allocator, .{ .tick = tick, .player_target = side == 0, .flags = cmd.args[0] });
        }
        actors[side].pc += 1;
        actors[side].poll = false;
    }
    return error.ScriptDidNotYield;
}

/// Compile full duel rules, opponent stats, and multi-frame exchange
/// choreography directly from a Sega Saturn `IKKI.BIN` overlay.
pub fn compileDuel(allocator: std.mem.Allocator, ovl: []const u8, spec: DuelSpec) !CompiledDuel {
    if (spec.table_off < 0xD7C or spec.table_off + 0x50 > ovl.len) return error.InvalidDuelOverlay;

    // 1. Parse both fighters' 49 pose animations from ctx + 20.
    var anims: [2][]const Animation = undefined;
    for (0..2) |side| {
        const ctx_va = std.mem.readInt(u32, ovl[spec.table_off + 12 + side * 4 ..][0..4], .big);
        const ctx = try vaOff(ovl.len, ctx_va);
        const ne = std.mem.readInt(u16, ovl[ctx..][0..2], .big);
        const nf = std.mem.readInt(u16, ovl[ctx + 2 ..][0..2], .big);
        const anim_tbl_va = std.mem.readInt(u32, ovl[ctx + 20 ..][0..4], .big);
        const anim_tbl = try vaOff(ovl.len, anim_tbl_va);
        const list = try allocator.alloc(Animation, nf);
        for (list, 0..) |*a, ai| {
            const a_va = std.mem.readInt(u32, ovl[anim_tbl + ai * 4 ..][0..4], .big);
            const a_off = try vaOff(ovl.len, a_va);
            const cnt = ovl[a_off];
            const flg = ovl[a_off + 1];
            const steps = try allocator.alloc(AnimStep, cnt);
            var tot: u32 = 0;
            for (steps, 0..) |*st, k| {
                const pose = ovl[a_off + 4 + 2 * k];
                const dur = ovl[a_off + 5 + 2 * k];
                if (pose >= ne or dur == 0) return error.InvalidAnimationStep;
                st.* = .{ .pose = pose, .duration = dur };
                tot += dur;
            }
            a.* = .{ .count = cnt, .active = (flg & 1) != 0, .loop = (flg & 2) != 0, .steps = steps, .total_ticks = tot };
        }
        anims[side] = list;
    }

    // 2. Direction table (10 x 8 bytes at table_off - 0xD7C).
    const pa = spec.table_off - 0xD7C;
    var dirs: [10][8]u8 = undefined;
    for (0..10) |di| @memcpy(&dirs[di], ovl[pa + di * 8 ..][0..8]);

    // 3. Opponent initial stats (at table_off + 0x1C: max_hp, hp, 14*u16, attack, defense).
    const st_off = spec.table_off + 0x1C;
    const opp: OpponentStats = .{
        .maximum_hp = std.mem.readInt(u16, ovl[st_off..][0..2], .big),
        .hp = std.mem.readInt(u16, ovl[st_off + 2 ..][0..2], .big),
        .attack = std.mem.readInt(u16, ovl[st_off + 32 ..][0..2], .big),
        .defense = std.mem.readInt(u16, ovl[st_off + 34 ..][0..2], .big),
    };

    // 4. Execute the synchronous paired duel VM across all 9 exchanges.
    const script_tbl_offs = [2]usize{ spec.table_off - 0x228, spec.table_off - 0x200 };
    var exchanges: [9]CompiledExchange = undefined;
    for (1..10) |outcome| {
        var scripts: [2][]const ScriptCmd = undefined;
        for (0..2) |side| {
            const p_va = std.mem.readInt(u32, ovl[script_tbl_offs[side] + outcome * 4 ..][0..4], .big);
            scripts[side] = try readScriptBe(allocator, ovl, try vaOff(ovl.len, p_va));
        }

        var actors = [2]VmActor{ .{}, .{} };
        for (&actors, 0..) |*act, side| try selectAnim(act, &anims[side][dirs[0][2]]);
        var signals: std.ArrayList(i16) = .empty;
        defer signals.deinit(allocator);
        var pending: std.ArrayList(PendingHit) = .empty;
        defer pending.deinit(allocator);
        var runs: std.ArrayList(RenderRun) = .empty;

        for (0..2) |side| try advanceVm(allocator, &scripts, &anims, &dirs, &actors, &signals, &pending, side, -1);

        var updates: u32 = 0;
        for (0..1000) |tick| {
            for (0..2) |side| {
                try advanceVm(allocator, &scripts, &anims, &dirs, &actors, &signals, &pending, side, @intCast(tick));
                if (actors[side].motion > 0) actors[side].motion -= 1;
            }
            for (&actors) |*act| tickAnim(act);

            var sample: [2]Sample = undefined;
            for (actors, &sample) |act, *out| out.* = .{
                .action = act.action,
                .pose = act.pose,
                .flash = act.flash,
                .visible = act.visible,
            };
            if (runs.items.len != 0 and std.meta.eql(runs.items[runs.items.len - 1].actors, sample)) {
                runs.items[runs.items.len - 1].ticks += 1;
            } else {
                try runs.append(allocator, .{ .ticks = 1, .actors = sample });
            }

            if (scripts[0][actors[0].pc].op == 0 and scripts[1][actors[1].pc].op == 0) {
                updates = @intCast(tick + 1);
                break;
            }
        }
        if (updates == 0) return error.DuelExchangeDidNotFinish;

        const hits = try allocator.alloc(DuelHit, pending.items.len);
        for (pending.items, hits) |h, *dst| {
            dst.* = .{
                .tick = h.tick,
                .target = if (h.player_target) spec.fighters[0] else spec.fighters[1],
                .kind = try hitKind(h.flags),
            };
        }

        exchanges[outcome - 1] = .{
            .id = exchange_ids[outcome - 1],
            .updates = updates,
            .hits = hits,
            .runs = try runs.toOwnedSlice(allocator),
        };
    }

    return .{
        .id = spec.id,
        .fighters = spec.fighters,
        .initial_opponent = opp,
        .idle = .{ anims[0][dirs[0][2]].steps, anims[1][dirs[0][2]].steps },
        .defeat = .{ anims[0][defeat_animation_id].steps, anims[1][defeat_animation_id].steps },
        .defeat_updates = .{ anims[0][defeat_animation_id].total_ticks, anims[1][defeat_animation_id].total_ticks },
        .exchanges = exchanges,
    };
}

test "vaOff rejects pointers below overlay_base or beyond length" {
    try std.testing.expectEqual(@as(usize, 0x100), try vaOff(0x200, overlay_base + 0x100));
    try std.testing.expectError(error.InvalidDuelPointer, vaOff(0x200, overlay_base - 4));
    try std.testing.expectError(error.InvalidDuelPointer, vaOff(0x200, overlay_base + 0x200));
}
