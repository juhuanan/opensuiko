//! Real compiler/Bundle data and original module bytes, at independently
//! controlled native issue/return/event-resume/A46 boundaries. No trigger
//! admission, CD timing, callback execution or roster/save changes here.
const std = @import("std");
const content = @import("journey_content");
const graph = @import("s2_campaign_graph");
const runtime = @import("s2_event_runtime");
const exchange = content.s2_staging;
const t = std.testing;
const a = t.allocator;
const io = t.io;

fn open(key: []const u8) !std.Io.Dir {
    const path = t.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    return std.Io.Dir.cwd().openDir(io, path, .{});
}

fn bundle(key: []const u8) !content.Bundle {
    var dir = try open(key);
    defer dir.close(io);
    var diag: content.Diagnostic = .{};
    return content.Bundle.loadNative(a, io, dir, &diag) catch |err| {
        std.debug.print("stage program bundle {s}: {s}\n", .{ diag.path, @errorName(err) });
        return err;
    };
}

const blank_bank: graph.Address = .{ .region = 0xff, .area = 0xff };
const Case = struct {
    origin: graph.Address,
    logical: u8,
    room: []const u8,
    writer: u16,
    reader: u16,
    args_pc: usize,
    call_pc: u32,
    buffer: u8,
    bank: u1,
    selector: u8,
    lba: u32,
    file: []const u8,
    constructor: u32,
    update: u32,
    args: []const u8,
};
const cases = [_]Case{
    .{
        .origin = .{ .region = 0, .area = 0 },
        .logical = 1,
        .room = "va01_room_1",
        .writer = 13,
        .reader = 14,
        .args_pc = 0,
        .call_pc = 6,
        .buffer = 2,
        .bank = 1,
        .selector = 28,
        .lba = 91957,
        .file = "PARTYIN2.BIN",
        .constructor = 0x8015df18,
        .update = 0x8015ef28,
        .args = &.{ 1, 1, 80, 1 },
    },
    .{
        .origin = .{ .region = 1, .area = 10 },
        .logical = 0,
        .room = "vb11_room_0",
        .writer = 32,
        .reader = 29,
        .args_pc = 296,
        .call_pc = 304,
        .buffer = 0,
        .bank = 0,
        .selector = 27,
        .lba = 91924,
        .file = "PARTYIN1.BIN",
        .constructor = 0x8010df18,
        .update = 0x8010ef28,
        .args = &.{ 1, 2, 28, 1, 22, 1 },
    },
};

fn held(vm: *runtime.State, c: Case) !void {
    const room = vm.current_room orelse return error.MissingS2ProgramTestRoom;
    const event = room.events[c.reader];
    // Admit only the already loaded original script at this chosen dispatch
    // boundary; the A70 write and hold must come from the existing real VM.
    vm.fibers[0] = .{ .active = true, .event_index = c.reader, .trigger_mask = event.trigger_mask, .script_hex = event.script_hex, .pc = c.args_pc };
    const input: runtime.TickInput = .{ .hero_x = -32768, .hero_y = -32768, .hero_facing = .down };
    vm.tick(input);
    try t.expect(vm.program_hold == null and vm.pendingProgram() == null and vm.fibers[0].pc == c.call_pc);
    for (c.args, 0..) |byte, i| try t.expectEqual(@as(?u8, byte), vm.program_args[i]);
    try t.expect(vm.program_args[c.args.len] == null);
    vm.tick(input);
    try t.expect(vm.program_hold == .unbound_callback and vm.fibers[0].pc == c.call_pc);
    // A separate host tick can have run an unobserved owner. The source
    // args were written, but no longer have positive portable provenance.
    for (vm.program_args) |known| try t.expect(known == null);
    try t.expect(vm.pending_party_change == null and vm.pending_service == null);
    try t.expectEqual(@as([128]u8, @splat(0)), vm.recruit_flags);
    try t.expectError(error.GameBusy, vm.checkpoint(c.room));
}

fn checkCases(key: []const u8) !void {
    var b = try bundle(key);
    defer b.deinit();
    var originals = try open("SUIKODEN_TEST_S2_CALL_PARTY_DIR");
    defer originals.close(io);
    const packet = b.s2_events orelse return error.MissingS2Events;
    const registry = if (packet.program_calls) |*r| r else return error.MissingS2ProgramRegistry;
    for (cases) |c| {
        var vm = runtime.State.init(packet);
        // Bind the genuine room's actor records through the normal restore
        // validator. This is a controlled dispatch, not a claim that its
        // predicate was met; story bit 0 closes unrelated VA01 parallel roots.
        const room = packet.findRoom(c.room) orelse return error.MissingS2ProgramTestRoom;
        var start = std.mem.zeroes(runtime.Checkpoint);
        start.has_room_events = true;
        start.story[0] = 1;
        for (room.actors) |row| start.actors[row.slot] = .{
            .char_id = row.char_id,
            .x = row.x,
            .y = row.y,
            .facing = row.facing,
            .visible = row.visible,
        };
        try vm.restoreCheckpoint(c.room, &start);
        const safe = try vm.checkpoint(c.room);
        var observed = exchange.Sample{ .banks = .{ c.origin, c.origin }, .complete = true };
        observed.banks[c.bank] = blank_bank;
        var host = try b.observeProgramVisit(&vm, c.origin, c.logical, observed);
        try t.expectError(error.MissingS2PendingProgram, host.programForCall(&vm));
        const site = graph.paths.Site{ .origin = c.origin, .logical = c.logical, .event = c.writer, .pc = 0 };
        const r = (try host.submit(site, 1)).awaiting;
        const module = registry.resource(c.selector) orelse return error.MissingS2ProgramResource;
        try t.expect(r.target == null and r.module == module and r.bank == c.bank);
        try t.expectEqual(c.lba, module.lba);
        try t.expectEqual(@as(u32, 66224), module.size);
        const raw = try originals.readFileAlloc(io, c.file, a, .limited(80 * 1024));
        defer a.free(raw);

        try held(&vm, c);
        const call = vm.pendingProgram() orelse return error.MissingS2PendingProgram;
        try t.expect(call == registry.at(c.room, c.reader, c.call_pc).?);
        try t.expectEqual(c.buffer, call.buffer);
        try t.expectEqual(@as(u8, 0x38), call.phase());
        try t.expectError(error.AwaitingS2ProgramStage, host.programForCall(&vm));
        try t.expectError(error.WrongS2StageExtent, host.originalReturned(r, c.lba + 1, raw));
        try t.expectError(error.WrongS2StageExtent, host.originalReturned(r, c.lba, raw[0 .. raw.len - 1]));
        raw[0] ^= 1;
        try t.expectError(error.WrongS2StageExtent, host.originalReturned(r, c.lba, raw));
        raw[0] ^= 1;
        raw[raw.len - 1] ^= 1;
        try t.expectError(error.WrongS2StageExtent, host.originalReturned(r, c.lba, raw));
        raw[raw.len - 1] ^= 1;
        try host.originalReturned(r, c.lba, raw);
        try t.expectError(error.AwaitingS2ProgramStage, host.programForCall(&vm)); // return is not publication
        try t.expectError(error.WrongS2StageIssuer, host.resumeStage(r, site, 0));
        try t.expectEqual(exchange.Resume.published, try host.resumeStage(r, site, 1));
        const candidate = try host.programForCall(&vm);
        try t.expect(candidate.call == call and candidate.resource == module and candidate.publication.read.target == null);
        try t.expectEqual(@as(u16, 172), candidate.source.handle_bytes);
        const bank_base: u32 = if (c.bank == 0) 0x8010dc50 else 0x8015dc50;
        try t.expectEqual(c.constructor, candidate.resource.first_word);
        try t.expectEqual(c.constructor, bank_base + candidate.source.constructor);
        try t.expectEqual(c.update, bank_base + candidate.source.update);
        try host.validateProgram(candidate);
        var copy = vm;
        try t.expect(copy.pendingProgram().? == call);
        try t.expectError(error.WrongS2ProgramVisit, host.programForCall(&copy));
        var forged = candidate;
        var copied_site = call.*;
        forged.call = &copied_site;
        try t.expectError(error.ChangedS2ProgramResidency, host.validateProgram(forged));
        var other_host = host;
        try t.expectError(error.UnboundS2ProgramResidency, other_host.validateProgram(candidate));

        var external = observed;
        external.banks[c.bank] = .{ .region = 13, .area = c.selector };
        try host.observeExternal(external); // even an identical raw pair has no original-read certificate
        try t.expectError(error.UnboundS2ProgramResidency, host.validateProgram(candidate));
        try t.expect((try host.submit(site, 1)) == .unknown_cache);
        try vm.restoreCheckpoint(c.room, &safe);
        try held(&vm, c);
        try t.expect(vm.pendingProgram().? == call); // identical site, but a different visit
        try t.expectError(error.WrongS2ProgramVisit, host.programForCall(&vm));
    }
}

test "S2 module stage bridge: scoped original party roots, stale ownership and real A46 holds" {
    try checkCases("SUIKODEN_TEST_S2_CALL_SCOPE");
}

test "S2 module stage bridge: whole original party roots match scoped semantics" {
    try checkCases("SUIKODEN_TEST_S2_CALL_WHOLE");
}

test "S2 module stage bridge: complete US call sites and registered resources do not imply executable effects" {
    var b = try bundle("SUIKODEN_TEST_S2_CALL_WHOLE");
    defer b.deinit();
    const packet = b.s2_events.?;
    const reg = &packet.program_calls.?;
    try t.expect(reg.sites.len == 345 and reg.resources.len == 80);
    var roles: usize = 0;
    var totaled: u64 = 0;
    for (reg.resources, 0..) |*res, n| {
        try t.expectEqual(@as(u8, @intCast(n)), res.selector);
        totaled += res.size;
        if (res.family != null) roles += 1;
    }
    try t.expect(totaled == 11753256 and roles == 2);
    try t.expect(reg.resource(26).?.family == null and reg.resource(56).?.family == null and reg.resource(80) == null);
    // These genuinely consecutive pairs do not certify residency or the
    // type at the destination of the load: VC22 requests TEAMCHG, VK30
    // requests an ordinary VA01 field overlay, then both say A46 01 01.
    const first = reg.at("vc22_room_0", 6, 82).?;
    const second = reg.at("vk30_room_0", 12, 118).?;
    try t.expect(try first.bank() == 1 and first.phase() == 0x32 and try second.bank() == 1 and second.phase() == 0x32);
    try t.expectEqualStrings("1f010d1a460101", packet.findRoom(first.room_id).?.events[first.event].script_hex[2 * 78 ..][0..14]);
    try t.expectEqualStrings("1f010000460101", packet.findRoom(second.room_id).?.events[second.event].script_hex[2 * 114 ..][0..14]);
    const lower = reg.at("vb11_room_2", 83, 502).?;
    const upper = reg.at("va01_room_1", 14, 6).?;
    try t.expect(try lower.bank() == 0 and try upper.bank() == 1);
    try t.expectEqualStrings("700401015001", packet.findRoom(lower.room_id).?.events[lower.event].script_hex[(lower.pc - 6) * 2 ..][0..12]);
    try t.expectEqualStrings("700401015001", packet.findRoom(upper.room_id).?.events[upper.event].script_hex[(upper.pc - 6) * 2 ..][0..12]);

    const bad = try a.dupe(runtime.program.calls.Resource, reg.resources);
    defer a.free(bad);
    var modified = reg.*;
    modified.resources = bad;
    bad[26].family = bad[27].family;
    try t.expectError(error.InvalidS2CallRegistry, modified.validate());
    bad[26] = reg.resources[26];
    bad[27].sha256 = bad[28].sha256;
    try t.expectError(error.InvalidS2CallRegistry, modified.validate());
    bad[27] = reg.resources[27];
    bad[28].family.?.update += 4;
    try t.expectError(error.InvalidS2CallRegistry, modified.validate());
}

test "S2 module stage bridge: original wire rejects altered A46 mode; old and no-call packets retain their previous contract" {
    var d = try open("SUIKODEN_TEST_S2_CALL_SCOPE");
    defer d.close(io);
    const raw = try d.readFileAlloc(io, "s2_events.zon", a, .limited(runtime.max_bytes));
    defer a.free(raw);
    const parsed = try runtime.load(a, raw);
    defer parsed.deinit();
    const rows = parsed.value.program_calls.?.sites;
    try t.expect(rows.len > 1);
    const field_at = std.mem.find(u8, raw, ".program_calls =") orelse return error.MissingS2ProgramRegistry;
    const val = ".mode = ";
    const at = std.mem.find(u8, raw[field_at..], val) orelse return error.MissingS2ProgramRegistry;
    raw[field_at + at + val.len] = '4';
    try t.expectError(error.S2ProgramCallMismatch, runtime.load(a, raw));
    try t.expectError(error.S2ProgramCallMismatch, runtime.program.verifySites(a, parsed.value.rooms, parsed.value.program_writes.?, rows[1..]));
    for ([_]struct { key: []const u8, has_writes: bool }{
        .{ .key = "SUIKODEN_TEST_S2_CALL_OLD", .has_writes = true },
        .{ .key = "SUIKODEN_TEST_S2_CALL_PREVIEW", .has_writes = true },
    }) |case| {
        var dir = try open(case.key);
        defer dir.close(io);
        const data = try dir.readFileAlloc(io, "s2_events.zon", a, .limited(runtime.max_bytes));
        defer a.free(data);
        const old = try runtime.load(a, data);
        defer old.deinit();
        try t.expect(old.value.program_calls == null and (old.value.program_writes != null) == case.has_writes);
    }
}

test "S1 module compatibility: normal S1 Bundle does not claim a field program reader or call lease" {
    var b = try bundle("SUIKODEN_TEST_S1_CALL");
    defer b.deinit();
    try t.expect(!b.data.isSuikoden2() and b.s2_events == null and b.s2_route_graph == null);
}
