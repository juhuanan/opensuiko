//! End-to-end headless boot test for a standalone PSP *Genso Suikoden I*
//! (`ULJM-05086`) content package. Loads `kit/work/scratch/psp-standalone`
//! strictly through the runtime `psp_package` loader (zero PS1 disc or PS1
//! canonical assets) and boots a live headless new-game session + Gallery
//! catalog. Skips cleanly on disc-free checkouts.
const std = @import("std");
const pause = @import("pause_menu");
const psp_package = @import("psp_package");

test "standalone PSP Genso Suikoden I package loads, validates every domain, and boots headlessly" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const pack_path = "../kit/work/scratch/psp-standalone";

    if (!psp_package.isPspPack(io, allocator, pack_path)) return;

    var dir = try std.Io.Dir.cwd().openDir(io, pack_path, .{});
    defer dir.close(io);

    var diag: psp_package.Diagnostic = .{};
    var pkg = psp_package.Package.load(allocator, io, dir, true, &diag) catch |err| {
        std.debug.print("PSP package load failed at {s}: {s}\n", .{ diag.path, @errorName(err) });
        return err;
    };
    defer pkg.deinit();

    // Verify all standalone PSP domains loaded cleanly.
    try std.testing.expectEqualStrings("ULJM05086", pkg.header.disc_id);
    try std.testing.expectEqual(@as(u16, 480), pkg.header.viewport.width);
    try std.testing.expectEqual(@as(u16, 272), pkg.header.viewport.height);
    try std.testing.expect(pkg.header.viewport.widescreen);
    try std.testing.expectEqual(@as(u8, 8), pkg.header.movement_directions);
    try std.testing.expectEqual(@as(usize, 8), pkg.tables.overlays.len);
    try std.testing.expectEqual(@as(usize, 108), pkg.catalog.characters.len);
    try std.testing.expectEqual(@as(usize, 179), pkg.catalog.items.len);
    try std.testing.expectEqual(@as(usize, 48), pkg.catalog.runes.len);
    try std.testing.expectEqual(@as(u16, 100), pkg.catalog.vb6_inn_price_per_member);
    try std.testing.expect(pkg.events.vb6_inn_parity);
    try std.testing.expectEqual(@as(usize, 543), pkg.events.rooms.len);
    try std.testing.expect(pkg.rooms.rooms.len >= 17);
    try std.testing.expectEqual(@as(usize, 208), pkg.portraits.images.len);
    try std.testing.expectEqual(@as(usize, 314), pkg.characters.images.len);
    try std.testing.expectEqual(@as(usize, 53), pkg.screens.images.len);
    try std.testing.expectEqual(@as(usize, 79), pkg.bgm.tracks.len);
    try std.testing.expectEqual(@as(usize, 306), pkg.sfx.wavs.len);
    try std.testing.expectEqual(@as(usize, 4), pkg.gallery_manifest.event_snapshots.len);

    // Boot a live headless PSP new-game session + Omake Gallery catalog.
    const booted = try pkg.bootNewGame();
    try std.testing.expectEqualStrings("ULJM05086", booted.disc_id);
    try std.testing.expectEqual(@as(u16, 100), booted.vb6_inn_price);
    try std.testing.expectEqual(@as(usize, 163), booted.gallery_sound_tracks);
    try std.testing.expectEqual(@as(usize, 17), booted.gallery_movies);
    try std.testing.expectEqual(@as(usize, 4), booted.gallery_snapshots);

    const gcat = try pkg.buildGalleryCatalog(allocator);
    defer allocator.free(gcat.movies);
    defer allocator.free(gcat.events);
    try std.testing.expectEqual(@as(u16, 163), gcat.catalog.sound_track_count);
    try std.testing.expectEqual(@as(usize, 4), gcat.catalog.events.len);
}

test "title gallery stays hidden by default and unlocks 4th menu item on clear data" {
    var classic: pause.title.State = .{ .selection = 2 };
    try std.testing.expectEqual(pause.title.Effect.quit, classic.tick(.{ .confirm = true }));

    var unlocked: pause.title.State = .{ .selection = 2 };
    unlocked.applyClearData(.allUnlocked(), .full_108_stars);
    try std.testing.expectEqual(pause.title.Effect.none, unlocked.tick(.{ .confirm = true }));
    try std.testing.expectEqual(@as(@TypeOf(unlocked.phase), .gallery), unlocked.phase);

    // Sound Mode -> Play Track 1 -> Cancel back to Gallery menu -> Cancel back to Title
    try std.testing.expectEqual(pause.title.Effect.none, unlocked.tick(.{ .confirm = true }));
    try std.testing.expectEqual(pause.title.Effect.gallery_action, unlocked.tick(.{ .confirm = true }));
    try std.testing.expectEqual(pause.gallery.Effect{ .play_bgm = 0 }, unlocked.gallery_effect);
    try std.testing.expectEqual(pause.title.Effect.gallery_action, unlocked.tick(.{ .cancel = true }));
    try std.testing.expectEqual(pause.gallery.Effect.stop_bgm, unlocked.gallery_effect);
    try std.testing.expectEqual(pause.title.Effect.none, unlocked.tick(.{ .cancel = true }));
    try std.testing.expectEqual(@as(@TypeOf(unlocked.phase), .title), unlocked.phase);

    // Selecting row 3 quits cleanly.
    _ = unlocked.tick(.{ .down = true });
    try std.testing.expectEqual(@as(usize, 3), unlocked.selection);
    try std.testing.expectEqual(pause.title.Effect.quit, unlocked.tick(.{ .confirm = true }));
}

test "standalone PSP Genso Suikoden II package loads, validates every domain, and boots headlessly" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const pack_path = for ([_][]const u8{
        "../kit/work/scratch/psp-s2-standalone",
        "../../../scratch/psp-s2-standalone",
    }) |candidate| {
        if (psp_package.isPspS2Pack(io, allocator, candidate)) break candidate;
    } else return error.SkipZigTest;

    var dir = try std.Io.Dir.cwd().openDir(io, pack_path, .{});
    defer dir.close(io);

    var diag: psp_package.Diagnostic = .{};
    var pkg = psp_package.S2Package.load(allocator, io, dir, true, &diag) catch |err| {
        std.debug.print("PSP S2 package load failed at {s}: {s}\n", .{ diag.path, @errorName(err) });
        return err;
    };
    defer pkg.deinit();

    try std.testing.expectEqualStrings("ULJM05086", pkg.header.disc_id);
    try std.testing.expectEqual(@as(u16, 480), pkg.header.viewport.width);
    try std.testing.expectEqual(@as(u16, 272), pkg.header.viewport.height);
    try std.testing.expect(pkg.header.viewport.widescreen);
    try std.testing.expectEqual(@as(u8, 8), pkg.header.movement_directions);
    try std.testing.expectEqual(@as(usize, 28), pkg.screens.packs_processed);
    try std.testing.expectEqual(@as(usize, 49), pkg.screens.screens_written);
    try std.testing.expectEqual(@as(usize, 1879), pkg.font.glyph_count);
    try std.testing.expectEqual(@as(usize, 111), pkg.characters.players_processed);
    try std.testing.expectEqual(@as(usize, 83), pkg.characters.battle_sheets_written);
    try std.testing.expectEqual(@as(usize, 117), pkg.portraits.ending_portraits);
    try std.testing.expectEqual(@as(usize, 148), pkg.bgm.tracks.len);
    try std.testing.expectEqual(@as(usize, 2616), pkg.sfx.wavs.len);
    try std.testing.expectEqual(@as(usize, 12), pkg.gallery_manifest.snapshots.len);

    const booted = try pkg.bootNewGame();
    try std.testing.expectEqualStrings("ULJM05086", booted.disc_id);
    try std.testing.expectEqual(@as(usize, 163), booted.gallery_sound_tracks);
    try std.testing.expectEqual(@as(usize, 17), booted.gallery_movies);
    try std.testing.expectEqual(@as(usize, 12), booted.gallery_snapshots);

    const gcat = try pkg.buildGalleryCatalog(allocator);
    defer allocator.free(gcat.movies);
    defer allocator.free(gcat.events);
    try std.testing.expectEqual(@as(u16, 163), gcat.catalog.sound_track_count);
    try std.testing.expectEqual(@as(usize, 12), gcat.catalog.events.len);
    try std.testing.expectEqualStrings("movies/op0731.pmf", gcat.movies[0].path);
}
