//! Unit tests for the Suikoden II Event VM and predicate runtime.
const std = @import("std");
const field = @import("field");
const rt = @import("../s2_event_runtime.zig");
const names = @import("s2_actor_names");
const pose = @import("../s2_actor_effect_pose.zig");
const program = rt.program;
const paths = program.actor_paths;
const schema_id = rt.schema_id;
const max_bytes = rt.max_bytes;
const AreaEntry = rt.AreaEntry;
const ActorInit = rt.ActorInit;
const EventEntry = rt.EventEntry;
const RoomEvents = rt.RoomEvents;
const Packet = rt.Packet;
const load = rt.load;
const CameraScroll = rt.CameraScroll;
const followScroll = rt.followScroll;
const FieldView = rt.FieldView;
const ScratchStage = rt.ScratchStage;
const ServiceKind = rt.ServiceKind;
const Fiber = rt.Fiber;
const TickInput = rt.TickInput;
const Checkpoint = rt.Checkpoint;
const State = rt.State;

test "rest or an alternate native VARIA writer expires numerical custody independently of slots" {
    const packet = Packet{ .schema = schema_id, .rooms = &.{.{
        .room_id = "r",
        .area_id = "A",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .encounter_gate = 0,
        .actors = &.{},
        .events = &.{},
    }} };
    var vm = State.init(&packet);
    vm.enterRoom("r");
    vm.party_origin_slots = .{ 1, 0, 0, 0, 0, 0, 0, 0 };
    vm.cold_unformed_varia = true;
    vm.fibers[0] = .{ .active = true, .trigger_mask = 1, .script_hex = "42fffe" };
    _ = vm.execOpcode(&packet.rooms[0], 0, .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down });
    try std.testing.expect(!vm.cold_unformed_varia and vm.party_origin_slots != null and vm.party_origin_slots.?[0] == 1);
    // A74 reads a reference CID and can raise another through 80073E24.
    // The unimplemented handler cannot keep an unformed source loan alive.
    const relative = Fiber{ .script_hex = "7450010001fffe" };
    try std.testing.expect(!vm.quietUnformedVaria(&relative, 0x74, 0));
}

test "S2 Event VM executes real VA01 tent doorway warp, story flags, actor placement, and dialogue" {
    const packet = Packet{
        .schema = schema_id,
        .rooms = &.{
            .{
                .room_id = "va01_room_0",
                .area_id = "VA01",
                .region = 0,
                .area = 0,
                .scene_index = 0,
                .dialogues = &.{ "Good morning, Riou.", "Surprise attack!" },
                .actors = &.{.{
                    .slot = 8,
                    .char_id = 80,
                    .name = "Jowy",
                    .x = 128,
                    .y = 128,
                    .visible = false,
                }},
                .events = &.{
                    // trig=0x02 room-init: fast-mode ON, place slot 8 at (47,85), show slot 8, fast-mode OFF!
                    .{ .trigger_mask = 0x02, .predicate_hex = "00ff", .script_hex = "2e02082f5500082ffffe" },
                    // trig=0x01 real VA01 Scene 0 ev[12]: step into lower-left tent doorway (hx=44, hy=82..83, facing UP) -> warp to room 1 (19, 29)!
                    .{ .trigger_mask = 0x01, .predicate_hex = "012c2c0252530901ff", .script_hex = "0900010c01131dfffe" },
                    // trig=0x01 talk to actor slot 8 -> actor 8 speaks dialogue 0x0001!
                    .{ .trigger_mask = 0x01, .predicate_hex = "0508ff", .script_hex = "18080001fffe" },
                },
            },
            .{
                .room_id = "va01_room_1",
                .area_id = "VA01",
                .region = 0,
                .area = 0,
                .scene_index = 1,
                .crop_x = 0,
                .crop_w = 320,
                .dialogues = &.{},
                .actors = &.{},
                .events = &.{},
            },
        },
    };
    try packet.validate();

    var vm = State.init(&packet);
    vm.enterRoom("va01_room_0");
    // Room-init script automatically placed and showed Jowy (slot 8) at (47*8=376, 85*8=680)!
    try std.testing.expect(vm.actors[8].visible);
    try std.testing.expectEqual(@as(i32, 376), vm.actors[8].x);
    try std.testing.expectEqual(@as(i32, 680), vm.actors[8].y);

    // Talk to Jowy from (360, 680) facing right -> opens dialogue 1!
    vm.tick(.{ .hero_x = 360, .hero_y = 680, .hero_facing = .right, .action = true, .scene_ticks = 1 });
    try std.testing.expect(vm.active_dialogue != null);
    try std.testing.expectEqualStrings("Jowy", vm.active_dialogue.?.speaker);
    try std.testing.expectEqualStrings("Surprise attack!", vm.active_dialogue.?.text);
    // Confirm twice (reveal complete -> close).
    vm.tick(.{ .hero_x = 360, .hero_y = 680, .hero_facing = .right, .action = true, .scene_ticks = 2 });
    vm.tick(.{ .hero_x = 360, .hero_y = 680, .hero_facing = .right, .action = true, .scene_ticks = 3 });
    try std.testing.expect(vm.active_dialogue == null);

    // Step into tent doorway (hx=44 -> 352, hy=83 -> 664, facing UP):
    // Tick 10 executes `0x09 00 01` (sets story[0] |= 1); Tick 11 executes `0x0C 01 13 1D` (warps to va01_room_1).
    vm.tick(.{ .hero_x = 352, .hero_y = 664, .hero_facing = .up, .scene_ticks = 10 });
    try std.testing.expectEqual(@as(u8, 1), vm.story[0]);
    try std.testing.expect(vm.takeWarp() == null);
    vm.tick(.{ .hero_x = 352, .hero_y = 664, .hero_facing = .up, .scene_ticks = 11 });
    const warp = vm.takeWarp().?;
    try std.testing.expectEqualStrings("va01_room_1", warp.room_id);
    try std.testing.expectEqual(@as(i32, 152), warp.x);
    try std.testing.expectEqual(@as(i32, 232), warp.y);
}

test "S2 Event VM queues typed host hooks for battle, party removal, inn service, and BGM" {
    const packet = Packet{
        .schema = schema_id,
        .rooms = &.{.{
            .room_id = "va01_room_0",
            .area_id = "VA01",
            .region = 0,
            .area = 0,
            .scene_index = 0,
            .actors = &.{},
            .events = &.{
                // fast_mode ON -> BGM 0x05 -> remove active char 80 (0x50) -> inn rest (0x42) -> battle 0x03 (0x53 01 03)
                .{ .trigger_mask = 0x01, .predicate_hex = "00ff", .script_hex = "2e6500053e005042530103fffe" },
            },
        }},
    };
    try packet.validate();

    var vm = State.init(&packet);
    vm.enterRoom("va01_room_0");

    // Tick 1 executes fast_mode, BGM 5, then yields at the existing member removal.
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1, .party_slots = .{ 1, 80, 0, 0, 0, 0, 0, 0 } });
    try std.testing.expectEqual(@as(?u16, 5), vm.takeBgm());
    const remove = vm.pending_party_change.?;
    try std.testing.expectEqual(@as(u8, 80), remove.operation.leave);
    vm.finishPartyRemoval(remove.before, .{ 1, 0, 0, 0, 0, 0, 0, 0 });
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 2 });
    const svc = vm.takeService().?;
    try std.testing.expectEqual(ServiceKind.inn, svc.kind);
    try std.testing.expect(vm.pending_battle == null);

    // Tick 2 resumes after service cleared and yields at scripted battle 3 (0x53 01 03).
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 2 });
    try std.testing.expectEqual(@as(u8, 3), vm.pending_battle.?.site.selector);
    try std.testing.expect(vm.pending_battle.?.site.ordinary());
}

test "program argument staging belongs to the current fiber script; older packets, callback and checkpoint do not invent a consumer" {
    const t = std.testing;
    // Real operand grammar; deliberately constructed a zero halfword after
    // four bytes to distinguish physical suffix retention from zero-filling.
    const script = "2e7004017000ff86010009aa01460000fffe";
    const packet = Packet{ .schema = schema_id, .rooms = &.{.{
        .room_id = "room",
        .area_id = "area",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .actors = &.{},
        .events = &.{.{ .trigger_mask = 2, .predicate_hex = "00ff", .script_hex = script }},
    }}, .program_writes = &.{
        .{ .room_id = "room", .event = 0, .pc = 1, .encoding = .bytes, .values_hex = "017000ff" },
        .{ .room_id = "room", .event = 0, .pc = 7, .encoding = .halfwords, .values_hex = "00" },
    } };
    try program.verify(t.allocator, packet.rooms, packet.program_writes.?);
    var vm = State.init(&packet);
    vm.bindRoom("room");
    const safe = try vm.checkpoint("room");
    vm.enterRoom("room");
    try t.expectEqual([5]?u8{ 0, 0, 0, 0xff, null }, vm.program_args[0..5].*);
    try t.expect(vm.story[0xaa] == 1 and vm.fibers[0].pc == 13 and vm.program_hold == .unbound_callback);
    try t.expect(vm.pending_party_change == null and vm.pending_service == null and vm.hasActiveModal());
    const before = vm.room_visit;
    vm.enterRoom("other");
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .action = true });
    try t.expect(vm.room_visit == before and vm.fibers[0].pc == 13);
    try t.expectError(error.GameBusy, vm.checkpoint("room"));
    try vm.restoreCheckpoint("room", &safe);
    try t.expect(vm.room_visit > before and vm.program_hold == null and vm.story[0xaa] == 0);
    try t.expectEqual(program.unknown, vm.program_args);
    vm.program_args[2] = 17; // even if no job is currently pumping
    try t.expectError(error.GameBusy, vm.checkpoint("room"));
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down });
    try t.expectEqual(program.unknown, vm.program_args); // unknown, not a zero write
    _ = try vm.checkpoint("room");

    const input = TickInput{ .hero_x = 0, .hero_y = 0, .hero_facing = .down };
    vm.fibers[0] = .{ .active = true, .event_index = 0, .pc = 1, .script_hex = "007004017000ff86010009aa01460000fffe" };
    try t.expect(!vm.execOpcode(&packet.rooms[0], 0, input));
    try t.expect(vm.program_hold == .unbound_write and vm.fibers[0].pc == 1);
    try t.expectEqual(program.unknown, vm.program_args);
    var old = packet;
    old.program_writes = null;
    var legacy = State.init(&old);
    legacy.enterRoom("room");
    try t.expect(legacy.program_hold == .unbound_write and legacy.fibers[0].pc == 1 and legacy.story[0xaa] == 0);
    try t.expectEqual(program.unknown, legacy.program_args);
    try t.expectError(error.GameBusy, legacy.checkpoint("room"));
}

test "real VA01 and VD16 event writes at their actual PCs stop at the following A46 without consuming it" {
    const t = std.testing;
    const path = t.environ.getAlloc(t.allocator, "SUIKODEN_TEST_S2_PROGRAM_SCOPE") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer t.allocator.free(path);
    var dir = try std.Io.Dir.cwd().openDir(t.io, path, .{});
    defer dir.close(t.io);
    const raw = try dir.readFileAlloc(t.io, "s2_events.zon", t.allocator, .limited(max_bytes));
    defer t.allocator.free(raw);
    const pack = try load(t.allocator, raw);
    defer pack.deinit();
    const Case = struct { room: []const u8, event: u16, pc: usize, after: usize, dest: []const u8 };
    for ([_]Case{
        .{ .room = "va01_room_1", .event = 14, .pc = 0, .after = 6, .dest = &.{ 1, 1, 80, 1 } },
        .{ .room = "vd16_room_0", .event = 42, .pc = 12, .after = 15, .dest = &.{ 3, 0 } },
    }) |c| {
        // Observe the individual dispatch boundary, not campaign reachability.
        var vm = State.init(&pack.value);
        vm.bindRoom(c.room);
        const room = vm.current_room.?;
        const ev = room.events[c.event];
        vm.fibers[0] = .{ .active = true, .event_index = c.event, .trigger_mask = ev.trigger_mask, .script_hex = ev.script_hex, .pc = c.pc };
        const input = TickInput{ .hero_x = 0, .hero_y = 0, .hero_facing = .down };
        try t.expect(vm.execOpcode(room, 0, input));
        var expected = program.unknown;
        for (c.dest, 0..) |n, i| expected[i] = n;
        try t.expectEqual(expected, vm.program_args);
        try t.expectEqual(c.after, vm.fibers[0].pc);
        try t.expectEqual(@as(?u8, 0x46), vm.fibers[0].peekByte(c.after));
        try t.expect(!vm.execOpcode(room, 0, input));
        try t.expect(vm.program_hold == .unbound_callback and vm.fibers[0].pc == c.after);
        vm.tick(input);
        try t.expectEqual(expected, vm.program_args);
        try t.expect(vm.pending_party_change == null and vm.pending_service == null and vm.character_status == null);
        try t.expectEqual(@as([128]u8, @splat(0)), vm.recruit_flags);
        try t.expectError(error.GameBusy, vm.checkpoint(c.room));
    }
}

test "A1C independent fibers use native last-writer order and retain the shared manual scroll" {
    const ps = program.pan;
    const e = [_]EventEntry{
        .{ .trigger_mask = 0x80, .predicate_hex = "1d0001ff", .script_hex = "1c000107640001fffe" },
        .{ .trigger_mask = 0x80, .predicate_hex = "1d0002ff", .script_hex = "1c030106640002fffe" },
        .{ .trigger_mask = 0x80, .predicate_hex = "1d0101ff", .script_hex = "2d640101fffe" },
    };
    const rows = [_]ps.Site{
        ps.lower("r", 0, &.{ 0x1c, 0, 1, 7 }, 0, .{ .exact = 3 }, .ordinary).?,
        ps.lower("r", 1, &.{ 0x1c, 3, 1, 6 }, 0, .{ .exact = 3 }, .ordinary).?,
    };
    const packet = Packet{ .schema = schema_id, .camera_pans = &rows, .rooms = &.{.{ .room_id = "r", .area_id = "A", .region = 0, .area = 0, .scene_index = 0, .actors = &.{}, .events = &e }} };
    const view = FieldView{ .room_id = "r", .scroll = .{ .x = 10, .y = 20 } };
    const other = FieldView{ .room_id = "r", .scroll = .{ .x = 31, .y = 45 } };
    const input = TickInput{ .hero_x = 191, .hero_y = 181, .hero_facing = .down, .entry_view = other };
    var vm = State.init(&packet);
    vm.enterRoomAt("r", .{ .hero_x = 170, .hero_y = 156, .hero_facing = .down, .entry_view = view });
    vm.temp_flags[0] = 3;
    vm.tick(input); // no new hero sample before the pumps, no draw on issue
    try std.testing.expectEqual(view.scroll, vm.cameraScroll().?);
    try std.testing.expect(vm.fibers[0].camera_pan.?.remaining == 1 and vm.fibers[1].camera_pan.?.remaining == 2);
    vm.afterFieldFollow(vm.room_visit, other); // lock prevents same-frame follow
    vm.tick(input);
    try std.testing.expect(vm.fibers[0].camera_pan == null and vm.fibers[1].camera_pan.?.remaining == 1);
    try std.testing.expectEqual(CameraScroll{ .x = 14, .y = 20 }, vm.cameraScroll().?);
    vm.tick(input);
    try std.testing.expectEqual(CameraScroll{ .x = 18, .y = 20 }, vm.cameraScroll().?);
    vm.tick(input);
    try std.testing.expectEqual(@as(u8, 0), vm.temp_flags[0]);
    try std.testing.expectError(error.GameBusy, vm.checkpoint("r"));
    vm.temp_flags[1] = 1;
    vm.tick(input); // A2D alone changes only the mask
    try std.testing.expect(vm.camera.mode == .follow);
    vm.afterFieldFollow(vm.room_visit + 1, other);
    try std.testing.expectEqual(CameraScroll{ .x = 18, .y = 20 }, vm.camera.position.?);
    vm.afterFieldFollow(vm.room_visit, other);
    try std.testing.expect(vm.cameraScroll() == null);
    vm.tick(input);
    const saved = try vm.checkpoint("r");
    try std.testing.expectEqual(other.scroll, saved.camera_follow.?);
    try saved.validateFollow(960, 960, 191, 181);
    try std.testing.expectError(error.InvalidSave, saved.validateFollow(960, 960, 190, 181));
    try vm.restoreCheckpoint("r", &saved);
    try std.testing.expect(vm.camera.mode == .follow and std.meta.eql(vm.camera.position.?, other.scroll));
    var old = saved;
    old.camera_follow = null;
    try vm.restoreCheckpoint("r", &old);
    vm.afterFieldFollow(vm.room_visit, other);
    vm.temp_flags[0] = 1;
    vm.tick(input);
    try std.testing.expect(vm.fibers[0].active and vm.fibers[0].pc == 0 and vm.fibers[0].camera_block == .origin and vm.cameraScroll() == null);
    try std.testing.expectError(error.GameBusy, vm.checkpoint("r"));
}

test "A1C never borrows missing or different-room view, or an unresolved camera writer" {
    const ev = EventEntry{ .trigger_mask = 1, .predicate_hex = "ff", .script_hex = "1c030107090001fffe" };
    const site = program.pan.lower("r", 0, &.{ 0x1c, 3, 1, 7 }, 0, .{ .exact = 3 }, .ordinary).?;
    const r = RoomEvents{ .room_id = "r", .area_id = "A", .region = 0, .area = 0, .scene_index = 0, .actors = &.{}, .events = &.{ev} };
    const packet = Packet{ .schema = schema_id, .rooms = &.{r}, .camera_pans = &.{site} };
    const foreign = FieldView{ .room_id = "another", .scroll = .{ .x = 15, .y = 34 } };
    const input = TickInput{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .entry_view = foreign };
    var unknown = State.init(&packet);
    unknown.enterRoomAt("r", input);
    unknown.tick(input);
    try std.testing.expect(unknown.fibers[0].pc == 0 and unknown.fibers[0].camera_block == .origin and unknown.cameraScroll() == null and unknown.story[0] == 0);
    const valid = FieldView{ .room_id = "r", .scroll = .{ .x = 15, .y = 34 } };
    unknown.afterFieldFollow(unknown.room_visit, valid);
    unknown.tick(input);
    try std.testing.expect(unknown.fibers[0].pc == 0 and unknown.fibers[0].camera_pan == null and unknown.story[0] == 0);

    var missing = packet;
    missing.camera_pans = &.{};
    var vm = State.init(&missing);
    vm.enterRoomAt("r", .{ .hero_x = 175, .hero_y = 170, .hero_facing = .down, .entry_view = valid });
    vm.tick(input);
    try std.testing.expect(vm.fibers[0].camera_block == .source and vm.cameraScroll() == null);

    // A genuine unhandled diagonal/recenter fiber must invalidate the
    // prior; its still-unobserved original tail may outlive another A2D.
    for ([_][]const u8{ "4c020d000d04fffe", "1d04fffe" }) |unhandled| {
        const foreign_writer = EventEntry{ .trigger_mask = 2, .predicate_hex = "ff", .script_hex = unhandled };
        var wr = r;
        wr.events = &.{ ev, foreign_writer };
        var w = packet;
        w.rooms = &.{wr};
        var active = State.init(&w);
        active.enterRoomAt("r", .{ .hero_x = 175, .hero_y = 170, .hero_facing = .down, .entry_view = valid });
        active.afterFieldFollow(active.room_visit, valid);
        active.tick(input);
        try std.testing.expect(active.camera.unbound_writer and active.fibers[0].camera_block == .origin and active.story[0] == 0);
    }
    try std.testing.expectEqual(CameraScroll{ .x = 0, .y = 0 }, followScroll(256, 160, 30, 60));
    try std.testing.expectEqual(CameraScroll{ .x = -64, .y = -80 }, followScroll(256, 160, 200, 150));
}

test "native A31 waits for independently owned first-PC departure and one further poll" {
    const t = std.testing;
    const site = program.actor_paths.Site{ .room_id = "r", .event = 0, .pc = 0, .slot = null, .body = .{
        .fork = .{ .join_pc = 7, .children = &.{.{ .start_pc = 2, .end_pc = 7 }} },
    } };
    const script = "3101490208fffe32fffe";
    const packet = Packet{ .schema = schema_id, .actor_paths = &.{site}, .rooms = &.{.{
        .room_id = "r",
        .area_id = "VA01",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .actors = &.{},
        .events = &.{.{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = script }},
    }} };
    var vm = State.init(&packet);
    vm.bindRoom("r");
    const room = vm.current_room.?;
    const root = &packet.actor_paths.?[0];
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = script, .fast_mode = true };
    try t.expectError(error.UnboundS2ActorFork, vm.stepNativeFork(room, 0, root));
    try t.expect(vm.fibers[0].fork == null and !vm.fibers[1].active);
    vm.fibers[0].fast_mode = false;
    try t.expect(!try vm.stepNativeFork(room, 0, root));
    try t.expect(vm.fibers[1].event_index == 0xffff and vm.fibers[1].child_of == 0 and vm.fibers[1].trigger_mask == 0x80);
    const input = TickInput{ .hero_x = 0, .hero_y = 0, .hero_facing = .down };
    for (0..2) |_| {
        vm.pumpFibers(0x80, input);
        try t.expect(vm.fibers[1].pc == 2 and !try vm.stepNativeFork(room, 0, root));
    }
    vm.fibers[1].pc = 4; // unobserved edit cannot impersonate native progress
    try t.expectError(error.UnboundS2ForkChild, vm.stepNativeFork(room, 0, root));
    vm.fibers[1].pc = 2;
    vm.pumpFibers(0x80, input); // literal countdown retires, child still active
    try t.expect(vm.fibers[1].active and vm.fibers[1].pc == 4);
    try t.expect(!try vm.stepNativeFork(room, 0, root));
    try t.expect(try vm.stepNativeFork(room, 0, root));
    try t.expect(vm.fibers[0].pc == 8 and vm.fibers[0].fork == null and vm.fibers[1].active);
    vm.pumpFibers(0x80, input);
    try t.expect(!vm.fibers[1].active and vm.fibers[1].pc == 7);
}

test "native child cannot turn its first unsupported descriptor action into parent acknowledgement" {
    const t = std.testing;
    const site = program.actor_paths.Site{ .room_id = "r", .event = 0, .pc = 0, .slot = null, .body = .{
        .fork = .{ .join_pc = 7, .children = &.{.{ .start_pc = 2, .end_pc = 7 }} },
    } };
    const script = "3101460200fffe32fffe";
    const packet = Packet{ .schema = schema_id, .actor_paths = &.{site}, .rooms = &.{.{
        .room_id = "r",
        .area_id = "VA01",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .actors = &.{},
        .events = &.{.{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = script }},
    }} };
    var vm = State.init(&packet);
    vm.bindRoom("r");
    const room = vm.current_room.?;
    const root = &packet.actor_paths.?[0];
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = script };
    try t.expect(!try vm.stepNativeFork(room, 0, root));
    vm.pumpFibers(0x80, .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down });
    try t.expect(vm.fibers[1].active and vm.fibers[1].pc == 2 and vm.fibers[1].actor_hold.? == @as(anyerror, error.UnboundS2ForkChildOpcode));
    try t.expect(vm.program_hold == null and vm.pendingProgram() == null);
    try t.expectError(error.UnboundS2ForkChild, vm.stepNativeFork(room, 0, root));
    try t.expect(vm.fibers[0].pc == 0 and vm.fibers[0].fork != null);
}

test "authored A02 places a player on closed ground; only the bound scene actor can be parked offscreen" {
    const t = std.testing;
    const id = "t";
    const fr: field.Room = .{ .id = id, .title = "r", .width = 32, .height = 32, .walkable = "0000000000000000", .draws = &.{}, .npcs = &.{}, .exits = &.{} };
    const pkg: field.Package = .{ .schema = field.Package.current_schema, .atlas = "", .cell_size = 8, .start_room = id, .start_x = 8, .start_y = 8, .step_ticks = 8, .interaction_offsets = @splat(.{ .x = 0, .y = 0 }), .rooms = &.{fr}, .player_clips = &.{} };
    var hero = field.State.init(pkg, .{ .money = 0, .party = .{} });
    const input: TickInput = .{ .actor_port = .{ .hero = &hero, .package = pkg }, .hero_x = 8, .hero_y = 8, .hero_facing = .right };
    const script = "02000201020826ff030002050004051efffe";
    const e: EventEntry = .{ .trigger_mask = 2, .predicate_hex = "00ff", .script_hex = script };
    const sites = [_]paths.Site{
        .{ .room_id = id, .event = 0, .pc = 0, .slot = 0, .body = .{ .place = .{ .hx = 2, .hy = 1 } } },
        .{ .room_id = id, .event = 0, .pc = 4, .slot = 8, .body = .{ .place = .{ .hx = 0x26, .hy = 0xff } } },
        .{ .room_id = id, .event = 0, .pc = 8, .slot = 0, .body = .{ .face = 2 } },
        .{ .room_id = id, .event = 0, .pc = 11, .slot = 0, .body = .{ .path = .{ .pairs_hex = "0405", .after_pc = 16 } } },
    };
    const source_actor: ActorInit = .{ .slot = 8, .name = "", .char_id = 1, .x = 0, .y = 0, .native_motion = .{ .kind = 1, .speed = 4, .facing = 2 } };
    var r: RoomEvents = .{ .room_id = id, .area_id = "VA00", .region = 0, .area = 0, .scene_index = 0, .events = &.{e}, .actors = &.{source_actor} };
    var packet: Packet = .{ .schema = schema_id, .rooms = @as(*const [1]RoomEvents, @ptrCast(&r)), .actor_paths = &sites };
    var vm = State.init(&packet);
    vm.enterRoomAt(id, input);
    const f = &vm.fibers[0];
    try t.expect(f.active and f.pc == 4 and hero.x == 16 and hero.y == 8 and !fr.canStand(16, 8) and !vm.actors[0].present);
    try t.expectEqual(field.Point{ .x = 16, .y = 8 }, hero.destination);
    try t.expect(try vm.scriptedActor(vm.current_room.?, 0, input));
    try t.expect(vm.actors[8].x == 304 and vm.actors[8].y == 2040 and !vm.actors[8].visible);
    try t.expect(try vm.scriptedActor(vm.current_room.?, 0, input));
    try t.expect(hero.facing == .left and hero.x == 16);
    try t.expect(!try vm.scriptedActor(vm.current_room.?, 0, input));
    try t.expect(vm.hero_speed == 5 and f.pc == 11);
    try t.expectError(error.GameBusy, vm.checkpoint(id));
    try t.expect(try vm.scriptedActor(vm.current_room.?, 0, input));
    vm.pumpFibers(2, input);
    var snap = try vm.checkpoint(id);
    try t.expect(snap.hero_speed == 5 and snap.reserved_single);
    vm.hero_speed = 7;
    try vm.restoreCheckpoint(id, &snap);
    try t.expect(vm.hero_speed == 5 and vm.reserved_single and vm.actors[8].script_speed == 4 and vm.actors[8].x == 304);
    snap.hero_speed = null;
    snap.reserved_single = false;
    snap.actors[8].?.script_speed = null;
    try vm.restoreCheckpoint(id, &snap);
    try t.expect(vm.hero_speed == null and !vm.reserved_single and vm.actors[8].script_speed == null);
    try t.expectError(error.UnboundS2ReservedActor, vm.actorTarget(input.actor_port.?, 2));

    // Unlike a scene NPC row the host hero cannot be clipped or teleported to
    // a cropped/foreign/out-of-room projection; no partially written axes.
    const bad = "02000501fffe";
    const badsite: paths.Site = .{ .room_id = id, .event = 0, .pc = 0, .slot = 0, .body = .{ .place = .{ .hx = 5, .hy = 1 } } };
    r.events = &.{.{ .trigger_mask = 2, .predicate_hex = "00ff", .script_hex = bad }};
    packet.actor_paths = &.{badsite};
    vm.enterRoomAt(id, input);
    try t.expect(vm.fibers[0].actor_hold.? == @as(anyerror, error.UnboundS2ActorPlacement) and vm.fibers[0].pc == 0 and hero.x == 16 and hero.y == 8);
    r.crop_x = 8;
    vm.enterRoomAt(id, input);
    try t.expect(vm.fibers[0].actor_hold.? == @as(anyerror, error.UnboundS2ActorRoom) and hero.x == 16 and hero.y == 8);
    r.crop_x = 0;
    hero.remaining = 2;
    vm.enterRoomAt(id, input);
    try t.expect(vm.fibers[0].actor_hold.? == @as(anyerror, error.BusyS2FieldPlayer) and hero.x == 16 and hero.remaining == 2);
}

test "native parent can acknowledge prior departure while a later unsupported child action stays held" {
    const t = std.testing;
    const site = program.actor_paths.Site{ .room_id = "r", .event = 0, .pc = 0, .slot = null, .body = .{
        .fork = .{ .join_pc = 8, .children = &.{.{ .start_pc = 2, .end_pc = 8 }} },
    } };
    const script = "310108480000fffe32fffe";
    const packet = Packet{ .schema = schema_id, .actor_paths = &.{site}, .rooms = &.{.{
        .room_id = "r",
        .area_id = "VA01",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .actors = &.{},
        .events = &.{.{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = script }},
    }} };
    var vm = State.init(&packet);
    vm.bindRoom("r");
    const room = vm.current_room.?;
    const root = &packet.actor_paths.?[0];
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = script };
    try t.expect(!try vm.stepNativeFork(room, 0, root));
    const input = TickInput{ .hero_x = 0, .hero_y = 0, .hero_facing = .down };
    vm.pumpFibers(0x80, input); // supported A08 really advances from 2 to 3
    try t.expect(vm.fibers[1].pc == 3 and vm.fibers[1].actor_hold == null);
    vm.pumpFibers(0x80, input); // A48 is held before dispatch
    try t.expect(vm.fibers[1].active and vm.fibers[1].pc == 3 and vm.fibers[1].actor_hold.? == @as(anyerror, error.UnboundS2ForkChildOpcode));
    try t.expect(!try vm.stepNativeFork(room, 0, root)); // acknowledge departure, not completion
    try t.expect(try vm.stepNativeFork(room, 0, root));
    try t.expect(vm.fibers[0].pc == 9 and vm.fibers[0].actor_hold == null);
    vm.pumpFibers(0x80, input);
    try t.expect(vm.fibers[1].active and vm.fibers[1].pc == 3 and vm.fibers[1].actor_hold.? == @as(anyerror, error.UnboundS2ForkChildOpcode));
}

test "physical party proof is live-only, not derived from room or checkpoint" {
    const t = std.testing;
    const packet = Packet{ .schema = schema_id, .rooms = &.{
        .{ .room_id = "field_a", .area_id = "VA01", .region = 0, .area = 0, .scene_index = 0, .actors = &.{}, .events = &.{} },
        .{ .room_id = "field_b", .area_id = "VA01", .region = 0, .area = 0, .scene_index = 1, .actors = &.{}, .events = &.{} },
        .{ .room_id = "other", .area_id = "VA02", .region = 0, .area = 1, .scene_index = 0, .actors = &.{}, .events = &.{} },
    } };
    var vm = State.init(&packet);
    vm.enterRoom("field_a");
    try t.expect(vm.party_origin_slots == null);
    const original = [8]u8{ 1, 0, 0, 0, 0, 0, 0, 0 };
    vm.party_origin_slots = original; // simulate qualified live BOOT only
    vm.enterRoom("field_b");
    try t.expectEqual(original, vm.party_origin_slots.?);
    const saved = try vm.checkpoint("field_b");
    try vm.restoreCheckpoint("field_b", &saved);
    try t.expect(vm.party_origin_slots == null);
    vm.party_origin_slots = original;
    vm.enterRoom("other");
    try t.expect(vm.party_origin_slots == null);
}

test "projection-only dropped commands preserve physical proof, unknown work does not" {
    const t = std.testing;
    const packet = Packet{ .schema = schema_id, .rooms = &.{
        .{ .room_id = "field_a", .area_id = "VA01", .region = 0, .area = 0, .scene_index = 0, .actors = &.{}, .events = &.{} },
    } };
    const original = [8]u8{ 1, 0, 0, 0, 0, 0, 0, 0 };
    const room = &packet.rooms[0];
    for ([_][]const u8{ "21", "22", "40", "41", "4b", "730102" }) |script| {
        var vm = State.init(&packet);
        vm.party_origin_slots = original;
        vm.fibers[0] = .{ .active = true, .script_hex = script };
        _ = vm.execOpcode(room, 0, .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down });
        try t.expectEqual(original, vm.party_origin_slots.?);
    }
    for ([_][]const u8{ "fe", "690000", "7100", "3e0050", "460200" }) |script| {
        var vm = State.init(&packet);
        vm.party_origin_slots = original;
        vm.fibers[0] = .{ .active = true, .script_hex = script };
        _ = vm.execOpcode(room, 0, .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down });
        try t.expect(vm.party_origin_slots == null);
    }
}

test "foreign A70 or A86 writer revokes caller even if the bytes match; new room cannot adopt a sealed borrow" {
    const t = std.testing;
    const a70 = "700401015001";
    const issuer = a70 ++ "460200fffe";
    const call: program.calls.Call = .{ .room_id = "r", .event = 0, .pc = 6, .buffer = 2, .mode = 0 };
    const input = TickInput{ .hero_x = 0, .hero_y = 0, .hero_facing = .down };
    const writes = [_]program.Write{
        .{ .room_id = "r", .event = 0, .pc = 0, .encoding = .bytes, .values_hex = "01015001" },
        .{ .room_id = "r", .event = 1, .pc = 0, .encoding = .bytes, .values_hex = "01015001" },
        .{ .room_id = "r", .event = 2, .pc = 0, .encoding = .halfwords, .values_hex = "0203" },
    };
    const packet = Packet{ .schema = schema_id, .program_writes = &writes, .rooms = &.{.{
        .room_id = "r",
        .area_id = "A",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .encounter_gate = 0,
        .actors = &.{},
        .events = &.{
            .{ .trigger_mask = 0, .predicate_hex = "ff", .script_hex = issuer },
            .{ .trigger_mask = 0, .predicate_hex = "ff", .script_hex = a70 ++ "fffe" },
            .{ .trigger_mask = 0, .predicate_hex = "ff", .script_hex = "86020203fffe" },
        },
    }} };
    for ([_]u8{ 1, 2, 3 }) |later| {
        var vm = State.init(&packet);
        vm.bindRoom("r");
        const room = vm.current_room.?;
        vm.fibers[0] = .{ .active = true, .event_index = 0, .script_hex = issuer, .pc = 6 };
        try writes[0].apply(&vm.program_args, issuer, "r", 0, 0);
        // Inject prior provenance only as a rejection precondition: the
        // normal production package test gets it from the actual cold A70.
        const stamp = ScratchStage{ .owner = &packet, .visit = vm.room_visit, .revision = 1, .read = 1 };
        vm.party_args = .{ .vm = &vm, .fiber = 0, .writer = &writes[0], .call = &call, .stage = stamp, .phase = .written };
        vm.finishPartyArgFrame(vm.room_visit);
        try t.expect(vm.party_args.?.phase == .sealed);
        if (later < 3) {
            vm.fibers[1] = .{ .active = true, .event_index = later, .script_hex = room.events[later].script_hex };
            try t.expect(vm.execOpcode(room, 1, input));
            const expected: [4]?u8 = if (later == 1) .{ 1, 1, 80, 1 } else .{ 2, 0, 3, 0 };
            try t.expectEqual(expected, vm.program_args[0..4].*);
        } else {
            vm.bindRoom("r");
            try t.expect(vm.room_visit != stamp.visit and std.meta.eql(vm.program_args, program.unknown));
        }
        try t.expect(vm.party_args == null and !vm.partyArgsOwned(&call, stamp, 0));
    }
}

test "direct actor lease resamples speed at the next half-cell and does not consume a hidden tail" {
    const t = std.testing;
    const id = "field";
    const fr: field.Room = .{ .id = id, .title = id, .width = 32, .height = 32, .walkable = "1111111111111111", .draws = &.{}, .npcs = &.{}, .exits = &.{} };
    const pkg: field.Package = .{ .schema = field.Package.current_schema, .atlas = "", .cell_size = 8, .start_room = id, .start_x = 8, .start_y = 8, .step_ticks = 8, .interaction_offsets = @splat(.{ .x = 0, .y = 0 }), .rooms = &.{fr}, .player_clips = &.{} };
    var hero = field.State.init(pkg, .{ .money = 0, .party = .{} });
    const input: TickInput = .{ .actor_port = .{ .hero = &hero, .package = pkg }, .hero_x = 8, .hero_y = 8, .hero_facing = .down };
    const scripts = [_][]const u8{ "0408030108fffe", "2b0807fffe", "2b09affffe", "3008010301010008fffe", "6a0908fffe", "0401020108fffe", "0409020108fffe" };
    var events: [scripts.len]EventEntry = undefined;
    for (&events, scripts) |*ev, script| ev.* = .{ .trigger_mask = 0, .predicate_hex = "00ff", .script_hex = script };
    const sites = [_]paths.Site{
        .{ .room_id = id, .event = 0, .pc = 0, .slot = 8, .body = .{ .absolute = .{ .hx = 3, .hy = 1, .axis = 8 } } },
        .{ .room_id = id, .event = 1, .pc = 0, .slot = 8, .body = .{ .speed = 7 } },
        .{ .room_id = id, .event = 2, .pc = 0, .slot = 9, .body = .{ .speed = 0xaf } },
        .{ .room_id = id, .event = 3, .pc = 0, .slot = 8, .body = .{ .relative = .{ .anchor = 1, .x_sign = 3, .x_cells = 1, .y_sign = 1, .y_cells = 0, .axis = 8 } } },
        .{ .room_id = id, .event = 5, .pc = 0, .slot = 1, .body = .{ .absolute = .{ .hx = 2, .hy = 1, .axis = 8 } } },
        .{ .room_id = id, .event = 6, .pc = 0, .slot = 9, .body = .{ .absolute = .{ .hx = 2, .hy = 1, .axis = 8 } } },
    };
    var r: RoomEvents = .{ .room_id = id, .area_id = "VA00", .region = 0, .area = 0, .scene_index = 0, .actor_ground = .{ .width = 32, .height = 32, .anchors = "ffff" }, .actors = &.{
        .{ .slot = 8, .char_id = 4, .name = "", .x = 8, .y = 8, .visible = true, .native_motion = .{ .kind = 1, .speed = 4, .direct_flags = 2 } },
        .{ .slot = 9, .char_id = 5, .name = "", .x = 8, .y = 8, .native_motion = .{ .kind = 2, .speed = 2 } },
    }, .events = &events };
    var packet: Packet = .{ .schema = schema_id, .rooms = @as(*const [1]RoomEvents, @ptrCast(&r)), .actor_paths = &sites, .actor_motion = .resident_direct_v1 };
    var vm = State.init(&packet);
    vm.enterRoomAt(id, input);
    const room = vm.current_room.?;
    const first = &vm.fibers[0];
    first.* = .{ .active = true, .event_index = 0, .script_hex = scripts[0] };
    try t.expect(!try vm.scriptedActor(room, 0, input));
    vm.afterScriptedActors(input);
    try t.expect(first.pc == 0 and vm.actors[8].x == 8); // capture is not a cell
    try t.expect(!try vm.scriptedActor(room, 0, input));
    vm.afterScriptedActors(input);
    try t.expect(vm.actors[8].x == 9 and vm.actors[8].facing == .right);
    vm.fibers[1] = .{ .active = true, .event_index = 1, .script_hex = scripts[1] };
    try t.expect(try vm.scriptedActor(room, 1, input)); // legal during another issuer's current cell
    try t.expect(vm.fibers[1].pc == 3 and vm.actors[8].script_speed == 7);
    vm.fibers[1].active = false;
    vm.actors[8].visible = false;
    for (0..4) |_| {
        try t.expect(!try vm.scriptedActor(room, 0, input));
        vm.afterScriptedActors(input);
    }
    try t.expect(vm.actors[8].x == 9 and first.pc == 0);
    vm.actors[8].visible = true;
    for (10..17) |x| {
        try t.expect(!try vm.scriptedActor(room, 0, input));
        vm.afterScriptedActors(input);
        try t.expectEqual(@as(i32, @intCast(x)), vm.actors[8].x);
    }
    try t.expect(!try vm.scriptedActor(room, 0, input));
    vm.afterScriptedActors(input);
    try t.expect(vm.actors[8].x == 24 and first.pc == 0 and first.actor_path != null);
    try t.expectError(error.GameBusy, vm.checkpoint(id));
    try t.expect(try vm.scriptedActor(room, 0, input));
    try t.expect(first.pc == 5 and first.actor_path == null and hero.x == 8);
    first.active = false;

    // Native A2B writes *any* actual physical row, not just character
    // movers. Accept a noncharacter's byte without starting its A05 gait.
    vm.fibers[1] = .{ .active = true, .event_index = 2, .script_hex = scripts[2] };
    try t.expect(try vm.scriptedActor(room, 1, input));
    vm.fibers[1].active = false;
    const saved = try vm.checkpoint(id);
    try t.expect(saved.actors[8].?.script_speed == 7 and saved.actors[9].?.script_speed == 0xaf);
    try vm.restoreCheckpoint(id, &saved);
    try t.expect(vm.actors[9].script_speed == 0xaf and vm.actors[8].x == 24 and vm.direct_quiet);
    packet.actor_motion = null;
    try t.expectError(error.InvalidSave, saved.validate(&packet, id));
    packet.actor_motion = .resident_direct_v1;

    // A known-empty reserved *mover* may skip; A30 still dereferences an
    // empty *reference*. It cannot silently borrow the hero's current pose.
    vm.fibers[0] = .{ .active = true, .event_index = 3, .script_hex = scripts[3] };
    try t.expectError(error.UnboundS2ActorAnchor, vm.scriptedActor(room, 0, input));
    try t.expect(first.pc == 0 and first.actor_path == null and vm.actors[8].x == 24);
    vm.reserved_single = false;
    try t.expectError(error.UnboundS2ReservedActor, vm.scriptedActor(room, 0, input));
    var forged = scripts[0][0..7].* ++ "108fffe".*;
    first.* = .{ .active = true, .event_index = 0, .script_hex = &forged };
    try t.expectError(error.UnboundS2ActorSite, vm.scriptedActor(room, 0, input));
    first.* = .{ .active = true, .event_index = 0, .script_hex = scripts[0], .fast_mode = true };
    try t.expectError(error.UnboundS2DirectActorCadence, vm.scriptedActor(room, 0, input));
    try t.expect(first.pc == 0 and first.actor_path == null);
    first.fast_mode = false;
    vm.actors[8].direct_flags = 3; // mode 0 + flag 1 can move without a random draw
    try t.expectError(error.UnboundS2DirectActorPrior, vm.scriptedActor(room, 0, input));
    vm.actors[8].direct_flags = null;
    try t.expectError(error.UnboundS2DirectActorPrior, vm.scriptedActor(room, 0, input));
    var old = saved;
    old.direct_quiet = false;
    try vm.restoreCheckpoint(id, &old);
    first.* = .{ .active = true, .event_index = 0, .script_hex = scripts[0] };
    try t.expectError(error.UnboundS2DirectActorPrior, vm.scriptedActor(room, 0, input));
    try t.expect(first.pc == 0 and first.actor_path == null and vm.actors[8].x == 24);

    try vm.restoreCheckpoint(id, &saved);
    // Both a known absent reserved mover and a genuine non-kind1 mover
    // return synchronously even in a fast block, without leasing a timer.
    for (5..7) |e| {
        first.* = .{ .active = true, .event_index = @intCast(e), .script_hex = scripts[e], .fast_mode = true };
        try t.expect(try vm.scriptedActor(room, 0, input));
        try t.expect(first.pc == 5 and first.actor_path == null);
    }
    first.* = .{ .active = true, .event_index = 0, .script_hex = scripts[0] };
    try t.expect(!try vm.scriptedActor(room, 0, input)); // goal captured
    var copied = sites[0];
    first.actor_path.?.site = &copied;
    try t.expectError(error.UnboundS2ActorSite, vm.scriptedActor(room, 0, input));
    first.actor_path.?.site = &sites[0];
    // A6A moves another actor's XY directly. Since that owner is not
    // implemented, later steps may not advance against the scene's old pose.
    vm.fibers[1] = .{ .active = true, .event_index = 4, .script_hex = scripts[4] };
    try t.expect(!vm.execOpcode(room, 1, input));
    try t.expect(!vm.direct_quiet and !vm.fibers[1].active);
    vm.afterScriptedActors(input);
    try t.expectError(error.UnboundS2DirectActorPrior, vm.scriptedActor(room, 0, input));
    try t.expect(first.pc == 0 and vm.actors[8].x == 24);
}

test "0xFF label skip, 0x33 jump, 0x51 aux-flag sync, 0x21/0x22 projection, and checkpoint" {
    const t = std.testing;
    const packet = Packet{
        .schema = schema_id,
        .rooms = &.{.{
            .room_id = "va01_room_1",
            .area_id = "VA01",
            .region = 0,
            .area = 0,
            .scene_index = 1,
            .dialogues = &.{ "Before", "After" },
            .actors = &.{
                .{ .slot = 8, .char_id = 80, .name = "Jowy", .x = 64, .y = 64, .visible = true },
            },
            .events = &.{
                // ev[0]: trigger 1 -> 0x33 jump past trapped label 0x01 (`0xFF 0x00`), then 0x21 project, 0x51 wait aux_flags & 2, 0x09 story, 0x22 hide
                .{ .trigger_mask = 0x01, .predicate_hex = "00ff", .script_hex = "3301090080ff012101500001510102090002ff0222fffe" },
                // ev[1]: trigger 0x80 -> set aux_flags |= 2 (`0x4F 0x02`)
                .{ .trigger_mask = 0x80, .predicate_hex = "00ff", .script_hex = "4f02fffe" },
            },
        }},
    };
    try packet.validate();

    var vm = State.init(&packet);
    vm.party_origin_slots = .{ 1, 0, 0, 0, 0, 0, 0, 0 };
    vm.enterRoom("va01_room_1");

    // Tick 1: ev[0] jumps over `09 00 80` cleanly via `0xFF 0x01`;
    // ev[1] (trig=0x80) runs on the same tick and sets `aux_flags |= 2`.
    // Ticks 2..4: `21` projects Jowy, `00` shows slot 1, `51` passes, `09` sets `story[0] |= 2`, `ff 02` is skipped, `22` clears slot 1.
    vm.tick(.{ .hero_x = 80, .hero_y = 96, .hero_facing = .up, .scene_ticks = 1 });
    try t.expectEqual(@as(u8, 0), vm.story[0]);
    try t.expect(vm.party_origin_slots != null);

    vm.tick(.{ .hero_x = 80, .hero_y = 96, .hero_facing = .up, .scene_ticks = 2 });
    vm.tick(.{ .hero_x = 80, .hero_y = 96, .hero_facing = .up, .scene_ticks = 3 });
    try t.expect(vm.actors[1].present and vm.actors[1].visible);
    try t.expectEqualStrings("Jowy", vm.actors[1].name);

    var more: u32 = 4;
    while (vm.fibers[0].active and more < 12) : (more += 1) {
        vm.tick(.{ .hero_x = 80, .hero_y = 96, .hero_facing = .up, .scene_ticks = more });
    }
    try t.expectEqual(@as(u8, 2), vm.story[0]);
    try t.expect(!vm.actors[1].present and !vm.actors[1].visible);

    // Also verify checkpoint while slot 1 is projected works cleanly without InvalidSave.
    vm.fibers[0] = .{ .active = true, .trigger_mask = 1, .script_hex = "210150fffe" };
    _ = vm.execOpcode(&packet.rooms[0], 0, .{ .hero_x = 80, .hero_y = 96, .hero_facing = .up });
    try t.expect(vm.actors[1].present);
    vm.fibers[0].active = false;
    const saved = try vm.checkpoint("va01_room_1");
    try vm.restoreCheckpoint("va01_room_1", &saved);
    try t.expect(!vm.actors[1].present);
}

test "0x1F staging + 0x20 area/default/world warps and 0x1F/0x20 base-100 predicates" {
    const t = std.testing;
    const packet = Packet{
        .schema = schema_id,
        .areas = &.{
            .{ .region = 0, .area = 8, .area_id = "VA09", .default_room = 0, .default_x = 14, .default_y = 15, .bgm_id = 8 },
        },
        .rooms = &.{
            .{
                .room_id = "va01_room_0",
                .area_id = "VA01",
                .region = 0,
                .area = 0,
                .scene_index = 0,
                .actors = &.{},
                .events = &.{
                    .{ .trigger_mask = 0x00, .predicate_hex = "00ff", .script_hex = "1f0100082002007479fffe" },
                    .{ .trigger_mask = 0x00, .predicate_hex = "00ff", .script_hex = "1f0000082003fafffe" },
                    .{ .trigger_mask = 0x00, .predicate_hex = "00ff", .script_hex = "1f020c0020090002570147fffe" },
                },
            },
            .{
                .room_id = "va09_room_0",
                .area_id = "VA09",
                .region = 0,
                .area = 8,
                .scene_index = 0,
                .actors = &.{},
                .events = &.{},
            },
            .{
                .room_id = "s2_world_a",
                .area_id = "WA00",
                .region = 12,
                .area = 0,
                .scene_index = 0,
                .actors = &.{},
                .events = &.{
                    // pred: X in [2*100+80..2*100+90] (280..290), Y in [1*100+70..1*100+75] (170..175)
                    .{ .trigger_mask = 0x01, .predicate_hex = "1f0250025a200146014bff", .script_hex = "090501fffe" },
                },
            },
        },
    };
    try packet.validate();

    // 1. Bank 1 literal transfer (`1f 01 00 08` + `20 02 00 74 79` -> va09_room_0 @(928, 968))
    var vm = State.init(&packet);
    vm.enterRoom("va01_room_0");
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = packet.rooms[0].events[0].script_hex };
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1 });
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 2 });
    const w1 = vm.takeWarp().?;
    try t.expectEqualStrings("va09_room_0", w1.room_id);
    try t.expectEqual(@as(i32, 0x74 * 8), w1.x);
    try t.expectEqual(@as(i32, 0x79 * 8), w1.y);

    // 2. Bank 0 `0xFA` default-area transfer (`1f 00 00 08` + `20 03 fa` -> va09_room_0 @(112, 120))
    vm.enterRoom("va01_room_0");
    vm.fibers[0] = .{ .active = true, .event_index = 1, .trigger_mask = 1, .script_hex = packet.rooms[0].events[1].script_hex };
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 3 });
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 4 });
    const w2 = vm.takeWarp().?;
    try t.expectEqualStrings("va09_room_0", w2.room_id);
    try t.expectEqual(@as(i32, 14 * 8), w2.x);
    try t.expectEqual(@as(i32, 15 * 8), w2.y);

    // 3. Mode 9 base-100 world map transfer (`1f 02 0c 00` + `20 09 00 02 57 01 47` -> s2_world_a @(287*8, 171*8))
    vm.enterRoom("va01_room_0");
    vm.fibers[0] = .{ .active = true, .event_index = 2, .trigger_mask = 1, .script_hex = packet.rooms[0].events[2].script_hex };
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 5 });
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 6 });
    const w3 = vm.takeWarp().?;
    try t.expectEqualStrings("s2_world_a", w3.room_id);
    try t.expectEqual(@as(i32, 287 * 8), w3.x);
    try t.expectEqual(@as(i32, 171 * 8), w3.y);

    // 4. World map base-100 predicates (`0x1F` / `0x20`)
    vm.enterRoom("s2_world_a");
    vm.tick(.{ .hero_x = 200 * 8, .hero_y = 171 * 8, .hero_facing = .down, .scene_ticks = 4 });
    try t.expectEqual(@as(u8, 0), vm.story[5]);
    vm.tick(.{ .hero_x = 287 * 8, .hero_y = 171 * 8, .hero_facing = .down, .scene_ticks = 5 });
    try t.expectEqual(@as(u8, 1), vm.story[5]);
}

test "applyS1Carryover sets story[0x96], expands {name:10}, and round-trips through Checkpoint" {
    const t = std.testing;
    const areas = [_]AreaEntry{.{ .region = 0, .area = 0, .area_id = "VF03" }};
    const events = [_]EventEntry{.{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = "1a0000fffe" }};
    const rooms = [_]RoomEvents{.{
        .room_id = "vf03_room_0",
        .area_id = "VF03",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .dialogues = &.{"Lord {name:10}, welcome!"},
        .actors = &.{},
        .events = &events,
    }};
    const pkt = Packet{ .schema = "suikoden2-events/1", .areas = &areas, .rooms = &rooms };
    var vm = State.init(&pkt);
    vm.applyS1Carryover("Tir", "Toran", true);
    try t.expectEqual(@as(u8, 0x06), vm.story[0x96]);
    try t.expectEqualStrings("Tir", vm.s1HeroName());
    try t.expectEqualStrings("Toran", vm.s1CastleName());

    vm.enterRoom("vf03_room_0");
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1 });
    try t.expect(vm.active_dialogue != null);
    try t.expectEqualStrings("Lord Tir, welcome!", vm.active_dialogue.?.full_text);

    // Clear modal and running fiber so checkpoint() succeeds cleanly.
    vm.active_dialogue = null;
    vm.fibers = @splat(.{});
    const cp = try vm.checkpoint("vf03_room_0");

    var vm2 = State.init(&pkt);
    try vm2.restoreCheckpoint("vf03_room_0", &cp);
    try t.expect(vm2.s1_imported and vm2.s1_gremio_alive);
    try t.expectEqual(@as(u8, 0x06), vm2.story[0x96]);
    try t.expectEqualStrings("Tir", vm2.s1HeroName());
    try t.expectEqualStrings("Toran", vm2.s1CastleName());
}

test "dynamic S2 dialogue tokens {hero} and {name:1..242} expand and round-trip through Checkpoint" {
    const t = std.testing;
    const areas = [_]AreaEntry{.{ .region = 0, .area = 0, .area_id = "VC01" }};
    const events = [_]EventEntry{
        .{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = "1a0000fffe" },
    };
    const dlgs = [_][]const u8{
        "{name:12}, {hero} ({name:13}) of {name:1} Castle & {name:2} Army! {name:3}x {name:4}/{name:5} via {name:10}/{name:11}{name:242}.{unknown}",
    };
    const rooms = [_]RoomEvents{.{
        .room_id = "vc01_room_0",
        .area_id = "VC01",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .dialogues = &dlgs,
        .actors = &.{},
        .events = &events,
    }};
    const pkt = Packet{ .schema = "suikoden2-events/1", .areas = &areas, .rooms = &rooms };
    var vm = State.init(&pkt);

    // 1. Default values before customization
    vm.enterRoom("vc01_room_0");
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1 });
    try t.expect(vm.active_dialogue != null);
    try t.expectEqualStrings("R, Riou (Riou) of Dunan Castle & Allied Army! 0x Pete/Beth via McDohl/Toran.{unknown}", vm.active_dialogue.?.full_text);

    // 2. Customized ASCII/UTF-8 names + numeric scratch + Checkpoint round-trip
    vm.active_dialogue = null;
    vm.fibers = @splat(.{});
    vm.setHeroName("リオウ");
    vm.setCastleName("Liberation");
    vm.setArmyName("NewState");
    vm.setUndercoverAliases("HeroAlias", "NanamiAlias");
    vm.applyS1Carryover("Tir", "Toran", true);
    vm.script_number = 42;

    const cp = try vm.checkpoint("vc01_room_0");
    var vm2 = State.init(&pkt);
    try vm2.restoreCheckpoint("vc01_room_0", &cp);
    try t.expectEqualStrings("リ", vm2.heroInitial());
    try t.expectEqualStrings("リオウ", vm2.heroName());
    try t.expectEqualStrings("Liberation", vm2.castleName());
    try t.expectEqualStrings("NewState", vm2.armyName());
    try t.expectEqualStrings("HeroAlias", vm2.heroAlias());
    try t.expectEqualStrings("NanamiAlias", vm2.nanamiAlias());
    try t.expectEqual(@as(u32, 42), vm2.script_number);

    vm2.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = events[0].script_hex };
    vm2.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 2 });
    try t.expect(vm2.active_dialogue != null);
    try t.expectEqualStrings("リ, リオウ (リオウ) of Liberation Castle & NewState Army! 42x HeroAlias/NanamiAlias via Tir/Toran.{unknown}", vm2.active_dialogue.?.full_text);
}

test "live_services dispatches region-13 0x1F+0x46 services and preserves conformance holds when false" {
    const t = std.testing;
    const areas = [_]AreaEntry{.{ .region = 10, .area = 0, .area_id = "VK01" }};
    const events = [_]EventEntry{
        .{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = "8601001f010d26460101fffe" },
    };
    const rooms = [_]RoomEvents{.{
        .room_id = "vk01_room_0",
        .area_id = "VK01",
        .region = 10,
        .area = 0,
        .scene_index = 0,
        .actors = &.{},
        .events = &events,
    }};
    const pkt = Packet{ .schema = "suikoden2-events/1", .areas = &areas, .rooms = &rooms };

    // 1. Default conformance mode (live_services=false) holds at 0x86 as .unbound_write.
    var strict_vm = State.init(&pkt);
    strict_vm.enterRoom("vk01_room_0");
    strict_vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1 });
    try t.expectEqual(@as(?@TypeOf(strict_vm.program_hold), .unbound_write), strict_vm.program_hold);
    try t.expect(strict_vm.takeService() == null);

    // 2. Live mode consumes 0x86 and dispatches all mapped region-13 0x1F+0x46 selectors.
    const cases = [_]struct { sel: u8, kind: ServiceKind, slot: u8, expected_price: u16 }{
        .{ .sel = 0, .kind = .dice, .slot = 0, .expected_price = 100 },
        .{ .sel = 1, .kind = .warehouse, .slot = 0, .expected_price = 100 },
        .{ .sel = 2, .kind = .tablet, .slot = 0, .expected_price = 100 },
        .{ .sel = 3, .kind = .window_styles, .slot = 0, .expected_price = 100 },
        .{ .sel = 4, .kind = .sound_themes, .slot = 0, .expected_price = 100 },
        .{ .sel = 5, .kind = .party_change, .slot = 1, .expected_price = 100 },
        .{ .sel = 17, .kind = .library, .slot = 0, .expected_price = 100 },
        .{ .sel = 19, .kind = .inn, .slot = 1, .expected_price = 0 },
        .{ .sel = 24, .kind = .bathhouse, .slot = 0, .expected_price = 100 },
        .{ .sel = 25, .kind = .music_player, .slot = 0, .expected_price = 100 },
        .{ .sel = 33, .kind = .ending, .slot = 1, .expected_price = 100 },
        .{ .sel = 38, .kind = .teleport, .slot = 1, .expected_price = 100 },
        .{ .sel = 44, .kind = .save_point, .slot = 0, .expected_price = 100 },
    };
    var hex_buf: [24]u8 = undefined;
    for (cases, 0..) |c, ci| {
        const script = try std.fmt.bufPrint(&hex_buf, "8601001f{x:0>2}0d{x:0>2}46{x:0>2}01fffe", .{ c.slot, c.sel, c.slot });
        var vm = State.init(&pkt);
        vm.enterRoom("vk01_room_0");
        vm.fibers = @splat(.{});
        vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = script };
        vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = @intCast(ci + 1), .live_services = true });
        vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = @intCast(ci + 2), .live_services = true });
        vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = @intCast(ci + 3), .live_services = true });
        try t.expect(vm.program_hold == null);
        const svc = vm.takeService() orelse return error.MissingS2Region13Service;
        try t.expectEqual(c.kind, svc.kind);
        try t.expectEqual(@as(u16, c.sel), svc.id);
        try t.expectEqual(c.expected_price, svc.price_per_member);
    }
}

test "0x83/0x84 recruitment flags feed tabletFlags and recruitedStarCount with Hero preserved" {
    const t = std.testing;
    const areas = [_]AreaEntry{.{ .region = 10, .area = 0, .area_id = "VK01" }};
    const events = [_]EventEntry{
        .{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = "830001830501fffe" },
        .{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = "840001fffe" },
    };
    const rooms = [_]RoomEvents{.{
        .room_id = "vk01_room_0",
        .area_id = "VK01",
        .region = 10,
        .area = 0,
        .scene_index = 0,
        .actors = &.{},
        .events = &events,
    }};
    const pkt = Packet{ .schema = "suikoden2-events/1", .areas = &areas, .rooms = &rooms };
    var vm = State.init(&pkt);
    try t.expectEqual(@as(u8, 1), vm.recruitedStarCount());
    try t.expectEqual(@as(u8, 1), vm.tabletFlags()[8]);

    vm.enterRoom("vk01_room_0");
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = events[0].script_hex };
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1 });
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 2 });
    try t.expectEqual(@as(u8, 3), vm.recruitedStarCount());
    try t.expectEqual(@as(u8, 1), vm.tabletFlags()[0]);
    try t.expectEqual(@as(u8, 1), vm.tabletFlags()[5]);

    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 1, .trigger_mask = 1, .script_hex = events[1].script_hex };
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 3 });
    try t.expectEqual(@as(u8, 2), vm.recruitedStarCount());
    try t.expectEqual(@as(u8, 0), vm.tabletFlags()[0]);
}

test "SLUS_009.58 predicates (0x0E..0x28) and actions (0x0B/0x44/0x45/0x59/0x68/0x69/0x6A/0x74/0x7B) execute and checkpoint" {
    const t = std.testing;
    const areas = [_]AreaEntry{.{ .region = 10, .area = 0, .area_id = "VK01" }};
    const events = [_]EventEntry{
        // ev[0]: Castle level >= 2 (0x21 01 02), party contains CID 80 (0x10 01 50), potch >= 500 (0x12 01 05),
        //        hero facing != up (0x16 01), actor 8 at x in [8,12] y in [10,14] facing right (0x0E/0x0F/0x24),
        //        party count >= 2 (0x26 01 02), weather == 3 (0x28 00 03), timer 2 >= 0h 2m 0s (0x25 00 02 00 02 00).
        .{
            .trigger_mask = 1,
            .predicate_hex = "21010210015012010516010e08080c0f080a0e24000803260102280003250002000200ff",
            .script_hex = "2e0b0204ff440801204060450759080205680008036a08096901020374500100047b00047b02041e090101fffe",
        },
        // ev[1]: PRED 0x11 always returns false (`SLUS_009.58 @ 0x8009DB60`).
        .{
            .trigger_mask = 1,
            .predicate_hex = "11ff",
            .script_hex = "090102fffe",
        },
    };
    const rooms = [_]RoomEvents{.{
        .room_id = "vk01_room_0",
        .area_id = "VK01",
        .region = 10,
        .area = 0,
        .scene_index = 0,
        .actors = &.{
            .{ .slot = 8, .char_id = 80, .name = "Jowy", .x = 80, .y = 96, .facing = .right, .visible = true },
            .{ .slot = 9, .char_id = 18, .name = "Nanami", .x = 16, .y = 16, .facing = .down, .visible = true },
        },
        .events = &events,
    }};
    const pkt = Packet{ .schema = "suikoden2-events/1", .areas = &areas, .rooms = &rooms };
    var vm = State.init(&pkt);
    vm.enterRoom("vk01_room_0");

    // Preconditions not met yet -> ev[0] does not fire.
    const party = [8]u8{ 1, 80, 0, 0, 0, 0, 0, 0 };
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1, .party_slots = party, .potch = 500, .live_services = true });
    try t.expectEqual(@as(u8, 0), vm.story[1]);

    // Satisfy castle_level, weather, and timer 2 (>= 120s).
    vm.setCastleLevel(2);
    vm.weather_state = 3;
    vm.timers[2] = .{ .active = true, .elapsed_sec = 119 };
    // Advance 60 ticks -> timer 2 reaches 120s -> ev[0] fires and runs all fast-mode actions!
    for (0..60) |i| {
        vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = @intCast(i + 2), .party_slots = party, .potch = 500, .live_services = true });
    }
    try t.expectEqual(@as(u8, 1), vm.story[1]); // ev[0] ran, ev[1] (PRED 0x11) stayed false!
    try t.expectEqual(@as(u8, 2), vm.fade_mode);
    try t.expectEqual(@as(u8, 4), vm.fade_speed);
    try t.expectEqual(@as(u8, 0xFF), vm.fade_target);
    try t.expectEqual(@as(u8, 1), vm.actors[8].tint_mode);
    try t.expectEqual([3]u8{ 0x20, 0x40, 0x60 }, vm.actors[8].tint_rgb);
    try t.expectEqual(@as(u8, 7), vm.field_sound_param);
    try t.expectEqual(@as(u8, 2), vm.actors[8].pose_mode);
    try t.expectEqual(@as(u8, 5), vm.actors[8].pose_val);
    try t.expectEqual(@as(u8, 3), vm.actors[8].layer_priority);
    try t.expectEqual(@as(i32, 80), vm.actors[9].x); // 0x6A copied slot 8 -> slot 9
    try t.expectEqual(@as(i32, 96), vm.actors[9].y);
    try t.expectEqual(@as(?u16, 0x0203), vm.takeSfx());
    const scale = vm.takeLevelScale() orelse return error.MissingLevelScale;
    try t.expectEqual(@as(u8, 0x50), scale.target_cid);
    try t.expectEqual(@as(u8, 1), scale.ref_cid);
    try t.expect(!scale.subtract);
    try t.expectEqual(@as(u8, 4), scale.delta);
    try t.expect(vm.timers[4].active);
    try t.expectEqual(@as(u16, 30), vm.timers[4].elapsed_sec);

    // Checkpoint preserves castle_level, weather_state, convoy, and timers.
    vm.setConvoy(0, 14);
    vm.setConvoy(1, 55);
    try t.expect(vm.hasConvoyMember(14));
    try t.expect(vm.hasConvoyMember(55));
    try t.expect(vm.evaluatePredicate("00ff", .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down }));
    try t.expect(!vm.evaluatePredicate("11ff", .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down }));
    const cp = try vm.checkpoint("vk01_room_0");
    var vm2 = State.init(&pkt);
    try vm2.restoreCheckpoint("vk01_room_0", &cp);
    try t.expectEqual(@as(u8, 2), vm2.castle_level);
    try t.expectEqual(@as(u8, 3), vm2.weather_state);
    try t.expectEqual([2]?u16{ 14, 55 }, vm2.convoy);
    try t.expect(vm2.timers[4].active);
    try t.expectEqual(@as(u16, 30), vm2.timers[4].elapsed_sec);
}
