//! Native OpenSuiko Asset Ripper, Gallery Viewer, and Combat/Duel/War Playground (`suikoden-manager`).
const std = @import("std");
const battle = @import("battle");
const bgr555 = @import("manager_bgr555");
const duel = @import("duel");
const field = @import("field");
const gui = @import("gui.zig");
const journey = @import("journey");
const journey_boot = @import("journey_boot");
const library = @import("manager_library");
const manager_state = @import("manager_state");
const pause = @import("pause_menu");
const playground = @import("manager_playground");
const playground_view = @import("playground_view.zig");
const raylib_app = @import("raylib_app");
const rl = @import("raylib");
const runner = @import("manager_runner");
const shader_plugins = @import("shader_plugins");

const Tab = manager_state.Tab;
const AssetCategory = manager_state.AssetCategory;

const App = struct {
    init_ctx: std.process.Init,
    gpa: std.mem.Allocator,
    io: std.Io,

    tab: Tab = .rip_manage,
    lib_root: []u8,
    lib: ?library.LibraryList = null,
    lib_selected: usize = 0,
    lib_scroll: i32 = 0,

    // Active package state (supports both full Journey/Boot packages and bundle-only PSP S1)
    active_pkg_path: ?[]u8 = null,
    active_pkg_label: [128]u8 = @splat(0),
    active_pkg_label_len: usize = 0,
    pg: ?*playground.Playground = null,
    pg_view: ?playground_view.SandboxRenderer = null,
    asset_index: ?manager_state.AssetIndex = null,
    utf8_font: ?rl.Font = null,

    // Subprocess job runner (detect / install / check-content)
    job: runner.JobRunner,
    last_job_status: runner.JobStatus = .idle,
    pending_install_out: ?[]u8 = null,
    detected: ?library.DetectedSource = null,
    detected_arena: ?std.heap.ArenaAllocator = null,

    // Ripper UI controls
    src_field: gui.TextField = .{},
    out_field: gui.TextField = .{},
    scope_custom_field: gui.TextField = .{},
    focused_input: enum { none, src, out, custom_scope, map_search, sprite_search, audio_search, dlg_search, battle_search } = .none,
    psp_game_s1: bool = false,
    scope_idx: usize = 0, // 0=opening, 1=chapter1, 2=all, 3=custom
    opening_movie: bool = true,
    log_scroll: i32 = 0,
    status_banner: [256]u8 = @splat(0),
    status_banner_len: usize = 0,

    // Map viewer state
    map_search: gui.TextField = .{},
    map_selected: usize = 0,
    map_scroll: i32 = 0,
    map_zoom: f32 = 1.0,
    map_pan_x: f32 = 16.0,
    map_pan_y: f32 = 16.0,
    show_bg: bool = true,
    show_fg: bool = true,
    show_collision: bool = false,
    show_exits: bool = true,
    show_npcs: bool = true,
    selected_npc: ?usize = null,
    cached_atlas_path: ?[]u8 = null,
    cached_atlas_tex: ?rl.Texture2D = null,
    cached_scenery_path: ?[]u8 = null,
    cached_scenery_tex: ?rl.Texture2D = null,

    // Sprite / Animation viewer state
    sprite_cat: AssetCategory = .sheets,
    sprite_search: gui.TextField = .{},
    sprite_list_selected: usize = 0,
    sprite_scroll: i32 = 0,
    clip_sub_idx: usize = 0,
    anim_playing: bool = true,
    anim_speed_idx: usize = 2, // 1.0x
    anim_tick_accum: f32 = 0.0,
    anim_ticks: u32 = 0,
    anim_manual_frame: ?usize = null,
    sprite_zoom: f32 = 2.0,
    sprite_pan_x: f32 = 24.0,
    sprite_pan_y: f32 = 24.0,
    show_grid: bool = false,
    show_anchor: bool = true,
    show_checker: bool = true,
    bgr_width_idx: usize = 0, // 0=Auto, 1..5=presets
    cached_preview_key: ?[]u8 = null,
    cached_preview_tex: ?rl.Texture2D = null,
    cached_preview_is_raw: bool = false,
    cached_preview_bgr_idx: usize = 0,

    // Audio & Text viewer state
    audio_search: gui.TextField = .{},
    audio_selected: usize = 0,
    audio_scroll: i32 = 0,
    active_music: ?rl.Music = null,
    active_music_playing: bool = false,
    audio_volume: f32 = 0.7,
    audio_device_ok: bool = false,
    dlg_search: gui.TextField = .{},
    dlg_selected: usize = 0,
    dlg_scroll: i32 = 0,

    // Playground UI state
    pg_search: gui.TextField = .{},
    pg_scroll: i32 = 0,
    pg_sim_accum: f32 = 0.0,

    // Persistent arenas & generation-cached job snapshot (zero per-frame heap/log churn)
    frame_arena: std.heap.ArenaAllocator,
    job_snap_arena: std.heap.ArenaAllocator,
    cached_job_gen: u64 = std.math.maxInt(u64),
    cached_job_snap: ?runner.Snapshot = null,

    fn initApp(init_ctx: std.process.Init) !App {
        const gpa = init_ctx.gpa;
        const io = init_ctx.io;
        const root = try library.defaultLibraryRoot(io, gpa, init_ctx.environ_map);
        rl.initAudioDevice();
        const audio_ok = rl.isAudioDeviceReady();

        var app: App = .{
            .init_ctx = init_ctx,
            .gpa = gpa,
            .io = io,
            .lib_root = root,
            .job = runner.JobRunner.init(gpa, io, init_ctx.environ_map),
            .audio_device_ok = audio_ok,
            .frame_arena = std.heap.ArenaAllocator.init(gpa),
            .job_snap_arena = std.heap.ArenaAllocator.init(gpa),
        };
        app.out_field.set("s2-custom");
        app.scope_custom_field.set("VA01,VA05");
        app.setStatus("Drop a PS1/PSP/PC/Saturn Suikoden disc or folder anywhere to detect & rip.");
        try app.rescanLibrary();
        if (app.lib) |lib| {
            if (lib.entries.len > 0) {
                // Prefer opening an already installed package cleanly on startup if present.
                app.openPackage(lib.entries[0].path, lib.entries[0].name) catch {};
            }
        }
        return app;
    }

    fn deinitApp(self: *App) void {
        self.unloadAudio();
        self.unloadPreviewTex();
        self.unloadMapTextures();
        if (self.utf8_font) |f| rl.unloadFont(f);
        if (self.pg_view) |*pv| pv.deinit();
        if (self.pg) |pg| pg.deinit();
        if (self.asset_index) |*idx| idx.deinit();
        if (self.active_pkg_path) |p| self.gpa.free(p);
        if (self.pending_install_out) |p| self.gpa.free(p);
        if (self.detected_arena) |*a| a.deinit();
        if (self.lib) |*l| l.deinit();
        self.job.deinit();
        self.job_snap_arena.deinit();
        self.frame_arena.deinit();
        self.gpa.free(self.lib_root);
        if (self.audio_device_ok) rl.closeAudioDevice();
    }

    fn setStatus(self: *App, msg: []const u8) void {
        const n = @min(msg.len, self.status_banner.len);
        @memcpy(self.status_banner[0..n], msg[0..n]);
        self.status_banner_len = n;
    }

    fn rescanLibrary(self: *App) !void {
        if (self.lib) |*old| old.deinit();
        self.lib = try library.scanLibrary(self.io, self.gpa, self.lib_root);
        if (self.lib) |l| {
            if (self.lib_selected >= l.entries.len) self.lib_selected = 0;
        }
    }

    fn unloadAudio(self: *App) void {
        if (self.active_music) |m| {
            rl.stopMusicStream(m);
            rl.unloadMusicStream(m);
            self.active_music = null;
        }
        self.active_music_playing = false;
    }

    fn unloadPreviewTex(self: *App) void {
        if (self.cached_preview_tex) |t| rl.unloadTexture(t);
        self.cached_preview_tex = null;
        if (self.cached_preview_key) |k| self.gpa.free(k);
        self.cached_preview_key = null;
    }

    fn unloadMapTextures(self: *App) void {
        if (self.cached_atlas_tex) |t| rl.unloadTexture(t);
        self.cached_atlas_tex = null;
        if (self.cached_atlas_path) |p| self.gpa.free(p);
        self.cached_atlas_path = null;
        if (self.cached_scenery_tex) |t| rl.unloadTexture(t);
        self.cached_scenery_tex = null;
        if (self.cached_scenery_path) |p| self.gpa.free(p);
        self.cached_scenery_path = null;
    }

    fn openPackage(self: *App, abs_path: []const u8, label: []const u8) !void {
        self.unloadAudio();
        self.unloadPreviewTex();
        self.unloadMapTextures();
        if (self.utf8_font) |f| rl.unloadFont(f);
        self.utf8_font = null;
        if (self.pg_view) |*pv| pv.deinit();
        self.pg_view = null;
        if (self.pg) |pg| pg.deinit();
        self.pg = null;
        if (self.asset_index) |*idx| idx.deinit();
        self.asset_index = null;
        if (self.active_pkg_path) |p| self.gpa.free(p);
        self.active_pkg_path = try self.gpa.dupe(u8, abs_path);
        const ln = @min(label.len, self.active_pkg_label.len);
        @memcpy(self.active_pkg_label[0..ln], label[0..ln]);
        self.active_pkg_label_len = ln;

        if (playground.Playground.init(self.init_ctx, abs_path)) |pg_val| {
            self.pg = pg_val;
            self.pg_view = playground_view.SandboxRenderer.init(self.gpa, self.pg.?) catch null;
            self.asset_index = try manager_state.AssetIndex.scan(self.io, self.gpa, abs_path, &self.pg.?.boot);
        } else |_| {
            // Non-Journey package (e.g. PSP Suikoden I bundle): scan its sheets, portraits, sprites & WAVs!
            self.asset_index = try manager_state.AssetIndex.scan(self.io, self.gpa, abs_path, null);
        }

        self.map_selected = 0;
        self.map_scroll = 0;
        self.selected_npc = null;
        self.sprite_list_selected = 0;
        self.sprite_scroll = 0;
        self.clip_sub_idx = 0;
        self.audio_selected = 0;
        self.audio_scroll = 0;
        self.dlg_selected = 0;
        self.dlg_scroll = 0;
        self.pg_scroll = 0;

        var msg_buf: [256]u8 = undefined;
        const idx = self.asset_index.?;
        const msg = std.fmt.bufPrint(&msg_buf, "Loaded {s}: {d} PNGs, {d} raw, {d} clips, {d} WAVs, {d} dialogues", .{
            label,
            idx.sheets.len,
            idx.raw_textures.len,
            idx.field_clips.len + idx.battle_clips.len,
            idx.audio_tracks.len,
            idx.dialogues.len,
        }) catch "Package loaded.";
        self.setStatus(msg);
    }

    fn scanDrives(self: *App) void {
        const found = library.scanMountedSources(self.io, self.gpa) catch {
            self.setStatus("Could not scan mounted drives.");
            return;
        };
        defer {
            for (found) |p| self.gpa.free(p);
            self.gpa.free(found);
        }
        if (found.len == 0) {
            self.setStatus("No mounted Suikoden discs found in /Volumes. Insert a disc or drop an ISO/BIN.");
            return;
        }
        self.src_field.set(found[0]);
        self.setStatus("Found mounted Suikoden disc — detecting...");
        self.startDetect();
    }

    fn browseSource(self: *App) void {
        const os_tag = @import("builtin").os.tag;
        const argv: []const []const u8 = switch (os_tag) {
            .macos => &.{ "osascript", "-e", "POSIX path of (choose file with prompt \"Select a Suikoden disc image (.bin / .iso)\")" },
            .windows => &.{
                "powershell",
                "-NoProfile",
                "-Command",
                "Add-Type -AssemblyName System.Windows.Forms; $f = New-Object System.Windows.Forms.OpenFileDialog; $f.Filter = 'Disc Images (*.bin;*.iso)|*.bin;*.iso|All Files (*.*)|*.*'; if ($f.ShowDialog() -eq 'OK') { Write-Output $f.FileName }",
            },
            else => &.{ "zenity", "--file-selection", "--title=Select a Suikoden disc image (.bin / .iso)" },
        };
        const res = std.process.run(self.gpa, self.io, .{
            .argv = argv,
            .stdout_limit = .limited(8192),
            .stderr_limit = .limited(4096),
        }) catch {
            self.setStatus("File picker unavailable; drag & drop a disc image onto the window.");
            return;
        };
        defer self.gpa.free(res.stdout);
        defer self.gpa.free(res.stderr);
        if (res.term != .exited or res.term.exited != 0) return;
        const chosen = std.mem.trim(u8, res.stdout, " \t\r\n");
        if (chosen.len == 0) return;
        self.src_field.set(chosen);
        self.startDetect();
    }

    fn startDetect(self: *App) void {
        const src = std.mem.trim(u8, self.src_field.slice(), " \t\r\n");
        if (src.len == 0) {
            self.setStatus("Enter or drop a disc/folder path first.");
            return;
        }
        const tool = runner.resolveToolPath(self.io, self.gpa, "suikoden-install") catch return;
        const argv = self.gpa.alloc([]u8, 3) catch {
            self.gpa.free(tool);
            return;
        };
        argv[0] = tool;
        argv[1] = self.gpa.dupe(u8, "detect") catch return;
        argv[2] = self.gpa.dupe(u8, src) catch return;
        _ = self.job.startOwnedArgv("Detecting source...", argv, true) catch {};
    }

    fn startInstall(self: *App) void {
        const src = std.mem.trim(u8, self.src_field.slice(), " \t\r\n");
        const out_name = std.mem.trim(u8, self.out_field.slice(), " \t\r\n");
        if (src.len == 0 or out_name.len == 0) {
            self.setStatus("Source path and output name are required.");
            return;
        }
        const out_dir = if (std.fs.path.isAbsolute(out_name))
            self.gpa.dupe(u8, out_name) catch return
        else
            std.fs.path.join(self.gpa, &.{ self.lib_root, out_name }) catch return;
        errdefer self.gpa.free(out_dir);
        library.checkProtectedOutPath(out_dir) catch {
            self.gpa.free(out_dir);
            self.setStatus("Blocked: output path is a protected tracked/staging directory.");
            return;
        };

        const scope_str: []const u8 = switch (self.scope_idx) {
            0 => "opening",
            1 => "chapter1",
            2 => "all",
            else => std.mem.trim(u8, self.scope_custom_field.slice(), " \t\r\n"),
        };
        const is_psp = if (self.detected) |d| std.mem.eql(u8, d.kind, "psp_s1_s2") else false;
        const tool = runner.resolveToolPath(self.io, self.gpa, "suikoden-install") catch {
            self.gpa.free(out_dir);
            return;
        };
        defer self.gpa.free(tool);
        const argv = runner.buildInstallArgv(self.gpa, tool, src, out_dir, self.psp_game_s1, is_psp, scope_str, self.opening_movie) catch {
            self.gpa.free(out_dir);
            return;
        };
        if (self.pending_install_out) |old| self.gpa.free(old);
        self.pending_install_out = out_dir;
        _ = self.job.startOwnedArgv("Installing campaign package...", argv, false) catch {};
    }

    fn openShadersFolder(self: *App) void {
        const dir_path = shader_plugins.ensureUserShadersDir(self.io, self.gpa, self.init_ctx.environ_map) orelse {
            self.setStatus("Could not resolve user shaders folder.");
            return;
        };
        defer self.gpa.free(dir_path);
        const os_tag = @import("builtin").os.tag;
        const opener: []const u8 = switch (os_tag) {
            .macos => "open",
            .windows => "explorer.exe",
            else => "xdg-open",
        };
        const argv = self.gpa.alloc([]u8, 2) catch return;
        argv[0] = self.gpa.dupe(u8, opener) catch {
            self.gpa.free(argv);
            return;
        };
        argv[1] = self.gpa.dupe(u8, dir_path) catch {
            self.gpa.free(argv[0]);
            self.gpa.free(argv);
            return;
        };
        _ = self.job.startOwnedArgv("Opening custom shaders folder...", argv, false) catch {};
        self.setStatus("Opened custom shaders folder (drop shader.zon + .fs packs here; F8/F9 in-game).");
    }

    fn chooseLibraryFolder(self: *App) void {
        const os_tag = @import("builtin").os.tag;
        const argv: []const []const u8 = switch (os_tag) {
            .macos => &.{ "osascript", "-e", "POSIX path of (choose folder with prompt \"Choose OpenSuiko Library Folder\")" },
            .windows => &.{
                "powershell",
                "-NoProfile",
                "-Command",
                "Add-Type -AssemblyName System.Windows.Forms; $f = New-Object System.Windows.Forms.FolderBrowserDialog; if ($f.ShowDialog() -eq 'OK') { Write-Output $f.SelectedPath }",
            },
            else => &.{ "zenity", "--file-selection", "--directory", "--title=Choose OpenSuiko Library Folder" },
        };
        const res = std.process.run(self.gpa, self.io, .{
            .argv = argv,
            .stdout_limit = .limited(8192),
            .stderr_limit = .limited(4096),
        }) catch return;
        defer self.gpa.free(res.stdout);
        defer self.gpa.free(res.stderr);
        if (res.term != .exited or res.term.exited != 0) return;
        const chosen = std.mem.trim(u8, res.stdout, " \t\r\n");
        if (chosen.len == 0) return;
        const next_root = self.gpa.dupe(u8, chosen) catch return;
        self.gpa.free(self.lib_root);
        self.lib_root = next_root;
        self.rescanLibrary() catch {};
        self.setStatus("Switched library folder.");
    }

    fn startValidateActive(self: *App) void {
        const pkg = self.active_pkg_path orelse {
            self.setStatus("Load a package first.");
            return;
        };
        const tool = runner.resolveToolPath(self.io, self.gpa, "suikoden-journey") catch return;
        const argv = self.gpa.alloc([]u8, 3) catch {
            self.gpa.free(tool);
            return;
        };
        argv[0] = tool;
        argv[1] = self.gpa.dupe(u8, "--check-content") catch return;
        argv[2] = self.gpa.dupe(u8, pkg) catch return;
        _ = self.job.startOwnedArgv("Validating package (--check-content)...", argv, false) catch {};
    }

    fn startLaunchJourney(self: *App) void {
        const pkg = self.active_pkg_path orelse {
            self.setStatus("Load a package first.");
            return;
        };
        const tool = runner.resolveToolPath(self.io, self.gpa, "suikoden-journey") catch return;
        const argv = self.gpa.alloc([]u8, 2) catch {
            self.gpa.free(tool);
            return;
        };
        argv[0] = tool;
        argv[1] = self.gpa.dupe(u8, pkg) catch return;
        _ = self.job.startOwnedArgv("Running suikoden-journey...", argv, false) catch {};
    }

    fn ensureAtlasTex(self: *App, rel_path: []const u8) ?rl.Texture2D {
        const pkg = self.active_pkg_path orelse return null;
        if (self.cached_atlas_path) |cur| {
            if (std.mem.eql(u8, cur, rel_path)) return self.cached_atlas_tex;
        }
        if (self.cached_atlas_tex) |t| rl.unloadTexture(t);
        self.cached_atlas_tex = null;
        if (self.cached_atlas_path) |p| self.gpa.free(p);
        self.cached_atlas_path = self.gpa.dupe(u8, rel_path) catch null;
        self.cached_atlas_tex = raylib_app.loadPointTexture(self.gpa, pkg, rel_path) catch null;
        return self.cached_atlas_tex;
    }

    fn ensureSceneryTex(self: *App, rel_path: []const u8) ?rl.Texture2D {
        const pkg = self.active_pkg_path orelse return null;
        if (self.cached_scenery_path) |cur| {
            if (std.mem.eql(u8, cur, rel_path)) return self.cached_scenery_tex;
        }
        if (self.cached_scenery_tex) |t| rl.unloadTexture(t);
        self.cached_scenery_tex = null;
        if (self.cached_scenery_path) |p| self.gpa.free(p);
        self.cached_scenery_path = self.gpa.dupe(u8, rel_path) catch null;
        self.cached_scenery_tex = raylib_app.loadPointTexture(self.gpa, pkg, rel_path) catch null;
        return self.cached_scenery_tex;
    }

    fn ensurePreviewTexture(self: *App, asset: manager_state.FileAsset, is_raw: bool) ?rl.Texture2D {
        if (self.cached_preview_key) |cur| {
            if (std.mem.eql(u8, cur, asset.abs_path) and (!is_raw or self.cached_preview_bgr_idx == self.bgr_width_idx)) {
                return self.cached_preview_tex;
            }
        }
        self.unloadPreviewTex();
        self.cached_preview_key = self.gpa.dupe(u8, asset.abs_path) catch null;
        self.cached_preview_is_raw = is_raw;
        self.cached_preview_bgr_idx = self.bgr_width_idx;

        if (!is_raw) {
            const z = self.gpa.dupeSentinel(u8, asset.abs_path, 0) catch return null;
            defer self.gpa.free(z);
            self.cached_preview_tex = raylib_app.loadPointTexturePath(z) catch null;
        } else {
            const raw = std.Io.Dir.cwd().readFileAlloc(self.io, asset.abs_path, self.gpa, .limited(8 * 1024 * 1024)) catch return null;
            defer self.gpa.free(raw);
            var img = bgr555.decodeRgba(self.gpa, raw, manager_state.bgrWidthValue(self.bgr_width_idx), asset.is_psx15_logo) catch return null;
            defer img.deinit(self.gpa);
            const tex = rl.loadTextureFromImage(.{
                .data = img.pixels.ptr,
                .width = @intCast(img.width),
                .height = @intCast(img.height),
                .mipmaps = 1,
                .format = .uncompressed_r8g8b8a8,
            }) catch return null;
            rl.setTextureFilter(tex, .point);
            self.cached_preview_tex = tex;
        }
        return self.cached_preview_tex;
    }

    fn playAudioTrack(self: *App, abs_path: []const u8) void {
        if (!self.audio_device_ok) {
            self.setStatus("Audio device unavailable.");
            return;
        }
        self.unloadAudio();
        const z = self.gpa.dupeSentinel(u8, abs_path, 0) catch return;
        defer self.gpa.free(z);
        var stream = rl.loadMusicStream(z) catch {
            self.setStatus("Could not load WAV stream.");
            return;
        };
        stream.looping = true;
        rl.setMusicVolume(stream, self.audio_volume);
        rl.playMusicStream(stream);
        self.active_music = stream;
        self.active_music_playing = true;
    }

    fn handleDroppedFiles(self: *App) void {
        if (!rl.isFileDropped()) return;
        const dropped = rl.loadDroppedFiles();
        defer rl.unloadDroppedFiles(dropped);
        if (dropped.count > 0) {
            const path = std.mem.span(dropped.paths[0]);
            self.src_field.set(path);
            self.tab = .rip_manage;
            self.startDetect();
        }
    }

    fn updateFrame(self: *App, dt: f32) void {
        self.handleDroppedFiles();
        if (self.active_music) |m| {
            if (self.active_music_playing) rl.updateMusicStream(m);
        }

        // Poll background job transitions only when JobRunner generation advances (zero idle log copying).
        const cur_gen = self.job.currentGeneration();
        if (cur_gen != self.cached_job_gen) {
            _ = self.job_snap_arena.reset(.retain_capacity);
            self.cached_job_snap = self.job.snapshot(self.job_snap_arena.allocator()) catch null;
            self.cached_job_gen = cur_gen;
            if (self.cached_job_snap) |snap| {
                if (snap.completed_detect) {
                    if (self.detected_arena) |*a| a.deinit();
                    var d_arena = std.heap.ArenaAllocator.init(self.gpa);
                    if (library.parseDetectZon(d_arena.allocator(), snap.output)) |det| {
                        self.detected = det;
                        self.detected_arena = d_arena;
                        var out_buf: [64]u8 = undefined;
                        const s_tag = switch (self.scope_idx) {
                            0 => "opening",
                            1 => "chapter1",
                            2 => "all",
                            else => "custom",
                        };
                        const suggested = std.fmt.bufPrint(&out_buf, "{s}-{s}", .{ det.release, s_tag }) catch det.release;
                        self.out_field.set(suggested);
                        self.setStatus("Detected source cleanly.");
                    } else {
                        d_arena.deinit();
                    }
                } else if (self.last_job_status == .running and snap.status != .running) {
                    if (snap.status == .succeeded) {
                        self.rescanLibrary() catch {};
                        if (self.pending_install_out) |installed_path| {
                            defer {
                                self.gpa.free(installed_path);
                                self.pending_install_out = null;
                            }
                            const pkg_name = std.fs.path.basename(installed_path);
                            self.openPackage(installed_path, pkg_name) catch {};
                            if (self.lib) |lib| {
                                for (lib.entries, 0..) |entry, idx| {
                                    if (std.mem.eql(u8, entry.name, pkg_name)) {
                                        self.lib_selected = idx;
                                        break;
                                    }
                                }
                            }
                            self.setStatus("Rip complete -- ready to Play Game!");
                        } else {
                            self.setStatus("Job completed successfully.");
                        }
                    } else {
                        if (self.pending_install_out) |p| {
                            self.gpa.free(p);
                            self.pending_install_out = null;
                        }
                        self.setStatus("Job exited with errors -- check log.");
                    }
                }
                self.last_job_status = snap.status;
            }
        }

        // Typing into focused text field
        switch (self.focused_input) {
            .src => _ = self.src_field.pollTyping(),
            .out => _ = self.out_field.pollTyping(),
            .custom_scope => _ = self.scope_custom_field.pollTyping(),
            .map_search => {
                if (self.map_search.pollTyping()) self.map_scroll = 0;
            },
            .sprite_search => {
                if (self.sprite_search.pollTyping()) self.sprite_scroll = 0;
            },
            .audio_search => {
                if (self.audio_search.pollTyping()) self.audio_scroll = 0;
            },
            .dlg_search => {
                if (self.dlg_search.pollTyping()) self.dlg_scroll = 0;
            },
            .battle_search => {
                if (self.pg_search.pollTyping()) self.pg_scroll = 0;
            },
            .none => {},
        }

        // Animation clock
        if (self.anim_playing and self.tab == .sprites) {
            self.anim_tick_accum += dt * 60.0 * manager_state.speed_multipliers[self.anim_speed_idx];
            while (self.anim_tick_accum >= 1.0) : (self.anim_tick_accum -= 1.0) {
                self.anim_ticks +%= 1;
            }
        }

        // Combat Playground simulation clock & keyboard control (only when no text input is focused)
        if (self.tab == .playground) {
            if (self.pg) |pg| {
                const keys_active = self.focused_input == .none;
                var menu_in: pause.Input = .{};
                var combat_in: battle.Input = .{};
                if (keys_active) {
                    combat_in.up = raylib_app.anyKeyPressed(.up, .w);
                    combat_in.down = raylib_app.anyKeyPressed(.down, .s);
                    combat_in.left = raylib_app.anyKeyPressed(.left, .a);
                    combat_in.right = raylib_app.anyKeyPressed(.right, .d);
                    combat_in.confirm = raylib_app.anyKeyPressed(.z, .enter);
                    combat_in.cancel = raylib_app.anyKeyPressed(.x, .escape);
                    menu_in.left = combat_in.left;
                    menu_in.right = combat_in.right;
                    if (combat_in.up) menu_in.field.menu_direction = .up;
                    if (combat_in.down) menu_in.field.menu_direction = .down;
                    menu_in.field.action = combat_in.confirm;
                    menu_in.field.cancel = combat_in.cancel;
                }
                if (!pg.paused and pg.state.mode != .field) {
                    self.pg_sim_accum += dt * 60.0 * manager_state.speed_multipliers[pg.speed_idx];
                    if (self.pg_sim_accum < 1.0 and (combat_in.up or combat_in.down or combat_in.left or combat_in.right or combat_in.confirm or combat_in.cancel)) {
                        pg.tickStep(1, menu_in, combat_in) catch {};
                    }
                    while (self.pg_sim_accum >= 1.0) : (self.pg_sim_accum -= 1.0) {
                        pg.tickStep(1, menu_in, combat_in) catch break;
                    }
                }
            }
        }
    }

    fn drawUI(self: *App) void {
        _ = self.frame_arena.reset(.retain_capacity);
        const w = rl.getScreenWidth();
        const h = rl.getScreenHeight();

        // Top navigation bar
        gui.panel(.{ .x = 0, .y = 0, .w = w, .h = 46 }, gui.panel_bg);
        const tabs = [_]Tab{ .rip_manage, .maps, .sprites, .audio_text, .playground };
        var tx: i32 = 10;
        for (tabs) |t| {
            const bw: i32 = 152;
            if (gui.toggleButton(.{ .x = tx, .y = 8, .w = bw, .h = 30 }, t.label(), self.tab == t)) {
                self.tab = t;
                self.focused_input = .none;
            }
            tx += bw + 6;
        }

        // Top-right active package + shaders + validate + launch buttons
        if (gui.button(.{ .x = w - 318, .y = 8, .w = 90, .h = 30 }, "Shaders", true)) {
            self.openShadersFolder();
        }
        if (gui.button(.{ .x = w - 220, .y = 8, .w = 100, .h = 30 }, "Validate", self.active_pkg_path != null)) {
            self.startValidateActive();
        }
        if (gui.button(.{ .x = w - 112, .y = 8, .w = 102, .h = 30 }, "Play Game", self.pg != null)) {
            self.startLaunchJourney();
        }
        const pkg_lbl = if (self.active_pkg_label_len > 0) self.active_pkg_label[0..self.active_pkg_label_len] else "None";
        gui.fmtDraw("Pkg: {s}", .{pkg_lbl}, tx + 8, 16, 14, gui.accent_col);

        // Main workspace bounds
        const body = gui.Rect{ .x = 8, .y = 54, .w = w - 16, .h = h - 84 };
        switch (self.tab) {
            .rip_manage => self.drawRipManageTab(body),
            .maps => self.drawMapsTab(body),
            .sprites => self.drawSpritesTab(body),
            .audio_text => self.drawAudioTextTab(body),
            .playground => self.drawPlaygroundTab(body),
        }

        // Bottom status strip
        gui.panel(.{ .x = 0, .y = h - 24, .w = w, .h = 24 }, gui.panel_bg);
        gui.drawTextSlice(self.status_banner[0..self.status_banner_len], 10, h - 19, 13, .light_gray);
    }

    fn drawRipManageTab(self: *App, area: gui.Rect) void {
        const left_w: i32 = 340;
        const left = gui.Rect{ .x = area.x, .y = area.y, .w = left_w, .h = area.h };
        const right = gui.Rect{ .x = area.x + left_w + 8, .y = area.y, .w = area.w - left_w - 8, .h = area.h };

        // Left: Package Library
        gui.panel(left, gui.panel_bg);
        gui.drawTextSlice("Installed Library", left.x + 10, left.y + 10, 16, gui.accent_col);
        if (gui.button(.{ .x = left.x + left_w - 178, .y = left.y + 6, .w = 78, .h = 26 }, "Folder...", true)) {
            self.chooseLibraryFolder();
        }
        if (gui.button(.{ .x = left.x + left_w - 94, .y = left.y + 6, .w = 84, .h = 26 }, "Refresh", true)) {
            self.rescanLibrary() catch {};
        }
        gui.drawTextSlice(self.lib_root, left.x + 10, left.y + 34, 12, .light_gray);

        const row_h: i32 = 44;
        const list_top = left.y + 54;
        const vis_rows: usize = @intCast(@max(@as(i32, 1), @divTrunc(left.h - 64, row_h)));
        if (self.lib) |lib| {
            const mp = rl.getMousePosition();
            if (left.contains(mp.x, mp.y)) {
                const wheel = rl.getMouseWheelMove();
                if (wheel != 0) self.lib_scroll -= @intFromFloat(wheel * 2.0);
            }
            gui.clampScroll(&self.lib_scroll, vis_rows, lib.entries.len);
            const start: usize = @intCast(self.lib_scroll);
            const end = @min(lib.entries.len, start + vis_rows);
            for (lib.entries[start..end], start..) |entry, idx| {
                const ry = list_top + @as(i32, @intCast(idx - start)) * row_h;
                const r = gui.Rect{ .x = left.x + 8, .y = ry, .w = left_w - 16, .h = row_h - 4 };
                const active = self.lib_selected == idx;
                gui.panel(r, if (active) gui.btn_active else gui.panel_alt);
                gui.drawTextSlice(entry.name, r.x + 8, r.y + 5, 14, if (active) gui.accent_col else .ray_white);
                gui.fmtDraw("{s} | {s} | {s}", .{ entry.kind.label(), entry.release, entry.disc_id }, r.x + 8, r.y + 23, 11, .light_gray);
                if (gui.button(.{ .x = r.x + r.w - 60, .y = r.y + 8, .w = 52, .h = 24 }, "Open", true)) {
                    self.lib_selected = idx;
                    self.openPackage(entry.path, entry.name) catch self.setStatus("Failed to open package.");
                } else if (r.contains(mp.x, mp.y) and rl.isMouseButtonPressed(.left)) {
                    self.lib_selected = idx;
                }
            }
            if (lib.entries.len == 0) {
                gui.drawTextSlice("No packages found in scratch root.", left.x + 12, list_top + 12, 13, .gray);
            }
        }

        // Right top: Source Ripper & Compiler
        const top_h: i32 = 270;
        const form = gui.Rect{ .x = right.x, .y = right.y, .w = right.w, .h = top_h };
        gui.panel(form, gui.panel_bg);
        gui.drawTextSlice("Disc / Folder Auto-Detector & Asset Ripper (Drag & Drop supported)", form.x + 12, form.y + 10, 16, gui.accent_col);

        if (gui.textBox(.{ .x = form.x + 12, .y = form.y + 52, .w = form.w - 322, .h = 28 }, "Source Disc Image (.bin / .iso) or PC Directory", &self.src_field, self.focused_input == .src)) {
            self.focused_input = .src;
        }
        if (gui.button(.{ .x = form.x + form.w - 302, .y = form.y + 52, .w = 96, .h = 28 }, "Scan Drives", self.last_job_status != .running)) {
            self.scanDrives();
        }
        if (gui.button(.{ .x = form.x + form.w - 200, .y = form.y + 52, .w = 84, .h = 28 }, "Browse...", self.last_job_status != .running)) {
            self.browseSource();
        }
        if (gui.button(.{ .x = form.x + form.w - 110, .y = form.y + 52, .w = 98, .h = 28 }, "Detect", self.last_job_status != .running)) {
            self.startDetect();
        }

        // Detection pill
        if (self.detected) |d| {
            gui.panel(.{ .x = form.x + 12, .y = form.y + 88, .w = form.w - 24, .h = 30 }, gui.panel_alt);
            gui.fmtDraw("Detected: {s} | Platform: {s} | Release: {s} | Disc: {s}", .{ d.kind, d.platform, d.release, d.disc_id }, form.x + 20, form.y + 96, 13, gui.green_badge);
        } else {
            gui.panel(.{ .x = form.x + 12, .y = form.y + 88, .w = form.w - 24, .h = 30 }, gui.panel_alt);
            gui.drawTextSlice("No source detected yet. Drop a file/folder anywhere on this window.", form.x + 20, form.y + 96, 13, .light_gray);
        }

        if (gui.textBox(.{ .x = form.x + 12, .y = form.y + 144, .w = 280, .h = 28 }, "Output Folder Name (under library root)", &self.out_field, self.focused_input == .out)) {
            self.focused_input = .out;
        }

        // Scope buttons
        gui.drawTextSlice("Export Scope:", form.x + 312, form.y + 126, 13, .light_gray);
        const scopes = [_][]const u8{ "Opening", "Chapter 1", "Full Game", "Custom" };
        for (scopes, 0..) |slbl, si| {
            const bx = form.x + 312 + @as(i32, @intCast(si)) * 96;
            if (gui.toggleButton(.{ .x = bx, .y = form.y + 144, .w = 90, .h = 28 }, slbl, self.scope_idx == si)) {
                self.scope_idx = si;
            }
        }
        if (self.scope_idx == 3) {
            if (gui.textBox(.{ .x = form.x + 704, .y = form.y + 144, .w = @max(120, form.w - 716), .h = 28 }, "Custom Area IDs", &self.scope_custom_field, self.focused_input == .custom_scope)) {
                self.focused_input = .custom_scope;
            }
        }

        // Options & Rip trigger
        _ = gui.checkbox(form.x + 12, form.y + 188, 250, "Include Opening & Cutscene Movies", &self.opening_movie);
        if (gui.toggleButton(.{ .x = form.x + 200, .y = form.y + 186, .w = 180, .h = 26 }, if (self.psp_game_s1) "PSP Game: Suikoden I" else "PSP Game: Suikoden II", self.psp_game_s1)) {
            self.psp_game_s1 = !self.psp_game_s1;
        }
        const can_rip = self.last_job_status != .running;
        if (gui.button(.{ .x = form.x + 12, .y = form.y + 224, .w = 220, .h = 34 }, if (can_rip) "Rip & Compile Package" else "Running Job...", can_rip)) {
            self.startInstall();
        }
        gui.fmtDraw("Status: {s}", .{@tagName(self.last_job_status)}, form.x + 250, form.y + 234, 14, switch (self.last_job_status) {
            .idle => .light_gray,
            .running => gui.accent_col,
            .succeeded => gui.green_badge,
            .failed => gui.red_badge,
        });

        // Right bottom: Live job log
        const log_r = gui.Rect{ .x = right.x, .y = right.y + top_h + 8, .w = right.w, .h = right.h - top_h - 8 };
        gui.panel(log_r, .{ .r = 12, .g = 15, .b = 22, .a = 255 });
        gui.drawTextSlice("Compiler / Validation Output Log", log_r.x + 10, log_r.y + 8, 14, gui.accent_col);
        if (self.cached_job_snap) |snap| {
            var line_y = log_r.y + 32;
            var it = std.mem.splitScalar(u8, snap.output, '\n');
            while (it.next()) |line| {
                if (line_y + 16 >= log_r.y + log_r.h) break;
                if (line.len > 0) gui.drawTextSlice(line, log_r.x + 12, line_y, 12, .ray_white);
                line_y += 15;
            }
        }
    }

    fn drawMapsTab(self: *App, area: gui.Rect) void {
        const left_w: i32 = 290;
        const right_w: i32 = 270;
        const left = gui.Rect{ .x = area.x, .y = area.y, .w = left_w, .h = area.h };
        const center = gui.Rect{ .x = area.x + left_w + 8, .y = area.y, .w = @max(200, area.w - left_w - right_w - 16), .h = area.h };
        const right = gui.Rect{ .x = center.x + center.w + 8, .y = area.y, .w = right_w, .h = area.h };

        gui.panel(left, gui.panel_bg);
        if (gui.textBox(.{ .x = left.x + 8, .y = left.y + 24, .w = left_w - 16, .h = 26 }, "Filter Rooms", &self.map_search, self.focused_input == .map_search)) {
            self.focused_input = .map_search;
        }

        const pg = self.pg orelse {
            gui.panel(center, gui.panel_bg);
            gui.drawTextSlice("Open a compiled Journey package (or inspect PNGs in Tab 3 for PSP S1).", center.x + 20, center.y + 24, 15, .light_gray);
            gui.panel(right, gui.panel_bg);
            return;
        };
        const rooms = pg.boot.bundle.package.rooms;

        // Collect matching room indices
        const frame_alloc = self.frame_arena.allocator();
        var matches: std.ArrayList(usize) = .empty;
        const needle = self.map_search.slice();
        for (rooms, 0..) |rm, ri| {
            if (manager_state.matchesFilter(rm.id, needle) or manager_state.matchesFilter(rm.title, needle)) {
                matches.append(frame_alloc, ri) catch break;
            }
        }

        const row_h: i32 = 24;
        const list_top = left.y + 58;
        const vis_rows: usize = @intCast(@max(@as(i32, 1), @divTrunc(left.h - 66, row_h)));
        const mp = rl.getMousePosition();
        if (left.contains(mp.x, mp.y)) {
            const wv = rl.getMouseWheelMove();
            if (wv != 0) self.map_scroll -= @intFromFloat(wv * 3.0);
        }
        gui.clampScroll(&self.map_scroll, vis_rows, matches.items.len);
        const start: usize = @intCast(self.map_scroll);
        const end = @min(matches.items.len, start + vis_rows);
        for (matches.items[start..end], start..) |ri, mi| {
            const rm = rooms[ri];
            const ry = list_top + @as(i32, @intCast(mi - start)) * row_h;
            const r = gui.Rect{ .x = left.x + 6, .y = ry, .w = left_w - 12, .h = row_h - 2 };
            const sel = self.map_selected == ri;
            if (gui.toggleButton(r, rm.id, sel)) {
                self.map_selected = ri;
                self.selected_npc = null;
            }
        }

        // Center viewport: pan & zoom room scenery + overlays
        gui.panel(center, .{ .r = 12, .g = 14, .b = 20, .a = 255 });
        if (self.map_selected >= rooms.len) self.map_selected = 0;
        if (rooms.len > 0) {
            const room = rooms[self.map_selected];
            if (center.contains(mp.x, mp.y)) {
                const wheel = rl.getMouseWheelMove();
                if (wheel != 0) {
                    const factor: f32 = if (wheel > 0) 1.25 else 0.8;
                    self.map_zoom = std.math.clamp(self.map_zoom * factor, 0.25, 8.0);
                }
                if (rl.isMouseButtonDown(.left) or rl.isMouseButtonDown(.middle)) {
                    const delta = rl.getMouseDelta();
                    self.map_pan_x += delta.x;
                    self.map_pan_y += delta.y;
                }
            }

            const atlas_tex = self.ensureAtlasTex("atlas.png");
            const scene_tex = if (room.scenery_atlas) |rel| self.ensureSceneryTex(rel) else atlas_tex;

            rl.beginScissorMode(center.x + 2, center.y + 2, @max(1, center.w - 4), @max(1, center.h - 4));
            const ox: f32 = @as(f32, @floatFromInt(center.x)) + self.map_pan_x;
            const oy: f32 = @as(f32, @floatFromInt(center.y)) + self.map_pan_y;
            const rw_f: f32 = @as(f32, @floatFromInt(@max(@as(i32, 16), room.width))) * self.map_zoom;
            const rh_f: f32 = @as(f32, @floatFromInt(@max(@as(i32, 16), room.height))) * self.map_zoom;
            rl.drawRectangleLinesEx(.{ .x = ox, .y = oy, .width = rw_f, .height = rh_f }, 1.0, gui.border_col);

            if (scene_tex) |tex| {
                for (room.draws) |d| {
                    const is_fg = d.depth > 16;
                    if (is_fg and !self.show_fg) continue;
                    if (!is_fg and !self.show_bg) continue;
                    const sampled = d.sample(self.anim_ticks);
                    rl.drawTexturePro(
                        tex,
                        .{ .x = @floatFromInt(sampled.rect.x), .y = @floatFromInt(sampled.rect.y), .width = @floatFromInt(sampled.rect.w), .height = @floatFromInt(sampled.rect.h) },
                        .{ .x = ox + @as(f32, @floatFromInt(sampled.x)) * self.map_zoom, .y = oy + @as(f32, @floatFromInt(sampled.y)) * self.map_zoom, .width = @as(f32, @floatFromInt(sampled.rect.w)) * self.map_zoom, .height = @as(f32, @floatFromInt(sampled.rect.h)) * self.map_zoom },
                        .{ .x = 0, .y = 0 },
                        0,
                        .white,
                    );
                }
            }

            // Collision Grid (16px cells)
            if (self.show_collision) {
                var py: i32 = 0;
                while (py < room.height) : (py += 16) {
                    var px: i32 = 0;
                    while (px < room.width) : (px += 16) {
                        const sx = ox + @as(f32, @floatFromInt(px)) * self.map_zoom;
                        const sy = oy + @as(f32, @floatFromInt(py)) * self.map_zoom;
                        const ok = room.canStand(px, py);
                        if (!ok) {
                            rl.drawRectangle(@intFromFloat(sx), @intFromFloat(sy), @max(1, @as(i32, @intFromFloat(16.0 * self.map_zoom))), @max(1, @as(i32, @intFromFloat(16.0 * self.map_zoom))), .{ .r = 220, .g = 50, .b = 50, .a = 95 });
                        }
                    }
                }
            }

            // Exits (clickable to warp!)
            if (self.show_exits) {
                for (room.exits) |ex| {
                    const er = rl.Rectangle{
                        .x = ox + @as(f32, @floatFromInt(ex.x)) * self.map_zoom,
                        .y = oy + @as(f32, @floatFromInt(ex.y)) * self.map_zoom,
                        .width = @max(8.0, @as(f32, @floatFromInt(ex.w)) * self.map_zoom),
                        .height = @max(8.0, @as(f32, @floatFromInt(ex.h)) * self.map_zoom),
                    };
                    rl.drawRectangleRec(er, .{ .r = 40, .g = 190, .b = 230, .a = 80 });
                    rl.drawRectangleLinesEx(er, 1.5, .sky_blue);
                    if (rl.checkCollisionPointRec(mp, er) and rl.isMouseButtonPressed(.left)) {
                        if (pg.boot.bundle.package.roomIndex(ex.room)) |dest_idx| {
                            self.map_selected = dest_idx;
                            self.selected_npc = null;
                        }
                    }
                }
            }

            // NPCs
            if (self.show_npcs) {
                for (room.npcs, 0..) |npc, ni| {
                    if (atlas_tex) |tex| {
                        if (npc.sprite) |f| {
                            rl.drawTexturePro(
                                tex,
                                .{ .x = @floatFromInt(f.rect.x), .y = @floatFromInt(f.rect.y), .width = @floatFromInt(f.rect.w), .height = @floatFromInt(f.rect.h) },
                                .{ .x = ox + @as(f32, @floatFromInt(npc.x - f.anchor_x)) * self.map_zoom, .y = oy + @as(f32, @floatFromInt(npc.y - f.anchor_y)) * self.map_zoom, .width = @as(f32, @floatFromInt(f.rect.w)) * self.map_zoom, .height = @as(f32, @floatFromInt(f.rect.h)) * self.map_zoom },
                                .{ .x = 0, .y = 0 },
                                0,
                                .white,
                            );
                        }
                    }
                    const nr = rl.Rectangle{
                        .x = ox + @as(f32, @floatFromInt(npc.x)) * self.map_zoom - 6,
                        .y = oy + @as(f32, @floatFromInt(npc.y)) * self.map_zoom - 6,
                        .width = 12,
                        .height = 12,
                    };
                    const is_sel = if (self.selected_npc) |sn| sn == ni else false;
                    rl.drawRectangleLinesEx(nr, if (is_sel) 2.5 else 1.5, if (is_sel) gui.accent_col else .gold);
                    if (rl.checkCollisionPointRec(mp, nr) and rl.isMouseButtonPressed(.left)) {
                        self.selected_npc = ni;
                    }
                }
            }
            rl.endScissorMode();

            // Right Inspector
            gui.panel(right, gui.panel_bg);
            gui.drawTextSlice(room.id, right.x + 12, right.y + 10, 16, gui.accent_col);
            gui.drawTextSlice(room.title, right.x + 12, right.y + 30, 13, .ray_white);
            gui.fmtDraw("Size: {d}x{d} | Draws: {d}", .{ room.width, room.height, room.draws.len }, right.x + 12, right.y + 52, 12, .light_gray);
            gui.fmtDraw("Exits: {d} | NPCs: {d}", .{ room.exits.len, room.npcs.len }, right.x + 12, right.y + 68, 12, .light_gray);

            // Zoom presets
            const zooms = [_]f32{ 0.5, 1.0, 2.0, 4.0 };
            const zlbls = [_][]const u8{ "0.5x", "1x", "2x", "4x" };
            for (zooms, zlbls, 0..) |zv, zlbl, zi| {
                if (gui.toggleButton(.{ .x = right.x + 12 + @as(i32, @intCast(zi)) * 62, .y = right.y + 94, .w = 56, .h = 24 }, zlbl, @abs(self.map_zoom - zv) < 0.05)) {
                    self.map_zoom = zv;
                }
            }
            if (gui.button(.{ .x = right.x + 12, .y = right.y + 124, .w = right_w - 24, .h = 24 }, "Reset Camera", true)) {
                self.map_zoom = 1.0;
                self.map_pan_x = 16;
                self.map_pan_y = 16;
            }

            _ = gui.checkbox(right.x + 12, right.y + 162, right_w - 24, "Background Layer", &self.show_bg);
            _ = gui.checkbox(right.x + 12, right.y + 188, right_w - 24, "Foreground / Canopy", &self.show_fg);
            _ = gui.checkbox(right.x + 12, right.y + 214, right_w - 24, "Collision Grid (Blocked)", &self.show_collision);
            _ = gui.checkbox(right.x + 12, right.y + 240, right_w - 24, "Exits (Click to Jump)", &self.show_exits);
            _ = gui.checkbox(right.x + 12, right.y + 266, right_w - 24, "NPCs & Props", &self.show_npcs);

            if (self.selected_npc) |ni| if (ni < room.npcs.len) {
                const npc = room.npcs[ni];
                gui.panel(.{ .x = right.x + 10, .y = right.y + 302, .w = right_w - 20, .h = 150 }, gui.panel_alt);
                gui.drawTextSlice("Selected NPC", right.x + 18, right.y + 310, 14, gui.accent_col);
                gui.drawTextSlice(npc.id, right.x + 18, right.y + 332, 13, .ray_white);
                gui.drawTextSlice(npc.name, right.x + 18, right.y + 350, 12, .light_gray);
                gui.fmtDraw("Pos: ({d}, {d}) | Pages: {d}", .{ npc.x, npc.y, npc.pages.len }, right.x + 18, right.y + 370, 12, .light_gray);
                if (npc.pages.len > 0) gui.drawTextSlice(npc.pages[0], right.x + 18, right.y + 392, 11, .ray_white);
            };
        }
    }

    fn drawSpritesTab(self: *App, area: gui.Rect) void {
        const left_w: i32 = 290;
        const right_w: i32 = 290;
        const left = gui.Rect{ .x = area.x, .y = area.y, .w = left_w, .h = area.h };
        const center = gui.Rect{ .x = area.x + left_w + 8, .y = area.y, .w = @max(200, area.w - left_w - right_w - 16), .h = area.h };
        const right = gui.Rect{ .x = center.x + center.w + 8, .y = area.y, .w = right_w, .h = area.h };

        gui.panel(left, gui.panel_bg);
        const cats = [_]AssetCategory{ .sheets, .raw_bgr555, .field_clips, .battle_clips, .portraits };
        for (cats, 0..) |c, ci| {
            const col = @mod(ci, 2);
            const row = ci / 2;
            const br = gui.Rect{ .x = left.x + 8 + @as(i32, @intCast(col)) * 138, .y = left.y + 8 + @as(i32, @intCast(row)) * 28, .w = 132, .h = 24 };
            if (gui.toggleButton(br, c.label(), self.sprite_cat == c)) {
                self.sprite_cat = c;
                self.sprite_list_selected = 0;
                self.sprite_scroll = 0;
                self.clip_sub_idx = 0;
                self.anim_manual_frame = null;
            }
        }
        if (gui.textBox(.{ .x = left.x + 8, .y = left.y + 114, .w = left_w - 16, .h = 26 }, "Filter Assets", &self.sprite_search, self.focused_input == .sprite_search)) {
            self.focused_input = .sprite_search;
        }

        const idx = self.asset_index orelse {
            gui.panel(center, gui.panel_bg);
            gui.drawTextSlice("Open any package in Rip & Manage first.", center.x + 20, center.y + 24, 15, .light_gray);
            gui.panel(right, gui.panel_bg);
            return;
        };

        const frame_alloc = self.frame_arena.allocator();
        var match_idx: std.ArrayList(usize) = .empty;
        const needle = self.sprite_search.slice();

        const total_in_cat: usize = switch (self.sprite_cat) {
            .sheets => idx.sheets.len,
            .raw_bgr555 => idx.raw_textures.len,
            .field_clips => idx.field_groups.len,
            .battle_clips => idx.battle_groups.len,
            .portraits => idx.portraits.len,
        };
        for (0..total_in_cat) |i| {
            const lbl: []const u8 = switch (self.sprite_cat) {
                .sheets => idx.sheets[i].label,
                .raw_bgr555 => idx.raw_textures[i].label,
                .field_clips => idx.field_groups[i].label,
                .battle_clips => idx.battle_groups[i].label,
                .portraits => idx.portraits[i].label,
            };
            if (manager_state.matchesFilter(lbl, needle)) match_idx.append(frame_alloc, i) catch break;
        }

        const row_h: i32 = 24;
        const list_top = left.y + 148;
        const vis_rows: usize = @intCast(@max(@as(i32, 1), @divTrunc(left.h - 156, row_h)));
        const mp = rl.getMousePosition();
        if (left.contains(mp.x, mp.y)) {
            const wv = rl.getMouseWheelMove();
            if (wv != 0) self.sprite_scroll -= @intFromFloat(wv * 3.0);
        }
        gui.clampScroll(&self.sprite_scroll, vis_rows, match_idx.items.len);
        const start: usize = @intCast(self.sprite_scroll);
        const end = @min(match_idx.items.len, start + vis_rows);
        for (match_idx.items[start..end], start..) |raw_i, mi| {
            const lbl: []const u8 = switch (self.sprite_cat) {
                .sheets => idx.sheets[raw_i].label,
                .raw_bgr555 => idx.raw_textures[raw_i].label,
                .field_clips => idx.field_groups[raw_i].label,
                .battle_clips => idx.battle_groups[raw_i].label,
                .portraits => idx.portraits[raw_i].label,
            };
            const ry = list_top + @as(i32, @intCast(mi - start)) * row_h;
            if (gui.toggleButton(.{ .x = left.x + 6, .y = ry, .w = left_w - 12, .h = row_h - 2 }, lbl, self.sprite_list_selected == raw_i)) {
                self.sprite_list_selected = raw_i;
                self.clip_sub_idx = 0;
                self.anim_manual_frame = null;
            }
        }

        // Center viewport
        gui.panel(center, .{ .r = 14, .g = 16, .b = 22, .a = 255 });
        if (self.show_checker) gui.drawCheckerboard(.{ .x = center.x + 2, .y = center.y + 2, .w = center.w - 4, .h = center.h - 4 });

        if (center.contains(mp.x, mp.y)) {
            const wheel = rl.getMouseWheelMove();
            if (wheel != 0) self.sprite_zoom = std.math.clamp(self.sprite_zoom * (if (wheel > 0) @as(f32, 1.25) else @as(f32, 0.8)), 0.5, 16.0);
            if (rl.isMouseButtonDown(.left) or rl.isMouseButtonDown(.middle)) {
                const delta = rl.getMouseDelta();
                self.sprite_pan_x += delta.x;
                self.sprite_pan_y += delta.y;
            }
        }

        // Right inspector panel
        gui.panel(right, gui.panel_bg);
        gui.drawTextSlice("Inspector & Animation", right.x + 12, right.y + 10, 16, gui.accent_col);
        _ = gui.checkbox(right.x + 12, right.y + 38, 128, "Checkerboard", &self.show_checker);
        _ = gui.checkbox(right.x + 146, right.y + 38, 128, "Grid", &self.show_grid);
        _ = gui.checkbox(right.x + 12, right.y + 64, 128, "Origin/Anchor", &self.show_anchor);

        const ox: f32 = @as(f32, @floatFromInt(center.x)) + self.sprite_pan_x;
        const oy: f32 = @as(f32, @floatFromInt(center.y)) + self.sprite_pan_y;

        if (self.sprite_cat == .sheets or self.sprite_cat == .raw_bgr555) {
            const is_raw = self.sprite_cat == .raw_bgr555;
            const list = if (is_raw) idx.raw_textures else idx.sheets;
            if (list.len > 0) {
                const sel = @min(self.sprite_list_selected, list.len - 1);
                const asset = list[sel];
                if (self.ensurePreviewTexture(asset, is_raw)) |tex| {
                    rl.beginScissorMode(center.x + 2, center.y + 2, @max(1, center.w - 4), @max(1, center.h - 4));
                    rl.drawTextureEx(tex, .{ .x = ox, .y = oy }, 0, self.sprite_zoom, .white);
                    if (self.show_grid) {
                        const step: f32 = 16.0 * self.sprite_zoom;
                        var gx: f32 = 0;
                        while (gx <= @as(f32, @floatFromInt(tex.width)) * self.sprite_zoom) : (gx += step) {
                            rl.drawLineV(.{ .x = ox + gx, .y = oy }, .{ .x = ox + gx, .y = oy + @as(f32, @floatFromInt(tex.height)) * self.sprite_zoom }, .{ .r = 255, .g = 255, .b = 255, .a = 45 });
                        }
                    }
                    rl.endScissorMode();
                    gui.drawTextSlice(asset.rel_path, right.x + 12, right.y + 100, 12, .ray_white);
                    gui.fmtDraw("Dimensions: {d} x {d} px", .{ tex.width, tex.height }, right.x + 12, right.y + 120, 13, .light_gray);
                    gui.fmtDraw("Zoom: {d:.2}x", .{self.sprite_zoom}, right.x + 12, right.y + 140, 13, .light_gray);
                }
                if (is_raw) {
                    gui.drawTextSlice("BGR555 Stride Width:", right.x + 12, right.y + 174, 13, gui.accent_col);
                    const wlabels = [_][]const u8{ "Auto", "64", "128", "256", "320", "512" };
                    for (wlabels, 0..) |wl, wi| {
                        const col = @mod(wi, 3);
                        const row = wi / 3;
                        if (gui.toggleButton(.{ .x = right.x + 12 + @as(i32, @intCast(col)) * 88, .y = right.y + 196 + @as(i32, @intCast(row)) * 28, .w = 82, .h = 24 }, wl, self.bgr_width_idx == wi)) {
                            self.bgr_width_idx = wi;
                        }
                    }
                    if (gui.button(.{ .x = right.x + 12, .y = right.y + 270, .w = right_w - 24, .h = 28 }, "Export PNG to scratch/", true)) {
                        self.exportCurrentRawPng(asset);
                    }
                }
            }
        } else if (self.sprite_cat == .portraits) {
            if (idx.portraits.len > 0) {
                const sel = @min(self.sprite_list_selected, idx.portraits.len - 1);
                const p = idx.portraits[sel];
                if (self.ensureAtlasTex(p.atlas_rel)) |tex| {
                    const dw: f32 = @as(f32, @floatFromInt(p.rect.w)) * self.sprite_zoom;
                    const dh: f32 = @as(f32, @floatFromInt(p.rect.h)) * self.sprite_zoom;
                    rl.beginScissorMode(center.x + 2, center.y + 2, @max(1, center.w - 4), @max(1, center.h - 4));
                    rl.drawTexturePro(tex, .{ .x = @floatFromInt(p.rect.x), .y = @floatFromInt(p.rect.y), .width = @floatFromInt(p.rect.w), .height = @floatFromInt(p.rect.h) }, .{ .x = ox, .y = oy, .width = dw, .height = dh }, .{ .x = 0, .y = 0 }, 0, .white);
                    rl.endScissorMode();
                    gui.drawTextSlice(p.label, right.x + 12, right.y + 100, 14, gui.accent_col);
                    gui.fmtDraw("Rect: ({d},{d} {d}x{d})", .{ p.rect.x, p.rect.y, p.rect.w, p.rect.h }, right.x + 12, right.y + 124, 13, .light_gray);
                }
            }
        } else {
            // Field Clips or Battle Clips animation player!
            const groups = if (self.sprite_cat == .field_clips) idx.field_groups else idx.battle_groups;
            const clips = if (self.sprite_cat == .field_clips) idx.field_clips else idx.battle_clips;
            if (groups.len > 0) {
                const gsel = @min(self.sprite_list_selected, groups.len - 1);
                const grp = groups[gsel];
                const gclips = clips[grp.clip_start .. grp.clip_start + grp.clip_count];
                if (gclips.len > 0) {
                    if (self.clip_sub_idx >= gclips.len) self.clip_sub_idx = 0;
                    const clip = gclips[self.clip_sub_idx];
                    const fi: usize = if (self.anim_manual_frame) |mf|
                        mf % @max(@as(usize, 1), clip.frames.len)
                    else
                        manager_state.resolveClipFrame(clip.frames, self.anim_ticks);
                    const fr = clip.frames[fi];

                    if (self.ensureAtlasTex(clip.atlas_rel)) |tex| {
                        const cx_pos: f32 = @as(f32, @floatFromInt(center.x + @divTrunc(center.w, 2)));
                        const cy_pos: f32 = @as(f32, @floatFromInt(center.y + @divTrunc(center.h, 2)));
                        const dx: f32 = cx_pos - @as(f32, @floatFromInt(fr.anchor_x)) * self.sprite_zoom;
                        const dy: f32 = cy_pos - @as(f32, @floatFromInt(fr.anchor_y)) * self.sprite_zoom;
                        const dw: f32 = @as(f32, @floatFromInt(fr.rect.w)) * self.sprite_zoom;
                        const dh: f32 = @as(f32, @floatFromInt(fr.rect.h)) * self.sprite_zoom;

                        rl.beginScissorMode(center.x + 2, center.y + 2, @max(1, center.w - 4), @max(1, center.h - 4));
                        rl.drawTexturePro(tex, .{ .x = @floatFromInt(fr.rect.x), .y = @floatFromInt(fr.rect.y), .width = @floatFromInt(fr.rect.w), .height = @floatFromInt(fr.rect.h) }, .{ .x = dx, .y = dy, .width = dw, .height = dh }, .{ .x = 0, .y = 0 }, 0, .white);
                        if (self.show_grid) rl.drawRectangleLinesEx(.{ .x = dx, .y = dy, .width = dw, .height = dh }, 1.0, .sky_blue);
                        if (self.show_anchor) {
                            rl.drawLineV(.{ .x = cx_pos - 12, .y = cy_pos }, .{ .x = cx_pos + 12, .y = cy_pos }, gui.accent_col);
                            rl.drawLineV(.{ .x = cx_pos, .y = cy_pos - 12 }, .{ .x = cx_pos, .y = cy_pos + 12 }, gui.accent_col);
                        }
                        rl.endScissorMode();
                    }

                    // Right clip & playback buttons
                    gui.drawTextSlice(grp.label, right.x + 12, right.y + 100, 14, gui.accent_col);
                    gui.drawTextSlice("Select Animation / Direction:", right.x + 12, right.y + 124, 12, .light_gray);
                    for (gclips, 0..) |cl, ci| {
                        const row = ci / 2;
                        const col = @mod(ci, 2);
                        if (row >= 5) break;
                        const br = gui.Rect{ .x = right.x + 12 + @as(i32, @intCast(col)) * 134, .y = right.y + 142 + @as(i32, @intCast(row)) * 28, .w = 128, .h = 24 };
                        if (gui.toggleButton(br, cl.clip_label, self.clip_sub_idx == ci)) {
                            self.clip_sub_idx = ci;
                            self.anim_manual_frame = null;
                            self.anim_ticks = 0;
                        }
                    }

                    const ctrl_y = right.y + 292;
                    if (gui.toggleButton(.{ .x = right.x + 12, .y = ctrl_y, .w = 90, .h = 28 }, if (self.anim_playing) "Pause" else "Play", self.anim_playing)) {
                        self.anim_playing = !self.anim_playing;
                        if (self.anim_playing) self.anim_manual_frame = null;
                    }
                    if (gui.button(.{ .x = right.x + 108, .y = ctrl_y, .w = 80, .h = 28 }, "< Prev", true)) {
                        self.anim_playing = false;
                        const n = clip.frames.len;
                        self.anim_manual_frame = (fi + n - 1) % n;
                    }
                    if (gui.button(.{ .x = right.x + 194, .y = ctrl_y, .w = 80, .h = 28 }, "Next >", true)) {
                        self.anim_playing = false;
                        self.anim_manual_frame = (fi + 1) % clip.frames.len;
                    }
                    for (manager_state.speed_labels, 0..) |slbl, si| {
                        if (gui.toggleButton(.{ .x = right.x + 12 + @as(i32, @intCast(si)) * 66, .y = ctrl_y + 36, .w = 60, .h = 24 }, slbl, self.anim_speed_idx == si)) {
                            self.anim_speed_idx = si;
                        }
                    }
                    gui.fmtDraw("Frame {d}/{d} | {d} ticks | Rect ({d},{d} {d}x{d})", .{ fi + 1, clip.frames.len, fr.ticks, fr.rect.x, fr.rect.y, fr.rect.w, fr.rect.h }, right.x + 12, ctrl_y + 74, 12, .light_gray);
                    gui.fmtDraw("Anchor ({d}, {d}) | Zoom {d:.1}x", .{ fr.anchor_x, fr.anchor_y, self.sprite_zoom }, right.x + 12, ctrl_y + 94, 12, .light_gray);
                }
            }
        }
    }

    fn exportCurrentRawPng(self: *App, asset: manager_state.FileAsset) void {
        const raw = std.Io.Dir.cwd().readFileAlloc(self.io, asset.abs_path, self.gpa, .limited(8 * 1024 * 1024)) catch {
            self.setStatus("Export failed: could not read file.");
            return;
        };
        defer self.gpa.free(raw);
        var img = bgr555.decodeRgba(self.gpa, raw, manager_state.bgrWidthValue(self.bgr_width_idx), asset.is_psx15_logo) catch {
            self.setStatus("Export failed: invalid BGR555 buffer.");
            return;
        };
        defer img.deinit(self.gpa);
        const out_path = std.fs.path.joinZ(self.gpa, &.{ self.lib_root, "manager_export.png" }) catch return;
        defer self.gpa.free(out_path);
        const ok = rl.exportImage(.{
            .data = img.pixels.ptr,
            .width = @intCast(img.width),
            .height = @intCast(img.height),
            .mipmaps = 1,
            .format = .uncompressed_r8g8b8a8,
        }, out_path);
        self.setStatus(if (ok) "Exported decoded PNG to kit/work/scratch/manager_export.png" else "Export failed.");
    }

    fn drawAudioTextTab(self: *App, area: gui.Rect) void {
        const half_w: i32 = @divTrunc(area.w - 8, 2);
        const left = gui.Rect{ .x = area.x, .y = area.y, .w = half_w, .h = area.h };
        const right = gui.Rect{ .x = area.x + half_w + 8, .y = area.y, .w = area.w - half_w - 8, .h = area.h };

        const idx = self.asset_index orelse {
            gui.panel(area, gui.panel_bg);
            gui.drawTextSlice("Open a package first to browse BGM/SFX tracks and dialogues.", area.x + 20, area.y + 24, 15, .light_gray);
            return;
        };

        const frame_alloc = self.frame_arena.allocator();

        // Left: Audio Player
        gui.panel(left, gui.panel_bg);
        gui.drawTextSlice("Audio Tracks (.wav)", left.x + 12, left.y + 10, 16, gui.accent_col);
        if (gui.textBox(.{ .x = left.x + 12, .y = left.y + 46, .w = left.w - 24, .h = 26 }, "Filter Audio", &self.audio_search, self.focused_input == .audio_search)) {
            self.focused_input = .audio_search;
        }
        // Transport controls
        const can_play = idx.audio_tracks.len > 0;
        if (gui.button(.{ .x = left.x + 12, .y = left.y + 80, .w = 90, .h = 28 }, "Play", can_play)) {
            const sel = @min(self.audio_selected, idx.audio_tracks.len - 1);
            self.playAudioTrack(idx.audio_tracks[sel].abs_path);
        }
        if (gui.button(.{ .x = left.x + 108, .y = left.y + 80, .w = 90, .h = 28 }, "Stop", self.active_music != null)) {
            self.unloadAudio();
        }
        if (gui.button(.{ .x = left.x + 210, .y = left.y + 80, .w = 34, .h = 28 }, "-", true)) {
            self.audio_volume = @max(0.0, self.audio_volume - 0.1);
            if (self.active_music) |m| rl.setMusicVolume(m, self.audio_volume);
        }
        gui.fmtDraw("Vol {d}%", .{@as(i32, @intFromFloat(self.audio_volume * 100.0))}, left.x + 250, left.y + 87, 13, .ray_white);
        if (gui.button(.{ .x = left.x + 314, .y = left.y + 80, .w = 34, .h = 28 }, "+", true)) {
            self.audio_volume = @min(1.0, self.audio_volume + 0.1);
            if (self.active_music) |m| rl.setMusicVolume(m, self.audio_volume);
        }
        if (self.active_music) |m| {
            const len = rl.getMusicTimeLength(m);
            const played = rl.getMusicTimePlayed(m);
            gui.fmtDraw("{d:.1}s / {d:.1}s", .{ played, len }, left.x + 362, left.y + 87, 13, gui.accent_col);
        }

        var aud_matches: std.ArrayList(usize) = .empty;
        for (idx.audio_tracks, 0..) |tr, ti| {
            if (manager_state.matchesFilter(tr.rel_path, self.audio_search.slice())) aud_matches.append(frame_alloc, ti) catch break;
        }
        const a_top = left.y + 118;
        const a_row_h: i32 = 24;
        const a_vis: usize = @intCast(@max(@as(i32, 1), @divTrunc(left.h - 126, a_row_h)));
        const mp = rl.getMousePosition();
        if (left.contains(mp.x, mp.y)) {
            const wv = rl.getMouseWheelMove();
            if (wv != 0) self.audio_scroll -= @intFromFloat(wv * 3.0);
        }
        gui.clampScroll(&self.audio_scroll, a_vis, aud_matches.items.len);
        const a_start: usize = @intCast(self.audio_scroll);
        const a_end = @min(aud_matches.items.len, a_start + a_vis);
        for (aud_matches.items[a_start..a_end], a_start..) |ti, mi| {
            const ry = a_top + @as(i32, @intCast(mi - a_start)) * a_row_h;
            if (gui.toggleButton(.{ .x = left.x + 10, .y = ry, .w = left.w - 20, .h = a_row_h - 2 }, idx.audio_tracks[ti].rel_path, self.audio_selected == ti)) {
                self.audio_selected = ti;
                self.playAudioTrack(idx.audio_tracks[ti].abs_path);
            }
        }

        // Right: Dialogue & Script Search
        gui.panel(right, gui.panel_bg);
        gui.drawTextSlice("Dialogue & Event Text", right.x + 12, right.y + 10, 16, gui.accent_col);
        if (gui.textBox(.{ .x = right.x + 12, .y = right.y + 46, .w = right.w - 24, .h = 26 }, "Search Dialogue Text or Room ID", &self.dlg_search, self.focused_input == .dlg_search)) {
            self.focused_input = .dlg_search;
        }
        var dlg_matches: std.ArrayList(usize) = .empty;
        const dneedle = self.dlg_search.slice();
        for (idx.dialogues, 0..) |d, di| {
            if (manager_state.matchesFilter(d.text, dneedle) or manager_state.matchesFilter(d.room_id, dneedle)) {
                dlg_matches.append(frame_alloc, di) catch break;
            }
        }
        gui.fmtDraw("Matches: {d} / {d}", .{ dlg_matches.items.len, idx.dialogues.len }, right.x + 12, right.y + 80, 12, .light_gray);

        const d_top = right.y + 102;
        const d_row_h: i32 = 34;
        const preview_h: i32 = 110;
        const d_vis: usize = @intCast(@max(@as(i32, 1), @divTrunc(right.h - 110 - preview_h, d_row_h)));
        if (right.contains(mp.x, mp.y)) {
            const wv = rl.getMouseWheelMove();
            if (wv != 0) self.dlg_scroll -= @intFromFloat(wv * 3.0);
        }
        gui.clampScroll(&self.dlg_scroll, d_vis, dlg_matches.items.len);
        const d_start: usize = @intCast(self.dlg_scroll);
        const d_end = @min(dlg_matches.items.len, d_start + d_vis);
        for (dlg_matches.items[d_start..d_end], d_start..) |di, mi| {
            const entry = idx.dialogues[di];
            const ry = d_top + @as(i32, @intCast(mi - d_start)) * d_row_h;
            const r = gui.Rect{ .x = right.x + 10, .y = ry, .w = right.w - 20, .h = d_row_h - 3 };
            gui.panel(r, if (self.dlg_selected == di) gui.btn_active else gui.panel_alt);
            gui.fmtDraw("[{s} {s}] {s}", .{ entry.room_id, entry.source_label, entry.text }, r.x + 6, r.y + 8, 12, .ray_white);
            if (r.contains(mp.x, mp.y) and rl.isMouseButtonPressed(.left)) self.dlg_selected = di;
        }

        // Full dialogue preview at bottom right
        if (idx.dialogues.len > 0) {
            const sel = @min(self.dlg_selected, idx.dialogues.len - 1);
            const entry = idx.dialogues[sel];
            const prev_r = gui.Rect{ .x = right.x + 10, .y = right.y + right.h - preview_h + 4, .w = right.w - 20, .h = preview_h - 12 };
            gui.panel(prev_r, .{ .r = 12, .g = 15, .b = 22, .a = 255 });
            gui.fmtDraw("Room: {s} | Source: {s}", .{ entry.room_id, entry.source_label }, prev_r.x + 8, prev_r.y + 8, 12, gui.accent_col);
            gui.drawTextSlice(entry.text, prev_r.x + 8, prev_r.y + 28, 13, .ray_white);
        }
    }

    fn drawPlaygroundTab(self: *App, area: gui.Rect) void {
        const left_w: i32 = 300;
        const right_w: i32 = 290;
        const left = gui.Rect{ .x = area.x, .y = area.y, .w = left_w, .h = area.h };
        const center = gui.Rect{ .x = area.x + left_w + 8, .y = area.y, .w = @max(320, area.w - left_w - right_w - 16), .h = area.h };
        const right = gui.Rect{ .x = center.x + center.w + 8, .y = area.y, .w = right_w, .h = area.h };

        const pg = self.pg orelse {
            gui.panel(area, gui.panel_bg);
            gui.drawTextSlice("Open a compiled Journey package first to launch Battles, Duels, or Wars.", area.x + 20, area.y + 24, 15, .light_gray);
            return;
        };

        // Left: Mode & Scenario Picker
        gui.panel(left, gui.panel_bg);
        const modes_list = [_]playground.SandboxMode{ .party_battle, .duel, .war };
        for (modes_list, 0..) |m, mi| {
            if (gui.toggleButton(.{ .x = left.x + 8 + @as(i32, @intCast(mi)) * 95, .y = left.y + 8, .w = 90, .h = 28 }, m.label(), pg.active_mode == m)) {
                pg.active_mode = m;
                pg.selected_index = 0;
                self.pg_scroll = 0;
            }
        }
        if (gui.textBox(.{ .x = left.x + 8, .y = left.y + 56, .w = left_w - 16, .h = 26 }, "Search Scenarios", &self.pg_search, self.focused_input == .battle_search)) {
            self.focused_input = .battle_search;
        }
        if (gui.button(.{ .x = left.x + 8, .y = left.y + 88, .w = left_w - 16, .h = 30 }, "Launch Selected Scenario", pg.scenarioCount(pg.active_mode) > 0)) {
            pg.launchSelected() catch |err| self.setStatus(@errorName(err));
        }

        const frame_alloc = self.frame_arena.allocator();
        var matches: std.ArrayList(usize) = .empty;
        const count = pg.scenarioCount(pg.active_mode);
        for (0..count) |si| {
            const lbl = pg.scenarioLabel(pg.active_mode, si);
            if (manager_state.matchesFilter(lbl, self.pg_search.slice())) matches.append(frame_alloc, si) catch break;
        }

        const p_top = left.y + 126;
        const p_row_h: i32 = 24;
        const p_vis: usize = @intCast(@max(@as(i32, 1), @divTrunc(left.h - 134, p_row_h)));
        const mp = rl.getMousePosition();
        if (left.contains(mp.x, mp.y)) {
            const wv = rl.getMouseWheelMove();
            if (wv != 0) self.pg_scroll -= @intFromFloat(wv * 3.0);
        }
        gui.clampScroll(&self.pg_scroll, p_vis, matches.items.len);
        const start: usize = @intCast(self.pg_scroll);
        const end = @min(matches.items.len, start + p_vis);
        for (matches.items[start..end], start..) |si, mi| {
            const ry = p_top + @as(i32, @intCast(mi - start)) * p_row_h;
            if (gui.toggleButton(.{ .x = left.x + 6, .y = ry, .w = left_w - 12, .h = p_row_h - 2 }, pg.scenarioLabel(pg.active_mode, si), pg.selected_index == si)) {
                pg.selected_index = si;
                pg.launchSelected() catch |err| self.setStatus(@errorName(err));
            }
        }

        // Center: 4:3 Live Viewport inside center rect
        gui.panel(center, .{ .r = 10, .g = 12, .b = 18, .a = 255 });
        const avail_w: f32 = @floatFromInt(@max(1, center.w - 16));
        const avail_h: f32 = @floatFromInt(@max(1, center.h - 16));
        const scale = @min(avail_w / 640.0, avail_h / 480.0);
        const dw: i32 = @intFromFloat(640.0 * scale);
        const dh: i32 = @intFromFloat(480.0 * scale);
        const dst = gui.Rect{
            .x = center.x + @divTrunc(center.w - dw, 2),
            .y = center.y + @divTrunc(center.h - dh, 2),
            .w = dw,
            .h = dh,
        };
        if (self.pg_view) |*pv| {
            pv.renderToCanvas(pg, self.utf8_font);
            pv.drawDestination(pg, dst);
        }

        // Right: Debugger & Cheats Inspector
        gui.panel(right, gui.panel_bg);
        gui.drawTextSlice("Debug Inspector", right.x + 12, right.y + 10, 16, gui.accent_col);
        if (gui.toggleButton(.{ .x = right.x + 12, .y = right.y + 36, .w = 84, .h = 26 }, if (pg.paused) "Resume" else "Pause", pg.paused)) {
            pg.paused = !pg.paused;
        }
        if (gui.button(.{ .x = right.x + 102, .y = right.y + 36, .w = 84, .h = 26 }, "Step +1", true)) {
            pg.paused = true;
            pg.tickStep(1, .{}, .{}) catch {};
        }
        if (gui.button(.{ .x = right.x + 192, .y = right.y + 36, .w = 86, .h = 26 }, "Step +10", true)) {
            pg.paused = true;
            pg.tickStep(10, .{}, .{}) catch {};
        }
        for (manager_state.speed_labels, 0..) |slbl, si| {
            if (gui.toggleButton(.{ .x = right.x + 12 + @as(i32, @intCast(si)) * 66, .y = right.y + 68, .w = 60, .h = 24 }, slbl, pg.speed_idx == si)) {
                pg.speed_idx = si;
            }
        }
        if (gui.button(.{ .x = right.x + 12, .y = right.y + 98, .w = 130, .h = 26 }, "Reset Scenario", true)) {
            pg.launchSelected() catch {};
        }
        gui.fmtDraw("Seed: {d}", .{pg.seed}, right.x + 152, right.y + 104, 13, .ray_white);
        if (gui.button(.{ .x = right.x + 12, .y = right.y + 130, .w = 64, .h = 24 }, "Seed-1", true)) {
            pg.seed -|= 1;
            pg.launchSelected() catch {};
        }
        if (gui.button(.{ .x = right.x + 82, .y = right.y + 130, .w = 64, .h = 24 }, "Seed+1", true)) {
            pg.seed +%= 1;
            pg.launchSelected() catch {};
        }
        if (gui.button(.{ .x = right.x + 152, .y = right.y + 130, .w = 126, .h = 24 }, "Seed +1000", true)) {
            pg.seed +%= 1000;
            pg.launchSelected() catch {};
        }

        // Cheats
        gui.drawTextSlice("Party / Combat Cheats:", right.x + 12, right.y + 168, 13, gui.accent_col);
        if (gui.button(.{ .x = right.x + 12, .y = right.y + 188, .w = 62, .h = 26 }, "Lv -5", true)) pg.adjustPartyLevel(-5);
        if (gui.button(.{ .x = right.x + 80, .y = right.y + 188, .w = 62, .h = 26 }, "Lv +5", true)) pg.adjustPartyLevel(5);
        if (gui.button(.{ .x = right.x + 148, .y = right.y + 188, .w = 130, .h = 26 }, "Heal + Refill MP", true)) {
            pg.healParty();
            pg.refillMp();
        }
        if (gui.button(.{ .x = right.x + 12, .y = right.y + 220, .w = 130, .h = 26 }, "1-HP Enemies", true)) {
            pg.setEnemiesOneHp();
        }

        // Mode-specific controls & telemetry
        gui.fmtDraw("Mode: {s}   Tick: {d}", .{ @tagName(pg.state.mode), pg.state.elapsed_ticks }, right.x + 12, right.y + 260, 13, .ray_white);
        var ty = right.y + 284;
        switch (pg.state.mode) {
            .battle, .defeat => {
                gui.fmtDraw("Battle Phase: {s}", .{@tagName(pg.state.combat.phase)}, right.x + 12, ty, 13, gui.accent_col);
                ty += 22;
                for (0..pg.state.combat.partyCount()) |i| {
                    const m = pg.state.combat.progress.party.at(i);
                    const ch = pg.state.combat.characterAt(i);
                    gui.fmtDraw("{s} L{d} {d}/{d}", .{ m.name, ch.level, m.hp, m.max_hp }, right.x + 12, ty, 12, .ray_white);
                    ty += 16;
                }
                ty += 6;
                for (0..pg.state.combat.enemyCount()) |ei| {
                    const nm = pg.state.combat.name(pg.state.combat.partyCount() + ei);
                    gui.fmtDraw("Foe {d}: {s} HP {d}", .{ ei + 1, nm, pg.state.combat.enemy_hp[ei] }, right.x + 12, ty, 12, .orange);
                    ty += 16;
                }
            },
            .duel => {
                _ = gui.checkbox(right.x + 12, ty, 240, "Reveal Opponent AI Tell", &pg.reveal_duel_tell);
                ty += 28;
                if (pg.state.active_duel) |ad| {
                    gui.fmtDraw("Phase: {s} | Round {d}", .{ @tagName(ad.state.phase), ad.state.round }, right.x + 12, ty, 12, .light_gray);
                    ty += 20;
                    if (pg.reveal_duel_tell) {
                        gui.fmtDraw("AI Choice: {s}", .{@tagName(ad.state.opponent)}, right.x + 12, ty, 13, .orange);
                        ty += 20;
                    }
                    if (gui.button(.{ .x = right.x + 12, .y = ty, .w = 82, .h = 26 }, "Attack", true)) pg.duelCommand(.attack) catch {};
                    if (gui.button(.{ .x = right.x + 100, .y = ty, .w = 82, .h = 26 }, "Defend", true)) pg.duelCommand(.defend) catch {};
                    if (gui.button(.{ .x = right.x + 188, .y = ty, .w = 90, .h = 26 }, "Desperate", true)) pg.duelCommand(.desperate_attack) catch {};
                }
            },
            .war => {
                const labels = if (pg.state.s2_active_war != null)
                    [_][]const u8{ "Advance", "Hold", "Charge", "Retreat" }
                else
                    [_][]const u8{ "Charge", "Bow", "Magic", "Special" };
                for (labels, 0..) |lbl, ci| {
                    const col = @mod(ci, 2);
                    const row = ci / 2;
                    if (gui.button(.{ .x = right.x + 12 + @as(i32, @intCast(col)) * 136, .y = ty + @as(i32, @intCast(row)) * 30, .w = 130, .h = 26 }, lbl, true)) {
                        pg.warCommand(ci);
                    }
                }
            },
            else => {},
        }
    }
};

fn runSmoke(init: std.process.Init, maybe_pkg_dir: ?[]const u8) !void {
    const gpa = init.gpa;
    const io = init.io;
    const root = try library.defaultLibraryRoot(io, gpa, init.environ_map);
    defer gpa.free(root);

    var lib = try library.scanLibrary(io, gpa, root);
    defer lib.deinit();

    const pkg_dir: []const u8 = maybe_pkg_dir orelse if (lib.entries.len > 0) lib.entries[0].path else {
        std.debug.print("SMOKE OK: library_root={s} packages=0\n", .{root});
        return;
    };

    const info = try library.inspectPackageDir(io, init.arena.allocator(), pkg_dir, std.fs.path.basename(pkg_dir));
    var battle_cnt: usize = 0;
    var duel_cnt: usize = 0;
    var war_cnt: usize = 0;
    var rooms_cnt: usize = 0;
    var pg_ok = false;

    if (playground.Playground.init(init, pkg_dir)) |pg| {
        defer pg.deinit();
        pg_ok = true;
        rooms_cnt = pg.boot.bundle.package.rooms.len;
        battle_cnt = pg.scenarioCount(.party_battle);
        duel_cnt = pg.scenarioCount(.duel);
        war_cnt = pg.scenarioCount(.war);

        var idx = try manager_state.AssetIndex.scan(io, gpa, pkg_dir, &pg.boot);
        defer idx.deinit();

        if (battle_cnt > 0) {
            pg.active_mode = .party_battle;
            pg.selected_index = 0;
            try pg.launchSelected();
            try pg.tickStep(2, .{}, .{});
        }
        if (duel_cnt > 0) {
            pg.active_mode = .duel;
            pg.selected_index = 0;
            try pg.launchSelected();
            try pg.duelCommand(.attack);
            try pg.tickStep(2, .{}, .{});
        }
        if (war_cnt > 0) {
            pg.active_mode = .war;
            pg.selected_index = 0;
            try pg.launchSelected();
            pg.warCommand(0);
            try pg.tickStep(2, .{}, .{});
        }

        std.debug.print(
            "SMOKE OK: pkg={s} kind={s} rooms={d} png={d} raw={d} field_clips={d} battle_clips={d} portraits={d} wav={d} dialogues={d} playground=(battles={d},duels={d},wars={d})\n",
            .{
                pkg_dir,
                if (info) |i| @tagName(i.kind) else "unknown",
                rooms_cnt,
                idx.sheets.len,
                idx.raw_textures.len,
                idx.field_clips.len,
                idx.battle_clips.len,
                idx.portraits.len,
                idx.audio_tracks.len,
                idx.dialogues.len,
                battle_cnt,
                duel_cnt,
                war_cnt,
            },
        );
    } else |_| {
        var idx = try manager_state.AssetIndex.scan(io, gpa, pkg_dir, null);
        defer idx.deinit();
        if (idx.raw_textures.len > 0) {
            const raw = try std.Io.Dir.cwd().readFileAlloc(io, idx.raw_textures[0].abs_path, gpa, .limited(8 * 1024 * 1024));
            defer gpa.free(raw);
            var dec = try bgr555.decodeRgba(gpa, raw, null, idx.raw_textures[0].is_psx15_logo);
            defer dec.deinit(gpa);
        }
        std.debug.print(
            "SMOKE OK (bundle-only): pkg={s} kind={s} png={d} raw={d} wav={d}\n",
            .{
                pkg_dir,
                if (info) |i| @tagName(i.kind) else "unknown",
                idx.sheets.len,
                idx.raw_textures.len,
                idx.audio_tracks.len,
            },
        );
    }
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len >= 2 and std.mem.eql(u8, args[1], "--smoke")) {
        try runSmoke(init, if (args.len >= 3) args[2] else null);
        return;
    }

    try raylib_app.initWindow(.{
        .width = 1360,
        .height = 840,
        .title = "OpenSuiko Asset Manager & Combat Playground",
        .min_width = 1024,
        .min_height = 680,
        .resizable = true,
        .vsync = true,
    });
    defer rl.closeWindow();

    var app = try App.initApp(init);
    defer app.deinitApp();

    while (!rl.windowShouldClose()) {
        app.updateFrame(rl.getFrameTime());
        rl.beginDrawing();
        rl.clearBackground(gui.bg_dark);
        app.drawUI();
        rl.endDrawing();
    }
}
