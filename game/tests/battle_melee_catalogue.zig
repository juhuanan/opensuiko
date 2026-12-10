//! Catalogue-wide ordinary battle tests over the Journey fixtures.
const std = @import("std");
const battle_fixtures = @import("battle_fixtures.zig");
const h = @import("battle_systems/helpers.zig");
const battle = h.battle;

const Catalogue = struct {
    content: battle.Content,
    items: h.field.items.Rules,
    actors: battle.actor_host.Bundle,
    scenes: battle.spell_scene.Packet,
    host: *h.host_mod.Host,

    // The test arena owns the parsed libraries, their patched scenes and the host.
    fn load(arena: *std.heap.ArenaAllocator) !Catalogue {
        const alloc = arena.allocator();
        return .{
            .content = (try battle_fixtures.loadUnitesBattleAlloc(alloc)).value,
            .items = (try battle_fixtures.loadItems(alloc)).value,
            .actors = (try battle_fixtures.loadUnitesActorsAlloc(alloc)).value,
            .scenes = try battle_fixtures.loadJourneyScenes(alloc),
            .host = try h.hostFixture(),
        };
    }

    fn deinit(self: Catalogue) void {
        self.host.deinit();
    }

    fn start(self: *const Catalogue, content: battle.Content, encounter_index: usize, members: *[6]battle.Member) !battle.State {
        var combat = try battle.State.init(content, self.items, members, 17);
        combat.encounter = encounter_index;
        combat.startEncounter();
        combat.integration = .{ .host = self.host };
        try combat.attachUniteActors(&self.actors);
        try battle_fixtures.attachCachedSpellScenes(&combat, &self.scenes);
        return combat;
    }
};

test "shared party melee and ranged normal critical protection knockout and dodge cover every current owner" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const catalogue = try Catalogue.load(&arena);
    defer catalogue.deinit();
    const enemies = try arena.allocator().dupe(battle.Profile, catalogue.content.enemies);
    for (enemies) |*enemy| enemy.max_hp = 5000;
    var base_content = catalogue.content;
    base_content.enemies = enemies;
    var cases: usize = 0;
    for (base_content.party[0..53]) |profile| {
        try std.testing.expect(catalogue.actors.counterPacket().?.partyAttacker(profile.id, .melee_hit) != null or catalogue.actors.counterPacket().?.rangedAttacker(profile.id) != null);
        var ids: [6][]const u8 = undefined;
        ids[0] = profile.id;
        var count: usize = 1;
        for (catalogue.content.initial_party.?) |id| {
            if (std.mem.eql(u8, id, profile.id) or count == ids.len) continue;
            ids[count] = id;
            count += 1;
        }
        try std.testing.expectEqual(ids.len, count);
        var content = base_content;
        content.initial_party = &ids;
        for ([_][]const u8{ "world_c_encounter_1", "world_c_encounter_2", "world_c_encounter_5" }, [_]usize{ 0, 0, 1 }) |name, target| {
            var initial_members: [6]battle.Member = undefined;
            const initial = try catalogue.start(content, try h.encounterIndex(content, name), &initial_members);
            for (0..5) |variant| {
                var members = initial_members;
                var combat = initial;
                combat.progress.party = .init(&members);
                for (combat.progress.party.items()) |member| {
                    member.max_hp = 5000;
                    member.hp = 5000;
                }
                combat.phase = .resolving;
                combat.round_start_pending = false;
                combat.acted = @splat(true);
                combat.actions[0] = .{ .attack = target };
                for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
                combat.characterMut(0).stats.attack = 300;
                combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
                const actor = combat.partyCount() + target;
                if (variant == 2) combat.protection[actor] = 1;
                if (variant == 4) combat.enemy_hp[target] = 1;
                const before = combat.enemy_hp[target];
                var values: [4096]u15 = @splat(51);
                values[0] = if (variant == 3) 99 else 0;
                values[1] = if (variant == 1) 0 else 99;
                var draws = h.rules.Draws{ .values = &values };
                var source = false;
                var critical = false;
                for (0..2500) |_| {
                    combat.tickReplay(.{}, &draws) catch |err| {
                        std.debug.print("shared melee {s} {s} variant={d} tick={d}: {s}\n", .{ profile.id, name, variant, combat.camera_ticks, @errorName(err) });
                        return err;
                    };
                    for (combat.unite_vm.counter_actions) |maybe| if (maybe) |action| {
                        source = source or action.attacker == 0;
                        critical = critical or (action.attacker == 0 and action.critical);
                        if (action.attacker == 0 and action.kind.melee()) if (action.contact_at) |at| {
                            const clock: ?u32 = if (std.mem.eql(u8, profile.id, "hero")) 73 else if (std.mem.eql(u8, profile.id, "gremio")) 65 else if (std.mem.eql(u8, profile.id, "pahn")) 57 else if (std.mem.eql(u8, profile.id, "yam_koo") or std.mem.eql(u8, profile.id, "tai_ho")) 74 else null;
                            if (clock) |expected| try std.testing.expectEqual(expected, at - action.start_at + 1);
                        };
                    };
                    if (combat.phase != .resolving) break;
                }
                try std.testing.expect(source);
                try std.testing.expectEqual(variant == 1, critical);
                try std.testing.expectEqual(battle.Phase.battle_menu, combat.phase);
                const evades = combat.enemy(target).dodges_attacks or (combat.partyProfile(0).weapon_range.? != .long and catalogue.actors.counterPacket().?.defenderFor(combat.enemy(target).id, .parry) != null);
                if (variant == 2 or (variant == 3 and evades)) try std.testing.expectEqual(before, combat.enemy_hp[target]) else try std.testing.expect(combat.enemy_hp[target] < before);
                const settled_hp = combat.enemy_hp;
                const settled_members = members;
                const settled_cursor = draws.cursor;
                for (0..512) |_| {
                    if (!combat.unite_vm.hasActors()) break;
                    try combat.tickReplay(.{}, &draws);
                }
                try std.testing.expectEqualDeep(settled_hp, combat.enemy_hp);
                try std.testing.expectEqualDeep(settled_members, members);
                try std.testing.expectEqual(settled_cursor, draws.cursor);
                if (combat.hasUniteReturns() or combat.unite_vm.hasActors()) std.debug.print("retained shared melee {s} {s} variant={d}\n", .{ profile.id, name, variant });
                try std.testing.expect(!combat.hasUniteReturns() and !combat.unite_vm.hasActors());
                try combat.progress.validate();
                cases += 1;
            }
        }
    }
    try std.testing.expectEqual(@as(usize, 795), cases);
}

test "shared party melee C formations finish source rounds with magic and cooperation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const catalogue = try Catalogue.load(&arena);
    defer catalogue.deinit();
    var cases: usize = 0;
    for (catalogue.content.encounters, 0..) |entry, index| {
        if (!std.mem.startsWith(u8, entry.id, "world_c_encounter_")) continue;
        for ([_]u15{ 51, 20051, 32767 }) |roll| {
            var members: [6]battle.Member = undefined;
            var combat = try catalogue.start(catalogue.content, index, &members);
            for (combat.progress.party.items()) |member| {
                member.max_hp = 5000;
                member.hp = 5000;
            }
            combat.phase = .resolving;
            combat.round_start_pending = false;
            combat.acted = @splat(false);
            combat.actions = @splat(.defend);
            combat.coordinator = .{ .stage = .select, .current_actor = 0, .completed = true, .remaining = 0 };
            var values: [16384]u15 = @splat(roll);
            var draws = h.rules.Draws{ .values = &values };
            for (0..6000) |_| {
                combat.tickReplay(.{}, &draws) catch |err| {
                    std.debug.print("shared melee C {s} roll={d} tick={d}: {s}\n", .{ entry.id, roll, combat.camera_ticks, @errorName(err) });
                    return err;
                };
                if (combat.phase != .resolving) break;
            }
            try std.testing.expect(combat.phase == .battle_menu and combat.round == 2);
            try std.testing.expect(!combat.hasUniteReturns() and !combat.unite_vm.hasActors());
            try combat.progress.validate();
            cases += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 24), cases);
}

test "shared party melee catalogue completes full Free Will encounters" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const catalogue = try Catalogue.load(&arena);
    defer catalogue.deinit();
    var content = catalogue.content;
    content.initial_party = &.{ "hero", "pahn", "kasumi", "cleo", "tengaar", "kirkis" };
    var cases: usize = 0;
    var tail_handoffs: usize = 0;
    var rear_retargets: usize = 0;
    for (content.encounters[0..96], 0..) |entry, index| {
        var members: [6]battle.Member = undefined;
        var combat = try catalogue.start(content, index, &members);
        // Diagnostic survivability/damage isolate scheduling from campaign growth.
        for (combat.progress.party.items(), 0..) |member, owner| {
            member.max_hp = 5000;
            member.hp = 5000;
            combat.characterMut(owner).stats.attack = 300;
        }
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        var tape: h.Tape = .{};
        var draws = tape.init();
        var rounds: usize = 0;
        for (0..25000) |_| {
            const old_bindings = combat.unite_vm.scripted_actors;
            const old_controllers = combat.unite_vm.counter_actions;
            const old_actions = combat.actions;
            var input: battle.Input = .{};
            if (combat.phase == .battle_menu) {
                try std.testing.expect(combat.canFreeWill());
                combat.selection = 3;
                input.confirm = true;
                rounds += 1;
            } else if (combat.phase == .confirm_round) input.confirm = true;
            combat.tickReplay(input, &draws) catch |err| {
                std.debug.print("full catalogue {s} round={d} tick={d}: {s}\n", .{ entry.id, combat.round, combat.camera_ticks, @errorName(err) });
                std.debug.print("clock={any} actions={any} hp={any}\n", .{ combat.coordinator, combat.actions, combat.enemy_hp });
                return err;
            };
            for (old_bindings, combat.unite_vm.scripted_actors, 0..) |old, current, actor| {
                if (old == null or current == null or old.?.family != .counter or current.?.family != .counter or old.?.leader == current.?.leader) continue;
                const prior = old_controllers[old.?.leader] orelse continue;
                if (!prior.controller_done) continue;
                if (combat.unite_vm.counter_actions[old.?.leader]) |retained| {
                    if (prior.attacker == actor) try std.testing.expect(retained.attacker_done) else if (prior.defender == actor) try std.testing.expect(retained.defender_done) else if (prior.guard != null and prior.guard.? == actor) try std.testing.expect(retained.guard_done) else try std.testing.expect(retained.cooperation.assistant_done);
                }
                tail_handoffs += 1;
            }
            if (combat.phase == .resolving) for (old_actions[0..combat.partyCount()], 0..) |old, actor| {
                const action = combat.actions[actor] orelse continue;
                if (old == null or old.? != .attack or action != .attack or old.?.attack == action.attack) continue;
                if (combat.weaponRange(actor) != .long and combat.enemy_hp[action.attack] > 0 and combat.enemyRow(action.attack) == .back and !combat.canAttackTarget(actor, action.attack)) rear_retargets += 1;
            };
            if (combat.phase == .victory or combat.phase == .defeat) break;
        }
        if (combat.phase != .victory) std.debug.print("full catalogue {s} phase={s} rounds={d} hp={any}\n", .{ entry.id, @tagName(combat.phase), rounds, combat.enemy_hp });
        try std.testing.expectEqual(battle.Phase.victory, combat.phase);
        try std.testing.expect(rounds > 0);
        try std.testing.expect(combat.firstLiving(false) == null);
        try std.testing.expect(!combat.hasUniteReturns() and !combat.unite_vm.hasActors());
        try combat.progress.validate();
        cases += 1;
    }
    try std.testing.expectEqual(@as(usize, 96), cases);
    try std.testing.expect(tail_handoffs > 0);
    try std.testing.expect(rear_retargets > 0);
}

test "shared party melee catalogue completes defended defeats and rear promotion" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const catalogue = try Catalogue.load(&arena);
    defer catalogue.deinit();
    const enemies = try arena.allocator().dupe(battle.Profile, catalogue.content.enemies);
    for (enemies) |*enemy| {
        enemy.max_hp = 5000;
        enemy.stats.attack = 500;
        enemy.stats.magic = 500;
    }
    var content = catalogue.content;
    content.enemies = enemies;
    content.initial_party = &.{ "hero", "pahn", "kasumi", "cleo", "tengaar", "kirkis" };
    var cases: usize = 0;
    var promoted: usize = 0;
    for (content.encounters[0..96], 0..) |entry, index| {
        var profiles: [6]battle.Profile = undefined;
        var profile_count: usize = 0;
        for (enemies) |enemy| {
            const present = for (entry.enemies) |id| {
                if (std.mem.eql(u8, id, enemy.id)) break true;
            } else false;
            if (!present) continue;
            profiles[profile_count] = enemy;
            profile_count += 1;
        }
        var scoped = content;
        scoped.enemies = profiles[0..profile_count];
        scoped.encounters = content.encounters[index .. index + 1];
        var members: [6]battle.Member = undefined;
        var combat = try catalogue.start(scoped, 0, &members);
        // Force lethal contacts without changing source selection or animation programs.
        for (combat.progress.party.items()) |member| {
            member.hp = 1;
            member.inventory = .{};
        }
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        const money = combat.progress.money;
        const formation = combat.formationOrder();
        var tape: h.Tape = .{};
        var draws = tape.init();
        for (0..25000) |_| {
            const before_formation = combat.formationOrder();
            var input: battle.Input = .{};
            if (combat.phase == .battle_menu) input.confirm = true;
            if (combat.phase == .command) combat.queue(.defend);
            if (combat.phase == .confirm_round) {
                for (0..combat.partyCount()) |actor| {
                    if (combat.participates(actor) and combat.asleep[actor] == 0)
                        try std.testing.expectEqual(@as(?battle.Action, .defend), combat.actions[actor]);
                }
                combat.yes = true;
                input.confirm = true;
            }
            combat.tickReplay(input, &draws) catch |err| {
                std.debug.print("defeat catalogue {s} round={d} tick={d}: {s}\n", .{ entry.id, combat.round, combat.camera_ticks, @errorName(err) });
                return err;
            };
            for (before_formation, 0..) |owner, slot| {
                if (combat.formationSlot(owner) == slot) continue;
                const shift = combat.formation_shifts[owner] orelse {
                    std.debug.print("missing promotion motion {s} owner={d} round={d}\n", .{ entry.id, owner, combat.round });
                    return error.MissingSourcePromotionMotion;
                };
                try std.testing.expectEqual(slot, shift.from_slot);
            }
            for (combat.formation_shifts[0..combat.partyCount()], 0..) |maybe, owner| {
                const shift = maybe orelse continue;
                const age = combat.camera_ticks -% shift.started_at;
                if (age > 20) continue;
                const from = combat.content.formation_slots[shift.from_slot];
                const home = combat.content.formation_slots[combat.formationSlot(owner)];
                const position = battle.layout.worldPosition(&combat, owner);
                inline for (.{ "x", "y", "z" }) |axis| {
                    const start: i32 = @intFromFloat(@round(@field(from, axis) * 4096));
                    const finish: i32 = @intFromFloat(@round(@field(home, axis) * 4096));
                    const q12 = if (age < 20) start + @divTrunc(finish - start, 20) * @as(i32, @intCast(age)) else finish;
                    try std.testing.expectApproxEqAbs(@as(f32, @floatFromInt(q12)) / 4096, @field(position, axis), 0.0005);
                }
            }
            if (combat.phase == .victory or combat.phase == .defeat) break;
        }
        if (combat.phase != .defeat) std.debug.print("defeat catalogue {s} phase={s} round={d} hp={any}\n", .{ entry.id, @tagName(combat.phase), combat.round, members });
        try std.testing.expectEqual(battle.Phase.defeat, combat.phase);
        try std.testing.expect(combat.firstLiving(true) == null);
        try std.testing.expectEqual(money, combat.progress.money);
        try std.testing.expect(!combat.hasPendingRevival());
        for (members, 0..) |member, owner| {
            try std.testing.expectEqual(@as(u16, 0), member.hp);
            try std.testing.expectEqual(h.field.game_state.Status.unconscious, member.status);
            try std.testing.expect(!combat.knockout_pending[owner]);
        }
        const settled = members;
        const cursor = draws.cursor;
        for (0..512) |_| {
            if (!combat.unite_vm.hasActors()) break;
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(battle.Phase.defeat, combat.phase);
        try std.testing.expectEqualDeep(settled, members);
        try std.testing.expectEqual(cursor, draws.cursor);
        try std.testing.expectEqual(money, combat.progress.money);
        try std.testing.expect(!combat.unite_vm.hasActors() and !combat.hasUniteReturns());
        if (!std.mem.eql(u8, &formation, &combat.formationOrder())) promoted += 1;
        try combat.progress.validate();
        cases += 1;
    }
    try std.testing.expectEqual(@as(usize, 96), cases);
    try std.testing.expect(promoted > 0);
}
