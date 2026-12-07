const std = @import("std");
const battle = @import("battle");
const field = @import("field");
const fixtures = @import("battle_fixtures.zig");
const counter = battle.counter;

const Formation = enum { dagon, ninja, rabbit, holly };

const SpecialSpec = struct {
    family: Formation,
    id: []const u8,
    name: []const u8,
    schema: []const u8,
    older_schema: []const u8,
    legacy_actor_version: u8,
    missing_binding_err: anyerror,
    action: @FieldType(battle.Profile, "action_policy"),
    dodges: bool,
    damage_num: u32,
    damage_den: u32,
    contact_tick: u32,
    signal_bit_set: bool,
    decisions: [2]u15,
    expected_rune_blocked: [2]bool,
};

const special_specs = [_]SpecialSpec{
    .{
        .family = .dagon,
        .id = "dagon",
        .name = "Dagon",
        .schema = "suikoden-battle-trial/39",
        .older_schema = "suikoden-battle-trial/38",
        .legacy_actor_version = 35,
        .missing_binding_err = error.MissingDagonBinding,
        .action = .source_dagon,
        .dodges = true,
        .damage_num = 1,
        .damage_den = 2,
        .contact_tick = 80,
        .signal_bit_set = true,
        .decisions = .{ 75, 76 },
        .expected_rune_blocked = .{ false, false },
    },
    .{
        .family = .ninja,
        .id = "ninja_master",
        .name = "Ninja Master",
        .schema = "suikoden-battle-trial/38",
        .older_schema = "suikoden-battle-trial/37",
        .legacy_actor_version = 34,
        .missing_binding_err = error.MissingNinjaBinding,
        .action = .source_ninja,
        .dodges = false,
        .damage_num = 3,
        .damage_den = 2,
        .contact_tick = 57,
        .signal_bit_set = false,
        .decisions = .{ 0, 16712 },
        .expected_rune_blocked = .{ false, true },
    },
};

fn singleContent(alloc: std.mem.Allocator, comptime spec: SpecialSpec) !battle.Content {
    return fixtures.singleEnemyBattle(alloc, .{
        .id = spec.id,
        .name = spec.name,
        .schema = spec.schema,
        .action = spec.action,
        .dodges = spec.dodges,
    });
}

fn start(f: *const fixtures.EnemyFixtures, index: usize, members: *[6]battle.Member) !battle.State {
    var data = f.content;
    data.encounters = data.encounters[index..][0..1];
    var state = try battle.State.init(data, f.items, members, 1234);
    try state.attachUniteActors(&f.actors);
    try state.attachSpellScenes(&f.scenes);
    return state;
}

test "B, D, G and Z formations complete ordinary and special enemy rounds" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const f = try fixtures.EnemyFixtures.init(arena.allocator());
    const Case = struct { family: Formation, prefix: []const u8, exact: []const []const u8 = &.{}, formations: usize };
    const cases = [_]Case{
        .{ .family = .dagon, .prefix = "area_g_", .formations = 9 },
        .{ .family = .ninja, .prefix = "area_z_", .formations = 13 },
        .{ .family = .rabbit, .prefix = "", .exact = &.{ "area_b_5", "area_b_7", "area_b_8" }, .formations = 3 },
        .{ .family = .holly, .prefix = "area_d_", .formations = 12 },
    };
    for (cases) |case| {
        var count: usize = 0;
        for (f.content.encounters, 0..) |entry, index| {
            const matched = if (case.exact.len > 0) blk: {
                for (case.exact) |id| if (std.mem.eql(u8, entry.id, id)) break :blk true;
                break :blk false;
            } else std.mem.startsWith(u8, entry.id, case.prefix);
            if (!matched) continue;
            count += 1;
            const variants: usize = if (case.family == .holly) 3 else 2;
            for (0..variants) |variant| {
                const alternate = variant == 1;
                errdefer std.debug.print("formation {s}, variant {d}\n", .{ entry.id, variant });
                var members: [6]battle.Member = undefined;
                var state = try start(&f, index, &members);
                for (&members, 0..) |*member, i| {
                    member.hp = 9999;
                    member.max_hp = 9999;
                    state.actions[i] = .defend;
                    if (case.family == .holly and variant == 1) state.protection[i] = 2;
                    if (case.family == .holly and variant == 2) state.characterMut(i).rune = f.content.systems.?.runeIndex("turtle").?;
                }
                const first = state.partyCount();
                const end = first + state.enemyCount();
                state.acted = @splat(true);
                for (first..end) |actor| state.acted[actor] = false;
                state.phase = .resolving;
                state.coordinator = .{ .stage = .dispatch, .current_actor = state.partyCount() };
                var values: [4096]u15 = @splat(switch (case.family) {
                    .dagon => if (alternate) 76 else 75,
                    .ninja, .rabbit => 32767,
                    .holly => 51,
                });
                if (case.family == .ninja and alternate) values[1..3].* = .{ 0, 0 };
                if (case.family == .rabbit and alternate) values[0] = 0;
                var draws = battle.systems.Draws{ .values = &values };
                var saw_spin = false;
                var saw_body = false;
                for (0..2400) |update| {
                    errdefer std.debug.print("enemy round update {d}\n", .{update});
                    try state.tickReplay(.{}, &draws);
                    if (case.family == .dagon or case.family == .holly) {
                        for (first..end) |actor| {
                            if (state.unite_vm.scripted_actors[actor] != null) {
                                try std.testing.expect(state.physicalRunePose(actor) != null);
                                saw_body = true;
                            }
                        }
                        if (case.family == .dagon) saw_spin = saw_spin or state.unite_vm.actors[0].draw_angles[2] != 0;
                    }
                    if (state.round >= 2 and state.phase == .battle_menu and !state.unite_vm.hasActors()) break;
                }
                try std.testing.expectEqual(@as(u32, 2), state.round);
                try std.testing.expect(state.phase == .battle_menu and state.active == null and !state.unite_vm.hasActors());
                switch (case.family) {
                    .dagon => {
                        const poison_spin = alternate and std.mem.eql(u8, state.enemy(0).id, "dagon");
                        try std.testing.expect(members[0].hp < 9999);
                        try std.testing.expectEqual(poison_spin, saw_spin);
                        try std.testing.expectEqual(poison_spin, members[0].status == .poisoned);
                        try std.testing.expectEqual(@as(i16, 0), state.unite_vm.actors[0].draw_angles[2]);
                    },
                    .rabbit => try std.testing.expect(for (members) |member| {
                        if (member.hp < 9999) break true;
                    } else false),
                    .holly => {
                        try std.testing.expect(saw_body);
                        if (variant == 1) for (members) |member| try std.testing.expectEqual(@as(u16, 9999), member.hp);
                        if (variant == 2) for (members) |member| try std.testing.expectEqual(@as(u8, 0), member.balloons);
                    },
                    .ninja => {},
                }
            }
        }
        try std.testing.expectEqual(case.formations, count);
    }
}

test "B, D, G and Z formations receive party melee contacts and resolve counter or parry" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const f = try fixtures.EnemyFixtures.init(arena.allocator());
    const Contact = enum { ordinary, critical, dodge, lethal, counter, parry };
    const Case = struct { family: Formation, id: []const u8, contacts: []const Contact, limit: usize };
    const cases = [_]Case{
        .{ .family = .dagon, .id = "area_g_2", .contacts = &.{ .ordinary, .critical, .dodge, .lethal, .counter }, .limit = 600 },
        .{ .family = .ninja, .id = "area_z_2", .contacts = &.{ .ordinary, .critical, .dodge, .lethal, .parry }, .limit = 400 },
        .{ .family = .rabbit, .id = "area_b_5", .contacts = &.{ .ordinary, .critical, .dodge, .lethal }, .limit = 320 },
        .{ .family = .holly, .id = "area_d_2", .contacts = &.{ .ordinary, .critical, .parry, .lethal, .counter }, .limit = 900 },
    };
    for (cases) |case| {
        const index = try fixtures.encounterIndex(f.content, case.id);
        for (case.contacts) |contact| {
            errdefer std.debug.print("formation {s}, contact {s}\n", .{ case.id, @tagName(contact) });
            var members: [6]battle.Member = undefined;
            var state = try start(&f, index, &members);
            state.phase = .battle_menu;
            state.acted = @splat(true);
            for (&members, 0..) |*member, i| {
                member.hp = 9999;
                member.max_hp = 9999;
                if (case.family == .holly) state.actions[i] = .defend;
            }
            const target: usize = if (case.family == .holly or contact == .counter) 1 else 0;
            const enemy = state.partyCount() + target;
            state.enemy_hp[target] = if (contact == .lethal) 1 else 9999;
            const initial = state.enemy_hp[target];
            const damage = switch (contact) {
                .dodge, .parry => 0,
                else => state.resolvePhysicalDamage(0, enemy, 0, false) * @as(u32, if (contact == .critical) 3 else 1),
            };
            const parry_damage = if (contact == .parry and case.family != .holly) state.resolvePhysicalDamage(enemy, 0, 0, false) else 0;
            switch (contact) {
                .counter => {
                    state.actions[0] = .defend;
                    if (case.family == .dagon) {
                        try std.testing.expect(!try state.counterAvailable(state.partyCount(), 0));
                        try std.testing.expectError(error.InvalidActorBinding, state.beginCounter(state.partyCount(), 0));
                        try std.testing.expect(try state.counterAvailable(enemy, 0));
                    }
                    try state.beginCounter(enemy, 0);
                },
                .parry => {
                    if (case.family == .holly) try std.testing.expect(try state.parryAvailable(0, enemy));
                    try state.beginParry(0, enemy);
                },
                else => try state.beginPartyMelee(0, enemy, contact != .dodge, contact == .critical),
            }
            const values: [16]u15 = @splat(0);
            var draws = battle.systems.Draws{ .values = &values };
            var saw_dodge = false;
            var saw_body = false;
            for (0..case.limit) |_| {
                try state.tickReplay(.{}, &draws);
                if (state.unite_vm.scripted_actors[enemy] != null) {
                    if (case.family == .holly) {
                        try std.testing.expect(state.physicalRunePose(enemy) != null);
                        saw_body = true;
                    }
                    if (contact == .dodge) {
                        const actor = state.unite_vm.actors[enemy];
                        saw_dodge = saw_dodge or !std.meta.eql(actor.position_q12, actor.home_q12);
                    }
                }
                if (state.active == null and !state.unite_vm.hasActors()) break;
            }
            try std.testing.expect(state.active == null and !state.unite_vm.hasActors());
            if (case.family == .holly) {
                try std.testing.expect(saw_body);
                if (contact == .parry) {
                    try std.testing.expectEqual(@as(u16, 9999), state.enemy_hp[target]);
                    try std.testing.expect(members[0].hp < 9999);
                    try std.testing.expectEqual(@as(u8, 1), members[0].balloons);
                } else if (contact == .lethal) {
                    try std.testing.expectEqual(@as(u16, 0), state.enemy_hp[target]);
                } else try std.testing.expect(state.enemy_hp[target] < 9999);
            } else {
                try std.testing.expectEqual(@as(u16, @intCast(initial -| damage)), state.enemy_hp[target]);
                try std.testing.expectEqual(@as(u16, @intCast(9999 - parry_damage)), members[0].hp);
                try std.testing.expectEqual(@as(usize, @intFromBool(contact != .dodge)), draws.cursor);
                if (case.family == .dagon and contact == .dodge) try std.testing.expect(saw_dodge);
            }
        }
    }
}

test "Ninja actor admission composes both branches and enemy afterimages in all seven Z formations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const f = try fixtures.EnemyFixtures.init(arena.allocator());
    for ([_][]const u8{ "area_z_1", "area_z_2", "area_z_3", "area_z_4", "area_z_11", "area_z_12", "area_z_13" }) |id| for ([_]bool{ false, true }) |special| {
        const index = try fixtures.encounterIndex(f.content, id);
        var members: [6]battle.Member = undefined;
        var state = try start(&f, index, &members);
        for (&members, 0..) |*member, i| {
            member.hp = 9999;
            member.max_hp = 9999;
            state.actions[i] = .defend;
        }
        state.acted = @splat(true);
        state.phase = .resolving;
        const owner = state.partyCount();
        try std.testing.expectEqualStrings("ninja_master", state.enemy(0).id);
        state.coordinator = .{ .stage = .dispatch, .current_actor = owner };
        var values: [128]u15 = @splat(32767);
        values[1] = if (special) 32767 else 0;
        values[2] = 0;
        var draws = battle.systems.Draws{ .values = &values };
        var saw_trail = false;
        var saw_projectile = false;
        for (0..600) |_| {
            try state.tickReplay(.{}, &draws);
            if (state.unite_vm.scripted_actors[owner] != null) try std.testing.expect(state.physicalRunePose(owner) != null);
            if (state.unite_vm.actors[owner].blue_trail) |trail| if (trail.visible) {
                const quads = battle.layout.uniteTrail(state, owner) orelse return error.MissingNinjaTrail;
                try std.testing.expect(quads[0].scale > 0 and std.math.isFinite(quads[0].point.x));
                saw_trail = true;
            };
            for (state.unite_vm.auxiliary, 0..) |maybe, slot| if (maybe) |child| {
                if (child.resource != null and std.mem.eql(u8, child.resource.?.id, "ninja_master") and child.visible) {
                    try std.testing.expect(battle.layout.uniteAuxiliary(state, slot) != null);
                    try std.testing.expect(battle.layout.uniteAuxiliaryPiece(state, slot, 0) != null);
                    saw_projectile = true;
                }
            };
            if (state.active == null and !state.unite_vm.hasActors()) break;
        }
        try std.testing.expectEqual(special, saw_trail);
        try std.testing.expectEqual(!special, saw_projectile);
        try std.testing.expect(members[0].hp < 9999);
        try std.testing.expect(state.active == null and !state.unite_vm.hasActors());
        try std.testing.expect(battle.layout.uniteTrail(state, owner) == null);
    };
}

test "Dagon and Ninja actor specials preserve damage, status, return and camera behavior across all targets and modes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const actors = try fixtures.journeyActors(alloc);
    const items = try field.items.load(alloc, field.items.zon);
    const dagon_request = actors.counterPacket().?.meleeEnemy("dagon").?.special.?.return_camera.?;
    const dagon_desired = [4][3]i32{ dagon_request.target.focus, dagon_request.target.angles, dagon_request.target.translation, dagon_request.target.scale };
    const ninja_return = actors.programs.find(actors.counterPacket().?.meleeEnemy("ninja_master").?.special.?.return_program.?).?;

    inline for (special_specs) |spec| {
        const data = try singleContent(alloc, spec);
        for (0..6) |target| for (0..6) |mode| {
            var members: [6]battle.Member = undefined;
            var state = try battle.State.init(data, items.value, &members, 1234);
            try state.attachUniteActors(&actors);
            state.phase = .battle_menu;
            state.acted = @splat(true);
            for (&members) |*member| {
                member.hp = 9999;
                member.max_hp = 9999;
                member.status = .healthy;
            }
            if (mode == 1) state.actions[target] = .defend;
            if (mode == 2) state.protection[target] = 2;
            if (mode == 3) state.characterMut(target).rune = data.systems.?.runeIndex("turtle").?;
            if (mode == 5) {
                members[target].hp = 1;
                members[target].inventory.slots = @splat(null);
            }
            const initial = members[target].hp;
            const owner = state.partyCount();
            const amount = if (mode == 2) 0 else state.resolvePhysicalDamage(owner, target, 0, mode == 1) * spec.damage_num / spec.damage_den;
            try state.beginEnemySpecial(owner, target);
            var draws = battle.systems.Draws{ .values = &.{ 0, if (mode == 4) @as(u15, 9831) else 0 } };
            var contact: ?u32 = null;
            var returned: ?u32 = null;
            var start_cam: [4][3]i32 = undefined;
            var saw_spin = false;
            var saw_effect = false;
            const limit: usize = if (spec.family == .dagon) 900 else 500;
            for (0..limit) |update| {
                const before_camera = if (state.actor_camera) |camera| camera.current else null;
                state.tickReplay(.{}, &draws) catch |err| {
                    std.debug.print("{s} target={} mode={} update={}: {s}\n", .{ spec.name, target, mode, update, @errorName(err) });
                    return err;
                };
                for (state.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                    if (playback.contact_at) |at| {
                        if (contact == null) contact = at;
                        try std.testing.expectEqual(@as(u32, amount), playback.amount);
                        try std.testing.expectEqual(spec.signal_bit_set, state.unite_vm.actors[owner].signals & 2 != 0);
                        saw_effect = saw_effect or switch (spec.family) {
                            .dagon => (state.knockout_status[target] orelse members[target].status) == .poisoned,
                            .ninja => state.rune_blocked[target],
                            .rabbit, .holly => unreachable,
                        };
                    }
                    if (playback.action != null and playback.action.?.stage == .returning) {
                        if (spec.family == .dagon) {
                            if (returned == null) {
                                returned = state.camera_ticks;
                                start_cam = before_camera.?;
                                try std.testing.expectEqualDeep(@as([4]u16, @splat(9)), state.actor_camera.?.remaining);
                            }
                        } else {
                            returned = state.camera_ticks;
                            try std.testing.expect(state.unite_vm.actors[owner].machine.?.instructions.ptr == ninja_return.instructions.ptr);
                        }
                    }
                };
                if (spec.family == .dagon) {
                    saw_spin = saw_spin or state.unite_vm.actors[target].draw_angles[2] != 0;
                    if (returned) |at| {
                        const age = state.camera_ticks - at + 1;
                        for (0..4) |channel| for (0..3) |axis| {
                            const expected = if (age <= 10) start_cam[channel][axis] + @divTrunc(dagon_desired[channel][axis] - start_cam[channel][axis], 10) * @as(i32, @intCast(age)) else dagon_desired[channel][axis];
                            try std.testing.expectEqual(expected, state.actor_camera.?.current[channel][axis]);
                        };
                    }
                }
                if (state.active == null and !state.unite_vm.hasActors()) break;
            }
            try std.testing.expectEqual(@as(?u32, spec.contact_tick), contact);
            if (spec.family == .dagon) {
                try std.testing.expectEqual(@as(?u32, 118), returned);
                try std.testing.expect(saw_spin);
                try std.testing.expectEqual(@as(i16, 0), state.unite_vm.actors[target].draw_angles[2]);
            } else {
                try std.testing.expect(returned != null);
                try std.testing.expectEqual(mode != 3 and mode != 4 and mode != 5, state.rune_blocked[target]);
                if (mode == 5) try std.testing.expect(members[target].status == .unconscious and !state.knockout_pending[target]);
            }
            try std.testing.expectEqual(@as(u16, @intCast(@as(u32, initial) -| amount)), members[target].hp);
            try std.testing.expectEqual(mode != 3 and mode != 4, saw_effect);
            try std.testing.expectEqual(@as(usize, if (mode == 3) 1 else 2), draws.cursor);
            try std.testing.expect(state.active == null and !state.unite_vm.hasActors());
        };
    }
}

test "Dagon and Ninja actor AI thresholds, stale binding refusals, atomic contact rollback and full rounds" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const actors = try fixtures.journeyActors(alloc);
    const items = try field.items.load(alloc, field.items.zon);

    inline for (special_specs) |spec| {
        const data = try singleContent(alloc, spec);
        // Stale schema and missing binding refusals
        var older_data = data;
        older_data.schema = spec.older_schema;
        try std.testing.expectError(error.UnsupportedEnemyPresentation, older_data.validate());

        {
            var members: [6]battle.Member = undefined;
            var state = try battle.State.init(data, items.value, &members, 1234);
            var legacy = try fixtures.legacyEnemyBindings(alloc, actors, spec.legacy_actor_version);
            var melee: std.ArrayList(counter.MeleeEnemy) = .empty;
            for (actors.counter.?.melee.?.enemies) |enemy| {
                if (std.mem.eql(u8, enemy.id, spec.id)) continue;
                if (spec.family == .ninja and enemy.special != null and enemy.special.?.return_camera != null) continue;
                try melee.append(alloc, enemy);
            }
            legacy.counter.?.melee.?.enemies = melee.items;
            try std.testing.expectError(spec.missing_binding_err, state.attachUniteActors(&legacy));
            try std.testing.expect(state.unite_actors == null);
        }

        // Atomic contact rollback on exhausted draws
        {
            var members: [6]battle.Member = undefined;
            var state = try battle.State.init(data, items.value, &members, 1234);
            try state.attachUniteActors(&actors);
            state.phase = .battle_menu;
            state.acted = @splat(true);
            members[0].hp = 9999;
            members[0].max_hp = 9999;
            members[0].status = .healthy;
            const owner = state.partyCount();
            try state.beginEnemySpecial(owner, 0);
            var empty = battle.systems.Draws{};
            for (1..spec.contact_tick) |_| try state.tickReplay(.{}, &empty);
            const machine = state.unite_vm.actors[0].machine;
            const owner_pc = state.unite_vm.actors[owner].machine.?.pc;
            const camera = state.actor_camera;
            const clock = state.camera_ticks;
            for ([_][]const u15{ &.{}, &.{0} }) |values| {
                var missing = battle.systems.Draws{ .values = values };
                try std.testing.expectError(error.RandomInputExhausted, state.tickReplay(.{}, &missing));
                try std.testing.expectEqual(clock, state.camera_ticks);
                try std.testing.expectEqual(@as(u16, 9999), members[0].hp);
                try std.testing.expectEqualDeep(machine, state.unite_vm.actors[0].machine);
                try std.testing.expectEqual(owner_pc, state.unite_vm.actors[owner].machine.?.pc);
                try std.testing.expectEqualDeep(camera, state.actor_camera);
                try std.testing.expect(members[0].status == .healthy and !state.rune_blocked[0]);
                try std.testing.expectEqual(@as(usize, 0), missing.cursor);
            }
            var complete = battle.systems.Draws{ .values = &.{ 0, 0 } };
            try state.tickReplay(.{}, &complete);
            try std.testing.expectEqual(spec.contact_tick, state.camera_ticks);
            try std.testing.expect(members[0].hp < 9999);
            if (spec.family == .dagon) {
                try std.testing.expect(members[0].status == .poisoned);
            } else {
                try std.testing.expect(state.rune_blocked[0]);
            }
            try std.testing.expectEqual(@as(usize, 2), complete.cursor);
        }

        // Full defended coordinator rounds
        for (spec.decisions, spec.expected_rune_blocked) |decision, expected_blocked| {
            try std.testing.expectEqual(expected_blocked, try fixtures.expectDefendedRound(data, items.value, &actors, decision));
        }
    }

    // Dagon modulo threshold AI
    {
        const data = try singleContent(alloc, special_specs[0]);
        for ([_]u15{ 75, 76, 100, 32767 }) |secondary| {
            var members: [6]battle.Member = undefined;
            var state = try battle.State.init(data, items.value, &members, 1234);
            try state.attachUniteActors(&actors);
            state.acted = @splat(true);
            state.coordinator = .{ .stage = .dispatch, .current_actor = state.partyCount() };
            var values = [_]u15{ 51, secondary, 0 };
            var draws = battle.systems.Draws{ .values = &values };
            state.replay_draws = &draws;
            state.sourceEnemyDecision(state.partyCount());
            state.replay_draws = null;
            try std.testing.expect(state.replay_unsupported == null and !state.replay_exhausted);
            const special = secondary % 100 >= 76;
            try std.testing.expectEqual(if (special) counter.Kind.special else .ordinary_hit, state.unite_vm.counter_actions[0].?.kind);
            try std.testing.expectEqual(@as(usize, if (special) 2 else 3), draws.cursor);
        }
    }

    // Ninja threshold AI, target-wait stability, and zero-denominator validation
    {
        const data = try singleContent(alloc, special_specs[1]);
        const altered = try alloc.dupe(counter.MeleeEnemy, actors.counter.?.melee.?.enemies);
        for (altered) |*enemy| if (std.mem.eql(u8, enemy.id, "ninja_master")) {
            enemy.special.?.damage_denominator = 0;
        };
        var invalid = actors;
        invalid.counter.?.melee.?.enemies = altered;
        try std.testing.expectError(error.InvalidCounterBindings, invalid.validate());

        for (0..3) |scenario| {
            var members: [6]battle.Member = undefined;
            var state = try battle.State.init(data, items.value, &members, 1234);
            try state.attachUniteActors(&actors);
            const owner = state.partyCount();
            state.acted = @splat(true);
            state.coordinator = .{ .stage = .dispatch, .current_actor = owner };
            if (scenario == 2) {
                state.unite_vm.scripted_actors[1] = .{ .family = .counter, .leader = 0, .resource = 0 };
                state.unite_vm.actors[1].highlights = 1;
            }
            var draws = battle.systems.Draws{ .values = &.{ 51, if (scenario == 0) 16711 else 16712, 0 } };
            state.replay_draws = &draws;
            state.sourceEnemyDecision(owner);
            try std.testing.expect(!state.replay_exhausted and state.replay_unsupported == null);
            if (scenario == 0) {
                try std.testing.expectEqual(@as(usize, 3), draws.cursor);
                try std.testing.expectEqual(counter.Kind.ordinary_hit, state.unite_vm.counter_actions[0].?.kind);
            } else if (scenario == 1) {
                try std.testing.expectEqual(@as(usize, 2), draws.cursor);
                try std.testing.expectEqual(counter.Kind.special, state.unite_vm.counter_actions[0].?.kind);
            } else {
                try std.testing.expect(state.active == null and state.pending_enemy_actor == owner and !state.acted[owner]);
                try std.testing.expectEqual(@as(u8, 0), state.enemy_branch_selection.?.recipient);
                for (0..20) |_| {
                    state.sourceEnemyDecision(owner);
                    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
                    try std.testing.expect(state.active == null);
                }
                state.unite_vm.actors[1].highlights = 0;
                state.unite_vm.scripted_actors[1] = null;
                state.sourceEnemyDecision(owner);
                try std.testing.expectEqual(@as(usize, 2), draws.cursor);
                try std.testing.expect(state.enemy_branch_selection == null and state.pending_enemy_actor == null and state.acted[owner]);
                try std.testing.expectEqual(counter.Kind.special, state.unite_vm.counter_actions[0].?.kind);
                try std.testing.expectEqual(@as(u8, 0), state.unite_vm.counter_actions[0].?.defender);
            }
            state.replay_draws = null;
        }
    }
}
