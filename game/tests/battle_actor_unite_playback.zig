const std = @import("std");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;
const camera = @import("battle_camera");
const support = @import("battle_actor_fixtures.zig");
const Observer = support.Observer;
const copyUniteBindings = support.copyUniteBindings;

test "nine exported Unite child bindings spawn with their original animation owner and home" {
    const Fixture = struct { programs: vm.Packet, animations: host.Resources };
    const parsed = try std.json.parseFromSlice(Fixture, a, @embedFile("fixtures/unite_actor_vm.json"), .{});
    defer parsed.deinit();
    try parsed.value.programs.validate();
    try parsed.value.animations.validate();
    var checked: usize = 0;
    for (parsed.value.programs.programs) |program| for (program.instructions) |instruction| {
        if (instruction != .command or instruction.command != .child) continue;
        const child = instruction.command.child;
        const separator = std.mem.indexOfScalar(u8, program.id, '/').?;
        const source_resource = parsed.value.animations.find(program.id[0..separator]).?;
        var actors = [_]host.Actor{ try host.Actor.init(source_resource, .{ 0, 0, 0 }), try host.Actor.init(source_resource, .{ 100 * 4096, 20 * 4096, -30 * 4096 }) };
        var pool = [_]?host.Actor{ null, null };
        var observer = Observer{};
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &pool, .library = .{ .programs = parsed.value.programs, .resources = parsed.value.animations }, .external = .{ .context = &observer, .command = Observer.command, .previous_screen_position = Observer.previousScreen } };
        try runtime.dispatch(0, 1, program);
        var parent_position = actors[0].position_q12;
        for (0..500) |_| {
            if (pool[1] != null) break;
            parent_position = actors[0].position_q12;
            try runtime.stepActor(0);
        }
        const spawned = pool[1] orelse return error.ChildDidNotSpawn;
        try std.testing.expect(pool[0] == null);
        try std.testing.expectEqual(@as(?u16, 0), spawned.owner);
        try std.testing.expectEqual(child.animation, spawned.animation);
        try std.testing.expectEqualStrings(child.resource, spawned.resource.?.id);
        try std.testing.expectEqual(if (child.home == .parent_owner) actors[1].position_q12 else spawned.position_q12, spawned.home_q12);
        for (0..3) |axis| try std.testing.expectEqual(parent_position[axis] + @as(i32, child.offset[axis]) * 4096, spawned.position_q12[axis]);
        // Child sound and mailbox entry execute during spawn; its effect callback waits for polling.
        if (std.mem.eql(u8, child.resource, "shared_impacts")) {
            try std.testing.expect(!spawned.has_draw_record);
            try std.testing.expectEqual(actors[0].currentFrame().attachment, [2]i16{ spawned.screen_offset[0], spawned.screen_offset[1] });
            try std.testing.expect(spawned.machine.?.instructions[spawned.machine.?.pc] == .wait);
            var duration: usize = 0;
            for (spawned.resource.?.find(child.animation).?.frames) |frame| duration += frame.updates;
            try std.testing.expectEqual(@as(usize, 19), duration);
            for (0..duration) |_| try runtime.stepActor(3);
            try std.testing.expect(!pool[1].?.visible);
            try runtime.stepActor(3);
            try std.testing.expect(pool[1] == null);
        } else {
            try std.testing.expect(spawned.machine.?.resuming_command);
            try std.testing.expectEqual(@as(i16, 0), spawned.shared_value);
        }
        checked += 1;
    };
    try std.testing.expectEqual(@as(usize, 9), checked);
}

test "exported Lepant palette cycle follows four-update phases and restores on mailbox stop" {
    const Fixture = struct { programs: vm.Packet, animations: host.Resources };
    const parsed = try std.json.parseFromSlice(Fixture, a, @embedFile("fixtures/unite_actor_vm.json"), .{});
    defer parsed.deinit();
    try parsed.value.programs.validate();
    try parsed.value.animations.validate();
    const actor_resource = parsed.value.animations.find("lepant").?;
    var actors = [_]host.Actor{ try host.Actor.init(actor_resource, .{ 0, 0, 0 }), try host.Actor.init(actor_resource, .{ 100 * 4096, 20 * 4096, -30 * 4096 }) };
    var observer = Observer{};
    var runtime = host.Runtime{ .actors = &actors, .external = .{ .context = &observer, .command = Observer.command, .previous_screen_position = Observer.previousScreen } };
    try runtime.dispatch(0, 1, parsed.value.programs.find("lepant/unite_10").?);
    try std.testing.expect(actors[0].palette == .resource);
    var hit: usize = 0;
    var ready: usize = 0;
    for (1..74) |update| {
        try runtime.stepActor(0);
        if (hit == 0 and actors[0].signals & 2 != 0) hit = update;
        if (ready == 0 and actors[0].signals & 4 != 0) ready = update;
        for ([_]struct { update: usize, variant: u8 }{ .{ .update = 2, .variant = 1 }, .{ .update = 5, .variant = 2 }, .{ .update = 9, .variant = 3 }, .{ .update = 13, .variant = 1 }, .{ .update = 59, .variant = 3 } }) |sample| {
            if (update == sample.update) try std.testing.expectEqual(sample.variant, actors[0].palette.shared);
        }
        if (update == 1) try std.testing.expect(actors[0].palette == .resource and actors[0].shared_value == 1);
        if (update >= 60) try std.testing.expect(actors[0].palette == .resource and !actors[0].palette_cycle_active and actors[0].palette_cycle_state == null);
    }
    try std.testing.expectEqual(@as(usize, 45), hit);
    try std.testing.expectEqual(@as(usize, 73), ready);
    try std.testing.expect(actors[0].machine.?.halted);
    try std.testing.expectEqual([3]i32{ -50 * 4096, 20 * 4096, -30 * 4096 }, actors[0].position_q12);
    try std.testing.expectEqual(@as(usize, 2), observer.sounds);
    try std.testing.expectEqual(@as(usize, 0), observer.effects);
}

test "Bumpy actor controls preserve delayed entry phase motion and secondary damage signal" {
    const battle = @import("battle");
    const parsed = try host.loadBundle(a, @embedFile("fixtures/unite_actor_library.json"));
    defer parsed.deinit();
    var unites: [32]host.UniteBinding = undefined;
    const bundle = copyUniteBindings(parsed.value, &unites);
    try std.testing.expectEqual(@as(?u16, 1), unites[6].dispatch_after);
    // Isolate actor ordering from the normal-gameplay scene qualification.
    unites[6].dispatch_after = 1;
    try bundle.validate();
    const Scene = struct {
        unite_actors: ?*const host.Bundle,
        camera_ticks: u32 = 0,
        unite_flags: [12]u16 = @splat(0),
        actor_camera: ?camera.ActorController = null,
        recovery: [6]u8 = @splat(0),
        pub fn partyCount(_: @This()) usize {
            return 6;
        }
        pub fn enemyCount(_: @This()) usize {
            return 1;
        }
        pub fn prepareUniteScene(_: *@This(), _: usize) !void {}
        pub fn requestUniteRecovery(self: *@This(), actor: usize, value: u8) !void {
            self.recovery[actor] = value;
        }
    };
    for (0..2) |owner| {
        var scene = Scene{ .unite_actors = &bundle };
        var playback = battle.unite_playback.State{};
        var homes: [7][3]i32 = @splat(.{ 0, 0, 0 });
        homes[0] = .{ -100 * 4096, -20 * 4096, 0 };
        homes[1] = .{ -150 * 4096, 20 * 4096, 0 };
        homes[6] = .{ 120 * 4096, 0, 0 };
        try playback.begin(&bundle, 6, @intCast(owner), 6, &.{ "krin", "humphrey", "hero", "pahn", "gremio", "viktor" }, &homes, 0);
        playback.actors[6] = host.Actor.anchor(homes[6], homes[6], .{ -4, 3 });
        scene.unite_flags[1] = 2; // Reservation state must not trigger a phase before initializer/entry.
        var switched: ?u32 = null;
        var damage: ?u32 = null;
        var ready: ?u32 = null;
        var end: ?u32 = null;
        var assists: usize = 0;
        for (1..401) |age| {
            scene.camera_ticks = @intCast(age);
            const before = playback.actors[0].position_q12;
            try playback.advanceTransition(&bundle, @intCast(owner), &scene.unite_flags);
            if (playback.members[0].?.pending_dispatch) {
                try std.testing.expect(switched == null);
                switched = @intCast(age);
                try std.testing.expectEqualDeep(before, playback.actors[0].position_q12);
                try std.testing.expectEqual(@as(u16, 0), scene.unite_flags[1] & 2);
            }
            if (playback.hitReady(0)) {
                assists += 1;
                scene.unite_flags[0] &= ~@as(u16, 2);
                playback.actors[0].signals &= ~@as(u16, 2);
            }
            if (playback.signalReady(0, 16)) {
                try std.testing.expect(damage == null);
                damage = @intCast(age);
                scene.unite_flags[0] &= ~@as(u16, 16);
                playback.actors[0].signals &= ~@as(u16, 16);
            }
            if (playback.allReady(owner) and ready == null) ready = @intCast(age);
            for (0..2) |actor| {
                const q = playback.actors[actor].position_q12;
                const point = camera.projectScene(camera.settled_pan, .{ q[0] >> 12, q[1] >> 12, q[2] >> 12 }, .{}).?;
                playback.previous_points[actor] = .{ .x = point.x * 2, .y = point.y * 2, .depth = point.depth };
            }
            try playback.update(&scene, camera.settled_pan);
            if (age >= 144 and age < 164) try std.testing.expectEqual(host.Palette{ .shared = 0 }, playback.actors[0].palette);
            if (age == 164) try std.testing.expectEqual(host.Palette{ .resource = {} }, playback.actors[0].palette);
            try std.testing.expectEqual(age >= 81, playback.members[1].?.initialized);
            if (age == 81) try std.testing.expectEqual(@as(u16, 1), playback.members[1].?.age);
            if (playback.actors[0].released and playback.actors[1].released) {
                end = @intCast(age);
                break;
            }
        }
        try std.testing.expect(switched != null and damage != null and ready != null and end != null);
        try std.testing.expectEqual(@as(?u32, 144), switched);
        try std.testing.expectEqual(@as(?u32, 165), damage);
        try std.testing.expectEqual(@as(?u32, 213), ready);
        try std.testing.expectEqual(@as(?u32, 246), end);
        try std.testing.expectEqual(@as(usize, 1), assists);
        try std.testing.expectEqualDeep(homes[0], playback.actors[0].position_q12);
        try std.testing.expectEqualDeep(homes[1], playback.actors[1].position_q12);
    }
}

test "Fatal actor controls wait for partner signal and retain independent returns for both owners" {
    const battle = @import("battle");
    const parsed = try host.loadBundle(a, @embedFile("fixtures/unite_actor_library.json"));
    defer parsed.deinit();
    var unites: [32]host.UniteBinding = undefined;
    const bundle = copyUniteBindings(parsed.value, &unites);
    try std.testing.expectEqual(@as(?u16, 1), unites[13].dispatch_after);
    // Actor-only qualification; normal battle admission requires complete scene art/reaction checks.
    unites[13].dispatch_after = 1;
    try bundle.validate();
    const Scene = struct {
        unite_actors: ?*const host.Bundle,
        camera_ticks: u32 = 0,
        unite_flags: [12]u16 = @splat(0),
        actor_camera: ?camera.ActorController = null,
        pub fn partyCount(_: @This()) usize {
            return 6;
        }
        pub fn enemyCount(_: @This()) usize {
            return 1;
        }
        pub fn prepareUniteScene(_: *@This(), _: usize) !void {}
        pub fn requestUniteRecovery(_: *@This(), _: usize, _: u8) !void {}
    };
    for (0..2) |owner| {
        var scene = Scene{ .unite_actors = &bundle };
        var playback = battle.unite_playback.State{};
        var homes: [7][3]i32 = @splat(.{ 0, 0, 0 });
        homes[0] = .{ -100 * 4096, -20 * 4096, 0 };
        homes[1] = .{ -150 * 4096, 20 * 4096, 0 };
        homes[6] = .{ 120 * 4096, 0, 0 };
        try playback.begin(&bundle, 13, @intCast(owner), 6, &.{ "gen", "kamandol", "hero", "pahn", "gremio", "viktor" }, &homes, 0);
        playback.actors[6] = host.Actor.anchor(homes[6], homes[6], .{ -4, 3 });
        scene.unite_flags[1] = 16;
        var started: ?u32 = null;
        var reaction: ?u32 = null;
        var damage: ?u32 = null;
        var ready: ?u32 = null;
        var end: ?u32 = null;
        for (1..401) |age| {
            scene.camera_ticks = @intCast(age);
            try playback.advanceTransition(&bundle, @intCast(owner), &scene.unite_flags);
            if (!playback.members[0].?.deferred_entry and started == null) started = @intCast(age);
            if (playback.hitReady(0)) {
                try std.testing.expect(reaction == null);
                reaction = @intCast(age);
                scene.unite_flags[0] &= ~@as(u16, 2);
                playback.actors[0].signals &= ~@as(u16, 2);
            }
            if (playback.hitReady(1)) {
                try std.testing.expect(damage == null);
                damage = @intCast(age);
                scene.unite_flags[1] &= ~@as(u16, 2);
                playback.actors[1].signals &= ~@as(u16, 2);
            }
            if (playback.allReady(owner) and ready == null) ready = @intCast(age);
            for (0..2) |actor| {
                const q = playback.actors[actor].position_q12;
                const point = camera.projectScene(camera.settled_pan, .{ q[0] >> 12, q[1] >> 12, q[2] >> 12 }, .{}).?;
                playback.previous_points[actor] = .{ .x = point.x * 2, .y = point.y * 2, .depth = point.depth };
            }
            try playback.update(&scene, camera.settled_pan);
            if ((age >= 15 and age <= 35) or (age >= 194 and age <= 214)) {
                const trail = playback.actors[1].blue_trail.?;
                try std.testing.expectEqual(@as(u16, 4), trail.pose);
                try std.testing.expectEqual((age > 15 and age < 35) or (age > 194 and age < 214), trail.visible);
            }
            if (age == 36 or age == 215) try std.testing.expect(playback.actors[1].blue_trail == null);
            try std.testing.expectEqual(age >= 61, playback.members[0].?.initialized);
            if (age < 61) {
                try std.testing.expect(playback.pose(0) == null);
                try std.testing.expectEqualDeep(homes[0], playback.actors[0].position_q12);
                try std.testing.expectEqual(@as(u16, 0), playback.members[0].?.age);
            }
            if (age == 61) {
                try std.testing.expectEqual(@as(u16, 1), playback.members[0].?.age);
                try std.testing.expectEqual(@as(u16, 0), scene.unite_flags[1] & 16);
            }
            if (playback.actors[0].released and playback.actors[1].released) {
                end = @intCast(age);
                break;
            }
        }
        try std.testing.expectEqual(@as(?u32, 61), started);
        try std.testing.expectEqual(@as(?u32, 125), reaction);
        try std.testing.expectEqual(@as(?u32, 252), damage);
        try std.testing.expectEqual(@as(?u32, 272), ready);
        try std.testing.expectEqual(@as(?u32, 317), end);
        try std.testing.expectEqualDeep(homes[0], playback.actors[0].position_q12);
        try std.testing.expectEqualDeep(homes[1], playback.actors[1].position_q12);
    }
}

test "Beat callback child survives normal playback rebind and preserves its dispatch sound" {
    const battle = @import("battle");
    const parsed = try host.loadBundle(a, @embedFile("fixtures/beat_actor_library.json"));
    defer parsed.deinit();
    const bundle = parsed.value;
    const Scene = struct {
        unite_actors: ?*const host.Bundle,
        camera_ticks: u32 = 0,
        unite_flags: [12]u16 = @splat(0),
        actor_camera: ?camera.ActorController = null,
        recovery: [6]u8 = @splat(0),
        pub fn partyCount(_: @This()) usize {
            return 2;
        }
        pub fn enemyCount(_: @This()) usize {
            return 1;
        }
        pub fn prepareUniteScene(_: *@This(), _: usize) !void {}
        pub fn requestUniteRecovery(self: *@This(), actor: usize, value: u8) !void {
            self.recovery[actor] = value;
        }
    };
    const block = camera.Block{ .focus = .{ 0, 0, 0 }, .angles = .{ 0, 0, 0 }, .translation = .{ 0, 0, 1024 }, .scale = .{ 1024, 1024, 1024 } };
    const homes = [_][3]i32{ .{ 0, 0, 0 }, .{ 0, 40 * 4096, 0 }, .{ 120 * 4096 + 17, 25 * 4096 + 23, 0 } };
    for (0..2) |order| {
        const party: [2][]const u8 = if (order == 0) .{ "pahn", "ronnie" } else .{ "ronnie", "pahn" };
        const pahn: usize = order;
        const bell: usize = 1 - order;
        var scene = Scene{ .unite_actors = &bundle };
        var playback = battle.unite_playback.State{};
        try playback.begin(&bundle, 27, @intCast(order), 2, &party, &homes, 0);
        var spawned = false;
        var completed = false;
        var sound_count: usize = 0;
        for (0..451) |tick| {
            scene.camera_ticks = @intCast(tick);
            const before = playback.actors[bell].position_q12;
            if (tick == 299) try playback.emitSound(scene.camera_ticks, @intCast(pahn), 0x7fff);
            try playback.advanceCallbackChild(&scene, @intCast(order), homes[2], .{ 200, -190 }, block);
            try playback.advanceTransition(&bundle, @intCast(order), &scene.unite_flags);
            if (playback.hitReady(pahn)) {
                try std.testing.expectEqual(@as(usize, 62), tick);
                scene.unite_flags[pahn] &= ~@as(u16, 2);
                playback.actors[pahn].signals &= ~@as(u16, 2);
            }
            if (playback.hitReady(bell)) {
                try std.testing.expectEqual(@as(usize, 330), tick);
                scene.unite_flags[bell] &= ~@as(u16, 2);
                playback.actors[bell].signals &= ~@as(u16, 2);
            }
            if (!spawned and playback.hasAuxiliary()) {
                try std.testing.expectEqual(@as(usize, 299), tick);
                const child = playback.auxiliary[playback.auxiliary_capacity - 1].?;
                try std.testing.expectEqualDeep([3]i32{ before[0] - 10 * 4096, before[1], before[2] - 20 * 4096 }, child.position_q12);
                try std.testing.expectEqualDeep(homes[2], child.home_q12);
                try std.testing.expectEqualDeep([2]i32{ 200, -190 }, child.offset_destination);
                try std.testing.expectEqual(@as(i16, 99), playback.actors[bell].shared_value);
                spawned = true;
            }
            if (!completed and playback.allReady(order)) {
                try std.testing.expectEqual(@as(usize, 343), tick);
                try std.testing.expect(playback.hasAuxiliary());
                completed = true;
            }
            try playback.update(&scene, block);
            const sounds = playback.takeSounds();
            if (tick == 299) {
                try std.testing.expect(sounds.len >= 2);
                try std.testing.expectEqual(battle.unite_playback.Sound{ .actor = @intCast(pahn), .id = 0x7fff }, sounds[0]);
                try std.testing.expectEqual(@as(u16, 1316), sounds[1].id);
            }
            for (sounds) |sound| if (sound.id == 1316) {
                sound_count += 1;
            };
            if (tick == 390) {
                try std.testing.expect(playback.hasAuxiliary());
                try std.testing.expect(!playback.auxiliary[playback.auxiliary_capacity - 1].?.visible);
            }
            if (tick == 391) try std.testing.expect(!playback.hasAuxiliary());
        }
        try std.testing.expect(spawned and completed);
        try std.testing.expectEqual(@as(usize, 1), sound_count);
        try std.testing.expectEqual(@as(u8, 2), scene.recovery[pahn]);
        try std.testing.expectEqual(@as(u8, 0), scene.recovery[bell]);
    }
}
