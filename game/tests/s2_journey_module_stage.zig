//! Normal S2 field-fiber integration through Boot and Journey.
//! The cold VA01 path uses the retail seed and normal controller input. Other
//! named cases supply explicit trigger preconditions; none executes PARTYIN2.
const std = @import("std");
const boot_host = @import("journey_boot");
const content = @import("journey_content");
const t = std.testing;
const a = t.allocator;
const io = t.io;

fn withBoot(verify: anytype) !void {
    const path = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_STAGE_HOST") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    const pz = try a.dupeSentinel(u8, path, 0);
    defer a.free(pz);
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var envmap = std.process.Environ.Map.init(a);
    defer envmap.deinit();
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const user = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(user);
    try envmap.put("SUIKODEN_USER_DATA", user);
    const init: std.process.Init = .{
        .minimal = .{ .environ = t.environ, .args = std.mem.zeroes(std.process.Args) },
        .arena = &arena,
        .gpa = a,
        .io = io,
        .environ_map = &envmap,
        .preopens = .empty,
    };
    var diag: content.Diagnostic = .{};
    var boot = boot_host.load(init, &.{ "suikoden-journey", pz }, false, &diag) catch |err| {
        std.debug.print("stage host package {s}: {s}\n", .{ diag.path, @errorName(err) });
        return err;
    };
    defer boot.deinit();
    try verify(init, &boot);
}

test "VA01 doorway and tent triggers stage normalized PARTYIN2 but do not run A46" {
    try withBoot(verifyTent);
}
fn verifyTent(_: std.process.Init, boot: *boot_host.Boot) !void {
    var state = try boot.newState();
    state.bind();
    const vm = if (state.s2_vm) |*live| live else return error.ExpectedS2VM;
    try t.expect(state.s2_program_stage != null);
    try t.expectEqualStrings("va01_room_0", vm.current_room.?.room_id);
    try t.expect(state.field_state.x == 392 and state.field_state.y == 304);
    const visits = vm.room_visit;
    const recruit_before = vm.recruit_flags;
    const party_before = state.combat.partyCount();
    try t.expectEqual(@as(usize, 1), party_before);

    // Real e12: native half-cell (44,83), direction 1. No static exit
    // supplies this arrival, and the same-area native default is (112,160).
    vm.story[0] = 0x21;
    vm.story[1] = 0;
    vm.local_flags = 0;
    state.field_state.x = 352;
    state.field_state.y = 664;
    state.field_state.facing = .up;
    _ = try state.advanceSimulation(.{});
    try t.expectEqualStrings("va01_room_1", vm.current_room.?.room_id);
    try t.expectEqualStrings("va01_room_1", state.package.rooms[state.field_state.room].id);
    try t.expect(state.field_state.x == 152 and state.field_state.y == 232);
    try t.expectEqual(visits + 1, vm.room_visit);
    try t.expectEqual(@as(u8, 0), vm.local_flags);

    // e39's genuine background predicate opens A1F. The driver can verify
    // portable material this tick but only e39's resumed opcode can publish.
    vm.local_flags = 0x04;
    _ = try state.advanceSimulation(.{});
    const driver = if (state.s2_program_stage) |*live| live else return error.ExpectedS2StageDriver;
    const session = if (driver.session) |*live| live else return error.ExpectedS2StageSession;
    const pending = session.pending orelse return error.ExpectedS2StageRead;
    const read = pending.read;
    try t.expect(pending.returned == .normalized);
    try t.expect(read.visit == vm.room_visit and read.site.logical == 1 and read.site.event == 39 and read.site.pc == 0);
    try t.expect(read.site.origin.region == 0 and read.site.origin.area == 0);
    try t.expect(read.bank == 1 and read.address.region == 13 and read.address.area == 28);
    try t.expect(vm.fibers[read.fiber].active and vm.fibers[read.fiber].event_index == 39 and vm.fibers[read.fiber].pc == 0);
    try t.expect(vm.local_flags == 0x04 and vm.pendingProgram() == null);
    try t.expectError(error.GameBusy, vm.checkpoint("va01_room_1"));
    try t.expectError(error.MissingS2PendingProgram, driver.publishedFor(vm));
    try t.expectError(error.StaleS2StageRead, session.packageReturned(read, driver.package));
    var copy = session.*;
    try t.expectError(error.WrongS2StageIssuer, copy.resumeStage(read, read.site, read.fiber));
    try t.expectError(error.WrongS2StageIssuer, session.resumeStage(read, read.site, read.fiber ^ 1));
    try t.expect(session.pending.?.returned == .normalized and session.banks[read.bank].content == null);

    _ = try state.advanceSimulation(.{});
    try t.expect(session.pending == null and session.complete == true);
    if (vm.local_flags & 0x08 == 0) {
        try t.expect(vm.fibers[read.fiber].active and vm.fibers[read.fiber].pc == 4);
        _ = try state.advanceSimulation(.{});
    }
    try t.expect(vm.local_flags == 0x0c and vm.pendingProgram() == null);
    try t.expect(std.meta.eql(read, session.banks[read.bank].content.?.read));
    try t.expectEqual(content.s2_staging.Resume.superseded, try session.resumeStage(read, read.site, read.fiber));
    try t.expectError(error.GameBusy, vm.checkpoint("va01_room_1"));

    // Supply the originally authored precondition for e40, not its fiber.
    // A70 writes from the live event, then A46 must stop before e40's A25.
    vm.local_flags |= 0x10;
    _ = try state.advanceSimulation(.{});
    if (vm.pendingProgram() == null) {
        for ([_]u8{ 1, 1, 80, 1 }, 0..) |value, i| {
            try t.expectEqual(@as(?u8, value), vm.program_args[i]);
        }
        try t.expect(vm.program_args[4] == null);
        _ = try state.advanceSimulation(.{});
    }
    const call = vm.pendingProgram() orelse return error.ExpectedS2ProgramCall;
    try t.expectEqualStrings("va01_room_1", call.room_id);
    try t.expect(call.event == 40 and call.pc == 6 and call.buffer == 2 and call.mode == 0);
    const caller = vm.program_caller orelse return error.ExpectedS2ProgramIssuer;
    try t.expect(vm.fibers[caller].active and vm.fibers[caller].event_index == 40 and vm.fibers[caller].pc == 6);
    const published = try driver.publishedFor(vm);
    try t.expect(published.call == call and published.image.selector == 28);
    try t.expectError(error.UnboundS2ProgramResidency, session.programForCall(vm));
    try t.expect(vm.local_flags == 0x1c and vm.pending_party_change == null);
    try t.expectEqual(party_before, state.combat.partyCount());
    try t.expectEqual(recruit_before, vm.recruit_flags);
    const serial = session.serial;
    _ = try state.advanceSimulation(.{});
    try t.expect(std.meta.eql(published, try driver.publishedFor(vm)));
    try t.expectEqual(serial, session.serial);
    try t.expect(vm.fibers[caller].pc == 6 and vm.local_flags == 0x1c);
    try t.expectEqual(party_before, state.combat.partyCount());
    try t.expectEqual(recruit_before, vm.recruit_flags);
    driver.revoke();
    try t.expectError(error.AwaitingS2ProgramStage, driver.publishedFor(vm));
    try t.expectError(error.StaleS2StageRead, session.packageReturned(read, driver.package));
    try t.expect(vm.pendingProgram() == call);
    try t.expectError(error.GameBusy, vm.checkpoint("va01_room_1"));
}

fn openInput(key: []const u8) !std.Io.Dir {
    const path = t.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    return std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
}

fn linkOthers(source: std.Io.Dir, dest: std.Io.Dir, except: []const u8) !void {
    var it = source.iterate();
    while (try it.next(io)) |entry| {
        if (std.mem.eql(u8, entry.name, except)) continue;
        const p = try source.realPathFileAlloc(io, entry.name, a);
        defer a.free(p);
        try dest.symLink(io, p, entry.name, .{ .is_directory = entry.kind == .directory });
    }
}

fn reject(dir: std.Io.Dir, cause: anyerror) !void {
    var d: content.Diagnostic = .{};
    if (content.Bundle.loadNative(a, io, dir, &d)) |b| {
        var bad = b;
        defer bad.deinit();
        return error.AcceptedMissingS2ProgramMaterial;
    } else |got| {
        try t.expectEqual(cause, got);
        try t.expectEqualStrings("field/s2_party_setup.bin", d.path);
    }
}

test "claimed S2 setup is not reconstructed from the catalogue when absent or changed" {
    var real = try openInput("SUIKODEN_TEST_S2_STAGE_HOST");
    defer real.close(io);
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try linkOthers(real, tmp.dir, "field");
    var source = try real.openDir(io, "field", .{ .iterate = true });
    defer source.close(io);
    var target = try tmp.dir.createDirPathOpen(io, "field", .{});
    defer target.close(io);
    const filename = "s2_party_setup.bin";
    try linkOthers(source, target, filename);
    try reject(tmp.dir, error.FileNotFound);
    const material = try source.readFileAlloc(io, filename, a, .limited(129));
    defer a.free(material);
    try t.expectEqual(@as(usize, 128), material.len);
    material[48] ^= 1;
    try target.writeFile(io, .{ .sub_path = filename, .data = material });
    try reject(tmp.dir, error.S2PartySetupMismatch);
}

test "old genuine S2 registry or preview does not implicitly publish a portable stage" {
    for ([_][]const u8{ "SUIKODEN_TEST_S2_STAGE_OLD", "SUIKODEN_TEST_S2_CALL_PREVIEW" }) |key| {
        var dir = try openInput(key);
        defer dir.close(io);
        var d: content.Diagnostic = .{};
        var b = try content.Bundle.loadNative(a, io, dir, &d);
        defer b.deinit();
        try t.expect(b.data.isSuikoden2() and b.s2_events != null and b.s2_program_package == null);
        try t.expect(b.s2_events.?.camera_pans == null);
        if (b.s2_events.?.program_calls) |r| try t.expect(r.setup_sha256 == null);
    }
}

test "unaltered retail VA01 cold opening agrees through the older first blocked pan" {
    try withBoot(verifyCold);
}

fn verifyCold(init: std.process.Init, current: *boot_host.Boot) !void {
    const path = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_STAGE_OLD") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    const pz = try a.dupeSentinel(u8, path, 0);
    defer a.free(pz);
    var d: content.Diagnostic = .{};
    var old = try boot_host.load(init, &.{ "suikoden-journey", pz }, false, &d);
    defer old.deinit();
    var before = try old.newState();
    var after = try current.newState();
    before.bind();
    after.bind();
    const previous = &before.s2_vm.?;
    const live = &after.s2_vm.?;
    try t.expect(!previous.portable_stages and live.portable_stages);
    try t.expectEqualStrings("va01_room_0", live.current_room.?.room_id);
    const native = live.current_room.?.events[18];
    try t.expect(native.trigger_mask == 1 and std.mem.eql(u8, native.predicate_hex, "040001ff"));
    try t.expectEqualStrings("1c002e03", native.script_hex[14..22]);
    var at_opcode = false;
    for (0..40) |_| {
        _ = try before.advanceSimulation(.{});
        _ = try after.advanceSimulation(.{});
        try t.expectEqual(before.mode, after.mode);
        try t.expectEqual(before.field_state.x, after.field_state.x);
        try t.expectEqual(before.field_state.y, after.field_state.y);
        try t.expectEqual(before.combat.partyCount(), after.combat.partyCount());
        try t.expectEqual(before.combat.progress.money, after.combat.progress.money);
        try t.expectEqual(previous.story, live.story);
        try t.expectEqual(previous.local_flags, live.local_flags);
        try t.expectEqual(previous.recruit_flags, live.recruit_flags);
        try t.expect(!live.unsaved_stage and live.pendingProgram() == null);
        var stopped = false;
        for (&previous.fibers, &live.fibers) |*b, *c| {
            if (at_opcode and live.packet.camera_pans != null and b.event_index == 18 and !b.active and b.pc == 8) {
                // The old package stops on A1C. A newly normalized one now
                // owns its issued phase 0, with no movement or tail yet.
                try t.expect(c.active and c.event_index == 18 and c.pc == 7 and c.camera_pan.?.remaining == 736);
                stopped = true;
                continue;
            }
            try t.expect(b.active == c.active and b.event_index == c.event_index and b.pc == c.pc and b.wait_ticks == c.wait_ticks);
            if (c.event_index != 18) continue;
            if (at_opcode and !c.active and c.pc == 8) stopped = true;
            if (c.active and c.pc == 7) at_opcode = true;
        }
        if (stopped) {
            // Source e18 A24 02 precedes A1C; subsequent A36 01 80
            // and the A0C at PC20 have not run. Neither package invents it.
            try t.expect(live.local_flags & 2 != 0 and live.story[0] == 0 and live.story[1] == 0);
            try t.expectEqualStrings("va01_room_0", live.current_room.?.room_id);
            return;
        }
    }
    return error.MissingS2ColdProgressionBoundary;
}

test "normal cold VA01 pan advances original field and viewport on the same Journey" {
    try withBoot(verifyColdPan);
}

fn runningFiber(vm: anytype, event: u16) ?usize {
    for (vm.fibers, 0..) |f, i| if (f.active and f.event_index == event) return i;
    return null;
}

fn verifyColdPan(_: std.process.Init, boot: *boot_host.Boot) !void {
    if (boot.bundle.s2_events.?.camera_pans == null) return error.SkipZigTest;
    var state = try boot.newState(); // no modified seed, controller, flags, origin, or PC
    state.bind();
    const vm = &state.s2_vm.?;
    const room = state.package.rooms[state.field_state.room];
    try t.expectEqualStrings("va01_room_0", room.id);
    try t.expect(room.width == 960 and room.height == 960);
    const first_camera = state.fieldCamera();
    const visit = vm.room_visit;
    const money = state.combat.progress.money;
    const party = state.combat.partyCount();
    var issuer: ?usize = null;
    for (0..50) |_| {
        _ = try state.advanceSimulation(.{});
        if (runningFiber(vm, 18)) |i| if (vm.fibers[i].camera_pan != null) {
            issuer = i;
            break;
        };
    }
    const f = &vm.fibers[issuer orelse return error.ColdPanNotIssued];
    try t.expect(f.pc == 7 and f.camera_block == null and f.camera_pan.?.remaining == 736);
    try t.expect(vm.cameraScroll().?.x == 232 and vm.cameraScroll().?.y == 168);
    try t.expectEqual(first_camera, state.fieldCamera());
    try t.expectError(error.GameBusy, vm.checkpoint(room.id));
    for (1..737) |n| {
        _ = try state.advanceSimulation(.{});
        const y: i16 = @intCast(168 + n / 2);
        try t.expectEqual(y, vm.cameraScroll().?.y);
        try t.expectEqual(first_camera.x, state.fieldCamera().x);
        try t.expectEqual(first_camera.y - @as(f32, @floatFromInt(n / 2)), state.fieldCamera().y);
        if (n < 736) try t.expect(f.active and f.pc == 7 and f.camera_pan.?.remaining == 736 - n);
    }
    try t.expect(f.active and f.pc == 11 and f.camera_pan == null and vm.cameraScroll().?.y == 536);
    try t.expect(state.field_state.x == 392 and state.field_state.y == 304 and state.combat.partyCount() == party and state.combat.progress.money == money);
    try t.expect(vm.room_visit == visit and state.mode == .field);
    var onward: usize = 0;
    while (vm.room_visit == visit and onward < 16) : (onward += 1) _ = try state.advanceSimulation(.{});
    // Existing port dispatches; not evidence of native fade timing.
    try t.expectEqual(@as(usize, 4), onward);
    try t.expectEqualStrings("va01_room_1", vm.current_room.?.room_id);
    try t.expect(state.field_state.x == 152 and state.field_state.y == 224 and vm.room_visit == visit + 1);
    try t.expectEqual(party, state.combat.partyCount());
    try t.expectEqual(money, state.combat.progress.money);
    // New scene reset followed by its real init e1 A2C, not the old
    // outdoor pan carried into a different map.
    try t.expectEqual(state.s2FollowView().?.scroll, vm.cameraScroll().?);
    var screens: usize = 0;
    for (0..600) |_| {
        if (vm.active_choice != null) break;
        const confirm = vm.active_dialogue != null;
        _ = try state.advanceSimulation(.{ .menu = .{ .field = .{ .action = confirm } } });
        if (confirm) screens += 1;
    }
    const choice = vm.active_choice orelse return error.MissingS2AuthoredChoice;
    try t.expect(choice.count == 2 and choice.cursor == 0 and screens > 0);
    try t.expect(std.mem.indexOf(u8, choice.options[1], "sleep") != null);
    try t.expect(vm.fibers[choice.owner_fiber].event_index == 10 and vm.fibers[choice.owner_fiber].pc == 244);
    _ = try state.advanceSimulation(.{ .menu = .{ .field = .{ .direction = .down } } });
    try t.expect(vm.active_choice.?.cursor == 1);
    _ = try state.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try t.expect(vm.active_choice == null and vm.last_choice == 1);
    const issuing = &vm.fibers[choice.owner_fiber];
    for (0..128) |_| {
        if (!issuing.active) break;
        _ = try state.advanceSimulation(.{ .menu = .{ .field = .{ .action = vm.active_dialogue != null } } });
    }
    // The Sleep arm did finish. Its slot-0 A05 choreography writes a VM
    // actor, not the field hero which supplies the next authored predicate.
    // Do not put the hero on the bed or issue e37/A46 on the player's behalf.
    const tent = vm.current_room.?;
    try t.expectEqualStrings("0500", tent.events[10].script_hex[323 * 2 .. 325 * 2]);
    try t.expect(issuing.event_index == 10 and !issuing.active and issuing.pc == 437);
    try t.expect(tent.events[37].trigger_mask == 1);
    try t.expectEqualStrings("0110100210100900030020040080ff", tent.events[37].predicate_hex);
    for (0..2) |_| {
        _ = try state.advanceSimulation(.{});
        try t.expect(vm.room_visit == visit + 1 and state.mode == .field);
        try t.expect(vm.story[0] == 0x21 and vm.story[1] == 0 and vm.local_flags == 0);
        try t.expect(state.field_state.x == 152 and state.field_state.y == 224);
        try t.expect(runningFiber(vm, 37) == null and runningFiber(vm, 39) == null and runningFiber(vm, 40) == null);
        try t.expect(vm.pendingProgram() == null and vm.pending_battle == null);
        try t.expectEqual(party, state.combat.partyCount());
        try t.expectEqual(money, state.combat.progress.money);
    }
    std.debug.print("CAMERA cold VA01/0 e18 736 updates y168→536; tent at (152,224); actual Sleep e10 ended PC437/flag21, field hero outside e37 bed cell (16,16), no party call\n", .{});
}

test "normal VD19 side pan uses real event and camera without synthetic acknowledgments" {
    try withBoot(verifySidePan);
}

fn verifySidePan(_: std.process.Init, boot: *boot_host.Boot) !void {
    if (boot.bundle.s2_events.?.camera_pans == null or boot.bundle.s2_events.?.findRoom("vd19_room_0") == null) return error.SkipZigTest;
    var state = try boot.newState();
    state.bind();
    const id = "vd19_room_0";
    const index = state.package.roomIndex(id) orelse return error.MissingS2Room;
    const room = state.package.rooms[index];
    try t.expect(room.width == 1920 and room.height == 1920 and room.canStand(616, 456));
    // Controlled non-cold room-entry precondition, not a claimed campaign
    // route. Both the actual field and its VM bind this real scene normally.
    state.field_state.enterRoom(index, .{ .x = 616, .y = 456 });
    const vm = &state.s2_vm.?;
    vm.enterRoomAt(id, .{ .entry_view = state.s2FollowView(), .hero_x = state.field_state.x, .hero_y = state.field_state.y, .hero_facing = state.field_state.facing });
    try t.expect(vm.cameraScroll() == null);
    const e = vm.current_room.?.events[55];
    try t.expect(e.trigger_mask == 0x80 and std.mem.eql(u8, e.predicate_hex, "1d0301ff") and std.mem.eql(u8, e.script_hex, "1c010903640301fffe"));
    vm.temp_flags[3] = 1; // actual trigger; never install a fiber or inject a PC
    _ = try state.advanceSimulation(.{});
    const f = &vm.fibers[runningFiber(vm, 55) orelse return error.MissingSidePan];
    try t.expect(f.pc == 0 and f.camera_pan.?.remaining == 144 and vm.cameraScroll().?.x == 456 and vm.cameraScroll().?.y == 320);
    const camera = state.fieldCamera();
    try t.expect(camera.x == -360 and camera.y == -240);
    for (1..145) |n| {
        _ = try state.advanceSimulation(.{});
        try t.expectEqual(@as(i16, @intCast(320 - (n + 1) / 2)), vm.cameraScroll().?.y);
        try t.expect(vm.temp_flags[3] == 1);
    }
    try t.expect(f.active and f.camera_pan == null and f.pc == 4);
    try t.expect(state.fieldCamera().x == -360 and state.fieldCamera().y == -168);
    _ = try state.advanceSimulation(.{});
    try t.expect(!f.active and vm.temp_flags[3] == 0 and vm.cameraScroll().?.y == 248);
    try t.expect(state.field_state.x == 616 and state.field_state.y == 456);
    try t.expectError(error.GameBusy, vm.checkpoint(id)); // manual mode survives completion
    std.debug.print("CAMERA VD19/0 e55 pc0→4→FFFE: y320→248, port −240→−168, 144 updates, own A64 cleared bit once\n", .{});
}
