//! Headless Omake / Gallery Mode state machine mirroring PSP *Genso Suikoden I*'s
//! 5-part post-game Gallery (`omake.bin`, `bgmOmake.bin`, `g1mem_000..003`, `movie/*.pmf`).
//!
//! Modes:
//!   0. `sound_mode`    (`サウンドモード`)   — Jukebox over BGM/Omake tracks
//!   1. `movie_viewer`  (`ムービー`)         — Play opening/event FMVs (incl. Saturn opening)
//!   2. `event_viewer`  (`イベントビューワー`) — Launch bundled `g1mem_000..003` event snapshots
//!   3. `ending_viewer` (`エンディング`)     — Replay unlocked ending sequence
//!   4. `staff_roll`    (`スタッフロール`)   — Replay credits
const std = @import("std");
const clear_data = @import("clear_data.zig");

pub const Mode = enum(u8) {
    sound_mode = 0,
    movie_viewer = 1,
    event_viewer = 2,
    ending_viewer = 3,
    staff_roll = 4,

    pub const count: usize = 5;

    pub fn labelEn(self: Mode) []const u8 {
        return switch (self) {
            .sound_mode => "Sound Mode",
            .movie_viewer => "Movie Viewer",
            .event_viewer => "Event Viewer",
            .ending_viewer => "Ending",
            .staff_roll => "Staff Roll",
        };
    }

    pub fn labelJp(self: Mode) []const u8 {
        return switch (self) {
            .sound_mode => "サウンドモード",
            .movie_viewer => "ムービー",
            .event_viewer => "イベントビューワー",
            .ending_viewer => "エンディング",
            .staff_roll => "スタッフロール",
        };
    }
};

pub const EventEntry = struct {
    index: u8,
    id: []const u8,
    snapshot_path: []const u8,
};

pub const MovieEntry = struct {
    id: []const u8,
    path: []const u8,
};

pub const Catalog = struct {
    sound_track_count: u16 = 0,
    movies: []const MovieEntry = &.{},
    events: []const EventEntry = &.{},
    has_full_ending: bool = false,
};

pub const Phase = enum {
    menu,
    sound_mode,
    movie_viewer,
    event_viewer,
};

pub const Input = struct {
    up: bool = false,
    down: bool = false,
    left: bool = false,
    right: bool = false,
    confirm: bool = false,
    cancel: bool = false,
};

pub const Effect = union(enum) {
    none,
    locked_requires_clear_data: Mode,
    play_bgm: u16,
    stop_bgm,
    play_movie: u16,
    launch_event_snapshot: u8,
    play_ending: clear_data.EndingKind,
    play_staff_roll,
    exit_gallery,
};

pub const State = struct {
    phase: Phase = .menu,
    menu_cursor: usize = 0,
    sound_index: u16 = 0,
    movie_index: u16 = 0,
    event_index: u8 = 0,
    playing_bgm: ?u16 = null,
    unlocks: clear_data.GalleryUnlocks = .locked(),
    ending_unlocked: clear_data.EndingKind = .partial_roster,

    pub fn init(unlocks: clear_data.GalleryUnlocks, ending: clear_data.EndingKind) State {
        return .{
            .unlocks = unlocks,
            .ending_unlocked = ending,
        };
    }

    pub fn isModeUnlocked(self: State, mode: Mode) bool {
        return switch (mode) {
            .sound_mode => self.unlocks.sound_mode,
            .movie_viewer => self.unlocks.movie_viewer,
            .event_viewer => self.unlocks.event_viewer,
            .ending_viewer => self.unlocks.ending_viewer,
            .staff_roll => self.unlocks.staff_roll,
        };
    }

    pub fn selectedMode(self: State) Mode {
        return @fromBackingInt(@intCast(@as(u8, @intCast(self.menu_cursor % Mode.count))));
    }

    pub fn step(self: *State, catalog: Catalog, input: Input) Effect {
        return switch (self.phase) {
            .menu => self.stepMenu(catalog, input),
            .sound_mode => self.stepSound(catalog, input),
            .movie_viewer => self.stepMovies(catalog, input),
            .event_viewer => self.stepEvents(catalog, input),
        };
    }

    fn stepMenu(self: *State, catalog: Catalog, input: Input) Effect {
        if (input.cancel) {
            self.playing_bgm = null;
            return .exit_gallery;
        }
        if (input.up) {
            self.menu_cursor = (self.menu_cursor + Mode.count - 1) % Mode.count;
            return .none;
        }
        if (input.down) {
            self.menu_cursor = (self.menu_cursor + 1) % Mode.count;
            return .none;
        }
        if (!input.confirm) return .none;

        const mode = self.selectedMode();
        if (!self.isModeUnlocked(mode)) return .{ .locked_requires_clear_data = mode };
        return switch (mode) {
            .sound_mode => {
                if (catalog.sound_track_count == 0) return .none;
                self.phase = .sound_mode;
                return .none;
            },
            .movie_viewer => {
                if (catalog.movies.len == 0) return .none;
                self.phase = .movie_viewer;
                return .none;
            },
            .event_viewer => {
                if (catalog.events.len == 0) return .none;
                self.phase = .event_viewer;
                return .none;
            },
            .ending_viewer => .{ .play_ending = if (catalog.has_full_ending) self.ending_unlocked else .partial_roster },
            .staff_roll => .play_staff_roll,
        };
    }

    fn stepSound(self: *State, catalog: Catalog, input: Input) Effect {
        if (input.cancel) {
            self.phase = .menu;
            if (self.playing_bgm != null) {
                self.playing_bgm = null;
                return .stop_bgm;
            }
            return .none;
        }
        if (catalog.sound_track_count == 0) return .none;
        if (input.up or input.left) {
            self.sound_index = if (self.sound_index == 0) catalog.sound_track_count - 1 else self.sound_index - 1;
            return .none;
        }
        if (input.down or input.right) {
            self.sound_index = (self.sound_index + 1) % catalog.sound_track_count;
            return .none;
        }
        if (input.confirm) {
            self.playing_bgm = self.sound_index;
            return .{ .play_bgm = self.sound_index };
        }
        return .none;
    }

    fn stepMovies(self: *State, catalog: Catalog, input: Input) Effect {
        if (input.cancel) {
            self.phase = .menu;
            return .none;
        }
        if (catalog.movies.len == 0) return .none;
        const count: u16 = @intCast(catalog.movies.len);
        if (input.up or input.left) {
            self.movie_index = if (self.movie_index == 0) count - 1 else self.movie_index - 1;
            return .none;
        }
        if (input.down or input.right) {
            self.movie_index = (self.movie_index + 1) % count;
            return .none;
        }
        if (input.confirm) return .{ .play_movie = self.movie_index };
        return .none;
    }

    fn stepEvents(self: *State, catalog: Catalog, input: Input) Effect {
        if (input.cancel) {
            self.phase = .menu;
            return .none;
        }
        if (catalog.events.len == 0) return .none;
        const count: u8 = @intCast(catalog.events.len);
        if (input.up or input.left) {
            self.event_index = if (self.event_index == 0) count - 1 else self.event_index - 1;
            return .none;
        }
        if (input.down or input.right) {
            self.event_index = (self.event_index + 1) % count;
            return .none;
        }
        if (input.confirm) return .{ .launch_event_snapshot = catalog.events[self.event_index].index };
        return .none;
    }
};

test "gallery enforces clear-data unlock gating and drives all 5 PSP Omake modes" {
    const movies = [_]MovieEntry{
        .{ .id = "saturn_opening", .path = "movies/g1ss1998_bl.pmf" },
        .{ .id = "s2_opening", .path = "movies/op0731.pmf" },
    };
    const events = [_]EventEntry{
        .{ .index = 0, .id = "g1mem_000", .snapshot_path = "gallery/event_snapshots/g1mem_000.state" },
        .{ .index = 1, .id = "g1mem_001", .snapshot_path = "gallery/event_snapshots/g1mem_001.state" },
        .{ .index = 2, .id = "g1mem_002", .snapshot_path = "gallery/event_snapshots/g1mem_002.state" },
        .{ .index = 3, .id = "g1mem_003", .snapshot_path = "gallery/event_snapshots/g1mem_003.state" },
    };
    const catalog: Catalog = .{
        .sound_track_count = 163,
        .movies = &movies,
        .events = &events,
        .has_full_ending = true,
    };

    // Locked without clear data
    var locked = State.init(.locked(), .partial_roster);
    try std.testing.expectEqual(Effect{ .locked_requires_clear_data = .sound_mode }, locked.step(catalog, .{ .confirm = true }));

    // Unlocked with 108-star clear data
    var state = State.init(.allUnlocked(), .full_108_stars);
    // 1. Sound Mode
    try std.testing.expectEqual(Effect.none, state.step(catalog, .{ .confirm = true }));
    try std.testing.expectEqual(Phase.sound_mode, state.phase);
    _ = state.step(catalog, .{ .right = true });
    try std.testing.expectEqual(Effect{ .play_bgm = 1 }, state.step(catalog, .{ .confirm = true }));
    try std.testing.expectEqual(Effect.stop_bgm, state.step(catalog, .{ .cancel = true }));
    try std.testing.expectEqual(Phase.menu, state.phase);

    // 2. Movie Viewer
    _ = state.step(catalog, .{ .down = true });
    try std.testing.expectEqual(Effect.none, state.step(catalog, .{ .confirm = true }));
    try std.testing.expectEqual(Effect{ .play_movie = 0 }, state.step(catalog, .{ .confirm = true }));
    _ = state.step(catalog, .{ .cancel = true });

    // 3. Event Viewer -> launch g1mem_002
    _ = state.step(catalog, .{ .down = true });
    try std.testing.expectEqual(Effect.none, state.step(catalog, .{ .confirm = true }));
    _ = state.step(catalog, .{ .down = true });
    _ = state.step(catalog, .{ .down = true });
    try std.testing.expectEqual(Effect{ .launch_event_snapshot = 2 }, state.step(catalog, .{ .confirm = true }));
    _ = state.step(catalog, .{ .cancel = true });

    // 4. Ending Viewer & 5. Staff Roll
    _ = state.step(catalog, .{ .down = true });
    try std.testing.expectEqual(Effect{ .play_ending = .full_108_stars }, state.step(catalog, .{ .confirm = true }));
    _ = state.step(catalog, .{ .down = true });
    try std.testing.expectEqual(Effect.play_staff_roll, state.step(catalog, .{ .confirm = true }));
    try std.testing.expectEqual(Effect.exit_gallery, state.step(catalog, .{ .cancel = true }));
}
