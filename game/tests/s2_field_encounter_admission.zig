//! Resume genuine compiled fibers at known instruction boundaries. This checks
//! field→source ownership, not story traversal, combat or original title timing.
const std = @import("std");
const battle = @import("battle");
const journey = @import("journey");
const runtime = @import("s2_event_runtime");
const host = @import("journey_boot");
const content = @import("journey_content");
const battle_flow = @import("journey_battle");
const a = std.testing.allocator;
const io = std.testing.io;

fn load(arena: *std.heap.ArenaAllocator, key: []const u8, path_map: *std.process.Environ.Map) !host.Boot {
    const path = std.testing.environ.getAlloc(arena.allocator(), key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    const p = try arena.allocator().dupeSentinel(u8, path, 0);
    const init: std.process.Init = .{ .minimal = .{ .environ = std.testing.environ, .args = std.mem.zeroes(std.process.Args) }, .arena = arena, .gpa = a, .io = io, .environ_map = path_map, .preopens = .empty };
    var diagnostic: content.Diagnostic = .{};
    return host.load(init, &.{ "suikoden-journey", p }, false, &diagnostic);
}
fn at(boot: *host.Boot, id: []const u8, event: u16, pc: usize, control: ?[]const u8) !*journey.State {
    boot.state = try boot.newState();
    const s = &boot.state;
    s.bind();
    const index = s.package.roomIndex(id) orelse return error.MissingOriginalRoom;
    s.field_state.enterRoom(index, .{ .x = 32, .y = 32 });
    try s.initializeRoomVisit();
    const vm = &s.s2_vm.?;
    vm.enterRoom(id);
    const room = vm.current_room orelse return error.MissingOriginalScene;
    if (event >= room.events.len) return error.MissingOriginalEvent;
    vm.fibers = @splat(.{});
    vm.active_dialogue = null;
    vm.active_choice = null;
    vm.pending_warp = null;
    vm.pending_bgm = null;
    vm.fibers[0] = .{ .active = true, .event_index = event, .pc = pc, .trigger_mask = 1, .script_hex = control orelse room.events[event].script_hex };
    _ = try s.advanceSimulation(.{});
    const site = (vm.pending_battle orelse return error.MissingOriginalBattleRequest).site;
    try std.testing.expectEqual(room.region, site.region);
    try std.testing.expectEqual(room.area, site.area);
    try std.testing.expectEqual(room.scene_index, site.scene);
    try std.testing.expectEqual(event, site.event);
    try std.testing.expectEqual(pc, site.pc);
    return s;
}
fn unchanged(s: *journey.State, pc: usize) !void {
    const vm = &s.s2_vm.?;
    try std.testing.expect(s.mode == .field and s.checkpoint == null and vm.fibers[0].active);
    try std.testing.expectEqual(pc, vm.fibers[0].pc);
    try std.testing.expectError(error.GameBusy, journey.Snapshot.capture(s.*));
}
fn draw(s: *journey.State, stream: *battle.systems.Draws) !void {
    const vm = &s.s2_vm.?;
    _ = try s.advanceSimulation(.{ .s2_formation_draw = .{ .vm = vm, .site = vm.pending_battle.?.site, .cursor = stream } });
}

test "field formation admission: original VA01 and VI03 hold at A53 rather than playing a trial" {
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(a);
    defer map.deinit();
    var boot = try load(&arena, "SUIKODEN_TEST_S2_FIELD_FORMATIONS", &map);
    defer boot.deinit();
    const Case = struct { room: []const u8, event: u16, pc: usize, selector: u8, descriptor: u32, formation: u32 };
    for ([_]Case{
        .{ .room = "va01_room_0", .event = 37, .pc = 621, .selector = 2, .descriptor = 0x35bb0, .formation = 0x35e10 },
        .{ .room = "vi03_room_0", .event = 8, .pc = 14, .selector = 1, .descriptor = 0x219dc, .formation = 0x21c40 },
    }) |site| {
        const s = try at(&boot, site.room, site.event, site.pc, null);
        const vm = &s.s2_vm.?;
        const pending = &vm.pending_battle.?;
        try std.testing.expectEqual(@as(?u8, 1), pending.site.mode);
        try std.testing.expectEqual(site.selector, pending.site.selector);
        const descriptor = pending.result.needs_native_draw;
        try std.testing.expectEqual(site.descriptor, descriptor);
        const pc = site.pc + 3;
        try unchanged(s, pc);
        const generic_random = s.combat.random;
        const story = vm.story;
        _ = try s.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
        try unchanged(s, pc);
        vm.enterRoom(site.room);
        try std.testing.expectEqual(pending.site.visit, vm.room_visit);
        var stream: battle.systems.Draws = .{ .bios_state = 7 };
        var wrong = pending.site;
        wrong.visit +%= 1;
        try std.testing.expectError(error.StaleS2BattleDraw, s.advanceSimulation(.{ .s2_formation_draw = .{ .vm = vm, .site = wrong, .cursor = &stream } }));
        try std.testing.expectEqual(@as(usize, 0), stream.cursor);
        var tape: battle.systems.Draws = .{ .values = &.{100} };
        try std.testing.expectError(error.UnboundS2NativeRandom, draw(s, &tape));
        try std.testing.expectEqual(@as(usize, 0), tape.cursor);
        try draw(s, &stream);
        const chosen = pending.result.selected_source;
        try std.testing.expectEqual(@as(u8, 1), chosen.ordinal);
        try std.testing.expectEqual(descriptor, chosen.descriptor);
        try std.testing.expectEqual(site.formation, chosen.formation.?);
        try std.testing.expectEqual(@as(usize, 1), stream.cursor);
        try std.testing.expectEqual(@as(?u32, 0xcc6c5534), stream.bios_state);
        const once = stream;
        try draw(s, &stream);
        try std.testing.expect(std.meta.eql(once, stream));
        try std.testing.expect(std.meta.eql(generic_random, s.combat.random) and std.meta.eql(story, vm.story));
        try unchanged(s, pc);
    }
    // VJ18/5's real A53 01 F0 stages a separate callback, not ordinary 240.
    const special = try at(&boot, "vj18_room_5", 3, 15, null);
    try std.testing.expect(special.s2_vm.?.pending_battle.?.result == .other_route);
    var cursor: battle.systems.Draws = .{ .bios_state = 7 };
    try draw(special, &cursor);
    try std.testing.expectEqual(@as(usize, 0), cursor.cursor);
    try unchanged(special, 18);
}
test "field formation admission: partial bank does not reroll a diagnostic or invent a normal fight" {
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(a);
    defer map.deinit();
    var boot = try load(&arena, "SUIKODEN_TEST_S2_FIELD_FORMATIONS", &map);
    defer boot.deinit();
    // VC02's actual original selector has six weights; this explicit VM probe,
    // not an invented VC02 story encounter, asks it for known held weight 4.
    const s = try at(&boot, "vc02_room_1", 0, 0, "530101092701fffe");
    const p = &s.s2_vm.?.pending_battle.?;
    try std.testing.expect(p.result == .incomplete_selector);
    var cursor: battle.systems.Draws = .{ .bios_state = 1 };
    try draw(s, &cursor);
    const held = p.result.held_ordinal;
    try std.testing.expectEqual(@as(u8, 4), held.ordinal);
    try std.testing.expectEqual(@as(?u32, 0x37f60), held.formation);
    const once = cursor;
    const story = s.s2_vm.?.story;
    try draw(s, &cursor);
    _ = try s.advanceSimulation(.{});
    try unchanged(s, 3);
    try std.testing.expect(std.meta.eql(once, cursor) and std.meta.eql(story, s.s2_vm.?.story));
}
test "field formation admission: same-address restore invalidates the old field visit; war never aliases A53" {
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(a);
    defer map.deinit();
    var boot = try load(&arena, "SUIKODEN_TEST_S2_FIELD_FORMATIONS", &map);
    defer boot.deinit();
    const s = try at(&boot, "va01_room_0", 37, 621, null);
    const vm = &s.s2_vm.?;
    const old = vm.pending_battle.?.site;
    // Start from a genuinely settleable Visit on the same State address:
    // no fibers or room trigger in this control, not a fabricated checkpoint
    // captured mid-battle. The original room metadata/actors still bind.
    var quiet = vm.current_room.?.*;
    quiet.events = &.{};
    var packet = vm.packet.*;
    packet.rooms = (&quiet)[0..1];
    const original = vm.packet;
    // A distinct fresh instance can supply a valid settled same-room save;
    // it does not supply, modify or settle this battle's pending selection.
    var origin = runtime.State.init(&packet);
    origin.enterRoom(quiet.room_id);
    const saved = try origin.checkpoint(quiet.room_id);
    try std.testing.expect(vm.packet == original);
    try vm.restoreCheckpoint(quiet.room_id, &saved);
    try std.testing.expectEqual(old.visit + 1, vm.room_visit);
    const source = vm.current_room.?.events[37].script_hex;
    vm.fibers[0] = .{ .active = true, .event_index = 37, .pc = 621, .trigger_mask = 1, .script_hex = source };
    _ = try s.advanceSimulation(.{});
    const again = vm.pending_battle.?.site;
    try std.testing.expectEqual(old.pc, again.pc);
    try std.testing.expectEqual(old.event, again.event);
    var stream: battle.systems.Draws = .{ .bios_state = 7 };
    try std.testing.expectError(error.StaleS2BattleDraw, s.advanceSimulation(.{ .s2_formation_draw = .{ .vm = vm, .site = old, .cursor = &stream } }));
    try std.testing.expectEqual(@as(usize, 0), stream.cursor);
    try unchanged(s, 624);
    // This controlled probe retains the complete original A2A operand shape,
    // including a selector that also exists as an ordinary numbered fight.
    const sw = try at(&boot, "va01_room_0", 0, 0, "2a010101005145fffe");
    const war = sw.s2_vm.?.pending_battle.?;
    try std.testing.expect(war.result == .other_route and war.site.mode == null);
    const ret = war.site.war_return.?;
    try std.testing.expectEqual([5]u8{ 1, 1, 0, 0x51, 0x45 }, [5]u8{ ret.region, ret.area, ret.scene, ret.hx, ret.hy });
    try draw(sw, &stream);
    try std.testing.expectEqual(@as(usize, 0), stream.cursor);
    try unchanged(sw, 7);
}
test "field formation admission: previous S2 trial without catalog remains held in its source room" {
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(a);
    defer map.deinit();
    var boot = try load(&arena, "SUIKODEN_TEST_S2_LEGACY_BATTLE", &map);
    defer boot.deinit();
    const s = try at(&boot, "va01_room_0", 37, 621, null);
    try std.testing.expect(s.combat.content.encounters.len > 0 and s.s2_vm.?.pending_battle.?.result == .missing_catalog);
    var stream: battle.systems.Draws = .{ .bios_state = 3 };
    try draw(s, &stream);
    try std.testing.expectEqual(@as(usize, 0), stream.cursor);
    try unchanged(s, 624);
}
test "field formation admission: canonical S1 uses its existing battle entry" {
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(a);
    defer map.deinit();
    var boot = try load(&arena, "SUIKODEN_TEST_S1_BATTLE_CONTROL", &map);
    defer boot.deinit();
    const s = &boot.state;
    s.bind();
    try std.testing.expect(!s.data.isSuikoden2() and s.s2_vm == null);
    try battle_flow.beginCombat(s, 0);
    try std.testing.expect(s.mode == .battle and s.checkpoint != null);
}
