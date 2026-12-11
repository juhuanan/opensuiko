const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const pause_menu = @import("pause_menu");
const canonical_combat = @import("../canonical/combat.zig");
const swapFieldFormation = canonical_combat.swapFieldFormation;
const finishBattleWithInput = canonical_combat.finishBattleWithInput;
const finishCampaignWar = canonical_combat.finishCampaignWar;
const playActiveDuel = canonical_combat.playActiveDuel;
const finishActiveDuel = canonical_combat.finishActiveDuel;
const canonical_field_input = @import("../canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkStep = canonical_field_input.walkStep;
const walkTo = canonical_field_input.walkTo;
const interactFacing = canonical_field_input.interactFacing;
const stepToCoord = canonical_field_input.stepToCoord;
const canonical_party = @import("../canonical/party.zig");
const expectPartyOrder = canonical_party.expectPartyOrder;
const carriesSharedItem = canonical_party.carriesSharedItem;
const carriesPartyItem = canonical_party.carriesPartyItem;
const finishHeadquartersPartySelection = canonical_party.finishHeadquartersPartySelection;
const makeRoomForRecruit = canonical_party.makeRoomForRecruit;
const canonical_routes = @import("../canonical/routes.zig");
const sailBoat = canonical_routes.sailBoat;
const sailToranToRegionG = canonical_routes.sailToranToRegionG;
const solveNeclordPaintings = canonical_routes.solveNeclordPaintings;
const finishDragonFlight = canonical_routes.finishDragonFlight;
const canonical_services = @import("../canonical/services.zig");
const finishCoinProfitGame = canonical_services.finishCoinProfitGame;
const interactService = canonical_services.interactService;
const buyStockItem = canonical_services.buyStockItem;
const canonical_travel_input = @import("../canonical/travel_input.zig");
const walkThroughEncounters = canonical_travel_input.walkThroughEncounters;
const finishFieldOrEncountersUntilRoom = canonical_travel_input.finishFieldOrEncountersUntilRoom;
const drainStoryAndEvents = canonical_travel_input.drainStoryAndEvents;
const walkContinuousHop = canonical_travel_input.walkContinuousHop;
const talkToRecruit = canonical_travel_input.talkToRecruit;
const replay_checkpoint = @import("checkpoint.zig");
const ReplayCheckpoint = replay_checkpoint.ReplayCheckpoint;
const replay_recruitment = @import("recruitment.zig");
const openCouncilPartySelection = replay_recruitment.openCouncilPartySelection;
const selectRecruitParty = replay_recruitment.selectRecruitParty;
const recruitKakuAndSeika = replay_recruitment.recruitKakuAndSeika;
const recruitGreatForest = replay_recruitment.recruitGreatForest;
const leaveRecruitmentSlots = replay_recruitment.leaveRecruitmentSlots;
const recruitTeienAndAntei = replay_recruitment.recruitTeienAndAntei;
const walkToToranSupport = replay_recruitment.walkToToranSupport;
const walkFromToranSupportToDock = replay_recruitment.walkFromToranSupportToDock;
const teleportFromToran = replay_recruitment.teleportFromToran;
const recruitMeese = replay_recruitment.recruitMeese;
const recruitRegionB = replay_recruitment.recruitRegionB;
const recruitKnightsAndMorgan = replay_recruitment.recruitKnightsAndMorgan;
const recruitRikon = replay_recruitment.recruitRikon;
const recruitMooseAndCrowley = replay_recruitment.recruitMooseAndCrowley;
const recruitKasios = replay_recruitment.recruitKasios;
const recruitPirates = replay_recruitment.recruitPirates;
const recruitLeon = replay_recruitment.recruitLeon;
const recruitGaspar = replay_recruitment.recruitGaspar;
const recruitMace = replay_recruitment.recruitMace;
const recruitVincent = replay_recruitment.recruitVincent;
const recruitSarah = replay_recruitment.recruitSarah;
const recruitZen = replay_recruitment.recruitZen;
const recruitRubi = replay_recruitment.recruitRubi;
const recruitPesmerga = replay_recruitment.recruitPesmerga;
const recruitRegionG = replay_recruitment.recruitRegionG;
const replay_travel = @import("travel.zig");
const finishHeadquartersPartySelectionFill = replay_travel.finishHeadquartersPartySelectionFill;
const crossKakuToToran = replay_travel.crossKakuToToran;
const walkFromToranDockToCouncil = replay_travel.walkFromToranDockToCouncil;
const walkFromExpandedCouncilToDock = replay_travel.walkFromExpandedCouncilToDock;
const walkFromRegionDToKaku = replay_travel.walkFromRegionDToKaku;
const crossRegionDToToran = replay_travel.crossRegionDToToran;
const restInKaku = replay_travel.restInKaku;
const crossToranToRegionD = replay_travel.crossToranToRegionD;
const crossToranToKaku = replay_travel.crossToranToKaku;
const restInNorthernSwallowPass = replay_travel.restInNorthernSwallowPass;
const sailKirovToToran = replay_travel.sailKirovToToran;
const sellExcessDropsAtShop = replay_travel.sellExcessDropsAtShop;
const walkContinuousRoute = replay_travel.walkContinuousRoute;
const walkToNeclordTowerEntry = replay_travel.walkToNeclordTowerEntry;
const walkToNeclordTowerTop = replay_travel.walkToNeclordTowerTop;
const walkOutOfNeclordTower = replay_travel.walkOutOfNeclordTower;

pub noinline fn playFireSpearArc(allocator: std.mem.Allocator, state: *journey.State) !void {
    try finishFieldOrEncountersUntilRoom(allocator, state, &.{
        .{ .want = "vb5b3_room_3", .x = 200, .y = 56 },
        .{ .want = "vb5b4_room_0", .x = 248, .y = 224 },
        .{ .want = "vb5b4_room_1", .x = 8, .y = 320 },
        .{ .want = "vb5b4_room_3", .x = 8, .y = 128 },
    }, .prepared);
    try std.testing.expect(!scenarioBitSet(state, 231, 8));
    try walkTo(allocator, state, null, 184, 240, &.{0});
    try std.testing.expect(scenarioBitSet(state, 231, 8));
    try finishFieldOrEncountersUntilRoom(allocator, state, &.{
        .{ .want = "vb5b4_room_1", .x = 360, .y = 272 },
        .{ .want = "vb5b4_room_0", .x = 360, .y = 128 },
        .{ .want = "vb5b4_room_2", .x = 216, .y = 56 },
        .{ .want = "vb5b3_room_0", .x = 136, .y = 224 },
    }, .prepared);
    try std.testing.expect(!scenarioBitSet(state, 231, 16));
    try walkTo(allocator, state, null, 520, 168, &.{});
    try interactFacing(state, .up, &.{});
    try std.testing.expect(scenarioBitSet(state, 231, 16));

    try walkTo(allocator, state, "vb5b3_room_3", 200, 56, &.{});
    try walkTo(allocator, state, "vb5b3_room_0", 136, 224, &.{});
    try walkTo(allocator, state, null, 544, 424, &.{});
    try interactFacing(state, .left, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{0});
    try finishHeadquartersPartySelectionFill(state, "tai_ho", &.{ "viktor", "cleo", "flik", "kwanda", "stallion", "valeria", "camille" }, 4);
    try std.testing.expectEqual(@as(usize, 4), state.combat.partyCount());
    try std.testing.expectEqualStrings("hero", state.combat.progress.party.at(0).id);
    try std.testing.expectEqualStrings("tai_ho", state.combat.progress.party.at(1).id);
    try finishFieldOrEncountersUntilRoom(allocator, state, &.{
        .{ .want = "vb5b3_room_2", .x = 328, .y = 56 },
        .{ .want = "vb5b2_room_0", .x = 136, .y = 224 },
        .{ .want = "vb5b2_room_3", .x = 184, .y = 56 },
        .{ .want = "vb5b1_room_0", .x = 136, .y = 224 },
        .{ .want = "vb5b1_room_7", .x = 344, .y = 56 },
        .{ .want = "vb5bg_room_1", .x = 136, .y = 224 },
        .{ .want = "vb5bg_room_0", .x = 192, .y = 616 },
    }, .retreat);
    try walkTo(allocator, state, null, 144, 336, &.{});
    try std.testing.expect(!scenarioBitSet(state, 231, 32));
    try interactFacing(state, .down, &.{0});
    try std.testing.expect(scenarioBitSet(state, 231, 32) and scenarioBitSet(state, 199, 1));
    try sailToranToRegionG(allocator, state);
    try restInNorthernSwallowPass(allocator, state);
    try walkTo(allocator, state, "vg1_room_3", 56, 184, &.{});
    try walkTo(allocator, state, null, 168, 104, &.{});
    try interactService(state, .up);
    const kirov_rules = state.field_state.item_rules.?;
    const buddha_price = kirov_rules.offerGood(.sacrificial_buddha).?.price;
    const medicine_price = kirov_rules.offerGood(.medicine).?.price;
    const inn_reserve = 1500;
    for (state.combat.progress.party.items(), 0..) |member, index| {
        if (member.inventory.count() < member.inventory.slots.len and state.combat.progress.money >= buddha_price + inn_reserve) {
            try buyStockItem(state, .sacrificial_buddha, index);
        }
        for (0..2) |_| {
            if (member.inventory.count() == member.inventory.slots.len or state.combat.progress.money < medicine_price + inn_reserve) break;
            try buyStockItem(state, .medicine, index);
        }
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkTo(allocator, state, "vg1_room_0", 184, 240, &.{});

    try finishFieldOrEncountersUntilRoom(allocator, state, &.{
        .{ .want = "world_g", .x = 136, .y = 48 },
        .{ .want = "vg2_room_0", .x = 624, .y = 472 },
        .{ .want = "vg2_room_1", .x = 296, .y = 272 },
        .{ .want = "vg2_room_0", .x = 56, .y = 344 },
        .{ .want = "world_g", .x = 168, .y = 40 },
        .{ .want = "vg3_room_0", .x = 624, .y = 248 },
    }, .prepared);
    try walkContinuousHop(allocator, state, "vg3_room_1", 328, 120, &.{ 0, 0 });
    try std.testing.expect(!carriesSharedItem(state, "fire_spear"));
    try walkTo(allocator, state, null, 360, 152, &.{});
    try interactFacing(state, .up, &.{});
    try std.testing.expect(carriesSharedItem(state, "fire_spear"));
    try std.testing.expect(scenarioBitSet(state, 199, 32));
    try finishFieldOrEncountersUntilRoom(allocator, state, &.{
        .{ .want = "vg3_room_0", .x = 184, .y = 240 },
        .{ .want = "world_g", .x = 120, .y = 360 },
        .{ .want = "vg2_room_0", .x = 624, .y = 456 },
        .{ .want = "vg2_room_1", .x = 216, .y = 272 },
        .{ .want = "vg2_room_0", .x = 440, .y = 344 },
        .{ .want = "world_g", .x = 168, .y = 616 },
        .{ .want = "vg1_room_0", .x = 640, .y = 744 },
        .{ .want = "vg1_room_6", .x = 256, .y = 440 },
    }, .prepared);
    try walkTo(allocator, state, null, 184, 184, &.{});
    try interactFacing(state, .up, &.{});
    try std.testing.expectEqualStrings("vg1_room_0", currentRoomName(state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expect(scenarioBitSet(state, 200, 1 | 2));
    try restInNorthernSwallowPass(allocator, state);
    try walkTo(allocator, state, null, 440, 144, &.{});
    try stepToCoord(state, .up);
    try std.testing.expectEqualStrings("vg1_room_4", currentRoomName(state));
    try walkTo(allocator, state, null, 184, 112, &.{});
    try interactService(state, .up);
    try sellExcessDropsAtShop(state, 0, 5, false);
    const kirov_gear = [_]struct { item: field.items.Id, slot: battle.systems.EquipmentSlot }{
        .{ .item = .head_gear, .slot = .head },
        .{ .item = .ninja_suit, .slot = .body },
    };
    for (kirov_gear) |gear| {
        const price = kirov_rules.offerGood(gear.item).?.price;
        if (state.combat.progress.money < price + inn_reserve or state.combat.progress.party.at(0).inventory.count() >= 9) continue;
        try buyStockItem(state, gear.item, 0);
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    const confirm: pause_menu.Input = .{ .field = .{ .action = true } };
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    if (state.menu.phase != .root) _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try std.testing.expectEqual(.root, state.menu.phase);
    while (state.menu.selected != .equipment) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    for (kirov_gear) |gear| {
        const index = for (state.combat.progress.party.at(0).inventory.slots, 1..) |slot, item_index| {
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
    try walkTo(allocator, state, "vg1_room_0", 184, 240, &.{});
    try walkTo(allocator, state, "vg1_room_3", 56, 184, &.{});
    try walkTo(allocator, state, null, 168, 104, &.{});
    try interactService(state, .up);
    const hero_pack = &state.combat.progress.party.at(0).inventory;
    for (0..3) |_| {
        if (hero_pack.count() == hero_pack.slots.len or state.combat.progress.money < buddha_price + inn_reserve) break;
        try buyStockItem(state, .sacrificial_buddha, 0);
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkTo(allocator, state, "vg1_room_0", 184, 240, &.{});

    try walkTo(allocator, state, null, 208, 528, &.{});
    try walkTo(allocator, state, null, 208, 544, &.{});
    var harbor_choice: usize = 0;
    _ = try walkStep(state, .right, &.{1}, &harbor_choice);
    try std.testing.expectEqual(@as(usize, 1), harbor_choice);
    try std.testing.expectEqualStrings("vg1_room_0", currentRoomName(state));
    try std.testing.expect(state.boat_travel == null);
    try sailKirovToToran(state);
    try std.testing.expectEqualStrings("vb5bg_room_0", currentRoomName(state));
    try std.testing.expectEqualStrings("world_j_point_24", state.field_state.worldEntry(state.package).?.id);
    try walkFromToranDockToCouncil(allocator, state);
    try walkTo(allocator, state, null, 480, 200, &.{});
    try interactFacing(state, .up, &.{0});
    try std.testing.expectEqual(journey.Mode.war, state.mode);
    try std.testing.expectEqualStrings("teo_fire_spear", state.active_war.?.session.engine.scenario.id);
}

noinline fn preparePahnForTeo(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkTo(allocator, state, null, 344, 432, &.{});
    try interactFacing(state, .up, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{0});
    try finishHeadquartersPartySelection(state, "pahn", null);
    const pahn = for (state.combat.progress.party.items(), 0..) |member, slot| {
        if (std.mem.eql(u8, member.id, "pahn")) break slot;
    } else return error.MissingPahnInParty;
    const level_before = state.combat.characterAt(pahn).level;
    try crossToranToRegionD(allocator, state);
    // Keep enough left after Pahn's gear for the party's Kirov supplies.
    const training_budget = 160000;
    const target_level = 32;
    for (0..600) |pass| {
        if (state.combat.characterMut(pahn).level >= target_level and state.combat.progress.money >= training_budget) break;
        const need_inn = for (state.combat.progress.party.items()) |member| {
            if (member.hp == 0 or member.hp * 2 < member.max_hp) break true;
        } else (pass > 0 and pass % 8 == 0);
        if (need_inn or state.combat.progress.party.at(0).rune_charges[1] == 0) {
            try walkThroughEncounters(allocator, state, "vd2_room_0", 968, 456, &.{}, .prepared_retreat);
            try walkTo(allocator, state, "vd2_room_4", 144, 368, &.{});
            try walkTo(allocator, state, null, 176, 144, &.{});
            try interactFacing(state, .up, &.{0});
            try std.testing.expectEqual(state.combat.progress.party.at(pahn).max_hp, state.combat.progress.party.at(pahn).hp);
            try walkTo(allocator, state, "vd2_room_0", 184, 232, &.{});
            try walkTo(allocator, state, "world_d", 16, 128, &.{});
        }
        try walkThroughEncounters(allocator, state, null, if (pass % 2 == 0) 936 else 872, 472, &.{}, .prepared);
    }
    try std.testing.expect(level_before < target_level and state.combat.characterMut(pahn).level >= target_level);
    try std.testing.expect(state.combat.progress.money >= training_budget);

    try walkThroughEncounters(allocator, state, "vd2_room_0", 968, 456, &.{}, .retreat);
    try walkTo(allocator, state, "vd2_room_3", 416, 360, &.{});
    try walkTo(allocator, state, null, 208, 88, &.{});
    try interactService(state, .up);
    try std.testing.expectEqual(.blacksmith, state.menu.phase);
    while (state.menu.member != pahn) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    const confirm: pause_menu.Input = .{ .field = .{ .action = true } };
    while (state.combat.characterAt(pahn).weapon_level < 11) {
        const price = try state.combat.sharpenPrice(pahn, state.menu.service_limit);
        if (state.combat.progress.money < price + 500) break;
        const level = state.combat.characterAt(pahn).weapon_level;
        _ = try state.tickWithFieldEvents(confirm, .{});
        _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        try std.testing.expectEqual(level + 1, state.combat.characterAt(pahn).weapon_level);
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try std.testing.expectEqual(@as(u8, 11), state.combat.characterAt(pahn).weapon_level);
    try walkTo(allocator, state, "vd2_room_0", 184, 232, &.{});
    try walkTo(allocator, state, "world_d", 16, 128, &.{});
    try walkThroughEncounters(allocator, state, "vd1_room_0", 608, 408, &.{}, .retreat);
    try walkTo(allocator, state, "vd1_room_2", 120, 304, &.{});
    try walkTo(allocator, state, null, 192, 120, &.{});
    const armor = [_]struct { item: field.items.Id, slot: battle.systems.EquipmentSlot }{
        .{ .item = .head_gear, .slot = .head },
        .{ .item = .ninja_suit, .slot = .body },
        .{ .item = .guard_ring, .slot = .accessory_one },
        .{ .item = .guard_ring, .slot = .accessory_two },
    };
    if (state.combat.progress.party.at(pahn).inventory.count() > 5) {
        _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
        try std.testing.expectEqual(.root, state.menu.phase);
        while (state.menu.selected != .equipment) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        while (state.menu.member != pahn) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        for (armor) |gear| {
            if (state.combat.characterAt(pahn).loadout.get(gear.slot) == null) continue;
            while (state.menu.equipment_slot != gear.slot) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
            _ = try state.tickWithFieldEvents(confirm, .{});
            _ = try state.tickWithFieldEvents(confirm, .{});
            _ = try state.tickWithFieldEvents(confirm, .{});
        }
        _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    }
    try interactFacing(state, .up, &.{1});
    try sellExcessDropsAtShop(state, pahn, 5, false);
    if (state.combat.progress.party.at(pahn).inventory.count() > 5) {
        try sellExcessDropsAtShop(state, pahn, 5, true);
    }
    for (armor) |gear| try buyStockItem(state, gear.item, pahn);
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try std.testing.expectEqual(.root, state.menu.phase);
    while (state.menu.selected != .equipment) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    while (state.menu.member != pahn) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    for (armor) |gear| {
        const index = for (state.combat.progress.party.at(pahn).inventory.slots, 1..) |slot, item_index| {
            if (slot != null and slot.?.id == gear.item) break item_index;
        } else return error.MissingPahnEquipment;
        while (state.menu.equipment_slot != gear.slot) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        for (0..index) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        try std.testing.expectEqual(state.combat.gearIndex(gear.item), state.combat.characterAt(pahn).loadout.get(gear.slot));
        _ = try state.tickWithFieldEvents(confirm, .{});
    }
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try walkTo(allocator, state, "vd1_room_0", 184, 224, &.{});
    try walkTo(allocator, state, "world_d", 368, 592, &.{});
    try walkFromRegionDToKaku(allocator, state);
    try restInKaku(allocator, state);
    try crossKakuToToran(allocator, state, null);
    try walkFromToranDockToCouncil(allocator, state);
}

pub fn beginPahnDuel(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkTo(allocator, state, "vb5bg_room_0", 448, 184, &.{});
    try std.testing.expect(scenarioBitSet(state, 231, 64));
    try std.testing.expect(state.combat.progress.story.scenario.?.recruit_flags[23] & 1 != 0);
    try expectPartyOrder(state, &.{"hero"});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expectEqualStrings("vb5b3_room_0", currentRoomName(state));
    try std.testing.expect(scenarioBitSet(state, 231, 128));
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(@as(usize, 1), try drainFieldEvent(state, &.{0}));
    try finishCampaignWar(state, "teo_before_fire_spear", .scripted_completion);
    try std.testing.expect(scenarioBitSet(state, 232, 1));
    try std.testing.expectEqualStrings("vb7d_room_0", currentRoomName(state));
    try std.testing.expectEqualStrings("world_b_point_41", state.field_state.worldEntry(state.package).?.id);

    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(@as(usize, 1), try drainFieldEvent(state, &.{1}));
    try std.testing.expectEqualStrings("pahn_teo", state.active_duel.?.state.duel.id);
}

pub noinline fn verifyPahnWin(allocator: std.mem.Allocator, state: *journey.State) !void {
    try preparePahnForTeo(allocator, state);
    const before_duel = try allocator.create(journey.Snapshot);
    defer allocator.destroy(before_duel);
    before_duel.* = try journey.Snapshot.capture(state.*);
    // Reload the earned preparation after a loss and vary the wait before the duel.
    for (0..8) |attempt| {
        for (0..attempt * 17) |_| _ = try state.tickWithFieldEvents(.{}, .{});
        try beginPahnDuel(allocator, state);
        if (try playActiveDuel(state, "pahn_teo", true, &.{}) == .victory) break;
        try before_duel.apply(state);
    } else return error.PahnDuelAttemptsExhausted;
    try std.testing.expectEqual(@as(u8, 1), state.field_state.progress.story.scenario.?.scenario[34] & 3);
    try drainStoryAndEvents(state, "vb5b3_room_0", &.{});
    try std.testing.expectEqual(journey.Mode.field, state.mode);
    try std.testing.expect(state.field_state.progress.story.scenario.?.recruit_flags[6] & 1 != 0);

    try playFireSpearArc(allocator, state);
    try playTeoRematchAndRegionE(allocator, state);
    try playDragonKnightsAndMoravia(allocator, state);
    try playShasarazadeWar(allocator, state);
    try recruitBeforeFinalBriefing(allocator, state);
    try finishFullRosterCampaign(allocator, state);
    try finishLateRecruitment(allocator, state);

    try before_duel.apply(state);
}

fn recruitBeforeFinalBriefing(allocator: std.mem.Allocator, state: *journey.State) !void {
    // Return to Toran between the war and the fortress. Mathiu's final council
    // takes priority over Leon's letter after the fortress is cleared.
    try walkContinuousHop(allocator, state, null, 104, 168, &.{});
    var ferry_choice: usize = 0;
    _ = try walkStep(state, .left, &.{0}, &ferry_choice);
    try std.testing.expectEqual(@as(usize, 1), ferry_choice);
    try sailBoat(state, &.{
        .{ .direction = .down, .cells = 55 },
        .{ .direction = .left, .cells = 8 },
        .{ .direction = .up, .cells = 1 },
    });
    try std.testing.expectEqualStrings("vb5cg_room_0", currentRoomName(state));
    try playRecruitmentVisits(allocator, state);
    try playCastleTierFourVisits(allocator, state);
    try recruitLeon(allocator, state);
}

fn finishFullRosterCampaign(allocator: std.mem.Allocator, state: *journey.State) !void {
    try selectRecruitParty(allocator, state, &.{ "tai_ho", "mose", "ronnie", "tengaar", "futch" }, 0);
    try crossToranToKaku(allocator, state);
    try restInKaku(allocator, state);
    try crossKakuToToran(allocator, state, null);
    try teleportFromToran(allocator, state, "viki_destination_28"); // Shasarazade
    try playShasarazadeFortress(allocator, state);
    try leaveRecruitmentSlots(allocator, state, 1);
    try walkFromExpandedCouncilToDock(allocator, state);
    try walkToToranSupport(allocator, state);
    try talkToRecruit(allocator, state, 360, 184, .up, &.{ 1, 1 }, 10); // Sonya
    try walkFromToranSupportToDock(allocator, state);
    try recruitRikon(allocator, state);
    try playScarleticiaVisits(allocator, state);
    try playLakeVisits(allocator, state);
}

fn finishLateRecruitment(allocator: std.mem.Allocator, state: *journey.State) !void {
    try recruitVincent(allocator, state);
    try recruitSarah(allocator, state);
    try recruitZen(allocator, state);
    try recruitRubi(allocator, state);
    try recruitPesmerga(allocator, state);
    try recruitMace(allocator, state);
    try playFinalCouncilToCredits(allocator, state, true);
}

pub fn finishContinuousCampaign(allocator: std.mem.Allocator, state: *journey.State, expect_full_roster: bool) !void {
    try playTeoRematchAndRegionE(allocator, state);
    try playDragonKnightsAndMoravia(allocator, state);
    try playShasarazadeBeforeFinalCouncil(allocator, state);
    try playFinalCouncilToCredits(allocator, state, expect_full_roster);
}

fn playRecruitmentVisits(allocator: std.mem.Allocator, state: *journey.State) !void {
    try recruitRegionG(allocator, state);
    try recruitGreatForest(allocator, state);
    try recruitKakuAndSeika(allocator, state);
    try recruitTeienAndAntei(allocator, state);
    try recruitMeese(allocator, state);
}

fn playCastleTierFourVisits(allocator: std.mem.Allocator, state: *journey.State) !void {
    try recruitRegionB(allocator, state);
    try recruitKnightsAndMorgan(allocator, state);
    try std.testing.expectEqual(@as(u8, 4), state.combat.progress.story.scenario.?.castle_tier);
}

fn playScarleticiaVisits(allocator: std.mem.Allocator, state: *journey.State) !void {
    try recruitMooseAndCrowley(allocator, state);
    try recruitKasios(allocator, state);
}

fn playLakeVisits(allocator: std.mem.Allocator, state: *journey.State) !void {
    try recruitGaspar(allocator, state);
    try recruitPirates(allocator, state);
}

noinline fn playTeoRematchAndRegionE(allocator: std.mem.Allocator, state: *journey.State) !void {
    // 1. Teo fire spear war -> Shu/Hero vs Teo duel -> vb5bg_room_0.
    try finishCampaignWar(state, "teo_fire_spear", .scripted_completion);
    try std.testing.expectEqualStrings("vb7d_room_1", currentRoomName(state));
    const before_rematch = try allocator.create(journey.Snapshot);
    defer allocator.destroy(before_rematch);
    before_rematch.* = try journey.Snapshot.capture(state.*);
    for (0..8) |attempt| {
        _ = try state.tickWithFieldEvents(.{}, .{});
        for (0..attempt * 17) |_| _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(state, &.{0});
        errdefer if (state.active_duel) |active| std.debug.print("Teo rematch stopped in round {d} with fighters {any}\n", .{ active.state.round, active.state.fighters });
        if (try playActiveDuel(state, "shu_teo", true, &.{}) == .victory) break;
        try before_rematch.apply(state);
    } else return error.TeoRematchAttemptsExhausted;
    try drainStoryAndEvents(state, "vb5bg_room_0", &.{});
    try std.testing.expect(scenarioBitSet(state, 34, 4));
    try std.testing.expectEqual(@as(u8, 4), state.combat.progress.story.scenario.?.soul_eater_spell_slots);
    const judgment = state.combat.rune(0).?.spells[3] orelse return error.MissingJudgment;
    try std.testing.expectEqualStrings("spell_28", state.combat.content.systems.?.spells[judgment].id);
    try std.testing.expect(state.combat.content.systems.?.spells[judgment].name.len > 0);

    // 2. Toran Council -> Lorimar (ve4) -> Warriors' Village (ve1) -> Qlon/Cave of the Past (ve2/vi1/vi2) -> Neclord (ve6/ve3).
    try walkFromToranDockToCouncil(allocator, state);
    try walkContinuousHop(allocator, state, null, 480, 160, &.{});
    try interactFacing(state, .up, &.{0});
    try std.testing.expectEqualStrings("ve4_room_0", currentRoomName(state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = null, .x = 368, .y = 232, .choices = &.{ 1, 1 } },
        .{ .want = "world_e", .x = 368, .y = 696, .choices = &.{} },
        .{ .want = "ve1_room_0", .x = 576, .y = 320, .choices = &.{} },
        .{ .want = "ve1_room_1", .x = 232, .y = 200, .choices = &.{} },
        .{ .want = null, .x = 160, .y = 176, .choices = &.{} },
    });
    const house_visit = state.field_state.room_entries;
    try interactFacing(state, .up, &.{});
    try std.testing.expectEqual(house_visit + 1, state.field_state.room_entries);
    try std.testing.expect(scenarioBitSet(state, 203, 2));
    try walkContinuousHop(allocator, state, null, 224, 256, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expect(scenarioBitSet(state, 203, 4 | 8));
    try walkContinuousHop(allocator, state, null, 312, 72, &.{});
    try interactFacing(state, .up, &.{});
    try std.testing.expect(scenarioBitSet(state, 203, 16));
    try walkContinuousHop(allocator, state, "ve1_room_0", 136, 424, &.{});
    try walkTo(allocator, state, null, 232, 216, &.{});
    if (state.mode == .field) {
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(state, &.{});
    }
    try std.testing.expectEqual(journey.Mode.battle, state.mode);
    try std.testing.expectEqualStrings(try canonical_combat.storyBattleId(state, .{ .area = "ve1", .enemy_count = 1 }), state.combat.content.encounters[state.combat.encounter].id);
    try std.testing.expect(state.defeatContinuesScene());
    const village_potch = state.combat.progress.money;
    try finishBattleWithInput(state, .scripted_loss);
    try drainStoryAndEvents(state, "ve1_room_1", &.{});
    try std.testing.expectEqual(village_potch, state.combat.progress.money);
    for (state.combat.progress.party.items()) |member| {
        try std.testing.expectEqual(member.max_hp, member.hp);
        try std.testing.expect(member.status != .unconscious);
    }
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = null, .x = 312, .y = 112, .choices = &.{} },
        .{ .want = "ve1_room_0", .x = 136, .y = 424, .choices = &.{} },
        .{ .want = "world_e", .x = 344, .y = 704, .choices = &.{} },
        .{ .want = "ve2_room_0", .x = 272, .y = 304, .choices = &.{} },
        .{ .want = "ve2_room_1", .x = 384, .y = 432, .choices = &.{} },
        .{ .want = null, .x = 328, .y = 416, .choices = &.{} },
    });
    const cave_party_count = state.combat.partyCount();
    try interactFacing(state, .up, &.{});
    try std.testing.expectEqual(cave_party_count, state.combat.partyCount());
    try std.testing.expect(state.combat.progress.story.scenario.?.recruit_flags[18] & 1 != 0);
    const fukien_recruited = for (state.roster.reserves) |entry| {
        if (entry) |slot| if (std.mem.eql(u8, state.combat.progress.party.backing()[slot].id, "fukien")) break true;
    } else false;
    try std.testing.expect(fukien_recruited);
    try std.testing.expectEqualStrings("ve2_room_0", currentRoomName(state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expect(scenarioBitSet(state, 205, 3));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve2_room_3", .x = 560, .y = 80, .choices = &.{} },
        .{ .want = "ve2_room_4", .x = 120, .y = 48, .choices = &.{} },
        .{ .want = "ve2_room_6", .x = 184, .y = 112, .choices = &.{} },
        .{ .want = "ve2_room_8", .x = 648, .y = 504, .choices = &.{} },
        .{ .want = "ve2_room_10", .x = 120, .y = 448, .choices = &.{} },
        .{ .want = null, .x = 184, .y = 136, .choices = &.{} },
    });
    try interactFacing(state, .up, &.{}); // Window Crystal
    try std.testing.expect(carriesPartyItem(state, .window_crystal));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve2_room_8", .x = 216, .y = 40, .choices = &.{} },
        .{ .want = "ve2_room_11", .x = 728, .y = 496, .choices = &.{} },
        .{ .want = "ve2_room_8", .x = 248, .y = 40, .choices = &.{} },
        .{ .want = "ve2_room_12", .x = 568, .y = 232, .choices = &.{} },
        .{ .want = "ve2_room_14", .x = 216, .y = 248, .choices = &.{} },
        .{ .want = "ve2_room_13", .x = 568, .y = 248, .choices = &.{} },
        .{ .want = null, .x = 384, .y = 176, .choices = &.{} },
    });
    try interactFacing(state, .up, &.{}); // War Scroll
    try std.testing.expect(carriesPartyItem(state, .war_scroll));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve2_room_14", .x = 88, .y = 504, .choices = &.{} },
        .{ .want = "ve2_room_15", .x = 472, .y = 888, .choices = &.{} },
        .{ .want = "ve2_room_17", .x = 552, .y = 168, .choices = &.{} },
        .{ .want = "ve2_room_18", .x = 152, .y = 40, .choices = &.{} },
        .{ .want = "ve2_room_20", .x = 784, .y = 376, .choices = &.{} },
        .{ .want = "ve2_room_21", .x = 248, .y = 48, .choices = &.{} },
        .{ .want = "ve2_room_22", .x = 184, .y = 120, .choices = &.{} },
        .{ .want = "vi1_room_0", .x = 184, .y = 384, .choices = &.{} },
    });
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expect(scenarioBitSet(state, 211, 1));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = null, .x = 280, .y = 304, .choices = &.{} },
        .{ .want = null, .x = 352, .y = 240, .choices = &.{} },
    });
    try std.testing.expect(scenarioBitSet(state, 211, 4));
    try walkContinuousHop(allocator, state, null, 176, 464, &.{});
    const study_visit = state.field_state.room_entries;
    try interactFacing(state, .up, &.{ 0, 0 });
    try std.testing.expectEqual(study_visit + 1, state.field_state.room_entries);
    try walkContinuousHop(allocator, state, null, 368, 256, &.{});
    try interactFacing(state, .up, &.{});
    try std.testing.expect(scenarioBitSet(state, 211, 16));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vi1_room_3", .x = 368, .y = 176, .choices = &.{} },
        .{ .want = null, .x = 152, .y = 264, .choices = &.{} },
    });
    try interactFacing(state, .up, &.{});
    try std.testing.expectEqualStrings("vi1_room_0", currentRoomName(state));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vi1_room_3", .x = 368, .y = 192, .choices = &.{} },
        .{ .want = "vi2_room_0", .x = 96, .y = 88, .choices = &.{} },
    });
    try walkTo(allocator, state, null, 304, 544, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expect(scenarioBitSet(state, 213, 1));
    try std.testing.expectEqual(@as(i32, 352), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 240), state.field_state.y);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve2_room_23", .x = 184, .y = 352, .choices = &.{0} },
        .{ .want = "ve2_room_22", .x = 184, .y = 288, .choices = &.{} },
        .{ .want = "ve2_room_21", .x = 600, .y = 40, .choices = &.{} },
        .{ .want = "ve2_room_20", .x = 216, .y = 240, .choices = &.{} },
        .{ .want = "ve2_room_18", .x = 8, .y = 168, .choices = &.{} },
        .{ .want = "ve2_room_17", .x = 104, .y = 232, .choices = &.{} },
        .{ .want = "ve2_room_15", .x = 216, .y = 40, .choices = &.{} },
        .{ .want = "ve2_room_14", .x = 248, .y = 120, .choices = &.{} },
        .{ .want = "ve2_room_12", .x = 120, .y = 48, .choices = &.{} },
        .{ .want = "ve2_room_8", .x = 216, .y = 32, .choices = &.{} },
        .{ .want = "ve2_room_11", .x = 536, .y = 496, .choices = &.{} },
        .{ .want = "ve2_room_8", .x = 416, .y = 48, .choices = &.{} },
        .{ .want = "ve2_room_6", .x = 56, .y = 48, .choices = &.{} },
        .{ .want = "ve2_room_4", .x = 136, .y = 32, .choices = &.{} },
        .{ .want = "ve2_room_3", .x = 216, .y = 240, .choices = &.{} },
        .{ .want = "ve2_room_0", .x = 88, .y = 480, .choices = &.{} },
        .{ .want = "world_e", .x = 384, .y = 728, .choices = &.{} },
        .{ .want = "ve1_room_0", .x = 576, .y = 320, .choices = &.{} },
        .{ .want = null, .x = 336, .y = 496, .choices = &.{} },
    });
    try interactFacing(state, .up, &.{});
    try std.testing.expect(scenarioBitSet(state, 204, 1));
    try walkContinuousHop(allocator, state, "ve1_room_3", 560, 504, &.{});
    try walkContinuousHop(allocator, state, null, 168, 232, &.{});
    try interactFacing(state, .up, &.{0});
    for (state.combat.progress.party.items()) |member| {
        try std.testing.expectEqual(member.max_hp, member.hp);
        try std.testing.expectEqual(member.max_rune_charges, member.rune_charges);
    }
    try walkContinuousHop(allocator, state, "ve1_room_0", 136, 304, &.{});
    try walkContinuousHop(allocator, state, "ve1_room_5", 152, 536, &.{});
    try walkContinuousHop(allocator, state, null, 184, 216, &.{});
    try interactService(state, .up);
    for (state.combat.progress.party.items(), 0..) |member, index| {
        for (0..2) |_| {
            if (member.inventory.count() == member.inventory.slots.len) break;
            try buyStockItem(state, .mega_medicine, index);
        }
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkContinuousHop(allocator, state, "ve1_room_0", 184, 304, &.{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "world_e", .x = 344, .y = 704, .choices = &.{} },
        .{ .want = "ve6_room_0", .x = 424, .y = 624, .choices = &.{} },
    });
    try walkTo(allocator, state, null, 440, 136, &.{1});
    if (state.party_selection != null) try makeRoomForRecruit(state, null);
    try drainStoryAndEvents(state, "ve3_room_1", &.{});
    try walkToNeclordTowerEntry(allocator, state);
    try solveNeclordPaintings(allocator, state);
    try walkToNeclordTowerTop(allocator, state);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expectEqual(journey.Mode.battle, state.mode);
    try std.testing.expectEqualStrings(try canonical_combat.storyBattleId(state, .{ .area = "ve3", .enemy_count = 1 }), state.combat.content.encounters[state.combat.encounter].id);
    try finishBattleWithInput(state, .travel);
    _ = try drainFieldEvent(state, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expect(scenarioBitSet(state, 206, 16));
    try walkOutOfNeclordTower(allocator, state);
    // The castle exit lands inside Viktor's farewell trigger.
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{1});
    try std.testing.expect(scenarioBitSet(state, 206, 4));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "world_e", .x = 312, .y = 496, .choices = &.{} },
        .{ .want = "ve4_room_0", .x = 648, .y = 192, .choices = &.{} },
        .{ .want = "world_d", .x = 368, .y = 40, .choices = &.{} },
    });
    try crossRegionDToToran(allocator, state);
}

noinline fn playDragonKnightsAndMoravia(allocator: std.mem.Allocator, state: *journey.State) !void {
    // 3. Council -> Seekers / Dragon Knights -> Dragons' Den -> Dragon Fortress -> Toran.
    try walkFromToranDockToCouncil(allocator, state);
    const council = currentRoomName(state);
    const expanded = std.mem.eql(u8, council, "vb5c4_room_0");
    try walkContinuousHop(allocator, state, null, 480, 160, &.{});
    try interactFacing(state, .up, &.{});
    try drainStoryAndEvents(state, council, &.{1});
    try std.testing.expect(scenarioBitSet(state, 207, 1));
    try std.testing.expect(scenarioBitSet(state, 232, 4));
    // Reenter the hall after the briefing changes which actors are staged.
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = if (expanded) "vb5c4_room_2" else "vb5b3_room_2", .x = if (expanded) 184 else 328, .y = 56, .choices = &.{} },
        .{ .want = council, .x = 248, .y = 224, .choices = &.{} },
    });
    try openCouncilPartySelection(allocator, state, expanded);
    if (state.combat.partyCount() == 6) try makeRoomForRecruit(state, null);
    try finishHeadquartersPartySelection(state, "liukan", null);
    try std.testing.expectEqualStrings("liukan", state.combat.progress.party.at(state.combat.partyCount() - 1).id);
    try crossToranToRegionD(allocator, state);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vf1_room_0", .x = 240, .y = 264, .choices = &.{} },
        .{ .want = null, .x = 160, .y = 168, .choices = &.{} },
    });
    try interactFacing(state, .up, &.{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "world_d", .x = 184, .y = 312, .choices = &.{} },
        .{ .want = "vd1_room_0", .x = 608, .y = 400, .choices = &.{} },
        .{ .want = null, .x = 376, .y = 464, .choices = &.{} },
    });
    try interactFacing(state, .up, &.{1});
    try drainStoryAndEvents(state, "vd1_room_0", &.{});
    try walkContinuousHop(allocator, state, "vd1_room_6", 544, 448, &.{});
    try walkContinuousHop(allocator, state, null, 128, 120, &.{});
    try interactFacing(state, .up, &.{0});
    for (state.combat.progress.party.items()) |member| {
        try std.testing.expectEqual(member.max_hp, member.hp);
        try std.testing.expectEqual(member.max_rune_charges, member.rune_charges);
    }
    try walkContinuousHop(allocator, state, "vd1_room_0", 184, 224, &.{});
    try walkContinuousHop(allocator, state, "vd1_room_4", 128, 128, &.{});
    try walkContinuousHop(allocator, state, null, 240, 120, &.{});
    try interactService(state, .up);
    for (state.combat.progress.party.items(), 0..) |member, index| {
        while (member.inventory.count() < member.inventory.slots.len) {
            try buyStockItem(state, .mega_medicine, index);
        }
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkContinuousHop(allocator, state, "vd1_room_0", 184, 224, &.{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "world_d", .x = 384, .y = 592, .choices = &.{} },
        .{ .want = "vf1_room_0", .x = 240, .y = 264, .choices = &.{} },
        .{ .want = null, .x = 160, .y = 184, .choices = &.{} },
    });
    try interactFacing(state, .up, &.{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = null, .x = 312, .y = 200, .choices = &.{} },
        .{ .want = "vf1_room_1", .x = 312, .y = 184, .choices = &.{0} },
        .{ .want = "vf1_room_2", .x = 168, .y = 64, .choices = &.{} },
        .{ .want = "vf1_room_3", .x = 96, .y = 64, .choices = &.{} },
        .{ .want = "vf1_room_4", .x = 200, .y = 48, .choices = &.{} },
        .{ .want = "vf1_room_5", .x = 208, .y = 64, .choices = &.{} },
        .{ .want = "vf1_room_6", .x = 136, .y = 104, .choices = &.{} },
        .{ .want = "vf1_room_7", .x = 184, .y = 48, .choices = &.{} },
        .{ .want = "vf1_room_8", .x = 40, .y = 240, .choices = &.{} },
        .{ .want = "vf1_room_9", .x = 8, .y = 360, .choices = &.{} },
        .{ .want = "vf1_room_10", .x = 144, .y = 344, .choices = &.{} },
        .{ .want = "world_f", .x = 176, .y = 240, .choices = &.{} },
        .{ .want = "vf3_room_0", .x = 608, .y = 376, .choices = &.{} },
        .{ .want = "vf3_room_1", .x = 248, .y = 232, .choices = &.{} },
        .{ .want = "vf3_room_2", .x = 40, .y = 264, .choices = &.{} },
        .{ .want = "vf1_room_8", .x = 136, .y = 264, .choices = &.{0} },
        .{ .want = null, .x = 16, .y = 368, .choices = &.{} },
        .{ .want = "vf1_room_9", .x = 8, .y = 360, .choices = &.{} },
        .{ .want = "vf1_room_10", .x = 144, .y = 344, .choices = &.{} },
        .{ .want = "world_f", .x = 176, .y = 240, .choices = &.{} },
        .{ .want = "vf3_room_0", .x = 608, .y = 376, .choices = &.{} },
        .{ .want = "world_f", .x = 200, .y = 384, .choices = &.{} },
    });
    try finishDragonFlight(state, "vf2_room_0");
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vf2_room_1", .x = 344, .y = 104, .choices = &.{} },
        .{ .want = "vf2_room_3", .x = 408, .y = 248, .choices = &.{} },
        .{ .want = "vf2_room_4", .x = 104, .y = 32, .choices = &.{} },
        .{ .want = "vf2_room_8", .x = 160, .y = 32, .choices = &.{} },
        .{ .want = "vf2_room_9", .x = 8, .y = 152, .choices = &.{} },
        .{ .want = null, .x = 304, .y = 128, .choices = &.{} },
        .{ .want = "vf2_room_10", .x = 168, .y = 32, .choices = &.{} },
        .{ .want = "vf4_room_0", .x = 224, .y = 24, .choices = &.{} },
        .{ .want = "vf2_room_10", .x = 240, .y = 352, .choices = &.{ 1, 0 } },
        .{ .want = "vf2_room_9", .x = 104, .y = 344, .choices = &.{} },
        .{ .want = "vf2_room_8", .x = 368, .y = 96, .choices = &.{} },
        .{ .want = "vf2_room_4", .x = 152, .y = 344, .choices = &.{} },
        .{ .want = "vf2_room_3", .x = 224, .y = 312, .choices = &.{} },
        .{ .want = "vf2_room_1", .x = 224, .y = 32, .choices = &.{} },
        .{ .want = "vf2_room_0", .x = 8, .y = 64, .choices = &.{} },
        .{ .want = "world_f", .x = 152, .y = 144, .choices = &.{} },
    });
    try finishDragonFlight(state, "vf3_room_0");
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vf3_room_1", .x = 248, .y = 232, .choices = &.{} },
        .{ .want = "vf3_room_2", .x = 40, .y = 264, .choices = &.{} },
        .{ .want = null, .x = 184, .y = 184, .choices = &.{} },
    });
    try interactFacing(state, .up, &.{});
    try drainStoryAndEvents(state, "va9_room_0", &.{});
    for (0..32) |_| {
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (state.field_event != null) _ = try drainFieldEvent(state, &.{});
        if (scenarioBitSet(state, 210, 2)) break;
    } else return error.TigerwolfArrivalTimeout;
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "va9_room_1", .x = 184, .y = 368, .choices = &.{} },
        .{ .want = null, .x = 280, .y = 184, .choices = &.{} },
    });
    // Step right inside va9_room_1 trigger zone for pressed_mask right (0x2000).
    var va9_cursor: usize = 0;
    try std.testing.expect(try walkStep(state, .right, &.{}, &va9_cursor) or scenarioBitSet(state, 210, 4));
    if (state.field_event != null) _ = try drainFieldEvent(state, &.{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "va9_room_0", .x = 248, .y = 32, .choices = &.{} },
        .{ .want = "vf3_room_2", .x = 184, .y = 368, .choices = &.{} },
        .{ .want = "vf3_room_1", .x = 184, .y = 120, .choices = &.{} },
        .{ .want = "vf3_room_2", .x = 40, .y = 264, .choices = &.{} },
        .{ .want = null, .x = 184, .y = 176, .choices = &.{} },
    });
    try interactFacing(state, .up, &.{1}); // Walk back through Seek Valley.
    try std.testing.expect(scenarioBitSet(state, 208, 128));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vf3_room_1", .x = 56, .y = 296, .choices = &.{} },
        .{ .want = "vf3_room_0", .x = 184, .y = 384, .choices = &.{} },
        .{ .want = "world_f", .x = 400, .y = 472, .choices = &.{} },
        .{ .want = "vf1_room_10", .x = 752, .y = 408, .choices = &.{} },
        .{ .want = "vf1_room_9", .x = 152, .y = 72, .choices = &.{} },
        .{ .want = "vf1_room_8", .x = 288, .y = 64, .choices = &.{} },
        .{ .want = "vf1_room_7", .x = 192, .y = 48, .choices = &.{} },
        .{ .want = "vf1_room_6", .x = 392, .y = 240, .choices = &.{} },
        .{ .want = "vf1_room_5", .x = 168, .y = 320, .choices = &.{} },
        .{ .want = "vf1_room_4", .x = 72, .y = 360, .choices = &.{} },
        .{ .want = "vf1_room_3", .x = 40, .y = 376, .choices = &.{} },
        .{ .want = "vf1_room_2", .x = 192, .y = 360, .choices = &.{} },
        .{ .want = "vf1_room_1", .x = 88, .y = 360, .choices = &.{} },
        .{ .want = "vf1_room_0", .x = 144, .y = 360, .choices = &.{} },
        .{ .want = "world_d", .x = 184, .y = 312, .choices = &.{} },
    });
    try walkFromRegionDToKaku(allocator, state);
    try restInKaku(allocator, state);
    try crossKakuToToran(allocator, state, null);

    // 4. Found the Founding-hall council -> Kasim/Northern Checkpoint -> Moravia -> Toran.
    // Return for the optional recruits after the Northern Checkpoint briefing.
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb5bg_room_1", .x = 128, .y = 168, .choices = &.{} },
        .{ .want = "vb5bg_room_7", .x = 328, .y = 328, .choices = &.{} },
        .{ .want = "vb5b1_room_0", .x = 248, .y = 224, .choices = &.{} },
        .{ .want = "vb5b1_room_6", .x = 216, .y = 56, .choices = &.{} },
        .{ .want = "vb5b2_room_0", .x = 248, .y = 224, .choices = &.{} },
        .{ .want = "vb5b2_room_4", .x = 312, .y = 56, .choices = &.{} },
        .{ .want = "vb5b3_room_4", .x = 248, .y = 224, .choices = &.{} },
    });
    try drainStoryAndEvents(state, "vb5b3_room_0", &.{1});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb5b3_room_3", .x = 200, .y = 56, .choices = &.{} },
        .{ .want = "vb5b4_room_0", .x = 248, .y = 224, .choices = &.{} },
        .{ .want = "vb5b4_room_1", .x = 8, .y = 320, .choices = &.{} },
        .{ .want = "vb5b4_room_3", .x = 8, .y = 128, .choices = &.{} },
        .{ .want = null, .x = 184, .y = 248, .choices = &.{} },
    });
    var briefing_choice: usize = 0;
    try std.testing.expect(try walkStep(state, .up, &.{1}, &briefing_choice));
    try std.testing.expectEqual(@as(usize, 1), briefing_choice);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try drainStoryAndEvents(state, "vb5b4_room_3", &.{});
    try std.testing.expect(scenarioBitSet(state, 29, 2));
    try expectPartyOrder(state, &.{"hero"});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb5b4_room_1", .x = 360, .y = 272, .choices = &.{} },
        .{ .want = "vb5b4_room_0", .x = 360, .y = 128, .choices = &.{} },
        .{ .want = "vb5b4_room_2", .x = 216, .y = 56, .choices = &.{} },
        .{ .want = "vb5b3_room_0", .x = 136, .y = 224, .choices = &.{} },
    });
    try canonical_field_input.talkToResident(allocator, state, 8, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    try finishHeadquartersPartySelectionFill(state, "tai_ho", &.{ "cleo", "hix", "tengaar", "futch" }, 6);
    try walkContinuousHop(allocator, state, null, 544, 424, &.{});
    try interactFacing(state, .left, &.{0});
    try std.testing.expectEqualStrings("vh2_room_0", currentRoomName(state));
    try drainStoryAndEvents(state, "vd7_room_0", &.{});
    for (0..32) |_| {
        if (state.mode != .field) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(state, &.{});
    }
    try finishCampaignWar(state, "northern_checkpoint", .side0_victory);
    try drainStoryAndEvents(state, "vb5b4_room_0", &.{0});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd7_room_0", .x = 264, .y = 160, .choices = &.{} },
        .{ .want = "world_h", .x = 264, .y = 40, .choices = &.{} },
        .{ .want = "vh1_room_0", .x = 712, .y = 600, .choices = &.{} },
        .{ .want = "vh1_room_1", .x = 248, .y = 224, .choices = &.{} },
        .{ .want = "vh1_room_2", .x = 8, .y = 224, .choices = &.{} },
        .{ .want = "vh1_room_3", .x = 120, .y = 40, .choices = &.{} },
        .{ .want = "vh1_room_4", .x = 216, .y = 40, .choices = &.{} },
        .{ .want = "vh1_room_7", .x = 216, .y = 40, .choices = &.{} },
        .{ .want = "vh1_room_8", .x = 120, .y = 224, .choices = &.{} },
        .{ .want = "vh1_room_9", .x = 184, .y = 488, .choices = &.{} },
        .{ .want = "vh1_room_6", .x = 72, .y = 208, .choices = &.{} },
        .{ .want = "vh1_room_15", .x = 344, .y = 568, .choices = &.{} },
        .{ .want = "vh1_room_10", .x = 128, .y = 48, .choices = &.{} },
        .{ .want = "vh1_room_11", .x = 184, .y = 48, .choices = &.{} },
        .{ .want = "vh1_room_6", .x = 72, .y = 208, .choices = &.{} },
        .{ .want = "vh1_room_12", .x = 72, .y = 232, .choices = &.{} },
        .{ .want = "vh1_room_6", .x = 296, .y = 208, .choices = &.{} },
        .{ .want = "vh1_room_13", .x = 328, .y = 216, .choices = &.{} },
    });
    try drainStoryAndEvents(state, "vh1_room_5", &.{});
    try drainStoryAndEvents(state, "world_h", &.{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd7_room_0", .x = 768, .y = 792, .choices = &.{} },
        .{ .want = "world_d", .x = 264, .y = 552, .choices = &.{0} },
    });
    for ([_]usize{ 82, 83 }) |index| {
        try std.testing.expect(state.combat.progress.story.scenario.?.recruit_flags[index] & 1 != 0);
    }
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd6_room_0", .x = 392, .y = 472, .choices = &.{} },
        .{ .want = "vd6_room_1", .x = 312, .y = 528, .choices = &.{} },
        .{ .want = "vd6_room_2", .x = 72, .y = 96, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 384, 168, .up, &.{0}, 94); // Ivanov
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd6_room_1", .x = 72, .y = 448, .choices = &.{} },
        .{ .want = "vd6_room_0", .x = 232, .y = 416, .choices = &.{} },
        .{ .want = "world_d", .x = 312, .y = 720, .choices = &.{} },
    });
    try walkContinuousHop(allocator, state, "vd1_room_0", 608, 400, &.{});
    try talkToRecruit(allocator, state, 312, 488, .up, &.{0}, 98); // Qlon
    try walkContinuousHop(allocator, state, "vd1_room_2", 120, 312, &.{});
    try talkToRecruit(allocator, state, 192, 120, .up, &.{0}, 104); // Chapman
    try std.testing.expectEqualStrings("vd1_room_0", currentRoomName(state));
    try walkContinuousHop(allocator, state, "vd1_room_3", 256, 136, &.{});
    try talkToRecruit(allocator, state, 184, 112, .up, &.{0}, 99); // Jeane
    try std.testing.expectEqualStrings("vd1_room_0", currentRoomName(state));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd1_room_4", .x = 128, .y = 128, .choices = &.{} },
        .{ .want = null, .x = 240, .y = 120, .choices = &.{} },
    });
    try interactService(state, .up);
    try std.testing.expectEqual(@as(usize, 6), state.combat.partyCount());
    for ([_]usize{ 1, 2, 5 }) |member| {
        const inventory = &state.combat.progress.party.at(member).inventory;
        for (0..2) |_| {
            if (inventory.count() == inventory.slots.len) break;
            try buyStockItem(state, .mega_medicine, member);
        }
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd1_room_0", .x = 184, .y = 224, .choices = &.{} },
        .{ .want = "world_d", .x = 384, .y = 592, .choices = &.{} },
        .{ .want = "ve4_room_0", .x = 376, .y = 632, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 256, 448, .up, &.{ 0, 0 }, 81); // Kirke
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "world_e", .x = 368, .y = 696, .choices = &.{} },
        .{ .want = "ve1_room_0", .x = 576, .y = 320, .choices = &.{} },
        .{ .want = null, .x = 648, .y = 392, .choices = &.{} },
    });
    // Marco appears at castle tier three, after the earlier Warrior's Village visit.
    try finishCoinProfitGame(state, .up);
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[103] & 3);
    try walkContinuousHop(allocator, state, "ve1_room_5", 152, 536, &.{});
    try talkToRecruit(allocator, state, 264, 104, .up, &.{0}, 87); // Window
    try std.testing.expect(!carriesPartyItem(state, .window_crystal));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve1_room_0", .x = 184, .y = 304, .choices = &.{} },
        .{ .want = "world_e", .x = 344, .y = 704, .choices = &.{} },
        .{ .want = "ve2_room_0", .x = 272, .y = 304, .choices = &.{} },
        .{ .want = "ve2_room_1", .x = 384, .y = 432, .choices = &.{} },
    });
    try std.testing.expect(carriesPartyItem(state, .war_scroll));
    try canonical_field_input.talkToResident(allocator, state, 1, &.{});
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[93] & 3);
    try std.testing.expect(!carriesPartyItem(state, .war_scroll));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve2_room_0", .x = 328, .y = 512, .choices = &.{} },
        .{ .want = "world_e", .x = 384, .y = 728, .choices = &.{} },
        .{ .want = "ve4_room_0", .x = 648, .y = 192, .choices = &.{} },
        .{ .want = "world_d", .x = 368, .y = 40, .choices = &.{} },
    });
    try walkFromRegionDToKaku(allocator, state);
    try restInKaku(allocator, state);
    try crossKakuToToran(allocator, state, null);
}

fn buyGregminsterSupplies(allocator: std.mem.Allocator, state: *journey.State) !void {
    try attachGregminsterEarthRune(allocator, state);
    try replay_recruitment.clearPackSpace(state, state.combat.partyCount(), 5);
    try walkContinuousHop(allocator, state, "vac_room_6", 1088, 608, &.{});
    try walkContinuousHop(allocator, state, null, 408, 152, &.{});
    try interactService(state, .up);
    const armor = [_]struct { member: usize, item: field.items.Id, slot: battle.systems.EquipmentSlot }{
        .{ .member = 1, .item = .dragon_armor, .slot = .body },
        .{ .member = 2, .item = .earth_shield, .slot = .shield },
        .{ .member = 5, .item = .master_robe, .slot = .body },
    };
    for (armor) |gear| {
        try sellExcessDropsAtShop(state, gear.member, 7, true);
        const inventory = state.combat.progress.party.at(gear.member).inventory;
        if (inventory.count() < inventory.slots.len) try buyStockItem(state, gear.item, gear.member);
    }
    const confirm: pause_menu.Input = .{ .field = .{ .action = true } };
    const down: pause_menu.Input = .{ .field = .{ .menu_direction = .down } };
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    while (state.menu.selected != .equipment) _ = try state.tickWithFieldEvents(down, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    for (armor) |gear| {
        while (state.menu.member != gear.member) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        while (state.menu.equipment_slot != gear.slot) _ = try state.tickWithFieldEvents(down, .{});
        const index = for (state.combat.progress.party.at(gear.member).inventory.slots, 1..) |item, slot| {
            if (item != null and item.?.id == gear.item) break slot;
        } else continue;
        _ = try state.tickWithFieldEvents(confirm, .{});
        for (0..index) |_| _ = try state.tickWithFieldEvents(down, .{});
        _ = try state.tickWithFieldEvents(confirm, .{});
        try std.testing.expectEqual(state.combat.gearIndex(gear.item), state.combat.characterAt(gear.member).loadout.get(gear.slot));
        _ = try state.tickWithFieldEvents(confirm, .{});
    }
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try walkContinuousHop(allocator, state, "vac_room_0", 408, 272, &.{});
    try walkContinuousHop(allocator, state, "vac_room_6", 1008, 608, &.{});
    try walkContinuousHop(allocator, state, null, 88, 152, &.{});
    try interactService(state, .up);
    for (state.combat.progress.party.items(), 0..) |member, slot| {
        if (member.hp == 0) continue;
        try sellExcessDropsAtShop(state, slot, 5, true);
        const revival_items: usize = if (state.combat.partyRow(slot) == .front) 4 else 2;
        for (0..revival_items) |_| {
            if (member.inventory.count() == member.inventory.slots.len) break;
            try buyStockItem(state, .sacrificial_buddha, slot);
        }
        if (slot != 0) while (member.inventory.count() < member.inventory.slots.len) {
            try buyStockItem(state, .mega_medicine, slot);
        };
    }
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try walkContinuousHop(allocator, state, "vac_room_0", 88, 272, &.{});
}

fn attachGregminsterEarthRune(allocator: std.mem.Allocator, state: *journey.State) !void {
    if (state.combat.rune(3) != null) return;
    const crystal = find: for (state.combat.progress.party.items(), 0..) |member, owner| {
        for (member.inventory.slots[0..member.inventory.count()], 0..) |entry, slot| {
            if (entry.?.id == .earth_crystal) break :find .{ .owner = owner, .slot = slot };
        }
    } else return;
    try walkContinuousHop(allocator, state, "vac_room_8", 1200, 584, &.{});
    try walkContinuousHop(allocator, state, null, 184, 120, &.{});
    try interactService(state, .up);
    try std.testing.expectEqual(.rune_service, state.menu.phase);
    const confirm: pause_menu.Input = .{ .field = .{ .action = true } };
    const right: pause_menu.Input = .{ .right = true };
    while (state.menu.member != 3) _ = try state.tickWithFieldEvents(right, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    while (state.menu.member != crystal.owner) _ = try state.tickWithFieldEvents(right, .{});
    while (state.menu.slot != crystal.slot) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    _ = try state.tickWithFieldEvents(right, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    try std.testing.expect(state.combat.hasRune(3, "earth"));
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try walkContinuousHop(allocator, state, "vac_room_0", 184, 240, &.{});
}

fn restOutsideGregminster(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vad_room_10", .x = 312, .y = 744, .choices = &.{} },
        .{ .want = "vac_room_0", .x = 184, .y = 232, .choices = &.{} },
        .{ .want = "world_z", .x = 808, .y = 872, .choices = &.{} },
        .{ .want = "vz2_room_0", .x = 832, .y = 408, .choices = &.{} },
        .{ .want = "vz2_room_4", .x = 288, .y = 544, .choices = &.{} },
        .{ .want = null, .x = 112, .y = 272, .choices = &.{} },
    });
    try interactFacing(state, .up, &.{0});
    for (state.combat.progress.party.items()) |member| {
        try std.testing.expectEqual(member.max_hp, member.hp);
        try std.testing.expectEqual(member.max_rune_charges, member.rune_charges);
    }
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vz2_room_0", .x = 120, .y = 368, .choices = &.{} },
        .{ .want = "world_z", .x = 248, .y = 624, .choices = &.{} },
        .{ .want = "vac_room_0", .x = 584, .y = 384, .choices = &.{} },
    });
    try buyGregminsterSupplies(allocator, state);
    try walkContinuousHop(allocator, state, "vac_room_17", 808, 48, &.{});
    try walkContinuousHop(allocator, state, "vad_room_0", 184, 48, &.{});
}

fn walkImperialPalaceHall(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vad_room_1", .x = 312, .y = 96, .choices = &.{} },
        .{ .want = null, .x = 280, .y = 352, .choices = &.{} },
        .{ .want = "vad_room_2", .x = 40, .y = 88, .choices = &.{} },
        .{ .want = "vad_room_3", .x = 584, .y = 24, .choices = &.{} },
        .{ .want = null, .x = 280, .y = 344, .choices = &.{} },
        .{ .want = null, .x = 280, .y = 200, .choices = &.{} },
        .{ .want = "vad_room_5", .x = 280, .y = 24, .choices = &.{} },
        .{ .want = null, .x = 232, .y = 512, .choices = &.{} },
        .{ .want = null, .x = 232, .y = 320, .choices = &.{} },
        .{ .want = null, .x = 232, .y = 208, .choices = &.{} },
        .{ .want = "vad_room_6", .x = 56, .y = 24, .choices = &.{} },
        .{ .want = null, .x = 920, .y = 224, .choices = &.{} },
        .{ .want = null, .x = 808, .y = 144, .choices = &.{} },
        .{ .want = null, .x = 616, .y = 144, .choices = &.{} },
        .{ .want = null, .x = 424, .y = 144, .choices = &.{} },
        .{ .want = null, .x = 200, .y = 144, .choices = &.{} },
        .{ .want = "vad_room_7", .x = 40, .y = 32, .choices = &.{} },
    });
}

noinline fn playShasarazadeBeforeFinalCouncil(allocator: std.mem.Allocator, state: *journey.State) !void {
    try playShasarazadeWar(allocator, state);
    try playShasarazadeFortress(allocator, state);
}

noinline fn playShasarazadeWar(allocator: std.mem.Allocator, state: *journey.State) !void {
    // 5. Return Viktor & rescue preparations -> Shasarazade -> Sonya / Fortress -> Gregminster.
    try walkFromToranDockToCouncil(allocator, state);
    try std.testing.expectEqualStrings("vb5c4_room_0", currentRoomName(state));
    try walkContinuousHop(allocator, state, null, 400, 376, &.{});
    try interactFacing(state, .up, &.{1});
    try drainStoryAndEvents(state, "vb5cg_room_2", &.{});
    try drainStoryAndEvents(state, "vb5c4_room_0", &.{});
    try drainStoryAndEvents(state, "vb5cg_room_3", &.{});
    try drainStoryAndEvents(state, "vb9_room_0", &.{});
    try drainStoryAndEvents(state, "vb5c3_room_2", &.{});
    try drainStoryAndEvents(state, "vb5cg_room_2", &.{});
    try drainStoryAndEvents(state, "vb5c3_room_0", &.{});
    try drainStoryAndEvents(state, "vb5c4_room_3", &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    try drainStoryAndEvents(state, "vb5c4_room_3", &.{});
    try std.testing.expect(scenarioBitSet(state, 31, 32));
    try expectPartyOrder(state, &.{"hero"});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb5c4_room_1", .x = 360, .y = 272, .choices = &.{} },
        .{ .want = "vb5c4_room_0", .x = 360, .y = 128, .choices = &.{} },
    });
    try openCouncilPartySelection(allocator, state, true);
    try finishHeadquartersPartySelectionFill(state, "tai_ho", &.{ "cleo", "hix", "tengaar", "futch" }, 6);
    try walkFromExpandedCouncilToDock(allocator, state);
    try drainStoryAndEvents(state, "vb5c4_room_0", &.{});
    try drainStoryAndEvents(state, null, &.{1});
    try finishCampaignWar(state, "shasarazade", .side0_victory);
    try std.testing.expectEqualStrings("vs2_room_0", currentRoomName(state));
}

noinline fn playShasarazadeFortress(allocator: std.mem.Allocator, state: *journey.State) !void {
    try std.testing.expectEqualStrings("vs2_room_0", currentRoomName(state));
    if (state.combat.partyRow(0) == .front and state.combat.partyRow(3) == .back) {
        try swapFieldFormation(state, state.combat.formationSlot(0), state.combat.formationSlot(3));
        try std.testing.expectEqual(.back, state.combat.partyRow(0));
    }
    try walkContinuousHop(allocator, state, null, 344, 184, &.{});
    try stepToCoord(state, .up);
    try std.testing.expectEqualStrings("vs1_room_1", currentRoomName(state));
    try walkContinuousHop(allocator, state, null, 160, 208, &.{});
    try stepToCoord(state, .left);
    try std.testing.expectEqualStrings("vs1_room_2", currentRoomName(state));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vs1_room_3", .x = 280, .y = 536, .choices = &.{} },
        .{ .want = "vs1_room_4", .x = 8, .y = 256, .choices = &.{} },
        .{ .want = "vs1_room_5", .x = 296, .y = 432, .choices = &.{} },
        .{ .want = "vs1_room_6", .x = 8, .y = 304, .choices = &.{} },
        .{ .want = null, .x = 152, .y = 280, .choices = &.{} },
        .{ .want = null, .x = 152, .y = 320, .choices = &.{} },
        .{ .want = "vs1_room_5", .x = 304, .y = 40, .choices = &.{} },
        .{ .want = "vs1_room_4", .x = 8, .y = 72, .choices = &.{} },
        .{ .want = "vs1_room_3", .x = 304, .y = 80, .choices = &.{} },
        .{ .want = "vs1_room_2", .x = 8, .y = 136, .choices = &.{} },
        .{ .want = null, .x = 208, .y = 208, .choices = &.{} },
    });
    var sonya_choice: usize = 0;
    try std.testing.expect(try walkStep(state, .up, &.{0}, &sonya_choice));
    try std.testing.expectEqual(@as(usize, 1), sonya_choice);
    try std.testing.expectEqual(journey.Mode.battle, state.mode);
    try finishBattleWithInput(state, .travel);
    _ = try drainFieldEvent(state, &.{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = null, .x = 208, .y = 208, .choices = &.{} },
        .{ .want = "vs1_room_1", .x = 248, .y = 152, .choices = &.{} },
    });
    try walkContinuousHop(allocator, state, null, 184, 320, &.{});
    try stepToCoord(state, .down);
    try std.testing.expectEqualStrings("vs2_room_0", currentRoomName(state));
    try drainStoryAndEvents(state, "vb5cg_room_0", &.{});
    try crossToranToKaku(allocator, state);
    try restInKaku(allocator, state);
    const rested_hero = state.combat.progress.party.at(0).*;
    try std.testing.expectEqual(rested_hero.max_rune_charges, rested_hero.rune_charges);
    try crossKakuToToran(allocator, state, "vb5cg_room_0");
}

noinline fn playFinalCouncilToCredits(allocator: std.mem.Allocator, state: *journey.State, expect_full_roster: bool) !void {
    try walkFromToranDockToCouncil(allocator, state);
    const point: ReplayCheckpoint = if (expect_full_roster) .final_full else .final_partial;
    try point.capture(state);
    try playFromFinalCouncil(allocator, state, expect_full_roster);
}

pub noinline fn playFromFinalCouncil(allocator: std.mem.Allocator, state: *journey.State, expect_full_roster: bool) !void {
    if (expect_full_roster) {
        const sc_pre = state.field_state.progress.story.scenario.?;
        const living = sc_pre.recruitCount();
        if (living != 107) {
            std.debug.print("Before Gremio's revival: {d}/107 living recruits, missing recruit slots (excluding Gremio):", .{living});
            for (sc_pre.recruit_flags, 0..) |flags, slot| {
                if (slot != 2 and flags & 3 != 1) std.debug.print(" {d}", .{slot});
            }
            std.debug.print("\n", .{});
        }
        try std.testing.expectEqual(@as(u8, 107), living);
        try std.testing.expectEqual(@as(u8, 2), sc_pre.recruit_flags[2] & 3);
        try std.testing.expectEqual(@as(u8, 1), sc_pre.recruit_flags[6] & 3);
    }

    // 6. Final council -> Gregminster siege war -> Imperial Palace -> Escape -> Both endings.
    try std.testing.expectEqualStrings("vb5c4_room_0", currentRoomName(state));
    try walkContinuousHop(allocator, state, null, 400, 376, &.{});
    try interactFacing(state, .up, &.{1});
    try drainStoryAndEvents(state, "vb5c4_room_8", &.{});
    try drainStoryAndEvents(state, "vb5cc_room_3", &.{});
    try drainStoryAndEvents(state, "vb5bg_room_0", &.{});
    try drainStoryAndEvents(state, "vb5c4_room_0", &.{});
    try std.testing.expect(scenarioBitSet(state, 32, 64));
    if (expect_full_roster) {
        const sc_post = state.field_state.progress.story.scenario.?;
        try std.testing.expectEqual(@as(u8, 108), sc_post.recruitCount());
        try std.testing.expectEqual(@as(u8, 1), sc_post.recruit_flags[2] & 3);
    }
    try walkContinuousHop(allocator, state, null, 400, 376, &.{});
    try interactFacing(state, .up, &.{1});
    try drainStoryAndEvents(state, "vaad_room_1", &.{});
    try drainStoryAndEvents(state, "vaad_room_0", &.{});
    try drainStoryAndEvents(state, "vaad_room_1", &.{});
    try drainStoryAndEvents(state, "vaad_room_0", &.{0});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try finishCampaignWar(state, "gregminster", .side0_victory);
    try drainStoryAndEvents(state, "vac_room_0", &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try expectPartyOrder(state, &.{ "hero", "viktor", "flik" });
    try finishHeadquartersPartySelectionFill(state, "viktor", &.{ "tengaar", "cleo", "ronnie", "futch" }, 6);
    try std.testing.expectEqual(@as(usize, 6), state.combat.partyCount());
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expect(scenarioBitSet(state, 25, 1 | 2));
    try std.testing.expectEqual(@as(i32, 800), state.field_state.y);
    if (state.combat.partyRow(0) == .front and state.combat.partyRow(5) == .back) {
        try swapFieldFormation(state, state.combat.formationSlot(0), state.combat.formationSlot(5));
        try std.testing.expectEqual(.front, state.combat.partyRow(5));
    }
    try buyGregminsterSupplies(allocator, state);
    try walkContinuousHop(allocator, state, "vac_room_17", 808, 48, &.{});
    try drainStoryAndEvents(state, "vad_room_0", &.{});
    try restOutsideGregminster(allocator, state);
    try walkImperialPalaceHall(allocator, state);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vad_room_6", .x = 56, .y = 576, .choices = &.{} },
        .{ .want = "vad_room_5", .x = 920, .y = 232, .choices = &.{} },
        .{ .want = "vad_room_3", .x = 232, .y = 616, .choices = &.{} },
        .{ .want = "vad_room_2", .x = 32, .y = 472, .choices = &.{} },
        .{ .want = "vad_room_1", .x = 472, .y = 232, .choices = &.{} },
        .{ .want = "vad_room_0", .x = 280, .y = 832, .choices = &.{} },
    });
    try restOutsideGregminster(allocator, state);
    try walkImperialPalaceHall(allocator, state);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = null, .x = 416, .y = 384, .choices = &.{} },
        .{ .want = "vad_room_8", .x = 728, .y = 24, .choices = &.{} },
        .{ .want = "vad_room_9", .x = 184, .y = 24, .choices = &.{} },
        .{ .want = null, .x = 152, .y = 440, .choices = &.{} },
    });
    try drainStoryAndEvents(state, "vad_room_9", &.{});
    try std.testing.expectEqualStrings(try canonical_combat.storyBattleId(state, .{ .area = "vzv", .enemy_count = 3 }), state.combat.content.encounters[state.combat.encounter].id);
    try std.testing.expectEqual(.victory, state.combat.phase);
    try std.testing.expect(scenarioBitSet(state, 26, 8));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vad_room_8", .x = 152, .y = 1000, .choices = &.{} },
        .{ .want = "vad_room_7", .x = 264, .y = 1296, .choices = &.{} },
        .{ .want = "vad_room_6", .x = 728, .y = 352, .choices = &.{1} },
        .{ .want = "vad_room_5", .x = 920, .y = 232, .choices = &.{} },
    });
    try drainStoryAndEvents(state, "vac_room_16", &.{1});

    try drainStoryAndEvents(state, "vac_room_15", &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expectEqual(journey.Mode.ending, state.mode);
    try std.testing.expectEqualStrings("ending:main", state.scripted_battle.?.request.id);
    const ending = state.active_ending.?;
    if (expect_full_roster) {
        try std.testing.expectEqual(@as(u8, 108), ending.census.recruited);
        try std.testing.expectEqual(@as(u8, 0), ending.census.absent);
        try std.testing.expectEqual(@as(u8, 0), ending.census.lost_alternate);
        try std.testing.expectEqual(@as(u8, 1), ending.recruit_flags[2] & 3);
        try std.testing.expectEqual(@as(u8, 1), ending.recruit_flags[6] & 3);
    } else {
        try std.testing.expect(ending.census.recruited < 108);
        try std.testing.expect(ending.census.absent > 0);
        try std.testing.expectEqual(@as(u8, 2), ending.recruit_flags[2] & 3);
        try std.testing.expectEqual(@as(u8, 2), ending.recruit_flags[6] & 3);
    }
    const confirms = ending.parsed.value.bounded_ending.main_ending_phases + 1;
    for (0..confirms) |_| _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
    try std.testing.expectEqual(journey.Mode.field, state.mode);
    try std.testing.expect(state.active_ending == null and state.scripted_battle == null);
}
