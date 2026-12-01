const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const battle = h.battle;
const rules = h.rules;
const field = h.field;

test "all normal journey Unite rosters finish every owner mixed rounds and reject pre-start knockouts" {
    const content = try battle.load(allocator, @embedFile("../fixtures/journey_unites_battle.json"));
    defer content.deinit();
    const actors = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/journey_unites_actor_library.json"));
    defer actors.deinit();
    const effects = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const host = try hostFixture();
    defer host.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const packet = try h.journeyScenes(arena.allocator(), effects.value);
    const enemies = try arena.allocator().dupe(battle.Profile, content.value.enemies);
    for (enemies) |*enemy| enemy.max_hp = 5000;
    var cases: usize = 0;
    for (actors.value.unites) |binding| for (0..binding.members.len) |owner| for (0..8) |mode| {
        const protected = mode == 1;
        const lethal = mode == 2 or mode == 5;
        const mixed = mode >= 3 and mode <= 5;
        const cancelled = mode >= 6;
        var ids: [6][]const u8 = undefined;
        var count: usize = 0;
        for (binding.members) |member| {
            ids[count] = member.id;
            count += 1;
        }
        for (content.value.initial_party.?) |identifier| {
            var duplicate = false;
            for (ids[0..count]) |id| duplicate = duplicate or std.mem.eql(u8, id, identifier);
            if (duplicate or count == ids.len) continue;
            ids[count] = identifier;
            count += 1;
        }
        try std.testing.expectEqual(@as(usize, 6), count);
        var view = content.value;
        view.initial_party = &ids;
        view.enemies = enemies;
        if (mode == 7) {
            const legacy = try arena.allocator().dupe(battle.Profile, enemies);
            for (legacy) |*enemy| enemy.action_policy = .attack;
            view.enemies = legacy;
        }
        const graphics = try arena.allocator().alloc(battle.UniteGraphic, view.unite_graphics.len);
        var graphic_count: usize = 0;
        for (view.unite_graphics) |graphic| {
            var selected = graphic;
            for (binding.members) |member| if (!mixed and member.fan != null and graphic.record == null and std.mem.eql(u8, graphic.id, member.id)) {
                const resource = actors.value.animations.find(member.id).?;
                const fan_pose = resource.find(member.fan.?.animation).?.frames[0].pose;
                const poses = try arena.allocator().alloc(battle.UniteGraphicPose, graphic.poses.len);
                var used: usize = 0;
                for (graphic.poses) |pose| {
                    if (pose.id == fan_pose and pose.id != 0) continue;
                    poses[used] = pose;
                    if (pose.id == fan_pose) poses[used].sprite.rect.y = 0;
                    used += 1;
                }
                selected.poses = poses[0..used];
            };
            graphics[graphic_count] = selected;
            graphic_count += 1;
        }
        view.unite_graphics = graphics[0..graphic_count];
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.encounter = 1;
        combat.startEncounter();
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(&actors.value);
        try combat.attachSpellScenes(&packet);
        for (combat.progress.party.items()) |member| {
            member.max_hp = 5000;
            member.hp = 5000;
        }
        combat.actions = @splat(null);
        combat.selected_unites[owner] = binding.record;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        if (combat.uniteBoundaryFor(owner) == null) std.debug.print("missing normal Unite {d} {s}\n", .{ binding.record, binding.name });
        try std.testing.expect(combat.uniteBoundaryFor(owner) != null);
        for (combat.actions[0..combat.partyCount()]) |*action| if (action.* == null) {
            action.* = .defend;
        };
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.acted[owner] = false;
        const item_owner = binding.members.len;
        const lost_member = (owner + 1) % binding.members.len;
        if (cancelled) {
            for (0..binding.members.len) |member| combat.acted[member] = false;
            combat.progress.party.at(lost_member).hp = 0;
            combat.progress.party.at(lost_member).inventory.slots = @splat(null);
            combat.markPartyKnockout(lost_member);
            try std.testing.expect(combat.commitPartyKnockout(lost_member));
        }
        if (lethal) combat.enemy_hp[0] = 1;
        if (mixed) {
            combat.progress.party.at(item_owner).inventory.slots = @splat(null);
            combat.progress.party.at(item_owner).inventory.slots[0] = .{ .id = .medicine, .uses = 6 };
            combat.progress.party.at(item_owner).hp = 4000;
            combat.actions[item_owner] = .{ .item = .{ .slot = 0, .target = item_owner } };
            combat.acted[item_owner] = false;
            combat.characterMut(if (mode == 4) item_owner else owner).stats.speed = 999;
            for (combat.partyCount()..combat.partyCount() + combat.enemyCount()) |enemy| combat.acted[enemy] = false;
        }
        if (protected) for (combat.partyCount()..combat.partyCount() + combat.enemyCount()) |enemy| {
            combat.protection[enemy] = 2;
        };
        const charges = members;
        var item_completed = false;
        var values: [8192]u15 = @splat(51);
        var draws = rules.Draws{ .values = &values };
        if (cancelled) {
            const before = combat.acted;
            combat.replay_draws = &draws;
            try std.testing.expect(combat.startUniteAction(owner, 0) == .rejected);
            combat.replay_draws = null;
            try std.testing.expectEqual(@as(usize, 0), draws.cursor);
            try std.testing.expectEqualDeep(before, combat.acted);
            try std.testing.expect(combat.uniteBoundaryFor(owner) != null and combat.active == null and !combat.hasLiveUniteActors());
        }
        var saw_actors = false;
        var saw_fan = false;
        var saw_item = false;
        var first_item: ?bool = null;
        var retried = false;
        var saw_assists_finish = false;
        for (0..4000) |_| {
            var advanced = false;
            if (lethal and saw_actors and !retried) {
                const before = combat;
                const before_members = members;
                const cursor = draws.cursor;
                draws.values = values[0..cursor];
                if (combat.tickReplay(.{}, &draws)) |_| {
                    advanced = true;
                } else |err| {
                    try std.testing.expectEqual(error.RandomInputExhausted, err);
                    try std.testing.expectEqualDeep(before_members, members);
                    try std.testing.expectEqualDeep(before, combat);
                    try std.testing.expectEqual(cursor, draws.cursor);
                    retried = true;
                }
                draws.values = &values;
            }
            if (!advanced) combat.tickReplay(.{}, &draws) catch |err| {
                std.debug.print("normal Unite {d} owner={d} mode={d} tick={d}: {s}\n", .{ binding.record, owner, mode, combat.camera_ticks, @errorName(err) });
                return err;
            };
            if (first_item == null and (combat.medicine_action != null or combat.hasLiveUniteActors())) first_item = combat.medicine_action != null;
            saw_item = saw_item or combat.medicine_action != null;
            saw_actors = saw_actors or combat.hasLiveUniteActors();
            for (combat.unite_vm.members, 0..) |maybe, slot| if (maybe) |member| if (member.fan) |fan| if (fan.visible) {
                const quad = battle.layout.uniteAuxiliary(combat, combat.unite_vm.auxiliary.len + slot * 5) orelse return error.MissingScopedFan;
                const resource = actors.value.animations.resources[member.resource];
                const animation = binding.members[slot].fan.?.animation;
                try std.testing.expectEqualDeep(combat.content.uniteGraphicPose(resource.id, resource.find(animation).?.frames[0].pose, binding.record).?.sprite, quad.sprite);
                saw_fan = true;
            };
            if (cancelled and combat.phase == .resolving and combat.uniteBoundaryFor(owner) == null) {
                var finished = true;
                for (0..binding.members.len) |member| finished = finished and combat.acted[member];
                saw_assists_finish = saw_assists_finish or finished;
            }
            if (combat.medicine_action) |item_state| item_completed = item_completed or (item_state.owner_released and item_state.target_released);
            if (combat.phase != .resolving) break;
        }
        if (combat.phase != .battle_menu or combat.round != 2 or saw_actors != !cancelled) std.debug.print("unfinished normal Unite {d} owner={d} mode={d} tick={d}\n", .{ binding.record, owner, mode, combat.camera_ticks });
        try std.testing.expect(combat.phase == .battle_menu and combat.round == 2 and saw_actors == !cancelled);
        var fan_required = false;
        for (binding.members) |member| fan_required = fan_required or member.fan != null;
        try std.testing.expectEqual(fan_required and !cancelled, saw_fan);
        var damaged = false;
        for (combat.enemy_hp[0..combat.enemyCount()]) |hp| {
            damaged = damaged or hp < 5000;
            if (protected) try std.testing.expectEqual(@as(u16, 5000), hp);
        }
        try std.testing.expectEqual(!protected and !cancelled, damaged);
        if (cancelled) {
            try std.testing.expect(saw_assists_finish);
            try std.testing.expect(combat.uniteBoundaryFor(owner) == null);
            try std.testing.expectEqual(@as(u16, 0), combat.progress.party.at(lost_member).hp);
            for (combat.unbalanced[0..combat.partyCount()]) |recovery| try std.testing.expectEqual(@as(u8, 0), recovery);
        }
        if (lethal) {
            try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
            try std.testing.expect(retried);
        }
        if (mixed) {
            try std.testing.expect(saw_item);
            try std.testing.expectEqual(@as(?bool, mode == 4), first_item);
            try std.testing.expectEqual(@as(u16, 5), combat.progress.party.at(item_owner).inventory.slots[0].?.uses);
            try std.testing.expect(item_completed);
        }
        for (charges, members) |before, after| try std.testing.expectEqualDeep(before.rune_charges, after.rune_charges);
        const settled = combat.enemy_hp;
        for (0..500) |_| {
            if (!combat.unite_vm.hasActors()) break;
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqualDeep(settled, combat.enemy_hp);
            try std.testing.expectEqual(battle.Phase.battle_menu, combat.phase);
        }
        try std.testing.expect(!combat.unite_vm.hasActors() and !combat.hasUniteReturns());
        cases += 1;
    };
    try std.testing.expectEqual(@as(usize, 680), cases);
}

test "current Region C catalogue binds all formations and batch Unite rosters" {
    const region = try h.world_battle.load(allocator, @embedFile("../fixtures/world_c_unites_actor_library.json"));
    defer region.deinit();
    const travel = try @import("world").load(allocator, @import("world").zon_c);
    defer travel.deinit();
    const normal = try battle.load(allocator, @embedFile("../fixtures/journey_unites_battle.json"));
    defer normal.deinit();
    const actors = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/journey_unites_actor_library.json"));
    defer actors.deinit();
    const effects = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const host = try hostFixture();
    defer host.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const packet = try h.journeyScenes(arena.allocator(), effects.value);
    const original = try region.value.view(travel.value, normal.value);
    try std.testing.expectEqualStrings(normal.value.schema, original.schema);
    try std.testing.expectEqualDeep(normal.value.medicine_timings, original.medicine_timings);
    try std.testing.expectEqual(@as(usize, 8), region.value.actor_content.?.encounters.len);
    try std.testing.expectEqual(@as(usize, 53), original.party.len);
    var cases: usize = 0;
    for (0..actors.value.unites.len + 1) |command| for (original.encounters, 0..) |encounter, encounter_index| {
        var ids: [6][]const u8 = undefined;
        var count: usize = 0;
        if (command != 0) for (actors.value.unites[command - 1].members) |member| {
            ids[count] = member.id;
            count += 1;
        };
        for (normal.value.initial_party.?) |identifier| {
            var duplicate = false;
            for (ids[0..count]) |id| duplicate = duplicate or std.mem.eql(u8, id, identifier);
            if (duplicate or count == ids.len) continue;
            ids[count] = identifier;
            count += 1;
        }
        try std.testing.expectEqual(ids.len, count);
        var base = original;
        base.initial_party = &ids;
        var members: [6]battle.Member = undefined;
        const seed = try battle.State.init(base, items.value, &members, 17);
        try std.testing.expect(region.value.supports(encounter));
        const bound = try region.value.bindPresentation(allocator, base, encounter_index, seed.progress.party, seed.formationOrder());
        var view = bound.content;
        try view.validateAtlas(region.value.presentation.?.atlas_width, region.value.presentation.?.atlas_height);
        const enemies = try arena.allocator().dupe(battle.Profile, view.enemies);
        for (enemies) |*enemy| enemy.max_hp = 5000;
        view.enemies = enemies;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.encounter = bound.encounter;
        combat.startEncounter();
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(&actors.value);
        try combat.attachSpellScenes(&packet);
        for (combat.progress.party.items()) |member| {
            member.max_hp = 5000;
            member.hp = 5000;
        }
        if (command != 0) {
            combat.selected_unites[0] = actors.value.unites[command - 1].record;
            combat.choose(0);
            combat.queue(.{ .unite = 0 });
            try std.testing.expect(combat.uniteBoundaryFor(0) != null);
        }
        for (combat.actions[0..combat.partyCount()]) |*action| if (action.* == null) {
            action.* = .defend;
        };
        combat.phase = .resolving;
        combat.round_start_pending = false;
        combat.acted = @splat(command != 0);
        combat.acted[0] = false;
        combat.coordinator = if (command == 0) .{ .stage = .select, .current_actor = 0, .completed = true, .remaining = 0 } else .{ .stage = .dispatch, .current_actor = 0 };
        const charges = members;
        var values: [16384]u15 = @splat(51);
        var draws = rules.Draws{ .values = &values };
        var saw_unite = false;
        for (0..4000) |_| {
            combat.tickReplay(.{}, &draws) catch |err| {
                std.debug.print("current C {s} command={d} tick={d}: {s}\n", .{ encounter.id, command, combat.camera_ticks, @errorName(err) });
                return err;
            };
            saw_unite = saw_unite or combat.hasLiveUniteActors();
            if (combat.phase != .resolving) break;
        }
        if (combat.phase != .battle_menu or combat.round != 2) std.debug.print("unfinished current C {s} command={d} tick={d}\n", .{ encounter.id, command, combat.camera_ticks });
        try std.testing.expect(combat.phase == .battle_menu and combat.round == 2);
        try std.testing.expectEqual(command != 0, saw_unite);
        if (command != 0) {
            var damaged = false;
            for (combat.enemy_hp[0..combat.enemyCount()]) |hp| damaged = damaged or hp < 5000;
            try std.testing.expect(damaged);
        }
        for (charges, members) |before, after| {
            try std.testing.expectEqualDeep(before.rune_charges, after.rune_charges);
            try std.testing.expect(after.hp > 0);
        }
        for (0..500) |_| {
            if (!combat.unite_vm.hasActors()) break;
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expect(!combat.unite_vm.hasActors() and !combat.hasUniteReturns());
        cases += 1;
    };
    try std.testing.expectEqual(@as(usize, 264), cases);
}
