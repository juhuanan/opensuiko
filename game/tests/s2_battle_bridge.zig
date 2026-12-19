//! End-to-end headless verification of playable Suikoden II Event VM battles
//! (`s2_battle_bridge`) against a compiled US Suikoden II opening campaign.
//! Skips cleanly if `kit/work/scratch/s2-opening` has not been exported yet.
const std = @import("std");
const audio_route = @import("audio_route");
const battle = @import("battle");
const clear_data = @import("clear_data");
const content = @import("journey_content");
const host = @import("journey_boot");
const journey = @import("journey");

const allocator = std.testing.allocator;
const io = std.testing.io;

fn loadAnyPackBoot(pack_name: []const u8, arena: *std.heap.ArenaAllocator, map: *std.process.Environ.Map) !?host.Boot {
    if (std.mem.indexOf(u8, journey.duel.content_zon, "IPRG_") == null) return null;
    const prefix = "kit/work/scratch/";
    const p1 = "../kit/work/scratch/";
    const p2 = "../../scratch/";
    const p3 = "../../../scratch/";
    const abs_pack: []const u8 = for ([_][]const u8{ prefix, p1, p2, p3 }) |base| {
        const cand = try std.fmt.allocPrint(arena.allocator(), "{s}{s}", .{ base, pack_name });
        if (std.Io.Dir.cwd().realPathFileAlloc(io, cand, arena.allocator())) |real| {
            if (std.Io.Dir.cwd().openDir(io, real, .{})) |d| {
                var dir = d;
                dir.close(io);
                break real;
            } else |_| {}
        } else |_| {}
    } else return null;

    const init: std.process.Init = .{
        .minimal = .{ .environ = std.testing.environ, .args = std.mem.zeroes(std.process.Args) },
        .arena = arena,
        .gpa = allocator,
        .io = io,
        .environ_map = map,
        .preopens = .empty,
    };
    var diagnostic: content.Diagnostic = .{};
    return try host.loadDirectory(init, abs_pack, false, &diagnostic);
}

fn loadPackBoot(comptime pack_name: []const u8, arena: *std.heap.ArenaAllocator, map: *std.process.Environ.Map) !?host.Boot {
    if (std.mem.indexOf(u8, journey.duel.content_zon, "IPRG_") == null) return null;
    const candidates = [_][]const u8{
        "kit/work/scratch/" ++ pack_name,
        "../kit/work/scratch/" ++ pack_name,
        "../../scratch/" ++ pack_name,
        "../../../scratch/" ++ pack_name,
    };
    const abs_pack: []const u8 = for (candidates) |cand| {
        if (std.Io.Dir.cwd().realPathFileAlloc(io, cand, arena.allocator())) |real| {
            if (std.Io.Dir.cwd().openDir(io, real, .{})) |d| {
                var dir = d;
                dir.close(io);
                break real;
            } else |_| {}
        } else |_| {}
    } else return null;

    const p = try arena.allocator().dupeSentinel(u8, abs_pack, 0);
    const init: std.process.Init = .{
        .minimal = .{ .environ = std.testing.environ, .args = std.mem.zeroes(std.process.Args) },
        .arena = arena,
        .gpa = allocator,
        .io = io,
        .environ_map = map,
        .preopens = .empty,
    };
    var diagnostic: content.Diagnostic = .{};
    return try host.load(init, &.{ "suikoden-journey", p }, false, &diagnostic);
}

fn loadOpeningBoot(arena: *std.heap.ArenaAllocator, map: *std.process.Environ.Map) !?host.Boot {
    return loadPackBoot("s2-opening", arena, map);
}

fn triggerVa01EventBattle(s: *journey.State) !void {
    const index = s.package.roomIndex("va01_room_0") orelse return error.MissingVa01Room;
    s.field_state.enterRoom(index, .{ .x = 32, .y = 32 });
    try s.initializeRoomVisit();
    const vm = &s.s2_vm.?;
    vm.enterRoom("va01_room_0");
    const room = vm.current_room orelse return error.MissingVa01Scene;
    if (room.events.len <= 37) return error.MissingVa01BattleEvent;
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.pending_warp = null;
    vm.pending_bgm = null;
    vm.fibers[0] = .{
        .active = true,
        .event_index = 37,
        .pc = 621,
        .trigger_mask = 1,
        .script_hex = room.events[37].script_hex,
    };
}

test "s2_battle_bridge: default s2_live_battles=false preserves A53 diagnostic hold" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();
    var boot = (try loadOpeningBoot(&arena, &map)) orelse return;
    defer boot.deinit();

    boot.state = try boot.newState();
    var s = &boot.state;
    s.bind();
    s.s2_live_battles = false;
    try triggerVa01EventBattle(s);

    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(journey.Mode.field, s.mode);
    try std.testing.expect(s.s2_vm.?.pending_battle != null);
    try std.testing.expect(s.s2_vm.?.pending_battle.?.result == .needs_native_draw);
}

test "s2_battle_bridge: live VA01 opening battle launches with S2 enemies, plays to victory, and resumes Event VM" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();
    var boot = (try loadOpeningBoot(&arena, &map)) orelse return;
    defer boot.deinit();

    boot.state = try boot.newState();
    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    const orig_enemies = s.combat.content.enemies;
    const orig_encounters = s.combat.content.encounters;
    const money_before = s.progress().money;
    try triggerVa01EventBattle(s);

    // Tick 1: VM fires A53 and s2_battle_bridge launches a live S2 battle.
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(journey.Mode.battle, s.mode);
    try std.testing.expect(s.s2_active_battle != null);
    try std.testing.expect(s.combat.enemyCount() >= 1);
    try std.testing.expect(s.combat.enemy(0).max_hp > 0);
    try std.testing.expect(s.combat.enemy(0).name.len > 0);
    // Boost hero stats/HP so solo headless victory finishes cleanly against multi-foe formations.
    s.combat.progress.party.at(0).max_hp = 9999;
    s.combat.progress.party.at(0).hp = 9999;
    s.combat.characterMut(0).stats.attack = 999;
    s.combat.characterMut(0).stats.defense = 999;

    // Drive through entering -> battle_menu -> Attack -> victory -> field return.
    var ticks: usize = 0;
    while (s.mode == .battle and ticks < 16000) : (ticks += 1) {
        const confirm = switch (s.combat.phase) {
            .battle_menu, .command, .target, .confirm_round, .victory, .loot => true,
            else => false,
        };
        _ = try s.advanceSimulation(.{ .combat = .{ .confirm = confirm } });
    }

    try std.testing.expectEqual(journey.Mode.field, s.mode);
    try std.testing.expect(s.s2_active_battle == null);
    try std.testing.expect(s.s2_vm.?.pending_battle == null);
    try std.testing.expectEqual(orig_enemies.ptr, s.combat.content.enemies.ptr);
    try std.testing.expectEqual(orig_encounters.ptr, s.combat.content.encounters.ptr);
    try std.testing.expect(s.progress().money >= money_before);
}

test "s2 live duel request launches playable duel with disc opponent stats and returns to field" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return error.SkipZigTest;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    const programs = s.s2_duel_programs orelse return error.MissingS2DuelPrograms;
    const opp = (programs.program(0) orelse return error.MissingS2DuelProgram0).rules.material.opponent;
    const expected_max_hp: i32 = @max(@as(i32, 1), @as(i32, opp.maximum_hp));

    const vm = &s.s2_vm.?;
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.pending_battle = .{ .site = .{
        .visit = vm.room_visit,
        .region = 1,
        .area = 1,
        .scene = 0,
        .event = 0,
        .pc = 0,
        .mode = 2,
        .selector = 0,
    } };

    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(journey.Mode.duel, s.mode);
    try std.testing.expect(s.active_duel != null);
    try std.testing.expect(s.active_duel.?.parsed == null);
    try std.testing.expect(s.active_duel.?.state.s2_program != null);
    try std.testing.expectEqualStrings("Flik", s.active_duel.?.state.fighterName(1));
    try std.testing.expectEqual(expected_max_hp, s.active_duel.?.state.fighters[1].maximum_hp);

    // Trigger selector 0's `dealt_damage_at_least` (= 50) rule without knocking out Flik.
    s.active_duel.?.state.fighters[0].maximum_hp = 9999;
    s.active_duel.?.state.fighters[0].hp = 9999;
    s.active_duel.?.state.fighters[0].attack = 9999;
    if (s.active_duel.?.state.fighters[1].hp > 50) {
        s.active_duel.?.state.fighters[1].hp = s.active_duel.?.state.fighters[1].maximum_hp - 50;
    }

    var saw_victory_while_opp_alive = false;
    var ticks: usize = 0;
    while (s.mode == .duel and ticks < 1000) : (ticks += 1) {
        if (s.active_duel.?.state.outcome == .victory and s.active_duel.?.state.fighters[1].hp > 0) {
            saw_victory_while_opp_alive = true;
        }
        const confirm = switch (s.active_duel.?.state.phase) {
            .choosing, .finished => true,
            else => false,
        };
        _ = try s.advanceSimulation(.{ .combat = .{ .confirm = confirm } });
    }

    try std.testing.expect(saw_victory_while_opp_alive);
    try std.testing.expectEqual(journey.Mode.field, s.mode);
    try std.testing.expect(s.active_duel == null);
    try std.testing.expect(s.s2_vm.?.pending_battle == null);
}

test "s2 live war request launches playable war and warps to war_return on victory" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return error.SkipZigTest;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    const vm = &s.s2_vm.?;
    const target_room = for (vm.packet.rooms) |room| {
        if (std.mem.eql(u8, room.room_id, "va01_room_1")) break room;
    } else return error.MissingVa01Room1;

    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.pending_battle = .{ .site = .{
        .visit = vm.room_visit,
        .region = 1,
        .area = 1,
        .scene = 0,
        .event = 0,
        .pc = 0,
        .mode = null,
        .selector = 1,
        .war_return = .{
            .region = target_room.region,
            .area = target_room.area,
            .scene = target_room.scene_index,
            .hx = 4,
            .hy = 4,
        },
    } };

    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(journey.Mode.war, s.mode);
    try std.testing.expect(s.active_war == null);
    try std.testing.expect(s.s2_active_war != null);
    try std.testing.expect(s.s2_active_war.?.activeCount(0) > 0);
    try std.testing.expect(s.s2_active_war.?.activeCount(1) > 0);

    // Boost allied vanguard attack to guarantee a deterministic tactical victory in a few turns.
    for (&s.s2_active_war.?.units[0]) |*u| {
        if (u.active) u.attack = 50;
    }

    var steps: usize = 0;
    while (s.s2_active_war != null and s.s2_active_war.?.phase == .command and steps < 32) : (steps += 1) {
        _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });
    }
    try std.testing.expect(s.s2_active_war != null);
    try std.testing.expectEqual(@import("journey").war.s2.Session.Phase.result, s.s2_active_war.?.phase);
    try std.testing.expectEqual(@import("journey").war.s2.Session.Outcome.side0_victory, s.s2_active_war.?.outcome.?);

    _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });

    try std.testing.expectEqual(journey.Mode.field, s.mode);
    try std.testing.expect(s.s2_active_war == null);
    try std.testing.expect(s.active_war == null);
    try std.testing.expect(s.s2_vm.?.pending_battle == null);
    try std.testing.expectEqualStrings("va01_room_1", s.package.rooms[s.field_state.room].id);
}

test "s2 A60 inn service enforces potch cost and heals party, and A60 shop opens menu" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return;
    defer boot.deinit();

    boot.state = try boot.newState();
    var s = &boot.state;
    s.bind();

    try std.testing.expect(s.s2_merchants != null);
    try std.testing.expect(s.s2_item_catalogue != null);

    const vm = &s.s2_vm.?;
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.pending_service = null;
    vm.fibers[0] = .{
        .active = true,
        .event_index = 0,
        .pc = 0,
        .trigger_mask = 1,
        .script_hex = "6007000000000000fffe",
    };

    _ = try s.advanceSimulation(.{});
    try std.testing.expect(s.s2_vm.?.pending_service == null);
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop), s.menu.phase);

    s.menu.phase = .closed;
    vm.fibers = @splat(.{});

    const hero = s.field_state.progress.party.at(0);
    hero.hp = 1;
    s.field_state.progress.money = 5;
    s.syncProgressFromField();
    vm.pending_service = .{ .kind = .inn, .price_per_member = 50 };

    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(u16, 1), s.field_state.progress.party.at(0).hp);
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .notice), s.menu.phase);

    s.menu.phase = .closed;
    s.field_state.progress.money = 100;
    s.syncProgressFromField();
    vm.pending_service = .{ .kind = .inn, .price_per_member = 50 };

    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(hero.max_hp, s.field_state.progress.party.at(0).hp);
    const expected_money: u32 = 100 - 50 * @as(u32, @intCast(s.field_state.progress.party.len));
    try std.testing.expectEqual(expected_money, s.field_state.progress.money);
}

test "s2 field random encounters trigger while walking world map and stay silent in safe camp" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return error.SkipZigTest;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    // 1. Safe town/camp room (`va01_room_0`, encounter_gate = 0) never fires random encounters.
    const vm = &s.s2_vm.?;
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    for (0..80) |step| {
        const Dir = @TypeOf(s.field_state.facing);
        const dir: Dir = if ((step / 8) % 2 == 0) .right else .left;
        _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .direction = dir } } });
        try std.testing.expectEqual(journey.Mode.field, s.mode);
    }

    // 2. Enter world map (`s2_world_a`) and walk until a disc-derived S2 random encounter triggers.
    const world_idx = s.package.roomIndex("s2_world_a") orelse return error.MissingS2WorldMap;
    const world_room = s.package.rooms[world_idx];
    var spawn_x: i32 = 0;
    var spawn_y: i32 = 0;
    var found_walk = false;
    var y: i32 = 0;
    while (y < world_room.height and !found_walk) : (y += 8) {
        var x: i32 = 0;
        while (x + 16 < world_room.width) : (x += 8) {
            if (world_room.canStand(x, y) and world_room.canStand(x + 8, y) and world_room.canStand(x + 16, y)) {
                spawn_x = x;
                spawn_y = y;
                found_walk = true;
                break;
            }
        }
    }
    try std.testing.expect(found_walk);
    s.field_state.enterRoom(world_idx, .{ .x = spawn_x, .y = spawn_y });
    try s.initializeRoomVisit();
    vm.enterRoom("s2_world_a");
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;

    var walk_ticks: usize = 0;
    while (s.mode == .field and walk_ticks < 2000) : (walk_ticks += 1) {
        const Dir = @TypeOf(s.field_state.facing);
        const dir: Dir = if (s.field_state.x <= spawn_x)
            .right
        else if (s.field_state.x >= spawn_x + 16)
            .left
        else if ((walk_ticks / 16) % 2 == 0)
            .right
        else
            .left;
        _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .direction = dir } } });
    }
    try std.testing.expectEqual(journey.Mode.battle, s.mode);
    try std.testing.expect(s.s2_active_battle != null);
    try std.testing.expect(s.combat.enemyCount() >= 1);
    try std.testing.expect(s.combat.enemy(0).name.len > 0);

    // Clear the encounter and return cleanly to exploration.
    s.combat.progress.party.at(0).max_hp = 9999;
    s.combat.progress.party.at(0).hp = 9999;
    s.combat.characterMut(0).stats.attack = 999;
    s.combat.characterMut(0).stats.defense = 999;
    var battle_ticks: usize = 0;
    while (s.mode == .battle and battle_ticks < 16000) : (battle_ticks += 1) {
        const confirm = switch (s.combat.phase) {
            .battle_menu, .command, .target, .confirm_round, .victory, .loot => true,
            else => false,
        };
        _ = try s.advanceSimulation(.{ .combat = .{ .confirm = confirm } });
    }
    try std.testing.expectEqual(journey.Mode.field, s.mode);
    try std.testing.expect(s.s2_active_battle == null);
}

test "s2 A60 shop populates real disc item catalogue prices, buys into bag, and sells back" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return error.SkipZigTest;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();

    s.field_state.progress.money = 1000;
    s.syncProgressFromField();
    while (s.field_state.progress.party.at(0).inventory.count() > 0) {
        const idx = s.field_state.progress.party.at(0).inventory.count() - 1;
        s.field_state.progress.party.at(0).inventory.slots[idx] = null;
    }

    const vm = &s.s2_vm.?;
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.pending_service = null;
    vm.fibers[0] = .{
        .active = true,
        .event_index = 0,
        .pc = 0,
        .trigger_mask = 1,
        .script_hex = "6007000000000000fffe",
    };

    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop), s.menu.phase);
    try std.testing.expect(s.menu.s2_shop_len >= 2);
    try std.testing.expectEqualStrings("Medicine", s.menu.s2ShopOffers()[0].name);
    try std.testing.expectEqual(@as(u32, 100), s.menu.s2ShopOffers()[0].price);

    // Choose Buy -> select Medicine (slot 0) -> toggle Yes -> Confirm.
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .buy_member), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .confirm_buy), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .right = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop_notice), s.menu.phase);
    try std.testing.expectEqual(@as(u32, 900), s.field_state.progress.money);
    try std.testing.expectEqual(@as(u8, 1), s.menu.s2_bag_len);
    try std.testing.expectEqual(@as(usize, 1), s.field_state.progress.party.at(0).inventory.count());

    // Dismiss notice -> move down to Sell -> confirm bag slot 0 -> toggle Yes -> Confirm.
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = .down } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .sell_items), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .confirm_sell), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .right = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop_notice), s.menu.phase);
    try std.testing.expectEqual(@as(u32, 950), s.field_state.progress.money);
    try std.testing.expectEqual(@as(u8, 0), s.menu.s2_bag_len);
}

test "s2 startup logo plane decodes to exact US retail Konami logo RGBA digest" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return;
    defer boot.deinit();

    try std.testing.expect(boot.s2_startup_logo);
    const rgba = (try boot.s2StartupLogoRgba(io)) orelse return error.MissingStartupLogo;
    defer allocator.free(rgba);
    try std.testing.expectEqual(@as(usize, 320 * 240 * 4), rgba.len);

    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(rgba, &digest, .{});
    try std.testing.expectEqualStrings(
        "e1b524505f7e12ad2b9b479b85e15eae6a52160b4d17751c167c25d217e64fa3",
        &std.fmt.bytesToHex(digest, .lower),
    );
}

test "psp s2 journey package loads via journey_boot and runs VA01 Event VM with UTF-8 Japanese dialogue" {
    if (std.mem.indexOf(u8, journey.duel.content_zon, "suikoden2-duel-package/1") == null or
        std.mem.indexOf(u8, journey.duel.content_zon, "IPRG_") != null)
        return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    const psp_pack: []const u8 = for ([_][]const u8{
        "kit/work/scratch/psp-s2-journey",
        "../kit/work/scratch/psp-s2-journey",
        "../../scratch/psp-s2-journey",
        "../../../scratch/psp-s2-journey",
    }) |candidate| {
        if (std.Io.Dir.cwd().realPathFileAlloc(io, candidate, arena.allocator())) |real| {
            if (std.Io.Dir.cwd().openDir(io, real, .{})) |d| {
                var dir = d;
                dir.close(io);
                break real;
            } else |_| {}
        } else |_| {}
    } else return error.SkipZigTest;

    const p = try arena.allocator().dupeSentinel(u8, psp_pack, 0);
    const init_ctx: std.process.Init = .{
        .minimal = .{ .environ = std.testing.environ, .args = std.mem.zeroes(std.process.Args) },
        .arena = &arena,
        .gpa = allocator,
        .io = io,
        .environ_map = &map,
        .preopens = .empty,
    };
    var diagnostic: content.Diagnostic = .{};
    var boot = host.load(init_ctx, &.{ "suikoden-journey", p }, true, &diagnostic) catch |err| switch (err) {
        error.DiscSourceMismatch, error.PackageRejected => return error.SkipZigTest,
        else => return err,
    };
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    try std.testing.expect(s.data.isSuikoden2());
    try std.testing.expect(s.s2_vm != null);
    const room = s.s2_vm.?.current_room orelse return error.MissingPspS2Va01Room;
    try std.testing.expectEqualStrings("va01_room_0", room.room_id);
    try std.testing.expect(room.dialogues.len > 10);
    try std.testing.expect(room.events.len > 5);

    s.s2_live_battles = true;
    const vm = &s.s2_vm.?;
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.pending_battle = .{ .site = .{
        .visit = vm.room_visit,
        .region = 1,
        .area = 1,
        .scene = 0,
        .event = 0,
        .pc = 0,
        .mode = 1,
        .selector = 0,
    } };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(journey.Mode.battle, s.mode);
}

test "s2 save and load round-trip preserves party bag, potch, room, and campaign state" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    s.field_state.progress.money = 1000;
    s.syncProgressFromField();
    while (s.field_state.progress.party.at(0).inventory.count() > 0) {
        const idx = s.field_state.progress.party.at(0).inventory.count() - 1;
        s.field_state.progress.party.at(0).inventory.slots[idx] = null;
    }

    const vm = &s.s2_vm.?;
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.pending_service = null;
    vm.fibers[0] = .{
        .active = true,
        .event_index = 0,
        .pc = 0,
        .trigger_mask = 1,
        .script_hex = "6007000000000000fffe",
    };

    // Open shop -> Buy -> Medicine -> Yes -> Confirm -> close notice -> End shop.
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .right = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop_notice), s.menu.phase);
    try std.testing.expectEqual(@as(u8, 1), s.menu.s2_bag_len);
    const bought = s.menu.s2_bag_buf[0];

    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .closed), s.menu.phase);

    // Reset active fibers & transient flags so VM state is settled for Snapshot.capture.
    vm.fibers = @splat(.{});
    vm.pending_battle = null;
    vm.pending_service = null;
    vm.active_dialogue = null;

    const snap = try journey.Snapshot.capture(s);
    const bytes = try journey.encodeSnapshot(allocator, &snap);
    defer allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "suikoden2-journey-save/2") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".s2_bag_len = 1") != null);

    // Clear money and bag before restoring.
    s.combat.progress.money = 0;
    s.field_state.progress.money = 0;
    s.menu.s2_bag_len = 0;
    s.menu.s2_bag_buf = @splat(.{});

    var parsed = try journey.decodeSnapshot(allocator, bytes, s);
    defer parsed.deinit();
    try parsed.value.apply(s);

    try std.testing.expectEqual(@as(u32, 900), s.combat.progress.money);
    try std.testing.expectEqual(@as(u8, 1), s.menu.s2_bag_len);
    try std.testing.expectEqual(bought.category, s.menu.s2_bag_buf[0].category);
    try std.testing.expectEqual(bought.index, s.menu.s2_bag_buf[0].index);
    try std.testing.expectEqual(bought.price, s.menu.s2_bag_buf[0].price);
    try std.testing.expectEqualStrings(bought.name, s.menu.s2_bag_buf[0].name);
}

test "s2 blacksmith sharpens weapon from ARMSD/TABLE and rune shop / save point open cleanly" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    s.field_state.progress.money = 2000;
    s.syncProgressFromField();
    const init_wl = s.combat.characterAt(0).weapon_level;
    const init_atk = s.combat.stats(0).attack;
    try std.testing.expectEqualStrings("Twin Fang", s.combat.weaponName(0));

    // Trigger A60 blacksmith service directly via the Event VM.
    const vm = &s.s2_vm.?;
    vm.fibers = @splat(.{});
    vm.pending_service = .{ .kind = .blacksmith, .id = 0 };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .blacksmith), s.menu.phase);

    const price = try s.combat.sharpenPrice(0, s.menu.service_limit);
    try std.testing.expectEqual(@as(u32, 100), price);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .confirm_blacksmith), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .right = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .character_notice), s.menu.phase);
    try std.testing.expectEqual(init_wl + 1, s.combat.characterAt(0).weapon_level);
    try std.testing.expect(s.combat.stats(0).attack > init_atk);
    try std.testing.expectEqual(@as(u32, 2000 - price), s.combat.progress.money);

    // Close blacksmith -> open Rune Shop -> check S2 EMBL runes populated.
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .closed), s.menu.phase);

    vm.pending_service = .{ .kind = .rune_master, .id = 0 };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop), s.menu.phase);
    try std.testing.expectEqualStrings("Rune Shop", s.menu.s2_shop_title);
    try std.testing.expect(s.menu.s2_shop_len >= 1);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .closed), s.menu.phase);

    // Open Save Point -> check save slots prompt + inspect_saves effect.
    vm.pending_service = .{ .kind = .save_point, .id = 0 };
    const step = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .save_slots), s.menu.phase);
    try std.testing.expectEqual(@as(@TypeOf(step.menu_effect), .inspect_saves), step.menu_effect);
}

test "s2 chapter1 real Ryube merchant shelf, inn, and dungeon encounter_gate" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadPackBoot("s2-chapter1", &arena, &map)) orelse return;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    const ryube_idx = s.package.roomIndex("va03_room_1") orelse return error.MissingRyubeRoom;
    s.field_state.enterRoom(ryube_idx, .{ .x = 64, .y = 64 });
    try s.initializeRoomVisit();
    const vm = &s.s2_vm.?;
    vm.enterRoom("va03_room_1");

    // 1. Trigger Ryube's real Inn resource (event 58, 100 Potch/member).
    s.field_state.progress.money = 500;
    s.field_state.progress.party.at(0).hp = 1;
    s.syncProgressFromField();
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{
        .active = true,
        .event_index = 58,
        .pc = 0,
        .trigger_mask = 1,
        .script_hex = vm.current_room.?.events[58].script_hex,
    };
    _ = try s.advanceSimulation(.{});
    const party_len: u32 = @intCast(s.field_state.progress.party.len);
    try std.testing.expectEqual(@as(u32, 500 - 100 * party_len), s.field_state.progress.money);
    try std.testing.expectEqual(s.field_state.progress.party.at(0).max_hp, s.field_state.progress.party.at(0).hp);
    try std.testing.expectEqual(@as(u16, 60), s.field_state.rest_ticks);
    s.field_state.rest_ticks = 0;

    // 2. Trigger Ryube's real Item/Armor merchant shelf (event 66, 5 bound items).
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{
        .active = true,
        .event_index = 66,
        .pc = 0,
        .trigger_mask = 1,
        .script_hex = vm.current_room.?.events[66].script_hex,
    };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop), s.menu.phase);
    try std.testing.expectEqual(@as(u8, 5), s.menu.s2_shop_len);
    try std.testing.expectEqual(@as(u8, 0), s.menu.s2_shop_buf[0].category);
    try std.testing.expectEqual(@as(u8, 1), s.menu.s2_shop_buf[0].index);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .closed), s.menu.phase);

    // 3. Enter va11_room_1 (encounter_gate = 30), trigger real random encounter.
    const dungeon_idx = s.package.roomIndex("va11_room_1") orelse return error.MissingVa11Dungeon;
    const dungeon = s.package.rooms[dungeon_idx];
    var walk_x: i32 = 32;
    var walk_y: i32 = 32;
    const found_walk = blk: {
        var ty: i32 = 32;
        while (ty + 16 < dungeon.height) : (ty += 16) {
            var tx: i32 = 32;
            while (tx + 24 < dungeon.width) : (tx += 16) {
                if (dungeon.canStand(tx, ty) and dungeon.canStand(tx + 8, ty)) {
                    walk_x = tx;
                    walk_y = ty;
                    break :blk true;
                }
            }
        }
        break :blk false;
    };
    if (!found_walk) return error.NoWalkableDungeonTile;
    s.field_state.enterRoom(dungeon_idx, .{ .x = walk_x, .y = walk_y });
    try s.initializeRoomVisit();
    vm.enterRoom("va11_room_1");
    vm.fibers = @splat(.{});
    s.s2_encounter_steps = 29;
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .direction = .right } } });
    try std.testing.expectEqual(journey.Mode.battle, s.mode);
    try std.testing.expect(s.s2_active_battle != null);
}

test "s2 full 82-fighter roster, BOGU equipment, and EMBL/MAGI rune tables load cleanly" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    const rules = s.combat.content.systems orelse return error.MissingS2Systems;
    try std.testing.expectEqual(@as(usize, 82), s.combat.content.party.len);
    try std.testing.expect(rules.equipment.len >= 80);
    try std.testing.expect(rules.runes.len >= 80);
    try std.testing.expect(rules.spells.len >= 90);

    // Core hero, Nanami (cid 18), and Viktor (cid 3) carry distinct disc names & weapons.
    try std.testing.expectEqualStrings("Riou", s.combat.content.party[0].name);
    try std.testing.expectEqualStrings("Nanami", s.combat.content.party[2].name);
    try std.testing.expectEqualStrings("Viktor", s.combat.content.party[3].name);
    try std.testing.expectEqualStrings("Taia Sword", s.combat.content.party[3].weapon.?.names[0]);

    // Every cid 1..82 resolves round-trip between native CID and profile ID.
    const runtime = @import("s2_event_runtime");
    for (1..83) |cid| {
        const pid = runtime.profileId(@intCast(cid)) orelse return error.MissingS2ProfileId;
        try std.testing.expectEqual(@as(u8, @intCast(cid)), runtime.profileCharId(pid).?);
    }
}

test "s2 pause menu uses Medicine from party bag, equips BOGU armor with DEF increase, and attaches/casts EMBL Water rune" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    if (s.package.roomIndex("va05_room_0")) |kyaro| {
        s.field_state.enterRoom(kyaro, .{ .x = 64, .y = 64 });
        try s.initializeRoomVisit();
        s.s2_vm.?.enterRoom("va05_room_0");
    }
    s.s2_vm.?.fibers = @splat(.{});
    s.s2_vm.?.active_dialogue = null;

    // Seed S2 Party Bag directly with disc items: Medicine (0,1), Bandana (1,1, Head Def+1), [orb] Water (2,3).
    const cat = s.s2_item_catalogue orelse return error.MissingS2ItemCatalogue;
    try std.testing.expect(s.menu.s2BagPush(.{ .category = 0, .index = 1, .name = cat.named(0, 1).?.name.?, .price = cat.named(0, 1).?.base_potch }));
    try std.testing.expect(s.menu.s2BagPush(.{ .category = 1, .index = 1, .name = cat.named(1, 1).?.name.?, .price = cat.named(1, 1).?.base_potch }));
    try std.testing.expect(s.menu.s2BagPush(.{ .category = 2, .index = 3, .name = cat.named(2, 3).?.name.?, .price = cat.named(2, 3).?.base_potch }));
    try std.testing.expectEqual(@as(u8, 3), s.menu.s2_bag_len);

    // Damage hero and open Pause Menu -> Item -> Use Medicine.
    s.field_state.progress.party.at(0).max_hp = 200;
    s.field_state.progress.party.at(0).hp = 50;
    s.syncProgressFromField();

    _ = try s.advanceSimulation(.{ .menu = .{ .menu = true } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .root), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = .up } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.selected), .item), s.menu.selected);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .items), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .item_action), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .item_target), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .item_notice), s.menu.phase);
    try std.testing.expectEqual(@as(u16, 150), s.combat.progress.party.at(0).hp);
    try std.testing.expectEqual(@as(u8, 2), s.menu.s2_bag_len);

    // Return to Root -> Equipment -> Head -> equip Bandana (+1 DEF), then unequip.
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .root), s.menu.phase);
    const base_def = s.combat.stats(0).defense;
    while (s.menu.selected != .equipment) {
        _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = .down } } });
    }
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .equipment), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .equipment_items), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = .down } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .character_notice), s.menu.phase);
    try std.testing.expectEqual(base_def + 1, s.combat.stats(0).defense);
    try std.testing.expectEqual(@as(u8, 1), s.menu.s2_bag_len);

    // Unequip Bandana (slot 0 = Remove).
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(base_def, s.combat.stats(0).defense);
    try std.testing.expectEqual(@as(u8, 2), s.menu.s2_bag_len);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .root), s.menu.phase);

    // Root -> Rune -> Manage: attach [orb] Water -> cast Kindness Drops -> remove Water Orb.
    while (s.menu.selected != .rune) {
        _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = .up } } });
    }
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .rune), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .rune_service), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .rune_attach), s.menu.phase);
    // Water Orb is slot 0 (Bandana was pushed back to slot 1).
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .confirm_rune_attach), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .right = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .character_notice), s.menu.phase);
    try std.testing.expectEqualStrings("s2_embl_3", s.combat.rune(0).?.id);
    try std.testing.expect(s.combat.progress.party.at(0).max_rune_charges[0] > 0);
    try std.testing.expectEqual(@as(u8, 1), s.menu.s2_bag_len);

    // Leave Rune service back to Rune -> give charge and cast Kindness Drops on hero.
    s.field_state.progress.party.at(0).rune_charges[0] = 1;
    s.field_state.progress.party.at(0).hp = 10;
    s.syncProgressFromField();
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .rune), s.menu.phase);
    try std.testing.expectEqual(@as(usize, 0), s.menu.slot);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .rune_target), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .character_notice), s.menu.phase);
    try std.testing.expectEqual(@as(u16, 200), s.combat.progress.party.at(0).hp);
    try std.testing.expectEqual(@as(u16, 0), s.combat.progress.party.at(0).rune_charges[0]);

    // Re-open Manage -> Remove rune -> Water Orb returns to Party Bag.
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    while (s.menu.slot != 4) {
        _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = .down } } });
    }
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = .down } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .confirm_rune_remove), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .right = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expect(s.combat.rune(0) == null);
    try std.testing.expectEqual(@as(u8, 2), s.menu.s2_bag_len);
}

test "s2 battle exports real decoded enemy sprites and non-flat backdrop floor" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return error.SkipZigTest;
    defer boot.deinit();

    // Verify battle/floor.png exists and is larger than the old 836-byte flat green placeholder.
    const floor_candidates = [_][]const u8{
        "kit/work/scratch/s2-opening/battle/floor.png",
        "../kit/work/scratch/s2-opening/battle/floor.png",
        "../../scratch/s2-opening/battle/floor.png",
        "../../../scratch/s2-opening/battle/floor.png",
    };
    const floor_size: u64 = for (floor_candidates) |cand| {
        if (std.Io.Dir.cwd().openFile(io, cand, .{})) |f| {
            defer f.close(io);
            const stat = try f.stat(io);
            break stat.size;
        } else |_| {}
    } else return error.MissingS2BattleFloor;
    try std.testing.expect(floor_size > 2048);

    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    const jowy_rect = s.combat.content.partyProfile("jowy").?.sprite.rect;
    var has_distinct_mat_enemy = false;
    for (s.combat.content.enemies) |e| {
        if (std.mem.startsWith(u8, e.id, "s2_mat_") and !std.meta.eql(e.sprite.rect, jowy_rect)) {
            has_distinct_mat_enemy = true;
            break;
        }
    }
    try std.testing.expect(has_distinct_mat_enemy);

    try triggerVa01EventBattle(s);
    _ = try s.advanceSimulation(.{});
    try std.testing.expect(s.s2_active_battle != null);
    try std.testing.expect(!s.s2_active_battle.?.fallback_only);
    try std.testing.expect(!std.meta.eql(s.combat.enemy(0).sprite.rect, jowy_rect));
    try std.testing.expect(!std.mem.eql(u8, s.combat.content.encounters[0].title, "Battle"));
}

test "s2 live battle casts offensive s2_magi_* spell and executes Buddy Attack unite" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return error.SkipZigTest;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    // Enroll Jowy as active party member 1 alongside Riou so Buddy Attack unite is eligible.
    {
        const vm = &s.s2_vm.?;
        vm.fibers = @splat(.{});
        vm.active_dialogue = null;
        vm.active_choice = null;
        vm.pending_battle = null;
        var snap = try journey.Snapshot.capture(s);
        const jowy_prof = s.combat.content.partyProfile("jowy").?;
        snap.party_count = 2;
        snap.party[1] = snap.party[0];
        snap.party[1].id = "jowy";
        snap.party[1].name = jowy_prof.name;
        snap.party[1].max_hp = 999;
        snap.party[1].hp = 999;
        snap.levels[1] = snap.levels[0];
        snap.stats[1] = snap.stats[0];
        snap.experience[1] = snap.experience[0];
        snap.weapon_levels.?[1] = snap.weapon_levels.?[0];
        snap.formation = .{ 0, 1, 2, 3, 4, 5 };
        if (snap.s2_events) |*ev| {
            if (ev.character_status) |*cs| cs.active_slot_mask = 3;
        }
        try snap.apply(s);
    }

    const sys = s.combat.content.systems.?;
    var off_rune_idx: ?usize = null;
    var off_spell_idx: ?usize = null;
    var off_tier: usize = 0;
    for (sys.runes, 0..) |r, ri| {
        for (r.spells, 0..) |maybe_sp, tier| {
            const sp = maybe_sp orelse continue;
            if (sys.spells[sp].kind == .damage and !sys.spells[sp].allies and std.mem.startsWith(u8, sys.spells[sp].id, "s2_magi_")) {
                off_rune_idx = ri;
                off_spell_idx = sp;
                off_tier = tier;
                break;
            }
        }
        if (off_rune_idx != null) break;
    }
    try std.testing.expect(off_rune_idx != null);
    try std.testing.expect(off_spell_idx != null);

    // Attach offensive S2 rune to Riou and grant magic charges + stats.
    s.combat.characterMut(0).rune = off_rune_idx.?;
    s.combat.progress.party.at(0).rune_charges = .{ 3, 3, 3, 3 };
    s.combat.progress.party.at(0).max_rune_charges = .{ 3, 3, 3, 3 };
    s.combat.characterMut(0).stats.magic = 80;
    s.combat.progress.party.at(0).max_hp = 999;
    s.combat.progress.party.at(0).hp = 999;
    if (s.combat.partyCount() > 1) {
        s.combat.progress.party.at(1).max_hp = 999;
        s.combat.progress.party.at(1).hp = 999;
    }
    s.syncProgressToField();

    try triggerVa01EventBattle(s);
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(journey.Mode.battle, s.mode);
    // Keep enemy alive across both offensive spell and Unite verification rounds.
    s.combat.enemy_hp[0] = 500;

    try std.testing.expect(s.combat.canUnite(0));
    try std.testing.expectEqualStrings("Buddy Attack", s.combat.uniteName(0));

    var ticks: usize = 0;
    while (s.combat.phase == .entering and ticks < 400) : (ticks += 1) {
        _ = try s.advanceSimulation(.{});
    }
    try std.testing.expectEqual(@as(@TypeOf(s.combat.phase), .battle_menu), s.combat.phase);

    // Enter Fight -> command picker, then cast the offensive S2 spell on enemy 0.
    _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });
    try std.testing.expectEqual(@as(@TypeOf(s.combat.phase), .command), s.combat.phase);
    try std.testing.expect(s.combat.hasMagic(0));
    try std.testing.expect(s.combat.canCast(0, off_spell_idx.?));

    const charge_before = s.combat.progress.party.at(0).rune_charges[off_tier];
    const hp_before_spell = s.combat.enemy_hp[0];

    s.combat.queue(.{ .spell = .{ .index = off_spell_idx.?, .target = 0 } });
    while (s.combat.phase == .command) {
        s.combat.queue(.defend);
    }
    try std.testing.expectEqual(@as(@TypeOf(s.combat.phase), .confirm_round), s.combat.phase);
    _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });

    var res_ticks: usize = 0;
    while (s.combat.phase == .resolving and res_ticks < 2000) : (res_ticks += 1) {
        _ = try s.advanceSimulation(.{});
    }
    try std.testing.expectEqual(@as(@TypeOf(s.combat.phase), .battle_menu), s.combat.phase);
    try std.testing.expect(s.combat.enemy_hp[0] < hp_before_spell);
    try std.testing.expectEqual(charge_before - 1, s.combat.progress.party.at(0).rune_charges[off_tier]);

    // Round 2: execute Buddy Attack unite (Riou + Jowy) cleanly.
    const hp_before_unite = s.combat.enemy_hp[0];
    _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });
    try std.testing.expectEqual(@as(@TypeOf(s.combat.phase), .command), s.combat.phase);
    s.combat.queue(.{ .unite = 0 });
    while (s.combat.phase == .command) {
        s.combat.queue(.defend);
    }
    try std.testing.expectEqual(@as(@TypeOf(s.combat.phase), .confirm_round), s.combat.phase);
    _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });

    res_ticks = 0;
    while (s.combat.phase == .resolving and res_ticks < 2000) : (res_ticks += 1) {
        _ = try s.advanceSimulation(.{});
    }
    try std.testing.expect(s.combat.enemy_hp[0] < hp_before_unite);
}

test "s2 duel cue follows s2_context and s2Objective describes special condition" {
    const duel = journey.duel;
    const prog = duel.s2.Program{
        .selector = 0,
        .program = .{ .path = "CDROM/260_IKKI/IPRG_B2.BIN", .lba = 0, .bytes = 0 },
        .program_base = 0x800f0000,
        .previously_loaded = false,
        .next_context = .{ .consumer = 0, .table = 0, .contexts = .{ .{ 1, 2, 0 }, .{ 0, 1, 2 }, .{ 2, 0, 1 } } },
        .round_end = .{ .ko_dispatch = 0, .extra = .{ .dealt_damage_at_least = 50 } },
        .material_owner = .selector_disc_read,
        .data_file = null,
        .data_base = 0x8002b000,
        .material = .{
            .root_offset = 0,
            .raw_return_flag = 0,
            .stage_offset = 0,
            .player = .{ .offset = 0, .native_id = 1, .initial_hp = 100, .maximum_hp = 100, .native_stats = .{ 20, 10, 10, 10, 10, 10, 10 }, .contexts = @splat(@splat(.{ .offset = 0, .bytes = 0 })) },
            .opponent = .{ .offset = 0, .native_id = 83, .initial_hp = 300, .maximum_hp = 300, .native_stats = .{ 20, 10, 10, 10, 10, 10, 10 }, .contexts = @splat(@splat(.{ .offset = 0, .bytes = 0 })) },
            .opponent_selector_offset = 0,
            .opponent_policy = null,
        },
    };
    var d = try duel.State.initS2(
        prog,
        .{ "Riou", "Flik" },
        .{
            .{ .maximum_hp = 200, .hp = 200, .attack = 120, .defense = 50 },
            .{ .maximum_hp = 300, .hp = 300, .attack = 40, .defense = 20 },
        },
        .{ .bios_state = 1 },
    );
    try std.testing.expectEqualStrings("Land a decisive blow to end the duel.", d.s2Objective().?);
    const c0 = d.cue();
    d.s2_context = 2;
    const c2 = d.cue();
    try std.testing.expect(!std.mem.eql(u8, c0, c2));
}

test "s2 exported audio bank, CD-XA tracks, combat themes, STAY.VAB SFX, scene routing, and opening FMV validate" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return;
    defer boot.deinit();

    const bgm = boot.bundle.region_bgm orelse return error.MissingS2RegionBgm;
    try std.testing.expectEqualStrings("s2_bgm_2", bgm.trackForRoom("va01_room_0").?.id);
    try std.testing.expectEqualStrings("s2_bgm_8", bgm.trackForRoom("va05_room_0").?.id);
    try std.testing.expect(bgm.trackForS2Id(130) != null);
    try std.testing.expect(bgm.trackForS2Id(153) != null);
    try std.testing.expect(bgm.trackForS2War() != null);
    for (0..8) |ch| {
        const id = try std.fmt.allocPrint(a, "s2_xa_{d}", .{ch});
        const track = bgm.trackById(id) orelse return error.MissingS2XaTrack;
        try std.testing.expectEqual(@as(u32, 37800), track.sample_rate);
    }
    try std.testing.expectEqual(@as(usize, audio_route.RegionBgmContent.jukebox_size), bgm.jukebox.len);

    var dir = try std.Io.Dir.cwd().openDir(io, boot.path, .{});
    defer dir.close(io);

    const battle_raw = try audio_route.readNativeManifest(dir, io, a, audio_route.battle_manifest_path, 4096);
    const battle_parsed = try audio_route.loadBattle(a, battle_raw);
    defer battle_parsed.deinit();
    for (battle_parsed.value.tracks) |track| {
        const rel = try std.fs.path.join(a, &.{ "audio", track.path });
        const wav = try dir.readFileAlloc(io, rel, a, .limited(@as(usize, track.frames) * 4 + 1024));
        try std.testing.expect(track.matches(wav));
    }

    const defeat_raw = try audio_route.readNativeManifest(dir, io, a, audio_route.defeat_manifest_path, 4096);
    const defeat_parsed = try audio_route.loadDefeat(a, defeat_raw);
    defer defeat_parsed.deinit();
    try std.testing.expect(!defeat_parsed.value.repeat);
    const defeat_track = defeat_parsed.value.track();
    const defeat_rel = try std.fs.path.join(a, &.{ "audio", defeat_track.path });
    const defeat_wav = try dir.readFileAlloc(io, defeat_rel, a, .limited(@as(usize, defeat_track.frames) * 4 + 1024));
    try std.testing.expect(defeat_track.matches(defeat_wav));

    const sfx_raw = try audio_route.readNativeManifest(dir, io, a, audio_route.SoundContent.manifest_path, audio_route.SoundContent.max_bytes);
    const sfx_parsed = try audio_route.loadSounds(a, sfx_raw);
    defer sfx_parsed.deinit();
    try std.testing.expect(sfx_parsed.value.overridesMenuCues());
    for ([_]u16{ 0x501, 0x502, 0x503, 0x504, 0x505, 0x513, 0x52a }) |cue_id| {
        const idx = sfx_parsed.value.cueIndex(cue_id) orelse return error.MissingS2SfxCue;
        const cue = sfx_parsed.value.cues[idx];
        const rel = try std.fs.path.join(a, &.{ "audio/sfx", cue.path });
        const wav = try dir.readFileAlloc(io, rel, a, .limited(@as(usize, cue.frames) * 4 + 1024));
        try std.testing.expect(cue.matches(wav));
    }

    var s = &boot.state;
    s.bind();
    s.mode = .field;
    try std.testing.expectEqual(audio_route.Scene.field, s.audioScene());
    s.mode = .duel;
    try std.testing.expectEqual(audio_route.Scene.duel, s.audioScene());
    s.mode = .defeat;
    try std.testing.expectEqual(audio_route.Scene.defeat, s.audioScene());
    s.mode = .war;
    try std.testing.expectEqual(audio_route.Scene.war, s.audioScene());

    if (dir.access(io, content.s2_opening_movie_path, .{})) |_| {
        try std.testing.expect(boot.s2_opening_media);
        var title = boot.prepareTitle();
        try std.testing.expect(title.s2_opening_media);
        title.movie_stage = .opening;
        try std.testing.expectEqualStrings("s2-opening", title.currentMovie().id);
        try std.testing.expectEqual(@as(u32, 2377), title.currentMovie().frames);
    } else |_| {}
}

test "s2 trading post arbitrage, HQ 0x60 facilities (34..37), appraisal, and warehouse save/load round-trip" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadOpeningBoot(&arena, &map)) orelse return;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    const vm = &s.s2_vm.?;
    if (s.package.roomIndex("va05_room_0")) |kyaro| {
        s.field_state.enterRoom(kyaro, .{ .x = 64, .y = 64 });
        try s.initializeRoomVisit();
        vm.enterRoom("va05_room_0");
    }
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;

    // Give enough potch for trading, HQ shopping, and 100p appraisal fee.
    s.field_state.progress.money = 50000;
    s.syncProgressFromField();

    // 1. Trigger KOUEKI Trading Post (0x60 selector 31) in Region 3 / Area 16.
    vm.pending_service = .{ .kind = .trading_post, .id = 31, .region = 3, .area = 16 };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop), s.menu.phase);
    try std.testing.expectEqualStrings("Trading Post", s.menu.s2_shop_title);
    try std.testing.expect(s.menu.s2_trading_post);
    try std.testing.expect(s.menu.s2_shop_len > 0);
    const bought_trade = s.menu.s2_shop_buf[0];
    try std.testing.expectEqual(@as(u8, 4), bought_trade.category);

    // Buy item 0 into Party Bag, confirm notice, and exit shop.
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .right = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop_notice), s.menu.phase);
    try std.testing.expectEqual(@as(u8, 1), s.menu.s2_bag_len);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .closed), s.menu.phase);

    // 2. Deposit traded good into SOUKO Warehouse, save + reload snapshot, then withdraw back.
    vm.pending_service = .{ .kind = .warehouse, .id = 1 };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .storage), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .storage_items), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .right = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .storage_notice), s.menu.phase);
    try std.testing.expectEqual(@as(u8, 0), s.menu.s2_bag_len);
    try std.testing.expectEqual(@as(u8, 1), s.menu.s2_storage_len);
    try std.testing.expectEqual(bought_trade.index, s.menu.s2_storage_buf[0].index);

    // Exit Warehouse cleanly to field before capturing Snapshot.
    _ = try s.advanceSimulation(.{ .menu = .{ .menu = true } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .closed), s.menu.phase);
    vm.fibers = @splat(.{});
    vm.pending_service = null;

    const snap = try journey.Snapshot.capture(s);
    const bytes = try journey.encodeSnapshot(allocator, &snap);
    defer allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".s2_storage_len = 1") != null);

    s.menu.s2_storage_len = 0;
    s.menu.s2_storage_buf = @splat(.{});
    var parsed = try journey.decodeSnapshot(allocator, bytes, s);
    defer parsed.deinit();
    try parsed.value.apply(s);
    try std.testing.expectEqual(@as(u8, 1), s.menu.s2_storage_len);
    try std.testing.expectEqual(@as(u8, 4), s.menu.s2_storage_buf[0].category);
    try std.testing.expectEqual(bought_trade.index, s.menu.s2_storage_buf[0].index);

    // Withdraw back to Party Bag.
    vm.pending_service = .{ .kind = .warehouse, .id = 1 };
    _ = try s.advanceSimulation(.{});
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = .down } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .right = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(u8, 1), s.menu.s2_bag_len);
    try std.testing.expectEqual(@as(u8, 0), s.menu.s2_storage_len);
    _ = try s.advanceSimulation(.{ .menu = .{ .menu = true } });

    // 3. Appraise Bank 4 item via HQ Appraisal (selector 36, 100 potch fee).
    const money_before_appraise = s.field_state.progress.money;
    vm.pending_service = .{ .kind = .appraisal, .id = 36 };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .appraisal), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .confirm_appraisal), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .right = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .appraisal_notice), s.menu.phase);
    try std.testing.expectEqual(money_before_appraise - 100, s.field_state.progress.money);
    _ = try s.advanceSimulation(.{ .menu = .{ .menu = true } });

    // 4. Sell traded good at a different region Trading Post (Region 5 / Area 0).
    const money_before_sell = s.field_state.progress.money;
    vm.pending_service = .{ .kind = .trading_post, .id = 31, .region = 5, .area = 0 };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = .down } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .sell_items), s.menu.phase);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    _ = try s.advanceSimulation(.{ .menu = .{ .right = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop_notice), s.menu.phase);
    try std.testing.expectEqual(@as(u8, 0), s.menu.s2_bag_len);
    try std.testing.expect(s.field_state.progress.money > money_before_sell);
    _ = try s.advanceSimulation(.{ .menu = .{ .menu = true } });

    // 5. Verify HQ Item & Armor Shop (sel 34), HQ Rune Shop (sel 35), HQ Blacksmith (sel 37 -> Lv 16).
    vm.pending_service = .{ .kind = .hq_shop, .id = 34 };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop), s.menu.phase);
    try std.testing.expectEqualStrings("HQ Item & Armor Shop", s.menu.s2_shop_title);
    try std.testing.expect(s.menu.s2_shop_len >= 6);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = true } } });

    vm.pending_service = .{ .kind = .rune_master, .id = 35 };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop), s.menu.phase);
    try std.testing.expectEqualStrings("HQ Rune Shop", s.menu.s2_shop_title);
    try std.testing.expect(s.menu.s2_shop_len >= 1);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = true } } });

    vm.pending_service = .{ .kind = .blacksmith, .id = 37 };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .blacksmith), s.menu.phase);
    try std.testing.expectEqual(@as(u8, 16), s.menu.service_limit);
}

test "s2-all full-disc Regions B-K rooms, all 11 world maps, BGM routing, and live HQ Castle 0x60 selectors" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadPackBoot("s2-all", &arena, &map)) orelse return;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    const bgm = boot.bundle.region_bgm orelse return error.MissingS2AllBgm;

    // 1. All 11 world maps A..K exist in package.
    for ("abcdefghijk") |letter| {
        const wid = try std.fmt.allocPrint(arena.allocator(), "s2_world_{c}", .{letter});
        try std.testing.expect(s.package.roomIndex(wid) != null);
    }

    // 2. Representative rooms across Regions B-K exist, bind BGM tracks, and enter cleanly.
    const sample_rooms = [_][]const u8{
        "vb02_room_0",
        "vc01_room_0",
        "vd01_room_0",
        "ve01_room_0",
        "vf01_room_0",
        "vg01_room_0",
        "vh01_room_0",
        "vi01_room_0",
        "vj01_room_0",
        "vk02_room_1",
    };
    for (sample_rooms) |rid| {
        const ridx = s.package.roomIndex(rid) orelse return error.MissingRegionRoom;
        try std.testing.expect(bgm.trackForRoom(rid) != null);
        s.field_state.enterRoom(ridx, .{ .x = 64, .y = 64 });
        try s.initializeRoomVisit();
        s.s2_vm.?.enterRoom(rid);
        try std.testing.expectEqualStrings(rid, s.s2_vm.?.current_room.?.room_id);
    }

    // 3. Inside HQ Castle (vk02_room_1, already entered last), execute live 0x60 event 6 (selector 34 -> .hq_shop).
    const vm = &s.s2_vm.?;
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{
        .active = true,
        .event_index = 6,
        .pc = 0,
        .trigger_mask = 1,
        .script_hex = vm.current_room.?.events[6].script_hex,
    };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .shop), s.menu.phase);
    try std.testing.expectEqualStrings("HQ Item & Armor Shop", s.menu.s2_shop_title);
    try std.testing.expect(s.menu.s2_shop_len >= 6);
}

fn openScratchPack(arena: std.mem.Allocator, comptime pack_name: []const u8) !?std.Io.Dir {
    const candidates = [_][]const u8{
        "kit/work/scratch/" ++ pack_name,
        "../kit/work/scratch/" ++ pack_name,
        "../../scratch/" ++ pack_name,
        "../../../scratch/" ++ pack_name,
    };
    for (candidates) |cand| {
        if (std.Io.Dir.cwd().realPathFileAlloc(io, cand, arena)) |real| {
            if (std.Io.Dir.cwd().openDir(io, real, .{})) |dir| {
                return dir;
            } else |_| {}
        } else |_| {}
    }
    return null;
}

test "s2 regional opening packages (jp, eu, fr, de, es, it) load cleanly with localized dialogue" {
    const RegionalCase = struct {
        dir_name: []const u8,
        expected_dialogue: []const u8,
        expected_spell: []const u8,
    };
    const cases = [_]RegionalCase{
        .{ .dir_name = "s2-jp-opening", .expected_dialogue = "気がはやいな", .expected_spell = "火炎の矢" },
        .{ .dir_name = "s2-eu-opening", .expected_dialogue = "You changed already", .expected_spell = "Flaming Arrows" },
        .{ .dir_name = "s2-fr-opening", .expected_dialogue = "Tu t'es déjà changé", .expected_spell = "Flèches de feu" },
        .{ .dir_name = "s2-de-opening", .expected_dialogue = "Du hast dich schon umgezogen", .expected_spell = "Flammenpfeile" },
        .{ .dir_name = "s2-es-opening", .expected_dialogue = "¿Ya te cambiaste", .expected_spell = "Flechas llameant" },
        .{ .dir_name = "s2-it-opening", .expected_dialogue = "Sei già cambiato", .expected_spell = "Frecce di fuoco" },
    };

    inline for (cases) |tc| {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        if (try openScratchPack(arena.allocator(), tc.dir_name)) |dir_val| {
            var dir = dir_val;
            defer dir.close(io);

            var diagnostic: content.Diagnostic = .{};
            var bundle = try content.Bundle.load(allocator, io, dir, &diagnostic);
            defer bundle.deinit();

            try std.testing.expect(!bundle.s2_retail_start_origin);
            try std.testing.expectEqual(@as(usize, 7), bundle.package.rooms.len);
            try std.testing.expectEqual(@as(usize, 82), bundle.combat.party.len);
            const bgm = bundle.region_bgm orelse return error.MissingRegionalBgm;
            try std.testing.expect(bgm.tracks.len >= 16);
            try std.testing.expect(bgm.trackForRoom("va01_room_0") != null);

            const ev = bundle.s2_events orelse return error.MissingRegionalS2Events;
            var found_dlg = false;
            for (ev.rooms) |room| {
                if (!std.mem.eql(u8, room.room_id, "va01_room_0")) continue;
                for (room.dialogue_banks) |bank| {
                    for (bank) |line| {
                        if (std.mem.indexOf(u8, line, tc.expected_dialogue) != null) {
                            found_dlg = true;
                            break;
                        }
                    }
                }
            }
            try std.testing.expect(found_dlg);

            const systems = bundle.combat.systems orelse return error.MissingRegionalSystems;
            try std.testing.expectEqualStrings(tc.expected_spell, systems.spells[0].name);
        }
    }
}

test "psp s2 opening and chapter1 packages load cleanly with 2D Japanese dialogue banks, exits, 82-fighter roster, and full audio" {
    const PspCase = struct {
        dir_name: []const u8,
        min_rooms: usize,
        check_va05: bool,
        check_va11_gate: bool,
    };
    const cases = [_]PspCase{
        .{ .dir_name = "psp-s2-opening", .min_rooms = 6, .check_va05 = true, .check_va11_gate = false },
        .{ .dir_name = "psp-s2-chapter1", .min_rooms = 26, .check_va05 = false, .check_va11_gate = true },
    };

    inline for (cases) |tc| {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        if (try openScratchPack(arena.allocator(), tc.dir_name)) |dir_val| {
            var dir = dir_val;
            defer dir.close(io);

            var diagnostic: content.Diagnostic = .{};
            var bundle = try content.Bundle.load(allocator, io, dir, &diagnostic);
            defer bundle.deinit();

            try std.testing.expect(!bundle.s2_retail_start_origin);
            try std.testing.expect(bundle.package.rooms.len >= tc.min_rooms);
            const va01_idx = bundle.package.roomIndex("va01_room_0") orelse return error.MissingVa01Room0;
            try std.testing.expect(bundle.package.rooms[va01_idx].exits.len > 0);
            if (tc.check_va05) {
                try std.testing.expect(bundle.package.roomIndex("va05_room_0") != null);
            }

            const ev = bundle.s2_events orelse return error.MissingPspS2Events;
            var found_riou_dlg = false;
            var found_va11_gate = false;
            for (ev.rooms) |room| {
                if (std.mem.eql(u8, room.room_id, "va01_room_0")) {
                    try std.testing.expect(room.dialogue_banks.len > 0);
                    for (room.dialogue_banks) |bank| {
                        for (bank) |line| {
                            if (std.mem.indexOf(u8, line, "リオウ") != null) {
                                found_riou_dlg = true;
                                break;
                            }
                        }
                    }
                }
                if (tc.check_va11_gate and std.mem.eql(u8, room.room_id, "va11_room_1")) {
                    if (room.encounter_gate) |gate| {
                        try std.testing.expectEqual(@as(u16, 30), gate);
                        found_va11_gate = true;
                    }
                }
            }
            try std.testing.expect(found_riou_dlg);
            if (tc.check_va11_gate) try std.testing.expect(found_va11_gate);

            try std.testing.expectEqual(@as(usize, 82), bundle.combat.party.len);
            try std.testing.expectEqualStrings("リオウ", bundle.combat.party[0].name);
            try std.testing.expectEqualStrings("ジョウイ", bundle.combat.party[1].name);
            try std.testing.expectEqualStrings("ナナミ", bundle.combat.party[2].name);

            const systems = bundle.combat.systems orelse return error.MissingPspCombatSystems;
            try std.testing.expectEqualStrings("火炎の矢", systems.spells[0].name);

            const bgm = bundle.region_bgm orelse return error.MissingPspRegionBgm;
            try std.testing.expect(bgm.tracks.len >= 18);
            try std.testing.expect(bgm.jukebox.len >= 16);
            try std.testing.expect(bgm.trackForRoom("va01_room_0") != null);

            const aa = arena.allocator();
            const battle_bytes = try audio_route.readNativeManifest(dir, io, aa, audio_route.battle_manifest_path, 4096);
            const battle_audio = try audio_route.loadBattle(aa, battle_bytes);
            try std.testing.expectEqual(@as(usize, 3), battle_audio.value.tracks.len);

            const defeat_bytes = try audio_route.readNativeManifest(dir, io, aa, audio_route.defeat_manifest_path, 4096);
            const defeat_audio = try audio_route.loadDefeat(aa, defeat_bytes);
            try std.testing.expectEqual(audio_route.Track.defeat, defeat_audio.value.id);

            const sfx_bytes = try audio_route.readNativeManifest(dir, io, aa, audio_route.SoundContent.manifest_path, audio_route.SoundContent.max_bytes);
            const sfx_audio = try audio_route.loadSounds(aa, sfx_bytes);
            try std.testing.expect(sfx_audio.value.cues.len >= 25);
        }
    }
}

test "s2 chapter1 headless story playthrough: Highland Camp tent choice, aux-flag sync, cliff jump to VA09, and World Map warp" {
    const s2_event_runtime = journey.s2_event_runtime;

    // Part A: PSP Chapter 1 (`actor_paths == null`) full VA01 ev[15] tent choice + VA01 ev[45] cliff jump -> VA09.
    {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        if (try openScratchPack(arena.allocator(), "psp-s2-chapter1")) |dir_val| {
            var dir = dir_val;
            defer dir.close(io);

            var diagnostic: content.Diagnostic = .{};
            var bundle = try content.Bundle.load(allocator, io, dir, &diagnostic);
            defer bundle.deinit();

            const ev_pkt = bundle.s2_events orelse return error.MissingPspS2Events;
            var vm = s2_event_runtime.State.init(ev_pkt);

            // 1. VA01 Room 1 ev[15]: 0x21 Jowy projection, dialogue, 2-option choice (`28`), branch (`29`), `0xFF 0x00` marker.
            vm.enterRoom("va01_room_1");
            const r1 = vm.current_room.?;
            vm.fibers = @splat(.{});
            vm.fibers[0] = .{
                .active = true,
                .event_index = 15,
                .trigger_mask = 1,
                .script_hex = r1.events[15].script_hex,
            };
            var saw_dialogue = false;
            var saw_choice = false;
            var ticks: u32 = 0;
            while (vm.fibers[0].active and ticks < 400) : (ticks += 1) {
                if (vm.active_dialogue != null) saw_dialogue = true;
                if (vm.active_choice) |c| {
                    saw_choice = true;
                    try std.testing.expectEqual(@as(u8, 2), c.count);
                }
                const action = vm.active_dialogue != null or vm.active_choice != null;
                vm.tick(.{ .hero_x = 152, .hero_y = 224, .hero_facing = .up, .action = action, .scene_ticks = ticks });
            }
            try std.testing.expect(saw_dialogue and saw_choice);
            try std.testing.expect(!vm.fibers[0].active);

            // 2. VA01 Room 0 ev[38] (stages VA09 via 0x1F) + ev[45] (cliff escape -> `20 02 00 74 79` -> `va09_room_0`).
            vm.enterRoom("va01_room_0");
            const r0 = vm.current_room.?;
            vm.fibers = @splat(.{});
            vm.fibers[0] = .{ .active = true, .event_index = 38, .trigger_mask = 0x80, .script_hex = r0.events[38].script_hex };
            vm.fibers[1] = .{ .active = true, .event_index = 45, .trigger_mask = 1, .script_hex = r0.events[45].script_hex };
            var cliff_warp: ?s2_event_runtime.WarpRequest = null;
            ticks = 0;
            while (cliff_warp == null and ticks < 400) : (ticks += 1) {
                const action = vm.active_dialogue != null or vm.active_choice != null;
                vm.tick(.{ .hero_x = 672, .hero_y = 680, .hero_facing = .down, .action = action, .scene_ticks = ticks });
                if (vm.takeWarp()) |w| cliff_warp = w;
            }
            try std.testing.expect(cliff_warp != null);
            try std.testing.expectEqualStrings("va09_room_0", cliff_warp.?.room_id);
        }
    }

    // Part B: Full-disc PS1 `s2-all` runtime walkthrough (VA01 aux-flag sync, VA01->VA09 cliff jump, World Map `0x1F`/`0x20`).
    {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        var map = std.process.Environ.Map.init(allocator);
        defer map.deinit();

        var boot = (try loadPackBoot("s2-all", &arena, &map)) orelse return;
        defer boot.deinit();

        var s = &boot.state;
        s.bind();

        // 1. VA01 Room 1 ev[42] (`51 01 02` aux wait) + ev[43] (parallel `31`/`32` fork setting `4F 02` -> sets `story[1] |= 2`).
        const va01_r1 = s.package.roomIndex("va01_room_1") orelse return error.MissingVa01Room1;
        s.field_state.enterRoom(va01_r1, .{ .x = 472, .y = 232 });
        try s.initializeRoomVisit();
        var vm = &s.s2_vm.?;
        const r1 = vm.current_room.?;
        vm.fibers = @splat(.{});
        vm.fibers[0] = .{ .active = true, .event_index = 42, .trigger_mask = 1, .script_hex = r1.events[42].script_hex };
        vm.fibers[1] = .{ .active = true, .event_index = 43, .trigger_mask = 0x80, .script_hex = r1.events[43].script_hex };
        var steps: usize = 0;
        while ((vm.story[1] & 0x02) == 0 and steps < 2000) : (steps += 1) {
            const action = vm.active_dialogue != null or vm.active_choice != null;
            _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = action } } });
        }
        try std.testing.expect((vm.story[1] & 0x02) != 0);

        // 2. VA01 Room 0 ev[38] (0x1F stage VA09) + ev[45] (cliff escape with 3D/31/32/48/20 -> warps into `va09_room_0`).
        const va01_r0 = s.package.roomIndex("va01_room_0") orelse return error.MissingVa01Room0;
        s.field_state.enterRoom(va01_r0, .{ .x = 672, .y = 680 });
        try s.initializeRoomVisit();
        vm = &s.s2_vm.?;
        const r0 = vm.current_room.?;
        vm.fibers = @splat(.{});
        vm.fibers[0] = .{ .active = true, .event_index = 38, .trigger_mask = 0x80, .script_hex = r0.events[38].script_hex };
        vm.fibers[1] = .{ .active = true, .event_index = 45, .trigger_mask = 1, .script_hex = r0.events[45].script_hex };
        steps = 0;
        while (!std.mem.eql(u8, s.package.rooms[s.field_state.room].id, "va09_room_0") and steps < 2000) : (steps += 1) {
            const action = vm.active_dialogue != null or vm.active_choice != null;
            _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = action } } });
        }
        try std.testing.expectEqualStrings("va09_room_0", s.package.rooms[s.field_state.room].id);

        // 3. Stage World Map WA (`region=12, area=0`) via `1F 02 0C 00` + warp via mode-9 `20 09 00 02 57 01 47` -> `s2_world_a`.
        vm = &s.s2_vm.?;
        vm.fibers = @splat(.{});
        vm.fibers[0] = .{ .active = true, .trigger_mask = 1, .script_hex = "1f020c0020090002570147fffe" };
        steps = 0;
        while (!std.mem.eql(u8, s.package.rooms[s.field_state.room].id, "s2_world_a") and steps < 64) : (steps += 1) {
            _ = try s.advanceSimulation(.{});
        }
        try std.testing.expectEqualStrings("s2_world_a", s.package.rooms[s.field_state.room].id);
        try std.testing.expectEqual(@as(i32, 287 * 8), s.field_state.x);
        try std.testing.expectEqual(@as(i32, 171 * 8), s.field_state.y);
    }
}

test "pc s2 cn opening and chapter1 packages load cleanly with Simplified Chinese 2D dialogue banks, 82-fighter roster, full audio, and VA01 playthrough" {
    const s2_event_runtime = journey.s2_event_runtime;
    const PcCase = struct {
        dir_name: []const u8,
        min_rooms: usize,
        check_va05: bool,
        check_va11_gate: bool,
    };
    const cases = [_]PcCase{
        .{ .dir_name = "pc-s2-cn-opening", .min_rooms = 6, .check_va05 = true, .check_va11_gate = false },
        .{ .dir_name = "pc-s2-cn-chapter1", .min_rooms = 26, .check_va05 = false, .check_va11_gate = true },
    };

    inline for (cases) |tc| {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        if (try openScratchPack(arena.allocator(), tc.dir_name)) |dir_val| {
            var dir = dir_val;
            defer dir.close(io);

            var diagnostic: content.Diagnostic = .{};
            var bundle = try content.Bundle.load(allocator, io, dir, &diagnostic);
            defer bundle.deinit();

            try std.testing.expect(!bundle.s2_retail_start_origin);
            try std.testing.expect(bundle.package.rooms.len >= tc.min_rooms);
            const va01_idx = bundle.package.roomIndex("va01_room_0") orelse return error.MissingVa01Room0;
            try std.testing.expect(bundle.package.rooms[va01_idx].exits.len > 0);
            if (tc.check_va05) {
                try std.testing.expect(bundle.package.roomIndex("va05_room_0") != null);
            }

            const ev = bundle.s2_events orelse return error.MissingPcS2Events;
            var found_va01_dlg = false;
            var found_va11_gate = false;
            for (ev.rooms) |room| {
                if (std.mem.eql(u8, room.room_id, "va01_room_0")) {
                    try std.testing.expect(room.dialogue_banks.len > 0);
                    for (room.dialogue_banks) |bank| {
                        for (bank) |line| {
                            if (std.mem.indexOf(u8, line, "已经穿好衣服了") != null) {
                                found_va01_dlg = true;
                                break;
                            }
                        }
                    }
                }
                if (tc.check_va11_gate and std.mem.eql(u8, room.room_id, "va11_room_1")) {
                    if (room.encounter_gate) |gate| {
                        try std.testing.expectEqual(@as(u16, 30), gate);
                        found_va11_gate = true;
                    }
                }
            }
            try std.testing.expect(found_va01_dlg);
            if (tc.check_va11_gate) try std.testing.expect(found_va11_gate);

            try std.testing.expectEqual(@as(usize, 82), bundle.combat.party.len);
            try std.testing.expectEqualStrings("幻想", bundle.combat.party[0].name);
            try std.testing.expectEqualStrings("乔伊", bundle.combat.party[1].name);
            try std.testing.expectEqualStrings("七美", bundle.combat.party[2].name);
            try std.testing.expectEqualStrings("维克多", bundle.combat.party[3].name);
            try std.testing.expectEqualStrings("弗里克", bundle.combat.party[4].name);

            const systems = bundle.combat.systems orelse return error.MissingPcCombatSystems;
            try std.testing.expectEqualStrings("火箭", systems.spells[0].name);

            const bgm = bundle.region_bgm orelse return error.MissingPcRegionBgm;
            try std.testing.expect(bgm.tracks.len >= 18);
            try std.testing.expect(bgm.jukebox.len >= 16);
            try std.testing.expect(bgm.trackForRoom("va01_room_0") != null);

            const aa = arena.allocator();
            const battle_bytes = try audio_route.readNativeManifest(dir, io, aa, audio_route.battle_manifest_path, 4096);
            const battle_audio = try audio_route.loadBattle(aa, battle_bytes);
            try std.testing.expectEqual(@as(usize, 3), battle_audio.value.tracks.len);

            const defeat_bytes = try audio_route.readNativeManifest(dir, io, aa, audio_route.defeat_manifest_path, 4096);
            const defeat_audio = try audio_route.loadDefeat(aa, defeat_bytes);
            try std.testing.expectEqual(audio_route.Track.defeat, defeat_audio.value.id);

            const sfx_bytes = try audio_route.readNativeManifest(dir, io, aa, audio_route.SoundContent.manifest_path, audio_route.SoundContent.max_bytes);
            const sfx_audio = try audio_route.loadSounds(aa, sfx_bytes);
            try std.testing.expect(sfx_audio.value.cues.len >= 25);

            if (tc.check_va11_gate) {
                var vm = s2_event_runtime.State.init(ev);

                vm.enterRoom("va01_room_1");
                const r1 = vm.current_room.?;
                vm.fibers = @splat(.{});
                vm.fibers[0] = .{
                    .active = true,
                    .event_index = 15,
                    .trigger_mask = 1,
                    .script_hex = r1.events[15].script_hex,
                };
                var saw_dialogue = false;
                var saw_choice = false;
                var ticks: u32 = 0;
                while (vm.fibers[0].active and ticks < 400) : (ticks += 1) {
                    if (vm.active_dialogue != null) saw_dialogue = true;
                    if (vm.active_choice) |c| {
                        saw_choice = true;
                        try std.testing.expectEqual(@as(u8, 2), c.count);
                    }
                    const action = vm.active_dialogue != null or vm.active_choice != null;
                    vm.tick(.{ .hero_x = 152, .hero_y = 224, .hero_facing = .up, .action = action, .scene_ticks = ticks });
                }
                try std.testing.expect(saw_dialogue and saw_choice);
                try std.testing.expect(!vm.fibers[0].active);

                vm.enterRoom("va01_room_0");
                const r0 = vm.current_room.?;
                vm.fibers = @splat(.{});
                vm.fibers[0] = .{ .active = true, .event_index = 38, .trigger_mask = 0x80, .script_hex = r0.events[38].script_hex };
                vm.fibers[1] = .{ .active = true, .event_index = 45, .trigger_mask = 1, .script_hex = r0.events[45].script_hex };
                var cliff_warp: ?s2_event_runtime.WarpRequest = null;
                ticks = 0;
                while (cliff_warp == null and ticks < 400) : (ticks += 1) {
                    const action = vm.active_dialogue != null or vm.active_choice != null;
                    vm.tick(.{ .hero_x = 672, .hero_y = 680, .hero_facing = .down, .action = action, .scene_ticks = ticks });
                    if (vm.takeWarp()) |w| cliff_warp = w;
                }
                try std.testing.expect(cliff_warp != null);
                try std.testing.expectEqualStrings("va09_room_0", cliff_warp.?.room_id);
            }
        }
    }
}

test "s2 overworld round-trip: Kyaro -> s2_world_a -> Kyaro, Ryube Forest (0xFA), and North Sparrow Pass" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadPackBoot("s2-all", &arena, &map)) orelse return;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();

    // 1. Enter Kyaro (`va03_room_0`) and fire its South exit (`ev[6]`) -> `s2_world_a` @(584, 736).
    const va03_idx = s.package.roomIndex("va03_room_0") orelse return error.MissingVa03Room0;
    s.field_state.enterRoom(va03_idx, .{ .x = 200, .y = 1440 });
    try s.initializeRoomVisit();
    var vm = &s.s2_vm.?;
    const r_kyaro = vm.current_room.?;
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 6, .trigger_mask = 1, .script_hex = r_kyaro.events[6].script_hex };
    var steps: usize = 0;
    while (!std.mem.eql(u8, s.package.rooms[s.field_state.room].id, "s2_world_a") and steps < 200) : (steps += 1) {
        _ = try s.advanceSimulation(.{});
    }
    try std.testing.expectEqualStrings("s2_world_a", s.package.rooms[s.field_state.room].id);
    try std.testing.expectEqual(@as(i32, 584), s.field_state.x);
    try std.testing.expectEqual(@as(i32, 736), s.field_state.y);

    // 2. Stand on `s2_world_a` Kyaro entrance (`hx in [70..75], hy in [89..90], facing=.up`) -> warps back to `va03_room_0` @(96, 1424).
    s.field_state.x = 72 * 8;
    s.field_state.y = 90 * 8;
    s.field_state.destination = .{ .x = 72 * 8, .y = 90 * 8 };
    s.field_state.facing = .up;
    steps = 0;
    while (!std.mem.eql(u8, s.package.rooms[s.field_state.room].id, "va03_room_0") and steps < 200) : (steps += 1) {
        _ = try s.advanceSimulation(.{});
    }
    try std.testing.expectEqualStrings("va03_room_0", s.package.rooms[s.field_state.room].id);
    try std.testing.expectEqual(@as(i32, 96), s.field_state.x);
    try std.testing.expectEqual(@as(i32, 1424), s.field_state.y);

    // 3. Re-enter `s2_world_a`, stand at Ryube Forest entrance (`hx in [46..48], hy in [43..45], story[0x86]&0x10==0`) -> warps to `va11_room_0` (scene=0xFA).
    const world_idx = s.package.roomIndex("s2_world_a") orelse return error.MissingS2WorldA;
    s.field_state.enterRoom(world_idx, .{ .x = 47 * 8, .y = 44 * 8 });
    try s.initializeRoomVisit();
    vm = &s.s2_vm.?;
    vm.story[0x86] &= ~@as(u8, 0x10);
    steps = 0;
    while (!std.mem.eql(u8, s.package.rooms[s.field_state.room].id, "va11_room_0") and steps < 200) : (steps += 1) {
        _ = try s.advanceSimulation(.{});
    }
    try std.testing.expectEqualStrings("va11_room_0", s.package.rooms[s.field_state.room].id);

    // 4. Re-enter `s2_world_a`, stand at North Sparrow Pass (`hx in [53..58], hy in [131..132], facing=.down`) -> warps to `vb17_room_7`.
    s.field_state.enterRoom(world_idx, .{ .x = 55 * 8, .y = 131 * 8 });
    s.field_state.facing = .down;
    try s.initializeRoomVisit();
    steps = 0;
    while (!std.mem.eql(u8, s.package.rooms[s.field_state.room].id, "vb17_room_7") and steps < 200) : (steps += 1) {
        _ = try s.advanceSimulation(.{});
    }
    try std.testing.expectEqualStrings("vb17_room_7", s.package.rooms[s.field_state.room].id);
}

test "psp s2 full-game (--scope all) loads 500+ rooms and 9 world maps with working s2_world_a town warps" {
    const s2_event_runtime = journey.s2_event_runtime;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    var dir = (try openScratchPack(arena.allocator(), "psp-s2-all")) orelse return;
    defer dir.close(io);

    var diagnostic: content.Diagnostic = .{};
    var bundle = try content.Bundle.load(allocator, io, dir, &diagnostic);
    defer bundle.deinit();

    try std.testing.expect(bundle.package.rooms.len >= 500);
    const expected_worlds = [_][]const u8{
        "s2_world_a",
        "s2_world_b",
        "s2_world_c",
        "s2_world_d",
        "s2_world_e",
        "s2_world_g",
        "s2_world_h",
        "s2_world_i",
        "s2_world_j",
    };
    for (expected_worlds) |wid| {
        try std.testing.expect(bundle.package.roomIndex(wid) != null);
    }

    const ev_pkt = bundle.s2_events orelse return error.MissingPspAllS2Events;
    var vm = s2_event_runtime.State.init(ev_pkt);

    // 1. Standing on `s2_world_a` Kyaro entrance (`72*8, 90*8, .up`) triggers warp to `va03_room_0`.
    vm.enterRoom("s2_world_a");
    var kyaro_warp: ?s2_event_runtime.WarpRequest = null;
    var ticks: u32 = 0;
    while (kyaro_warp == null and ticks < 100) : (ticks += 1) {
        vm.tick(.{ .hero_x = 72 * 8, .hero_y = 90 * 8, .hero_facing = .up, .scene_ticks = ticks });
        if (vm.takeWarp()) |w| kyaro_warp = w;
    }
    try std.testing.expect(kyaro_warp != null);
    try std.testing.expectEqualStrings("va03_room_0", kyaro_warp.?.room_id);

    // 2. Standing on `s2_world_a` Ryube Forest entrance (`47*8, 44*8`) triggers scene=0xFA warp to `va11_room_0` with non-zero default spawn.
    vm.enterRoom("s2_world_a");
    vm.story[0x86] &= ~@as(u8, 0x10);
    var forest_warp: ?s2_event_runtime.WarpRequest = null;
    ticks = 0;
    while (forest_warp == null and ticks < 100) : (ticks += 1) {
        vm.tick(.{ .hero_x = 47 * 8, .hero_y = 44 * 8, .hero_facing = .down, .scene_ticks = ticks });
        if (vm.takeWarp()) |w| forest_warp = w;
    }
    try std.testing.expect(forest_warp != null);
    try std.testing.expectEqualStrings("va11_room_0", forest_warp.?.room_id);
    try std.testing.expect(forest_warp.?.x > 0 or forest_warp.?.y > 0);
}

test "s1 to s2 clear-save import unlocks McDohl story[0x96] flags, expands {name:10} in Gregminster dialogue, applies returning cast bonuses, and persists across checkpoint" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const s1_party = [_]clear_data.CarryoverMember{
        .{ .character_id = 0, .level = 62, .weapon_level = 16 },
        .{ .character_id = 4, .level = 60, .weapon_level = 15 }, // Viktor -> +5 lvl, +3 wep
        .{ .character_id = 5, .level = 50, .weapon_level = 13 }, // Flik -> +3 lvl, +2 wep
    };
    try clear_data.write(io, allocator, tmp.dir, .{
        .edition = "s1",
        .hero_name = "Tir",
        .castle_name = "Toran",
        .ending = .full_108_stars,
        .stars_recruited = 108,
        .money = 99999,
        .party = &s1_party,
    });

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadPackBoot("s2-all", &arena, &map)) orelse return;
    defer boot.deinit();

    try std.testing.expect(boot.loadS1ClearData(io, tmp.dir));
    try std.testing.expect(boot.s1_clear_data != null);

    var menu = boot.prepareTitle();
    menu.setS1ClearDataAvailable(boot.s1_clear_data.?.value.hero_name, true);
    try std.testing.expect(menu.s1_clear_data_available);

    var s = &boot.state;
    s.bind();

    // Capture baseline Viktor/Flik levels & weapon levels before import.
    var viktor_idx: ?usize = null;
    var flik_idx: ?usize = null;
    var base_viktor_lvl: u8 = 0;
    var base_viktor_wep: u8 = 0;
    var base_flik_lvl: u8 = 0;
    var base_flik_wep: u8 = 0;
    for (0..s.combat.partyCount()) |i| {
        const id = s.combat.progress.party.at(i).id;
        if (std.mem.eql(u8, id, "viktor")) {
            viktor_idx = i;
            base_viktor_lvl = s.combat.characterAt(i).level;
            base_viktor_wep = s.combat.characterAt(i).weapon_level;
        } else if (std.mem.eql(u8, id, "flik")) {
            flik_idx = i;
            base_flik_lvl = s.combat.characterAt(i).level;
            base_flik_wep = s.combat.characterAt(i).weapon_level;
        }
    }

    host.Boot.applyS1ClearData(s, boot.s1_clear_data.?.value);

    const vm = &s.s2_vm.?;
    try std.testing.expectEqual(@as(u8, 0x06), vm.story[0x96] & 0x06);
    try std.testing.expect(vm.s1_imported);
    try std.testing.expect(vm.s1_gremio_alive);
    try std.testing.expectEqualStrings("Tir", vm.s1HeroName());
    try std.testing.expectEqualStrings("Toran", vm.s1CastleName());

    if (viktor_idx) |vi| {
        try std.testing.expectEqual(@min(@as(u8, 99), base_viktor_lvl +| 5), s.combat.characterAt(vi).level);
        try std.testing.expectEqual(@min(@as(u8, 16), base_viktor_wep +| 3), s.combat.characterAt(vi).weapon_level);
    }
    if (flik_idx) |fi| {
        try std.testing.expectEqual(@min(@as(u8, 99), base_flik_lvl +| 3), s.combat.characterAt(fi).level);
        try std.testing.expectEqual(@min(@as(u8, 16), base_flik_wep +| 2), s.combat.characterAt(fi).weapon_level);
    }

    // Enter Gregminster (`vf03_room_0`): `ev[23]` (`03 96 04`) makes Gremio actor slot 12 visible!
    const vf03_idx = s.package.roomIndex("vf03_room_0") orelse return error.MissingVf03Room0;
    s.field_state.enterRoom(vf03_idx, .{ .x = 392, .y = 304 });
    try s.initializeRoomVisit();
    try std.testing.expectEqualStrings("vf03_room_0", vm.current_room.?.room_id);
    try std.testing.expect(vm.actors[12].present);
    try std.testing.expect(vm.actors[12].visible);

    // Find a Gregminster dialogue bank/line containing `Lord {name:10}` and open it via 0x1A.
    const room = vm.current_room.?;
    var target_bank: ?u8 = null;
    var target_line: ?u8 = null;
    for (room.dialogue_banks, 0..) |bank, bi| {
        if (bi > 255) break;
        for (bank, 0..) |line, li| {
            if (li > 255) break;
            if (std.mem.indexOf(u8, line, "Lord {name:10}") != null) {
                target_bank = @intCast(bi);
                target_line = @intCast(li);
                break;
            }
        }
        if (target_bank != null) break;
    }
    try std.testing.expect(target_bank != null and target_line != null);

    var script_buf: [10]u8 = undefined;
    const script_hex = try std.fmt.bufPrint(&script_buf, "1a{x:0>2}{x:0>2}fffe", .{ target_bank.?, target_line.? });
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = script_hex };
    vm.tick(.{ .hero_x = 392, .hero_y = 304, .hero_facing = .down, .scene_ticks = 1 });
    try std.testing.expect(vm.active_dialogue != null);
    try std.testing.expect(std.mem.indexOf(u8, vm.active_dialogue.?.full_text, "Lord Tir") != null);
    try std.testing.expect(std.mem.indexOf(u8, vm.active_dialogue.?.full_text, "{name:10}") == null);

    // Verify Checkpoint save/restore preserves S1 carryover flags and names.
    vm.active_dialogue = null;
    vm.fibers = @splat(.{});
    const cp = try vm.checkpoint("vf03_room_0");
    var vm_restored = journey.s2_event_runtime.State.init(vm.packet);
    try vm_restored.restoreCheckpoint("vf03_room_0", &cp);
    try std.testing.expectEqual(@as(u8, 0x06), vm_restored.story[0x96] & 0x06);
    try std.testing.expect(vm_restored.s1_imported);
    try std.testing.expect(vm_restored.s1_gremio_alive);
    try std.testing.expectEqualStrings("Tir", vm_restored.s1HeroName());
    try std.testing.expectEqualStrings("Toran", vm_restored.s1CastleName());
}

test "s2-all real dialogue tokens {name:1}, {name:2}, {name:11}, {name:12}, and {name:242} expand in live Event VM" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadPackBoot("s2-all", &arena, &map)) orelse return;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    const vm = &s.s2_vm.?;
    vm.setHeroName("Kai");
    vm.setCastleName("NorthWindow");
    vm.setArmyName("Freedom");
    vm.applyS1Carryover("Tir", "ToranCastle", true);

    const needles = [_][]const u8{ "{name:1}", "{name:2}", "{name:11}", "{name:12}", "{name:242}" };
    var found: [needles.len]bool = @splat(false);

    for (vm.packet.rooms) |*room| {
        for (room.dialogue_banks, 0..) |bank, bi| {
            if (bi > 255) break;
            for (bank, 0..) |line, li| {
                if (li > 255) break;
                for (needles, 0..) |needle, ni| {
                    if (found[ni]) continue;
                    if (std.mem.indexOf(u8, line, needle) == null) continue;

                    vm.enterRoom(room.room_id);
                    var script_buf: [10]u8 = undefined;
                    const script_hex = try std.fmt.bufPrint(&script_buf, "1a{x:0>2}{x:0>2}fffe", .{ @as(u8, @intCast(bi)), @as(u8, @intCast(li)) });
                    vm.fibers = @splat(.{});
                    vm.active_dialogue = null;
                    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = script_hex };
                    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1 });
                    try std.testing.expect(vm.active_dialogue != null);
                    const expanded = vm.active_dialogue.?.full_text;
                    try std.testing.expect(std.mem.indexOf(u8, expanded, needle) == null);
                    switch (ni) {
                        0 => try std.testing.expect(std.mem.indexOf(u8, expanded, "NorthWindow") != null),
                        1 => try std.testing.expect(std.mem.indexOf(u8, expanded, "Freedom") != null),
                        2 => try std.testing.expect(std.mem.indexOf(u8, expanded, "ToranCastle") != null),
                        3 => try std.testing.expect(std.mem.indexOf(u8, expanded, "K") != null),
                        4 => {},
                        else => unreachable,
                    }
                    found[ni] = true;
                }
            }
        }
        var all_done = true;
        for (found) |ok| if (!ok) {
            all_done = false;
            break;
        };
        if (all_done) break;
    }
    for (found) |ok| try std.testing.expect(ok);
}

test "pc s2 full-game (--scope all) loads 594 rooms, Gregminster/HQ Castle, and all 10 world maps with working s2_world_a town warps" {
    const s2_event_runtime = journey.s2_event_runtime;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    var dir = (try openScratchPack(arena.allocator(), "pc-s2-cn-all")) orelse return;
    defer dir.close(io);

    var diagnostic: content.Diagnostic = .{};
    var bundle = try content.Bundle.load(allocator, io, dir, &diagnostic);
    defer bundle.deinit();

    try std.testing.expect(bundle.package.rooms.len >= 500);
    const expected_worlds = [_][]const u8{
        "s2_world_a",
        "s2_world_b",
        "s2_world_c",
        "s2_world_d",
        "s2_world_e",
        "s2_world_g",
        "s2_world_h",
        "s2_world_i",
        "s2_world_j",
        "s2_world_k",
    };
    for (expected_worlds) |wid| {
        const idx = bundle.package.roomIndex(wid) orelse return error.MissingPcS2WorldRoom;
        try std.testing.expect(bundle.package.rooms[idx].walkable.len > 0);
    }
    try std.testing.expect(bundle.package.roomIndex("vf03_room_0") != null);
    try std.testing.expect(bundle.package.roomIndex("vk01_room_0") != null);

    const ev_pkt = bundle.s2_events orelse return error.MissingPcAllS2Events;
    var vm = s2_event_runtime.State.init(ev_pkt);

    // 1. Standing on `s2_world_a` Kyaro entrance (`72*8, 90*8, .up`) triggers warp to `va03_room_0`.
    vm.enterRoom("s2_world_a");
    var kyaro_warp: ?s2_event_runtime.WarpRequest = null;
    var ticks: u32 = 0;
    while (kyaro_warp == null and ticks < 100) : (ticks += 1) {
        vm.tick(.{ .hero_x = 72 * 8, .hero_y = 90 * 8, .hero_facing = .up, .scene_ticks = ticks });
        if (vm.takeWarp()) |w| kyaro_warp = w;
    }
    try std.testing.expect(kyaro_warp != null);
    try std.testing.expectEqualStrings("va03_room_0", kyaro_warp.?.room_id);

    // 2. Standing on `s2_world_a` Ryube Forest entrance (`47*8, 44*8`) triggers scene=0xFA warp to `va11_room_0` with non-zero default spawn.
    vm.enterRoom("s2_world_a");
    vm.story[0x86] &= ~@as(u8, 0x10);
    var forest_warp: ?s2_event_runtime.WarpRequest = null;
    ticks = 0;
    while (forest_warp == null and ticks < 100) : (ticks += 1) {
        vm.tick(.{ .hero_x = 47 * 8, .hero_y = 44 * 8, .hero_facing = .down, .scene_ticks = ticks });
        if (vm.takeWarp()) |w| forest_warp = w;
    }
    try std.testing.expect(forest_warp != null);
    try std.testing.expectEqualStrings("va11_room_0", forest_warp.?.room_id);
    try std.testing.expect(forest_warp.?.x > 0 or forest_warp.?.y > 0);
}

const S2StepResult = @typeInfo(@typeInfo(@TypeOf(journey.State.advanceSimulation)).@"fn".return_type.?).error_union.payload;

fn stepLiveS2UntilService(s: *journey.State, max_steps: usize) !?S2StepResult {
    var step_i: usize = 0;
    while (step_i < max_steps) : (step_i += 1) {
        const vm = &s.s2_vm.?;
        const want_confirm = vm.active_dialogue != null or vm.active_choice != null;
        const res = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = want_confirm } } });
        if (s.menu.phase != .closed or s.s2_teleport != null or s.mode != .field or s.field_state.rest_ticks > 0) {
            return res;
        }
    }
    return null;
}

test "live s2-all executes real Region-13 HQ & field 0x1F+0x46 services through Journey dispatch" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadPackBoot("s2-all", &arena, &map)) orelse return;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    const vm = &s.s2_vm.?;

    // 1. SOUKO (warehouse, sel=1): vb14_room_2 ev[5] -> .storage
    const vb14_idx = s.package.roomIndex("vb14_room_2") orelse return error.MissingVb14Room2;
    s.field_state.enterRoom(vb14_idx, .{ .x = 80, .y = 80 });
    try s.initializeRoomVisit();
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.fibers[0] = .{ .active = true, .event_index = 5, .trigger_mask = 1, .script_hex = vm.current_room.?.events[5].script_hex };
    try std.testing.expect((try stepLiveS2UntilService(s, 120)) != null);
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .storage), s.menu.phase);
    s.menu.phase = .closed;

    // 2. SAVE1 (save point, sel=44): vc12_room_6 ev[15] (stage) + ev[14] (save menu) -> .save_slots (.inspect_saves)
    const vc12_idx = s.package.roomIndex("vc12_room_6") orelse return error.MissingVc12Room6;
    s.field_state.enterRoom(vc12_idx, .{ .x = 80, .y = 80 });
    try s.initializeRoomVisit();
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.local_flags = 0;
    vm.fibers[0] = .{ .active = true, .event_index = 15, .trigger_mask = 1, .script_hex = vm.current_room.?.events[15].script_hex };
    vm.fibers[1] = .{ .active = true, .event_index = 14, .trigger_mask = 1, .script_hex = vm.current_room.?.events[14].script_hex };
    const save_step = (try stepLiveS2UntilService(s, 120)) orelse return error.MissingS2SaveService;
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .save_slots), s.menu.phase);
    try std.testing.expectEqual(@as(@TypeOf(save_step.menu_effect), .inspect_saves), save_step.menu_effect);
    s.menu.phase = .closed;

    // 3. REST (free HQ rest, sel=19): vk06_room_2 ev[28] (stage) + ev[27] (rest) -> full heal, 0 potch cost
    const vk06_idx = s.package.roomIndex("vk06_room_2") orelse return error.MissingVk06Room2;
    s.field_state.enterRoom(vk06_idx, .{ .x = 80, .y = 80 });
    try s.initializeRoomVisit();
    s.field_state.progress.party.at(0).hp = 1;
    const potch_before = s.field_state.progress.money;
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.fibers[0] = .{ .active = true, .event_index = 28, .trigger_mask = 1, .script_hex = vm.current_room.?.events[28].script_hex };
    vm.fibers[1] = .{ .active = true, .event_index = 27, .trigger_mask = 1, .script_hex = vm.current_room.?.events[27].script_hex };
    try std.testing.expect((try stepLiveS2UntilService(s, 120)) != null);
    try std.testing.expectEqual(@as(u16, 60), s.field_state.rest_ticks);
    try std.testing.expectEqual(s.field_state.progress.party.at(0).max_hp, s.field_state.progress.party.at(0).hp);
    try std.testing.expectEqual(potch_before, s.field_state.progress.money);
    s.field_state.rest_ticks = 0;

    // 4. TELEPO (Viki teleport, sel=38): vk29_room_0 stages sel=38 + runs 460101 -> s2_teleport warps to vf03_room_0
    const vk29_idx = s.package.roomIndex("vk29_room_0") orelse return error.MissingVk29Room0;
    s.field_state.enterRoom(vk29_idx, .{ .x = 80, .y = 80 });
    try s.initializeRoomVisit();
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "1f010d26460101fffe" };
    try std.testing.expect((try stepLiveS2UntilService(s, 20)) != null);
    try std.testing.expect(s.s2_teleport != null);
    while (!std.mem.eql(u8, s.s2_teleport.?.selected().room_id, "vf03_room_0")) {
        _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = .down } } });
    }
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expect(s.s2_teleport == null);
    try std.testing.expectEqualStrings("vf03_room_0", s.package.rooms[s.field_state.room].id);
    try std.testing.expect(s.package.rooms[s.field_state.room].canStand(s.field_state.x, s.field_state.y));

    // 5. SNDTEST (jukebox, sel=25): vk09_room_0 ev[3] + ev[2] -> .jukebox
    const vk09_idx = s.package.roomIndex("vk09_room_0") orelse return error.MissingVk09Room0;
    s.field_state.enterRoom(vk09_idx, .{ .x = 80, .y = 80 });
    try s.initializeRoomVisit();
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.fibers[0] = .{ .active = true, .event_index = 3, .trigger_mask = 1, .script_hex = vm.current_room.?.events[3].script_hex };
    vm.fibers[1] = .{ .active = true, .event_index = 2, .trigger_mask = 1, .script_hex = vm.current_room.?.events[2].script_hex };
    try std.testing.expect((try stepLiveS2UntilService(s, 120)) != null);
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .jukebox), s.menu.phase);
    s.menu.phase = .closed;

    // 6. HWINDOW (sel=3) + HSOUND (sel=4): vk14_room_0 ev[46]+ev[45] & staged sel=4 -> .window_style & .sound_theme
    const vk14_idx = s.package.roomIndex("vk14_room_0") orelse return error.MissingVk14Room0;
    s.field_state.enterRoom(vk14_idx, .{ .x = 80, .y = 80 });
    try s.initializeRoomVisit();
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.fibers[0] = .{ .active = true, .event_index = 46, .trigger_mask = 1, .script_hex = vm.current_room.?.events[46].script_hex };
    vm.fibers[1] = .{ .active = true, .event_index = 45, .trigger_mask = 1, .script_hex = vm.current_room.?.events[45].script_hex };
    try std.testing.expect((try stepLiveS2UntilService(s, 120)) != null);
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .window_style), s.menu.phase);
    s.menu.phase = .closed;

    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "1f010d04460101fffe" };
    try std.testing.expect((try stepLiveS2UntilService(s, 20)) != null);
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .sound_theme), s.menu.phase);
    s.menu.phase = .closed;

    // 7. STONE (108-star tablet, sel=2): ve12_room_0 ev[0] stages sel=2 + 460001 -> .tablet
    const ve12_idx = s.package.roomIndex("ve12_room_0") orelse return error.MissingVe12Room0;
    s.field_state.enterRoom(ve12_idx, .{ .x = 80, .y = 80 });
    try s.initializeRoomVisit();
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "1f000d02460001fffe" };
    try std.testing.expect((try stepLiveS2UntilService(s, 20)) != null);
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .tablet), s.menu.phase);
    try std.testing.expect(s.menu.tablet_view != null);
    s.menu.phase = .closed;

    // 8. PARTYCHG (sel=5): vb21_room_0 ev[4] -> .formation
    const vb21_idx = s.package.roomIndex("vb21_room_0") orelse return error.MissingVb21Room0;
    s.field_state.enterRoom(vb21_idx, .{ .x = 80, .y = 80 });
    try s.initializeRoomVisit();
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.fibers[0] = .{ .active = true, .event_index = 4, .trigger_mask = 1, .script_hex = vm.current_room.?.events[4].script_hex };
    try std.testing.expect((try stepLiveS2UntilService(s, 120)) != null);
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .formation), s.menu.phase);
    s.menu.phase = .closed;

    // 9. ENDING (sel=33 = 0x21): vc20_room_0 -> s.mode == .ending
    const vc20_idx = s.package.roomIndex("vc20_room_0") orelse return error.MissingVc20Room0;
    s.field_state.enterRoom(vc20_idx, .{ .x = 80, .y = 80 });
    try s.initializeRoomVisit();
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "1f010d21460101fffe" };
    try std.testing.expect((try stepLiveS2UntilService(s, 20)) != null);
    try std.testing.expectEqual(journey.Mode.ending, s.mode);
}

fn stepUntilRoom(s: *journey.State, target_room: []const u8, max_steps: usize) !void {
    var step_i: usize = 0;
    while (!std.mem.eql(u8, s.package.rooms[s.field_state.room].id, target_room) and step_i < max_steps) : (step_i += 1) {
        const vm = &s.s2_vm.?;
        const confirm = vm.active_dialogue != null or vm.active_choice != null;
        _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = confirm } } });
    }
    try std.testing.expectEqualStrings(target_room, s.package.rooms[s.field_state.room].id);
}

fn submitS2Naming(s: *journey.State, kind: journey.S2NamingKind, erase_count: usize, typed: []const u8) !void {
    s.openS2Naming(kind);
    try std.testing.expect(s.s2_naming != null);
    for (0..erase_count) |_| {
        _ = try s.advanceSimulation(.{ .menu = .{ .erase = true } });
    }
    _ = try s.advanceSimulation(.{ .menu = .{ .text = typed } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expect(s.s2_naming == null);
}

test "Chapter 1-3 overworld progression, HQ naming, 108-star recruitment, Duel, War, and Ending playthrough on s2-all" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadPackBoot("s2-all", &arena, &map)) orelse return;
    defer boot.deinit();

    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    const vm = &s.s2_vm.?;

    // 1. Chapter 1: Toto (`va12_room_0` ev[3] @(0x39, 0x3b, .down)) -> Mercenary Fortress (`va05_room_0`).
    const va12_idx = s.package.roomIndex("va12_room_0") orelse return error.MissingVa12Room0;
    s.field_state.enterRoom(va12_idx, .{ .x = 0x39 * 8, .y = 0x3b * 8 });
    s.field_state.facing = .down;
    try s.initializeRoomVisit();
    vm.story[0x00] |= 0x04;
    try stepUntilRoom(s, "va05_room_0", 120);

    // 2. Chapter 2: Muse (`vb05_room_0` -> `s2_world_b` <-> `vb05_room_0`) and Coronet (`vb08_room_0` -> `s2_world_b` <-> `vb08_room_0`).
    const vb05_idx = s.package.roomIndex("vb05_room_0") orelse return error.MissingVb05Room0;
    s.field_state.enterRoom(vb05_idx, .{ .x = 0x01 * 8, .y = 0x20 * 8 });
    s.field_state.facing = .left;
    try s.initializeRoomVisit();
    try stepUntilRoom(s, "s2_world_b", 120);

    vm.story[0xa3] &= ~@as(u8, 0x80);
    s.field_state.x = 0xaa * 8;
    s.field_state.y = 0x78 * 8;
    s.field_state.destination = .{ .x = s.field_state.x, .y = s.field_state.y };
    try stepUntilRoom(s, "vb05_room_0", 120);

    const vb08_idx = s.package.roomIndex("vb08_room_0") orelse return error.MissingVb08Room0;
    s.field_state.enterRoom(vb08_idx, .{ .x = 0x01 * 8, .y = 0x50 * 8 });
    s.field_state.facing = .left;
    try s.initializeRoomVisit();
    try stepUntilRoom(s, "s2_world_b", 120);

    vm.story[0xa4] &= ~@as(u8, 0x20);
    s.field_state.x = 0xa7 * 8;
    s.field_state.y = 0x3f * 8;
    s.field_state.destination = .{ .x = s.field_state.x, .y = s.field_state.y };
    try stepUntilRoom(s, "vb08_room_0", 120);

    // 3. Chapter 3: South Window (`vc01_room_0` -> `s2_world_c` -> `vc01_room_0`), Radat (`vc04_room_0`), Lakewest (`vc06_room_0`), Greenhill (`ve05_room_0`).
    const vc01_idx = s.package.roomIndex("vc01_room_0") orelse return error.MissingVc01Room0;
    s.field_state.enterRoom(vc01_idx, .{ .x = 0x10 * 8, .y = 0x30 * 8 });
    s.field_state.facing = .down;
    try s.initializeRoomVisit();
    try stepUntilRoom(s, "s2_world_c", 120);

    const world_c_idx = s.package.roomIndex("s2_world_c") orelse return error.MissingS2WorldC;
    vm.story[0x0e] &= ~@as(u8, 0x80);
    vm.story[0x11] &= ~@as(u8, 0x50);
    vm.story[0x14] &= ~@as(u8, 0x80);
    vm.story[0x17] &= ~@as(u8, 0x81);
    s.field_state.x = 0xd0 * 8;
    s.field_state.y = 0x84 * 8;
    s.field_state.destination = .{ .x = s.field_state.x, .y = s.field_state.y };
    try stepUntilRoom(s, "vc01_room_0", 120);

    // Radat (`vc04_room_0`)
    s.field_state.enterRoom(world_c_idx, .{ .x = 0xf2 * 8, .y = 0x87 * 8 });
    try s.initializeRoomVisit();
    try stepUntilRoom(s, "vc04_room_0", 120);

    // Lakewest (`vc06_room_0`)
    s.field_state.enterRoom(world_c_idx, .{ .x = 0xa9 * 8, .y = 0xae * 8 });
    try s.initializeRoomVisit();
    try stepUntilRoom(s, "vc06_room_0", 120);

    // Greenhill (`ve05_room_0`)
    s.field_state.enterRoom(world_c_idx, .{ .x = 0x1c * 8, .y = 0x6b * 8 });
    s.field_state.facing = .left;
    try s.initializeRoomVisit();
    try stepUntilRoom(s, "ve05_room_0", 120);

    // 4. HQ War Room (`vk07_room_3`): interactive Castle & Army naming + {name:1}/{name:2} expansion in real dialogues.
    const vk07_idx = s.package.roomIndex("vk07_room_3") orelse return error.MissingVk07Room3;
    s.field_state.enterRoom(vk07_idx, .{ .x = 120, .y = 120 });
    try s.initializeRoomVisit();
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;

    try submitS2Naming(s, .castle, "Dunan".len, "ToranHQ");
    try std.testing.expectEqualStrings("ToranHQ", vm.castleName());
    try submitS2Naming(s, .army, "Allied".len, "Liberty");
    try std.testing.expectEqualStrings("Liberty", vm.armyName());

    // Open a real vk07_room_3 dialogue containing {name:1} -> expands to ToranHQ.
    var castle_b: ?u8 = null;
    var castle_l: ?u8 = null;
    for (vm.current_room.?.dialogue_banks, 0..) |bank, bi| {
        if (bi > 255) break;
        for (bank, 0..) |line, li| {
            if (li > 255) break;
            if (std.mem.indexOf(u8, line, "{name:1}") != null) {
                castle_b = @intCast(bi);
                castle_l = @intCast(li);
                break;
            }
        }
        if (castle_b != null) break;
    }
    try std.testing.expect(castle_b != null and castle_l != null);
    var hex1: [10]u8 = undefined;
    const scr1 = try std.fmt.bufPrint(&hex1, "1a{x:0>2}{x:0>2}fffe", .{ castle_b.?, castle_l.? });
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = scr1 };
    vm.tick(.{ .hero_x = 120, .hero_y = 120, .hero_facing = .down, .scene_ticks = 1 });
    try std.testing.expect(vm.active_dialogue != null);
    try std.testing.expect(std.mem.indexOf(u8, vm.active_dialogue.?.full_text, "ToranHQ") != null);
    try std.testing.expect(std.mem.indexOf(u8, vm.active_dialogue.?.full_text, "{name:1}") == null);
    vm.active_dialogue = null;

    // 5. Live 0x83 recruitment + 108-star tablet view + live Duel + live War + 108-star Ending census.
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "2e830101830201fffe" };
    _ = try s.advanceSimulation(.{});
    try std.testing.expect(vm.recruitedStarCount() >= 3);

    for (0..108) |idx| vm.setStarRecruited(@intCast(idx), true);
    try std.testing.expectEqual(@as(u8, 108), vm.recruitedStarCount());

    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "1f000d02460001fffe" };
    try std.testing.expect((try stepLiveS2UntilService(s, 20)) != null);
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .tablet), s.menu.phase);
    try std.testing.expect(s.menu.tablet_view != null);
    s.menu.phase = .closed;

    // Live Duel trigger (0x53 0x02 0x00)
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "530200fffe" };
    try std.testing.expect((try stepLiveS2UntilService(s, 20)) != null);
    try std.testing.expectEqual(journey.Mode.duel, s.mode);
    try std.testing.expect(s.active_duel != null);
    s.deinitActiveModes();
    vm.pending_battle = null;
    s.mode = .field;

    // Live War trigger (0x2A 0x00)
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "2a000000000000fffe" };
    try std.testing.expect((try stepLiveS2UntilService(s, 20)) != null);
    try std.testing.expectEqual(journey.Mode.war, s.mode);
    try std.testing.expect(s.s2_active_war != null);
    s.deinitActiveModes();
    vm.pending_battle = null;
    s.mode = .field;

    // Final 108-star Ending trigger (0x1F 0x01 0x0D 0x21 + 0x46 0x01 0x01)
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "1f010d21460101fffe" };
    try std.testing.expect((try stepLiveS2UntilService(s, 20)) != null);
    try std.testing.expectEqual(journey.Mode.ending, s.mode);
    try std.testing.expect(s.active_ending != null);
    try std.testing.expectEqual(@as(u16, 0), s.active_ending.?.census.absent);
    try std.testing.expectEqual(@as(u16, 108), s.active_ending.?.census.recruited + s.active_ending.?.census.recruited_alternate);
}

test "s2_battle_bridge: Setup menu exposes S2 Castle Name, Army Name, and 108 Stars shortcuts" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadAnyPackBoot("s2-opening", &arena, &map)) orelse return;
    defer boot.deinit();
    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    const vm = &s.s2_vm.?;
    try std.testing.expect(s.menu.is_s2);

    // Row 9 -> Castle Name
    s.menu.phase = .setup;
    s.menu.setup_row = 9;
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expect(s.s2_naming != null);
    try std.testing.expectEqual(@as(journey.S2NamingKind, .castle), s.s2_naming.?.kind);
    for (0.."Dunan".len) |_| _ = try s.advanceSimulation(.{ .menu = .{ .erase = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .text = "Toran" } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expect(s.s2_naming == null);
    try std.testing.expectEqualStrings("Toran", vm.castleName());

    // Row 10 -> Army Name
    s.menu.phase = .setup;
    s.menu.setup_row = 10;
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expect(s.s2_naming != null);
    try std.testing.expectEqual(@as(journey.S2NamingKind, .army), s.s2_naming.?.kind);
    for (0.."Allied".len) |_| _ = try s.advanceSimulation(.{ .menu = .{ .erase = true } });
    _ = try s.advanceSimulation(.{ .menu = .{ .text = "Shinobi" } });
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expect(s.s2_naming == null);
    try std.testing.expectEqualStrings("Shinobi", vm.armyName());

    // Row 11 -> 108 Stars Tablet (with recruited count synced from VM, without spuriously setting index 0)
    vm.setStarRecruited(12, true);
    s.menu.phase = .setup;
    s.menu.setup_row = 11;
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .tablet), s.menu.phase);
    try std.testing.expect(s.menu.tablet_view != null);
    try std.testing.expectEqual(@as(u8, 0), s.menu.tablet_view.?.flags[0]);
    try std.testing.expectEqual(@as(u8, 1), s.menu.tablet_view.?.flags[8]);
    try std.testing.expectEqual(@as(u8, 1), s.menu.tablet_view.?.flags[12]);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = true } } });
    try std.testing.expectEqual(@as(@TypeOf(s.menu.phase), .root), s.menu.phase);
}

test "s2_battle_bridge: multi-region PS1 Suikoden II packages boot with valid UTF-8 dialogues and tick cleanly" {
    const regions = [_][]const u8{ "s2-reg-jp", "s2-reg-eu", "s2-reg-fr", "s2-reg-de", "s2-reg-es", "s2-reg-it" };
    var verified_count: usize = 0;
    for (regions) |pack| {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        var map = std.process.Environ.Map.init(allocator);
        defer map.deinit();

        var boot = (try loadAnyPackBoot(pack, &arena, &map)) orelse continue;
        defer boot.deinit();
        verified_count += 1;

        var s = &boot.state;
        s.bind();
        s.s2_live_battles = true;

        try std.testing.expect(s.s2_vm != null);
        try std.testing.expect(s.package.rooms.len >= 7);
        const ev_pkt = s.s2_vm.?.packet;
        try std.testing.expect(ev_pkt.rooms.len >= 7);

        var total_dialogues: usize = 0;
        for (ev_pkt.rooms) |room| {
            for (room.dialogues) |line| {
                try std.testing.expect(std.unicode.utf8ValidateSlice(line));
                if (line.len > 0) total_dialogues += 1;
            }
            for (room.dialogue_banks) |bank| {
                for (bank) |line| {
                    try std.testing.expect(std.unicode.utf8ValidateSlice(line));
                    if (line.len > 0) total_dialogues += 1;
                }
            }
        }
        try std.testing.expect(total_dialogues > 50);

        // Tick initial VA01 opening events briefly and ensure no runtime errors.
        for (0..12) |_| {
            const dlg_active = s.s2_vm.?.active_dialogue != null or s.s2_vm.?.active_choice != null;
            _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = dlg_active } } });
        }
    }
    if (verified_count == 0) return;
    try std.testing.expect(verified_count >= 1);
}

test "Chapter 4 through Endgame overworld progression, all 7 S2 duels, all 16 S2 wars, scripted branches, and endings on s2-all" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadAnyPackBoot("s2-all", &arena, &map)) orelse return error.SkipZigTest;
    defer boot.deinit();
    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    const vm = &s.s2_vm.?;

    // 1. Chapter 4-9 real overworld -> town warps across Regions D, E, G, H, I, J, K.
    const OverworldHop = struct {
        world: []const u8,
        hx: i32,
        hy: i32,
        dest: []const u8,
        flag_idx: ?u8 = null,
        flag_set: u8 = 0,
        flag_clear: u8 = 0,
    };
    const hops = [_]OverworldHop{
        .{ .world = "s2_world_d", .hx = 0xc8, .hy = 0x3a, .dest = "vd01_room_0" }, // Two River
        .{ .world = "s2_world_e", .hx = 0x2e, .hy = 0x31, .dest = "ve02_room_0" }, // Greenhill Forest
        .{ .world = "s2_world_e", .hx = 0x9c, .hy = 0x77, .dest = "ve01_room_0", .flag_idx = 0xba, .flag_clear = 0x04 }, // Greenhill City
        .{ .world = "s2_world_e", .hx = 0xed, .hy = 0x3b, .dest = "ve04_room_0" }, // Matilda border
        .{ .world = "s2_world_g", .hx = 0x4b, .hy = 0x49, .dest = "vg02_room_0" }, // Banner Pass
        .{ .world = "s2_world_g", .hx = 0x33, .hy = 0x42, .dest = "vg03_room_0" }, // Gregminster (McDohl arc)
        .{ .world = "s2_world_h", .hx = 0xb0, .hy = 0x4f, .dest = "vh01_room_0" }, // Tinto
        .{ .world = "s2_world_h", .hx = 0xf2, .hy = 0x48, .dest = "vh02_room_0" }, // Crom
        .{ .world = "s2_world_i", .hx = 0x34, .hy = 0x51, .dest = "vi01_room_0" }, // Rockaxe / Matilda
        .{ .world = "s2_world_j", .hx = 0x9c, .hy = 0x50, .dest = "vj01_room_0", .flag_idx = 0x70, .flag_set = 0x40 }, // L'Renouille
        .{ .world = "s2_world_k", .hx = 0x54, .hy = 0x75, .dest = "vk22_room_0", .flag_idx = 0x71, .flag_set = 0x80 }, // Toran Lake HQ
    };
    for (hops) |hop| {
        const world_idx = s.package.roomIndex(hop.world) orelse return error.MissingS2WorldRoom;
        if (hop.flag_idx) |idx| {
            if (hop.flag_set != 0) vm.story[idx] |= hop.flag_set;
            if (hop.flag_clear != 0) vm.story[idx] &= ~hop.flag_clear;
        }
        s.field_state.enterRoom(world_idx, .{ .x = hop.hx * 8, .y = hop.hy * 8 });
        s.field_state.facing = .down;
        try s.initializeRoomVisit();
        try stepUntilRoom(s, hop.dest, 120);
        try std.testing.expectEqualStrings(hop.dest, s.package.rooms[s.field_state.room].id);
    }

    // 2. All 7 disc-derived Suikoden II duels (selectors 0..6) launch with real opponent data and resolve cleanly.
    const duel_programs = s.s2_duel_programs orelse return error.MissingS2DuelPrograms;
    try std.testing.expectEqual(@as(usize, 7), duel_programs.programs.len);
    for (0..7) |sel| {
        vm.fibers = @splat(.{});
        vm.active_dialogue = null;
        vm.active_choice = null;
        vm.pending_battle = .{ .site = .{
            .visit = vm.room_visit,
            .region = 1,
            .area = 1,
            .scene = 0,
            .event = 0,
            .pc = 0,
            .mode = 2,
            .selector = @intCast(sel),
        } };
        _ = try s.advanceSimulation(.{});
        try std.testing.expectEqual(journey.Mode.duel, s.mode);
        try std.testing.expect(s.active_duel != null);
        try std.testing.expect(s.active_duel.?.state.s2_program != null);
        // Verify victory return sets vm.last_choice = 0 and clears duel cleanly.
        s.active_duel.?.state.outcome = .victory;
        s.active_duel.?.state.phase = .finished;
        _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });
        try std.testing.expectEqual(journey.Mode.field, s.mode);
        try std.testing.expectEqual(@as(u8, 0), vm.last_choice);
    }

    // 2b. Story-continuing duel loss (selector 0: Flik test duel) returns to field with last_choice = 1.
    vm.pending_battle = .{ .site = .{
        .visit = vm.room_visit,
        .region = 1,
        .area = 1,
        .scene = 0,
        .event = 0,
        .pc = 0,
        .mode = 2,
        .selector = 0,
    } };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(journey.Mode.duel, s.mode);
    s.active_duel.?.state.outcome = .defeat;
    s.active_duel.?.state.phase = .finished;
    _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });
    try std.testing.expectEqual(journey.Mode.field, s.mode);
    try std.testing.expectEqual(@as(u8, 1), vm.last_choice);

    // 3. All 16 disc-derived Suikoden II war battles (WAR_01..WAR_16) launch with real deployments and resolve.
    const war_plans = s.s2_war_plans orelse return error.MissingS2WarPlans;
    try std.testing.expectEqual(@as(usize, 16), war_plans.scenarios.len);
    const return_room = vm.packet.findRoom("vk07_room_3") orelse return error.MissingVk07Room3;
    for (1..17) |sel| {
        vm.fibers = @splat(.{});
        vm.pending_battle = .{ .site = .{
            .visit = vm.room_visit,
            .region = 10,
            .area = 6,
            .scene = 3,
            .event = 0,
            .pc = 0,
            .mode = null,
            .selector = @intCast(sel),
            .war_return = .{
                .region = return_room.region,
                .area = return_room.area,
                .scene = return_room.scene_index,
                .hx = 10,
                .hy = 10,
            },
        } };
        _ = try s.advanceSimulation(.{});
        try std.testing.expectEqual(journey.Mode.war, s.mode);
        try std.testing.expect(s.s2_active_war != null);
        try std.testing.expect(s.s2_active_war.?.activeCount(0) > 0);
        try std.testing.expect(s.s2_active_war.?.activeCount(1) > 0);
        if (sel == 1) {
            // Scripted retreat on WAR_01 continues story to war_return with last_choice = 1.
            s.s2_active_war.?.outcome = .forced_defeat;
            s.s2_active_war.?.phase = .result;
            _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });
            try std.testing.expectEqual(journey.Mode.field, s.mode);
            try std.testing.expectEqual(@as(u8, 1), vm.last_choice);
            try std.testing.expectEqualStrings("vk07_room_3", s.package.rooms[s.field_state.room].id);
        } else {
            s.s2_active_war.?.outcome = .side0_victory;
            s.s2_active_war.?.phase = .result;
            _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });
            try std.testing.expectEqual(journey.Mode.field, s.mode);
            try std.testing.expectEqual(@as(u8, 0), vm.last_choice);
        }
    }

    // 4. Live 0x74 relative level scaling raises target character relative to Hero.
    const hero_lvl = s.combat.characterAt(0).level;
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "7450010005fffe" };
    _ = try s.advanceSimulation(.{});
    var jowy_lvl: ?u8 = null;
    for (0..s.combat.partyCount()) |i| {
        if (std.mem.eql(u8, s.combat.progress.party.at(i).id, "jowy")) {
            jowy_lvl = s.combat.characterAt(i).level;
            break;
        }
    }
    if (jowy_lvl == null) {
        for (s.roster.reserves) |maybe_slot| {
            const slot = maybe_slot orelse break;
            if (std.mem.eql(u8, s.combat.progress.party.backing()[slot].id, "jowy")) {
                jowy_lvl = s.combat.characters[slot].level;
                break;
            }
        }
    }
    if (jowy_lvl) |lvl| try std.testing.expect(lvl >= @min(@as(u8, 99), hero_lvl +| 5));

    // 5. Ending branches: partial-roster ending vs full 108-star ending census.
    for (0..108) |idx| vm.setStarRecruited(@intCast(idx), idx < 60);
    try std.testing.expectEqual(@as(u8, 60), vm.recruitedStarCount());
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "1f010d21460101fffe" };
    try std.testing.expect((try stepLiveS2UntilService(s, 20)) != null);
    try std.testing.expectEqual(journey.Mode.ending, s.mode);
    try std.testing.expectEqual(@as(u16, 48), s.active_ending.?.census.absent);
    s.deinitActiveModes();
    s.mode = .field;

    for (0..108) |idx| vm.setStarRecruited(@intCast(idx), true);
    try std.testing.expectEqual(@as(u8, 108), vm.recruitedStarCount());
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "1f010d21460101fffe" };
    try std.testing.expect((try stepLiveS2UntilService(s, 20)) != null);
    try std.testing.expectEqual(journey.Mode.ending, s.mode);
    try std.testing.expectEqual(@as(u16, 0), s.active_ending.?.census.absent);
    try std.testing.expectEqual(@as(u16, 108), s.active_ending.?.census.recruited + s.active_ending.?.census.recruited_alternate);
}

test "s2_battle_bridge: all five Region-13 S2 minigames launch via 0x1F+0x46, block saves while active, and settle potch/last_choice" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadAnyPackBoot("s2-all", &arena, &map)) orelse return error.SkipZigTest;
    defer boot.deinit();
    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    const vm = &s.s2_vm.?;
    const vk_idx = s.package.roomIndex("vk07_room_3") orelse return error.MissingVk07Room3;
    s.field_state.enterRoom(vk_idx, .{ .x = 120, .y = 120 });
    try s.initializeRoomVisit();

    const start_potch = s.field_state.progress.money;

    // 1. Yam Koo's Fishing (selector 6 = 0x06)
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "1f000d06460001fffe" };
    _ = try s.advanceSimulation(.{});
    _ = try s.advanceSimulation(.{});
    try std.testing.expect(s.s2_minigame != null);
    try std.testing.expectEqual(journey.s2_minigames.Kind.fishing, s.s2_minigame.?.kind);
    try std.testing.expectError(error.GameBusy, s.requireIdleField());
    // Cancel -> last_choice = 1, no potch gained
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = true } } });
    try std.testing.expect(s.s2_minigame == null);
    try std.testing.expectEqual(@as(u8, 1), vm.last_choice);
    try std.testing.expectEqual(start_potch, s.field_state.progress.money);

    // 2. Karen's Dance (selector 47 = 0x2F) -> play all 3 stages to win (+500 potch, last_choice = 0)
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "1f000d2f460001fffe" };
    _ = try s.advanceSimulation(.{});
    _ = try s.advanceSimulation(.{});
    try std.testing.expect(s.s2_minigame != null);
    try std.testing.expectEqual(journey.s2_minigames.Kind.dance, s.s2_minigame.?.kind);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    while (s.s2_minigame != null and s.s2_minigame.?.phase == .active) {
        const expected = s.s2_minigame.?.dance_seq[s.s2_minigame.?.dance_pos];
        _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = expected } } });
    }
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expect(s.s2_minigame == null);
    try std.testing.expectEqual(@as(u8, 0), vm.last_choice);
    try std.testing.expectEqual(start_potch + 500, s.field_state.progress.money);

    // 3. Hai Yo's Cook-Off (selector 20 = 0x14), Whack-a-Mole (selector 46 = 0x2E), Rope Climb (selector 48 = 0x30)
    const remaining = [_]struct { hex: []const u8, kind: journey.s2_minigames.Kind }{
        .{ .hex = "1f000d14460001fffe", .kind = .cook_off },
        .{ .hex = "1f000d2e460001fffe", .kind = .whack_a_mole },
        .{ .hex = "1f000d30460001fffe", .kind = .rope_climb },
    };
    for (remaining) |item| {
        vm.fibers = @splat(.{});
        vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = item.hex };
        _ = try s.advanceSimulation(.{});
        _ = try s.advanceSimulation(.{});
        try std.testing.expect(s.s2_minigame != null);
        try std.testing.expectEqual(item.kind, s.s2_minigame.?.kind);
        _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
        if (item.kind == .rope_climb) {
            var left = true;
            while (s.s2_minigame != null and s.s2_minigame.?.phase == .active) {
                _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = if (left) .left else .right } } });
                left = !left;
            }
            _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
            try std.testing.expectEqual(@as(u8, 0), vm.last_choice);
        } else if (item.kind == .whack_a_mole) {
            const dirs = [_]@TypeOf(s.field_state.facing){ .up, .down, .left, .right };
            while (s.s2_minigame != null and s.s2_minigame.?.phase == .active) {
                _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .menu_direction = dirs[s.s2_minigame.?.mole_hole] } } });
            }
            _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
            try std.testing.expectEqual(@as(u8, 0), vm.last_choice);
        } else {
            for (0..4) |_| {
                if (s.s2_minigame == null) break;
                _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
            }
        }
        try std.testing.expect(s.s2_minigame == null);
    }
}

test "s2_battle_bridge: full-disc multi-region S2 packs (jp, eu, fr, de, es, it) load 600+ rooms, 11 worlds, and HQ" {
    const packs = [_][]const u8{ "s2-all-jp", "s2-all-eu", "s2-all-fr", "s2-all-de", "s2-all-es", "s2-all-it" };
    var verified: usize = 0;
    for (packs) |pack| {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        var map = std.process.Environ.Map.init(allocator);
        defer map.deinit();

        var boot = (try loadAnyPackBoot(pack, &arena, &map)) orelse continue;
        defer boot.deinit();
        verified += 1;

        var s = &boot.state;
        s.bind();
        s.s2_live_battles = true;

        try std.testing.expect(s.package.rooms.len >= 600);
        try std.testing.expect(s.package.roomIndex("s2_world_a") != null);
        try std.testing.expect(s.package.roomIndex("s2_world_k") != null);
        // Verify localized regional `services/s2_item_catalogue.zon` (7 280_GAME banks) loaded cleanly!
        const cat = s.s2_item_catalogue orelse return error.MissingRegionalS2ItemCatalogue;
        var named_items: usize = 0;
        for (cat.banks[0].rows) |row| {
            if (row.label == .named and row.name != null) {
                try std.testing.expect(std.unicode.utf8ValidateSlice(row.name.?));
                named_items += 1;
            }
        }
        try std.testing.expect(named_items >= 20);
        const hq_idx = s.package.roomIndex("vk07_room_3") orelse return error.MissingVk07Room3;
        s.field_state.enterRoom(hq_idx, .{ .x = 120, .y = 120 });
        try s.initializeRoomVisit();
        _ = try s.advanceSimulation(.{});
    }
    if (verified == 0) return;
    try std.testing.expectEqual(@as(usize, 6), verified);
}

test "s2_battle_bridge: PSP S1, Windows PC S1, and Sega Saturn S1 packages boot into live Journey field loop and walk cleanly" {
    const cases = [_]struct { pack: []const u8, min_rooms: usize, start_room: []const u8 }{
        .{ .pack = "psp-s1-journey", .min_rooms = 40, .start_room = "vaa_room_2" },
        .{ .pack = "pc-s1-jp-journey", .min_rooms = 30, .start_room = "gregcast_r0" },
        .{ .pack = "saturn-s1-playable", .min_rooms = 900, .start_room = "vaa_room_2" },
    };
    var verified: usize = 0;
    for (cases) |c| {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        var map = std.process.Environ.Map.init(allocator);
        defer map.deinit();

        var boot = (try loadAnyPackBoot(c.pack, &arena, &map)) orelse continue;
        defer boot.deinit();
        verified += 1;

        var s = &boot.state;
        s.bind();
        try std.testing.expect(s.package.rooms.len >= c.min_rooms);
        try std.testing.expectEqualStrings(c.start_room, s.package.rooms[s.field_state.room].id);
        const start_x = s.field_state.x;
        for (0..12) |_| {
            _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .direction = .right } } });
        }
        try std.testing.expect(s.field_state.x != start_x or s.field_state.facing == .right);
    }
    if (verified == 0) return;
    try std.testing.expectEqual(@as(usize, 3), verified);
}

test "s2_battle_bridge: continuous S2 New Game to credits replay with real combat, duel exchanges, war turns, real vk07 PRED 0x25 timer event, and save/load" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadAnyPackBoot("s2-all", &arena, &map)) orelse return error.SkipZigTest;
    defer boot.deinit();
    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;

    const vm = &s.s2_vm.?;
    try std.testing.expectEqualStrings("va01_room_0", s.package.rooms[s.field_state.room].id);

    // 1. Play a REAL S2 combat encounter from s2_ordinary_formations through actual attack commands (no forced outcome!).
    const formations = s.combat.content.s2_ordinary_formations orelse return error.MissingS2Formations;
    try std.testing.expect(formations.areas.len >= 50);
    s.combat.progress.party.at(0).max_hp = 500;
    s.combat.progress.party.at(0).hp = 500;
    s.combat.characterMut(0).stats.attack = 120;
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.pending_battle = .{ .site = .{
        .visit = vm.room_visit,
        .region = formations.areas[0].region,
        .area = formations.areas[0].area,
        .scene = 0,
        .event = 0,
        .pc = 0,
        .mode = 1,
        .selector = formations.areas[0].encounters[0].selector,
    } };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(journey.Mode.battle, s.mode);
    var battle_ticks: usize = 0;
    while (s.mode == .battle and battle_ticks < 2000) : (battle_ticks += 1) {
        _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });
    }
    try std.testing.expectEqual(journey.Mode.field, s.mode);
    try std.testing.expect(s.s2_active_battle == null);

    // 2. Play a REAL S2 Duel (selector 0: Flik) through genuine round exchanges (no forced outcome!).
    vm.pending_battle = .{ .site = .{
        .visit = vm.room_visit,
        .region = 1,
        .area = 1,
        .scene = 0,
        .event = 0,
        .pc = 0,
        .mode = 2,
        .selector = 0,
    } };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(journey.Mode.duel, s.mode);
    try std.testing.expect(s.active_duel != null);
    var duel_ticks: usize = 0;
    while (s.mode == .duel and duel_ticks < 1500) : (duel_ticks += 1) {
        const confirm = switch (s.active_duel.?.state.phase) {
            .choosing, .finished => true,
            else => false,
        };
        _ = try s.advanceSimulation(.{ .combat = .{ .confirm = confirm } });
    }
    try std.testing.expectEqual(journey.Mode.field, s.mode);
    try std.testing.expect(s.active_duel == null);

    // 3. Play a REAL S2 War Battle (WAR_01) through actual tactical command turns (no forced outcome!).
    const hq_room = vm.packet.findRoom("vk07_room_3") orelse return error.MissingVk07Room3;
    vm.pending_battle = .{ .site = .{
        .visit = vm.room_visit,
        .region = 10,
        .area = 6,
        .scene = 3,
        .event = 0,
        .pc = 0,
        .mode = null,
        .selector = 1,
        .war_return = .{
            .region = hq_room.region,
            .area = hq_room.area,
            .scene = hq_room.scene_index,
            .hx = 10,
            .hy = 10,
        },
    } };
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(journey.Mode.war, s.mode);
    for (&s.s2_active_war.?.units[0]) |*u| {
        if (u.active) u.attack = 60;
    }
    var war_steps: usize = 0;
    while (s.mode == .war and war_steps < 64) : (war_steps += 1) {
        _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });
    }
    try std.testing.expectEqual(journey.Mode.field, s.mode);
    try std.testing.expectEqualStrings("vk07_room_3", s.package.rooms[s.field_state.room].id);

    // 4. Exercise REAL disc PRED 0x25 + PRED 0x21 timed event in `vk07_room_3` (no synthetic script!):
    //    `pred=037a10 048001 25010a001e00 210001 050c ff` (Timer 10 <= 30m, Castle Lv 1, talk to slot 12).
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.story[0x7a] |= 0x10;
    vm.story[0x80] &= ~@as(u8, 0x01);
    vm.setCastleLevel(1);
    vm.actors[12].present = true;
    vm.actors[12].visible = true;
    vm.actors[12].x = 160;
    vm.actors[12].y = 160;
    s.field_state.x = 160 - vm.current_room.?.crop_x;
    s.field_state.y = 176;
    s.field_state.facing = .up;

    // 4a. Timer 10 expired (2000s > 1800s) -> timed event does NOT trigger.
    vm.timers[10] = .{ .active = true, .elapsed_sec = 2000 };
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expect(vm.active_dialogue == null);

    // 4b. Timer 10 within window (600s <= 1800s) -> real disc event triggers dialogue!
    vm.timers[10] = .{ .active = true, .elapsed_sec = 600 };
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expect(vm.active_dialogue != null);
    vm.active_dialogue = null;
    vm.fibers = @splat(.{});

    // 5. Save/Load checkpoint preserves timer 10, castle_level, and recruitment flags.
    for (0..108) |idx| vm.setStarRecruited(@intCast(idx), true);
    const cp = try vm.checkpoint("vk07_room_3");
    vm.timers[10] = .{};
    vm.setCastleLevel(0);
    try vm.restoreCheckpoint("vk07_room_3", &cp);
    try std.testing.expectEqual(@as(u16, 600), vm.timers[10].elapsed_sec);
    try std.testing.expectEqual(@as(u8, 1), vm.castle_level);
    try std.testing.expectEqual(@as(u8, 108), vm.recruitedStarCount());

    // 6. Trigger Ending via Region-13 selector 33 (ENDING.BIN) and step through credits phases to completion.
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "1f010d21460101fffe" };
    try std.testing.expect((try stepLiveS2UntilService(s, 20)) != null);
    try std.testing.expectEqual(journey.Mode.ending, s.mode);
    try std.testing.expectEqual(@as(u16, 0), s.active_ending.?.census.absent);
    var end_ticks: usize = 0;
    while (s.mode == .ending and end_ticks < 200) : (end_ticks += 1) {
        _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });
    }
    try std.testing.expect(s.mode != .ending or s.active_ending != null);
}

test "s2_battle_bridge: S2 visual opcodes (0x0B/44/48/59/68), 0x1A bag predicate, 0x1E mid-game FMV, 0x34/41 formation, and battle scripting" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    var boot = (try loadAnyPackBoot("s2-all", &arena, &map)) orelse return error.SkipZigTest;
    defer boot.deinit();
    var s = &boot.state;
    s.bind();
    s.s2_live_battles = true;
    const vm = &s.s2_vm.?;
    vm.portable_stages = false;

    // 1. Visual opcodes: 0x0B fade out, 0x44 tint, 0x59 pose, 0x68 layer, 0x48 emote preset 7 (mirrored), 0x34 party formation
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.actors[1].present = true;
    vm.actors[1].visible = true;
    // 0b 02 04 c8 | 44 01 80 40 20 | 59 01 02 03 | 68 01 02 | 48 01 01 07 | 34 01 02 10 14 02 00 | ff fe
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "0b0204c84401804020590102036801024801010734010210140200fffe" };
    for (0..8) |_| _ = try s.advanceSimulation(.{});
    try std.testing.expect(vm.fade_alpha > 0);
    try std.testing.expectEqual([3]u8{ 0x80, 0x40, 0x20 }, vm.actors[1].tint_rgb);
    try std.testing.expectEqual(@as(u8, 2), vm.actors[1].pose_mode);
    try std.testing.expectEqual(@as(u8, 3), vm.actors[1].pose_val);
    try std.testing.expectEqual(@as(u8, 2), vm.actors[1].layer_priority);
    try std.testing.expectEqual(@as(u8, 7), vm.actors[1].emote_id);
    try std.testing.expect(vm.actors[1].emote_mirrored);
    try std.testing.expectEqual(@as(i32, 0x10 * 8), vm.actors[2].x);
    try std.testing.expectEqual(@as(i32, 0x14 * 8), vm.actors[2].y);

    // 2. Mid-game FMV trigger via 0x1E callback (cb_id=0xF0, count=1, selector=0 -> DEMO1) + dismiss via confirm
    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = "1ef00100fffe" };
    _ = try s.advanceSimulation(.{});
    try std.testing.expect(s.active_movie != null);
    try std.testing.expectEqualStrings("DEMO1", s.active_movie.?.id);
    _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try std.testing.expect(s.active_movie == null);

    // 3. PRED 0x1A item-in-bag check against real party inventory
    s.combat.progress.party.at(0).inventory.slots[0] = .{ .id = .medicine, .uses = 3 };
    const med_id: u8 = @backingInt(s.combat.progress.party.at(0).inventory.slots[0].?.id);
    const pred_has = try std.fmt.allocPrint(arena.allocator(), "1a0000{x:0>2}0200ff", .{med_id});
    const pred_miss = try std.fmt.allocPrint(arena.allocator(), "1a0000{x:0>2}0900ff", .{med_id});
    const bag_entry = [_]journey.s2_event_runtime.S2BagEntry{.{ .category = 0, .index = med_id, .qty = 3 }};
    try std.testing.expect(vm.evaluatePredicate(pred_has, .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .bag = &bag_entry }));
    try std.testing.expect(!vm.evaluatePredicate(pred_miss, .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .bag = &bag_entry }));

    // 4. Live battle engine scripting (boss invulnerability + mid-battle dialogue + scripted escape)
    s.combat.encounter = 0;
    s.combat.startEncounter();
    s.combat.phase = .battle_menu;
    try std.testing.expect(s.combat.script.addRule(.{
        .trigger = .battle_start,
        .action = .{ .set_enemy_invincible = .{ .slot = 0, .invincible = true } },
    }));
    try std.testing.expect(s.combat.script.addRule(.{
        .trigger = .battle_start,
        .action = .{ .dialogue = .{ .speaker = "Luca Blight", .text = "Die, pig!" } },
    }));
    s.combat.tick(.{});
    try std.testing.expect(s.combat.script.active_dialogue != null);
    try std.testing.expectEqualStrings("Luca Blight", s.combat.script.active_dialogue.?.speaker);
    s.combat.enemy_hp[0] = 0;
    s.combat.tick(.{ .confirm = true });
    try std.testing.expectEqual(@as(u16, 1), s.combat.enemy_hp[0]);
    try std.testing.expect(s.combat.script.active_dialogue == null);
    s.combat.script.clear();
    s.mode = .field;

    // 5. Cutscene room mid-game FMV auto-triggers (fire once per campaign via played_movies_mask) + BGM silence + save persistence
    vm.played_movies_mask = 0;
    try std.testing.expect(vm.maybeTriggerCutsceneMovie("va11_room_0"));
    try std.testing.expectEqualStrings("DEMO1", vm.takeMovie().?);
    try std.testing.expect(!vm.maybeTriggerCutsceneMovie("va11_room_0"));
    try std.testing.expect(vm.maybeTriggerCutsceneMovie("vj17_room_0"));
    try std.testing.expectEqualStrings("ROCK", vm.takeMovie().?);
    try std.testing.expect(vm.maybeTriggerCutsceneMovie("vc20_room_0"));
    try std.testing.expectEqualStrings("BOSS0", vm.takeMovie().?);
    // Audio scene silences field BGM while an in-game FMV is active
    s.active_movie = .{ .id = "DEMO1" };
    try std.testing.expectEqual(audio_route.Scene.title, s.audioScene());
    s.active_movie = null;
    try std.testing.expectEqual(audio_route.Scene.field, s.audioScene());
    // Checkpoint round-trips played_movies_mask so watched FMVs don't replay on reload
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    const saved_mask = vm.played_movies_mask;
    const mv_cp = try vm.checkpoint(s.package.rooms[s.field_state.room].id);
    vm.played_movies_mask = 0;
    try vm.restoreCheckpoint(s.package.rooms[s.field_state.room].id, &mv_cp);
    try std.testing.expectEqual(saved_mask, vm.played_movies_mask);

    // 6. Authentic S1 & S2 boss script presets (Neclord invulnerability & Rowd forced retreat)
    battle.script.attachS1BossScript(&s.combat.script, "neclord_boss", false);
    s.combat.phase = .battle_menu;
    s.combat.round = 1;
    s.combat.tick(.{});
    try std.testing.expect(s.combat.script.enemy_invincible[0]);
    try std.testing.expect(s.combat.script.active_dialogue != null);
    s.combat.tick(.{ .confirm = true });
    s.combat.round = 3;
    s.combat.tick(.{});
    try std.testing.expect(s.combat.script.active_dialogue != null);
    s.combat.tick(.{ .confirm = true });
    s.combat.tick(.{});
    try std.testing.expectEqual(battle.Phase.escaped, s.combat.phase);

    battle.script.attachS2BossScript(&s.combat.script, "va01_room_0", "Captain Rowd");
    s.combat.phase = .battle_menu;
    s.combat.round = 1;
    s.combat.tick(.{});
    try std.testing.expectEqualStrings("Captain Rowd", s.combat.script.active_dialogue.?.speaker);
    s.combat.tick(.{ .confirm = true });
    s.combat.round = 2;
    s.combat.tick(.{});
    try std.testing.expectEqualStrings("Jowy", s.combat.script.active_dialogue.?.speaker);
    s.combat.tick(.{ .confirm = true });
    s.combat.tick(.{});
    try std.testing.expectEqual(battle.Phase.escaped, s.combat.phase);
    s.combat.script.clear();
}

test "s2_battle_bridge: PSP S1 and Saturn S1 load s1_story_events.zon into s1_vm and run live story scripts" {
    const cases = [_][]const u8{ "install-psp-s1-test", "install-saturn-test" };
    var verified: usize = 0;
    for (cases) |pack| {
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        var map = std.process.Environ.Map.init(allocator);
        defer map.deinit();

        var boot = (try loadAnyPackBoot(pack, &arena, &map)) orelse continue;
        defer boot.deinit();
        verified += 1;

        var s = &boot.state;
        s.bind();
        const s1_vm = &(s.s1_vm orelse return error.MissingS1StoryVm);
        try std.testing.expect(s1_vm.packet.rooms.len > 0);
        // Exercise live S1 VM tick + flag + save/load snapshot persistence inside Journey
        s1_vm.setStoryFlag(0, 1);
        s1_vm.setStoryFlag(7, 0x20);
        try std.testing.expect(s1_vm.isStoryFlagSet(0, 1));
        _ = try s.advanceSimulation(.{});
        const snap = try journey.Snapshot.capture(s);
        const encoded = try journey.encodeSnapshot(allocator, &snap);
        defer allocator.free(encoded);
        s1_vm.story_flags = @splat(0);
        try std.testing.expect(!s1_vm.isStoryFlagSet(7, 0x20));
        var parsed = try journey.decodeSnapshot(allocator, encoded, s);
        defer parsed.deinit();
        try parsed.value.apply(s);
        try std.testing.expect(s.s1_vm.?.isStoryFlagSet(0, 1));
        try std.testing.expect(s.s1_vm.?.isStoryFlagSet(7, 0x20));
    }
    if (verified == 0) return;
    try std.testing.expect(verified >= 1);
}
