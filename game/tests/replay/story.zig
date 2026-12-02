const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const pause_menu = @import("pause_menu");
const canonical_combat = @import("../canonical/combat.zig");
const prepareWithCarriedMedicine = canonical_combat.prepareWithCarriedMedicine;
const restoreWithMedicine = canonical_combat.restoreWithMedicine;
const restoreWithOwnedMedicine = canonical_combat.restoreWithOwnedMedicine;
const arrangeEarlyBattleParty = canonical_combat.arrangeEarlyBattleParty;
const finishBattleWithInput = canonical_combat.finishBattleWithInput;
const finishCampaignWar = canonical_combat.finishCampaignWar;
const visibleDuelCommand = canonical_combat.visibleDuelCommand;
const playActiveDuel = canonical_combat.playActiveDuel;
const canonical_field_input = @import("../canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkStep = canonical_field_input.walkStep;
const walkTo = canonical_field_input.walkTo;
const interactFacing = canonical_field_input.interactFacing;
const stepToCoord = canonical_field_input.stepToCoord;
const canonical_harness = @import("../canonical/harness.zig");
const CanonicalHarness = canonical_harness.CanonicalHarness;
const canonical_party = @import("../canonical/party.zig");
const expectPartyOrder = canonical_party.expectPartyOrder;
const carriesSharedItem = canonical_party.carriesSharedItem;
const finishHeadquartersPartySelection = canonical_party.finishHeadquartersPartySelection;
const makeRoomForRecruit = canonical_party.makeRoomForRecruit;
const trainMember = canonical_party.trainMember;
const canonical_routes = @import("../canonical/routes.zig");
const freeRocklandPrisoners = canonical_routes.freeRocklandPrisoners;
const enterLenankampHideout = canonical_routes.enterLenankampHideout;
const reachTigerwolfInnApproach = canonical_routes.reachTigerwolfInnApproach;
const exitTigerwolfNorth = canonical_routes.exitTigerwolfNorth;
const returnTigerwolfSouth = canonical_routes.returnTigerwolfSouth;
const receivePrisonPapers = canonical_routes.receivePrisonPapers;
const canonical_services = @import("../canonical/services.zig");
const playFixedDiceWithInput = canonical_services.playFixedDiceWithInput;
const interactService = canonical_services.interactService;
const buyStockItem = canonical_services.buyStockItem;
const canonical_travel_input = @import("../canonical/travel_input.zig");
const walkThroughEncounters = canonical_travel_input.walkThroughEncounters;
const finishFieldOrEncountersUntilRoom = canonical_travel_input.finishFieldOrEncountersUntilRoom;
const replay_checkpoint = @import("checkpoint.zig");
const ReplayCheckpoint = replay_checkpoint.ReplayCheckpoint;
const replay_late_campaign = @import("late_campaign.zig");
const playFireSpearArc = replay_late_campaign.playFireSpearArc;
const beginPahnDuel = replay_late_campaign.beginPahnDuel;
const verifyPahnWin = replay_late_campaign.verifyPahnWin;
const finishContinuousCampaign = replay_late_campaign.finishContinuousCampaign;
const playFromFinalCouncil = replay_late_campaign.playFromFinalCouncil;
const replay_travel = @import("travel.zig");
const walkToScriptedBattle = replay_travel.walkToScriptedBattle;
const crossKakuToToran = replay_travel.crossKakuToToran;
const walkFromToranDockToCouncil = replay_travel.walkFromToranDockToCouncil;
const crossRegionDToToran = replay_travel.crossRegionDToToran;
const restInKaku = replay_travel.restInKaku;
const crossToranToRegionD = replay_travel.crossToranToRegionD;
const crossToranToKaku = replay_travel.crossToranToKaku;
const sellExcessDropsAtShop = replay_travel.sellExcessDropsAtShop;

fn talkToResident(allocator: std.mem.Allocator, state: *journey.State, entity: u8) !void {
    const rooms = state.room_battles.?;
    const binding = rooms.bindingFor(currentRoomName(state)) orelse return error.MissingResidentBinding;
    const program = binding.population.entities[entity].event.program_id orelse return error.MissingResidentInteraction;
    const room = state.package.rooms[state.field_state.room];
    const visit = rooms.settledForVisit(binding, state.field_state.room_entries) orelse return error.MissingResidentInteraction;
    for (0..16) |_| {
        const point = binding.interactionPosition(entity, &visit.state) orelse return error.MissingResidentInteraction;
        for (std.enums.values(field.Direction)) |direction| {
            const player = .{ .x = state.field_state.x, .y = state.field_state.y, .facing = direction };
            if (!field.interactionReaches(player, state.package, point.x, point.y)) continue;
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = direction } }, .{});
            if (state.field_event) |event| {
                try std.testing.expectEqualStrings(program, event.session.instance.?.program_id);
                _ = try drainFieldEvent(state, &.{});
                return;
            }
        }
        for (std.enums.values(field.Direction)) |direction| {
            const offset = state.package.interaction_offsets[@backingInt(direction)];
            const x = point.x - offset.x;
            const y = point.y - offset.y;
            const scenery = if (state.field_state.room_scenery) |*value| value else null;
            if (!room.canStandWithScenery(scenery, x, y)) continue;
            walkTo(allocator, state, null, x, y, &.{}) catch |err| switch (err) {
                error.UnreachableTile => continue,
                else => return err,
            };
            break;
        }
    }
    return error.UnreachableResident;
}

noinline fn dumpCampaignReplayState(state: *const journey.State) void {
    const flags = &state.field_state.progress.story.scenario.?.scenario;
    std.debug.print("Campaign replay stopped in {s} at ({d},{d}), {s}, {d} potch, story flags {d}, {d}, {d}, {d}\n", .{
        currentRoomName(state), state.field_state.x, state.field_state.y, @tagName(state.mode), state.combat.progress.money, flags[10], flags[11], flags[12], flags[20],
    });
    std.debug.print("Last encounter {s}, {s}\n", .{ state.combat.content.encounters[state.combat.encounter].id, @tagName(state.combat.phase) });
    if (state.field_event) |*event| {
        if (event.session.instance) |*scene| {
            std.debug.print("Event {s}/{d} wait {any}, blocker {any}, fade {any}\n", .{
                scene.program_id, scene.execution.pc, scene.execution.wait, event.session.blocker, event.session.fade_state,
            });
        }
    }
}

fn playToranBanquetThroughIntruder(state: *journey.State, response: u8) !void {
    _ = try state.tickWithFieldEvents(.{}, .{});
    const banquet = state.field_event orelse return error.MissingToranBanquet;
    try std.testing.expectEqualStrings("vb5a1_room_0_e15_ordinary", banquet.session.instance.?.program_id);
    _ = try drainFieldEvent(state, &.{response});
    try std.testing.expect(scenarioBitSet(state, 19, 16));
    try std.testing.expect(!scenarioBitSet(state, 15, 2));
    try std.testing.expectEqualStrings("vb5a2_room_4", currentRoomName(state));
    try expectPartyOrder(state, &.{"hero"});
    try walkTo(std.testing.allocator, state, null, 53 * 8, 29 * 8, &.{});
    try std.testing.expectEqual(.battle, state.mode);
    try std.testing.expectEqualStrings("toran_intruder", state.combat.content.encounters[state.combat.encounter].id);
    try expectPartyOrder(state, &.{"hero"});
    const potch_before = state.combat.progress.money;
    try finishBattleWithInput(state, .defend);
    try std.testing.expectEqual(@as(u32, 4), state.combat.round);
    try std.testing.expectEqual(potch_before, state.combat.progress.money);
    // The original night has two automatic conversations, a same-room reload,
    // and a final walk to the stairs before the morning party assembles.
    for (0..8) |_| {
        if (scenarioBitSet(state, 19, 0x80)) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(state, &.{});
    }
    try std.testing.expect(scenarioBitSet(state, 19, 0x10 | 0x20 | 0x40 | 0x80));
    try std.testing.expectEqualStrings("vb5a2_room_4", currentRoomName(state));
    try std.testing.expect(!scenarioBitSet(state, 15, 2));
    try walkTo(std.testing.allocator, state, "vb5a2_room_0", 7 * 8, 27 * 8, &.{});
    try std.testing.expectEqualStrings("vb5a2_room_0", currentRoomName(state));
    try std.testing.expect(scenarioBitSet(state, 15, 2));
}

pub fn replayFromCheckpoint(point: ReplayCheckpoint) !void {
    const dir = std.Io.Dir.cwd().openDir(std.testing.io, ReplayCheckpoint.directory, .{}) catch |err| switch (err) {
        error.FileNotFound => return error.CampaignReplayCheckpointMissing,
        else => return err,
    };
    defer dir.close(std.testing.io);
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();
    try point.read(dir, &state);
    switch (point) {
        .toran => try playToranBanquetThroughIntruder(&state, 0),
        .final_full, .final_partial => try playFromFinalCouncil(std.testing.allocator, &state, point == .final_full),
    }
}

pub fn replayToranBanquet() !void {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    for ([_]u8{ 0, 1 }) |response| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        defer state.deinitActiveModes();
        // The fixture starts at the banquet. Use the intruder's level for the
        // Hero who would ordinarily have played through Kouan to get here.
        try trainMember(&state, 0, 18);
        state.combat.progress.party.at(0).hp = state.combat.progress.party.at(0).max_hp;
        state.field_state.progress = state.combat.progress;
        try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "cleo");
        var story = state.field_state.progress.story.scenario.?;
        story.scenario[14] |= 16;
        story.recruit_flags[6] |= 1;
        state.setScenarioStory(story);
        state.field_state.enterRoom(state.package.roomIndex("vb5a1_room_0").?, .{ .x = 248, .y = 224 });
        state.enterEncounterRoom();
        try state.initializeRoomVisit();
        if (response == 1) {
            var stranded = try journey.Snapshot.capture(&state);
            stranded.story.scenario.?.scenario[19] |= 0x10;
            try stranded.apply(&state);
            try std.testing.expect(!scenarioBitSet(&state, 19, 0x10));
            var temp = std.testing.tmpDir(.{});
            defer temp.cleanup();
            try ReplayCheckpoint.toran.write(temp.dir, &state);
            var restored_members: [battle.Party.roster_capacity]battle.Member = undefined;
            var restored = try harness.newState(&restored_members);
            defer restored.deinitActiveModes();
            try ReplayCheckpoint.toran.read(temp.dir, &restored);
            try playToranBanquetThroughIntruder(&restored, response);
            continue;
        }
        try playToranBanquetThroughIntruder(&state, response);
    }
}

pub fn replayNewGameThroughCredits() !void {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();

    try expectPartyOrder(&state, &.{"hero"});

    // Opening palace -> Gregminster -> Mansion -> front door with full opening party [hero, gremio, pahn, cleo, ted].
    try walkTo(allocator, &state, null, 464, 632, &.{});
    try interactFacing(&state, .up, &.{0});
    try walkTo(allocator, &state, "vaa_room_1", 448, 208, &.{});
    try walkTo(allocator, &state, null, 256, 304, &.{});
    try walkTo(allocator, &state, null, 168, 304, &.{});
    try interactFacing(&state, .up, &.{});
    try walkTo(allocator, &state, "vaa_room_0", 240, 320, &.{});
    for (0..12) |_| {
        _ = try drainFieldEvent(&state, &.{});
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (std.mem.eql(u8, currentRoomName(&state), "va1_room_1") and state.field_event == null and scenarioBitSet(&state, 0, 32)) break;
    }
    try walkTo(allocator, &state, "va1_room_2", 136, 272, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try walkTo(allocator, &state, null, 80, 288, &.{0});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try walkTo(allocator, &state, null, 184, 96, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try walkTo(allocator, &state, "va1_room_1", 152, 280, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try walkTo(allocator, &state, null, 184, 368, &.{});
    try expectPartyOrder(&state, &.{ "hero", "gremio", "pahn", "cleo", "ted" });
    try std.testing.expect(scenarioBitSet(&state, 1, 64));

    // Return to Imperial Palace -> Kraze assigns Magician's Island mission (scenario[1]|=128) -> Futch flies to va4_room_0.
    try walkTo(allocator, &state, "va1_room_0", 176, 384, &.{});
    try walkTo(allocator, &state, "va1_room_17", 776, 0, &.{});
    try walkTo(allocator, &state, "vaa_room_0", 168, 0, &.{});
    try walkTo(allocator, &state, "vaa_room_1", 312, 96, &.{});
    try walkTo(allocator, &state, null, 168, 304, &.{});
    try interactFacing(&state, .up, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 1, 128));

    try walkTo(allocator, &state, "vaa_room_0", 280, 832, &.{});
    try std.testing.expectEqualStrings("vaa_room_0", currentRoomName(&state));
    try walkTo(allocator, &state, null, 1048, 216, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expectEqualStrings("va4_room_0", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 20, 16));

    // Traverse VA4 shore -> va4_room_3 (Golem boss) -> spiral tower -> va4_room_10.
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "va4_room_1", .x = 144, .y = 0 },
        .{ .want = "va4_room_12", .x = 224, .y = 0 },
        .{ .want = "va4_room_2", .x = 160, .y = 0 },
        .{ .want = "va4_room_3", .x = 184, .y = 48 },
    }, .played);
    try walkToScriptedBattle(allocator, &state, 160, 248, 160, 240, &.{}, "va4_golem");
    try finishBattleWithInput(&state, .free_will);
    _ = try drainFieldEvent(&state, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 2, 1));

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "va4_room_4", .x = 208, .y = 48 },
        .{ .want = "va4_room_5", .x = 208, .y = 48 },
        .{ .want = "va4_room_6", .x = 176, .y = 48 },
        .{ .want = "va4_room_7", .x = 216, .y = 40 },
        .{ .want = "va4_room_8", .x = 128, .y = 0 },
        .{ .want = "va4_room_9", .x = 128, .y = 0 },
        .{ .want = "va4_room_10", .x = 128, .y = 0 },
    }, .played);

    // Leknaat party split -> Astral Conclusions -> Luc rejoin -> Futch flight back to vaa_room_0.
    try walkTo(allocator, &state, null, 72, 184, &.{});
    try interactFacing(&state, .up, &.{});
    try expectPartyOrder(&state, &.{"hero"});
    try std.testing.expect(scenarioBitSet(&state, 2, 2));

    try walkTo(allocator, &state, "va4_room_11", 160, 0, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 2, 4));

    try walkTo(allocator, &state, "va4_room_10", 176, 736, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try expectPartyOrder(&state, &.{ "hero", "gremio", "pahn", "cleo", "ted" });
    try std.testing.expect(scenarioBitSet(&state, 37, 64));
    if (std.mem.eql(u8, currentRoomName(&state), "va4_room_10")) {
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
    }
    if (std.mem.eql(u8, currentRoomName(&state), "va4_room_0")) {
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
    }
    try std.testing.expectEqualStrings("vaa_room_0", currentRoomName(&state));

    // Report to Kraze in vaa_room_1 (e36..e41 unlock Rockland gate naturally) -> walk to Rockland -> Mt. Seifu (va7).
    try walkTo(allocator, &state, "vaa_room_1", 312, 96, &.{});
    try walkTo(allocator, &state, null, 168, 304, &.{});
    for (0..6) |_| try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 2, 64));
    try std.testing.expect(scenarioBitSet(&state, 3, 8));

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vaa_room_0", .x = 280, .y = 832 },
        .{ .want = "vaa_room_10", .x = 296, .y = 744 },
        .{ .want = "va1_room_0", .x = 144, .y = 232 },
    }, .played);
    try walkTo(allocator, &state, "va1_room_8", 1200, 584, &.{});
    try walkTo(allocator, &state, null, 184, 120, &.{});
    try interactService(&state, .up);
    try std.testing.expectEqual(.rune_service, state.menu.phase);
    while (state.menu.member != 3) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    const confirm: pause_menu.Input = .{ .field = .{ .action = true } };
    _ = try state.tickWithFieldEvents(confirm, .{});
    try std.testing.expectEqual(.rune_attach, state.menu.phase);
    for (state.combat.progress.party.items(), 0..) |member, owner| {
        const slot = for (member.inventory.slots, 0..) |item, index| {
            if (item != null and item.?.id == .fire_crystal) break index;
        } else continue;
        while (state.menu.member != owner) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        while (state.menu.slot != slot) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        break;
    }
    try std.testing.expect(state.combat.hasRune(3, "fire"));
    _ = try state.tickWithFieldEvents(confirm, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkTo(allocator, &state, "va1_room_0", 184, 240, &.{});
    try walkTo(allocator, &state, "va1_room_3", 576, 632, &.{});
    try walkTo(allocator, &state, null, 192, 256, &.{});
    try interactFacing(&state, .up, &.{0});
    for (0..60) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    for (state.combat.progress.party.items()) |member| try std.testing.expectEqual(member.max_hp, member.hp);
    try walkTo(allocator, &state, "va1_room_0", 176, 384, &.{});
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "world_a", .x = 720, .y = 872 },
        .{ .want = "va2_room_0", .x = 832, .y = 408 },
    }, .played);
    try walkTo(allocator, &state, "va2_room_3", 440, 168, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 3, 32));
    try walkTo(allocator, &state, "va2_room_0", 608, 496, &.{});
    try walkTo(allocator, &state, "world_a", 0, 624, &.{});

    try walkThroughEncounters(allocator, &state, "va7_room_0", 1024, 400, &.{}, .prepared);
    try walkThroughEncounters(allocator, &state, null, 224, 304, &.{}, .prepared);
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 3, 64));

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "va7_room_1", .x = 296, .y = 120 },
        .{ .want = "va7_room_2", .x = 64, .y = 272 },
        .{ .want = "va7_room_5", .x = 160, .y = 80 },
        .{ .want = "va7_room_6", .x = 160, .y = 0 },
        .{ .want = "va7_room_7", .x = 144, .y = 0 },
        .{ .want = "va7_room_8", .x = 160, .y = 160 },
        .{ .want = "va7_room_9", .x = 160, .y = 232 },
    }, .prepared);

    // Queen Ants -> Ted solo Soul Eater ambush (restores full 5-member order) -> Varkas & Sydonia -> exit to world_a.
    try restoreWithMedicine(&state, 1, false);
    try walkToScriptedBattle(allocator, &state, 336, 168, 336, 176, &.{}, "va7_r9_b0");
    try finishBattleWithInput(&state, .guard_second_round);
    _ = try drainFieldEvent(&state, &.{});
    try walkToScriptedBattle(allocator, &state, 248, 168, 248, 160, &.{0}, "va7_r9_b1");
    try expectPartyOrder(&state, &.{"ted"});
    try finishBattleWithInput(&state, .defend);
    _ = try drainFieldEvent(&state, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try expectPartyOrder(&state, &.{ "hero", "gremio", "pahn", "cleo", "ted" });
    try std.testing.expect(scenarioBitSet(&state, 3, 128));
    try restoreWithMedicine(&state, 3, false);

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "va7_room_10", .x = 256, .y = 0 },
        .{ .want = "va7_room_11", .x = 176, .y = 64 },
        .{ .want = "va7_room_12", .x = 96, .y = 488 },
        .{ .want = "va7_room_13", .x = 96, .y = 0 },
    }, .retreat);
    // Arrival at va7_room_13 (200, 320) lands directly inside va7_room_13_e01_ordinary (x=25, y=40 -> va7_r13_b0).
    if (state.mode == .field and state.field_event == null) _ = try state.tickWithFieldEvents(.{}, .{});
    if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    if (state.mode == .field) try walkToScriptedBattle(allocator, &state, 200, 312, 200, 320, &.{}, "va7_r13_b0");
    try std.testing.expectEqual(journey.Mode.battle, state.mode);
    try std.testing.expectEqualStrings("va7_r13_b0", state.combat.content.encounters[state.combat.encounter].id);
    try finishBattleWithInput(&state, .free_will);
    _ = try drainFieldEvent(&state, &.{});
    if (state.mode == .field and state.field_event == null) _ = try state.tickWithFieldEvents(.{}, .{});
    if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqual(journey.Mode.battle, state.mode);
    try std.testing.expectEqualStrings("va7_r13_b1", state.combat.content.encounters[state.combat.encounter].id);
    const money_before_summit = state.combat.progress.money;
    try finishBattleWithInput(&state, .summit);
    try std.testing.expectEqual(money_before_summit + 700, state.combat.progress.money);
    _ = try drainFieldEvent(&state, &.{});
    if (state.mode == .field and state.field_event == null) _ = try state.tickWithFieldEvents(.{}, .{});
    if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 4, 1));
    try std.testing.expectEqualStrings("va7_room_0", currentRoomName(&state));

    try walkThroughEncounters(allocator, &state, "world_a", 304, 488, &.{}, .retreat);
    try std.testing.expectEqualStrings("world_a", currentRoomName(&state));

    // Report back in Rockland, then return to the mansion with the completed mission.
    try walkThroughEncounters(allocator, &state, "va2_room_0", 832, 408, &.{}, .retreat);
    try walkTo(allocator, &state, "va2_room_3", 440, 168, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 4, 2));
    try std.testing.expectEqualStrings("va2_room_0", currentRoomName(&state));
    try walkTo(allocator, &state, "world_a", 0, 624, &.{});
    try walkThroughEncounters(allocator, &state, "va1_room_0", 584, 384, &.{}, .retreat);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try expectPartyOrder(&state, &.{ "hero", "gremio", "pahn", "cleo" });
    try walkTo(allocator, &state, "va1_room_1", 1040, 352, &.{});
    try walkTo(allocator, &state, "va1_room_2", 136, 272, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 4, 8));
    try walkTo(allocator, &state, "va1_room_1", 152, 280, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{0});
    try std.testing.expectEqualStrings("va1_room_16", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("va1_room_1", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 5, 4));

    // Approach Pahn from the north side of the occupied hallway.
    try walkTo(allocator, &state, null, 64, 184, &.{});
    try interactFacing(&state, .down, &.{ 0, 0 });
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo" });
    try std.testing.expectEqualStrings("soul_eater", (state.combat.rune(0) orelse return error.MissingSoulEater).id);

    // Leave the mansion and follow the inn escape to Lenankamp.
    try walkTo(allocator, &state, "va1_room_0", 176, 384, &.{1});
    try std.testing.expect(scenarioBitSet(&state, 5, 32 | 64));
    try walkTo(allocator, &state, "va1_room_3", 576, 632, &.{});
    if (std.mem.eql(u8, currentRoomName(&state), "va1_room_3")) {
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
    }
    try std.testing.expectEqualStrings("va1_room_5", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 5, 128));
    try walkTo(allocator, &state, null, 112, 96, &.{});
    try std.testing.expect(scenarioBitSet(&state, 6, 1));
    try walkTo(allocator, &state, "va1_room_4", 80, 104, &.{});
    try walkTo(allocator, &state, "va1_room_3", 336, 168, &.{});
    try walkTo(allocator, &state, "va1_room_0", 184, 328, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 6, 2));
    try walkTo(allocator, &state, null, 504, 200, &.{});
    try interactFacing(&state, .up, &.{1});
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor" });
    try walkTo(allocator, &state, "world_a", 720, 872, &.{0});
    try walkThroughEncounters(allocator, &state, "va3_room_0", 560, 640, &.{}, .retreat);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 6, 8 | 16));
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo" });

    // Enter the hideout and take the rescue assignment.
    try walkTo(allocator, &state, null, 360, 240, &.{});
    try stepToCoord(&state, .right);
    try stepToCoord(&state, .up);
    try std.testing.expectEqualStrings("va3_room_2", currentRoomName(&state));
    try walkTo(allocator, &state, null, 336, 240, &.{});
    try interactFacing(&state, .up, &.{ 0, 1 });
    try walkTo(allocator, &state, null, 448, 80, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expectEqualStrings("va3_room_1", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try walkTo(allocator, &state, null, 240, 288, &.{1});
    try walkTo(allocator, &state, null, 296, 80, &.{});
    try interactFacing(&state, .up, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 24, 32));
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor" });

    try walkTo(allocator, &state, "va3_room_2", 296, 48, &.{});
    try walkTo(allocator, &state, "va3_room_0", 248, 352, &.{});
    // Prepare the long-range weapon before fighting a rear-row captain.
    try walkTo(allocator, &state, "va3_room_6", 184, 224, &.{});
    try walkTo(allocator, &state, null, 184, 160, &.{});
    try interactService(&state, .up);
    try std.testing.expectEqual(.blacksmith, state.menu.phase);
    while (state.menu.member != 2) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    while (state.combat.characterAt(2).weapon_level < 4) {
        const price = try state.combat.sharpenPrice(2, state.menu.service_limit);
        if (state.combat.progress.money < price + 500) break;
        const level = state.combat.characterAt(2).weapon_level;
        _ = try state.tickWithFieldEvents(confirm, .{});
        _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        try std.testing.expectEqual(level + 1, state.combat.characterAt(2).weapon_level);
        _ = try state.tickWithFieldEvents(confirm, .{});
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkTo(allocator, &state, "va3_room_0", 184, 240, &.{});
    try walkTo(allocator, &state, "world_a", 608, 640, &.{});
    try walkThroughEncounters(allocator, &state, "va2_room_0", 832, 408, &.{}, .retreat);
    try walkTo(allocator, &state, null, 448, 176, &.{});
    try interactFacing(&state, .up, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 7, 2 | 4));
    try walkTo(allocator, &state, "va2_room_3", 440, 168, &.{});
    for ([_]field.Point{ .{ .x = 544, .y = 368 }, .{ .x = 408, .y = 208 } }) |trigger| {
        try prepareWithCarriedMedicine(&state, .medicine);
        try walkTo(allocator, &state, null, trigger.x, trigger.y, &.{});
        try std.testing.expectEqual(.battle, state.mode);
        try std.testing.expectEqualStrings("va2_rescue_pair", state.combat.content.encounters[state.combat.encounter].id);
        try finishBattleWithInput(&state, .travel);
        _ = try drainFieldEvent(&state, &.{});
    }
    try std.testing.expect(scenarioBitSet(&state, 46, 3));

    try walkTo(allocator, &state, "va2_room_0", 608, 496, &.{});
    try walkTo(allocator, &state, "va2_room_5", 544, 512, &.{});
    try walkTo(allocator, &state, null, 184, 240, &.{});
    try interactService(&state, .up);
    try std.testing.expectEqual(.medicine, state.menu.shopStock(state.field_state.item_rules.?)[0]);
    for (0..state.combat.partyCount()) |member| {
        try std.testing.expectEqual(.shop, state.menu.phase);
        const money = state.combat.progress.money;
        _ = try state.tickWithFieldEvents(confirm, .{});
        try std.testing.expectEqual(.buy_member, state.menu.phase);
        while (state.menu.member != member) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        try std.testing.expect(state.combat.progress.money < money);
        _ = try state.tickWithFieldEvents(confirm, .{});
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkTo(allocator, &state, "va2_room_0", 184, 368, &.{});
    try walkTo(allocator, &state, "va2_room_4", 288, 544, &.{});
    try walkTo(allocator, &state, null, 112, 272, &.{});
    try interactFacing(&state, .up, &.{0});
    for (0..60) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    for (state.combat.progress.party.items()) |member| try std.testing.expectEqual(member.max_hp, member.hp);
    try arrangeEarlyBattleParty(&state);
    try std.testing.expectEqual(.back, state.combat.partyRow(2));
    try walkTo(allocator, &state, "va2_room_0", 120, 368, &.{});
    try walkTo(allocator, &state, "va2_room_3", 440, 168, &.{});
    try std.testing.expectEqualStrings("va2_room_3", currentRoomName(&state));
    try walkTo(allocator, &state, null, 80, 232, &.{});
    try std.testing.expectEqual(.battle, state.mode);
    try std.testing.expectEqualStrings("va2_rescue_squad", state.combat.content.encounters[state.combat.encounter].id);
    try finishBattleWithInput(&state, .travel);
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 46, 7));
    try freeRocklandPrisoners(allocator, &state);
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor" });

    try walkTo(allocator, &state, "world_a", 608, 624, &.{});
    try enterLenankampHideout(allocator, &state);
    try walkTo(allocator, &state, null, 448, 80, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expectEqualStrings("va3_room_1", currentRoomName(&state));
    try walkTo(allocator, &state, null, 152, 288, &.{});
    try interactFacing(&state, .left, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 8, 1));
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor", "odessa" });
    try std.testing.expectEqualStrings("Blueprint", state.sharedItemNames()[0].?);

    try reachTigerwolfInnApproach(allocator, &state);
    try walkTo(allocator, &state, "va8_room_10", 136, 200, &.{0});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{1});
    try std.testing.expect(scenarioBitSet(&state, 8, 8));
    try walkTo(allocator, &state, null, 232, 176, &.{});
    try interactFacing(&state, .right, &.{});
    try std.testing.expect(scenarioBitSet(&state, 8, 16));
    try walkTo(allocator, &state, null, 304, 176, &.{});
    try interactFacing(&state, .left, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 8, 64));

    try exitTigerwolfNorth(allocator, &state);
    try walkThroughEncounters(allocator, &state, "va5_room_0", 256, 128, &.{}, .retreat);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 8, 128));
    try walkTo(allocator, &state, "va5_room_1", 304, 256, &.{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
    _ = try drainFieldEvent(&state, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 9, 1));
    try walkTo(allocator, &state, null, 96, 112, &.{});
    try interactFacing(&state, .up, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 9, 2));
    try walkTo(allocator, &state, null, 296, 280, &.{});
    try interactFacing(&state, .left, &.{ 0, 0 });
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 9, 8));
    try walkTo(allocator, &state, null, 232, 152, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 9, 16));
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor", "odessa" });

    try walkTo(allocator, &state, "va5_room_0", 104, 336, &.{});
    try arrangeEarlyBattleParty(&state);
    try walkTo(allocator, &state, "world_a", 232, 352, &.{});
    try returnTigerwolfSouth(allocator, &state);
    try stepToCoord(&state, .down);
    try enterLenankampHideout(allocator, &state);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 9, 32));
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor" });
    try walkTo(allocator, &state, null, 448, 80, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expectEqualStrings("va3_room_1", currentRoomName(&state));
    try walkThroughEncounters(allocator, &state, null, 184, 96, &.{}, .prepared);
    try walkThroughEncounters(allocator, &state, null, 240, 272, &.{}, .prepared);
    try std.testing.expect(scenarioBitSet(&state, 47, 3));
    try walkTo(allocator, &state, null, 320, 392, &.{});
    try walkThroughEncounters(allocator, &state, null, 272, 520, &.{}, .prepared);
    try std.testing.expect(scenarioBitSet(&state, 10, 1));
    try walkTo(allocator, &state, null, 80, 512, &.{1});
    try std.testing.expect(scenarioBitSet(&state, 10, 2));
    try std.testing.expectEqual(@as(u8, 2), state.combat.progress.story.scenario.?.soul_eater_spell_slots);
    try std.testing.expectEqualStrings("Earrings", state.sharedItemNames()[0].?);
    try std.testing.expect(state.field_state.progress.story.scenario.?.recruit_flags[17] & 1 == 0);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 10, 4));
    try walkTo(allocator, &state, "va3_room_0", 248, 352, &.{});
    try walkTo(allocator, &state, "world_a", 376, 736, &.{});
    try walkThroughEncounters(allocator, &state, "va6_room_1", 480, 888, &.{}, .retreat);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 10, 8));
    try walkTo(allocator, &state, "va6_room_0", 184, 232, &.{});
    try walkTo(allocator, &state, "va6_room_2", 248, 152, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{1});
    try walkTo(allocator, &state, "world_b", 24, 232, &.{});
    try std.testing.expectEqualStrings("world_b", currentRoomName(&state));

    errdefer dumpCampaignReplayState(&state);
    try walkThroughEncounters(allocator, &state, "vb1_room_0", 768, 160, &.{}, .retreat);
    try walkTo(allocator, &state, "vb1_room_4", 208, 560, &.{});
    try walkTo(allocator, &state, null, 200, 160, &.{});
    try interactFacing(&state, .up, &.{0});
    for (0..60) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    for (state.combat.progress.party.items()) |member| {
        try std.testing.expectEqual(member.max_hp, member.hp);
        try std.testing.expectEqual(member.max_rune_charges, member.rune_charges);
    }
    try walkTo(allocator, &state, "vb1_room_0", 248, 240, &.{});
    try walkTo(allocator, &state, "vb1_room_5", 392, 144, &.{});
    try talkToResident(allocator, &state, 5);
    try std.testing.expect(scenarioBitSet(&state, 20, 8));
    try walkTo(allocator, &state, "vb1_room_0", 208, 448, &.{});
    try walkTo(allocator, &state, null, 336, 320, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 10, 32));
    try walkTo(allocator, &state, "vb1_room_5", 392, 144, &.{});
    try walkTo(allocator, &state, null, 104, 160, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 10, 64));
    try walkTo(allocator, &state, "vb1_room_0", 208, 448, &.{});
    try walkTo(allocator, &state, null, 392, 256, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 10, 128));
    try walkTo(allocator, &state, "vb1_room_5", 392, 152, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = drainFieldEvent(&state, &.{ 0, 0 }) catch |err| {
        std.debug.print("School scene failed: {s}\n", .{@errorName(err)});
        return err;
    };
    try std.testing.expectEqual(.battle, state.mode);
    try std.testing.expectEqualStrings("vb1_school", state.combat.content.encounters[state.combat.encounter].id);
    try finishBattleWithInput(&state, .travel);
    _ = try drainFieldEvent(&state, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 11, 3));
    try walkTo(allocator, &state, null, 104, 160, &.{});
    try interactFacing(&state, .up, &.{ 0, 1 });
    try std.testing.expect(scenarioBitSet(&state, 11, 12));
    try std.testing.expect(state.combat.progress.story.scenario.?.recruit_flags[27] != 0);

    try walkTo(allocator, &state, "vb1_room_0", 208, 448, &.{});
    try walkTo(allocator, &state, "world_b", 256, 616, &.{});
    try walkThroughEncounters(allocator, &state, "vb2_room_0", 648, 328, &.{}, .retreat);
    try walkTo(allocator, &state, "vb2_room_5", 472, 368, &.{});
    try walkTo(allocator, &state, null, 112, 96, &.{});
    try interactFacing(&state, .up, &.{});
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor", "camille" });
    try walkTo(allocator, &state, "vb2_room_6", 120, 176, &.{});
    try walkTo(allocator, &state, null, 152, 144, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 11, 32));
    for (0..3) |attempt| {
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
        try std.testing.expect(scenarioBitSet(&state, 12, 2));
        if (attempt == 0) {
            _ = try state.tickWithFieldEvents(.{}, .{});
            _ = try drainFieldEvent(&state, &.{0});
        } else {
            try walkTo(allocator, &state, null, 152, 144, &.{});
            try interactFacing(&state, .up, &.{0});
        }
        try std.testing.expect(scenarioBitSet(&state, 11, 128));
        // The dice owner takes over when the room transition settles.
        for (0..300) |_| {
            if (std.mem.eql(u8, currentRoomName(&state), "vb2_room_8")) break;
            _ = try state.tickWithFieldEvents(.{}, .{});
        }
        try std.testing.expectEqualStrings("vb2_room_8", currentRoomName(&state));
        const wager = try playFixedDiceWithInput(&state);
        try std.testing.expectEqualStrings("vb2_room_6", currentRoomName(&state));
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
        if (wager.won) break;
    } else return error.KakuWagerLost;
    try std.testing.expect(scenarioBitSet(&state, 12, 1));
    try std.testing.expect(scenarioBitSet(&state, 11, 64));
    try walkTo(allocator, &state, "vb2_room_5", 232, 64, &.{});
    try walkTo(allocator, &state, "vb2_room_0", 184, 240, &.{});
    try talkToResident(allocator, &state, 21);
    try std.testing.expectEqualStrings("world_j", currentRoomName(&state));
    try std.testing.expect(state.auto_travel != null);
    for (0..400) |_| {
        if (state.auto_travel == null) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expectEqualStrings("vb5i0_room_0", currentRoomName(&state));
    try std.testing.expectEqual(@as(u8, 0), state.combat.progress.story.scenario.?.world_mode);
    _ = state.tickWithFieldEvents(.{}, .{}) catch |err| {
        std.debug.print("Island entry failed: {s}\n", .{@errorName(err)});
        return err;
    };
    try std.testing.expectEqual(@as(i32, 128), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 344), state.field_state.y);
    for (0..3) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    const hidden_hero = (try state.scriptedFieldHero(.{ .x = 0, .y = 0 })).?;
    try std.testing.expect(hidden_hero.x > @as(f32, @floatFromInt(state.package.rooms[state.field_state.room].width)));
    _ = drainFieldEvent(&state, &.{}) catch |err| {
        std.debug.print("Island scene failed: {s}\n", .{@errorName(err)});
        return err;
    };
    try std.testing.expectEqualStrings("vb5_room_0", currentRoomName(&state));
    try std.testing.expectEqual(@as(?field.Point, null), state.field_state.scene_view.hero);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor", "camille", "tai_ho" });
    try std.testing.expect(state.combat.progress.story.scenario.?.recruit_flags[32] & 1 != 0);

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb5_room_9", .x = 600, .y = 112 },
        .{ .want = "vb5_room_10", .x = 584, .y = 360 },
        .{ .want = "vb5_room_11", .x = 432, .y = 48 },
        .{ .want = "vb5_room_12", .x = 216, .y = 56 },
        .{ .want = "vb5_room_13", .x = 360, .y = 80 },
        .{ .want = "vb5_room_14", .x = 416, .y = 360 },
        .{ .want = "vb5_room_15", .x = 280, .y = 56 },
        .{ .want = "vb5_room_16", .x = 8, .y = 120 },
        .{ .want = "vb5_room_17", .x = 272, .y = 40 },
        .{ .want = "vb5_room_18", .x = 216, .y = 56 },
        .{ .want = "vb5_room_19", .x = 360, .y = 120 },
        .{ .want = "vb7_room_4", .x = 416, .y = 360 },
        .{ .want = "vb7_room_2", .x = 184, .y = 56 },
        .{ .want = "vb7a_room_0", .x = 136, .y = 224 },
        .{ .want = "vb7a_room_2", .x = 344, .y = 56 },
        .{ .want = "vb5g_room_1", .x = 136, .y = 224 },
    }, .prepared);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqual(.battle, state.mode);
    try std.testing.expectEqualStrings("vb5g_dir_34a18_1", state.combat.content.encounters[state.combat.encounter].id);
    try finishBattleWithInput(&state, .travel);
    _ = try drainFieldEvent(&state, &.{});
    for (0..5) |_| {
        if (std.mem.eql(u8, currentRoomName(&state), "vb5a2_room_0")) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
    }
    try std.testing.expectEqualStrings("vb5a2_room_0", currentRoomName(&state));
    try std.testing.expect(scenarioBitSet(&state, 12, 64 | 128));
    try std.testing.expect(scenarioBitSet(&state, 38, 8));
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.castle_tier);
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.recruitment_tier);
    try expectPartyOrder(&state, &.{"hero"});
    for ([_][]const u8{ "gremio", "cleo", "viktor", "camille", "tai_ho", "yam_koo", "luc" }) |id| {
        const reserve = for (state.roster.reserves) |entry| {
            const owned = state.combat.reserveMember(entry orelse break null).owned;
            if (std.mem.eql(u8, owned.member.id, id)) break owned;
        } else null;
        const member = (reserve orelse return error.MissingFoundingReserve).member;
        try std.testing.expectEqual(member.max_hp, member.hp);
        try std.testing.expectEqual(member.max_rune_charges, member.rune_charges);
    }
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 35, 2));
    try expectPartyOrder(&state, &.{ "hero", "gremio" });

    try walkTo(allocator, &state, null, 544, 288, &.{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
    try finishHeadquartersPartySelection(&state, null, &.{ "gremio", "viktor", "cleo" });
    try std.testing.expect(scenarioBitSet(&state, 35, 4));
    try expectPartyOrder(&state, &.{ "hero", "gremio", "viktor", "cleo" });
    try walkTo(allocator, &state, null, 544, 288, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 44, 2));
    _ = try state.tickWithFieldEvents(.{}, .{});
    try finishHeadquartersPartySelection(&state, "luc", &.{ "gremio", "viktor", "cleo" });
    try std.testing.expect(!scenarioBitSet(&state, 44, 2));
    try expectPartyOrder(&state, &.{ "hero", "gremio", "viktor", "cleo", "luc" });

    try walkTo(allocator, &state, "vb5a2_room_3", 184, 56, &.{});
    try walkTo(allocator, &state, "vb5a1_room_0", 136, 224, &.{});
    try walkTo(allocator, &state, "vb5a1_room_7", 344, 56, &.{});
    try walkTo(allocator, &state, "vb5ag_room_1", 136, 224, &.{});
    try walkTo(allocator, &state, "vb5ag_room_0", 192, 616, &.{});
    try walkTo(allocator, &state, "world_j", 224, 344, &.{0});
    try std.testing.expect(state.boat_travel != null);
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.world_mode);
    for (0..320) |_| {
        if (state.field_state.x == 118 * 8) break;
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
    }
    try std.testing.expectEqual(@as(i32, 118 * 8), state.field_state.x);
    for (0..32) |_| {
        if (state.boat_travel == null) break;
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
    }
    try std.testing.expectEqualStrings("vb2_room_0", currentRoomName(&state));
    try std.testing.expect(state.boat_travel == null);
    try std.testing.expectEqual(@as(u8, 0), state.combat.progress.story.scenario.?.world_mode);

    try walkTo(allocator, &state, "world_b", 280, 48, &.{});
    try walkThroughEncounters(allocator, &state, "vb3_room_0", 592, 544, &.{}, .retreat);
    try walkTo(allocator, &state, null, 96, 392, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 13, 1));
    try walkTo(allocator, &state, "vb3_room_2", 368, 512, &.{});
    try walkTo(allocator, &state, null, 192, 160, &.{});
    try interactFacing(&state, .up, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 13, 4));
    try walkTo(allocator, &state, null, 248, 112, &.{});
    try interactFacing(&state, .up, &.{0});
    for (0..60) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    for (state.combat.progress.party.items()) |member| {
        try std.testing.expectEqual(member.max_hp, member.hp);
        try std.testing.expectEqual(member.max_rune_charges, member.rune_charges);
    }
    try walkTo(allocator, &state, "vb3_room_0", 248, 240, &.{});
    try walkTo(allocator, &state, null, 248, 344, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expectEqualStrings("vb3_room_11", currentRoomName(&state));
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb3_room_12", .x = 48, .y = 128 },
        .{ .want = "vb3_room_14", .x = 320, .y = 232 },
    }, .prepared);
    try walkThroughEncounters(allocator, &state, null, 112, 64, &.{}, .prepared);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .down } }, .{});
    try std.testing.expect(state.field_event != null);
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqual(@as(i32, 144), state.field_state.y);
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb3_room_13", .x = 184, .y = 240 },
        .{ .want = "vb3_room_17", .x = 200, .y = 264 },
    }, .prepared);
    try walkThroughEncounters(allocator, &state, null, 168, 224, &.{}, .prepared);
    try walkThroughEncounters(allocator, &state, null, 168, 152, &.{}, .prepared);
    try walkThroughEncounters(allocator, &state, null, 176, 152, &.{}, .prepared);
    try walkThroughEncounters(allocator, &state, null, 152, 120, &.{}, .prepared);
    try walkThroughEncounters(allocator, &state, null, 152, 64, &.{}, .prepared);
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb3_room_13", .x = 152, .y = 56 },
        .{ .want = "vb3_room_20", .x = 360, .y = 304 },
    }, .prepared);
    try walkThroughEncounters(allocator, &state, null, 168, 224, &.{}, .prepared);
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 13, 8));
    try std.testing.expect(scenarioBitSet(&state, 43, 64));
    try expectPartyOrder(&state, &.{ "hero", "gremio", "viktor", "cleo", "luc" });
    try walkThroughEncounters(allocator, &state, "vb3_room_28", 72, 296, &.{}, .prepared);
    try std.testing.expectEqualStrings("vb3_room_28", currentRoomName(&state));

    for (0..48) |_| {
        try walkThroughEncounters(allocator, &state, null, 168, 312, &.{}, .retreat);
        for (0..32) |_| {
            if (state.field_event != null) break;
            _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
        }
        try std.testing.expect(state.field_event != null);
        _ = try drainFieldEvent(&state, &.{});
        if (state.mode == .battle) {
            try std.testing.expectEqualStrings("vb3_wheel_monster", state.combat.content.encounters[state.combat.encounter].id);
            try finishBattleWithInput(&state, .travel);
            _ = try drainFieldEvent(&state, &.{});
        }
        const wheel = state.field_state.wheel_state orelse return error.MissingWheelState;
        if (wheel.clock.result == .passage) break;
    } else return error.NoWheelPassage;
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb3_room_29", .x = 168, .y = 40 },
        .{ .want = "vb3_room_30", .x = 152, .y = 40 },
    }, .retreat);
    try walkThroughEncounters(allocator, &state, null, 152, 136, &.{}, .retreat);
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 13, 16));
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb3_room_29", .x = 152, .y = 240 },
        .{ .want = "vb3_room_28", .x = 152, .y = 232 },
        .{ .want = "vb3_room_20", .x = 168, .y = 496 },
    }, .retreat);
    for (state.sharedItemNames()) |slot| {
        if (slot != null and std.mem.eql(u8, slot.?, "Kirinji")) break;
    } else return error.MissingKirinji;

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb3_room_13", .x = 600, .y = 232 },
        .{ .want = "vb3_room_17", .x = 280, .y = 112 },
        .{ .want = "vb3_room_13", .x = 24, .y = 224 },
        .{ .want = "vb3_room_14", .x = 72, .y = 216 },
    }, .retreat);
    try walkThroughEncounters(allocator, &state, null, 112, 144, &.{}, .retreat);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
    try std.testing.expect(state.field_event != null);
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqual(@as(i32, 64), state.field_state.y);
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb3_room_12", .x = 112, .y = 16 },
        .{ .want = "vb3_room_11", .x = 32, .y = 48 },
        .{ .want = "vb3_room_0", .x = 288, .y = 128 },
    }, .retreat);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("vb3_room_2", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{ 1, 1 });
    try std.testing.expect(scenarioBitSet(&state, 13, 32 | 64));
    for (state.sharedItemNames()) |slot| {
        try std.testing.expect(slot == null or !std.mem.eql(u8, slot.?, "Kirinji"));
    }
    try walkTo(allocator, &state, null, 248, 112, &.{});
    try interactFacing(&state, .up, &.{0});
    for (0..60) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    try walkTo(allocator, &state, "vb3_room_0", 248, 240, &.{});
    try walkTo(allocator, &state, null, 376, 232, &.{});
    try std.testing.expect(scenarioBitSet(&state, 13, 128));
    try walkTo(allocator, &state, "vb3_room_5", 400, 160, &.{});
    try walkToScriptedBattle(allocator, &state, 200, 128, 192, 128, &.{}, "vb3_dir_67da4_1");
    try expectPartyOrder(&state, &.{ "hero", "gremio", "viktor", "cleo", "luc", "lepant" });
    try finishBattleWithInput(&state, .travel);
    _ = try drainFieldEvent(&state, &.{});
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        // Enter the mansion again so its guard initializer reads the post-battle flag.
        .{ .want = "vb3_room_0", .x = 360, .y = 344 },
        .{ .want = "vb3_room_5", .x = 400, .y = 160 },
        .{ .want = "vb3_room_7", .x = 72, .y = 56 },
        .{ .want = "vb3_room_9", .x = 376, .y = 152 },
    }, .retreat);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqual(.battle, state.mode);
    try std.testing.expectEqualStrings("vb3_dir_67da4_1", state.combat.content.encounters[state.combat.encounter].id);
    try finishBattleWithInput(&state, .travel);
    _ = try drainFieldEvent(&state, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{1});
    try std.testing.expect(scenarioBitSet(&state, 14, 4 | 8));
    try expectPartyOrder(&state, &.{ "hero", "gremio", "viktor", "cleo", "luc" });
    try walkTo(allocator, &state, null, 208, 72, &.{});
    try interactFacing(&state, .up, &.{});
    try walkTo(allocator, &state, null, 216, 184, &.{});
    try interactFacing(&state, .up, &.{1});
    try std.testing.expect(scenarioBitSet(&state, 14, 16 | 32));
    for ([_]u8{ 0, 6, 12, 15, 30, 31 }) |id| {
        try std.testing.expect(state.combat.progress.story.scenario.?.recruit_flags[id] & 1 != 0);
    }
    try expectPartyOrder(&state, &.{ "hero", "gremio", "viktor", "cleo", "luc" });

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb3_room_7", .x = 216, .y = 240 },
        .{ .want = "vb3_room_5", .x = 72, .y = 104 },
        .{ .want = "vb3_room_0", .x = 360, .y = 344 },
        .{ .want = "world_b", .x = 232, .y = 608 },
        .{ .want = "vb2_room_0", .x = 648, .y = 336 },
    }, .retreat);
    try crossKakuToToran(allocator, &state, "vb5ag_room_0");
    try std.testing.expect(scenarioBitSet(&state, 14, 16 | 32));

    try walkTo(allocator, &state, "vb5ag_room_1", 128, 168, &.{});
    try walkTo(allocator, &state, "vb5ag_room_7", 328, 328, &.{});
    try walkTo(allocator, &state, "vb5a1_room_0", 248, 224, &.{});
    try ReplayCheckpoint.toran.capture(&state);
    try playToranBanquetThroughIntruder(&state, 0);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try expectPartyOrder(&state, &.{ "hero", "gremio" });

    try walkTo(allocator, &state, "vb5a2_room_3", 184, 56, &.{});
    try walkTo(allocator, &state, "vb5a1_room_0", 136, 224, &.{});
    try walkTo(allocator, &state, "vb5a1_room_7", 344, 56, &.{});
    try walkTo(allocator, &state, "vb5ag_room_1", 136, 224, &.{});
    try walkTo(allocator, &state, "vb5ag_room_0", 192, 616, &.{});
    try walkTo(allocator, &state, null, 128, 272, &.{});
    try std.testing.expectEqualStrings("vb5a2_room_0", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 15, 4 | 8));
    try expectPartyOrder(&state, &.{ "hero", "gremio", "kirkis" });

    try walkTo(allocator, &state, null, 544, 288, &.{});
    for ([_][]const u8{ "viktor", "cleo", "luc" }) |id| {
        try interactFacing(&state, .up, &.{});
        _ = try state.tickWithFieldEvents(.{}, .{});
        try finishHeadquartersPartySelection(&state, id, null);
    }
    try expectPartyOrder(&state, &.{ "hero", "gremio", "kirkis", "viktor", "cleo", "luc" });

    try crossToranToKaku(allocator, &state);
    try walkTo(allocator, &state, "world_b", 280, 48, &.{});
    try walkThroughEncounters(allocator, &state, "vb6_room_0", 768, 728, &.{}, .retreat);
    try walkTo(allocator, &state, "vb6_room_1", 488, 56, &.{});
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb6_room_2", .x = 488, .y = 208 },
        .{ .want = "vb6_room_3", .x = 360, .y = 32 },
    }, .retreat);
    try walkThroughEncounters(allocator, &state, null, 152, 48, &.{}, .retreat);
    try walkTo(allocator, &state, null, 160, 48, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 160, 4));
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb6_room_2", .x = 8, .y = 144 },
        .{ .want = "vb6_room_3", .x = 360, .y = 272 },
        .{ .want = "vb6_room_4", .x = 360, .y = 280 },
        .{ .want = "vb6_room_5", .x = 368, .y = 272 },
        .{ .want = "vb6_room_6", .x = 360, .y = 80 },
    }, .retreat);
    try std.testing.expectEqualStrings("vb6_room_6", currentRoomName(&state));
    for (0..3) |_| {
        if (scenarioBitSet(&state, 16, 1)) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
    }
    try std.testing.expect(scenarioBitSet(&state, 15, 32 | 64));
    try std.testing.expect(scenarioBitSet(&state, 16, 1));
    try walkTo(allocator, &state, "world_c", 360, 176, &.{});
    try std.testing.expectEqualStrings("world_c", currentRoomName(&state));

    try walkThroughEncounters(allocator, &state, "vc4_room_0", 624, 528, &.{}, .retreat);
    try std.testing.expectEqualStrings("world_c_point_3", state.field_state.worldEntry(state.package).?.id);
    try walkTo(allocator, &state, "vc4_room_1", 184, 144, &.{});
    try std.testing.expectEqualStrings("vc4_room_1", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 17, 32));
    try walkTo(allocator, &state, "vc4_room_9", 248, 104, &.{});
    try std.testing.expectEqualStrings("vc4_room_9", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 17, 64));
    try walkTo(allocator, &state, null, 184, 112, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expectEqualStrings("vc4_room_11", currentRoomName(&state));
    try std.testing.expect(scenarioBitSet(&state, 18, 1));
    try walkTo(allocator, &state, null, 96, 80, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 18, 2));
    try walkTo(allocator, &state, null, 232, 112, &.{});
    var audience_choice: usize = 0;
    try std.testing.expect(try walkStep(&state, .down, &.{0}, &audience_choice));
    try std.testing.expectEqual(@as(usize, 1), audience_choice);
    try std.testing.expectEqual(@as(i32, 160), state.field_state.y);
    try std.testing.expect(scenarioBitSet(&state, 18, 4));

    try walkTo(allocator, &state, "vc4_room_10", 184, 128, &.{});
    try walkTo(allocator, &state, "vc4_room_9", 200, 48, &.{});
    try walkTo(allocator, &state, "vc4_room_1", 184, 240, &.{});
    try walkTo(allocator, &state, "vc4_room_8", 120, 376, &.{});
    try walkTo(allocator, &state, null, 120, 104, &.{});
    try interactFacing(&state, .up, &.{0});
    for (state.combat.progress.party.items()) |member| try std.testing.expectEqual(member.max_hp, member.hp);
    try walkTo(allocator, &state, "vc4_room_1", 120, 240, &.{});
    try walkTo(allocator, &state, "vc4_room_0", 248, 464, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("world_c", currentRoomName(&state));
    try std.testing.expect(scenarioBitSet(&state, 16, 2));

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vc1_room_0", .x = 896, .y = 472 },
        .{ .want = "vc1_room_1", .x = 400, .y = 48 },
        .{ .want = "vc1_room_2", .x = 144, .y = 48 },
        .{ .want = "vc1_room_4", .x = 280, .y = 48 },
        .{ .want = "vc1_room_5", .x = 264, .y = 120 },
        .{ .want = "vc1_room_6", .x = 248, .y = 48 },
        .{ .want = "vc1_room_7", .x = 296, .y = 40 },
        .{ .want = "vc1_room_8", .x = 120, .y = 48 },
    }, .retreat);
    try walkThroughEncounters(allocator, &state, null, 208, 232, &.{}, .retreat);
    try std.testing.expect(scenarioBitSet(&state, 16, 4));
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vc1_room_9", .x = 248, .y = 48 },
        .{ .want = "vc1_room_10", .x = 352, .y = 104 },
        .{ .want = "world_c", .x = 184, .y = 48 },
    }, .retreat);
    try prepareWithCarriedMedicine(&state, .medicine);
    try walkThroughEncounters(allocator, &state, "vc2_room_0", 1104, 368, &.{}, .retreat);
    try std.testing.expectEqualStrings("vc2_room_0", currentRoomName(&state));
    try std.testing.expectEqualStrings("world_c_point_1", state.field_state.worldEntry(state.package).?.id);

    try walkTo(allocator, &state, "vc2_room_9", 528, 80, &.{});
    try walkTo(allocator, &state, null, 248, 152, &.{});
    try interactFacing(&state, .up, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 16, 8));
    try walkTo(allocator, &state, "vc2_room_0", 376, 232, &.{});
    try walkTo(allocator, &state, "vc2_room_6", 72, 544, &.{});
    try walkTo(allocator, &state, null, 224, 144, &.{});
    try interactFacing(&state, .right, &.{0});
    for (state.combat.progress.party.items()) |member| try std.testing.expectEqual(member.max_hp, member.hp);
    try walkTo(allocator, &state, "vc2_room_0", 184, 232, &.{});
    try walkTo(allocator, &state, null, 416, 464, &.{});
    try stepToCoord(&state, .up);
    try std.testing.expectEqualStrings("vc2_room_4", currentRoomName(&state));
    try walkTo(allocator, &state, null, 184, 136, &.{});
    try interactService(&state, .up);
    for (state.combat.progress.party.items(), 0..) |member, index| {
        for (0..2) |_| {
            if (member.inventory.count() == member.inventory.slots.len or state.combat.progress.money < 2500) break;
            try buyStockItem(&state, .mega_medicine, index);
        }
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkTo(allocator, &state, null, 184, 224, &.{});
    try stepToCoord(&state, .down);
    try std.testing.expectEqualStrings("vc2_room_0", currentRoomName(&state));
    try walkTo(allocator, &state, "world_c", 320, 744, &.{});
    try walkThroughEncounters(allocator, &state, "vc3_room_0", 1096, 272, &.{}, .prepared_retreat);
    try std.testing.expectEqualStrings("world_c_point_2", state.field_state.worldEntry(state.package).?.id);
    try walkTo(allocator, &state, null, 184, 88, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 16, 16));
    for (0..6) |_| {
        var level_sum: u32 = 0;
        var all_full = true;
        for (state.combat.progress.party.items(), 0..) |member, idx| {
            level_sum += state.combat.characterAt(idx).level;
            if (member.hp < member.max_hp) all_full = false;
        }
        if (level_sum >= @as(u32, @intCast(state.combat.partyCount())) * 25 and all_full) break;
        try walkThroughEncounters(allocator, &state, "vc3_room_1", 184, 96, &.{}, .prepared_retreat);
        var fights: usize = 0;
        var pace_step: usize = 0;
        while (fights < 3 and pace_step < 40) : (pace_step += 1) {
            var cur_sum: u32 = 0;
            var any_ko = false;
            for (state.combat.progress.party.items(), 0..) |member, idx| {
                cur_sum += state.combat.characterAt(idx).level;
                if (member.hp == 0) any_ko = true;
            }
            if (any_ko or cur_sum >= @as(u32, @intCast(state.combat.partyCount())) * 25) break;
            try prepareWithCarriedMedicine(&state, .mega_medicine);
            try prepareWithCarriedMedicine(&state, .medicine);
            const target_x: i32 = if ((pace_step & 1) == 0) 128 else 72;
            try walkTo(allocator, &state, null, target_x, 96, &.{});
            if (state.mode == .battle) {
                try finishBattleWithInput(&state, .travel);
                fights += 1;
            }
        }
        try walkThroughEncounters(allocator, &state, "vc3_room_0", 72, 48, &.{}, .prepared_retreat);
        try walkTo(allocator, &state, null, 184, 216, &.{});
        try stepToCoord(&state, .down);
        try std.testing.expectEqualStrings("world_c", currentRoomName(&state));
        try walkThroughEncounters(allocator, &state, "vc2_room_0", 1104, 368, &.{}, .prepared_retreat);
        try walkTo(allocator, &state, "vc2_room_6", 72, 544, &.{});
        try walkTo(allocator, &state, null, 224, 144, &.{});
        try interactFacing(&state, .right, &.{0});
        for (state.combat.progress.party.items()) |member| try std.testing.expectEqual(member.max_hp, member.hp);
        try walkTo(allocator, &state, "vc2_room_0", 184, 232, &.{});
        try walkTo(allocator, &state, "world_c", 320, 744, &.{});
        try walkThroughEncounters(allocator, &state, "vc3_room_0", 1096, 272, &.{}, .prepared_retreat);
    }
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vc3_room_1", .x = 184, .y = 96 },
        .{ .want = "vc3_room_2", .x = 248, .y = 160 },
        .{ .want = "vc3_room_3", .x = 104, .y = 96 },
        .{ .want = "vc3_room_4", .x = 248, .y = 168 },
        .{ .want = "vc3_room_5", .x = 184, .y = 224 },
    }, .prepared_retreat);
    try prepareWithCarriedMedicine(&state, .mega_medicine);

    const closed_barrier = state.field_state.room_scenery.?.instances[11];
    try std.testing.expect(closed_barrier.active());
    try walkThroughEncounters(allocator, &state, null, 72, 128, &.{}, .prepared_retreat);
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 20, 128));
    try std.testing.expect(!state.field_state.room_scenery.?.instances[11].active());
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(!scenarioBitSet(&state, 20, 128));
    try std.testing.expectEqualDeep(closed_barrier, state.field_state.room_scenery.?.instances[11]);
    try interactFacing(&state, .up, &.{});
    try walkThroughEncounters(allocator, &state, null, 296, 128, &.{}, .prepared_retreat);
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 20, 128));
    try std.testing.expect(scenarioBitSet(&state, 21, 2));
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vc3_room_6", .x = 88, .y = 624 },
        .{ .want = "vc3_room_7", .x = 184, .y = 144 },
        .{ .want = "vc3_room_8", .x = 232, .y = 160 },
        .{ .want = "vc3_room_9", .x = 104, .y = 96 },
        .{ .want = "vc3_room_10", .x = 184, .y = 64 },
        .{ .want = "vc3_room_11", .x = 568, .y = 64 },
        .{ .want = "vc3_room_12", .x = 184, .y = 96 },
        .{ .want = "vc3_room_13", .x = 232, .y = 160 },
        .{ .want = "vc3_room_14", .x = 104, .y = 96 },
        .{ .want = "vc3_room_15", .x = 184, .y = 224 },
    }, .prepared_retreat);
    try prepareWithCarriedMedicine(&state, .mega_medicine);

    for ([_]struct { x: i32, y: i32, direction: field.Direction, byte: usize, mask: u8 }{
        .{ .x = 152, .y = 136, .direction = .down, .byte = 21, .mask = 8 },
        .{ .x = 168, .y = 296, .direction = .right, .byte = 21, .mask = 32 },
        .{ .x = 296, .y = 232, .direction = .down, .byte = 21, .mask = 16 },
        .{ .x = 264, .y = 408, .direction = .down, .byte = 22, .mask = 1 },
    }) |conveyor| {
        try walkThroughEncounters(allocator, &state, null, conveyor.x, conveyor.y, &.{}, .prepared_retreat);
        for (0..2) |_| {
            if (scenarioBitSet(&state, conveyor.byte, conveyor.mask)) break;
            try prepareWithCarriedMedicine(&state, .mega_medicine);
            try stepToCoord(&state, conveyor.direction);
            if (state.mode == .battle) try finishBattleWithInput(&state, .retreat);
        }
        try std.testing.expect(scenarioBitSet(&state, conveyor.byte, conveyor.mask));
    }
    try walkThroughEncounters(allocator, &state, "vc3_room_16", 280, 624, &.{}, .prepared_retreat);
    try std.testing.expectEqualStrings("vc3_room_16", currentRoomName(&state));
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vc3_room_17", .x = 184, .y = 144 },
        .{ .want = "vc3_room_18", .x = 232, .y = 160 },
        .{ .want = "vc3_room_19", .x = 104, .y = 104 },
        .{ .want = "vc3_room_20", .x = 184, .y = 64 },
        .{ .want = "vc3_room_21", .x = 584, .y = 48 },
    }, .prepared_retreat);
    try std.testing.expect(state.field_state.room_scenery.?.instances[11].active());
    try walkThroughEncounters(allocator, &state, null, 248, 256, &.{}, .prepared_retreat);
    try interactFacing(&state, .up, &.{});

    // The second left press resets the partial attempt. The remaining steps follow the plaque.
    for ([_]struct { plate_x: i32, progress: u8 }{
        .{ .plate_x = 192, .progress = 1 },
        .{ .plate_x = 192, .progress = 0 },
        .{ .plate_x = 192, .progress = 1 },
        .{ .plate_x = 304, .progress = 3 },
        .{ .plate_x = 304, .progress = 7 },
        .{ .plate_x = 192, .progress = 15 },
        .{ .plate_x = 304, .progress = 31 },
        .{ .plate_x = 192, .progress = 63 },
        .{ .plate_x = 192, .progress = 127 },
        .{ .plate_x = 304, .progress = 255 },
    }) |press| {
        try walkThroughEncounters(allocator, &state, null, state.field_state.x, 176, &.{}, .prepared_retreat);
        try walkThroughEncounters(allocator, &state, null, press.plate_x, 176, &.{}, .prepared_retreat);
        try walkThroughEncounters(allocator, &state, null, press.plate_x, 160, &.{}, .prepared_retreat);
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
        try std.testing.expectEqual(press.progress, state.field_state.progress.story.scenario.?.scenario[23]);
        if (press.progress != 255) try std.testing.expect(state.field_state.room_scenery.?.instances[11].active());
    }
    _ = try state.tickWithFieldEvents(.{}, .{});
    if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 22, 4));
    try std.testing.expect(!state.field_state.room_scenery.?.instances[11].active());
    try walkThroughEncounters(allocator, &state, "vc3_room_22", 248, 80, &.{}, .prepared_retreat);
    try walkThroughEncounters(allocator, &state, "vc3_room_21", 248, 360, &.{}, .prepared_retreat);
    try std.testing.expect(scenarioBitSet(&state, 22, 4));
    try std.testing.expectEqual(@as(u16, 11), state.field_state.room_scenery.?.count);
    try prepareWithCarriedMedicine(&state, .mega_medicine);
    try walkThroughEncounters(allocator, &state, "vc3_room_22", 248, 80, &.{}, .prepared_retreat);
    try prepareWithCarriedMedicine(&state, .mega_medicine);
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vc3_room_23", .x = 248, .y = 48 },
        .{ .want = "vc3_room_26", .x = 184, .y = 96 },
        .{ .want = "vc3_room_29", .x = 312, .y = 400 },
    }, .prepared_retreat);
    try walkThroughEncounters(allocator, &state, null, 328, 216, &.{}, .prepared_retreat);
    try prepareWithCarriedMedicine(&state, .mega_medicine);
    const vault_boss = "vc3_dir_38650_1";
    for (0..8) |_| {
        try prepareWithCarriedMedicine(&state, .mega_medicine);
        try stepToCoord(&state, .up);
        if (state.mode != .battle) continue;
        if (std.mem.eql(u8, vault_boss, state.combat.content.encounters[state.combat.encounter].id)) break;
        try finishBattleWithInput(&state, .retreat);
    }
    try std.testing.expectEqual(journey.Mode.battle, state.mode);
    try std.testing.expectEqualStrings(vault_boss, state.combat.content.encounters[state.combat.encounter].id);
    try finishBattleWithInput(&state, .travel);
    try std.testing.expect(scenarioBitSet(&state, 35, 8));

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vc3_room_30", .x = 328, .y = 64 },
        .{ .want = "vc3_room_32", .x = 248, .y = 48 },
    }, .retreat);
    try walkThroughEncounters(allocator, &state, null, 184, 144, &.{}, .retreat);
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 16, 32));
    try std.testing.expect(for (state.shared_items) |slot| {
        if (slot) |item| if (std.mem.eql(u8, item, "running_water_root")) break true;
    } else false);

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vc3_room_30", .x = 184, .y = 240 },
        .{ .want = "vc3_room_29", .x = 248, .y = 360 },
        .{ .want = "vc3_room_26", .x = 104, .y = 328 },
        .{ .want = "vc3_room_23", .x = 104, .y = 64 },
        .{ .want = "vc3_room_22", .x = 184, .y = 224 },
        .{ .want = "vc3_room_21", .x = 248, .y = 360 },
        .{ .want = "vc3_room_20", .x = 248, .y = 360 },
        .{ .want = "vc3_room_19", .x = 56, .y = 488 },
        .{ .want = "vc3_room_18", .x = 184, .y = 152 },
        .{ .want = "vc3_room_17", .x = 264, .y = 152 },
        .{ .want = "vc3_room_16", .x = 72, .y = 48 },
        .{ .want = "vc3_room_15", .x = 184, .y = 64 },
    }, .retreat);

    for ([_]struct { x: i32, y: i32, direction: field.Direction, byte: usize, mask: u8 }{
        .{ .x = 184, .y = 552, .direction = .up, .byte = 22, .mask = 1 },
        .{ .x = 264, .y = 376, .direction = .up, .byte = 21, .mask = 16 },
        .{ .x = 280, .y = 216, .direction = .left, .byte = 21, .mask = 32 },
        .{ .x = 152, .y = 280, .direction = .up, .byte = 21, .mask = 8 },
    }) |conveyor| {
        try std.testing.expect(scenarioBitSet(&state, conveyor.byte, conveyor.mask));
        try walkThroughEncounters(allocator, &state, null, conveyor.x, conveyor.y, &.{}, .retreat);
        for (0..2) |_| {
            if (!scenarioBitSet(&state, conveyor.byte, conveyor.mask)) break;
            try stepToCoord(&state, conveyor.direction);
            if (state.mode == .battle) try finishBattleWithInput(&state, .retreat);
        }
        try std.testing.expect(!scenarioBitSet(&state, conveyor.byte, conveyor.mask));
    }

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vc3_room_14", .x = 152, .y = 64 },
        .{ .want = "vc3_room_13", .x = 184, .y = 104 },
        .{ .want = "vc3_room_12", .x = 264, .y = 152 },
        .{ .want = "vc3_room_11", .x = 72, .y = 48 },
        .{ .want = "vc3_room_10", .x = 184, .y = 224 },
        .{ .want = "vc3_room_9", .x = 120, .y = 496 },
        .{ .want = "vc3_room_8", .x = 184, .y = 152 },
        .{ .want = "vc3_room_7", .x = 264, .y = 152 },
        .{ .want = "vc3_room_6", .x = 72, .y = 48 },
        .{ .want = "vc3_room_5", .x = 184, .y = 64 },
        .{ .want = "vc3_room_4", .x = 264, .y = 64 },
        .{ .want = "vc3_room_3", .x = 184, .y = 104 },
        .{ .want = "vc3_room_2", .x = 72, .y = 48 },
        .{ .want = "vc3_room_1", .x = 264, .y = 152 },
        .{ .want = "vc3_room_0", .x = 72, .y = 48 },
    }, .retreat);
    try walkThroughEncounters(allocator, &state, null, 184, 224, &.{}, .retreat);
    try std.testing.expectEqualStrings("world_c_point_2", state.field_state.worldEntry(state.package).?.id);
    for (0..3) |_| {
        if (std.mem.eql(u8, currentRoomName(&state), "world_c")) break;
        try stepToCoord(&state, .down);
        if (state.mode == .battle) try finishBattleWithInput(&state, .retreat);
    }
    try std.testing.expectEqualStrings("world_c", currentRoomName(&state));

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vc2_room_0", .x = 1104, .y = 368 },
        .{ .want = "vc2_room_9", .x = 528, .y = 80 },
    }, .retreat);
    try walkTo(allocator, &state, null, 248, 152, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 16, 64));
    for (state.shared_items) |slot| if (slot) |item| {
        try std.testing.expect(!std.mem.eql(u8, item, "running_water_root"));
    };

    try walkTo(allocator, &state, "vc2_room_0", 376, 232, &.{});
    try walkTo(allocator, &state, "vc2_room_6", 72, 544, &.{});
    try walkTo(allocator, &state, null, 224, 144, &.{});
    try interactFacing(&state, .right, &.{0});
    for (state.combat.progress.party.items()) |member| try std.testing.expectEqual(member.max_hp, member.hp);
    try walkTo(allocator, &state, "vc2_room_0", 184, 232, &.{});
    // Prepare for the next duel while the party is already in the Dwarf Village.
    try walkTo(allocator, &state, "vc2_room_10", 80, 304, &.{});
    try walkTo(allocator, &state, null, 384, 160, &.{});
    try interactService(&state, .right);
    try std.testing.expectEqual(.shop, state.menu.phase);
    try sellExcessDropsAtShop(&state, 0, 5, false);
    const duel_gear = [_]struct { item: field.items.Id, slot: battle.systems.EquipmentSlot }{
        .{ .item = .leather_armor, .slot = .body },
        .{ .item = .half_helmet, .slot = .head },
        .{ .item = .fur_cape, .slot = .accessory_one },
    };
    const rules = state.field_state.item_rules.?;
    var sharpening_budget: u32 = 0;
    const upgrade_costs = state.combat.partyProfile(0).weapon.?.upgrade_costs;
    for (upgrade_costs[@min(state.combat.characterAt(0).weapon_level, 8)..8]) |price| sharpening_budget += price;
    for (duel_gear, 0..) |gear, index| {
        const price = rules.offerGood(gear.item).?.price;
        const money = state.combat.progress.money;
        const inventory = state.combat.progress.party.at(0).inventory;
        if (index != 0 and (money < price + sharpening_budget or inventory.count() == inventory.slots.len)) continue;
        try std.testing.expect(money >= price);
        try buyStockItem(&state, gear.item, 0);
    }
    const hero_inventory = state.combat.progress.party.at(0).inventory;
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try std.testing.expectEqual(.root, state.menu.phase);
    while (state.menu.selected != .equipment) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    for (duel_gear) |gear| {
        const index = for (hero_inventory.slots, 1..) |slot, item_index| {
            if (slot != null and slot.?.id == gear.item) break item_index;
        } else continue;
        while (state.menu.equipment_slot != gear.slot) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        for (0..index) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        try std.testing.expectEqual(state.combat.gearIndex(gear.item), state.combat.characterAt(0).loadout.get(gear.slot));
        _ = try state.tickWithFieldEvents(confirm, .{});
    }
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});

    try walkTo(allocator, &state, "vc2_room_0", 120, 232, &.{});
    try walkTo(allocator, &state, "vc2_room_4", 416, 456, &.{});
    try walkTo(allocator, &state, null, 184, 128, &.{});
    try interactService(&state, .up);
    try buyStockItem(&state, .mega_medicine, 1);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkTo(allocator, &state, "vc2_room_0", 184, 232, &.{});
    try walkTo(allocator, &state, "vc2_room_5", 480, 688, &.{});
    try walkTo(allocator, &state, null, 192, 96, &.{});
    try interactService(&state, .up);
    try std.testing.expectEqual(.blacksmith, state.menu.phase);
    while (state.combat.characterAt(0).weapon_level < state.menu.service_limit) {
        const price = try state.combat.sharpenPrice(0, state.menu.service_limit);
        if (state.combat.progress.money < price) break;
        const level = state.combat.characterAt(0).weapon_level;
        _ = try state.tickWithFieldEvents(confirm, .{});
        _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        try std.testing.expectEqual(level + 1, state.combat.characterAt(0).weapon_level);
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkTo(allocator, &state, "vc2_room_0", 184, 232, &.{});
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "world_c", .x = 320, .y = 744 },
        .{ .want = "vc1_room_10", .x = 1016, .y = 464 },
        .{ .want = "vc1_room_9", .x = 8, .y = 424 },
        .{ .want = "vc1_room_8", .x = 72, .y = 232 },
        .{ .want = "vc1_room_7", .x = 328, .y = 328 },
        .{ .want = "vc1_room_6", .x = 72, .y = 328 },
        .{ .want = "vc1_room_5", .x = 120, .y = 232 },
    }, .retreat);
    _ = try state.tickWithFieldEvents(.{}, .{});
    if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 17, 1));

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vc1_room_4", .x = 160, .y = 304 },
        .{ .want = "vc1_room_2", .x = 424, .y = 360 },
        .{ .want = "vc1_room_1", .x = 152, .y = 360 },
        .{ .want = "vc1_room_0", .x = 160, .y = 360 },
        .{ .want = "world_c", .x = 96, .y = 360 },
        .{ .want = "vc5_room_0", .x = 624, .y = 528 },
    }, .retreat);
    try std.testing.expectEqualStrings("world_c_point_4", state.field_state.worldEntry(state.package).?.id);
    _ = try state.tickWithFieldEvents(.{}, .{});
    if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 17, 2));

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "world_c", .x = 184, .y = 328 },
        .{ .want = "vb6_room_6", .x = 552, .y = 360 },
    }, .retreat);
    try std.testing.expectEqualStrings("world_c_point_6", state.field_state.worldEntry(state.package).?.id);
    for (0..8) |_| {
        if (state.mode != .field) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (state.field_event) |event| {
            const instance = event.session.instance orelse continue;
            const choices: []const u8 = if (std.mem.eql(u8, instance.program_id, "vb6_room_6_e10_ordinary")) &.{0} else &.{};
            _ = try drainFieldEvent(&state, choices);
        }
    }
    try std.testing.expect(scenarioBitSet(&state, 17, 4 | 8 | 16));
    const recruits = state.field_state.progress.story.scenario.?.recruit_flags;
    try std.testing.expect(recruits[14] & 1 != 0 and recruits[21] & 1 != 0);
    try finishCampaignWar(&state, "pannu_yakuta", .side0_victory);
    try std.testing.expectEqualStrings("vb6_room_6", currentRoomName(&state));
    try prepareWithCarriedMedicine(&state, .medicine);

    try walkTo(allocator, &state, "world_c", 360, 216, &.{});
    try walkThroughEncounters(allocator, &state, null, 808, 688, &.{}, .prepared);
    try restoreWithOwnedMedicine(&state, 1, .mega_medicine, false, 0);
    try std.testing.expectEqual(state.combat.progress.party.at(0).max_hp, state.combat.progress.party.at(0).hp);
    try walkThroughEncounters(allocator, &state, "vc6_room_0", 808, 696, &.{}, .retreat);
    try std.testing.expectEqualStrings("world_c_point_5", state.field_state.worldEntry(state.package).?.id);
    for (0..8) |_| {
        if (state.mode != .field) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    }
    try std.testing.expect(scenarioBitSet(&state, 18, 8 | 16 | 32 | 64));
    try std.testing.expectEqualStrings("vc6_room_14", currentRoomName(&state));
    try std.testing.expectEqual(journey.Mode.duel, state.mode);
    try std.testing.expectEqualStrings("shu_kwanda", state.active_duel.?.state.duel.id);
    try std.testing.expectEqual(@as(i32, 280), state.active_duel.?.state.fighters[1].hp);

    var won_kwanda = false;
    for (0..20000) |_| {
        if (state.active_duel == null) break;
        const duel = &state.active_duel.?.state;
        switch (duel.phase) {
            .choosing => {
                const hero, const foe = duel.fighters;
                const outgoing = @max(1, @as(i32, hero.attack) - foe.defense);
                const incoming = @max(1, @as(i32, foe.attack) - hero.defense);
                const counter: @TypeOf(duel.selected) = switch (try visibleDuelCommand(duel)) {
                    .attack => blk: {
                        if (foe.hp <= outgoing and hero.hp > incoming) break :blk .attack;
                        const desperate_damage = @min(2 * outgoing, @divTrunc(foe.hp, 4));
                        if (hero.hp > 3 * incoming and desperate_damage >= incoming) break :blk .desperate_attack;
                        break :blk .defend;
                    },
                    .defend => .attack,
                    .desperate_attack => if (foe.hp <= outgoing) .attack else .defend,
                };
                _ = try state.tickWithFieldEvents(.{}, .{
                    .up = duel.selected != counter and counter == .desperate_attack,
                    .down = duel.selected != counter and counter == .defend,
                    .confirm = duel.selected == counter,
                });
            },
            .finished => {
                if (duel.outcome != .victory) std.debug.print("Kwanda duel ended in round {d}: hero HP {d}/{d}, attack {d}, defense {d}, weapon level {d}, foe HP {d}\n", .{
                    duel.round, duel.fighters[0].hp, duel.fighters[0].maximum_hp, duel.fighters[0].attack, duel.fighters[0].defense, state.combat.characterAt(0).weapon_level, duel.fighters[1].hp,
                });
                try std.testing.expectEqual(.victory, duel.outcome.?);
                won_kwanda = true;
                _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
            },
            else => _ = try state.tickWithFieldEvents(.{}, .{}),
        }
    }
    try std.testing.expect(won_kwanda);
    try std.testing.expectEqual(journey.Mode.field, state.mode);
    try std.testing.expect(state.active_duel == null and state.scripted_battle == null);
    for (0..3) |_| {
        if (scenarioBitSet(&state, 19, 4)) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    }
    try std.testing.expect(scenarioBitSet(&state, 19, 2 | 4));

    try walkTo(allocator, &state, null, 72, 208, &.{});
    try interactFacing(&state, .down, &.{1});
    try std.testing.expectEqualStrings("vc6_room_0", currentRoomName(&state));
    try std.testing.expect(scenarioBitSet(&state, 19, 8));
    try std.testing.expect(!scenarioBitSet(&state, 33, 2));
    _ = try state.tickWithFieldEvents(.{}, .{});
    if (state.field_event != null) _ = try drainFieldEvent(&state, &.{1});
    try std.testing.expect(scenarioBitSet(&state, 19, 1));
    const after_duel = state.field_state.progress.story.scenario.?.recruit_flags;
    for ([_]usize{ 25, 9, 75 }) |member| try std.testing.expect(after_duel[member] & 1 != 0);
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "world_c", .x = 248, .y = 488 },
        .{ .want = "vb6_room_6", .x = 552, .y = 360 },
    }, .retreat);
    try walkTo(allocator, &state, "vb6_room_12", 304, 152, &.{});
    try walkTo(allocator, &state, null, 208, 184, &.{});
    try interactFacing(&state, .right, &.{0});
    try std.testing.expectEqual(state.combat.progress.party.at(0).max_hp, state.combat.progress.party.at(0).hp);
    try walkTo(allocator, &state, "vb6_room_6", 184, 240, &.{});
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb6_room_5", .x = 8, .y = 216 },
        .{ .want = "vb6_room_4", .x = 8, .y = 160 },
        .{ .want = "vb6_room_3", .x = 8, .y = 288 },
        .{ .want = "vb6_room_2", .x = 8, .y = 304 },
        .{ .want = "vb6_room_3", .x = 360, .y = 176 },
        .{ .want = "vb6_room_2", .x = 8, .y = 48 },
        .{ .want = "vb6_room_1", .x = 8, .y = 224 },
        .{ .want = "vb6_room_0", .x = 8, .y = 280 },
        .{ .want = "world_b", .x = 288, .y = 360 },
        .{ .want = "vb2_room_0", .x = 648, .y = 328 },
    }, .retreat);
    try crossKakuToToran(allocator, &state, null);
    const garan_dock = currentRoomName(&state);
    const expanded_garan = std.mem.eql(u8, garan_dock, "vb5bg_room_0");
    if (expanded_garan) {
        try walkTo(allocator, &state, "vb5b4_room_3", 128, 168, &.{});
        try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
            .{ .want = "vb5b4_room_1", .x = 360, .y = 272 },
            .{ .want = "vb5b4_room_0", .x = 360, .y = 128 },
            .{ .want = "vb5b4_room_2", .x = 216, .y = 56 },
            .{ .want = "vb5b3_room_0", .x = 136, .y = 224 },
        }, .retreat);
    } else try walkTo(allocator, &state, "vb5a2_room_0", 128, 168, &.{});
    try std.testing.expect(scenarioBitSet(&state, 230, 2));
    try walkTo(allocator, &state, null, if (expanded_garan) 480 else 424, if (expanded_garan) 264 else 224, &.{1});
    try std.testing.expect(scenarioBitSet(&state, 230, 4));
    try crossToranToKaku(allocator, &state);
    try walkTo(allocator, &state, "vb2_room_2", 96, 336, &.{});
    try walkTo(allocator, &state, null, 264, 144, &.{});
    try interactFacing(&state, .up, &.{1});
    try std.testing.expect(scenarioBitSet(&state, 230, 2 | 4 | 8));
    try std.testing.expect(state.field_state.progress.story.scenario.?.recruit_flags[17] & 1 != 0);

    try walkTo(allocator, &state, "vb2_room_0", 184, 240, &.{});
    try crossKakuToToran(allocator, &state, null);
    const expanded_assembly = std.mem.eql(u8, currentRoomName(&state), "vb5bg_room_0");
    try walkFromToranDockToCouncil(allocator, &state);
    if (expanded_assembly) {
        try walkTo(allocator, &state, null, 480, 160, &.{});
        try interactFacing(&state, .up, &.{});
        for (0..3) |_| {
            if (state.mode != .field) break;
            _ = try state.tickWithFieldEvents(.{}, .{});
            const owner = state.field_event orelse continue;
            const program = owner.session.instance.?.program_id;
            _ = try drainFieldEvent(&state, if (std.mem.eql(u8, program, "vb5b3_room_0_e22_ordinary")) &.{0} else &.{});
        }
    } else {
        try walkTo(allocator, &state, null, 432, 160, &.{});
        try interactFacing(&state, .up, &.{1});
        try std.testing.expect(scenarioBitSet(&state, 230, 16));
        try std.testing.expectEqual(journey.Mode.field, state.mode);
        try walkTo(allocator, &state, null, 464, 160, &.{});
        try interactFacing(&state, .up, &.{0});
    }
    try finishCampaignWar(&state, "garan", .side0_victory);
    try std.testing.expect(scenarioBitSet(&state, 230, 2 | 4 | 8 | 16 | 32));
    try std.testing.expectEqualStrings(if (expanded_assembly) "vb5b3_room_0" else "vb5a2_room_0", currentRoomName(&state));

    try crossToranToKaku(allocator, &state);
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "world_b", .x = 280, .y = 48 },
        .{ .want = "vb4_room_0", .x = 256, .y = 568 },
    }, .retreat);
    try walkTo(allocator, &state, null, 400, 144, &.{});
    try finishCampaignWar(&state, "scarleticia_pollen", .scripted_completion);
    try std.testing.expect(scenarioBitSet(&state, 198, 1 | 4));
    try std.testing.expectEqualStrings("vb4_room_0", currentRoomName(&state));

    try expectPartyOrder(&state, &.{ "hero", "gremio", "kirkis", "viktor", "cleo", "luc" });
    const luc = state.combat.ownedMember(5);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    var scouting_roster: journey.party_selection.View = .{};
    const roster = try scouting_roster.read(&state);
    try std.testing.expect(roster.reserve_slot);
    for ([_][]const u8{ "gremio", "viktor" }) |id| {
        for (roster.forced) |forced| {
            if (std.mem.eql(u8, forced, id)) break;
        } else return error.MissingRequiredScout;
    }
    try std.testing.expect(!scenarioBitSet(&state, 198, 2));
    try makeRoomForRecruit(&state, "luc");
    try expectPartyOrder(&state, &.{ "hero", "gremio", "kirkis", "viktor", "cleo", "flik" });
    for (state.roster.reserves) |reserve| {
        const member = state.combat.reserveMember(reserve orelse continue).owned;
        if (std.mem.eql(u8, member.member.id, "luc")) {
            try std.testing.expectEqualDeep(luc, member);
            break;
        }
    } else return error.MissingScoutReserveMember;
    try std.testing.expect(scenarioBitSet(&state, 198, 1 | 2 | 4 | 8));

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "world_d", .x = 128, .y = 328 },
        .{ .want = "vd3_room_0", .x = 976, .y = 640 },
    }, .retreat);
    try std.testing.expectEqualStrings("world_d_point_2", state.field_state.worldEntry(state.package).?.id);
    try walkTo(allocator, &state, null, 472, 544, &.{});
    var ferry_choice: usize = 0;
    _ = try walkStep(&state, .right, &.{0}, &ferry_choice);
    try std.testing.expectEqual(@as(usize, 1), ferry_choice);
    try std.testing.expectEqualStrings("world_k", currentRoomName(&state));
    try std.testing.expect(scenarioBitSet(&state, 193, 32));
    try std.testing.expectEqual(@as(u8, 1), state.field_state.progress.story.scenario.?.world_mode);
    const afloat = try journey.Snapshot.capture(state);
    var legacy_departure = afloat;
    legacy_departure.story.scenario.?.world_mode = 0;
    try legacy_departure.validate(state);
    try afloat.apply(&state);

    try walkTo(allocator, &state, null, 544, 720, &.{});
    try stepToCoord(&state, .left);
    try std.testing.expectEqual(@as(i32, 544), state.field_state.x);
    try std.testing.expectEqual(.boat_rapids, std.meta.activeTag(state.field_state.dialogue.?.source));
    try std.testing.expect(scenarioBitSet(&state, 193, 64));
    const river = state.package.rooms[state.field_state.room];
    var upgraded = state.field_state.progress.story.scenario.?;
    try upgraded.apply(river.boat_rapids.?.requires);
    try std.testing.expectEqual(.open, river.boatPassage(536, 720, &upgraded));
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expect(state.field_state.dialogue == null);
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{.{ .want = "vd3_room_0", .x = 744, .y = 184 }}, .retreat);
    try std.testing.expectEqualStrings("world_k_point_2", state.field_state.worldEntry(state.package).?.id);
    try std.testing.expectEqual(@as(u8, 0), state.field_state.progress.story.scenario.?.world_mode);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 193, 16));

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "world_d", .x = 312, .y = 48 },
        .{ .want = "vd2_room_0", .x = 968, .y = 448 },
        .{ .want = "vd2_room_1", .x = 304, .y = 112 },
    }, .retreat);
    try std.testing.expectEqualStrings("Teien", state.package.rooms[state.field_state.room].title);
    try walkTo(allocator, &state, null, 184, 120, &.{});
    try interactFacing(&state, .up, &.{1});
    try makeRoomForRecruit(&state, "cleo");
    try expectPartyOrder(&state, &.{ "hero", "gremio", "kirkis", "viktor", "flik", "gen" });
    try std.testing.expect(scenarioBitSet(&state, 192, 4));

    try walkTo(allocator, &state, "vd2_room_0", 184, 232, &.{});
    try walkTo(allocator, &state, "vd2_room_2", 432, 104, &.{});
    try walkTo(allocator, &state, null, 184, 152, &.{});
    try interactFacing(&state, .up, &.{});
    try makeRoomForRecruit(&state, "kirkis");
    try expectPartyOrder(&state, &.{ "hero", "gremio", "viktor", "flik", "gen", "kamandol" });
    try std.testing.expect(scenarioBitSet(&state, 192, 4 | 8 | 16 | 32));

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vd2_room_0", .x = 184, .y = 232 },
        .{ .want = "world_d", .x = 16, .y = 320 },
        .{ .want = "vd3_room_0", .x = 976, .y = 640 },
    }, .retreat);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("vd3_room_4", currentRoomName(&state));
    try expectPartyOrder(&state, &.{ "hero", "gremio", "viktor", "flik" });

    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expect(scenarioBitSet(&state, 193, 1 | 2));
    try walkTo(allocator, &state, "vd3_room_3", 288, 72, &.{});
    try walkTo(allocator, &state, "vd3_room_0", 184, 208, &.{});
    try walkTo(allocator, &state, null, 480, 544, &.{});
    try std.testing.expect(scenarioBitSet(&state, 193, 4));
    ferry_choice = 0;
    _ = try walkStep(&state, .right, &.{0}, &ferry_choice);
    try std.testing.expectEqual(@as(usize, 1), ferry_choice);
    try std.testing.expectEqualStrings("world_k", currentRoomName(&state));
    try walkTo(allocator, &state, "vd4_room_0", 488, 728, &.{});
    try std.testing.expectEqualStrings("vd4_room_0", currentRoomName(&state));
    try std.testing.expectEqualStrings("world_k_point_1", state.field_state.worldEntry(state.package).?.id);
    try std.testing.expectEqual(@as(u8, 0), state.field_state.progress.story.scenario.?.world_mode);
    try std.testing.expect(scenarioBitSet(&state, 193, 8));

    try std.testing.expectEqualStrings("Liukan's Hermitage", state.package.rooms[state.field_state.room].title);
    try walkTo(allocator, &state, null, 184, 152, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 194, 1));
    try expectPartyOrder(&state, &.{ "hero", "gremio", "viktor", "flik" });

    try walkTo(allocator, &state, null, 232, 480, &.{});
    ferry_choice = 0;
    _ = try walkStep(&state, .right, &.{0}, &ferry_choice);
    try std.testing.expectEqual(@as(usize, 1), ferry_choice);
    try std.testing.expectEqualStrings("world_k", currentRoomName(&state));
    try std.testing.expectEqual(@as(u8, 1), state.field_state.progress.story.scenario.?.world_mode);
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vd3_room_0", .x = 744, .y = 184 },
        .{ .want = "world_d", .x = 312, .y = 48 },
    }, .retreat);
    try crossRegionDToToran(allocator, &state);
    try std.testing.expect(scenarioBitSet(&state, 194, 1));
    try walkFromToranDockToCouncil(allocator, &state);
    const expanded_rescue = std.mem.eql(u8, currentRoomName(&state), "vb5b3_room_0");
    try receivePrisonPapers(&state, .letter);

    try walkTo(allocator, &state, null, if (expanded_rescue) 464 else 544, if (expanded_rescue) 160 else 288, &.{});
    for ([_][]const u8{ "kirkis", "cleo" }) |id| {
        try interactFacing(&state, .up, &.{});
        _ = try state.tickWithFieldEvents(.{}, .{});
        try finishHeadquartersPartySelection(&state, id, null);
    }
    const prison_party: []const []const u8 = &.{ "hero", "gremio", "viktor", "flik", "kirkis", "cleo" };
    try expectPartyOrder(&state, prison_party);
    try crossToranToRegionD(allocator, &state);
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vd1_room_0", .x = 608, .y = 400 },
        .{ .want = "vd1_room_1", .x = 632, .y = 272 },
    }, .retreat);
    try std.testing.expectEqualStrings("Antei", state.package.rooms[state.field_state.room].title);
    try walkTo(allocator, &state, null, 184, 112, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(!carriesSharedItem(&state, "mathiu_s_letter__source_90"));
    try std.testing.expect(state.combat.progress.story.scenario.?.recruit_flags[45] & 1 != 0);
    try expectPartyOrder(&state, prison_party);
    for (state.roster.reserves) |reserve| {
        const member = state.combat.reserveMember(reserve orelse continue).owned;
        if (std.mem.eql(u8, member.member.id, "kimberly")) {
            try std.testing.expectEqual(17, member.level);
            break;
        }
    } else return error.MissingKimberlyReserve;
    try walkTo(allocator, &state, "vd1_room_0", 184, 232, &.{});
    try walkTo(allocator, &state, "vd1_room_5", 520, 160, &.{});
    try walkTo(allocator, &state, null, 184, 152, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(state.combat.progress.story.scenario.?.recruit_flags[34] & 1 != 0);
    try std.testing.expect(scenarioBitSet(&state, 195, 4 | 8));

    try walkTo(allocator, &state, "vd1_room_0", 184, 232, &.{});
    try walkTo(allocator, &state, "vd1_room_6", 544, 432, &.{});
    try walkTo(allocator, &state, null, 128, 112, &.{});
    try interactFacing(&state, .up, &.{0});
    for (state.combat.progress.party.items()) |member| try std.testing.expectEqual(member.max_hp, member.hp);
    try walkTo(allocator, &state, "vd1_room_0", 184, 208, &.{});
    try walkTo(allocator, &state, "vd1_room_4", 128, 136, &.{});
    try walkTo(allocator, &state, null, 240, 112, &.{});
    try interactService(&state, .up);
    for (0..state.combat.partyCount()) |member| try sellExcessDropsAtShop(&state, member, 6, false);
    for (state.combat.progress.party.items(), 0..) |member, index| {
        for (0..2) |_| {
            if (member.inventory.count() == member.inventory.slots.len or state.combat.progress.money < 2500) break;
            try buyStockItem(&state, .mega_medicine, index);
        }
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkTo(allocator, &state, "vd1_room_0", 184, 232, &.{});
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{.{ .want = "world_d", .x = 368, .y = 592 }}, .retreat);
    try crossRegionDToToran(allocator, &state);
    try walkFromToranDockToCouncil(allocator, &state);
    try receivePrisonPapers(&state, .orders);

    try crossToranToRegionD(allocator, &state);
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{.{ .want = "vd5_room_0", .x = 648, .y = 720 }}, .retreat);
    try walkTo(allocator, &state, null, 312, 152, &.{});
    if (!scenarioBitSet(&state, 196, 1)) {
        var guard_choices: usize = 0;
        _ = try walkStep(&state, .up, &.{}, &guard_choices);
    }
    try std.testing.expect(scenarioBitSet(&state, 196, 1));
    try walkTo(allocator, &state, "vd5_room_1", 312, 144, &.{});
    try std.testing.expectEqualStrings("vd5_room_1", currentRoomName(&state));
    try std.testing.expectEqualStrings("Soniere Prison", state.package.rooms[state.field_state.room].title);
    try std.testing.expect(scenarioBitSet(&state, 196, 1));

    try walkThroughEncounters(allocator, &state, null, 72, 448, &.{}, .prepared);
    var passage_choices: usize = 0;
    _ = try walkStep(&state, .up, &.{}, &passage_choices);
    try std.testing.expect(scenarioBitSet(&state, 196, 8));
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vd5_room_2", .x = 128, .y = 272 },
        .{ .want = "vd5_room_3", .x = 272, .y = 80 },
        .{ .want = "vd5_room_4", .x = 80, .y = 360 },
        .{ .want = "vd5_room_5", .x = 272, .y = 80 },
        .{ .want = "vd5_room_6", .x = 80, .y = 360 },
        .{ .want = "vd5_room_7", .x = 792, .y = 624 },
    }, .prepared);
    for ([_]struct { y: i32, battle_id: []const u8, mask: u8 }{
        .{ .y = 120, .battle_id = "vd5_dir_5b5d4_1", .mask = 1 },
        .{ .y = 344, .battle_id = "vd5_dir_5b5f0_1", .mask = 2 },
    }) |guard| {
        try walkThroughEncounters(allocator, &state, null, 392, guard.y, &.{}, .prepared);
        if (!scenarioBitSet(&state, 196, guard.mask << 4)) {
            var guard_choices: usize = 0;
            _ = try walkStep(&state, .down, &.{}, &guard_choices);
            try std.testing.expectEqual(.battle, state.mode);
            try finishBattleWithInput(&state, .travel);
        }
        try std.testing.expectEqualStrings(guard.battle_id, state.combat.content.encounters[state.combat.encounter].id);
        try std.testing.expectEqual(.victory, state.combat.phase);
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
        try std.testing.expect(scenarioBitSet(&state, 222, guard.mask));
    }
    try walkThroughEncounters(allocator, &state, null, 80, 504, &.{}, .prepared_retreat);
    try std.testing.expect(scenarioBitSet(&state, 196, 1 | 2));

    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vd5_room_6", .x = 368, .y = 40 },
        .{ .want = "vd5_room_5", .x = 112, .y = 40 },
        .{ .want = "vd5_room_4", .x = 272, .y = 384 },
        .{ .want = "vd5_room_3", .x = 80, .y = 40 },
        .{ .want = "vd5_room_2", .x = 272, .y = 384 },
        .{ .want = "vd5_room_1", .x = 80, .y = 40 },
    }, .prepared_retreat);
    const soul_eater_slots = state.combat.progress.story.scenario.?.soul_eater_spell_slots;
    const castle_wing = [_][]const u8{ "vb5b4_room_3", "vb5c4_room_3", "vb5c4_room_7" };
    const destination = castle_wing[@min(state.combat.progress.story.scenario.?.castle_tier -| 2, 2)];
    try walkThroughEncounters(allocator, &state, destination, 72, 408, &.{}, .prepared_retreat);
    try std.testing.expectEqualStrings(destination, currentRoomName(&state));
    try expectPartyOrder(&state, &.{"hero"});
    try std.testing.expect(scenarioBitSet(&state, 196, 1 | 2 | 4));
    try std.testing.expect(scenarioBitSet(&state, 38, 8));
    const escaped = state.combat.progress.story.scenario.?;
    try std.testing.expectEqual(2, escaped.recruit_flags[2] & 3);
    try std.testing.expectEqual(soul_eater_slots + 1, escaped.soul_eater_spell_slots);

    try std.testing.expectEqualStrings("vb5b4_room_3", currentRoomName(&state));
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vb5b4_room_1", .x = 360, .y = 272 },
        .{ .want = "vb5b4_room_0", .x = 360, .y = 128 },
        .{ .want = "vb5b4_room_2", .x = 216, .y = 56 },
        .{ .want = "vb5b3_room_0", .x = 136, .y = 224 },
    }, .prepared);
    try walkTo(allocator, &state, null, 480, 264, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 231, 1 | 2));
    try std.testing.expect(state.combat.progress.story.scenario.?.recruit_flags[7] & 1 != 0);
    try expectPartyOrder(&state, &.{ "hero", "viktor", "flik" });
    try finishCampaignWar(&state, "scarleticia_antidote", .side0_victory);
    try std.testing.expectEqualStrings("vb5b3_room_0", currentRoomName(&state));

    try crossToranToKaku(allocator, &state);
    try restInKaku(allocator, &state);
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "world_b", .x = 280, .y = 48 },
        .{ .want = "vb4_room_0", .x = 256, .y = 568 },
        .{ .want = "world_d", .x = 128, .y = 328 },
        .{ .want = "vd6_room_0", .x = 392, .y = 472 },
    }, .prepared_retreat);
    for (0..2) |_| {
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
    }
    try std.testing.expect(scenarioBitSet(&state, 197, 4 | 8));
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vd6_room_1", .x = 312, .y = 528 },
        .{ .want = "vd6_room_2", .x = 72, .y = 96 },
        .{ .want = "vd6_room_3", .x = 232, .y = 88 },
        .{ .want = "vd6_room_0", .x = 72, .y = 456 },
    }, .prepared_retreat);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(@as(usize, 2), try drainFieldEvent(&state, &.{ 1, 1 }));
    try std.testing.expect(scenarioBitSet(&state, 197, 1));
    try std.testing.expect(state.combat.progress.story.scenario.?.recruit_flags[28] & 1 != 0);
    try expectPartyOrder(&state, &.{ "hero", "viktor", "flik" });
    const milich_recruited = for (state.roster.reserves) |reserve| {
        if (reserve != null and std.mem.eql(u8, state.combat.progress.party.backing()[reserve.?].id, "milich")) break true;
    } else false;
    try std.testing.expect(milich_recruited);
    for ([_]u8{ 35, 17 }) |character| {
        try std.testing.expect(std.mem.indexOfScalar(u8, &state.field_state.auxiliary_party.?, character) == null);
    }
    try finishFieldOrEncountersUntilRoom(allocator, &state, &.{
        .{ .want = "vd6_room_3", .x = 192, .y = 312 },
        .{ .want = "vd6_room_2", .x = 232, .y = 208 },
        .{ .want = "vd6_room_1", .x = 72, .y = 448 },
        .{ .want = "vd6_room_0", .x = 232, .y = 416 },
        .{ .want = "world_d", .x = 312, .y = 720 },
    }, .prepared_retreat);
    try crossRegionDToToran(allocator, &state);
    try walkFromToranDockToCouncil(allocator, &state);
    try std.testing.expect(scenarioBitSet(&state, 197, 1));
    try verifyPahnWin(allocator, &state);
    try beginPahnDuel(allocator, &state);
    try std.testing.expectEqual(.defeat, try playActiveDuel(&state, "pahn_teo", false, &.{}));
    try std.testing.expect(scenarioBitSet(&state, 34, 2));
    for (0..3) |_| {
        if (std.mem.eql(u8, currentRoomName(&state), "vb5b3_room_0")) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
    }
    try std.testing.expectEqual(journey.Mode.field, state.mode);
    try std.testing.expectEqualStrings("vb5b3_room_0", currentRoomName(&state));
    try std.testing.expectEqual(@as(u8, 0), state.field_state.progress.story.scenario.?.recruit_flags[6] & 1);
    try playFireSpearArc(allocator, &state);
    try finishContinuousCampaign(allocator, &state, false);
}
