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
const tabs_ui = @import("tabs.zig");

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
    allow_modified: bool = false,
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

    fn createApp(init_ctx: std.process.Init) !*App {
        const gpa = init_ctx.gpa;
        const io = init_ctx.io;
        const root = try library.defaultLibraryRoot(io, gpa, init_ctx.environ_map);
        const app = gpa.create(App) catch |err| {
            gpa.free(root);
            return err;
        };
        errdefer gpa.destroy(app);
        rl.initAudioDevice();
        const audio_ok = rl.isAudioDeviceReady();

        const initial_mod_mode = if (init_ctx.environ_map.get("OPENSUIKO_ALLOW_MODIFIED")) |v|
            (v.len > 0 and !std.mem.eql(u8, v, "0"))
        else
            false;

        app.* = .{
            .init_ctx = init_ctx,
            .gpa = gpa,
            .io = io,
            .lib_root = root,
            .job = runner.JobRunner.init(gpa, io, init_ctx.environ_map),
            .allow_modified = initial_mod_mode,
            .audio_device_ok = audio_ok,
            .frame_arena = std.heap.ArenaAllocator.init(gpa),
            .job_snap_arena = std.heap.ArenaAllocator.init(gpa),
        };
        errdefer app.deinitApp();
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

    pub fn setStatus(self: *App, msg: []const u8) void {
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

    pub fn unloadAudio(self: *App) void {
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

        if (playground.Playground.initWithOptions(self.init_ctx, abs_path, self.allow_modified)) |pg_val| {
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
        self.job.allow_modified = false;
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
        self.job.allow_modified = false;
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
        self.job.allow_modified = false;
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
        self.job.allow_modified = self.allow_modified;
        const label = if (self.allow_modified) "Validating package (Mod Mode)..." else "Validating package (--check-content)...";
        _ = self.job.startOwnedArgv(label, argv, false) catch {};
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
        self.job.allow_modified = self.allow_modified;
        const label = if (self.allow_modified) "Running suikoden-journey (Mod Mode)..." else "Running suikoden-journey...";
        _ = self.job.startOwnedArgv(label, argv, false) catch {};
    }

    pub fn ensureAtlasTex(self: *App, rel_path: []const u8) ?rl.Texture2D {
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

    pub fn ensureSceneryTex(self: *App, rel_path: []const u8) ?rl.Texture2D {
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

    pub fn ensurePreviewTexture(self: *App, asset: manager_state.FileAsset, is_raw: bool) ?rl.Texture2D {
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

    pub fn playAudioTrack(self: *App, abs_path: []const u8) void {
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

        // Top-right active package + mod mode + shaders + validate + launch buttons
        if (gui.toggleButton(.{ .x = w - 418, .y = 8, .w = 92, .h = 30 }, "Mod Mode", self.allow_modified)) {
            self.allow_modified = !self.allow_modified;
            if (self.active_pkg_path) |pkg| {
                const path_copy = self.gpa.dupe(u8, pkg) catch null;
                defer if (path_copy) |p| self.gpa.free(p);
                var label_copy: [128]u8 = @splat(0);
                const label_len = self.active_pkg_label_len;
                @memcpy(label_copy[0..label_len], self.active_pkg_label[0..label_len]);
                if (path_copy) |p| self.openPackage(p, label_copy[0..label_len]) catch {};
            }
            self.setStatus(if (self.allow_modified)
                "Mod Mode ON: in-app tabs, Validate, and Play Game bypass retail SHA-256 pins (structural checks stay active)."
            else
                "Mod Mode OFF: strict retail SHA-256 verification active.");
        }
        if (gui.button(.{ .x = w - 318, .y = 8, .w = 90, .h = 30 }, "Shaders", true)) {
            self.openShadersFolder();
        }
        if (gui.button(.{ .x = w - 220, .y = 8, .w = 100, .h = 30 }, "Validate", self.active_pkg_path != null)) {
            self.startValidateActive();
        }
        if (gui.button(.{ .x = w - 112, .y = 8, .w = 102, .h = 30 }, "Play Game", self.pg != null or (self.allow_modified and self.active_pkg_path != null))) {
            self.startLaunchJourney();
        }
        const pkg_lbl = if (self.active_pkg_label_len > 0) self.active_pkg_label[0..self.active_pkg_label_len] else "None";
        gui.fmtDraw("Pkg: {s}", .{pkg_lbl}, tx + 8, 16, 14, gui.accent_col);

        // Main workspace bounds
        const body = gui.Rect{ .x = 8, .y = 54, .w = w - 16, .h = h - 84 };
        switch (self.tab) {
            .rip_manage => self.drawRipManageTab(body),
            .maps => tabs_ui.drawMapsTab(self, body),
            .sprites => tabs_ui.drawSpritesTab(self, body),
            .audio_text => tabs_ui.drawAudioTextTab(self, body),
            .playground => tabs_ui.drawPlaygroundTab(self, body),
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

    const app = try App.createApp(init);
    defer {
        app.deinitApp();
        init.gpa.destroy(app);
    }

    while (!rl.windowShouldClose()) {
        app.updateFrame(rl.getFrameTime());
        rl.beginDrawing();
        rl.clearBackground(gui.bg_dark);
        app.drawUI();
        rl.endDrawing();
    }
}
