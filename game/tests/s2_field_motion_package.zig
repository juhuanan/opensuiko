//! Original event descriptors, admitted through Journey from controlled room
//! visits. No fiber, program counter, or substitute script is injected.
const std = @import("std");
const journey = @import("journey");
const boot_host = @import("journey_boot");
const support = @import("s2_journey_module_stage.zig");
const t = std.testing;

const package_env = "SUIKODEN_TEST_S2_FIELD_MOTION";

fn bindVisit(state: *journey.State, id: []const u8, x: i32, y: i32) !void {
    const idx = state.package.roomIndex(id) orelse return error.MissingMotionFixtureRoom;
    const r = state.package.rooms[idx];
    try t.expect(r.canStand(x, y));
    state.field_state.enterRoom(idx, .{ .x = x, .y = y });
    state.field_state.facing = .down;
    const vm = &state.s2_vm.?;
    vm.enterRoomAt(id, .{
        .entry_view = state.s2FollowView(),
        .hero_x = x,
        .hero_y = y,
        .hero_facing = state.field_state.facing,
        .actor_port = .{ .hero = &state.field_state, .package = state.package },
    });
    try t.expect(vm.current_room != null and vm.current_room.?.actor_ground != null);
    try t.expect(vm.current_room.?.crop_x == 0 and vm.hero_speed == @as(?u8, 4));
    try t.expect(vm.current_room.?.actor_ground.?.matches(r));
}

fn testDescriptor(state: *const journey.State, event: usize, mask: u8, expected: *const [64]u8) !void {
    const e = state.s2_vm.?.current_room.?.events[event];
    try t.expectEqual(mask, e.trigger_mask);
    // Entire original bounded predicate and script, separated explicitly.
    // Compare their normalized hex without storing original scripts here.
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    hash.update(e.predicate_hex);
    hash.update(&.{0});
    hash.update(e.script_hex);
    try t.expectEqualStrings(expected, &std.fmt.bytesToHex(hash.finalResult(), .lower));
}

fn motionPC(state: *const journey.State, event: u16) ?usize {
    for (state.s2_vm.?.fibers) |f|
        if (f.active and f.event_index == event and f.child_of == null and f.actor_path != null) return f.pc;
    return null;
}

test "field motion family: VB09 native A04 hero from proximity root moves before its face and warp tail" {
    try support.withBootInput(package_env, absolute);
}
fn absolute(_: std.process.Init, boot: *boot_host.Boot) !void {
    var state = try boot.newState();
    state.bind();
    try bindVisit(&state, "vb09_room_0", 440, 224);
    const vm = &state.s2_vm.?;
    const visit = vm.room_visit;
    try testDescriptor(&state, 2, 1, "4a1e67803b0eef062347dd48a8e55b31ce77b8b6e48bcc06ad76ea334fd75365");
    const ground = vm.current_room.?.actor_ground.?;
    try t.expect(ground.allowsStep(state.package.rooms[state.field_state.room], 0, 440, 224, 448, 224));

    var live = false;
    var previous: i32 = 440;
    for (0..120) |_| {
        _ = try state.advanceSimulation(.{});
        try t.expect(vm.actor_hold == null and vm.room_visit == visit);
        try t.expect(state.field_state.y == 224 and state.field_state.x >= previous and state.field_state.x <= 448);
        previous = state.field_state.x;
        if (motionPC(&state, 2)) |pc| {
            try t.expectEqual(@as(usize, 0), pc);
            try t.expectError(error.GameBusy, journey.Snapshot.capture(state));
            live = true;
        }
        if (state.field_state.x == 448) break;
    }
    try t.expect(live and state.field_state.x == 448 and state.field_state.y == 224);
}

test "field motion family: VE06 native A30 samples a real initialized actor, moves hero, leaves reference in place" {
    try support.withBootInput(package_env, relative);
}
fn relative(_: std.process.Init, boot: *boot_host.Boot) !void {
    var state = try boot.newState();
    state.bind();
    const vm = &state.s2_vm.?;
    // Original e43 init sees AE&02 set, AE&10 clear. Competing e41
    // requires AE&04 clear, while the original proximity e44 requires
    // AE&04 set and AE&08 clear. These are controlled story inputs.
    vm.story[0xae] = 0x06;
    try bindVisit(&state, "ve06_room_0", 816, 1032);
    const visit = vm.room_visit;
    const ground = vm.current_room.?.actor_ground.?;
    try t.expect(ground.allowsStep(state.package.rooms[state.field_state.room], 0, 816, 1032, 824, 1032));
    try testDescriptor(&state, 43, 2, "6c868d6f6b5a072f6a005c4428fa7333cfd2116352b1ff52134e8fdd2a84160b");
    try testDescriptor(&state, 44, 1, "1b70416c0e5da95c694fa531dfb62ed89cd9bfad1de6b673d76765d7dd28d1bb");

    var live = false;
    var previous: i32 = 816;
    for (0..120) |_| {
        _ = try state.advanceSimulation(.{});
        try t.expect(vm.actor_hold == null and vm.room_visit == visit);
        try t.expect(vm.story[0xae] == 0x06 and state.field_state.y == 1032);
        try t.expect(state.field_state.x >= previous and state.field_state.x <= 824);
        previous = state.field_state.x;
        if (motionPC(&state, 44)) |pc| {
            try t.expectEqual(@as(usize, 0), pc);
            try t.expect(vm.actors[8].present and vm.actors[8].visible and vm.actors[8].kind.? == 1);
            try t.expect(vm.actors[8].x == 800 and vm.actors[8].y == 1032);
            try t.expectError(error.GameBusy, journey.Snapshot.capture(state));
            live = true;
        }
        if (state.field_state.x == 824) break;
    }
    try t.expect(live and state.field_state.x == 824 and state.field_state.y == 1032);
    try t.expect(vm.actors[8].x == 800 and vm.actors[8].y == 1032 and vm.actors[8].visible);
    // Do not claim the subsequent job/notice/story writes at PC 8+.
    try t.expectEqual(@as(u8, 0x06), vm.story[0xae]);
}

test "field motion family: VD07 background root writes five native speeds, releases five child moves and resumes its tail" {
    try support.withBootInput(package_env, speedAndChildren);
}

fn speedAndChildren(_: std.process.Init, boot: *boot_host.Boot) !void {
    var state = try boot.newState();
    state.bind();
    const vm = &state.s2_vm.?;
    // The true e4 mask-80 trigger needs story[63] bit 1 clear and local
    // bit 1 set. This controlled start does not claim to have run e2's
    // prior dialogue/battle. Pick an original open tile away from e2/e5.
    vm.story[0x63] = 0;
    try bindVisit(&state, "vd07_room_1", 176, 400);
    try testDescriptor(&state, 4, 0x80, "0a2b049779b96a4f739cf05c246c33d1dbb2f70fadbd107139e9aa2a3e858c6d");
    const visit = vm.room_visit;
    const xs = [_]i32{ 224, 200, 248, 192, 256 };
    const ys = [_]i32{ 368, 384, 368, 344, 360 };
    const goals = [_]i32{ 464, 488, 488, 456, 456 };
    const pcs = [_]usize{ 19, 29, 39, 49, 59 };
    for (xs, ys, 9..) |x, y, slot| {
        const actor = vm.actors[slot];
        try t.expect(actor.present and actor.visible and actor.kind == @as(?u8, 1));
        try t.expect(actor.x == x and actor.y == y and actor.script_speed == @as(?u8, 4));
    }
    vm.local_flags = 1;

    var seen: [5]bool = @splat(false);
    var moved: [5]bool = @splat(false);
    var five_live = false;
    const facings = .{ .down, .right, .left, .down, .down };
    for (0..512) |_| {
        _ = try state.advanceSimulation(.{});
        try t.expect(vm.actor_hold == null and vm.room_visit == visit);
        try t.expect(state.field_state.x == 176 and state.field_state.y == 400 and vm.hero_speed == @as(?u8, 4));
        var active_moves: usize = 0;
        var live_children: usize = 0;
        for (vm.fibers) |child| {
            if (!child.active or child.child_of != @as(?u16, 4)) continue;
            live_children += 1;
            if (child.actor_path) |path| {
                const slot = path.site.slot orelse return error.MissingMotionChildSlot;
                try t.expect(slot >= 9 and slot <= 13);
                const i = slot - 9;
                try t.expect(child.event_index == 0xffff and child.trigger_mask == 0x80 and child.pc == pcs[i]);
                try t.expect(path.site.body == .absolute and vm.actors[slot].script_speed == @as(?u8, 5));
                seen[i] = true;
                active_moves += 1;
            }
        }
        for (xs, ys, goals, 9..) |x, y, goal, slot| {
            const actor = vm.actors[slot];
            try t.expect(actor.x == x and actor.y >= y and actor.y <= goal);
            if (actor.y > y) moved[slot - 9] = true;
        }
        if (!five_live and active_moves == 5 and std.mem.allEqual(bool, &moved, true)) {
            try t.expect(vm.local_flags & 1 != 0 and std.mem.allEqual(bool, &seen, true));
            try t.expectError(error.GameBusy, journey.Snapshot.capture(state));
            five_live = true;
        }
        if (vm.local_flags & 1 == 0 and live_children == 0) {
            try t.expect(five_live);
            inline for (facings, 9..) |facing, slot| {
                // These are the first real instructions after the A04s:
                // A03s at 24/34/44/54/64; all finished A04 paths independently.
                try t.expect(vm.actors[slot].y == goals[slot - 9] and vm.actors[slot].facing == facing);
                try t.expect(vm.actors[slot].script_speed == @as(?u8, 5));
            }
            // Only the parent's A25 PC70 clears the admission flag.
            _ = try state.advanceSimulation(.{});
            try t.expect(vm.local_flags & 1 == 0 and vm.actor_hold == null);
            for (vm.fibers) |f| try t.expect(!f.active or (f.child_of != @as(?u16, 4) and f.event_index != 4));
            return;
        }
    }
    return error.MissingNativeActorRelease;
}

test "field motion compatibility: previous native packet and unclaimed preview grant no direct worker" {
    try support.withBootInput("SUIKODEN_TEST_S2_MOTION_LEGACY", unclaimed);
    try support.withBootInput("SUIKODEN_TEST_S2_CALL_PREVIEW", unclaimed);
}
fn unclaimed(_: std.process.Init, boot: *boot_host.Boot) !void {
    var state = try boot.newState();
    state.bind();
    const vm = if (state.s2_vm) |*v| v else return error.ExpectedS2VM;
    try t.expect(vm.packet.actor_motion == null and !vm.direct_quiet);
    if (vm.packet.actor_paths) |rows| for (rows) |site| try t.expect(!site.isCommand());
}
