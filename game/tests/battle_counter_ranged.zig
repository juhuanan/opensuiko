const std = @import("std");
const battle_fixtures = @import("battle_fixtures.zig");
const battle = @import("battle");
const counter = battle.counter;
const host = battle.actor_host;
const vm = battle.actor_program;
const allocator = std.testing.allocator;
const field = @import("field");
const Sounds = @import("battle_counter_fixtures.zig").Sounds;

test "ranged source programs deliver hits and begin dodges before contact" {
    const Fixture = struct { programs: vm.Packet, animations: host.Resources, bindings: []const counter.RangedAttacker, dodges: []const counter.PartyReaction, critical_camera: counter.RangedCamera };
    const parsed = try @import("zon_load").document.parse(Fixture, allocator, @embedFile("fixtures/party_ranged_actor_library.zon"), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    const data = parsed.value;
    const packet = counter.Packet{ .schema = "suikoden-counter-actors/7", .programs = data.programs, .animations = data.animations, .defenders = &.{}, .enemies = &.{}, .ranged = .{ .attackers = data.bindings, .dodges = data.dodges, .critical_camera = data.critical_camera } };
    for ([_][]const u8{ "cleo", "ted", "juppo" }) |name| for ([_]struct { kind: counter.Kind, critical: bool }{
        .{ .kind = .ranged_hit, .critical = false },
        .{ .kind = .ranged_miss, .critical = false },
        .{ .kind = .ranged_hit, .critical = true },
    }) |case| {
        const kind = case.kind;
        var actors = [_]host.Actor{
            try host.Actor.init(data.animations.find(name).?, .{ 120 * 4096, 40 * 4096, 0 }),
            try host.Actor.init(data.animations.find("crow").?, .{ -128 * 4096, 0, 0 }),
        };
        var children: [4]?host.Actor = @splat(null);
        var sounds = Sounds{};
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = packet.library(), .external = .{ .context = &sounds, .command = Sounds.command, .previous_screen_position = Sounds.previous } };
        var action = try counter.Action.beginFor(packet, &runtime, 0, 1, kind);
        action.critical = case.critical;
        var contact: ?usize = null;
        var response: ?usize = null;
        var signal_two: ?usize = null;
        var critical_impact = false;
        var white = false;
        for (1..301) |tick| {
            if (action.stage == .returning) try action.advance(packet, &runtime);
            for (0..2) |actor| {
                if (action.callbackActor() == @as(u8, @intCast(actor))) {
                    const before = action.stage;
                    try action.advance(packet, &runtime);
                    if (before == .approach and action.stage == .hurt) response = tick;
                    if (action.stage == .contact) {
                        contact = tick;
                        try action.acknowledgeContact(packet, &runtime);
                        const binding = packet.rangedAttacker(name).?;
                        const selected = if (case.critical) binding.critical_hurt_program.? else binding.hurt_program;
                        try std.testing.expect(actors[1].machine.?.instructions.ptr == packet.programs.find(selected).?.instructions.ptr);
                    }
                    if (action.returnReady(runtime)) try action.beginReturn(packet, &runtime);
                }
                try runtime.stepActor(@intCast(actor));
            }
            for (0..children.len) |child| if (children[child] != null) {
                const expected_impact: u16 = if (std.mem.eql(u8, name, "juppo")) 3 else 19;
                if (children[child].?.resource != null and std.mem.eql(u8, children[child].?.resource.?.id, "shared_impacts") and children[child].?.animation == expected_impact) critical_impact = true;
                try runtime.stepActor(@intCast(actors.len + child));
            };
            if (actors[1].palette == .shared and actors[1].palette.shared == 0) white = true;
            if (signal_two == null and actors[0].signals & 2 != 0) signal_two = tick;
            if (action.stage == .released) break;
        }
        try std.testing.expect(action.stage == .released);
        try std.testing.expectEqual(kind == .ranged_hit and (case.critical or std.mem.eql(u8, name, "juppo")), critical_impact);
        if (kind == .ranged_hit) try std.testing.expect(white);
        if (kind == .ranged_hit) {
            try std.testing.expect(contact != null and response == null);
            try std.testing.expect(actors[0].signals & 16 != 0);
        } else {
            try std.testing.expect(contact == null and response != null and signal_two != null);
            try std.testing.expect(response.? <= signal_two.?);
        }
        for (actors) |actor| try std.testing.expect(actor.machine.?.halted and actor.highlights == 0);
    };
}

test "ranged attacks use the live battle scheduler for hit miss protection and knockout" {
    const Fixture = struct { programs: vm.Packet, animations: host.Resources, bindings: []const counter.RangedAttacker, dodges: []const counter.PartyReaction, critical_camera: counter.RangedCamera };
    const ranged = try @import("zon_load").document.parse(Fixture, allocator, @embedFile("fixtures/party_ranged_actor_library.zon"), .{ .ignore_unknown_fields = true });
    defer ranged.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/parry_battle.zon"));
    defer content.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const scenes = try battle_fixtures.loadParrySpellScenesAlloc(allocator);
    defer scenes.deinit();
    var scene_packet = scenes.value;
    const impacts = try allocator.alloc(@TypeOf(scene_packet.unite_impacts[0]), scene_packet.unite_impacts.len + 1);
    defer allocator.free(impacts);
    @memcpy(impacts[0..scene_packet.unite_impacts.len], scene_packet.unite_impacts);
    impacts[impacts.len - 1] = impacts[0];
    impacts[impacts.len - 1].id = 3;
    scene_packet.unite_impacts = impacts;
    scene_packet.schema = "suikoden-spell-scenes/46";
    const bundle = host.Bundle{ .schema = "suikoden-unite-actors/21", .programs = ranged.value.programs, .animations = ranged.value.animations, .unites = &.{}, .counter = .{ .defenders = &.{}, .enemies = &.{}, .ranged = .{ .attackers = ranged.value.bindings, .dodges = ranged.value.dodges, .critical_camera = ranged.value.critical_camera } } };
    const Case = struct {
        id: enum { fire_weakness, miss, protected, knockout, critical, repeat_hit, miss_then_hit, hit_then_miss, retarget, no_target },
        rolls: []const u15,
        hits: usize,
        projectiles: usize,
        double_beat: bool = false,
    };
    const cases = [_]Case{
        .{ .id = .fire_weakness, .rolls = &.{ 0, 99, 24 }, .hits = 1, .projectiles = 1 },
        .{ .id = .miss, .rolls = &.{ 99, 99, 24 }, .hits = 0, .projectiles = 1 },
        .{ .id = .protected, .rolls = &.{ 0, 99, 24 }, .hits = 0, .projectiles = 1 },
        .{ .id = .knockout, .rolls = &.{ 0, 99, 24 }, .hits = 1, .projectiles = 1 },
        .{ .id = .critical, .rolls = &.{ 0, 0, 24 }, .hits = 1, .projectiles = 1 },
        .{ .id = .repeat_hit, .rolls = &.{ 0, 99, 24, 0, 99, 24 }, .hits = 2, .projectiles = 2, .double_beat = true },
        .{ .id = .miss_then_hit, .rolls = &.{ 99, 0, 99, 24 }, .hits = 1, .projectiles = 2, .double_beat = true },
        .{ .id = .hit_then_miss, .rolls = &.{ 0, 99, 24, 99 }, .hits = 1, .projectiles = 2, .double_beat = true },
        .{ .id = .retarget, .rolls = &.{ 0, 99, 24, 0, 99, 24 }, .hits = 2, .projectiles = 2, .double_beat = true },
        .{ .id = .no_target, .rolls = &.{ 0, 99, 24 }, .hits = 1, .projectiles = 1, .double_beat = true },
    };
    for ([_][]const u8{ "cleo", "ted", "juppo" }) |name| for (cases) |case| for ([_]bool{ false, true }) |coordinated| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content.value, items.value, &members, 17);
        var profiles = try allocator.dupe(battle.Profile, content.value.party);
        defer allocator.free(profiles);
        profiles[0].id = name;
        combat.content.party = profiles;
        combat.progress.party.at(0).id = name;
        var encounters = try allocator.dupe(battle.Encounter, content.value.encounters);
        defer allocator.free(encounters);
        encounters[0].enemies = &.{"crow"};
        if (case.id == .retarget) {
            encounters[0].enemies = &.{ "crow", "crow" };
            encounters[0].positions = &.{ .{ .x = -100, .y = 0, .z = 0 }, .{ .x = -160, .y = 0, .z = 0 } };
            encounters[0].enemy_rows = null;
            encounters[0].source_slots = null;
        }
        combat.content.encounters = encounters;
        const enemies = try allocator.dupe(battle.Profile, content.value.enemies);
        defer allocator.free(enemies);
        for (enemies) |*enemy| if (std.mem.eql(u8, enemy.id, "crow")) {
            enemy.max_hp = 5000;
            if (case.id == .fire_weakness) enemy.affinities = .{ .fire = .weak };
        };
        combat.content.enemies = enemies;
        const piece = [_]battle.Pose{profiles[0].sprite};
        const owner_poses = try allocator.alloc(battle.UniteGraphicPose, ranged.value.animations.find(name).?.pose_count);
        defer allocator.free(owner_poses);
        for (owner_poses, 0..) |*pose, index| pose.* = .{ .id = @intCast(index), .sprite = piece[0], .pieces = &piece };
        const target_poses = try allocator.alloc(battle.UniteGraphicPose, ranged.value.animations.find("crow").?.pose_count);
        defer allocator.free(target_poses);
        for (target_poses, 0..) |*pose, index| pose.* = .{ .id = @intCast(index), .sprite = piece[0] };
        const graphics = [_]battle.UniteGraphic{ .{ .id = name, .poses = owner_poses }, .{ .id = "crow", .poses = target_poses } };
        combat.content.unite_graphics = &graphics;
        combat.startEncounter();
        if (case.id == .fire_weakness) combat.characterMut(0).extra = .{ .member_id = combat.progress.party.at(0).id, .weapon_element = .fire, .weapon_fragments = .{ 3, 0, 0, 0, 0 } };
        combat.unite_actors = &bundle;
        try combat.attachSpellScenes(&scene_packet);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.acted[0] = false;
        combat.actions[0] = .{ .attack = 0 };
        if (coordinated) combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
        if (case.double_beat) combat.characterMut(0).rune = for (combat.content.systems.?.runes, 0..) |rune, index| {
            if (std.mem.eql(u8, rune.id, "double-beat")) break index;
        } else return error.MissingRune;
        if (case.id == .protected) combat.protection[combat.partyCount()] = 1;
        if (case.id == .knockout or case.id == .retarget or case.id == .no_target) combat.enemy_hp[0] = 1;
        const before_hp = combat.enemy_hp[0];
        var values: [256]u15 = @splat(99);
        const offset: usize = @intFromBool(!coordinated);
        values[0] = 0;
        @memcpy(values[offset..][0..case.rolls.len], case.rolls);
        var draws = battle.systems.Draws{ .values = &values };
        var projectile = false;
        var projectile_live = false;
        var projectile_births: usize = 0;
        var reaction = false;
        var hit_count: usize = 0;
        var previous_hp = before_hp;
        var previous_second_hp: u16 = if (case.id == .retarget) combat.enemy_hp[1] else 0;
        var rolled_back = false;
        var repeat_rollback = false;
        var repeat_origin: ?[3]i32 = null;
        var origin_verified = false;
        var retained_no_target = false;
        var critical_camera = false;
        var critical_impact = false;
        var critical_white = false;
        for (0..500) |_| {
            if (case.id == .fire_weakness and !rolled_back) for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                if (playback.action == null or playback.action.?.stage != .approach or combat.unite_vm.actors[0].signals & 2 == 0) continue;
                const before = combat.unite_vm;
                const cursor = draws.cursor;
                draws.values = values[0..cursor];
                try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
                try std.testing.expectEqualDeep(before, combat.unite_vm);
                try std.testing.expectEqual(before_hp, combat.enemy_hp[0]);
                try std.testing.expectEqual(cursor, draws.cursor);
                draws.values = &values;
                rolled_back = true;
                break;
            };
            if (case.id == .repeat_hit and !repeat_rollback) for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                const target = combat.partyCount();
                if (playback.action == null or playback.action.?.stage != .hurt or combat.unite_vm.actors[0].signals & 4 == 0 or combat.coordinatorLocked(target) or combat.unite_vm.ownsActor(target)) continue;
                repeat_origin = combat.unite_vm.actors[0].position_q12;
                const before = combat.unite_vm;
                const effect = combat.active;
                const cursor = draws.cursor;
                draws.values = values[0..cursor];
                try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
                try std.testing.expectEqualDeep(before, combat.unite_vm);
                try std.testing.expectEqualDeep(effect, combat.active);
                try std.testing.expect(combat.double_beat_pending[0]);
                try std.testing.expectEqual(cursor, draws.cursor);
                draws.values = &values;
                repeat_rollback = true;
                break;
            };
            try combat.tickReplay(.{}, &draws);
            if (case.id == .critical) {
                if (combat.actor_camera) |camera_state| {
                    if (!critical_camera) {
                        const anchor = battle.layout.worldPosition(&combat, combat.partyCount());
                        try std.testing.expectEqualDeep([3]i32{ @intFromFloat(@round(anchor.x * 4096)), @intFromFloat(@round(anchor.y * 4096)), -81920 }, camera_state.target[0]);
                        try std.testing.expectEqualDeep(ranged.value.critical_camera.target.angles, camera_state.target[1]);
                        try std.testing.expectEqualDeep(ranged.value.critical_camera.target.translation, camera_state.target[2]);
                        try std.testing.expectEqualDeep(ranged.value.critical_camera.target.scale, camera_state.target[3]);
                        try std.testing.expectEqualDeep([4]u16{ 19, 19, 19, 19 }, camera_state.remaining);
                        critical_camera = true;
                    }
                }
                const expected_impact: u16 = if (std.mem.eql(u8, name, "juppo")) 3 else 19;
                for (combat.unite_vm.auxiliary) |child| if (child != null and child.?.resource != null and std.mem.eql(u8, child.?.resource.?.id, "shared_impacts") and child.?.animation == expected_impact) {
                    critical_impact = true;
                };
                const recipient = combat.unite_vm.actors[combat.partyCount()];
                if (recipient.palette == .shared and recipient.palette.shared == 0) critical_white = true;
            }
            if (case.id == .no_target and combat.enemy_hp[0] == 0 and combat.double_beat_pending[0]) retained_no_target = true;
            if (repeat_rollback and !combat.double_beat_pending[0] and !origin_verified) {
                try std.testing.expectEqualDeep(repeat_origin.?, combat.unite_vm.actors[0].position_q12);
                origin_verified = true;
            }
            const current_projectile = for (combat.unite_vm.auxiliary) |child| {
                if (child != null and child.?.resource != null and std.mem.eql(u8, child.?.resource.?.id, name)) break true;
            } else false;
            if (current_projectile and !projectile_live) projectile_births += 1;
            projectile_live = current_projectile;
            projectile = projectile or current_projectile;
            if (combat.unite_vm.scripted_actors[combat.partyCount()] != null and combat.unite_vm.actors[combat.partyCount()].machine != null) reaction = true;
            if (combat.enemy_hp[0] != previous_hp) {
                hit_count += 1;
                previous_hp = combat.enemy_hp[0];
            }
            if (case.id == .retarget and combat.enemy_hp[1] != previous_second_hp) {
                hit_count += 1;
                previous_second_hp = combat.enemy_hp[1];
            }
            if (combat.phase != .resolving) break;
        }
        if (!projectile or !reaction or combat.unite_vm.hasActors()) std.debug.print("ranged {s} case={s} coordinated={} phase={s} projectile={} reaction={} actors={} active={any} counter={any} clock={any}\n", .{ name, @tagName(case.id), coordinated, @tagName(combat.phase), projectile, reaction, combat.unite_vm.hasActors(), combat.active, combat.unite_vm.counter_actions, combat.coordinator });
        try std.testing.expect(projectile and reaction and !combat.unite_vm.hasActors());
        try std.testing.expectEqual(case.id == .fire_weakness, rolled_back);
        try std.testing.expectEqual(case.id == .repeat_hit, repeat_rollback);
        try std.testing.expectEqual(case.id == .repeat_hit, origin_verified);
        try std.testing.expectEqual(case.id == .no_target, retained_no_target);
        try std.testing.expectEqual(case.id == .critical, critical_camera);
        try std.testing.expectEqual(case.id == .critical, critical_impact);
        try std.testing.expectEqual(case.id == .critical, critical_white);
        try std.testing.expectEqual(case.hits, hit_count);
        try std.testing.expectEqual(case.projectiles, projectile_births);
        if (case.projectiles == 2) try std.testing.expect(!combat.double_beat_pending[0]);
        if (case.id == .knockout or case.id == .no_target) {
            try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
            try std.testing.expect(combat.phase == .victory);
        } else {
            if (combat.phase != .battle_menu) std.debug.print("ranged {s} case={s} coordinated={} phase={s} hp={d} actors={any} active={any} draws={d}\n", .{ name, @tagName(case.id), coordinated, @tagName(combat.phase), combat.enemy_hp[0], combat.unite_vm.hasActors(), combat.active, draws.cursor });
            try std.testing.expect(combat.phase == .battle_menu);
            if (case.id == .miss or case.id == .protected) try std.testing.expectEqual(before_hp, combat.enemy_hp[0]);
            if (case.id == .fire_weakness) {
                const raw = battle.physicalDamage(combat.stats(0).attack, combat.stats(combat.partyCount()).defense, 24, false);
                const weakness = raw + raw / 2;
                try std.testing.expectEqual(weakness + (weakness / 20) * 3, @as(u32, before_hp - combat.enemy_hp[0]));
            }
            if (case.id == .critical) try std.testing.expectEqual(battle.physicalDamage(combat.stats(0).attack, combat.stats(combat.partyCount()).defense, 24, false) * 3, @as(u32, before_hp - combat.enemy_hp[0]));
        }
    };
}

test "C archer shared actor timeline agrees with retained source boundaries" {
    const Source = struct { impact_tick: usize, target_release_tick: usize, owner_release_tick: usize };
    const source = try @import("zon_load").document.parse(Source, allocator, @embedFile("fixtures/world_c_archer.zon"), .{ .ignore_unknown_fields = true });
    defer source.deinit();
    const Miss = struct { target_release_ticks: []const usize, owner_release_tick: usize };
    const miss = try @import("zon_load").document.parse(Miss, allocator, @embedFile("fixtures/world_c_archer_misses_defend.zon"), .{ .ignore_unknown_fields = true });
    defer miss.deinit();
    const Visual = struct { position: battle.Position, pose: u16, offset: [2]i8, visible: bool };
    const Projectile = struct { owner: u8, position: battle.Position, pose: u16, offset: [2]i8, visible: bool };
    const Rows = struct { rows: []const struct { visuals: []const Visual, projectiles: []const Projectile } };
    const visuals = try @import("zon_load").document.parse(Rows, allocator, @embedFile("fixtures/world_c_archer_two_round_visual.zon"), .{ .ignore_unknown_fields = true });
    defer visuals.deinit();
    const parsed = try counter.load(allocator, @embedFile("fixtures/counter_actor_library.zon"));
    defer parsed.deinit();
    const packet = parsed.value;
    for ([_]struct { id: []const u8, kind: counter.Kind, release: usize }{
        .{ .id = "hero", .kind = .ordinary_hit, .release = source.value.target_release_tick },
        .{ .id = "hero", .kind = .ordinary_miss, .release = miss.value.target_release_ticks[0] },
        .{ .id = "gremio", .kind = .ordinary_miss, .release = miss.value.target_release_ticks[1] },
    }) |case| {
        var actors = [_]host.Actor{
            try host.Actor.init(packet.animations.find(case.id).?, .{ 120 * 4096, 50 * 4096, 0 }),
            try host.Actor.init(packet.animations.find("kobold_type_2").?, .{ -128 * 4096, 0, 0 }),
        };
        var children: [4]?host.Actor = @splat(null);
        var sounds = Sounds{};
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = packet.library(), .external = .{ .context = &sounds, .command = Sounds.command, .previous_screen_position = Sounds.previous } };
        var action = try counter.Action.beginFor(packet, &runtime, 1, 0, case.kind);
        var born: ?usize = null;
        var contact: ?usize = null;
        var target_release: ?usize = null;
        var owner_release: ?usize = null;
        for (1..200) |tick| {
            if (action.stage == .returning) try action.advance(packet, &runtime);
            for (0..2) |actor| {
                if (action.callbackActor() == @as(u8, @intCast(actor))) {
                    try action.advance(packet, &runtime);
                    if (action.stage == .contact) {
                        contact = tick;
                        try action.acknowledgeContact(packet, &runtime);
                    }
                    if (action.returnReady(runtime)) try action.beginReturn(packet, &runtime);
                }
            }
            for (0..2) |actor| {
                try runtime.stepActor(@intCast(actor));
                if (actor == 0 and actors[0].machine != null and actors[0].highlights == 0 and target_release == null) target_release = tick;
                if (actor == 1 and actors[1].highlights == 0 and owner_release == null) owner_release = tick;
            }
            for (0..children.len) |index| if (children[index] != null) {
                if (born == null) born = tick;
                try runtime.stepActor(@intCast(actors.len + index));
            };
            if (case.kind == .ordinary_hit and tick <= source.value.owner_release_tick) {
                const row = visuals.value.rows[tick - 1];
                const target = row.visuals[0];
                try std.testing.expect(target.visible);
                if (target.pose != actors[0].currentFrame().pose) std.debug.print("target pose mismatch on {d}: expected {d}, actual {d}\n", .{ tick, target.pose, actors[0].currentFrame().pose });
                try std.testing.expectEqual(target.pose, actors[0].currentFrame().pose);
                try std.testing.expectEqualDeep(target.offset, actors[0].screen_offset);
                try std.testing.expectEqualDeep([3]i32{ @intFromFloat(@round(target.position.x * 4096)), @intFromFloat(@round(target.position.y * 4096)), @intFromFloat(@round(target.position.z * 4096)) }, actors[0].position_q12);
                const expected = for (row.projectiles) |projectile| {
                    if (projectile.owner == 6) break @as(?Projectile, projectile);
                } else null;
                const actual = for (children) |maybe| {
                    if (maybe) |child| if (std.mem.eql(u8, child.resource.?.id, "kobold_type_2")) break @as(?host.Actor, child);
                } else null;
                try std.testing.expectEqual(expected != null, actual != null);
                if (expected) |arrow| {
                    const child = actual.?;
                    try std.testing.expectEqual(arrow.pose, child.currentFrame().pose);
                    try std.testing.expectEqualDeep(arrow.offset, child.screen_offset);
                    try std.testing.expectEqualDeep([3]i32{ @intFromFloat(@round(arrow.position.x * 4096)), @intFromFloat(@round(arrow.position.y * 4096)), @intFromFloat(@round(arrow.position.z * 4096)) }, child.position_q12);
                }
            }
            if (action.stage == .released) break;
        }
        const expected_contact: ?usize = if (case.kind == .ordinary_hit) source.value.impact_tick else null;
        if (contact != expected_contact or target_release != case.release or owner_release != source.value.owner_release_tick)
            std.debug.print("archer {s} {s} actual birth/contact/target/owner: {any}/{any}/{any}/{any}\n", .{ case.id, @tagName(case.kind), born, contact, target_release, owner_release });
        try std.testing.expectEqual(@as(?usize, 41), born);
        try std.testing.expectEqual(expected_contact, contact);
        try std.testing.expectEqual(@as(?usize, case.release), target_release);
        try std.testing.expectEqual(@as(?usize, source.value.owner_release_tick), owner_release);
        try std.testing.expectEqual(source.value.owner_release_tick, miss.value.owner_release_tick);
    }
}
