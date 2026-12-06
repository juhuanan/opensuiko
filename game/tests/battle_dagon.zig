const std = @import("std");
const battle_fixtures = @import("battle_fixtures.zig");
const battle = @import("battle");
const field = @import("field");
const counter = battle.counter;

fn content(alloc: std.mem.Allocator) !battle.Content {
    return battle_fixtures.singleEnemyBattle(alloc, .{
        .id = "dagon",
        .name = "Dagon",
        .schema = "suikoden-battle-trial/39",
        .action = .source_dagon,
        .dodges = true,
    });
}

test "Dagon actor special preserves half damage poison spin return and primary-camera request phase" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const actors = try battle_fixtures.journeyActors(alloc);
    const data = try content(alloc);
    const items = try field.items.load(alloc, field.items.zon);
    const request = actors.counterPacket().?.meleeEnemy("dagon").?.special.?.return_camera.?;
    const desired = [4][3]i32{ request.target.focus, request.target.angles, request.target.translation, request.target.scale };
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
        const amount = if (mode == 2) 0 else state.resolvePhysicalDamage(owner, target, 0, mode == 1) / 2;
        try state.beginEnemySpecial(owner, target);
        var draws = battle.systems.Draws{ .values = &.{ 0, if (mode == 4) @as(u15, 9831) else 0 } };
        var contact: ?u32 = null;
        var returned: ?u32 = null;
        var start: [4][3]i32 = undefined;
        var saw_spin = false;
        var saw_poison = false;
        for (0..900) |update| {
            const before_camera = if (state.actor_camera) |camera| camera.current else null;
            state.tickReplay(.{}, &draws) catch |err| {
                std.debug.print("Dagon target={} mode={} update={}: {s}\n", .{ target, mode, update, @errorName(err) });
                return err;
            };
            for (state.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                if (playback.contact_at) |at| {
                    if (contact == null) contact = at;
                    try std.testing.expectEqual(@as(u32, amount), playback.amount);
                    try std.testing.expect(state.unite_vm.actors[owner].signals & 2 != 0);
                    saw_poison = saw_poison or (state.knockout_status[target] orelse members[target].status) == .poisoned;
                }
                if (playback.action != null and playback.action.?.stage == .returning and returned == null) {
                    returned = state.camera_ticks;
                    start = before_camera.?;
                    try std.testing.expectEqualDeep(@as([4]u16, @splat(9)), state.actor_camera.?.remaining);
                }
            };
            saw_spin = saw_spin or state.unite_vm.actors[target].draw_angles[2] != 0;
            if (returned) |at| {
                const age = state.camera_ticks - at + 1;
                for (0..4) |channel| for (0..3) |axis| {
                    const expected = if (age <= 10) start[channel][axis] + @divTrunc(desired[channel][axis] - start[channel][axis], 10) * @as(i32, @intCast(age)) else desired[channel][axis];
                    try std.testing.expectEqual(expected, state.actor_camera.?.current[channel][axis]);
                };
            }
            if (state.active == null and !state.unite_vm.hasActors()) break;
        }
        try std.testing.expectEqual(@as(?u32, 80), contact);
        try std.testing.expectEqual(@as(?u32, 118), returned);
        try std.testing.expect(saw_spin);
        try std.testing.expectEqual(@as(u16, @intCast(@as(u32, initial) -| amount)), members[target].hp);
        try std.testing.expectEqual(mode != 3 and mode != 4, saw_poison);
        try std.testing.expectEqual(@as(usize, if (mode == 3) 1 else 2), draws.cursor);
        try std.testing.expect(state.active == null and !state.unite_vm.hasActors());
        try std.testing.expectEqual(@as(i16, 0), state.unite_vm.actors[target].draw_angles[2]);
    };
}

test "Dagon actor AI uses modulo thresholds and refuses stale source bindings" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const actors = try battle_fixtures.journeyActors(alloc);
    const data = try content(alloc);
    const items = try field.items.load(alloc, field.items.zon);
    for ([_]u15{ 75, 76, 100, 32767 }) |secondary| {
        var members: [6]battle.Member = undefined;
        var state = try battle.State.init(data, items.value, &members, 1234);
        var legacy = try battle_fixtures.legacyEnemyBindings(alloc, actors, 35);
        var melee: std.ArrayList(counter.MeleeEnemy) = .empty;
        for (actors.counter.?.melee.?.enemies) |enemy| if (!std.mem.eql(u8, enemy.id, "dagon")) try melee.append(alloc, enemy);
        legacy.counter.?.melee.?.enemies = melee.items;
        try std.testing.expectError(error.MissingDagonBinding, state.attachUniteActors(&legacy));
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
    var older_data = data;
    older_data.schema = "suikoden-battle-trial/38";
    try std.testing.expectError(error.UnsupportedEnemyPresentation, older_data.validate());
}

test "Dagon actor primary HP and yielded recipient poison roll back the complete contact update" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const actors = try battle_fixtures.journeyActors(alloc);
    const data = try content(alloc);
    const items = try field.items.load(alloc, field.items.zon);
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(data, items.value, &members, 1234);
    try state.attachUniteActors(&actors);
    state.phase = .battle_menu;
    state.acted = @splat(true);
    members[0].hp = 9999;
    members[0].max_hp = 9999;
    members[0].status = .healthy;
    try state.beginEnemySpecial(state.partyCount(), 0);
    var empty = battle.systems.Draws{};
    for (1..80) |_| try state.tickReplay(.{}, &empty);
    const machine = state.unite_vm.actors[0].machine;
    const camera = state.actor_camera.?;
    for ([_][]const u15{ &.{}, &.{0} }) |values| {
        var missing = battle.systems.Draws{ .values = values };
        try std.testing.expectError(error.RandomInputExhausted, state.tickReplay(.{}, &missing));
        try std.testing.expectEqual(@as(u32, 79), state.camera_ticks);
        try std.testing.expectEqual(@as(u16, 9999), members[0].hp);
        try std.testing.expectEqualDeep(machine, state.unite_vm.actors[0].machine);
        try std.testing.expectEqualDeep(camera, state.actor_camera.?);
        try std.testing.expect(members[0].status == .healthy);
        try std.testing.expectEqual(@as(usize, 0), missing.cursor);
    }
    var complete = battle.systems.Draws{ .values = &.{ 0, 0 } };
    try state.tickReplay(.{}, &complete);
    try std.testing.expectEqual(@as(u32, 80), state.camera_ticks);
    try std.testing.expect(members[0].hp < 9999);
    try std.testing.expect(members[0].status == .poisoned);
    try std.testing.expectEqual(@as(usize, 2), complete.cursor);
}

test "Dagon actor ordinary and special finish full coordinator rounds" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const actors = try battle_fixtures.journeyActors(alloc);
    const data = try content(alloc);
    const items = try field.items.load(alloc, field.items.zon);
    for ([_]u15{ 75, 76 }) |decision| {
        _ = try battle_fixtures.expectDefendedRound(data, items.value, &actors, decision);
    }
}
