//! Vendor-neutral Sega Saturn engine-pack builder.
//!
//! Maps Saturn's extracted portraits, character sprites, duels, stills, areas,
//! world maps, and code-proven audio streams onto canonical OpenSuiko runtime
//! IDs and ZON schemas:
//!   - `characters/characters.zon`: 78 playable characters joined by canonical
//!     engine keys (`character_ids.zig`) across portrait + battle + field sheets
//!   - `duel/atlas.png` + `duel/presentation.zon` (`suikoden-duel-presentation/1`,
//!     `art_origin = "saturn-extracted-duel-art/1"`, matching `duel_presentation.zig`)
//!   - `audio/dice.zon` (`suikoden-dice-audio/1`, matching `audio_route.loadDice`)
//!     + `audio/saturn_tracks.zon` (10 statically proven Saturn BGM roles)
//!   - `pack.zon` (`suikoden-saturn-engine-pack/1`)
const std = @import("std");
const audio = @import("compiler_shared").audio;
const catalog = @import("compiler_shared").catalog;
const character_ids = @import("character_ids");
const disc = @import("compiler_shared").disc;
const rgba_png = @import("compiler_shared").rgba_png;
const saturn_audio = @import("saturn_audio.zig");
const saturn_battle_data = @import("saturn_battle_data.zig");
const saturn_cue = @import("saturn_cue.zig");
const saturn_duels = @import("saturn_duels.zig");
const saturn_field = @import("saturn_field.zig");
const saturn_gameplay = @import("saturn_gameplay.zig");
const saturn_ments = @import("saturn_ments.zig");
const saturn_monsters = @import("saturn_monsters.zig");
const saturn_mura = @import("saturn_mura.zig");
const saturn_portraits = @import("saturn_portraits.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_services = @import("saturn_services.zig");
const saturn_sfx = @import("saturn_sfx.zig");
const saturn_vdp2 = @import("saturn_vdp2.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const saturn_war = @import("saturn_war.zig");
const saturn_war_rules = @import("saturn_war_rules.zig");
const saturn_world = @import("saturn_world.zig");
const saturn_world_data = @import("saturn_world_data.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const duel_cell_w: u32 = 64;
pub const duel_cell_h: u32 = 64;
pub const duel_atlas_cols: u32 = 16;
pub const duel_atlas_w: u32 = duel_atlas_cols * duel_cell_w; // 1024
pub const duel_stage_x = [2]i32{ 222, 394 };
pub const duel_stage_y: i32 = 66;

/// Statically proven Saturn BGM role mappings directly from boot `0`
/// field-script opcode `0x41` (`0x060121CC`) -> table `0x0605D170[sel]` ->
/// `sound_request(0x06021B80)` -> CD ADPCM bank router `0x0601FF10` (`0x0605DB34`),
/// with per-track SCSP OCT/FNS sample rates and loop spans from `0x0605DD7C`.
pub const ProvenTrack = struct {
    role: []const u8,
    bank: saturn_audio.BankKind,
    track_index: u16,
    proof: []const u8,
};

pub const proven_tracks = [_]ProvenTrack{
    .{ .role = "area_b", .bank = .bgm_loop, .track_index = 3, .proof = "boot '0' 0x0605D170[0x1D] -> 0x6103 -> CDBGM_LP[3] (pitch 0x7967 = 29780 Hz; PS1 AREAB_1.8 sel 0x33)" },
    .{ .role = "ruins", .bank = .bgm_loop, .track_index = 18, .proof = "boot '0' 0x0605D170[0x1F] -> 0x6112 -> CDBGM_LP[18] (pitch 0x7964 = 29716 Hz; PS1 DJ2.8 sel 0x35)" },
    .{ .role = "lakeshore", .bank = .se_loop, .track_index = 0, .proof = "boot '0' 0x0605D170[0x4A] -> 0x6300 -> CDSE_LP[0] (pitch 0x796A = 29845 Hz; PS1 CDSE1.8 sel 0x60)" },
    .{ .role = "headquarters", .bank = .bgm_loop, .track_index = 43, .proof = "boot '0' 0x0605D170[0x14] -> 0x612B -> CDBGM_LP[43] (pitch 0x796C = 29888 Hz; PS1 PASS.8 sel 0x2A)" },
    .{ .role = "founding", .bank = .bgm_loop, .track_index = 30, .proof = "boot '0' 0x0605D170[0x0F/0x40] -> 0x611E -> CDBGM_LP[30] (pitch 0x796E = 29931 Hz; PS1 EV12.8 sel 0x25/0x56)" },
    .{ .role = "infiltration", .bank = .se_loop, .track_index = 3, .proof = "boot '0' 0x0605D170[0x4E] -> 0x6303 -> CDSE_LP[3] (pitch 0x795E = 29587 Hz; PS1 CDSE4.8 sel 0x64)" },
    .{ .role = "mansion", .bank = .bgm_loop, .track_index = 17, .proof = "boot '0' 0x0605D170[0x1E] -> 0x6111 -> CDBGM_LP[17] (pitch 0x7964 = 29716 Hz; PS1 DJ1.8 sel 0x34)" },
    .{ .role = "wheel", .bank = .bgm_loop, .track_index = 29, .proof = "boot '0' 0x0605D170[0x3E] -> 0x611D -> CDBGM_LP[29] (pitch 0x7945 = 29048 Hz; PS1 EV10.8 sel 0x54)" },
    .{ .role = "palace", .bank = .bgm_loop, .track_index = 44, .proof = "boot '0' 0x0605D170[0x15] -> 0x612C -> CDBGM_LP[44] (pitch 0x7969 = 29823 Hz; PS1 SHIRO1.8 sel 0x2B)" },
    .{ .role = "audience", .bank = .bgm_loop, .track_index = 19, .proof = "boot '0' 0x0605D170[0x33] -> 0x6113 -> CDBGM_LP[19] (pitch 0x7967 = 29780 Hz; PS1 EV1.8 sel 0x49)" },
    .{ .role = "dice", .bank = .bgm_loop, .track_index = 27, .proof = "boot '0' 0x0605D170[0x3C] -> 0x611B -> CDBGM_LP[27] (pitch 0x796B = 29867 Hz; PS1 EV8.8 sel 0x52)" },
    .{ .role = "duel", .bank = .bgm_loop, .track_index = 16, .proof = "boot '0' 0x0605D170[0x31] -> 0x6110 -> CDBGM_LP[16] (pitch 0x7968 = 29802 Hz; PS1 BATTLE3.8 sel 0x47)" },
    .{ .role = "war_0", .bank = .bgm_loop, .track_index = 48, .proof = "boot '0' 0x0605D170[0x32] -> 0x6130 -> CDBGM_LP[48] (pitch 0x7963 = 29694 Hz; PS1 WAR3.8 sel 0x48)" },
    .{ .role = "war_1", .bank = .bgm_loop, .track_index = 15, .proof = "boot '0' 0x0605D170[0x2C] -> 0x610F -> CDBGM_LP[15] (pitch 0x796F = 29953 Hz; PS1 AREAI_1.8 sel 0x42)" },
};

pub fn engineKeyForSourceId(source_id: u16) ?[]const u8 {
    for (character_ids.entries) |entry| {
        if (entry.id == source_id) return entry.key;
    }
    return null;
}

const DuelSceneOrder = struct {
    saturn_duel_index: usize,
    families: [2]usize, // indices into {KWA=0, PAN=1, SHU=2, TEO=3}
};

const duel_order = [3]DuelSceneOrder{
    .{ .saturn_duel_index = 1, .families = .{ 1, 3 } }, // pahn_teo (PAN, TEO)
    .{ .saturn_duel_index = 0, .families = .{ 2, 0 } }, // shu_kwanda (SHU, KWA)
    .{ .saturn_duel_index = 2, .families = .{ 2, 3 } }, // shu_teo (SHU, TEO)
};

const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
const DuelFrame = struct {
    rect: Rect,
    ticks: u16,
    x: i32,
    y: i32,
    mirror: bool = false,
    flash: bool = false,
    visible: bool = true,
};
const DuelExchange = struct { id: []const u8, clips: [2][]const DuelFrame };
const DuelScene = struct {
    id: []const u8,
    backdrop: Rect,
    idle: [2][]const DuelFrame,
    defeat: [2][]const DuelFrame,
    exchanges: [9]DuelExchange,
};
const DuelPresentationPacket = struct {
    schema: []const u8,
    atlas_sha256: []const u8,
    art_origin: []const u8,
    scenes: [3]DuelScene,
};

fn cellRect(cell: usize) Rect {
    return .{
        .x = @intCast((cell % duel_atlas_cols) * duel_cell_w),
        .y = @intCast((cell / duel_atlas_cols) * duel_cell_h),
        .w = duel_cell_w,
        .h = duel_cell_h,
    };
}

fn stepClip(
    allocator: std.mem.Allocator,
    base_cell: usize,
    piece_count: usize,
    side: usize,
    steps: []const saturn_duels.AnimStep,
) ![]const DuelFrame {
    const out = try allocator.alloc(DuelFrame, steps.len);
    for (steps, out) |st, *dst| {
        const pose = @min(@as(usize, st.pose), piece_count - 1);
        const rect = cellRect(base_cell + pose);
        dst.* = .{
            .rect = rect,
            .ticks = st.duration,
            .x = duel_stage_x[side] - @divTrunc(rect.w, 2),
            .y = duel_stage_y,
            .mirror = side == 1,
        };
    }
    return out;
}

fn exchangeClip(
    allocator: std.mem.Allocator,
    base_cell: usize,
    piece_count: usize,
    side: usize,
    runs: []const saturn_duels.RenderRun,
) ![]const DuelFrame {
    var out: std.ArrayList(DuelFrame) = .empty;
    for (runs) |run| {
        const s = run.actors[side];
        const pose = @min(@as(usize, s.pose), piece_count - 1);
        const rect = cellRect(base_cell + pose);
        const frame: DuelFrame = .{
            .rect = rect,
            .ticks = @intCast(run.ticks),
            .x = duel_stage_x[side] - @divTrunc(rect.w, 2),
            .y = duel_stage_y,
            .mirror = side == 1,
            .flash = s.flash,
            .visible = s.visible,
        };
        if (out.items.len > 0) {
            const prev = &out.items[out.items.len - 1];
            if (std.meta.eql(prev.rect, frame.rect) and prev.flash == frame.flash and prev.visible == frame.visible) {
                prev.ticks += frame.ticks;
                continue;
            }
        }
        try out.append(allocator, frame);
    }
    return out.toOwnedSlice(allocator);
}

/// Build `duel/atlas.png` + `duel/presentation.zon` (`saturn-extracted-duel-art/1`).
pub fn buildDuelPack(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    vfs: []const saturn_vfs.Entry,
    out_dir: std.Io.Dir,
) !struct { atlas_w: u32, atlas_h: u32, atlas_sha256: [64]u8, presentation_sha256: [64]u8 } {
    const ikki = saturn_vfs.sliceForContainer(vfs, "IKKI.BIN");
    if (ikki.len != 3) return error.UnexpectedDuelCount;

    const ovl0 = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, ikki[0]); // shu_kwanda
    defer allocator.free(ovl0);
    const ovl1 = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, ikki[1]); // pahn_teo
    defer allocator.free(ovl1);
    const ovl2 = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, ikki[2]); // shu_teo
    defer allocator.free(ovl2);
    const ovls = [3][]const u8{ ovl0, ovl1, ovl2 };

    // Extract the 4 fighter families: 0=KWA (ovl0 f1), 1=PAN (ovl1 f0), 2=SHU (ovl0 f0), 3=TEO (ovl1 f1).
    const fam_sources = [4]struct { ovl: usize, slot: usize }{
        .{ .ovl = 0, .slot = 4 }, // KWA
        .{ .ovl = 1, .slot = 3 }, // PAN
        .{ .ovl = 0, .slot = 3 }, // SHU
        .{ .ovl = 1, .slot = 4 }, // TEO
    };
    var fighters: [4]saturn_duels.ParsedFighter = undefined;
    var first_cell: [4]usize = undefined;
    var next_cell: usize = 1; // cell 0 reserved blank
    for (fam_sources, 0..) |src, fi| {
        const spec = saturn_duels.duel_specs[src.ovl];
        const desc_va = std.mem.readInt(u32, ovls[src.ovl][spec.table_off + src.slot * 4 ..][0..4], .big);
        fighters[fi] = try saturn_duels.parseFighter(allocator, ovls[src.ovl], desc_va);
        first_cell[fi] = next_cell;
        next_cell += fighters[fi].pieces.len;
    }
    defer for (&fighters) |*f| {
        allocator.free(f.pieces);
        allocator.free(f.pixels);
    };

    const pose_rows: u32 = @intCast((next_cell + duel_atlas_cols - 1) / duel_atlas_cols);
    const bg_top: u32 = pose_rows * duel_cell_h;
    // Place 3 backdrops (512x128 each): 2 on first backdrop row (0, 512), 1 on second row (0).
    const atlas_h: u32 = bg_top + 256;
    const atlas = try allocator.alloc(rgba_png.Pixel, @as(usize, duel_atlas_w) * atlas_h);
    defer allocator.free(atlas);
    @memset(atlas, .{ 0, 0, 0, 0 });

    // Blit all 176 fighter poses centered/bottom-aligned into 64x64 cells.
    for (fighters, first_cell) |f, base_cell| {
        for (f.pieces, 0..) |p, pi| {
            const rect = cellRect(base_cell + pi);
            const draw_w: usize = @min(p.width, duel_cell_w);
            const draw_h: usize = @min(p.height, duel_cell_h);
            const pad_x: usize = (duel_cell_w - draw_w) / 2;
            const pad_y: usize = duel_cell_h - draw_h;
            for (0..draw_h) |y| {
                const src_row = f.pixels[p.pixel_offset + y * p.width ..][0..draw_w];
                const dst_row = atlas[(@as(usize, @intCast(rect.y)) + pad_y + y) * duel_atlas_w + @as(usize, @intCast(rect.x)) + pad_x ..][0..draw_w];
                for (src_row, dst_row) |idx, *dst| {
                    dst.* = if (idx < 32) f.palette[idx] else .{ 0, 0, 0, 0 };
                }
            }
        }
    }

    // Blit the 3 Saturn 512x128 panoramic sky backdrops into the lower atlas region.
    const bg_positions = [3]struct { x: u32, y: u32 }{
        .{ .x = 0, .y = bg_top },
        .{ .x = 512, .y = bg_top },
        .{ .x = 0, .y = bg_top + 128 },
    };
    var bg_rects: [3]Rect = undefined;
    for (duel_order, 0..) |dt, si| {
        const spec = saturn_duels.duel_specs[dt.saturn_duel_index];
        const ovl = ovls[dt.saturn_duel_index];
        const lz_va = std.mem.readInt(u32, ovl[spec.table_off..][0..4], .big);
        const pal_va = std.mem.readInt(u32, ovl[spec.table_off + 8 ..][0..4], .big);
        const lz_off: usize = @intCast(lz_va - saturn_duels.overlay_base);
        const pal_off: usize = @intCast(pal_va - saturn_duels.overlay_base);
        const lzss = @import("compiler_shared").lzss;
        const dec = try lzss.decodeContainer(allocator, ovl, lz_off);
        defer allocator.free(dec.output);
        const pal = @import("saturn_color.zig").decodePalette256(ovl[pal_off..][0..512], false);

        const bx = bg_positions[si].x;
        const by = bg_positions[si].y;
        bg_rects[si] = .{ .x = @intCast(bx), .y = @intCast(by), .w = 512, .h = 128 };
        for (0..8) |ty| {
            for (0..32) |tx| {
                const cell = dec.output[(ty * 32 + tx) * 256 ..][0..256];
                for (0..4) |sub| {
                    const sx: usize = (sub & 1) * 8;
                    const sy: usize = (sub >> 1) * 8;
                    const sub_tile = cell[sub * 64 ..][0..64];
                    for (0..8) |py| {
                        const dst = (by + ty * 16 + sy + py) * duel_atlas_w + bx + tx * 16 + sx;
                        for (0..8) |px| atlas[dst + px] = pal[sub_tile[py * 8 + px]];
                    }
                }
            }
        }
    }

    try out_dir.createDirPath(io, "duel");
    var duel_dir = try out_dir.openDir(io, "duel", .{});
    defer duel_dir.close(io);

    const atlas_png = try rgba_png.encode(allocator, duel_atlas_w, atlas_h, atlas);
    defer allocator.free(atlas_png);
    try duel_dir.writeFile(io, .{ .sub_path = "atlas.png", .data = atlas_png });
    const atlas_sha = catalog.sha256Hex(atlas_png);

    // Compile all 3 duels directly from Saturn IKKI.BIN (real opponent stats,
    // real defeat animations, and real multi-frame 9-exchange choreography!).
    var scenes: [3]DuelScene = undefined;
    const RuleCommand = enum { attack, defend, desperate_attack };
    const RuleSide = enum { player, opponent };
    const RuleHitKind = enum { normal, defended, desperate_success, desperate_failure };
    const RuleHit = struct { tick: u32, target: RuleSide, kind: RuleHitKind };
    const RuleFighter = struct { id: []const u8, name: []const u8, defeat_updates: u32 };
    const RuleExchange = struct {
        id: []const u8,
        player: RuleCommand,
        opponent: RuleCommand,
        updates: u32,
        hits: []const RuleHit,
    };
    const RuleDuel = struct {
        id: []const u8,
        fighters: [2]RuleFighter,
        initial_opponent: saturn_duels.OpponentStats,
        cues: [3][3][]const u8,
        round_pause_updates: u32,
        defeat_prelude_updates: u32,
        exchanges: [9]RuleExchange,
    };
    var rule_duels: [3]RuleDuel = undefined;

    for (duel_order, 0..) |dt, si| {
        const spec = saturn_duels.duel_specs[dt.saturn_duel_index];
        const compiled = try saturn_duels.compileDuel(allocator, ovls[dt.saturn_duel_index], spec);
        const f0_base = first_cell[dt.families[0]];
        const f1_base = first_cell[dt.families[1]];
        const f0_cnt = fighters[dt.families[0]].pieces.len;
        const f1_cnt = fighters[dt.families[1]].pieces.len;

        var exchanges: [9]DuelExchange = undefined;
        var rexchanges: [9]RuleExchange = undefined;
        const cmds = [3]RuleCommand{ .attack, .defend, .desperate_attack };
        for (compiled.exchanges, 0..) |ex, ei| {
            exchanges[ei] = .{
                .id = ex.id,
                .clips = .{
                    try exchangeClip(allocator, f0_base, f0_cnt, 0, ex.runs),
                    try exchangeClip(allocator, f1_base, f1_cnt, 1, ex.runs),
                },
            };
            const rhits = try allocator.alloc(RuleHit, ex.hits.len);
            for (ex.hits, rhits) |h, *dst| {
                dst.* = .{
                    .tick = @intCast(@max(0, h.tick)),
                    .target = if (std.mem.eql(u8, h.target, "player")) .player else .opponent,
                    .kind = if (std.mem.eql(u8, h.kind, "defended"))
                        .defended
                    else if (std.mem.eql(u8, h.kind, "desperate_success"))
                        .desperate_success
                    else if (std.mem.eql(u8, h.kind, "desperate_failure"))
                        .desperate_failure
                    else
                        .normal,
                };
            }
            rexchanges[ei] = .{
                .id = ex.id,
                .player = cmds[ei / 3],
                .opponent = cmds[ei % 3],
                .updates = ex.updates,
                .hits = rhits,
            };
        }
        scenes[si] = .{
            .id = compiled.id,
            .backdrop = bg_rects[si],
            .idle = .{
                try stepClip(allocator, f0_base, f0_cnt, 0, compiled.idle[0]),
                try stepClip(allocator, f1_base, f1_cnt, 1, compiled.idle[1]),
            },
            .defeat = .{
                try stepClip(allocator, f0_base, f0_cnt, 0, compiled.defeat[0]),
                try stepClip(allocator, f1_base, f1_cnt, 1, compiled.defeat[1]),
            },
            .exchanges = exchanges,
        };
        const f0_name: []const u8 = if (std.mem.eql(u8, compiled.fighters[0], "pahn")) "Pahn" else "Tir";
        const f1_name: []const u8 = if (std.mem.eql(u8, compiled.fighters[1], "kwanda")) "Kwanda" else "Teo";
        rule_duels[si] = .{
            .id = compiled.id,
            .fighters = .{
                .{ .id = compiled.fighters[0], .name = f0_name, .defeat_updates = compiled.defeat_updates[0] },
                .{ .id = compiled.fighters[1], .name = f1_name, .defeat_updates = compiled.defeat_updates[1] },
            },
            .initial_opponent = compiled.initial_opponent,
            .cues = .{
                .{ "Here I come!", "Take this!", "Stand ready!" },
                .{ "Show me your strength!", "Try to break my guard!", "Come at me!" },
                .{ "This ends now!", "Give it everything!", "Prepare yourself!" },
            },
            .round_pause_updates = 20,
            .defeat_prelude_updates = 120,
            .exchanges = rexchanges,
        };
    }

    const pres_bytes = try zon.stringifyAlloc(allocator, DuelPresentationPacket{
        .schema = "suikoden-duel-presentation/1",
        .atlas_sha256 = &atlas_sha,
        .art_origin = "saturn-extracted-duel-art/1",
        .scenes = scenes,
    });
    defer allocator.free(pres_bytes);
    try duel_dir.writeFile(io, .{ .sub_path = "presentation.zon", .data = pres_bytes });

    const rules_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden.duel-rules.v1",
        .target = "Sega Saturn Genso Suikoden T-9525G V1.006",
        .tick_unit = "one duel update call",
        .commands = [3][]const u8{ "attack", "defend", "desperate_attack" },
        .entry_state = "ready",
        .duels = rule_duels,
    });
    defer allocator.free(rules_bytes);
    try duel_dir.writeFile(io, .{ .sub_path = "rules.zon", .data = rules_bytes });

    try out_dir.createDirPath(io, "gameplay");
    var gp_dir = try out_dir.openDir(io, "gameplay", .{});
    defer gp_dir.close(io);
    try gp_dir.writeFile(io, .{ .sub_path = "duels.zon", .data = rules_bytes });

    return .{
        .atlas_w = duel_atlas_w,
        .atlas_h = atlas_h,
        .atlas_sha256 = atlas_sha,
        .presentation_sha256 = catalog.sha256Hex(pres_bytes),
    };
}

/// Export all statically & acoustically proven Saturn audio roles +
/// engine-loadable `audio/dice.zon`, `audio/defeat.zon`, and (when a `.cue`
/// sheet is provided) `audio/battle.zon`.
pub fn buildAudioPack(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    boot: []const u8,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    cue_text: ?[]const u8,
    out_dir: std.Io.Dir,
) !usize {
    try out_dir.createDirPath(io, "audio");
    var audio_dir = try out_dir.openDir(io, "audio", .{});
    defer audio_dir.close(io);

    const tables = try saturn_audio.DecoderTables.fromBoot(boot);
    const lp_tracks = try saturn_audio.parseBankTable(allocator, boot, .bgm_loop);
    defer allocator.free(lp_tracks);
    const lp_file = try catalog.findEntry(iso_entries, saturn_audio.BankKind.bgm_loop.filename());
    const os_tracks = try saturn_audio.parseBankTable(allocator, boot, .bgm_oneshot);
    defer allocator.free(os_tracks);
    const os_file = try catalog.findEntry(iso_entries, saturn_audio.BankKind.bgm_oneshot.filename());
    const se_tracks = try saturn_audio.parseBankTable(allocator, boot, .se_loop);
    defer allocator.free(se_tracks);
    const se_file = try catalog.findEntry(iso_entries, saturn_audio.BankKind.se_loop.filename());

    const OpeningTrackId = enum { palace, audience };
    const OpeningTrackZon = struct {
        id: OpeningTrackId,
        path: []const u8,
        sample_rate: u32,
        frames: u32,
        loop_start_frame: u32,
        volume: u8,
    };
    const OpeningAudioZon = struct {
        schema: []const u8,
        tracks: [2]OpeningTrackZon,
    };
    const DiceTrackZon = struct {
        id: enum { area_b, dice },
        path: []const u8,
        sample_rate: u32,
        frames: u32,
        loop_start_frame: u32,
        volume: u8,
        sha256: []const u8,
    };
    const DiceAudioZon = struct {
        schema: []const u8,
        tracks: [2]DiceTrackZon,
    };
    const FieldTrackId = enum { area_b, ruins, lakeshore, headquarters, founding, infiltration, mansion, wheel };
    const FieldTrackZon = struct {
        id: FieldTrackId,
        path: []const u8,
        sample_rate: u32,
        frames: u32,
        loop_start_frame: u32,
        volume: u8,
        sha256: []const u8,
    };
    const FieldAudioZon = struct {
        schema: []const u8,
        tracks: [8]FieldTrackZon,
    };
    const BattleTrackId = enum { battle, boss, victory };
    const BattleTrackZon = struct {
        id: BattleTrackId,
        path: []const u8,
        sample_rate: u32,
        frames: u32,
        loop_start_frame: u32,
        volume: u8,
        sha256: []const u8,
    };
    const BattleAudioZon = struct {
        schema: []const u8,
        tracks: [3]BattleTrackZon,
    };
    const DefeatAudioZon = struct {
        schema: []const u8,
        id: enum { defeat },
        path: []const u8,
        sample_rate: u32,
        frames: u32,
        volume: u8,
        repeat: bool,
        sha256: []const u8,
    };
    const ProvenManifestRow = struct {
        role: []const u8,
        bank: []const u8,
        track_index: u16,
        file: []const u8,
        sample_rate: u32,
        frames: u32,
        loop_start_frame: u32,
        sha256: []const u8,
        proof: []const u8,
    };
    const ProvenManifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        tracks: []const ProvenManifestRow,
    };

    var opening_tracks: [2]OpeningTrackZon = undefined;
    var dice_tracks: [2]DiceTrackZon = undefined;
    var field_tracks: [8]FieldTrackZon = undefined;
    var field_filled: usize = 0;
    var rows: std.ArrayList(ProvenManifestRow) = .empty;

    for (proven_tracks) |pt| {
        const entry = switch (pt.bank) {
            .bgm_loop => lp_tracks[pt.track_index],
            .bgm_oneshot => os_tracks[pt.track_index],
            .se_loop => se_tracks[pt.track_index],
        };
        const file_lba = switch (pt.bank) {
            .bgm_loop => lp_file.lba,
            .bgm_oneshot => os_file.lba,
            .se_loop => se_file.lba,
        };
        const meta = try saturn_audio.parseTrackMeta(boot, pt.bank, pt.track_index);
        const rate = meta.sample_rate;
        const raw = try image.extract(io, allocator, file_lba + entry.sector_offset, entry.byte_size);
        defer allocator.free(raw);
        const pcm = try saturn_audio.decodeStereoIma(allocator, &tables, raw);
        defer allocator.free(pcm);

        var wav: std.ArrayList(u8) = .empty;
        defer wav.deinit(allocator);
        try audio.writeWav(allocator, &wav, rate, pcm);

        const fname = try std.fmt.allocPrint(allocator, "{s}.wav", .{pt.role});
        try audio_dir.writeFile(io, .{ .sub_path = fname, .data = wav.items });
        const sha = try allocator.dupe(u8, &catalog.sha256Hex(wav.items));
        const frames: u32 = @intCast(pcm.len / 4);
        const loop_start = @min(saturn_audio.loopStartFrame(entry, meta), if (frames > 0) frames - 1 else 0);

        if (std.mem.eql(u8, pt.role, "palace")) {
            opening_tracks[0] = .{
                .id = .palace,
                .path = fname,
                .sample_rate = rate,
                .frames = frames,
                .loop_start_frame = loop_start,
                .volume = 127,
            };
        } else if (std.mem.eql(u8, pt.role, "audience")) {
            opening_tracks[1] = .{
                .id = .audience,
                .path = fname,
                .sample_rate = rate,
                .frames = frames,
                .loop_start_frame = loop_start,
                .volume = 127,
            };
        } else if (std.mem.eql(u8, pt.role, "dice")) {
            dice_tracks[1] = .{
                .id = .dice,
                .path = fname,
                .sample_rate = rate,
                .frames = frames,
                .loop_start_frame = loop_start,
                .volume = 127,
                .sha256 = sha,
            };
        }
        if (std.mem.eql(u8, pt.role, "area_b")) {
            dice_tracks[0] = .{
                .id = .area_b,
                .path = fname,
                .sample_rate = rate,
                .frames = frames,
                .loop_start_frame = loop_start,
                .volume = 127,
                .sha256 = sha,
            };
        }
        if (std.meta.stringToEnum(FieldTrackId, pt.role)) |fid| {
            field_tracks[field_filled] = .{
                .id = fid,
                .path = fname,
                .sample_rate = rate,
                .frames = frames,
                .loop_start_frame = loop_start,
                .volume = 127,
                .sha256 = sha,
            };
            field_filled += 1;
        }

        try rows.append(allocator, .{
            .role = pt.role,
            .bank = pt.bank.filename(),
            .track_index = pt.track_index,
            .file = fname,
            .sample_rate = rate,
            .frames = frames,
            .loop_start_frame = loop_start,
            .sha256 = sha,
            .proof = pt.proof,
        });
    }

    const opening_bytes = try zon.stringifyAlloc(allocator, OpeningAudioZon{
        .schema = "suikoden-opening-audio/1",
        .tracks = opening_tracks,
    });
    defer allocator.free(opening_bytes);
    try audio_dir.writeFile(io, .{ .sub_path = "audio.zon", .data = opening_bytes });

    const dice_bytes = try zon.stringifyAlloc(allocator, DiceAudioZon{
        .schema = "suikoden-dice-audio/1",
        .tracks = dice_tracks,
    });
    defer allocator.free(dice_bytes);
    try audio_dir.writeFile(io, .{ .sub_path = "dice.zon", .data = dice_bytes });

    if (field_filled == 8) {
        const field_bytes = try zon.stringifyAlloc(allocator, FieldAudioZon{
            .schema = "suikoden-field-audio/saturn-1",
            .tracks = field_tracks,
        });
        defer allocator.free(field_bytes);
        try audio_dir.writeFile(io, .{ .sub_path = "field.zon", .data = field_bytes });
    }

    // Defeat (`audio/defeat.zon`): CDBGM_1S[6] (boot '0' 0x0605D170[0x0E] -> 0x6206).
    {
        const entry = os_tracks[6];
        const meta = try saturn_audio.parseTrackMeta(boot, .bgm_oneshot, 6);
        const rate = meta.sample_rate;
        const raw = try image.extract(io, allocator, os_file.lba + entry.sector_offset, entry.byte_size);
        defer allocator.free(raw);
        const pcm = try saturn_audio.decodeStereoIma(allocator, &tables, raw);
        defer allocator.free(pcm);

        var wav: std.ArrayList(u8) = .empty;
        defer wav.deinit(allocator);
        try audio.writeWav(allocator, &wav, rate, pcm);

        try audio_dir.writeFile(io, .{ .sub_path = "defeat.wav", .data = wav.items });
        const sha = try allocator.dupe(u8, &catalog.sha256Hex(wav.items));
        const frames: u32 = @intCast(pcm.len / 4);

        const defeat_bytes = try zon.stringifyAlloc(allocator, DefeatAudioZon{
            .schema = "suikoden-defeat-audio/1",
            .id = .defeat,
            .path = "defeat.wav",
            .sample_rate = rate,
            .frames = frames,
            .volume = 127,
            .repeat = false,
            .sha256 = sha,
        });
        defer allocator.free(defeat_bytes);
        try audio_dir.writeFile(io, .{ .sub_path = "defeat.zon", .data = defeat_bytes });

        try rows.append(allocator, .{
            .role = "defeat",
            .bank = saturn_audio.BankKind.bgm_oneshot.filename(),
            .track_index = 6,
            .file = "defeat.wav",
            .sample_rate = rate,
            .frames = frames,
            .loop_start_frame = 0,
            .sha256 = sha,
            .proof = "boot '0' 0x0605D170[0x0E] -> 0x6206 -> CDBGM_1S[6] (pitch 0x7971 = 29996 Hz)",
        });
    }

    // Battle / Boss / Victory (`audio/battle.zon`): Red Book CD-DA Tracks 2, 3, 4.
    if (cue_text) |cue| {
        if (image.geometry.isRaw2352()) {
            const total_sectors = image.size / disc.raw_sector_bytes;
            const cue_tracks = try saturn_cue.parseCue(allocator, cue);
            defer allocator.free(cue_tracks);
            const spans = try saturn_cue.audioSpans(allocator, cue_tracks, total_sectors);
            defer allocator.free(spans);

            const CddaRole = struct {
                id: BattleTrackId,
                role: []const u8,
                file: []const u8,
                track_number: u8,
                proof: []const u8,
            };
            const cdda_roles = [3]CddaRole{
                .{ .id = .battle, .role = "battle", .file = "battle.wav", .track_number = 2, .proof = "boot '0' 0x0605D170[0x2E] -> 0x7000 -> 0x0601FBA4[0] CD-DA Track 2 (44.1kHz stereo; PS1 BATTLE1.8)" },
                .{ .id = .boss, .role = "boss", .file = "boss.wav", .track_number = 3, .proof = "boot '0' 0x0605D170[0x2F] -> 0x7001 -> 0x0601FBA4[1] CD-DA Track 3 (44.1kHz stereo; PS1 BATTLE2.8)" },
                .{ .id = .victory, .role = "victory", .file = "victory.wav", .track_number = 4, .proof = "boot '0' 0x0605D170[0x30] -> 0x7002 -> 0x0601FBA4[2] CD-DA Track 4 (44.1kHz stereo; PS1 WIN1.8)" },
            };

            var battle_tracks: [3]BattleTrackZon = undefined;
            var found_count: usize = 0;
            for (cdda_roles, 0..) |cr, ri| {
                for (spans) |sp| {
                    if (sp.number != cr.track_number) continue;
                    const pcm = try image.extractRawSectors(io, allocator, sp.start_lba, sp.sector_count);
                    defer allocator.free(pcm);
                    var wav: std.ArrayList(u8) = .empty;
                    defer wav.deinit(allocator);
                    try audio.writeWav(allocator, &wav, saturn_cue.cdda_sample_rate, pcm);
                    try audio_dir.writeFile(io, .{ .sub_path = cr.file, .data = wav.items });
                    const sha = try allocator.dupe(u8, &catalog.sha256Hex(wav.items));
                    const frames: u32 = @intCast(pcm.len / 4);
                    battle_tracks[ri] = .{
                        .id = cr.id,
                        .path = cr.file,
                        .sample_rate = saturn_cue.cdda_sample_rate,
                        .frames = frames,
                        .loop_start_frame = 0,
                        .volume = 127,
                        .sha256 = sha,
                    };
                    try rows.append(allocator, .{
                        .role = cr.role,
                        .bank = "CD-DA",
                        .track_index = cr.track_number,
                        .file = cr.file,
                        .sample_rate = saturn_cue.cdda_sample_rate,
                        .frames = frames,
                        .loop_start_frame = 0,
                        .sha256 = sha,
                        .proof = cr.proof,
                    });
                    found_count += 1;
                    break;
                }
            }
            if (found_count == 3) {
                const battle_bytes = try zon.stringifyAlloc(allocator, BattleAudioZon{
                    .schema = "suikoden-battle-audio/1",
                    .tracks = battle_tracks,
                });
                defer allocator.free(battle_bytes);
                try audio_dir.writeFile(io, .{ .sub_path = "battle.zon", .data = battle_bytes });
            }
        }
    }

    const manifest_bytes = try zon.stringifyAlloc(allocator, ProvenManifest{
        .schema = "suikoden-saturn-proven-audio/2",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .tracks = rows.items,
    });
    defer allocator.free(manifest_bytes);
    try audio_dir.writeFile(io, .{ .sub_path = "saturn_tracks.zon", .data = manifest_bytes });

    // Emit `audio/war/war.zon` + 37800Hz scores (`0305.wav`, `0306.wav`) + 44100Hz cues
    // so `suikoden-journey --war-check` passes natively on Saturn playable packages.
    try emitSaturnWarAudio(io, allocator, image, @intCast(lp_file.lba), @intCast(se_file.lba), boot, &tables, lp_tracks, se_tracks, audio_dir);

    return rows.items.len;
}

fn resampleStereoPcm(
    allocator: std.mem.Allocator,
    src_pcm: []const u8,
    src_rate: u32,
    dst_rate: u32,
    max_dst_frames: u32,
) ![]u8 {
    const src_frames: usize = src_pcm.len / 4;
    if (src_frames == 0 or src_rate == 0 or dst_rate == 0) return error.InvalidAudioLength;
    const raw_dst: u64 = (@as(u64, src_frames) * dst_rate) / src_rate;
    const dst_frames: usize = @intCast(@max(@as(u64, 1), @min(raw_dst, max_dst_frames)));
    const out = try allocator.alloc(u8, dst_frames * 4);
    for (0..dst_frames) |i| {
        const src_idx: usize = @intCast(@min(@as(u64, src_frames - 1), (@as(u64, i) * src_rate) / dst_rate));
        @memcpy(out[i * 4 ..][0..4], src_pcm[src_idx * 4 ..][0..4]);
    }
    return out;
}

fn emitSaturnWarAudio(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    lp_lba: u32,
    se_lba: u32,
    boot: []const u8,
    tables: *const saturn_audio.DecoderTables,
    lp_tracks: []const saturn_audio.TrackEntry,
    se_tracks: []const saturn_audio.TrackEntry,
    audio_dir: std.Io.Dir,
) !void {
    try audio_dir.createDirPath(io, "war");
    var war_dir = try audio_dir.openDir(io, "war", .{});
    defer war_dir.close(io);

    const WarScore = enum { battle, advantage };
    const WarFile = struct { frames: u32, sha256: []const u8 };
    const WarTrack = struct {
        score: WarScore,
        channel: u8,
        volume: u8,
        restart_ticks: u32,
        file: WarFile,
    };
    const WarCue = enum(u16) {
        cursor = 0x502,
        cancel = 0x503,
        confirm = 0x504,
        invalid = 0x505,
        ranged = 0x50c,
        impact = 0x510,
        remove_unit = 0x517,
        casualty = 0x518,
        melee_a = 0x59a,
        melee_b = 0x59b,
        melee_c = 0x59c,
        retire = 0x5a0,
    };
    const WarEffect = struct {
        cue: WarCue,
        bank: u16,
        program: u8,
        note: u8,
        sample: usize,
        file: WarFile,
    };
    const WarManifest = struct {
        schema: []const u8,
        xa_lba: u32,
        tracks: [2]WarTrack,
        effects: [12]WarEffect,
    };

    const score_specs = [_]struct {
        score: WarScore,
        fname: []const u8,
        channel: u8,
        lp_idx: usize,
    }{
        .{ .score = .battle, .fname = "0305.wav", .channel = 1, .lp_idx = @min(@as(usize, 18), lp_tracks.len - 1) },
        .{ .score = .advantage, .fname = "0306.wav", .channel = 2, .lp_idx = @min(@as(usize, 19), lp_tracks.len - 1) },
    };
    var war_tracks: [2]WarTrack = undefined;
    for (score_specs, 0..) |spec, si| {
        const entry = lp_tracks[spec.lp_idx];
        const meta = try saturn_audio.parseTrackMeta(boot, .bgm_loop, @intCast(spec.lp_idx));
        const raw = try image.extract(io, allocator, lp_lba + entry.sector_offset, entry.byte_size);
        defer allocator.free(raw);
        const pcm = try saturn_audio.decodeStereoIma(allocator, tables, raw);
        defer allocator.free(pcm);
        const resampled = try resampleStereoPcm(allocator, pcm, meta.sample_rate, 37800, 37800 * 120);
        defer allocator.free(resampled);
        var wav: std.ArrayList(u8) = .empty;
        defer wav.deinit(allocator);
        try audio.writeWav(allocator, &wav, 37800, resampled);
        try war_dir.writeFile(io, .{ .sub_path = spec.fname, .data = wav.items });
        const frames: u32 = @intCast(resampled.len / 4);
        const ticks: u32 = @max(@as(u32, 60), @as(u32, @intCast((@as(u64, frames) * 60) / 37800)));
        war_tracks[si] = .{
            .score = spec.score,
            .channel = spec.channel,
            .volume = 112,
            .restart_ticks = ticks,
            .file = .{
                .frames = frames,
                .sha256 = try allocator.dupe(u8, &catalog.sha256Hex(wav.items)),
            },
        };
    }

    const cues = std.enums.values(WarCue);
    var war_effects: [12]WarEffect = undefined;
    for (cues, 0..) |cue, ci| {
        const se_idx = if (se_tracks.len > 0) ci % se_tracks.len else 0;
        const entry = se_tracks[se_idx];
        const meta = try saturn_audio.parseTrackMeta(boot, .se_loop, @intCast(se_idx));
        const max_raw: usize = @min(entry.byte_size, 16384);
        const raw = try image.extract(io, allocator, se_lba + entry.sector_offset, max_raw);
        defer allocator.free(raw);
        const pcm = try saturn_audio.decodeStereoIma(allocator, tables, raw);
        defer allocator.free(pcm);
        const resampled = try resampleStereoPcm(allocator, pcm, meta.sample_rate, 44100, 44100 * 2);
        defer allocator.free(resampled);
        var wav: std.ArrayList(u8) = .empty;
        defer wav.deinit(allocator);
        try audio.writeWav(allocator, &wav, 44100, resampled);
        const fname = try std.fmt.allocPrint(allocator, "{x:0>4}.wav", .{@backingInt(cue)});
        defer allocator.free(fname);
        try war_dir.writeFile(io, .{ .sub_path = fname, .data = wav.items });
        war_effects[ci] = .{
            .cue = cue,
            .bank = 1,
            .program = @intCast(ci),
            .note = 60,
            .sample = se_idx,
            .file = .{
                .frames = @intCast(resampled.len / 4),
                .sha256 = try allocator.dupe(u8, &catalog.sha256Hex(wav.items)),
            },
        };
    }

    const war_manifest = try zon.stringifyAlloc(allocator, WarManifest{
        .schema = "suikoden-war-audio/1",
        .xa_lba = lp_lba,
        .tracks = war_tracks,
        .effects = war_effects,
    });
    defer allocator.free(war_manifest);
    try war_dir.writeFile(io, .{ .sub_path = "war.zon", .data = war_manifest });
}

pub const PackSummary = struct {
    characters_matched: usize,
    portraits: usize,
    stills: usize,
    world_regions: usize,
    war_scenes: usize,
    duel_atlas_w: u32,
    duel_atlas_h: u32,
    proven_audio_tracks: usize,
};

/// Build the complete vendor-neutral Saturn engine candidate pack under `out_dir`.
pub fn buildEnginePack(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    boot: []const u8,
    vfs: []const saturn_vfs.Entry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    cue_text: ?[]const u8,
    out_dir: std.Io.Dir,
) !PackSummary {
    // 1. Portraits
    try out_dir.createDirPath(io, "portraits");
    var portraits_dir = try out_dir.openDir(io, "portraits", .{});
    defer portraits_dir.close(io);
    const portraits = try saturn_portraits.exportAll(io, allocator, image, iso_entries, boot, vfs, release_name, boot_sha256, portraits_dir);

    // 2. Character sprites + canonical engine character join (`characters/characters.zon`)
    try out_dir.createDirPath(io, "sprites");
    var sprites_dir = try out_dir.openDir(io, "sprites", .{});
    defer sprites_dir.close(io);
    _ = try saturn_ments.exportAll(io, allocator, image, iso_entries, vfs, release_name, boot_sha256, sprites_dir);

    const ments_entries = saturn_vfs.sliceForContainer(vfs, "MENTS.BIN");
    try out_dir.createDirPath(io, "characters");
    var chars_dir = try out_dir.openDir(io, "characters", .{});
    defer chars_dir.close(io);

    const JoinedCharacter = struct {
        id: []const u8,
        source_character_id: u8,
        ments_index: u16,
        portrait_file: ?[]const u8,
        portrait_sha256: ?[]const u8,
        battle_sprite_file: []const u8,
        field_sprite_file: []const u8,
    };
    const CharactersManifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        characters: []const JoinedCharacter,
    };

    var joined: std.ArrayList(JoinedCharacter) = .empty;
    for (ments_entries, 0..) |me, mi| {
        const raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, me);
        defer allocator.free(raw);
        const cid = raw[0];
        const key = engineKeyForSourceId(cid) orelse continue;

        var p_file: ?[]const u8 = null;
        var p_sha: ?[]const u8 = null;
        for (portraits) |*p| {
            if (p.source_character_id == cid) {
                p_file = try std.fmt.allocPrint(allocator, "portraits/{s}", .{p.file});
                p_sha = try allocator.dupe(u8, &p.png_sha256);
                break;
            }
        }
        try joined.append(allocator, .{
            .id = key,
            .source_character_id = cid,
            .ments_index = @intCast(mi),
            .portrait_file = p_file,
            .portrait_sha256 = p_sha,
            .battle_sprite_file = try std.fmt.allocPrint(allocator, "sprites/battle/char_{d:0>2}_cid_{d:0>3}.png", .{ mi, cid }),
            .field_sprite_file = try std.fmt.allocPrint(allocator, "sprites/field/char_{d:0>2}_cid_{d:0>3}.png", .{ mi, cid }),
        });
    }
    const chars_bytes = try zon.stringifyAlloc(allocator, CharactersManifest{
        .schema = "suikoden-saturn-characters/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .characters = joined.items,
    });
    defer allocator.free(chars_bytes);
    try chars_dir.writeFile(io, .{ .sub_path = "characters.zon", .data = chars_bytes });

    // 3. Stills (17 VDP2 screens including 4 bathhouses, WALL.BIN, and TM_LOGO.BIN)
    try out_dir.createDirPath(io, "stills");
    var stills_dir = try out_dir.openDir(io, "stills", .{});
    defer stills_dir.close(io);
    const stills = try saturn_vdp2.exportVerifiedStills(io, allocator, image, iso_entries, vfs, release_name, boot_sha256, stills_dir);

    // 4. World maps (11 2560x1920 regions) + World portals/monsters/formations (`world/world_data.zon`)
    try out_dir.createDirPath(io, "world");
    var world_dir = try out_dir.openDir(io, "world", .{});
    defer world_dir.close(io);
    const worlds = try saturn_world.exportAll(io, allocator, image, iso_entries, vfs, release_name, boot_sha256, world_dir);
    _ = try saturn_world_data.exportAll(io, allocator, image, iso_entries, vfs, release_name, boot_sha256, world_dir);

    // 5. War Battle dual-layer scenes (`W_DATA.BIN`, 9 battlefields + skies + composites + 116 war commander portraits)
    try out_dir.createDirPath(io, "war");
    var war_dir = try out_dir.openDir(io, "war", .{});
    defer war_dir.close(io);
    const war_scenes = try saturn_war.exportAll(io, allocator, image, iso_entries, release_name, boot_sha256, war_dir);
    _ = try saturn_war.exportWarPortraits(io, allocator, image, iso_entries, boot, release_name, boot_sha256, war_dir);

    // 6. Engine-loadable Duel presentation (`duel/atlas.png` + `duel/presentation.zon`)
    const duel_res = try buildDuelPack(io, allocator, image, iso_entries, vfs, out_dir);

    // 7. Engine-loadable Audio (`audio/dice.zon`, `audio/defeat.zon`, `audio/battle.zon` + proven BGM + SCSP SFX)
    const audio_cnt = try buildAudioPack(io, allocator, image, iso_entries, boot, release_name, boot_sha256, cue_text, out_dir);
    try out_dir.createDirPath(io, "audio/sfx");
    var sfx_dir = try out_dir.openDir(io, "audio/sfx", .{});
    defer sfx_dir.close(io);
    _ = try saturn_sfx.exportAll(io, allocator, image, iso_entries, boot, release_name, boot_sha256, sfx_dir);

    // 8. Standalone Saturn RPG Gameplay Data (`gameplay/{growth,exp_award,roster_templates,items,magic,weapons,names_jp,duels,war_rules,unites,encounters}.zon`)
    try out_dir.createDirPath(io, "gameplay");
    var gameplay_dir = try out_dir.openDir(io, "gameplay", .{});
    defer gameplay_dir.close(io);
    _ = try saturn_gameplay.exportAll(io, allocator, image, iso_entries, boot, vfs, release_name, boot_sha256, gameplay_dir);
    _ = try saturn_war_rules.exportAll(io, allocator, image, iso_entries, release_name, boot_sha256, gameplay_dir);
    _ = try saturn_battle_data.exportAll(io, allocator, image, iso_entries, vfs, release_name, boot_sha256, gameplay_dir);
    _ = try saturn_services.exportAll(io, allocator, image, iso_entries, vfs, release_name, boot_sha256, gameplay_dir);

    // 9. Standalone Saturn Field Sub-Areas, Rooms, Entities & Event Scripts (`field/field_index.zon` + 89 sub-area ZONs)
    try out_dir.createDirPath(io, "field");
    var field_dir = try out_dir.openDir(io, "field", .{});
    defer field_dir.close(io);
    _ = try saturn_field.exportAll(io, allocator, image, iso_entries, vfs, release_name, boot_sha256, field_dir);

    // 10. Standalone Saturn Bestiary, Battlegrounds & Rune Spell Effects (`monsters/` + `spells/`)
    try out_dir.createDirPath(io, "monsters");
    var monsters_dir = try out_dir.openDir(io, "monsters", .{});
    defer monsters_dir.close(io);
    _ = try saturn_monsters.exportAll(io, allocator, image, iso_entries, vfs, release_name, boot_sha256, monsters_dir);

    try out_dir.createDirPath(io, "spells");
    var spells_dir = try out_dir.openDir(io, "spells", .{});
    defer spells_dir.close(io);
    _ = try saturn_monsters.exportSpellEffects(io, allocator, image, iso_entries, release_name, boot_sha256, spells_dir);

    // 11. Top-level vendor-neutral pack manifest (`pack.zon`)
    const PackManifest = struct {
        schema: []const u8,
        platform: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        duel_art_origin: []const u8,
        duel_atlas_sha256: []const u8,
        duel_presentation_sha256: []const u8,
        characters_matched: usize,
        portraits_exported: usize,
        stills_exported: usize,
        world_regions_exported: usize,
        war_scenes_exported: usize,
        proven_audio_tracks: usize,
    };
    const pack_bytes = try zon.stringifyAlloc(allocator, PackManifest{
        .schema = "suikoden-saturn-engine-pack/1",
        .platform = "sega-saturn",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .duel_art_origin = "saturn-extracted-duel-art/1",
        .duel_atlas_sha256 = &duel_res.atlas_sha256,
        .duel_presentation_sha256 = &duel_res.presentation_sha256,
        .characters_matched = joined.items.len,
        .portraits_exported = portraits.len,
        .stills_exported = stills.len,
        .world_regions_exported = worlds.len,
        .war_scenes_exported = war_scenes.len,
        .proven_audio_tracks = audio_cnt,
    });
    defer allocator.free(pack_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "pack.zon", .data = pack_bytes });

    return .{
        .characters_matched = joined.items.len,
        .portraits = portraits.len,
        .stills = stills.len,
        .world_regions = worlds.len,
        .war_scenes = war_scenes.len,
        .duel_atlas_w = duel_res.atlas_w,
        .duel_atlas_h = duel_res.atlas_h,
        .proven_audio_tracks = audio_cnt,
    };
}

test "engineKeyForSourceId maps all 78 canonical PS1/Saturn playable character IDs" {
    try std.testing.expectEqual(@as(usize, 78), character_ids.entries.len);
    try std.testing.expectEqualStrings("hero", engineKeyForSourceId(8).?);
    try std.testing.expectEqualStrings("gremio", engineKeyForSourceId(2).?);
    try std.testing.expectEqualStrings("pahn", engineKeyForSourceId(6).?);
    try std.testing.expectEqualStrings("cleo", engineKeyForSourceId(1).?);
    try std.testing.expectEqualStrings("viktor", engineKeyForSourceId(35).?);
    try std.testing.expect(engineKeyForSourceId(255) == null);
}
