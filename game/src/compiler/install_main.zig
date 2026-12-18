//! Unified pure-Zig OpenSuiko disc/directory detector & campaign installer CLI (`suikoden-install`).
//!
//! Automatically identifies Suikoden I & II sources across PS1 (all regions),
//! PSP (`ULJM-05086`), Windows PC (S1 JP/ZH-TW/KO ISOs & S2 CN game directory),
//! and Sega Saturn (`T-9525G`), and dispatches native campaign compilation to a
//! caller-chosen candidate output directory.
const std = @import("std");
const catalog = @import("catalog.zig");
const cli_paths = @import("cli_paths.zig");
const disc = @import("disc.zig");
const pc_iso = @import("pc_iso.zig");
const pc_package = @import("pc_package.zig");
const pc_s2_journey = @import("pc_s2_journey.zig");
const ps1_release = @import("ps1_release.zig");
const psp_iso = @import("psp_iso.zig");
const psp_package = @import("psp_package.zig");
const psp_s1_journey = @import("psp_s1_journey.zig");
const psp_s2_journey = @import("psp_s2_journey.zig");
const s2_campaign_export = @import("s2_campaign_export.zig");
const s2_release = @import("s2_release.zig");
const saturn_release = @import("saturn_release.zig");
const zon = @import("zon_fmt.zig");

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
                        .supports_direct_install = false,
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
                    .supports_direct_install = false,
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
        const rec_cmd = switch (det.kind) {
            .ps1_s1 => try std.fmt.allocPrint(arena, "make canonical-native-candidate DISC=\"{s}\" CANONICAL_NATIVE_OUT=<out-dir>", .{src_path}),
            .saturn_s1 => try std.fmt.allocPrint(arena, "make build ZIG_BUILD_ARGS='compile-saturn -- extract-all \"{s}\" <out-dir>'", .{src_path}),
            else => try std.fmt.allocPrint(arena, "suikoden-install install \"{s}\" <out-dir>", .{src_path}),
        };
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
                _ = try openCandidateDir(init.io, arena, out_path);
                const msg = try std.fmt.allocPrint(
                    arena,
                    "PS1 Suikoden I ({s} / {s}) uses the canonical standalone builder:\n  make canonical-native-candidate DISC=\"{s}\" CANONICAL_NATIVE_OUT=\"{s}\"\n",
                    .{ det.release_label, det.disc_id, src_path, out_path },
                );
                return writeStdout(init.io, msg);
            },
            .saturn_s1 => {
                _ = try openCandidateDir(init.io, arena, out_path);
                const msg = try std.fmt.allocPrint(
                    arena,
                    "Sega Saturn Suikoden I ({s} / {s}) uses the Saturn compiler:\n  make build ZIG_BUILD_ARGS='compile-saturn -- build-playable \"{s}\" \"{s}\"'\n",
                    .{ det.release_label, det.disc_id, src_path, out_path },
                );
                return writeStdout(init.io, msg);
            },
        }
    }

    return usage();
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
