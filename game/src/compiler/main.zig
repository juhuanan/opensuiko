const std = @import("std");
const audio = @import("audio.zig");
const battle_report = @import("battle_report.zig");
const battle_sfx = @import("battle_sfx.zig");
const canonical_audio = @import("canonical_audio.zig");
const defeat = @import("defeat.zig");
const dice_audio = @import("dice_audio.zig");
const dice_art = @import("dice_art.zig");
const audio_route = @import("audio_route");
const disc = @import("disc.zig");
const encounters = @import("encounters.zig");
const region = @import("region.zig");
const sound_context = @import("sound_context.zig");
const battle_combat_actors = @import("battle_combat_actors.zig");
const battle_core = @import("battle_core.zig");
const battle_enemy_specials = @import("battle_enemy_specials.zig");
const battle_unites = @import("battle_unites.zig");
const field = @import("field.zig");
const field_art_input = @import("field_art_input.zig");
const field_ast = @import("field_ast.zig");
const field_identity = @import("identity.zig");
const field_events = @import("field_events");
const zon_fmt = @import("zon_fmt.zig");
const zon_load = @import("zon_load");
const room_art_compose = @import("room_art_compose.zig");
const world_encounter_package = @import("world_encounter_package.zig");
const world_navigation = @import("world_navigation.zig");
const vab = @import("vab.zig");
const duels = @import("duels.zig");
const inn = @import("inn.zig");
const items = @import("items.zig");
const ledger = @import("ledger.zig");
const lzss = @import("lzss.zig");
const Rules = @import("inn_content").Rules;

// VB6.BIN source pin, recorded in game/assets/inn.provenance.json. The
// disc-reading mode refuses an image whose VB6 bytes do not match the
// pinned hash, so a wrong or damaged image can never compile.
const vb6_lba = 62561;
const vb6_size = 458655;
const vb6_sha256 = "3f67b5fe69b6fd591a1e7ebab5934cf7ceab6b7f5bdb1f090146b51ce3fc1f6a";

const oracle_schema = "suikoden-disc-parity/1";

const OracleEntry = struct {
    path: []const u8,
    lba: u64,
    size: u64,
    sha256: []const u8,
};

const Oracle = struct {
    schema: []const u8,
    entries: []const OracleEntry,
};

const Fixture = struct {
    name: []const u8,
    payload: []const u8,
    mode: []const u8,
    // Absent for the must_raise_TruncationError cases, which assert the
    // error instead of an output.
    expected: []const u8 = "",
    expected_sha256: []const u8 = "",
    note: []const u8 = "",
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len >= 2 and std.mem.eql(u8, args[1], "--disc")) {
        return compileInnFromDisc(init, arena, optionalPathArg(args));
    }
    if (args.len >= 2 and std.mem.eql(u8, args[1], "--duels")) {
        return compileDuelsFromDisc(init, arena, optionalPathArg(args));
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--items")) {
        return compileItemsFromDisc(init, arena, args[2]);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--ledger")) {
        return compileLedgerFromDisc(init, arena, args[2], if (args.len >= 4) args[3] else null);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--audio")) {
        return compileAudioFromDisc(init, arena, args[2], if (args.len >= 4) args[3] else null);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--defeat")) {
        return compileDefeatFromDisc(init, arena, args[2], if (args.len >= 4) args[3] else null);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--region")) {
        return compileRegionFromDisc(init, arena, args[2..]);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--vab")) {
        return compileVabFromDisc(init, arena, args[2], if (args.len >= 4) args[3] else null);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--sound-context")) {
        return compileSoundContextFromDisc(init, arena, args[2]);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--battle-sfx")) {
        return compileBattleSfxFromDisc(init, arena, args[2..]);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--dice-audio")) {
        return compileDiceAudioFromDisc(init, arena, args[2], if (args.len >= 4) args[3] else null);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--field-audio")) {
        return compileFieldAudioFromDisc(init, arena, args[2], if (args.len >= 4) args[3] else null);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--canonical-audio")) {
        return compileCanonicalAudioFromDisc(init, arena, args[2..]);
    }
    if (args.len == 4 and std.mem.eql(u8, args[1], "--field-zon")) {
        return lowerFieldPacket(init, arena, args[2], args[3]);
    }
    if (args.len >= 3 and (std.mem.eql(u8, args[1], "--field") or std.mem.eql(u8, args[1], "--field-blockers"))) {
        if (args.len > 5) return error.InvalidArguments;
        return compileFieldFromDisc(init, arena, args[2], if (args.len >= 4) args[3] else null, if (args.len == 5) args[4] else null, std.mem.eql(u8, args[1], "--field-blockers"));
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--room-art")) {
        return compileRoomArtFromDisc(init, arena, args[2..]);
    }
    if (args.len == 3 and std.mem.eql(u8, args[1], "--dice-art")) {
        const ctx = compilerContext(init, arena);
        const dir = std.Io.Dir.cwd();
        const catalog_bytes = try dir.readFileAlloc(ctx.io, "../kit/data/catalogs/extracted/iso_files.json", arena, .limited(16 * 1024 * 1024));
        const entries = try @import("catalog.zig").parseCatalog(arena, catalog_bytes);
        const witness = try dir.readFileAlloc(ctx.io, "../kit/data/reports/dice_presentation.json", arena, .limited(256 * 1024));
        var image = try disc.resolve(ctx, null);
        defer image.close(ctx.io);
        try dir.createDir(ctx.io, args[2], .default_dir);
        var output = try dir.openDir(ctx.io, args[2], .{});
        defer output.close(ctx.io);
        return dice_art.compile(ctx.io, arena, &image, entries, witness, output);
    }
    if (args.len == 7 and std.mem.eql(u8, args[1], "--journey-encounters")) {
        return compileJourneyEncounters(init, arena, args[2..7]);
    }
    if (args.len == 5 and std.mem.eql(u8, args[1], "--merge-sfx")) {
        return mergeSounds(init, arena, args[2], args[3], args[4]);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--battle-core")) {
        return compileBattleFromDisc(init, arena, args[2..], false);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--battle-full")) {
        return compileBattleFromDisc(init, arena, args[2..], true);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--battle-actors-2b1")) {
        return compileBattleActors2b1FromDisc(init, arena, args[2..]);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--battle-unites-2b2a")) {
        return compileBattleUnites2b2aFromDisc(init, arena, args[2..]);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--battle-unites")) {
        return compileBattleUnitesFromDisc(init, arena, args[2..]);
    }
    if (args.len >= 2 and std.mem.eql(u8, args[1], "--encounters")) {
        if (args.len > 3) return error.InvalidArguments;
        return compileEncountersFromDisc(init, arena, if (args.len == 3) args[2] else null);
    }
    if (args.len >= 2 and std.mem.eql(u8, args[1], "--battle-sections")) {
        if (args.len > 3) return error.InvalidArguments;
        return compileBattleSections(init, arena, if (args.len == 3) args[2] else null);
    }
    if (args.len >= 2 and std.mem.eql(u8, args[1], "--verify-encounters")) {
        if (args.len != 3) return error.InvalidArguments;
        return verifyEncounters(init, arena, args[2]);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--verify-disc")) {
        return verifyDisc(init, arena, args[2]);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "--verify-lzss")) {
        return verifyLzss(init, arena, args[2]);
    }
    if (args.len == 2) {
        return compileInnOverlay(init, arena, args[1]);
    }
    std.debug.print(
        "Usage: {s} <extracted VB6.BIN overlay>\n" ++
            "       {s} --disc [<image>]         compile inn rules directly from the disc\n" ++
            "       {s} --duels [<image>]        compile duel rules JSON directly from the disc\n" ++
            "       {s} --items <output-dir>     compile shop rules JSON directly from the disc\n" ++
            "       {s} --ledger <out-dir> [<admission>]  compile the item identity packet\n" ++
            "       {s} --encounters [<image>]   emit world encounter ZON on stdout\n" ++
            "       {s} --battle-sections [<image>]  emit a candidate battle decode report\n" ++
            "       {s} --verify-encounters <zon>  validate and emit its canonical JSON projection\n" ++
            "       {s} --verify-disc <manifest> check native extraction against the Python oracle\n" ++
            "       {s} --verify-lzss <fixtures> replay the golden LZSS fixtures\n",
        .{ args[0], args[0], args[0], args[0], args[0], args[0], args[0], args[0], args[0], args[0] },
    );
    std.process.exit(1);
}

fn optionalPathArg(args: []const []const u8) ?[]const u8 {
    if (args.len >= 3 and args[2].len > 0 and args[2][0] != '-') return args[2];
    return null;
}

fn compileDefeatFromDisc(init: std.process.Init, arena: std.mem.Allocator, output_dir: []const u8, catalog_path: ?[]const u8) !void {
    if (std.mem.indexOf(u8, output_dir, "kit/work/accepted") != null) {
        std.log.err("candidate audio must not write the accepted tree: {s}", .{output_dir});
        std.process.exit(1);
    }
    const ctx = compilerContext(init, arena);
    const path = catalog_path orelse "../kit/data/catalogs/extracted/iso_files.json";
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, arena, .limited(64 * 1024 * 1024));
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    // The XA stream lives in Form 2 sectors: the raw MODE2/2352 image.
    var raw_image = try disc.resolveRaw(ctx, null);
    defer raw_image.close(ctx.io);
    const output = try defeat.compile(ctx.io, arena, &image, &raw_image, catalog_bytes);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(ctx.io, output_dir, .{});
    defer dir.close(ctx.io);
    try dir.writeFile(ctx.io, .{ .sub_path = "defeat.wav", .data = output.wav });
    try dir.writeFile(ctx.io, .{ .sub_path = "defeat.zon", .data = output.packet });
    try dir.writeFile(ctx.io, .{ .sub_path = "defeat_provenance.zon", .data = output.provenance });
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("defeat audio compiled from the disc -> {s}\n", .{output_dir});
    try stdout.interface.flush();
}

fn compileRegionFromDisc(init: std.process.Init, arena: std.mem.Allocator, tail: []const []const u8) !void {
    const output_root = tail[0];
    if (std.mem.indexOf(u8, output_root, "kit/work/accepted") != null) {
        std.log.err("candidate audio must not write the accepted tree: {s}", .{output_root});
        std.process.exit(1);
    }
    var catalog_path: ?[]const u8 = null;
    var room_map_path: ?[]const u8 = null;
    var i: usize = 1;
    while (i < tail.len) : (i += 1) {
        if (std.mem.eql(u8, tail[i], "--room-map")) {
            if (i + 1 >= tail.len) return error.InvalidArguments;
            i += 1;
            room_map_path = tail[i];
        } else if (catalog_path == null) {
            catalog_path = tail[i];
        } else {
            return error.InvalidArguments;
        }
    }
    const ctx = compilerContext(init, arena);
    const path = catalog_path orelse "../kit/data/catalogs/extracted/iso_files.json";
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, arena, .limited(64 * 1024 * 1024));
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const output = if (room_map_path) |rm_path| blk: {
        const rm_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, rm_path, arena, .limited(16 * 1024 * 1024));
        const room_inputs = try region.parseRoomMusicInput(arena, rm_bytes);
        break :blk try region.compileWithRoomInput(ctx.io, arena, &image, catalog_bytes, room_inputs);
    } else try region.compile(ctx.io, arena, &image, catalog_bytes);
    var root = try std.Io.Dir.cwd().createDirPathOpen(ctx.io, output_root, .{});
    defer root.close(ctx.io);
    var bgm_dir = try root.createDirPathOpen(ctx.io, "bgm", .{});
    defer bgm_dir.close(ctx.io);
    try root.writeFile(ctx.io, .{ .sub_path = "region_bgm.zon", .data = output.manifest });
    for (output.wavs) |wav| {
        try bgm_dir.writeFile(ctx.io, .{ .sub_path = wav.relative_path["bgm/".len..], .data = wav.bytes });
    }
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("region BGM compiled from the disc -> {s} ({d} tracks)\n", .{ output_root, output.wavs.len });
    try stdout.interface.flush();
}

fn compileSoundContextFromDisc(init: std.process.Init, arena: std.mem.Allocator, output_path: []const u8) !void {
    if (std.mem.indexOf(u8, output_path, "kit/work/accepted") != null) {
        std.log.err("candidate audio must not write the accepted tree: {s}", .{output_path});
        std.process.exit(1);
    }
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const bytes = try sound_context.compile(ctx.io, arena, &image);
    if (std.fs.path.dirname(output_path)) |parent| {
        var dir = try std.Io.Dir.cwd().createDirPathOpen(ctx.io, parent, .{});
        dir.close(ctx.io);
    }
    var file = try std.Io.Dir.cwd().createFile(ctx.io, output_path, .{});
    defer file.close(ctx.io);
    try file.writeStreamingAll(ctx.io, bytes);
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("sound context compiled from the disc -> {s}\n", .{output_path});
    try stdout.interface.flush();
}

fn compileBattleSfxFromDisc(init: std.process.Init, arena: std.mem.Allocator, tail: []const []const u8) !void {
    const output_dir = tail[0];
    if (std.mem.indexOf(u8, output_dir, "kit/work/accepted") != null) {
        std.log.err("candidate audio must not write the accepted tree: {s}", .{output_dir});
        std.process.exit(1);
    }
    var catalog_path: ?[]const u8 = null;
    var actors_path: ?[]const u8 = null;
    var cues_csv: ?[]const u8 = null;
    var i: usize = 1;
    while (i < tail.len) : (i += 1) {
        if (std.mem.eql(u8, tail[i], "--actors")) {
            if (i + 1 >= tail.len) return error.InvalidArguments;
            i += 1;
            actors_path = tail[i];
        } else if (std.mem.eql(u8, tail[i], "--cues")) {
            if (i + 1 >= tail.len) return error.InvalidArguments;
            i += 1;
            cues_csv = tail[i];
        } else if (catalog_path == null) {
            catalog_path = tail[i];
        } else {
            return error.InvalidArguments;
        }
    }
    if ((actors_path == null) == (cues_csv == null)) return error.InvalidArguments;
    const ctx = compilerContext(init, arena);
    const path = catalog_path orelse "../kit/data/catalogs/extracted/iso_files.json";
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, arena, .limited(64 * 1024 * 1024));
    const requested: []const u16 = if (actors_path) |ap| blk: {
        const actors_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, ap, arena, .limited(64 * 1024 * 1024));
        break :blk try battle_sfx.cuesFromActorsZon(arena, actors_bytes);
    } else blk: {
        var list: std.ArrayList(u16) = .empty;
        var it = std.mem.splitScalar(u8, cues_csv.?, ',');
        while (it.next()) |raw_tok| {
            const tok = std.mem.trim(u8, raw_tok, " \t\r\n");
            if (tok.len == 0) continue;
            const trimmed = if (std.mem.startsWith(u8, tok, "0x") or std.mem.startsWith(u8, tok, "0X")) tok[2..] else tok;
            try list.append(arena, try std.fmt.parseInt(u16, trimmed, 16));
        }
        break :blk try list.toOwnedSlice(arena);
    };
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const output = try battle_sfx.compileRequested(ctx.io, arena, &image, catalog_bytes, requested);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(ctx.io, output_dir, .{});
    defer dir.close(ctx.io);
    try dir.writeFile(ctx.io, .{ .sub_path = "battle_sfx.zon", .data = output.manifest });
    for (output.wavs) |wav| {
        try dir.writeFile(ctx.io, .{ .sub_path = wav.relative_path, .data = wav.bytes });
    }
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("battle SFX compiled from the disc -> {s} ({d} cues, {d} unsupported)\n", .{ output_dir, output.cues.len, output.unsupported.len });
    try stdout.interface.flush();
}

fn compileDiceAudioFromDisc(init: std.process.Init, arena: std.mem.Allocator, output_dir: []const u8, catalog_path: ?[]const u8) !void {
    if (std.mem.indexOf(u8, output_dir, "kit/work/accepted") != null) {
        std.log.err("candidate audio must not write the accepted tree: {s}", .{output_dir});
        std.process.exit(1);
    }
    const ctx = compilerContext(init, arena);
    const path = catalog_path orelse "../kit/data/catalogs/extracted/iso_files.json";
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, arena, .limited(64 * 1024 * 1024));
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const output = try dice_audio.compileDice(ctx.io, arena, &image, catalog_bytes);
    var root = try std.Io.Dir.cwd().createDirPathOpen(ctx.io, output_dir, .{});
    defer root.close(ctx.io);
    var sfx_dir = try root.createDirPathOpen(ctx.io, "sfx", .{});
    defer sfx_dir.close(ctx.io);
    try root.writeFile(ctx.io, .{ .sub_path = "dice.zon", .data = output.dice_zon });
    try root.writeFile(ctx.io, .{ .sub_path = "dice_provenance.zon", .data = output.provenance_zon });
    try sfx_dir.writeFile(ctx.io, .{ .sub_path = "battle_sfx.zon", .data = output.sfx_zon });
    for (output.wavs) |wav| {
        if (std.mem.startsWith(u8, wav.relative_path, "sfx/")) {
            try sfx_dir.writeFile(ctx.io, .{ .sub_path = wav.relative_path["sfx/".len..], .data = wav.bytes });
        } else {
            try root.writeFile(ctx.io, .{ .sub_path = wav.relative_path, .data = wav.bytes });
        }
    }
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("dice audio compiled from the disc -> {s} ({d} wavs)\n", .{ output_dir, output.wavs.len });
    try stdout.interface.flush();
}

fn compileFieldAudioFromDisc(init: std.process.Init, arena: std.mem.Allocator, output_dir: []const u8, catalog_path: ?[]const u8) !void {
    if (std.mem.indexOf(u8, output_dir, "kit/work/accepted") != null) {
        std.log.err("candidate audio must not write the accepted tree: {s}", .{output_dir});
        std.process.exit(1);
    }
    const ctx = compilerContext(init, arena);
    const path = catalog_path orelse "../kit/data/catalogs/extracted/iso_files.json";
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, arena, .limited(64 * 1024 * 1024));
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    var raw_image = try disc.resolveRaw(ctx, null);
    defer raw_image.close(ctx.io);
    const output = try dice_audio.compileFieldAudio(ctx.io, arena, &image, &raw_image, catalog_bytes);
    var root = try std.Io.Dir.cwd().createDirPathOpen(ctx.io, output_dir, .{});
    defer root.close(ctx.io);
    try root.writeFile(ctx.io, .{ .sub_path = "field.zon", .data = output.field_zon });
    for (output.wavs) |wav| {
        try root.writeFile(ctx.io, .{ .sub_path = wav.relative_path, .data = wav.bytes });
    }
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("field audio compiled from the disc -> {s} ({d} tracks)\n", .{ output_dir, output.wavs.len });
    try stdout.interface.flush();
}

fn compileCanonicalAudioFromDisc(init: std.process.Init, arena: std.mem.Allocator, tail: []const []const u8) !void {
    const output_dir = tail[0];
    var catalog_path: ?[]const u8 = null;
    var room_map_path: ?[]const u8 = null;
    var opts: canonical_audio.Options = .{};
    var i: usize = 1;
    while (i < tail.len) : (i += 1) {
        if (std.mem.eql(u8, tail[i], "--room-map")) {
            if (i + 1 >= tail.len) return error.InvalidArguments;
            i += 1;
            room_map_path = tail[i];
        } else if (std.mem.eql(u8, tail[i], "--with-field")) {
            opts.include_field = true;
        } else if (std.mem.eql(u8, tail[i], "--with-title")) {
            opts.include_title = true;
        } else if (catalog_path == null) {
            catalog_path = tail[i];
        } else {
            return error.InvalidArguments;
        }
    }
    const ctx = compilerContext(init, arena);
    const path = catalog_path orelse "../kit/data/catalogs/extracted/iso_files.json";
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, arena, .limited(64 * 1024 * 1024));
    if (room_map_path) |rm_path| {
        opts.room_map_json = try std.Io.Dir.cwd().readFileAlloc(ctx.io, rm_path, arena, .limited(16 * 1024 * 1024));
    }
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    var raw_image = try disc.resolveRaw(ctx, null);
    defer raw_image.close(ctx.io);
    const summary = try canonical_audio.compileToDir(ctx.io, init.gpa, &image, &raw_image, catalog_bytes, output_dir, opts);
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print(
        "canonical audio compiled from the disc -> {s} (opening={d} battle={d} defeat={d} region={d} sfx={d} field={d} title={d})\n",
        .{ output_dir, summary.opening_wavs, summary.battle_wavs, summary.defeat_wavs, summary.region_wavs, summary.sfx_wavs, summary.field_wavs, summary.title_wavs },
    );
    try stdout.interface.flush();
}

fn compileVabFromDisc(init: std.process.Init, arena: std.mem.Allocator, output_root: []const u8, catalog_path: ?[]const u8) !void {
    if (std.mem.indexOf(u8, output_root, "kit/work/accepted") != null) {
        std.log.err("candidate audio must not write the accepted tree: {s}", .{output_root});
        std.process.exit(1);
    }
    const ctx = compilerContext(init, arena);
    const path = catalog_path orelse "../kit/data/catalogs/extracted/iso_files.json";
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, arena, .limited(64 * 1024 * 1024));
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const output = try vab.compile(ctx.io, arena, &image, catalog_bytes);
    var root = try std.Io.Dir.cwd().createDirPathOpen(ctx.io, output_root, .{});
    defer root.close(ctx.io);
    for (output.wavs) |wav| {
        const slash = std.mem.lastIndexOfScalar(u8, wav.relative_path, '/').?;
        const directory = wav.relative_path[0..slash];
        const filename = wav.relative_path[slash + 1 ..];
        var bank_dir = try root.createDirPathOpen(ctx.io, directory, .{});
        defer bank_dir.close(ctx.io);
        try bank_dir.writeFile(ctx.io, .{ .sub_path = filename, .data = wav.bytes });
    }
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("VAB samples compiled from the disc -> {s} ({d} VAGs)\n", .{ output_root, output.wavs.len });
    try stdout.interface.flush();
}

const FieldPackagePolicy = struct {
    opening_route: field_events.BattleRooms.OpeningRoute,
    opening_battles: []const field_events.BattleRooms.ProgramRef,
    opening_world_exits: []const field_events.BattleRooms.ProgramRef,
};

fn fieldPacketZon(arena: std.mem.Allocator, source: std.json.Value, policy: ?FieldPackagePolicy) ![]const u8 {
    var packet = try field_ast.lower(field_events.BattleRooms.Packet, arena, source);
    if (policy) |rules| {
        for ([_][]const field_events.BattleRooms.ProgramRef{ rules.opening_battles, rules.opening_world_exits }) |refs| {
            for (refs) |ref| {
                for (packet.rooms) |room| {
                    if (!std.mem.eql(u8, room.room, ref.room)) continue;
                    for (room.content.programs) |program| {
                        if (std.mem.eql(u8, program.id, ref.program)) break;
                    } else return error.MissingFieldPolicyProgram;
                    break;
                } else return error.MissingFieldPolicyRoom;
            }
        }
        packet.opening_route = rules.opening_route;
        packet.opening_battles = rules.opening_battles;
        packet.opening_world_exits = rules.opening_world_exits;
    }
    const zon = try zon_fmt.stringifyCompactAlloc(arena, packet);
    const reparsed = try zon_load.parseWire(field_events.BattleRooms.Packet, arena, zon, .{});
    defer reparsed.deinit();
    if (reparsed.value.rooms.len != packet.rooms.len) return error.FieldZonRoundTrip;
    return zon;
}

fn lowerFieldPacket(init: std.process.Init, arena: std.mem.Allocator, input: []const u8, output: []const u8) !void {
    const ctx = compilerContext(init, arena);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, input, arena, .limited(64 * 1024 * 1024));
    const parsed = try std.json.parseFromSlice(std.json.Value, arena, bytes, .{});
    defer parsed.deinit();
    const zon = try fieldPacketZon(arena, parsed.value, null);
    var file = try std.Io.Dir.cwd().createFile(ctx.io, output, .{});
    defer file.close(ctx.io);
    try file.writeStreamingAll(ctx.io, zon);
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("field packet lowered to ZON -> {s}\n", .{output});
    try stdout.interface.flush();
}

fn compileFieldFromDisc(init: std.process.Init, arena: std.mem.Allocator, output_path: []const u8, art_path: ?[]const u8, policy_path: ?[]const u8, report_blockers: bool) !void {
    const ctx = compilerContext(init, arena);
    const catalog_path = "../kit/data/catalogs/extracted/iso_files.json";
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, catalog_path, arena, .limited(64 * 1024 * 1024));
    const art = art_path orelse "../kit/work/build/opening/canonical_field_art.json";
    const art_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, art, arena, .limited(16 * 1024 * 1024));
    const ledger_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, "assets/campaign_policies/item_shared_ledger.json", arena, .limited(16 * 1024 * 1024));
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const wheel_root = if (art_path != null) std.fs.path.dirname(art) orelse "../kit/work/build/canonical" else "../kit/work/build/canonical";
    const wheel = try field.loadWheelMedia(ctx.io, arena, wheel_root);
    const art_index = try field_art_input.load(arena, art_bytes, std.mem.endsWith(u8, art, ".zon"));
    const source = try field.compile(ctx.io, arena, &image, catalog_bytes, art_index, ledger_bytes, wheel, report_blockers);
    const zon_only = std.mem.endsWith(u8, output_path, ".zon");
    if (policy_path != null and !zon_only) return error.FieldPolicyRequiresZonOutput;
    const policy = if (policy_path) |path| try zon_load.parseFromSliceLeaky(
        FieldPackagePolicy,
        arena,
        try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, arena, .limited(64 * 1024)),
        .{},
    ) else null;
    const payload = if (zon_only) try fieldPacketZon(arena, source, policy) else try field_identity.emitCompact(arena, source);
    var file = try std.Io.Dir.cwd().createFile(ctx.io, output_path, .{});
    defer file.close(ctx.io);
    try file.writeStreamingAll(ctx.io, payload);
    if (!zon_only) try file.writeStreamingAll(ctx.io, "\n");
    if (std.mem.endsWith(u8, output_path, ".json")) {
        const zon = try fieldPacketZon(arena, source, null);
        const zon_path = try std.fmt.allocPrint(arena, "{s}.zon", .{output_path[0 .. output_path.len - 5]});
        var zon_file = try std.Io.Dir.cwd().createFile(ctx.io, zon_path, .{});
        defer zon_file.close(ctx.io);
        try zon_file.writeStreamingAll(ctx.io, zon);
    }
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("field event packet compiled from the disc -> {s}\n", .{output_path});
    try stdout.interface.flush();
}

fn compileRoomArtFromDisc(init: std.process.Init, arena: std.mem.Allocator, tail: []const []const u8) !void {
    const output_dir = tail[0];
    if (std.mem.indexOf(u8, output_dir, "kit/work/accepted") != null) {
        std.log.err("candidate room art must not write the accepted tree: {s}", .{output_dir});
        std.process.exit(1);
    }
    var art_out: ?[]const u8 = null;
    var disc_path: ?[]const u8 = null;
    var i: usize = 1;
    while (i < tail.len) : (i += 1) {
        if (std.mem.eql(u8, tail[i], "--art-out")) {
            if (i + 1 >= tail.len) return error.InvalidArguments;
            i += 1;
            art_out = tail[i];
        } else if (disc_path == null) {
            disc_path = tail[i];
        } else {
            return error.InvalidArguments;
        }
    }
    const ctx = compilerContext(init, arena);
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, "../kit/data/catalogs/extracted/iso_files.json", arena, .limited(64 * 1024 * 1024));
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    try room_art_compose.compileToDir(ctx.io, init.gpa, &image, catalog_bytes, output_dir, art_out);
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("room art compiled from the disc -> {s}\n", .{output_dir});
    try stdout.interface.flush();
}

fn compileJourneyEncounters(init: std.process.Init, arena: std.mem.Allocator, args: []const []const u8) !void {
    const dir = std.Io.Dir.cwd();
    const options: std.Io.Limit = .limited(64 * 1024 * 1024);
    const rooms_bytes = try dir.readFileAlloc(init.io, args[0], arena, options);
    const journey_bytes = try dir.readFileAlloc(init.io, args[1], arena, options);
    const trial = try dir.readFileAlloc(init.io, args[2], arena, options);
    const discovery = try dir.readFileAlloc(init.io, args[3], arena, options);
    const RoomIds = struct { rooms: []const struct { id: []const u8 } };
    const room_doc = try world_navigation.parseWire(RoomIds, arena, rooms_bytes);
    const ids = try arena.alloc([]const u8, room_doc.rooms.len);
    for (room_doc.rooms, ids) |room, *id| id.* = room.id;
    var journey = try world_navigation.parseWire(world_encounter_package.Journey, arena, journey_bytes);
    const field_encounters = try world_encounter_package.parseAndAssemble(arena, ids, trial, discovery);
    try world_encounter_package.bindJourney(arena, &journey, field_encounters);
    const zon = try zon_fmt.stringifyCompactAlloc(arena, journey);
    try dir.writeFile(init.io, .{ .sub_path = args[4], .data = zon });
}

fn mergeSounds(init: std.process.Init, arena: std.mem.Allocator, a_path: []const u8, b_path: []const u8, out_path: []const u8) !void {
    const dir = std.Io.Dir.cwd();
    const a = try audio_route.loadSounds(arena, try dir.readFileAlloc(init.io, a_path, arena, .limited(audio_route.SoundContent.max_bytes)));
    defer a.deinit();
    const b = try audio_route.loadSounds(arena, try dir.readFileAlloc(init.io, b_path, arena, .limited(audio_route.SoundContent.max_bytes)));
    defer b.deinit();
    if (a.value.sample_rate != b.value.sample_rate) return error.SoundSampleRateMismatch;
    var cues: std.ArrayList(audio_route.SoundCue) = .empty;
    try cues.appendSlice(arena, a.value.cues);
    for (b.value.cues) |cue| {
        if (a.value.cueIndex(cue.id)) |i| {
            const existing = a.value.cues[i];
            if (!std.mem.eql(u8, existing.sha256, cue.sha256)) return error.ConflictingSoundCue;
        } else try cues.append(arena, cue);
    }
    std.mem.sort(audio_route.SoundCue, cues.items, {}, struct {
        fn less(_: void, left: audio_route.SoundCue, right: audio_route.SoundCue) bool {
            return left.id < right.id;
        }
    }.less);
    const schema = if (std.mem.order(u8, a.value.schema, b.value.schema) == .lt) b.value.schema else a.value.schema;
    const packet: audio_route.SoundContent = .{ .schema = schema, .sample_rate = a.value.sample_rate, .cues = cues.items };
    try packet.validate();
    try dir.writeFile(init.io, .{ .sub_path = out_path, .data = try zon_fmt.stringifyDenseAlloc(arena, packet) });
}

fn compileBattleFromDisc(init: std.process.Init, arena: std.mem.Allocator, tail: []const []const u8, full: bool) !void {
    if (tail.len > 2) return error.InvalidArguments;
    const output_dir = tail[0];
    if (std.mem.indexOf(u8, output_dir, "kit/work/accepted") != null or
        std.mem.indexOf(u8, output_dir, "assets_zig") != null)
    {
        std.log.err("candidate battle export must not write the accepted tree: {s}", .{output_dir});
        std.process.exit(1);
    }
    const disc_path: ?[]const u8 = if (tail.len == 2) tail[1] else null;
    const ctx = compilerContext(init, arena);
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, "../kit/data/catalogs/extracted/iso_files.json", arena, .limited(64 * 1024 * 1024));
    const pose_families_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, "assets/combat_systems/pose_families.zon", arena, .limited(64 * 1024 * 1024));
    const catalogue_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, "assets/party_session/catalogue.json", arena, .limited(16 * 1024 * 1024));
    const magic_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, "assets/magic_actions/catalogue.json", arena, .limited(16 * 1024 * 1024));
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    if (full) {
        try battle_core.compileFullToDir(ctx.io, init.gpa, &image, catalog_bytes, pose_families_bytes, catalogue_bytes, magic_bytes, output_dir);
    } else {
        try battle_core.compileToDir(ctx.io, init.gpa, &image, catalog_bytes, pose_families_bytes, catalogue_bytes, magic_bytes, output_dir);
    }
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("battle {s} compiled from the disc -> {s}\n", .{ if (full) "full" else "core", output_dir });
    try stdout.interface.flush();
}

fn compileBattleActors2b1FromDisc(init: std.process.Init, arena: std.mem.Allocator, tail: []const []const u8) !void {
    if (tail.len > 2) return error.InvalidArguments;
    const output_dir = tail[0];
    if (std.mem.indexOf(u8, output_dir, "kit/work/accepted") != null or
        std.mem.indexOf(u8, output_dir, "assets_zig") != null)
    {
        std.log.err("candidate battle actors must not write the accepted tree: {s}", .{output_dir});
        std.process.exit(1);
    }
    const disc_path: ?[]const u8 = if (tail.len == 2) tail[1] else null;
    const ctx = compilerContext(init, arena);
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, "../kit/data/catalogs/extracted/iso_files.json", arena, .limited(64 * 1024 * 1024));
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    try battle_combat_actors.compilePhase2b1ToDir(ctx.io, init.gpa, &image, catalog_bytes, output_dir);
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("battle actors 2B-1 compiled from the disc -> {s}\n", .{output_dir});
    try stdout.interface.flush();
}

fn compileBattleUnites2b2aFromDisc(init: std.process.Init, arena: std.mem.Allocator, tail: []const []const u8) !void {
    if (tail.len > 2) return error.InvalidArguments;
    const output_dir = tail[0];
    if (std.mem.indexOf(u8, output_dir, "kit/work/accepted") != null or
        std.mem.indexOf(u8, output_dir, "assets_zig") != null)
    {
        std.log.err("candidate battle unites must not write the accepted tree: {s}", .{output_dir});
        std.process.exit(1);
    }
    const disc_path: ?[]const u8 = if (tail.len == 2) tail[1] else null;
    const ctx = compilerContext(init, arena);
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, "../kit/data/catalogs/extracted/iso_files.json", arena, .limited(64 * 1024 * 1024));
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    try battle_unites.compilePhase2b2aToDir(ctx.io, init.gpa, &image, catalog_bytes, output_dir);
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("battle unites 2B-2a compiled from the disc -> {s}\n", .{output_dir});
    try stdout.interface.flush();
}

fn compileBattleUnitesFromDisc(init: std.process.Init, arena: std.mem.Allocator, tail: []const []const u8) !void {
    if (tail.len > 2) return error.InvalidArguments;
    const output_dir = tail[0];
    if (std.mem.indexOf(u8, output_dir, "kit/work/accepted") != null or
        std.mem.indexOf(u8, output_dir, "assets_zig") != null)
    {
        std.log.err("candidate battle unites must not write the accepted tree: {s}", .{output_dir});
        std.process.exit(1);
    }
    const disc_path: ?[]const u8 = if (tail.len == 2) tail[1] else null;
    const ctx = compilerContext(init, arena);
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, "../kit/data/catalogs/extracted/iso_files.json", arena, .limited(64 * 1024 * 1024));
    var image = try disc.resolve(ctx, disc_path);
    defer image.close(ctx.io);
    try battle_enemy_specials.compileFullUnitesToDir(ctx.io, init.gpa, &image, catalog_bytes, output_dir);
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("battle unites compiled from the disc -> {s}\n", .{output_dir});
    try stdout.interface.flush();
}

fn compilerContext(init: std.process.Init, arena: std.mem.Allocator) disc.Context {
    return .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
}

fn compileBattleSections(init: std.process.Init, arena: std.mem.Allocator, image_path: ?[]const u8) !void {
    const ctx = compilerContext(init, arena);
    const cwd = std.Io.Dir.cwd();
    const catalog = try cwd.readFileAlloc(ctx.io, "../kit/data/catalogs/extracted/iso_files.json", arena, .limited(1024 * 1024));
    const catalogue = try cwd.readFileAlloc(ctx.io, "assets/party_session/catalogue.json", arena, .limited(1024 * 1024));
    var image = try disc.resolve(ctx, image_path);
    defer image.close(ctx.io);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(ctx.io, &buffer);
    try battle_report.write(&stdout.interface, init.gpa, ctx.io, &image, catalog, catalogue);
    try stdout.interface.flush();
}

fn compileEncountersFromDisc(init: std.process.Init, arena: std.mem.Allocator, image_path: ?[]const u8) !void {
    const ctx = compilerContext(init, arena);
    const catalog_path = "../kit/data/catalogs/extracted/iso_files.json";
    const catalog = try std.Io.Dir.cwd().readFileAlloc(ctx.io, catalog_path, arena, .limited(1024 * 1024));
    var image = try disc.resolve(ctx, image_path);
    defer image.close(ctx.io);
    const report = try encounters.compile(ctx.io, arena, &image, catalog);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(ctx.io, &buffer);
    try stdout.interface.print("{f}\n", .{std.zon.fmt(report, .{})});
    try stdout.interface.flush();
}

fn verifyEncounters(init: std.process.Init, arena: std.mem.Allocator, path: []const u8) !void {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, path, arena, .limited(2 * 1024 * 1024));
    const source = try arena.dupeSentinel(u8, bytes, 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const report = try std.zon.parse.fromSlice(encounters.Report, .{
        .gpa = arena,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
    });
    const verified = try encounters.verifiedZon(arena, report);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.writeAll(verified);
    try stdout.interface.flush();
}

fn compileInnOverlay(init: std.process.Init, arena: std.mem.Allocator, path: []const u8) !void {
    const overlay_size = 458655;
    const overlay = try std.Io.Dir.cwd().readFileAlloc(init.io, path, arena, .limited(overlay_size + 1));
    if (overlay.len != overlay_size) return error.WrongVb6OverlaySize;
    const rules = try inn.extract(arena, overlay);
    try printRules(init, rules);
}

fn compileInnFromDisc(init: std.process.Init, arena: std.mem.Allocator, image_path: ?[]const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, image_path);
    defer image.close(ctx.io);
    const overlay = try image.extract(ctx.io, arena, vb6_lba, vb6_size);
    const digest = sha256Hex(overlay);
    if (!std.mem.eql(u8, &digest, vb6_sha256)) {
        std.log.err("VB6.BIN at LBA {d} does not match the provenance pin {s} (got {s}); refusing to compile from {s}", .{ vb6_lba, vb6_sha256, &digest, image.path });
        std.process.exit(1);
    }
    const rules = try inn.extract(arena, overlay);
    try printRules(init, rules);
}

fn printRules(init: std.process.Init, rules: Rules) !void {
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("{f}\n", .{std.zon.fmt(rules, .{})});
    try stdout.interface.flush();
}

fn compileDuelsFromDisc(init: std.process.Init, arena: std.mem.Allocator, image_path: ?[]const u8) !void {
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, image_path);
    defer image.close(ctx.io);
    const report = try duels.compileAll(ctx.io, arena, &image);
    const bytes = try duels.emit(arena, report);
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.writeAll(bytes);
    try stdout.interface.flush();
}

fn compileItemsFromDisc(init: std.process.Init, arena: std.mem.Allocator, output_dir: []const u8) !void {
    // The semantic export must not write the accepted tree (the same guard
    // export_shop.py's write() enforces).
    if (std.mem.indexOf(u8, output_dir, "kit/work/accepted") != null) {
        std.log.err("semantic export must not write the accepted tree: {s}", .{output_dir});
        std.process.exit(1);
    }
    const ctx = compilerContext(init, arena);
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const output = try items.compile(ctx.io, arena, &image);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(ctx.io, output_dir, .{});
    defer dir.close(ctx.io);
    try dir.writeFile(ctx.io, .{ .sub_path = "items.zon", .data = output.rules });
    try dir.writeFile(ctx.io, .{ .sub_path = "items.provenance.zon", .data = output.provenance });
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("shop rules compiled from the disc -> {s}\n", .{output_dir});
    try stdout.interface.flush();
}

fn compileLedgerFromDisc(init: std.process.Init, arena: std.mem.Allocator, output_dir: []const u8, admission_path: ?[]const u8) !void {
    if (std.mem.indexOf(u8, output_dir, "kit/work/accepted") != null) {
        std.log.err("semantic export must not write the accepted tree: {s}", .{output_dir});
        std.process.exit(1);
    }
    const ctx = compilerContext(init, arena);
    const path = admission_path orelse "../kit/data/curated/item_runtime_admission.json";
    const admission_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, arena, .limited(8 * 1024 * 1024));
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const bytes = try ledger.compile(ctx.io, arena, &image, admission_bytes);
    var dir = try std.Io.Dir.cwd().createDirPathOpen(ctx.io, output_dir, .{});
    defer dir.close(ctx.io);
    try dir.writeFile(ctx.io, .{ .sub_path = "item_shared_ledger.zon", .data = bytes });
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("item identity packet compiled from the disc -> {s}\n", .{output_dir});
    try stdout.interface.flush();
}

fn compileAudioFromDisc(init: std.process.Init, arena: std.mem.Allocator, output_root: []const u8, catalog_path: ?[]const u8) !void {
    if (std.mem.indexOf(u8, output_root, "kit/work/accepted") != null) {
        std.log.err("candidate audio must not write the accepted tree: {s}", .{output_root});
        std.process.exit(1);
    }
    const ctx = compilerContext(init, arena);
    const path = catalog_path orelse "../kit/data/catalogs/extracted/iso_files.json";
    const catalog_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, arena, .limited(64 * 1024 * 1024));
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const output = try audio.compile(ctx.io, arena, &image, catalog_bytes);
    var root = try std.Io.Dir.cwd().createDirPathOpen(ctx.io, output_root, .{});
    defer root.close(ctx.io);
    var opening_dir = try root.createDirPathOpen(ctx.io, "opening", .{});
    defer opening_dir.close(ctx.io);
    var battle_dir = try root.createDirPathOpen(ctx.io, "battle", .{});
    defer battle_dir.close(ctx.io);
    try opening_dir.writeFile(ctx.io, .{ .sub_path = "audio.zon", .data = output.opening_zon });
    try opening_dir.writeFile(ctx.io, .{ .sub_path = "provenance.zon", .data = output.opening_provenance });
    try battle_dir.writeFile(ctx.io, .{ .sub_path = "battle.zon", .data = output.battle_zon });
    try battle_dir.writeFile(ctx.io, .{ .sub_path = "battle_provenance.zon", .data = output.battle_provenance });
    for (output.wavs) |wav| {
        if (std.mem.startsWith(u8, wav.relative_path, "opening/")) {
            try opening_dir.writeFile(ctx.io, .{ .sub_path = wav.relative_path["opening/".len..], .data = wav.bytes });
        } else {
            try battle_dir.writeFile(ctx.io, .{ .sub_path = wav.relative_path["battle/".len..], .data = wav.bytes });
        }
    }
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("audio compiled from the disc -> {s} ({d} streams)\n", .{ output_root, output.wavs.len });
    try stdout.interface.flush();
}

/// Replay the disc-parity oracle: extract every manifest entry from the
/// resolved disc and compare sha256 against what the Python reference
/// reader (`kit/tools/disc.py`, via `kit/tools/export_disc_parity.py`)
/// produced. Any mismatch fails the gate.
fn verifyDisc(init: std.process.Init, arena: std.mem.Allocator, manifest_path: []const u8) !void {
    const ctx = compilerContext(init, arena);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, manifest_path, arena, .limited(64 * 1024 * 1024));
    const parsed = try std.json.parseFromSlice(Oracle, arena, bytes, .{});
    if (!std.mem.eql(u8, parsed.value.schema, oracle_schema)) return error.UnsupportedOracleSchema;
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    var failures: usize = 0;
    for (parsed.value.entries) |entry| {
        const data = image.extract(ctx.io, arena, entry.lba, entry.size) catch |err| {
            std.debug.print("FAIL {s}: extract {s}\n", .{ entry.path, @errorName(err) });
            failures += 1;
            continue;
        };
        const digest = sha256Hex(data);
        if (!std.mem.eql(u8, &digest, entry.sha256)) {
            std.debug.print("FAIL {s}: sha256 {s} != oracle {s}\n", .{ entry.path, &digest, entry.sha256 });
            failures += 1;
        }
    }
    const total = parsed.value.entries.len;
    std.debug.print("verify-disc: {d}/{d} files match the Python oracle ({s})\n", .{ total - failures, total, image.path });
    if (failures != 0) std.process.exit(1);
}

/// Replay the golden LZSS fixtures (the same kit/tests/fixtures/lzss
/// manifest that regress.py runs) against the native decoder, applying the
/// identical assertions per mode.
fn verifyLzss(init: std.process.Init, arena: std.mem.Allocator, fixtures_dir: []const u8) !void {
    const manifest_path = try std.fs.path.join(arena, &.{ fixtures_dir, "manifest.json" });
    const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, manifest_path, arena, .limited(1024 * 1024));
    const parsed = try std.json.parseFromSlice([]const Fixture, arena, bytes, .{});
    var failures: usize = 0;
    for (parsed.value) |fixture| {
        const payload_path = try std.fs.path.join(arena, &.{ fixtures_dir, fixture.payload });
        const payload = try std.Io.Dir.cwd().readFileAlloc(init.io, payload_path, arena, .limited(16 * 1024 * 1024));
        if (std.mem.eql(u8, fixture.mode, "must_raise_TruncationError")) {
            if (lzss.decodeStrict(arena, payload)) |_| {
                std.debug.print("FAIL {s}: did not raise TruncationError\n", .{fixture.name});
                failures += 1;
            } else |err| switch (err) {
                error.Truncation => std.debug.print("ok   {s}\n", .{fixture.name}),
                else => {
                    std.debug.print("FAIL {s}: expected TruncationError, got {s}\n", .{ fixture.name, @errorName(err) });
                    failures += 1;
                },
            }
            continue;
        }
        var output: []const u8 = undefined;
        if (std.mem.eql(u8, fixture.mode, "decode_container")) {
            const container = try lzss.decodeContainer(arena, payload, 0);
            if (container.used != payload.len) {
                std.debug.print("FAIL {s}: container used {d}/{d}\n", .{ fixture.name, container.used, payload.len });
                failures += 1;
                continue;
            }
            output = container.output;
        } else if (std.mem.eql(u8, fixture.mode, "decode_strict")) {
            output = try lzss.decodeStrict(arena, payload);
        } else {
            std.debug.print("FAIL {s}: unknown mode {s}\n", .{ fixture.name, fixture.mode });
            failures += 1;
            continue;
        }
        const expected_path = try std.fs.path.join(arena, &.{ fixtures_dir, fixture.expected });
        const expected = try std.Io.Dir.cwd().readFileAlloc(init.io, expected_path, arena, .limited(64 * 1024 * 1024));
        if (!std.mem.eql(u8, output, expected)) {
            std.debug.print("FAIL {s}: output differs ({d} vs {d} bytes)\n", .{ fixture.name, output.len, expected.len });
            failures += 1;
            continue;
        }
        const digest = sha256Hex(output);
        if (!std.mem.eql(u8, &digest, fixture.expected_sha256)) {
            std.debug.print("FAIL {s}: sha256 {s} != manifest {s}\n", .{ fixture.name, &digest, fixture.expected_sha256 });
            failures += 1;
            continue;
        }
        std.debug.print("ok   {s}\n", .{fixture.name});
    }
    const total = parsed.value.len;
    std.debug.print("verify-lzss: {d}/{d} golden fixtures pass\n", .{ total - failures, total });
    if (failures != 0) std.process.exit(1);
}

fn sha256Hex(data: []const u8) [std.crypto.hash.sha2.Sha256.digest_length * 2]u8 {
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}
