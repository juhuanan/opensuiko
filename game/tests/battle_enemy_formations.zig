const std = @import("std");
const battle = @import("battle");
const fixtures = @import("battle_fixtures.zig");

const Formation = enum { dagon, ninja };

fn start(f: *const fixtures.EnemyFixtures, index: usize, members: *[6]battle.Member) !battle.State {
    var data = f.content;
    data.encounters = data.encounters[index..][0..1];
    var state = try battle.State.init(data, f.items, members, 1234);
    try state.attachUniteActors(&f.actors);
    try state.attachSpellScenes(&f.scenes);
    return state;
}

test "G and Z formations complete ordinary and special enemy rounds" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const f = try fixtures.EnemyFixtures.init(arena.allocator());
    const Case = struct { family: Formation, prefix: []const u8, formations: usize };
    const cases = [_]Case{
        .{ .family = .dagon, .prefix = "area_g_", .formations = 9 },
        .{ .family = .ninja, .prefix = "area_z_", .formations = 13 },
    };
    for (cases) |case| {
        var count: usize = 0;
        for (f.content.encounters, 0..) |entry, index| {
            if (!std.mem.startsWith(u8, entry.id, case.prefix)) continue;
            count += 1;
            for ([_]bool{ false, true }) |alternate| {
                errdefer std.debug.print("formation {s}, alternate draws {}\n", .{ entry.id, alternate });
                var members: [6]battle.Member = undefined;
                var state = try start(&f, index, &members);
                for (&members, 0..) |*member, i| {
                    member.hp = 9999;
                    member.max_hp = 9999;
                    state.actions[i] = .defend;
                }
                const first = state.partyCount();
                const end = first + state.enemyCount();
                state.acted = @splat(true);
                for (first..end) |actor| state.acted[actor] = false;
                state.phase = .resolving;
                state.coordinator = .{ .stage = .dispatch, .current_actor = state.partyCount() };
                var values: [4096]u15 = @splat(switch (case.family) {
                    .dagon => if (alternate) 76 else 75,
                    .ninja => 32767,
                });
                if (case.family == .ninja and alternate) values[1..3].* = .{ 0, 0 };
                var draws = battle.systems.Draws{ .values = &values };
                var saw_spin = false;
                for (0..2400) |update| {
                    errdefer std.debug.print("enemy round update {d}\n", .{update});
                    try state.tickReplay(.{}, &draws);
                    if (case.family == .dagon) {
                        for (first..end) |actor| {
                            if (state.unite_vm.scripted_actors[actor] != null) try std.testing.expect(state.physicalRunePose(actor) != null);
                        }
                        saw_spin = saw_spin or state.unite_vm.actors[0].draw_angles[2] != 0;
                    }
                    if (state.round >= 2 and state.phase == .battle_menu and !state.unite_vm.hasActors()) break;
                }
                try std.testing.expectEqual(@as(u32, 2), state.round);
                try std.testing.expect(state.phase == .battle_menu and state.active == null and !state.unite_vm.hasActors());
                if (case.family == .dagon) {
                    const poison_spin = alternate and std.mem.eql(u8, state.enemy(0).id, "dagon");
                    try std.testing.expect(members[0].hp < 9999);
                    try std.testing.expectEqual(poison_spin, saw_spin);
                    try std.testing.expectEqual(poison_spin, members[0].status == .poisoned);
                    try std.testing.expectEqual(@as(i16, 0), state.unite_vm.actors[0].draw_angles[2]);
                }
            }
        }
        try std.testing.expectEqual(case.formations, count);
    }
}

test "Dagon and Ninja formations receive party melee contacts and resolve counter or parry" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const f = try fixtures.EnemyFixtures.init(arena.allocator());
    const Contact = enum { ordinary, critical, dodge, lethal, counter, parry };
    for ([_]Formation{ .dagon, .ninja }) |family| {
        const id = if (family == .dagon) "area_g_2" else "area_z_2";
        const index = try fixtures.encounterIndex(f.content, id);
        for ([_]Contact{ .ordinary, .critical, .dodge, .lethal, if (family == .dagon) .counter else .parry }) |contact| {
            errdefer std.debug.print("formation {s}, contact {s}\n", .{ id, @tagName(contact) });
            var members: [6]battle.Member = undefined;
            var state = try start(&f, index, &members);
            state.phase = .battle_menu;
            state.acted = @splat(true);
            members[0].hp = 9999;
            members[0].max_hp = 9999;
            const target = @intFromBool(contact == .counter);
            const enemy = state.partyCount() + target;
            state.enemy_hp[target] = if (contact == .lethal) 1 else 9999;
            const initial = state.enemy_hp[target];
            const damage = switch (contact) {
                .dodge, .parry => 0,
                else => state.resolvePhysicalDamage(0, enemy, 0, false) * @as(u32, if (contact == .critical) 3 else 1),
            };
            const parry_damage = if (contact == .parry) state.resolvePhysicalDamage(enemy, 0, 0, false) else 0;
            switch (contact) {
                .counter => {
                    state.actions[0] = .defend;
                    try std.testing.expect(!try state.counterAvailable(state.partyCount(), 0));
                    try std.testing.expectError(error.InvalidActorBinding, state.beginCounter(state.partyCount(), 0));
                    try std.testing.expect(try state.counterAvailable(enemy, 0));
                    try state.beginCounter(enemy, 0);
                },
                .parry => try state.beginParry(0, enemy),
                else => try state.beginPartyMelee(0, enemy, contact != .dodge, contact == .critical),
            }
            var draws = battle.systems.Draws{ .values = &.{0} };
            var saw_dodge = false;
            const limit: usize = if (family == .dagon) 600 else 400;
            for (0..limit) |_| {
                try state.tickReplay(.{}, &draws);
                if (contact == .dodge and state.unite_vm.scripted_actors[enemy] != null) {
                    const actor = state.unite_vm.actors[enemy];
                    saw_dodge = saw_dodge or !std.meta.eql(actor.position_q12, actor.home_q12);
                }
                if (state.active == null and !state.unite_vm.hasActors()) break;
            }
            try std.testing.expect(state.active == null and !state.unite_vm.hasActors());
            try std.testing.expectEqual(@as(u16, @intCast(initial -| damage)), state.enemy_hp[target]);
            try std.testing.expectEqual(@as(u16, @intCast(9999 - parry_damage)), members[0].hp);
            try std.testing.expectEqual(@as(usize, @intFromBool(contact != .dodge)), draws.cursor);
            if (family == .dagon and contact == .dodge) try std.testing.expect(saw_dodge);
        }
    }
}
