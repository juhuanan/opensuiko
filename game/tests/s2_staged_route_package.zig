//! Headless source callback observations, not Voyage/Journey advancement.
//! Time, trigger admission, audio, field init and outer apply are NOT simulated.
const std = @import("std");
const content = @import("journey_content");
const graph = @import("s2_campaign_graph");
const exchange = content.s2_staging;
const t = std.testing;
const a = t.allocator;
const io = t.io;
fn input(key: []const u8) !std.Io.Dir {
    const path = t.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    return std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
}
fn bundle(key: []const u8) !content.Bundle {
    var d = try input(key);
    defer d.close(io);
    var diag: content.Diagnostic = .{};
    return content.Bundle.loadNative(a, io, d, &diag) catch |err| {
        std.debug.print("stage bundle {s}: {s}\n", .{ diag.path, @errorName(err) });
        return err;
    };
}
const void_addr = graph.Address{ .region = 0xff, .area = 0xff };
fn addr(r: u8, u: u8) graph.Address {
    return .{ .region = r, .area = u };
}
fn site(origin: graph.Address, logical: u8, event: u16, pc: u32) graph.paths.Site {
    return .{ .origin = origin, .logical = logical, .event = event, .pc = pc };
}
fn original(id: []const u8) ![]u8 {
    var d = try input(if (id[0] == 'W') "SUIKODEN_TEST_S2_ROUTE_WORLD_BYTES" else "SUIKODEN_TEST_S2_ROUTE_FIELD_BYTES");
    defer d.close(io);
    var buf: [16]u8 = undefined;
    const name = try std.fmt.bufPrint(&buf, "{s}.BIN", .{id});
    return d.readFileAlloc(io, name, a, .limited(1024 * 1024));
}
fn publish(s: *exchange.Session, writer: graph.paths.Site, fiber: u8) !exchange.Read {
    const r = (try s.submit(writer, fiber)).awaiting;
    try t.expect((try s.resumeStage(r, writer, fiber)) == .waiting);
    const data = try original(r.target.?.id);
    defer a.free(data);
    try s.originalReturned(r, r.target.?.lba, data);
    try t.expect(s.banks[r.bank].content == null and s.complete == false);
    try t.expect((try s.resumeStage(r, writer, fiber)) == .published);
    return r;
}
fn sample(s: *exchange.Session, r: exchange.Ticket) !exchange.Observation {
    if (!try s.observeReady(r)) return error.MissingOriginalGlobalCompletion;
    try s.observeComparison(r);
    const out = try s.observeFinal(r);
    try s.validateResidency(out);
    return out;
}

test "whole-source transfer pairs certify complete event control flow but never live bank ownership" {
    var b = try bundle("SUIKODEN_TEST_S2_STAGE_WHOLE");
    defer b.deinit();
    const p = b.s2_route_graph.?;
    const q = p.stage_paths orelse return error.MissingS2StagePaths;
    try t.expect(q.transfers == 1085 and q.with_earlier_same_bank == 365 and q.adjacent_same_bank == 257 and q.pairs.len == 182);
    var exclusive: usize = 0;
    var candidate_world: usize = 0;
    var held_source: usize = 0;
    for (q.pairs) |pair| {
        const s = pair.reader;
        const e = p.eventAt(s).?;
        const transfer = p.entry(s.origin, s.logical, s.event, s.pc).?;
        try t.expect(e.branches.len == 0 and e.trigger_mask == 1 and transfer.binding.state == .staged_bank and transfer.binding.address == null and transfer.binding.exit_slot == null);
        if (pair.roots == .ordinary_pairs_only) {
            try t.expect(std.meta.eql(s.origin, addr(8, 6)) and (s.logical == 0 or s.logical == 1) and s.event <= 1);
            exclusive += 1;
        }
        if (pair.resource.kind() == .world) candidate_world += 1;
        if (!p.find(s.origin).?.registered) held_source += 1;
    }
    // VH14 e30 forks at 46/102 and joins at 64/118. Its real adjacent
    // writer/transfer after the joins must not become a whole-root proof.
    const branched = p.entry(addr(7, 13), 0, 30, 125).?;
    try t.expect(branched.stage_hint.?.pc == 121 and branched.stage_hint.?.adjacent);
    for (q.pairs) |pair| try t.expect(!std.meta.eql(pair.reader, site(addr(7, 13), 0, 30, 125)));
    try t.expect(exclusive == 4 and candidate_world > 0 and held_source == 1);
    try t.expect(p.coverage.static_exits == 17); // not one conditional pair became a field exit
    try t.expectError(error.UnboundS2StageRootSet, p.matchingOrdinaryStageRoot(addr(2, 6), 0, 1, 60, 0)); // true concurrent mask-80 source
}
test "fresh VI07 original roots select separate arrivals and only a returned resident extent permits either sample" {
    var b = try bundle("SUIKODEN_TEST_S2_STAGE");
    defer b.deinit();
    const p = b.s2_route_graph.?;
    const from = addr(8, 6);
    const target = addr(8, 5);
    const bytes = try original("VI06");
    defer a.free(bytes);
    for ([_]u8{ 0, 1 }) |logical| {
        for ([_]i16{ 1, 78 }, [_]u8{ 2, 3 }, [_]u16{ 0, 1 }, [_]i16{ 288, 208 }, [_]i16{ 376, 1416 }) |x, face, event, dx, dy| {
            const pair = (try p.matchingOrdinaryStageRoot(from, logical, x, 23, face)).?;
            try t.expect(pair.reader.event == event and pair.bank == 1 and std.meta.eql(pair.resource, target));
            try t.expect((try p.matchingOrdinaryStageRoot(from, logical, x, 23, face ^ 1)) == null);
            const stage = site(from, logical, event, pair.writer_pc);
            // Explicit input sample: the current source was loaded into lower
            // bank, upper is observed FF/FF and no read is pending. Not a reset
            // default or a claim of naturally arriving here from New Game.
            var host = try b.observeStageVisit(from, logical, 71, .{ .banks = .{ from, void_addr }, .complete = true });
            const r = (try host.submit(stage, 0)).awaiting;
            try t.expectError(error.AwaitingS2StageIssuer, host.beginTransfer(pair.reader, 0));
            try t.expect(host.banks[r.bank].content == null and host.complete == false);
            var copy = host;
            try t.expectError(error.StaleS2StageRead, copy.originalReturned(r, r.target.?.lba, bytes));
            try t.expectError(error.WrongS2StageExtent, host.originalReturned(r, r.target.?.lba + 1, bytes));
            bytes[33] ^= 0x40;
            try t.expectError(error.WrongS2StageExtent, host.originalReturned(r, r.target.?.lba, bytes));
            bytes[33] ^= 0x40;
            try t.expect((try host.resumeStage(r, stage, 0)) == .waiting);
            try host.originalReturned(r, r.target.?.lba, bytes);
            try t.expectError(error.StaleS2StageRead, host.originalReturned(r, r.target.?.lba, bytes));
            try t.expectError(error.WrongS2StageIssuer, host.resumeStage(r, stage, 1));
            try t.expect(host.banks[r.bank].content == null and host.complete == false); // read completion is not event publication
            try t.expect((try host.resumeStage(r, stage, 0)) == .published);
            const poll = try host.beginTransfer(pair.reader, 0);
            try t.expectError(error.S2StagePhaseOrder, host.observeFinal(poll));
            const out = try sample(&host, poll);
            try t.expect(!out.clears_temp20 and out.binding.state == .mapped_event and out.binding.exit_slot == null and out.binding.arrival.?.x == dx and out.binding.arrival.?.y == dy and out.binding.arrival.?.scene == event + 1);
            try t.expect(std.meta.eql(out.publication.read, r));
            try t.expectError(error.StaleS2StageTransfer, host.observeFinal(poll));
            try t.expectError(error.AwaitingS2OuterField, host.beginTransfer(pair.reader, 0));
            try host.observeExternal(.{}); // outer phase-26 still needs this exact physical bank
            try t.expectError(error.StaleS2StageTransfer, host.validateResidency(out));
        }
    }
}
test "actual field-world source operands and independent WF background events resolve from the published winner, not lexical hints" {
    var b = try bundle("SUIKODEN_TEST_S2_STAGE");
    defer b.deinit();
    const Case = struct { r: u8, area: u8, writer: u16, wp: u32, reader: u16, rp: u32, to: []const u8, x: i16, y: i16 };
    const cases = [_]Case{
        .{ .r = 0, .area = 2, .writer = 6, .wp = 0, .reader = 6, .rp = 7, .to = "s2_world_a", .x = 584, .y = 736 },
        .{ .r = 12, .area = 0, .writer = 8, .wp = 17, .reader = 8, .rp = 21, .to = "va03_room_0", .x = 96, .y = 1424 },
        .{ .r = 1, .area = 2, .writer = 5, .wp = 3, .reader = 5, .rp = 7, .to = "s2_world_c", .x = 2296, .y = 1368 },
        .{ .r = 12, .area = 5, .writer = 1, .wp = 0, .reader = 3, .rp = 0, .to = "vb03_room_0", .x = 824, .y = 1264 },
        .{ .r = 12, .area = 5, .writer = 2, .wp = 0, .reader = 3, .rp = 0, .to = "vb04_room_0", .x = 824, .y = 1264 },
    };
    for (cases) |c| {
        const from = addr(c.r, c.area);
        const writer = site(from, 0, c.writer, c.wp);
        const reader = site(from, 0, c.reader, c.rp);
        var s = try b.observeStageVisit(from, 0, 99, .{ .banks = .{ void_addr, void_addr }, .complete = true });
        if (c.r == 12 and c.area == 5) {
            try t.expect(b.s2_route_graph.?.eventAt(writer).?.trigger_mask == 0x80);
            const e = b.s2_route_graph.?.eventAt(writer).?;
            try t.expectEqualStrings(if (c.writer == 1) "013c64021c3d04a610ff" else "013c64021c3d03a610ff", e.predicate_hex);
            try t.expect(b.s2_route_graph.?.entry(from, 0, 3, 0).?.stage_hint == null);
        }
        const r = try publish(&s, writer, if (c.writer == c.reader) 0 else 1);
        const out = try sample(&s, try s.beginTransfer(reader, 0));
        try t.expectEqualStrings(c.to, out.binding.room_id.?);
        try t.expect(out.binding.arrival.?.x == c.x and out.binding.arrival.?.y == c.y);
        try t.expect(out.clears_temp20 and out.publication.read.issue == r.issue and std.meta.eql(out.publication.read.site, writer));
    }
    // WF e3 mode1 does not read the bank in prephase. The inverse
    // background writer can legitimately win AFTER that observation.
    const wf = addr(12, 5);
    var v = try b.observeStageVisit(wf, 0, 15, .{ .banks = .{ void_addr, void_addr }, .complete = true });
    const old = try publish(&v, site(wf, 0, 1, 0), 1);
    const held = try v.beginTransfer(site(wf, 0, 3, 0), 0);
    try t.expect(try v.observeReady(held));
    try v.observeComparison(held);
    const win = try publish(&v, site(wf, 0, 2, 0), 1);
    const observed = try v.observeFinal(held);
    try v.validateResidency(observed);
    try t.expect(old.issue != win.issue and observed.publication.read.issue == win.issue);
    try t.expectEqualStrings("vb04_room_0", observed.binding.room_id.?);
}
test "superseded real same-address writer, global pending poll, replacement after comparison and unobserved prior all fail safely" {
    var b = try bundle("SUIKODEN_TEST_S2_STAGE");
    defer b.deinit();
    const from = addr(2, 6);
    const outer = site(from, 0, 9, 0);
    const background = site(from, 0, 10, 0);
    const read = site(from, 0, 9, 4);
    const wc = try original("WC");
    defer a.free(wc);
    var s = try b.observeStageVisit(from, 0, 4, .{});
    try t.expectError(error.UnobservedS2StageBank, s.submit(outer, 0));
    try s.observeExternal(.{ .banks = .{ void_addr, addr(12, 2) }, .complete = true });
    try t.expect((try s.submit(outer, 0)) == .unknown_cache); // tuple only
    try s.observeExternal(.{ .banks = .{ void_addr, void_addr }, .complete = true });
    const first = (try s.submit(outer, 0)).awaiting;
    const second = (try s.submit(background, 1)).awaiting; // overlapping real mask-1/mask-80 rectangles, identical physical resource
    try t.expect(first.issue != second.issue and first.target == second.target);
    try t.expectError(error.StaleS2StageRead, s.originalReturned(first, first.target.?.lba, wc));
    try t.expect((try s.resumeStage(first, outer, 0)) == .superseded);
    const poll = try s.beginTransfer(read, 0); // the superseded foreground fiber is now free to advance
    try t.expect(!try s.observeReady(poll));
    try s.originalReturned(second, second.target.?.lba, wc);
    try t.expect(!try s.observeReady(poll));
    try t.expect((try s.resumeStage(second, background, 1)) == .published);
    const cached = (try s.submit(background, 1)).cached;
    try t.expect(cached.read.issue == second.issue);
    const out = try sample(&s, poll);
    try t.expect(std.meta.eql(out.publication.read.site, background) and out.binding.arrival.?.x == 1616);
    // An externally replaced visit or a different read footprint cannot reuse the observation.
    var newer = try b.observeStageVisit(from, 0, 5, .{ .banks = .{ void_addr, void_addr }, .complete = true });
    try t.expectError(error.StaleS2StageTransfer, newer.validateResidency(out));

    const town = addr(0, 2);
    var m = try b.observeStageVisit(town, 0, 77, .{ .banks = .{ void_addr, void_addr }, .complete = true });
    const w = site(town, 0, 16, 0);
    const rd = site(town, 0, 16, 4);
    const old = try publish(&m, w, 0);
    const wait = try m.beginTransfer(rd, 0);
    try t.expect(try m.observeReady(wait));
    try m.observeComparison(wait);
    try t.expectError(error.AwaitingS2TransferIssuer, m.submit(w, 0));
    const missing = (try m.submit(site(town, 0, 14, 0), 1)).awaiting;
    try t.expect(missing.target == null); // this scoped package omits VA06
    try t.expectError(error.UnboundS2StageMaterial, m.originalReturned(missing, 0, ""));
    try t.expectError(error.UnboundS2StageResidency, m.observeFinal(wait));
    const back = try publish(&m, site(town, 0, 12, 0), 2);
    try t.expect(old.issue != back.issue and old.target == back.target);
    try t.expectError(error.ChangedS2StageResidency, m.observeFinal(wait));
    // Cache compares the raw selected bank even when manager+0B is false.
    // Neither a prior address nor a global busy indication proves a resident
    // extent. No original field/world room has A1F authors for both banks.
    var q = try b.observeStageVisit(town, 0, 88, .{ .banks = .{ void_addr, old.address }, .complete = false });
    try t.expect((try q.submit(w, 0)) == .unknown_cache and q.pending == null);
    try t.expect(!try q.observeReady(try q.beginTransfer(rd, 0)));
}
test "prior route graph, graphical preview and genuine S1 still load and cannot supply a staged transfer contract" {
    inline for (.{ .{ "SUIKODEN_TEST_S2_STAGE_LEGACY", true }, .{ "SUIKODEN_TEST_S2_ITEM_PREVIEW", false }, .{ "SUIKODEN_TEST_S1_ITEM_CAMPAIGN", false } }) |c| {
        var b = try bundle(c[0]);
        defer b.deinit();
        if (c[1]) try t.expect(b.s2_route_graph != null and b.s2_route_graph.?.stage_paths == null) else try t.expect(b.s2_route_graph == null);
        try t.expectError(error.MissingS2StagePaths, b.observeStageVisit(addr(0, 0), 0, 1, .{}));
    }
}

test "a locally re-stamped stage report cannot promote or suppress a root" {
    var src = try input("SUIKODEN_TEST_S2_STAGE");
    defer src.close(io);
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const name = "s2_route_graph.zon";
    const provenance = "s2_provenance.zon";
    var it = src.iterate();
    while (try it.next(io)) |entry| {
        if (std.mem.eql(u8, entry.name, name) or std.mem.eql(u8, entry.name, provenance)) continue;
        const path = try src.realPathFileAlloc(io, entry.name, a);
        defer a.free(path);
        try tmp.dir.symLink(io, path, entry.name, .{ .is_directory = entry.kind == .directory });
    }
    const raw = try src.readFileAlloc(io, name, a, .limited(graph.max_bytes));
    defer a.free(raw);
    const stamp = try src.readFileAlloc(io, provenance, a, .limited(32768));
    defer a.free(stamp);
    inline for (.{
        .{ ".roots = .ordinary_pairs_only", ".roots = .other_descriptors_present" },
        .{ ".with_earlier_same_bank = 55", ".with_earlier_same_bank = 56" },
    }) |bad| {
        const different = try std.mem.replaceOwned(u8, a, raw, bad[0], bad[1]);
        defer a.free(different);
        try t.expect(!std.mem.eql(u8, different, raw));
        const spoof = try std.mem.replaceOwned(u8, a, stamp, &graph.sha(raw), &graph.sha(different));
        defer a.free(spoof);
        try tmp.dir.writeFile(io, .{ .sub_path = name, .data = different });
        try tmp.dir.writeFile(io, .{ .sub_path = provenance, .data = spoof });
        var diag: content.Diagnostic = .{};
        if (content.Bundle.loadNative(a, io, tmp.dir, &diag)) |loaded| {
            var v = loaded;
            defer v.deinit();
            return error.AcceptedUnprovedStageRoot;
        } else |err| {
            try t.expectEqual(@as(anyerror, error.S2StageSourceMismatch), err);
            try t.expectEqualStrings(name, diag.path);
        }
    }
}

test "retail dispatcher identities cover exact A1F issue, supersession, two A20 observations and independent fiber owners" {
    const file = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_SLUS") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(file);
    const original_exe = try std.Io.Dir.cwd().readFileAlloc(io, file, a, .limited(0x9f001));
    defer a.free(original_exe);
    try t.expect(original_exe.len == 0x9f000 and std.mem.readInt(u32, original_exe[0x18..0x1c], .little) == 0x8006b000);
    inline for (.{
        .{ 0x800a0ca0, 0x800a0d8c, "5ba01d9405a462538e1f41dfe1b1304e87a1cc088ceda95732210a6afd27cb79" }, // A1F cache comparisons, invalidation and source issue
        .{ 0x800a0db8, 0x800a0e44, "1ad31bb95c14e9d56cf7e66552b6cd9a1c6c10e96c244a2048141429751b7228" }, // superseded ordinal vs busy/publish, both banks
        .{ 0x8009eca8, 0x8009ee30, "17e8c3a6ffff010a1f01ee1aa0db37599f3d122bbf1460314a4a7fdee3bb72d8" }, // A20 global readiness and conditional bank pre-comparison
        .{ 0x8009ee30, 0x8009efac, "1988017e03ef7af09cb20ef589a02c967097697e597bb76e30250ec2f5dd3a8f" }, // A20 final bank sample and group reset
        .{ 0x80092f7c, 0x80092fb8, "0d9a9300a447cb9263bbf8e69e0050cce6df2bd8afcc9ad97fe97d3df33efebd" }, // fresh visit fiber table clear
        .{ 0x8009dd94, 0x8009ddc0, "3cec88ff72f8ad403f379f455a87a8dfb0dffac4a001be46b614baed93f3ac9f" }, // event pump 35-slot bound
    }) |w| {
        const start = 2048 + w[0] - 0x8006b000;
        const end = 2048 + w[1] - 0x8006b000;
        try t.expectEqualStrings(w[2], &graph.sha(original_exe[start..end]));
    }
}
