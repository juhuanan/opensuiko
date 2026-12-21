//! Standalone pure-Zig Sega Saturn Genso Suikoden asset extractor CLI.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const saturn_audio = @import("saturn_audio.zig");
const saturn_battle_data = @import("saturn_battle_data.zig");
const saturn_cue = @import("saturn_cue.zig");
const saturn_duels = @import("saturn_duels.zig");
const saturn_engine_pack = @import("saturn_engine_pack.zig");
const saturn_extra_banks = @import("saturn_extra_banks.zig");
const saturn_field = @import("saturn_field.zig");
const saturn_gameplay = @import("saturn_gameplay.zig");
const saturn_ments = @import("saturn_ments.zig");
const saturn_monsters = @import("saturn_monsters.zig");
const saturn_mura = @import("saturn_mura.zig");
const saturn_playable = @import("saturn_playable.zig");
const saturn_portraits = @import("saturn_portraits.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_services = @import("saturn_services.zig");
const saturn_sfx = @import("saturn_sfx.zig");
const saturn_vdp2 = @import("saturn_vdp2.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const saturn_video = @import("saturn_video.zig");
const saturn_war = @import("saturn_war.zig");
const saturn_war_rules = @import("saturn_war_rules.zig");
const saturn_world = @import("saturn_world.zig");
const saturn_world_data = @import("saturn_world_data.zig");
const zon = @import("compiler_shared").zon_fmt;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2) return usage();

    if (std.mem.eql(u8, args[1], "inspect")) {
        if (args.len < 3) return usage();
        return cmdInspect(init, arena, args[2]);
    }
    if (std.mem.eql(u8, args[1], "dump-vfs")) {
        if (args.len < 3) return usage();
        return cmdDumpVfs(init, arena, args[2]);
    }
    if (std.mem.eql(u8, args[1], "extract-portraits")) {
        if (args.len < 4) return usage();
        return cmdExtractPortraits(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-stills")) {
        if (args.len < 4) return usage();
        return cmdExtractStills(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-cdda")) {
        if (args.len < 5) return usage();
        return cmdExtractCdda(init, arena, args[2], args[3], args[4]);
    }
    if (std.mem.eql(u8, args[1], "extract-sprites")) {
        if (args.len < 4) return usage();
        return cmdExtractSprites(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-audio")) {
        if (args.len < 4) return usage();
        const bank_arg: ?[]const u8 = if (args.len >= 5) args[4] else null;
        return cmdExtractAudio(init, arena, args[2], args[3], bank_arg);
    }
    if (std.mem.eql(u8, args[1], "extract-areas")) {
        if (args.len < 4) return usage();
        const area_arg: ?[]const u8 = if (args.len >= 5) args[4] else null;
        return cmdExtractAreas(init, arena, args[2], args[3], area_arg);
    }
    if (std.mem.eql(u8, args[1], "extract-world")) {
        if (args.len < 4) return usage();
        return cmdExtractWorld(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-duels")) {
        if (args.len < 4) return usage();
        return cmdExtractDuels(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-war")) {
        if (args.len < 4) return usage();
        return cmdExtractWar(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-video")) {
        if (args.len < 4) return usage();
        return cmdExtractVideo(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-gameplay")) {
        if (args.len < 4) return usage();
        return cmdExtractGameplay(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-field")) {
        if (args.len < 4) return usage();
        return cmdExtractField(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-war-rules")) {
        if (args.len < 4) return usage();
        return cmdExtractWarRules(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-battle-data")) {
        if (args.len < 4) return usage();
        return cmdExtractBattleData(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-world-data")) {
        if (args.len < 4) return usage();
        return cmdExtractWorldData(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-services")) {
        if (args.len < 4) return usage();
        return cmdExtractServices(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-monsters")) {
        if (args.len < 4) return usage();
        return cmdExtractMonsters(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-sfx")) {
        if (args.len < 4) return usage();
        return cmdExtractSfx(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "extract-extra-banks")) {
        if (args.len < 4) return usage();
        return cmdExtractExtraBanks(init, arena, args[2], args[3]);
    }
    if (std.mem.eql(u8, args[1], "build-engine-pack")) {
        if (args.len < 4) return usage();
        const cue_opt: ?[]const u8 = if (args.len >= 5) args[4] else null;
        return cmdBuildEnginePack(init, arena, args[2], args[3], cue_opt);
    }
    if (std.mem.eql(u8, args[1], "build-playable")) {
        if (args.len < 4) return usage();
        var cue_opt: ?[]const u8 = null;
        var fast_video = false;
        for (args[4..]) |a| {
            if (std.mem.eql(u8, a, "--fast-video")) {
                fast_video = true;
            } else if (cue_opt == null) {
                cue_opt = a;
            }
        }
        return cmdBuildPlayable(init, arena, args[2], args[3], cue_opt, fast_video);
    }
    if (std.mem.eql(u8, args[1], "extract-all")) {
        if (args.len < 5) return usage();
        return cmdExtractAll(init, arena, args[2], args[3], args[4]);
    }
    return usage();
}

fn usage() error{InvalidArguments} {
    std.log.err("usage: suikoden-saturn-compiler <inspect|dump-vfs|extract-portraits|extract-stills|extract-sprites|extract-audio|extract-areas|extract-world|extract-duels|extract-war|extract-video|extract-gameplay|extract-field|extract-war-rules|extract-battle-data|extract-cdda|extract-all|build-engine-pack> ...", .{});
    return error.InvalidArguments;
}

fn openDisc(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8) !disc.Image {
    const ctx: disc.Context = .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
    return disc.resolve(ctx, disc_path);
}

fn cmdInspect(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("release: {t}\n", .{info.id});
    try w.print("geometry: {d} B/sector, payload offset {d}, {d} sectors\n", .{
        image.geometry.sector_bytes,
        image.geometry.payload_offset,
        image.size / image.geometry.sector_bytes,
    });
    try w.print("title: {s}\n", .{info.ip.trimmedTitle()});
    try w.print("product: {s}\n", .{info.ip.trimmedProduct()});
    try w.print("first_read_addr: 0x{x:0>8}\n", .{info.ip.first_read_addr});
    try w.print("boot_0: lba={d} size={d} sha256={s}\n", .{ info.boot_lba, info.boot_size, &info.boot_sha256 });
    try w.print("iso_files: {d}\n", .{info.file_count});
    try w.print("vfs_entries: {d}\n", .{vfs.len});
    try w.flush();
}

fn cmdDumpVfs(init: std.process.Init, arena: std.mem.Allocator, disc_path: []const u8) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    _ = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    var stdout_buf: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;

    var cur_name: []const u8 = "";
    var group_start: usize = 0;
    var group_cnt: usize = 0;
    for (vfs, 0..) |entry, i| {
        if (!std.mem.eql(u8, entry.container, cur_name)) {
            if (group_cnt > 0) {
                try w.print("[{d:3}..{d:3}] {s:14} count={d:3}\n", .{ group_start, i - 1, cur_name, group_cnt });
            }
            cur_name = entry.container;
            group_start = i;
            group_cnt = 1;
        } else {
            group_cnt += 1;
        }
    }
    if (group_cnt > 0) {
        try w.print("[{d:3}..{d:3}] {s:14} count={d:3}\n", .{ group_start, vfs.len - 1, cur_name, group_cnt });
    }
    try w.flush();
}

fn cmdExtractPortraits(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const exported = try saturn_portraits.exportAll(
        init.io,
        arena,
        &image,
        entries,
        boot,
        vfs,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported {d} Saturn portraits (56x64) + contact sheet + portraits.zon to {s}\n", .{ exported.len, out_dir_path });
    try w.flush();
}

fn cmdExtractStills(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const exported = try saturn_vdp2.exportVerifiedStills(
        init.io,
        arena,
        &image,
        entries,
        vfs,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported {d} Saturn VDP2 still screens to {s}\n", .{ exported.len, out_dir_path });
    for (exported) |s| {
        try w.print("  {s:20} {d}x{d} ({s} + {s}) sha256={s}\n", .{ s.file, s.width, s.height, s.source_file, s.palette_source, &s.png_sha256 });
    }
    try w.flush();
}

fn cmdExtractCdda(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    cue_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);

    const cue_text = try std.Io.Dir.cwd().readFileAlloc(init.io, cue_path, arena, .limited(1024 * 1024));
    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const exported = try saturn_cue.exportAudioTracks(init.io, arena, &image, cue_text, out_dir);

    const CddaManifestTrack = struct {
        track_number: u8,
        start_lba: u64,
        sector_count: u64,
        duration_ms: u64,
        file: []const u8,
        wav_sha256: []const u8,
    };
    const CddaManifest = struct {
        schema: []const u8,
        release: []const u8,
        boot_sha256: []const u8,
        tracks: []const CddaManifestTrack,
    };
    const manifest_tracks = try arena.alloc(CddaManifestTrack, exported.len);
    for (exported, manifest_tracks) |*t, *mt| {
        mt.* = .{
            .track_number = t.track_number,
            .start_lba = t.start_lba,
            .sector_count = t.sector_count,
            .duration_ms = t.duration_ms,
            .file = t.file_name,
            .wav_sha256 = &t.wav_sha256,
        };
    }
    const manifest_bytes = try zon.stringifyAlloc(arena, CddaManifest{
        .schema = "suikoden-saturn-cdda/1",
        .release = info.ip.trimmedProduct(),
        .boot_sha256 = &info.boot_sha256,
        .tracks = manifest_tracks,
    });
    try out_dir.writeFile(init.io, .{ .sub_path = "cdda.zon", .data = manifest_bytes });

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported {d} CD-DA tracks to {s}\n", .{ exported.len, out_dir_path });
    for (exported) |t| {
        try w.print("  {s}: LBA {d} ({d} sectors, {d}.{d:0>3}s) sha256={s}\n", .{
            t.file_name,
            t.start_lba,
            t.sector_count,
            t.duration_ms / 1000,
            t.duration_ms % 1000,
            &t.wav_sha256,
        });
    }
    try w.flush();
}

fn cmdExtractSprites(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const summary = try saturn_ments.exportAll(
        init.io,
        arena,
        &image,
        entries,
        vfs,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported {d} Saturn characters ({d} battle pieces, {d} field frames) + sprites.zon to {s}\n", .{
        summary.character_count,
        summary.total_battle_pieces,
        summary.total_field_frames,
        out_dir_path,
    });
    try w.flush();
}

fn cmdExtractAudio(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
    bank_arg: ?[]const u8,
) !void {
    const all_banks = [_]saturn_audio.BankKind{ .bgm_oneshot, .bgm_loop, .se_loop };
    const one_shot = [_]saturn_audio.BankKind{.bgm_oneshot};
    const bgm_lp = [_]saturn_audio.BankKind{.bgm_loop};
    const se_lp = [_]saturn_audio.BankKind{.se_loop};
    const banks: []const saturn_audio.BankKind = if (bank_arg) |arg| blk: {
        if (std.mem.eql(u8, arg, "bgm_1s")) break :blk &one_shot;
        if (std.mem.eql(u8, arg, "bgm_lp")) break :blk &bgm_lp;
        if (std.mem.eql(u8, arg, "se_lp")) break :blk &se_lp;
        if (std.mem.eql(u8, arg, "all")) break :blk &all_banks;
        return error.InvalidArguments;
    } else &all_banks;

    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const exported = try saturn_audio.exportBanks(
        init.io,
        arena,
        &image,
        entries,
        boot,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        banks,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported {d} Saturn streamed IMA ADPCM tracks (per-track SCSP sample rates) to {s}\n", .{ exported.len, out_dir_path });
    for (exported) |t| {
        if (exported.len <= 20 or t.index < 5 or t.index >= exported.len - 2) {
            try w.print("  {s:14} ({s}[{d:2}]) {d:3}.{d:0>3}s peak={d:5} sha256={s}\n", .{
                t.file,
                t.bank,
                t.index,
                t.duration_ms / 1000,
                t.duration_ms % 1000,
                t.peak_abs,
                &t.wav_sha256,
            });
        }
    }
    try w.flush();
}

fn cmdExtractAreas(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
    area_arg: ?[]const u8,
) !void {
    const all_areas = [_]usize{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 };
    var single: [1]usize = .{0};
    const selected: []const usize = if (area_arg) |arg| blk: {
        if (std.mem.eql(u8, arg, "all")) break :blk &all_areas;
        for (saturn_mura.area_labels, 0..) |lbl, idx| {
            if (std.ascii.eqlIgnoreCase(lbl, arg)) {
                single[0] = idx;
                break :blk &single;
            }
        }
        return error.InvalidArguments;
    } else &all_areas;

    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const summary = try saturn_mura.exportAreas(
        init.io,
        arena,
        &image,
        entries,
        boot,
        vfs,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        selected,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported {d} Saturn area rooms across {d} sub-areas + areas.zon to {s}\n", .{
        summary.rooms_exported,
        summary.sub_areas,
        out_dir_path,
    });
    try w.flush();
}

fn cmdExtractWorld(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const exported = try saturn_world.exportAll(
        init.io,
        arena,
        &image,
        entries,
        vfs,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported {d} Saturn world map regions + world.zon to {s}\n", .{ exported.len, out_dir_path });
    for (exported) |r| {
        try w.print("  {s:14} {d}x{d} (soto vfs[{d}], puni vfs[{d}]) sha256={s}\n", .{
            r.file, r.width, r.height, r.soto_vfs_id, r.puni_vfs_id, &r.png_sha256,
        });
    }
    try w.flush();
}

fn cmdExtractDuels(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const exported = try saturn_duels.exportAll(
        init.io,
        arena,
        &image,
        entries,
        vfs,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported {d} Saturn duels + duels.zon to {s}\n", .{ exported.len, out_dir_path });
    for (exported) |d| {
        try w.print("  {s:12} f0={d:2} pieces, f1={d:2} pieces, backdrop={d}x{d} (decoded {d} B)\n", .{
            d.id, d.fighter0_pieces, d.fighter1_pieces, d.backdrop_width, d.backdrop_height, d.backdrop_decoded_bytes,
        });
    }
    try w.flush();
}

fn cmdExtractWar(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const exported = try saturn_war.exportAll(
        init.io,
        arena,
        &image,
        entries,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported {d} Saturn War Battle scenes (fg + sky + composite) + war.zon to {s}\n", .{ exported.len, out_dir_path });
    for (exported) |sc| {
        try w.print("  {s:22} (sec {d:3}): {d}x{d} (sky tile {d}x{d}) sha256={s}\n", .{
            sc.id, sc.sector_offset, sc.width, sc.height, sc.sky_tile_width, sc.sky_tile_height, &sc.composite_sha256,
        });
    }
    try w.flush();
}

fn cmdExtractVideo(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const res = try saturn_video.exportOpeningVideo(
        init.io,
        arena,
        &image,
        entries,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported Saturn opening FMV (TM_GENSO.AVI -> opening.sjv + opening.wav + video.zon) to {s}\n", .{out_dir_path});
    try w.print("  frames:  {d} ({d}x{d} @ {d} fps, {d}.{d:0>3}s)\n", .{ res.frames, res.width, res.height, res.fps, res.duration_ms / 1000, res.duration_ms % 1000 });
    try w.print("  audio:   {d} Hz stereo PCM (sha256={s})\n", .{ res.sample_rate_hz, &res.audio_sha256 });
    try w.print("  sjv:     sha256={s}\n", .{&res.video_sha256});
    try w.flush();
}

fn cmdExtractGameplay(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const s = try saturn_gameplay.exportAll(
        init.io,
        arena,
        &image,
        entries,
        boot,
        vfs,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported standalone Sega Saturn gameplay rules to {s}:\n", .{out_dir_path});
    try w.print("  growth_tables:    {d} HP/stat rows + 30 XP rows (validated)\n", .{s.growth_entries});
    try w.print("  roster_templates: {d}/78 characters (validated)\n", .{s.roster_templates});
    try w.print("  items:            {d} (boot '0' 0x06055FA8)\n", .{s.items});
    try w.print("  runes / spells:   {d} runes / {d} spells + 37B MP thresholds\n", .{ s.runes, s.spells });
    try w.print("  weapons:          {d} characters (3 tiers each)\n", .{s.weapons});
    try w.print("  names_jp:         {d} decoded Japanese character names\n", .{s.char_names_jp});
    try w.flush();
}

fn cmdExtractField(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const s = try saturn_field.exportAll(init.io, arena, &image, entries, vfs, info.ip.trimmedProduct(), &info.boot_sha256, out_dir);
    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported standalone Saturn field data to {s}: {d} sub-areas, {d} rooms ({d} with collision), {d} scenery, {d} entities ({d} scripted), {d} JP dialogue lines\n", .{
        out_dir_path, s.sub_areas, s.rooms, s.rooms_with_collision, s.scenery_records, s.entities, s.entities_with_scripts, s.dialogue_lines,
    });
    try w.flush();
}

fn cmdExtractWarRules(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const s = try saturn_war_rules.exportAll(init.io, arena, &image, entries, info.ip.trimmedProduct(), &info.boot_sha256, out_dir);
    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported standalone Saturn war rules to {s}: {d} stars, {d} scenarios, {d} enemy units\n", .{
        out_dir_path, s.stars, s.scenarios, s.total_enemy_units,
    });
    try w.flush();
}

fn cmdExtractBattleData(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const s = try saturn_battle_data.exportAll(init.io, arena, &image, entries, vfs, info.ip.trimmedProduct(), &info.boot_sha256, out_dir);
    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported standalone Saturn battle data to {s}: {d} unites, {d} encounter banks ({d} Saturn Coliseum MF_TOG)\n", .{
        out_dir_path, s.unites, s.encounter_banks, s.coliseum_banks,
    });
    try w.flush();
}

fn cmdExtractWorldData(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const s = try saturn_world_data.exportAll(init.io, arena, &image, entries, vfs, info.ip.trimmedProduct(), &info.boot_sha256, out_dir);
    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported standalone Saturn world data to {s}: {d} regions, {d} portals, {d} monsters, {d} formations\n", .{
        out_dir_path, s.regions, s.total_portals, s.total_monsters, s.total_formations,
    });
    try w.flush();
}

fn cmdExtractServices(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const s = try saturn_services.exportAll(init.io, arena, &image, entries, vfs, info.ip.trimmedProduct(), &info.boot_sha256, out_dir);
    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported standalone Saturn field services to {s}: {d} calls (inns={d}, shops={d}, blacksmiths={d}, rune_masters={d}, appraisers={d}, warehouses={d})\n", .{
        out_dir_path, s.total_calls, s.inns, s.shops, s.blacksmiths, s.rune_masters, s.appraisers, s.warehouses,
    });
    try w.flush();
}

fn cmdExtractMonsters(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const s = try saturn_monsters.exportAll(init.io, arena, &image, entries, vfs, info.ip.trimmedProduct(), &info.boot_sha256, out_dir);
    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported standalone Saturn bestiary & sprites to {s}: {d} total monsters + {d} battlegrounds across {d} packages (world={d}, coliseum={d}, dungeon/boss={d})\n", .{
        out_dir_path, s.total_monsters, s.battlegrounds, s.packages, s.world_monsters, s.coliseum_monsters, s.dungeon_monsters,
    });
    try w.flush();
}

fn cmdExtractSfx(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const s = try saturn_sfx.exportAll(init.io, arena, &image, entries, boot, info.ip.trimmedProduct(), &info.boot_sha256, out_dir);
    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported standalone Saturn SCSP SFX to {s}: {d} waveforms across {d} voices and {d} .TON banks (INTERNAL.BIN)\n", .{
        out_dir_path, s.waveforms, s.voices, s.ton_banks,
    });
    try w.flush();
}

fn cmdBuildEnginePack(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
    cue_path: ?[]const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    const cue_text: ?[]const u8 = if (cue_path) |cp|
        try std.Io.Dir.cwd().readFileAlloc(init.io, cp, arena, .limited(1024 * 1024))
    else
        null;

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const summary = try saturn_engine_pack.buildEnginePack(
        init.io,
        arena,
        &image,
        entries,
        boot,
        vfs,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        cue_text,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Built vendor-neutral Saturn engine pack at {s}:\n", .{out_dir_path});
    try w.print("  characters_matched: {d}/78\n", .{summary.characters_matched});
    try w.print("  portraits:          {d}\n", .{summary.portraits});
    try w.print("  stills:             {d}\n", .{summary.stills});
    try w.print("  world_regions:      {d}\n", .{summary.world_regions});
    try w.print("  war_scenes:         {d}\n", .{summary.war_scenes});
    try w.print("  duel_atlas:         {d}x{d} (saturn-extracted-duel-art/1)\n", .{ summary.duel_atlas_w, summary.duel_atlas_h });
    try w.print("  proven_audio:       {d} tracks (dice.zon + defeat.zon + battle.zon)\n", .{summary.proven_audio_tracks});
    try w.flush();
}

fn cmdBuildPlayable(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
    cue_path: ?[]const u8,
    fast_video: bool,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    const cue_text: ?[]const u8 = if (cue_path) |cp|
        try std.Io.Dir.cwd().readFileAlloc(init.io, cp, arena, .limited(1024 * 1024))
    else
        null;

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const s = try saturn_playable.buildPlayablePack(
        init.io,
        arena,
        &image,
        entries,
        boot,
        vfs,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        cue_text,
        fast_video,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Built standalone playable Sega Saturn OpenSuiko package at {s}:\n", .{out_dir_path});
    try w.print("  rooms:        {d} (all Saturn MURA_*1 areas A..N with NPCs, dialogue & walkable exits)\n", .{s.rooms});
    try w.print("  battle:       {d} Saturn party members, {d} Saturn monsters, {d} encounters\n", .{ s.party_members, s.enemies, s.encounters });
    try w.print("  war_scenes:   {d} canonical PNG scenarios\n", .{s.war_scenes});
    try w.print("  audio:        {d} proven tracks (audio.zon + field.zon + battle.zon + defeat.zon + dice.zon)\n", .{s.proven_audio_tracks});
    try w.flush();
}

fn cmdExtractExtraBanks(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    out_dir_path: []const u8,
) !void {
    var image = try openDisc(init, arena, disc_path);
    defer image.close(init.io);
    const entries = try catalog.readCatalog(init.io, arena, &image);
    const info = try saturn_release.identify(init.io, arena, &image, entries);
    const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
    const vfs = try saturn_vfs.parseTable(arena, boot);

    try std.Io.Dir.cwd().createDirPath(init.io, out_dir_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_dir_path, .{});
    defer out_dir.close(init.io);

    const summary = try saturn_extra_banks.exportAll(
        init.io,
        arena,
        &image,
        entries,
        boot,
        vfs,
        info.ip.trimmedProduct(),
        &info.boot_sha256,
        out_dir,
    );

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("Exported Saturn extra banks to {s}: {d} MURA_*3 banks ({d} tiles), SP_FSE_0 ({d} tiles), {d} JIJI entries, {d} EF overlays, {d} standalone overlays\n", .{
        out_dir_path,
        summary.mura3_banks,
        summary.mura3_total_tiles,
        summary.sp_fse0_tiles,
        summary.jiji_entries,
        summary.ef_overlays,
        summary.standalone_overlays,
    });
    try w.flush();
}

fn cmdExtractAll(
    init: std.process.Init,
    arena: std.mem.Allocator,
    disc_path: []const u8,
    cue_path: []const u8,
    out_root: []const u8,
) !void {
    try cmdExtractPortraits(init, arena, disc_path, try std.fs.path.join(arena, &.{ out_root, "portraits" }));
    try cmdExtractStills(init, arena, disc_path, try std.fs.path.join(arena, &.{ out_root, "stills" }));
    try cmdExtractSprites(init, arena, disc_path, try std.fs.path.join(arena, &.{ out_root, "sprites" }));
    try cmdExtractAreas(init, arena, disc_path, try std.fs.path.join(arena, &.{ out_root, "areas" }), "all");
    try cmdExtractWorld(init, arena, disc_path, try std.fs.path.join(arena, &.{ out_root, "world" }));
    try cmdExtractDuels(init, arena, disc_path, try std.fs.path.join(arena, &.{ out_root, "duels" }));
    try cmdExtractWar(init, arena, disc_path, try std.fs.path.join(arena, &.{ out_root, "war" }));
    try cmdExtractAudio(init, arena, disc_path, try std.fs.path.join(arena, &.{ out_root, "audio", "streams" }), "all");
    try cmdExtractCdda(init, arena, disc_path, cue_path, try std.fs.path.join(arena, &.{ out_root, "audio", "cdda" }));
}
