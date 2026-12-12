//! End-to-end headless verification of playable Suikoden II Event VM battles
//! (`s2_battle_bridge`) against a compiled US Suikoden II opening campaign.
//! Skips cleanly if `kit/work/scratch/s2-opening` has not been exported yet.
const std = @import("std");
const battle = @import("battle");
const content = @import("journey_content");
const host = @import("journey_boot");
const journey = @import("journey");

const allocator = std.testing.allocator;
const io = std.testing.io;

fn loadOpeningBoot(arena: *std.heap.ArenaAllocator, map: *std.process.Environ.Map) !?host.Boot {
    const rel_pack = "../kit/work/scratch/s2-opening";
    var dir = std.Io.Dir.cwd().openDir(io, rel_pack, .{}) catch return null;
    dir.close(io);

    const p = try arena.allocator().dupeSentinel(u8, rel_pack, 0);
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
    // Boost hero attack so headless victory finishes quickly without timeout.
    s.combat.characterMut(0).stats.attack = 200;

    // Drive through entering -> battle_menu -> Attack -> victory -> field return.
    var ticks: usize = 0;
    while (s.mode == .battle and ticks < 4000) : (ticks += 1) {
        const confirm = switch (s.combat.phase) {
            .battle_menu, .command, .target, .confirm_round, .victory => true,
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

    var s = boot.state;
    defer s.releaseRestoredSave();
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
    try std.testing.expectEqual(expected_max_hp, s.active_duel.?.state.fighters[1].maximum_hp);

    s.active_duel.?.state.fighters[0].maximum_hp = 9999;
    s.active_duel.?.state.fighters[0].hp = 9999;
    s.active_duel.?.state.fighters[0].attack = 9999;

    var ticks: usize = 0;
    while (s.mode == .duel and ticks < 1000) : (ticks += 1) {
        const confirm = switch (s.active_duel.?.state.phase) {
            .choosing, .finished => true,
            else => false,
        };
        _ = try s.advanceSimulation(.{ .combat = .{ .confirm = confirm } });
    }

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

    var s = boot.state;
    defer s.releaseRestoredSave();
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
        .selector = 0,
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
    try std.testing.expect(s.active_war != null);

    var engine = &s.active_war.?.session.engine;
    engine.phase = .result;
    engine.result = .{
        .outcome = .side0_victory,
        .casualties = .{ 0, 0 },
        .rng = engine.rng,
        .attempt_id = 1,
        .receipt = 1,
        .consequence_count = 0,
        .consequences = undefined,
    };

    _ = try s.advanceSimulation(.{ .combat = .{ .confirm = true } });

    try std.testing.expectEqual(journey.Mode.field, s.mode);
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
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(allocator);
    defer map.deinit();

    const psp_pack = for ([_][]const u8{
        "../kit/work/scratch/psp-s2-journey",
        "../../../scratch/psp-s2-journey",
    }) |candidate| {
        if (std.Io.Dir.cwd().openDir(io, candidate, .{})) |d| {
            var dir = d;
            dir.close(io);
            break candidate;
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
        error.DiscSourceMismatch => return error.SkipZigTest,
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
