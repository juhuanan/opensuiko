//! Standalone pure-Zig PSP *Genso Suikoden I & II* (`ULJM-05086`) asset compiler CLI.
//! Mirrors `pc_main.zig` (`suikoden-pc-compiler`) and `saturn_main.zig` (`suikoden-saturn-compiler`).
const std = @import("std");
const psp_audio = @import("psp_audio.zig");
const psp_graphics = @import("psp_graphics.zig");
const psp_iso = @import("psp_iso.zig");
const psp_mwo3 = @import("psp_mwo3.zig");
const psp_package = @import("psp_package.zig");
const psp_rooms = @import("psp_rooms.zig");
const psp_s1_journey = @import("psp_s1_journey.zig");
const psp_s2_graphics = @import("psp_s2_graphics.zig");
const psp_s2_journey = @import("psp_s2_journey.zig");
const psp_s2_rooms = @import("psp_s2_rooms.zig");
const psp_text = @import("psp_text.zig");
const zon = @import("compiler_shared").zon_fmt;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 3) return usage();

    const cmd = args[1];
    const iso_path = args[2];

    if (std.mem.eql(u8, cmd, "inspect")) {
        return cmdInspect(init, arena, iso_path);
    }
    if (std.mem.eql(u8, cmd, "verify")) {
        return cmdVerify(init, arena, iso_path);
    }
    if (args.len < 4) return usage();
    const out_path = args[3];
    const extra_args = args[4..];
    try forbidAccepted(out_path);

    if (std.mem.eql(u8, cmd, "unpack-gsd1")) {
        return cmdUnpackGsd(init, arena, iso_path, "PSP_GAME/USRDIR/bin/gsd1.bin", "gsd1", out_path);
    }
    if (std.mem.eql(u8, cmd, "unpack-gsd2")) {
        return cmdUnpackGsd(init, arena, iso_path, "PSP_GAME/USRDIR/bin/gsd2.bin", "gsd2", out_path);
    }
    if (std.mem.eql(u8, cmd, "extract-portraits")) {
        return cmdExtract(init, arena, iso_path, out_path, .portraits, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-characters")) {
        return cmdExtract(init, arena, iso_path, out_path, .characters, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-screens")) {
        return cmdExtract(init, arena, iso_path, out_path, .screens, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-duels")) {
        return cmdExtract(init, arena, iso_path, out_path, .duels, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-war")) {
        return cmdExtract(init, arena, iso_path, out_path, .war, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-tables")) {
        return cmdExtract(init, arena, iso_path, out_path, .tables, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-events")) {
        return cmdExtract(init, arena, iso_path, out_path, .events, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-rooms")) {
        return cmdExtract(init, arena, iso_path, out_path, .rooms, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-npcs")) {
        return cmdExtract(init, arena, iso_path, out_path, .npcs, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-world")) {
        return cmdExtract(init, arena, iso_path, out_path, .world, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-minigames")) {
        return cmdExtract(init, arena, iso_path, out_path, .minigames, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-font")) {
        return cmdExtract(init, arena, iso_path, out_path, .font, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-text")) {
        return cmdExtract(init, arena, iso_path, out_path, .text, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-bgm")) {
        return cmdExtract(init, arena, iso_path, out_path, .bgm, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-sfx")) {
        return cmdExtract(init, arena, iso_path, out_path, .sfx, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-movies")) {
        return cmdExtract(init, arena, iso_path, out_path, .movies, extra_args);
    }
    if (std.mem.eql(u8, cmd, "compile-package")) {
        return cmdExtract(init, arena, iso_path, out_path, .package, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-s2-screens")) {
        return cmdExtract(init, arena, iso_path, out_path, .s2_screens, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-s2-font")) {
        return cmdExtract(init, arena, iso_path, out_path, .s2_font, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-s2-characters")) {
        return cmdExtract(init, arena, iso_path, out_path, .s2_characters, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-s2-snapshots")) {
        return cmdExtract(init, arena, iso_path, out_path, .s2_snapshots, extra_args);
    }
    if (std.mem.eql(u8, cmd, "compile-s2")) {
        return cmdExtract(init, arena, iso_path, out_path, .s2_all, extra_args);
    }
    if (std.mem.eql(u8, cmd, "compile-s2-package")) {
        return cmdExtract(init, arena, iso_path, out_path, .s2_package, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-s2-rooms")) {
        return cmdExtract(init, arena, iso_path, out_path, .s2_rooms, extra_args);
    }
    if (std.mem.eql(u8, cmd, "export-s1-journey")) {
        return cmdExtract(init, arena, iso_path, out_path, .s1_journey, extra_args);
    }
    if (std.mem.eql(u8, cmd, "export-s2-journey")) {
        return cmdExtract(init, arena, iso_path, out_path, .s2_journey, extra_args);
    }
    if (std.mem.eql(u8, cmd, "extract-all")) {
        return cmdExtract(init, arena, iso_path, out_path, .all, extra_args);
    }
    return usage();
}

fn usage() error{InvalidArguments} {
    std.log.err(
        "usage: suikoden-psp-compiler <inspect|verify|unpack-gsd1|unpack-gsd2|extract-tables|extract-events|extract-rooms|extract-portraits|extract-characters|extract-screens|extract-duels|extract-war|extract-text|extract-bgm|extract-sfx|extract-movies|compile-package|extract-s2-screens|extract-s2-font|extract-s2-characters|extract-s2-snapshots|extract-s2-rooms|compile-s2|compile-s2-package|export-s2-journey|extract-all> <iso> [<out-dir>] [--area=<name.bin>] [--scope opening|chapter1|all|<areas>] [--bank=s1|s2|omake|menu|all] [--s2|--all] [--with-movies] [--skip-rooms]",
        .{},
    );
    return error.InvalidArguments;
}

fn forbidAccepted(out_path: []const u8) !void {
    if (std.mem.indexOf(u8, out_path, "kit/work/accepted") != null or
        std.mem.indexOf(u8, out_path, "kit/work/assets_zig") != null)
    {
        std.log.err("refusing to write candidate PSP extraction into accepted tree: {s}", .{out_path});
        return error.RefusedAcceptedOutput;
    }
}

fn cmdInspect(init: std.process.Init, arena: std.mem.Allocator, iso_path: []const u8) !void {
    var iso = try psp_iso.PspIso.open(init.io, arena, init.environ_map, iso_path);
    defer iso.close(init.io);

    var gsd1 = try iso.openGsd(init.io, arena, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd1.deinit();
    var gsd2 = try iso.openGsd(init.io, arena, "PSP_GAME/USRDIR/bin/gsd2.bin");
    defer gsd2.deinit();

    const bgm1_count = try psp_audio.verifyBgmFile(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/sound/bgm1.bin");
    const bgm2_count = try psp_audio.verifyBgmFile(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/sound/bgm.bin");
    const omake_count = try psp_audio.verifyBgmFile(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/sound/bgmOmake.bin");
    const movies_count = try psp_audio.verifyMovies(init.io, arena, &iso);

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("release: {t}\n", .{iso.info.release});
    try w.print("volume_id: {s}\n", .{iso.info.volume_id});
    try w.print("disc_id: {s}\n", .{iso.info.sfo.disc_id});
    try w.print("disc_version: {s}\n", .{iso.info.sfo.disc_version});
    try w.print("title: {s}\n", .{iso.info.sfo.title});
    try w.print("umd_data: {s}\n", .{iso.info.umd_data});
    try w.print("iso_files: {d}\n", .{iso.info.iso_files});
    try w.print("gsd1_entries: {d}\n", .{gsd1.entries.len});
    try w.print("gsd2_entries: {d}\n", .{gsd2.entries.len});
    try w.print("bgm_tracks: s1={d} s2={d} omake={d}\n", .{ bgm1_count, bgm2_count, omake_count });
    try w.print("movies: {d}\n", .{movies_count});
    try w.flush();
}

fn verifyGsdArchive(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    path: []const u8,
) !struct { entries: usize, text_files: usize, total_raw_bytes: u64 } {
    var gsd = try iso.openGsd(io, allocator, path);
    defer gsd.deinit();
    var text_files: usize = 0;
    var total_raw: u64 = 0;
    for (gsd.entries) |entry| {
        const decoded = try gsd.extractEntry(io, allocator, &iso.image, entry);
        defer allocator.free(decoded);
        const hdr = try psp_iso.parseBinHeader(decoded);
        _ = try hdr.sec1.slice(decoded);
        _ = try hdr.sec2.slice(decoded);
        const txt = try hdr.text.slice(decoded);
        if (txt.len >= 2 and txt[0] == 0xFF and txt[1] == 0xFE) text_files += 1;
        total_raw += decoded.len;
    }
    return .{ .entries = gsd.entries.len, .text_files = text_files, .total_raw_bytes = total_raw };
}

fn cmdVerify(init: std.process.Init, arena: std.mem.Allocator, iso_path: []const u8) !void {
    var iso = try psp_iso.PspIso.open(init.io, arena, init.environ_map, iso_path);
    defer iso.close(init.io);

    const g1 = try verifyGsdArchive(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/gsd1.bin");
    const g2 = try verifyGsdArchive(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/gsd2.bin");
    const bgm1 = try psp_audio.verifyBgmFile(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/sound/bgm1.bin");
    const bgm2 = try psp_audio.verifyBgmFile(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/sound/bgm.bin");
    const omake = try psp_audio.verifyBgmFile(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/sound/bgmOmake.bin");
    const se_menu = try psp_audio.verifySfxFile(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/sound/seMenu.bin");
    const se1 = try psp_audio.verifySfxFile(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/sound/se1.bin");
    const se2 = try psp_audio.verifySfxFile(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/sound/se.bin");
    const movies = try psp_audio.verifyMovies(init.io, arena, &iso);

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("release: {t} ({s} v{s})\n", .{ iso.info.release, iso.info.sfo.disc_id, iso.info.sfo.disc_version });
    try w.print("gsd1: {d} entries verified, {d} utf16le text files, {d} raw bytes\n", .{ g1.entries, g1.text_files, g1.total_raw_bytes });
    try w.print("gsd2: {d} entries verified, {d} utf16le text files, {d} raw bytes\n", .{ g2.entries, g2.text_files, g2.total_raw_bytes });
    try w.print("bgm: s1={d} s2={d} omake={d} (all RIFF/WAVE verified)\n", .{ bgm1, bgm2, omake });
    try w.print("sfx: menu={d}/{d} s1={d}/{d} s2={d}/{d} (banks/vags verified)\n", .{ se_menu.banks, se_menu.vags, se1.banks, se1.vags, se2.banks, se2.vags });
    try w.print("movies: {d} PSMF streams verified\n", .{movies});
    try w.flush();
}

const UnpackedEntry = struct {
    id: u32,
    name: []const u8,
    compressed_bytes: u32,
    raw_bytes: u32,
    sha256: [64]u8,
};

fn cmdUnpackGsd(
    init: std.process.Init,
    arena: std.mem.Allocator,
    iso_path: []const u8,
    archive_path: []const u8,
    label: []const u8,
    out_dir: []const u8,
) !void {
    var iso = try psp_iso.PspIso.open(init.io, arena, init.environ_map, iso_path);
    defer iso.close(init.io);
    var gsd = try iso.openGsd(init.io, arena, archive_path);
    defer gsd.deinit();

    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(init.io, out_dir);

    var manifest: std.ArrayList(UnpackedEntry) = .empty;
    defer manifest.deinit(arena);

    for (gsd.entries) |entry| {
        const raw = try gsd.extractEntry(init.io, arena, &iso.image, entry);
        defer arena.free(raw);
        _ = try psp_iso.parseBinHeader(raw);
        const full = try std.fmt.allocPrint(arena, "{s}/{s}", .{ out_dir, entry.name });
        defer arena.free(full);
        try cwd.writeFile(init.io, .{ .sub_path = full, .data = raw });

        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(raw, &digest, .{});
        try manifest.append(arena, .{
            .id = entry.id,
            .name = entry.name,
            .compressed_bytes = entry.zsize,
            .raw_bytes = @intCast(raw.len),
            .sha256 = std.fmt.bytesToHex(digest, .lower),
        });
    }

    const mpath = try std.fmt.allocPrint(arena, "{s}/manifest.zon", .{out_dir});
    defer arena.free(mpath);
    const mbytes = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-psp-gsd-unpack/1",
        .archive = label,
        .entries = manifest.items,
    });
    defer arena.free(mbytes);
    try cwd.writeFile(init.io, .{ .sub_path = mpath, .data = mbytes });

    var stdout_buf: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    try stdout.interface.print("unpacked {s}: {d} files into {s}\n", .{ label, manifest.items.len, out_dir });
    try stdout.interface.flush();
}

const Mode = enum {
    tables,
    events,
    rooms,
    npcs,
    portraits,
    characters,
    screens,
    world,
    minigames,
    font,
    duels,
    war,
    text,
    bgm,
    sfx,
    movies,
    package,
    s2_screens,
    s2_font,
    s2_characters,
    s2_snapshots,
    s2_rooms,
    s2_all,
    s2_package,
    s1_journey,
    s2_journey,
    all,
};

fn parseAreaFilter(extra: []const []const u8) ?[]const u8 {
    for (extra) |arg| {
        if (std.mem.startsWith(u8, arg, "--area=")) return arg["--area=".len..];
    }
    return null;
}

fn parseMovieFilter(extra: []const []const u8) ?[]const u8 {
    for (extra) |arg| {
        if (std.mem.startsWith(u8, arg, "--movie=")) return arg["--movie=".len..];
    }
    return null;
}

fn parseBgmBank(extra: []const []const u8) psp_audio.BgmBank {
    for (extra) |arg| {
        if (std.mem.eql(u8, arg, "--bank=s1")) return .s1;
        if (std.mem.eql(u8, arg, "--bank=s2")) return .s2;
        if (std.mem.eql(u8, arg, "--bank=omake")) return .omake;
        if (std.mem.eql(u8, arg, "--bank=all")) return .all;
    }
    return .s1;
}

fn parseSfxBank(extra: []const []const u8) psp_audio.SfxBank {
    for (extra) |arg| {
        if (std.mem.eql(u8, arg, "--bank=menu")) return .menu;
        if (std.mem.eql(u8, arg, "--bank=s1")) return .s1;
        if (std.mem.eql(u8, arg, "--bank=s2")) return .s2;
        if (std.mem.eql(u8, arg, "--bank=all")) return .all;
    }
    return .s1;
}

fn hasFlag(extra: []const []const u8, flag: []const u8) bool {
    for (extra) |arg| if (std.mem.eql(u8, arg, flag)) return true;
    return false;
}

fn cmdExtract(
    init: std.process.Init,
    arena: std.mem.Allocator,
    iso_path: []const u8,
    out_dir: []const u8,
    mode: Mode,
    extra: []const []const u8,
) !void {
    var iso = try psp_iso.PspIso.open(init.io, arena, init.environ_map, iso_path);
    defer iso.close(init.io);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir);

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;

    if (mode == .package) {
        const s = try psp_package.compilePackage(init.io, arena, &iso, out_dir, .{
            .with_rooms = !hasFlag(extra, "--skip-rooms"),
            .with_movies = hasFlag(extra, "--with-movies"),
            .with_omake_bgm = hasFlag(extra, "--with-omake-bgm"),
            .transcode_bgm_wav = hasFlag(extra, "--wav"),
            .decode_movie_frames = hasFlag(extra, "--decode-frames"),
            .room_area_filter = parseAreaFilter(extra),
        });
        try w.print(
            "package: overlays={d} event_rooms={d} actors={d} vb6_inn={} (price={d}) rooms={d} npcs={d} portraits={d} char_sheets={d} screens={d} world={d} minigames={d} font={d} duels={d} war={d} text={d} bgm={d} sfx={d} movies={d} snapshots={d}\n",
            .{ s.overlays_verified, s.event_rooms, s.total_actors, s.vb6_inn_verified, s.vb6_inn_price, s.rooms_rendered, s.npc_sheets_written, s.portraits_written, s.character_sheets_written, s.screens_written, s.world_minimaps_written, s.minigame_sheets_written, s.font_glyphs, s.duels_written, s.war_images_written, s.text_files_written, s.bgm_tracks_written, s.sfx_wavs_written, s.movies_written, s.event_snapshots },
        );
        try w.flush();
        return;
    }
    if (mode == .s2_rooms) {
        const s = try psp_s2_rooms.exportS2Rooms(init.io, arena, &iso, out_dir, parseAreaFilter(extra));
        try w.print("s2-rooms: areas={d} rendered={d} PNGs\n", .{ s.areas_processed, s.rooms_rendered });
        try w.flush();
        return;
    }
    if (mode == .s1_journey) {
        var scope_raw: []const u8 = "opening";
        var ei: usize = 0;
        while (ei < extra.len) : (ei += 1) {
            if (std.mem.eql(u8, extra[ei], "--scope") and ei + 1 < extra.len) {
                scope_raw = extra[ei + 1];
                ei += 1;
            } else if (std.mem.startsWith(u8, extra[ei], "--scope=")) {
                scope_raw = extra[ei]["--scope=".len..];
            }
        }
        const s = try psp_s1_journey.exportS1JourneyPackage(init.io, init.gpa, &iso, out_dir, scope_raw);
        try w.print(
            "s1-journey: release={s} scope={s} areas={d} rooms={d} npcs={d} vb6_inn_price={d}\n",
            .{ s.release, s.scope, s.areas_exported, s.rooms_exported, s.total_npcs, s.vb6_inn_price },
        );
        try w.flush();
        return;
    }
    if (mode == .s2_journey) {
        var scope_raw: []const u8 = "opening";
        var ei: usize = 0;
        while (ei < extra.len) : (ei += 1) {
            if (std.mem.eql(u8, extra[ei], "--scope") and ei + 1 < extra.len) {
                scope_raw = extra[ei + 1];
                ei += 1;
            } else if (std.mem.startsWith(u8, extra[ei], "--scope=")) {
                scope_raw = extra[ei]["--scope=".len..];
            }
        }
        const s = try psp_s2_journey.exportS2JourneyPackage(init.io, init.gpa, &iso, out_dir, scope_raw);
        try w.print(
            "s2-journey: release={s} scope={s} areas={d} rooms={d} events={d} dialogues={d} bgm={d}\n",
            .{ s.release, s.scope, s.areas_exported, s.rooms_exported, s.events_exported, s.dialogue_lines, s.bgm_tracks },
        );
        try w.flush();
        return;
    }

    if (mode == .s2_all) {
        const s = try psp_s2_graphics.compileS2Assets(init.io, arena, &iso, out_dir);
        try w.print(
            "s2: packs={d} screens={d} embedded_pngs={d} windows={d} font={d} glyphs ({d} BMP) players={d} field={d} battle={d} player_portraits={d} ending_portraits={d} snapshots={d} text={d} files ({d} lines)\n",
            .{ s.screens.packs_processed, s.screens.screens_written, s.screens.embedded_pngs_written, s.screens.windows_written, s.font.glyph_count, s.font.mapped_codepoints, s.characters.players_processed, s.characters.field_sheets_written, s.characters.battle_sheets_written, s.characters.player_portraits_written, s.characters.ending_portraits_written, s.snapshots.snapshots_written, s.text_files_written, s.text_lines },
        );
        try w.flush();
        return;
    }
    if (mode == .s2_package) {
        const s = try psp_package.compileS2Package(init.io, arena, &iso, out_dir, .{
            .with_movies = hasFlag(extra, "--with-movies"),
            .with_omake_bgm = hasFlag(extra, "--with-omake-bgm"),
            .transcode_bgm_wav = hasFlag(extra, "--wav"),
            .decode_movie_frames = hasFlag(extra, "--decode-frames"),
        });
        try w.print(
            "s2-package: packs={d} screens={d} pngs={d} windows={d} font={d} players={d} field={d} battle={d} portraits={d}/{d} text={d} bgm={d} sfx={d} movies={d} snapshots={d}\n",
            .{ s.packs_processed, s.screens_written, s.embedded_pngs_written, s.windows_written, s.font_glyphs, s.players_processed, s.field_sheets_written, s.battle_sheets_written, s.player_portraits_written, s.ending_portraits_written, s.text_files_written, s.bgm_tracks_written, s.sfx_wavs_written, s.movies_written, s.event_snapshots },
        );
        try w.flush();
        return;
    }
    if (mode == .s2_screens) {
        const s = try psp_s2_graphics.exportS2Screens(init.io, arena, &iso, out_dir);
        try w.print("s2-screens: packs={d} screens={d} embedded_pngs={d} windows={d}\n", .{ s.packs_processed, s.screens_written, s.embedded_pngs_written, s.windows_written });
        try w.flush();
        return;
    }
    if (mode == .s2_font) {
        const s = try psp_s2_graphics.exportS2Font(init.io, arena, &iso, out_dir);
        try w.print("s2-font: {d} glyphs, {d} BMP mappings ({d}x{d} atlas)\n", .{ s.glyph_count, s.mapped_codepoints, s.atlas_width, s.atlas_height });
        try w.flush();
        return;
    }
    if (mode == .s2_characters) {
        const s = try psp_s2_graphics.exportS2CharactersAndPortraits(init.io, arena, &iso, out_dir);
        try w.print("s2-characters: players={d} field={d} battle={d} player_portraits={d} ending_portraits={d}\n", .{ s.players_processed, s.field_sheets_written, s.battle_sheets_written, s.player_portraits_written, s.ending_portraits_written });
        try w.flush();
        return;
    }
    if (mode == .s2_snapshots) {
        const s = try psp_s2_graphics.exportS2Snapshots(init.io, arena, &iso, out_dir);
        try w.print("s2-snapshots: {d} g2mem state files\n", .{s.snapshots_written});
        try w.flush();
        return;
    }

    if (mode == .tables or mode == .all) {
        const s = try psp_mwo3.exportTablesAndSnapshots(init.io, arena, &iso, out_dir);
        try w.print("tables: overlays={d} boot_ph={d} main_lines={d} chars={d} items={d} runes={d} vb6_inn_price={d} snapshots={d}\n", .{ s.overlays_verified, s.boot_phnum, s.main_text_lines, s.character_names, s.item_names, s.rune_names, s.vb6_inn_price, s.event_snapshots });
    }
    if (mode == .events or mode == .all) {
        const s = try psp_rooms.exportEvents(init.io, arena, &iso, out_dir);
        try w.print("events: areas={d} rooms={d} actors={d} vb6_inn_parity={}\n", .{ s.areas_processed, s.event_rooms, s.total_actors, s.vb6_inn_verified });
    }
    if (mode == .rooms or (mode == .all and !hasFlag(extra, "--skip-rooms"))) {
        const s = try psp_rooms.exportRooms(init.io, arena, &iso, out_dir, parseAreaFilter(extra));
        try w.print("rooms: areas={d} rendered={d} PNGs\n", .{ s.areas_processed, s.rooms_rendered });
    }
    if (mode == .npcs or (mode == .all and !hasFlag(extra, "--skip-rooms"))) {
        const s = try psp_rooms.exportAreaNpcs(init.io, arena, &iso, out_dir, parseAreaFilter(extra));
        try w.print("npcs: areas={d} sheets={d} PNGs\n", .{ s.areas_processed, s.sheets_written });
    }
    if (mode == .portraits or mode == .all) {
        const s = try psp_graphics.exportPortraits(init.io, arena, &iso, out_dir);
        try w.print("portraits: {d} PNGs from {d} sources\n", .{ s.images_written, s.sources_processed });
    }
    if (mode == .characters or mode == .all) {
        const s = try psp_graphics.exportCharacters(init.io, arena, &iso, out_dir);
        try w.print("characters: {d} PNGs from {d} characters\n", .{ s.images_written, s.sources_processed });
    }
    if (mode == .screens or mode == .all) {
        const s = try psp_graphics.exportScreens(init.io, arena, &iso, out_dir);
        try w.print("screens: {d} PNGs from {d} sources\n", .{ s.images_written, s.sources_processed });
    }
    if (mode == .world or mode == .all) {
        const s = try psp_graphics.exportWorldMinimaps(init.io, arena, &iso, out_dir);
        try w.print("world: {d} minimap PNGs from {d} regions\n", .{ s.images_written, s.sources_processed });
    }
    if (mode == .minigames or mode == .all) {
        const s = try psp_graphics.exportMinigamesAndUi(init.io, arena, &iso, out_dir);
        try w.print("minigames: {d} PNGs from {d} packs\n", .{ s.images_written, s.sources_processed });
    }
    if (mode == .font or mode == .all) {
        const s = try psp_graphics.exportFont(init.io, arena, &iso, out_dir);
        try w.print("font: {d} glyphs, {d} BMP mappings ({d}x{d} atlas)\n", .{ s.glyph_count, s.mapped_codepoints, s.atlas_width, s.atlas_height });
    }
    if (mode == .duels or mode == .all) {
        const s = try psp_graphics.exportDuels(init.io, arena, &iso, out_dir);
        try w.print("duels: {d} PNGs from {d} duels\n", .{ s.images_written, s.sources_processed });
    }
    if (mode == .war or mode == .all) {
        const s = try psp_graphics.exportWars(init.io, arena, &iso, out_dir);
        try w.print("war: {d} PNGs from {d} scenarios\n", .{ s.images_written, s.sources_processed });
    }
    if (mode == .text or mode == .all) {
        const text_dir = try std.fmt.allocPrint(arena, "{s}/text", .{out_dir});
        defer arena.free(text_dir);
        const want_s2 = hasFlag(extra, "--s2");
        const want_all = hasFlag(extra, "--all");
        if (!want_s2 or want_all) {
            const s1 = try psp_text.exportArchiveText(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/gsd1.bin", "s1", text_dir);
            try w.print("text/s1: {d} files, {d} lines, {d} UTF-8 bytes\n", .{ s1.files_written, s1.total_lines, s1.total_utf8_bytes });
        }
        if (want_s2 or want_all) {
            const s2 = try psp_text.exportArchiveText(init.io, arena, &iso, "PSP_GAME/USRDIR/bin/gsd2.bin", "s2", text_dir);
            try w.print("text/s2: {d} files, {d} lines, {d} UTF-8 bytes\n", .{ s2.files_written, s2.total_lines, s2.total_utf8_bytes });
        }
    }
    if (mode == .bgm or mode == .all) {
        const bank = if (mode == .all and !hasFlag(extra, "--bank=all")) psp_audio.BgmBank.s1 else parseBgmBank(extra);
        const s = try psp_audio.exportBgmWithOptions(init.io, arena, &iso, bank, out_dir, .{ .transcode_wav = hasFlag(extra, "--wav") });
        try w.print("bgm ({t}): {d} AT3 tracks, {d} bytes\n", .{ bank, s.tracks_written, s.total_bytes });
    }
    if (mode == .sfx or mode == .all) {
        const bank = if (mode == .all and !hasFlag(extra, "--bank=all")) psp_audio.SfxBank.s1_menu else parseSfxBank(extra);
        const s = try psp_audio.exportSfx(init.io, arena, &iso, bank, out_dir);
        try w.print("sfx ({t}): {d} banks, {d} WAVs\n", .{ bank, s.banks_processed, s.wavs_written });
    }
    if (mode == .movies or (mode == .all and hasFlag(extra, "--with-movies"))) {
        const s = try psp_audio.exportMoviesWithOptions(init.io, arena, &iso, out_dir, .{
            .decode_frames = hasFlag(extra, "--decode-frames"),
            .movie_filter = parseMovieFilter(extra),
        });
        try w.print("movies: {d} PMF files, {d} bytes\n", .{ s.movies_written, s.total_bytes });
    }

    try w.flush();
}
