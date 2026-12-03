const std = @import("std");
const field = @import("field");
const journey = @import("journey");
const pause_menu = @import("pause_menu");
const canonical_combat = @import("../canonical/combat.zig");
const finishBattleWithInput = canonical_combat.finishBattleWithInput;
const canonical_field_input = @import("../canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkStep = canonical_field_input.walkStep;
const walkTo = canonical_field_input.walkTo;
const interactFacing = canonical_field_input.interactFacing;
const stepToCoord = canonical_field_input.stepToCoord;
const canonical_party = @import("../canonical/party.zig");
const carriesPartyItem = canonical_party.carriesPartyItem;
const finishHeadquartersPartySelection = canonical_party.finishHeadquartersPartySelection;
const makeRoomForRecruit = canonical_party.makeRoomForRecruit;
const canonical_routes = @import("../canonical/routes.zig");
const sailBoat = canonical_routes.sailBoat;
const sailToranToRegionG = canonical_routes.sailToranToRegionG;
const finishDragonFlight = canonical_routes.finishDragonFlight;
const canonical_services = @import("../canonical/services.zig");
const finishKarutaWinGame = canonical_services.finishKarutaWinGame;
const interactService = canonical_services.interactService;
const buyStockItem = canonical_services.buyStockItem;
const canonical_travel_input = @import("../canonical/travel_input.zig");
const walkThroughEncounters = canonical_travel_input.walkThroughEncounters;
const drainStoryAndEvents = canonical_travel_input.drainStoryAndEvents;
const walkContinuousHop = canonical_travel_input.walkContinuousHop;
const talkToRecruit = canonical_travel_input.talkToRecruit;
const replay_travel = @import("travel.zig");
const finishHeadquartersPartySelectionFill = replay_travel.finishHeadquartersPartySelectionFill;
const crossKakuToToran = replay_travel.crossKakuToToran;
const walkFromToranDockToCouncil = replay_travel.walkFromToranDockToCouncil;
const walkFromExpandedCouncilToDock = replay_travel.walkFromExpandedCouncilToDock;
const crossRegionDToToran = replay_travel.crossRegionDToToran;
const restInKaku = replay_travel.restInKaku;
const crossToranToRegionD = replay_travel.crossToranToRegionD;
const crossToranToKaku = replay_travel.crossToranToKaku;
const sailKirovToToran = replay_travel.sailKirovToToran;
const sellExcessDropsAtShop = replay_travel.sellExcessDropsAtShop;
const ContinuousHop = replay_travel.ContinuousHop;
const walkContinuousRoute = replay_travel.walkContinuousRoute;
const walkToNeclordTowerEntry = replay_travel.walkToNeclordTowerEntry;
const walkToNeclordTowerTop = replay_travel.walkToNeclordTowerTop;
const walkOutOfNeclordTower = replay_travel.walkOutOfNeclordTower;

pub fn openCouncilPartySelection(allocator: std.mem.Allocator, state: *journey.State, expanded: bool) !void {
    try walkContinuousHop(allocator, state, null, if (expanded) 88 else 544, if (expanded) 88 else 424, &.{});
    try interactFacing(state, if (expanded) .up else .left, &.{});
    try std.testing.expect(scenarioBitSet(state, 44, 2));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{0});
    try std.testing.expect(state.party_selection != null);
}

pub fn selectRecruitParty(allocator: std.mem.Allocator, state: *journey.State, needed_members: []const []const u8, open_slots: usize) !void {
    try walkFromToranDockToCouncil(allocator, state);
    try openCouncilPartySelection(allocator, state, true);
    var view: journey.party_selection.View = .{};
    while (true) {
        const roster = try view.read(state);
        const departing = find: for (roster.active) |member| {
            if (!roster.ejectable(member)) continue;
            for (needed_members) |needed| {
                if (std.mem.eql(u8, member, needed)) break;
            } else break :find member;
        } else break;
        try makeRoomForRecruit(state, departing);
    }
    var party_size = state.combat.partyCount();
    for (needed_members) |needed| {
        if (for (state.combat.progress.party.items()) |member| {
            if (std.mem.eql(u8, member.id, needed)) break false;
        } else true) party_size += 1;
    }
    try std.testing.expect(party_size + open_slots <= 6);
    try finishHeadquartersPartySelectionFill(state, needed_members[0], needed_members[1..], party_size);
}

pub fn recruitKakuAndSeika(allocator: std.mem.Allocator, state: *journey.State) !void {
    try selectRecruitParty(allocator, state, &.{ "juppo", "lepant" }, 2);
    try crossToranToKaku(allocator, state);
    try talkToRecruit(allocator, state, 504, 144, .up, &.{0}, 76); // Meg
    try walkContinuousHop(allocator, state, "vb2_room_5", 472, 368, &.{});
    try talkToRecruit(allocator, state, 112, 160, .up, &.{0}, 92); // Sergei
    try walkContinuousHop(allocator, state, "vb2_room_0", 184, 240, &.{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "world_b", .x = 280, .y = 48, .choices = &.{} },
        .{ .want = "vb1_room_0", .x = 768, .y = 160, .choices = &.{} },
        .{ .want = "vb1_room_1", .x = 240, .y = 352, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 112, 136, .up, &.{0}, 89); // Onil
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb1_room_0", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "vb1_room_4", .x = 208, .y = 560, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 392, 88, .up, &.{0}, 46); // Marie
    try talkToRecruit(allocator, state, 80, 168, .up, &.{}, 62); // Sheena
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb1_room_0", .x = 248, .y = 240, .choices = &.{} },
        .{ .want = "vb1_room_5", .x = 392, .y = 144, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 104, 176, .up, &.{1}, 60); // Apple
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb1_room_0", .x = 208, .y = 448, .choices = &.{} },
        .{ .want = "world_b", .x = 184, .y = 616, .choices = &.{} },
        .{ .want = "va6_room_2", .x = 768, .y = 80, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 80, 104, .up, &.{0}, 105); // Chandler
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "world_b", .x = 24, .y = 232, .choices = &.{} },
        .{ .want = "vb2_room_0", .x = 648, .y = 328, .choices = &.{} },
    });
    try crossKakuToToran(allocator, state, null);
}

fn walkToKoboldVillage(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb6_room_1", .x = 488, .y = 56, .choices = &.{} },
        .{ .want = "vb6_room_2", .x = 488, .y = 208, .choices = &.{} },
        .{ .want = "vb6_room_3", .x = 360, .y = 32, .choices = &.{} },
        .{ .want = "vb6_room_2", .x = 8, .y = 144, .choices = &.{} },
        .{ .want = "vb6_room_3", .x = 360, .y = 272, .choices = &.{} },
        .{ .want = "vb6_room_4", .x = 360, .y = 280, .choices = &.{} },
        .{ .want = "vb6_room_5", .x = 368, .y = 272, .choices = &.{} },
        .{ .want = "vb6_room_6", .x = 360, .y = 80, .choices = &.{} },
    });
}

pub fn recruitGreatForest(allocator: std.mem.Allocator, state: *journey.State) !void {
    try selectRecruitParty(allocator, state, &.{ "kirkis", "kuromimi" }, 2);
    try crossToranToKaku(allocator, state);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "world_b", .x = 280, .y = 48, .choices = &.{} },
        .{ .want = "vb6_room_0", .x = 768, .y = 728, .choices = &.{} },
        .{ .want = "vb6_room_8", .x = 80, .y = 192, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 160, 136, .up, &.{0}, 95); // Sansuke
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb6_room_0", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "vb6_room_10", .x = 144, .y = 256, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 184, 120, .up, &.{0}, 70); // Maas
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb6_room_0", .x = 184, .y = 240, .choices = &.{} },
    });
    try walkToKoboldVillage(allocator, state);
    try walkContinuousHop(allocator, state, "vb6_room_11", 200, 336, &.{});
    try talkToRecruit(allocator, state, 184, 88, .up, &.{0}, 80); // Gon
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb6_room_6", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "vb6_room_12", .x = 304, .y = 152, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 128, 160, .down, &.{ 0, 0 }, 65); // Fu Su Lu
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb6_room_6", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "world_c", .x = 360, .y = 176, .choices = &.{} },
        .{ .want = "vc5_room_0", .x = 624, .y = 528, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 88, 272, .up, &.{0}, 58); // Templeton
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "world_c", .x = 184, .y = 328, .choices = &.{} },
        .{ .want = "vb6_room_6", .x = 552, .y = 360, .choices = &.{} },
        .{ .want = "vb6_room_5", .x = 8, .y = 216, .choices = &.{} },
        .{ .want = "vb6_room_4", .x = 8, .y = 160, .choices = &.{} },
        .{ .want = "vb6_room_3", .x = 8, .y = 288, .choices = &.{} },
        .{ .want = "vb6_room_2", .x = 8, .y = 304, .choices = &.{} },
        .{ .want = "vb6_room_3", .x = 360, .y = 176, .choices = &.{} },
        .{ .want = "vb6_room_2", .x = 8, .y = 48, .choices = &.{} },
        .{ .want = "vb6_room_1", .x = 8, .y = 224, .choices = &.{} },
        .{ .want = "vb6_room_0", .x = 8, .y = 280, .choices = &.{} },
        .{ .want = "world_b", .x = 288, .y = 360, .choices = &.{} },
        .{ .want = "vb2_room_0", .x = 648, .y = 328, .choices = &.{} },
    });
    try crossKakuToToran(allocator, state, null);
}

pub fn leaveRecruitmentSlots(allocator: std.mem.Allocator, state: *journey.State, slots: usize) !void {
    try walkFromToranDockToCouncil(allocator, state);
    try openCouncilPartySelection(allocator, state, true);
    var view: journey.party_selection.View = .{};
    while (state.combat.partyCount() + slots > 6) {
        const roster = try view.read(state);
        const departing = for (0..roster.active.len) |offset| {
            const id = roster.active[roster.active.len - 1 - offset];
            if (roster.ejectable(id)) break id;
        } else return error.MissingSelectorCandidate;
        try makeRoomForRecruit(state, departing);
    }
    try finishHeadquartersPartySelection(state, null, null);
}

fn seekEnemyDrop(allocator: std.mem.Allocator, state: *journey.State, item: field.items.Id, route: [2]field.Point) !void {
    var end: usize = 0;
    for (0..2000) |_| {
        if (carriesPartyItem(state, item)) return;
        try canonical_combat.prepareWithCarriedMedicine(state, .mega_medicine);
        try canonical_combat.prepareWithCarriedMedicine(state, .medicine);
        const point = route[end];
        try walkTo(allocator, state, null, point.x, point.y, &.{});
        if (state.mode == .battle) {
            const can_drop = found: for (0..state.combat.enemyCount()) |i| {
                const drops = state.combat.enemy(i).drops orelse continue;
                for (drops) |drop| if (drop.item == item) break :found true;
            } else false;
            try finishBattleWithInput(state, if (can_drop or !state.combat.canEscape()) .travel else .retreat);
        } else end = 1 - end;
    }
    return error.RecruitmentItemNotFound;
}

pub fn recruitTeienAndAntei(allocator: std.mem.Allocator, state: *journey.State) !void {
    try selectRecruitParty(allocator, state, &.{ "cleo", "tai_ho" }, 3);
    try crossToranToRegionD(allocator, state);
    try walkContinuousHop(allocator, state, "vd2_room_0", 968, 456, &.{});
    try talkToRecruit(allocator, state, 776, 72, .up, &.{0}, 66); // Eikei
    try walkContinuousHop(allocator, state, "vd2_room_4", 144, 368, &.{});
    try talkToRecruit(allocator, state, 304, 104, .up, &.{0}, 59); // Hellion
    try walkContinuousHop(allocator, state, null, 328, 96, &.{});
    try clearPackSpace(state, 1, 8); // Keep the mirror with Hero through party changes.
    try interactFacing(state, .up, &.{}); // Blinking Mirror
    try std.testing.expect(for (state.combat.progress.party.at(0).inventory.slots) |item| {
        if (item != null and item.?.id == .blinking_mirror) break true;
    } else false);
    try walkContinuousHop(allocator, state, null, 176, 144, &.{});
    try interactFacing(state, .up, &.{0}); // Teien inn before hunting Nightmares.
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd2_room_0", .x = 184, .y = 232, .choices = &.{} },
        .{ .want = "world_d", .x = 16, .y = 128, .choices = &.{} },
    });
    if (!carriesPartyItem(state, .opal)) {
        try walkContinuousHop(allocator, state, "vd6_room_0", 392, 472, &.{});
        try walkContinuousHop(allocator, state, "vd6_room_1", 312, 528, &.{});
        try seekEnemyDrop(allocator, state, .opal, .{ .{ .x = 64, .y = 288 }, .{ .x = 416, .y = 288 } });
        try walkContinuousHop(allocator, state, "vd6_room_0", 232, 416, &.{});
        try walkContinuousHop(allocator, state, "world_d", 312, 720, &.{});
    }
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd1_room_0", .x = 608, .y = 408, .choices = &.{} },
        .{ .want = "vd1_room_6", .x = 544, .y = 448, .choices = &.{} },
        .{ .want = "vd1_room_7", .x = 48, .y = 80, .choices = &.{} },
        .{ .want = null, .x = 336, .y = 144, .choices = &.{} },
    });
    if (!scenarioBitSet(state, 161, 1)) try interactFacing(state, .up, &.{}); // Ask what Esmeralda needs.
    try talkToRecruit(allocator, state, 336, 144, .up, &.{}, 57);
    try std.testing.expect(!carriesPartyItem(state, .opal));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd1_room_6", .x = 48, .y = 88, .choices = &.{} },
        .{ .want = "vd1_room_0", .x = 184, .y = 224, .choices = &.{} },
        .{ .want = "vd1_room_2", .x = 120, .y = 304, .choices = &.{} },
        .{ .want = null, .x = 192, .y = 120, .choices = &.{} },
    });
    try interactService(state, .up);
    try sellExcessDropsAtShop(state, 0, 8, false);
    try buyStockItem(state, .toe_shoes, 0);
    const confirm: pause_menu.Input = .{ .field = .{ .action = true } };
    const down: pause_menu.Input = .{ .field = .{ .menu_direction = .down } };
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try std.testing.expectEqual(.root, state.menu.phase);
    while (state.menu.selected != .equipment) _ = try state.tickWithFieldEvents(down, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    while (state.menu.equipment_slot != .accessory_one) _ = try state.tickWithFieldEvents(down, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    const index = for (state.combat.progress.party.at(0).inventory.slots, 1..) |bag_item, i| {
        if (bag_item != null and bag_item.?.id == .toe_shoes) break i;
    } else return error.MissingToeShoes;
    for (0..index) |_| _ = try state.tickWithFieldEvents(down, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    try std.testing.expectEqual(state.combat.gearIndex(.toe_shoes), state.combat.characterAt(0).loadout.get(.accessory_one));
    _ = try state.tickWithFieldEvents(confirm, .{});
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd1_room_0", .x = 184, .y = 224, .choices = &.{} },
        .{ .want = "vd1_room_6", .x = 544, .y = 448, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 344, 144, .up, &.{0}, 61); // Mina
    try std.testing.expectEqualStrings("vd1_room_0", currentRoomName(state));
    try walkContinuousHop(allocator, state, "world_d", 384, 592, &.{});
    try crossRegionDToToran(allocator, state);
}

pub fn walkToToranSupport(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb5cg_room_1", .x = 128, .y = 168, .choices = &.{} },
        .{ .want = "vb5cg_room_2", .x = 40, .y = 328, .choices = &.{} },
    });
}

pub fn walkFromToranSupportToDock(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb5cg_room_1", .x = 296, .y = 72, .choices = &.{} },
        .{ .want = "vb5cg_room_0", .x = 192, .y = 616, .choices = &.{} },
    });
}

pub fn teleportFromToran(allocator: std.mem.Allocator, state: *journey.State, destination: []const u8) !void {
    try walkToToranSupport(allocator, state);
    try walkContinuousHop(allocator, state, null, 176, 72, &.{});
    try interactFacing(state, .up, &.{0});
    const session = state.teleport_session orelse return error.MissingTeleportMenu;
    const catalogue = journey.travel.teleport.catalogue;
    var buffer: [catalogue.max_destinations]u8 = undefined;
    const index = for (session.eligible(&buffer), 0..) |row, i| {
        if (std.mem.eql(u8, session.viki.destinations[row].id, destination)) break i;
    } else return error.TeleportDestinationLocked;
    for (0..index / catalogue.rows_per_page) |_| _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    for (0..index % catalogue.rows_per_page) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expect(state.teleport_session == null);
}

pub fn clearPackSpace(state: *journey.State, members: usize, max_items: usize) !void {
    const confirm: pause_menu.Input = .{ .field = .{ .action = true } };
    const down: pause_menu.Input = .{ .field = .{ .menu_direction = .down } };
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try std.testing.expectEqual(.root, state.menu.phase);
    while (state.menu.selected != .item) _ = try state.tickWithFieldEvents(down, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    for (0..members) |member| {
        while (state.menu.member != member) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        const inventory = &state.combat.progress.party.at(member).inventory;
        while (inventory.count() > max_items) {
            const slot = for (inventory.slots[0..inventory.count()], 0..) |entry, i| {
                const item = entry.?.id;
                if (item == .blinking_mirror or item == .sacrificial_buddha or state.combat.itemEquipped(member, i)) continue;
                if (state.field_state.item_rules.?.consumable(item)) |good| {
                    if (!good.field_usable) continue;
                }
                break i;
            } else break;
            const before = inventory.count();
            while (state.menu.slot != slot) _ = try state.tickWithFieldEvents(down, .{});
            _ = try state.tickWithFieldEvents(confirm, .{});
            _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .up } }, .{});
            _ = try state.tickWithFieldEvents(confirm, .{});
            try std.testing.expectEqual(.confirm_discard, state.menu.phase);
            _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
            _ = try state.tickWithFieldEvents(confirm, .{});
            try std.testing.expectEqual(before - 1, inventory.count());
            _ = try state.tickWithFieldEvents(confirm, .{});
        }
    }
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
}

fn returnToToranByMirror(allocator: std.mem.Allocator, state: *journey.State) !void {
    const position = owner: for (state.combat.progress.party.items(), 0..) |member, index| {
        for (member.inventory.slots[0..member.inventory.count()], 0..) |item, slot| {
            if (item.?.id == .blinking_mirror) break :owner .{ .member = index, .slot = slot };
        }
    } else return error.MissingBlinkingMirror;
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try std.testing.expectEqual(.root, state.menu.phase);
    const confirm: pause_menu.Input = .{ .field = .{ .action = true } };
    const down: pause_menu.Input = .{ .field = .{ .menu_direction = .down } };
    while (state.menu.selected != .item) _ = try state.tickWithFieldEvents(down, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    while (state.menu.member != position.member) {
        _ = try state.tickWithFieldEvents(.{ .left = state.menu.member > position.member, .right = state.menu.member < position.member }, .{});
    }
    while (state.menu.slot != position.slot) _ = try state.tickWithFieldEvents(down, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    try std.testing.expectEqualStrings("vb5cg_room_2", currentRoomName(state));
    try walkFromToranSupportToDock(allocator, state);
}

pub fn recruitMeese(allocator: std.mem.Allocator, state: *journey.State) !void {
    try leaveRecruitmentSlots(allocator, state, 1);
    try walkFromExpandedCouncilToDock(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_07"); // Village of the Dwarves
    try std.testing.expectEqualStrings("vc2_room_0", currentRoomName(state));
    try walkContinuousHop(allocator, state, "vc2_room_5", 480, 688, &.{});
    try talkToRecruit(allocator, state, 232, 168, .down, &.{0}, 69);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vc2_room_0", .x = 184, .y = 232, .choices = &.{} },
        .{ .want = "world_c", .x = 320, .y = 744, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
}

pub fn recruitRegionB(allocator: std.mem.Allocator, state: *journey.State) !void {
    try leaveRecruitmentSlots(allocator, state, 3);
    try walkFromExpandedCouncilToDock(allocator, state);
    if (!scenarioBitSet(state, 160, 1)) {
        try walkContinuousRoute(allocator, state, &.{
            .{ .want = "vb5cg_room_1", .x = 128, .y = 168, .choices = &.{} },
            .{ .want = "vb5cg_room_7", .x = 328, .y = 328, .choices = &.{} },
            .{ .want = "vb5c1_room_0", .x = 248, .y = 224, .choices = &.{} },
            .{ .want = null, .x = 456, .y = 112, .choices = &.{} },
        });
        var cursor: usize = 0;
        _ = try walkStep(state, .up, &.{0}, &cursor);
        try std.testing.expect(scenarioBitSet(state, 160, 1));
        try walkContinuousRoute(allocator, state, &.{
            .{ .want = "vb5c1_room_7", .x = 344, .y = 56, .choices = &.{} },
            .{ .want = "vb5cg_room_1", .x = 136, .y = 224, .choices = &.{} },
            .{ .want = "vb5cg_room_0", .x = 192, .y = 616, .choices = &.{} },
        });
    }
    try crossToranToKaku(allocator, state);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "world_b", .x = 280, .y = 48, .choices = &.{} },
        .{ .want = "vb1_room_0", .x = 768, .y = 160, .choices = &.{} },
        .{ .want = "vb1_room_4", .x = 208, .y = 560, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 160, 72, .up, &.{0}, 101); // Antonio
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb1_room_0", .x = 248, .y = 240, .choices = &.{} },
        .{ .want = "world_b", .x = 184, .y = 616, .choices = &.{} },
        .{ .want = "vb3_room_0", .x = 592, .y = 544, .choices = &.{} },
        .{ .want = "vb3_room_2", .x = 368, .y = 512, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 304, 128, .up, &.{0}, 47); // Lorelai
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb3_room_0", .x = 248, .y = 240, .choices = &.{} },
        .{ .want = "vb3_room_20", .x = 96, .y = 376, .choices = &.{} },
        .{ .want = "vb3_room_13", .x = 600, .y = 232, .choices = &.{} },
        .{ .want = "vb3_room_17", .x = 280, .y = 112, .choices = &.{} },
        .{ .want = "vb3_room_13", .x = 24, .y = 224, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 48, 312, .up, &.{0}, 85); // Rock
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb3_room_17", .x = 200, .y = 264, .choices = &.{} },
        .{ .want = null, .x = 168, .y = 224, .choices = &.{} },
        .{ .want = null, .x = 168, .y = 152, .choices = &.{} },
        .{ .want = null, .x = 176, .y = 152, .choices = &.{} },
        .{ .want = null, .x = 152, .y = 120, .choices = &.{} },
        .{ .want = null, .x = 152, .y = 64, .choices = &.{} },
        .{ .want = "vb3_room_13", .x = 152, .y = 56, .choices = &.{} },
        .{ .want = "vb3_room_20", .x = 360, .y = 304, .choices = &.{} },
        .{ .want = "vb3_room_0", .x = 312, .y = 336, .choices = &.{} },
        .{ .want = "world_b", .x = 232, .y = 608, .choices = &.{} },
        .{ .want = "vb4_room_0", .x = 256, .y = 568, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 432, 104, .up, &.{}, 91); // Kai
    try talkToRecruit(allocator, state, 184, 152, .up, &.{0}, 68); // Quincy
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "world_b", .x = 600, .y = 328, .choices = &.{} },
        .{ .want = "vb2_room_0", .x = 648, .y = 328, .choices = &.{} },
    });
    try crossKakuToToran(allocator, state, null);
}

pub fn recruitKnightsAndMorgan(allocator: std.mem.Allocator, state: *journey.State) !void {
    try selectRecruitParty(allocator, state, &.{ "humphrey", "tai_ho" }, 3);
    try walkFromExpandedCouncilToDock(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_23"); // Dragon Knights' Fortress
    try std.testing.expectEqualStrings("vf3_room_0", currentRoomName(state));
    try talkToRecruit(allocator, state, 384, 80, .up, &.{0}, 55); // Fuma
    try walkContinuousHop(allocator, state, "vf3_room_1", 248, 232, &.{});
    try talkToRecruit(allocator, state, 64, 136, .up, &.{}, 74); // Kreutz
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vf3_room_0", .x = 184, .y = 384, .choices = &.{} },
        .{ .want = "world_f", .x = 400, .y = 472, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_19"); // Qlon
    try std.testing.expectEqualStrings("ve2_room_0", currentRoomName(state));
    try walkContinuousHop(allocator, state, "ve2_room_1", 384, 432, &.{});
    try talkToRecruit(allocator, state, 504, 80, .right, &.{0}, 52);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve2_room_0", .x = 328, .y = 512, .choices = &.{} },
        .{ .want = "world_e", .x = 384, .y = 728, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
}

fn walkFromRikonUpstairsToWorld(allocator: std.mem.Allocator, state: *journey.State) !void {
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd3_room_3", .x = 288, .y = 72, .choices = &.{} },
        .{ .want = "vd3_room_0", .x = 184, .y = 208, .choices = &.{} },
        .{ .want = "world_d", .x = 312, .y = 48, .choices = &.{} },
    });
}

pub fn recruitRikon(allocator: std.mem.Allocator, state: *journey.State) !void {
    try selectRecruitParty(allocator, state, &.{ "flik", "tai_ho", "pahn" }, 2); // Pahn carries an urn for Jabba.
    try walkFromExpandedCouncilToDock(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_14"); // Rikon
    try std.testing.expect(carriesPartyItem(state, .nameless_urn));
    try walkContinuousHop(allocator, state, "vd3_room_1", 144, 448, &.{});
    try talkToRecruit(allocator, state, 184, 144, .up, &.{0}, 96); // Jabba
    try walkContinuousHop(allocator, state, "vd3_room_3", 520, 288, &.{});
    try std.testing.expect(scenarioBitSet(state, 161, 64));
    try talkToRecruit(allocator, state, 112, 64, .up, &.{0}, 53); // Clive
    try walkContinuousHop(allocator, state, "vd3_room_4", 280, 72, &.{});
    try walkContinuousHop(allocator, state, null, 72, 96, &.{});
    try interactFacing(state, .up, &.{}); // Lotte asks about the cat.
    try std.testing.expect(scenarioBitSet(state, 37, 128));
    try walkFromRikonUpstairsToWorld(allocator, state);
    try returnToToranByMirror(allocator, state);

    try teleportFromToran(allocator, state, "viki_destination_01"); // Kaku
    try canonical_field_input.talkToResident(allocator, state, 33, &.{}); // Lotte’s cat in Kaku.
    try std.testing.expect(scenarioBitSet(state, 43, 32));
    try crossKakuToToran(allocator, state, null);
    try teleportFromToran(allocator, state, "viki_destination_14");
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd3_room_3", .x = 520, .y = 288, .choices = &.{} },
        .{ .want = "vd3_room_4", .x = 280, .y = 72, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 72, 96, .up, &.{}, 56);
    try walkFromRikonUpstairsToWorld(allocator, state);
    try returnToToranByMirror(allocator, state);
}

pub fn recruitMooseAndCrowley(allocator: std.mem.Allocator, state: *journey.State) !void {
    try selectRecruitParty(allocator, state, &.{ "maas", "meese", "mose", "tai_ho" }, 1);
    try walkFromExpandedCouncilToDock(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_18"); // Warriors' Village
    try std.testing.expectEqualStrings("ve1_room_0", currentRoomName(state));
    try walkContinuousHop(allocator, state, "ve1_room_4", 584, 296, &.{});
    try talkToRecruit(allocator, state, 120, 192, .left, &.{0}, 72); // Moose
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve1_room_0", .x = 184, .y = 304, .choices = &.{} },
        .{ .want = "world_e", .x = 344, .y = 704, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);

    try leaveRecruitmentSlots(allocator, state, 1);
    try walkFromExpandedCouncilToDock(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_19"); // Qlon
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve2_room_3", .x = 560, .y = 80, .choices = &.{} },
        .{ .want = "ve2_room_4", .x = 120, .y = 48, .choices = &.{} },
        .{ .want = "ve2_room_6", .x = 184, .y = 112, .choices = &.{} },
        .{ .want = "ve2_room_8", .x = 648, .y = 504, .choices = &.{} },
        .{ .want = "ve2_room_11", .x = 728, .y = 496, .choices = &.{} },
        .{ .want = "ve2_room_8", .x = 248, .y = 40, .choices = &.{} },
        .{ .want = "ve2_room_12", .x = 568, .y = 232, .choices = &.{} },
        .{ .want = "ve2_room_14", .x = 216, .y = 248, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 184, 744, .down, &.{}, 64); // Crowley
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve2_room_12", .x = 120, .y = 48, .choices = &.{} },
        .{ .want = "ve2_room_8", .x = 216, .y = 32, .choices = &.{} },
        .{ .want = "ve2_room_11", .x = 536, .y = 496, .choices = &.{} },
        .{ .want = "ve2_room_8", .x = 416, .y = 48, .choices = &.{} },
        .{ .want = "ve2_room_6", .x = 56, .y = 48, .choices = &.{} },
        .{ .want = "ve2_room_4", .x = 136, .y = 32, .choices = &.{} },
        .{ .want = "ve2_room_3", .x = 216, .y = 240, .choices = &.{} },
        .{ .want = "ve2_room_0", .x = 88, .y = 488, .choices = &.{} },
        .{ .want = "world_e", .x = 384, .y = 728, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
}

pub fn recruitKasios(allocator: std.mem.Allocator, state: *journey.State) !void {
    try selectRecruitParty(allocator, state, &.{ "milich", "tai_ho" }, 0);
    try walkFromExpandedCouncilToDock(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_16"); // Scarleticia
    try std.testing.expectEqualStrings("vd6_room_0", currentRoomName(state));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd6_room_1", .x = 312, .y = 528, .choices = &.{} },
        .{ .want = "vd6_room_2", .x = 72, .y = 96, .choices = &.{} },
        .{ .want = "vd6_room_3", .x = 232, .y = 88, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 440, 344, .up, &.{}, 100); // Kasios
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd6_room_2", .x = 232, .y = 208, .choices = &.{} },
        .{ .want = "vd6_room_1", .x = 72, .y = 448, .choices = &.{} },
        .{ .want = "vd6_room_0", .x = 232, .y = 416, .choices = &.{} },
        .{ .want = "world_d", .x = 312, .y = 720, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
}

pub fn recruitPirates(allocator: std.mem.Allocator, state: *journey.State) !void {
    try selectRecruitParty(allocator, state, &.{ "tai_ho", "yam_koo" }, 3);
    try crossToranToKaku(allocator, state);
    try restInKaku(allocator, state);
    try crossKakuToToran(allocator, state, null);
    try walkTo(allocator, state, "world_j", 224, 344, &.{0});
    try sailBoat(state, &.{
        .{ .direction = .down, .cells = 13 }, .{ .direction = .left, .cells = 59 },
        .{ .direction = .up, .cells = 30 },   .{ .direction = .left, .cells = 5 },
    });
    try std.testing.expectEqualStrings("vb8_room_0", currentRoomName(state));
    try walkContinuousHop(allocator, state, "vb8_room_1", 136, 56, &.{});
    try walkContinuousHop(allocator, state, null, 184, 168, &.{});
    try interactFacing(state, .up, &.{0});
    try std.testing.expectEqual(.battle, state.mode);
    try finishBattleWithInput(state, .travel);
    try drainStoryAndEvents(state, "vb8_room_1", &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    for ([_]usize{ 11, 41, 43 }) |slot| try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[slot] & 3);
    try walkContinuousHop(allocator, state, "vb8_room_0", 184, 272, &.{});
    try walkContinuousHop(allocator, state, null, 160, 232, &.{});
    var boat_choice: usize = 0;
    _ = try walkStep(state, .down, &.{0}, &boat_choice);
    try std.testing.expectEqual(@as(usize, 1), boat_choice);
    try sailBoat(state, &.{
        .{ .direction = .right, .cells = 28 }, .{ .direction = .down, .cells = 29 },
        .{ .direction = .right, .cells = 36 }, .{ .direction = .up, .cells = 14 },
    });
    if (std.mem.eql(u8, currentRoomName(state), "vb5i4_room_0")) try drainStoryAndEvents(state, "vb5cg_room_0", &.{});
    try std.testing.expectEqualStrings("vb5cg_room_0", currentRoomName(state));
}

pub fn recruitLeon(allocator: std.mem.Allocator, state: *journey.State) !void {
    const to_leon = [_]ContinuousHop{
        .{ .want = "vg2_room_1", .x = 216, .y = 272, .choices = &.{} },
        .{ .want = "vg2_room_0", .x = 440, .y = 344, .choices = &.{} },
        .{ .want = "vg2_room_3", .x = 176, .y = 480, .choices = &.{} },
    };
    try teleportFromToran(allocator, state, "viki_destination_25"); // Kalekka
    try walkContinuousRoute(allocator, state, &to_leon);
    try walkContinuousHop(allocator, state, null, 232, 120, &.{});
    try interactFacing(state, .up, &.{});
    try std.testing.expect(scenarioBitSet(state, 37, 8));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vg2_room_0", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "world_g", .x = 168, .y = 616, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
    try walkFromToranDockToCouncil(allocator, state);
    try walkContinuousHop(allocator, state, null, 400, 376, &.{});
    try interactFacing(state, .up, &.{}); // Mathiu's letter
    try std.testing.expect(scenarioBitSet(state, 37, 16));
    try walkFromExpandedCouncilToDock(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_25");
    try walkContinuousRoute(allocator, state, &to_leon);
    try talkToRecruit(allocator, state, 232, 120, .up, &.{}, 106); // Leon
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vg2_room_0", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "world_g", .x = 168, .y = 616, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
}

pub fn recruitGaspar(allocator: std.mem.Allocator, state: *journey.State) !void {
    try teleportFromToran(allocator, state, "viki_destination_01"); // Kaku
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb2_room_5", .x = 472, .y = 368, .choices = &.{} },
        .{ .want = "vb2_room_6", .x = 120, .y = 176, .choices = &.{} },
        .{ .want = null, .x = 192, .y = 104, .choices = &.{} },
    });
    try interactFacing(state, .left, &.{0});
    for (0..32) |_| {
        if (state.dice_game != null) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    } else return error.MissingProfitDiceGame;
    try std.testing.expectEqual(.profit, state.dice_host.?.session.?.dice.entry.variant);
    for (0..30000) |_| {
        if (state.dice_game == null) break;
        const dice = state.dice_host.?.session.?.dice;
        const inputs: pause_menu.Input = switch (dice.phase) {
            .wager => if (dice.wager == 0)
                .{ .field = .{ .menu_direction = .down } }
            else
                .{ .field = .{ .action = true } },
            .confirm, .tie_prompt, .acknowledged => .{ .field = .{ .action = true } },
            .player_roll => aim: {
                const aim = dice.throw_control orelse break :aim .{};
                if (aim.strength < 96) break :aim .{ .field = .{ .menu_direction = .up } };
                break :aim .{ .field = .{ .action = @abs(aim.horizontal_pixels - 160) < 5 } };
            },
            else => .{},
        };
        _ = try state.tickWithFieldEvents(inputs, .{});
    } else return error.ProfitDiceTimeout;
    try std.testing.expect(scenarioBitSet(state, 194, 2));
    try drainStoryAndEvents(state, "vb2_room_6", &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[88] & 3);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb2_room_5", .x = 232, .y = 64, .choices = &.{} },
        .{ .want = "vb2_room_0", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "world_b", .x = 280, .y = 48, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
}

pub fn recruitMace(allocator: std.mem.Allocator, state: *journey.State) !void {
    try selectRecruitParty(allocator, state, &.{ "maas", "meese", "moose", "mose", "tai_ho" }, 0);
    try walkFromExpandedCouncilToDock(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_23");
    try std.testing.expect(scenarioBitSet(state, 209, 4));
    try walkContinuousHop(allocator, state, "world_f", 200, 384, &.{});
    try finishDragonFlight(state, "vf2_room_0");
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(state, &.{});
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vf2_room_1", .x = 344, .y = 104, .choices = &.{} },
        .{ .want = "vf2_room_3", .x = 408, .y = 248, .choices = &.{} },
        .{ .want = "vf2_room_4", .x = 104, .y = 32, .choices = &.{} },
        .{ .want = "vf2_room_5", .x = 296, .y = 128, .choices = &.{} },
        .{ .want = "vf2_room_6", .x = 280, .y = 40, .choices = &.{} },
        .{ .want = "vf4_room_1", .x = 88, .y = 104, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 136, 96, .up, &.{}, 71); // Mace
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vf2_room_6", .x = 152, .y = 224, .choices = &.{} },
        .{ .want = "vf2_room_5", .x = 8, .y = 72, .choices = &.{} },
        .{ .want = "vf2_room_4", .x = 8, .y = 96, .choices = &.{} },
        .{ .want = "vf2_room_3", .x = 184, .y = 312, .choices = &.{} },
        .{ .want = "vf2_room_1", .x = 224, .y = 32, .choices = &.{} },
        .{ .want = "vf2_room_0", .x = 8, .y = 64, .choices = &.{} },
        .{ .want = "world_f", .x = 152, .y = 144, .choices = &.{} },
    });
    try finishDragonFlight(state, "vf3_room_0");
    try walkContinuousHop(allocator, state, "world_f", 400, 472, &.{});
    try returnToToranByMirror(allocator, state);
}

pub fn recruitVincent(allocator: std.mem.Allocator, state: *journey.State) !void {
    try selectRecruitParty(allocator, state, &.{ "tai_ho", "cleo", "ronnie", "flik", "eikei" }, 0);
    try walkFromExpandedCouncilToDock(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_27"); // Moravia
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vh1_room_1", .x = 248, .y = 96, .choices = &.{} },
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
    try talkToRecruit(allocator, state, 160, 128, .down, &.{}, 50); // Vincent
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vh1_room_6", .x = 72, .y = 216, .choices = &.{} },
        .{ .want = "vh1_room_12", .x = 136, .y = 216, .choices = &.{} },
        .{ .want = "vh1_room_6", .x = 120, .y = 224, .choices = &.{} },
        .{ .want = "vh1_room_11", .x = 392, .y = 376, .choices = &.{} },
        .{ .want = "vh1_room_10", .x = 248, .y = 232, .choices = &.{} },
        .{ .want = "vh1_room_15", .x = 184, .y = 488, .choices = &.{} },
        .{ .want = "vh1_room_6", .x = 296, .y = 208, .choices = &.{} },
        .{ .want = "vh1_room_9", .x = 120, .y = 568, .choices = &.{} },
        .{ .want = "vh1_room_8", .x = 248, .y = 40, .choices = &.{} },
        .{ .want = "vh1_room_7", .x = 184, .y = 40, .choices = &.{} },
        .{ .want = "vh1_room_4", .x = 272, .y = 160, .choices = &.{} },
        .{ .want = "vh1_room_3", .x = 216, .y = 232, .choices = &.{} },
        .{ .want = "vh1_room_2", .x = 216, .y = 232, .choices = &.{} },
        .{ .want = "vh1_room_1", .x = 368, .y = 160, .choices = &.{} },
        .{ .want = "vh1_room_0", .x = 248, .y = 328, .choices = &.{} },
        .{ .want = "world_h", .x = 248, .y = 360, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
}

fn buyQuestItem(state: *journey.State, facing: field.Direction, item: field.items.Id) !void {
    try interactService(state, facing);
    const buyer = for (state.combat.progress.party.items(), 0..) |member, index| {
        if (member.inventory.count() < member.inventory.slots.len) break index;
    } else blk: {
        try sellExcessDropsAtShop(state, 0, 8, false);
        break :blk 0;
    };
    try buyStockItem(state, item, buyer);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
}

pub fn recruitSarah(allocator: std.mem.Allocator, state: *journey.State) !void {
    try teleportFromToran(allocator, state, "viki_destination_24"); // Kirov
    try canonical_field_input.talkToResident(allocator, state, 25, &.{0});
    const traders = [_]struct { request: u8, trade: u8, flag: u8, good: field.items.Id }{
        .{ .request = 12, .trade = 11, .flag = 2, .good = .soap },
        .{ .request = 16, .trade = 15, .flag = 4, .good = .soy_sauce },
        .{ .request = 20, .trade = 19, .flag = 8, .good = .salt },
    };
    for (traders) |trader| {
        try canonical_field_input.talkToResident(allocator, state, trader.request, &.{});
        try std.testing.expect(scenarioBitSet(state, 163, trader.flag));
    }
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vg1_room_3", .x = 56, .y = 184, .choices = &.{} },
        .{ .want = null, .x = 168, .y = 112, .choices = &.{} },
    });
    try buyQuestItem(state, .up, .sugar);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vg1_room_0", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "vg1_room_5", .x = 248, .y = 120, .choices = &.{} },
    });
    try canonical_field_input.talkToResident(allocator, state, 6, &.{});
    try std.testing.expect(scenarioBitSet(state, 163, 16));
    try canonical_field_input.talkToResident(allocator, state, 5, &.{});
    try std.testing.expect(carriesPartyItem(state, .yardstick));
    try walkContinuousHop(allocator, state, "vg1_room_0", 184, 336, &.{});
    for (0..traders.len) |i| {
        const trader = traders[traders.len - 1 - i];
        try canonical_field_input.talkToResident(allocator, state, trader.trade, &.{});
        try std.testing.expect(carriesPartyItem(state, trader.good));
    }
    try canonical_field_input.talkToResident(allocator, state, 24, &.{});
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[54] & 3);
    try walkContinuousHop(allocator, state, "world_g", 136, 48, &.{});
    try returnToToranByMirror(allocator, state);
}

pub fn recruitZen(allocator: std.mem.Allocator, state: *journey.State) !void {
    try teleportFromToran(allocator, state, "viki_destination_13"); // Teien
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd2_room_4", .x = 144, .y = 368, .choices = &.{} },
        .{ .want = null, .x = 80, .y = 112, .choices = &.{} },
    });
    try buyQuestItem(state, .left, .yellow_flower_seeds);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd2_room_0", .x = 184, .y = 232, .choices = &.{} },
        .{ .want = "world_d", .x = 16, .y = 128, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_14"); // Rikon
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd3_room_2", .x = 144, .y = 296, .choices = &.{} },
        .{ .want = null, .x = 184, .y = 144, .choices = &.{} },
    });
    try buyQuestItem(state, .up, .blue_flower_seeds);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vd3_room_0", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "world_d", .x = 312, .y = 48, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_18"); // Warriors' Village
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve1_room_5", .x = 152, .y = 536, .choices = &.{} },
        .{ .want = null, .x = 184, .y = 208, .choices = &.{} },
    });
    try buyQuestItem(state, .up, .red_flower_seeds);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "ve1_room_0", .x = 184, .y = 304, .choices = &.{} },
        .{ .want = "world_e", .x = 344, .y = 704, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_19"); // Qlon
    try canonical_field_input.talkToResident(allocator, state, 3, &.{}); // Zen accepts the three seeds.
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[90] & 3);
    try walkContinuousHop(allocator, state, "world_e", 384, 728, &.{});
    try returnToToranByMirror(allocator, state);
}

pub fn recruitRubi(allocator: std.mem.Allocator, state: *journey.State) !void {
    try selectRecruitParty(allocator, state, &.{ "tai_ho", "kirkis", "cleo", "ronnie", "flik" }, 0);
    const kirkis = for (state.combat.progress.party.items(), 0..) |member, slot| {
        if (std.mem.eql(u8, member.id, "kirkis")) break slot;
    } else return error.MissingKirkis;
    try crossToranToKaku(allocator, state);
    try restInKaku(allocator, state);
    try crossKakuToToran(allocator, state, null);
    try teleportFromToran(allocator, state, "viki_destination_27"); // Moravia
    try walkContinuousHop(allocator, state, "world_h", 248, 360, &.{});
    for (0..80) |pass| {
        if (state.combat.characterMut(kirkis).level >= 35) break;
        try walkThroughEncounters(allocator, state, null, if (pass % 2 == 0) 808 else 696, 640, &.{}, .prepared);
    } else return error.KirkisTrainingIncomplete;
    try returnToToranByMirror(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_04"); // Great Forest
    try std.testing.expectEqualStrings("vb6_room_0", currentRoomName(state));
    try walkToKoboldVillage(allocator, state);
    try walkContinuousHop(allocator, state, "vb6_room_12", 304, 152, &.{});
    try walkContinuousHop(allocator, state, null, 152, 72, &.{});
    if (!scenarioBitSet(state, 160, 8)) try interactFacing(state, .up, &.{});
    try talkToRecruit(allocator, state, 152, 72, .up, &.{}, 51);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vb6_room_6", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "world_c", .x = 360, .y = 176, .choices = &.{} },
    });
    try returnToToranByMirror(allocator, state);
}

pub fn recruitPesmerga(allocator: std.mem.Allocator, state: *journey.State) !void {
    try leaveRecruitmentSlots(allocator, state, 1);
    try walkFromExpandedCouncilToDock(allocator, state);
    try teleportFromToran(allocator, state, "viki_destination_21"); // Neclord's Castle
    try walkContinuousHop(allocator, state, null, 312, 72, &.{});
    try stepToCoord(state, .up);
    try drainStoryAndEvents(state, "ve3_room_1", &.{});
    try walkToNeclordTowerEntry(allocator, state);
    try walkToNeclordTowerTop(allocator, state);
    try talkToRecruit(allocator, state, 360, 280, .up, &.{0}, 107);
    try walkOutOfNeclordTower(allocator, state);
    try walkContinuousHop(allocator, state, "world_e", 312, 496, &.{});
    try returnToToranByMirror(allocator, state);
}

pub fn recruitRegionG(allocator: std.mem.Allocator, state: *journey.State) !void {
    try leaveRecruitmentSlots(allocator, state, 3);
    try walkFromExpandedCouncilToDock(allocator, state);
    try walkTo(allocator, state, "world_j", 224, 344, &.{0});
    try sailToranToRegionG(allocator, state);
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "world_g", .x = 136, .y = 48, .choices = &.{} },
        .{ .want = "vg2_room_0", .x = 624, .y = 472, .choices = &.{} },
        .{ .want = "vg2_room_1", .x = 296, .y = 272, .choices = &.{} },
        .{ .want = "vg2_room_0", .x = 56, .y = 344, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 232, 56, .up, &.{0}, 73); // Blackman
    try walkContinuousHop(allocator, state, "vg2_room_4", 384, 112, &.{});
    try walkContinuousHop(allocator, state, null, 184, 104, &.{});
    try interactFacing(state, .up, &.{}); // Sound Crystal
    try std.testing.expect(carriesPartyItem(state, .sound_crystal));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vg2_room_0", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "world_g", .x = 168, .y = 40, .choices = &.{} },
        .{ .want = "vg3_room_0", .x = 624, .y = 248, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 240, 248, .up, &.{}, 40); // Kessler
    try talkToRecruit(allocator, state, 272, 248, .up, &.{}, 78); // Ledon
    try walkContinuousHop(allocator, state, "vg3_room_1", 328, 120, &.{});
    try talkToRecruit(allocator, state, 112, 88, .up, &.{0}, 22); // Kage
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vg3_room_0", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "world_g", .x = 120, .y = 360, .choices = &.{} },
        .{ .want = "vg2_room_0", .x = 624, .y = 456, .choices = &.{} },
        .{ .want = "vg2_room_1", .x = 216, .y = 272, .choices = &.{} },
        .{ .want = "vg2_room_0", .x = 440, .y = 344, .choices = &.{} },
        .{ .want = "world_g", .x = 168, .y = 616, .choices = &.{} },
        .{ .want = "vg1_room_0", .x = 640, .y = 744, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 96, 472, .down, &.{0}, 86); // Melodye
    try std.testing.expect(!carriesPartyItem(state, .sound_crystal));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vg1_room_1", .x = 280, .y = 272, .choices = &.{} },
        .{ .want = null, .x = 120, .y = 96, .choices = &.{} },
    });
    try stepToCoord(state, .up);
    try std.testing.expect(scenarioBitSet(state, 162, 2));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vg1_room_0", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "vg1_room_2", .x = 440, .y = 272, .choices = &.{} },
        .{ .want = null, .x = 248, .y = 96, .choices = &.{} },
    });
    try stepToCoord(state, .up);
    try std.testing.expect(scenarioBitSet(state, 162, 4));
    try walkContinuousRoute(allocator, state, &.{
        .{ .want = "vg1_room_0", .x = 184, .y = 240, .choices = &.{} },
        .{ .want = "vg1_room_6", .x = 256, .y = 432, .choices = &.{} },
    });
    try talkToRecruit(allocator, state, 336, 240, .up, &.{}, 102); // Lester
    try walkContinuousHop(allocator, state, "vg1_room_0", 184, 304, &.{});
    try walkTo(allocator, state, "vg1_room_5", 248, 120, &.{});
    try walkTo(allocator, state, null, 192, 176, &.{});
    try finishKarutaWinGame(state, .right);
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[84] & 3);
    try walkTo(allocator, state, "vg1_room_0", 184, 336, &.{});
    try walkTo(allocator, state, null, 208, 528, &.{});
    try walkTo(allocator, state, null, 208, 544, &.{});
    try sailKirovToToran(state);
    try std.testing.expectEqualStrings("vb5cg_room_0", currentRoomName(state));
}
