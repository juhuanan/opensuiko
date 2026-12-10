const std = @import("std");
const battle_fixtures = @import("battle_fixtures.zig");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;
const Battle = @import("battle");
const Field = @import("field");
const Rules = Battle.systems;
const support = @import("battle_actor_fixtures.zig");
const resource = support.resource;
const Observer = support.Observer;

const RecoveryBridge = struct {
    state: *Battle.State,
    requests: usize = 0,
    effects: Observer = .{},
    fn previousScreen(ctx: *anyopaque, id: u16) !@import("battle").presentation.ScreenPoint {
        const self: *RecoveryBridge = @ptrCast(@alignCast(ctx));
        return Observer.previousScreen(&self.effects, id);
    }
    fn command(context: *anyopaque, id: u16, request: vm.Command, resuming: bool) !bool {
        const self: *RecoveryBridge = @ptrCast(@alignCast(context));
        if (request == .recovery) {
            try self.state.requestUniteRecovery(id, request.recovery);
            self.requests += 1;
            return true;
        }
        return Observer.command(&self.effects, id, request, resuming);
    }
};

test "exported actor recovery programs use party Turtle gates draws and retained round boundaries" {
    const Fixture = struct { programs: vm.Packet, animations: host.Resources };
    const scripts = try @import("zon_load").document.parse(Fixture, a, @embedFile("fixtures/unite_actor_vm.zon"), .{});
    defer scripts.deinit();
    var status_programs = scripts.value.programs;
    status_programs.schema = vm.Packet.current_schema;
    try status_programs.validate();
    const content = try @import("battle_fixtures.zig").loadBattle("journey_battle.zon", a);
    defer content.deinit();
    const items = try Field.items.load(a, Field.items.zon);
    defer items.deinit();
    for ([_]struct { id: []const u8, resource_id: []const u8, end: usize }{ .{ .id = "common/fisherman_return", .resource_id = "tai_ho", .end = 52 }, .{ .id = "kasumi/unite_10", .resource_id = "kasumi", .end = 192 }, .{ .id = "pahn/unite_10", .resource_id = "pahn", .end = 395 } }) |case| {
        for ([_]u15{ 0, 32767 }) |roll| for (0..3) |variant| {
            var members: [6]Battle.Member = undefined;
            var state = try Battle.State.init(content.value, items.value, &members, 17);
            const turtle = variant == 1;
            const existing: u8 = if (variant == 2 or turtle) 1 else 0;
            state.characterMut(0).rune = if (turtle) content.value.systems.?.runeIndex("turtle").? else null;
            state.unbalanced[0] = existing;
            state.progress.party.at(0).status = .poisoned;
            state.progress.party.at(0).balloons = 2;
            state.accuracy_reduced[0] = true;
            state.protection[0] = 3;
            const values = [_]u15{roll};
            var draws = Rules.Draws{ .values = &values };
            state.replay_draws = &draws;
            const actor_resource = scripts.value.animations.find(case.resource_id).?;
            // The real resource program binds to a test party slot, independent of scene admission.
            var actors = [_]host.Actor{ try host.Actor.init(actor_resource, .{ 0, 0, 0 }), try host.Actor.init(actor_resource, .{ 100 * 4096, 20 * 4096, -30 * 4096 }) };
            var bridge = RecoveryBridge{ .state = &state };
            var runtime = host.Runtime{ .actors = &actors, .external = .{ .context = &bridge, .command = RecoveryBridge.command, .previous_screen_position = RecoveryBridge.previousScreen } };
            try runtime.dispatch(0, 1, scripts.value.programs.find(case.id).?);
            for (1..case.end + 1) |update| {
                try runtime.stepActor(0);
                if (update < case.end) try std.testing.expectEqual(existing, state.unbalanced[0]);
            }
            try std.testing.expect(actors[0].machine.?.halted);
            try std.testing.expectEqual(@as(usize, 1), bridge.requests);
            try std.testing.expectEqual(@as(usize, if (turtle) 0 else 1), draws.cursor);
            try std.testing.expectEqual(@as(u8, if (existing != 0) existing else 2), state.unbalanced[0]);
            try std.testing.expectEqual(Field.game_state.Status.poisoned, state.progress.party.at(0).status);
            try std.testing.expectEqual(@as(u8, 2), state.progress.party.at(0).balloons);
            try std.testing.expect(state.accuracy_reduced[0]);
            try std.testing.expectEqual(@as(u8, 3), state.protection[0]);
            state.replay_draws = null;
            if (existing == 0) {
                state.applyRoundBoundaryStatuses();
                try std.testing.expectEqual(@as(u8, 1), state.unbalanced[0]);
                state.applyRoundBoundaryStatuses();
                try std.testing.expectEqual(@as(u8, 0), state.unbalanced[0]);
            }
        };
    }
}

test "actor recovery refuses invalid targets and exhausted draws without applying status" {
    const content = try @import("battle_fixtures.zig").loadBattle("journey_battle.zon", a);
    defer content.deinit();
    const items = try Field.items.load(a, Field.items.zon);
    defer items.deinit();
    var members: [6]Battle.Member = undefined;
    var state = try Battle.State.init(content.value, items.value, &members, 17);
    state.characterMut(0).rune = null;
    var empty = Rules.Draws{};
    state.replay_draws = &empty;
    try std.testing.expectError(error.InvalidActorRecovery, state.requestUniteRecovery(state.partyCount(), 2));
    try std.testing.expectError(error.InvalidActorRecovery, state.requestUniteRecovery(0, 0));
    const code = [_]vm.Instruction{ .{ .command = .{ .recovery = 2 } }, .{ .command = .{ .release_actor = true } }, .{ .halt = {} } };
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
    var bridge = RecoveryBridge{ .state = &state };
    var runtime = host.Runtime{ .actors = &actors, .external = .{ .context = &bridge, .command = RecoveryBridge.command, .previous_screen_position = RecoveryBridge.previousScreen } };
    try std.testing.expectError(error.RandomInputExhausted, runtime.dispatch(0, null, .{ .id = "recovery", .instructions = &code }));
    try std.testing.expectEqual(@as(u8, 0), state.unbalanced[0]);
    try std.testing.expectEqual(@as(usize, 0), actors[0].machine.?.pc);
    try std.testing.expect(!actors[0].released);
    const values = [_]u15{32767};
    var draws = Rules.Draws{ .values = &values };
    state.replay_draws = &draws;
    state.replay_exhausted = false;
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(u8, 2), state.unbalanced[0]);
    try std.testing.expectEqual(@as(usize, 1), draws.cursor);
    try std.testing.expect(actors[0].released and actors[0].machine.?.halted);
}

test "actor status thresholds preserve side Turtle duplicate and zero HP ordering" {
    const content = try @import("battle_fixtures.zig").loadBattle("journey_battle.zon", a);
    defer content.deinit();
    const items = try Field.items.load(a, Field.items.zon);
    defer items.deinit();
    const kinds = [_]@FieldType(vm.Status, "kind"){ .poison, .balloon, .accuracy_reduced, .sleep, .rune_blocked };
    // Source scaled/modulo outputs are 0, 19, 20, 99 and 0 respectively.
    const rolls = [_]u15{ 0, 6553, 6554, 32766, 32767 };
    const percentages = [_]u8{ 0, 19, 20, 99, 0 };
    for (kinds) |kind| for ([_]u8{ 0, 20, 100 }) |threshold| for (rolls, percentages) |roll, percent| for (0..3) |variant| {
        var members: [6]Battle.Member = undefined;
        var state = try Battle.State.init(content.value, items.value, &members, 17);
        const party = variant != 2;
        if (!party and (kind == .poison or kind == .balloon)) continue;
        const target = if (party) @as(usize, 0) else state.partyCount();
        const turtle = variant == 1;
        state.characterMut(0).rune = if (turtle) content.value.systems.?.runeIndex("turtle").? else null;
        const values = [_]u15{ roll, roll };
        var draws = Rules.Draws{ .values = &values };
        state.replay_draws = &draws;
        const request = vm.Status{ .kind = kind, .threshold_percent = threshold };
        try state.requestActorStatus(target, request);
        const expected = !turtle and (if (party) percent < threshold else percent >= threshold);
        const actual = switch (kind) {
            .poison => state.progress.party.at(0).status == .poisoned,
            .balloon => state.progress.party.at(0).balloons > 0,
            .sleep => state.asleep[target] > 0,
            .accuracy_reduced => state.accuracy_reduced[target],
            .rune_blocked => state.rune_blocked[target],
        };
        try std.testing.expectEqual(expected, actual);
        try std.testing.expectEqual(@as(usize, if (turtle) 0 else 1), draws.cursor);
        try state.requestActorStatus(target, request);
        try std.testing.expectEqual(@as(usize, if (turtle) 0 else 2), draws.cursor);
    };
    var members: [6]Battle.Member = undefined;
    var state = try Battle.State.init(content.value, items.value, &members, 17);
    state.characterMut(0).rune = null;
    state.progress.party.at(0).hp = 0;
    state.markPartyKnockout(0);
    const values = [_]u15{0};
    var draws = Rules.Draws{ .values = &values };
    state.replay_draws = &draws;
    try state.requestActorStatus(0, .{ .kind = .poison, .threshold_percent = 20 });
    try std.testing.expectEqual(Field.game_state.Status.poisoned, state.knockout_status[0].?);
    try std.testing.expectEqual(Field.game_state.Status.unconscious, state.progress.party.at(0).status);
    try std.testing.expectEqual(@as(u8, 1), state.status_icons[0].active & 1);
    state.progress.party.at(0).inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
    try std.testing.expect(!state.commitPartyKnockout(0));
    try std.testing.expectEqual(Field.game_state.Status.poisoned, state.revivals[0].?.original_status);
    const revival_start = state.revivals[0].?.started_at;
    state.camera_ticks = revival_start + state.rules.automatic_revival.?.pending_delay;
    state.advanceRevivals();
    state.camera_ticks = revival_start + state.rules.automatic_revival.?.impact_delay;
    state.advanceRevivals();
    try std.testing.expect(state.hp(0) > 0);
    try std.testing.expectEqual(Field.game_state.Status.poisoned, state.progress.party.at(0).status);
    const poisoned = state;
    try std.testing.expectError(error.RandomInputExhausted, state.requestActorStatus(0, .{ .kind = .accuracy_reduced, .threshold_percent = 100 }));
    try std.testing.expect(!state.accuracy_reduced[0]);
    try std.testing.expect(poisoned.progress.equal(state.progress));
    try std.testing.expectError(error.InvalidActorStatus, state.requestActorStatus(state.partyCount(), .{ .kind = .poison, .threshold_percent = 20 }));
    try std.testing.expectError(error.InvalidActorStatus, state.requestActorStatus(12, .{ .kind = .poison, .threshold_percent = 20 }));
    try std.testing.expectError(error.InvalidActorStatus, state.requestActorStatus(0, .{ .kind = .poison, .threshold_percent = 101 }));
}

test "actor status reaches the live playback bridge at its own script clock" {
    const content = try battle_fixtures.loadUnitesBattleAlloc(a);
    defer content.deinit();
    const library = try battle_fixtures.loadUnitesActorsAlloc(a);
    defer library.deinit();
    const items = try Field.items.load(a, Field.items.zon);
    defer items.deinit();
    const programs = try a.dupe(vm.Program, library.value.programs.programs);
    defer a.free(programs);
    var status_code = [_]vm.Instruction{ .{ .delay = 2 }, .{ .command = .{ .status = .{ .kind = .poison, .threshold_percent = 20 } } }, .{ .halt = {} } };
    const waiting = [_]vm.Instruction{ .{ .delay = 100 }, .{ .halt = {} } };
    for (programs) |*program| {
        if (std.mem.eql(u8, program.id, "gremio/unite_9")) program.instructions = &status_code;
        if (std.mem.eql(u8, program.id, "pahn/unite_9")) program.instructions = &waiting;
    }
    var bundle = library.value;
    bundle.programs.programs = programs;
    try bundle.validate();
    for ([_]@FieldType(vm.Status, "kind"){ .poison, .balloon, .sleep }) |kind| for ([_]bool{ false, true }) |turtle| {
        status_code[1].command.status.kind = kind;
        var members: [6]Battle.Member = undefined;
        var state = try Battle.State.init(content.value, items.value, &members, 17);
        state.characterMut(1).rune = if (turtle) content.value.systems.?.runeIndex("turtle").? else null;
        state.unite_actors = &bundle;
        const homes: [12][3]i32 = @splat(.{ 0, 0, 0 });
        try state.unite_vm.begin(&bundle, 0, 1, 6, content.value.initial_party.?, homes[0 .. state.partyCount() + state.enemyCount()], 0);
        const values = [_]u15{0};
        var draws = Rules.Draws{ .values = if (turtle) &.{} else &values };
        state.replay_draws = &draws;
        state.camera_ticks = 1;
        try state.unite_vm.update(&state, @import("battle_camera").settled_pan);
        try std.testing.expectEqual(Field.game_state.Status.healthy, members[1].status);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
        state.camera_ticks = 2;
        try state.unite_vm.update(&state, @import("battle_camera").settled_pan);
        try std.testing.expectEqual(if (!turtle and kind == .poison) Field.game_state.Status.poisoned else Field.game_state.Status.healthy, members[1].status);
        try std.testing.expectEqual(@as(u8, @intFromBool(!turtle and kind == .balloon)), members[1].balloons);
        try std.testing.expectEqual(@as(u8, @intFromBool(!turtle and kind == .sleep)), state.asleep[1]);
        try std.testing.expectEqual(!turtle and kind == .sleep, state.acted[1]);
        try std.testing.expectEqual(@as(usize, if (turtle) 0 else 1), draws.cursor);
        try std.testing.expect(!state.accuracy_reduced[6] and !state.rune_blocked[6]);
        state.camera_ticks = 3;
        try state.unite_vm.update(&state, @import("battle_camera").settled_pan);
        try std.testing.expectEqual(@as(usize, if (turtle) 0 else 1), draws.cursor);
    };
}

test "actor status balloons draw before worn-hat duplicate and departure guards" {
    const content = try @import("battle_fixtures.zig").loadBattle("journey_battle.zon", a);
    defer content.deinit();
    const items = try Field.items.load(a, Field.items.zon);
    defer items.deinit();
    for (0..6) |actor| for (0..4) |existing| for (0..4) |variant| {
        var members: [6]Battle.Member = undefined;
        var state = try Battle.State.init(content.value, items.value, &members, 17);
        state.characterMut(actor).rune = if (variant == 3) content.value.systems.?.runeIndex("turtle").? else null;
        state.characterMut(actor).loadout.head = if (variant == 1) state.gearIndex(.pointed_hat).? else null;
        if (variant == 1 or variant == 2) members[actor].inventory.slots[0] = .{ .id = .pointed_hat, .uses = 0 };
        members[actor].balloons = @intCast(existing);
        const before = members[actor];
        const values = [_]u15{0};
        var draws = Rules.Draws{ .values = if (variant == 3) &.{} else &values };
        state.replay_draws = &draws;
        try state.requestActorStatus(actor, .{ .kind = .balloon, .threshold_percent = 30 });
        const expected: u8 = @intCast(if (variant == 1 or variant == 3) existing else @min(3, existing + 1));
        try std.testing.expectEqual(expected, members[actor].balloons);
        try std.testing.expectEqual(@as(usize, if (variant == 3) 0 else 1), draws.cursor);
        try std.testing.expectEqual(before.hp, members[actor].hp);
        try std.testing.expectEqual(before.status, members[actor].status);
        try std.testing.expect(!state.departed[actor]);
        state.applyRoundBoundaryStatuses();
        try std.testing.expectEqual(expected == 3, state.departed[actor]);
        try std.testing.expectEqual(before.hp, members[actor].hp);
        if (expected == 3) {
            try std.testing.expect(!state.participates(actor));
            try std.testing.expectEqual(@as(u32, 0), state.experienceAward(actor));
        }
    };
    var members: [6]Battle.Member = undefined;
    var state = try Battle.State.init(content.value, items.value, &members, 17);
    state.characterMut(0).rune = null;
    var empty = Rules.Draws{ .values = &.{} };
    state.replay_draws = &empty;
    const before = members;
    try std.testing.expectError(error.RandomInputExhausted, state.requestActorStatus(0, .{ .kind = .balloon, .threshold_percent = 30 }));
    try std.testing.expectEqualDeep(before, members);
    try std.testing.expectError(error.InvalidActorStatus, state.requestActorStatus(state.partyCount(), .{ .kind = .balloon, .threshold_percent = 30 }));
}
