const std = @import("std");
pub const native_names = @import("s2_title_name_input");
const clear_data = @import("clear_data");
const gallery = @import("gallery");
const slots = @import("saves/save_slots.zig");

pub const default_gallery_movies = [_]gallery.MovieEntry{
    .{ .id = "573logo", .path = "DEMO/573LOGO.STR" },
    .{ .id = "opening", .path = "DEMO/SUIKODEN.STR" },
    .{ .id = "attract", .path = "OPEN15MX.STR" },
};

pub const default_gallery_events = [_]gallery.EventEntry{
    .{ .index = 0, .id = "g1mem_000", .snapshot_path = "gallery/event_snapshots/g1mem_000.state" },
    .{ .index = 1, .id = "g1mem_001", .snapshot_path = "gallery/event_snapshots/g1mem_001.state" },
    .{ .index = 2, .id = "g1mem_002", .snapshot_path = "gallery/event_snapshots/g1mem_002.state" },
    .{ .index = 3, .id = "g1mem_003", .snapshot_path = "gallery/event_snapshots/g1mem_003.state" },
};

pub const default_gallery_catalog: gallery.Catalog = .{
    .sound_track_count = 79,
    .movies = &default_gallery_movies,
    .events = &default_gallery_events,
    .has_full_ending = true,
};
pub const start_label = "Start authored episode";
pub const confirmation_label = "Start this authored episode?";
pub const ticks_per_second = 60;
const movie_fps = 15;
const ticks_per_movie_frame = ticks_per_second / movie_fps;
pub const MovieStage = enum { logo, opening, attract };
pub const MovieSpec = struct {
    stage: MovieStage,
    id: []const u8,
    disc_path: []const u8,
    frames: u32,
    fps: u8 = movie_fps,
    ticks_60hz: u32,
    next: ?MovieStage,

    pub fn frameAtTick(self: MovieSpec, tick: u32) u32 {
        return tick / (ticks_per_second / @as(u32, self.fps));
    }
};
pub const movie_specs = [_]MovieSpec{
    .{ .stage = .logo, .id = "logo", .disc_path = "DEMO/573LOGO.STR", .frames = 114, .ticks_60hz = 114 * ticks_per_movie_frame, .next = .opening },
    .{ .stage = .opening, .id = "opening", .disc_path = "DEMO/SUIKODEN.STR", .frames = 1647, .ticks_60hz = 1647 * ticks_per_movie_frame, .next = null },
    .{ .stage = .attract, .id = "attract", .disc_path = "OPEN15MX.STR", .frames = 1688, .ticks_60hz = 1688 * ticks_per_movie_frame, .next = null },
};
pub const s2_opening = MovieSpec{
    .stage = .opening,
    .id = "s2-opening",
    .disc_path = "CDROM/300_MOVI/OP_US.STR",
    .frames = 2377,
    .ticks_60hz = 2377 * ticks_per_movie_frame,
    .next = null,
};
pub fn movieSpec(stage: MovieStage) MovieSpec {
    return movie_specs[@backingInt(stage)];
}
pub const max_hero_name = 8;
pub const max_hero_name_bytes = 32;
fn defaultHeroBuf() [max_hero_name_bytes]u8 {
    var b: [max_hero_name_bytes]u8 = @splat(0);
    @memcpy(b[0..3], "Tir");
    return b;
}
pub const name_cols = 13;
pub const name_rows = 7;
pub const name_grid = [6][]const u8{
    "ABCDEFGHIJKLM",
    "NOPQRSTUVWXYZ",
    "abcdefghijklm",
    "nopqrstuvwxyz",
    "0123456789   ",
    ":;\"'&,.!?()-+",
};

pub const Input = struct {
    up: bool = false,
    down: bool = false,
    left: bool = false,
    right: bool = false,
    confirm: bool = false,
    cancel: bool = false,
    erase: bool = false,
    shortcut: bool = false,
    text: []const u8 = "",
    pub fn any(self: Input) bool {
        return self.up or self.down or self.left or self.right or self.confirm or self.cancel or self.erase or self.text.len != 0;
    }
};
pub const Effect = enum { none, inspect, load, start_episode, start_opening, gallery_action, quit };
pub const State = struct {
    opening_context: bool = false,
    awaiting_start: bool = false,
    phase: enum { movie, title, saves, hero_name, episode_confirm, gallery, playing } = .title,
    gallery_enabled: bool = false,
    gallery_state: gallery.State = .{},
    gallery_catalog: gallery.Catalog = default_gallery_catalog,
    gallery_effect: gallery.Effect = .none,
    movie_stage: MovieStage = .logo,
    movie_tick: u32 = 0,
    s2_opening_media: bool = false,
    title_ticks: u32 = 0,
    title_idle_ticks: u32 = 0,
    attract_idle_limit: u32 = 900,
    selection: usize = 1,
    slot: usize = 0,
    yes: bool = false,
    hero_name_buf: [max_hero_name_bytes]u8 = defaultHeroBuf(),
    hero_name_len: usize = 3,
    default_hero_name: []const u8 = "Tir",
    // Present only for a loaded, source-qualified retail S2 name board.
    // The ordinary title host owns this edit until the no-import handoff.
    s2_name_keys: ?*const native_names.Profile = null,
    s2_name: native_names.State = .{},
    s2_prompt: enum { board, confirm_name, import_save } = .board,
    s2_edges: u3 = 0,
    s2_named: ?native_names.Draft = null,
    s1_clear_data_available: bool = false,
    s1_import_requested: bool = false,
    s1_hero_label_buf: [32]u8 = @splat(0),
    s1_hero_label_len: u8 = 0,
    s1_full_108_stars: bool = false,
    name_cursor_row: usize = 6,
    name_cursor_col: usize = 6,
    message: []const u8 = "",
    summaries: [slots.count]slots.Summary = slots.emptySummaries(),

    pub fn setS1ClearDataAvailable(self: *State, hero_name: []const u8, full_108_stars: bool) void {
        self.s1_clear_data_available = true;
        self.s1_full_108_stars = full_108_stars;
        const n: usize = @min(hero_name.len, self.s1_hero_label_buf.len);
        @memset(&self.s1_hero_label_buf, 0);
        if (n > 0) @memcpy(self.s1_hero_label_buf[0..n], hero_name[0..n]);
        self.s1_hero_label_len = @intCast(n);
    }

    pub fn s1HeroLabel(self: *const State) []const u8 {
        if (self.s1_hero_label_len == 0) return "McDohl";
        return self.s1_hero_label_buf[0..self.s1_hero_label_len];
    }

    pub fn heroName(self: *const State) []const u8 {
        if (self.hero_name_len == 0 and self.s2_name_keys == null) return self.default_hero_name;
        return self.hero_name_buf[0..self.hero_name_len];
    }

    pub fn heroNameCharCount(self: *const State) usize {
        return std.unicode.utf8CountCodepoints(self.hero_name_buf[0..self.hero_name_len]) catch self.hero_name_len;
    }

    fn eraseLastHeroChar(self: *State) void {
        if (self.hero_name_len == 0) return;
        var pos = self.hero_name_len - 1;
        while (pos > 0 and (self.hero_name_buf[pos] & 0xC0) == 0x80) : (pos -= 1) {}
        self.hero_name_len = pos;
    }

    pub fn setNamingDefault(self: *State, name: []const u8) void {
        self.default_hero_name = name;
        const n = @min(name.len, max_hero_name_bytes);
        @memset(&self.hero_name_buf, 0);
        if (n > 0) @memcpy(self.hero_name_buf[0..n], name[0..n]);
        self.hero_name_len = n;
    }

    pub fn bootWithMovies() State {
        return .{ .phase = .movie, .movie_stage = .logo };
    }
    pub fn currentMovie(self: State) MovieSpec {
        if (self.s2_opening_media and self.movie_stage == .opening) return s2_opening;
        return movieSpec(self.movie_stage);
    }
    pub fn applyClearData(self: *State, unlocks: clear_data.GalleryUnlocks, ending: clear_data.EndingKind) void {
        self.gallery_enabled = true;
        self.gallery_state = gallery.State.init(unlocks, ending);
    }

    pub fn ready(self: *State, summaries: [slots.count]slots.Summary) void {
        self.summaries = summaries;
        for (summaries) |entry| if (entry.status == .ready or entry.status == .backup) {
            self.selection = 0;
            return;
        };
    }
    pub fn advanceFrame(self: *State, input: Input) Effect {
        if (input.any()) return self.tick(input);
        switch (self.phase) {
            .movie => {
                self.movie_tick += 1;
                const spec = self.currentMovie();
                if (self.movie_tick >= spec.ticks_60hz) {
                    self.movie_tick = 0;
                    if (self.s2_opening_media and self.movie_stage == .opening) {
                        // Hold the terminal frame until presentation draws it.
                        self.movie_tick = spec.ticks_60hz - 1;
                    } else if (spec.next) |next_stage| {
                        self.movie_stage = next_stage;
                    } else {
                        self.phase = .title;
                        self.title_idle_ticks = 0;
                    }
                }
            },
            .title => {
                self.title_ticks +%= 1;
                if (self.attract_idle_limit != 0) {
                    self.title_idle_ticks += 1;
                    if (self.title_idle_ticks >= self.attract_idle_limit) {
                        self.phase = .movie;
                        self.movie_stage = .attract;
                        self.movie_tick = 0;
                        self.title_idle_ticks = 0;
                    }
                }
            },
            .saves, .hero_name, .episode_confirm, .gallery => self.title_ticks +%= 1,
            .playing => {},
        }
        return .none;
    }

    pub fn finishS2OpeningPresentation(self: *State, frame_index: usize) bool {
        if (!self.s2_opening_media or self.phase != .movie or self.movie_stage != .opening or
            frame_index != s2_opening.frames - 1 or self.movie_tick < s2_opening.ticks_60hz - 1) return false;
        self.phase = .title;
        self.movie_tick = 0;
        self.title_idle_ticks = 0;
        return true;
    }

    pub fn tick(self: *State, sample: Input) Effect {
        var input = sample;
        if (self.s2_name_keys != null) {
            // The portable controller delivers button edges and directional
            // navigation separately, like GAME+1120 vs direction repeat.
            // Never let END answer the next prompt before release.
            const held: u3 = @as(u3, @intFromBool(sample.erase or sample.cancel)) |
                (@as(u3, @intFromBool(sample.confirm)) << 1) |
                (@as(u3, @intFromBool(sample.shortcut)) << 2);
            const fresh = held & ~self.s2_edges;
            self.s2_edges = held;
            input.erase = sample.erase and fresh & 1 != 0;
            input.cancel = sample.cancel and fresh & 1 != 0;
            input.confirm = fresh & 2 != 0;
            input.shortcut = fresh & 4 != 0;
            // Raw OS text is not a physical key on the US BOOT24 board.
            input.text = "";
        }
        if (input.any()) self.title_idle_ticks = 0;
        if (self.phase == .movie) {
            if (input.any()) {
                self.phase = .title;
                self.movie_tick = 0;
            }
            return .none;
        }
        if (self.phase == .playing) return .none;
        if (self.phase == .title and self.awaiting_start) {
            if (input.confirm) self.awaiting_start = false;
            return .none;
        }
        if (self.phase == .hero_name) {
            if (self.s2_name_keys) |profile| return self.tickS2Name(profile, input);
            return self.tickHeroName(input);
        }
        const move_up = input.up or input.left;
        const move_down = input.down or input.right;
        if (self.phase == .episode_confirm) {
            if (input.cancel) {
                self.phase = .title;
            } else if (move_up or move_down) {
                self.yes = !self.yes;
            } else if (input.confirm) {
                self.phase = if (self.yes) .playing else .title;
                if (self.yes) return if (self.opening_context) .start_opening else .start_episode;
            }
            return .none;
        }
        if (self.phase == .gallery) {
            const ge = self.gallery_state.step(self.gallery_catalog, .{
                .up = input.up,
                .down = input.down,
                .left = input.left,
                .right = input.right,
                .confirm = input.confirm,
                .cancel = input.cancel,
            });
            self.gallery_effect = ge;
            if (ge == .exit_gallery) {
                self.phase = .title;
                self.message = "";
                return .none;
            }
            if (ge != .none) return .gallery_action;
            return .none;
        }
        const selection = if (self.phase == .saves) &self.slot else &self.selection;
        const title_count: usize = if (self.gallery_enabled) 4 else 3;
        const count: usize = if (self.phase == .saves) slots.count else title_count;
        if (input.cancel) {
            self.phase = .title;
            self.message = "";
            return .none;
        }
        if (move_up) selection.* = (selection.* + count - 1) % count;
        if (move_down) selection.* = (selection.* + 1) % count;
        if (!input.confirm) return .none;
        self.message = "";
        if (self.phase == .saves) {
            switch (self.summaries[self.slot].status) {
                .ready, .backup => return .load,
                .empty => self.message = "This slot is empty.",
                .future => self.message = "This save needs a newer game version.",
                .damaged => self.message = "This save and its backup could not be read.",
            }
            return .none;
        }
        switch (self.selection) {
            0 => {
                self.phase = .saves;
                return .inspect;
            },
            1 => {
                if (self.opening_context) {
                    self.phase = .hero_name;
                    if (self.s2_name_keys != null) {
                        self.s2_name = .{};
                        self.s2_named = null;
                        self.s2_prompt = .board;
                        self.hero_name_buf = @splat(0);
                        self.hero_name_len = 0;
                        return .none;
                    }
                    self.name_cursor_row = 6;
                    self.name_cursor_col = 6;
                } else {
                    self.phase = .episode_confirm;
                    self.yes = false;
                }
            },
            2 => {
                if (self.gallery_enabled) {
                    self.phase = .gallery;
                    self.gallery_state.phase = .menu;
                    self.gallery_effect = .none;
                    return .none;
                }
                return .quit;
            },
            else => return .quit,
        }
        return .none;
    }

    // Portable selection/confirmation. No optical, original window/cursor
    // callback, finalizer, play-clock post, or random draw is implied here.
    fn tickS2Name(self: *State, profile: *const native_names.Profile, input: Input) Effect {
        switch (self.s2_prompt) {
            .board => {
                const key: native_names.Key = if (input.cancel or input.erase) .erase else if (input.confirm) .confirm else if (input.shortcut) .shortcut_end else if (input.up) .up else if (input.down) .down else if (input.right) .right else if (input.left) .left else return .none;
                const change = self.s2_name.apply(profile, key) catch |err| {
                    self.message = switch (err) {
                        error.RandomNameHeld => "Choose a name. The original random-name draw is unavailable.",
                        error.UnboundS2NameGlyph => "This symbol cannot be saved. Choose another.",
                        error.S2NameFull => "The name already has eight characters.",
                        else => "The original name board is unavailable.",
                    };
                    return .none;
                };
                self.message = "";
                const draft = self.s2_name.draft.toText() catch return .none;
                @memset(&self.hero_name_buf, 0);
                const draft_n = @min(draft.len, max_hero_name_bytes);
                @memcpy(self.hero_name_buf[0..draft_n], draft.bytes[0..draft_n]);
                self.hero_name_len = draft_n;
                if (change == .confirm_name) {
                    self.s2_prompt = .confirm_name;
                    self.yes = true;
                }
            },
            .confirm_name => {
                if (input.confirm and self.yes) {
                    self.s2_named = self.s2_name.draft;
                    self.s2_prompt = .import_save;
                    self.yes = false; // BOOT24's default row is NO.
                    self.message = "";
                } else if (input.confirm or input.cancel or input.erase) {
                    self.s2_prompt = .board;
                    self.s2_named = null;
                    // 801636E8/F0 reopens the board at (0,0), retaining the draft.
                    self.s2_name.position = .{};
                    self.message = "";
                } else if (input.up or input.down) self.yes = !self.yes;
            },
            .import_save => {
                if (input.confirm and self.yes) {
                    if (self.s1_clear_data_available) {
                        if (self.s2_named == null) return .none;
                        self.s1_import_requested = true;
                        self.phase = .playing;
                        return .start_opening;
                    }
                    self.message = "Suikoden I save import is not available.";
                } else if (input.confirm or ((input.cancel or input.erase) and !input.up and !input.down)) {
                    // The original cancel resolves to NO; portable launch
                    // never opens a card or claims the original callback.
                    if (self.s2_named == null) return .none;
                    self.s1_import_requested = false;
                    self.yes = false;
                    self.phase = .playing;
                    return .start_opening;
                } else if (input.up or input.down) {
                    self.yes = !self.yes;
                    self.message = "";
                }
            },
        }
        return .none;
    }

    fn tickHeroName(self: *State, input: Input) Effect {
        var idx: usize = 0;
        while (idx < input.text.len) {
            const seq_len = std.unicode.utf8ByteSequenceLength(input.text[idx]) catch {
                idx += 1;
                continue;
            };
            if (idx + seq_len > input.text.len) break;
            const slice = input.text[idx .. idx + seq_len];
            idx += seq_len;
            const cp = std.unicode.utf8Decode(slice) catch continue;
            if (cp < 32 or cp == 127) continue;
            if (self.heroNameCharCount() < max_hero_name and self.hero_name_len + seq_len <= max_hero_name_bytes) {
                @memcpy(self.hero_name_buf[self.hero_name_len .. self.hero_name_len + seq_len], slice);
                self.hero_name_len += seq_len;
            }
        }
        if (input.erase and self.hero_name_len > 0) {
            self.eraseLastHeroChar();
            return .none;
        }
        if (input.cancel) {
            if (self.hero_name_len > 0) {
                self.eraseLastHeroChar();
            } else {
                self.phase = .title;
            }
            return .none;
        }
        if (input.up) self.name_cursor_row = (self.name_cursor_row + name_rows - 1) % name_rows;
        if (input.down) self.name_cursor_row = (self.name_cursor_row + 1) % name_rows;
        if (self.name_cursor_row == 6) {
            if (input.left or input.right) {
                self.name_cursor_col = if (self.name_cursor_col < 6) 6 else 0;
            }
        } else {
            const row_len = rowCharCount(self.name_cursor_row);
            if (self.name_cursor_col >= row_len) self.name_cursor_col = row_len - 1;
            if (input.left) self.name_cursor_col = (self.name_cursor_col + row_len - 1) % row_len;
            if (input.right) self.name_cursor_col = (self.name_cursor_col + 1) % row_len;
        }
        if (!input.confirm) return .none;
        if (self.name_cursor_row == 6) {
            if (self.name_cursor_col < 6) {
                self.eraseLastHeroChar();
                return .none;
            }
            if (self.hero_name_len == 0) self.setNamingDefault(self.default_hero_name);
            self.phase = .playing;
            return .start_opening;
        }
        const ch = name_grid[self.name_cursor_row][self.name_cursor_col];
        if (ch != ' ' and self.heroNameCharCount() < max_hero_name and self.hero_name_len < max_hero_name_bytes) {
            self.hero_name_buf[self.hero_name_len] = ch;
            self.hero_name_len += 1;
            if (self.heroNameCharCount() == max_hero_name) {
                self.name_cursor_row = 6;
                self.name_cursor_col = 6;
            }
        }
        return .none;
    }

    pub fn rowCharCount(row: usize) usize {
        return if (row == 4) 10 else name_cols;
    }
};

test "title gallery stays hidden by default and unlocks 4th menu item on clear data" {
    // Default 3-item menu: index 2 is Quit.
    var classic: State = .{ .selection = 2 };
    try std.testing.expectEqual(Effect.quit, classic.tick(.{ .confirm = true }));

    // Unlocked via clear_data: index 2 enters Gallery, index 3 is Quit.
    var unlocked: State = .{ .selection = 2 };
    unlocked.applyClearData(.allUnlocked(), .full_108_stars);
    try std.testing.expectEqual(Effect.none, unlocked.tick(.{ .confirm = true }));
    try std.testing.expectEqual(@as(@TypeOf(unlocked.phase), .gallery), unlocked.phase);

    // Sound Mode -> Play Track 1 -> Cancel back to Gallery menu -> Cancel back to Title
    try std.testing.expectEqual(Effect.none, unlocked.tick(.{ .confirm = true }));
    try std.testing.expectEqual(Effect.gallery_action, unlocked.tick(.{ .confirm = true }));
    try std.testing.expectEqual(gallery.Effect{ .play_bgm = 0 }, unlocked.gallery_effect);
    try std.testing.expectEqual(Effect.gallery_action, unlocked.tick(.{ .cancel = true }));
    try std.testing.expectEqual(gallery.Effect.stop_bgm, unlocked.gallery_effect);
    try std.testing.expectEqual(Effect.none, unlocked.tick(.{ .cancel = true }));
    try std.testing.expectEqual(@as(@TypeOf(unlocked.phase), .title), unlocked.phase);

    // Selecting row 3 quits cleanly.
    _ = unlocked.tick(.{ .down = true });
    try std.testing.expectEqual(@as(usize, 3), unlocked.selection);
    try std.testing.expectEqual(Effect.quit, unlocked.tick(.{ .confirm = true }));
}

test "retail S2 opening uses its own last frame and waits for a draw" {
    var s2 = State{ .phase = .movie, .movie_stage = .opening, .s2_opening_media = true };
    try std.testing.expectEqualStrings("s2-opening", s2.currentMovie().id);
    try std.testing.expect(!s2.finishS2OpeningPresentation(2376)); // too early
    s2.movie_tick = s2_opening.ticks_60hz - 2;
    for (0..10) |_| _ = s2.advanceFrame(.{});
    try std.testing.expect(s2.phase == .movie);
    try std.testing.expectEqual(@as(u32, 2376), s2.currentMovie().frameAtTick(s2.movie_tick));
    try std.testing.expect(!s2.finishS2OpeningPresentation(2375));
    try std.testing.expect(!s2.finishS2OpeningPresentation(2377)); // first disc tail frame
    try std.testing.expect(s2.finishS2OpeningPresentation(2376));
    try std.testing.expect(s2.phase == .title);
    try std.testing.expect(!s2.finishS2OpeningPresentation(2376));

    var s1 = State{ .phase = .movie, .movie_stage = .opening };
    try std.testing.expectEqualStrings("opening", s1.currentMovie().id);
    s1.movie_tick = s1.currentMovie().ticks_60hz - 1;
    _ = s1.advanceFrame(.{});
    try std.testing.expect(s1.phase == .title);
}

test "S2 import_save accepts Yes only when S1 Clear Data is available" {
    const dummy_profile = native_names.Profile{
        .rows = @splat(@splat(0)),
        .widths = native_names.widths,
    };
    const dummy_draft: native_names.Draft = .{};

    // Without S1 clear data: Yes is blocked with informative message.
    var blocked = State{
        .opening_context = true,
        .phase = .hero_name,
        .s2_name_keys = &dummy_profile,
        .s2_named = dummy_draft,
        .s2_prompt = .import_save,
        .yes = true,
    };
    try std.testing.expectEqual(Effect.none, blocked.tick(.{ .confirm = true }));
    try std.testing.expectEqualStrings("Suikoden I save import is not available.", blocked.message);
    try std.testing.expect(!blocked.s1_import_requested);

    // With S1 clear data: Yes triggers start_opening with s1_import_requested = true.
    var ready_state = State{
        .opening_context = true,
        .phase = .hero_name,
        .s2_name_keys = &dummy_profile,
        .s2_named = dummy_draft,
        .s2_prompt = .import_save,
        .yes = true,
    };
    ready_state.setS1ClearDataAvailable("Tir", true);
    try std.testing.expectEqualStrings("Tir", ready_state.s1HeroLabel());
    try std.testing.expectEqual(Effect.start_opening, ready_state.tick(.{ .confirm = true }));
    try std.testing.expect(ready_state.s1_import_requested);
    try std.testing.expectEqual(@as(@TypeOf(ready_state.phase), .playing), ready_state.phase);
}

test "title hero_name supports multi-byte UTF-8 Japanese names up to 8 codepoints with codepoint-safe erase" {
    var st = State{ .opening_context = true, .phase = .hero_name, .hero_name_len = 0 };
    _ = st.tick(.{ .text = "ぼっちゃん" });
    try std.testing.expectEqualStrings("ぼっちゃん", st.heroName());
    try std.testing.expectEqual(@as(usize, 5), st.heroNameCharCount());
    try std.testing.expect(std.unicode.utf8ValidateSlice(st.heroName()));

    // Erase deletes one full 3-byte codepoint ("ん"), leaving valid UTF-8.
    _ = st.tick(.{ .erase = true });
    try std.testing.expectEqualStrings("ぼっちゃ", st.heroName());
    try std.testing.expectEqual(@as(usize, 4), st.heroNameCharCount());
    try std.testing.expect(std.unicode.utf8ValidateSlice(st.heroName()));

    // Enforces 8 codepoint cap even when UTF-8 spans 24 bytes (beyond old 8-byte cap).
    st.hero_name_len = 0;
    _ = st.tick(.{ .text = "ティルマクドールあ" });
    try std.testing.expectEqualStrings("ティルマクドール", st.heroName());
    try std.testing.expectEqual(@as(usize, 8), st.heroNameCharCount());
    try std.testing.expectEqual(@as(usize, 24), st.heroName().len);
    try std.testing.expectEqual(Effect.start_opening, st.tick(.{ .confirm = true }));
}
