//! Asynchronous subprocess runner for `suikoden-install` and `suikoden-journey`.
const std = @import("std");

pub const JobStatus = enum { idle, running, succeeded, failed };

pub const Snapshot = struct {
    status: JobStatus = .idle,
    exit_code: u8 = 0,
    label: []const u8 = "",
    output: []const u8 = "",
    completed_detect: bool = false,
};

pub const JobRunner = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    base_env: ?*const std.process.Environ.Map = null,
    mutex: std.atomic.Mutex = .unlocked,
    status: JobStatus = .idle,
    exit_code: u8 = 0,
    is_detect: bool = false,
    pending_detect_notify: bool = false,
    label_buf: [128]u8 = @splat(0),
    label_len: usize = 0,
    log_buf: [64 * 1024]u8 = undefined,
    log_len: usize = 0,
    generation: u64 = 0,
    allow_modified: bool = false,
    worker: ?std.Thread = null,

    pub fn init(gpa: std.mem.Allocator, io: std.Io, base_env: ?*const std.process.Environ.Map) JobRunner {
        return .{ .gpa = gpa, .io = io, .base_env = base_env };
    }

    pub fn currentGeneration(self: *JobRunner) u64 {
        self.lock();
        defer self.unlock();
        return self.generation;
    }

    pub fn deinit(self: *JobRunner) void {
        if (self.worker) |t| {
            t.join();
            self.worker = null;
        }
    }

    fn lock(self: *JobRunner) void {
        while (!self.mutex.tryLock()) std.Thread.yield() catch {};
    }

    fn unlock(self: *JobRunner) void {
        self.mutex.unlock();
    }

    pub fn snapshot(self: *JobRunner, arena: std.mem.Allocator) !Snapshot {
        self.lock();
        defer self.unlock();
        const completed_detect = self.pending_detect_notify and self.status != .running;
        if (completed_detect) self.pending_detect_notify = false;
        return .{
            .status = self.status,
            .exit_code = self.exit_code,
            .label = try arena.dupe(u8, self.label_buf[0..self.label_len]),
            .output = try arena.dupe(u8, self.log_buf[0..self.log_len]),
            .completed_detect = completed_detect,
        };
    }

    pub fn startOwnedArgv(self: *JobRunner, label: []const u8, owned_argv: [][]u8, is_detect: bool) !bool {
        if (self.worker) |t| {
            self.lock();
            const running = self.status == .running;
            self.unlock();
            if (running) {
                for (owned_argv) |arg| self.gpa.free(arg);
                self.gpa.free(owned_argv);
                return false;
            }
            t.join();
            self.worker = null;
        }

        self.lock();
        self.status = .running;
        self.exit_code = 0;
        self.is_detect = is_detect;
        self.pending_detect_notify = false;
        const n = @min(label.len, self.label_buf.len);
        @memcpy(self.label_buf[0..n], label[0..n]);
        self.label_len = n;
        self.log_len = 0;
        self.generation +|= 1;
        self.unlock();

        const Ctx = struct {
            runner: *JobRunner,
            argv: [][]u8,
            allow_modified: bool,
        };
        const ctx = try self.gpa.create(Ctx);
        ctx.* = .{ .runner = self, .argv = owned_argv, .allow_modified = self.allow_modified };
        self.worker = try std.Thread.spawn(.{}, struct {
            fn entry(c: *Ctx) void {
                const r = c.runner;
                defer {
                    for (c.argv) |arg| r.gpa.free(arg);
                    r.gpa.free(c.argv);
                    r.gpa.destroy(c);
                }
                var child_env = buildChildEnvWithOptions(r.io, r.gpa, r.base_env, c.allow_modified) catch null;
                defer if (child_env) |*m| m.deinit();
                const res = std.process.run(r.gpa, r.io, .{
                    .argv = c.argv,
                    .environ_map = if (child_env) |*m| m else null,
                    .stdout_limit = .limited(4 * 1024 * 1024),
                    .stderr_limit = .limited(4 * 1024 * 1024),
                }) catch |err| {
                    r.lock();
                    defer r.unlock();
                    const msg = std.fmt.bufPrint(&r.log_buf, "Failed to launch {s}: {s}\n", .{ c.argv[0], @errorName(err) }) catch "";
                    r.log_len = msg.len;
                    r.status = .failed;
                    r.exit_code = 1;
                    r.pending_detect_notify = r.is_detect;
                    r.generation +|= 1;
                    return;
                };
                defer r.gpa.free(res.stdout);
                defer r.gpa.free(res.stderr);

                r.lock();
                defer r.unlock();
                var written: usize = 0;
                for ([_][]const u8{ res.stdout, res.stderr }) |chunk| {
                    if (chunk.len == 0 or written >= r.log_buf.len) continue;
                    const take = @min(chunk.len, r.log_buf.len - written);
                    @memcpy(r.log_buf[written .. written + take], chunk[0..take]);
                    written += take;
                }
                r.log_len = written;
                switch (res.term) {
                    .exited => |code| {
                        r.exit_code = code;
                        r.status = if (code == 0) .succeeded else .failed;
                    },
                    else => {
                        r.exit_code = 1;
                        r.status = .failed;
                    },
                }
                r.pending_detect_notify = r.is_detect and r.status == .succeeded;
                r.generation +|= 1;
            }
        }.entry, .{ctx});
        return true;
    }
};

/// Build a child environment whose `PATH` includes the executable's own folder
/// (for optional bundled `ffmpeg`) plus standard Homebrew/local prefixes on macOS
/// so double-clicking `OpenSuiko.app` from Finder still finds `ffmpeg`.
pub fn buildChildEnv(
    io: std.Io,
    allocator: std.mem.Allocator,
    base: ?*const std.process.Environ.Map,
) !std.process.Environ.Map {
    return buildChildEnvWithOptions(io, allocator, base, false);
}

pub fn buildChildEnvWithOptions(
    io: std.Io,
    allocator: std.mem.Allocator,
    base: ?*const std.process.Environ.Map,
    allow_modified: bool,
) !std.process.Environ.Map {
    var env = if (base) |b| try b.clone(allocator) else std.process.Environ.Map.init(allocator);
    errdefer env.deinit();
    if (allow_modified) {
        try env.put("OPENSUIKO_ALLOW_MODIFIED", "1");
    } else {
        _ = env.swapRemove("OPENSUIKO_ALLOW_MODIFIED");
    }
    const sep = if (@import("builtin").os.tag == .windows) ";" else ":";
    const cur_path = env.get("PATH") orelse "";
    const exe_dir = std.process.executableDirPathAlloc(io, allocator) catch null;
    defer if (exe_dir) |d| allocator.free(d);

    var parts: std.ArrayList(u8) = .empty;
    defer parts.deinit(allocator);
    if (exe_dir) |d| {
        try parts.appendSlice(allocator, d);
    }
    if (@import("builtin").os.tag == .macos) {
        for ([_][]const u8{ "/opt/homebrew/bin", "/usr/local/bin" }) |extra| {
            if (std.mem.indexOf(u8, cur_path, extra) == null) {
                if (parts.items.len > 0) try parts.appendSlice(allocator, sep);
                try parts.appendSlice(allocator, extra);
            }
        }
    }
    if (cur_path.len > 0) {
        if (parts.items.len > 0) try parts.appendSlice(allocator, sep);
        try parts.appendSlice(allocator, cur_path);
    }
    if (parts.items.len > 0) {
        try env.put("PATH", parts.items);
    }
    return env;
}

pub fn resolveToolPath(io: std.Io, allocator: std.mem.Allocator, exe_name: []const u8) ![]u8 {
    const ext = if (@import("builtin").os.tag == .windows) ".exe" else "";
    const full_name = if (ext.len > 0 and !std.mem.endsWith(u8, exe_name, ext))
        try std.fmt.allocPrint(allocator, "{s}{s}", .{ exe_name, ext })
    else
        try allocator.dupe(u8, exe_name);
    defer allocator.free(full_name);
    if (std.process.executableDirPathAlloc(io, allocator)) |exe_dir| {
        defer allocator.free(exe_dir);
        const sibling = try std.fs.path.join(allocator, &.{ exe_dir, full_name });
        if (std.Io.Dir.cwd().access(io, sibling, .{})) |_| {
            return sibling;
        } else |_| {
            allocator.free(sibling);
        }
    } else |_| {}
    const zig_out = try std.fs.path.join(allocator, &.{ "game/zig-out/bin", full_name });
    if (std.Io.Dir.cwd().access(io, zig_out, .{})) |_| {
        return zig_out;
    } else |_| {
        allocator.free(zig_out);
    }
    return allocator.dupe(u8, full_name);
}

pub fn buildInstallArgv(
    allocator: std.mem.Allocator,
    tool_exe: []const u8,
    src_path: []const u8,
    out_dir: []const u8,
    game_s1: bool,
    is_psp_dual: bool,
    scope: []const u8,
    opening_movie: bool,
) ![][]u8 {
    var list: std.ArrayList([]u8) = .empty;
    errdefer {
        for (list.items) |s| allocator.free(s);
        list.deinit(allocator);
    }
    try list.append(allocator, try allocator.dupe(u8, tool_exe));
    try list.append(allocator, try allocator.dupe(u8, "install"));
    try list.append(allocator, try allocator.dupe(u8, src_path));
    try list.append(allocator, try allocator.dupe(u8, out_dir));
    if (is_psp_dual) {
        try list.append(allocator, try allocator.dupe(u8, "--game"));
        try list.append(allocator, try allocator.dupe(u8, if (game_s1) "s1" else "s2"));
    }
    if (!is_psp_dual or !game_s1) {
        try list.append(allocator, try allocator.dupe(u8, "--scope"));
        try list.append(allocator, try allocator.dupe(u8, scope));
    }
    if (opening_movie) {
        try list.append(allocator, try allocator.dupe(u8, "--opening-movie"));
    }
    return try list.toOwnedSlice(allocator);
}

test "buildChildEnv augments minimal macOS PATH with Homebrew prefixes" {
    var base = std.process.Environ.Map.init(std.testing.allocator);
    defer base.deinit();
    try base.put("PATH", "/usr/bin:/bin");
    var env = try buildChildEnv(std.testing.io, std.testing.allocator, &base);
    defer env.deinit();
    const path = env.get("PATH") orelse return error.MissingPath;
    if (@import("builtin").os.tag == .macos) {
        try std.testing.expect(std.mem.indexOf(u8, path, "/opt/homebrew/bin") != null);
        try std.testing.expect(std.mem.indexOf(u8, path, "/usr/local/bin") != null);
    }
    try std.testing.expectEqual(@as(?[]const u8, null), env.get("OPENSUIKO_ALLOW_MODIFIED"));

    var mod_env = try buildChildEnvWithOptions(std.testing.io, std.testing.allocator, &base, true);
    defer mod_env.deinit();
    try std.testing.expectEqualStrings("1", mod_env.get("OPENSUIKO_ALLOW_MODIFIED").?);

    // Explicitly disabling Mod Mode removes an inherited OPENSUIKO_ALLOW_MODIFIED variable.
    try base.put("OPENSUIKO_ALLOW_MODIFIED", "1");
    var strict_env = try buildChildEnvWithOptions(std.testing.io, std.testing.allocator, &base, false);
    defer strict_env.deinit();
    try std.testing.expectEqual(@as(?[]const u8, null), strict_env.get("OPENSUIKO_ALLOW_MODIFIED"));
    try std.testing.expect(std.mem.indexOf(u8, path, "/usr/bin:/bin") != null);
}

test "buildInstallArgv emits clean CLI arguments for S2 and PSP S1" {
    const argv_s2 = try buildInstallArgv(std.testing.allocator, "suikoden-install", "/disc.bin", "/out", false, false, "all", true);
    defer {
        for (argv_s2) |a| std.testing.allocator.free(a);
        std.testing.allocator.free(argv_s2);
    }
    try std.testing.expectEqual(@as(usize, 7), argv_s2.len);
    try std.testing.expectEqualStrings("install", argv_s2[1]);
    try std.testing.expectEqualStrings("--scope", argv_s2[4]);
    try std.testing.expectEqualStrings("all", argv_s2[5]);
    try std.testing.expectEqualStrings("--opening-movie", argv_s2[6]);

    const argv_psp = try buildInstallArgv(std.testing.allocator, "suikoden-install", "/psp.iso", "/out", true, true, "all", false);
    defer {
        for (argv_psp) |a| std.testing.allocator.free(a);
        std.testing.allocator.free(argv_psp);
    }
    try std.testing.expectEqual(@as(usize, 6), argv_psp.len);
    try std.testing.expectEqualStrings("--game", argv_psp[4]);
    try std.testing.expectEqualStrings("s1", argv_psp[5]);
}
