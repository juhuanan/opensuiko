const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const event_runtime = @import("event_runtime");
const zon = @import("zon_load");
const canonical_combat = @import("canonical/combat.zig");
const finishBattleWith = canonical_combat.finishBattleWith;
const restoreWithMedicine = canonical_combat.restoreWithMedicine;
const arrangeEarlyBattleParty = canonical_combat.arrangeEarlyBattleParty;
const finishBattleWithInput = canonical_combat.finishBattleWithInput;
const canonical_field_input = @import("canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const setScenarioBit = canonical_field_input.setScenarioBit;
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkStep = canonical_field_input.walkStep;
const walkTo = canonical_field_input.walkTo;
const interactFacing = canonical_field_input.interactFacing;
const stepToCoord = canonical_field_input.stepToCoord;
const canonical_field_packet = @import("canonical/field_packet.zig");
const FieldRooms = canonical_field_packet.FieldRooms;
const canonicalFieldRoom = canonical_field_packet.canonicalFieldRoom;
const canonical_harness = @import("canonical/harness.zig");
const CanonicalHarness = canonical_harness.CanonicalHarness;
const canonical_party = @import("canonical/party.zig");
const expectPartyOrder = canonical_party.expectPartyOrder;
const trainMember = canonical_party.trainMember;
const canonical_routes = @import("canonical/routes.zig");
const freeRocklandPrisoners = canonical_routes.freeRocklandPrisoners;
const enterLenankampHideout = canonical_routes.enterLenankampHideout;
const reachTigerwolfInnApproach = canonical_routes.reachTigerwolfInnApproach;
const exitTigerwolfNorth = canonical_routes.exitTigerwolfNorth;
const returnTigerwolfSouth = canonical_routes.returnTigerwolfSouth;
const canonical_services = @import("canonical/services.zig");
const interactService = canonical_services.interactService;
const buyStockItem = canonical_services.buyStockItem;
const canonical_travel_input = @import("canonical/travel_input.zig");
const walkThroughEncounters = canonical_travel_input.walkThroughEncounters;

test "canonical O01 live scenes dialogue, 2- and 3-option choices, and inn stays without save" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);

    try std.testing.expectEqualStrings("vaa_room_2", currentRoomName(&state));

    // Emperor Barbarosa audience scene: 2-option choice ("Yes, Your Highness." / "I don't wanna.").
    try walkTo(allocator, &state, null, 464, 632, &.{});
    state.field_state.facing = .up;
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expect(state.field_event != null);
    _ = try drainFieldEvent(&state, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 0, 64));

    // Step to VAA room 1 (Kraze office), walk to (256, 304) for e48_ordinary, talk to Kraze (168, 304),
    // then step east across x=240 (e52_ordinary) -> auto-cutscene returns Home (va1_room_1).
    try walkTo(allocator, &state, "vaa_room_1", 448, 208, &.{});
    try std.testing.expectEqualStrings("vaa_room_1", currentRoomName(&state));
    try walkTo(allocator, &state, null, 256, 304, &.{});
    try std.testing.expect(scenarioBitSet(&state, 0, 8));

    try walkTo(allocator, &state, null, 168, 304, &.{});
    try interactFacing(&state, .up, &.{});
    try walkTo(allocator, &state, "vaa_room_0", 240, 320, &.{});
    // Drain the return-home multi-room cutscene across vaa_room_0 -> vaa_room_10 -> va1_room_0 -> va1_room_1.
    for (0..12) |_| {
        _ = try drainFieldEvent(&state, &.{});
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (std.mem.eql(u8, currentRoomName(&state), "va1_room_1") and state.field_event == null and scenarioBitSet(&state, 0, 32)) break;
    }
    try std.testing.expectEqualStrings("va1_room_1", currentRoomName(&state));
    try std.testing.expect(scenarioBitSet(&state, 0, 32));

    // Gremio stew scene in va1_room_1: 3-option choice ("Pull his ears." / "Tickle him." / "Leave him alone.").
    try walkTo(allocator, &state, null, 312, 96, &.{});
    try interactFacing(&state, .up, &.{1});

    // Walk upstairs to va1_room_2 (triggers e02 Ted join), trigger e14 -> e20 initialization & dinner scene,
    // complete dinner (e13 -> e22), then Cleo's 3-option choice (e11).
    try walkTo(allocator, &state, "va1_room_2", 136, 272, &.{});
    try std.testing.expectEqualStrings("va1_room_2", currentRoomName(&state));
    _ = try drainFieldEvent(&state, &.{});
    try walkTo(allocator, &state, null, 80, 288, &.{0});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try walkTo(allocator, &state, null, 184, 96, &.{});
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try walkTo(allocator, &state, null, 120, 144, &.{});
    try interactFacing(&state, .up, &.{2});
    try std.testing.expect(scenarioBitSet(&state, 4, 16));

    // Go downstairs -> va1_room_0 -> Inn (va1_room_3) -> Marie's 2-option prompt has Stay / Don't stay and no Save.
    try walkTo(allocator, &state, "va1_room_1", 152, 280, &.{});
    try std.testing.expectEqualStrings("va1_room_1", currentRoomName(&state));
    try walkTo(allocator, &state, "va1_room_0", 176, 384, &.{});
    try std.testing.expectEqualStrings("va1_room_0", currentRoomName(&state));
    try walkTo(allocator, &state, "va1_room_3", 576, 632, &.{});
    try std.testing.expectEqualStrings("va1_room_3", currentRoomName(&state));
    try walkTo(allocator, &state, null, 192, 256, &.{});
    state.field_state.facing = .up;
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    const inn_inst = state.field_event.?.session.instance.?;
    const inn_prog = state.field_event.?.binding.content.program(inn_inst.program_id).?;
    for (inn_prog.commands) |cmd| {
        if (cmd.kind == .choice) {
            try std.testing.expectEqual(@as(?u8, 2), cmd.options);
        }
    }
    const inn_money = state.combat.progress.money;
    _ = try drainFieldEvent(&state, &.{1});
    try std.testing.expectEqual(inn_money, state.combat.progress.money);
    try std.testing.expectEqual(@as(u16, 0), state.field_state.rest_ticks);
    state.combat.progress.party.at(0).hp = 0;
    state.combat.progress.party.at(0).status = .unconscious;
    state.combat.progress.money = 0;
    state.field_state.progress = state.combat.progress;
    try interactFacing(&state, .up, &.{0});
    try std.testing.expectEqual(.notice, state.menu.phase);
    try std.testing.expectEqual(@as(u32, 0), state.combat.progress.money);
    try std.testing.expectEqual(@as(u16, 0), state.field_state.rest_ticks);
    try std.testing.expectEqual(.unconscious, state.combat.progress.party.at(0).status);
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    state.combat.progress.money = inn_money;
    state.field_state.progress = state.combat.progress;
    try interactFacing(&state, .up, &.{0});
    try std.testing.expectEqual(inn_money - state.combat.progress.cost(30), state.combat.progress.money);
    try std.testing.expect(state.field_state.rest_ticks > 0);
    for (state.combat.progress.party.items()) |member| {
        try std.testing.expectEqual(member.max_hp, member.hp);
        try std.testing.expectEqual(.healthy, member.status);
        try std.testing.expectEqual(member.max_rune_charges, member.rune_charges);
    }
    for (0..60) |_| _ = try state.tickWithFieldEvents(.{}, .{});

    // Also verify Kraze's Magician's Island 3-option choice (vaa_room_1_e34_interaction when scenario[1]&64).
    try walkTo(allocator, &state, "va1_room_0", 176, 384, &.{});
    try walkTo(allocator, &state, "va1_room_17", 776, 0, &.{});
    try walkTo(allocator, &state, "vaa_room_0", 168, 0, &.{});
    try walkTo(allocator, &state, "vaa_room_1", 312, 96, &.{});
    try std.testing.expectEqualStrings("vaa_room_1", currentRoomName(&state));
    setScenarioBit(&state, 1, 64);
    try walkTo(allocator, &state, null, 168, 304, &.{});
    try interactFacing(&state, .up, &.{0});
    try std.testing.expect(scenarioBitSet(&state, 1, 128));
}

test "canonical O02 live movement traverses palace, halls, town exits, mansion, inn, va1_room_16/17, world_a, and rockland" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);

    // Main palace exit from start room vaa_room_2 -> 1 -> 0 -> 10 -> va1_room_0 -> va1_room_17 -> vaa_room_0 -> vaa_room_1 -> vaa_room_2.
    const main_out_and_back = [_]struct { want: []const u8, x: i32, y: i32 }{
        .{ .want = "vaa_room_1", .x = 448, .y = 208 },
        .{ .want = "vaa_room_0", .x = 256, .y = 832 },
        .{ .want = "vaa_room_10", .x = 296, .y = 744 },
        .{ .want = "va1_room_0", .x = 144, .y = 232 },
        .{ .want = "va1_room_17", .x = 776, .y = 0 },
        .{ .want = "vaa_room_0", .x = 168, .y = 0 },
        .{ .want = "vaa_room_1", .x = 296, .y = 96 },
        .{ .want = "vaa_room_2", .x = 16, .y = 80 },
    };
    for (main_out_and_back) |hop| {
        try walkTo(allocator, &state, hop.want, hop.x, hop.y, &.{});
        try std.testing.expectEqualStrings(hop.want, currentRoomName(&state));
    }

    // Palace side halls from the vaa_room_3 return landing (584, 80) in vaa_room_2: 2 -> 3..9 -> 8..2 -> 1 -> 0 -> 10 -> va1_room_0.
    state.field_state.x = 584;
    state.field_state.y = 80;
    state.field_state.destination = .{ .x = 584, .y = 80 };
    const side_halls = [_]struct { want: []const u8, x: i32, y: i32 }{
        .{ .want = "vaa_room_3", .x = 560, .y = 0 },
        .{ .want = "vaa_room_4", .x = 256, .y = 0 },
        .{ .want = "vaa_room_5", .x = 368, .y = 0 },
        .{ .want = "vaa_room_6", .x = 48, .y = 0 },
        .{ .want = "vaa_room_7", .x = 16, .y = 0 },
        .{ .want = "vaa_room_8", .x = 704, .y = 0 },
        .{ .want = "vaa_room_9", .x = 176, .y = 0 },
        .{ .want = "vaa_room_8", .x = 128, .y = 1000 },
        .{ .want = "vaa_room_7", .x = 240, .y = 1296 },
        .{ .want = "vaa_room_6", .x = 32, .y = 576 },
        .{ .want = "vaa_room_5", .x = 896, .y = 232 },
        .{ .want = "vaa_room_4", .x = 208, .y = 616 },
        .{ .want = "vaa_room_3", .x = 352, .y = 744 },
        .{ .want = "vaa_room_2", .x = 16, .y = 464 },
        .{ .want = "vaa_room_1", .x = 448, .y = 208 },
        .{ .want = "vaa_room_0", .x = 256, .y = 832 },
        .{ .want = "vaa_room_10", .x = 296, .y = 744 },
        .{ .want = "va1_room_0", .x = 144, .y = 232 },
    };
    for (side_halls) |hop| {
        try walkTo(allocator, &state, hop.want, hop.x, hop.y, &.{});
        try std.testing.expectEqualStrings(hop.want, currentRoomName(&state));
    }

    // Town buildings: va1_room_0 <-> 1 <-> 2 <-> 1 <-> 0 <-> 3 <-> 4 <-> 5 -> 4 -> 3 -> 0.
    try walkTo(allocator, &state, "va1_room_1", 1040, 352, &.{});
    try std.testing.expectEqualStrings("va1_room_1", currentRoomName(&state));
    try walkTo(allocator, &state, "va1_room_2", 136, 272, &.{});
    try std.testing.expectEqualStrings("va1_room_2", currentRoomName(&state));
    try walkTo(allocator, &state, "va1_room_1", 152, 280, &.{});
    try std.testing.expectEqualStrings("va1_room_1", currentRoomName(&state));
    try walkTo(allocator, &state, "va1_room_0", 176, 384, &.{});
    try std.testing.expectEqualStrings("va1_room_0", currentRoomName(&state));
    try walkTo(allocator, &state, "va1_room_3", 576, 632, &.{});
    try std.testing.expectEqualStrings("va1_room_3", currentRoomName(&state));
    try walkTo(allocator, &state, "va1_room_4", 304, 160, &.{});
    try std.testing.expectEqualStrings("va1_room_4", currentRoomName(&state));
    try walkTo(allocator, &state, "va1_room_5", 24, 264, &.{});
    try std.testing.expectEqualStrings("va1_room_5", currentRoomName(&state));
    try walkTo(allocator, &state, "va1_room_4", 80, 104, &.{});
    try walkTo(allocator, &state, "va1_room_3", 336, 168, &.{});
    try walkTo(allocator, &state, "va1_room_0", 176, 384, &.{});
    try std.testing.expectEqualStrings("va1_room_0", currentRoomName(&state));

    // Secret basement route: va1_room_1_e24 -> va1_room_16 -> va1_room_1 when scenario[4]&(64|8) set inside mansion.
    // (Setting both bits in va1_room_0 fires va1_room_0_e40 which clears scenario[4]&64 before entering va1_room_1.)
    try walkTo(allocator, &state, "va1_room_1", 1040, 352, &.{});
    // The ambush follows the family dinner. Pahn's earlier conversation has
    // ended, and he is still in the party when the Soul Eater scene begins.
    setScenarioBit(&state, 1, 16);
    try state.joinPartyMember(state.party_catalog.?, state.party_bindings, "pahn");
    setScenarioBit(&state, 4, 64 | 8);
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{0});
    try std.testing.expectEqualStrings("va1_room_16", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("va1_room_1", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("va1_room_1", currentRoomName(&state));
    // The basement returns the hero to the bedroom side of Pahn.
    try walkTo(allocator, &state, null, 72, 184, &.{});
    try interactFacing(&state, .down, &.{ 0, 0 });
    try std.testing.expect(scenarioBitSet(&state, 5, 8));
    try walkTo(allocator, &state, "va1_room_0", 176, 384, &.{1});
    try std.testing.expectEqualStrings("va1_room_0", currentRoomName(&state));

    // World map -> Rockland (va2_room_0 <-> va2_room_3) -> World map -> Gregminster.
    try walkTo(allocator, &state, "world_a", 720, 872, &.{});
    try std.testing.expectEqualStrings("world_a", currentRoomName(&state));
    try walkThroughEncounters(allocator, &state, "va2_room_0", 832, 408, &.{}, .injected);
    try std.testing.expectEqualStrings("va2_room_0", currentRoomName(&state));
    // Front door guards (va2_room_0_e05) block (440, 168) until scenario[2]&64 is set; once open, enter va2_room_3 via e06,
    // drain Grady arrival e11 (sets scenario[3]|=32), and return via front door e00 (608, 496 -> 448, 176).
    try walkTo(allocator, &state, null, 440, 168, &.{});
    var guard_choices: usize = 0;
    _ = try walkStep(&state, .up, &.{}, &guard_choices);
    try std.testing.expectEqualStrings("va2_room_0", currentRoomName(&state));
    try std.testing.expectEqual(@as(i32, 440), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 176), state.field_state.y);
    setScenarioBit(&state, 2, 64);
    try walkTo(allocator, &state, "va2_room_3", 440, 168, &.{});
    try std.testing.expectEqualStrings("va2_room_3", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try drainFieldEvent(&state, &.{0});
    try walkTo(allocator, &state, "va2_room_0", 608, 496, &.{});
    try std.testing.expectEqualStrings("va2_room_0", currentRoomName(&state));
    try walkTo(allocator, &state, "world_a", 0, 624, &.{});
    try std.testing.expectEqualStrings("world_a", currentRoomName(&state));

    try walkThroughEncounters(allocator, &state, "va3_room_0", 560, 640, &.{}, .injected);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expect(state.field_event == null);
    try walkTo(allocator, &state, null, 360, 240, &.{});
    try stepToCoord(&state, .right);
    try std.testing.expectEqualStrings("va3_room_0", currentRoomName(&state));
    try stepToCoord(&state, .up);
    try std.testing.expectEqualStrings("va3_room_2", currentRoomName(&state));
    try walkTo(allocator, &state, null, 336, 240, &.{});
    const keyaki_money = state.combat.progress.money;
    try interactFacing(&state, .up, &.{0});
    try std.testing.expectEqual(keyaki_money - state.combat.progress.cost(70), state.combat.progress.money);
    try std.testing.expect(!scenarioBitSet(&state, 6, 32));
    for (0..state.field_state.rest_ticks) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    try walkTo(allocator, &state, "va3_room_0", 248, 352, &.{});
    try std.testing.expectEqualStrings("va3_room_0", currentRoomName(&state));
    try walkTo(allocator, &state, "world_a", 608, 640, &.{});
    try std.testing.expect(!scenarioBitSet(&state, 6, 16));

    // Both attempts to return after the escape lead back outside. Lenankamp owns the farewell flag.
    setScenarioBit(&state, 6, 8);
    for (0..2) |_| {
        try walkThroughEncounters(allocator, &state, "va1_room_0", 584, 384, &.{}, .injected);
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
        try std.testing.expectEqualStrings("world_a", currentRoomName(&state));
        try std.testing.expect(!scenarioBitSet(&state, 6, 16));
    }
}

fn walkOutToRockland(allocator: std.mem.Allocator, state: *journey.State) !void {
    const hops = [_]struct { want: []const u8, x: i32, y: i32 }{
        .{ .want = "vaa_room_1", .x = 448, .y = 208 },
        .{ .want = "vaa_room_0", .x = 256, .y = 832 },
        .{ .want = "vaa_room_10", .x = 296, .y = 744 },
        .{ .want = "va1_room_0", .x = 144, .y = 232 },
        .{ .want = "world_a", .x = 720, .y = 872 },
        .{ .want = "va2_room_0", .x = 832, .y = 408 },
    };
    for (hops) |hop| {
        try walkThroughEncounters(allocator, state, hop.want, hop.x, hop.y, &.{}, .injected);
        try std.testing.expectEqualStrings(hop.want, currentRoomName(state));
    }
}

test "canonical O03 rockland battle triggers e35/e36/e37 enforce escape=false, defeat=game_over, and victory without auto-chaining" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    // Case 1: e35 choice 1 ("Don't fight") clears without battle and steps outside trigger strip;
    // re-entering e35 with choice 0 ("Fight") enters va2_s0_e11, disables escape, and defeat leads to game_over.
    {
        var harness = try CanonicalHarness.load(allocator, io);
        defer harness.deinit();
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);

        try walkOutToRockland(allocator, &state);
        setScenarioBit(&state, 4, 1);

        // Step into e35 (x=58..62, y=52 -> px 464..496, 416) and select option 1 ("Don't fight").
        try walkTo(allocator, &state, null, 464, 416, &.{1});
        try std.testing.expectEqual(journey.Mode.field, state.mode);
        try std.testing.expect(!scenarioBitSet(&state, 34, 8));
        try std.testing.expectEqual(@as(i32, 464), state.field_state.x);
        try std.testing.expectEqual(@as(i32, 424), state.field_state.y);
        for (0..20) |_| {
            _ = try state.tickWithFieldEvents(.{}, .{});
            try std.testing.expectEqual(journey.Mode.field, state.mode);
            try std.testing.expect(state.field_event == null);
        }

        // Re-step onto e35 and select option 0 ("Fight").
        var cursor: usize = 0;
        _ = try walkStep(&state, .up, &.{0}, &cursor);
        try std.testing.expectEqual(@as(usize, 1), cursor);
        try std.testing.expectEqual(journey.Mode.battle, state.mode);
        const enc = state.combat.content.encounters[state.combat.encounter];
        try std.testing.expectEqualStrings("va2_s0_e11", enc.id);
        try std.testing.expectEqualStrings("va2_s0", enc.battlefield.?);
        try std.testing.expectEqual(@as(usize, 3), enc.enemies.len);
        try std.testing.expect(!state.combat.canLetGo());

        try finishBattleWith(&state, .defeat);
        try std.testing.expectEqual(journey.Mode.game_over, state.mode);
    }

    // Case 2: e36 trigger -> Fight -> victory returns cleanly to va2_room_0 with scenario[34]|=8,
    // does NOT auto-chain into another battle, and e35/e36/e37 do not re-trigger afterwards.
    {
        var harness = try CanonicalHarness.load(allocator, io);
        defer harness.deinit();
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);

        try walkOutToRockland(allocator, &state);
        setScenarioBit(&state, 4, 1);

        try walkTo(allocator, &state, null, 592, 416, &.{0});
        try std.testing.expectEqual(journey.Mode.battle, state.mode);
        try std.testing.expectEqualStrings("va2_s0_e11", state.combat.content.encounters[state.combat.encounter].id);
        try std.testing.expect(!state.combat.canLetGo());

        try finishBattleWith(&state, .victory);
        if (state.field_event != null and state.mode == .field) {
            _ = try drainFieldEvent(&state, &.{});
        }
        try std.testing.expectEqual(journey.Mode.field, state.mode);
        try std.testing.expectEqualStrings("va2_room_0", currentRoomName(&state));
        try std.testing.expect(scenarioBitSet(&state, 34, 8));

        for (0..30) |_| {
            _ = try state.tickWithFieldEvents(.{}, .{});
            try std.testing.expectEqual(journey.Mode.field, state.mode);
            try std.testing.expect(state.field_event == null);
        }

        // Stepping across e35, e36, and e37 trigger coordinates never re-triggers va2_s0_e11 once won.
        try walkTo(allocator, &state, null, 464, 416, &.{});
        try walkTo(allocator, &state, null, 592, 416, &.{});
        try walkTo(allocator, &state, null, 496, 256, &.{});
        try std.testing.expectEqual(journey.Mode.field, state.mode);
    }

    // Case 3: e37 gate trigger also connects directly to va2_s0_e11.
    {
        var harness = try CanonicalHarness.load(allocator, io);
        defer harness.deinit();
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);

        try walkOutToRockland(allocator, &state);
        setScenarioBit(&state, 4, 1);

        try walkTo(allocator, &state, null, 496, 256, &.{0});
        try std.testing.expectEqual(journey.Mode.battle, state.mode);
        try std.testing.expectEqualStrings("va2_s0_e11", state.combat.content.encounters[state.combat.encounter].id);
        try std.testing.expect(!state.combat.canLetGo());
    }
}

test "canonical O04 and B16 party joins/leaves commit in source order and soul eater persists across save and load" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();

    var soul_eater_t0_spell: usize = 0;
    var expected_story_before_save: field.game_state.event_runtime.StoryState = undefined;
    var expected_charges: [4]u16 = undefined;

    {
        var harness = try CanonicalHarness.load(allocator, io);
        defer harness.deinit();
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);

        try expectPartyOrder(&state, &.{"hero"});
        try std.testing.expect(state.combat.characterAt(0).rune == null);

        // Talk to Emperor & Kraze -> home cutscene lands in va1_room_1.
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
        try expectPartyOrder(&state, &.{"hero"});

        // Enter va1_room_2 -> e02 commits Ted join -> [hero, ted].
        try walkTo(allocator, &state, "va1_room_2", 136, 272, &.{});
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
        try expectPartyOrder(&state, &.{ "hero", "ted" });

        // Walk past e14 (x=80, y=264 -> choice 0 aligns to 80, 288), then trigger e21 (80, 288) -> Ted leaves -> [hero].
        try walkTo(allocator, &state, null, 80, 288, &.{0});
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
        try expectPartyOrder(&state, &.{"hero"});

        // Trigger e13 (184, 96 -> scenario[35]|=16, aligns to 24, 296), then e22 (24, 296) -> Gremio joins -> [hero, gremio].
        try walkTo(allocator, &state, null, 184, 96, &.{});
        try std.testing.expectEqual(@as(i32, 24), state.field_state.x);
        try std.testing.expectEqual(@as(i32, 296), state.field_state.y);
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
        try expectPartyOrder(&state, &.{ "hero", "gremio" });

        // Walk down to va1_room_1 -> e22 commits Pahn & Cleo in order -> [hero, gremio, pahn, cleo].
        try walkTo(allocator, &state, "va1_room_1", 152, 280, &.{});
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
        try expectPartyOrder(&state, &.{ "hero", "gremio", "pahn", "cleo" });

        // Walk toward the front door (184, 368) -> e20 commits Ted join -> [hero, gremio, pahn, cleo, ted].
        try walkTo(allocator, &state, null, 184, 368, &.{});
        try expectPartyOrder(&state, &.{ "hero", "gremio", "pahn", "cleo", "ted" });

        // Seed the Rockland audience, Mt. Seifu victory and mission report before Ted leaves.
        setScenarioBit(&state, 3, 32);
        setScenarioBit(&state, 4, 1 | 2);
        try walkTo(allocator, &state, "va1_room_0", 176, 384, &.{});
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&state, &.{});
        try expectPartyOrder(&state, &.{ "hero", "gremio", "pahn", "cleo" });

        // This checkpoint skips the Mt. Seifu battles. Give the returning party
        // the same early growth so Hero can cast and his companions can travel.
        for (0..state.combat.partyCount()) |member| try trainMember(&state, member, 7);
        state.field_state.progress = state.combat.progress;

        // Re-enter under the Imperial ambush. The conversation about Ted is reached through Pahn at (72, 200).
        // va1_room_1_e08_interaction commits Pahn leave and grants Soul Eater to Hero (B16); scenario[5]&128 spawns Viktor.
        setScenarioBit(&state, 4, 8);
        setScenarioBit(&state, 5, 1 | 128);
        try walkTo(allocator, &state, "va1_room_1", 1040, 352, &.{});
        try walkTo(allocator, &state, null, 72, 208, &.{});
        // Refuse first prompt ("No."), then accept both ("What is it, Ted?" + "I'll take it,Ted.Don't worry.").
        try interactFacing(&state, .up, &.{ 1, 0, 0 });
        try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo" });

        // VA1.BIN's rune scene moves the three residents before the return to the front hall.
        const rooms = state.room_battles.?;
        const binding = rooms.bindingFor(currentRoomName(&state)).?;
        const visit = rooms.settledForVisit(binding, state.field_state.room_entries).?;
        for ([_]u8{ 6, 5, 9 }, [_]field.Point{ .{ .x = 216, .y = 328 }, .{ .x = 208, .y = 272 }, .{ .x = 160, .y = 272 } }) |entity, point| {
            try std.testing.expectEqual(point, binding.interactionPosition(entity, &visit.state).?);
        }

        const granted_rune = state.combat.rune(0) orelse return error.MissingSoulEater;
        try std.testing.expectEqualStrings("soul_eater", granted_rune.id);
        try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.soul_eater_spell_slots);
        try std.testing.expectEqual(@as(?usize, null), granted_rune.spells[1]);
        try std.testing.expectEqual(@as(?u8, 1), state.combat.runeByteFor(0));
        soul_eater_t0_spell = granted_rune.spells[0].?;
        try std.testing.expect(state.combat.hasMagic(0));
        try std.testing.expect(state.combat.canCast(0, soul_eater_t0_spell));
        try std.testing.expect(state.menu.isEnabled(.rune));
        expected_charges = state.combat.progress.party.at(0).rune_charges;

        // Trigger front-hall e33 escape ("All right." choice 1 -> exits to va1_room_0 at 1144, 264) and accept Viktor (e37 choice 1).
        try walkTo(allocator, &state, "va1_room_0", 176, 384, &.{1});
        try walkTo(allocator, &state, null, 504, 200, &.{});
        try interactFacing(&state, .up, &.{1});
        try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor" });
        try std.testing.expectEqual(@as(u8, 7), state.combat.characterAt(3).level);

        // Also verify character stats and Soul Eater persist across room transition into Marie's Inn before saving.
        try walkTo(allocator, &state, "va1_room_3", 576, 632, &.{});
        try expectPartyOrder(&state, &.{ "hero", "gremio", "cleo", "viktor" });
        try std.testing.expectEqual(@as(u8, 7), state.combat.characterAt(3).level);
        try std.testing.expectEqualStrings("soul_eater", state.combat.rune(0).?.id);

        expected_story_before_save = state.combat.progress.story.scenario.?;
        try journey.save(io, allocator, temp.dir, state);
    }

    // Reload from disk in a fresh CanonicalHarness + Boot and confirm Soul Eater, access, party order, levels, and story persist.
    {
        var reloaded_harness = try CanonicalHarness.load(allocator, io);
        defer reloaded_harness.deinit();
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var reloaded = try reloaded_harness.newState(&members);
        defer reloaded.releaseRestoredSave();

        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();

        try std.testing.expectEqualStrings("va1_room_3", currentRoomName(&reloaded));
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor" });
        try std.testing.expectEqual(@as(u8, 7), reloaded.combat.characterAt(3).level);
        try std.testing.expectEqualStrings("soul_eater", reloaded.combat.rune(0).?.id);
        try std.testing.expectEqual(@as(?u8, 1), reloaded.combat.runeByteFor(0));
        try std.testing.expectEqualSlices(u16, &expected_charges, &reloaded.combat.progress.party.at(0).rune_charges);
        try std.testing.expect(reloaded.combat.hasMagic(0));
        try std.testing.expect(reloaded.combat.canCast(0, soul_eater_t0_spell));
        try std.testing.expect(reloaded.menu.isEnabled(.rune));
        try std.testing.expectEqualSlices(u8, &expected_story_before_save.scenario, &reloaded.combat.progress.story.scenario.?.scenario);

        // Verify Soul Eater stays castable once entering combat on world_a after load (without mutating scenario after restore).
        try walkTo(allocator, &reloaded, "va1_room_0", 176, 384, &.{});
        try walkTo(allocator, &reloaded, "world_a", 720, 872, &.{0});
        for (0..8) |pass| {
            const tx: i32 = if ((pass & 1) == 0) 792 else 480;
            const ty: i32 = if ((pass & 1) == 0) 624 else 320;
            try walkTo(allocator, &reloaded, null, tx, ty, &.{});
            if (reloaded.mode == .battle) break;
        }
        try std.testing.expectEqual(journey.Mode.battle, reloaded.mode);
        try std.testing.expect(reloaded.combat.canCast(0, soul_eater_t0_spell));
        try std.testing.expectEqualStrings("soul_eater", reloaded.combat.rune(0).?.id);
        try finishBattleWithInput(&reloaded, .retreat);

        try walkThroughEncounters(allocator, &reloaded, "va3_room_0", 560, 640, &.{}, .retreat);
        try std.testing.expectEqual(@as(i32, 376), reloaded.field_state.x);
        try std.testing.expectEqual(@as(i32, 728), reloaded.field_state.y);
        try std.testing.expect(!scenarioBitSet(&reloaded, 6, 16));
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor" });
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 6, 16));
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo" });
        try std.testing.expectEqual(@as(i32, 656), reloaded.field_state.y);

        try walkTo(allocator, &reloaded, "world_a", 376, 736, &.{});
        try std.testing.expectEqual(@as(i32, 560), reloaded.field_state.x);
        try std.testing.expectEqual(@as(i32, 656), reloaded.field_state.y);
        try walkThroughEncounters(allocator, &reloaded, "va3_room_0", 560, 648, &.{}, .retreat);
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        try std.testing.expect(reloaded.field_event == null);

        try walkTo(allocator, &reloaded, null, 360, 240, &.{});
        try stepToCoord(&reloaded, .right);
        try stepToCoord(&reloaded, .up);
        try std.testing.expectEqualStrings("va3_room_2", currentRoomName(&reloaded));
        try walkTo(allocator, &reloaded, null, 448, 80, &.{});
        _ = try reloaded.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
        try std.testing.expect(reloaded.field_event == null);
        try walkTo(allocator, &reloaded, null, 336, 240, &.{});
        const money_before_stay = reloaded.combat.progress.money;
        try interactFacing(&reloaded, .up, &.{1});
        try std.testing.expect(!scenarioBitSet(&reloaded, 6, 32));
        try interactFacing(&reloaded, .up, &.{ 0, 1 });
        try std.testing.expect(scenarioBitSet(&reloaded, 6, 32));
        try std.testing.expectEqual(money_before_stay, reloaded.combat.progress.money);
        try std.testing.expectEqual(@as(i32, 408), reloaded.field_state.x);
        try std.testing.expectEqual(@as(i32, 80), reloaded.field_state.y);

        // Walking away from the clock sends Hero three cells north.
        try walkTo(allocator, &reloaded, null, 440, 160, &.{});
        try stepToCoord(&reloaded, .down);
        try std.testing.expectEqual(@as(i32, 144), reloaded.field_state.y);
        try walkTo(allocator, &reloaded, null, 448, 80, &.{});
        _ = try reloaded.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expectEqualStrings("va3_room_1", currentRoomName(&reloaded));
        try std.testing.expect(scenarioBitSet(&reloaded, 6, 64));
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 6, 128));
        try walkTo(allocator, &reloaded, null, 296, 56, &.{});
        try std.testing.expectEqual(@as(i32, 88), reloaded.field_state.y);
        try walkTo(allocator, &reloaded, null, 240, 288, &.{1});
        try std.testing.expect(scenarioBitSet(&reloaded, 7, 1));
        try walkTo(allocator, &reloaded, null, 296, 80, &.{});
        try interactFacing(&reloaded, .up, &.{ 1, 1, 1, 0 });
        try std.testing.expect(scenarioBitSet(&reloaded, 24, 32));
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor" });
        try std.testing.expectEqual(@as(i32, 112), reloaded.field_state.x);
        try std.testing.expectEqual(@as(i32, 96), reloaded.field_state.y);
        try walkTo(allocator, &reloaded, "va3_room_2", 296, 48, &.{});
        try std.testing.expectEqualStrings("va3_room_2", currentRoomName(&reloaded));
        try walkTo(allocator, &reloaded, "va3_room_0", 248, 352, &.{});
        try walkTo(allocator, &reloaded, "world_a", 608, 640, &.{});
        try walkThroughEncounters(allocator, &reloaded, "va2_room_0", 832, 408, &.{}, .retreat);
        try walkTo(allocator, &reloaded, null, 448, 176, &.{});
        try interactFacing(&reloaded, .up, &.{});
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 7, 2));
        try std.testing.expect(scenarioBitSet(&reloaded, 7, 4));
        try walkTo(allocator, &reloaded, "va2_room_3", 440, 168, &.{});
        try std.testing.expectEqualStrings("va2_room_3", currentRoomName(&reloaded));
        try walkTo(allocator, &reloaded, null, 544, 368, &.{});
        try std.testing.expectEqual(journey.Mode.battle, reloaded.mode);
        try std.testing.expectEqualStrings("va2_rescue_pair", reloaded.combat.content.encounters[reloaded.combat.encounter].id);
        try finishBattleWithInput(&reloaded, .free_will);
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 46, 1));
        try walkTo(allocator, &reloaded, null, 408, 208, &.{});
        try std.testing.expectEqual(journey.Mode.battle, reloaded.mode);
        try std.testing.expectEqualStrings("va2_rescue_pair", reloaded.combat.content.encounters[reloaded.combat.encounter].id);
        try finishBattleWithInput(&reloaded, .free_will);
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 46, 2));
        try restoreWithMedicine(&reloaded, 0, false);
        try walkTo(allocator, &reloaded, null, 80, 232, &.{});
        try std.testing.expectEqual(journey.Mode.battle, reloaded.mode);
        try std.testing.expectEqualStrings("va2_rescue_squad", reloaded.combat.content.encounters[reloaded.combat.encounter].id);
        // The continuous New Game test plays the captain battle with the prepared party.
        try finishBattleWith(&reloaded, .victory);
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 46, 4));
        try freeRocklandPrisoners(allocator, &reloaded);
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor" });
        try walkTo(allocator, &reloaded, "world_a", 608, 624, &.{});
        try enterLenankampHideout(allocator, &reloaded);
        try walkTo(allocator, &reloaded, null, 448, 80, &.{});
        _ = try reloaded.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expectEqualStrings("va3_room_1", currentRoomName(&reloaded));
        try walkTo(allocator, &reloaded, null, 152, 288, &.{});
        const before_odessa = try journey.Snapshot.capture(reloaded);
        try interactFacing(&reloaded, .left, &.{0});
        try std.testing.expect(scenarioBitSet(&reloaded, 8, 1));
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor", "odessa" });
        try before_odessa.apply(&reloaded);
        reloaded.bind();
        try interactFacing(&reloaded, .left, &.{1});
        try std.testing.expect(scenarioBitSet(&reloaded, 7, 128));
        try std.testing.expect(!scenarioBitSet(&reloaded, 8, 1));
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor" });
        try walkTo(allocator, &reloaded, null, 152, 288, &.{});
        try interactFacing(&reloaded, .left, &.{1});
        try std.testing.expect(!scenarioBitSet(&reloaded, 8, 1));
        try walkTo(allocator, &reloaded, null, 152, 288, &.{});
        try interactFacing(&reloaded, .left, &.{0});
        try std.testing.expect(scenarioBitSet(&reloaded, 8, 1));
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor", "odessa" });
        const blueprint_found = for (reloaded.shared_items) |entry| {
            if (entry != null and std.mem.eql(u8, entry.?, "blueprint")) break true;
        } else false;
        try std.testing.expect(blueprint_found);
        try std.testing.expectEqual(@as(u8, 6), reloaded.combat.characterAt(4).level);
        try std.testing.expectEqualStrings("wind", reloaded.combat.rune(4).?.id);
        try journey.save(io, allocator, temp.dir, reloaded);
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try std.testing.expect(scenarioBitSet(&reloaded, 8, 1));
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor", "odessa" });
        try std.testing.expectEqualStrings("Blueprint", reloaded.sharedItemNames()[0].?);
        try reachTigerwolfInnApproach(allocator, &reloaded);
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor", "odessa" });
        try std.testing.expectEqualStrings("Blueprint", reloaded.sharedItemNames()[0].?);
        try std.testing.expect(!scenarioBitSet(&reloaded, 8, 4));
        const before_invitation = try journey.Snapshot.capture(reloaded);
        try walkTo(allocator, &reloaded, "va8_room_10", 136, 200, &.{1});
        try std.testing.expectEqualStrings("va8_room_5", currentRoomName(&reloaded));
        try std.testing.expect(scenarioBitSet(&reloaded, 8, 4));
        try std.testing.expect(!scenarioBitSet(&reloaded, 8, 8));
        try walkTo(allocator, &reloaded, "va8_room_10", 240, 72, &.{});
        try std.testing.expectEqualStrings("va8_room_10", currentRoomName(&reloaded));
        try before_invitation.apply(&reloaded);
        reloaded.bind();
        try walkTo(allocator, &reloaded, "va8_room_10", 136, 200, &.{0});
        try std.testing.expectEqualStrings("va8_room_10", currentRoomName(&reloaded));
        try std.testing.expect(scenarioBitSet(&reloaded, 8, 4));
        try std.testing.expect(!scenarioBitSet(&reloaded, 8, 8));
        const before_tea = try journey.Snapshot.capture(reloaded);
        const tea_choices = [_][]const u8{ &.{1}, &.{ 0, 1 }, &.{ 0, 0, 1 }, &.{ 0, 0, 0, 1 } };
        for (tea_choices) |choices| {
            try before_tea.apply(&reloaded);
            reloaded.bind();
            _ = try reloaded.tickWithFieldEvents(.{}, .{});
            _ = try drainFieldEvent(&reloaded, choices);
            try std.testing.expect(scenarioBitSet(&reloaded, 8, 8));
            try std.testing.expect(!scenarioBitSet(&reloaded, 8, 64));
            try std.testing.expectEqual(@as(i32, 88), reloaded.field_state.x);
            try std.testing.expectEqual(@as(i32, 88), reloaded.field_state.y);
        }
        try journey.save(io, allocator, temp.dir, reloaded);
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try std.testing.expect(scenarioBitSet(&reloaded, 8, 8));
        try walkTo(allocator, &reloaded, null, 232, 176, &.{});
        try interactFacing(&reloaded, .right, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 8, 16));
        try std.testing.expect(!scenarioBitSet(&reloaded, 8, 64));
        try walkTo(allocator, &reloaded, null, 304, 176, &.{});
        const before_morning_money = reloaded.field_state.progress.money;
        for (reloaded.combat.progress.party.items()) |member| {
            member.hp = 1;
            member.status = .poisoned;
            member.balloons = 2;
            @memset(&member.rune_charges, 0);
        }
        try interactFacing(&reloaded, .left, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 8, 32));
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 8, 64));
        try std.testing.expectEqualStrings("va8_room_5", currentRoomName(&reloaded));
        try std.testing.expectEqual(before_morning_money, reloaded.field_state.progress.money);
        for (reloaded.combat.progress.party.items()) |member| {
            try std.testing.expectEqual(member.max_hp, member.hp);
            try std.testing.expectEqual(.healthy, member.status);
            try std.testing.expectEqual(@as(u8, 0), member.balloons);
            try std.testing.expectEqual(member.max_rune_charges, member.rune_charges);
        }
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor", "odessa" });
        try std.testing.expectEqualStrings("Blueprint", reloaded.sharedItemNames()[0].?);
        try exitTigerwolfNorth(allocator, &reloaded);
        try std.testing.expectEqual(@as(i32, 256), reloaded.field_state.x);
        try std.testing.expectEqual(@as(i32, 272), reloaded.field_state.y);
        try walkThroughEncounters(allocator, &reloaded, "va8_room_9", 272, 280, &.{}, .retreat);
        try std.testing.expectEqualStrings("va8_room_9", currentRoomName(&reloaded));
        try walkThroughEncounters(allocator, &reloaded, "world_a", 152, 56, &.{}, .retreat);
        try std.testing.expect(!scenarioBitSet(&reloaded, 8, 128));
        try walkThroughEncounters(allocator, &reloaded, "va5_room_0", 256, 128, &.{}, .retreat);
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expectEqualStrings("va5_room_0", currentRoomName(&reloaded));
        try std.testing.expect(scenarioBitSet(&reloaded, 8, 128));
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor", "odessa" });
        try std.testing.expectEqualStrings("Blueprint", reloaded.sharedItemNames()[0].?);
        try journey.save(io, allocator, temp.dir, reloaded);
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try std.testing.expect(scenarioBitSet(&reloaded, 8, 128));
        try walkTo(allocator, &reloaded, "world_a", 232, 352, &.{});
        try std.testing.expectEqualStrings("world_a", currentRoomName(&reloaded));
        try std.testing.expectEqual(@as(i32, 256), reloaded.field_state.x);
        try std.testing.expectEqual(@as(i32, 144), reloaded.field_state.y);
        try walkThroughEncounters(allocator, &reloaded, "va5_room_0", 256, 128, &.{}, .retreat);
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        try std.testing.expect(reloaded.field_event == null);
        try std.testing.expectEqual(@as(i32, 232), reloaded.field_state.x);
        try std.testing.expectEqual(@as(i32, 344), reloaded.field_state.y);
        try walkTo(allocator, &reloaded, "va5_room_1", 304, 256, &.{});
        _ = try reloaded.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expectEqualStrings("va5_room_1", currentRoomName(&reloaded));
        try std.testing.expect(scenarioBitSet(&reloaded, 9, 1));
        try walkTo(allocator, &reloaded, null, 96, 112, &.{});
        try interactFacing(&reloaded, .up, &.{1});
        try std.testing.expect(!scenarioBitSet(&reloaded, 9, 2));
        const before_sarady_stay_money = reloaded.field_state.progress.money;
        try interactFacing(&reloaded, .up, &.{0});
        try std.testing.expect(scenarioBitSet(&reloaded, 9, 2));
        try std.testing.expectEqual(before_sarady_stay_money, reloaded.field_state.progress.money);
        try std.testing.expectEqual(@as(i32, 232), reloaded.field_state.x);
        try std.testing.expectEqual(@as(i32, 152), reloaded.field_state.y);
        try journey.save(io, allocator, temp.dir, reloaded);
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try std.testing.expect(scenarioBitSet(&reloaded, 9, 2));
        try walkTo(allocator, &reloaded, null, 104, 328, &.{});
        _ = try reloaded.tickWithFieldEvents(.{ .field = .{ .direction = .down } }, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expectEqualStrings("va5_room_1", currentRoomName(&reloaded));
        try std.testing.expectEqual(@as(i32, 328), reloaded.field_state.y);
        try std.testing.expect(!scenarioBitSet(&reloaded, 9, 4));
        try std.testing.expect(!scenarioBitSet(&reloaded, 9, 8));
        try walkTo(allocator, &reloaded, null, 296, 280, &.{});
        const before_odessa_night = try journey.Snapshot.capture(reloaded);
        const night_choices = [_][]const u8{ &.{ 0, 0 }, &.{ 0, 1 }, &.{ 1, 0 }, &.{ 1, 1, 0 }, &.{ 1, 1, 1 } };
        for (night_choices) |choices| {
            try before_odessa_night.apply(&reloaded);
            reloaded.bind();
            try interactFacing(&reloaded, .left, choices);
            try std.testing.expect(scenarioBitSet(&reloaded, 9, 4));
        }
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 9, 8));
        try std.testing.expect(!scenarioBitSet(&reloaded, 9, 16));
        for (reloaded.shared_items) |item| {
            try std.testing.expect(item == null or !std.mem.eql(u8, item.?, "blueprint"));
        }
        try journey.save(io, allocator, temp.dir, reloaded);
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try std.testing.expect(scenarioBitSet(&reloaded, 9, 8));
        try walkTo(allocator, &reloaded, null, 232, 152, &.{});
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 9, 16));
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor", "odessa" });
        try walkTo(allocator, &reloaded, "va5_room_0", 104, 336, &.{});
        try std.testing.expectEqualStrings("va5_room_0", currentRoomName(&reloaded));
        try journey.save(io, allocator, temp.dir, reloaded);
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try std.testing.expect(scenarioBitSet(&reloaded, 9, 16));
        try walkTo(allocator, &reloaded, "va5_room_1", 304, 256, &.{});
        _ = try reloaded.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        try std.testing.expect(reloaded.field_event == null);
        try std.testing.expect(scenarioBitSet(&reloaded, 9, 16));
        try walkTo(allocator, &reloaded, null, 96, 112, &.{});
        const before_regular_inn = try journey.Snapshot.capture(reloaded);
        reloaded.combat.progress.money = 0;
        reloaded.combat.progress.party.at(0).hp = 0;
        reloaded.combat.progress.party.at(0).status = .unconscious;
        reloaded.field_state.progress = reloaded.combat.progress;
        try interactFacing(&reloaded, .up, &.{0});
        try std.testing.expectEqual(.notice, reloaded.menu.phase);
        try std.testing.expectEqual(.unconscious, reloaded.combat.progress.party.at(0).status);
        try std.testing.expectEqual(@as(u32, 0), reloaded.combat.progress.money);
        try before_regular_inn.apply(&reloaded);
        reloaded.bind();
        reloaded.combat.progress.money = reloaded.combat.progress.cost(50);
        reloaded.combat.progress.party.at(0).hp = 0;
        reloaded.combat.progress.party.at(0).status = .unconscious;
        reloaded.field_state.progress = reloaded.combat.progress;
        try interactFacing(&reloaded, .up, &.{0});
        try std.testing.expectEqual(@as(u32, 0), reloaded.combat.progress.money);
        try std.testing.expectEqual(.healthy, reloaded.combat.progress.party.at(0).status);
        try std.testing.expectEqual(reloaded.combat.progress.party.at(0).max_hp, reloaded.combat.progress.party.at(0).hp);
        try before_regular_inn.apply(&reloaded);
        reloaded.bind();
        try walkTo(allocator, &reloaded, "va5_room_0", 104, 336, &.{});
        try arrangeEarlyBattleParty(&reloaded);
        try std.testing.expectEqual(.front, reloaded.combat.partyRow(3));
        try walkTo(allocator, &reloaded, "world_a", 232, 352, &.{});
        try returnTigerwolfSouth(allocator, &reloaded);
        try std.testing.expectEqual(@as(i32, 344), reloaded.field_state.x);
        try std.testing.expectEqual(@as(i32, 456), reloaded.field_state.y);
        const world_room = reloaded.package.rooms[reloaded.field_state.room];
        try std.testing.expect(!world_room.canStand(344, 456));
        try journey.save(io, allocator, temp.dir, reloaded);
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try std.testing.expectEqual(@as(i32, 456), reloaded.field_state.y);
        var invalid_arrival = try journey.Snapshot.capture(reloaded);
        invalid_arrival.x = 336;
        try std.testing.expect(!world_room.canStand(336, 456));
        try std.testing.expectError(error.InvalidSave, invalid_arrival.validate(reloaded));
        invalid_arrival.x = world_room.width;
        try std.testing.expectError(error.InvalidSave, invalid_arrival.validate(reloaded));
        try stepToCoord(&reloaded, .down);
        try std.testing.expectEqual(@as(i32, 464), reloaded.field_state.y);
        try stepToCoord(&reloaded, .up);
        try std.testing.expectEqual(@as(i32, 464), reloaded.field_state.y);
        // Recover from the pass and buy supplies before entering the hideout raid.
        try walkThroughEncounters(allocator, &reloaded, "va2_room_0", 832, 408, &.{}, .retreat);
        try walkTo(allocator, &reloaded, "va2_room_4", 288, 544, &.{});
        try walkTo(allocator, &reloaded, null, 112, 272, &.{});
        try interactFacing(&reloaded, .up, &.{0});
        for (0..60) |_| _ = try reloaded.tickWithFieldEvents(.{}, .{});
        for (reloaded.combat.progress.party.items()) |member| {
            try std.testing.expectEqual(member.max_hp, member.hp);
            try std.testing.expectEqual(member.max_rune_charges, member.rune_charges);
        }
        try walkTo(allocator, &reloaded, "va2_room_0", 120, 368, &.{});
        try walkTo(allocator, &reloaded, "va2_room_5", 544, 512, &.{});
        try walkTo(allocator, &reloaded, null, 184, 240, &.{});
        try interactService(&reloaded, .up);
        for (0..reloaded.combat.partyCount()) |member| try buyStockItem(&reloaded, .medicine, member);
        _ = try reloaded.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
        try walkTo(allocator, &reloaded, "va2_room_0", 184, 368, &.{});
        try walkTo(allocator, &reloaded, "world_a", 608, 624, &.{});
        try enterLenankampHideout(allocator, &reloaded);
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 9, 32));
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor" });
        try walkTo(allocator, &reloaded, null, 448, 80, &.{});
        _ = try reloaded.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expectEqualStrings("va3_room_1", currentRoomName(&reloaded));
        try std.testing.expect(!scenarioBitSet(&reloaded, 9, 64));
        try std.testing.expect(!scenarioBitSet(&reloaded, 47, 1));
        try walkThroughEncounters(allocator, &reloaded, null, 184, 96, &.{}, .prepared);
        try std.testing.expect(scenarioBitSet(&reloaded, 47, 1));
        try std.testing.expect(!scenarioBitSet(&reloaded, 47, 2));
        try journey.save(io, allocator, temp.dir, reloaded);
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try walkThroughEncounters(allocator, &reloaded, null, 240, 272, &.{}, .prepared);
        try std.testing.expect(scenarioBitSet(&reloaded, 47, 2));
        const after_raid_money = reloaded.field_state.progress.money;
        try walkTo(allocator, &reloaded, null, 240, 280, &.{});
        try walkTo(allocator, &reloaded, null, 184, 96, &.{});
        try std.testing.expectEqual(journey.Mode.field, reloaded.mode);
        try std.testing.expectEqual(after_raid_money, reloaded.field_state.progress.money);
        try std.testing.expect(!scenarioBitSet(&reloaded, 10, 1));
        try journey.save(io, allocator, temp.dir, reloaded);
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try std.testing.expect(scenarioBitSet(&reloaded, 47, 1));
        try std.testing.expect(scenarioBitSet(&reloaded, 47, 2));
        try journey.save(io, allocator, temp.dir, reloaded);
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try std.testing.expect(scenarioBitSet(&reloaded, 9, 32));
        try expectPartyOrder(&reloaded, &.{ "hero", "gremio", "cleo", "viktor" });
        try walkTo(allocator, &reloaded, null, 320, 392, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 9, 128));
        try walkThroughEncounters(allocator, &reloaded, null, 272, 520, &.{}, .prepared);
        try std.testing.expect(scenarioBitSet(&reloaded, 10, 1));
        try std.testing.expect(!scenarioBitSet(&reloaded, 10, 2));
        const before_odessa_death = try journey.Snapshot.capture(reloaded);
        const death_choices = [_][]const u8{ &.{1}, &.{ 0, 1 }, &.{ 0, 0, 1 }, &.{ 0, 0, 0 } };
        for (death_choices) |choices| {
            try before_odessa_death.apply(&reloaded);
            reloaded.bind();
            try walkTo(allocator, &reloaded, null, 80, 512, choices);
            try std.testing.expectEqualStrings("va3_room_2", currentRoomName(&reloaded));
            try std.testing.expect(scenarioBitSet(&reloaded, 10, 2));
            try std.testing.expectEqual(@as(u8, 2), reloaded.combat.progress.story.scenario.?.soul_eater_spell_slots);
            try std.testing.expectEqualStrings("Earrings", reloaded.sharedItemNames()[0].?);
            try std.testing.expect(reloaded.combat.rune(0).?.spells[1] != null);
            try std.testing.expectEqual(@as(?usize, null), reloaded.combat.rune(0).?.spells[2]);
        }
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expect(scenarioBitSet(&reloaded, 10, 4));
        try journey.save(io, allocator, temp.dir, reloaded);
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try std.testing.expectEqual(@as(u8, 2), reloaded.combat.progress.story.scenario.?.soul_eater_spell_slots);
        try std.testing.expectEqualStrings("Earrings", reloaded.sharedItemNames()[0].?);
        var invalid_rune = try journey.Snapshot.capture(reloaded);
        invalid_rune.story.scenario.?.soul_eater_spell_slots = 0;
        try std.testing.expectError(error.InvalidSoulEaterProgress, invalid_rune.validate(reloaded));
        invalid_rune.story.scenario.?.soul_eater_spell_slots = 5;
        try std.testing.expectError(error.InvalidSoulEaterProgress, invalid_rune.validate(reloaded));
        invalid_rune.story.scenario.?.soul_eater_spell_slots = 2;
        invalid_rune.schema = "suikoden-journey-save/26";
        try std.testing.expectError(error.UnsupportedSaveVersion, invalid_rune.validate(reloaded));
        try walkTo(allocator, &reloaded, null, 448, 80, &.{});
        _ = try reloaded.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
        _ = try drainFieldEvent(&reloaded, &.{});
        try std.testing.expectEqualStrings("va3_room_1", currentRoomName(&reloaded));
        try walkTo(allocator, &reloaded, null, 80, 512, &.{});
        try std.testing.expectEqual(@as(u8, 2), reloaded.combat.progress.story.scenario.?.soul_eater_spell_slots);
        try std.testing.expectEqualStrings("Earrings", reloaded.sharedItemNames()[0].?);
        try std.testing.expectEqual(@as(?[]const u8, null), reloaded.sharedItemNames()[1]);
        try walkTo(allocator, &reloaded, "va3_room_2", 296, 48, &.{});
        try walkTo(allocator, &reloaded, "va3_room_0", 248, 352, &.{});
        try walkTo(allocator, &reloaded, "world_a", 376, 736, &.{});
        try walkThroughEncounters(allocator, &reloaded, "va6_room_1", 480, 888, &.{}, .retreat);
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&reloaded, &.{0});
        try std.testing.expect(scenarioBitSet(&reloaded, 10, 8));
        try walkTo(allocator, &reloaded, "va6_room_0", 184, 232, &.{});
        try walkTo(allocator, &reloaded, "va6_room_2", 248, 152, &.{});
        _ = try reloaded.tickWithFieldEvents(.{}, .{});
        _ = try drainFieldEvent(&reloaded, &.{1});
        try std.testing.expect(scenarioBitSet(&reloaded, 10, 16));
        try walkTo(allocator, &reloaded, "world_b", 24, 232, &.{});
        try std.testing.expectEqualStrings("world_b", currentRoomName(&reloaded));
        try journey.save(io, allocator, temp.dir, reloaded);
        try journey.restore(io, allocator, temp.dir, &reloaded);
        reloaded.bind();
        try std.testing.expect(scenarioBitSet(&reloaded, 10, 8));
        try std.testing.expectEqual(@as(u8, 2), reloaded.combat.progress.story.scenario.?.soul_eater_spell_slots);
    }
}

test "canonical Soul Eater spell slots persist without changing charges or the catalogue" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const rules = state.combat.content.systems.?;
    const index = rules.runeIndex("soul_eater").?;
    // Supplied attachment isolates spell visibility from the story grant event.
    state.combat.characterMut(0).rune = index;
    const charges = state.combat.progress.party.at(0).rune_charges;
    for (1..5) |slots| {
        state.combat.progress.story.scenario.?.soul_eater_spell_slots = @intCast(slots);
        const rune = state.combat.rune(0).?;
        for (0..4) |tier| {
            try std.testing.expectEqual(tier < slots, rune.spells[tier] != null);
            try std.testing.expect(rules.runes[index].spells[tier] != null);
        }
        try std.testing.expectEqual(charges, state.combat.progress.party.at(0).rune_charges);
        const bytes = try @import("zon_load").stringifyExactAlloc(allocator, state.combat.progress.story.scenario.?);
        defer allocator.free(bytes);
        const restored = try @import("zon_load").parseFromSlice(event_runtime.StoryState, allocator, bytes, .{});
        defer restored.deinit();
        try std.testing.expectEqual(slots, restored.value.soul_eater_spell_slots);
    }
    const legacy = try @import("zon_load").parseFromSlice(event_runtime.StoryState, allocator, "{}", .{});
    defer legacy.deinit();
    try std.testing.expectEqual(@as(u8, 1), legacy.value.soul_eater_spell_slots);
    state.combat.progress.story.scenario.?.soul_eater_spell_slots = 0;
    try std.testing.expectError(error.InvalidSoulEaterProgress, state.combat.progress.validate());
    state.combat.progress.story.scenario.?.soul_eater_spell_slots = 5;
    try std.testing.expectError(error.InvalidSoulEaterProgress, state.combat.progress.validate());
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const room = try canonicalFieldRoom(a, "va3_room_1");
    const unsupported: FieldRooms.Packet = .{ .schema = "suikoden-battle-field-events/19", .rooms = &.{room} };
    try std.testing.expectError(error.InvalidBattleFieldEvents, FieldRooms.open(a, try zon.stringifyAlloc(a, unsupported), state.package));
}

test "canonical Odessa scene preserves a full shared inventory and still continues" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    // Supplied raid checkpoint isolates the source append-failure boundary.
    for ([_][]const u8{ "gremio", "cleo", "viktor" }) |id| try state.joinPartyMember(state.party_catalog.?, state.party_bindings, id);
    state.field_state.progress = state.combat.progress;
    state.combat.characterMut(0).rune = state.combat.content.systems.?.runeIndex("soul_eater").?;
    setScenarioBit(&state, 9, 32 | 128);
    setScenarioBit(&state, 10, 1);
    setScenarioBit(&state, 47, 3);
    var count: usize = 0;
    for (state.shared_item_catalogue.?.items) |item| {
        if (item.ownership != .shared_key or std.mem.eql(u8, item.id, "earrings")) continue;
        state.shared_items[count] = item.id;
        count += 1;
        if (count == state.shared_items.len) break;
    }
    try std.testing.expectEqual(state.shared_items.len, count);
    const before = state.shared_items;
    state.field_state.enterRoom(state.package.roomIndex("va3_room_1").?, .{ .x = 96, .y = 512 });
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    try walkTo(allocator, &state, null, 80, 512, &.{1});
    try std.testing.expectEqualStrings("va3_room_2", currentRoomName(&state));
    try std.testing.expectEqualDeep(before, state.shared_items);
    try std.testing.expect(scenarioBitSet(&state, 10, 2));
    try std.testing.expectEqual(@as(u8, 2), state.combat.progress.story.scenario.?.soul_eater_spell_slots);
}
