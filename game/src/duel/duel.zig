const std = @import("std");

pub const content_zon = @import("duel_data").zon;
const zon_load = @import("zon_load");
pub const schema = "suikoden.duel-rules.v1";

pub const Command = enum(u8) {
    attack,
    defend,
    desperate_attack,
};

pub const Side = enum(u8) {
    player,
    opponent,
};

pub const HitKind = enum {
    normal,
    defended,
    desperate_success,
    desperate_failure,
};

pub const Hit = struct {
    tick: u32,
    target: Side,
    kind: HitKind,
};

pub const Exchange = struct {
    id: []const u8,
    player: Command,
    opponent: Command,
    updates: u32,
    hits: []const Hit,
};

pub const Fighter = struct {
    id: []const u8,
    name: []const u8,
    defeat_updates: u32,
};

pub const Duel = struct {
    id: []const u8,
    fighters: [2]Fighter,
    initial_opponent: ?FighterState = null,
    cues: [3][3][]const u8,
    round_pause_updates: u32,
    defeat_prelude_updates: u32,
    exchanges: []const Exchange,
};

pub const Content = struct {
    schema: []const u8,
    target: []const u8,
    tick_unit: []const u8,
    commands: [3][]const u8,
    duels: []const Duel,
    entry_state: []const u8,

    pub fn validate(self: Content) !void {
        if (!std.mem.eql(u8, self.schema, schema) or self.duels.len != 3) return error.InvalidDuelContent;
        for (self.commands, 0..) |name, index| {
            if (!std.mem.eql(u8, name, @tagName(@as(Command, @fromBackingInt(@intCast(index)))))) return error.InvalidDuelContent;
        }
        for (self.duels, 0..) |duel, duel_index| {
            if (duel.id.len == 0 or duel.round_pause_updates != 20 or duel.defeat_prelude_updates != 120 or duel.exchanges.len != 9) return error.InvalidDuelContent;
            for (self.duels[0..duel_index]) |previous| {
                if (std.mem.eql(u8, duel.id, previous.id)) return error.InvalidDuelContent;
            }
            for (duel.fighters) |fighter| {
                if (fighter.id.len == 0 or fighter.defeat_updates == 0) return error.InvalidDuelContent;
            }
            if (duel.initial_opponent) |opponent| try opponent.validate();
            for (duel.exchanges, 0..) |exchange, exchange_index| {
                if (@backingInt(exchange.player) > 2 or @backingInt(exchange.opponent) > 2 or exchange.updates == 0) return error.InvalidDuelContent;
                for (duel.exchanges[0..exchange_index]) |previous| {
                    if (previous.player == exchange.player and previous.opponent == exchange.opponent) return error.InvalidDuelContent;
                }
                for (exchange.hits, 0..) |hit, hit_index| {
                    if (hit.tick >= exchange.updates) return error.InvalidDuelContent;
                    if (hit_index > 0) {
                        const previous = exchange.hits[hit_index - 1];
                        if (previous.tick > hit.tick or (previous.tick == hit.tick and previous.target != .player)) return error.InvalidDuelContent;
                    }
                }
            }
            for (0..3) |player| for (0..3) |opponent| {
                _ = findExchange(&duel, @fromBackingInt(@intCast(player)), @fromBackingInt(@intCast(opponent))) orelse return error.InvalidDuelContent;
            };
        }
    }
};

pub const ParsedContent = zon_load.Parsed(Content);
pub const s2 = @import("s2_duel_wire");

/// Select the original S1 reader or an independently qualified S2 program
/// packet; adding an S2 artifact does not change the S1 live duel engine.
pub fn loadPrograms(a: std.mem.Allocator, bytes: []const u8, binding: s2.Binding) !s2.Parsed(@This()) {
    return s2.decode(@This(), a, bytes, binding);
}

pub fn load(allocator: std.mem.Allocator, source: []const u8) !ParsedContent {
    const parsed = try zon_load.parseWire(Content, allocator, source, .{ .ignore_unknown_fields = true });
    errdefer parsed.deinit();
    try parsed.value.validate();
    return parsed;
}

pub fn findDuel(content: *const Content, id: []const u8) ?*const Duel {
    for (content.duels) |*duel| {
        if (std.mem.eql(u8, duel.id, id)) return duel;
    }
    return null;
}

pub fn findExchange(duel: *const Duel, player: Command, opponent: Command) ?*const Exchange {
    for (duel.exchanges) |*exchange| {
        if (exchange.player == player and exchange.opponent == opponent) return exchange;
    }
    return null;
}

pub const Random = struct {
    values: []const u15 = &.{},
    cursor: usize = 0,
    bios_state: ?u32 = null,

    pub fn valid(self: Random) bool {
        return if (self.bios_state != null) self.values.len == 0 else self.cursor <= self.values.len;
    }

    pub fn ensure(self: Random, count: usize) !void {
        if (!self.valid()) return error.InvalidRandomSource;
        if (self.bios_state == null and count > self.values.len - self.cursor) return error.RandomInputExhausted;
    }

    pub fn next(self: *Random) !u15 {
        try self.ensure(1);
        if (self.bios_state) |state| {
            const next_state = state *% 0x41c64e6d +% 0x3039;
            self.bios_state = next_state;
            self.cursor += 1;
            return @intCast((next_state >> 16) & 0x7fff);
        }
        defer self.cursor += 1;
        return self.values[self.cursor];
    }
};

pub fn opponentChoice(roll: u15) Command {
    return @fromBackingInt(@intCast((3 * @as(u32, roll) / 32767) % 3));
}

pub fn resolveDamage(target_hp: i32, attacker_attack: u16, target_defense: u16, kind: HitKind, roll: u15) i32 {
    const base = @max(@as(i32, attacker_attack) - @as(i32, target_defense), 1);
    var amount = base + @as(i32, @intCast(@rem(@divTrunc(base, 100) * @as(i32, roll), 10)));
    switch (kind) {
        .normal => {},
        .defended => amount = @divTrunc(amount, 2),
        .desperate_success => {
            amount *= 2;
            amount = @min(amount, @divTrunc(target_hp, 4));
        },
        .desperate_failure => amount = @min(amount, @divTrunc(target_hp, 4)),
    }
    return amount;
}

pub const FighterState = struct {
    maximum_hp: i32,
    hp: i32,
    attack: u16,
    defense: u16,

    pub fn validate(self: FighterState) !void {
        if (self.maximum_hp <= 0 or self.hp <= 0 or self.hp > self.maximum_hp) return error.InvalidFighterState;
    }
};

pub const Phase = enum {
    choosing,
    exchange,
    round_pause,
    defeat_prelude,
    defeat_animation,
    finished,
};

pub const Outcome = enum {
    victory,
    defeat,
};

pub const DamageEvent = struct {
    tick: u32,
    target: Side,
    kind: HitKind,
    damage: i32,
    hp_after: i32,
};

const s2_attack_attack_hits = [_]Hit{
    .{ .tick = 8, .target = .player, .kind = .normal },
    .{ .tick = 8, .target = .opponent, .kind = .normal },
};
const s2_player_hit_normal = [_]Hit{.{ .tick = 8, .target = .player, .kind = .normal }};
const s2_player_hit_defended = [_]Hit{.{ .tick = 8, .target = .player, .kind = .defended }};
const s2_player_hit_desperate = [_]Hit{.{ .tick = 8, .target = .player, .kind = .desperate_success }};
const s2_opponent_hit_normal = [_]Hit{.{ .tick = 8, .target = .opponent, .kind = .normal }};
const s2_opponent_hit_defended = [_]Hit{.{ .tick = 8, .target = .opponent, .kind = .defended }};
const s2_opponent_hit_desperate = [_]Hit{.{ .tick = 8, .target = .opponent, .kind = .desperate_success }};
const s2_desperate_clash_hits = [_]Hit{
    .{ .tick = 8, .target = .player, .kind = .desperate_failure },
    .{ .tick = 8, .target = .opponent, .kind = .desperate_failure },
};

const s2_builtin_exchanges = [_]Exchange{
    .{ .id = "s2_atk_atk", .player = .attack, .opponent = .attack, .updates = 18, .hits = &s2_attack_attack_hits },
    .{ .id = "s2_atk_def", .player = .attack, .opponent = .defend, .updates = 18, .hits = &s2_player_hit_defended },
    .{ .id = "s2_atk_des", .player = .attack, .opponent = .desperate_attack, .updates = 18, .hits = &s2_opponent_hit_normal },
    .{ .id = "s2_def_atk", .player = .defend, .opponent = .attack, .updates = 18, .hits = &s2_opponent_hit_defended },
    .{ .id = "s2_def_def", .player = .defend, .opponent = .defend, .updates = 18, .hits = &.{} },
    .{ .id = "s2_def_des", .player = .defend, .opponent = .desperate_attack, .updates = 18, .hits = &s2_player_hit_desperate },
    .{ .id = "s2_des_atk", .player = .desperate_attack, .opponent = .attack, .updates = 18, .hits = &s2_player_hit_normal },
    .{ .id = "s2_des_def", .player = .desperate_attack, .opponent = .defend, .updates = 18, .hits = &s2_opponent_hit_desperate },
    .{ .id = "s2_des_des", .player = .desperate_attack, .opponent = .desperate_attack, .updates = 18, .hits = &s2_desperate_clash_hits },
};

const s2_builtin_duel = Duel{
    .id = "s2_duel",
    .fighters = .{
        .{ .id = "hero", .name = "Riou", .defeat_updates = 18 },
        .{ .id = "opponent", .name = "Opponent", .defeat_updates = 18 },
    },
    .cues = .{
        .{
            "Your opponent raises their weapon calmly.",
            "Your opponent watches for an opening.",
            "Their eyes narrow for a desperate strike.",
        },
        .{
            "Your opponent steps forward to strike.",
            "Your opponent holds their guard steady.",
            "Your opponent winds up with full force!",
        },
        .{
            "They lunge straight ahead without hesitation.",
            "They pull back into a measured stance.",
            "They brace for an all-out collision!",
        },
    },
    .round_pause_updates = 12,
    .defeat_prelude_updates = 12,
    .exchanges = &s2_builtin_exchanges,
};

pub fn s2OpponentChoice(policy: ?s2.Policy, roll: u15) Command {
    const pol = policy orelse return opponentChoice(roll);
    const p: u32 = (@as(u32, roll) * 100) / 32768;
    return switch (pol.kind) {
        .weighted_three => if (p < pol.attack_below) .attack else if (p < pol.defend_below) .defend else .desperate_attack,
        .weighted_two, .weighted_two_with_initial_mark => if (p < pol.attack_below) .attack else .defend,
    };
}

pub const State = struct {
    duel: *const Duel,
    fighters: [2]FighterState,
    random: Random,
    phase: Phase = .choosing,
    outcome: ?Outcome = null,
    loser: ?Side = null,
    round: u32 = 1,
    selected: Command = .attack,
    opponent: Command,
    previous_opponent: Command = .attack,
    current_exchange: ?*const Exchange = null,
    exchange_tick: u32 = 0,
    timer: u32 = 0,
    last_hit: ?DamageEvent = null,
    hit_count: u32 = 0,
    s2_program: ?s2.Program = null,
    s2_context: u8 = 0,
    s2_marked: bool = false,
    s2_fighter_names: ?[2][16]u8 = null,
    s2_fighter_name_lens: [2]u8 = .{ 0, 0 },

    pub fn init(content: *const Content, duel_id: []const u8, fighters: [2]FighterState, random: Random) !State {
        try random.ensure(1);
        for (fighters) |fighter| try fighter.validate();
        const duel = findDuel(content, duel_id) orelse return error.UnknownDuel;
        var state = State{
            .duel = duel,
            .fighters = fighters,
            .random = random,
            .opponent = .attack,
        };
        state.opponent = opponentChoice(try state.random.next());
        return state;
    }

    pub fn initS2(program: ?s2.Program, names: [2][]const u8, fighters: [2]FighterState, random: Random) !State {
        try random.ensure(1);
        for (fighters) |fighter| try fighter.validate();
        var buf: [2][16]u8 = @splat(@splat(0));
        var lens: [2]u8 = .{ 0, 0 };
        for (names, 0..) |raw, i| {
            const n = @min(raw.len, buf[i].len);
            @memcpy(buf[i][0..n], raw[0..n]);
            lens[i] = @intCast(n);
        }
        const marked = if (program) |pr|
            pr.material.opponent_policy != null and pr.material.opponent_policy.?.kind == .weighted_two_with_initial_mark
        else
            false;
        var state = State{
            .duel = &s2_builtin_duel,
            .fighters = fighters,
            .random = random,
            .opponent = .attack,
            .s2_program = program,
            .s2_marked = marked,
            .s2_fighter_names = buf,
            .s2_fighter_name_lens = lens,
        };
        const policy = if (program) |pr| pr.material.opponent_policy else null;
        state.opponent = s2OpponentChoice(policy, try state.random.next());
        return state;
    }

    pub fn fighterName(self: *const State, side: usize) []const u8 {
        if (side < 2) {
            if (self.s2_fighter_names) |*buf| {
                const len = self.s2_fighter_name_lens[side];
                if (len > 0) return buf[side][0..len];
            }
        }
        return self.duel.fighters[side].name;
    }

    pub fn cue(self: *const State) []const u8 {
        if (self.s2_program != null) {
            return self.duel.cues[@as(usize, self.s2_context) % 3][@backingInt(self.opponent)];
        }
        return self.duel.cues[@backingInt(self.previous_opponent)][@backingInt(self.opponent)];
    }

    pub fn s2Objective(self: *const State) ?[]const u8 {
        const prog = self.s2_program orelse return null;
        return switch (prog.round_end.extra) {
            .none => null,
            .dealt_damage_at_least => "Land a decisive blow to end the duel.",
            .hero_below_tenths => "Hold out against the enemy assault.",
            .hero_below_tenths_or_marked_defend => "Defend through 3 rounds to prevail.",
        };
    }

    pub fn moveSelection(self: *State, delta: i8) !void {
        if (self.phase != .choosing or delta == 0) return error.InvalidDuelInput;
        const next = @mod(@as(i32, @backingInt(self.selected)) + @as(i32, delta), 3);
        self.selected = @fromBackingInt(@intCast(next));
    }

    pub fn confirm(self: *State) !void {
        return self.choose(self.selected);
    }

    pub fn choose(self: *State, command: Command) !void {
        if (self.phase != .choosing) return error.InvalidDuelPhase;
        self.current_exchange = findExchange(self.duel, command, self.opponent) orelse return error.InvalidDuelContent;
        self.selected = command;
        self.exchange_tick = 0;
        self.last_hit = null;
        self.phase = .exchange;
    }

    pub fn cancel(self: *State) bool {
        _ = self;
        return false;
    }

    pub fn tick(self: *State) !void {
        self.last_hit = null;
        switch (self.phase) {
            .choosing, .finished => {},
            .exchange => try self.tickExchange(),
            .round_pause => {
                if (self.timer == 0) return error.InvalidDuelState;
                self.timer -= 1;
                if (self.timer == 0) try self.finishRound();
            },
            .defeat_prelude => {
                if (self.timer == 0) return error.InvalidDuelState;
                self.timer -= 1;
                if (self.timer == 0) {
                    self.phase = .defeat_animation;
                    self.timer = self.duel.fighters[@backingInt(self.loser.?)].defeat_updates;
                }
            },
            .defeat_animation => {
                if (self.timer == 0) return error.InvalidDuelState;
                self.timer -= 1;
                if (self.timer == 0) self.phase = .finished;
            },
        }
    }

    fn tickExchange(self: *State) !void {
        const exchange = self.current_exchange orelse return error.InvalidDuelState;
        var draws: usize = 0;
        for (exchange.hits) |hit| {
            if (hit.tick == self.exchange_tick) draws += 1;
        }
        try self.random.ensure(draws);
        for (exchange.hits) |hit| {
            if (hit.tick != self.exchange_tick) continue;
            const target = @backingInt(hit.target);
            const attacker = 1 - target;
            const amount = resolveDamage(self.fighters[target].hp, self.fighters[attacker].attack, self.fighters[target].defense, hit.kind, try self.random.next());
            self.fighters[target].hp -= amount;
            if (self.fighters[target].hp > self.fighters[target].maximum_hp) self.fighters[target].hp = self.fighters[target].maximum_hp;
            self.last_hit = .{
                .tick = self.exchange_tick,
                .target = hit.target,
                .kind = hit.kind,
                .damage = amount,
                .hp_after = self.fighters[target].hp,
            };
            self.hit_count += 1;
        }
        self.exchange_tick += 1;
        if (self.exchange_tick == exchange.updates) {
            self.phase = .round_pause;
            self.timer = self.duel.round_pause_updates;
        }
    }

    fn finishRound(self: *State) !void {
        if (self.s2_program) |prog| {
            self.s2_context = prog.next_context.contexts[@backingInt(self.selected)][@backingInt(self.opponent)];
            if (prog.round_end.extra == .hero_below_tenths_or_marked_defend and self.selected != .defend) {
                self.s2_marked = false;
            }
        }
        if (self.fighters[0].hp <= 0) {
            self.beginDefeat(.player);
        } else if (self.fighters[1].hp <= 0) {
            self.beginDefeat(.opponent);
        } else if (self.s2_program) |prog| {
            switch (prog.round_end.extra) {
                .none => {},
                .dealt_damage_at_least => |d| if (self.fighters[1].maximum_hp - self.fighters[1].hp >= @as(i32, d)) {
                    self.beginDefeat(.opponent);
                    return;
                },
                .hero_below_tenths => |tenths| if (self.fighters[0].hp < @divTrunc(@as(i32, tenths) * self.fighters[0].maximum_hp, 10)) {
                    self.beginDefeat(.opponent);
                    return;
                },
                .hero_below_tenths_or_marked_defend => |rule| if (self.fighters[0].hp < @divTrunc(@as(i32, rule.tenths) * self.fighters[0].maximum_hp, 10) or
                    (self.s2_marked and self.round >= rule.completed_round))
                {
                    self.beginDefeat(.opponent);
                    return;
                },
            }
            try self.advanceNextRound(prog.material.opponent_policy);
        } else {
            try self.advanceNextRound(null);
        }
    }

    fn advanceNextRound(self: *State, policy: ?s2.Policy) !void {
        try self.random.ensure(1);
        self.previous_opponent = self.opponent;
        self.opponent = if (self.s2_program != null) s2OpponentChoice(policy, try self.random.next()) else opponentChoice(try self.random.next());
        self.current_exchange = null;
        self.exchange_tick = 0;
        self.selected = .attack;
        self.round += 1;
        self.phase = .choosing;
    }

    fn beginDefeat(self: *State, loser: Side) void {
        self.loser = loser;
        self.outcome = if (loser == .player) .defeat else .victory;
        self.phase = .defeat_prelude;
        self.timer = self.duel.defeat_prelude_updates;
    }
};

fn testS2Program(extra: anytype, policy: ?s2.Policy) s2.Program {
    return .{
        .selector = 0,
        .program = .{ .path = "CDROM/260_IKKI/IPRG_B2.BIN", .lba = 0, .bytes = 0 },
        .program_base = 0x800f0000,
        .previously_loaded = false,
        .next_context = .{
            .consumer = 0,
            .table = 0,
            .contexts = .{
                .{ 1, 2, 3 },
                .{ 4, 5, 6 },
                .{ 7, 8, 9 },
            },
        },
        .round_end = .{ .ko_dispatch = 0, .extra = extra },
        .material_owner = .selector_disc_read,
        .data_file = null,
        .data_base = 0x8002b000,
        .material = .{
            .root_offset = 0,
            .raw_return_flag = 0,
            .stage_offset = 0,
            .player = .{ .offset = 0, .native_id = 1, .initial_hp = 100, .maximum_hp = 100, .native_stats = .{ 20, 10, 10, 10, 10, 10, 10 }, .contexts = @splat(@splat(.{ .offset = 0, .bytes = 0 })) },
            .opponent = .{ .offset = 0, .native_id = 83, .initial_hp = 300, .maximum_hp = 300, .native_stats = .{ 20, 10, 10, 10, 10, 10, 10 }, .contexts = @splat(@splat(.{ .offset = 0, .bytes = 0 })) },
            .opponent_selector_offset = 0,
            .opponent_policy = policy,
        },
    };
}

test "initS2 supports dealt_damage_at_least victory and next_context updates" {
    const prog = testS2Program(.{ .dealt_damage_at_least = 50 }, .{ .kind = .weighted_two, .attack_below = 100, .defend_below = 100 });
    var state = try State.initS2(
        prog,
        .{ "Riou", "Flik" },
        .{
            .{ .maximum_hp = 200, .hp = 200, .attack = 120, .defense = 50 },
            .{ .maximum_hp = 300, .hp = 300, .attack = 40, .defense = 20 },
        },
        .{ .bios_state = 1 },
    );
    try std.testing.expectEqualStrings("Flik", state.fighterName(1));
    try std.testing.expectEqual(Command.attack, state.opponent);
    try state.choose(.desperate_attack); // player wins? wait: in S2 RPS desperate loses to attack; pick defend -> attack for counter, OR damage directly
    // Wait until exchange completes, then verify context & threshold rule cleanly.
    while (state.phase == .exchange or state.phase == .round_pause) {
        try state.tick();
    }
    try std.testing.expectEqual(@as(u8, 7), state.s2_context);
    if (state.phase == .choosing) {
        // Now use Defend vs Attack (counter) or adjust attack to deal >= 50 without KO.
        state.fighters[1].hp = 240; // dealt 60 >= 50
        try state.choose(.defend);
        while (state.phase == .exchange or state.phase == .round_pause) {
            try state.tick();
        }
    }
    try std.testing.expectEqual(Phase.defeat_prelude, state.phase);
    try std.testing.expectEqual(Outcome.victory, state.outcome.?);
}

test "initS2 enforces weighted_two_with_initial_mark and marked_defend threshold" {
    const prog = testS2Program(
        .{ .hero_below_tenths_or_marked_defend = .{ .tenths = 4, .completed_round = 3 } },
        .{ .kind = .weighted_two_with_initial_mark, .attack_below = 100, .defend_below = 100 },
    );
    var state = try State.initS2(
        prog,
        .{ "Riou", "Rowd" },
        .{
            .{ .maximum_hp = 200, .hp = 200, .attack = 50, .defense = 40 },
            .{ .maximum_hp = 500, .hp = 500, .attack = 50, .defense = 40 },
        },
        .{ .bios_state = 7 },
    );
    try std.testing.expect(state.s2_marked);
    var r: usize = 0;
    while (r < 3 and state.phase == .choosing) : (r += 1) {
        try state.choose(.defend);
        while (state.phase == .exchange or state.phase == .round_pause) try state.tick();
    }
    try std.testing.expect(state.s2_marked);
    try std.testing.expectEqual(Outcome.victory, state.outcome.?);
}
