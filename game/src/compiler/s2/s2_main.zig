//! Standalone pure-Zig PlayStation Suikoden II asset extractor CLI.
//! Mirrors `saturn_main.zig` (`suikoden-saturn-compiler`).
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const cli_paths = @import("compiler_shared").cli_paths;
const disc = @import("compiler_shared").disc;
const s2_area = @import("s2_area.zig");
const s2_audio = @import("s2_audio.zig");
const s2_campaign_compiler = @import("s2_campaign_compiler.zig");
const s2_campaign_export = @import("s2_campaign_export.zig");
const s2_duels = @import("s2_duels.zig");
const s2_event_vm = @import("s2_event_vm.zig");
const s2_field_package = @import("s2_field_package.zig");
const s2_kdt2 = @import("s2_kdt2.zig");
const s2_play = @import("s2_play.zig");
const s2_release = @import("s2_release.zig");
const s2_tables = @import("s2_tables.zig");
const s2_war = @import("s2_war.zig");
const s2_world = @import("s2_world.zig");
const zon = @import("compiler_shared").zon_fmt;

const protected_dirs = [_][]const u8{
    "kit/work/accepted",
    "../kit/work/accepted",
    "kit/work/assets_zig",
    "../kit/work/assets_zig",
    "game/assets",
    "assets",
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2) return usage();

    if (std.mem.eql(u8, args[1], "inspect")) {
        if (args.len < 3) return usage();
        return cmdInspect(init, arena, args[2]);
    }
    if (std.mem.eql(u8, args[1], "extract-tables")) {
        if (args.len < 4) return usage();
        return cmdExtractTables(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-play")) {
        if (args.len < 4) return usage();
        return cmdExtractPlay(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-area")) {
        if (args.len < 5) return usage();
        return cmdExtractArea(init, arena, args[2], args[3], args[4]);
    }
    if (std.mem.eql(u8, args[1], "sweep-areas")) {
        if (args.len < 4) return usage();
        return cmdSweepAreas(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "sweep-events")) {
        if (args.len < 3) return usage();
        return cmdSweepEvents(init, arena, args[2], if (args.len >= 4) args[3] else null);
    }
    if (std.mem.eql(u8, args[1], "extract-duels")) {
        if (args.len < 4) return usage();
        return cmdExtractDuels(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-audio")) {
        if (args.len < 4) return usage();
        const with_xa = args.len >= 5 and std.mem.eql(u8, args[4], "--xa");
        return cmdExtractAudio(init, arena, args[2], args[3], with_xa);
    }
    if (std.mem.eql(u8, args[1], "extract-world")) {
        if (args.len < 4) return usage();
        return cmdExtractWorld(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-war")) {
        if (args.len < 4) return usage();
        return cmdExtractWar(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-kdt2")) {
        if (args.len < 4) return usage();
        return cmdExtractKdt2(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-va01-bundle")) {
        if (args.len < 4) return usage();
        return cmdExtractVa01Bundle(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "export-va01-package")) {
        if (args.len < 4) return usage();
        return cmdExportVa01Package(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "export-s2-opening-movie")) {
        if (args.len != 4) return usage();
        return cmdExportS2OpeningMovie(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "export-s2-campaign")) {
        if (args.len < 4) return usage();
        var scope_raw: []const u8 = "chapter1";
        var opening_movie = false;
        var i: usize = 4;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--scope") and i + 1 < args.len) {
                scope_raw = args[i + 1];
                i += 1;
            } else if (std.mem.eql(u8, args[i], "--opening-movie")) {
                opening_movie = true;
            } else return error.InvalidArguments;
        }
        return cmdExportS2Campaign(init, arena, args[2], args[3], scope_raw, .{ .opening_movie = opening_movie });
    }
    if (std.mem.eql(u8, args[1], "extract-all")) {
        if (args.len < 4) return usage();
        return cmdExtractAll(init, arena, args[2], args[3]);
    }
    return usage();
}

fn usage() !void {
    std.debug.print(
        \\Usage: suikoden-s2-compiler <command> ...
        \\  inspect <disc.bin|iso>
        \\  extract-tables <disc.bin|iso> <out_dir>
        \\  extract-play <disc.bin|iso> <out_dir>
        \\  extract-area <disc.bin|iso> <CDROM/.../VA01.BIN> <out_dir>
        \\  sweep-areas <disc.bin|iso> <out_dir>
        \\  sweep-events <disc.bin|iso> [out_dir]
        \\  extract-world <disc.bin|iso> <out_dir>
        \\  extract-war <disc.bin|iso> <out_dir>
        \\  extract-duels <disc.bin|iso> <out_dir>
        \\  extract-audio <disc.bin|iso> <out_dir> [--xa]
        \\  extract-kdt2 <disc.bin|iso> <out_dir>
        \\  extract-va01-bundle <disc.bin|iso> <out_dir>
        \\  export-va01-package <disc.bin|iso> <out_dir>
        \\  export-s2-opening-movie <disc.bin> <new_out_dir>
        \\  export-s2-campaign <disc.bin|iso> <out_dir> [--scope opening|chapter1|all|<areas>] [--opening-movie]
        \\  extract-all <disc.bin|iso> <out_dir>
        \\
    , .{});
    return error.InvalidArguments;
}

fn compilerContext(init: std.process.Init, arena: std.mem.Allocator) disc.Context {
    return .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
}

fn openCandidateDir(io: std.Io, arena: std.mem.Allocator, requested: []const u8) !std.Io.Dir {
    // Reject writing into accepted staging or tracked assets.
    if (std.mem.indexOf(u8, requested, "kit/work/accepted") != null or
        std.mem.indexOf(u8, requested, "assets_zig") != null)
    {
        return error.ProtectedCandidatePath;
    }
    const cwd = std.Io.Dir.cwd();
    const resolved = cli_paths.resolveCandidate(io, arena, requested, &protected_dirs) catch |err| switch (err) {
        error.FileNotFound => blk: {
            try cwd.createDirPath(io, requested);
            break :blk try cli_paths.resolveCandidate(io, arena, requested, &protected_dirs);
        },
        else => return err,
    };
    return cwd.createDirPathOpen(io, resolved, .{});
}

fn writeStdout(io: std.Io, text: []const u8) !void {
    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buf);
    try stdout.interface.writeAll(text);
    try stdout.interface.flush();
}

fn cmdInspect(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    const id = try s2_release.inspect(ctx.io, arena, &image, entries);

    const out = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden2-disc-inspect/1",
        .release = @tagName(id.id),
        .extraction_layout_verified = id.hasExtractionLayout(),
        .boot_path = id.boot_path,
        .boot_lba = id.boot_lba,
        .boot_size = id.boot_size,
        .boot_sha256 = @as([]const u8, &id.boot_sha256),
        .file_count = id.file_count,
    });
    try writeStdout(ctx.io, out);
}

fn cmdExtractTables(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    const id = try s2_release.identify(ctx.io, arena, &image, entries);

    var out_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer out_dir.close(ctx.io);
    const summary = try s2_tables.extractToDirWithEncoding(ctx.io, arena, &image, entries, id.profile.text_encoding, out_dir);
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, summary));
}

fn cmdExtractPlay(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    const id = try s2_release.identify(ctx.io, arena, &image, entries);

    var out_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer out_dir.close(ctx.io);
    const manifest = try s2_play.extractToDirForProfile(ctx.io, arena, &image, entries, id.profile, out_dir);
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, .{
        .files = manifest.files,
        .portraits = manifest.portraits,
        .pieces_rendered = manifest.pieces_rendered,
        .pieces_placeholder = manifest.pieces_placeholder,
        .anims = manifest.anims,
        .frames = manifest.frames,
        .rgba_sha256 = manifest.rgba_sha256,
    }));
}

fn cmdExtractArea(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, iso_path: []const u8, out_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    _ = try s2_release.identify(ctx.io, arena, &image, entries);

    var out_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer out_dir.close(ctx.io);
    const manifest = try s2_area.extractToDir(ctx.io, arena, &image, entries, iso_path, out_dir);
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, .{
        .source_path = manifest.source_path,
        .load_base = manifest.load_base,
        .room_count = manifest.room_count,
        .npc_slots = manifest.npc_slots.len,
        .dialogues = manifest.dialogues.len,
        .combined_rgba_sha256 = manifest.combined_rgba_sha256,
    }));
}

fn cmdSweepAreas(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    _ = try s2_release.identify(ctx.io, arena, &image, entries);

    var out_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer out_dir.close(ctx.io);
    const summary = try s2_area.sweepAllAreas(ctx.io, init.gpa, &image, entries, out_dir);
    defer init.gpa.free(summary.combined_rgba_sha256);
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, summary));
}

fn cmdSweepEvents(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: ?[]const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    const id = try s2_release.identify(ctx.io, arena, &image, entries);

    var out_dir: ?std.Io.Dir = null;
    if (out_path) |p| out_dir = try openCandidateDir(ctx.io, arena, p);
    defer if (out_dir) |*d| d.close(ctx.io);

    const summary = try s2_campaign_compiler.sweepAllAreaEventsForProfile(ctx.io, init.gpa, &image, entries, id.profile, out_dir);
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, summary));
}

fn cmdExtractDuels(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    _ = try s2_release.identify(ctx.io, arena, &image, entries);

    var out_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer out_dir.close(ctx.io);
    const manifest = try s2_duels.extractToDir(ctx.io, arena, &image, entries, out_dir);
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, .{
        .files = manifest.files,
        .sections_total = manifest.sections_total,
        .fighter_sections = manifest.fighter_sections,
        .pieces_rendered = manifest.pieces_rendered,
        .rgba_sha256 = manifest.rgba_sha256,
    }));
}

fn cmdExtractAudio(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: []const u8, with_xa: bool) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    _ = try s2_release.identify(ctx.io, arena, &image, entries);

    var raw_opt: ?disc.Image = if (with_xa) try disc.resolveRaw(ctx, disc_path) else null;
    defer if (raw_opt) |*r| r.close(ctx.io);

    var out_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer out_dir.close(ctx.io);
    const manifest = try s2_audio.extractToDir(
        ctx.io,
        arena,
        &image,
        if (raw_opt) |*r| r else null,
        entries,
        out_dir,
        with_xa,
    );
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, .{
        .vab_files = manifest.vab_files,
        .vab_banks_total = manifest.vab_banks_total,
        .vab_vags_total = manifest.vab_vags_total,
        .kcet_files = manifest.kcet_files,
        .kcet_with_vab = manifest.kcet_with_vab,
        .xa_tracks = manifest.xa_tracks.len,
    }));
}

fn cmdExtractWorld(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    _ = try s2_release.identify(ctx.io, arena, &image, entries);

    var out_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer out_dir.close(ctx.io);
    const manifest = try s2_world.extractToDir(ctx.io, init.gpa, arena, &image, entries, out_dir);
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, .{
        .maps_decoded = manifest.maps_decoded,
        .maps_skipped = manifest.maps_skipped,
        .combined_rgba_sha256 = manifest.combined_rgba_sha256,
    }));
}

fn cmdExtractWar(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    _ = try s2_release.identify(ctx.io, arena, &image, entries);

    var out_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer out_dir.close(ctx.io);
    const manifest = try s2_war.extractToDir(ctx.io, init.gpa, arena, &image, entries, out_dir);
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, .{
        .files = manifest.files,
        .sections_total = manifest.sections_total,
        .pieces_rendered = manifest.pieces_rendered,
        .rgba_sha256 = manifest.rgba_sha256,
    }));
}

fn cmdExtractKdt2(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    _ = try s2_release.identify(ctx.io, arena, &image, entries);

    var out_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer out_dir.close(ctx.io);
    const summary = try s2_kdt2.sweepAndRenderPreview(ctx.io, init.gpa, arena, &image, entries, out_dir);
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, summary));
}

fn cmdExtractVa01Bundle(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    _ = try s2_release.identify(ctx.io, arena, &image, entries);

    var out_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer out_dir.close(ctx.io);
    const bundle = try s2_event_vm.exportVa01Bundle(ctx.io, arena, &image, entries, out_dir);
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, .{
        .rooms = bundle.rooms.len,
        .dialogues = bundle.dialogues.len,
        .room0_events = bundle.room0_events_decoded.len,
        .room1_events = bundle.room1_events_decoded.len,
        .cast_exported = bundle.cast.len,
    }));
}

fn cmdExportVa01Package(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    const id = try s2_release.identify(ctx.io, arena, &image, entries);

    var out_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer out_dir.close(ctx.io);
    const summary = try s2_field_package.exportVa01FieldPackage(ctx.io, arena, &image, entries, id, out_dir);
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, summary));
}

fn cmdExportS2OpeningMovie(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    const id = try s2_release.identify(ctx.io, arena, &image, entries);
    if (id.id != .north_america_1_0) return error.UnqualifiedS2OpeningStream;
    var out = try openCandidateDir(ctx.io, arena, out_path);
    defer out.close(ctx.io);
    try @import("compiler_shared").str_package.compileS2Opening(ctx.io, init.gpa, out, &image, 179959, 23820, 2377);
}

fn cmdExportS2Campaign(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_path: []const u8,
    scope_raw: []const u8,
    options: s2_campaign_export.ExportOptions,
) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    const id = try s2_release.identify(ctx.io, arena, &image, entries);
    const scope = try s2_campaign_export.parseScope(arena, scope_raw);

    var out_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer out_dir.close(ctx.io);
    const summary = try s2_campaign_export.exportCampaignPackage(ctx.io, init.gpa, arena, &image, entries, id, scope, scope_raw, out_dir, options);
    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, summary));
}

fn cmdExtractAll(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8, out_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, arena, &image);
    const id = try s2_release.identify(ctx.io, arena, &image, entries);

    var root_dir = try openCandidateDir(ctx.io, arena, out_path);
    defer root_dir.close(ctx.io);

    var tables_dir = try root_dir.createDirPathOpen(ctx.io, "tables", .{});
    defer tables_dir.close(ctx.io);
    const tables = try s2_tables.extractToDirWithEncoding(ctx.io, arena, &image, entries, id.profile.text_encoding, tables_dir);

    var play_dir = try root_dir.createDirPathOpen(ctx.io, "play", .{});
    defer play_dir.close(ctx.io);
    const play = try s2_play.extractToDirForProfile(ctx.io, arena, &image, entries, id.profile, play_dir);

    var va01_dir = try root_dir.createDirPathOpen(ctx.io, "areas/va01", .{});
    defer va01_dir.close(ctx.io);
    const va01 = try s2_area.extractToDir(ctx.io, arena, &image, entries, "CDROM/010_ARA/VA01.BIN", va01_dir);

    var duels_dir = try root_dir.createDirPathOpen(ctx.io, "duels", .{});
    defer duels_dir.close(ctx.io);
    const duels = try s2_duels.extractToDir(ctx.io, arena, &image, entries, duels_dir);

    var audio_dir = try root_dir.createDirPathOpen(ctx.io, "audio", .{});
    defer audio_dir.close(ctx.io);
    const audio_m = try s2_audio.extractToDir(ctx.io, arena, &image, null, entries, audio_dir, false);

    try writeStdout(ctx.io, try zon.stringifyAlloc(arena, .{
        .schema = "suikoden2-extract-all/1",
        .release = @tagName(id.id),
        .file_count = id.file_count,
        .tables_sha256 = tables.sha256,
        .play_files = play.files,
        .play_portraits = play.portraits,
        .play_pieces_rendered = play.pieces_rendered,
        .play_rgba_sha256 = play.rgba_sha256,
        .va01_rooms = va01.room_count,
        .va01_dialogues = va01.dialogues.len,
        .va01_rgba_sha256 = va01.combined_rgba_sha256,
        .duel_files = duels.files,
        .duel_fighter_sections = duels.fighter_sections,
        .duel_pieces_rendered = duels.pieces_rendered,
        .duel_rgba_sha256 = duels.rgba_sha256,
        .audio_vab_files = audio_m.vab_files,
        .audio_vab_banks = audio_m.vab_banks_total,
        .audio_vab_vags = audio_m.vab_vags_total,
        .audio_kcet_files = audio_m.kcet_files,
        .audio_kcet_with_vab = audio_m.kcet_with_vab,
    }));
}
