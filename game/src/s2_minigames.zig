//! Dedicated Suikoden II minigame state machines triggered by SLUS_009.58
//! Region-13 overlays:
//!   * Selector 6  (`CDROM/140_HONP/FISHING.BIN`)  — Yam Koo's Fishing
//!   * Selector 20 (`CDROM/140_HONP/RBATTLE.BIN`)  — Hai Yo's Cook-Off
//!   * Selector 46 (`CDROM/140_HONP/MOGURA.BIN`)   — Whack-a-Mole
//!   * Selector 47 (`CDROM/140_HONP/ODORIKO.BIN`)  — Karen's Dance
//!   * Selector 48 (`CDROM/140_HONP/KIKORI.BIN`)   — Rope Climbing
const std = @import("std");
const field = @import("field");

pub const Kind = enum {
    cook_off,
    dance,
    fishing,
    whack_a_mole,
    rope_climb,
};

pub const Input = struct {
    direction: ?field.Direction = null,
    confirm: bool = false,
    cancel: bool = false,
};

pub const Result = struct {
    won: bool,
    potch_reward: u32 = 0,
    score: u16 = 0,
};

pub const Phase = enum {
    intro,
    active,
    result,
};

const CookDish = struct {
    name: []const u8,
    base_score: u8,
    savory: u8,
    sweet: u8,
};

const appetizers = [_]CookDish{
    .{ .name = "Tamago-Yaki", .base_score = 3, .savory = 3, .sweet = 2 },
    .{ .name = "Salad", .base_score = 3, .savory = 2, .sweet = 1 },
    .{ .name = "Gyoza", .base_score = 4, .savory = 4, .sweet = 1 },
    .{ .name = "Ohitashi", .base_score = 3, .savory = 3, .sweet = 1 },
};

const mains = [_]CookDish{
    .{ .name = "Ramen", .base_score = 4, .savory = 4, .sweet = 1 },
    .{ .name = "Fried Rice", .base_score = 4, .savory = 4, .sweet = 1 },
    .{ .name = "Steak", .base_score = 5, .savory = 5, .sweet = 1 },
    .{ .name = "Tempura", .base_score = 4, .savory = 4, .sweet = 2 },
};

const desserts = [_]CookDish{
    .{ .name = "Ice Cream", .base_score = 4, .savory = 1, .sweet = 5 },
    .{ .name = "Pudding", .base_score = 4, .savory = 1, .sweet = 4 },
    .{ .name = "Cake", .base_score = 5, .savory = 1, .sweet = 5 },
    .{ .name = "Fruit Punch", .base_score = 3, .savory = 1, .sweet = 4 },
};

const fish_table = [_]struct { name: []const u8, reward: u32, difficulty: u8 }{
    .{ .name = "Small Fish", .reward = 50, .difficulty = 2 },
    .{ .name = "Carp", .reward = 150, .difficulty = 3 },
    .{ .name = "Salmon", .reward = 400, .difficulty = 4 },
    .{ .name = "Giant Bass", .reward = 1200, .difficulty = 5 },
};

pub const Session = struct {
    kind: Kind,
    selector: u8,
    phase: Phase = .intro,
    rng: u32,
    ticks: u32 = 0,
    cursor: u8 = 0,
    score: u16 = 0,
    opponent_score: u16 = 0,
    stage: u8 = 0,
    // Cook-Off state (3 courses: appetizer, main, dessert)
    cook_picks: [3]u8 = .{ 0, 0, 0 },
    // Dance state (sequence of directions to repeat)
    dance_seq: [8]field.Direction = @splat(.down),
    dance_len: u8 = 4,
    dance_pos: u8 = 0,
    dance_showing: bool = true,
    // Fishing state (cast -> waiting -> bite -> reeling)
    fish_stage: enum { ready, waiting, biting, reeling } = .ready,
    fish_wait: u16 = 0,
    fish_progress: u8 = 0,
    fish_tension: u8 = 0,
    fish_index: u8 = 0,
    // Whack-a-Mole state (4 directional holes + center)
    mole_hole: u8 = 0,
    mole_timer: u16 = 0,
    mole_remaining_ticks: u16 = 360,
    // Rope Climbing state (height 0..100 vs rival height)
    climb_height: u8 = 0,
    rival_height: u8 = 0,
    climb_last_left: bool = false,
    outcome: ?Result = null,
    status_buf: [96]u8 = @splat(0),
    status_len: usize = 0,

    pub fn init(kind: Kind, selector: u8, seed: u32) Session {
        var s = Session{
            .kind = kind,
            .selector = selector,
            .rng = if (seed == 0) 0x52_32_19_98 else seed,
        };
        switch (kind) {
            .cook_off => s.setStatus("Hai Yo's Cook-Off! Select Appetizer, Main, and Dessert.", .{}),
            .dance => {
                s.generateDanceSequence(4);
                s.setStatus("Karen's Dance! Watch the steps, then repeat them.", .{});
            },
            .fishing => s.setStatus("Yam Koo's Fishing! Press Confirm to cast your line.", .{}),
            .whack_a_mole => s.setStatus("Whack-a-Mole! Match the mole's direction to score 10+ hits.", .{}),
            .rope_climb => s.setStatus("Rope Climbing! Alternate Left and Right to reach the top!", .{}),
        }
        return s;
    }

    pub fn title(self: *const Session) []const u8 {
        return switch (self.kind) {
            .cook_off => "Hai Yo's Cook-Off",
            .dance => "Karen's Dance",
            .fishing => "Yam Koo's Fishing",
            .whack_a_mole => "Whack-a-Mole",
            .rope_climb => "Rope Climbing",
        };
    }

    pub fn statusText(self: *const Session) []const u8 {
        return self.status_buf[0..self.status_len];
    }

    pub fn currentCookDishName(self: *const Session) []const u8 {
        const list = switch (self.stage) {
            0 => &appetizers,
            1 => &mains,
            else => &desserts,
        };
        return list[self.cursor % list.len].name;
    }

    fn nextRand(self: *Session) u15 {
        self.rng = self.rng *% 1103515245 +% 12345;
        return @intCast((self.rng >> 16) & 0x7fff);
    }

    fn setStatus(self: *Session, comptime fmt: []const u8, args: anytype) void {
        const slice = std.fmt.bufPrint(&self.status_buf, fmt, args) catch "";
        self.status_len = slice.len;
    }

    fn generateDanceSequence(self: *Session, len: u8) void {
        const dirs = [_]field.Direction{ .up, .down, .left, .right };
        self.dance_len = @min(len, @as(u8, @intCast(self.dance_seq.len)));
        for (0..self.dance_len) |i| {
            self.dance_seq[i] = dirs[self.nextRand() % 4];
        }
        self.dance_pos = 0;
        self.dance_showing = true;
    }

    fn finish(self: *Session, won: bool, potch_reward: u32) void {
        self.outcome = .{
            .won = won,
            .potch_reward = potch_reward,
            .score = self.score,
        };
        self.phase = .result;
    }

    /// Returns a completed Result once the player acknowledges the result screen
    /// or cancels out of the minigame.
    pub fn tick(self: *Session, input: Input) ?Result {
        self.ticks +|= 1;
        switch (self.phase) {
            .intro => {
                if (input.cancel) {
                    return .{ .won = false, .potch_reward = 0, .score = 0 };
                }
                if (input.confirm) {
                    self.phase = .active;
                    switch (self.kind) {
                        .cook_off => self.setStatus("Course 1/3 (Appetizer): {s}", .{self.currentCookDishName()}),
                        .dance => {
                            self.dance_showing = false;
                            self.setStatus("Repeat step 1/{d}!", .{self.dance_len});
                        },
                        .fishing => {
                            self.fish_stage = .waiting;
                            self.fish_wait = 15 + @as(u16, self.nextRand() % 20);
                            self.fish_index = @intCast(self.nextRand() % fish_table.len);
                            self.setStatus("Line cast! Wait for a bite...", .{});
                        },
                        .whack_a_mole => {
                            self.mole_hole = @intCast(self.nextRand() % 4);
                            self.mole_timer = 24;
                            self.setStatus("Mole popped up! Hits: 0/10", .{});
                        },
                        .rope_climb => {
                            self.setStatus("Climb! Height: 0/100 (Rival: 0)", .{});
                        },
                    }
                }
                return null;
            },
            .result => {
                if (input.confirm or input.cancel) {
                    return self.outcome orelse .{ .won = false };
                }
                return null;
            },
            .active => {
                if (input.cancel) {
                    self.finish(false, 0);
                    return self.outcome;
                }
                switch (self.kind) {
                    .cook_off => self.tickCookOff(input),
                    .dance => self.tickDance(input),
                    .fishing => self.tickFishing(input),
                    .whack_a_mole => self.tickWhackAMole(input),
                    .rope_climb => self.tickRopeClimb(input),
                }
                return null;
            },
        }
    }

    fn tickCookOff(self: *Session, input: Input) void {
        if (input.direction) |dir| {
            if (dir == .up or dir == .left) {
                self.cursor = if (self.cursor == 0) 3 else self.cursor - 1;
            } else {
                self.cursor = (self.cursor + 1) % 4;
            }
            const course = switch (self.stage) {
                0 => "Appetizer",
                1 => "Main",
                else => "Dessert",
            };
            self.setStatus("Course {d}/3 ({s}): {s}", .{ self.stage + 1, course, self.currentCookDishName() });
        }
        if (input.confirm) {
            self.cook_picks[self.stage] = self.cursor % 4;
            self.stage += 1;
            self.cursor = 0;
            if (self.stage < 3) {
                const course = if (self.stage == 1) "Main" else "Dessert";
                self.setStatus("Course {d}/3 ({s}): {s}", .{ self.stage + 1, course, self.currentCookDishName() });
                return;
            }
            // Score all 3 courses across 4 judges (0..5 each, max 60).
            const d0 = appetizers[self.cook_picks[0]];
            const d1 = mains[self.cook_picks[1]];
            const d2 = desserts[self.cook_picks[2]];
            var player_total: u16 = 0;
            var rival_total: u16 = 0;
            for (0..4) |judge| {
                const prefers_sweet = (judge % 2) == 1;
                const j_app: u16 = @min(@as(u16, d0.base_score) + @as(u16, if (prefers_sweet) d0.sweet else d0.savory) / 2, @as(u16, 5));
                const j_main: u16 = @min(@as(u16, d1.base_score) + @as(u16, if (prefers_sweet) d1.sweet else d1.savory) / 2, @as(u16, 5));
                const j_des: u16 = @min(@as(u16, d2.base_score) + @as(u16, if (prefers_sweet) d2.sweet else d2.savory) / 2, @as(u16, 5));
                player_total += j_app + j_main + j_des;
                rival_total += 9 + @as(u16, self.nextRand() % 5);
            }
            self.score = player_total;
            self.opponent_score = rival_total;
            const won = player_total >= rival_total;
            if (won) {
                self.setStatus("Cook-Off Victory! Score {d} vs {d} (+1000 potch)", .{ player_total, rival_total });
                self.finish(true, 1000);
            } else {
                self.setStatus("Cook-Off Defeat! Score {d} vs {d}.", .{ player_total, rival_total });
                self.finish(false, 0);
            }
        }
    }

    fn tickDance(self: *Session, input: Input) void {
        const dir = input.direction orelse return;
        const expected = self.dance_seq[self.dance_pos];
        if (dir == expected) {
            self.score += 10;
            self.dance_pos += 1;
            if (self.dance_pos >= self.dance_len) {
                self.stage += 1;
                if (self.stage >= 3) {
                    self.setStatus("Perfect Dance! Score {d} (+500 potch)", .{self.score});
                    self.finish(true, 500);
                } else {
                    self.generateDanceSequence(4 + self.stage);
                    self.dance_showing = false;
                    self.setStatus("Stage {d}/3! Repeat {d} steps.", .{ self.stage + 1, self.dance_len });
                }
            } else {
                self.setStatus("Good! Step {d}/{d}.", .{ self.dance_pos + 1, self.dance_len });
            }
        } else {
            self.setStatus("Missed step {d}! Final score: {d}.", .{ self.dance_pos + 1, self.score });
            self.finish(false, 0);
        }
    }

    fn tickFishing(self: *Session, input: Input) void {
        switch (self.fish_stage) {
            .ready => {
                if (input.confirm) {
                    self.fish_stage = .waiting;
                    self.fish_wait = 10;
                }
            },
            .waiting => {
                if (self.fish_wait > 0) {
                    self.fish_wait -= 1;
                } else {
                    self.fish_stage = .biting;
                    self.fish_wait = 30;
                    self.setStatus("A bite! Press Confirm now to hook it!", .{});
                }
            },
            .biting => {
                if (input.confirm) {
                    self.fish_stage = .reeling;
                    self.fish_progress = 20;
                    self.fish_tension = 10;
                    self.setStatus("Hooked! Reel in with Confirm!", .{});
                } else if (self.fish_wait > 0) {
                    self.fish_wait -= 1;
                } else {
                    self.setStatus("The fish got away!", .{});
                    self.finish(false, 0);
                }
            },
            .reeling => {
                const fish = fish_table[self.fish_index % fish_table.len];
                if (input.confirm) {
                    self.fish_progress +|= 25;
                    self.fish_tension +|= fish.difficulty * 3;
                } else {
                    self.fish_tension -|= 4;
                }
                if (self.fish_tension >= 100) {
                    self.setStatus("The line snapped!", .{});
                    self.finish(false, 0);
                    return;
                }
                if (self.fish_progress >= 100) {
                    self.score = @intCast(fish.reward);
                    self.setStatus("Caught a {s}! (+{d} potch)", .{ fish.name, fish.reward });
                    self.finish(true, fish.reward);
                } else {
                    self.setStatus("Reeling {s}: {d}% (Tension {d}%)", .{ fish.name, self.fish_progress, self.fish_tension });
                }
            },
        }
    }

    fn tickWhackAMole(self: *Session, input: Input) void {
        if (self.mole_remaining_ticks == 0) {
            const won = self.score >= 10;
            if (won) {
                self.setStatus("Whack-a-Mole Clear! {d} hits (+300 potch)", .{self.score});
                self.finish(true, 300);
            } else {
                self.setStatus("Time up! Only {d}/10 hits.", .{self.score});
                self.finish(false, 0);
            }
            return;
        }
        self.mole_remaining_ticks -= 1;
        if (input.direction) |dir| {
            const hit_hole: u8 = switch (dir) {
                .up => 0,
                .down => 1,
                .left => 2,
                .right => 3,
            };
            if (hit_hole == self.mole_hole) {
                self.score += 1;
                self.mole_hole = @intCast(self.nextRand() % 4);
                self.mole_timer = 24;
                self.setStatus("Whack! Hits: {d}/10", .{self.score});
                if (self.score >= 10) {
                    self.setStatus("Whack-a-Mole Clear! {d} hits (+300 potch)", .{self.score});
                    self.finish(true, 300);
                    return;
                }
            }
        }
        if (self.mole_timer > 0) {
            self.mole_timer -= 1;
        } else {
            self.mole_hole = @intCast(self.nextRand() % 4);
            self.mole_timer = 24;
        }
    }

    fn tickRopeClimb(self: *Session, input: Input) void {
        if (input.direction) |dir| {
            if (dir == .left and !self.climb_last_left) {
                self.climb_height +|= 10;
                self.climb_last_left = true;
            } else if (dir == .right and self.climb_last_left) {
                self.climb_height +|= 10;
                self.climb_last_left = false;
            } else if (dir == .up) {
                self.climb_height +|= 6;
            }
        } else if (input.confirm) {
            self.climb_height +|= 8;
        }
        if ((self.ticks % 3) == 0) {
            self.rival_height +|= 2;
        }
        self.score = self.climb_height;
        self.opponent_score = self.rival_height;
        if (self.climb_height >= 100) {
            self.setStatus("First to the summit! (+400 potch)", .{});
            self.finish(true, 400);
        } else if (self.rival_height >= 100) {
            self.setStatus("Rival reached the top first! ({d}/100)", .{self.climb_height});
            self.finish(false, 0);
        } else {
            self.setStatus("Climb! Height: {d}/100 (Rival: {d})", .{ self.climb_height, self.rival_height });
        }
    }
};

test "all five Suikoden II minigames complete cleanly with deterministic outcomes" {
    const t = std.testing;

    // 1. Hai Yo's Cook-Off
    var cook = Session.init(.cook_off, 20, 42);
    try t.expect(cook.tick(.{ .confirm = true }) == null); // enter active
    try t.expect(cook.tick(.{ .direction = .down }) == null);
    try t.expect(cook.tick(.{ .confirm = true }) == null); // appetizer
    try t.expect(cook.tick(.{ .direction = .down }) == null);
    try t.expect(cook.tick(.{ .direction = .down }) == null);
    try t.expect(cook.tick(.{ .confirm = true }) == null); // Steak
    try t.expect(cook.tick(.{ .direction = .down }) == null);
    try t.expect(cook.tick(.{ .direction = .down }) == null);
    try t.expect(cook.tick(.{ .confirm = true }) == null); // Cake -> result
    try t.expectEqual(Phase.result, cook.phase);
    const cook_res = cook.tick(.{ .confirm = true }) orelse return error.MissingResult;
    try t.expect(cook_res.score > 0);

    // 2. Karen's Dance (complete all 3 stages)
    var dance = Session.init(.dance, 47, 7);
    try t.expect(dance.tick(.{ .confirm = true }) == null);
    while (dance.phase == .active) {
        const expected = dance.dance_seq[dance.dance_pos];
        _ = dance.tick(.{ .direction = expected });
    }
    try t.expectEqual(Phase.result, dance.phase);
    const dance_res = dance.tick(.{ .confirm = true }) orelse return error.MissingResult;
    try t.expect(dance_res.won);
    try t.expectEqual(@as(u32, 500), dance_res.potch_reward);

    // 3. Yam Koo's Fishing
    var fish = Session.init(.fishing, 6, 13);
    try t.expect(fish.tick(.{ .confirm = true }) == null);
    var wait_steps: usize = 0;
    while (fish.fish_stage == .waiting and wait_steps < 60) : (wait_steps += 1) {
        _ = fish.tick(.{});
    }
    try t.expectEqual(@TypeOf(fish.fish_stage).biting, fish.fish_stage);
    _ = fish.tick(.{ .confirm = true }); // hook
    while (fish.phase == .active) {
        _ = fish.tick(.{ .confirm = true });
    }
    const fish_res = fish.tick(.{ .confirm = true }) orelse return error.MissingResult;
    try t.expect(fish_res.won);
    try t.expect(fish_res.potch_reward >= 50);

    // 4. Whack-a-Mole
    var mole = Session.init(.whack_a_mole, 46, 99);
    try t.expect(mole.tick(.{ .confirm = true }) == null);
    const hole_dirs = [_]field.Direction{ .up, .down, .left, .right };
    while (mole.phase == .active) {
        _ = mole.tick(.{ .direction = hole_dirs[mole.mole_hole] });
    }
    const mole_res = mole.tick(.{ .confirm = true }) orelse return error.MissingResult;
    try t.expect(mole_res.won);
    try t.expectEqual(@as(u32, 300), mole_res.potch_reward);

    // 5. Rope Climbing
    var climb = Session.init(.rope_climb, 48, 17);
    try t.expect(climb.tick(.{ .confirm = true }) == null);
    var left_turn = true;
    while (climb.phase == .active) {
        _ = climb.tick(.{ .direction = if (left_turn) .left else .right });
        left_turn = !left_turn;
    }
    const climb_res = climb.tick(.{ .confirm = true }) orelse return error.MissingResult;
    try t.expect(climb_res.won);
    try t.expectEqual(@as(u32, 400), climb_res.potch_reward);
}
