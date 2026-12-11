//! Actual compiler output, the existing Journey reader, and original authored
//! script extents. Presence is operand coverage, not module execution.
const std = @import("std");
const wire = @import("s2_program_args");
const vm = @import("s2_event_runtime");
const content = @import("journey_content");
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
fn bundle(d: std.Io.Dir) !content.Bundle {
    var diag: content.Diagnostic = .{};
    return content.Bundle.loadNative(a, io, d, &diag) catch |e| {
        std.debug.print("program arguments {s}: {s}\n", .{ diag.path, @errorName(e) });
        return e;
    };
}

test "S2 program package: whole emitted source ordinals and independent original bytes, not held callback effects" {
    var d = try open("SUIKODEN_TEST_S2_PROGRAM_ALL");
    defer d.close(io);
    var b = try bundle(d);
    defer b.deinit();
    const p = b.s2_events orelse return error.MissingS2Events;
    const rows = p.program_writes orelse return error.MissingLowering;
    var bytes: usize = 0;
    var half: usize = 0;
    for (rows) |row| switch (row.encoding) {
        .bytes => bytes += 1,
        .halfwords => half += 1,
    };
    try t.expect(bytes == 154 and half == 40);
    var banks = try open("SUIKODEN_TEST_S2_PROGRAM_AREAS");
    defer banks.close(io);
    const Case = struct { bank: []const u8, room: []const u8, event: u16, pc: u32, script: usize, kind: wire.Encoding, values: []const u8 };
    for ([_]Case{
        .{ .bank = "VA01.BIN", .room = "va01_room_1", .event = 14, .pc = 0, .script = 20176, .kind = .bytes, .values = "01015001" },
        .{ .bank = "VD16.BIN", .room = "vd16_room_0", .event = 42, .pc = 12, .script = 7524, .kind = .halfwords, .values = "03" },
        .{ .bank = "VH02.BIN", .room = "vh02_room_1", .event = 42, .pc = 82, .script = 19088, .kind = .halfwords, .values = "00" },
    }) |c| {
        const source = try banks.readFileAlloc(io, c.bank, a, .limited(2 * 1024 * 1024));
        defer a.free(source);
        const ev = p.findRoom(c.room).?.events[c.event];
        const row = wire.lookup(rows, c.room, c.event, c.pc) orelse return error.MissingLowering;
        try t.expectEqual(c.kind, row.encoding);
        try t.expectEqualStrings(c.values, row.values_hex);
        const sl = ev.script_hex;
        const original = source[c.script..][0 .. sl.len / 2];
        const buf = try a.alloc(u8, original.len);
        defer a.free(buf);
        try t.expectEqualSlices(u8, original, try std.fmt.hexToBytes(buf, sl));
        try t.expect(original[c.pc] == (if (c.kind == .bytes) @as(u8, 0x70) else 0x86) and original[c.pc + 1] == c.values.len / 2);
        var scratch = wire.unknown;
        try row.apply(&scratch, sl, c.room, c.event, c.pc);
        if (c.kind == .halfwords) try t.expect(scratch[0] == original[c.pc + 2] and scratch[1] == 0 and scratch[2] == null);
    }
}

test "S2 program package: strict existing packet reader rejects forged literal after valid raw event data" {
    var d = try open("SUIKODEN_TEST_S2_PROGRAM_SCOPE");
    defer d.close(io);
    const raw = try d.readFileAlloc(io, "s2_events.zon", a, .limited(vm.max_bytes));
    defer a.free(raw);
    const good = try vm.load(a, raw);
    defer good.deinit();
    const rows = good.value.program_writes.?;
    try t.expectEqual(@as(usize, 10), rows.len);
    const mark = ".values_hex = \"01015001\"";
    const at = std.mem.find(u8, raw, mark) orelse return error.ExpectedOriginalRecord;
    raw[at + mark.len - 2] = '2'; // change the typed literal, not its source script
    try t.expectError(error.S2ProgramWriteMismatch, vm.load(a, raw));
    try t.expectError(error.S2ProgramWriteMismatch, wire.verify(a, good.value.rooms, rows[1..]));
    const dup = try a.alloc(wire.Write, rows.len + 1);
    defer a.free(dup);
    @memcpy(dup[0..rows.len], rows);
    dup[rows.len] = rows[0];
    try t.expectError(error.S2ProgramWriteMismatch, wire.verify(a, good.value.rooms, dup));
}
test "S2 program package: older packet has no implied writes, explicit preview does not become retail start" {
    var old = try open("SUIKODEN_TEST_S2_PROGRAM_OLD");
    defer old.close(io);
    const raw = try old.readFileAlloc(io, "s2_events.zon", a, .limited(vm.max_bytes));
    defer a.free(raw);
    const parsed = try vm.load(a, raw);
    defer parsed.deinit();
    try t.expect(parsed.value.program_writes == null);
    var d = try open("SUIKODEN_TEST_S2_PROGRAM_PREVIEW");
    defer d.close(io);
    var b = try bundle(d);
    defer b.deinit();
    try t.expect(!b.s2_retail_start_origin and b.s2_initial_party == null and b.s2_events != null);
    try t.expect(b.s2_events.?.program_writes != null); // qualified US scripts, not a new-game claim
}
test "S1 program compatibility: native Bundle uses no S2 events or operand bank" {
    var d = try open("SUIKODEN_TEST_S1_PROGRAM");
    defer d.close(io);
    var b = try bundle(d);
    defer b.deinit();
    try t.expect(!b.data.isSuikoden2() and b.s2_events == null and b.s2_initial_party == null);
}
