//! Pure-Zig Suikoden PC (1998 Windows) asset pack exporters and strict verifier.
//!
//! Mirrors `saturn_portraits.zig` / `saturn_ments.zig` / `saturn_audio.zig`:
//! emits pure `.zon` manifests (`portraits.zon`, `characters.zon`,
//! `duel/presentation.zon`, `war/war.zon`, `audio/{battle,defeat,dice,audio}.zon`)
//! and deterministic RGBA PNGs / PCM WAVs straight from JP, CN, or KR PC ISOs.
const std = @import("std");
const pc_iso = @import("pc_iso.zig");
const pc_szdd = @import("pc_szdd.zig");
const pc_z2 = @import("pc_z2.zig");
const rgba_png = @import("compiler_shared").rgba_png;
const zon = @import("compiler_shared").zon_fmt;
const Pixel = rgba_png.Pixel;

pub const CharacterSpec = struct {
    key: []const u8,
    play_id: u8,
    stem: []const u8,
    name: []const u8,
};

pub const characters = [78]CharacterSpec{
    .{ .key = "hero", .play_id = 8, .stem = "SHU", .name = "Hero" },
    .{ .key = "gremio", .play_id = 2, .stem = "GRE", .name = "Gremio" },
    .{ .key = "pahn", .play_id = 6, .stem = "PAN", .name = "Pahn" },
    .{ .key = "cleo", .play_id = 1, .stem = "CRE", .name = "Cleo" },
    .{ .key = "ted", .play_id = 108, .stem = "TED", .name = "Ted" },
    .{ .key = "viktor", .play_id = 35, .stem = "VIC", .name = "Viktor" },
    .{ .key = "odessa", .play_id = 109, .stem = "ODE", .name = "Odessa" },
    .{ .key = "camille", .play_id = 3, .stem = "KAM", .name = "Camille" },
    .{ .key = "taiho", .play_id = 32, .stem = "TAI", .name = "Tai Ho" },
    .{ .key = "kuromimi", .play_id = 14, .stem = "COB", .name = "Kuromimi" },
    .{ .key = "kirkis", .play_id = 4, .stem = "KIL", .name = "Kirkis" },
    .{ .key = "valeria", .play_id = 36, .stem = "VRE", .name = "Valeria" },
    .{ .key = "eileen", .play_id = 0, .stem = "AIL", .name = "Eileen" },
    .{ .key = "lorelai", .play_id = 47, .stem = "ROR", .name = "Lorelai" },
    .{ .key = "stallion", .play_id = 75, .stem = "STA", .name = "Stallion" },
    .{ .key = "yamkoo", .play_id = 38, .stem = "YAM", .name = "Yam Koo" },
    .{ .key = "lepant", .play_id = 30, .stem = "REP", .name = "Lepant" },
    .{ .key = "krin", .play_id = 15, .stem = "CRI", .name = "Krin" },
    .{ .key = "juppo", .play_id = 39, .stem = "JUP", .name = "Juppo" },
    .{ .key = "kimberly", .play_id = 45, .stem = "KIB", .name = "Kimberly" },
    .{ .key = "humphrey", .play_id = 21, .stem = "HAF", .name = "Humphrey" },
    .{ .key = "kreutz", .play_id = 74, .stem = "CRO", .name = "Kreutz" },
    .{ .key = "mose", .play_id = 5, .stem = "MOS", .name = "Mose" },
    .{ .key = "sheena", .play_id = 62, .stem = "SYY", .name = "Sheena" },
    .{ .key = "hix", .play_id = 63, .stem = "HIC", .name = "Hix" },
    .{ .key = "kai", .play_id = 91, .stem = "KAI", .name = "Kai" },
    .{ .key = "sydonia", .play_id = 31, .stem = "SID", .name = "Sydonia" },
    .{ .key = "fukien", .play_id = 18, .stem = "FUK", .name = "Fukien" },
    .{ .key = "sylvina", .play_id = 9, .stem = "SIL", .name = "Sylvina" },
    .{ .key = "gen", .play_id = 20, .stem = "GEN", .name = "Gen" },
    .{ .key = "meg", .play_id = 76, .stem = "MEG", .name = "Meg" },
    .{ .key = "luc", .play_id = 26, .stem = "LUK", .name = "Luc" },
    .{ .key = "liukan", .play_id = 7, .stem = "RYK", .name = "Liukan" },
    .{ .key = "ronnie", .play_id = 13, .stem = "BEL", .name = "Ronnie" },
    .{ .key = "kage", .play_id = 22, .stem = "KAG", .name = "Kage" },
    .{ .key = "fusulu", .play_id = 65, .stem = "FUU", .name = "Fu Su Lu" },
    .{ .key = "fuma", .play_id = 55, .stem = "FMA", .name = "Fuma" },
    .{ .key = "mina", .play_id = 61, .stem = "MYI", .name = "Mina" },
    .{ .key = "blackman", .play_id = 73, .stem = "BLK", .name = "Blackman" },
    .{ .key = "kirke", .play_id = 81, .stem = "KRK", .name = "Kirke" },
    .{ .key = "sarah", .play_id = 54, .stem = "SEI", .name = "Sarah" },
    .{ .key = "antonio", .play_id = 101, .stem = "ANT", .name = "Antonio" },
    .{ .key = "lester", .play_id = 102, .stem = "RES", .name = "Lester" },
    .{ .key = "clive", .play_id = 53, .stem = "KRA", .name = "Clive" },
    .{ .key = "crowley", .play_id = 64, .stem = "CRW", .name = "Crowley" },
    .{ .key = "flik", .play_id = 17, .stem = "FRI", .name = "Flik" },
    .{ .key = "kasim", .play_id = 16, .stem = "CSI", .name = "Kasim" },
    .{ .key = "sonya", .play_id = 10, .stem = "SNI", .name = "Sonya" },
    .{ .key = "futch", .play_id = 19, .stem = "FUT", .name = "Futch" },
    .{ .key = "anji", .play_id = 11, .stem = "ANJ", .name = "Anji" },
    .{ .key = "alen", .play_id = 48, .stem = "ARE", .name = "Alen" },
    .{ .key = "varkas", .play_id = 12, .stem = "BAL", .name = "Varkas" },
    .{ .key = "kamandol", .play_id = 67, .stem = "CAM", .name = "Kamandol" },
    .{ .key = "eikei", .play_id = 66, .stem = "EIK", .name = "Eikei" },
    .{ .key = "gon", .play_id = 80, .stem = "GON", .name = "Gon" },
    .{ .key = "griffith", .play_id = 42, .stem = "GRI", .name = "Griffith" },
    .{ .key = "grenseal", .play_id = 49, .stem = "GRN", .name = "Grenseal" },
    .{ .key = "hellion", .play_id = 59, .stem = "HEL", .name = "Hellion" },
    .{ .key = "kasumi", .play_id = 23, .stem = "KAS", .name = "Kasumi" },
    .{ .key = "kessler", .play_id = 40, .stem = "KES", .name = "Kessler" },
    .{ .key = "kanak", .play_id = 43, .stem = "KNA", .name = "Kanak" },
    .{ .key = "kwanda", .play_id = 25, .stem = "KWA", .name = "Kwanda" },
    .{ .key = "leonardo", .play_id = 41, .stem = "LEO", .name = "Leonardo" },
    .{ .key = "lotte", .play_id = 56, .stem = "LOT", .name = "Lotte" },
    .{ .key = "rubi", .play_id = 51, .stem = "LUB", .name = "Rubi" },
    .{ .key = "maas", .play_id = 70, .stem = "MAA", .name = "Maas" },
    .{ .key = "mace", .play_id = 71, .stem = "MES", .name = "Mace" },
    .{ .key = "milich", .play_id = 28, .stem = "MIL", .name = "Milich" },
    .{ .key = "meese", .play_id = 69, .stem = "MIS", .name = "Meese" },
    .{ .key = "morgan", .play_id = 52, .stem = "MOH", .name = "Morgan" },
    .{ .key = "milia", .play_id = 29, .stem = "MRI", .name = "Milia" },
    .{ .key = "moose", .play_id = 72, .stem = "MUU", .name = "Moose" },
    .{ .key = "pesmerga", .play_id = 107, .stem = "PSU", .name = "Pesmerga" },
    .{ .key = "quincy", .play_id = 68, .stem = "QIN", .name = "Quincy" },
    .{ .key = "sansuke", .play_id = 95, .stem = "SAS", .name = "Sansuke" },
    .{ .key = "sergei", .play_id = 92, .stem = "SEL", .name = "Sergei" },
    .{ .key = "tengaar", .play_id = 33, .stem = "TEN", .name = "Tengaar" },
    .{ .key = "warren", .play_id = 37, .stem = "WOU", .name = "Warren" },
};

pub const VerifyCounts = struct {
    cbm: usize = 0,
    zim: usize = 0,
    zic: usize = 0,
    zac: usize = 0,
    zac_frames: usize = 0,
    zdc: usize = 0,
};

pub fn verifyAll(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso) !VerifyCounts {
    var counts: VerifyCounts = .{};
    for (iso.entries) |entry| {
        if (std.mem.startsWith(u8, entry.path, "DIRECTX/")) continue;
        if (std.mem.endsWith(u8, entry.path, ".CBM")) {
            const raw = try iso.readEntry(io, allocator, entry);
            defer allocator.free(raw);
            const img = try pc_szdd.decodeCbm(allocator, raw);
            defer img.deinit(allocator);
            counts.cbm += 1;
        } else if (std.mem.endsWith(u8, entry.path, ".ZIM")) {
            const raw = try iso.readEntry(io, allocator, entry);
            defer allocator.free(raw);
            const img = try pc_z2.decodeZ2(allocator, raw);
            defer img.deinit(allocator);
            counts.zim += 1;
        } else if (std.mem.endsWith(u8, entry.path, ".ZIC")) {
            const raw = try iso.readEntry(io, allocator, entry);
            defer allocator.free(raw);
            const img = try pc_z2.decodeZ2(allocator, raw);
            defer img.deinit(allocator);
            counts.zic += 1;
        } else if (std.mem.endsWith(u8, entry.path, ".ZAC")) {
            const raw = try iso.readEntry(io, allocator, entry);
            defer allocator.free(raw);
            const zac = try pc_z2.decodeZac(allocator, raw);
            defer zac.deinit(allocator);
            counts.zac += 1;
            counts.zac_frames += zac.frames.len;
        } else if (std.mem.endsWith(u8, entry.path, ".ZDC")) {
            const raw = try iso.readEntry(io, allocator, entry);
            defer allocator.free(raw);
            const desc = try pc_z2.decodeZdcDescriptor(allocator, raw);
            defer desc.deinit(allocator);
            counts.zdc += 1;
        }
    }
    return counts;
}

fn blitPixels(dst: []Pixel, dst_w: usize, src: []const Pixel, src_w: usize, src_h: usize, dx: usize, dy: usize) void {
    for (0..src_h) |y| {
        const s_off = y * src_w;
        const d_off = (dy + y) * dst_w + dx;
        @memcpy(dst[d_off .. d_off + src_w], src[s_off .. s_off + src_w]);
    }
}

fn characterByStem(stem: []const u8) ?CharacterSpec {
    for (characters) |c| {
        const face_stem = if (std.mem.eql(u8, c.stem, "SHU")) "HERO" else c.stem;
        if (std.mem.eql(u8, face_stem, stem)) return c;
    }
    return null;
}

// ---------------------------------------------------------------------------
// 1. Portraits (`DATA/CHARA/FACE/*.CBM` -> PNGs + contact sheet + portraits.zon)
// ---------------------------------------------------------------------------

pub const ExportedPortrait = struct {
    stem: []const u8,
    key: ?[]const u8,
    source_character_id: ?u8,
    width: u32,
    height: u32,
    bpp: u16,
    source_path: []const u8,
    file: []const u8,
    png_sha256: []const u8,
};

pub fn exportPortraits(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !usize {
    var face_entries: std.ArrayList(pc_iso.AssetEntry) = .empty;
    for (iso.entries) |e| {
        if (std.mem.startsWith(u8, e.path, "DATA/CHARA/FACE/") and std.mem.endsWith(u8, e.path, ".CBM")) {
            try face_entries.append(allocator, e);
        }
    }
    std.mem.sort(pc_iso.AssetEntry, face_entries.items, {}, struct {
        fn less(_: void, a: pc_iso.AssetEntry, b: pc_iso.AssetEntry) bool {
            return std.mem.lessThan(u8, a.path, b.path);
        }
    }.less);

    try out_dir.createDirPath(io, "portraits");

    const cols: u32 = 14;
    const rows: u32 = @intCast((face_entries.items.len + cols - 1) / cols);
    const sheet_w: u32 = cols * 64;
    const sheet_h: u32 = rows * 64;
    const sheet = try allocator.alloc(Pixel, @as(usize, sheet_w) * sheet_h);
    @memset(sheet, .{ 0, 0, 0, 0 });

    const records = try allocator.alloc(ExportedPortrait, face_entries.items.len);
    for (face_entries.items, records, 0..) |entry, *rec, i| {
        const raw = try iso.readEntry(io, allocator, entry);
        defer allocator.free(raw);
        const img = try pc_szdd.decodeCbm(allocator, raw);
        defer img.deinit(allocator);
        if (img.width != 64 or img.height != 64) return error.UnexpectedPortraitDimensions;

        const base = entry.path["DATA/CHARA/FACE/".len..];
        const stem = base[0 .. base.len - ".CBM".len];
        const matched = characterByStem(stem);

        const png = try rgba_png.encode(allocator, img.width, img.height, img.pixels);
        defer allocator.free(png);
        const rel = if (matched) |ch|
            try std.fmt.allocPrint(allocator, "portraits/{s}.png", .{ch.key})
        else
            try std.fmt.allocPrint(allocator, "portraits/npc_{s}.png", .{stem});
        try out_dir.writeFile(io, .{ .sub_path = rel, .data = png });

        blitPixels(sheet, sheet_w, img.pixels, 64, 64, (i % cols) * 64, (i / cols) * 64);

        const sha = try allocator.dupe(u8, &pc_iso.sha256Hex(png));
        rec.* = .{
            .stem = stem,
            .key = if (matched) |ch| ch.key else null,
            .source_character_id = if (matched) |ch| ch.play_id else null,
            .width = img.width,
            .height = img.height,
            .bpp = img.bpp,
            .source_path = entry.path,
            .file = rel,
            .png_sha256 = sha,
        };
    }

    const sheet_png = try rgba_png.encode(allocator, sheet_w, sheet_h, sheet);
    defer allocator.free(sheet_png);
    try out_dir.writeFile(io, .{ .sub_path = "portraits/contact_sheet.png", .data = sheet_png });
    const sheet_sha = pc_iso.sha256Hex(sheet_png);

    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-portraits/1",
        .release = @tagName(iso.info.release),
        .count = records.len,
        .contact_sheet = "portraits/contact_sheet.png",
        .contact_sheet_sha256 = &sheet_sha,
        .portraits = records,
    });
    try out_dir.writeFile(io, .{ .sub_path = "portraits/portraits.zon", .data = manifest });
    return records.len;
}

// ---------------------------------------------------------------------------
// 2. 78 Playable Characters (portrait + field walk sheet + battle frames/ZDC)
// ---------------------------------------------------------------------------

pub fn exportCharacters(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !usize {
    try out_dir.createDirPath(io, "characters/portraits");
    try out_dir.createDirPath(io, "characters/field");
    try out_dir.createDirPath(io, "characters/battle");

    const BattleFrameRec = struct {
        frame: usize,
        path: []const u8,
        tex_w: u16,
        tex_h: u16,
        disp_w: u16,
        disp_h: u16,
        anchor_x: u16,
        anchor_y: u16,
        sha256: []const u8,
    };
    const CharRec = struct {
        key: []const u8,
        source_character_id: u8,
        name: []const u8,
        stem: []const u8,
        portrait_path: []const u8,
        portrait_sha256: []const u8,
        field_path: []const u8,
        field_w: u32,
        field_h: u32,
        field_sha256: []const u8,
        battle_frame_count: usize,
        battle_anim_count: u32,
        battle_script_count: u32,
        battle_frames: []const BattleFrameRec,
    };

    const recs = try allocator.alloc(CharRec, characters.len);
    for (characters, recs) |ch, *out| {
        const cbm_stem = if (std.mem.eql(u8, ch.stem, "SHU")) "HERO" else ch.stem;
        const p_src = try std.fmt.allocPrint(allocator, "DATA/CHARA/FACE/{s}.CBM", .{cbm_stem});
        const f_src = try std.fmt.allocPrint(allocator, "DATA/CHARA/{s}.CBM", .{cbm_stem});
        const zac_src = try std.fmt.allocPrint(allocator, "FDATA/PLAYER/{s}.ZAC", .{ch.stem});
        const zdc_src = try std.fmt.allocPrint(allocator, "FDATA/PLAYER/{s}.ZDC", .{ch.stem});

        const p_raw = try iso.read(io, allocator, p_src);
        defer allocator.free(p_raw);
        const p_img = try pc_szdd.decodeCbm(allocator, p_raw);
        defer p_img.deinit(allocator);
        const p_png = try rgba_png.encode(allocator, p_img.width, p_img.height, p_img.pixels);
        defer allocator.free(p_png);
        const p_rel = try std.fmt.allocPrint(allocator, "characters/portraits/{s}.png", .{ch.key});
        try out_dir.writeFile(io, .{ .sub_path = p_rel, .data = p_png });

        const f_raw = try iso.read(io, allocator, f_src);
        defer allocator.free(f_raw);
        const f_img = try pc_szdd.decodeCbm(allocator, f_raw);
        defer f_img.deinit(allocator);
        const f_png = try rgba_png.encode(allocator, f_img.width, f_img.height, f_img.pixels);
        defer allocator.free(f_png);
        const f_rel = try std.fmt.allocPrint(allocator, "characters/field/{s}.png", .{ch.key});
        try out_dir.writeFile(io, .{ .sub_path = f_rel, .data = f_png });

        const zac_raw = try iso.read(io, allocator, zac_src);
        defer allocator.free(zac_raw);
        const zac = try pc_z2.decodeZac(allocator, zac_raw);
        defer zac.deinit(allocator);

        const zdc_raw = try iso.read(io, allocator, zdc_src);
        defer allocator.free(zdc_raw);
        const zdc = try pc_z2.decodeZdcDescriptor(allocator, zdc_raw);
        defer zdc.deinit(allocator);

        const b_sub = try std.fmt.allocPrint(allocator, "characters/battle/{s}", .{ch.key});
        try out_dir.createDirPath(io, b_sub);
        const frame_recs = try allocator.alloc(BattleFrameRec, zac.frames.len);
        for (zac.frames, frame_recs, 0..) |frame, *frec, fi| {
            const px = try frame.renderRgba(allocator, true);
            defer allocator.free(px);
            const png = try rgba_png.encode(allocator, frame.tex_w, frame.tex_h, px);
            defer allocator.free(png);
            const fpath = try std.fmt.allocPrint(allocator, "characters/battle/{s}/frame_{d:0>3}.png", .{ ch.key, fi });
            try out_dir.writeFile(io, .{ .sub_path = fpath, .data = png });
            const ax: u16 = if (fi < zdc.frames.len) zdc.frames[fi].anchor_x else 0;
            const ay: u16 = if (fi < zdc.frames.len) zdc.frames[fi].anchor_y else 0;
            frec.* = .{
                .frame = fi,
                .path = fpath,
                .tex_w = frame.tex_w,
                .tex_h = frame.tex_h,
                .disp_w = frame.disp_w,
                .disp_h = frame.disp_h,
                .anchor_x = ax,
                .anchor_y = ay,
                .sha256 = try allocator.dupe(u8, &pc_iso.sha256Hex(png)),
            };
        }

        out.* = .{
            .key = ch.key,
            .source_character_id = ch.play_id,
            .name = ch.name,
            .stem = ch.stem,
            .portrait_path = p_rel,
            .portrait_sha256 = try allocator.dupe(u8, &pc_iso.sha256Hex(p_png)),
            .field_path = f_rel,
            .field_w = f_img.width,
            .field_h = f_img.height,
            .field_sha256 = try allocator.dupe(u8, &pc_iso.sha256Hex(f_png)),
            .battle_frame_count = zac.frames.len,
            .battle_anim_count = zdc.anim_count,
            .battle_script_count = zdc.script_count,
            .battle_frames = frame_recs,
        };
    }

    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-characters/1",
        .release = @tagName(iso.info.release),
        .character_count = recs.len,
        .characters = recs,
    });
    try out_dir.writeFile(io, .{ .sub_path = "characters/characters.zon", .data = manifest });
    return recs.len;
}

// ---------------------------------------------------------------------------
// 3. Duel Presentation (`duel/atlas.png` + `duel/presentation.zon`)
// ---------------------------------------------------------------------------

const DuelExchangeTiming = struct { id: []const u8, updates: u16 };
const DuelSceneSpec = struct {
    id: []const u8,
    families: [2][]const u8,
    sky_path: []const u8,
    defeat_updates: [2]u16,
    exchanges: [9]DuelExchangeTiming,
};

const duel_scenes = [3]DuelSceneSpec{
    .{
        .id = "pahn_teo",
        .families = .{ "PAN", "TEO" },
        .sky_path = "DATA/IKKI/S1.ZIC",
        .defeat_updates = .{ 37, 13 },
        .exchanges = .{
            .{ .id = "attack__attack", .updates = 212 },
            .{ .id = "attack__defend", .updates = 156 },
            .{ .id = "attack__desperate_attack", .updates = 214 },
            .{ .id = "defend__attack", .updates = 156 },
            .{ .id = "defend__defend", .updates = 101 },
            .{ .id = "defend__desperate_attack", .updates = 183 },
            .{ .id = "desperate_attack__attack", .updates = 215 },
            .{ .id = "desperate_attack__defend", .updates = 183 },
            .{ .id = "desperate_attack__desperate_attack", .updates = 244 },
        },
    },
    .{
        .id = "shu_kwanda",
        .families = .{ "SHU", "KWA" },
        .sky_path = "DATA/IKKI/S2.ZIC",
        .defeat_updates = .{ 37, 29 },
        .exchanges = .{
            .{ .id = "attack__attack", .updates = 211 },
            .{ .id = "attack__defend", .updates = 154 },
            .{ .id = "attack__desperate_attack", .updates = 213 },
            .{ .id = "defend__attack", .updates = 154 },
            .{ .id = "defend__defend", .updates = 101 },
            .{ .id = "defend__desperate_attack", .updates = 182 },
            .{ .id = "desperate_attack__attack", .updates = 214 },
            .{ .id = "desperate_attack__defend", .updates = 182 },
            .{ .id = "desperate_attack__desperate_attack", .updates = 243 },
        },
    },
    .{
        .id = "shu_teo",
        .families = .{ "SHU", "TEO" },
        .sky_path = "DATA/IKKI/S3.ZIC",
        .defeat_updates = .{ 37, 37 },
        .exchanges = .{
            .{ .id = "attack__attack", .updates = 211 },
            .{ .id = "attack__defend", .updates = 154 },
            .{ .id = "attack__desperate_attack", .updates = 213 },
            .{ .id = "defend__attack", .updates = 154 },
            .{ .id = "defend__defend", .updates = 101 },
            .{ .id = "defend__desperate_attack", .updates = 182 },
            .{ .id = "desperate_attack__attack", .updates = 214 },
            .{ .id = "desperate_attack__defend", .updates = 182 },
            .{ .id = "desperate_attack__desperate_attack", .updates = 243 },
        },
    },
};

const duel_families = [4]struct { name: []const u8, expected: usize }{
    .{ .name = "KWA", .expected = 42 },
    .{ .name = "PAN", .expected = 42 },
    .{ .name = "SHU", .expected = 50 },
    .{ .name = "TEO", .expected = 42 },
};

pub const DuelExportResult = struct {
    atlas_w: u32,
    atlas_h: u32,
    atlas_sha256: [64]u8,
};

pub fn exportDuels(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !DuelExportResult {
    const cols: u32 = 16;
    const cell_w: u32 = 64;
    const cell_h: u32 = 64;
    const stage_x = [2]i32{ 222, 394 };
    const stage_y: i32 = 66;

    var zacs: [4]pc_z2.OwnedZac = undefined;
    var first_cell: [4]usize = undefined;
    var next_cell: usize = 1; // cell 0 blank
    for (duel_families, 0..) |fam, i| {
        const path = try std.fmt.allocPrint(allocator, "DATA/IKKI/{s}.ZAC", .{fam.name});
        const raw = try iso.read(io, allocator, path);
        defer allocator.free(raw);
        zacs[i] = try pc_z2.decodeZac(allocator, raw);
        if (zacs[i].frames.len != fam.expected) return error.UnexpectedDuelPoseCount;
        first_cell[i] = next_cell;
        next_cell += zacs[i].frames.len;
    }
    defer for (zacs) |z| z.deinit(allocator);

    const hp_raw = try iso.read(io, allocator, "DATA/IKKI/IKKI_HP.ZIM");
    defer allocator.free(hp_raw);
    const hp = try pc_z2.decodeZ2(allocator, hp_raw);
    defer hp.deinit(allocator);
    if (hp.frame.tex_w != 128 or hp.frame.tex_h != 128) return error.UnexpectedDuelGaugeSize;

    var skies: [3]pc_z2.OwnedZ2 = undefined;
    for (duel_scenes, 0..) |sc, i| {
        const raw = try iso.read(io, allocator, sc.sky_path);
        defer allocator.free(raw);
        skies[i] = try pc_z2.decodeZ2(allocator, raw);
    }
    defer for (skies) |s| s.deinit(allocator);

    const pose_rows: u32 = @intCast((next_cell + cols - 1) / cols);
    const atlas_w: u32 = cols * cell_w; // 1024
    const gauge_top: u32 = pose_rows * cell_h;
    var cur_y: u32 = gauge_top + hp.frame.tex_h;
    const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
    var sky_rects: [3]Rect = undefined;
    for (skies, 0..) |sky, i| {
        if (sky.frame.tex_w > atlas_w) return error.DuelSkyTooWide;
        sky_rects[i] = .{ .x = 0, .y = @intCast(cur_y), .w = sky.frame.tex_w, .h = sky.frame.tex_h };
        cur_y += sky.frame.tex_h;
    }
    const atlas_h = cur_y;

    const pixels = try allocator.alloc(Pixel, @as(usize, atlas_w) * atlas_h);
    defer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 0 });

    const cellRect = struct {
        fn get(cell: usize) Rect {
            return .{
                .x = @intCast((cell % cols) * cell_w),
                .y = @intCast((cell / cols) * cell_h),
                .w = cell_w,
                .h = cell_h,
            };
        }
    }.get;

    for (zacs, first_cell) |zac, base| {
        for (zac.frames, 0..) |frame, fi| {
            if (frame.tex_w != cell_w or frame.tex_h != cell_h) return error.UnexpectedDuelFrameSize;
            const px = try frame.renderRgba(allocator, true);
            defer allocator.free(px);
            const r = cellRect(base + fi);
            blitPixels(pixels, atlas_w, px, cell_w, cell_h, @intCast(r.x), @intCast(r.y));
        }
    }
    const hp_px = try hp.frame.renderRgba(allocator, true);
    defer allocator.free(hp_px);
    blitPixels(pixels, atlas_w, hp_px, 128, 128, 0, gauge_top);

    for (skies, sky_rects) |sky, sr| {
        const px = try sky.frame.renderRgba(allocator, false);
        defer allocator.free(px);
        blitPixels(pixels, atlas_w, px, sky.frame.tex_w, sky.frame.tex_h, @intCast(sr.x), @intCast(sr.y));
    }

    try out_dir.createDirPath(io, "duel");
    const atlas_png = try rgba_png.encode(allocator, atlas_w, atlas_h, pixels);
    defer allocator.free(atlas_png);
    try out_dir.writeFile(io, .{ .sub_path = "duel/atlas.png", .data = atlas_png });
    const atlas_sha = pc_iso.sha256Hex(atlas_png);

    const Frame = struct { rect: Rect, ticks: u16, x: i32, y: i32, mirror: bool, flash: bool, visible: bool };
    const Exchange = struct { id: []const u8, clips: [2][]const Frame };
    const Scene = struct {
        id: []const u8,
        backdrop: Rect,
        gauges: [2]Rect,
        idle: [2][]const Frame,
        defeat: [2][]const Frame,
        exchanges: [9]Exchange,
    };

    const makeFrame = struct {
        fn build(cell: usize, ticks: u16, side: usize) Frame {
            const r = cellRect(cell);
            return .{
                .rect = r,
                .ticks = ticks,
                .x = stage_x[side] - @divTrunc(r.w, 2),
                .y = stage_y,
                .mirror = side == 1,
                .flash = false,
                .visible = true,
            };
        }
    }.build;

    const findFam = struct {
        fn idx(name: []const u8) usize {
            for (duel_families, 0..) |f, i| if (std.mem.eql(u8, f.name, name)) return i;
            unreachable;
        }
    }.idx;

    var scenes: [3]Scene = undefined;
    for (duel_scenes, sky_rects, &scenes) |sc, sr, *out_sc| {
        var idle: [2][]const Frame = undefined;
        var defeat: [2][]const Frame = undefined;
        for (sc.families, 0..) |fname, side| {
            const fi = findFam(fname);
            const base = first_cell[fi];
            const idl = try allocator.alloc(Frame, 2);
            idl[0] = makeFrame(base + 0, 8, side);
            idl[1] = makeFrame(base + 1, 8, side);
            idle[side] = idl;

            const def = try allocator.alloc(Frame, 1);
            def[0] = makeFrame(base + duel_families[fi].expected - 1, sc.defeat_updates[side], side);
            defeat[side] = def;
        }
        var exchanges: [9]Exchange = undefined;
        for (sc.exchanges, &exchanges) |ex, *out_ex| {
            var clips: [2][]const Frame = undefined;
            for (sc.families, 0..) |fname, side| {
                const base = first_cell[findFam(fname)];
                const t0: u16 = ex.updates / 3;
                const t1: u16 = ex.updates / 3;
                const t2: u16 = ex.updates - t0 - t1;
                const cl = try allocator.alloc(Frame, 3);
                cl[0] = makeFrame(base + 0, t0, side);
                cl[1] = makeFrame(base + 2, t1, side);
                cl[2] = makeFrame(base + 0, t2, side);
                clips[side] = cl;
            }
            out_ex.* = .{ .id = ex.id, .clips = clips };
        }
        out_sc.* = .{
            .id = sc.id,
            .backdrop = sr,
            .gauges = .{
                .{ .x = 0, .y = @intCast(gauge_top), .w = 128, .h = 32 },
                .{ .x = 0, .y = @intCast(gauge_top + 32), .w = 128, .h = 32 },
            },
            .idle = idle,
            .defeat = defeat,
            .exchanges = exchanges,
        };
    }

    const pres_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-duel-presentation/1",
        .atlas_sha256 = &atlas_sha,
        .art_origin = "pc-extracted-duel-art/1",
        .scenes = &scenes,
    });
    try out_dir.writeFile(io, .{ .sub_path = "duel/presentation.zon", .data = pres_zon });

    return .{ .atlas_w = atlas_w, .atlas_h = atlas_h, .atlas_sha256 = atlas_sha };
}

// ---------------------------------------------------------------------------
// 4. War Scenario Maps & Unit Sheets (`war/war.zon`)
// ---------------------------------------------------------------------------

const WarScenarioSpec = struct {
    id: []const u8,
    battlefield: []const u8,
    sky: []const u8,
    height_mask: ?[]const u8,
};

const war_scenarios = [9]WarScenarioSpec{
    .{ .id = "garan", .battlefield = "DATA/WAR/GARA1.ZIC", .sky = "DATA/WAR/GARA2.ZIC", .height_mask = null },
    .{ .id = "northern_checkpoint", .battlefield = "DATA/WAR/KITA1.ZIC", .sky = "DATA/WAR/KITA2.ZIC", .height_mask = "DATA/WAR/KITA.ZIC" },
    .{ .id = "pannu_yakuta", .battlefield = "DATA/WAR/KUWA1.ZIC", .sky = "DATA/WAR/KUWA2.ZIC", .height_mask = "DATA/WAR/KUWA.ZIC" },
    .{ .id = "scarleticia_pollen", .battlefield = "DATA/WAR/SCA11.ZIC", .sky = "DATA/WAR/SCA12.ZIC", .height_mask = "DATA/WAR/SCA1.ZIC" },
    .{ .id = "scarleticia_antidote", .battlefield = "DATA/WAR/SCA21.ZIC", .sky = "DATA/WAR/SCA22.ZIC", .height_mask = "DATA/WAR/SCA2.ZIC" },
    .{ .id = "teo_before_fire_spear", .battlefield = "DATA/WAR/TEO11.ZIC", .sky = "DATA/WAR/TEO12.ZIC", .height_mask = "DATA/WAR/TEO1.ZIC" },
    .{ .id = "teo_fire_spear", .battlefield = "DATA/WAR/TEO21.ZIC", .sky = "DATA/WAR/TEO22.ZIC", .height_mask = "DATA/WAR/TEO2.ZIC" },
    .{ .id = "shasarazade", .battlefield = "DATA/WAR/SHAS1.ZIC", .sky = "DATA/WAR/SHAS2.ZIC", .height_mask = "DATA/WAR/SHAS.ZIC" },
    .{ .id = "gregminster", .battlefield = "DATA/WAR/LAST1.ZIC", .sky = "DATA/WAR/LAST2.ZIC", .height_mask = "DATA/WAR/LAST.ZIC" },
};

pub fn exportWar(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !usize {
    try out_dir.createDirPath(io, "war/scenarios");
    try out_dir.createDirPath(io, "war/units");

    const LayerRec = struct { path: []const u8, width: u16, height: u16, source: []const u8, sha256: []const u8 };
    const ScenRec = struct { id: []const u8, battlefield: LayerRec, sky: LayerRec, height_mask: ?LayerRec };

    const writeLayer = struct {
        fn run(inner_io: std.Io, alloc: std.mem.Allocator, inner_iso: *pc_iso.PcIso, dir: std.Io.Dir, src: []const u8, dst_rel: []const u8, transparent: bool) !LayerRec {
            const raw = try inner_iso.read(inner_io, alloc, src);
            defer alloc.free(raw);
            const img = try pc_z2.decodeZ2(alloc, raw);
            defer img.deinit(alloc);
            const px = try img.frame.renderRgba(alloc, transparent and img.frame.palette != null);
            defer alloc.free(px);
            const png = try rgba_png.encode(alloc, img.frame.tex_w, img.frame.tex_h, px);
            defer alloc.free(png);
            try dir.writeFile(inner_io, .{ .sub_path = dst_rel, .data = png });
            return .{
                .path = dst_rel,
                .width = img.frame.tex_w,
                .height = img.frame.tex_h,
                .source = src,
                .sha256 = try alloc.dupe(u8, &pc_iso.sha256Hex(png)),
            };
        }
    }.run;

    var scen_recs: [9]ScenRec = undefined;
    for (war_scenarios, &scen_recs) |sc, *out| {
        const bf = try writeLayer(io, allocator, iso, out_dir, sc.battlefield, try std.fmt.allocPrint(allocator, "war/scenarios/{s}_battlefield.png", .{sc.id}), false);
        const sky = try writeLayer(io, allocator, iso, out_dir, sc.sky, try std.fmt.allocPrint(allocator, "war/scenarios/{s}_sky.png", .{sc.id}), true);
        const mask = if (sc.height_mask) |m|
            try writeLayer(io, allocator, iso, out_dir, m, try std.fmt.allocPrint(allocator, "war/scenarios/{s}_height_mask.png", .{sc.id}), false)
        else
            null;
        out.* = .{ .id = sc.id, .battlefield = bf, .sky = sky, .height_mask = mask };
    }

    var unit_recs: [8]LayerRec = undefined;
    for (0..8) |i| {
        const src = try std.fmt.allocPrint(allocator, "DATA/WAR/CH{d}.ZIC", .{i});
        const dst = try std.fmt.allocPrint(allocator, "war/units/ch{d}.png", .{i});
        unit_recs[i] = try writeLayer(io, allocator, iso, out_dir, src, dst, true);
    }

    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-war/1",
        .release = @tagName(iso.info.release),
        .scenarios = &scen_recs,
        .units = &unit_recs,
    });
    try out_dir.writeFile(io, .{ .sub_path = "war/war.zon", .data = manifest });
    return scen_recs.len;
}

// ---------------------------------------------------------------------------
// 5. Proven PC Music Tracks + Kasios Jukebox (`audio/*.zon`)
// ---------------------------------------------------------------------------

pub const WavInfo = struct {
    channels: u16,
    sample_rate: u32,
    bits_per_sample: u16,
    frames: u32,
};

pub fn parseWavInfo(raw: []const u8) !WavInfo {
    if (raw.len < 44 or !std.mem.eql(u8, raw[0..4], "RIFF") or !std.mem.eql(u8, raw[8..12], "WAVE")) {
        return error.InvalidWavHeader;
    }
    var pos: usize = 12;
    var channels: u16 = 0;
    var sample_rate: u32 = 0;
    var block_align: u16 = 0;
    var bits_per_sample: u16 = 0;
    var data_bytes: ?u32 = null;
    while (pos + 8 <= raw.len) {
        const cid = raw[pos .. pos + 4];
        const csz = std.mem.readInt(u32, raw[pos + 4 ..][0..4], .little);
        if (pos + 8 + csz > raw.len) break;
        const body = raw[pos + 8 .. pos + 8 + csz];
        if (std.mem.eql(u8, cid, "fmt ") and body.len >= 16) {
            const afmt = std.mem.readInt(u16, body[0..2], .little);
            if (afmt != 1) return error.NonPcmWav;
            channels = std.mem.readInt(u16, body[2..4], .little);
            sample_rate = std.mem.readInt(u32, body[4..8], .little);
            block_align = std.mem.readInt(u16, body[12..14], .little);
            bits_per_sample = std.mem.readInt(u16, body[14..16], .little);
        } else if (std.mem.eql(u8, cid, "data")) {
            data_bytes = csz;
        }
        pos += 8 + csz + (csz & 1);
    }
    if (block_align == 0 or data_bytes == null) return error.IncompleteWav;
    return .{
        .channels = channels,
        .sample_rate = sample_rate,
        .bits_per_sample = bits_per_sample,
        .frames = data_bytes.? / block_align,
    };
}

const MusicSpec = struct { role: []const u8, source: []const u8, proof: []const u8 };
pub const proven_music = [_]MusicSpec{
    .{ .role = "palace", .source = "DATA/MUSIC/109.WAV", .proof = "GSDLL.DLL!CSoundMan::InCastle (0x10018fd1, 0x6d)" },
    .{ .role = "audience", .source = "DATA/MUSIC/44.WAV", .proof = "GREGTOWN.DLL / GTOWN2.DLL + BASE1_JP.DLL MusicDialog[1]" },
    .{ .role = "world_a", .source = "DATA/MUSIC/30.WAV", .proof = "GSWIN.DLL!CGameMainWin::CreateField (0x100490f3)" },
    .{ .role = "world_c", .source = "DATA/MUSIC/31.WAV", .proof = "GSWIN.DLL!CGameMainWin::CreateField (0x100490ff)" },
    .{ .role = "battle", .source = "DATA/MUSIC/68.WAV", .proof = "GSWIN.DLL!CBattleWin::Create (0x1002acf2)" },
    .{ .role = "boss", .source = "DATA/MUSIC/69.WAV", .proof = "GSWIN.DLL!CBattleWin::Create (0x1002acdf, boss flag 0x40)" },
    .{ .role = "victory", .source = "DATA/MUSIC/70.WAV", .proof = "GSWIN.DLL battle result screen (0x10019e70)" },
    .{ .role = "defeat", .source = "DATA/MUSIC/36.WAV", .proof = "GSWIN.DLL GameOver (0x1003ed0d, beside go_bg.cbm)" },
    .{ .role = "area_b", .source = "DATA/MUSIC/51.WAV", .proof = "KAKU.DLL / SEIKA.DLL / KOUAN.DLL / ExitDice (0x1004a276)" },
    .{ .role = "lakeshore", .source = "DATA/MUSIC/96.WAV", .proof = "TORAN.DLL!CSoundMan::Play (0x10003aa1, 0x10003ade, 0x60)" },
    .{ .role = "dice", .source = "DATA/MUSIC/82.WAV", .proof = "GSWIN.DLL!CDiceGameWin::Create (0x1003e521)" },
    .{ .role = "card", .source = "DATA/MUSIC/84.WAV", .proof = "GSWIN.DLL!CCardGameWin::Create (0x100392f9)" },
    .{ .role = "ruins", .source = "DATA/MUSIC/53.WAV", .proof = "TORAN2..5.DLL / SEIFUZAN.DLL / DOWERFU3.DLL" },
    .{ .role = "headquarters", .source = "DATA/MUSIC/42.WAV", .proof = "TORAN.DLL / TORAN3.DLL (matches PASS.8 146.1s vs 144.3s)" },
    .{ .role = "headquarters_base1", .source = "DATA/MUSIC/32.WAV", .proof = "BASE1/2/3.DLL + ExitDice/ExitCard/ExitCoin" },
    .{ .role = "headquarters_base3", .source = "DATA/MUSIC/33.WAV", .proof = "BASE1/2/3.DLL + ExitDice/ExitCard/ExitCoin" },
    .{ .role = "founding", .source = "DATA/MUSIC/37.WAV", .proof = "TORAN3.DLL / BASE2/3.DLL (matches XA2. ch0 122.55s vs 122.56s)" },
    .{ .role = "mansion", .source = "DATA/MUSIC/52.WAV", .proof = "KOUAN.DLL / MORABIRI.DLL / SONIALE.DLL" },
    .{ .role = "wheel", .source = "DATA/MUSIC/79.WAV", .proof = "KOUAN.DLL / GRADEN.DLL / NECLAUDE.DLL" },
    .{ .role = "infiltration", .source = "DATA/MUSIC/89.WAV", .proof = "KOUAN.DLL / RENACUMP.DLL / SEIKA.DLL" },
    .{ .role = "duel", .source = "DATA/MUSIC/71.WAV", .proof = "GSWIN.DLL!CIkkiGameWin::Create (0x10004518)" },
    .{ .role = "war_0", .source = "DATA/MUSIC/38.WAV", .proof = "WAR.DLL (0x10007b6e, push 0x26)" },
    .{ .role = "war_1", .source = "DATA/MUSIC/39.WAV", .proof = "WAR.DLL (0x1000fb28, push 0x27)" },
    .{ .role = "ending", .source = "DATA/MUSIC/41.WAV", .proof = "ENDING.DLL (0x10001b38, push 0x29)" },
};

const JukeboxSpec = struct { id: u8, title: []const u8 };
pub const jukebox_tracks = [16]JukeboxSpec{
    .{ .id = 43, .title = "Imperial Palace" },
    .{ .id = 44, .title = "Imperial Capital Gregminster" },
    .{ .id = 46, .title = "Rockland" },
    .{ .id = 48, .title = "Distant Mountain" },
    .{ .id = 49, .title = "Black Forest" },
    .{ .id = 51, .title = "Eternal Flow" },
    .{ .id = 54, .title = "Mysterious Forest" },
    .{ .id = 56, .title = "Dwarf Vault" },
    .{ .id = 57, .title = "A Moment of Peace" },
    .{ .id = 60, .title = "Gorgeous Scarleticia" },
    .{ .id = 61, .title = "Gathered Warriors" },
    .{ .id = 62, .title = "In the Silence" },
    .{ .id = 63, .title = "Black Bride" },
    .{ .id = 64, .title = "Dragon Knights" },
    .{ .id = 65, .title = "Dancing Girl" },
    .{ .id = 66, .title = "Lost Days" },
};

pub fn exportAudio(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !struct { roles: usize, jukebox: usize } {
    try out_dir.createDirPath(io, "audio/jukebox");

    const ExportedTrack = struct {
        role: []const u8,
        rel_name: []const u8,
        source: []const u8,
        proof: []const u8,
        sample_rate: u32,
        frames: u32,
        channels: u16,
        bits_per_sample: u16,
        sha256: [64]u8,
    };

    var tracks: [proven_music.len]ExportedTrack = undefined;
    for (proven_music, &tracks) |spec, *out| {
        const raw = try iso.read(io, allocator, spec.source);
        defer allocator.free(raw);
        const info = try parseWavInfo(raw);
        const rel_name = try std.fmt.allocPrint(allocator, "{s}.wav", .{spec.role});
        const full_rel = try std.fmt.allocPrint(allocator, "audio/{s}", .{rel_name});
        try out_dir.writeFile(io, .{ .sub_path = full_rel, .data = raw });
        out.* = .{
            .role = spec.role,
            .rel_name = rel_name,
            .source = spec.source,
            .proof = spec.proof,
            .sample_rate = info.sample_rate,
            .frames = info.frames,
            .channels = info.channels,
            .bits_per_sample = info.bits_per_sample,
            .sha256 = pc_iso.sha256Hex(raw),
        };
    }

    const findTrack = struct {
        fn get(list: []const ExportedTrack, role: []const u8) ExportedTrack {
            for (list) |t| if (std.mem.eql(u8, t.role, role)) return t;
            unreachable;
        }
    }.get;

    // Emit Zig-native runtime audio manifests (`audio/battle.zon`, `audio/defeat.zon`, `audio/dice.zon`).
    const BattleId = enum { battle, boss, victory };
    const BattleEntry = struct { id: BattleId, path: []const u8, sample_rate: u32, frames: u32, loop_start_frame: u32 = 0, volume: u8 = 127, sha256: []const u8 };
    const t_battle = findTrack(&tracks, "battle");
    const t_boss = findTrack(&tracks, "boss");
    const t_victory = findTrack(&tracks, "victory");
    const battle_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-battle-audio/1",
        .tracks = [3]BattleEntry{
            .{ .id = .battle, .path = t_battle.rel_name, .sample_rate = t_battle.sample_rate, .frames = t_battle.frames, .sha256 = &t_battle.sha256 },
            .{ .id = .boss, .path = t_boss.rel_name, .sample_rate = t_boss.sample_rate, .frames = t_boss.frames, .sha256 = &t_boss.sha256 },
            .{ .id = .victory, .path = t_victory.rel_name, .sample_rate = t_victory.sample_rate, .frames = t_victory.frames, .sha256 = &t_victory.sha256 },
        },
    });
    try out_dir.writeFile(io, .{ .sub_path = "audio/battle.zon", .data = battle_zon });

    const DefeatId = enum { defeat };
    const t_defeat = findTrack(&tracks, "defeat");
    const defeat_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-defeat-audio/1",
        .id = DefeatId.defeat,
        .path = t_defeat.rel_name,
        .sample_rate = t_defeat.sample_rate,
        .frames = t_defeat.frames,
        .volume = @as(u8, 127),
        .repeat = false,
        .sha256 = &t_defeat.sha256,
    });
    try out_dir.writeFile(io, .{ .sub_path = "audio/defeat.zon", .data = defeat_zon });

    const DiceId = enum { area_b, dice };
    const DiceEntry = struct { id: DiceId, path: []const u8, sample_rate: u32, frames: u32, loop_start_frame: u32 = 0, volume: u8 = 127, sha256: []const u8 };
    const t_area_b = findTrack(&tracks, "area_b");
    const t_dice = findTrack(&tracks, "dice");
    const dice_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-dice-audio/1",
        .tracks = [2]DiceEntry{
            .{ .id = .area_b, .path = t_area_b.rel_name, .sample_rate = t_area_b.sample_rate, .frames = t_area_b.frames, .sha256 = &t_area_b.sha256 },
            .{ .id = .dice, .path = t_dice.rel_name, .sample_rate = t_dice.sample_rate, .frames = t_dice.frames, .sha256 = &t_dice.sha256 },
        },
    });
    try out_dir.writeFile(io, .{ .sub_path = "audio/dice.zon", .data = dice_zon });

    const JukeboxRec = struct { index: usize, pc_track_id: u8, title: []const u8, path: []const u8, sample_rate: u32, frames: u32, sha256: []const u8 };
    var jb_recs: [16]JukeboxRec = undefined;
    for (jukebox_tracks, &jb_recs, 0..) |jb, *out, i| {
        const src = try std.fmt.allocPrint(allocator, "DATA/MUSIC/{d}.WAV", .{jb.id});
        const raw = try iso.read(io, allocator, src);
        defer allocator.free(raw);
        const info = try parseWavInfo(raw);
        const rel = try std.fmt.allocPrint(allocator, "audio/jukebox/track_{d:0>2}.wav", .{i});
        try out_dir.writeFile(io, .{ .sub_path = rel, .data = raw });
        out.* = .{
            .index = i,
            .pc_track_id = jb.id,
            .title = jb.title,
            .path = rel,
            .sample_rate = info.sample_rate,
            .frames = info.frames,
            .sha256 = try allocator.dupe(u8, &pc_iso.sha256Hex(raw)),
        };
    }

    const SummaryTrack = struct { role: []const u8, path: []const u8, source: []const u8, proof: []const u8, sample_rate: u32, frames: u32, sha256: []const u8 };
    var summary_tracks: [proven_music.len]SummaryTrack = undefined;
    for (&tracks, &summary_tracks) |*t, *st| {
        st.* = .{
            .role = t.role,
            .path = t.rel_name,
            .source = t.source,
            .proof = t.proof,
            .sample_rate = t.sample_rate,
            .frames = t.frames,
            .sha256 = &t.sha256,
        };
    }
    // Emit `audio/audio.zon` (`suikoden-opening-audio/1`) for `field_audio.load`.
    const OpeningId = enum { palace, audience };
    const OpeningEntry = struct { id: OpeningId, path: []const u8, sample_rate: u32, frames: u32, loop_start_frame: u32 = 0, volume: u8 = 127 };
    const t_palace = findTrack(&tracks, "palace");
    const t_audience = findTrack(&tracks, "audience");
    const opening_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-opening-audio/1",
        .tracks = [2]OpeningEntry{
            .{ .id = .palace, .path = t_palace.rel_name, .sample_rate = t_palace.sample_rate, .frames = t_palace.frames },
            .{ .id = .audience, .path = t_audience.rel_name, .sample_rate = t_audience.sample_rate, .frames = t_audience.frames },
        },
    });
    try out_dir.writeFile(io, .{ .sub_path = "audio/audio.zon", .data = opening_zon });

    const audio_zon = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-audio/1",
        .release = @tagName(iso.info.release),
        .tracks = &summary_tracks,
        .jukebox = &jb_recs,
    });
    try out_dir.writeFile(io, .{ .sub_path = "audio/pc_audio.zon", .data = audio_zon });

    return .{ .roles = tracks.len, .jukebox = jb_recs.len };
}

// ---------------------------------------------------------------------------
// 6. Battle Monsters, Magic & Battlegrounds (`battle/battle.zon`)
// ---------------------------------------------------------------------------

fn stemOf(path: []const u8) []const u8 {
    const slash = if (std.mem.lastIndexOfScalar(u8, path, '/')) |idx| idx + 1 else 0;
    const base = path[slash..];
    const dot = std.mem.lastIndexOfScalar(u8, base, '.') orelse base.len;
    return base[0..dot];
}

fn sortedMatching(allocator: std.mem.Allocator, iso: *const pc_iso.PcIso, prefix: []const u8, suffix: []const u8) ![]pc_iso.AssetEntry {
    var list: std.ArrayList(pc_iso.AssetEntry) = .empty;
    for (iso.entries) |e| {
        if (std.mem.startsWith(u8, e.path, prefix) and std.mem.endsWith(u8, e.path, suffix)) {
            try list.append(allocator, e);
        }
    }
    const slice = try list.toOwnedSlice(allocator);
    std.mem.sort(pc_iso.AssetEntry, slice, {}, struct {
        fn less(_: void, a: pc_iso.AssetEntry, b: pc_iso.AssetEntry) bool {
            return std.mem.lessThan(u8, a.path, b.path);
        }
    }.less);
    return slice;
}

pub const BattleExportResult = struct {
    monsters: usize,
    magic: usize,
    grounds: usize,
    total_frames: usize,
};

pub fn exportBattle(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !BattleExportResult {
    try out_dir.createDirPath(io, "battle/monsters");
    try out_dir.createDirPath(io, "battle/magic");
    try out_dir.createDirPath(io, "battle/grounds");

    const FrameRec = struct {
        frame: usize,
        path: []const u8,
        tex_w: u16,
        tex_h: u16,
        disp_w: u16,
        disp_h: u16,
        anchor_x: ?u16,
        anchor_y: ?u16,
        sha256: []const u8,
    };
    const ZacSetRec = struct {
        stem: []const u8,
        source_zac: []const u8,
        source_zdc: ?[]const u8,
        frame_count: usize,
        anim_count: ?u32,
        script_count: ?u32,
        frames: []const FrameRec,
    };
    const GroundRec = struct {
        stem: []const u8,
        source: []const u8,
        path: []const u8,
        width: u16,
        height: u16,
        sha256: []const u8,
    };

    const exportZacGroup = struct {
        fn run(
            inner_io: std.Io,
            alloc: std.mem.Allocator,
            inner_iso: *pc_iso.PcIso,
            dir: std.Io.Dir,
            src_prefix: []const u8,
            dst_group: []const u8,
            total_frames: *usize,
        ) ![]ZacSetRec {
            const zacs = try sortedMatching(alloc, inner_iso, src_prefix, ".ZAC");
            const out = try alloc.alloc(ZacSetRec, zacs.len);
            for (zacs, out) |entry, *rec| {
                const stem = stemOf(entry.path);
                const zac_raw = try inner_iso.readEntry(inner_io, alloc, entry);
                defer alloc.free(zac_raw);
                const zac = try pc_z2.decodeZac(alloc, zac_raw);
                defer zac.deinit(alloc);

                const zdc_path = try std.fmt.allocPrint(alloc, "{s}{s}.ZDC", .{ src_prefix, stem });
                var zdc: ?pc_z2.OwnedZdc = null;
                if (inner_iso.find(zdc_path)) |zdc_entry| {
                    const zdc_raw = try inner_iso.readEntry(inner_io, alloc, zdc_entry);
                    defer alloc.free(zdc_raw);
                    zdc = try pc_z2.decodeZdcDescriptor(alloc, zdc_raw);
                }
                defer if (zdc) |d| d.deinit(alloc);

                const sub = try std.fmt.allocPrint(alloc, "battle/{s}/{s}", .{ dst_group, stem });
                try dir.createDirPath(inner_io, sub);
                const frecs = try alloc.alloc(FrameRec, zac.frames.len);
                for (zac.frames, frecs, 0..) |frame, *frec, fi| {
                    const px = try frame.renderRgba(alloc, true);
                    defer alloc.free(px);
                    const png = try rgba_png.encode(alloc, frame.tex_w, frame.tex_h, px);
                    defer alloc.free(png);
                    const fpath = try std.fmt.allocPrint(alloc, "battle/{s}/{s}/frame_{d:0>3}.png", .{ dst_group, stem, fi });
                    try dir.writeFile(inner_io, .{ .sub_path = fpath, .data = png });
                    const has_anchor = if (zdc) |d| fi < d.frames.len else false;
                    frec.* = .{
                        .frame = fi,
                        .path = fpath,
                        .tex_w = frame.tex_w,
                        .tex_h = frame.tex_h,
                        .disp_w = frame.disp_w,
                        .disp_h = frame.disp_h,
                        .anchor_x = if (has_anchor) zdc.?.frames[fi].anchor_x else null,
                        .anchor_y = if (has_anchor) zdc.?.frames[fi].anchor_y else null,
                        .sha256 = try alloc.dupe(u8, &pc_iso.sha256Hex(png)),
                    };
                }
                total_frames.* += zac.frames.len;
                rec.* = .{
                    .stem = stem,
                    .source_zac = entry.path,
                    .source_zdc = if (zdc != null) zdc_path else null,
                    .frame_count = zac.frames.len,
                    .anim_count = if (zdc) |d| d.anim_count else null,
                    .script_count = if (zdc) |d| d.script_count else null,
                    .frames = frecs,
                };
            }
            return out;
        }
    }.run;

    var total_frames: usize = 0;
    const monsters = try exportZacGroup(io, allocator, iso, out_dir, "FDATA/MONSTER/", "monsters", &total_frames);
    const magic = try exportZacGroup(io, allocator, iso, out_dir, "FDATA/MAGIC/", "magic", &total_frames);

    const g_entries = try sortedMatching(allocator, iso, "FDATA/G/", ".ZIC");
    const grounds = try allocator.alloc(GroundRec, g_entries.len);
    for (g_entries, grounds) |entry, *out| {
        const stem = stemOf(entry.path);
        const raw = try iso.readEntry(io, allocator, entry);
        defer allocator.free(raw);
        const img = try pc_z2.decodeZ2(allocator, raw);
        defer img.deinit(allocator);
        const px = try img.frame.renderRgba(allocator, true);
        defer allocator.free(px);
        const png = try rgba_png.encode(allocator, img.frame.tex_w, img.frame.tex_h, px);
        defer allocator.free(png);
        const rel = try std.fmt.allocPrint(allocator, "battle/grounds/{s}.png", .{stem});
        try out_dir.writeFile(io, .{ .sub_path = rel, .data = png });
        out.* = .{
            .stem = stem,
            .source = entry.path,
            .path = rel,
            .width = img.frame.tex_w,
            .height = img.frame.tex_h,
            .sha256 = try allocator.dupe(u8, &pc_iso.sha256Hex(png)),
        };
    }

    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-battle/1",
        .release = @tagName(iso.info.release),
        .monster_count = monsters.len,
        .magic_count = magic.len,
        .ground_count = grounds.len,
        .monsters = monsters,
        .magic = magic,
        .grounds = grounds,
    });
    try out_dir.writeFile(io, .{ .sub_path = "battle/battle.zon", .data = manifest });

    return .{ .monsters = monsters.len, .magic = magic.len, .grounds = grounds.len, .total_frames = total_frames };
}

// ---------------------------------------------------------------------------
// 7. Minigames (`DATA/{DICE,CARD,COIN}/*.ZIM` -> `minigames/minigames.zon`)
// ---------------------------------------------------------------------------

pub fn exportMinigames(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !usize {
    const ImageRec = struct {
        game: []const u8,
        stem: []const u8,
        source: []const u8,
        path: []const u8,
        tex_w: u16,
        tex_h: u16,
        disp_w: u16,
        disp_h: u16,
        sha256: []const u8,
    };
    const groups = [_]struct { name: []const u8, prefix: []const u8 }{
        .{ .name = "dice", .prefix = "DATA/DICE/" },
        .{ .name = "card", .prefix = "DATA/CARD/" },
        .{ .name = "coin", .prefix = "DATA/COIN/" },
    };

    var records: std.ArrayList(ImageRec) = .empty;
    for (groups) |g| {
        const sub = try std.fmt.allocPrint(allocator, "minigames/{s}", .{g.name});
        try out_dir.createDirPath(io, sub);
        const entries = try sortedMatching(allocator, iso, g.prefix, ".ZIM");
        for (entries) |entry| {
            const stem = stemOf(entry.path);
            const raw = try iso.readEntry(io, allocator, entry);
            defer allocator.free(raw);
            const img = try pc_z2.decodeZ2(allocator, raw);
            defer img.deinit(allocator);
            const px = try img.frame.renderRgba(allocator, true);
            defer allocator.free(px);
            const png = try rgba_png.encode(allocator, img.frame.tex_w, img.frame.tex_h, px);
            defer allocator.free(png);
            const rel = try std.fmt.allocPrint(allocator, "minigames/{s}/{s}.png", .{ g.name, stem });
            try out_dir.writeFile(io, .{ .sub_path = rel, .data = png });
            try records.append(allocator, .{
                .game = g.name,
                .stem = stem,
                .source = entry.path,
                .path = rel,
                .tex_w = img.frame.tex_w,
                .tex_h = img.frame.tex_h,
                .disp_w = img.frame.disp_w,
                .disp_h = img.frame.disp_h,
                .sha256 = try allocator.dupe(u8, &pc_iso.sha256Hex(png)),
            });
        }
    }

    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-minigames/1",
        .release = @tagName(iso.info.release),
        .count = records.items.len,
        .images = records.items,
    });
    try out_dir.writeFile(io, .{ .sub_path = "minigames/minigames.zon", .data = manifest });
    return records.items.len;
}

// ---------------------------------------------------------------------------
// 8. Field Areas, World Maps, Special Scenes & OMAKE (`areas/areas.zon`)
// ---------------------------------------------------------------------------

pub const CbmCategory = enum { area, world, scene_ui, other };

pub fn classifyCbmPath(path: []const u8) ?CbmCategory {
    if (!std.mem.startsWith(u8, path, "DATA/") or !std.mem.endsWith(u8, path, ".CBM")) return null;
    if (std.mem.startsWith(u8, path, "DATA/CHARA/")) return null;
    if (std.mem.startsWith(u8, path, "DATA/FIELD/")) return .world;
    if (std.mem.startsWith(u8, path, "DATA/OTHER/")) return .other;
    for ([_][]const u8{ "DATA/ENDING/", "DATA/GAMEOVER/", "DATA/NAME/", "DATA/MELODY/", "DATA/WALL/", "DATA/DRAFLY/" }) |p| {
        if (std.mem.startsWith(u8, path, p)) return .scene_ui;
    }
    return .area;
}

pub const AreaExportResult = struct {
    areas: usize = 0,
    world: usize = 0,
    scene_ui: usize = 0,
    other: usize = 0,
    omake: usize = 0,
};

pub fn exportAreas(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !AreaExportResult {
    const SheetRec = struct {
        category: []const u8,
        folder: []const u8,
        stem: []const u8,
        source: []const u8,
        path: []const u8,
        width: u32,
        height: u32,
        bpp: u16,
        sha256: []const u8,
    };

    var selected: std.ArrayList(pc_iso.AssetEntry) = .empty;
    for (iso.entries) |e| {
        if (classifyCbmPath(e.path) != null or (std.mem.startsWith(u8, e.path, "OMAKE/") and std.mem.endsWith(u8, e.path, ".BMP"))) {
            try selected.append(allocator, e);
        }
    }
    std.mem.sort(pc_iso.AssetEntry, selected.items, {}, struct {
        fn less(_: void, a: pc_iso.AssetEntry, b: pc_iso.AssetEntry) bool {
            return std.mem.lessThan(u8, a.path, b.path);
        }
    }.less);

    var counts: AreaExportResult = .{};
    const recs = try allocator.alloc(SheetRec, selected.items.len);
    for (selected.items, recs) |entry, *out| {
        const is_omake = std.mem.startsWith(u8, entry.path, "OMAKE/");
        const cat_name: []const u8 = if (is_omake) blk: {
            counts.omake += 1;
            break :blk "omake";
        } else switch (classifyCbmPath(entry.path).?) {
            .area => blk: {
                counts.areas += 1;
                break :blk "area";
            },
            .world => blk: {
                counts.world += 1;
                break :blk "world";
            },
            .scene_ui => blk: {
                counts.scene_ui += 1;
                break :blk "scene_ui";
            },
            .other => blk: {
                counts.other += 1;
                break :blk "other";
            },
        };

        const raw = try iso.readEntry(io, allocator, entry);
        defer allocator.free(raw);
        const img = if (is_omake) try pc_szdd.decodeBmp(allocator, raw) else try pc_szdd.decodeCbm(allocator, raw);
        defer img.deinit(allocator);
        const png = try rgba_png.encode(allocator, img.width, img.height, img.pixels);
        defer allocator.free(png);

        // Extract folder segment (second path component, e.g. YOUBAR or FULLCOLOR)
        const first_slash = std.mem.indexOfScalar(u8, entry.path, '/').?;
        const rest = entry.path[first_slash + 1 ..];
        const second_slash = std.mem.indexOfScalar(u8, rest, '/') orelse rest.len;
        const folder = rest[0..second_slash];
        const stem = stemOf(entry.path);

        const sub = try std.fmt.allocPrint(allocator, "areas/{s}/{s}", .{ cat_name, folder });
        try out_dir.createDirPath(io, sub);
        const rel = try std.fmt.allocPrint(allocator, "areas/{s}/{s}/{s}.png", .{ cat_name, folder, stem });
        try out_dir.writeFile(io, .{ .sub_path = rel, .data = png });

        out.* = .{
            .category = cat_name,
            .folder = folder,
            .stem = stem,
            .source = entry.path,
            .path = rel,
            .width = img.width,
            .height = img.height,
            .bpp = img.bpp,
            .sha256 = try allocator.dupe(u8, &pc_iso.sha256Hex(png)),
        };
    }

    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-areas/1",
        .release = @tagName(iso.info.release),
        .area_count = counts.areas,
        .world_count = counts.world,
        .scene_ui_count = counts.scene_ui,
        .other_count = counts.other,
        .omake_count = counts.omake,
        .sheets = recs,
    });
    try out_dir.writeFile(io, .{ .sub_path = "areas/areas.zon", .data = manifest });
    return counts;
}

// ---------------------------------------------------------------------------
// 9. Field & Battle SFX (`DATA/SOUND/*.WAV` + `FDATA/SOUND/*.WAV` -> `audio/sfx/sfx.zon`)
// ---------------------------------------------------------------------------

pub fn exportSfx(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !struct { field: usize, battle: usize } {
    const SfxRec = struct {
        bank: []const u8,
        stem: []const u8,
        source: []const u8,
        path: []const u8,
        channels: u16,
        sample_rate: u32,
        bits_per_sample: u16,
        frames: u32,
        sha256: []const u8,
    };

    try out_dir.createDirPath(io, "audio/sfx/field");
    try out_dir.createDirPath(io, "audio/sfx/battle");

    var recs: std.ArrayList(SfxRec) = .empty;
    var field_cnt: usize = 0;
    var battle_cnt: usize = 0;

    for ([_]struct { bank: []const u8, prefix: []const u8 }{
        .{ .bank = "field", .prefix = "DATA/SOUND/" },
        .{ .bank = "battle", .prefix = "FDATA/SOUND/" },
    }) |spec| {
        const entries = try sortedMatching(allocator, iso, spec.prefix, ".WAV");
        for (entries) |entry| {
            const stem = stemOf(entry.path);
            if (stem.len > 0 and stem[0] == '_') continue; // skip dev backup `_237.WAV`
            const raw = try iso.readEntry(io, allocator, entry);
            defer allocator.free(raw);
            const info = parseWavInfo(raw) catch continue;
            const rel = try std.fmt.allocPrint(allocator, "audio/sfx/{s}/{s}.wav", .{ spec.bank, stem });
            try out_dir.writeFile(io, .{ .sub_path = rel, .data = raw });
            try recs.append(allocator, .{
                .bank = spec.bank,
                .stem = stem,
                .source = entry.path,
                .path = rel,
                .channels = info.channels,
                .sample_rate = info.sample_rate,
                .bits_per_sample = info.bits_per_sample,
                .frames = info.frames,
                .sha256 = try allocator.dupe(u8, &pc_iso.sha256Hex(raw)),
            });
            if (std.mem.eql(u8, spec.bank, "field")) field_cnt += 1 else battle_cnt += 1;
        }
    }

    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-sfx/1",
        .release = @tagName(iso.info.release),
        .field_count = field_cnt,
        .battle_count = battle_cnt,
        .cues = recs.items,
    });
    try out_dir.writeFile(io, .{ .sub_path = "audio/sfx/sfx.zon", .data = manifest });
    return .{ .field = field_cnt, .battle = battle_cnt };
}

test "parseWavInfo extracts PCM metadata cleanly" {
    var wav: [60]u8 = @splat(0);
    @memcpy(wav[0..4], "RIFF");
    std.mem.writeInt(u32, wav[4..8], 52, .little);
    @memcpy(wav[8..12], "WAVE");
    @memcpy(wav[12..16], "fmt ");
    std.mem.writeInt(u32, wav[16..20], 16, .little);
    std.mem.writeInt(u16, wav[20..22], 1, .little);
    std.mem.writeInt(u16, wav[22..24], 2, .little);
    std.mem.writeInt(u32, wav[24..28], 22050, .little);
    std.mem.writeInt(u32, wav[28..32], 22050 * 4, .little);
    std.mem.writeInt(u16, wav[32..34], 4, .little);
    std.mem.writeInt(u16, wav[34..36], 16, .little);
    @memcpy(wav[36..40], "data");
    std.mem.writeInt(u32, wav[40..44], 16, .little);
    const info = try parseWavInfo(&wav);
    try std.testing.expectEqual(@as(u16, 2), info.channels);
    try std.testing.expectEqual(@as(u32, 22050), info.sample_rate);
    try std.testing.expectEqual(@as(u16, 16), info.bits_per_sample);
    try std.testing.expectEqual(@as(u32, 4), info.frames);
}

test "78 playable character specs have unique keys, play_ids, and stems" {
    for (characters, 0..) |a, i| {
        for (characters[0..i]) |b| {
            try std.testing.expect(!std.mem.eql(u8, a.key, b.key));
            try std.testing.expect(a.play_id != b.play_id);
            try std.testing.expect(!std.mem.eql(u8, a.stem, b.stem));
        }
    }
}

test "classifyCbmPath separates areas, world maps, scenes, other, and excludes CHARA" {
    try std.testing.expectEqual(@as(?CbmCategory, .area), classifyCbmPath("DATA/YOUBAR/VAA.CBM"));
    try std.testing.expectEqual(@as(?CbmCategory, .world), classifyCbmPath("DATA/FIELD/FIELD_A.CBM"));
    try std.testing.expectEqual(@as(?CbmCategory, .scene_ui), classifyCbmPath("DATA/ENDING/END1.CBM"));
    try std.testing.expectEqual(@as(?CbmCategory, .other), classifyCbmPath("DATA/OTHER/BATH00.CBM"));
    try std.testing.expectEqual(@as(?CbmCategory, null), classifyCbmPath("DATA/CHARA/HERO.CBM"));
    try std.testing.expectEqual(@as(?CbmCategory, null), classifyCbmPath("DATA/CHARA/FACE/HERO.CBM"));
    try std.testing.expectEqualStrings("VAA", stemOf("DATA/YOUBAR/VAA.CBM"));
}
