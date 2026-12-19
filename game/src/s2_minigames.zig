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
    chinchirorin,
    trading_post,
    richmond_detective,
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

pub const CookDish = struct {
    name: []const u8,
    base_score: u8,
    savory: u8,
    sweet: u8,
    spicy: u8 = 2,
};

pub const JudgeProfile = struct {
    name: []const u8,
    taste_label: []const u8,
    pref: enum { savory, sweet, spicy, balanced },
};

pub const cook_judges = [4]JudgeProfile{
    .{ .name = "Viktor", .taste_label = "Savory/Spicy", .pref = .spicy },
    .{ .name = "Nanami", .taste_label = "Sweet", .pref = .sweet },
    .{ .name = "Flik", .taste_label = "Balanced", .pref = .balanced },
    .{ .name = "Sierra", .taste_label = "Rich/Savory", .pref = .savory },
};

pub const seasonings = [4][]const u8{ "Soy Sauce", "Sugar", "Salt", "Red Pepper" };

pub const appetizers = [_]CookDish{
    .{ .name = "Tamago-Yaki", .base_score = 3, .savory = 3, .sweet = 3, .spicy = 1 },
    .{ .name = "Salad", .base_score = 3, .savory = 2, .sweet = 2, .spicy = 1 },
    .{ .name = "Gyoza", .base_score = 4, .savory = 4, .sweet = 1, .spicy = 3 },
    .{ .name = "Ohitashi", .base_score = 3, .savory = 3, .sweet = 1, .spicy = 1 },
    .{ .name = "Vichyssoise", .base_score = 4, .savory = 3, .sweet = 3, .spicy = 1 },
    .{ .name = "Clam Chowder", .base_score = 4, .savory = 4, .sweet = 2, .spicy = 1 },
    .{ .name = "Sashimi", .base_score = 4, .savory = 5, .sweet = 1, .spicy = 2 },
    .{ .name = "Fried Tacos", .base_score = 4, .savory = 3, .sweet = 1, .spicy = 5 },
};

pub const mains = [_]CookDish{
    .{ .name = "Ramen", .base_score = 4, .savory = 4, .sweet = 1, .spicy = 3 },
    .{ .name = "Fried Rice", .base_score = 4, .savory = 4, .sweet = 1, .spicy = 2 },
    .{ .name = "Steak", .base_score = 5, .savory = 5, .sweet = 1, .spicy = 3 },
    .{ .name = "Tempura", .base_score = 4, .savory = 4, .sweet = 2, .spicy = 1 },
    .{ .name = "Curry Rice", .base_score = 4, .savory = 3, .sweet = 2, .spicy = 5 },
    .{ .name = "Hamburger", .base_score = 4, .savory = 5, .sweet = 2, .spicy = 2 },
    .{ .name = "Genghis Khan", .base_score = 5, .savory = 5, .sweet = 1, .spicy = 4 },
    .{ .name = "Roast Pork", .base_score = 5, .savory = 5, .sweet = 2, .spicy = 2 },
};

pub const desserts = [_]CookDish{
    .{ .name = "Ice Cream", .base_score = 4, .savory = 1, .sweet = 5, .spicy = 1 },
    .{ .name = "Pudding", .base_score = 4, .savory = 1, .sweet = 4, .spicy = 1 },
    .{ .name = "Cake", .base_score = 5, .savory = 1, .sweet = 5, .spicy = 1 },
    .{ .name = "Fruit Punch", .base_score = 3, .savory = 1, .sweet = 4, .spicy = 1 },
    .{ .name = "Shortcake", .base_score = 5, .savory = 1, .sweet = 5, .spicy = 1 },
    .{ .name = "Sorbet", .base_score = 4, .savory = 1, .sweet = 4, .spicy = 2 },
    .{ .name = "Sweet Bean Soup", .base_score = 4, .savory = 2, .sweet = 4, .spicy = 1 },
    .{ .name = "Fondue", .base_score = 4, .savory = 3, .sweet = 4, .spicy = 2 },
};

pub const TradeGood = struct { name: []const u8, base_price: u32, min_pct: u16, max_pct: u16 };
pub const trade_goods = [_]TradeGood{
    .{ .name = "Salt", .base_price = 120, .min_pct = 65, .max_pct = 150 },
    .{ .name = "Sugar", .base_price = 180, .min_pct = 70, .max_pct = 160 },
    .{ .name = "Wine", .base_price = 420, .min_pct = 60, .max_pct = 175 },
    .{ .name = "Mayonnaise", .base_price = 650, .min_pct = 55, .max_pct = 190 },
    .{ .name = "Crystal Ball", .base_price = 1400, .min_pct = 50, .max_pct = 210 },
    .{ .name = "Ancient Text", .base_price = 2200, .min_pct = 60, .max_pct = 200 },
    .{ .name = "Gold Bar", .base_price = 3800, .min_pct = 75, .max_pct = 165 },
    .{ .name = "Celadon Urn", .base_price = 5000, .min_pct = 50, .max_pct = 240 },
};

pub const RichmondCase = struct {
    star_name: []const u8,
    cost: u32,
    secret: []const u8,
};
pub const richmond_cases = [_]RichmondCase{
    .{ .star_name = "Flik", .cost = 500, .secret = "Still carries Odessa's ribbon; respects true courage over rank." },
    .{ .star_name = "Viktor", .cost = 500, .secret = "Lost North Window to Neclord; never parts with the Star Dragon Sword." },
    .{ .star_name = "Shu", .cost = 800, .secret = "Mathiu Silverberg's star pupil; tests resolve before offering strategy." },
    .{ .star_name = "Clive", .cost = 1000, .secret = "Howling Voice Guild gunner pursuing Elza across Matilda and Rockaxe." },
    .{ .star_name = "Sierra", .cost = 1200, .secret = "Coven Elder of Blue Moon Village; bears the True Moon Rune." },
    .{ .star_name = "Georg", .cost = 1500, .secret = "Former Six Great General of the Scarlet Moon Empire; loves cheesecake." },
};

pub const fish_table = [_]struct { name: []const u8, reward: u32, difficulty: u8 }{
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
    // Cook-Off state (3 courses x 8 recipes + 4 seasonings + 4 judge scorecards)
    cook_picks: [3]u8 = .{ 0, 0, 0 },
    cook_seasonings: [3]u8 = .{ 0, 0, 0 },
    seasoning_cursor: u8 = 0,
    judge_scores: [4]u8 = .{ 0, 0, 0, 0 },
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
    // Whack-a-Mole state (4 directional holes)
    mole_hole: u8 = 0,
    mole_timer: u16 = 0,
    mole_remaining_ticks: u16 = 360,
    // Rope Climbing state (height 0..100 vs rival height)
    climb_height: u8 = 0,
    rival_height: u8 = 0,
    climb_last_left: bool = false,
    // Chinchirorin state (3 dice player vs banker Tai Ho)
    dice_player: [3]u8 = .{ 1, 1, 1 },
    dice_banker: [3]u8 = .{ 1, 1, 1 },
    dice_wager: u32 = 500,
    // Trading Post state (regional prices & quick arbitrage profit)
    trade_prices: [trade_goods.len]u32 = .{ 120, 180, 420, 650, 1400, 2200, 3800, 5000 },
    trade_owned: [trade_goods.len]u8 = @splat(0),
    trade_profit: i32 = 0,
    // Richmond Investigation state
    case_revealed: bool = false,
    outcome: ?Result = null,
    status_buf: [128]u8 = @splat(0),
    status_len: usize = 0,

    pub fn init(kind: Kind, selector: u8, seed: u32) Session {
        var s = Session{
            .kind = kind,
            .selector = selector,
            .rng = if (seed == 0) 0x52_32_19_98 else seed,
        };
        switch (kind) {
            .cook_off => s.setStatus("Hai Yo's Cook-Off! Pick 3 courses + seasoning for 4 judges.", .{}),
            .dance => {
                s.generateDanceSequence(4);
                s.setStatus("Karen's Dance! Match each arrow prompt on the stage!", .{});
            },
            .fishing => s.setStatus("Yam Koo's Fishing! Press Confirm to cast your line.", .{}),
            .whack_a_mole => s.setStatus("Whack-a-Mole! Match the mole's hole to score 10+ hits.", .{}),
            .rope_climb => s.setStatus("Rope Climbing! Alternate Left and Right to reach the bell!", .{}),
            .chinchirorin => s.setStatus("Tai Ho's Chinchirorin! Wager 500 potch and roll 3 dice.", .{}),
            .trading_post => {
                s.rollRegionalTradePrices();
                s.setStatus("Trading Post! Buy low (green) & sell high (gold) across Dunan.", .{});
            },
            .richmond_detective => s.setStatus("Richmond's Agency! Choose a Star of Destiny to investigate.", .{}),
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
            .chinchirorin => "Tai Ho's Chinchirorin",
            .trading_post => "Dunan Trading Post",
            .richmond_detective => "Richmond's Investigations",
        };
    }

    pub fn statusText(self: *const Session) []const u8 {
        return self.status_buf[0..self.status_len];
    }

    pub fn currentCookList(self: *const Session) []const CookDish {
        return switch (self.stage) {
            0 => &appetizers,
            1 => &mains,
            else => &desserts,
        };
    }

    pub fn currentCookDishName(self: *const Session) []const u8 {
        const list = self.currentCookList();
        return list[self.cursor % list.len].name;
    }

    fn rollRegionalTradePrices(self: *Session) void {
        for (trade_goods, 0..) |g, i| {
            const span = @max(@as(u16, 1), g.max_pct - g.min_pct);
            const pct: u32 = g.min_pct + (self.nextRand() % span);
            self.trade_prices[i] = (g.base_price * pct) / 100;
        }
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
                        .chinchirorin => {
                            self.setStatus("Confirm: Roll 3 dice! (Wager: {d} potch)", .{self.dice_wager});
                        },
                        .trading_post => {
                            self.setStatus("Up/Down: Item  Left: Sell  Right/Confirm: Buy  Cancel: Leave", .{});
                        },
                        .richmond_detective => {
                            const c = richmond_cases[self.cursor % richmond_cases.len];
                            self.setStatus("Investigate {s} ({d} potch)? Confirm to hire Richmond.", .{ c.star_name, c.cost });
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
                    const reward: u32 = if (self.kind == .trading_post and self.trade_profit > 0) @intCast(self.trade_profit) else 0;
                    self.finish(reward > 0, reward);
                    return self.outcome;
                }
                switch (self.kind) {
                    .cook_off => self.tickCookOff(input),
                    .dance => self.tickDance(input),
                    .fishing => self.tickFishing(input),
                    .whack_a_mole => self.tickWhackAMole(input),
                    .rope_climb => self.tickRopeClimb(input),
                    .chinchirorin => self.tickChinchirorin(input),
                    .trading_post => self.tickTradingPost(input),
                    .richmond_detective => self.tickRichmond(input),
                }
                return null;
            },
        }
    }

    fn judgeDishScore(dish: CookDish, seasoning_idx: u8, judge: JudgeProfile) u8 {
        var savory: i16 = dish.savory;
        var sweet: i16 = dish.sweet;
        var spicy: i16 = dish.spicy;
        switch (seasoning_idx % 4) {
            0 => savory += 2, // Soy Sauce
            1 => sweet += 2, // Sugar
            2 => savory += 1, // Salt
            else => spicy += 2, // Red Pepper
        }
        const affinity: i16 = switch (judge.pref) {
            .savory => savory,
            .sweet => sweet,
            .spicy => spicy,
            .balanced => @divTrunc(savory + sweet + spicy, 3) + 1,
        };
        return @intCast(std.math.clamp(@as(i16, dish.base_score) + @divTrunc(affinity, 3), 1, 5));
    }

    fn tickCookOff(self: *Session, input: Input) void {
        const list_len: u8 = @intCast(self.currentCookList().len);
        if (input.direction) |dir| {
            switch (dir) {
                .up => self.cursor = if (self.cursor == 0) list_len - 1 else self.cursor - 1,
                .down => self.cursor = (self.cursor + 1) % list_len,
                .left => self.seasoning_cursor = if (self.seasoning_cursor == 0) 3 else self.seasoning_cursor - 1,
                .right => self.seasoning_cursor = (self.seasoning_cursor + 1) % 4,
            }
            const course = switch (self.stage) {
                0 => "Appetizer",
                1 => "Main",
                else => "Dessert",
            };
            self.setStatus("Course {d}/3 ({s}): {s} + {s}", .{ self.stage + 1, course, self.currentCookDishName(), seasonings[self.seasoning_cursor % 4] });
        }
        if (input.confirm) {
            self.cook_picks[self.stage] = self.cursor % list_len;
            self.cook_seasonings[self.stage] = self.seasoning_cursor % 4;
            self.stage += 1;
            self.cursor = 0;
            if (self.stage < 3) {
                const course = if (self.stage == 1) "Main" else "Dessert";
                self.setStatus("Course {d}/3 ({s}): {s} + {s}", .{ self.stage + 1, course, self.currentCookDishName(), seasonings[self.seasoning_cursor % 4] });
                return;
            }
            const d0 = appetizers[self.cook_picks[0] % appetizers.len];
            const d1 = mains[self.cook_picks[1] % mains.len];
            const d2 = desserts[self.cook_picks[2] % desserts.len];
            var player_total: u16 = 0;
            var rival_total: u16 = 0;
            for (cook_judges, 0..) |judge, ji| {
                const j_sum: u8 = judgeDishScore(d0, self.cook_seasonings[0], judge) +
                    judgeDishScore(d1, self.cook_seasonings[1], judge) +
                    judgeDishScore(d2, self.cook_seasonings[2], judge);
                self.judge_scores[ji] = j_sum;
                player_total += j_sum;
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

    fn evaluateDiceRoll(dice: [3]u8) struct { rank: i16, mult: u32, label: []const u8 } {
        var s = dice;
        if (s[0] > s[1]) std.mem.swap(u8, &s[0], &s[1]);
        if (s[1] > s[2]) std.mem.swap(u8, &s[1], &s[2]);
        if (s[0] > s[1]) std.mem.swap(u8, &s[0], &s[1]);
        if (s[0] == 1 and s[1] == 1 and s[2] == 1) return .{ .rank = 100, .mult = 5, .label = "Pinzoro (1-1-1, 5x!)" };
        if (s[0] == s[1] and s[1] == s[2]) return .{ .rank = 80 + s[0], .mult = 3, .label = "Triple Storm (3x!)" };
        if (s[0] == 4 and s[1] == 5 and s[2] == 6) return .{ .rank = 70, .mult = 2, .label = "4-5-6 Instant Win (2x!)" };
        if (s[0] == 1 and s[1] == 2 and s[2] == 3) return .{ .rank = -10, .mult = 2, .label = "1-2-3 Instant Loss!" };
        if (s[0] == s[1]) return .{ .rank = s[2], .mult = 1, .label = "Point" };
        if (s[1] == s[2]) return .{ .rank = s[0], .mult = 1, .label = "Point" };
        return .{ .rank = 0, .mult = 1, .label = "Bust (No Pair)" };
    }

    fn tickChinchirorin(self: *Session, input: Input) void {
        if (input.direction) |dir| {
            if (dir == .up or dir == .right) self.dice_wager = @min(@as(u32, 5000), self.dice_wager + 500);
            if (dir == .down or dir == .left) self.dice_wager = @max(@as(u32, 100), self.dice_wager -| 500);
            self.setStatus("Wager: {d} potch -- Confirm to roll!", .{self.dice_wager});
        }
        if (!input.confirm) return;
        for (&self.dice_player) |*d| d.* = @intCast((self.nextRand() % 6) + 1);
        for (&self.dice_banker) |*d| d.* = @intCast((self.nextRand() % 6) + 1);
        const pr = evaluateDiceRoll(self.dice_player);
        const br = evaluateDiceRoll(self.dice_banker);
        self.score = @intCast(@max(pr.rank, 0));
        self.opponent_score = @intCast(@max(br.rank, 0));
        if (pr.rank > br.rank) {
            const win_potch = self.dice_wager * pr.mult;
            self.setStatus("You rolled {d}-{d}-{d} ({s}) vs Tai Ho {d}-{d}-{d}! +{d} potch", .{
                self.dice_player[0], self.dice_player[1], self.dice_player[2], pr.label,
                self.dice_banker[0], self.dice_banker[1], self.dice_banker[2], win_potch,
            });
            self.finish(true, win_potch);
        } else {
            self.setStatus("Tai Ho rolled {d}-{d}-{d} ({s}) vs your {d}-{d}-{d}.", .{
                self.dice_banker[0], self.dice_banker[1], self.dice_banker[2], br.label,
                self.dice_player[0], self.dice_player[1], self.dice_player[2],
            });
            self.finish(false, 0);
        }
    }

    fn tickTradingPost(self: *Session, input: Input) void {
        const len: u8 = @intCast(trade_goods.len);
        if (input.direction) |dir| {
            switch (dir) {
                .up => self.cursor = if (self.cursor == 0) len - 1 else self.cursor - 1,
                .down => self.cursor = (self.cursor + 1) % len,
                .right => {
                    const idx = self.cursor % len;
                    if (self.trade_owned[idx] < 9) {
                        self.trade_owned[idx] += 1;
                        self.trade_profit -= @intCast(self.trade_prices[idx]);
                        self.setStatus("Bought {s} @ {d} potch (Net: {d})", .{ trade_goods[idx].name, self.trade_prices[idx], self.trade_profit });
                    }
                },
                .left => {
                    const idx = self.cursor % len;
                    if (self.trade_owned[idx] > 0) {
                        self.trade_owned[idx] -= 1;
                        self.trade_profit += @intCast(self.trade_prices[idx]);
                        self.score = @intCast(@max(self.trade_profit, 0));
                        self.setStatus("Sold {s} @ {d} potch (Net: {d})", .{ trade_goods[idx].name, self.trade_prices[idx], self.trade_profit });
                    }
                },
            }
        } else if (input.confirm) {
            self.rollRegionalTradePrices();
            self.setStatus("New regional caravan arrived! Market prices updated (Net: {d}).", .{self.trade_profit});
        }
    }

    fn tickRichmond(self: *Session, input: Input) void {
        const len: u8 = @intCast(richmond_cases.len);
        if (input.direction) |dir| {
            if (dir == .up or dir == .left) self.cursor = if (self.cursor == 0) len - 1 else self.cursor - 1;
            if (dir == .down or dir == .right) self.cursor = (self.cursor + 1) % len;
            self.case_revealed = false;
            const c = richmond_cases[self.cursor % len];
            self.setStatus("Investigate {s} ({d} potch)? Press Confirm.", .{ c.star_name, c.cost });
        } else if (input.confirm) {
            const c = richmond_cases[self.cursor % len];
            self.case_revealed = true;
            self.score += 1;
            self.setStatus("Dossier [{s}]: {s}", .{ c.star_name, c.secret });
            self.finish(true, 0);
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

    // 6. Tai Ho's Chinchirorin
    var dice = Session.init(.chinchirorin, 90, 21);
    try t.expect(dice.tick(.{ .confirm = true }) == null);
    try t.expect(dice.tick(.{ .confirm = true }) == null);
    try t.expectEqual(Phase.result, dice.phase);
    _ = dice.tick(.{ .confirm = true }) orelse return error.MissingResult;

    // 7. Dunan Trading Post
    var trade = Session.init(.trading_post, 91, 33);
    try t.expect(trade.tick(.{ .confirm = true }) == null);
    _ = trade.tick(.{ .direction = .right }); // buy
    _ = trade.tick(.{ .confirm = true }); // refresh market
    _ = trade.tick(.{ .direction = .left }); // sell
    const trade_res = trade.tick(.{ .cancel = true }) orelse return error.MissingResult;
    _ = trade_res;

    // 8. Richmond's Investigations
    var rich = Session.init(.richmond_detective, 92, 55);
    try t.expect(rich.tick(.{ .confirm = true }) == null);
    _ = rich.tick(.{ .direction = .down });
    _ = rich.tick(.{ .confirm = true });
    try t.expect(rich.case_revealed);
    const rich_res = rich.tick(.{ .confirm = true }) orelse return error.MissingResult;
    try t.expect(rich_res.won);
}
