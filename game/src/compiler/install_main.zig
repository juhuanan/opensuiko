//! Unified pure-Zig OpenSuiko disc/directory detector & campaign installer CLI (`suikoden-install`).
//!
//! Automatically identifies Suikoden I & II sources across PS1 (all regions),
//! PSP (`ULJM-05086`), Windows PC (S1 JP/ZH-TW/KO ISOs & S2 CN game directory),
//! and Sega Saturn (`T-9525G`), and dispatches native campaign compilation to a
//! caller-chosen candidate output directory.
const std = @import("std");
const shared = @import("compiler_shared");
const catalog = shared.catalog;
const cli_paths = shared.cli_paths;
const disc = shared.disc;
const pc_iso = @import("pc/pc_iso.zig");
const pc_package = @import("pc/pc_package.zig");
const pc_s2_journey = @import("pc/pc_s2_journey.zig");
const ps1_release = shared.ps1_release;
const psp_iso = @import("psp/psp_iso.zig");
const psp_package = @import("psp/psp_package.zig");
const psp_s1_journey = @import("psp/psp_s1_journey.zig");
const psp_s2_journey = @import("psp/psp_s2_journey.zig");
const s2_campaign_export = @import("s2/s2_campaign_export.zig");
const s2_release = @import("s2/s2_release.zig");
const saturn_playable = @import("saturn/saturn_playable.zig");
const saturn_release = @import("saturn/saturn_release.zig");
const saturn_vfs = @import("saturn/saturn_vfs.zig");
const zon = shared.zon_fmt;

const protected_dirs = [_][]const u8{
    "kit/work/accepted",
    "../kit/work/accepted",
    "kit/work/assets_zig",
    "../kit/work/assets_zig",
    "game/assets",
    "assets",
};

pub const GameSeries = enum { s1, s2, s1_and_s2 };
pub const Platform = enum { ps1, psp, pc, saturn };
pub const Kind = enum {
    pc_s2_dir,
    psp_s1_s2,
    ps1_s2,
    ps1_s1,
    pc_s1,
    saturn_s1,
};

pub const DetectedSource = struct {
    kind: Kind,
    platform: Platform,
    game: GameSeries,
    release_label: []const u8,
    disc_id: []const u8,
    supports_direct_install: bool,
};

pub const InstallOptions = struct {
    game: ?enum { s1, s2 } = null,
    scope: []const u8 = "chapter1",
    opening_movie: bool = false,
};

pub fn parseInstallFlags(args: []const []const u8) !InstallOptions {
    var opts: InstallOptions = .{};
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "--opening-movie")) {
            opts.opening_movie = true;
        } else if (std.mem.eql(u8, arg, "--game") and i + 1 < args.len) {
            i += 1;
            if (std.mem.eql(u8, args[i], "s1")) {
                opts.game = .s1;
            } else if (std.mem.eql(u8, args[i], "s2")) {
                opts.game = .s2;
            } else return error.InvalidArguments;
        } else if (std.mem.startsWith(u8, arg, "--game=")) {
            const val = arg["--game=".len..];
            if (std.mem.eql(u8, val, "s1")) {
                opts.game = .s1;
            } else if (std.mem.eql(u8, val, "s2")) {
                opts.game = .s2;
            } else return error.InvalidArguments;
        } else if (std.mem.eql(u8, arg, "--scope") and i + 1 < args.len) {
            i += 1;
            opts.scope = args[i];
        } else if (std.mem.startsWith(u8, arg, "--scope=")) {
            opts.scope = arg["--scope=".len..];
        } else {
            return error.InvalidArguments;
        }
    }
    return opts;
}

pub fn checkProtectedOutPath(requested: []const u8) !void {
    if (std.mem.indexOf(u8, requested, "kit/work/accepted") != null or
        std.mem.indexOf(u8, requested, "assets_zig") != null or
        std.mem.eql(u8, std.mem.trimEnd(u8, requested, "/"), "game/assets") or
        std.mem.eql(u8, std.mem.trimEnd(u8, requested, "/"), "assets"))
    {
        return error.ProtectedCandidatePath;
    }
}

fn openCandidateDir(io: std.Io, arena: std.mem.Allocator, requested: []const u8) !std.Io.Dir {
    try checkProtectedOutPath(requested);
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

fn isPcS2Directory(io: std.Io, path: []const u8) bool {
    var dir = std.Io.Dir.cwd().openDir(io, path, .{}) catch return false;
    defer dir.close(io);
    _ = dir.statFile(io, "area/va01.dll", .{}) catch return false;
    _ = dir.statFile(io, "ti.dat", .{}) catch return false;
    return true;
}

pub fn detectSource(
    io: std.Io,
    allocator: std.mem.Allocator,
    environ: *std.process.Environ.Map,
    path: []const u8,
) !DetectedSource {
    if (isPcS2Directory(io, path)) {
        return .{
            .kind = .pc_s2_dir,
            .platform = .pc,
            .game = .s2,
            .release_label = "genso_suikoden_2_pc_cn",
            .disc_id = "Genso_Suikoden2",
            .supports_direct_install = true,
        };
    }

    // 1. PSP (`ULJM-05086`)
    if (psp_iso.PspIso.open(io, allocator, environ, path)) |psp_val| {
        var psp = psp_val;
        defer psp.close(io);
        if (psp.info.release == .gensou_suikoden_1_2_jp) {
            return .{
                .kind = .psp_s1_s2,
                .platform = .psp,
                .game = .s1_and_s2,
                .release_label = try allocator.dupe(u8, @tagName(psp.info.release)),
                .disc_id = try allocator.dupe(u8, psp.info.sfo.disc_id),
                .supports_direct_install = true,
            };
        }
    } else |_| {}

    // 2. PS1 S2 / PS1 S1 / Saturn via shared ISO9660 disc reader
    const ctx: disc.Context = .{ .io = io, .allocator = allocator, .environ = environ };
    if (disc.resolve(ctx, path)) |img_val| {
        var image = img_val;
        defer image.close(io);
        if (catalog.readCatalog(io, allocator, &image)) |entries| {
            if (s2_release.inspect(io, allocator, &image, entries)) |s2_id| {
                return .{
                    .kind = .ps1_s2,
                    .platform = .ps1,
                    .game = .s2,
                    .release_label = try allocator.dupe(u8, @tagName(s2_id.id)),
                    .disc_id = try allocator.dupe(u8, s2_id.boot_path),
                    .supports_direct_install = true,
                };
            } else |_| {}

            if (ps1_release.probe(io, allocator, &image, entries)) |pair| {
                defer allocator.free(pair.boot.file);
                defer allocator.free(pair.main.file);
                if (pair.known()) |prof| {
                    return .{
                        .kind = .ps1_s1,
                        .platform = .ps1,
                        .game = .s1,
                        .release_label = try allocator.dupe(u8, @tagName(prof.id)),
                        .disc_id = try allocator.dupe(u8, prof.boot_path),
                        .supports_direct_install = true,
                    };
                }
            } else |_| {}

            if (saturn_release.identify(io, allocator, &image, entries)) |sat_id| {
                return .{
                    .kind = .saturn_s1,
                    .platform = .saturn,
                    .game = .s1,
                    .release_label = try allocator.dupe(u8, @tagName(sat_id.id)),
                    .disc_id = try allocator.dupe(u8, sat_id.ip.trimmedProduct()),
                    .supports_direct_install = true,
                };
            } else |_| {}
        } else |_| {}
    } else |_| {}

    // 3. Windows PC Suikoden I ISO (`SUIKODEN.ISO` / `SUIKOKR.ISO` / CN ISO)
    if (pc_iso.PcIso.open(io, allocator, environ, path)) |pc_val| {
        var pc = pc_val;
        defer pc.close(io);
        if (pc.info.release != .unknown_pc) {
            return .{
                .kind = .pc_s1,
                .platform = .pc,
                .game = .s1,
                .release_label = try allocator.dupe(u8, @tagName(pc.info.release)),
                .disc_id = try allocator.dupe(u8, pc.info.volume_id_hex[0..pc.info.volume_id_len]),
                .supports_direct_install = true,
            };
        }
    } else |_| {}

    return error.UnknownSuikodenSource;
}

fn writeStdout(io: std.Io, text: []const u8) !void {
    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buf);
    try stdout.interface.writeAll(text);
    try stdout.interface.flush();
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 3) return usage();

    const cmd = args[1];
    const src_path = args[2];

    if (std.mem.eql(u8, cmd, "detect") or std.mem.eql(u8, cmd, "inspect")) {
        const det = try detectSource(init.io, arena, init.environ_map, src_path);
        const rec_cmd = try std.fmt.allocPrint(arena, "suikoden-install install \"{s}\" <out-dir>", .{src_path});
        const out = try zon.stringifyAlloc(arena, .{
            .schema = "suikoden-source-detect/1",
            .kind = @tagName(det.kind),
            .platform = @tagName(det.platform),
            .game = @tagName(det.game),
            .release = det.release_label,
            .disc_id = det.disc_id,
            .supports_direct_install = det.supports_direct_install,
            .recommended_command = rec_cmd,
        });
        return writeStdout(init.io, out);
    }

    if (std.mem.eql(u8, cmd, "install")) {
        if (args.len < 4) return usage();
        const out_path = args[3];
        const opts = try parseInstallFlags(args[4..]);
        const det = try detectSource(init.io, arena, init.environ_map, src_path);

        switch (det.kind) {
            .pc_s2_dir => {
                var out_dir = try openCandidateDir(init.io, arena, out_path);
                out_dir.close(init.io);
                const summary = try pc_s2_journey.exportPcS2JourneyPackage(init.io, init.gpa, src_path, out_path, opts.scope);
                return writeStdout(init.io, try zon.stringifyAlloc(arena, summary));
            },
            .psp_s1_s2 => {
                var out_dir = try openCandidateDir(init.io, arena, out_path);
                out_dir.close(init.io);
                var iso = try psp_iso.PspIso.open(init.io, arena, init.environ_map, src_path);
                defer iso.close(init.io);
                if (opts.game != null and opts.game.? == .s1) {
                    const summary = try psp_s1_journey.exportS1JourneyPackage(init.io, init.gpa, &iso, out_path, opts.scope);
                    return writeStdout(init.io, try zon.stringifyAlloc(arena, summary));
                }
                const summary = try psp_s2_journey.exportS2JourneyPackage(init.io, init.gpa, &iso, out_path, opts.scope);
                return writeStdout(init.io, try zon.stringifyAlloc(arena, summary));
            },
            .ps1_s2 => {
                const ctx: disc.Context = .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
                var image = try disc.resolve(ctx, src_path);
                defer image.close(init.io);
                const entries = try catalog.readCatalog(init.io, arena, &image);
                const id = try s2_release.identify(init.io, arena, &image, entries);
                const scope = try s2_campaign_export.parseScope(arena, opts.scope);
                var out_dir = try openCandidateDir(init.io, arena, out_path);
                defer out_dir.close(init.io);
                const summary = try s2_campaign_export.exportCampaignPackage(init.io, init.gpa, arena, &image, entries, id, scope, opts.scope, out_dir, .{ .opening_movie = opts.opening_movie });
                return writeStdout(init.io, try zon.stringifyAlloc(arena, summary));
            },
            .pc_s1 => {
                var iso = try pc_iso.PcIso.open(init.io, arena, init.environ_map, src_path);
                defer iso.close(init.io);
                var out_dir = try openCandidateDir(init.io, arena, out_path);
                defer out_dir.close(init.io);
                const full_world = std.mem.eql(u8, opts.scope, "all");
                const summary = try pc_package.compilePackage(init.io, arena, &iso, out_dir, full_world, opts.opening_movie);
                return writeStdout(init.io, try zon.stringifyAlloc(arena, summary));
            },
            .ps1_s1 => {
                var out_dir = try openCandidateDir(init.io, arena, out_path);
                out_dir.close(init.io);
                const summary = try installPs1S1(init, arena, src_path, out_path, det);
                return writeStdout(init.io, try zon.stringifyAlloc(arena, summary));
            },
            .saturn_s1 => {
                const ctx: disc.Context = .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
                var image = try disc.resolve(ctx, src_path);
                defer image.close(init.io);
                const entries = try catalog.readCatalog(init.io, arena, &image);
                const info = try saturn_release.identify(init.io, arena, &image, entries);
                const boot = try saturn_release.readFile(init.io, arena, &image, entries, "0");
                const vfs = try saturn_vfs.parseTable(arena, boot);
                var out_dir = try openCandidateDir(init.io, arena, out_path);
                defer out_dir.close(init.io);
                const cue_text: ?[]const u8 = if (findSiblingCue(init.io, arena, src_path)) |cp|
                    std.Io.Dir.cwd().readFileAlloc(init.io, cp, arena, .limited(1024 * 1024)) catch null
                else
                    null;
                const summary = try saturn_playable.buildPlayablePack(
                    init.io,
                    arena,
                    &image,
                    entries,
                    boot,
                    vfs,
                    info.ip.trimmedProduct(),
                    &info.boot_sha256,
                    cue_text,
                    !opts.opening_movie,
                    out_dir,
                );
                return writeStdout(init.io, try zon.stringifyAlloc(arena, summary));
            },
        }
    }

    return usage();
}

fn findSiblingCue(io: std.Io, arena: std.mem.Allocator, bin_path: []const u8) ?[]const u8 {
    if (bin_path.len < 4) return null;
    const ext = bin_path[bin_path.len - 4 ..];
    if (!std.ascii.eqlIgnoreCase(ext, ".bin")) return null;
    const stem = bin_path[0 .. bin_path.len - 4];
    for ([_][]const u8{ ".cue", ".CUE" }) |suffix| {
        const cand = std.fmt.allocPrint(arena, "{s}{s}", .{ stem, suffix }) catch continue;
        if (std.Io.Dir.cwd().statFile(io, cand, .{})) |_| return cand else |_| {}
    }
    return null;
}

fn resolveSiblingExe(io: std.Io, arena: std.mem.Allocator, name: []const u8) ![]const u8 {
    const ext = if (@import("builtin").os.tag == .windows) ".exe" else "";
    const full_name = if (ext.len > 0 and !std.mem.endsWith(u8, name, ext))
        try std.fmt.allocPrint(arena, "{s}{s}", .{ name, ext })
    else
        name;
    const exe_dir = try std.process.executableDirPathAlloc(io, arena);
    const beside = try std.fs.path.join(arena, &.{ exe_dir, full_name });
    if (std.Io.Dir.cwd().statFile(io, beside, .{})) |_| return beside else |_| {}
    const fallbacks = [_][]const u8{
        try std.fmt.allocPrint(arena, "game/zig-out/bin/{s}", .{full_name}),
        try std.fmt.allocPrint(arena, "zig-out/bin/{s}", .{full_name}),
    };
    for (fallbacks) |cand| {
        if (std.Io.Dir.cwd().statFile(io, cand, .{})) |_| return cand else |_| {}
    }
    return error.MissingCompilerHelperBinary;
}

fn resolveGameAssetsDir(io: std.Io, arena: std.mem.Allocator) ![]const u8 {
    const exe_dir = try std.process.executableDirPathAlloc(io, arena);
    const candidates = [_][]const u8{
        try std.fs.path.join(arena, &.{ exe_dir, "../Resources/assets" }),
        try std.fs.path.join(arena, &.{ exe_dir, "Resources/assets" }),
        "game/assets",
        "assets",
        try std.fs.path.join(arena, &.{ exe_dir, "../../assets" }),
        try std.fs.path.join(arena, &.{ exe_dir, "../../../game/assets" }),
    };
    for (candidates) |cand| {
        const probe = try std.fs.path.join(arena, &.{ cand, "campaign/new_game.zon" });
        if (std.Io.Dir.cwd().statFile(io, probe, .{})) |_| {
            return std.Io.Dir.cwd().realPathFileAlloc(io, cand, arena) catch cand;
        } else |_| {}
    }
    return error.MissingGameAssetsDir;
}

fn runTool(
    io: std.Io,
    arena: std.mem.Allocator,
    env_map: *const std.process.Environ.Map,
    cwd_path: []const u8,
    argv: []const []const u8,
) !void {
    const res = try std.process.run(arena, io, .{
        .argv = argv,
        .cwd = .{ .path = cwd_path },
        .environ_map = env_map,
        .stdout_limit = .limited(32 * 1024 * 1024),
        .stderr_limit = .limited(8 * 1024 * 1024),
    });
    if (res.term != .exited or res.term.exited != 0) {
        const sub = if (argv.len > 1) argv[1] else "";
        std.log.err("ps1-s1 install step failed ({s} {s}): {s}", .{ argv[0], sub, res.stderr });
        return error.Ps1S1InstallStepFailed;
    }
}

fn copyFile(io: std.Io, arena: std.mem.Allocator, src: []const u8, dst: []const u8) !void {
    const data = try std.Io.Dir.cwd().readFileAlloc(io, src, arena, .limited(256 * 1024 * 1024));
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = dst, .data = data });
}

fn copyDirMatching(io: std.Io, arena: std.mem.Allocator, src_dir_path: []const u8, dst_dir_path: []const u8, ext_filter: ?[]const u8) !void {
    var src_dir = try std.Io.Dir.cwd().openDir(io, src_dir_path, .{ .iterate = true });
    defer src_dir.close(io);
    try std.Io.Dir.cwd().createDirPath(io, dst_dir_path);
    var it = src_dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (ext_filter) |ext| if (!std.mem.endsWith(u8, entry.name, ext)) continue;
        const s = try std.fs.path.join(arena, &.{ src_dir_path, entry.name });
        const d = try std.fs.path.join(arena, &.{ dst_dir_path, entry.name });
        try copyFile(io, arena, s, d);
    }
}

const Ps1S1Summary = struct {
    schema: []const u8 = "suikoden-ps1-s1-install/1",
    release: []const u8,
    disc_id: []const u8,
    out_dir: []const u8,
};

fn installPs1S1(
    init: std.process.Init,
    arena: std.mem.Allocator,
    src_path: []const u8,
    out_path: []const u8,
    det: DetectedSource,
) !Ps1S1Summary {
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    const abs_src = try cwd.realPathFileAlloc(io, src_path, arena);
    const abs_out = try cwd.realPathFileAlloc(io, out_path, arena);
    const assets_dir = try resolveGameAssetsDir(io, arena);
    const game_dir = std.fs.path.dirname(assets_dir) orelse ".";
    const compiler_bin = try resolveSiblingExe(io, arena, "suikoden-compiler");
    const party_bin = try resolveSiblingExe(io, arena, "suikoden-party-package");

    var env_map = try init.environ_map.clone(arena);
    try env_map.put("SUIKODEN_DISC", abs_src);
    if (@import("builtin").os.tag == .macos) {
        const cur_path = env_map.get("PATH") orelse "";
        if (std.mem.indexOf(u8, cur_path, "/opt/homebrew/bin") == null) {
            const exe_dir = std.process.executableDirPathAlloc(io, arena) catch "";
            const aug = try std.fmt.allocPrint(arena, "{s}:/opt/homebrew/bin:/usr/local/bin:{s}", .{ exe_dir, cur_path });
            try env_map.put("PATH", aug);
        }
    }

    // 1. Disc source receipt
    const receipt_path = try std.fs.path.join(arena, &.{ abs_out, "disc-source.zon" });
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "inspect-disc", "--select", receipt_path });

    // 2. Party & new_game.zon
    try copyFile(
        io,
        arena,
        try std.fs.path.join(arena, &.{ assets_dir, "campaign/new_game.zon" }),
        try std.fs.path.join(arena, &.{ abs_out, "new_game.zon" }),
    );
    const party_dir = try std.fs.path.join(arena, &.{ abs_out, "party" });
    try cwd.createDirPath(io, party_dir);
    try runTool(io, arena, &env_map, game_dir, &.{
        party_bin,
        try std.fs.path.join(arena, &.{ assets_dir, "magic_actions/ownership_bindings.zon" }),
        party_dir,
    });

    // 3. Services, Rooms, Battle, Encounters
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "gameplay", "--services", try std.fs.path.join(arena, &.{ abs_out, "services" }) });
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "--room-art", abs_out });
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "--battle-full", try std.fs.path.join(arena, &.{ abs_out, "battle" }) });
    try runTool(io, arena, &env_map, game_dir, &.{
        compiler_bin,
        "--journey-encounters",
        try std.fs.path.join(arena, &.{ abs_out, "room.zon" }),
        try std.fs.path.join(arena, &.{ assets_dir, "campaign/journey_base.zon" }),
        try std.fs.path.join(arena, &.{ abs_out, "battle/trial.zon" }),
        try std.fs.path.join(arena, &.{ abs_out, "battle/provenance.zon" }),
        try std.fs.path.join(arena, &.{ abs_out, "journey.zon" }),
    });

    // 4. Audio, War Audio, Dice Audio, Battle SFX, Merge SFX
    const audio_dir = try std.fs.path.join(arena, &.{ abs_out, "audio" });
    const dice_audio_tmp = try std.fs.path.join(arena, &.{ abs_out, ".dice-audio" });
    const battle_sfx_tmp = try std.fs.path.join(arena, &.{ abs_out, ".battle-sfx" });
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "--canonical-audio", audio_dir });
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "war-audio", try std.fs.path.join(arena, &.{ audio_dir, "war" }) });
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "--dice-audio", dice_audio_tmp });
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "--battle-sfx", battle_sfx_tmp, "--cues", "0501,050c,0518,051a,051b,0570,0571,0572,1000" });
    const audio_sfx_dir = try std.fs.path.join(arena, &.{ audio_dir, "sfx" });
    try cwd.createDirPath(io, audio_sfx_dir);
    try runTool(io, arena, &env_map, game_dir, &.{
        compiler_bin,
        "--merge-sfx",
        try std.fs.path.join(arena, &.{ dice_audio_tmp, "sfx/battle_sfx.zon" }),
        try std.fs.path.join(arena, &.{ battle_sfx_tmp, "battle_sfx.zon" }),
        try std.fs.path.join(arena, &.{ audio_sfx_dir, "battle_sfx.zon" }),
    });
    try copyFile(io, arena, try std.fs.path.join(arena, &.{ dice_audio_tmp, "dice.zon" }), try std.fs.path.join(arena, &.{ audio_dir, "dice.zon" }));
    try copyFile(io, arena, try std.fs.path.join(arena, &.{ dice_audio_tmp, "dice_provenance.zon" }), try std.fs.path.join(arena, &.{ audio_dir, "dice_provenance.zon" }));
    try copyDirMatching(io, arena, dice_audio_tmp, audio_dir, ".wav");
    try copyDirMatching(io, arena, try std.fs.path.join(arena, &.{ dice_audio_tmp, "sfx" }), audio_sfx_dir, ".wav");
    try copyDirMatching(io, arena, battle_sfx_tmp, audio_sfx_dir, ".wav");
    try copyFile(io, arena, try std.fs.path.join(arena, &.{ dice_audio_tmp, "sfx/battle_sfx.zon" }), try std.fs.path.join(arena, &.{ audio_sfx_dir, "dice-source.zon" }));
    try copyFile(io, arena, try std.fs.path.join(arena, &.{ battle_sfx_tmp, "battle_sfx.zon" }), try std.fs.path.join(arena, &.{ audio_sfx_dir, "battle-source.zon" }));
    cwd.deleteTree(io, dice_audio_tmp) catch {};
    cwd.deleteTree(io, battle_sfx_tmp) catch {};

    // 5. Dice art, Field events, Duels, War, Title, Movies
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "--dice-art", try std.fs.path.join(arena, &.{ abs_out, "dice" }) });
    try runTool(io, arena, &env_map, game_dir, &.{
        compiler_bin,
        "--field",
        try std.fs.path.join(arena, &.{ abs_out, "battle/field_events.zon" }),
        try std.fs.path.join(arena, &.{ abs_out, "canonical_field_art.zon" }),
        try std.fs.path.join(arena, &.{ assets_dir, "campaign/field_policy.zon" }),
    });

    const duel_tmp = try std.fs.path.join(arena, &.{ abs_out, ".duel-native" });
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "duel-presentation", duel_tmp });
    const duel_dir = try std.fs.path.join(arena, &.{ abs_out, "duel" });
    try copyDirMatching(io, arena, try std.fs.path.join(arena, &.{ duel_tmp, "duel" }), duel_dir, null);
    try copyFile(io, arena, try std.fs.path.join(arena, &.{ duel_tmp, "duels.zon" }), try std.fs.path.join(arena, &.{ duel_dir, "duels.zon" }));
    cwd.deleteTree(io, duel_tmp) catch {};

    const war_tmp = try std.fs.path.join(arena, &.{ abs_out, ".war-native" });
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "war-package", war_tmp });
    const war_dir = try std.fs.path.join(arena, &.{ abs_out, "war" });
    try copyDirMatching(io, arena, try std.fs.path.join(arena, &.{ war_tmp, "war" }), war_dir, ".zon");
    try copyFile(io, arena, try std.fs.path.join(arena, &.{ war_tmp, "war/resources.bin" }), try std.fs.path.join(arena, &.{ war_dir, "resources.bin" }));
    cwd.deleteTree(io, war_tmp) catch {};

    const title_tmp = try std.fs.path.join(arena, &.{ abs_out, ".title-native" });
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "ui-media", "title", title_tmp });
    const title_dir = try std.fs.path.join(arena, &.{ abs_out, "title" });
    try copyDirMatching(io, arena, try std.fs.path.join(arena, &.{ title_tmp, "title" }), title_dir, null);
    try copyFile(io, arena, try std.fs.path.join(arena, &.{ title_tmp, "title-source.zon" }), try std.fs.path.join(arena, &.{ title_dir, "title-source.zon" }));
    cwd.deleteTree(io, title_tmp) catch {};

    const movies_tmp = try std.fs.path.join(arena, &.{ abs_out, ".movies-native" });
    try runTool(io, arena, &env_map, game_dir, &.{ compiler_bin, "ui-media", "movies", movies_tmp });
    const video_dir = try std.fs.path.join(arena, &.{ abs_out, "video" });
    try copyDirMatching(io, arena, try std.fs.path.join(arena, &.{ movies_tmp, "video" }), video_dir, null);
    try copyFile(io, arena, try std.fs.path.join(arena, &.{ movies_tmp, "movies-source.zon" }), try std.fs.path.join(arena, &.{ video_dir, "movies-source.zon" }));
    cwd.deleteTree(io, movies_tmp) catch {};

    return .{
        .release = det.release_label,
        .disc_id = det.disc_id,
        .out_dir = abs_out,
    };
}

fn usage() error{InvalidArguments} {
    std.log.err(
        \\usage: suikoden-install <detect|inspect|install> <disc.bin|iso|pc-dir> [<out-dir>]
        \\  install flags: [--game s1|s2] [--scope opening|chapter1|all|<areas>] [--opening-movie]
    , .{});
    return error.InvalidArguments;
}

test "parseInstallFlags parses game, scope, and opening-movie options" {
    const opts = try parseInstallFlags(&.{ "--game", "s1", "--scope=all", "--opening-movie" });
    try std.testing.expectEqual(@as(?@TypeOf(opts.game.?), .s1), opts.game);
    try std.testing.expectEqualStrings("all", opts.scope);
    try std.testing.expect(opts.opening_movie);

    const def = try parseInstallFlags(&.{});
    try std.testing.expect(def.game == null);
    try std.testing.expectEqualStrings("chapter1", def.scope);
    try std.testing.expect(!def.opening_movie);

    try std.testing.expectError(error.InvalidArguments, parseInstallFlags(&.{ "--game", "s3" }));
    try std.testing.expectError(error.InvalidArguments, parseInstallFlags(&.{"--unknown"}));
}

test "checkProtectedOutPath rejects staged and tracked asset directories" {
    try std.testing.expectError(error.ProtectedCandidatePath, checkProtectedOutPath("kit/work/accepted/test"));
    try std.testing.expectError(error.ProtectedCandidatePath, checkProtectedOutPath("kit/work/assets_zig/pkg"));
    try std.testing.expectError(error.ProtectedCandidatePath, checkProtectedOutPath("game/assets"));
    try checkProtectedOutPath("kit/work/scratch/install-smoke");
}
