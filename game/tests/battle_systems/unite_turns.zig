const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const field = h.field;
const combat_session = h.combat_session;
const unite_mod = h.unite_mod;
const Tape = h.Tape;
const queueRound = h.queueRound;
const tickToVictory = h.tickToVictory;
const stateBytes = h.stateBytes;

test "queued Unite with no enemies releases the reservation and reaches victory" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    combat.unite_flags[1] = 0x100;
    combat.unite_flags[2] = 0x200;
    try queueRound(&combat, .unite);
    const leader: usize = 1;
    const boundary = combat.uniteBoundaryFor(leader) orelse return error.MissingUniteBoundary;
    var partner: ?usize = null;
    for (boundary.participantsSlice()) |participant| if (participant != leader) {
        partner = participant;
    };
    const assistant = partner orelse return error.MissingUniteParticipant;
    combat.enemy_hp = @splat(0);
    const before = combat.acted;
    try std.testing.expect(!combat.beginUniteAction(leader, 0));
    try std.testing.expectEqualDeep(before, combat.acted);
    combat.phase = .resolving;
    combat.acted = @splat(true);
    combat.acted[leader] = false;
    combat.acted[assistant] = false;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = leader };
    combat.active = .{ .actor = 0, .target = 0, .kind = .defend };
    combat.advanceCoordinator();
    try std.testing.expect(!combat.acted[leader] and combat.uniteBoundaryFor(leader) != null);
    combat.active = .{ .actor = 0, .target = combat.partyCount(), .kind = .attack };
    combat.advanceCoordinator();
    try std.testing.expect(!combat.acted[leader] and combat.uniteBoundaryFor(leader) != null);
    combat.active = null;
    const random = combat.random;
    combat.advanceCoordinator();
    try std.testing.expect(combat.acted[leader] and !combat.acted[assistant]);
    try std.testing.expect(combat.uniteBoundaryFor(leader) == null);
    try std.testing.expectEqual(@as(u16, 0x100), combat.unite_flags[leader]);
    try std.testing.expectEqual(@as(u16, 0x200), combat.unite_flags[assistant]);
    try std.testing.expectEqualDeep(random, combat.random);
    const choice = combat.coordinatorChoice();
    try std.testing.expect(choice == .actor and choice.actor == assistant);
    var tape = Tape{};
    var draws = tape.init();
    try tickToVictory(&combat, &draws, 500);
    try std.testing.expect(combat.acted[assistant]);
    try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[leader]);
    try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[assistant]);
}

test "queued Unite retargets presentation and damage after a knockout reaction releases" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    const effects = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer effects.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.encounter = 1;
    combat.startEncounter();
    combat.integration = .{ .host = host };
    try combat.attachSpellScenes(&effects.value);
    try queueRound(&combat, .unite);
    const owner: usize = 1;
    const original = combat.partyCount();
    try std.testing.expectEqual(@import("battle_systems").unite.Target{ .enemy = 0 }, combat.uniteBoundaryFor(owner).?.target);

    combat.enemy_hp[0] = 0;
    combat.enemy_hp[1] = 1;
    combat.phase = .resolving;
    combat.acted = @splat(true);
    combat.acted[owner] = false;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = owner };
    combat.active = .{ .actor = 0, .target = original, .kind = .attack };
    const coordinator = combat.coordinator;
    combat.advanceCoordinator();
    try std.testing.expectEqualDeep(coordinator, combat.coordinator);
    try std.testing.expectEqual(@import("battle_systems").unite.Target{ .enemy = 0 }, combat.uniteBoundaryFor(owner).?.target);
    combat.active = null;

    var tape = Tape{};
    var draws = tape.init();
    try combat.tickReplay(.{}, &draws);
    const replacement = original + 1;
    try std.testing.expectEqual(replacement, combat.active.?.target);
    try std.testing.expectEqual(@as(?usize, original), combat.active.?.retargeted_from);
    try std.testing.expectEqual(@import("battle_systems").unite.Target{ .enemy = 1 }, combat.uniteBoundaryFor(owner).?.target);
    try std.testing.expectEqual(@as(i8, @intCast(replacement + 1)), combat.last_targets[owner]);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    for (0..500) |_| {
        if (combat.uniteBoundaryFor(owner) == null) break;
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expect(combat.uniteBoundaryFor(owner) == null);
    try std.testing.expectEqualSlices(u16, &.{ 0, 0, 5000 }, combat.enemy_hp[0..3]);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
    const knockout = combat.unite_reactions[replacement] orelse return error.MissingUniteKnockout;
    try std.testing.expect(knockout.knockout_ticks > 0);
    combat.active = .{ .actor = owner, .target = replacement, .kind = .unite };
    combat.camera_ticks = knockout.started_at + knockout.knockout_ticks - 1;
    try std.testing.expect(combat.coordinatorLocked(replacement));
    combat.camera_ticks += 1;
    combat.advanceUniteReactionEvents();
    try std.testing.expect(!combat.coordinatorLocked(replacement));
    try std.testing.expect(!combat.spellReaction(replacement).?.visible);
}

test "four-member Unite skips each remaining participant when enemies are gone" {
    const host = try hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("../fixtures/blacksmith_battle.json"));
    defer content.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(content.value, items.value, &members, 17);
    combat.integration = .{ .host = host };
    combat.choose(0);
    try std.testing.expect(combat.selectUnite(0, 5));
    combat.queue(.{ .unite = 0 });
    const boundary = combat.uniteBoundaryFor(0) orelse return error.MissingUniteBoundary;
    try std.testing.expectEqual(@as(u8, 4), boundary.count);
    var participants: [4]usize = undefined;
    @memcpy(&participants, boundary.participantsSlice());
    combat.enemy_hp = @splat(0);
    combat.phase = .resolving;
    combat.acted = @splat(true);
    for (participants) |participant| combat.acted[participant] = false;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
    combat.advanceCoordinator();
    try std.testing.expect(combat.acted[0] and combat.uniteBoundaryFor(0) == null);
    for (0..3) |_| {
        const choice = combat.coordinatorChoice();
        try std.testing.expect(choice == .actor and choice.actor != 0);
        const member = choice.actor;
        try std.testing.expect(!combat.acted[member] and combat.actions[member].? == .assist);
        combat.coordinator.?.stage = .dispatch;
        combat.coordinator.?.current_actor = member;
        combat.advanceCoordinator();
        try std.testing.expect(combat.acted[member]);
    }
    for (participants) |participant| {
        try std.testing.expect(combat.acted[participant]);
        try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[participant]);
    }
    var tape = Tape{};
    var draws = tape.init();
    try tickToVictory(&combat, &draws, 500);
}

test "Talisman reserves and combines once without a recovery penalty" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 0x5355494b);
    combat.integration = .{ .host = host };
    var tape = Tape{};
    var draws = tape.init();
    try queueRound(&combat, .unite);
    const boundary = combat.uniteBoundaryFor(1) orelse return error.MissingUniteBoundary;
    try std.testing.expectEqual(@as(u8, 2), boundary.count);
    // The selected actor is the command owner; the catalogue's record order is
    // independent, so locate the non-leader participant instead of assuming
    // participants[0] is the leader.
    var partner: ?usize = null;
    for (boundary.participantsSlice()) |participant| {
        if (participant != 1) partner = participant;
    }
    try std.testing.expect(partner != null);
    try std.testing.expect(std.meta.eql(battle.Action{ .unite = 0 }, combat.actions[1].?));
    try std.testing.expect(std.meta.eql(battle.Action{ .assist = 1 }, combat.actions[partner.?].?));
    try combat.tickReplay(.{ .confirm = true }, &draws);
    var ticks: usize = 0;
    while (combat.enemy_hp[0] == 5000 and ticks < 500) : (ticks += 1) try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.enemy_hp[0] < 5000);
    // Impact commits HP before the action's return descriptor runs `finish`;
    // tick until the return descriptor has finished.
    while (combat.uniteBoundaryFor(1) != null and ticks < 1000) : (ticks += 1) try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.uniteBoundaryFor(1) == null);
    // Talisman uses the return chain without op40(7,100).
    try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[2]);
    try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[1]);
    try std.testing.expect(!combat.canUnite(2));
    try std.testing.expect(!unite_mod.allows(.attack));
    try std.testing.expect(unite_mod.allows(.defend));
}

test "imported Unite tracks preserve member clocks for either command owner" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    const Case = struct { initiator: usize, participants: [2]usize, impact: u16, release: u16, duration: u16, recovery: u8, lethal: bool = false };
    for ([_]Case{
        .{ .initiator = 1, .participants = .{ 1, 2 }, .impact = 76, .release = 113, .duration = 189, .recovery = 0 },
        .{ .initiator = 2, .participants = .{ 1, 2 }, .impact = 68, .release = 105, .duration = 189, .recovery = 0 },
        .{ .initiator = 4, .participants = .{ 4, 5 }, .impact = 83, .release = 104, .duration = 143, .recovery = 2 },
        .{ .initiator = 5, .participants = .{ 4, 5 }, .impact = 83, .release = 104, .duration = 143, .recovery = 2 },
        .{ .initiator = 1, .participants = .{ 1, 2 }, .impact = 76, .release = 113, .duration = 189, .recovery = 0, .lethal = true },
        .{ .initiator = 4, .participants = .{ 4, 5 }, .impact = 83, .release = 104, .duration = 143, .recovery = 2, .lethal = true },
    }) |case| {
        const initiator = case.initiator;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 0x5355494b);
        combat.integration = .{ .host = host };
        const initial_hp: u16 = if (case.lethal) 1 else 5000;
        combat.enemy_hp[0] = initial_hp;
        combat.characterMut(initiator).stats.speed = 999;
        var tape = Tape{};
        var draws = tape.init();
        combat.enterRoundMenu();
        combat.choose(initiator);
        combat.queue(.{ .unite = 0 });
        var guard: usize = 0;
        while (combat.phase == .command and guard < 12) : (guard += 1) combat.queue(.defend);
        try std.testing.expect(guard < 12);
        // Choosing a later owner leaves earlier menu slots outside the fixture's queue walk.
        for (combat.actions[0..combat.partyCount()]) |*action| if (action.* == null) {
            action.* = .defend;
        };
        try combat.tickReplay(.{ .confirm = true }, &draws);
        guard = 0;
        while ((combat.active == null or combat.active.?.kind != .unite) and guard < 1000) : (guard += 1) try combat.tickReplay(.{}, &draws);
        try std.testing.expect(guard < 1000);
        try std.testing.expectEqual(initiator, combat.active.?.actor);
        // These prototype tracks use an actor-local origin; the production dispatch pass has its own gate.
        try std.testing.expectEqual(@as(u16, 0), combat.effectTicks());
        if (combat.coordinator) |clock| try std.testing.expectEqual(clock.elapsed, combat.active.?.started_at);
        for (case.participants) |participant| {
            try std.testing.expectEqual(combat.coordinator != null, combat.uniteMemberWaiting(participant));
            if (combat.coordinator != null) try std.testing.expectEqualDeep(combat.partyProfile(participant).sprite, battle.layout.actorLayout(combat, participant).sprite);
        }
        const impact = case.impact;
        try std.testing.expectEqual(impact, combat.impactTick());
        const handoff: u16 = if (case.participants[0] == 1) 137 else 92;
        try std.testing.expectEqual(handoff, combat.actionDuration());
        try std.testing.expectEqual(@as(?u16, handoff), combat.uniteHandoffTick());
        const started = combat.camera_ticks - combat.effectTicks();
        try std.testing.expectEqual(@as(?u16, case.release), combat.uniteTargetReleaseTick());
        var damage: ?u16 = null;
        while (combat.active != null and combat.active.?.kind == .unite and guard < 1500) : (guard += 1) {
            const tick = combat.effectTicks();
            try std.testing.expectEqual(tick >= case.release and !case.lethal, combat.active.?.target_released);
            try std.testing.expectEqual(tick < case.release or case.lethal, combat.coordinatorLocked(combat.active.?.target));
            for (case.participants) |participant| try std.testing.expectEqual(tick, combat.animationTick(participant));
            if (case.participants[0] == 4) {
                if (tick < 62) try std.testing.expect(combat.actor_camera == null) else {
                    const controller = combat.actor_camera.?;
                    const n: i32 = @min(tick - 62, 20);
                    const expected: i32 = if (tick >= 83) -128 * 4096 else 80 * 4096 + @divTrunc(-208 * @as(i32, 4096), 20) * n;
                    try std.testing.expectEqual(expected, controller.current[0][0]);
                    try std.testing.expectEqual(@as(u16, @intCast(20 - n)), controller.remaining[0]);
                    try std.testing.expectEqual(expected >> 12, battle.layout.currentCamera(combat).focus[0]);
                }
            } else try std.testing.expect(combat.actor_camera == null);

            if (tick < impact) try std.testing.expectEqual(initial_hp, combat.enemy_hp[0]);
            if (tick >= impact) {
                if (damage) |hp| try std.testing.expectEqual(hp, combat.enemy_hp[0]) else damage = combat.enemy_hp[0];
                try std.testing.expect(combat.enemy_hp[0] < initial_hp);
            }
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expect(guard < 1500 and damage != null);
        try std.testing.expectEqual(@as(u32, handoff), combat.camera_ticks - started);
        try std.testing.expect(combat.hasUniteReturns());
        try std.testing.expect(combat.uniteBoundaryFor(initiator) != null);
        var overlapped = false;
        while (combat.hasUniteReturns() and guard < 1500) : (guard += 1) {
            const elapsed = combat.camera_ticks - started;
            if (combat.active != null and combat.active.?.kind != .unite) overlapped = true;
            var reaction_only = combat;
            reaction_only.active = null;
            try std.testing.expectEqual(elapsed < case.release or case.lethal, reaction_only.coordinatorLocked(combat.partyCount()));
            for (case.participants) |participant| {
                const duration = combat.partyProfile(participant).uniteTrack(null).?.motion.duration;
                try std.testing.expectEqual(elapsed < duration, combat.uniteReturnFor(participant) != null);
                try std.testing.expectEqual(elapsed < duration, combat.coordinatorLocked(participant));
                if (elapsed < duration) {
                    try std.testing.expectEqual(@as(u16, @intCast(elapsed)), combat.animationTick(participant));
                    try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[participant]);
                    const motion = combat.actionMotion(participant).?;
                    try std.testing.expectEqual(duration, motion.duration);
                    try std.testing.expectEqual(combat.partyProfile(participant).uniteTrack(null).?.attack.ptr, combat.attackFrames(participant).ptr);
                    _ = battle.layout.actorLayout(combat, participant);
                }
            }
            try std.testing.expectEqual(damage.?, combat.enemy_hp[0]);
            if (initiator == 4 and !case.lethal and elapsed + 1 == case.duration) {
                const before = try stateBytes(combat);
                defer allocator.free(before);
                var short = draws;
                short.values = draws.values[0 .. draws.cursor + 1];
                const cursor = short.cursor;
                try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short));
                const after = try stateBytes(combat);
                defer allocator.free(after);
                try std.testing.expectEqualStrings(before, after);
                try std.testing.expectEqual(cursor, short.cursor);
                const identity = try combat_session.fingerprint(combat);
                const entry = combat_session.Entry{ .id = "unite-return", .receipt = "1", .content_id = "fixture", .encounter_id = combat.content.encounters[combat.encounter].id, .content_fingerprint = &identity };
                const session = combat_session.Session{ .entry = entry, .state = combat, .draws = draws, .integration = host };
                const checkpoint = try session.capture(draws);
                var replay_members: [6]battle.Member = undefined;
                var resumed = try combat_session.Session.begin(entry, combat, &replay_members, draws);
                var replay_draws = draws;
                try resumed.restore(checkpoint, &replay_draws);
                try resumed.tick(.{}, &replay_draws);
                var forward = combat;
                var forward_members: [6]battle.Member = undefined;
                combat.progress.party.copyTo(&forward_members);
                forward.progress.party = .init(&forward_members);
                var forward_draws = draws;
                try forward.tickReplay(.{}, &forward_draws);
                const expected = try stateBytes(forward);
                defer allocator.free(expected);
                const actual = try stateBytes(resumed.state);
                defer allocator.free(actual);
                try std.testing.expectEqualStrings(expected, actual);
                try std.testing.expectEqual(forward_draws.cursor, replay_draws.cursor);
                const unchanged = try stateBytes(combat);
                defer allocator.free(unchanged);
                try std.testing.expectEqualStrings(before, unchanged);
            }
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expect(guard < 1500);
        try std.testing.expectEqual(@as(u32, case.duration), combat.camera_ticks - started);
        if (!case.lethal) try std.testing.expect(overlapped);
        try std.testing.expect(combat.uniteBoundaryFor(initiator) == null);
        for (case.participants) |participant| try std.testing.expectEqual(case.recovery, combat.unbalanced[participant]);
    }
}

test "normal battle owner reserves and resolves three and four member Unites" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    const cases = [_]struct { names: []const []const u8, ids: []const []const u8, label: []const u8, record: u8 }{
        .{ .names = &.{ "Kirkis", "Stallion", "Sylvina" }, .ids = &.{ "kirkis", "stallion", "sylvina" }, .label = "Elf attack", .record = 3 },
        .{ .names = &.{ "Maas", "Moose", "Meese", "Mace" }, .ids = &.{ "maas", "moose", "meese", "mace" }, .label = "Blacksmith attack", .record = 5 },
    };
    for (cases) |case| {
        // Borrow stats and motion only; membership uses stable character IDs.
        var profiles: [11]battle.Profile = undefined;
        var profile_count = fixture.view.party.len;
        @memcpy(profiles[0..profile_count], fixture.view.party);
        var initial: [6][]const u8 = undefined;
        for (0..6) |i| initial[i] = fixture.view.initialProfile(i).id;
        for (case.ids, case.names, 0..) |id, name, i| {
            const index = for (profiles[0..profile_count], 0..) |profile, j| {
                if (std.mem.eql(u8, profile.id, id)) break j;
            } else blk: {
                const j = profile_count;
                profiles[j] = fixture.view.party[i];
                profiles[j].id = id;
                profile_count += 1;
                break :blk j;
            };
            profiles[index].name = name;
            initial[i] = id;
        }
        var content = fixture.view;
        content.party = profiles[0..profile_count];
        content.schema = "suikoden-battle-trial/28";
        content.medicine_timings = &.{};
        for (profiles[0..profile_count]) |*profile| profile.item_art = null;
        content.initial_party = &initial;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content, fixture.items.value, &members, 1);
        combat.integration = .{ .host = host };
        for (0..case.names.len) |i| combat.progress.party.at(i).name = "Display alias";
        try std.testing.expect(combat.uniteDefinition(0) == null);
        combat.actor = 0;
        combat.phase = .unite_target;
        combat.tick(.{ .right = true });
        try std.testing.expectEqual(@as(?u8, case.record), combat.selected_unites[0]);
        try std.testing.expectEqualStrings(case.label, combat.uniteName(0));
        try queueRound(&combat, .unite);
        const boundary = combat.uniteBoundaryFor(0) orelse return error.MissingUniteBoundary;
        try std.testing.expectEqual(case.names.len, boundary.count);
        for (1..case.names.len) |i| try std.testing.expectEqual(battle.Action{ .assist = 0 }, combat.actions[i].?);
        combat.tick(.{ .confirm = true });
        var ticks: usize = 0;
        while (combat.enemy_hp[0] == 5000 and ticks < 500) : (ticks += 1) combat.tick(.{});
        try std.testing.expect(ticks < 500);
        try std.testing.expect(combat.enemy_hp[0] < 5000);
        try std.testing.expectEqualStrings(case.label, combat.uniteName(0));
    }
}

test "Unite draw exhaustion restores the entire production-owner update" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
    combat.integration = .{ .host = host };
    var tape = Tape{};
    var draws = tape.init();
    try queueRound(&combat, .unite);
    try combat.tickReplay(.{ .confirm = true }, &draws);
    var ticks: usize = 0;
    while (ticks < 500) : (ticks += 1) {
        if (combat.active) |effect| if (effect.unite_boundary and combat.action_ticks + 1 == combat.impactTick()) break;
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expect(ticks < 500);
    const before = try stateBytes(combat);
    defer allocator.free(before);
    var empty = rules.Draws{};
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &empty));
    const after = try stateBytes(combat);
    defer allocator.free(after);
    try std.testing.expectEqualStrings(before, after);
    try std.testing.expectEqual(@as(usize, 0), empty.cursor);
}

test "Fisherman recovery survives the next boundary and clears on the following boundary" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
    combat.integration = .{ .host = host };
    combat.unbalanced[1] = 1; // Keep Talisman unavailable for this command round.
    try queueRound(&combat, .unite);
    try std.testing.expect(combat.uniteBoundaryFor(4) != null);
    var tape = Tape{};
    var draws = tape.init();
    try combat.tickReplay(.{ .confirm = true }, &draws);
    var ticks: usize = 0;
    while (combat.uniteBoundaryFor(4) != null and ticks < 1000) : (ticks += 1) try combat.tickReplay(.{}, &draws);
    try std.testing.expect(ticks < 1000);
    try std.testing.expectEqual(@as(u8, 2), combat.unbalanced[4]);
    try std.testing.expectEqual(@as(u8, 2), combat.unbalanced[5]);
    combat.applyRoundBoundaryStatuses();
    try std.testing.expectEqual(@as(u8, 1), combat.unbalanced[4]);
    try std.testing.expect(!combat.canAttackTarget(4, 0));
    combat.applyRoundBoundaryStatuses();
    try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[4]);
    try std.testing.expect(combat.canAttackTarget(4, 0));
}

test "normal owner advances Master pupil through three distinct target impacts" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    var profiles: [8]battle.Profile = undefined;
    @memcpy(profiles[0..7], fixture.view.party);
    profiles[7] = profiles[1];
    profiles[7].id = "kai";
    profiles[7].name = "Kai";
    var initial: [6][]const u8 = undefined;
    for (0..6) |i| initial[i] = fixture.view.initialProfile(i).id;
    initial[1] = "kai";
    fixture.view.party = &profiles;
    fixture.view.schema = "suikoden-battle-trial/28";
    fixture.view.medicine_timings = &.{};
    for (&profiles) |*profile| profile.item_art = null;
    fixture.view.initial_party = &initial;
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
    combat.integration = .{ .host = host };
    combat.encounter = 1;
    combat.startEncounter();
    try queueRound(&combat, .unite);
    try std.testing.expectEqualStrings("Master pupil attack", combat.uniteName(0));
    var tape = Tape{};
    var draws = tape.init();
    try combat.tickReplay(.{ .confirm = true }, &draws);
    var ticks: usize = 0;
    var failed_later_hit = false;
    var first_changed = false;
    var both_changed = false;
    while (combat.uniteBoundaryFor(0) != null and ticks < 1000) : (ticks += 1) {
        if (combat.hasUniteSequence() and combat.effectTicks() == 145 and !failed_later_hit) {
            const before = try stateBytes(combat);
            defer allocator.free(before);
            var empty = rules.Draws{};
            try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &empty));
            const after = try stateBytes(combat);
            defer allocator.free(after);
            try std.testing.expectEqualStrings(before, after);
            failed_later_hit = true;
        }
        try combat.tickReplay(.{}, &draws);
        if (combat.enemy_hp[0] < 5000 and combat.enemy_hp[1] == 5000) first_changed = true;
        if (combat.enemy_hp[0] < 5000 and combat.enemy_hp[1] < 5000 and combat.enemy_hp[2] == 5000) both_changed = true;
    }
    try std.testing.expect(ticks < 1000);
    try std.testing.expect(first_changed and both_changed and failed_later_hit);
    for (combat.enemy_hp[0..3]) |hp| try std.testing.expect(hp < 5000);
    try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[0]);
    try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[1]);
}

test "Master pupil waits for global locks then snapshots living enemies when its action starts" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    var profiles: [8]battle.Profile = undefined;
    @memcpy(profiles[0..7], fixture.view.party);
    profiles[7] = profiles[1];
    profiles[7].id = "kai";
    profiles[7].name = "Kai";
    var initial: [6][]const u8 = undefined;
    for (0..6) |i| initial[i] = fixture.view.initialProfile(i).id;
    initial[1] = "kai";
    fixture.view.party = &profiles;
    fixture.view.schema = "suikoden-battle-trial/28";
    fixture.view.medicine_timings = &.{};
    for (&profiles) |*profile| profile.item_art = null;
    fixture.view.initial_party = &initial;
    for (0..2) |scenario| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
        combat.integration = .{ .host = host };
        combat.encounter = 1;
        combat.startEncounter();
        if (scenario == 1) combat.enemy_hp[2] = 0;
        try queueRound(&combat, .unite);
        const before = combat.uniteBoundaryFor(0).?.sequence.?.pending;
        if (scenario == 0) {
            try std.testing.expect(before[0] and before[1] and before[2]);
            combat.enemy_hp[0] = 0;
            combat.front_projectiles[0] = .{ .actor = combat.partyCount() + 1, .target = 0 };
            try std.testing.expect(combat.coordinatorLocked(combat.partyCount() + 1));
            const acted = combat.acted;
            try std.testing.expect(!combat.beginUniteAction(0, 0));
            try std.testing.expectEqualDeep(acted, combat.acted);
            try std.testing.expectEqualDeep(before, combat.uniteBoundaryFor(0).?.sequence.?.pending);
            try std.testing.expect(combat.active == null);
            combat.front_projectiles[0] = null;
        } else {
            try std.testing.expect(!before[2]);
            combat.enemy_hp[2] = 5000;
        }
        try std.testing.expect(combat.beginUniteAction(0, 0));
        const after = combat.uniteBoundaryFor(0).?.sequence.?.pending;
        if (scenario == 0) {
            try std.testing.expect(!after[0] and after[1] and after[2]);
        } else {
            try std.testing.expect(after[0] and after[1] and after[2]);
        }
    }
}

test "late coordinator spells keep their action clock and serialize a faster assisting Unite" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 1);
    combat.integration = .{ .host = host };
    combat.choose(0);
    combat.queue(.{ .spell = .{ .index = 0, .target = 0 } });
    combat.queue(.{ .unite = 0 });
    while (combat.phase == .command) combat.queue(.defend);
    combat.characterMut(1).stats.speed = 1;
    combat.characterMut(2).stats.speed = 9999;
    combat.acted = @splat(true);
    for (0..3) |i| combat.acted[i] = false;
    combat.phase = .resolving;
    combat.action_ticks = 400;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = 0, .elapsed = 400, .cached = .{ .actor = 0 } };
    var tape = Tape{};
    var draws = tape.init();
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(@as(u16, 1), combat.effectTicks());
    try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[0]);
    try std.testing.expectEqual(@as(@FieldType(battle.Effect, "kind"), .cast), combat.active.?.kind);
    var ticks: usize = 0;
    var saw_unite = false;
    var after_spell: u16 = 5000;
    while (combat.uniteBoundaryFor(1) != null and ticks < 1000) : (ticks += 1) {
        try combat.tickReplay(.{}, &draws);
        if (combat.active) |effect| {
            if (effect.kind == .cast and combat.enemy_hp[0] < 5000) after_spell = combat.enemy_hp[0];
            if (effect.kind == .unite) {
                saw_unite = true;
                try std.testing.expectEqual(@as(usize, 1), effect.actor);
                try std.testing.expect(effect.started_at > 400);
            }
        }
    }
    try std.testing.expect(ticks < 1000 and saw_unite);
    try std.testing.expectEqual(@as(u16, 4736), after_spell);
    try std.testing.expect(combat.enemy_hp[0] < after_spell);
    try std.testing.expectEqual(@as(u8, 2), combat.coordinator.?.dispatch_count);
}
