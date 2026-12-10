//! Shared fixtures and helpers for integrated battle-system tests.

const std = @import("std");
pub const battle_systems = @import("battle_systems");
pub const fixtures = @import("../battle_fixtures.zig");
pub const host_mod = battle_systems.host;
pub const battle = @import("battle");
pub const rules = @import("battle_rules");
pub const field = @import("field");
pub const world_battle = @import("world_battle");
pub const combat_session = @import("combat_session");
pub const spells_mod = battle_systems.spells;
pub const techniques_mod = battle_systems.techniques;
pub const unite_mod = battle_systems.unite;
pub const outcomes_mod = battle_systems.outcomes;

pub const allocator = std.testing.allocator;

pub fn hostFixture() !*host_mod.Host {
    const State = struct {
        var cached: ?*host_mod.Host = null;
    };
    if (State.cached == null) {
        State.cached = try host_mod.Host.init(std.heap.page_allocator);
    }
    const base = State.cached.?;
    const self = try allocator.create(host_mod.Host);
    errdefer allocator.destroy(self);
    const spell_arena = try allocator.create(std.heap.ArenaAllocator);
    errdefer allocator.destroy(spell_arena);
    spell_arena.* = .init(allocator);
    const unite_arena = try allocator.create(std.heap.ArenaAllocator);
    errdefer allocator.destroy(unite_arena);
    unite_arena.* = .init(allocator);
    const outcomes_arena = try allocator.create(std.heap.ArenaAllocator);
    errdefer allocator.destroy(outcomes_arena);
    outcomes_arena.* = .init(allocator);
    const records = try allocator.dupe(unite_mod.Record, base.unite.records);
    self.* = .{
        .allocator = allocator,
        .spell = .{ .arena = spell_arena, .value = base.spell.value },
        .unite = .{ .parsed = .{ .arena = unite_arena, .value = base.unite.parsed.value }, .records = records },
        .outcomes = .{ .parsed = .{ .arena = outcomes_arena, .value = base.outcomes.parsed.value } },
    };
    return self;
}

pub const WorldRegion = enum { b, c };

fn WorldBattleCache(comptime file: []const u8) type {
    return struct {
        var cached: ?world_battle.ParsedData = null;
        fn get() !world_battle.ParsedData {
            if (cached == null) {
                cached = try world_battle.load(std.heap.page_allocator, try @import("../canonical_fixtures.zig").readOptionalFixture(file));
            }
            const arena = try allocator.create(std.heap.ArenaAllocator);
            arena.* = .init(allocator);
            return .{ .arena = arena, .value = cached.?.value };
        }
    };
}

pub fn loadWorldBattle(comptime file: []const u8) !world_battle.ParsedData {
    return WorldBattleCache(file).get();
}

pub fn loadWorldBattleRegion(region: WorldRegion) !world_battle.ParsedData {
    const State = struct {
        var cached_b: ?world_battle.ParsedData = null;
        var cached_c: ?world_battle.ParsedData = null;
    };
    const slot = switch (region) {
        .b => &State.cached_b,
        .c => &State.cached_c,
    };
    if (slot.* == null) {
        slot.* = try world_battle.load(std.heap.page_allocator, if (region == .b) world_battle.zon else world_battle.zon_c);
    }
    const arena = try allocator.create(std.heap.ArenaAllocator);
    arena.* = .init(allocator);
    return .{ .arena = arena, .value = slot.*.?.value };
}

pub fn loadWorldRegion(region: WorldRegion) !@typeInfo(@typeInfo(@TypeOf(@import("world").load)).@"fn".return_type.?).error_union.payload {
    const world_mod = @import("world");
    const ParsedWorld = @typeInfo(@typeInfo(@TypeOf(world_mod.load)).@"fn".return_type.?).error_union.payload;
    const State = struct {
        var cached_b: ?ParsedWorld = null;
        var cached_c: ?ParsedWorld = null;
    };
    const slot = switch (region) {
        .b => &State.cached_b,
        .c => &State.cached_c,
    };
    if (slot.* == null) {
        slot.* = try world_mod.load(std.heap.page_allocator, if (region == .b) world_mod.zon else world_mod.zon_c);
    }
    const arena = try allocator.create(std.heap.ArenaAllocator);
    arena.* = .init(allocator);
    return .{ .arena = arena, .value = slot.*.?.value };
}

pub fn loadPartyArt(region: WorldRegion) !battle.world_art.ParsedData {
    return switch (region) {
        .b => fixtures.loadWorldArt("world_b_party_art.zon", allocator),
        .c => fixtures.loadWorldArt("world_c_party_art.zon", allocator),
    };
}

pub const WorldCBattle = struct {
    world: world_battle.ParsedData,
    items: field.items.ParsedRules,
    actors: @FieldType(fixtures.JourneyBattle, "actors"),
    scenes: battle.spell_scene.ParsedPacket,

    pub fn load() !WorldCBattle {
        const world = try loadWorldBattle("world_c_actor_library.zon");
        errdefer world.deinit();
        const items = try fixtures.loadItems(allocator);
        errdefer items.deinit();
        const actors = try fixtures.loadBundle("cover_actor_library.zon", allocator);
        errdefer actors.deinit();
        return .{ .world = world, .items = items, .actors = actors, .scenes = try fixtures.loadSpellScenesAlloc(allocator) };
    }

    pub fn start(self: *const WorldCBattle, members: *[6]battle.Member, encounter: usize, host: ?*host_mod.Host) !battle.State {
        var combat = try battle.State.init(self.world.value.actor_content.?, self.items.value, members, 17);
        combat.encounter = encounter;
        combat.startEncounter();
        if (host) |rules_host| combat.integration = .{ .host = rules_host };
        try combat.attachUniteActors(&self.actors.value);
        try fixtures.attachCachedSpellScenes(&combat, &self.scenes.value);
        return combat;
    }

    pub fn startNamed(self: *const WorldCBattle, members: *[6]battle.Member, id: []const u8, host: ?*host_mod.Host) !battle.State {
        return self.start(members, try encounterIndex(self.world.value.actor_content.?, id), host);
    }

    pub fn deinit(self: WorldCBattle) void {
        self.scenes.deinit();
        self.actors.deinit();
        self.items.deinit();
        self.world.deinit();
    }
};

pub fn startEnemyBattle(fixture: *const fixtures.EnemyFixtures, host: *host_mod.Host, members: *[6]battle.Member, encounter: usize) !battle.State {
    var combat = try battle.State.init(fixture.content, fixture.items, members, 17);
    combat.encounter = encounter;
    combat.startEncounter();
    combat.integration = .{ .host = host };
    try combat.attachUniteActors(&fixture.actors);
    try fixtures.attachCachedSpellScenes(&combat, &fixture.scenes);
    return combat;
}

pub fn defendEnemyRound(combat: *battle.State, turtle: bool) void {
    for (combat.progress.party.items(), 0..) |member, index| {
        member.max_hp = 5000;
        member.hp = 5000;
        combat.characterMut(index).rune = if (turtle) combat.content.systems.?.runeIndex("turtle").? else null;
        combat.actions[index] = .defend;
    }
    combat.phase = .resolving;
    combat.round_start_pending = false;
    combat.acted = @splat(false);
    combat.coordinator = .{ .stage = .select, .current_actor = 0, .completed = true, .remaining = 0 };
}

pub fn encounterIndex(content: battle.Content, id: []const u8) !usize {
    for (content.encounters, 0..) |entry, index| if (std.mem.eql(u8, entry.id, id)) return index;
    return error.MissingSourceFormation;
}

pub fn startEnemyFormation(combat: *battle.State, lead_enemy: []const u8, count: ?usize) !void {
    combat.encounter = for (combat.content.encounters, 0..) |encounter, index| {
        const enemies = encounter.enemies;
        if (enemies.len == 0 or (count != null and enemies.len != count.?)) continue;
        if (std.mem.eql(u8, enemies[0], lead_enemy)) break index;
    } else return error.MissingSourceFormation;
    combat.startEncounter();
}

pub const EnemyFormation = enum { rabbit, roc };

pub fn selectEnemyContent(combat: *battle.State, source: world_battle.Data, enemy: EnemyFormation) !void {
    combat.content.enemies = source.enemies;
    combat.content.protection = source.protection;
    for (source.encounters, 0..) |encounter, index| {
        const matches = switch (enemy) {
            .rabbit => encounter.enemies.len >= 2 and std.mem.eql(u8, encounter.enemies[0], "killer_rabbit"),
            .roc => encounter.enemies.len == 1 and std.mem.eql(u8, encounter.enemies[0], "roc"),
        };
        if (matches) {
            combat.content.encounters = source.encounters[index..][0..1];
            break;
        }
    } else return error.MissingSourceFormation;
    combat.encounter = 0;
}

pub fn spellIndex(systems: rules.Systems, id: []const u8) !usize {
    for (systems.spells, 0..) |spell, i| if (std.mem.eql(u8, spell.id, id)) return i;
    return error.MissingSpell;
}

pub const Tape = struct {
    values: [8192]u15 = undefined,

    pub fn init(self: *Tape) rules.Draws {
        for (&self.values, 0..) |*value, index| value.* = @intCast((index * 37 + 11) % 32767);
        return .{ .values = &self.values };
    }
};

pub const Raise = struct { id: []const u8, max_hp: u16 };

pub const Fixture = struct {
    content: battle.ParsedContent,
    items: field.items.ParsedRules,
    /// A mutable enemy copy so a case can raise one target's HP and observe an
    /// exact effect amount instead of a saturating kill.
    profiles: ?[]battle.Profile = null,
    view: battle.Content = undefined,

    pub fn open(raise: ?Raise) !Fixture {
        var result = Fixture{
            .content = try fixtures.loadBattle("journey_battle.zon", allocator),
            .items = try fixtures.loadItems(allocator),
        };
        result.view = result.content.value;
        if (raise) |request| {
            const profiles = try allocator.dupe(battle.Profile, result.content.value.enemies);
            for (profiles) |*profile| if (std.mem.eql(u8, profile.id, request.id)) {
                profile.max_hp = request.max_hp;
            };
            result.profiles = profiles;
            result.view.enemies = profiles;
        }
        return result;
    }

    pub fn deinit(self: *Fixture) void {
        if (self.profiles) |profiles| allocator.free(profiles);
        self.items.deinit();
        self.content.deinit();
    }
};

/// The integration host and the journey battle fixture owned together, for
/// tests that drive `battle.State` directly without attached spell scenes.
pub const HostFixture = struct {
    host: *host_mod.Host,
    fixture: Fixture,

    pub fn open(raise: ?Raise) !HostFixture {
        const host = try hostFixture();
        errdefer host.deinit();
        var fixture = try Fixture.open(raise);
        errdefer fixture.deinit();
        return .{ .host = host, .fixture = fixture };
    }

    pub fn deinit(self: *HostFixture) void {
        self.fixture.deinit();
        self.host.deinit();
    }
};

pub const SpellBattle = struct {
    lead_enemy: ?[]const u8,
    host: *host_mod.Host,
    source: Fixture,
    scenes: battle.spell_scene.ParsedPacket,

    pub fn open(lead_enemy: ?[]const u8) !SpellBattle {
        const host = try hostFixture();
        errdefer host.deinit();
        var fixture = try Fixture.open(if (lead_enemy) |id| .{ .id = id, .max_hp = 5000 } else null);
        errdefer fixture.deinit();
        return .{ .lead_enemy = lead_enemy, .host = host, .source = fixture, .scenes = try fixtures.loadSpellScenes() };
    }

    pub fn start(self: *const SpellBattle, members: *[6]battle.Member, enemy_count: ?usize) !battle.State {
        var combat = try battle.State.init(self.source.view, self.source.items.value, members, 17);
        combat.integration = .{ .host = self.host };
        if (self.lead_enemy) |id| try startEnemyFormation(&combat, id, enemy_count);
        try fixtures.attachCachedSpellScenes(&combat, &self.scenes.value);
        return combat;
    }

    pub fn deinit(self: *SpellBattle) void {
        self.scenes.deinit();
        self.source.deinit();
        self.host.deinit();
    }
};

pub const RoundMode = enum { ordinary, spell, rune, unite };

pub fn queueRound(state: *battle.State, mode: RoundMode) !void {
    state.enterRoundMenu();
    if (state.phase == .defeat) return error.NoParty;
    if (state.phase == .battle_menu) state.tick(.{ .confirm = true });
    // The non-ordinary modes exercise exactly one module-owned action; every
    // other member defends so the first enemy HP change is that action and not
    // an earlier ordinary strike.  The ordinary mode keeps the full round.
    var selected = false;
    var guard: usize = 0;
    while (state.phase == .command and guard < 12) : (guard += 1) {
        const actor = state.actor;
        if (!selected and mode == .spell and state.canCast(actor, 0)) {
            state.queue(.{ .spell = .{ .index = 0, .target = 0 } });
            selected = true;
            continue;
        }
        if (!selected and mode == .rune and state.canPhysicalRune(actor)) {
            state.queue(.{ .rune_attack = 0 });
            selected = true;
            continue;
        }
        if (!selected and mode == .unite and state.canUnite(actor)) {
            state.queue(.{ .unite = 0 });
            selected = true;
            continue;
        }
        if (mode == .ordinary and state.canAttackTarget(actor, 0)) {
            state.queue(.{ .attack = 0 });
        } else state.queue(.defend);
    }
    if (state.phase != .confirm_round) return error.RoundNotQueued;
}

pub fn tickToVictory(state: *battle.State, draws: *rules.Draws, limit: usize) !void {
    var ticks: usize = 0;
    while (state.phase != .victory and state.phase != .defeat and ticks < limit) : (ticks += 1) {
        try state.tickReplay(.{}, draws);
    }
    if (state.phase != .victory) return error.BattleNotWon;
}

pub const StateSnapshot = struct {
    state: battle.State,
    party_members: [battle.Party.capacity]battle.Member = undefined,
    party_len: usize = 0,

    pub fn capture(state: battle.State) StateSnapshot {
        var result: StateSnapshot = .{ .state = state, .party_len = state.progress.party.len };
        for (state.progress.party.items(), 0..) |member, i| result.party_members[i] = member.*;
        return result;
    }

    pub fn expectEqual(self: *const StateSnapshot, actual: battle.State) !void {
        try std.testing.expectEqual(self.party_len, actual.progress.party.len);
        for (self.party_members[0..self.party_len], actual.progress.party.items()) |expected_member, actual_member| {
            try std.testing.expectEqualDeep(expected_member, actual_member.*);
        }
        try std.testing.expectEqualDeep(self.state.progress.storage, actual.progress.storage);
        try std.testing.expectEqual(self.state.progress.money, actual.progress.money);
        try std.testing.expectEqualDeep(self.state.progress.story, actual.progress.story);
        inline for (@typeInfo(battle.State).@"struct".field_names) |name| {
            if (comptime std.mem.eql(u8, name, "progress") or
                std.mem.eql(u8, name, "integration") or
                std.mem.eql(u8, name, "effects") or
                std.mem.eql(u8, name, "effect_composer"))
            {
                continue;
            }
            try std.testing.expectEqualDeep(@field(self.state, name), @field(actual, name));
        }
    }
};

pub fn sourceRoundBoundary(combat: *battle.State, data: world_battle.Data) !void {
    combat.content.enemies = data.enemies;
    combat.content.encounters = data.encounters;
    combat.encounter = for (data.encounters, 0..) |encounter, i| {
        var archer = false;
        for (encounter.enemies) |id| for (data.enemies) |profile| {
            if (std.mem.eql(u8, id, profile.id) and profile.action_policy == .front_projectile) archer = true;
        };
        if (archer) break i;
    } else return error.MissingSourceRoundFixture;
    combat.startEncounter();
    combat.content.round_start = data.round_start;
    combat.phase = .resolving;
    combat.coordinator = .{ .stage = .round_ready, .current_actor = 0, .cached = .round_end, .completed = true };
    try std.testing.expect(combat.sourceRounds());
}

pub const journeyScenes = fixtures.journeyScenes;

/// Dispatch a spell with the other participants already marked as acted.
pub fn startSpellReplay(combat: *battle.State, spell: usize, target: usize) rules.Draws {
    var draws = rules.Draws{ .bios_state = 17 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = target } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    return draws;
}

/// Resume the selected actor at the dispatch boundary used by playback tests.
pub fn resumeActorDispatch(combat: *battle.State, owner: usize) void {
    combat.phase = .resolving;
    combat.acted = @splat(true);
    combat.action_ticks = 100;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
}

/// Attempt the next Unite tick with a truncated tape, then compare the live
/// playback, recipients, and case-specific state against the untouched battle.
pub fn expectUniteDrawRollback(combat: *const battle.State, tape: rules.Draws, remaining: usize, comptime fields: anytype) !void {
    var failed = combat.*;
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    failed.progress.party = combat.progress.party.stage(members[0..combat.progress.party.backing().len]);
    var short = tape;
    short.values = tape.values[0 .. tape.cursor + remaining];
    try std.testing.expectError(error.RandomInputExhausted, failed.tickReplay(.{}, &short));
    try std.testing.expectEqual(tape.cursor, short.cursor);
    try std.testing.expectEqual(combat.camera_ticks, failed.camera_ticks);
    try std.testing.expectEqualDeep(combat.enemy_hp, failed.enemy_hp);
    try std.testing.expectEqualDeep(combat.unite_vm, failed.unite_vm);
    try std.testing.expectEqualDeep(combat.progress.party.values(), failed.progress.party.values());
    inline for (fields) |field_name| try std.testing.expectEqualDeep(@field(combat, field_name), @field(failed, field_name));
}

pub fn expectRejectedTick(combat: *battle.State, short_draws: *rules.Draws, expected_error: anyerror, expected_cursor: usize) !void {
    const before = StateSnapshot.capture(combat.*);
    try std.testing.expectError(expected_error, combat.tickReplay(.{}, short_draws));
    try before.expectEqual(combat.*);
    try std.testing.expectEqual(expected_cursor, short_draws.cursor);
}
