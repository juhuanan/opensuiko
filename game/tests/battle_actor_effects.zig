const std = @import("std");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;
const Battle = @import("battle");
const Field = @import("field");
const support = @import("battle_actor_fixtures.zig");
const resource = support.resource;
const Observer = support.Observer;

test "actor RGB checkpoint preserves an active color and omits the legacy default" {
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
    const neutral = try std.json.Stringify.valueAlloc(a, actors[0], .{});
    defer a.free(neutral);
    try std.testing.expect(std.mem.indexOf(u8, neutral, "\"color\"") == null);
    const code = [_]vm.Instruction{ .{ .command = .{ .color = .{ 255, 64, 64 } } }, .{ .delay = 4 }, .{ .command = .{ .animation = 1 } }, .{ .command = .{ .reset_draw = false } }, .{ .delay = 3 }, .{ .command = .{ .color = @splat(128) } }, .{ .halt = {} } };
    var runtime = host.Runtime{ .actors = &actors };
    try runtime.dispatch(0, null, .{ .id = "rgb", .instructions = &code });
    try runtime.stepActor(0);
    const bytes = try std.json.Stringify.valueAlloc(a, actors[0], .{});
    defer a.free(bytes);
    const restored = try std.json.parseFromSlice(host.Actor, a, bytes, .{});
    defer restored.deinit();
    var resumed = [_]host.Actor{restored.value};
    var other = host.Runtime{ .actors = &resumed };
    for (0..7) |update| {
        try runtime.stepActor(0);
        try other.stepActor(0);
        try std.testing.expectEqualDeep(actors[0], resumed[0]);
        try std.testing.expectEqualDeep(@as(?[3]u8, if (update < 5) .{ 255, 64, 64 } else @splat(128)), actors[0].color);
    }
    try std.testing.expectEqualDeep(@as(?[3]u8, @splat(128)), resumed[0].color);
    try std.testing.expect(actors[0].machine.?.halted);
}

test "actor RGB is local to each newly allocated child node" {
    const child_code = [_]vm.Instruction{ .{ .delay = 1 }, .{ .command = .{ .color = .{ 64, 128, 255 } } }, .{ .halt = {} } };
    const programs = [_]vm.Program{.{ .id = "child", .instructions = &child_code }};
    const resources = [_]host.Resource{resource};
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
    var children: [1]?host.Actor = @splat(null);
    var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = .{ .programs = .{ .schema = "suikoden-actor-programs/12", .programs = &programs }, .resources = .{ .schema = "suikoden-actor-animations/1", .resources = &resources } } };
    const code = [_]vm.Instruction{ .{ .command = .{ .color = .{ 255, 64, 64 } } }, .{ .command = .{ .child = .{ .program = "child", .resource = "actor", .animation = 0, .offset = .{ 0, 0, 0 } } } }, .{ .halt = {} } };
    try runtime.dispatch(0, null, .{ .id = "parent", .instructions = &code });
    try std.testing.expect(children[0].?.color == null);
    try runtime.stepActor(1);
    try std.testing.expectEqualDeep(@as(?[3]u8, .{ 64, 128, 255 }), children[0].?.color);
    try std.testing.expectEqualDeep(@as(?[3]u8, .{ 255, 64, 64 }), actors[0].color);
}

test "actor RGB reaches common body reactions and every auxiliary piece without moving them" {
    const content = try Battle.load(a, @embedFile("fixtures/journey_unites_battle.json"));
    defer content.deinit();
    const library = try host.loadBundle(a, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer library.deinit();
    const items = try Field.items.load(a, Field.items.zon);
    defer items.deinit();
    var members: [6]Battle.Member = undefined;
    var state = try Battle.State.init(content.value, items.value, &members, 17);
    try state.attachUniteActors(&library.value);
    const index = for (library.value.animations.resources, 0..) |value, i| {
        if (std.mem.eql(u8, value.id, "hero")) break i;
    } else return error.MissingHeroResource;
    state.unite_vm.actors[0] = try host.Actor.init(library.value.animations.resources[index], .{ 0, 0, 0 });
    state.unite_vm.scripted_actors[0] = .{ .family = .counter, .leader = 0, .resource = @intCast(index) };
    state.unite_vm.counter_actions[0] = .{ .kind = .ordinary_hit, .attacker = 6, .defender = 0, .start_at = 0, .controller_done = true };
    const before = Battle.layout.actorLayout(state, 0);
    try std.testing.expect(state.spellReaction(0) == null);
    state.unite_vm.actors[0].color = .{ 255, 64, 64 };
    const reaction = state.spellReaction(0).?;
    try std.testing.expectEqualDeep([3]u8{ 255, 64, 64 }, reaction.color);
    try std.testing.expect(reaction.entry == null);
    const after = Battle.layout.actorLayout(state, 0);
    try std.testing.expectEqualDeep(before.point, after.point);
    try std.testing.expectEqualDeep(before.sprite, after.sprite);
    state.unite_vm.actors[0].color = @splat(128);
    try std.testing.expectEqualDeep([3]u8{ 128, 128, 128 }, state.spellReaction(0).?.color);
    state.unite_vm.actors[0].visible = false;
    try std.testing.expect(!state.spellReaction(0).?.visible);
    state.unite_vm.actors[0].visible = true;
    state.unite_vm.scripted_actors[0] = null;
    try std.testing.expect(state.spellReaction(0) == null);
    for ([_]bool{ false, true }) |secondary| {
        var child = try host.Actor.init(library.value.animations.resources[index], .{ 0, 0, 0 });
        child.has_draw_record = secondary;
        state.unite_vm.auxiliary[0] = child;
        var count: usize = 0;
        while (Battle.layout.uniteAuxiliaryPiece(state, 0, count)) |neutral| : (count += 1) {
            try std.testing.expectEqualDeep([3]u8{ 128, 128, 128 }, neutral.color);
            state.unite_vm.auxiliary[0].?.color = .{ 255, 64, 64 };
            const colored = Battle.layout.uniteAuxiliaryPiece(state, 0, count).?;
            try std.testing.expectEqualDeep([3]u8{ 255, 64, 64 }, colored.color);
            try std.testing.expectEqualDeep(neutral.vertices, colored.vertices);
            try std.testing.expectEqualDeep(neutral.sprite, colored.sprite);
            state.unite_vm.auxiliary[0].?.color = null;
        }
        try std.testing.expect(count > 0);
    }
}

test "actor palette cycle survives script halt and rejects missing or invalid configuration" {
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
    var runtime = host.Runtime{ .actors = &actors };
    const missing = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .id = "palette_cycle", .binding = .shared } } }, .{ .halt = {} } };
    try std.testing.expectError(error.MissingPaletteCycleConfig, runtime.dispatch(0, null, .{ .id = "missing", .instructions = &missing }));
    const invalid = [_]vm.Instruction{ .{ .command = .{ .palette_cycle = .{ .variants = .{ 1, 2, 7 }, .updates = 1 } } }, .{ .halt = {} } };
    try std.testing.expectError(error.InvalidPaletteCycleConfig, runtime.dispatch(0, null, .{ .id = "invalid", .instructions = &invalid }));
    try std.testing.expectError(error.InvalidActorPrograms, (vm.Packet{ .schema = "suikoden-actor-programs/7", .programs = &.{.{ .id = "invalid", .instructions = &invalid }} }).validate());
    const code = [_]vm.Instruction{ .{ .command = .{ .palette_cycle = .{ .variants = .{ 1, 2, 3 }, .updates = 1 } } }, .{ .command = .{ .effect = .{ .id = "palette_cycle", .binding = .shared } } }, .{ .halt = {} } };
    try runtime.dispatch(0, null, .{ .id = "cycle", .instructions = &code });
    try std.testing.expect(actors[0].machine.?.halted);
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(i16, 1), actors[0].shared_value);
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(u8, 2), actors[0].palette.shared);
    actors[0].shared_value = 99;
    try runtime.stepActor(0);
    try std.testing.expect(actors[0].palette == .resource and !actors[0].palette_cycle_active);
}

test "actor blue trail captures retained projection freezes allocation pose wraps and tears down after halt" {
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
    var observer = Observer{};
    var runtime = host.Runtime{ .actors = &actors, .external = .{ .context = &observer, .command = Observer.command, .previous_screen_position = Observer.previousScreen } };
    const code = [_]vm.Instruction{ .{ .command = .{ .animation = 1 } }, .{ .command = .{ .effect = .{ .id = "blue_afterimages", .binding = .shared } } }, .{ .halt = {} } };
    try runtime.dispatch(0, null, .{ .id = "trail", .instructions = &code });
    try std.testing.expect(actors[0].machine.?.halted and actors[0].blue_trail == null);
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(i16, 1), actors[0].shared_value);
    try std.testing.expect(!actors[0].blue_trail.?.visible);
    try std.testing.expectEqual(@as(u16, 0), actors[0].blue_trail.?.pose);
    for (1..11) |update| {
        if (update == 4) actors[0].visible = false;
        observer.screen = .{ .x = @floatFromInt(update * 10), .y = @floatFromInt(update * 20), .depth = @floatFromInt(100 + update) };
        try runtime.stepActor(0);
        const trail = actors[0].blue_trail.?;
        try std.testing.expect(trail.visible);
        try std.testing.expectEqual(observer.screen.depth, trail.depth);
        try std.testing.expectEqual([2]f32{ observer.screen.x, observer.screen.y }, trail.newest(0).position);
        try std.testing.expectEqual(@as(u16, 0), trail.newest(0).pose);
        try std.testing.expectEqual([3]u8{ 255, 255, 255 }, trail.newest(0).color);
        try std.testing.expectEqual([3]u8{ 0, 0, 255 }, trail.newest(7).color);
        if (update >= 8) {
            for (0..8) |age| {
                const sample = trail.newest(@intCast(age));
                try std.testing.expectEqual([2]f32{ @floatFromInt((update - age) * 10), @floatFromInt((update - age) * 20) }, sample.position);
                const shades = [_]u8{ 255, 218, 182, 145, 109, 72, 36, 0 };
                try std.testing.expectEqual(shades[age], sample.color[0]);
            }
        }
    }
    try std.testing.expectEqual(@as(u16, 1), actors[0].currentFrame().pose);
    actors[0].shared_value = 99;
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(i16, 100), actors[0].shared_value);
    try std.testing.expect(actors[0].blue_trail != null and !actors[0].blue_trail.?.visible);
    try runtime.stepActor(0);
    try std.testing.expect(actors[0].blue_trail == null and !actors[0].blue_trail_active);
    try std.testing.expectEqual(@as(usize, 0), observer.effects);
    try std.testing.expectEqual(@as(usize, 11), observer.captures);
}

test "actor blue trail requires projection and refuses nonfinite captures without initializing" {
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
    var runtime = host.Runtime{ .actors = &actors };
    const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .id = "blue_afterimages", .binding = .shared } } }, .{ .halt = {} } };
    const program = vm.Program{ .id = "trail", .instructions = &code };
    try std.testing.expectError(error.MissingActorProjection, runtime.dispatch(0, null, program));
    try std.testing.expect(!actors[0].blue_trail_active);
    var observer = Observer{};
    runtime.external = .{ .context = &observer, .command = Observer.command, .previous_screen_position = Observer.previousScreen };
    try runtime.dispatch(0, null, program);
    try std.testing.expectError(error.ActorEffectAlreadyActive, runtime.dispatch(0, null, program));
    actors[0].machine = null;
    observer.screen.x = std.math.nan(f32);
    try std.testing.expectError(error.InvalidActorProjection, runtime.stepActor(0));
    try std.testing.expect(actors[0].blue_trail == null and actors[0].shared_value == 0);
    observer.screen.x = 10;
    try runtime.stepActor(0);
    try std.testing.expect(actors[0].blue_trail != null and actors[0].shared_value == 1);
}
