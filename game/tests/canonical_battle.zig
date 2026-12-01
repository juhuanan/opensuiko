const std = @import("std");
const battle = @import("battle");
const journey = @import("journey");
const journey_content = @import("journey_content");
const journey_boot = @import("journey_boot");
const canonical_combat = @import("canonical/combat.zig");
const finishBattleWith = canonical_combat.finishBattleWith;
const finishBattleWithInput = canonical_combat.finishBattleWithInput;
const finishCampaignWar = canonical_combat.finishCampaignWar;
const finishActiveDuel = canonical_combat.finishActiveDuel;
const canonical_field_input = @import("canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const setScenarioBit = canonical_field_input.setScenarioBit;
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkTo = canonical_field_input.walkTo;
const interactFacing = canonical_field_input.interactFacing;
const stepToCoord = canonical_field_input.stepToCoord;
const canonical_harness = @import("canonical/harness.zig");
const CanonicalHarness = canonical_harness.CanonicalHarness;
const canonical_party = @import("canonical/party.zig");
const trainMember = canonical_party.trainMember;
const canonical_travel_input = @import("canonical/travel_input.zig");
const walkThroughEncounters = canonical_travel_input.walkThroughEncounters;
const finishFieldOrEncountersUntilRoom = canonical_travel_input.finishFieldOrEncountersUntilRoom;

fn encounterIndex(content: battle.Content, id: []const u8) !usize {
    for (content.encounters, 0..) |encounter, index| {
        if (std.mem.eql(u8, encounter.id, id)) return index;
    }
    return error.MissingEncounter;
}

test "packaged Bribe uses the original price on success and refusal" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const trial = harness.bundle.combat;
    var members: [battle.Party.capacity]battle.Member = undefined;
    var combat = try battle.State.init(trial, harness.bundle.items, members[0..trial.initialPartyCount()], 17);
    var draws = battle.systems.Draws{ .values = &.{} };
    const Case = struct { id: []const u8, cost: u32, wallet: u32, pays: bool };
    for ([_]Case{
        .{ .id = "area_a_1", .cost = 210, .wallet = 210, .pays = true },
        .{ .id = "area_a_2", .cost = 630, .wallet = 629, .pays = false },
        .{ .id = "area_b_2", .cost = 600, .wallet = 650, .pays = true },
        .{ .id = "va2_s0_e11", .cost = 1140, .wallet = 1200, .pays = false },
        // This formation's odd money field decodes differently for a victory reward.
        .{ .id = "vf2_dir_5b038_1", .cost = 21003, .wallet = 50000, .pays = false },
    }) |case| {
        combat.encounter = try encounterIndex(trial, case.id);
        try std.testing.expectEqual(case.cost, trial.encounters[combat.encounter].bribe_cost);
        combat.startEncounter();
        combat.progress.money = case.wallet;
        try combat.tickReplay(.{ .down = true }, &draws);
        try combat.tickReplay(.{ .down = true }, &draws);
        try combat.tickReplay(.{ .confirm = true }, &draws);
        try std.testing.expectEqual(if (case.pays) battle.Phase.escaped else .bribe_refused, combat.phase);
        try std.testing.expectEqual(if (case.pays) case.wallet - case.cost else case.wallet, combat.progress.money);
        for (combat.actions[0..combat.partyCount()]) |action| try std.testing.expect(action.? == .defend);
    }
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
}

test "Rockland Imperial Patrol camera and dodge follow the original hit resolution" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const trial = harness.bundle.combat;
    var members: [battle.Party.capacity]battle.Member = undefined;
    var combat = try battle.State.init(trial, harness.bundle.items, members[0..trial.initialPartyCount()], 17);
    try combat.attachSpellScenes(harness.bundle.spell_scenes.?);
    try combat.attachUniteActors(harness.bundle.unite_actors.?);
    combat.encounter = try encounterIndex(trial, "va2_s0_e11");
    try std.testing.expectEqualStrings("empire_soldier_1", combat.enemy(2).id);

    const Strike = struct { slot: usize, rolls: [3]u15, result: enum { hit, critical, dodge } };
    for ([_]Strike{
        .{ .slot = 0, .rolls = .{ 0, 99, 0 }, .result = .hit },
        .{ .slot = 0, .rolls = .{ 0, 0, 0 }, .result = .critical },
        .{ .slot = 2, .rolls = .{ 99, 99, 0 }, .result = .dodge },
    }) |strike| {
        combat.startEncounter();
        combat.phase = .resolving;
        combat.coordinator = .{ .current_actor = 0 };
        combat.action_ticks = combat.coordinator.?.elapsed;
        combat.actions[0] = .{ .attack = strike.slot };
        try combat.requestRoundCamera(1, 30);
        const target = combat.partyCount() + strike.slot;
        const hp_before = combat.hp(target);
        var draws = battle.systems.Draws{ .values = &strike.rolls };
        combat.replay_draws = &draws;
        try std.testing.expect(combat.beginPartyStrike(0, strike.slot));
        try std.testing.expect(!combat.replay_exhausted);
        combat.replay_draws = null;
        if (strike.result == .critical) {
            for (0..10) |_| combat.tick(.{});
            try std.testing.expectEqual([3]i32{ -79, 25, -10 }, battle.layout.currentCamera(combat).focus);
        }
        for (combat.effectTicks()..combat.impactTick()) |_| combat.tick(.{});
        switch (strike.result) {
            .hit => {
                try std.testing.expect(combat.hp(target) < hp_before);
                try std.testing.expectEqualDeep(battle.drops.initial_camera, battle.layout.currentCamera(combat));
                // The first soldier is at x=35 on the original 320-wide screen.
                try std.testing.expectEqual(@as(f32, 70), battle.layout.position(combat, target).x);
            },
            .critical => {
                try std.testing.expect(combat.active.?.critical and combat.coordinator.?.cross_side_pending);
                const view = battle.layout.currentCamera(combat);
                try std.testing.expectEqual([3]i32{ -158, 50, -20 }, view.focus);
                try std.testing.expectEqual([3]i32{ 10000, 10000, 10000 }, view.scale);
            },
            .dodge => {
                try std.testing.expectEqual(.miss, combat.active.?.kind);
                try std.testing.expectEqual(hp_before, combat.hp(target));
            },
        }
        try std.testing.expectEqual(@as(usize, if (strike.result == .dodge) 1 else 3), draws.cursor);
    }
}

test "Rockland soldiers parry melee attacks and can be countered by a defending party member" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var trial = harness.bundle.combat;
    trial.initial_party = &.{ "hero", "gremio", "pahn", "viktor", "cleo", "tai_ho" };
    const encounter = try encounterIndex(trial, "va2_s0_e11");
    const Case = struct { member: usize, soldier: usize, reaction: ?battle.counter.Kind, rolls: []const u15 };
    // A parry rolls accuracy and contact damage. Cleo also rolls critical.
    // The counter starts with the soldier choosing a party target.
    for ([_]Case{
        .{ .member = 0, .soldier = 0, .reaction = .parry, .rolls = &.{ 99, 24 } }, // Hero, medium
        .{ .member = 2, .soldier = 1, .reaction = .parry, .rolls = &.{ 99, 24 } }, // Pahn, short
        .{ .member = 4, .soldier = 0, .reaction = null, .rolls = &.{ 99, 99, 24 } }, // Cleo, long
        .{ .member = 0, .soldier = 1, .reaction = .counter, .rolls = &.{ 51, 99, 24 } },
    }) |case| {
        var members: [battle.Party.capacity]battle.Member = undefined;
        var combat = try battle.State.init(trial, harness.bundle.items, &members, 17);
        try combat.attachSpellScenes(harness.bundle.spell_scenes.?);
        try combat.attachUniteActors(harness.bundle.unite_actors.?);
        combat.encounter = encounter;
        combat.startEncounter();
        combat.phase = .resolving;
        combat.acted = @splat(true);
        const soldier = combat.partyCount() + case.soldier;
        const counter = case.reaction == .counter;
        const owner = if (counter) soldier else case.member;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner };
        combat.acted[owner] = false;
        combat.actions[case.member] = if (counter) .defend else .{ .attack = case.soldier };
        const member_hp = combat.hp(case.member);
        const soldier_hp = combat.hp(soldier);

        var draws = battle.systems.Draws{ .values = case.rolls };
        var reaction: ?battle.counter.Kind = null;
        for (0..400) |_| {
            try combat.tickReplay(.{}, &draws);
            for (combat.unite_vm.counter_actions) |playback| if (playback) |action| {
                reaction = action.kind;
            };
            if (combat.hp(case.member) != member_hp or combat.hp(soldier) != soldier_hp) {
                if (!combat.unite_vm.hasActors()) break;
            }
        } else return error.UnfinishedSoldierAttack;
        try std.testing.expectEqual(case.reaction, reaction);
        try std.testing.expectEqual(draws.values.len, draws.cursor);
        if (case.reaction == .parry) {
            try std.testing.expect(combat.hp(case.member) < member_hp);
            try std.testing.expectEqual(soldier_hp, combat.hp(soldier));
        } else {
            try std.testing.expectEqual(member_hp, combat.hp(case.member));
            try std.testing.expect(combat.hp(soldier) < soldier_hp);
        }
    }
}

test "Rockland reaction scripts preserve saves from the preceding actor bundle" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    var snapshot = try journey.Snapshot.capture(&state);
    var previous: [32]u8 = undefined;
    // Actor digest recorded by the previous build in all three field save slots.
    _ = try std.fmt.hexToBytes(&previous, "d90e1bcbe1193655c0c7794f4ce58208c8ae72634df25c9f044b57c781b5c3b4");
    try std.testing.expect(!std.mem.eql(u8, &snapshot.unite_actor_hash.?, &previous));
    snapshot.unite_actor_hash = previous;
    try snapshot.apply(&state);
    snapshot.unite_actor_hash.?[0] ^= 1;
    try std.testing.expectError(error.UniteActorContentMismatch, snapshot.validate(&state));
}

test "Imperial Soldiers and Elementals scan the eligible rows once per battle update" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const trial = harness.bundle.combat;
    var members: [battle.Party.capacity]battle.Member = undefined;
    var combat = try battle.State.init(trial, harness.bundle.items, members[0..trial.initialPartyCount()], 17);
    try combat.attachUniteActors(harness.bundle.unite_actors.?);
    combat.encounter = try encounterIndex(trial, "va2_s0_e11");
    for ([_][]const u8{ "empire_soldier_1", "empire_soldier_2", "empire_soldier_3", "va3_soldier_1" }) |id|
        try std.testing.expectEqual(.front_first, trial.enemies[trial.enemyIndex(id).?].target_policy);
    for ([_][]const u8{ "ve2_red_elemental_5c7f4", "vf1_black_elemental_617dc" }) |id|
        try std.testing.expectEqual(.any_row, trial.enemies[trial.enemyIndex(id).?].target_policy);

    combat.startEncounter();
    combat.phase = .resolving;
    const soldier = combat.partyCount() + 2;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = soldier };
    // The first front-row member is reviving. Only the other two get target rolls.
    members[0].hp = 0;
    members[0].status = .unconscious;
    combat.revivals[0] = .{ .started_at = combat.camera_ticks, .origin = battle.layout.homePosition(&combat, 0), .original_status = .healthy };
    var rejected = battle.systems.Draws{ .values = &.{ 50, 50 } };
    try combat.tickReplay(.{}, &rejected);
    try std.testing.expectEqual(@as(usize, 2), rejected.cursor);
    try std.testing.expect(combat.active == null and !combat.acted[soldier]);
    try std.testing.expectEqual(.dispatch, combat.coordinator.?.stage);

    const elapsed = combat.coordinator.?.elapsed;
    var incomplete = battle.systems.Draws{ .values = &.{50} };
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &incomplete));
    try std.testing.expectEqual(@as(usize, 0), incomplete.cursor);
    try std.testing.expectEqual(elapsed, combat.coordinator.?.elapsed);

    var accepted = battle.systems.Draws{ .values = &.{ 50, 51, 0, 0 } };
    try combat.tickReplay(.{}, &accepted);
    try std.testing.expectEqual(@as(usize, 4), accepted.cursor);
    try std.testing.expectEqual(@as(usize, 2), combat.active.?.target);
    try std.testing.expectEqual(soldier, combat.active.?.actor);
    try std.testing.expect(combat.acted[soldier]);

    // The round runner without a coordinator also keeps the selected soldier.
    combat.startEncounter();
    combat.phase = .resolving;
    members[0].hp = members[0].max_hp;
    members[0].status = .healthy;
    combat.acted = @splat(true);
    combat.acted[soldier] = false;
    var first_turn = battle.systems.Draws{ .values = &.{ 0, 50, 50, 50 } };
    try combat.tickReplay(.{}, &first_turn);
    try std.testing.expectEqual(@as(usize, 4), first_turn.cursor);
    try std.testing.expectEqual(@as(?usize, soldier), combat.pending_enemy_actor);
    var retry = battle.systems.Draws{ .values = &.{ 51, 0, 0 } };
    try combat.tickReplay(.{}, &retry);
    try std.testing.expectEqual(@as(usize, 3), retry.cursor);
    try std.testing.expect(combat.pending_enemy_actor == null and combat.acted[soldier]);
    try std.testing.expectEqual(@as(usize, 0), combat.active.?.target);

    combat.startEncounter();
    combat.phase = .resolving;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = soldier };
    for (members[0..3]) |*member| {
        member.hp = 0;
        member.status = .unconscious;
    }
    var no_draws = battle.systems.Draws{ .values = &.{} };
    try combat.tickReplay(.{}, &no_draws);
    try std.testing.expect(combat.active == null and combat.acted[soldier]);
    try std.testing.expect(combat.coordinator.?.completed);

    combat.encounter = try encounterIndex(trial, "ve2_dir_5df20_9");
    combat.startEncounter();
    combat.phase = .resolving;
    try std.testing.expectEqualStrings("ve2_red_elemental_5c7f4", combat.enemy(0).id);
    combat.coordinator = .{ .stage = .dispatch, .current_actor = combat.partyCount() };
    var rear_hit = battle.systems.Draws{ .values = &.{ 51, 0, 0 } };
    try combat.tickReplay(.{}, &rear_hit);
    try std.testing.expectEqual(@as(usize, 3), combat.active.?.target);
}

test "packaged Giant Snail lands its unavoidable attack after a failed accuracy roll" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const trial = harness.bundle.combat;
    var members: [battle.Party.capacity]battle.Member = undefined;
    var combat = try battle.State.init(trial, harness.bundle.items, members[0..trial.initialPartyCount()], 17);
    try combat.attachUniteActors(harness.bundle.unite_actors.?);
    combat.encounter = try encounterIndex(trial, "va8_ord_2");
    combat.startEncounter();
    combat.phase = .resolving;
    const snail = combat.partyCount();
    const hp_before = combat.hp(0);
    try std.testing.expectEqualStrings("va8_giant_snail", combat.enemy(0).id);
    try std.testing.expectEqual(@as(u16, 18), combat.stats(snail).magic);
    try std.testing.expectEqual(@as(u16, 30), combat.stats(snail).luck);
    const hydra = trial.enemies[trial.enemyIndex("vzv_golden_hydra_96e0").?];
    try std.testing.expectEqual(@as(u16, 420), hydra.stats.magic);
    try std.testing.expectEqual(@as(u16, 80), hydra.stats.luck);
    try std.testing.expect(!battle.hits(combat.stats(snail).skill, combat.stats(0).skill, 99));
    var draws = battle.systems.Draws{ .values = &.{ 99, 0 } };
    combat.replay_draws = &draws;
    combat.beginAttack(snail, 0, false, null);
    combat.replay_draws = null;
    try std.testing.expectEqual(.attack, combat.active.?.kind);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
    for (0..combat.impactTick()) |_| combat.tick(.{});
    try std.testing.expect(combat.hp(0) < hp_before);
}

test "canonical Area C Dwarf, Eagle Man and Death Boar use actor programs in every route formation" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const trial = harness.bundle.combat;
    if (battle.battleSchemaVersion(trial.schema).? < 47) return error.SkipZigTest;
    const dwarf = trial.enemyIndex("vc1_dwarf_27d5c").?;
    const eagle = trial.enemyIndex("vc1_eagle_man_25e80").?;
    const boar = trial.enemyIndex("vc1_death_boar_2987c").?;
    const vault_boar = trial.enemyIndex("vc3_death_boar_366fc").?;
    for ([_]usize{ dwarf, eagle }) |index| {
        const enemy = trial.enemies[index];
        try std.testing.expectEqual(.source_melee, enemy.action_policy);
        try std.testing.expect(enemy.attack.len == 0 and enemy.motion == null);
    }
    const boar_bound = trial.enemies[boar].action_policy == .source_melee;
    const vault_bound = trial.enemies[vault_boar].action_policy == .source_melee;
    if (boar_bound) {
        try std.testing.expect(trial.enemies[boar].attack.len == 0 and trial.enemies[boar].motion == null);
        for ([_]u16{ 0x518, 0x570, 0x571 }) |cue| {
            try std.testing.expect(std.mem.indexOfScalar(u16, trial.required_sound_cues, cue) != null);
        }
    }
    if (vault_bound) {
        try std.testing.expect(trial.enemies[vault_boar].attack.len == 0 and trial.enemies[vault_boar].motion == null);
        try std.testing.expect(std.mem.indexOfScalar(u16, trial.required_sound_cues, 0x1000) != null);
    }
    var formations: usize = 0;
    var actors: usize = 0;
    var boar_attack = false;
    var boar_return = false;
    var vault_attack = false;
    for (trial.encounters, 0..) |encounter, encounter_index| {
        var selected: u8 = 0;
        for (encounter.enemies, 0..) |id, slot| {
            const enemy = trial.enemyIndex(id).?;
            if (enemy == dwarf or enemy == eagle or (boar_bound and enemy == boar) or
                (vault_bound and enemy == vault_boar)) selected |= @as(u8, 1) << @intCast(slot);
        }
        if (selected == 0) continue;
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var combat = try battle.State.init(trial, harness.bundle.items, members[0..trial.initialPartyCount()], 17 + encounter_index);
        combat.integration = .{ .host = harness.bundle.battle_host.? };
        try combat.attachUniteActors(harness.bundle.unite_actors.?);
        try combat.attachSpellScenes(harness.bundle.spell_scenes.?);
        combat.encounter = encounter_index;
        combat.startEncounter();
        for (combat.progress.party.items()) |member| {
            member.max_hp = 10000;
            member.hp = member.max_hp;
        }
        combat.enterRoundMenu();
        for (0..combat.partyCount()) |_| combat.queue(.defend);
        try std.testing.expectEqual(.confirm_round, combat.phase);
        combat.tick(.{ .confirm = true });
        var witnessed: u8 = 0;
        for (0..6000) |_| {
            combat.tick(.{});
            for (combat.unite_vm.takeSounds()) |sound| {
                if (sound.actor < combat.partyCount()) continue;
                const slot = sound.actor - combat.partyCount();
                if (slot >= combat.enemyCount()) continue;
                const enemy = combat.enemy(slot).id;
                if (std.mem.eql(u8, enemy, trial.enemies[boar].id)) {
                    try std.testing.expect(sound.id != 0x1000);
                    boar_attack = boar_attack or sound.id == 0x570;
                    boar_return = boar_return or sound.id == 0x571;
                }
                if (std.mem.eql(u8, enemy, trial.enemies[vault_boar].id)) {
                    try std.testing.expect(sound.id != 0x570 and sound.id != 0x571);
                    vault_attack = vault_attack or sound.id == 0x1000;
                }
            }
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |action| {
                if (action.attacker < combat.partyCount()) continue;
                const enemy = action.attacker - combat.partyCount();
                const bit = @as(u8, 1) << @intCast(enemy);
                if (selected & bit == 0) continue;
                try std.testing.expectEqual(.front, combat.partyRow(action.victim()));
                if (std.mem.eql(u8, combat.enemy(enemy).id, trial.enemies[eagle].id)) try std.testing.expect(!action.kind.miss());
                witnessed |= bit;
            };
            if (combat.phase != .resolving) break;
        }
        try std.testing.expectEqual(.battle_menu, combat.phase);
        try std.testing.expectEqual(@as(u32, 2), combat.round);
        try std.testing.expect(combat.replay_unsupported == null and combat.presentation_refusal.len == 0);
        try std.testing.expectEqual(selected, witnessed);
        formations += 1;
        actors += @popCount(witnessed);
    }
    try std.testing.expectEqual(@as(usize, if (vault_bound) 52 else if (boar_bound) 42 else 33), formations);
    try std.testing.expectEqual(@as(usize, if (vault_bound) 148 else if (boar_bound) 123 else 69), actors);
    if (boar_bound) try std.testing.expect(boar_attack and boar_return);
    if (vault_bound) try std.testing.expect(vault_attack);
}

fn enterVb6ForTest(state: *journey.State) !void {
    setScenarioBit(state, 10, 4 | 8 | 16);
    try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "kirkis");
    state.field_state.progress = state.combat.progress;
    const target_room = state.package.roomIndex("vb6_room_0").?;
    state.field_state.enterRoom(target_room, .{ .x = 264, .y = 344 });
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
}

test "canonical B01 B02 B04 VB6 and B20 live encounters, suppression, battlefield selection, and save round-trip" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();

    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();

    // Static checks for B02 + B04 VB6 metadata before driving movement.
    const configured = harness.bundle.data.field_encounters orelse return error.MissingFieldEncounters;
    try std.testing.expect(configured.clear_suppression_on_world_entry);
    const vb6_bf = harness.bundle.combat.battlefield("vb6_ord") orelse return error.MissingVb6Battlefield;
    try std.testing.expectEqual(@as(u8, 16), vb6_bf.ground.across);
    try std.testing.expectEqual(@as(u8, 16), vb6_bf.ground.down);
    try std.testing.expectEqual(@as(usize, 0), vb6_bf.scenery.len);
    const expected_vb6_ids = [_][]const u8{
        "vb6_ord_1", "vb6_ord_2", "vb6_ord_3", "vb6_ord_4",
        "vb6_ord_5", "vb6_ord_6", "vb6_ord_7", "vb6_ord_8",
    };
    for ([_][]const u8{ "vb6_room_1", "vb6_room_2", "vb6_room_3", "vb6_room_4", "vb6_room_5" }) |rid| {
        const entry = configured.forRoom(rid) orelse return error.MissingVb6RoomEncounters;
        try std.testing.expectEqual(@as(u8, 2), entry.rate);
        try std.testing.expectEqual(@as(u8, 60), entry.counter_threshold);
        try std.testing.expectEqual(expected_vb6_ids.len, entry.candidates.len);
        for (entry.candidates, expected_vb6_ids) |cand, want_id| {
            try std.testing.expectEqualStrings(want_id, cand.id);
        }
    }
    for (expected_vb6_ids) |enc_id| {
        const enc = for (harness.bundle.combat.encounters) |entry| {
            if (std.mem.eql(u8, entry.id, enc_id)) break entry;
        } else return error.UnknownEncounter;
        try std.testing.expectEqualStrings("vb6_ord", enc.battlefield orelse return error.MissingBattlefield);
    }

    // B01: Story suppression sampled at room load; mid-room clear remains suppressed until next room load; world exit clears bit.
    {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        try enterVb6ForTest(&state);

        setScenarioBit(&state, 43, 64);
        try walkTo(allocator, &state, "vb6_room_1", 488, 56, &.{});
        try std.testing.expect(!state.field_encounter_clock.enabled);
        for (0..80) |i| {
            try stepToCoord(&state, if ((i & 1) == 0) .right else .left);
            try std.testing.expectEqual(journey.Mode.field, state.mode);
        }

        // Clear suppression bit mid-room: enabled must stay false inside vb6_room_1.
        var story = state.field_state.progress.story.scenario.?;
        story.scenario[43] &= ~@as(u8, 64);
        state.field_state.progress.story.scenario = story;
        state.combat.progress.story.scenario = story;
        for (0..80) |i| {
            try stepToCoord(&state, if ((i & 1) == 0) .right else .left);
            try std.testing.expect(!state.field_encounter_clock.enabled);
            try std.testing.expectEqual(journey.Mode.field, state.mode);
        }

        // Transition into vb6_room_2 samples clear bit -> encounters re-enable and fire normally.
        try walkTo(allocator, &state, "vb6_room_2", 488, 208, &.{});
        try std.testing.expect(state.field_encounter_clock.enabled);
        var progress = state.field_state.progress;
        progress.money = 20000;
        state.commitProgress(progress);
        var ticks: usize = 0;
        while (state.mode == .field and ticks < 512) : (ticks += 1) {
            try stepToCoord(&state, if ((ticks & 1) == 0) .right else .left);
        }
        try std.testing.expectEqual(journey.Mode.battle, state.mode);
        const offer = state.combat.content.encounters[state.combat.encounter].bribe_cost orelse return error.MissingBribePrice;
        const experience = state.combat.characterAt(0).experience;
        for (0..100) |_| {
            if (state.combat.phase == .battle_menu) break;
            _ = state.tick(.{}, .{});
        }
        try std.testing.expectEqual(battle.Phase.battle_menu, state.combat.phase);
        _ = state.tick(.{}, .{ .down = true });
        _ = state.tick(.{}, .{ .down = true });
        _ = state.tick(.{}, .{ .confirm = true });
        try std.testing.expectEqual(battle.Phase.escaped, state.combat.phase);
        _ = state.tick(.{}, .{ .confirm = true });
        try std.testing.expectEqual(journey.Mode.field, state.mode);
        try std.testing.expect(state.checkpoint == null);
        try std.testing.expectEqualStrings("vb6_room_2", currentRoomName(&state));
        try std.testing.expectEqual(20000 - offer, state.field_state.progress.money);
        try std.testing.expectEqual(experience, state.combat.characterAt(0).experience);

        // Exiting vb6_room_0 to world_b via e01 clears scenario[43]&64 and sets scenario[39]&16.
        setScenarioBit(&state, 43, 64);
        try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
            .{ .want = "vb6_room_1", .x = 8, .y = 288 },
            .{ .want = "vb6_room_0", .x = 8, .y = 240 },
        }, .injected);
        try walkTo(allocator, &state, "world_b", 264, 360, &.{});
        try std.testing.expect(!scenarioBitSet(&state, 43, 64));
        try std.testing.expect(scenarioBitSet(&state, 39, 16));
    }

    // Trigger encounters across all five rooms and verify all eight formations.
    {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        try enterVb6ForTest(&state);

        var seen_mask: u8 = 0;
        const room_hops = [_]struct { want: []const u8, x: i32, y: i32 }{
            .{ .want = "vb6_room_1", .x = 488, .y = 56 },
            .{ .want = "vb6_room_2", .x = 488, .y = 208 },
            .{ .want = "vb6_room_3", .x = 360, .y = 320 },
            .{ .want = "vb6_room_4", .x = 360, .y = 280 },
            .{ .want = "vb6_room_5", .x = 368, .y = 272 },
        };
        for (room_hops, 0..) |hop, room_idx| {
            if (room_idx == 2) {
                // vb6_room_2 spawns NE at (24,288) -> reach vb6_room_3 SW clearing via (360,32)->(8,144)->(360,272).
                try walkThroughEncounters(allocator, &state, "vb6_room_3", 360, 32, &.{}, .injected);
                try walkThroughEncounters(allocator, &state, "vb6_room_2", 8, 144, &.{}, .injected);
                try walkThroughEncounters(allocator, &state, "vb6_room_3", 360, 272, &.{}, .injected);
            } else {
                try walkThroughEncounters(allocator, &state, hop.want, hop.x, hop.y, &.{}, .injected);
            }
            try std.testing.expectEqualStrings(hop.want, currentRoomName(&state));
            var steps: usize = 0;
            while (state.mode == .field and steps < 512) : (steps += 1) {
                try stepToCoord(&state, if ((steps & 1) == 0) .right else .left);
            }
            try std.testing.expectEqual(journey.Mode.battle, state.mode);
            const enc = state.combat.content.encounters[state.combat.encounter];
            try std.testing.expect(std.mem.startsWith(u8, enc.id, "vb6_ord_"));
            try std.testing.expectEqualStrings("vb6_ord", enc.battlefield orelse return error.MissingBattlefield);
            for (expected_vb6_ids, 0..) |want_id, bi| {
                if (std.mem.eql(u8, enc.id, want_id)) seen_mask |= @as(u8, 1) << @intCast(bi);
            }
            try finishBattleWith(&state, .victory);
        }

        // Continue fighting in vb6_room_5 until all 8 vb6_ord_1..8 formations have occurred via movement.
        var round: usize = 0;
        while (seen_mask != 0xFF and round < 200) : (round += 1) {
            var steps: usize = 0;
            while (state.mode == .field and steps < 512) : (steps += 1) {
                try stepToCoord(&state, if ((steps & 1) == 0) .right else .left);
            }
            try std.testing.expectEqual(journey.Mode.battle, state.mode);
            const enc = state.combat.content.encounters[state.combat.encounter];
            try std.testing.expectEqualStrings("vb6_ord", enc.battlefield orelse return error.MissingBattlefield);
            for (expected_vb6_ids, 0..) |want_id, bi| {
                if (std.mem.eql(u8, enc.id, want_id)) seen_mask |= @as(u8, 1) << @intCast(bi);
            }
            try finishBattleWith(&state, .victory);
        }
        try std.testing.expectEqual(@as(u8, 0xFF), seen_mask);

        // Verify the field return position on escape from room 3.
        try walkTo(allocator, &state, "vb6_room_4", 8, 192, &.{});
        try walkTo(allocator, &state, "vb6_room_3", 8, 288, &.{});
        var patrol_steps: usize = 0;
        while (state.mode == .field and patrol_steps < 512) : (patrol_steps += 1) {
            try stepToCoord(&state, if (state.field_state.x >= 352) .left else .right);
        }
        try std.testing.expectEqual(journey.Mode.battle, state.mode);
        const battle_x = state.field_state.x;
        const battle_y = state.field_state.y;
        try std.testing.expect(state.combat.canEscape());
        try finishBattleWith(&state, .escaped);
        try std.testing.expectEqual(journey.Mode.field, state.mode);
        try std.testing.expectEqualStrings("vb6_room_3", currentRoomName(&state));
        try std.testing.expectEqual(battle_x, state.field_state.x);
        try std.testing.expectEqual(battle_y, state.field_state.y);
    }

    // Verify a real victory with the supplied episode roster before saving.
    {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var boot: journey_boot.Boot = .{
            .allocator = allocator,
            .path = @constCast(""),
            .save_path = null,
            .bundle = harness.bundle,
            .party = harness.party,
            .members = &members,
            .state = undefined,
        };
        var state = try boot.newFixtureState(.episode);
        const room = state.package.roomIndex("vb6_room_3").?;
        state.field_state.enterRoom(room, .{ .x = 24, .y = 288 });
        state.enterEncounterRoom();
        try state.initializeRoomVisit();
        for (0..512) |step| {
            if (state.mode != .field) break;
            try stepToCoord(&state, if (step % 2 == 0) .right else .left);
        }
        try std.testing.expectEqual(.battle, state.mode);
        try std.testing.expect(std.mem.startsWith(u8, state.combat.content.encounters[state.combat.encounter].id, "vb6_ord_"));
        const x = state.field_state.x;
        const y = state.field_state.y;
        const money = state.combat.progress.money;
        try finishBattleWithInput(&state, .forest);
        try std.testing.expect(state.combat.rewards_committed);
        try std.testing.expect(state.combat.progress.money > money);
        try std.testing.expectEqual(money + state.combat.reward_received, state.combat.progress.money);
        var earned_experience = false;
        for (state.combat.award_exp) |award| earned_experience = earned_experience or award > 0;
        try std.testing.expect(earned_experience);
        try std.testing.expectEqual(room, state.field_state.room);
        try std.testing.expectEqual(x, state.field_state.x);
        try std.testing.expectEqual(y, state.field_state.y);
        try journey.save(io, allocator, temp.dir, state);

        var reloaded_harness = try CanonicalHarness.load(allocator, io);
        defer reloaded_harness.deinit();
        var reload_members: [battle.Party.roster_capacity]battle.Member = undefined;
        var reloaded = try reloaded_harness.newState(&reload_members);
        defer reloaded.releaseRestoredSave();
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try std.testing.expectEqualStrings("vb6_room_3", currentRoomName(&reloaded));
        try std.testing.expectEqual(x, reloaded.field_state.x);
        try std.testing.expectEqual(y, reloaded.field_state.y);
        try std.testing.expectEqualDeep(state.combat.progress.story, reloaded.combat.progress.story);
        try std.testing.expectEqualDeep(state.combat.random, reloaded.combat.random);
        try std.testing.expectEqual(state.combat.progress.money, reloaded.combat.progress.money);
        try std.testing.expectEqual(state.combat.partyCount(), reloaded.combat.partyCount());
        for (0..state.combat.partyCount()) |member| {
            try std.testing.expectEqualDeep(state.combat.ownedMember(member), reloaded.combat.ownedMember(member));
        }
        try std.testing.expect(reloaded.field_encounter_clock.enabled);

        var post_load_steps: usize = 0;
        while (reloaded.mode == .field and post_load_steps < 512) : (post_load_steps += 1) {
            try stepToCoord(&reloaded, if (post_load_steps % 2 == 0) .right else .left);
        }
        try std.testing.expectEqual(journey.Mode.battle, reloaded.mode);
        try std.testing.expect(std.mem.startsWith(u8, reloaded.combat.content.encounters[reloaded.combat.encounter].id, "vb6_ord_"));
    }
}

fn pngDimensions(io: std.Io, allocator: std.mem.Allocator, sub_path: []const u8) ![2]i32 {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, sub_path, allocator, .limited(8 * 1024 * 1024));
    defer allocator.free(bytes);
    if (bytes.len < 24 or !std.mem.eql(u8, bytes[0..8], "\x89PNG\r\n\x1a\n") or !std.mem.eql(u8, bytes[12..16], "IHDR")) {
        return error.InvalidPngHeader;
    }
    return .{
        @intCast(std.mem.readInt(u32, bytes[16..20], .big)),
        @intCast(std.mem.readInt(u32, bytes[20..24], .big)),
    };
}

fn expectDuelFrameInAtlas(frame: journey_content.duel_presentation.Frame, atlas_w: i32, atlas_h: i32) !void {
    try std.testing.expect(frame.visible);
    try std.testing.expect(frame.rect.w > 0 and frame.rect.h > 0);
    try std.testing.expect(frame.rect.x >= 0 and frame.rect.y >= 0);
    try std.testing.expect(frame.rect.x + frame.rect.w <= atlas_w);
    try std.testing.expect(frame.rect.y + frame.rect.h <= atlas_h);
    try std.testing.expect(frame.x >= 0 and frame.y >= 0);
    try std.testing.expect(frame.x + frame.rect.w <= journey_content.duel_presentation.width);
    try std.testing.expect(frame.y + frame.rect.h <= journey_content.duel_presentation.height);
}

test "canonical duel art presentation and headless battle duel war transitions" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();

    const duel_art = harness.bundle.duel_art orelse return error.MissingDuelArt;
    try std.testing.expectEqualStrings(journey_content.duel_presentation.extracted_origin, duel_art.art_origin.?);
    const dims = try pngDimensions(io, allocator, "../kit/work/build/canonical/" ++ journey_content.duel_presentation.atlas_path);
    try duel_art.validateAtlas(dims[0], dims[1]);

    var duel_rules = try journey.duel.load(allocator, journey.duel.content_zon);
    defer duel_rules.deinit();
    try duel_art.validate(duel_rules.value);

    for ([_][]const u8{ "pahn_teo", "shu_kwanda", "shu_teo" }) |duel_id| {
        const scene = duel_art.scene(duel_id) orelse return error.MissingDuelScene;
        try std.testing.expect(scene.backdrop == null);
        try std.testing.expect(scene.gauges != null);
        for (scene.gauges.?) |gauge| {
            try std.testing.expectEqual(@as(i32, 128), gauge.w);
            try std.testing.expectEqual(@as(i32, 32), gauge.h);
            try std.testing.expect(gauge.x >= 0 and gauge.y >= 0);
            try std.testing.expect(gauge.x + gauge.w <= dims[0] and gauge.y + gauge.h <= dims[1]);
        }
        var sample = try journey.duel.State.init(&duel_rules.value, duel_id, .{
            .{ .maximum_hp = 240, .hp = 240, .attack = 160, .defense = 80 },
            .{ .maximum_hp = 240, .hp = 240, .attack = 160, .defense = 80 },
        }, .{ .bios_state = 1 });
        for ([_]journey.duel.Side{ .player, .opponent }) |side| {
            try expectDuelFrameInAtlas(scene.frame(sample, side, 0), dims[0], dims[1]);
        }
        try sample.choose(.attack);
        try sample.tick();
        try std.testing.expectEqual(journey.duel.Phase.exchange, sample.phase);
        for ([_]journey.duel.Side{ .player, .opponent }) |side| {
            try expectDuelFrameInAtlas(scene.frame(sample, side, 1), dims[0], dims[1]);
        }
        sample.phase = .finished;
        sample.loser = .opponent;
        sample.outcome = .victory;
        sample.timer = 0;
        for ([_]journey.duel.Side{ .player, .opponent }) |side| {
            try expectDuelFrameInAtlas(scene.frame(sample, side, 100), dims[0], dims[1]);
        }
    }

    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();
    const baseline = try journey.Snapshot.capture(state);

    // 1. All 3 duels + Teo fire spear war round-trips back to field.
    for (0..50) |_| state.combat.levelUp(0, .{ 16, 16, 16, 16, 16, 16, 16 });
    state.combat.progress.party.at(0).hp = state.combat.progress.party.at(0).max_hp;
    state.field_state.progress = state.combat.progress;
    const leveled = try journey.Snapshot.capture(state);

    try leveled.apply(&state);
    setScenarioBit(&state, 18, 64);
    state.field_state.enterRoom(state.package.roomIndex("vc6_room_14").?, .{ .x = 248, .y = 288 });
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try finishActiveDuel(&state, "shu_kwanda", true, &.{});
    for (0..3) |_| {
        if (scenarioBitSet(&state, 19, 4)) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    }
    try std.testing.expect(scenarioBitSet(&state, 19, 2 | 4));

    try baseline.apply(&state);
    try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "pahn");
    try trainMember(&state, 1, 75);
    state.combat.progress.story.scenario.?.markCharacterLoaded(6);
    state.combat.progress.story.scenario.?.castle_tier = 2;
    state.combat.progress.story.recruitment_tier = 2;
    state.field_state.progress = state.combat.progress;
    setScenarioBit(&state, 194, 1);
    setScenarioBit(&state, 230, 64);
    setScenarioBit(&state, 232, 1);
    state.field_state.enterRoom(state.package.roomIndex("vb7d_room_0").?, .{ .x = 160, .y = 160 });
    state.field_state.setWorldEntry(state.package, "world_b_point_41");
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{1});
    try finishActiveDuel(&state, "pahn_teo", true, &.{});
    for (0..3) |_| {
        if (std.mem.eql(u8, currentRoomName(&state), "vb5b3_room_0")) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
    }
    try std.testing.expectEqual(@as(u8, 1), state.field_state.progress.story.scenario.?.scenario[34] & 3);
    try std.testing.expectEqualStrings("vb5b3_room_0", currentRoomName(&state));

    try leveled.apply(&state);
    state.combat.progress.story.scenario.?.castle_tier = 2;
    state.combat.progress.story.recruitment_tier = 2;
    state.field_state.progress = state.combat.progress;
    const before_rematch_slots = state.combat.progress.story.scenario.?.soul_eater_spell_slots;
    setScenarioBit(&state, 200, 2);
    state.field_state.enterRoom(state.package.roomIndex("vb5b3_room_0").?, .{ .x = 480, .y = 200 });
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    try interactFacing(&state, .up, &.{0});
    try finishCampaignWar(&state, "teo_fire_spear", .scripted_completion);
    try std.testing.expectEqualStrings("vb7d_room_1", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{0});
    try finishActiveDuel(&state, "shu_teo", true, &.{});
    for (0..3) |_| {
        if (std.mem.eql(u8, currentRoomName(&state), "vb5bg_room_0")) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    }
    try std.testing.expectEqualStrings("vb5bg_room_0", currentRoomName(&state));
    try std.testing.expect(scenarioBitSet(&state, 34, 4));
    try std.testing.expectEqual(before_rematch_slots + 1, state.combat.progress.story.scenario.?.soul_eater_spell_slots);

    // 2. Late-game wars: northern_checkpoint, shasarazade, gregminster.
    try baseline.apply(&state);
    setScenarioBit(&state, 29, 4);
    state.field_state.enterRoom(state.package.roomIndex("vd7_room_0").?, .{ .x = 264, .y = 160 });
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try finishCampaignWar(&state, "northern_checkpoint", .side0_victory);
    try std.testing.expectEqual(journey.Mode.field, state.mode);
    try std.testing.expectEqualStrings("vd7_room_0", currentRoomName(&state));
    try std.testing.expect(scenarioBitSet(&state, 29, 8));

    try baseline.apply(&state);
    setScenarioBit(&state, 232, 32);
    state.field_state.enterRoom(state.package.roomIndex("vb5b3_room_0").?, .{ .x = 480, .y = 144 });
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{1});
    try finishCampaignWar(&state, "shasarazade", .side0_victory);
    try std.testing.expectEqual(journey.Mode.field, state.mode);
    try std.testing.expectEqualStrings("vs2_room_0", currentRoomName(&state));

    try baseline.apply(&state);
    setScenarioBit(&state, 33, 8);
    state.field_state.enterRoom(state.package.roomIndex("vaad_room_0").?, .{ .x = 160, .y = 160 });
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try finishCampaignWar(&state, "gregminster", .side0_victory);
    try std.testing.expectEqual(journey.Mode.field, state.mode);
    try std.testing.expectEqualStrings("vaad_room_1", currentRoomName(&state));

    // 3. Late-game scripted bosses -> field transitions.
    const boss_probes = [_]struct {
        room: []const u8,
        x: i32,
        y: i32,
        byte: usize,
        mask: u8,
        choices: []const u8,
        encounter: []const u8,
        after_room: []const u8,
    }{
        .{ .room = "ve1_room_0", .x = 232, .y = 216, .byte = 203, .mask = 16, .choices = &.{}, .encounter = "ve1_dir_57450_1", .after_room = "ve1_room_1" },
        .{ .room = "ve3_room_23", .x = 312, .y = 480, .byte = 206, .mask = 1, .choices = &.{}, .encounter = "ve3_dir_8ddac_1", .after_room = "ve3_room_23" },
        .{ .room = "vs1_room_6", .x = 152, .y = 280, .byte = 214, .mask = 2, .choices = &.{}, .encounter = "vs1_dir_69554_1", .after_room = "vs1_room_6" },
        .{ .room = "vs1_room_2", .x = 208, .y = 192, .byte = 214, .mask = 4, .choices = &.{0}, .encounter = "vs1_dir_69570_1", .after_room = "vs1_room_2" },
        .{ .room = "vac_room_17", .x = 184, .y = 208, .byte = 25, .mask = 2, .choices = &.{}, .encounter = "vac_dir_66b70_1", .after_room = "vad_room_0" },
        .{ .room = "vad_room_9", .x = 152, .y = 440, .byte = 25, .mask = 8, .choices = &.{}, .encounter = "vzv_dir_194d8_1", .after_room = "vad_room_9" },
    };
    for (boss_probes) |probe| {
        try baseline.apply(&state);
        setScenarioBit(&state, probe.byte, probe.mask);
        state.field_state.enterRoom(state.package.roomIndex(probe.room).?, .{ .x = probe.x, .y = probe.y });
        state.enterEncounterRoom();
        try state.initializeRoomVisit();
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, probe.choices);
        try std.testing.expectEqual(journey.Mode.battle, state.mode);
        try std.testing.expectEqualStrings(probe.encounter, state.combat.content.encounters[state.combat.encounter].id);
        try finishBattleWith(&state, .victory);
        for (0..4) |_| {
            if (state.field_event != null and state.mode == .field) {
                _ = try drainFieldEvent(&state, &.{});
            }
            if (state.field_event == null and std.mem.eql(u8, currentRoomName(&state), probe.after_room)) break;
            _ = try state.tickWithFieldEvents(.{}, .{});
        }
        try std.testing.expectEqual(journey.Mode.field, state.mode);
        try std.testing.expectEqualStrings(probe.after_room, currentRoomName(&state));
    }
}
