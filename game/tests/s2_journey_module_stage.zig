//! Normal S2 field-fiber integration through Boot and Journey.
//! The cold VA01 path uses the retail seed and normal controller input. Other
//! named cases supply explicit trigger preconditions. No original code is executed.
const std = @import("std");
const boot_host = @import("journey_boot");
const content = @import("journey_content");
const t = std.testing;
const a = t.allocator;
const io = t.io;

fn withBoot(verify: anytype) !void {
    return withBootInput("SUIKODEN_TEST_S2_STAGE_HOST", verify);
}
pub fn withBootInput(key: []const u8, verify: anytype) !void {
    const path = t.environ.getAlloc(a, key) catch |err| switch (err) {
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

test "VA01 doorway and tent triggers stage normalized PARTYIN2 without completing A46" {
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

pub fn openInput(key: []const u8) !std.Io.Dir {
    const path = t.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    return std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
}

pub fn linkOthers(source: std.Io.Dir, dest: std.Io.Dir, except: []const u8) !void {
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
    return verifyColdPanCase(boot, false);
}

test "VA01 live owned Riou meeting A73 floor keeps XP and HP; independent Jowy still holds" {
    try withBoot(verifyColdFloorAlreadyMet);
}

fn verifyColdFloorAlreadyMet(_: std.process.Init, boot: *boot_host.Boot) !void {
    return verifyColdPanCase(boot, true);
}

fn verifyColdPanCase(boot: *boot_host.Boot, already_met: bool) !void {
    if (boot.bundle.s2_events.?.camera_pans == null or
        (already_met and boot.bundle.s2_events.?.level_floors == null)) return error.SkipZigTest;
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
    while (vm.room_visit == visit and onward < 256) : (onward += 1) _ = try state.advanceSimulation(.{});
    // Old camera-only packets preserve the four-tick portable boundary.
    // Qualified actor timing can change this relative frame count; the native
    // warp target and one visit transition are the contract, not fade parity.
    if (vm.packet.actor_paths == null) try t.expectEqual(@as(usize, 4), onward);
    try t.expectEqualStrings("va01_room_1", vm.current_room.?.room_id);
    try t.expect(state.field_state.x == 152 and state.field_state.y == 224 and vm.room_visit == visit + 1);
    try t.expectEqual(party, state.combat.partyCount());
    try t.expectEqual(money, state.combat.progress.money);
    // New scene reset followed by its real init e1 A2C, not the old
    // outdoor pan carried into a different map.
    try t.expectEqual(state.s2FollowView().?.scroll, vm.cameraScroll().?);
    if (already_met) return verifyAlreadyMetColdFloor(&state, vm);
    if (vm.packet.level_floors != null)
        try verifyColdLevelFloors(&state, vm);
    var screens: usize = 0;
    var placed = false;
    var outside_fork: ForkWitness = .{};
    for (0..4096) |_| {
        if (vm.active_choice != null) break;
        const confirm = vm.active_dialogue != null;
        _ = try state.advanceSimulation(.{ .menu = .{ .field = .{ .action = confirm } } });
        if (confirm) screens += 1;
        if (vm.packet.actor_paths != null) {
            if (runningFiber(vm, 10) != null and state.field_state.x == 96 and state.field_state.y == 136 and state.field_state.facing == .down)
                placed = true;
            outside_fork.observe(vm, 10, 126, .{ 128, 141 });
        }
    }
    const choice = vm.active_choice orelse {
        std.debug.print("before prompt: room={s} hero=({d},{d}) flags={x}/{x} blocker={?s} actor8=({d},{d},kind={any},visible={})\n", .{ vm.current_room.?.room_id, state.field_state.x, state.field_state.y, vm.story[0], vm.local_flags, if (vm.actor_hold) |h| @errorName(h) else null, vm.actors[8].x, vm.actors[8].y, vm.actors[8].kind, vm.actors[8].visible });
        for (&vm.fibers, 0..) |*c, i| if (c.active) std.debug.print("slot{d} descriptor={d}/{any} pc{d} op={any} path-step={any}, phase={?s}, hold={?s}\n", .{ i, c.event_index, c.child_of, c.pc, c.peekByte(c.pc), if (c.actor_path) |p| @as(?usize, p.cursor) else null, if (c.actor_path) |p| @tagName(p.phase) else null, if (c.actor_hold) |h| @errorName(h) else null });
        return error.MissingS2AuthoredChoice;
    };
    try t.expect(choice.count == 2 and choice.cursor == 0 and screens > 0);
    try t.expect(std.mem.indexOf(u8, choice.options[1], "sleep") != null);
    try t.expect(vm.fibers[choice.owner_fiber].event_index == 10 and vm.fibers[choice.owner_fiber].pc == 244);
    if (vm.packet.actor_paths != null) {
        try t.expect(placed and outside_fork.complete());
        try t.expect(state.field_state.x == 128 and state.field_state.y == 152);
    }
    _ = try state.advanceSimulation(.{ .menu = .{ .field = .{ .direction = .down } } });
    try t.expect(vm.active_choice.?.cursor == 1);
    _ = try state.advanceSimulation(.{ .menu = .{ .field = .{ .action = true } } });
    try t.expect(vm.active_choice == null and vm.last_choice == 1);
    const issuing = &vm.fibers[choice.owner_fiber];
    if (vm.packet.actor_paths != null)
        return verifySleepHandoff(&state, vm, issuing, visit + 1, money, party);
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

// Follow the actual cold e10 prefix without any default field RNG. The
// second half explicitly lends a diagnostic BIOS state; it is not cold
// New Game's unknown RNG state and is not used by the subsequent route.
fn verifyColdLevelFloors(state: anytype, vm: anytype) !void {
    const room = vm.current_room.?;
    const old_hero = state.combat.ownedMember(0);
    const old_formation = state.combat.formation;
    const old_roster = state.roster;
    const party_before = state.combat.partyCount();
    const has_source = state.s2_growth.?.initial.random_origin != null;
    if (has_source) try t.expect(state.s2_random.status == .missing_title_return and !state.s2_random.unsaved() and state.s2_random.entry == null);
    const cid80 = state.s2_growth.?.initial.actor(80).?;
    try t.expect(old_hero.level == 1 and old_hero.member.hp == 24 and old_hero.member.max_hp == 24);
    try t.expect(cid80.level == 1 and cid80.current_hp == 20 and state.s2_growth.?.prejoin(&state.combat, &state.roster, vm, 80) == null);
    try t.expectEqualStrings("730102735002", room.events[10].script_hex[26..38]);
    for (0..128) |_| {
        _ = try state.advanceSimulation(.{});
        if (vm.level_hold != null) break;
    }
    const f = &vm.fibers[runningFiber(vm, 10) orelse return error.MissingS2NativeLevelFiber];
    try t.expectEqual(@as(?anyerror, error.UnboundS2FieldDraws), vm.level_hold);
    try t.expect(f.active and f.pc == 13 and f.peekByte(f.pc) == 0x73);
    try t.expect(std.meta.eql(old_hero, state.combat.ownedMember(0)));
    try t.expect(!state.s2_growth.?.dirty() and state.s2_growth.?.prejoin(&state.combat, &state.roster, vm, 80) == null);
    try t.expectError(error.GameBusy, vm.checkpoint(room.room_id));
    // A held retry is stable and does not retire the original A73.
    _ = try state.advanceSimulation(.{});
    try t.expect(f.active and f.pc == 13 and vm.level_hold != null and vm.level_hold.? == @as(anyerror, error.UnboundS2FieldDraws));
    try t.expect(std.meta.eql(old_hero, state.combat.ownedMember(0)));
    var wrong: boot_host.LevelDraws = .{ .values = &.{0} };
    _ = try state.advanceSimulation(.{ .s2_level_draws = &wrong });
    try t.expect(f.active and f.pc == 13 and wrong.cursor == 0 and vm.level_hold != null and vm.level_hold.? == @as(anyerror, error.UnboundS2FieldDraws));
    try t.expect(std.meta.eql(old_hero, state.combat.ownedMember(0)));

    var diagnostic_bios: boot_host.LevelDraws = .{ .bios_state = 0x12345678 };
    for (0..8) |_| {
        _ = try state.advanceSimulation(.{ .s2_level_draws = &diagnostic_bios });
        if (diagnostic_bios.cursor == 16) break;
    }
    try t.expect(vm.level_hold == null and f.active and f.pc >= 19);
    try t.expectEqual(@as(usize, 16), diagnostic_bios.cursor);
    try t.expectEqual(@as(?u32, 1319521704), diagnostic_bios.bios_state);
    if (has_source) try t.expect(state.s2_random.status == .missing_title_return and state.s2_random.unsaved() and state.s2_random.entry == null);
    const riou = state.combat.ownedMember(0);
    const jowy = (state.s2_growth.?.prejoin(&state.combat, &state.roster, vm, 80) orelse return error.MissingS2UnformedJowy).owned;
    try t.expectEqualStrings("hero", riou.member.id);
    try t.expectEqualStrings("jowy", jowy.member.id);
    try expectLevelTwo(riou, 32, .{ 17, 16, 15, 16, 18, 16, 18 });
    try expectLevelTwo(jowy, 28, .{ 16, 18, 16, 16, 18, 17, 16 });
    try t.expect(state.s2_growth.?.dirty() and std.meta.eql(old_formation, state.combat.formation) and std.meta.eql(old_roster, state.roster));
    try t.expectEqual(party_before, state.combat.partyCount());
    try t.expect(vm.pending_party_change == null and vm.pendingProgram() == null);
    try t.expectError(error.GameBusy, vm.checkpoint(room.room_id));
    try t.expectError(error.GameBusy, @import("journey").Snapshot.capture(state));
    std.debug.print("A73 VA01/1 e10 PC13 holds with no BIOS state; explicit diagnostic cursor only: 16 draws, Riou L2 HP32 / unformed Jowy L2 HP28, no formation or save\n", .{});
}

fn verifyAlreadyMetColdFloor(state: anytype, vm: anytype) !void {
    const room = vm.current_room.?;
    // Controlled incoming numerical fixture on the actual existing hero
    // owner. Do not claim a previous battle or change slots/formation.
    const active = state.combat.progress.party.slot(0);
    var fixture = state.combat.reserveMember(active);
    try t.expectEqualStrings("hero", fixture.owned.member.id);
    fixture.owned.level = 3;
    fixture.owned.experience = 412;
    fixture.owned.member.hp = 27;
    fixture.owned.member.max_hp = 36;
    fixture.owned.stats.attack = 21;
    state.combat.putRosterMember(active, fixture);
    const owned = state.combat.ownedMember(0);
    try t.expect(owned.level == 3 and owned.experience == 412 and owned.member.hp == 27 and owned.stats.attack == 21);
    const formation = state.combat.formation;
    const roster = state.roster;
    try t.expectEqualStrings("730102735002", room.events[10].script_hex[26..38]);
    for (0..128) |_| {
        _ = try state.advanceSimulation(.{}); // no RNG cursor for either request
        if (vm.level_hold != null) break;
    }
    const f = &vm.fibers[runningFiber(vm, 10) orelse return error.MissingS2NativeLevelFiber];
    try t.expectEqual(@as(?anyerror, error.UnboundS2FieldDraws), vm.level_hold);
    try t.expect(f.active and f.pc == 16 and f.peekByte(f.pc) == 0x73);
    for (0..2) |_| {
        try t.expect(std.meta.eql(owned, state.combat.ownedMember(0)));
        try t.expect(state.combat.partyCount() == 1 and std.meta.eql(formation, state.combat.formation) and std.meta.eql(roster, state.roster));
        try t.expect(!state.s2_growth.?.dirty() and state.s2_growth.?.prejoin(&state.combat, &state.roster, vm, 80) == null);
        try t.expect(vm.pending_party_change == null and vm.pendingProgram() == null);
        _ = try state.advanceSimulation(.{});
        try t.expect(f.active and f.pc == 16);
        try t.expectEqual(@as(?anyerror, error.UnboundS2FieldDraws), vm.level_hold);
    }
    try t.expectError(error.GameBusy, vm.checkpoint(room.room_id));
    std.debug.print("A73 VA01/1 e10: live Riou L3 EXP412 HP27/36 unchanged with no cursor; next CID80 holds at PC16\n", .{});
}

fn expectLevelTwo(actor: anytype, hp: u16, expected: [7]u16) !void {
    const stats = actor.stats;
    try t.expect(actor.level == 2 and actor.experience == 0 and actor.member.hp == hp and actor.member.max_hp == hp);
    try t.expectEqual(expected, [7]u16{ stats.attack, stats.magic, stats.skill, stats.defense, stats.magic_defense, stats.speed, stats.luck });
    try t.expectEqual([4]u16{ 2, 0, 0, 0 }, actor.member.rune_charges);
    try t.expectEqual([4]u16{ 2, 0, 0, 0 }, actor.member.max_rune_charges);
}

test "VI12 source floor cannot grow an unowned nonopening CID or clear its authored tail" {
    try withBoot(verifyNonOpeningLevelHold);
}

fn verifyNonOpeningLevelHold(_: std.process.Init, boot: *boot_host.Boot) !void {
    const id = "vi12_room_1";
    const packet = boot.bundle.s2_events.?;
    if (packet.level_floors == null or packet.findRoom(id) == null) return error.SkipZigTest;
    var state = try boot.newState();
    state.bind();
    const index = state.package.roomIndex(id) orelse return error.MissingVi12;
    // Controlled visit at a walkable point. e39 is a background flag
    // predicate, not a positional check. No injected fiber or PC.
    try t.expect(state.package.rooms[index].canStand(32, 32));
    state.field_state.enterRoom(index, .{ .x = 32, .y = 32 });
    const vm = &state.s2_vm.?;
    vm.enterRoomAt(id, .{ .entry_view = state.s2FollowView(), .hero_x = 32, .hero_y = 32, .hero_facing = state.field_state.facing });
    const e = vm.current_room.?.events[39];
    try t.expect(e.trigger_mask == 0x80 and std.mem.eql(u8, e.predicate_hex, "0320800421010413800604ff"));
    try t.expectEqualStrings("730a222504fffefffe", e.script_hex);
    vm.story[0x20] |= 0x80;
    vm.story[0x21] &= ~@as(u8, 1);
    vm.story[0x13] &= ~@as(u8, 0x80);
    vm.local_flags = 0x04;
    const valid_hero = state.combat.ownedMember(0);
    var diagnostic_bios: boot_host.LevelDraws = .{ .bios_state = 0x12345678 };
    for (0..2) |_| {
        _ = try state.advanceSimulation(.{ .s2_level_draws = &diagnostic_bios });
        const f = &vm.fibers[runningFiber(vm, 39) orelse return error.MissingVi12LevelFiber];
        try t.expect(f.pc == 0 and f.peekByte(f.pc) == 0x73);
        try t.expect(vm.level_hold != null and vm.local_flags == 0x04);
        try t.expect(diagnostic_bios.cursor == 0 and diagnostic_bios.bios_state == 0x12345678);
        try t.expect(state.combat.partyCount() == 1 and std.meta.eql(valid_hero, state.combat.ownedMember(0)));
    }
    try t.expectError(error.GameBusy, vm.checkpoint(id));
}

// A31 owns structural slots, not another event row. Observe the actual parent,
// immutable child start PCs and active first instructions from successive host frames.
const ForkWitness = struct {
    parent: bool = false,
    starts: [2]bool = .{ false, false },

    fn observe(self: *ForkWitness, vm: anytype, event: u16, pc: usize, starts: [2]usize) void {
        if (runningFiber(vm, event)) |idx| {
            const f = &vm.fibers[idx];
            if (f.pc == pc and f.fork != null) self.parent = true;
        }
        for (&vm.fibers) |*child| {
            if (!child.active or child.event_index != 0xffff or child.child_of != event) continue;
            for (starts, 0..) |start, j| {
                if (child.pc == start and child.actor_path != null) self.starts[j] = true;
            }
        }
    }

    fn complete(self: ForkWitness) bool {
        return self.parent and self.starts[0] and self.starts[1];
    }
};

fn verifySleepHandoff(state: anytype, vm: anytype, issuing: anytype, visit: u64, money: anytype, party: usize) !void {
    const room = vm.current_room.?;
    try t.expectEqualStrings("va01_room_1", room.room_id);
    const sleep = room.events[10].script_hex;
    try t.expectEqualStrings("02000c11", sleep[29 * 2 .. 33 * 2]);
    try t.expectEqualStrings("3102", sleep[126 * 2 .. 128 * 2]);
    try t.expectEqualStrings("3102", sleep[321 * 2 .. 323 * 2]);
    try t.expectEqualStrings("0500", sleep[323 * 2 .. 325 * 2]);
    try t.expectEqualStrings("0110100210100900030020040080ff", room.events[37].predicate_hex);
    try t.expectEqualStrings("1f020d1c2408fffefffe", room.events[39].script_hex);
    try t.expectEqualStrings("7004010150014602002510fffefffe", room.events[40].script_hex);

    const wake = room.events[37].script_hex;
    try t.expectEqualStrings("3102", wake[83 * 2 .. 85 * 2]);
    try t.expectEqualStrings("0508", wake[104 * 2 .. 106 * 2]);
    try t.expectEqualStrings("480008", wake[121 * 2 .. 124 * 2]);

    const session = &state.s2_program_stage.?.session.?;
    const published = session.banks[1].content orelse return error.ExpectedS2EarlyStagePublication;
    const serial = session.serial;
    try t.expect(session.complete == true and session.pending == null and published.returned == .normalized);
    try t.expect(published.read.visit == visit and published.read.site.logical == 1 and published.read.site.event == 13 and published.read.site.pc == 0);
    try t.expect(published.read.bank == 1 and published.read.address.region == 13 and published.read.address.area == 28);
    try t.expect(published.returned.normalized.selector == 28);

    if (vm.packet.actor_effects != null)
        return verifySleepEffects(state, vm, issuing, visit, money, party, session, published, serial);

    var sleep_fork: ForkWitness = .{};
    var wake_fork: ForkWitness = .{};
    var reached_bed = false;
    var tent37_admitted = false;
    var cached_e39 = false;
    var frames: usize = 0;
    while (vm.actor_hold == null and frames < 4096) : (frames += 1) {
        _ = try state.advanceSimulation(.{ .menu = .{ .field = .{ .action = vm.active_dialogue != null } } });
        try t.expect(vm.pendingProgram() == null and vm.pending_battle == null and vm.room_visit == visit);
        sleep_fork.observe(vm, 10, 321, .{ 323, 356 });
        wake_fork.observe(vm, 37, 83, .{ 85, 104 });
        // The physical bed point and authored flags must exist before e37
        // places the same hero again. A recycled event slot isn't a failure.
        if (!tent37_admitted and state.field_state.x == 128 and state.field_state.y == 128 and state.field_state.facing == .down and
            vm.story[0] == 0x21 and vm.story[1] == 0 and vm.local_flags == 0) reached_bed = true;
        if (runningFiber(vm, 37) != null) {
            try t.expect(reached_bed);
            tent37_admitted = true;
        }
        // e13 already established this exact bank. e39 consumes its A1F
        // as a cache hit before its own A24, with no new request or return.
        try t.expect(session.pending == null and session.serial == serial);
        if (runningFiber(vm, 39)) |i| {
            if (vm.fibers[i].pc == 4 and vm.local_flags & 8 == 0) cached_e39 = true;
        }
    }
    if (vm.actor_hold == null) {
        std.debug.print("cold Sleep limit {d}: e10 pc={d}, hero=({d},{d}), fork={any}/{any}, bed={}, e37={}, e39-cache={}, story={x}/{x}, local={x}\n", .{ frames, issuing.pc, state.field_state.x, state.field_state.y, sleep_fork, wake_fork, reached_bed, tent37_admitted, cached_e39, vm.story[0], vm.story[1], vm.local_flags });
    }
    try t.expect(sleep_fork.complete() and wake_fork.complete() and reached_bed and tent37_admitted and cached_e39);
    try t.expectEqual(@as(?anyerror, error.UnboundS2ForkChildOpcode), vm.actor_hold);
    const parent = &vm.fibers[runningFiber(vm, 37) orelse return error.ExpectedS2BedWait];
    try t.expect(parent.pc == 83 and parent.fork != null);
    var held_slot: ?usize = null;
    var separate_hero_path = false;
    for (&vm.fibers, 0..) |*f, slot| {
        if (!f.active or f.child_of != 37) continue;
        try t.expect(f.event_index == 0xffff);
        if (f.pc == 85 and f.actor_path != null) separate_hero_path = true;
        if (f.pc != 121) continue;
        try t.expectEqual(@as(?anyerror, error.UnboundS2ForkChildOpcode), f.actor_hold);
        try t.expect(f.actor_path == null);
        try t.expect(held_slot == null);
        held_slot = slot;
    }
    const slot = held_slot orelse return error.ExpectedS2TentChildHold;
    try t.expect(separate_hero_path and state.field_state.x == 120 and state.field_state.y == 128);
    try t.expect(vm.story[0] == 0x21 and vm.story[1] == 0 and vm.local_flags == 0x0f);
    try t.expect(std.meta.eql(published, session.banks[1].content.?));
    try t.expect(vm.pendingProgram() == null and vm.pending_party_change == null and state.mode == .field);
    try t.expectEqual(party, state.combat.partyCount());
    try t.expectEqual(money, state.combat.progress.money);

    _ = try state.advanceSimulation(.{});
    const child = &vm.fibers[slot];
    try t.expect(vm.room_visit == visit and child.active and child.event_index == 0xffff and child.child_of == 37 and child.pc == 121);
    try t.expectEqual(@as(?anyerror, error.UnboundS2ForkChildOpcode), child.actor_hold);
    try t.expect(session.serial == serial and std.meta.eql(published, session.banks[1].content.?));
    try t.expect(vm.pendingProgram() == null and vm.pending_party_change == null and vm.pending_battle == null);
    try t.expectError(error.GameBusy, vm.checkpoint("va01_room_1"));
    std.debug.print("COLD VA01 Sleep: bed (128,128), e39 reused e13 PARTYIN2, child PC121 held; no A46\n", .{});
}
// The qualified A48 packet extends the same unmodified cold Sleep route.
// The first observed terminal hold is e40/6. Require its original caller
// after both releases, never execute the module or treat art as recruitment.
fn verifySleepEffects(state: anytype, vm: anytype, issuing: anytype, visit: u64, money: anytype, party: usize, session: anytype, published: anytype, serial: u64) !void {
    const room = vm.current_room.?;
    const wake = room.events[37].script_hex;
    try t.expectEqualStrings("48010003", wake[70 * 2 ..][0..8]);
    try t.expectEqualStrings("48010802", wake[76 * 2 ..][0..8]);
    try t.expectEqualStrings("480000", wake[80 * 2 ..][0..6]);
    try t.expectEqualStrings("480008", wake[121 * 2 ..][0..6]);

    // Before the Sleep choice, e10 has opened preset 8 on physical slot
    // 10. This is the live prior that the chosen arm closes at PC423.
    const sleep_npc = vm.effects[10].handle orelse return error.MissingS2SleepEffectPrior;
    try t.expect(sleep_npc.preset == 8 and sleep_npc.issued != 0 and sleep_npc.key.visit == visit and sleep_npc.key.slot == 10);
    try t.expectEqualStrings("48000a", room.events[10].script_hex[423 * 2 ..][0..6]);
    var sleep_fork: ForkWitness = .{};
    var wake_fork: ForkWitness = .{};
    var reached_bed = false;
    var tent_admitted = false;
    var stage_cache = false;
    var sleep_close = false;
    var hero_issue: ?u64 = null;
    var npc_issue: ?u64 = null;
    var hero_close = false;
    var child_close_slot: ?usize = null;
    var child_closed = false;
    var source_part = false;
    var frames: usize = 0;
    while (frames < 6144) : (frames += 1) {
        _ = try state.advanceSimulation(.{ .menu = .{ .field = .{ .action = vm.active_dialogue != null } } });
        try t.expect(vm.pending_battle == null and vm.pending_party_change == null and vm.room_visit == visit);
        sleep_fork.observe(vm, 10, 321, .{ 323, 356 });
        wake_fork.observe(vm, 37, 83, .{ 85, 104 });
        if (!tent_admitted and state.field_state.x == 128 and state.field_state.y == 128 and state.field_state.facing == .down and
            vm.story[0] == 0x21 and vm.story[1] == 0 and vm.local_flags == 0) reached_bed = true;
        if (runningFiber(vm, 37) != null) {
            try t.expect(reached_bed);
            tent_admitted = true;
        }
        try t.expect(session.pending == null and session.serial == serial and std.meta.eql(published, session.banks[1].content.?));
        if (runningFiber(vm, 39)) |i| {
            if (vm.fibers[i].pc == 4 and vm.local_flags & 8 == 0) stage_cache = true;
        }

        if (vm.effects[10].handle) |h| {
            try t.expect(!sleep_close and h.issued == sleep_npc.issued and std.meta.eql(h.key, sleep_npc.key));
            if ((try vm.effectPart(10, 0)) != null) source_part = true;
        } else if (!sleep_close) {
            // The native close advances from PC423 to PC426 only after
            // releasing this actor's paired effect handle.
            try t.expect(issuing.event_index == 10 and issuing.pc >= 426);
            sleep_close = true;
        }
        if (vm.effects[0].handle) |h| {
            try t.expect(!hero_close and h.preset == 3 and h.key.slot == 0 and h.key.visit == visit);
            if (hero_issue) |previous| try t.expectEqual(previous, h.issued);
            hero_issue = h.issued;
            if ((try vm.effectPart(0, 0)) != null) source_part = true;
        } else if (hero_issue != null) hero_close = true;
        if (vm.effects[8].handle) |h| {
            try t.expect(!child_closed and h.preset == 2 and h.key.slot == 8 and h.key.visit == visit);
            if (npc_issue) |previous| try t.expectEqual(previous, h.issued);
            npc_issue = h.issued;
            if ((try vm.effectPart(8, 0)) != null) source_part = true;
        }
        for (&vm.fibers, 0..) |*child, slot| {
            if (child.child_of != 37 or child.event_index != 0xffff) continue;
            if (child.pc == 121) {
                if (child.actor_effect) |work| {
                    try t.expect(work.site.event == 37 and work.site.pc == 121 and work.site.slot == 8 and work.site.mode == 0);
                    try t.expect(npc_issue != null and vm.effects[8].handle != null and vm.effects[8].handle.?.issued == npc_issue.?);
                    if (child_close_slot) |owner| try t.expectEqual(owner, slot);
                    child_close_slot = slot;
                }
            }
            if (child_close_slot == slot and child.pc == 124 and child.actor_effect == null and vm.effects[8].handle == null) child_closed = true;
        }
        if (sleep_fork.complete() and wake_fork.complete() and reached_bed and tent_admitted and stage_cache and sleep_close and
            hero_close and child_close_slot != null and child_closed and source_part) break;
        if (vm.pendingProgram() != null) break; // inspect, do not execute a pending callback
    }
    if (!(sleep_fork.complete() and wake_fork.complete() and reached_bed and tent_admitted and stage_cache and sleep_close and
        hero_close and child_close_slot != null and child_closed and source_part))
    {
        std.debug.print("cold A48 frontier after {d}: bed={} e37={} e39-cache={} closes sleep/hero/child={}/{}/{} child issue={} draw={} pending-A46={} hold={?s} e10pc={d} local={x}\n", .{ frames, reached_bed, tent_admitted, stage_cache, sleep_close, hero_close, child_closed, child_close_slot != null, source_part, vm.pendingProgram() != null, if (vm.actor_hold) |err| @errorName(err) else null, issuing.pc, vm.local_flags });
        for (&vm.fibers, 0..) |*f, slot| if (f.active) std.debug.print("  fiber {d}, descriptor {d}/{any}, PC {d}, byte {any}, hold={?s}\n", .{ slot, f.event_index, f.child_of, f.pc, f.peekByte(f.pc), if (f.actor_hold) |err| @errorName(err) else null });
        return error.MissingS2SleepEffectFrontier;
    }
    try t.expectEqual(party, state.combat.partyCount());
    try t.expectEqual(money, state.combat.progress.money);
    try t.expect(state.mode == .field);
    try t.expectError(error.GameBusy, vm.checkpoint("va01_room_1"));
    std.debug.print("COLD VA01 Sleep: source effect part, e10/PC423 and e37 hero/child A48 released, e39 reused PARTYIN2\n", .{});
    try verifySleepEffectHold(state, vm, visit, money, party, session, published, serial);
}

fn verifySleepEffectHold(state: anytype, vm: anytype, visit: u64, money: anytype, party: usize, session: anytype, published: anytype, serial: u64) !void {
    const room = vm.current_room.?;
    for (0..4096) |_| {
        try t.expect(vm.current_room == room and vm.room_visit == visit and state.mode == .field);
        try t.expect(vm.pending_party_change == null and vm.pending_battle == null);
        try t.expectEqual(party, state.combat.partyCount());
        try t.expectEqual(money, state.combat.progress.money);
        if (vm.pendingProgram()) |call| {
            const fi = vm.program_caller orelse return error.MissingS2SleepCallIssuer;
            const f = &vm.fibers[fi];
            const flags = vm.local_flags;
            try t.expectEqualStrings(room.room_id, call.room_id);
            try t.expect(call.event == 40 and call.pc == 6 and call.buffer == 2 and call.mode == 0 and flags & 0x10 != 0);
            try t.expect(f.active and f.event_index == 40 and f.child_of == null and f.pc == 6);
            try t.expectEqualStrings(room.events[40].script_hex, f.script_hex);
            try t.expectEqualStrings("460200", f.script_hex[12..18]);
            try t.expect(vm.program_hold == .unbound_callback and session.pending == null and session.serial == serial);
            try t.expect(std.meta.eql(published, session.banks[1].content.?));
            const resolved = try state.s2_program_stage.?.publishedFor(vm);
            try t.expect(resolved.call == call and resolved.image.selector == 28);
            if (vm.packet.program_calls.?.party_in != null) {
                try verifyPendingPartyWindow(state, vm, fi, money, party);
            }
            _ = try state.advanceSimulation(.{});
            try t.expect(vm.pendingProgram() == call and vm.program_caller == fi and vm.local_flags == flags);
            try t.expect(f.active and f.event_index == 40 and f.pc == 6 and vm.room_visit == visit);
            try t.expect(session.serial == serial and std.meta.eql(published, session.banks[1].content.?));
            try t.expect(vm.pending_party_change == null and vm.pending_battle == null);
            try t.expectEqual(party, state.combat.partyCount());
            try t.expectEqual(money, state.combat.progress.money);
            try t.expectError(error.GameBusy, vm.checkpoint(room.room_id));
            std.debug.print("COLD VA01 Sleep: e40/PC6 A46 460200 retains PARTYIN2 selector28; no field resume\n", .{});
            return;
        }

        for (&vm.fibers, 0..) |*f, slot| if (f.active and (f.actor_hold != null or f.stage_block != null or f.camera_block != null)) {
            std.debug.print("Unexpected hold before e40 A46: {s} fiber {d} source {d} PC {d} opcode {any}\n", .{ room.room_id, slot, f.child_of orelse f.event_index, f.pc, f.peekByte(f.pc) });
            return error.UnexpectedS2SleepHold;
        };
        _ = try state.advanceSimulation(.{ .menu = .{ .field = .{ .action = vm.active_dialogue != null } } });
    }
    for (&vm.fibers, 0..) |*f, slot| if (f.active) std.debug.print("cold Sleep still live: fiber {d}, descriptor {d}/{any}, PC {d}, opcode {any}\n", .{ slot, f.event_index, f.child_of, f.pc, f.peekByte(f.pc) });
    return error.MissingS2SleepTerminalHold;
}

test "normal VC05 source half-pixel hero path advances 336 post-pass samples before its tail" {
    try withBoot(verifyVc05HalfPixel);
}

fn verifyVc05HalfPixel(_: std.process.Init, boot: *boot_host.Boot) !void {
    const id = "vc05_room_0";
    const packet = boot.bundle.s2_events.?;
    if (packet.actor_paths == null or packet.findRoom(id) == null) return error.SkipZigTest;
    var state = try boot.newState();
    state.bind();
    const idx = state.package.roomIndex(id) orelse return error.MissingVc05;
    const room = state.package.rooms[idx];
    for (20..42) |hx| try t.expect(room.canStand(@intCast(hx * 8), 160));
    // Actual (0x14,0x14) area default; supply only native trigger bits.
    // This isolates the source e2 background path, not the preceding story.
    state.field_state.enterRoom(idx, .{ .x = 160, .y = 160 });
    const vm = &state.s2_vm.?;
    vm.enterRoomAt(id, .{ .entry_view = state.s2FollowView(), .hero_x = 160, .hero_y = 160, .hero_facing = state.field_state.facing, .actor_port = .{ .hero = &state.field_state, .package = state.package } });
    const e = vm.current_room.?.events[2];
    try t.expect(e.trigger_mask == 0x80);
    try t.expectEqualStrings("030e40040e800680ff", e.predicate_hex);
    try t.expectEqualStrings("0500040303151e2580fffefffe", e.script_hex);
    vm.story[0x0e] = 0x40;
    vm.local_flags = 0x80;
    const visit = vm.room_visit;

    var sliced = false;
    for (0..32) |_| {
        _ = try state.advanceSimulation(.{});
        try t.expect(vm.actor_hold == null and state.field_state.y == 160 and vm.local_flags == 0x80);
        if (runningFiber(vm, 2)) |i| {
            const f = &vm.fibers[i];
            if (f.pc == 0 and f.actor_path != null and state.field_state.x == 160) sliced = true;
        }
        if (state.field_state.x != 160) break;
    }
    // Pixel 161 is the second half-pixel integration. Verify every later
    // public sample, not merely arrival; premature snapping or duplicate
    // stepping cannot satisfy the floor pattern or the authored tail guard.
    try t.expect(sliced and state.field_state.x == 161);
    for (3..337) |step| {
        _ = try state.advanceSimulation(.{});
        try t.expectEqual(@as(i32, @intCast(160 + step / 2)), state.field_state.x);
        try t.expect(state.field_state.y == 160 and state.field_state.facing == .right and vm.local_flags == 0x80);
        try t.expect(vm.actor_hold == null and vm.room_visit == visit and vm.pendingProgram() == null);
    }
    try t.expect(state.field_state.x == 328 and vm.local_flags == 0x80);
    for (0..8) |_| {
        if (vm.local_flags == 0) break;
        _ = try state.advanceSimulation(.{});
        try t.expect(state.field_state.x == 328 and state.field_state.y == 160);
    }
    try t.expect(vm.local_flags == 0 and runningFiber(vm, 2) == null and vm.story[0x0e] == 0x40);
    _ = try state.advanceSimulation(.{});
    try t.expect(state.field_state.x == 328 and vm.local_flags == 0 and runningFiber(vm, 2) == null);
}

test "normal VI15 three-child fork respects absent reserved actors and advances the real hero" {
    try withBoot(verifyVi15Fork);
}

fn verifyVi15Fork(_: std.process.Init, boot: *boot_host.Boot) !void {
    const id = "vi15_room_0";
    const packet = boot.bundle.s2_events.?;
    if (packet.actor_paths == null or packet.findRoom(id) == null) return error.SkipZigTest;
    var state = try boot.newState();
    state.bind();
    try t.expectEqual(@as(usize, 1), state.combat.partyCount());
    const idx = state.package.roomIndex(id) orelse return error.MissingVi15;
    const room = state.package.rooms[idx];
    try t.expect(room.width == 768 and room.height == 720);
    for (86..89) |hy| try t.expect(room.canStand(416, @intCast(hy * 8)));

    // Controlled entry at the original area default. A fresh single-hero
    // roster has no slots 1 and 2. Room init e0/e1 never projects either,
    // and the authored e4/e9 prerequisites are not satisfied here.
    state.field_state.enterRoom(idx, .{ .x = 416, .y = 704 });
    const vm = &state.s2_vm.?;
    vm.enterRoomAt(id, .{ .entry_view = state.s2FollowView(), .hero_x = 416, .hero_y = 704, .hero_facing = state.field_state.facing, .actor_port = .{ .hero = &state.field_state, .package = state.package } });
    const live = vm.current_room.?;
    try t.expectEqualStrings("56080c002158fffefffe", live.events[0].script_hex);
    try t.expectEqualStrings("2e000b590b0200000859080200680009000009590902022ffffefffe", live.events[1].script_hex);
    const e = live.events[7];
    try t.expect(e.trigger_mask == 0x80 and !vm.actors[1].present and !vm.actors[2].present);
    try t.expectEqualStrings("0321080421100608ff", e.predicate_hex);
    try t.expectEqualStrings("310305010404010203001efffe05020406010402021efffe0500040401021efffe322508fffefffe", e.script_hex);

    vm.story[0x21] = 0x08;
    vm.local_flags = 0x08;
    const visit = vm.room_visit;
    var parent_seen = false;
    var children_at_issue: usize = 0;
    var hero_child: ?usize = null;
    var updates: usize = 0;
    var tail = false;
    var prev_y: i32 = state.field_state.y;
    for (0..128) |_| {
        _ = try state.advanceSimulation(.{});
        try t.expect(vm.actor_hold == null and vm.pending_battle == null and vm.pendingProgram() == null and vm.room_visit == visit);
        try t.expect(!vm.actors[1].present and !vm.actors[2].present and runningFiber(vm, 4) == null and runningFiber(vm, 9) == null);
        if (runningFiber(vm, 7)) |i| {
            const parent = &vm.fibers[i];
            if (parent.pc == 0 and parent.fork != null) parent_seen = true;
        }
        var linked: usize = 0;
        for (vm.fibers, 0..) |child, slot| {
            if (child.child_of != 7) continue;
            // Children which consume their reserved-slot no-op may already
            // be inactive by the end of their first scheduler frame.
            try t.expect(child.event_index == 0xffff);
            linked += 1;
            if (child.active and child.pc == 24 and child.actor_path != null) hero_child = slot;
        }
        children_at_issue = @max(children_at_issue, linked);
        try t.expect(state.field_state.y <= prev_y and state.field_state.y >= prev_y - 1);
        if (state.field_state.y != prev_y) updates += 1;
        prev_y = state.field_state.y;
        try t.expect(state.field_state.x == 416);
        if (vm.local_flags & 8 == 0) {
            tail = true;
            break;
        }
    }
    try t.expect(parent_seen and children_at_issue == 3 and hero_child != null and tail);
    try t.expect(updates == 16 and state.field_state.y == 688 and state.field_state.facing == .up);
    try t.expect(vm.local_flags == 0 and runningFiber(vm, 7) == null and vm.story[0x21] == 8);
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

/// No synthetic worker/window/confirm acknowledgment: this is the same
/// untouched retail Sleep visit, live A70 arguments, A1F publication and
/// event-40 caller that produced the currently suspended A46.
fn verifyPendingPartyWindow(state: anytype, vm: anytype, fi: u8, money: anytype, party_count: usize) !void {
    const driver = &state.s2_program_stage.?;
    const caller = vm.pendingProgram().?;
    const read = (try driver.publishedFor(vm)).publication.read;
    const slots = vm.party_origin_slots;
    const serial = driver.session.?.serial;
    if (driver.party_entry != null) {
        try t.expect(driver.party == null and driver.party_entry.?.phase == .requested_38);
        _ = try state.advanceSimulation(.{});
        try t.expect(driver.party == null and driver.party_entry.?.phase == .prepared_39);
        _ = try state.advanceSimulation(.{});
    }
    if (driver.party == null) {
        std.debug.print("PARTYIN constructor blocked {s} proof={any} args={any}\n", .{
            if (driver.party_block) |e| @errorName(e) else "not called", vm.party_origin_slots, vm.program_args,
        });
        return error.MissingS2PartyInConstructor;
    }
    const p = &driver.party.?;
    const w = &p.worker;
    const has_names = vm.name_table != null;
    const flags = vm.local_flags;
    const args = vm.program_args;
    const recruit = vm.recruit_flags;
    const mark = vm.character_status;
    try t.expectEqual([8]u8{ 1, 0, 0, 0, 0, 0, 0, 0 }, vm.party_origin_slots.?);
    try t.expectEqual(vm.party_origin_slots.?, p.input.slots);
    try t.expectEqual([6]u8{ 1, 0, 0, 0, 0, 0 }, p.input.active);
    try t.expectEqual([2]u8{ 0, 0 }, p.input.guests);
    try t.expect(p.input.mode == 1 and p.input.cid == 80 and p.input.role == 1);
    try t.expect(p.input.source.role == .active and p.input.source.cid == 80 and p.input.source.lba == 90792 and p.input.source.bytes == 19544);
    try t.expect(p.input.cold_identity.cid == 80 and p.input.cold_identity.level == 1);
    try t.expect(p.input.vm == vm and p.input.session == read.owner and p.input.call == caller and p.input.caller == fi and p.input.read_issue == read.issue);
    try t.expect(p.input.visit == vm.room_visit and driver.party_block == null);
    try t.expect(w.phase == .state0 and w.window.phase == .closed and w.window.target.w == 136);
    for (1..18) |tick| {
        _ = try state.advanceSimulation(.{ .menu = .{ .field = .{ .action = tick % 2 == 1, .cancel = tick % 2 == 0 } } });
        try t.expect(vm.pendingProgram() == caller and vm.program_caller == fi and vm.local_flags == flags);
        try t.expectEqual(args, vm.program_args);
        try t.expectEqual(vm.party_origin_slots.?, p.input.slots);
        try t.expectEqual(party_count, state.combat.partyCount());
        try t.expectEqual(money, state.combat.progress.money);
        try t.expect(std.meta.eql(mark, vm.character_status) and std.mem.eql(u8, &recruit, &vm.recruit_flags));
        try t.expect(driver.session.?.serial == serial and vm.fibers[fi].pc == 6 and vm.pending_party_change == null);
        if (tick == 1) {
            try t.expect(w.phase == .state1 and w.view() == null);
        } else {
            const view = driver.partyView(vm, slots) orelse return error.MissingS2PartyInView;
            try t.expect(view.rect.x == -140 and view.rect.y == -100 and view.rect.w == 96 and view.rect.h == 36);
            if (tick < 17) try t.expect(view.lines == null);
            if (tick <= 15) {
                try t.expect(w.phase == .state2 and w.window.phase == .opening);
                try t.expectEqual(@as(u8, @intCast(15 - tick)), w.window.remaining);
            } else if (tick == 16) {
                try t.expect(w.phase == .state2 and w.window.phase == .open and w.blocked() == null);
            } else if (has_names) {
                const lines = view.lines orelse return error.MissingS2PartyNameLine;
                try t.expect(w.phase == .await_status_panel and lines.name.origin == .cold_table);
                try t.expectEqualStrings("Jowy", lines.name.text.slice());
                try t.expectEqualStrings("joins party", &lines.role);
                try t.expectEqual(@as(?anyerror, error.UnboundS2PartyInStatusPanel), w.blocked());
                // Inspect the present source only: the later native face
                // call has not installed an image or armed a notice timer.
                const face = vm.currentFaceSource(p.input.cid);
                try t.expect(face == .area and face.area.row == 0 and face.area.material.offset == 0x25e34 and face.area.material.palette == 2);
            } else try t.expectEqual(@as(?anyerror, error.UnboundS2PartyInState2Presentation), w.blocked());
        }
    }
    // The authentic held A46 cannot borrow another read, generation,
    // room visit, caller or live scratch owner, even with identical bytes.
    const lease = vm.party_args.?;
    try t.expect(vm.partyArgsOwned(caller, lease.stage, fi));
    var changed = lease.stage;
    changed.read += 1;
    try t.expect(!vm.partyArgsOwned(caller, changed, fi));
    changed = lease.stage;
    changed.revision += 1;
    try t.expect(!vm.partyArgsOwned(caller, changed, fi));
    changed = lease.stage;
    changed.visit += 1;
    try t.expect(!vm.partyArgsOwned(caller, changed, fi));
    changed = lease.stage;
    changed.owner = vm;
    try t.expect(!vm.partyArgsOwned(caller, changed, fi));
    try t.expect(!vm.partyArgsOwned(caller, lease.stage, fi ^ 1));
    // Same-ish ROM, source, values or memory do not transfer an issuer lease.
    const stable = p.*;
    var copied_driver = driver.*;
    var wrong = slots.?;
    wrong[0] = 2;
    try t.expect(driver.partyView(vm, wrong) == null and copied_driver.partyView(vm, slots) == null);
    copied_driver.tickParty(vm, slots);
    try t.expect(std.meta.eql(stable, p.*) and vm.party_origin_slots != null);
    var copy_vm = vm.*;
    try t.expect(driver.partyView(&copy_vm, slots) == null);
    driver.tickParty(&copy_vm, slots);
    try t.expect(std.meta.eql(stable, p.*) and vm.party_origin_slots != null);
    for (0..83) |n| _ = try state.advanceSimulation(.{ .menu = .{ .field = .{ .cancel = n % 2 == 0, .action = n % 3 == 0 } } });
    try t.expect(std.meta.eql(stable, p.*) and vm.pendingProgram() == caller and vm.program_caller == fi and vm.local_flags == flags);
    try t.expect(vm.pending_party_change == null and state.combat.partyCount() == party_count and state.combat.progress.money == money);
    try t.expectError(error.GameBusy, vm.checkpoint(vm.current_room.?.room_id));
    if (has_names) std.debug.print("COLD PARTYIN2: current CID80 prints Jowy / joins party on callback 17; VA01 local face0/CLUT2 is sourced, not installed; status panel and cue 1289 still hold, no select/join/save\n", .{}) else std.debug.print("COLD PARTYIN2: legacy packet holds before current name; no join/save\n", .{});
}

test "normal nonopening PARTYIN work alternatives: CID18 active vs guest role, lower vs upper" {
    try withBootInput("SUIKODEN_TEST_S2_PARTYIN_ALTERNATE", verifyPartyCallAlternatives);
}
fn verifyPartyCallAlternatives(_: std.process.Init, boot: *boot_host.Boot) !void {
    const pack = boot.bundle.s2_program_package orelse return error.MissingS2StagePackage;
    const registry = if (pack.events.program_calls) |*reg| reg else return error.MissingS2ProgramRegistry;
    const packet = if (registry.party_in) |*p| p else return error.MissingS2PartyInPacket;
    // Two logical VH10 rows actually share graphics 5, not this gate.
    try t.expectEqual(@as(?u16, 40), pack.events.findRoom("vh10_room_5").?.encounter_gate);
    try t.expectEqual(@as(?u16, 0), pack.events.findRoom("vh10_room_6").?.encounter_gate);
    const Case = struct { room: []const u8, event: u16, pc: u32, selector: u8, cid: u8, role: u8 };
    for ([_]Case{
        .{ .room = "vc02_room_2", .event = 12, .pc = 6, .selector = 28, .cid = 18, .role = 1 },
        .{ .room = "vb11_room_2", .event = 83, .pc = 502, .selector = 27, .cid = 80, .role = 1 },
        .{ .room = "vk07_room_3", .event = 87, .pc = 47, .selector = 28, .cid = 18, .role = 0 },
        .{ .room = "vc11_room_0", .event = 12, .pc = 94, .selector = 27, .cid = 3, .role = 0 },
    }) |c| {
        const room = pack.events.findRoom(c.room) orelse return error.MissingS2PartySourceRoom;
        if (boot.bundle.s2_initial_party.?.name_copy != null) {
            const table = pack.events.facesFor(room) orelse return error.MissingS2FaceSource;
            var copied_room = room.*;
            try t.expect(pack.events.facesFor(&copied_room) == null);
            // The alternate launch and native area table are genuine. The
            // FF override is an explicit source branch, not a played visit.
            if (c.selector == 28 and c.cid == 18 and c.role == 1) {
                const label = boot.bundle.s2_roster.?.nameRow(c.cid).?;
                try t.expectEqualStrings("Nanami", label);
                const Face = @TypeOf(pack.events.*).faces;
                const face = Face.resolve(0xff, table.*, null, c.cid);
                try t.expect(face == .area and face.area.row == 2 and face.area.material.offset == 0x33230 and face.area.material.palette == 0);
                try t.expect(Face.resolve(null, table.*, null, c.cid) == .unknown);
                try t.expect(Face.resolve(1, table.*, null, c.cid) == .unknown);
            }
            if (c.selector == 27 and c.cid == 3) try t.expectEqualStrings("Viktor", boot.bundle.s2_roster.?.nameRow(c.cid).?);
        }
        const script = room.events[c.event].script_hex;
        const call = registry.at(c.room, c.event, c.pc) orelse return error.MissingS2PartyCall;
        try t.expect(call.matches(script) and call.buffer == (if (c.selector == 27) @as(u8, 0) else 2));
        const resource = registry.resource(c.selector).?;
        const img = try pack.volume.read(resource);
        var bank: [14]?u8 = @splat(null);
        for (pack.events.program_writes.?) |w| {
            if (w.event == c.event and w.pc + 6 == c.pc and std.mem.eql(u8, w.room_id, c.room)) {
                try w.apply(&bank, script, c.room, c.event, w.pc);
                break;
            }
        } else return error.MissingS2PartyInputs;
        try t.expectEqual([4]?u8{ 1, 1, c.cid, c.role }, bank[0..4].*);
        if (c.role == 1) {
            const intent = try packet.forProgram(call, resource, img, bank);
            try t.expect(intent.cid == c.cid and intent.worker.selector == c.selector);
            try t.expect(boot.bundle.s2_roster.?.bank(.active, c.cid) != null and boot.bundle.s2_initial_party.?.actor(c.cid) != null);
        } else try t.expectError(error.UnboundS2PartyWorkerArguments, packet.forProgram(call, resource, img, bank));
        const wrong = registry.resource(if (c.selector == 27) 28 else 27).?;
        try t.expectError(error.UnboundS2PartyWorkerSource, packet.forProgram(call, wrong, try pack.volume.read(wrong), bank));
    }
    // Loaded arguments + physical table are not residency, a mutable name,
    // a completed callback, or evidence that any of those later scenes ran.
}

const random = @import("journey").random_custody;

// A controlled final callback witness, NOT the actual App's source of title
// timing. consumeMode8 models the one-shot take by the one issuing owner.
const ObservedTitle = struct {
    returned: ?random.Returned98 = null,
    next: ?random.Mode8 = null,
    consumed: bool = false,
    pub fn peekNamedReturn(o: *@This()) !?random.Returned98 {
        return if (o.consumed) null else o.returned;
    }
    pub fn peekMode8(o: *@This()) !?random.Mode8 {
        return if (o.consumed) null else o.next;
    }
    pub fn consumeMode8(o: *@This(), v: random.Mode8) !void {
        if (o.consumed or o.next == null or !std.meta.eql(v, o.next.?)) return error.StaleS2TitleReturn;
        o.consumed = true;
    }
};

test "native random: qualified normal Boot cannot invent a clock; controlled final return retains one stream before field only" {
    try withBoot(verifyRandomEntry);
}
fn verifyRandomEntry(_: std.process.Init, boot: *boot_host.Boot) !void {
    var state = try boot.newState();
    const source = if (boot.bundle.s2_initial_party.?.random_origin) |*s| s else return error.ExpectedS2RandomProgram;
    try t.expectEqual(random.Status.missing_title_return, state.s2_random.status);
    try t.expect(state.s2_random.source == source and !state.s2_random.unsaved());
    var stream: boot_host.LevelDraws = .{ .bios_state = 0 };
    for (0..3) |_| _ = try stream.next(); // controlled prior calls, NOT the length of title
    const prior = stream;
    var title: ObservedTitle = .{};
    try t.expectError(error.StaleS2TitleReturn, state.s2_random.after98(&title, &stream)); // no late seed at camp
    var gate = try random.Custody.beforeNamedReturn(source);
    try t.expectError(error.MissingS2TitleReturn, gate.after98(&title, &stream));
    const reg = [_]u8{ 0, 0, 0, 0, 24, 0 };
    const pre = try random.Clock.fromRegisters(&reg, 32);
    const post = try random.Clock.fromRegisters(&reg, 33);
    title.returned = .{ .epoch = 4, .boot_dispatch = 701, .resident_stream = &stream, .manager_before = 0x80130000, .manager_after = 0, .case_before = 98, .mode = 8, .result = 1, .mode_1118 = 0, .before_post = pre, .after_post = post };
    try t.expectError(error.InvalidS2TitleReturn, gate.after98(&title, &stream));
    title.returned.?.result = 2;
    title.returned.?.after_post = pre;
    try t.expectError(error.InvalidS2TitleReturn, gate.after98(&title, &stream)); // missing final post
    title.returned.?.after_post = post;
    var stale = stream;
    try t.expectError(error.InvalidS2TitleReturn, gate.after98(&title, &stale));
    const ticket = try gate.after98(&title, &stream);
    try t.expectError(error.MissingS2Mode8, gate.atMode8(&title, ticket, &stream));
    var wrong_title = title;
    try t.expectError(error.StaleS2TitleReturn, gate.atMode8(&wrong_title, ticket, &stream));
    var copied_gate = gate;
    try t.expectError(error.StaleS2TitleReturn, copied_gate.atMode8(&title, ticket, &stream));
    title.next = .{ .epoch = 4, .prior_boot_dispatch = 701, .mode = 8, .previous_result = 2, .current = try post.afterPost(0) };
    try t.expectError(error.StaleS2TitleReturn, gate.atMode8(&title, ticket, &stream)); // one extra tick
    try t.expect(!title.consumed and std.meta.eql(prior, stream));
    title.next.?.current = post;
    const receipt = try gate.atMode8(&title, ticket, &stream);
    try t.expectEqual(@as(u32, 33240), receipt.seed); // independent resident instruction oracle
    try t.expect(stream.cursor == prior.cursor and stream.bios_state == 33240 and receipt.request.stream == &stream);
    try t.expectError(error.StaleS2TitleReturn, gate.atMode8(&title, ticket, &stream));
    try t.expectError(error.UnobservedS2FieldCallbacks, gate.diagnostic(&state.s2_vm.?, state.s2_vm.?.room_visit, &stream));
    // The comparison of native output is separate from admitting a field draw.
    var oracle = stream;
    for ([_]u15{ 27863, 31965, 27954, 29159 }) |expected| try t.expectEqual(expected, try oracle.next());
    try t.expectEqual(@as(?u32, 0xf1e7e384), oracle.bios_state);
    try t.expectEqual(random.Status.missing_title_return, state.s2_random.status);
    try t.expect(!state.s2_random.unsaved() and !boot.state.s2_random.unsaved());
    std.debug.print("RNG Boot: actual field has no final title sample. Controlled BOOT98 -> post33 -> mode8 writes 33240 without consuming draw4; no field admission.\n", .{});
}

const FieldWitness = struct {
    observed: ?random.FieldTail.Observed = null,
    slot: u16 = 0,
    idle: ?random.frames.IdleObservation = null,
    paint: ?random.frames.PresentationObservation = null,
    pub fn peekIdle(w: *@This(), _: anytype, ordinal: u64, slot: u16) !?random.frames.IdleObservation {
        if (w.observed == null or w.observed.?.ordinal != ordinal or w.slot != slot) return null;
        return w.idle;
    }
    pub fn peekPresentation(w: *@This(), _: anytype, ordinal: u64) !?random.frames.PresentationObservation {
        if (w.observed == null or w.observed.?.ordinal != ordinal) return null;
        return w.paint;
    }
    pub fn peekPostAdmission(w: *@This(), _: anytype) !?random.FieldTail.Observed {
        return w.observed;
    }
};
test "native random: independent VD05 and truncated VG01 actors come from full source, not active sprite assumptions" {
    try withBoot(verifyFieldRandom);
}
fn verifyFieldRandom(_: std.process.Init, boot: *boot_host.Boot) !void {
    const field = boot.bundle.s2_events.?;
    const camp = field.findRoom("va01_room_0").?.random_source.?;
    const tent = field.findRoom("va01_room_1").?.random_source.?;
    const wide = field.findRoom("vg01_room_0").?;
    try t.expectEqual(@as(u8, 52), camp.actor_count);
    try t.expectEqual(@as(u8, 0), camp.candidate(13).?.initial_active);
    try t.expect(tent.flags == 0xc000 and tent.candidate(12).?.mode == 1 and tent.candidate(14) != null);
    const full = wide.random_source.?;
    try t.expect(wide.actors.len == 56 and full.actor_count == 135 and full.candidates.len == 13 and full.candidate(77) != null and full.candidate(89) != null);
    try t.expectEqualStrings("24438d41c58c9eb874a98998df36fa8a19ac292e82dfac96392736f3fb11d329", &full.source_sha256);
    // A diagnostic observation at a different ORIGINAL field, not a walk
    // from camp or the state resulting from the controlled mode8 example.
    var state = try boot.newState();
    const vm = &state.s2_vm.?;
    vm.enterRoom("vd05_room_0");
    const src = vm.current_room.?.random_source.?;
    try t.expect(src.actor_count == 44 and src.flags == 0 and src.encounter_min == 0 and src.candidates.len == 11);
    const actor = src.candidate(12).?;
    try t.expect(actor.mode == 2 and actor.initial_active == 0 and src.candidate(24).?.initial_active == 1);
    var stream: boot_host.LevelDraws = .{ .bios_state = 0x12345678 };
    var w: FieldWitness = .{};
    try t.expectError(error.MissingS2FieldObservation, random.FieldTail.open(&state.s2_random, vm, &w, &stream));
    w.observed = .{ .visit = vm.room_visit, .ordinal = 12, .phase = 2, .events_after_pump = 0, .parent_phase = 2 };
    const pass = try random.FieldTail.open(&state.s2_random, vm, &w, &stream);
    const inactive: random.frames.IdleObservation = .{ .actor = .{ .active = 0, .remaining = 0, .flags = 0, .activation_flags = 0, .motion_bits = 0, .drawable_flags = null, .idle_mode = null }, .facing = null };
    w.idle = inactive;
    w.slot = 1;
    var same_word = stream;
    try t.expectError(error.StaleS2FieldDraws, pass.idle(&state.s2_random, vm, w.slot, &w, &same_word));
    for (1..12) |i| {
        w.slot = @intCast(i);
        _ = try pass.idle(&state.s2_random, vm, w.slot, &w, &stream);
    }
    // Native visits of inactive rows were not inferred from the packet.
    var copied_w = w;
    try t.expectError(error.StaleS2FieldObservation, pass.idle(&state.s2_random, vm, 12, &copied_w, &stream));
    w.observed.?.ordinal += 1;
    try t.expectError(error.StaleS2FieldObservation, pass.idle(&state.s2_random, vm, 12, &w, &stream));
    w.observed.?.ordinal -= 1;
    try t.expectError(error.UnboundS2IdleActor, pass.idle(&state.s2_random, vm, 12, &w, &stream));
    var live = inactive;
    live.actor.active = 1;
    live.actor.activation_flags = actor.flags;
    live.actor.idle_mode = actor.mode;
    live.facing = actor.facing();
    w.slot = 12;
    w.idle = live;
    try t.expectError(error.UnboundS2IdleActor, pass.idle(&state.s2_random, vm, 12, &w, &stream));
    live.actor.drawable_flags = 0;
    w.idle = live;
    const choice = (try pass.idle(&state.s2_random, vm, 12, &w, &stream)).?;
    try t.expectEqual(@as(?u2, 1), choice.movement_callback); // mode2, original draw 2929
    const copy = pass;
    try t.expectError(error.UnexpectedS2IdleSlot, copy.idle(&state.s2_random, vm, 12, &w, &stream));
    w.idle = inactive;
    for (13..52) |i| {
        w.slot = @intCast(i);
        _ = try pass.idle(&state.s2_random, vm, w.slot, &w, &stream);
    }
    // Source room flag is zero, so the tent's suppression may not be borrowed.
    var obs: random.frames.PresentationObservation = .{ .scene_flags = 0xc000, .counter19_before_arm = 5, .field_movement_flags = null, .hero_velocity = null, .slots = null, .hero_coordinates = null };
    w.paint = obs;
    try t.expectError(error.UnboundS2FieldRandomRoom, pass.presentation(&state.s2_random, vm, &w, &stream));
    obs.scene_flags = 0;
    w.paint = obs;
    try t.expectError(error.UnboundS2FieldPresentation, pass.presentation(&state.s2_random, vm, &w, &stream));
    obs.slots = @splat(.{ .live_flag = 0, .drawable_ready = true });
    obs.hero_coordinates = .{ 56, 64 };
    w.paint = obs;
    const pair = (try pass.presentation(&state.s2_random, vm, &w, &stream)).?;
    try t.expectEqual(@as(u2, 0), pair.slot);
    try t.expectEqual([2]u16{ 59, 63 }, pair.raw_coordinates);
    try t.expectEqual(@as(usize, 3), stream.cursor);
    try t.expectEqual(@as(?u32, 0x2e1d6ab7), stream.bios_state);
    try t.expectError(error.StaleS2FieldObservation, random.FieldTail.open(&state.s2_random, vm, &w, &stream));
    try t.expectError(error.UnexpectedS2FieldPresentation, pass.presentation(&state.s2_random, vm, &w, &stream));
    vm.enterRoom("vg01_room_0");
    try t.expectError(error.StaleS2FieldObservation, pass.idle(&state.s2_random, vm, 1, &w, &stream));
    try t.expect(stream.cursor == 3 and state.s2_random.unsaved());
    std.debug.print("RNG VD05/0: 44 original actors; controlled live slot12 mode2 + two presentation draws, word 2e1d6ab7; VG01/0 retains 135 (56 rendered). Not a camp timeline.\n", .{});
}

test "native random: legacy A73 package and unqualified preview retain no title or field source" {
    try withBootInput("SUIKODEN_TEST_S2_RANDOM_OLD", verifyNoRandomSource);
    try withBootInput("SUIKODEN_TEST_S2_CALL_PREVIEW", verifyNoRandomSource);
}
fn verifyNoRandomSource(_: std.process.Init, boot: *boot_host.Boot) !void {
    try t.expect(boot.state.s2_random.status == .no_source and boot.state.s2_random.source == null);
    for (boot.bundle.s2_events.?.rooms) |r| try t.expect(r.random_source == null);
    if (boot.bundle.s2_initial_party) |s| try t.expect(s.random_origin == null);
}
