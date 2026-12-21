//! The ordinary nonterminal overlay queue (SLUS), not a fixed return delay.
//! Only the normalized entry roles and four temperament columns leave the compiler.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const ps1 = @import("compiler_shared").ps1_reader;
const wire = @import("s2_ordinary_formations").second_pilot;
const sector_path = "CDROM/150_BPRG/BUFF0/BP0_SEC.BIN";
const prog_base: u32 = 0x8002b000;

const Image = struct {
    bytes: []const u8,
    base: u32,
    fn offset(f: Image, addr: u32) !u32 {
        return @intCast(try ps1.toOffset(f.base, addr, f.bytes.len));
    }
    fn word(f: Image, addr: u32) !u32 {
        if (addr & 3 != 0) return error.WrongS2SecondPilotSource;
        return ps1.readU32(f.bytes, try f.offset(addr));
    }
    // All uses refer to LUI v1 / ADDIU v1,v1,lo at these original consumers.
    fn table(f: Image, hi_pc: u32, lo_pc: u32) !u32 {
        const hi = try f.word(hi_pc);
        const lo = try f.word(lo_pc);
        if (hi >> 16 != 0x3c03 or lo >> 16 != 0x2463) return error.WrongS2SecondPilotSource;
        return (hi << 16) +% @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(@as(u16, @truncate(lo)))))));
    }
    fn selector(f: Image, pc: u32) !u8 {
        const load = try f.word(pc);
        if (load >> 16 != 0x2404 or (load & 65535) > 255 or try f.word(pc + 4) != 0x0040f809)
            return error.WrongS2SecondPilotSource;
        return @truncate(load);
    }
};

const Source = struct { selector: u8, lba: u32, size: u32, dest: u32, fst: Image };
fn source(exe_bytes: []const u8, fst_entry: anytype) !Source {
    if (!std.mem.eql(u8, &catalog.sha256Hex(exe_bytes), "7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1") or
        !std.mem.eql(u8, &catalog.sha256Hex(fst_entry.bytes), "fa0153a38ccaec547a78e312a290b7259bb849d3cc7b95d65b2ee601407fe5a2"))
        return error.WrongS2SecondPilotSource;
    const e = Image{ .bytes = exe_bytes[2048..], .base = try ps1.readU32(exe_bytes, 24) };
    if (fst_entry.lba != try e.word(0x800e9828) or fst_entry.size != try e.word(0x800e9824) or fst_entry.size != fst_entry.bytes.len)
        return error.WrongS2SecondPilotRead;
    const f = Image{ .bytes = fst_entry.bytes, .base = prog_base };
    // FST enqueues only after checking all three terminal flags; selector 113
    // and the branches with no new command program are not continuations.
    const sel = try f.selector(0x8003fb70);
    const table = try e.table(0x800d4700, 0x800d470c);
    if (table != try e.table(0x800d4684, 0x800d4698) or sel != 109) return error.WrongS2SecondPilotSource;
    const desc = try e.word(table + 4 * @as(u32, sel));
    const hi = try e.word(0x800d46f0);
    const lo = try e.word(0x800d471c);
    if (hi >> 16 != 0x3c05 or lo >> 16 != 0x34a5) return error.WrongS2SecondPilotSource;
    return .{ .selector = sel, .size = try e.word(desc), .lba = try e.word(desc + 4), .dest = (hi << 16) | (lo & 65535), .fst = f };
}

fn decode(req: Source, raw: []const u8, kotei: []const u8) !wire.Packet {
    if (kotei.len != 83 * 18) return error.WrongS2SecondPilotSource;
    if (req.size != raw.len or req.dest != prog_base or !std.mem.eql(u8, &catalog.sha256Hex(raw), "169b862963ef25dbf51a0295313e2545422baca0221c7ddb631896befa712b09"))
        return error.WrongS2SecondPilotSource;
    const s = Image{ .bytes = raw, .base = req.dest };
    if (try s.selector(0x8003f328) != req.selector) return error.WrongS2SecondPilotSource;
    const header = try s.word(req.dest);
    const init = try s.word(header);
    // SEC initializer copies the actual newly loaded header[1] to +8992.
    if (try s.word(init) != 0x8c822318 or try s.word(init + 8) != 0x8c420004 or
        try s.word(init + 20) != 0xac822320 or try s.word(header + 8) != 0) return error.WrongS2SecondPilotSource;
    const tab = try s.offset(try s.table(0x8004c6a0, 0x8004c6a4));
    const first_tab = try req.fst.offset(try req.fst.table(0x8004cecc, 0x8004ced0));
    // Both authentic programs' independent references address four columns
    // of six. First two govern the next round; the old on-hit pair alone
    // aliases classes, e.g. 1 and 2, so it cannot recover a character's class.
    if (raw.len - tab < 24 or req.fst.bytes.len - first_tab < 24 or
        !std.mem.eql(u8, raw[tab..][0..24], req.fst.bytes[first_tab..][0..24])) return error.WrongS2SecondPilotSource;
    var p = wire.Packet{ .selector = req.selector, .lba = req.lba, .bytes = req.size, .destination = req.dest, .header_offset = try s.offset(header), .init_offset = try s.offset(init), .pilot_offset = try s.offset(try s.word(header + 4)), .class_table_offset = tab, .classes = undefined, .opening_classes = undefined };
    for (&p.opening_classes, 0..) |*row, i| row.* = kotei[18 * i + 17] >> 4;
    for (&p.classes, 0..) |*row, i| row.* = .{ .decay = raw[tab + i], .retain_at = raw[tab + 6 + i], .hit_base = raw[tab + 12 + i], .hit_scale = raw[tab + 18 + i] };
    try p.validate();
    return p;
}

// Cold BOOT copies the packed ALL.BIN into save+80F4. The 83 fixed actor
// rows start after its 256 class/tag bytes; separate KOTEI.BIN is not the
// new-game material. These immutable classes do not refill current gear/HP.
fn openingKotei(all: []const u8) ![]const u8 {
    if (all.len != 4974 or !std.mem.eql(u8, &catalog.sha256Hex(all), "f7e5bdd15858f4072cbd02315646fe3b9add5307aded93cea77776149ac80e43"))
        return error.WrongS2ContinuationActors;
    return all[256..][0 .. 83 * 18];
}

/// Use the exporter-owned EXE and FST. This is normalized material for a
/// real pending nonterminal transition, not an acknowledgement by the runtime.
pub fn acquire(io: std.Io, scratch: std.mem.Allocator, image: anytype, rows: []const catalog.CatalogEntry, exe: []const u8, fst: anytype, battle_dir: std.Io.Dir) !wire.Packet {
    const req = try source(exe, fst);
    const sec = try catalog.findEntry(rows, sector_path);
    const actors = try catalog.findEntry(rows, "CDROM/280_GAME/ALL.BIN");
    if (sec.dir or req.lba != sec.lba or req.size != sec.size or actors.dir or actors.lba != 122103 or actors.size != 4974) return error.WrongS2SecondPilotRead;
    const all = try image.extract(io, scratch, actors.lba, actors.size);
    defer scratch.free(all);
    const k = try openingKotei(all);
    const raw = try image.extract(io, scratch, sec.lba, sec.size);
    defer scratch.free(raw);
    var packet = try decode(req, raw, k);
    packet.command_rules = try @import("s2_battle_menu_source.zig").acquire(io, scratch, image, rows, raw, exe);
    packet.status_sheet = try @import("s2_battle_status_sheet.zig").emit(io, scratch, battle_dir, raw, req.dest, exe);
    packet.record_pages = try @import("s2_battle_status_sheet.zig").emitRecordPages(io, scratch, battle_dir, raw, req.dest, exe);
    return packet;
}

test "original SEC resource, class decay, and one-use physical read identity" {
    var storage = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer storage.deinit();
    const a = storage.allocator();
    const io = std.testing.io;
    const env = std.testing.environ;
    const program = env.getAlloc(a, "SUIKODEN_TEST_S2_NEXT_PROGRAM") catch return error.SkipZigTest;
    const dir = std.Io.Dir.cwd();
    const raw = try dir.readFileAlloc(io, program, a, .limited(1024 * 1024));
    const exe = try dir.readFileAlloc(io, try env.getAlloc(a, "SUIKODEN_TEST_S2_OPENING_SLUS"), a, .limited(1024 * 1024));
    const fst = try dir.readFileAlloc(io, try env.getAlloc(a, "SUIKODEN_TEST_S2_FST_SOURCE"), a, .limited(1024 * 1024));
    const all = try dir.readFileAlloc(io, try env.getAlloc(a, "SUIKODEN_TEST_S2_NEXT_ALL"), a, .limited(8192));
    const k = try openingKotei(all);
    const entry = .{ .lba = @as(u32, 96793), .size = @as(u32, 170380), .bytes = fst };
    const req = try source(exe, entry);
    // Independently inspect the original two dispatch chains: the +48
    // callback belongs to the current graphics pass, not to the next input
    // call or a fabricated timer. Check the dispatcher and effect disposer.
    const e = Image{ .base = try ps1.readU32(exe, 24), .bytes = exe[2048..] };
    const sec = Image{ .base = prog_base, .bytes = raw };
    for ([_]struct { u32, u32 }{
        .{ 0x800bb484, 0x800c5cc4 }, .{ 0x800bbe74, 0x800d45bc },
        .{ 0x800bbf90, 0x800ce4b8 }, .{ 0x800bbf98, 0x800ce7ac },
        .{ 0x800ce4d8, 0x800755e8 }, .{ 0x800ce4e4, 0x800755e8 },
        .{ 0x800bb550, 0x800c5504 }, .{ 0x800c5548, 0x800c513c },
        .{ 0x800c5498, 0x800ca650 }, .{ 0x800c54a0, 0x800cf7d0 },
    }) |r| try std.testing.expectEqual(0x0c000000 | ((r[1] >> 2) & 0x03ffffff), try e.word(r[0]));
    // FST selects 113 on no eligible foes; never confuse it with the
    // adjacent conditional 109 (and the no-party branch queues neither).
    try std.testing.expectEqual(@as(u32, 0x24040071), try req.fst.word(0x8003fb40));
    try std.testing.expectEqual(@as(u32, 0x8e430030), try e.word(0x800ca70c));
    try std.testing.expectEqual(@as(u32, 0x0060f809), try e.word(0x800ca720));
    try std.testing.expectEqual(@as(u32, 0xac620030), try sec.word(0x8002c1d0));
    try std.testing.expectEqual(@as(u32, 0x34630020), try sec.word(0x8004be98));
    try std.testing.expectEqual(@as(u32, 0xae220030), try sec.word(0x8004bef8));
    const p = try decode(req, raw, k);
    const z = try @import("compiler_shared").zon_fmt.stringifyAlloc(a, p);
    @setEvalBranchQuota(30_000);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const loaded = try std.zon.parse.fromSlice(wire.Packet, .{ .gpa = a, .arena = a, .source = try a.dupeSentinel(u8, z, 0), .diagnostics = &diagnostics });
    try std.testing.expectEqualDeep(p, loaded);
    const riou = try loaded.classFor(1);
    const jowy = try loaded.classFor(80);
    try std.testing.expectEqual([4]u8{ 5, 80, 15, 10 }, [4]u8{ riou.decay, riou.retain_at, riou.hit_base, riou.hit_scale });
    try std.testing.expectEqual([4]u8{ 10, 40, 5, 5 }, [4]u8{ jowy.decay, jowy.retain_at, jowy.hit_base, jowy.hit_scale });
    for ([3]u8{ 34, 44, 53 }) |cid| try std.testing.expectError(error.UnboundS2ContinuationClass, loaded.classFor(cid));
    var altered = loaded;
    altered.opening_classes[1] = 2; // class2 also gains 15/10, but retains at 90 not 80
    try std.testing.expectError(error.UnboundS2SecondPilot, altered.validate());
    var moved = loaded;
    moved.pilot_offset = loaded.init_offset;
    try std.testing.expectError(error.UnboundS2SecondPilot, moved.validate());
    try std.testing.expectError(error.WrongS2SecondPilotSource, decode(try source(exe, entry), fst, k));
    const Read = struct { lba: u32, bytes: u32, destination: u32, completed: bool = false };
    var read = Read{ .lba = @intCast(p.lba), .bytes = @intCast(p.bytes), .destination = 0x8002b000 };
    var other = read;
    var queue: u8 = 0;
    const lease = wire.Lease{ .owner = &queue, .visit = 1, .generation = 2, .issue = 1 };
    const borrowed = try loaded.forRead(109, &read, lease);
    try std.testing.expect(borrowed.isFor(&loaded, &read, lease) and !borrowed.isFor(&loaded, &other, lease));
    var next = lease;
    next.issue += 1;
    try std.testing.expect(!borrowed.isFor(&loaded, &read, next));
    try std.testing.expectError(error.WrongS2SecondPilotRead, loaded.forRead(113, &read, lease));
    read.completed = true;
    try std.testing.expect(!borrowed.isFor(&loaded, &read, lease));
}
