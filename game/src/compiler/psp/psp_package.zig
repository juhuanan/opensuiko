//! Standalone PSP *Genso Suikoden I* (`ULJM-05086`) package compiler.
//! Emits a unified `suikoden-psp-package/1` directory containing `manifest.zon`,
//! `MWo3` overlay & table metadata, `VILLAGE_WORK` events, rendered rooms,
//! character battle/field sprites, portraits, widescreen screens, duels, wars,
//! UTF-8 dialogue, BGM, decoded SFX WAVs, and Gallery/Omake data.
const std = @import("std");
const psp_audio = @import("psp_audio.zig");
const psp_graphics = @import("psp_graphics.zig");
const psp_iso = @import("psp_iso.zig");
const psp_mwo3 = @import("psp_mwo3.zig");
const psp_rooms = @import("psp_rooms.zig");
const psp_s2_graphics = @import("psp_s2_graphics.zig");
const psp_text = @import("psp_text.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const CompileOptions = struct {
    with_rooms: bool = true,
    with_movies: bool = false,
    with_omake_bgm: bool = false,
    transcode_bgm_wav: bool = false,
    decode_movie_frames: bool = false,
    room_area_filter: ?[]const u8 = null,
};

pub const PackageSummary = struct {
    overlays_verified: usize,
    event_rooms: usize,
    total_actors: usize,
    vb6_inn_verified: bool,
    vb6_inn_price: u16,
    rooms_rendered: usize,
    npc_sheets_written: usize,
    portraits_written: usize,
    character_sheets_written: usize,
    screens_written: usize,
    world_minimaps_written: usize,
    minigame_sheets_written: usize,
    font_glyphs: usize,
    duels_written: usize,
    war_images_written: usize,
    text_files_written: usize,
    bgm_tracks_written: usize,
    sfx_wavs_written: usize,
    movies_written: usize,
    event_snapshots: usize,
};

pub fn compilePackage(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_dir: []const u8,
    opts: CompileOptions,
) !PackageSummary {
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, out_dir);

    const tables = try psp_mwo3.exportTablesAndSnapshots(io, allocator, iso, out_dir);
    const events = try psp_rooms.exportEvents(io, allocator, iso, out_dir);
    const rooms: psp_rooms.RoomsSummary = if (opts.with_rooms)
        try psp_rooms.exportRooms(io, allocator, iso, out_dir, opts.room_area_filter)
    else
        .{ .areas_processed = 0, .rooms_rendered = 0 };
    const npcs: psp_rooms.NpcSummary = if (opts.with_rooms)
        try psp_rooms.exportAreaNpcs(io, allocator, iso, out_dir, opts.room_area_filter)
    else
        .{ .areas_processed = 0, .sheets_written = 0 };

    const portraits = try psp_graphics.exportPortraits(io, allocator, iso, out_dir);
    const chars = try psp_graphics.exportCharacters(io, allocator, iso, out_dir);
    const screens = try psp_graphics.exportScreens(io, allocator, iso, out_dir);
    const world = try psp_graphics.exportWorldMinimaps(io, allocator, iso, out_dir);
    const minigames = try psp_graphics.exportMinigamesAndUi(io, allocator, iso, out_dir);
    const font = try psp_graphics.exportFont(io, allocator, iso, out_dir);
    const duels = try psp_graphics.exportDuels(io, allocator, iso, out_dir);
    const wars = try psp_graphics.exportWars(io, allocator, iso, out_dir);

    const text_dir = try std.fmt.allocPrint(allocator, "{s}/text", .{out_dir});
    defer allocator.free(text_dir);
    const text_s1 = try psp_text.exportArchiveText(io, allocator, iso, "PSP_GAME/USRDIR/bin/gsd1.bin", "s1", text_dir);

    const bgm_bank: psp_audio.BgmBank = if (opts.with_omake_bgm) .all else .s1;
    const bgm = try psp_audio.exportBgmWithOptions(io, allocator, iso, bgm_bank, out_dir, .{ .transcode_wav = opts.transcode_bgm_wav });
    const sfx = try psp_audio.exportSfx(io, allocator, iso, .s1_menu, out_dir);
    const movies: psp_audio.MovieSummary = if (opts.with_movies)
        try psp_audio.exportMoviesWithOptions(io, allocator, iso, out_dir, .{ .decode_frames = opts.decode_movie_frames })
    else
        .{ .movies_written = 0, .total_bytes = 0 };

    // Write Gallery / Omake index manifest linking screens, event snapshots, BGM, and movies.
    const gallery_dir = try std.fmt.allocPrint(allocator, "{s}/gallery", .{out_dir});
    defer allocator.free(gallery_dir);
    try cwd.createDirPath(io, gallery_dir);

    const omake_bgm_count = try psp_audio.verifyBgmFile(io, allocator, iso, "PSP_GAME/USRDIR/bin/sound/bgmOmake.bin");
    const movie_count = try psp_audio.verifyMovies(io, allocator, iso);

    const gallery_manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-gallery/1",
        .modes = .{ "sound_mode", "movie_viewer", "event_viewer", "ending_viewer", "staff_roll" },
        .omake_menu_screen = "screens/omake_000.png",
        .sound_mode_tracks = omake_bgm_count,
        .movie_count = movie_count,
        .opening_saturn_movie = "movies/g1ss1998_bl.pmf",
        .event_snapshots = .{
            "gallery/event_snapshots/g1mem_000.state",
            "gallery/event_snapshots/g1mem_001.state",
            "gallery/event_snapshots/g1mem_002.state",
            "gallery/event_snapshots/g1mem_003.state",
        },
    });
    defer allocator.free(gallery_manifest);
    const gallery_path = try std.fmt.allocPrint(allocator, "{s}/gallery/manifest.zon", .{out_dir});
    defer allocator.free(gallery_path);
    try cwd.writeFile(io, .{ .sub_path = gallery_path, .data = gallery_manifest });

    // Write top-level package manifest.zon
    const summary: PackageSummary = .{
        .overlays_verified = tables.overlays_verified,
        .event_rooms = events.event_rooms,
        .total_actors = events.total_actors,
        .vb6_inn_verified = events.vb6_inn_verified,
        .vb6_inn_price = tables.vb6_inn_price,
        .rooms_rendered = rooms.rooms_rendered,
        .npc_sheets_written = npcs.sheets_written,
        .portraits_written = portraits.images_written,
        .character_sheets_written = chars.images_written,
        .screens_written = screens.images_written,
        .world_minimaps_written = world.images_written,
        .minigame_sheets_written = minigames.images_written,
        .font_glyphs = font.glyph_count,
        .duels_written = duels.images_written,
        .war_images_written = wars.images_written,
        .text_files_written = text_s1.files_written,
        .bgm_tracks_written = bgm.tracks_written,
        .sfx_wavs_written = sfx.wavs_written,
        .movies_written = movies.movies_written,
        .event_snapshots = tables.event_snapshots,
    };

    const top_manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-package/1",
        .release = @tagName(iso.info.release),
        .disc_id = iso.info.sfo.disc_id,
        .disc_version = iso.info.sfo.disc_version,
        .title = iso.info.sfo.title,
        .viewport = .{ .width = 480, .height = 272, .widescreen = true },
        .movement_directions = 8,
        .summary = summary,
    });
    defer allocator.free(top_manifest);
    const top_path = try std.fmt.allocPrint(allocator, "{s}/manifest.zon", .{out_dir});
    defer allocator.free(top_path);
    try cwd.writeFile(io, .{ .sub_path = top_path, .data = top_manifest });

    return summary;
}

pub const S2CompileOptions = struct {
    with_movies: bool = false,
    with_omake_bgm: bool = false,
    transcode_bgm_wav: bool = false,
    decode_movie_frames: bool = false,
};

pub const S2PackageSummary = struct {
    packs_processed: usize,
    screens_written: usize,
    embedded_pngs_written: usize,
    windows_written: usize,
    font_glyphs: usize,
    font_mapped_codepoints: usize,
    players_processed: usize,
    field_sheets_written: usize,
    battle_sheets_written: usize,
    player_portraits_written: usize,
    ending_portraits_written: usize,
    event_snapshots: usize,
    text_files_written: usize,
    text_lines: usize,
    bgm_tracks_written: usize,
    sfx_wavs_written: usize,
    movies_written: usize,
    omake_bgm_tracks: usize,
    total_movies: usize,
};

pub fn compileS2Package(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_dir: []const u8,
    opts: S2CompileOptions,
) !S2PackageSummary {
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, out_dir);

    const assets = try psp_s2_graphics.compileS2Assets(io, allocator, iso, out_dir);

    const bgm_bank: psp_audio.BgmBank = if (opts.with_omake_bgm) .all else .s2;
    const bgm = try psp_audio.exportBgmWithOptions(io, allocator, iso, bgm_bank, out_dir, .{ .transcode_wav = opts.transcode_bgm_wav });
    const sfx = try psp_audio.exportSfx(io, allocator, iso, .s2, out_dir);
    const movies: psp_audio.MovieSummary = if (opts.with_movies)
        try psp_audio.exportMoviesWithOptions(io, allocator, iso, out_dir, .{ .decode_frames = opts.decode_movie_frames })
    else
        .{ .movies_written = 0, .total_bytes = 0 };

    const omake_bgm_count = try psp_audio.verifyBgmFile(io, allocator, iso, "PSP_GAME/USRDIR/bin/sound/bgmOmake.bin");
    const movie_count = try psp_audio.verifyMovies(io, allocator, iso);

    const summary: S2PackageSummary = .{
        .packs_processed = assets.screens.packs_processed,
        .screens_written = assets.screens.screens_written,
        .embedded_pngs_written = assets.screens.embedded_pngs_written,
        .windows_written = assets.screens.windows_written,
        .font_glyphs = assets.font.glyph_count,
        .font_mapped_codepoints = assets.font.mapped_codepoints,
        .players_processed = assets.characters.players_processed,
        .field_sheets_written = assets.characters.field_sheets_written,
        .battle_sheets_written = assets.characters.battle_sheets_written,
        .player_portraits_written = assets.characters.player_portraits_written,
        .ending_portraits_written = assets.characters.ending_portraits_written,
        .event_snapshots = assets.snapshots.snapshots_written,
        .text_files_written = assets.text_files_written,
        .text_lines = assets.text_lines,
        .bgm_tracks_written = bgm.tracks_written,
        .sfx_wavs_written = sfx.wavs_written,
        .movies_written = movies.movies_written,
        .omake_bgm_tracks = omake_bgm_count,
        .total_movies = movie_count,
    };

    const top_manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden2-psp-package/1",
        .release = @tagName(iso.info.release),
        .disc_id = iso.info.sfo.disc_id,
        .disc_version = iso.info.sfo.disc_version,
        .title = iso.info.sfo.title,
        .viewport = .{ .width = 480, .height = 272, .widescreen = true },
        .movement_directions = 8,
        .opening_movie = "movies/op0731.pmf",
        .summary = summary,
    });
    defer allocator.free(top_manifest);
    const top_path = try std.fmt.allocPrint(allocator, "{s}/manifest.zon", .{out_dir});
    defer allocator.free(top_path);
    try cwd.writeFile(io, .{ .sub_path = top_path, .data = top_manifest });

    return summary;
}
