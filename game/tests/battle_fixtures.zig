const std = @import("std");
const battle = @import("battle");
const field = @import("field");
const canonical = @import("canonical_fixtures.zig");

pub const paired_unites = [_]struct {
    record: enum(u8) { bumpy = 6, fatal = 13 },
    leads: [2][]const u8,
    damage_tick: u32,
    ready_tick: u32,
    return_ticks: [2]u32,
}{
    .{ .record = .bumpy, .leads = .{ "krin", "humphrey" }, .damage_tick = 165, .ready_tick = 213, .return_ticks = .{ 234, 246 } },
    .{ .record = .fatal, .leads = .{ "gen", "kamandol" }, .damage_tick = 252, .ready_tick = 272, .return_ticks = .{ 240, 317 } },
};

fn OptionalFixtureCache(comptime loader: anytype, comptime file: []const u8) type {
    const Ret = @typeInfo(@typeInfo(@TypeOf(loader)).@"fn".return_type.?).error_union.payload;
    return struct {
        var cached: ?Ret = null;

        fn get(allocator: std.mem.Allocator) !Ret {
            if (cached == null) {
                cached = try loader(std.heap.page_allocator, try canonical.readOptionalFixture(file));
            }
            const arena = try allocator.create(std.heap.ArenaAllocator);
            arena.* = .init(allocator);
            return .{ .arena = arena, .value = cached.?.value };
        }
    };
}

fn cachedOptionalFixture(
    comptime loader: anytype,
    comptime file: []const u8,
    allocator: std.mem.Allocator,
) !@typeInfo(@typeInfo(@TypeOf(loader)).@"fn".return_type.?).error_union.payload {
    return OptionalFixtureCache(loader, file).get(allocator);
}

fn cachedItems(allocator: std.mem.Allocator) !field.items.ParsedRules {
    const State = struct {
        var cached: ?field.items.ParsedRules = null;
    };
    if (State.cached == null) {
        State.cached = try field.items.load(std.heap.page_allocator, field.items.zon);
    }
    const arena = try allocator.create(std.heap.ArenaAllocator);
    arena.* = .init(allocator);
    return .{ .arena = arena, .value = State.cached.?.value };
}

pub fn loadItems(allocator: std.mem.Allocator) !field.items.ParsedRules {
    return cachedItems(allocator);
}

const parry_review_encounter = battle.Encounter{
    .id = "parry_review",
    .title = "Parry source actor review",
    .enemies = &.{"kobold_type_1"},
    .experience_per_member = 0,
    .positions = &.{.{ .x = -128, .y = 0, .z = 0 }},
    .enemy_rows = &.{.front},
};

fn filterAllowed(arena: std.mem.Allocator, content: battle.Content, members: []const []const u8) ![]const []const u8 {
    var kept = std.ArrayList([]const u8).empty;
    for (members) |id| if (content.partyProfile(id) != null) try kept.append(arena, id);
    return kept.toOwnedSlice(arena);
}

pub fn restrictParty(arena: std.mem.Allocator, content: *battle.Content, party: []const battle.Profile) !void {
    content.party = party;
    content.medicine_timings = &.{};
    content.party_attacks = &.{};
    if (content.systems) |*rules| {
        var runes = std.ArrayList(battle.systems.Rune).empty;
        for (rules.runes) |rune| {
            var copy = rune;
            if (copy.allowed_members) |members| {
                const kept = try filterAllowed(arena, content.*, members);
                if (kept.len == 0) continue;
                copy.allowed_members = kept;
            }
            try runes.append(arena, copy);
        }
        rules.runes = try runes.toOwnedSlice(arena);
        var equipment = std.ArrayList(battle.systems.Equipment).empty;
        for (rules.equipment) |gear| {
            var copy = gear;
            if (copy.allowed_members) |members| {
                const kept = try filterAllowed(arena, content.*, members);
                if (kept.len == 0) continue;
                copy.allowed_members = kept;
            }
            try equipment.append(arena, copy);
        }
        rules.equipment = try equipment.toOwnedSlice(arena);
        var unites = std.ArrayList(battle.systems.Unite).empty;
        for (rules.additional_unites) |unite| {
            if (content.partyProfile(unite.members[0]) != null and content.partyProfile(unite.members[1]) != null) {
                try unites.append(arena, unite);
            }
        }
        rules.additional_unites = try unites.toOwnedSlice(arena);
    }
}

pub fn loadBattle(comptime file: []const u8, allocator: std.mem.Allocator) !battle.ParsedContent {
    var parsed = try loadUnitesBattleAlloc(allocator);
    const arena = parsed.arena.allocator();
    if (comptime std.mem.eql(u8, file, "battle_trial.zon")) {
        const party = try arena.dupe(battle.Profile, parsed.value.party[0..2]);
        for (party) |*p| {
            p.item_art = null;
            p.rune = null;
        }
        const enemies = try arena.dupe(battle.Profile, parsed.value.enemies[0..2]);
        for (enemies) |*e| e.action_policy = .attack;
        parsed.value.enemies = enemies;
        parsed.value.initial_party = null;
        parsed.value.party_positions = parsed.value.party_positions[0..2];
        parsed.value.encounters = parsed.value.encounters[0..3];
        parsed.value.systems = null;
        parsed.value.unite_graphics = &.{};
        try restrictParty(arena, &parsed.value, party);
    } else if (comptime std.mem.eql(u8, file, "demo_batch.zon")) {
        const ids = [_][]const u8{ "hero", "gremio", "pahn", "viktor", "camille", "tai_ho" };
        const party = try arena.alloc(battle.Profile, ids.len);
        for (ids, 0..) |id, i| {
            party[i] = parsed.value.partyProfile(id).?;
            party[i].item_art = null;
            party[i].weapon = null;
            party[i].rune_locked = false;
            party[i].unite_scenes = &.{};
            party[i].unite_motion = null;
            if (i != 2) party[i].rune = null;
            if (i == 0) party[i].stats.magic = 35;
            if (i == 1) party[i].stats.magic = 17;
            if (i == 4) {
                party[i].level = 5;
                party[i].max_hp = 105;
                party[i].stats = .{ .attack = 33, .defense = 24, .skill = 29, .speed = 26, .magic = 33, .luck = 20 };
            }
        }
        const enemies = try arena.dupe(battle.Profile, parsed.value.enemies[0..2]);
        for (enemies) |*e| e.action_policy = .attack;
        parsed.value.enemies = enemies;
        parsed.value.initial_party = null;
        parsed.value.encounters = parsed.value.encounters[0..9];
        parsed.value.unite_graphics = &.{};
        try restrictParty(arena, &parsed.value, party);
        if (parsed.value.systems) |*rules| {
            const spell_ids = [_][]const u8{ "spell_1", "spell_2", "spell_9", "spell_11", "spell_30", "spell_15", "spell_13" };
            const old_spells = rules.spells;
            const demo_spells = try arena.alloc(battle.systems.Spell, spell_ids.len);
            for (spell_ids, 0..) |id, i| {
                demo_spells[i] = for (old_spells) |s| {
                    if (std.mem.eql(u8, s.id, id)) break s;
                } else unreachable;
                demo_spells[i].full_heal = false;
                demo_spells[i].clear_status = false;
                demo_spells[i].sleep_failure_percent = null;
            }
            demo_spells[2].power = 80;
            demo_spells[3].power = 80;
            demo_spells[4].group = false;
            demo_spells[4].power = 50;
            demo_spells[5].power = 80;
            const demo_runes = try arena.dupe(battle.systems.Rune, rules.runes);
            for (demo_runes) |*rune| {
                rune.allowed_members = null;
                for (&rune.spells) |*slot| {
                    if (slot.*) |old_idx| {
                        const old_id = old_spells[old_idx].id;
                        slot.* = for (spell_ids, 0..) |id, ni| {
                            if (std.mem.eql(u8, old_id, id)) break ni;
                        } else null;
                    }
                }
            }
            const equip_ids = [_][]const u8{ "bandanna", "headband" };
            const demo_equip = try arena.alloc(battle.systems.Equipment, equip_ids.len);
            for (equip_ids, 0..) |id, i| {
                demo_equip[i] = for (rules.equipment) |eq| {
                    if (std.mem.eql(u8, eq.id, id)) break eq;
                } else unreachable;
                demo_equip[i].allowed_members = null;
            }
            rules.spells = demo_spells;
            rules.runes = demo_runes;
            rules.equipment = demo_equip;
        }
    } else if (comptime std.mem.eql(u8, file, "parry_battle.zon")) {
        parsed.value.encounters = &.{parry_review_encounter};
    } else if (comptime std.mem.eql(u8, file, "journey_unites_battle.zon")) {
        // Canonical trial.zon unchanged.
    } else {
        const is_unite_review = comptime blk: {
            if (std.mem.eql(u8, file, "blacksmith_battle.zon")) break :blk true;
            if (std.mem.eql(u8, file, "beat_battle.zon")) break :blk true;
            if (std.mem.eql(u8, file, "couple_battle.zon")) break :blk true;
            if (std.mem.eql(u8, file, "flash_battle.zon")) break :blk true;
            if (std.mem.eql(u8, file, "lepant_family_battle.zon")) break :blk true;
            if (std.mem.eql(u8, file, "martial_battle.zon")) break :blk true;
            if (std.mem.eql(u8, file, "master_pupil_battle.zon")) break :blk true;
            if (std.mem.eql(u8, file, "trick_battle.zon")) break :blk true;
            if (std.mem.eql(u8, file, "warriors_battle.zon")) break :blk true;
            break :blk false;
        };
        if (comptime std.mem.eql(u8, file, "blacksmith_battle.zon")) {
            parsed.value.initial_party = &.{ "maas", "moose", "meese", "mace", "hero", "gremio" };
        } else if (comptime std.mem.eql(u8, file, "beat_battle.zon")) {
            parsed.value.initial_party = &.{ "pahn", "ronnie", "hero", "gremio", "viktor", "yam_koo" };
        } else if (comptime std.mem.eql(u8, file, "couple_battle.zon")) {
            parsed.value.initial_party = &.{ "eileen", "lepant", "hero", "gremio", "pahn", "viktor" };
        } else if (comptime std.mem.eql(u8, file, "flash_battle.zon")) {
            parsed.value.initial_party = &.{ "liukan", "fukien", "kai", "hero", "gremio", "pahn" };
        } else if (comptime std.mem.eql(u8, file, "lepant_family_battle.zon")) {
            parsed.value.initial_party = &.{ "lepant", "eileen", "sheena", "hero", "gremio", "pahn" };
        } else if (comptime std.mem.eql(u8, file, "martial_battle.zon")) {
            parsed.value.initial_party = &.{ "eikei", "pahn", "morgan", "hero", "gremio", "viktor" };
        } else if (comptime std.mem.eql(u8, file, "master_pupil_battle.zon")) {
            parsed.value.initial_party = &.{ "hero", "kai", "gremio", "pahn", "viktor", "yam_koo" };
        } else if (comptime std.mem.eql(u8, file, "trick_battle.zon")) {
            parsed.value.initial_party = &.{ "meg", "juppo", "hero", "gremio", "pahn", "viktor" };
        } else if (comptime std.mem.eql(u8, file, "warriors_battle.zon")) {
            parsed.value.initial_party = &.{ "tengaar", "hix", "hero", "gremio", "pahn", "viktor" };
        } else if (comptime !std.mem.eql(u8, file, "journey_battle.zon") and
            !std.mem.eql(u8, file, "battle_canonical.zon"))
        {
            @compileError("unexpected loadBattle fixture: " ++ file);
        }
        if (parsed.value.systems) |*rules| rules.sleep_recovery_percent = 50;
        const enemies = try arena.dupe(battle.Profile, parsed.value.enemies);
        for (enemies) |*e| {
            if (e.action_policy == .source_melee) {
                if (std.mem.eql(u8, e.id, "red_soldier_ant")) {
                    e.action_policy = .ant_double_strike;
                } else {
                    e.action_policy = .attack;
                }
            }
            if (is_unite_review and std.mem.eql(u8, e.id, "bonbon")) e.max_hp = 5000;
        }
        parsed.value.enemies = enemies;
    }
    return parsed;
}

pub fn loadCounter(comptime file: []const u8, allocator: std.mem.Allocator) !@typeInfo(@typeInfo(@TypeOf(battle.counter.load)).@"fn".return_type.?).error_union.payload {
    _ = file;
    const bundle = try loadUnitesActorsAlloc(allocator);
    return .{ .arena = bundle.arena, .value = bundle.value.counterPacket().? };
}

pub fn loadPhysical(comptime file: []const u8, allocator: std.mem.Allocator) !@typeInfo(@typeInfo(@TypeOf(battle.physical.load)).@"fn".return_type.?).error_union.payload {
    _ = file;
    const bundle = try loadUnitesActorsAlloc(allocator);
    return .{ .arena = bundle.arena, .value = bundle.value.physicalPacket().? };
}

pub fn loadPrograms(allocator: std.mem.Allocator, raw: []const u8) !@typeInfo(@typeInfo(@TypeOf(battle.actor_program.load)).@"fn".return_type.?).error_union.payload {
    const normalized = try canonical.normalizeSchemaPrefix(raw, "suikoden-actor-programs/", "13");
    return battle.actor_program.load(allocator, normalized);
}

pub fn loadWorldArt(comptime file: []const u8, allocator: std.mem.Allocator) !battle.world_art.ParsedData {
    return cachedOptionalFixture(battle.world_art.load, file, allocator);
}

fn CanonicalCache(comptime loader: anytype, comptime subpath: []const u8) type {
    const Ret = @typeInfo(@typeInfo(@TypeOf(loader)).@"fn".return_type.?).error_union.payload;
    return struct {
        var cached: ?Ret = null;

        fn get(allocator: std.mem.Allocator) !Ret {
            if (cached == null) {
                cached = try loader(std.heap.page_allocator, try canonical.read(subpath));
            }
            const arena = try allocator.create(std.heap.ArenaAllocator);
            arena.* = .init(allocator);
            return .{ .arena = arena, .value = cached.?.value };
        }
    };
}

fn cachedCanonical(
    comptime loader: anytype,
    comptime subpath: []const u8,
    allocator: std.mem.Allocator,
) !@typeInfo(@typeInfo(@TypeOf(loader)).@"fn".return_type.?).error_union.payload {
    return CanonicalCache(loader, subpath).get(allocator);
}

pub fn loadSpellScenesAlloc(allocator: std.mem.Allocator) !battle.spell_scene.ParsedPacket {
    return cachedCanonical(battle.spell_scene.load, "battle/spells.zon", allocator);
}

pub fn loadSpellScenes() !battle.spell_scene.ParsedPacket {
    return loadSpellScenesAlloc(std.testing.allocator);
}

pub fn loadParrySpellScenesAlloc(allocator: std.mem.Allocator) !battle.spell_scene.ParsedPacket {
    return cachedCanonical(battle.spell_scene.load, "battle/spells.zon", allocator);
}

pub fn loadParrySpellScenes() !battle.spell_scene.ParsedPacket {
    return loadParrySpellScenesAlloc(std.testing.allocator);
}

/// Attach an already-validated cached spell-scene packet without re-running the
/// 14 MB mesh validation pass on every iteration of a test loop.
pub fn attachCachedSpellScenes(combat: *battle.State, packet: *const battle.spell_scene.Packet) !void {
    const State = struct {
        var validated_entries: [4]?[*]const battle.spell_scene.Entry = @splat(null);
        var validated_spells: [4]?[*]const battle.spell_scene.Spell = @splat(null);
        var validated_unites: [4]?[*]const battle.spell_scene.Spell = @splat(null);
        var validated_len: usize = 0;
    };
    const known = for (0..State.validated_len) |i| {
        if (State.validated_entries[i] == packet.entries.ptr and
            State.validated_spells[i] == packet.spells.ptr and
            State.validated_unites[i] == packet.unite_scenes.ptr) break true;
    } else false;
    if (!known) {
        try combat.attachSpellScenes(packet);
        if (State.validated_len < State.validated_entries.len) {
            State.validated_entries[State.validated_len] = packet.entries.ptr;
            State.validated_spells[State.validated_len] = packet.spells.ptr;
            State.validated_unites[State.validated_len] = packet.unite_scenes.ptr;
            State.validated_len += 1;
        }
        return;
    }
    if (combat.content.systems) |systems_data| for (packet.spells) |scene| if (scene.program) |program| {
        for (systems_data.spells) |spell| if (std.mem.eql(u8, spell.id, scene.id) and spell.group != program.group) return error.InvalidSpellSceneBinding;
    };
    combat.spell_scenes = packet;
}

pub fn loadUnitesBattleAlloc(allocator: std.mem.Allocator) !battle.ParsedContent {
    return cachedCanonical(battle.load, "battle/trial.zon", allocator);
}

pub fn loadUnitesBattle() !battle.ParsedContent {
    return loadUnitesBattleAlloc(std.testing.allocator);
}

const ParsedActors = @typeInfo(@typeInfo(@TypeOf(battle.actor_host.loadBundle)).@"fn".return_type.?).error_union.payload;

pub fn loadBundle(comptime file: []const u8, allocator: std.mem.Allocator) !ParsedActors {
    _ = file;
    return loadUnitesActorsAlloc(allocator);
}

pub fn loadBundleFresh(comptime file: []const u8, allocator: std.mem.Allocator) !ParsedActors {
    _ = file;
    return battle.actor_host.loadBundle(allocator, try canonical.read("battle/unites.zon"));
}

pub fn loadUnitesActorsAlloc(allocator: std.mem.Allocator) !ParsedActors {
    return cachedCanonical(battle.actor_host.loadBundle, "battle/unites.zon", allocator);
}

pub fn loadUnitesActors() !ParsedActors {
    return loadUnitesActorsAlloc(std.testing.allocator);
}

pub fn journeyActors(arena: std.mem.Allocator) !battle.actor_host.Bundle {
    return (try loadUnitesActorsAlloc(arena)).value;
}

/// Common actor bindings for the older enemy fixtures. Individual scenarios
/// supply their own melee programs and projectile variants.
pub fn legacyEnemyBindings(arena: std.mem.Allocator, original: battle.actor_host.Bundle, comptime version: u8) !battle.actor_host.Bundle {
    var bundle = original;
    if (version < 32) bundle.commander = null;
    if (version < 37) bundle.group_orders = null;
    if (version < 38) bundle.enemy_wave = null;
    if (version < 39) bundle.enemy_area_magic = null;
    bundle.enemy_regional = null;
    const reactions = try arena.dupe(battle.counter.PartyReaction, original.counter.?.melee.?.party_reactions);
    for (reactions) |*reaction| reaction.return_program = null;
    bundle.counter.?.melee.?.party_reactions = reactions;
    return bundle;
}

pub fn loadJourneyScenes(arena: std.mem.Allocator) !battle.spell_scene.Packet {
    return (try loadParrySpellScenesAlloc(arena)).value;
}

/// Canonical `battle/spells.zon` already carries all journey unite scenes.
pub fn journeyScenes(alloc: std.mem.Allocator, base: battle.spell_scene.Packet) !battle.spell_scene.Packet {
    _ = base;
    return loadJourneyScenes(alloc);
}

/// Isolate one front-row enemy with synthetic balance for action timing tests.
pub fn singleEnemyBattle(arena: std.mem.Allocator, comptime enemy: struct {
    id: []const u8,
    name: []const u8,
    schema: []const u8,
    action: @FieldType(battle.Profile, "action_policy"),
    dodges: bool,
}) !battle.Content {
    var result = (try loadUnitesBattleAlloc(arena)).value;
    _ = enemy.schema;
    result.presentation_ready = false;
    const profiles = try arena.dupe(battle.Profile, result.enemies[0..1]);
    profiles[0].id = enemy.id;
    profiles[0].name = enemy.name;
    profiles[0].action_policy = enemy.action;
    profiles[0].target_policy = .front_first;
    profiles[0].dodges_attacks = enemy.dodges;
    profiles[0].unavoidable_attack = false;
    result.enemies = profiles;
    const encounters = try arena.dupe(battle.Encounter, result.encounters[0..1]);
    encounters[0].enemies = &.{enemy.id};
    encounters[0].positions = &.{.{ .x = 80, .y = 0, .z = 0 }};
    encounters[0].source_slots = &.{0};
    encounters[0].enemy_rows = &.{.front};
    result.encounters = encounters;
    try result.validate();
    return result;
}

/// Drive an enemy's ordinary or special action through the coordinator.
pub fn expectDefendedRound(data: battle.Content, items: field.items.Rules, actors: *const battle.actor_host.Bundle, decision: u15) !bool {
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(data, items, &members, 1234);
    try state.attachUniteActors(actors);
    for (&members, 0..) |*member, i| {
        member.hp = 9999;
        member.max_hp = 9999;
        state.actions[i] = .defend;
    }
    state.acted = @splat(true);
    state.acted[state.partyCount()] = false;
    state.phase = .resolving;
    state.coordinator = .{ .stage = .dispatch, .current_actor = state.partyCount() };
    var values: [128]u15 = @splat(0);
    values[0] = 51;
    values[1] = decision;
    var draws = battle.systems.Draws{ .values = &values };
    for (0..900) |tick| {
        state.tickReplay(.{}, &draws) catch |err| {
            std.debug.print("{s} round decision={d} tick={d} cursor={d}: {s}\n", .{ data.enemies[0].id, decision, tick, draws.cursor, @errorName(err) });
            return err;
        };
        if (state.round == 2 and state.phase == .battle_menu and !state.unite_vm.hasActors()) break;
    }
    try std.testing.expectEqual(@as(u32, 2), state.round);
    try std.testing.expect(state.phase == .battle_menu and state.active == null and !state.unite_vm.hasActors());
    try std.testing.expect(members[0].hp < 9999);
    return state.rune_blocked[0];
}

pub const EnemyFixtures = struct {
    content: battle.Content,
    actors: battle.actor_host.Bundle,
    scenes: battle.spell_scene.Packet,
    items: field.items.Rules,

    pub fn init(alloc: std.mem.Allocator) !EnemyFixtures {
        return .{
            .content = (try loadUnitesBattleAlloc(alloc)).value,
            .actors = try journeyActors(alloc),
            .scenes = try loadJourneyScenes(alloc),
            .items = (try loadItems(alloc)).value,
        };
    }

    pub const Encounter = struct { state: *battle.State, members: *[6]battle.Member };

    pub fn encounter(self: *const EnemyFixtures, arena: std.mem.Allocator, id: []const u8, art: enum { attached, detached }) !Encounter {
        const members = try arena.create([6]battle.Member);
        const state = try arena.create(battle.State);
        state.* = try battle.State.init(self.content, self.items, members, 1234);
        try startEncounter(state, id);
        if (art == .attached) {
            try state.attachUniteActors(&self.actors);
            try attachCachedSpellScenes(state, &self.scenes);
        }
        return .{ .state = state, .members = members };
    }

    pub fn findEnemy(self: *const EnemyFixtures, id: []const u8) !battle.Profile {
        return self.content.enemies[self.content.enemyIndex(id) orelse return error.MissingEnemyProfile];
    }
};

pub const ExpectedEnemy = struct {
    id: []const u8,
    level: u8,
    hp: u16,
    stats: battle.Stats,
    action: @FieldType(battle.Profile, "action_policy"),
    target: @FieldType(battle.Profile, "target_policy") = .front_first,
    airborne: bool = false,
    unavoidable: bool = false,
    item: field.items.Id,
    rate: u8,

    pub fn check(self: ExpectedEnemy, fixtures: *const EnemyFixtures) !battle.Profile {
        errdefer std.debug.print("Enemy profile {s}\n", .{self.id});
        const enemy = try fixtures.findEnemy(self.id);
        try std.testing.expectEqual(self.level, enemy.level);
        try std.testing.expectEqual(self.hp, enemy.max_hp);
        try std.testing.expectEqualDeep(self.stats, enemy.stats);
        try std.testing.expectEqual(self.action, enemy.action_policy);
        try std.testing.expectEqual(self.target, enemy.target_policy);
        try std.testing.expectEqual(self.airborne, enemy.airborne);
        try std.testing.expectEqual(self.unavoidable, enemy.unavoidable_attack);
        try std.testing.expect(enemy.dodges_attacks);
        try std.testing.expectEqual(self.item, enemy.drops.?[0].item.?);
        try std.testing.expectEqual(self.rate, enemy.drops.?[0].rate);
        return enemy;
    }
};

pub fn prepareDefendingParty(state: *battle.State, members: *[6]battle.Member, hp: u16) void {
    for (members, 0..) |*member, idx| {
        member.max_hp = hp;
        member.hp = hp;
        member.status = .healthy;
        member.balloons = 0;
        member.inventory.slots = @splat(null);
        state.actions[idx] = .defend;
    }
    state.acted = @splat(true);
    for (state.partyCount()..state.partyCount() + state.enemyCount()) |actor| state.acted[actor] = false;
    state.phase = .resolving;
}

pub const TrialBattle = struct {
    content: battle.ParsedContent,
    items: field.items.ParsedRules,

    pub fn load(comptime fixture: enum { trial, canonical }) !TrialBattle {
        const allocator = std.testing.allocator;
        const content = try loadBattle("battle_" ++ @tagName(fixture) ++ ".zon", allocator);
        errdefer content.deinit();
        return .{ .content = content, .items = try cachedItems(allocator) };
    }

    pub fn start(self: TrialBattle, members: []battle.Member, seed: u64) !battle.State {
        return battle.State.init(self.content.value, self.items.value, members, seed);
    }

    pub fn deinit(self: TrialBattle) void {
        self.items.deinit();
        self.content.deinit();
    }
};

pub const JourneyBattle = struct {
    content: battle.ParsedContent,
    items: field.items.ParsedRules,
    actors: ParsedActors,
    scenes: battle.spell_scene.ParsedPacket,

    pub fn load(allocator: std.mem.Allocator) !JourneyBattle {
        const content = try loadUnitesBattleAlloc(allocator);
        errdefer content.deinit();
        const items = try cachedItems(allocator);
        errdefer items.deinit();
        const actors = try loadUnitesActorsAlloc(allocator);
        errdefer actors.deinit();
        return .{ .content = content, .items = items, .actors = actors, .scenes = try loadSpellScenesAlloc(allocator) };
    }

    pub fn loadBlacksmith(allocator: std.mem.Allocator) !JourneyBattle {
        return loadPackets(allocator, "blacksmith_battle.zon");
    }

    pub fn loadCounter(allocator: std.mem.Allocator, kind: enum { counter, parry }) !JourneyBattle {
        return switch (kind) {
            .counter => loadPackets(allocator, "journey_battle.zon"),
            .parry => loadPackets(allocator, "parry_battle.zon"),
        };
    }

    fn loadPackets(allocator: std.mem.Allocator, comptime content_file: []const u8) !JourneyBattle {
        const content = try loadBattle(content_file, allocator);
        errdefer content.deinit();
        const items = try cachedItems(allocator);
        errdefer items.deinit();
        const actors = try loadUnitesActorsAlloc(allocator);
        errdefer actors.deinit();
        return .{ .content = content, .items = items, .actors = actors, .scenes = try loadSpellScenesAlloc(allocator) };
    }

    pub fn start(self: *const JourneyBattle, content: battle.Content, members: *[6]battle.Member, seed: u64) !battle.State {
        var combat = try battle.State.init(content, self.items.value, members, seed);
        try combat.attachUniteActors(&self.actors.value);
        try attachCachedSpellScenes(&combat, &self.scenes.value);
        return combat;
    }

    pub fn deinit(self: JourneyBattle) void {
        self.scenes.deinit();
        self.actors.deinit();
        self.items.deinit();
        self.content.deinit();
    }
};

/// Arena-resident content, item, actor and spell-scene fixtures for one actor
/// battle. The values are borrowed by the state, so the fixture must outlive
/// the `State` built from it; tests using an arena can skip `deinit`.
pub const ActorFixture = struct {
    content: battle.ParsedContent,
    items: field.items.ParsedRules,
    actors: ParsedActors,
    scenes: battle.spell_scene.ParsedPacket,

    pub fn init(allocator: std.mem.Allocator) !ActorFixture {
        const content = try loadUnitesBattleAlloc(allocator);
        errdefer content.deinit();
        const items = try cachedItems(allocator);
        errdefer items.deinit();
        const actors = try loadUnitesActorsAlloc(allocator);
        errdefer actors.deinit();
        return .{ .content = content, .items = items, .actors = actors, .scenes = try loadSpellScenesAlloc(allocator) };
    }

    pub fn initWith(
        allocator: std.mem.Allocator,
        comptime content_file: []const u8,
        comptime actor_file: []const u8,
        comptime scene_file: []const u8,
    ) !ActorFixture {
        _ = scene_file;
        const content = try loadBattle(content_file, allocator);
        errdefer content.deinit();
        const items = try cachedItems(allocator);
        errdefer items.deinit();
        const actors = try loadBundle(actor_file, allocator);
        errdefer actors.deinit();
        return .{ .content = content, .items = items, .actors = actors, .scenes = try loadSpellScenesAlloc(allocator) };
    }

    pub fn start(self: *const ActorFixture, content: battle.Content, members: *[6]battle.Member, seed: u64) !battle.State {
        var combat = try self.startActors(content, members, seed);
        try attachCachedSpellScenes(&combat, &self.scenes.value);
        return combat;
    }

    /// Start a battle with the actor library attached but no spell scenes.
    pub fn startActors(self: *const ActorFixture, content: battle.Content, members: *[6]battle.Member, seed: u64) !battle.State {
        var combat = try battle.State.init(content, self.items.value, members, seed);
        try combat.attachUniteActors(&self.actors.value);
        return combat;
    }

    /// Start a battle with the actor library and the caller's spell scenes.
    pub fn startScenes(self: *const ActorFixture, content: battle.Content, members: *[6]battle.Member, seed: u64, scenes: *const battle.spell_scene.Packet) !battle.State {
        var combat = try self.startActors(content, members, seed);
        try combat.attachSpellScenes(scenes);
        return combat;
    }

    pub fn deinit(self: *ActorFixture) void {
        self.scenes.deinit();
        self.actors.deinit();
        self.items.deinit();
        self.content.deinit();
    }
};

pub fn frontPair(base: battle.Encounter, enemies: *const [2][]const u8) battle.Encounter {
    var encounter = base;
    encounter.enemies = enemies;
    encounter.enemy_rows = &.{ .front, .front };
    encounter.source_slots = null;
    encounter.positions = &.{ .{ .x = -100, .y = 20, .z = 0 }, .{ .x = -140, .y = -20, .z = 0 } };
    return encounter;
}

pub fn encounterIndex(content: battle.Content, id: []const u8) !usize {
    return for (content.encounters, 0..) |entry, index| {
        if (std.mem.eql(u8, entry.id, id)) break index;
    } else return error.MissingSourceEncounter;
}

pub fn startEncounter(combat: *battle.State, id: []const u8) !void {
    combat.encounter = try encounterIndex(combat.content, id);
    combat.startEncounter();
}

/// Each row changes only the listed fields of the bound scene object.
pub fn expectInvalidSpellVariants(packet: *const battle.spell_scene.Packet, object: anytype, cases: anytype) !void {
    const original = object.*;
    inline for (cases, 0..) |changes, index| {
        defer object.* = original;
        const fields = @typeInfo(@TypeOf(changes)).@"struct".field_names;
        inline for (fields) |name| @field(object.*, name) = @field(changes, name);
        errdefer std.debug.print("invalid spell variant {d} ({s})\n", .{ index, fields[0] });
        try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    }
}

// Keep spell indices stable when validating a single modified program.
pub fn isolateSpell(packet: *battle.spell_scene.Packet, selected: usize) ![]battle.spell_scene.Spell {
    const spells = try std.testing.allocator.dupe(battle.spell_scene.Spell, packet.spells);
    for (spells, 0..) |*spell, index| {
        if (index == selected) continue;
        spell.program = null;
        spell.blocker = "not under test";
    }
    packet.spells = spells;
    return spells;
}

pub fn legacySceneFixture(original: battle.spell_scene.Packet) battle.spell_scene.Packet {
    var packet = original;
    packet.status_icons = &.{};
    packet.status_anchors = &.{};
    packet.enemy_magic_art = null;
    packet.needle_burst = &.{};
    return packet;
}

// Older-schema tests isolate spell fields from newer shared presentation data.
pub fn spellOnlyFixture(original: battle.spell_scene.Packet) battle.spell_scene.Packet {
    var packet = legacySceneFixture(original);
    packet.unite_scenes = &.{};
    packet.unite_impacts = &.{};
    packet.physical_white_poses = &.{};
    packet.unite_reactions = &.{};
    packet.hurt_poses = &.{};
    return packet;
}

/// Compare the named `battle.State` fields captured before a rejected tick.
pub fn expectStateRollback(comptime fields: []const []const u8, before: anytype, current: *const @TypeOf(before)) !void {
    inline for (fields) |name| try std.testing.expectEqualDeep(@field(before, name), @field(current.*, name));
}

pub fn choose(state: *battle.State, command: @FieldType(@FieldType(battle.State, "picker"), "selected")) !void {
    for (0..5) |_| {
        if (state.picker.selected == command) {
            state.tick(.{ .confirm = true });
            return;
        }
        state.tick(.{ .down = true });
    }
    return error.CommandUnavailable;
}
