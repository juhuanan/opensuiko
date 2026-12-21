//! Compiler diagnostics, never a runtime dispatch table. The denominator is
//! original (overlay, logical scene, event ordinal, stream, byte PC), not the
//! number of rooms a player can reach. Aliased scripts have distinct owners.
const std = @import("std");
const walk = @import("s2_field_isa");
const grammar = walk.width;
const program = @import("s2_program_args");
const support = @import("s2_opcode_support.zig");
const zon = @import("compiler_shared").zon_fmt;
const identity = @import("compiler_shared").identity;

const Namespace = enum { action, predicate };
const Bucket = enum { modeled, partial, consume_only, unsupported, no_op, structural };
const buckets = std.enums.values(Bucket);
const all_namespaces = std.enums.values(Namespace);
const tsv_name = "s2_opcode_sites.tsv";
pub const report_name = "s2_opcode_coverage.zon";
const tsv_header = "overlay\tscene\tevent\tstream\tstream_offset\tpc\topcode_hex\tpacket\twidth\toperand_counts\trejoin_pc\tflow\tmode_evidence\n";

fn bucket(entry: support.Entry) Bucket {
    return if (entry.status) |status| switch (status) {
        .modeled => .modeled,
        .partial => .partial,
        .consume_only => .consume_only,
        .unsupported => .unsupported,
        .no_op => .no_op,
    } else .structural;
}

const Location = struct { overlay: usize = 0, scene: usize = 0, event: usize = 0 };
pub const Counts = struct {
    bounded_pcs: usize = 0,
    exact_width: usize = 0,
    conditional_width: usize = 0,
    conditional_rejoins: usize = 0,
    unknown_width: usize = 0,
    truncated: usize = 0,
    no_success: usize = 0,
    affected_overlays: usize = 0,
    affected_scenes: usize = 0,
    affected_events: usize = 0,
};
const Cell = struct {
    n: Counts = .{},
    last: Location = .{},

    fn add(c: *Cell, loc: Location, w: grammar.Width, join: ?usize) void {
        c.n.bounded_pcs += 1;
        switch (w) {
            .exact => c.n.exact_width += 1,
            .conditional => {
                c.n.conditional_width += 1;
                if (join != null) c.n.conditional_rejoins += 1;
            },
            .unknown => c.n.unknown_width += 1,
            .truncated => c.n.truncated += 1,
            .no_success => c.n.no_success += 1,
        }
        if (c.last.overlay != loc.overlay) c.n.affected_overlays += 1;
        if (c.last.scene != loc.scene) c.n.affected_scenes += 1;
        if (c.last.event != loc.event) c.n.affected_events += 1;
        c.last = loc;
    }
};
pub const Split = struct { source: Counts, event_packet: Counts, source_only: Counts };
const Group = struct {
    source: Cell = .{},
    emitted: Cell = .{},
    withheld: Cell = .{},

    fn add(g: *Group, loc: Location, emitted: bool, w: grammar.Width, join: ?usize) void {
        g.source.add(loc, w, join);
        (if (emitted) &g.emitted else &g.withheld).add(loc, w, join);
    }

    fn split(g: Group) Split {
        return .{ .source = g.source.n, .event_packet = g.emitted.n, .source_only = g.withheld.n };
    }
};

pub const OpcodeRow = struct { stream: Namespace, opcode: u8, native: support.Native, runtime: ?support.Status, counts: Split };
pub const ClassRow = struct { stream: Namespace, runtime: Bucket, counts: Split };
pub const Totals = struct { overlays: usize = 0, scenes: usize = 0, emitted_scenes: usize = 0, source_events: usize = 0, emitted_events: usize = 0, withheld_events: usize = 0, analysis_limited_streams: usize = 0 };
pub const Manifest = struct {
    schema: []const u8 = "suikoden2-opcode-coverage/1",
    scope: []const u8,
    release: []const u8,
    grammar: enum { slus_009_58, unqualified_release },
    semantics: []const u8 = "journey-s2-event-runtime/1",
    measure: []const u8 = "bounded descriptor-local source PCs; not execution, reachability or completed gameplay",
    conditional_contract: []const u8 = "A21/A4B depend on distinct live party counts and may stall; A41 depends on live actor count and kinds. Only common bounded forward continuations are indexed, never a preferred arm.",
    event_packet_sha256: []const u8,
    scene_sources_sha256: []const u8,
    sites: []const u8 = tsv_name,
    sites_sha256: []const u8,
    totals: Totals,
    classes: []const ClassRow,
    opcodes: []const OpcodeRow,
};

pub const ModuleCall = struct { scene: u8, event: u16, script_offset: u32, pc: u32, bytes: u16, sha256: [64]u8 };

pub const RosterCall = ModuleCall;
/// Original exact-width route/staging starts and lexical control evidence
/// from this overlay only. A physical source PC is never an execution claim.
pub const RouteMark = struct { scene: u8, event: u16, script_offset: u32, pc: u32, bytes: u16, branch: bool };

pub const Audit = struct {
    module_calls: std.ArrayList(ModuleCall) = .empty,
    roster_calls: std.ArrayList(RosterCall) = .empty,
    route_marks: std.ArrayList(RouteMark) = .empty,
    // Sparse lowered writes borrow literals from the long-lived emitted room,
    // never from the short-lived original overlay read.
    program_writes: std.ArrayList(program.Write) = .empty,
    program_calls: std.ArrayList(program.calls.Call) = .empty,
    camera_pans: std.ArrayList(program.pan.Site) = .empty,
    actor_paths: std.ArrayList(program.actor_paths.Site) = .empty,
    actor_effects: std.ArrayList(program.effects.Site) = .empty,
    level_floors: std.ArrayList(program.levels.Site) = .empty,
    allocator: std.mem.Allocator,
    qualified: bool,
    totals: Totals = .{},
    loc: Location = .{},
    by_op: [2][256]Group = @splat(@splat(.{})),
    by_class: [2][buckets.len]Group = @splat(@splat(.{})),
    bgm_ids: [256]bool = @splat(false),
    rows: std.Io.Writer.Allocating,

    pub fn init(gpa: std.mem.Allocator, qualified: bool) !Audit {
        var a = Audit{ .allocator = gpa, .qualified = qualified, .rows = .init(gpa) };
        errdefer a.deinit();
        try a.rows.writer.writeAll(tsv_header);
        return a;
    }

    pub fn deinit(a: *Audit) void {
        a.module_calls.deinit(a.allocator);
        a.roster_calls.deinit(a.allocator);
        a.route_marks.deinit(a.allocator);
        a.program_writes.deinit(a.allocator);
        a.program_calls.deinit(a.allocator);
        a.camera_pans.deinit(a.allocator);
        for (a.actor_paths.items) |row| row.release(a.allocator);
        a.actor_paths.deinit(a.allocator);
        a.actor_effects.deinit(a.allocator);
        a.level_floors.deinit(a.allocator);
        a.rows.deinit();
    }

    /// Original streams remain in the short-lived overlay arena here. Compare
    /// each bound row to the actual normalized packet, not a reconstructed
    /// room name or an assumed subset. Never decode an unqualified release.
    pub fn observe(a: *Audit, scratch: std.mem.Allocator, overlay: anytype, original: anytype, packets: anytype) !void {
        a.module_calls.clearRetainingCapacity();
        a.roster_calls.clearRetainingCapacity();
        a.route_marks.clearRetainingCapacity();
        if (overlay.scenes.len != original.len) return error.OpcodeSceneMismatch;
        a.loc.overlay += 1;
        a.totals.overlays += 1;
        var packet_idx: usize = 0;
        for (original, overlay.scenes) |scene, binding| {
            if (scene.scene_index != binding.logical or scene.events.len != binding.event_count) return error.OpcodeSceneMismatch;
            a.loc.scene += 1;
            a.totals.scenes += 1;
            const emitted = binding.room_id != null;
            if (binding.room_id) |id| {
                if (packet_idx >= packets.len) return error.OpcodeSceneMismatch;
                const p = packets[packet_idx];
                if (!eq(p.room_id, id) or !eq(p.area_id, overlay.id) or p.scene_index != binding.logical or p.events.len != scene.events.len or binding.withheld.len != 0)
                    return error.OpcodeSceneMismatch;
                a.totals.emitted_scenes += 1;
            } else if (binding.withheld.len != scene.events.len) return error.OpcodeSceneMismatch;
            for (scene.events, 0..) |ev, ordinal| {
                if (ordinal != ev.source_index) return error.OpcodeOrdinalMismatch;
                if (emitted) {
                    const actual = packets[packet_idx].events[ordinal];
                    if (!eq(actual.script_hex, ev.script_hex) or !eq(actual.predicate_hex, ev.predicate_hex) or actual.trigger_mask != ev.trigger_mask) return error.OpcodePacketMismatch;
                    a.totals.emitted_events += 1;
                } else {
                    const held = binding.withheld[ordinal];
                    if (held.ordinal != ordinal or !eq(held.script_hex, ev.script_hex) or !eq(held.predicate_hex, ev.predicate_hex) or held.trigger_mask != ev.trigger_mask) return error.OpcodePacketMismatch;
                    a.totals.withheld_events += 1;
                }
                a.loc.event += 1;
                a.totals.source_events += 1;
                if (!a.qualified) continue;
                var ev_mem = std.heap.ArenaAllocator.init(scratch);
                defer ev_mem.deinit();
                const tmp = ev_mem.allocator();
                var sink = Sink{ .audit = a, .overlay = overlay.id, .scene = binding.logical, .event = ordinal, .emitted = emitted, .ns = .predicate, .stream_offset = ev.predicate_offset, .bytes = try fromHex(tmp, ev.predicate_hex) };
                try sink.scan(tmp);
                sink.ns = .action;
                if (emitted) sink.output = .{ .room = packets[packet_idx].room_id, .script = packets[packet_idx].events[ordinal].script_hex };
                sink.stream_offset = ev.script_offset;
                sink.bytes = try fromHex(tmp, ev.script_hex);
                try sink.scan(tmp);
            }
            if (emitted) packet_idx += 1;
        }
        if (packet_idx != packets.len) return error.OpcodeSceneMismatch;
    }

    pub fn write(a: *Audit, io: std.Io, mem: std.mem.Allocator, dir: std.Io.Dir, scope: []const u8, release: []const u8, event_hash: []const u8, scene_hash: []const u8) ![64]u8 {
        const index = a.rows.written();
        try dir.writeFile(io, .{ .sub_path = tsv_name, .data = index });
        var opcodes: std.ArrayList(OpcodeRow) = .empty;
        var classes: std.ArrayList(ClassRow) = .empty;
        for (all_namespaces, 0..) |ns, i| {
            if (!a.qualified) break;
            for (buckets, a.by_class[i]) |b, g| try classes.append(mem, .{ .stream = ns, .runtime = b, .counts = g.split() });
            for (a.by_op[i], 0..) |g, op| {
                // Include every native slot, even if never seen. Out-of-table
                // bytes appear only at a genuinely established PC.
                const entry = if (ns == .action) support.action(@intCast(op)) else support.predicate(@intCast(op));
                if (entry.native == .outside_dispatch and g.source.n.bounded_pcs == 0) continue;
                try opcodes.append(mem, .{ .stream = ns, .opcode = @intCast(op), .native = entry.native, .runtime = entry.status, .counts = g.split() });
            }
        }
        const bytes = try zon.stringifyAlloc(mem, Manifest{ .scope = scope, .release = release, .grammar = if (a.qualified) .slus_009_58 else .unqualified_release, .event_packet_sha256 = event_hash, .scene_sources_sha256 = scene_hash, .sites_sha256 = &identity.sha256Hex(index), .totals = a.totals, .classes = classes.items, .opcodes = opcodes.items });
        try dir.writeFile(io, .{ .sub_path = report_name, .data = bytes });
        return identity.sha256Hex(bytes);
    }
};

fn eq(x: []const u8, y: []const u8) bool {
    return std.mem.eql(u8, x, y);
}

fn fromHex(a: std.mem.Allocator, hex: []const u8) ![]const u8 {
    if (hex.len % 2 != 0) return error.InvalidHex;
    return std.fmt.hexToBytes(try a.alloc(u8, hex.len / 2), hex);
}

const Sink = struct {
    audit: *Audit,
    overlay: []const u8,
    scene: u8,
    event: usize,
    emitted: bool,
    ns: Namespace,
    stream_offset: usize,
    bytes: []const u8,
    output: ?struct { room: []const u8, script: []const u8 } = null,
    staged: ?struct { start: usize, end: usize } = null,

    fn scan(s: *Sink, scratch: std.mem.Allocator) !void {
        const result = if (s.ns == .action) walk.actions(scratch, s.bytes, s) else walk.predicates(scratch, s.bytes, s);
        result catch |err| switch (err) {
            error.S2OpcodeAnalysisLimit => {
                // No site was published by the walker on budget/size failure.
                // Source transport remains intact; distinguish a local limit
                // from an unknown native opcode or an unsupported effect.
                s.audit.totals.analysis_limited_streams += 1;
                const w = if (s.ns == .action) grammar.action(s.bytes, .{}) else grammar.predicate(s.bytes);
                try s.writeSite(0, w, "held_analysis_limit", null);
            },
            else => return err,
        };
    }

    pub fn site(s: *Sink, pc: usize, w: grammar.Width, edge: walk.Edge, join: ?usize) !void {
        if (s.output) |o| {
            if (program.lower(o.room, @intCast(s.event), o.script, s.bytes, pc, w, edge)) |row| try s.audit.program_writes.append(s.audit.allocator, row);
            if (program.calls.lower(o.room, @intCast(s.event), s.bytes, pc, w, edge)) |c| try s.audit.program_calls.append(s.audit.allocator, c);
            if (s.audit.qualified) {
                if (program.pan.lower(o.room, @intCast(s.event), s.bytes, pc, w, edge)) |p| {
                    try s.audit.camera_pans.append(s.audit.allocator, p);
                }
                if (try program.actor_paths.lower(s.audit.allocator, o.room, @intCast(s.event), o.script, s.bytes, pc, w, edge)) |row| {
                    errdefer row.release(s.audit.allocator);
                    try s.audit.actor_paths.append(s.audit.allocator, row);
                }
                if (program.levels.lower(o.room, @intCast(s.event), s.bytes, pc, w, edge)) |row| {
                    try s.audit.level_floors.append(s.audit.allocator, row);
                }
                if (program.effects.lower(o.room, @intCast(s.event), s.bytes, pc, w, edge)) |row| {
                    try s.audit.actor_effects.append(s.audit.allocator, row);
                }
            }
        }
        // Only the bounded walk may mint a physical callsite, never the
        // diagnostic-only budget/unknown fallback below. Keep no raw bytes.
        if (s.ns == .action and s.bytes[pc] == 0x60 and w == .exact and edge == .flow_barrier) {
            const n = 1 + w.exact;
            if (n > s.bytes.len - pc) return error.OpcodeOutsideOwner;
            try s.audit.module_calls.append(s.audit.allocator, .{ .scene = s.scene, .event = @intCast(s.event), .script_offset = @intCast(s.stream_offset), .pc = @intCast(pc), .bytes = @intCast(n), .sha256 = @import("compiler_shared").catalog.sha256Hex(s.bytes[pc..][0..n]) });
        }
        if (s.ns == .action and w == .exact) {
            const count = w.exact + 1;
            if (count > s.bytes.len - pc) return error.OpcodeOutsideOwner;
            const op = s.bytes[pc];
            const branch = switch (op) {
                0x28, 0x29, 0x31, 0x32, 0x33 => true,
                0xff => count == 2 and s.bytes[pc + 1] != 0xfe,
                else => false,
            };
            if (branch or op == 0x0c or op == 0x0d or op == 0x1f or op == 0x20 or op == 0x23)
                try s.audit.route_marks.append(s.audit.allocator, .{ .scene = s.scene, .event = @intCast(s.event), .script_offset = @intCast(s.stream_offset), .pc = @intCast(pc), .bytes = @intCast(count), .branch = branch });
        }
        // The walker publishes ascending established starts. A byte that
        // merely looks like 46 in a counted payload cannot satisfy this join.
        if (s.ns == .action) {
            const op = s.bytes[pc];
            if (s.staged) |staged| {
                if (pc == staged.end and w == .exact and w.exact == 2 and
                    op == 0x46 and edge == .ordinary and s.bytes.len - pc >= 3 and
                    (s.bytes[pc + 1] == 0 or s.bytes[pc + 1] == 2) and s.bytes[pc + 2] == 0)
                {
                    const ins = s.bytes[staged.start .. pc + 3];
                    try s.audit.roster_calls.append(s.audit.allocator, .{
                        .scene = s.scene,
                        .event = @intCast(s.event),
                        .script_offset = @intCast(s.stream_offset),
                        .pc = @intCast(staged.start),
                        .bytes = @intCast(ins.len),
                        .sha256 = identity.sha256Hex(ins),
                    });
                }
                s.staged = null;
            }
            if (op == 0x70 and w == .exact and edge == .ordinary) {
                const n = w.exact;
                if (n >= 3 and n <= s.bytes.len - pc - 1) s.staged = .{ .start = pc, .end = pc + 1 + n };
            }
            if (s.emitted and op == 0x65 and pc + 2 < s.bytes.len and s.bytes[pc + 1] == 0 and s.bytes[pc + 2] != 0) {
                s.audit.bgm_ids[s.bytes[pc + 2]] = true;
            }
        }
        return s.writeSite(pc, w, @tagName(edge), join);
    }

    fn writeSite(s: *Sink, pc: usize, w: grammar.Width, edge: []const u8, join: ?usize) !void {
        const op = s.bytes[pc];
        const entry = if (s.ns == .action) support.action(op) else support.predicate(op);
        const i = @backingInt(s.ns);
        s.audit.by_op[i][op].add(s.audit.loc, s.emitted, w, join);
        s.audit.by_class[i][@backingInt(bucket(entry))].add(s.audit.loc, s.emitted, w, join);
        const out = &s.audit.rows.writer;
        try out.print("{s}\t{d}\t{d}\t{s}\t{d}\t{d}\t{x:0>2}\t{s}\t{s}\t", .{ s.overlay, s.scene, s.event, @tagName(s.ns), s.stream_offset, pc, op, if (s.emitted) "emitted" else "withheld", @tagName(w) });
        var route: ?support.Route = null;
        switch (w) {
            .exact => |n| {
                if (n > s.bytes.len - pc - 1) return error.OpcodeOutsideOwner;
                try out.print("{d}", .{n});
                const operands = s.bytes[pc + 1 ..][0..n];
                route = if (s.ns == .action) support.actionRoute(op, operands) else support.predicateRoute(op, operands);
            },
            .conditional => |alt| {
                try out.print("{d}..{d}", .{ alt.first, alt.last });
                if (alt.extra) |n| try out.print("|{d}", .{n});
            },
            else => try out.writeByte('-'),
        }
        try out.writeByte('\t');
        if (join) |j| try out.print("{d}", .{j}) else try out.writeByte('-');
        try out.print("\t{s}\t{s}\n", .{ edge, if (route) |r| @tagName(r) else "-" });
    }
};

test "scene and event coverage is distinct even for shared bodies and partially withheld areas" {
    var g: Group = .{};
    g.add(.{ .overlay = 1, .scene = 1, .event = 1 }, true, .{ .exact = 1 }, null);
    g.add(.{ .overlay = 1, .scene = 1, .event = 1 }, true, .{ .exact = 2 }, null);
    g.add(.{ .overlay = 1, .scene = 2, .event = 2 }, false, .{ .conditional = .{ .first = 3, .last = 3, .extra = 5 } }, 9);
    try std.testing.expectEqual(@as(usize, 3), g.source.n.bounded_pcs);
    try std.testing.expectEqual(@as(usize, 1), g.source.n.affected_overlays);
    try std.testing.expectEqual(@as(usize, 2), g.source.n.affected_scenes);
    try std.testing.expectEqual(@as(usize, 1), g.withheld.n.conditional_rejoins);
    try std.testing.expectEqual(@as(usize, 1), g.emitted.n.affected_events);
}

test "normal emission compares source and packet, never labels a different row as emitted" {
    const a = std.testing.allocator;
    const E = struct { source_index: u16 = 0, ordinal: u16 = 0, trigger_mask: u8 = 1, predicate_hex: []const u8 = "00ff", script_hex: []const u8 = "2101002e49fffffe", predicate_offset: usize = 100, script_offset: usize = 110 };
    const Src = struct { scene_index: u8, events: []const E };
    const Binding = struct { logical: u8, event_count: usize, room_id: ?[]const u8, withheld: []const E };
    const Packet = struct { scene_index: u8, area_id: []const u8, room_id: []const u8, events: []const E };
    const scenes = [_]Src{ .{ .scene_index = 0, .events = &.{.{}} }, .{ .scene_index = 1, .events = &.{.{}} } };
    const overlay = .{ .id = "example", .scenes = [_]Binding{ .{ .logical = 0, .event_count = 1, .room_id = "bound", .withheld = &.{} }, .{ .logical = 1, .event_count = 1, .room_id = null, .withheld = &.{.{}} } } };
    var packet = [_]Packet{.{ .scene_index = 0, .area_id = "example", .room_id = "bound", .events = &.{.{}} }};
    var audit = try Audit.init(a, true);
    defer audit.deinit();
    try audit.observe(a, overlay, &scenes, &packet);
    try std.testing.expectEqual(@as(usize, 1), audit.totals.emitted_events);
    try std.testing.expectEqual(@as(usize, 1), audit.totals.withheld_events);
    const projected = audit.by_op[@backingInt(Namespace.action)][0x21].split();
    try std.testing.expectEqual(@as(usize, 2), projected.source.conditional_rejoins);
    try std.testing.expectEqual(@as(usize, 1), projected.event_packet.affected_scenes);
    try std.testing.expectEqual(@as(usize, 0), audit.by_op[@backingInt(Namespace.action)][0x2e].source.n.bounded_pcs); // branch-exclusive
    packet[0].events = &.{.{ .script_hex = "49fffffe" }};
    try std.testing.expectError(error.OpcodePacketMismatch, audit.observe(a, overlay, &scenes, &packet));
    var foreign = try Audit.init(a, false);
    defer foreign.deinit();
    packet[0].events = &.{.{}};
    try foreign.observe(a, overlay, &scenes, &packet);
    try std.testing.expectEqual(@as(usize, 2), foreign.totals.source_events);
    try std.testing.expectEqualStrings(tsv_header, foreign.rows.written());
}

test "regular whole-disc compiler accounts for source, withheld and runtime-bound opcode families" {
    const a = std.testing.allocator;
    const path = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_OPCODE_WHOLE") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer dir.close(io);
    const bytes = try dir.readFileAlloc(io, report_name, a, .limited(1024 * 1024));
    defer a.free(bytes);
    const parsed = try zon.parseFromSlice(Manifest, a, bytes, .{});
    defer parsed.deinit();
    const m = parsed.value;
    try std.testing.expectEqualStrings("all", m.scope);
    try std.testing.expectEqualStrings("north_america_1_0", m.release);
    try std.testing.expect(m.grammar == .slus_009_58);
    try std.testing.expectEqual(@as(usize, 244), m.totals.overlays);
    try std.testing.expectEqual(@as(usize, 641), m.totals.scenes);
    try std.testing.expectEqual(@as(usize, 621), m.totals.emitted_scenes);
    try std.testing.expectEqual(@as(usize, 21144), m.totals.emitted_events);
    try std.testing.expectEqual(@as(usize, 708), m.totals.withheld_events);
    try std.testing.expectEqual(@as(usize, 0), m.totals.analysis_limited_streams);
    const expect = std.testing.expect;
    for (m.opcodes) |row| {
        const n = row.counts.source;
        try expect(n.bounded_pcs == row.counts.event_packet.bounded_pcs + row.counts.source_only.bounded_pcs);
        try expect(n.bounded_pcs == n.exact_width + n.conditional_width + n.unknown_width + n.truncated + n.no_success);
        try expect(n.affected_overlays <= n.affected_scenes and n.affected_scenes <= n.affected_events and n.affected_events <= n.bounded_pcs);
        if (row.stream == .action and row.opcode == 0x21) try expect(n.conditional_rejoins > 0 and n.conditional_rejoins < n.conditional_width);
        if (row.stream == .action and row.opcode == 0x73) {
            try expect(n.bounded_pcs == 209 and n.exact_width == 209);
            try expect(row.counts.event_packet.bounded_pcs == 206 and row.counts.source_only.bounded_pcs == 3);
        }
        if (row.stream == .action and row.opcode == 0x41) try expect(n.conditional_width > 0 and n.conditional_rejoins == 0);
        if (row.stream == .predicate and row.opcode == 0xff) try expect(row.runtime == null and n.bounded_pcs == m.totals.source_events);
    }
    try expect(m.opcodes.len == 135 + 41 + 2); // two distinct structural FF markers
    try expect(m.classes.len == all_namespaces.len * buckets.len);
    for ([_][]const u8{ tsv_name, "s2_events.zon", "s2_scene_sources.zon" }, [_][]const u8{ m.sites_sha256, m.event_packet_sha256, m.scene_sources_sha256 }) |file, expected| {
        const data = try dir.readFileAlloc(io, file, a, .limited(64 * 1024 * 1024));
        defer a.free(data);
        try std.testing.expectEqualStrings(expected, &identity.sha256Hex(data));
    }
}

test "module calls are exact bounded instruction starts, never byte-search hits or truncated headers" {
    const gpa = std.testing.allocator;
    var a = try Audit.init(gpa, true);
    defer a.deinit();
    const raw = [_]u8{ 0x60, 7, 8, 0x60, 0, 5, 0, 3, 0, 10, 2, 0xff, 0xfe };
    var s = Sink{ .audit = &a, .overlay = "example", .scene = 2, .event = 41, .emitted = true, .ns = .action, .stream_offset = 804, .bytes = &raw };
    try s.scan(gpa);
    try std.testing.expectEqual(@as(usize, 1), a.module_calls.items.len);
    const c = a.module_calls.items[0];
    try std.testing.expect(c.pc == 0 and c.scene == 2 and c.event == 41 and c.script_offset == 804 and c.bytes == 11);
    a.module_calls.clearRetainingCapacity();
    s.bytes = raw[0..9];
    try s.scan(gpa);
    try std.testing.expectEqual(@as(usize, 0), a.module_calls.items.len);
}

test "roster request requires two consecutive genuine starts, not a 46 payload byte" {
    const gpa = std.testing.allocator;
    var a = try Audit.init(gpa, true);
    defer a.deinit();
    const raw = [_]u8{ 0x70, 4, 1, 1, 0x46, 1, 0x46, 2, 0, 0xff, 0xfe };
    var s = Sink{ .audit = &a, .overlay = "example", .scene = 2, .event = 41, .emitted = true, .ns = .action, .stream_offset = 804, .bytes = &raw };
    try s.scan(gpa);
    try std.testing.expectEqual(@as(usize, 1), a.roster_calls.items.len);
    const c = a.roster_calls.items[0];
    try std.testing.expect(c.pc == 0 and c.scene == 2 and c.event == 41 and c.script_offset == 804 and c.bytes == 9);
    a.roster_calls.clearRetainingCapacity();
    s.bytes = raw[0..7];
    try s.scan(gpa);
    try std.testing.expectEqual(@as(usize, 0), a.roster_calls.items.len);
}

test "whole retained emitted field scripts execute the actual A1C and actor path compiler sink" {
    // Read the existing whole-disc packet as input scripts. Do not consume a
    // camera table or audit TSV from it, and do not run another normal export.
    const t = std.testing;
    const a = t.allocator;
    const path = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_OPCODE_WHOLE") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    var dir = try std.Io.Dir.cwd().openDir(t.io, path, .{});
    defer dir.close(t.io);
    const bytes = try dir.readFileAlloc(t.io, "s2_events.zon", a, .limited(64 * 1024 * 1024));
    defer a.free(bytes);
    const Event = struct { trigger_mask: u8, script_hex: []const u8 };
    const Room = struct { room_id: []const u8, area_id: []const u8, region: u8, scene_index: u8, events: []const Event };
    const Packet = struct { schema: []const u8, rooms: []const Room };
    const p = try zon.parseFromSlice(Packet, a, bytes, .{ .ignore_unknown_fields = true });
    defer p.deinit();
    try t.expectEqualStrings("suikoden2-events/1", p.value.schema);
    try t.expectEqual(@as(usize, 621), p.value.rooms.len);

    var audit = try Audit.init(a, true);
    defer audit.deinit();
    var affected = std.StringHashMap(void).init(a);
    defer affected.deinit();
    const Sha = std.crypto.hash.sha2.Sha256;
    var h = Sha.init(.{});
    var actors_h = Sha.init(.{});
    var orders_h = Sha.init(.{});
    var orders: [3]usize = @splat(0);
    var effects_h = Sha.init(.{});
    var levels_h = Sha.init(.{});
    var levels_world: usize = 0;
    var effects_by_family: [7]usize = @splat(0);
    var direct_lifecycles: usize = 0;
    var actor_kinds: [4]usize = @splat(0);
    var actor_slot_zero: [3]usize = @splat(0);
    var directions: [4]usize = @splat(0);
    var one_update: usize = 0;
    var multiple_updates: usize = 0;
    var zero_update: usize = 0;
    var scripts: usize = 0;
    var last_area: []const u8 = "";
    for (p.value.rooms) |r| {
        audit.loc.scene += 1;
        if (!eq(r.area_id, last_area)) audit.loc.overlay += 1;
        last_area = r.area_id;
        for (r.events, 0..) |e, i| {
            scripts += 1;
            audit.loc.event += 1;
            var scratch = std.heap.ArenaAllocator.init(a);
            defer scratch.deinit();
            const tmp = scratch.allocator();
            const raw = try fromHex(tmp, e.script_hex);
            const actor_before = audit.actor_paths.items.len;
            const effect_before = audit.actor_effects.items.len;
            const level_before = audit.level_floors.items.len;
            const before = audit.camera_pans.items.len;
            var sink = Sink{ .audit = &audit, .overlay = r.area_id, .scene = r.scene_index, .event = i, .emitted = true, .ns = .action, .stream_offset = 0, .bytes = raw, .output = .{ .room = r.room_id, .script = e.script_hex } };
            try sink.scan(tmp);
            const new = audit.camera_pans.items[before..];
            const actor_new = audit.actor_paths.items[actor_before..];
            const effect_new = audit.actor_effects.items[effect_before..];
            const level_new = audit.level_floors.items[level_before..];
            if (new.len == 0 and actor_new.len == 0 and effect_new.len == 0 and level_new.len == 0) continue;
            var script_sha: [32]u8 = undefined;
            Sha.hash(raw, &script_sha, .{});
            for (level_new) |site| {
                try t.expect(site.matches(e.script_hex, r.room_id, @intCast(i), site.pc));
                if (r.region == 12) levels_world += 1;
                levels_h.update(r.area_id);
                levels_h.update(&.{0});
                levels_h.update(r.room_id);
                levels_h.update(&.{0});
                var owner: [7]u8 = undefined;
                owner[0] = r.scene_index;
                std.mem.writeInt(u16, owner[1..3], site.event, .little);
                std.mem.writeInt(u32, owner[3..7], site.pc, .little);
                levels_h.update(&owner);
                levels_h.update(&script_sha);
                levels_h.update(raw[site.pc..site.after()]);
            }
            for (effect_new) |site| {
                try t.expect(site.matches(e.script_hex, r.room_id, @intCast(i), site.pc));
                effects_by_family[@backingInt(site.family)] += 1;
                if (site.effect) |literal| {
                    if (program.effects.directLifecycle(literal)) direct_lifecycles += 1;
                }
                effects_h.update(r.area_id);
                effects_h.update(&.{0});
                effects_h.update(r.room_id);
                effects_h.update(&.{0});
                var owner: [7]u8 = undefined;
                owner[0] = r.scene_index;
                std.mem.writeInt(u16, owner[1..3], site.event, .little);
                std.mem.writeInt(u32, owner[3..7], site.pc, .little);
                effects_h.update(&owner);
                effects_h.update(&script_sha);
                effects_h.update(raw[site.pc..site.after()]);
            }
            for (actor_new) |site| {
                try t.expect(site.matches(e.script_hex, r.room_id, @intCast(i), site.pc));
                if (site.isCommand()) {
                    const index: usize = switch (site.body) {
                        .absolute => 0,
                        .speed => 1,
                        .relative => 2,
                        else => unreachable,
                    };
                    orders[index] += 1;
                    orders_h.update(r.area_id);
                    orders_h.update(&.{0});
                    orders_h.update(r.room_id);
                    orders_h.update(&.{0});
                    var owner: [7]u8 = undefined;
                    owner[0] = r.scene_index;
                    std.mem.writeInt(u16, owner[1..3], site.event, .little);
                    std.mem.writeInt(u32, owner[3..7], site.pc, .little);
                    orders_h.update(&owner);
                    orders_h.update(&script_sha);
                    orders_h.update(raw[site.pc..site.after()]);
                    continue;
                }
                const kind: usize = switch (site.body) {
                    .place => 0,
                    .face => 1,
                    .path => 2,
                    .fork => 3,
                    else => unreachable,
                };
                actor_kinds[kind] += 1;
                if (site.slot == 0) actor_slot_zero[kind] += 1;
                actors_h.update(r.area_id);
                actors_h.update(&.{0});
                actors_h.update(r.room_id);
                actors_h.update(&.{0});
                var owner: [7]u8 = undefined;
                owner[0] = r.scene_index;
                std.mem.writeInt(u16, owner[1..3], site.event, .little);
                std.mem.writeInt(u32, owner[3..7], site.pc, .little);
                actors_h.update(&owner);
                actors_h.update(&script_sha);
                if (site.body == .fork) {
                    actors_h.update(raw[site.pc..][0..2]);
                    const native = site.body.fork;
                    var join: [4]u8 = undefined;
                    std.mem.writeInt(u32, &join, native.join_pc, .little);
                    actors_h.update(&join);
                    for (native.children) |child| {
                        var span: [8]u8 = undefined;
                        std.mem.writeInt(u32, span[0..4], child.start_pc, .little);
                        std.mem.writeInt(u32, span[4..8], child.end_pc, .little);
                        actors_h.update(&span);
                    }
                } else actors_h.update(raw[site.pc..site.after()]);
            }
            if (new.len != 0) try affected.put(r.area_id, {});
            for (new) |site| {
                try t.expect(site.matches(e.script_hex, r.room_id, @intCast(i), site.pc));
                directions[site.direction] += 1;
                switch (site.updates) {
                    0 => zero_update += 1,
                    1 => one_update += 1,
                    else => multiple_updates += 1,
                }
                // Independent golden is from native bounded script offsets and
                // handler arithmetic, ordered by existing emitted room/event.
                h.update(r.area_id);
                h.update(&.{0});
                h.update(r.room_id);
                h.update(&.{0});
                var owner: [8]u8 = undefined;
                owner[0] = r.scene_index;
                std.mem.writeInt(u16, owner[1..3], site.event, .little);
                std.mem.writeInt(u32, owner[3..7], site.pc, .little);
                owner[7] = e.trigger_mask;
                h.update(&owner);
                h.update(&script_sha);
                h.update(raw[site.pc..][0..4]);
                var motion: [10]u8 = undefined;
                std.mem.writeInt(i32, motion[0..4], site.dx_q16, .little);
                std.mem.writeInt(i32, motion[4..8], site.dy_q16, .little);
                std.mem.writeInt(u16, motion[8..10], site.updates, .little);
                h.update(&motion);
            }
        }
    }
    try t.expectEqual(@as(usize, 21144), scripts);
    try t.expectEqual(@as(usize, 0), audit.totals.analysis_limited_streams);
    try t.expectEqual(@as(usize, 206), audit.level_floors.items.len);
    try t.expectEqual(@as(usize, 206), audit.by_op[@backingInt(Namespace.action)][0x73].emitted.n.bounded_pcs);
    try t.expectEqual(@as(usize, 5), levels_world);
    // Independent physical A73 source walker hashed area/room/scene/event/PC,
    // complete source script digest and all three instruction bytes.
    try t.expectEqualStrings("e65ad0a78fb8330d69c3c01d67ce3bf5053b338241b885b3cc3cb112635d830f", &std.fmt.bytesToHex(levels_h.finalResult(), .lower));
    try t.expectEqual(@as(usize, 2311), audit.actor_effects.items.len);
    try t.expectEqual(@as(usize, 2311), audit.by_op[@backingInt(Namespace.action)][0x48].emitted.n.bounded_pcs);
    try t.expectEqual([7]usize{ 1145, 956, 97, 87, 26, 0, 0 }, effects_by_family);
    try t.expectEqual(@as(usize, 658), direct_lifecycles);
    // Independently walked original owner/event/PC, full source script hash,
    // and full A48 span. Earlier pan/path reference stamps stay unchanged.
    try t.expectEqualStrings("d2c0a04bea0268bb42c8dfbc36b2365a02c75e345f423268b248482a42776fa7", &std.fmt.bytesToHex(effects_h.finalResult(), .lower));
    // Same physical scene/event/PC, whole-script SHA and operand bytes as
    // the independent resident-overlay oracle. Old table remains unchanged.
    try t.expectEqual([3]usize{ 1076, 1146, 1094 }, orders);
    try t.expectEqualStrings("8c8c6825288adaab9c09e88797be5c4b71db660f0a9706363006f1678ae4ceaf", &std.fmt.bytesToHex(orders_h.finalResult(), .lower));
    try t.expectEqual(@as(usize, 26933 + 3316), audit.actor_paths.items.len);
    try t.expectEqual([4]usize{ 5249, 10274, 9746, 1664 }, actor_kinds);
    try t.expectEqual([3]usize{ 186, 1750, 2054 }, actor_slot_zero);
    // Original retained raw script/control witness, not a digest of expected
    // values generated by this compiler. A32 remains only the certified join.
    try t.expectEqualStrings("5e9c9c9cc853c4354e24b8208aeeecabbe432d3e0bbc6f9905d5d6447071449b", &std.fmt.bytesToHex(actors_h.finalResult(), .lower));
    try t.expectEqual(@as(usize, 559), audit.camera_pans.items.len);
    try t.expectEqual(@as(usize, 559), audit.by_op[@backingInt(Namespace.action)][0x1c].emitted.n.bounded_pcs);
    try t.expectEqual(@as(usize, 104), affected.count());
    try t.expectEqual([4]usize{ 159, 154, 94, 152 }, directions);
    try t.expectEqual(@as(usize, 54), one_update);
    try t.expectEqual(@as(usize, 505), multiple_updates);
    try t.expectEqual(@as(usize, 0), zero_update); // no original accepted zero-count moves
    try t.expectEqualStrings("50ff1279ad8686b6b5ab19ece9a17a760d0af7f875c3058b3bad26193a1ff331", &std.fmt.bytesToHex(h.finalResult(), .lower));
}

test "A73 lowering never promotes a withheld or unqualified site" {
    const t = std.testing;
    const a = t.allocator;
    var audit = try Audit.init(a, true);
    defer audit.deinit();
    const raw = [_]u8{ 0x73, 56, 40, 0xff, 0xfe };
    var sink = Sink{ .audit = &audit, .overlay = "VH15", .scene = 8, .event = 2, .emitted = false, .ns = .action, .stream_offset = 47768, .bytes = &raw };
    try sink.scan(a);
    try t.expectEqual(@as(usize, 0), audit.level_floors.items.len);
    try t.expectEqual(@as(usize, 1), audit.by_op[@backingInt(Namespace.action)][0x73].withheld.n.bounded_pcs);
    audit.qualified = false;
    sink.emitted = true;
    sink.output = .{ .room = "preview", .script = "733828fffe" };
    try sink.scan(a);
    try t.expectEqual(@as(usize, 0), audit.level_floors.items.len);
}
