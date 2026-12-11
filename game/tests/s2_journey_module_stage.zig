//! Normal Boot and Journey across three original VA01 trigger boundaries.
//! Starting pad and story/local flags are controlled fixtures, not a claim
//! that the earlier authored cutscene is playable or the callback ran.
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
        if (b.s2_events.?.program_calls) |r| try t.expect(r.setup_sha256 == null);
    }
}

test "unaltered retail VA01 cold opening reaches the same first unsupported progression instruction" {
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
