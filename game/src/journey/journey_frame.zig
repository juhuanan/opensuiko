//! Top-level application coordinator for window lifetime, input, fixed-step update, and presentation.
const std = @import("std");
const settings_platform = @import("settings_platform");
const rl = @import("raylib");
const raylib_app = @import("raylib_app");
const field = @import("field");
const pause = @import("pause_menu");
const persistence = @import("journey_persistence");
const boot = @import("journey_boot");
const journey = @import("journey");

const atlas_checks = @import("journey_frame/atlas_checks.zig");
const resources_mod = @import("journey_frame/resources.zig");
const audio_sync = @import("journey_frame/audio_sync.zig");
const clocks = @import("journey_clock");
const input_mod = @import("journey_frame/input.zig");
const render_mod = @import("journey_frame/render.zig");

pub const checkCrossingAtlas = atlas_checks.checkCrossingAtlas;
pub const checkFieldAtlas = atlas_checks.checkFieldAtlas;
pub const checkDiceAtlas = atlas_checks.checkDiceAtlas;
pub const checkDuelAtlas = atlas_checks.checkDuelAtlas;
pub const checkSceneryAtlases = atlas_checks.checkSceneryAtlases;
pub const checkBattleImages = atlas_checks.checkBattleImages;
pub const checkSpellAtlas = atlas_checks.checkSpellAtlas;
pub const checkBattlefieldAtlas = atlas_checks.checkBattlefieldAtlas;
pub const showStartupError = render_mod.showStartupError;

fn sharedClearDataDir(allocator: std.mem.Allocator, environ: *const std.process.Environ.Map) !?[]u8 {
    if (environ.get("SUIKODEN_SHARED_CLEAR_DIR")) |override| {
        if (override.len > 0) return try allocator.dupe(u8, override);
    }
    if (@import("builtin").os.tag == .macos) {
        const home = environ.get("HOME") orelse return null;
        return try std.fs.path.join(allocator, &.{ home, "Library", "Application Support", "OpenSuiko" });
    }
    if (@import("builtin").os.tag == .windows) {
        const appdata = environ.get("LOCALAPPDATA") orelse return null;
        return try std.fs.path.join(allocator, &.{ appdata, "OpenSuiko" });
    }
    if (environ.get("XDG_DATA_HOME")) |xdg| {
        if (xdg.len > 0) return try std.fs.path.join(allocator, &.{ xdg, "opensuiko" });
    }
    const home = environ.get("HOME") orelse return null;
    return try std.fs.path.join(allocator, &.{ home, ".local", "share", "opensuiko" });
}

fn inspectTitleSaves(init: std.process.Init, boot_state: *boot.Boot, state: *journey.State, title: *pause.title.State) void {
    if (boot_state.save_path) |save| {
        persistence.apply(init, save, state, .inspect_saves) catch {
            title.message = "The save directory could not be read.";
            return;
        };
        title.ready(state.menu.summaries);
        if (std.Io.Dir.cwd().openDir(init.io, save, .{})) |dir_val| {
            var dir = dir_val;
            defer dir.close(init.io);
            if (pause.clear_data.read(init.io, init.gpa, dir)) |loaded_val| {
                var loaded = loaded_val;
                defer loaded.deinit();
                title.applyClearData(loaded.value.gallery, loaded.value.ending);
            } else |_| {}
            if (boot_state.loadS1ClearData(init.io, dir)) {
                if (boot_state.s1_clear_data) |*cd| {
                    title.setS1ClearDataAvailable(cd.value.hero_name, cd.value.ending == .full_108_stars);
                }
            }
        } else |_| {}
    }
    // Cross-package S1 -> S2 Clear Data discovery: check shared OpenSuiko clear-data directory.
    if (boot_state.s1_clear_data == null) {
        if (sharedClearDataDir(init.gpa, init.environ_map) catch null) |shared_dir_path| {
            defer init.gpa.free(shared_dir_path);
            if (std.Io.Dir.cwd().openDir(init.io, shared_dir_path, .{})) |sdir_val| {
                var sdir = sdir_val;
                defer sdir.close(init.io);
                if (boot_state.loadS1ClearData(init.io, sdir)) {
                    if (boot_state.s1_clear_data) |*cd| {
                        title.setS1ClearDataAvailable(cd.value.hero_name, cd.value.ending == .full_108_stars);
                    }
                }
            } else |_| {}
        }
    }
}

fn s1CarryoverIdForProfile(id: []const u8) ?u16 {
    if (std.mem.eql(u8, id, "hero")) return 0;
    if (std.mem.eql(u8, id, "gremio")) return 1;
    if (std.mem.eql(u8, id, "ted")) return 2;
    if (std.mem.eql(u8, id, "cleopatra")) return 3;
    if (std.mem.eql(u8, id, "viktor")) return 4;
    if (std.mem.eql(u8, id, "flik")) return 5;
    if (std.mem.eql(u8, id, "pahn")) return 6;
    if (std.mem.startsWith(u8, id, "s1_char_")) {
        return std.fmt.parseInt(u16, id["s1_char_".len..], 10) catch null;
    }
    return null;
}

fn persistClearData(init: std.process.Init, save_path: ?[]const u8, state: *const journey.State, stars_recruited: u8, title: *pause.title.State) void {
    const stars: u8 = @max(@as(u8, 1), @min(pause.clear_data.max_stars, stars_recruited));
    const ending_kind: pause.clear_data.EndingKind = if (stars >= pause.clear_data.max_stars) .full_108_stars else .partial_roster;
    const hero_raw = if (state.progress().party.selected[0]) |leader| leader.name else "Tir";
    const hero_name = if (hero_raw.len > 0 and hero_raw.len <= 32) hero_raw else "Tir";
    const castle_raw = state.progress().story.castleName();
    const castle_name = if (castle_raw.len > 0 and castle_raw.len <= 32) castle_raw else "Toran";
    var party_buf: [6]pause.clear_data.CarryoverMember = undefined;
    var party_len: usize = 0;
    if (!state.data.isSuikoden2()) {
        const count = @min(state.combat.partyCount(), party_buf.len);
        for (0..count) |i| {
            const m_id = state.combat.progress.party.at(i).id;
            const cid = s1CarryoverIdForProfile(m_id) orelse continue;
            const ch = state.combat.characterAt(i);
            party_buf[party_len] = .{
                .character_id = cid,
                .level = @max(@as(u8, 1), @min(@as(u8, 99), ch.level)),
                .weapon_level = @max(@as(u8, 1), @min(@as(u8, 16), ch.weapon_level)),
            };
            party_len += 1;
        }
    }
    const record: pause.clear_data.Record = .{
        .edition = if (state.data.isSuikoden2()) "s2" else "s1",
        .hero_name = hero_name,
        .castle_name = castle_name,
        .ending = ending_kind,
        .stars_recruited = stars,
        .play_ticks = state.elapsed_ticks,
        .money = state.progress().money,
        .party = party_buf[0..party_len],
        .gallery = .allUnlocked(),
    };
    title.applyClearData(record.gallery, record.ending);
    if (save_path) |save| {
        if (std.Io.Dir.cwd().createDirPath(init.io, save)) |_| {
            if (std.Io.Dir.cwd().openDir(init.io, save, .{})) |dir_val| {
                var dir = dir_val;
                defer dir.close(init.io);
                pause.clear_data.write(init.io, init.gpa, dir, record) catch |err| {
                    std.log.warn("Clear data save failed: {s}", .{@errorName(err)});
                };
            } else |_| {}
        } else |_| {}
    }
    // Mirror Suikoden I clear data into the shared OpenSuiko directory so any Suikoden II package can import it.
    if (!state.data.isSuikoden2()) {
        if (sharedClearDataDir(init.gpa, init.environ_map) catch null) |shared_dir_path| {
            defer init.gpa.free(shared_dir_path);
            if (std.Io.Dir.cwd().createDirPath(init.io, shared_dir_path)) |_| {
                if (std.Io.Dir.cwd().openDir(init.io, shared_dir_path, .{})) |sdir_val| {
                    var sdir = sdir_val;
                    defer sdir.close(init.io);
                    pause.clear_data.write(init.io, init.gpa, sdir, record) catch {};
                } else |_| {}
            } else |_| {}
        }
    }
}

const App = struct {
    init_ctx: std.process.Init,
    boot_state: *boot.Boot,
    state: journey.State,
    resources: resources_mod.Resources,
    input: input_mod.InputState = .{},
    title: pause.title.State,
    simulation_clock: clocks.SimulationClock = .{},
    title_clock: clocks.FixedStepClock(pause.title.ticks_per_second) = .{},
    presentation: render_mod.Presentation = .{},

    fn create(init_ctx: std.process.Init, boot_state: *boot.Boot, preferences: pause.settings.Value) !*App {
        const app = try init_ctx.gpa.create(App);
        errdefer init_ctx.gpa.destroy(app);
        app.* = .{
            .init_ctx = init_ctx,
            .boot_state = boot_state,
            .state = boot_state.state,
            .resources = undefined,
            .title = boot_state.prepareTitle(),
        };
        app.state.menu.preferences = preferences;
        app.resources = try resources_mod.Resources.init(init_ctx, boot_state, &app.state);
        app.state.s2.live_battles = true;
        app.syncShaderChoices();
        _ = app.input.recovery.begin(.title);
        inspectTitleSaves(init_ctx, boot_state, &app.state, &app.title);
        return app;
    }

    fn syncShaderChoices(self: *App) void {
        self.state.menu.clearShaderChoices();
        for (self.resources.post_shader.catalog.plugins) |plugin| {
            self.state.menu.addShaderChoice(plugin.id, plugin.name);
        }
    }

    fn deinit(self: *App) void {
        self.resources.deinit();
        self.state.releaseRestoredSave();
    }

    fn resetSessionFrom(self: *App, next: *const journey.State, clear_edges: bool) void {
        const preferences = self.state.menu.preferences;
        self.resources.movie_player.stop();
        self.resources.syncPartyBackground(false) catch {};
        self.state.releaseRestoredSave();
        self.state = next.*;
        self.state.s2.live_battles = true;
        self.state.bind();
        self.state.menu.preferences = preferences;
        self.syncShaderChoices();
        self.simulation_clock = .{};
        self.title_clock = .{};
        self.input.resetForGameplay(clear_edges);
    }

    fn resetNewGame(self: *App, clear_edges: bool) !void {
        try self.boot_state.newStateNamedInto(&self.boot_state.state, null);
        self.resetSessionFrom(&self.boot_state.state, clear_edges);
    }

    fn stepTitle(self: *App, frame_input: input_mod.FrameInput, frame_seconds: f32) !struct { running: bool, ticks: u8 } {
        const safe = frame_input.safe;
        const had_input = safe.navigation != null or safe.confirm or safe.cancel or safe.menu or frame_input.erase_key or frame_input.title_text.len > 0;
        const step = try self.boot_state.tickTitle(&self.title, .{
            .up = safe.navigation == .up,
            .down = safe.navigation == .down,
            .left = safe.navigation == .left,
            .right = safe.navigation == .right,
            .confirm = safe.confirm,
            .cancel = safe.cancel,
            .erase = self.title.phase == .hero_name and frame_input.erase_key,
            .text = frame_input.title_text,
            .shortcut = safe.menu and !safe.cancel,
        });
        self.input.typed_len = 0;
        switch (step.effect) {
            .quit => return .{ .running = false, .ticks = 0 },
            .start_opening => self.resetSessionFrom(step.opening.?, false),
            .start_episode => try self.resetNewGame(false),
            .inspect => if (self.boot_state.save_path) |save| {
                persistence.apply(self.init_ctx, save, &self.state, .inspect_saves) catch {
                    self.title.message = "The save directory could not be read.";
                };
                self.title.summaries = self.state.menu.summaries;
            },
            .load => if (self.boot_state.save_path) |save| {
                self.state.menu.save_slot = self.title.slot;
                if (persistence.apply(self.init_ctx, save, &self.state, .load)) |_| {
                    self.state.s2.live_battles = true;
                    self.title.phase = .playing;
                    self.simulation_clock = .{};
                    self.title_clock = .{};
                    self.input.resetForGameplay(false);
                } else |_| self.title.message = "Load failed. Choose another slot or return.";
            } else {
                self.title.message = "The save directory is unavailable.";
            },
            .gallery_action => switch (self.title.gallery_effect) {
                .none, .exit_gallery => {},
                .locked_requires_clear_data => self.title.message = "Clear the game to unlock Gallery modes.",
                .play_bgm => self.title.message = "Playing Gallery BGM track.",
                .stop_bgm => self.title.message = "",
                .play_movie => |idx| {
                    self.title.phase = .movie;
                    self.title.movie_stage = switch (idx % 3) {
                        0 => .logo,
                        1 => .opening,
                        else => .attract,
                    };
                    self.title.movie_tick = 0;
                    self.title.message = "";
                },
                .launch_event_snapshot => self.title.message = "Event Viewer snapshot selected.",
                .play_ending, .play_staff_roll => {
                    try self.resetNewGame(false);
                    if (self.state.startEnding(self.init_ctx.gpa)) |_| {
                        self.title.phase = .playing;
                    } else |_| {
                        self.title.message = "Ending sequence unavailable in this package.";
                    }
                },
            },
            .none => {},
        }
        var title_ticks: u8 = if (had_input) 1 else 0;
        if (self.title.phase == .playing) {
            self.resources.movie_player.stop();
            self.resources.title_media.syncAudio(false, 0);
            title_ticks +|= 1;
        } else {
            self.title_clock.addFrame(frame_seconds);
            while (self.title_clock.takeTick()) {
                _ = self.title.advanceFrame(.{});
                title_ticks +|= 1;
            }
            const vol = self.state.menu.preferences.musicVolume();
            const s2_logo = self.title.movie_stage == .logo and self.resources.s2_startup_logo != null;
            self.resources.movie_player.sync(self.title.phase == .movie and !s2_logo, self.title.currentMovie(), self.title.movie_tick, vol);
            self.resources.title_media.syncAudio(self.title.phase != .movie, vol);
        }
        return .{ .running = true, .ticks = title_ticks };
    }

    fn applyMenuEffect(self: *App, effect: pause.Effect) !void {
        if (effect == .settings_changed) {
            settings_platform.save(self.init_ctx, self.boot_state.save_path, self.state.menu.preferences) catch {
                self.state.menu.notify("Settings could not be saved. Current choices apply until exit.");
            };
            self.resources.syncAudioVolumes(self.state.menu.preferences);
            _ = self.resources.post_shader.select(self.state.menu.preferences.shader.slice(), true);
        } else if (effect == .new_game) {
            try self.resetNewGame(true);
        } else if (effect != .none) {
            if (self.boot_state.save_path) |save| {
                persistence.apply(self.init_ctx, save, &self.state, effect) catch |err| {
                    std.log.warn("Journey {s}: {s}", .{ @tagName(effect), @errorName(err) });
                    self.state.menu.notify(switch (err) {
                        error.FileNotFound => "No journey save yet.",
                        error.LegacyS2SaveMissingCampaignState => "This old slot did not record S2 campaign state. Use a new slot; the old file was kept.",
                        error.IncompatibleS2CampaignState, error.MissingS2CampaignState => "This slot needs its original S2 build or package. Its files were kept.",
                        error.UnreadableS2Slot => "This S2 slot or backup could not be read. Use a new slot; both files were kept.",
                        error.MissingSharedItemCatalogue, error.SharedItemContentMismatch => "This slot needs its matching item catalogue.",
                        else => if (effect == .save) "Save failed. The previous save was kept." else "Load failed. Current progress was kept.",
                    });
                };
            } else self.state.menu.notify("The save directory is unavailable.");
        }
    }

    fn stepSimulationTick(self: *App, held_direction: ?field.Direction) !bool {
        const package = self.boot_state.bundle.package;
        const crossing_before = render_mod.crossingState(&self.state);
        const party_input = self.input.samplePartySelection();
        const dice_music_ready = if (self.state.preTickDiceMusic(self.input.menu_input)) |request|
            try audio_sync.loadDiceMusic(&self.resources.audio_player, request)
        else
            null;
        const was_ending = self.state.mode == .ending;
        const ending_stars: u8 = if (self.state.active_ending) |*ae|
            @intCast(@min(@as(usize, pause.clear_data.max_stars), ae.census.recruited + ae.census.recruited_alternate))
        else
            1;
        const step = try self.state.advanceSimulation(.{
            .menu = self.input.menu_input,
            .combat = self.input.battle_input,
            .dice = self.input.dice_input,
            .dice_music_ready = dice_music_ready,
            .party = party_input,
        });
        if (was_ending and self.state.mode != .ending) {
            persistClearData(self.init_ctx, self.boot_state.save_path, &self.state, ending_stars, &self.title);
        }

        if (step.field_music) |request| {
            if (try audio_sync.pollFieldMusic(&self.resources.audio_player, request, self.state.field_state.music))
                try self.state.completeFieldMusic(request);
        }

        if (render_mod.crossingState(&self.state)) |current| {
            const view = self.resources.crossing_view orelse return error.MissingCrossingArt;
            const model = self.boot_state.bundle.crossing_art.?.*;
            if (crossing_before) |before| {
                switch (step.crossing) {
                    .none => {},
                    .scripted => try view.stepScripted(model, before, current),
                    .steered => |direction| try view.step(model, before, current, .{ .direction = direction }),
                }
            } else view.reload(model);
        }

        self.input.dice_input.pressed = .{};
        if (self.state.mode == .game_over) {
            self.title = self.boot_state.prepareTitle();
            self.title.phase = .title;
            self.title.awaiting_start = false;
            inspectTitleSaves(self.init_ctx, self.boot_state, &self.state, &self.title);
            try self.resources.audio_player.update(package.rooms[self.state.field_state.room].id, self.state.audioScene(), null);
            _ = self.input.recovery.begin(.title);
            self.simulation_clock = .{};
            self.title_clock = .{};
            self.input.clearStepEdges(null);
            return false;
        }

        try audio_sync.syncTickAudio(&self.state, package, &self.resources.audio_player, step.dice_audio, step.sounds);
        if (self.state.active_movie) |mv| {
            const vol = self.state.menu.preferences.musicVolume();
            if (!self.resources.movie_player.syncNamed(mv.id, mv.tick, vol) and mv.tick > 1) {
                self.state.active_movie = null;
            }
        } else if (self.resources.movie_player.active_name != null) {
            _ = self.resources.movie_player.syncNamed(null, 0, 0);
        }
        try self.applyMenuEffect(step.menu_effect);
        self.input.clearStepEdges(held_direction);
        return true;
    }

    fn update(self: *App, frame_seconds: f32) !struct { running: bool, gameplay_ticks: u8, title_ticks: u8 } {
        var gameplay_ticks: u8 = 0;
        var title_ticks: u8 = 0;
        const focused = rl.isWindowFocused();
        self.input.recovery.focus(focused);
        if (focused) {
            const frame_input = self.input.pollFocused(self.title.phase, &self.state, frame_seconds);
            if (frame_input.reload_shaders) {
                self.resources.post_shader.reload();
                self.syncShaderChoices();
            }
            if (frame_input.cycle_shader) {
                self.state.menu.stepShaderChoice(true);
                _ = self.resources.post_shader.select(self.state.menu.preferences.shader.slice(), true);
                settings_platform.save(self.init_ctx, self.boot_state.save_path, self.state.menu.preferences) catch {};
            }
            if (frame_input.toggle_tuner) {
                self.resources.post_shader.toggleTuner();
            } else if (self.resources.post_shader.tuner_open) {
                if (self.resources.post_shader.stepTuner(
                    frame_input.safe.navigation == .up,
                    frame_input.safe.navigation == .down,
                    frame_input.safe.navigation == .left,
                    frame_input.safe.navigation == .right,
                    frame_input.tuner_reset,
                    frame_input.tuner_close,
                )) {
                    settings_platform.saveShaderOverrides(self.init_ctx, self.boot_state.save_path, &self.resources.post_shader.overrides) catch {};
                }
                return .{ .running = true, .gameplay_ticks = 0, .title_ticks = 0 };
            }
            if (self.title.phase != .playing) {
                const ts = try self.stepTitle(frame_input, frame_seconds);
                if (!ts.running) return .{ .running = false, .gameplay_ticks = 0, .title_ticks = 0 };
                title_ticks = ts.ticks;
            } else {
                self.input.accumulateGameplay(frame_input.safe);
                self.simulation_clock.addFrame(frame_seconds);
                // A simulation tick can reset the session clock before completing.
                while (self.simulation_clock.tickReady()) : (self.simulation_clock.finishTick()) {
                    gameplay_ticks += 1;
                    if (!try self.stepSimulationTick(frame_input.safe.direction)) break;
                }
            }
        } else {
            self.simulation_clock = .{};
            self.title_clock = .{};
            self.input.clearUnfocused();
        }
        return .{ .running = true, .gameplay_ticks = gameplay_ticks, .title_ticks = title_ticks };
    }
};

pub fn run(init: std.process.Init, boot_state: *boot.Boot) !void {
    try atlas_checks.checkStartupAtlases(init.gpa, boot_state);
    const preferences = settings_platform.load(init, boot_state.save_path);
    try raylib_app.initWindow(.{
        .width = 1280,
        .height = 960,
        .title = "Suikoden",
        .min_width = 640,
        .min_height = 480,
        .resizable = true,
        .vsync = preferences.vsync,
        .high_dpi = true,
    });
    defer rl.closeWindow();
    settings_platform.apply(preferences);
    const app = try App.create(init, boot_state, preferences);
    defer {
        app.deinit();
        init.gpa.destroy(app);
    }
    app.state.bind();
    while (!rl.windowShouldClose()) {
        const frame_seconds = rl.getFrameTime();
        const step = try app.update(frame_seconds);
        if (!step.running) break;
        const effective_hz = settings_platform.effectiveRefreshHz(app.state.menu.preferences);
        try app.presentation.present(boot_state, &app.state, app.title, &app.resources, &app.input.recovery, step.gameplay_ticks, step.title_ticks, app.input.collision, frame_seconds, effective_hz);
        if (app.resources.movie_player.has_video_frame) {
            if (app.resources.movie_player.loaded_frame) |id| _ = app.title.finishS2OpeningPresentation(id);
        }
    }
}
