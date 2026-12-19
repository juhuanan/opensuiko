//! Read-only original US route and stage evidence. Static field exits still
//! belong to field.Package; a source branch or a plausible staged resource
//! never installs a portal. Logical scene indices are not graphics indices.
const std = @import("std");
const zon = @import("zon_load");
pub const meaning = @import("s2_route_meaning.zig");
const seals = @import("s2_route_seals.zig");
pub const Address = meaning.Address;
pub const paths = @import("s2_stage_paths.zig");
pub const legacy_schema = "suikoden2-campaign-routes/1";
pub const schema = "suikoden2-campaign-routes/2";
pub const max_bytes = 12 * 1024 * 1024;
pub const retail_exe = "7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1";
const Sha = std.crypto.hash.sha2.Sha256;
fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn optEq(a: ?[]const u8, b: ?[]const u8) bool {
    if (a) |v| return b != null and eq(v, b.?);
    return b == null;
}
pub fn sha(data: []const u8) [64]u8 {
    var d: [32]u8 = undefined;
    Sha.hash(data, &d, .{});
    return std.fmt.bytesToHex(d, .lower);
}
fn digest(hex: []const u8) ![32]u8 {
    var d: [32]u8 = undefined;
    if (hex.len != 64) return error.InvalidS2RouteHash;
    _ = std.fmt.hexToBytes(&d, hex) catch return error.InvalidS2RouteHash;
    if (!eq(hex, &std.fmt.bytesToHex(d, .lower))) return error.InvalidS2RouteHash;
    return d;
}
pub fn claim(hex: []const u8) ![64]u8 {
    return std.fmt.bytesToHex(try digest(hex), .lower);
}
fn word(s: *Sha, comptime T: type, v: T) void {
    var b: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &b, v, .little);
    s.update(&b);
}
pub const Branch = struct { pc: u32, instruction_hex: []const u8 };
pub const Disposition = enum { stage_only, held_operands, staged_bank, outside_scope, unregistered_area, no_default, no_physical_scene, withheld_geometry, outside_room, blocked_arrival, mapped_event, static_exit };
pub const Binding = struct {
    state: Disposition,
    address: ?Address = null,
    arrival: ?meaning.Literal = null,
    room_id: ?[]const u8 = null,
    exit_slot: ?u16 = null,
    pub fn same(x: Binding, y: Binding) bool {
        return x.state == y.state and std.meta.eql(x.address, y.address) and std.meta.eql(x.arrival, y.arrival) and optEq(x.room_id, y.room_id) and x.exit_slot == y.exit_slot;
    }
};
pub const StageHint = struct { pc: u32, adjacent: bool, if_still_loaded: Binding };
pub const Action = struct {
    pc: u32,
    instruction_hex: []const u8,
    binding: Binding = .{ .state = .held_operands },
    stage_hint: ?StageHint = null,
    pub fn source(s: Action, origin: Address) !meaning.Meaning {
        var b: [7]u8 = undefined;
        const raw = try bytes(&b, s.instruction_hex);
        if (raw.len == 0) return error.InvalidS2RouteProgram;
        return meaning.decode(origin, raw[0], raw[1..]);
    }
};
pub const Event = struct { event: u16, script_offset: u32, trigger_mask: u8, predicate_hex: []const u8, script_sha256: []const u8, script_bytes: u32, branches: []const Branch, actions: []Action };
pub const Scene = struct { logical: u8, room_id: ?[]const u8 = null, events: []const Event };
pub const Area = struct {
    id: []const u8,
    region: u8,
    area: u8,
    lba: u32,
    bytes: u32,
    sha256: []const u8,
    registered: bool,
    native_default: ?meaning.Default = null,
    scenes: []const Scene,
    pub fn addr(o: Area) Address {
        return .{ .region = o.region, .area = o.area };
    }
};
pub const Counts = struct { overlays: u32 = 0, source_events_with_sites: u32 = 0, stages: u32 = 0, stage_nonfield: u32 = 0, transfers: u32 = 0, published_transfers: u32 = 0, withheld_transfers: u32 = 0, staged_transfers: u32 = 0, world_origin_transfers: u32 = 0, local_stage_candidates: u32 = 0, candidate_world_targets: u32 = 0, static_exits: u32 = 0, missing_scenes: u32 = 0 };
pub const Packet = struct {
    schema: []const u8,
    scope: []const u8,
    executable_sha256: []const u8,
    event_packet_sha256: []const u8,
    scene_sources_sha256: []const u8,
    semantics: enum { source_evidence_not_reachability },
    areas: []const Area,
    coverage: Counts,
    stage_paths: ?paths.Report = null,
    pub fn eventAt(p: *const Packet, site: paths.Site) ?*const Event {
        const o = p.find(site.origin) orelse return null;
        for (o.scenes) |sc| if (sc.logical == site.logical) {
            for (sc.events) |*e| if (e.event == site.event) return e;
        };
        return null;
    }
    /// In a scene wholly made up of the proved ordinary roots, identify
    /// the sole matching ORIGINAL rectangle/direction. This is not an event
    /// admission: active fiber, modal and native scheduling gates still apply.
    pub fn matchingOrdinaryStageRoot(p: *const Packet, addr: Address, logical: u8, half_x: i16, half_y: i16, facing: u8) !?paths.Pair {
        const report = p.stage_paths orelse return error.MissingS2StagePaths;
        var found: ?paths.Pair = null;
        var eligible = false;
        for (report.pairs) |pair| {
            const s = pair.reader;
            if (!std.meta.eql(s.origin, addr) or s.logical != logical) continue;
            if (pair.roots != .ordinary_pairs_only) return error.UnboundS2StageRootSet;
            eligible = true;
            const event = p.eventAt(s) orelse return error.S2StageSourceMismatch;
            const cond = trigger(event.predicate_hex);
            if (!cond.rectangle_only) return error.UnboundS2StagePredicate;
            if (half_x < 0 or half_y < 0) continue;
            const x: u16 = @intCast(half_x);
            const y: u16 = @intCast(half_y);
            if (x < cond.x.?.min_h or x > cond.x.?.max_h or y < cond.y.?.min_h or y > cond.y.?.max_h) continue;
            if (cond.facing) |want| if (!meaning.matchesPredicateFacing(addr, facing, want)) continue;
            if (found != null) return error.AmbiguousS2StageRoot;
            found = pair;
        }
        if (!eligible) return error.UnboundS2StageRootSet;
        return found;
    }

    pub fn find(p: *const Packet, addr: Address) ?*const Area {
        for (p.areas) |*o| if (o.region == addr.region and o.area == addr.area) return o;
        return null;
    }
    pub fn entry(p: *const Packet, addr: Address, logical: u8, event: u16, pc: u32) ?*const Action {
        const o = p.find(addr) orelse return null;
        for (o.scenes) |sc| if (sc.logical == logical) {
            for (sc.events) |e| if (e.event == event) {
                for (e.actions) |*a| if (a.pc == pc) return a;
            };
        };
        return null;
    }
};
fn bytes(buf: []u8, hex: []const u8) ![]u8 {
    if (hex.len % 2 != 0 or hex.len / 2 > buf.len) return error.InvalidS2RouteProgram;
    return std.fmt.hexToBytes(buf[0 .. hex.len / 2], hex) catch error.InvalidS2RouteProgram;
}
pub fn rawOpcode(hex: []const u8) !u8 {
    if (hex.len < 2) return error.InvalidS2RouteProgram;
    var b: [1]u8 = undefined;
    _ = try bytes(&b, hex[0..2]);
    return b[0];
}

pub const Trigger = struct { x: ?meaning.Bounds = null, y: ?meaning.Bounds = null, facing: ?u8 = null, rectangle_only: bool = false };
/// Only recognize *whole* simple predicates here; the complete original
/// predicate remains on every event. Complex predicates are not "always".
pub fn trigger(hex: []const u8) Trigger {
    var b: [42]u8 = undefined;
    const p = bytes(&b, hex) catch return .{};
    var i: usize = 0;
    var t: Trigger = .{};
    while (i < p.len) {
        const op = p[i];
        i += 1;
        if (op == 0xff) {
            if (i != p.len) return .{};
            t.rectangle_only = t.x != null and t.y != null;
            return t;
        }
        if (op == 9) {
            if (i >= p.len or t.facing != null) return .{};
            t.facing = p[i];
            i += 1;
            continue;
        }
        const n: usize = switch (op) {
            1, 2 => 2,
            0x1f, 0x20 => 4,
            else => return .{},
        };
        if (n > p.len - i) return .{};
        const axis = meaning.predicateBounds(op, p[i..][0..n]) orelse return .{};
        i += n;
        if (axis.axis == .x) {
            if (t.x != null) return .{};
            t.x = axis;
        } else {
            if (t.y != null) return .{};
            t.y = axis;
        }
    }
    return .{};
}
fn roomNamed(rooms: anytype, id: []const u8) ?@typeInfo(@TypeOf(rooms)).pointer.child {
    for (rooms) |r| if (eq(r.id, id)) return r;
    return null;
}
fn walkable(room: anytype, x: i32, y: i32) bool {
    if (x < 0 or y < 0 or x >= room.width or y >= room.height or @mod(x, 8) != 0 or @mod(y, 8) != 0) return false;
    const k: usize = @intCast(@divExact(y, 8) * @divExact(room.width, 8) + @divExact(x, 8));
    return k < room.walkable.len and room.walkable[k] == '1';
}
pub fn resolve(p: *const Packet, rooms: anytype, address: Address, arrival: meaning.Arrival) Binding {
    var r = Binding{ .state = .outside_scope, .address = address, .arrival = if (arrival == .literal) arrival.literal else null };
    const o = p.find(address) orelse return r;
    if (!o.registered) {
        r.state = .unregistered_area;
        return r;
    }
    if (arrival == .area_default) {
        const d = o.native_default orelse {
            r.state = .no_default;
            return r;
        };
        r.arrival = .{ .scene = d.scene, .x = d.x, .y = d.y };
    }
    const spot = r.arrival.?;
    const sc = for (o.scenes) |s| {
        if (s.logical == spot.scene) break s;
    } else {
        r.state = .no_physical_scene;
        return r;
    };
    const id = sc.room_id orelse {
        r.state = .withheld_geometry;
        return r;
    };
    r.room_id = id;
    const room = roomNamed(rooms, id) orelse {
        r.state = .withheld_geometry;
        return r;
    };
    if (spot.x < 0 or spot.y < 0 or spot.x >= room.width or spot.y >= room.height or @mod(spot.x, 8) != 0 or @mod(spot.y, 8) != 0) {
        r.state = .outside_room;
        return r;
    }
    r.state = if (walkable(room, spot.x, spot.y)) .mapped_event else .blocked_arrival;
    return r;
}
fn staticSlot(rooms: anytype, room_id: ?[]const u8, e: Event, a: Action, r: Binding) ?u16 {
    if (r.state != .mapped_event or room_id == null or e.trigger_mask != 1 or a.pc != 0 or e.script_bytes != a.instruction_hex.len / 2 + 2 or e.branches.len != 0 or eq(room_id.?, r.room_id.?)) return null;
    // Match the existing static-exit producer, never elevate another
    // operand variant merely because it happens to resolve to the same room.
    if (!(std.mem.startsWith(u8, a.instruction_hex, "0c") or
        (std.mem.startsWith(u8, a.instruction_hex, "0d05") and a.instruction_hex.len == 14 and !eq(a.instruction_hex[8..10], "fa")))) return null;
    const pred = trigger(e.predicate_hex);
    if (!pred.rectangle_only or pred.facing != null or e.predicate_hex.len != 14) return null;
    const source = roomNamed(rooms, room_id.?) orelse return null;
    const x: i32 = @as(i32, pred.x.?.min_h) * 8;
    const y: i32 = @as(i32, pred.y.?.min_h) * 8;
    const w: i32 = (@as(i32, pred.x.?.max_h) - pred.x.?.min_h + 1) * 8;
    const h: i32 = (@as(i32, pred.y.?.max_h) - pred.y.?.min_h + 1) * 8;
    for (source.exits, 0..) |exit, k| if (exit.source_arrival and exit.arrival_facing == null and eq(exit.room, r.room_id.?) and exit.spawn_x == r.arrival.?.x and exit.spawn_y == r.arrival.?.y and exit.x == x and exit.y == y and exit.w == w and exit.h == h) return @intCast(k);
    return null;
}
const Choice = struct { binding: Binding, stage_hint: ?StageHint = null };
fn classify(p: *const Packet, rooms: anytype, o: Area, s: Scene, e: Event, index: usize) !Choice {
    const a = e.actions[index];
    const code = try a.source(o.addr());
    if (code == .stage) return .{ .binding = .{ .state = .stage_only, .address = code.stage.target } };
    if (code != .transfer) return .{ .binding = .{ .state = .held_operands } };
    const t = code.transfer;
    const addr = switch (t.target) {
        .current, .explicit => |addr| addr,
        .stage_bank => |bank| {
            var n = index;
            while (n != 0) {
                n -= 1;
                const prior = e.actions[n];
                const h = try prior.source(o.addr());
                if (h != .stage or h.stage.bank != bank) continue;
                const proposed = if (h.stage.target.kind() == .other) Binding{ .state = .held_operands, .address = h.stage.target } else resolve(p, rooms, h.stage.target, t.arrival);
                return .{ .binding = .{ .state = .staged_bank }, .stage_hint = .{ .pc = prior.pc, .adjacent = prior.pc + prior.instruction_hex.len / 2 == a.pc, .if_still_loaded = proposed } };
            }
            return .{ .binding = .{ .state = .staged_bank } };
        },
    };
    var r = resolve(p, rooms, addr, t.arrival);
    if (staticSlot(rooms, s.room_id, e, a, r)) |slot| {
        r.state = .static_exit;
        r.exit_slot = slot;
    }
    return .{ .binding = r };
}
fn hintSame(x: ?StageHint, y: ?StageHint) bool {
    if (x) |a| {
        const b = y orelse return false;
        return a.pc == b.pc and a.adjacent == b.adjacent and a.if_still_loaded.same(b.if_still_loaded);
    }
    return y == null;
}
/// Called by the producer to attach derived facts, or by the strict loader
/// to recompute them against the already-validated shared field rooms.
pub fn classifyAll(p: *const Packet, rooms: anytype, comptime write: bool) !Counts {
    var c: Counts = .{ .overlays = @intCast(p.areas.len) };
    for (p.areas) |o| for (o.scenes) |s| for (s.events) |e| {
        c.source_events_with_sites += 1;
        for (e.actions, 0..) |*a, i| {
            const expected = try classify(p, rooms, o, s, e, i);
            if (write) {
                a.binding = expected.binding;
                a.stage_hint = expected.stage_hint;
            } else if (!a.binding.same(expected.binding) or !hintSame(a.stage_hint, expected.stage_hint)) return error.S2RouteBindingMismatch;
            const op = try rawOpcode(a.instruction_hex);
            if (op == 0x1f) {
                c.stages += 1;
                if (expected.binding.address != null and expected.binding.address.?.kind() == .other) c.stage_nonfield += 1;
                continue;
            }
            c.transfers += 1;
            if (s.room_id == null) c.withheld_transfers += 1 else c.published_transfers += 1;
            if (o.region == 12) c.world_origin_transfers += 1;
            if (expected.stage_hint) |v| {
                c.local_stage_candidates += 1;
                if (v.if_still_loaded.address.?.kind() == .world) c.candidate_world_targets += 1;
            }
            switch (expected.binding.state) {
                .staged_bank => c.staged_transfers += 1,
                .static_exit => c.static_exits += 1,
                .no_physical_scene => c.missing_scenes += 1,
                else => {},
            }
        }
    };
    return c;
}

fn exactArea(o: Area) !void {
    var h = Sha.init(.{});
    h.update(o.id);
    h.update(&.{ 0, o.region, o.area });
    word(&h, u32, o.lba);
    word(&h, u32, o.bytes);
    h.update(&try digest(o.sha256));
    h.update(&.{ @intFromBool(o.registered), @intFromBool(o.native_default != null) });
    if (o.native_default) |d| {
        h.update(&.{d.scene});
        word(&h, i16, d.x);
        word(&h, i16, d.y);
        h.update(&.{d.group});
    }
    var previous_scene: ?u8 = null;
    for (o.scenes) |s| {
        if (previous_scene != null and s.logical <= previous_scene.?) return error.InvalidS2RouteProgram;
        previous_scene = s.logical;
        var previous_event: ?u16 = null;
        for (s.events) |e| {
            if (e.actions.len == 0 or (previous_event != null and e.event <= previous_event.?)) return error.InvalidS2RouteProgram;
            previous_event = e.event;
            var pred_buf: [1024]u8 = undefined;
            const pred = try bytes(&pred_buf, e.predicate_hex);
            const script = try digest(e.script_sha256);
            var br = Sha.init(.{});
            if (e.branches.len > 65535) return error.InvalidS2RouteProgram;
            word(&br, u16, @intCast(e.branches.len));
            var last_branch: ?u32 = null;
            for (e.branches) |b| {
                if (last_branch != null and b.pc <= last_branch.?) return error.InvalidS2RouteProgram;
                last_branch = b.pc;
                var buf: [1024]u8 = undefined;
                const ins = try bytes(&buf, b.instruction_hex);
                if (ins.len == 0 or b.pc >= e.script_bytes or ins.len > e.script_bytes - b.pc) return error.InvalidS2RouteProgram;
                word(&br, u32, b.pc);
                word(&br, u16, @intCast(ins.len));
                br.update(ins);
            }
            const branch = br.finalResult();
            var last: ?u32 = null;
            for (e.actions) |a| {
                if (last != null and a.pc <= last.?) return error.InvalidS2RouteProgram;
                last = a.pc;
                var b: [7]u8 = undefined;
                const ins = try bytes(&b, a.instruction_hex);
                if (ins.len == 0 or a.pc >= e.script_bytes or ins.len > e.script_bytes - a.pc) return error.InvalidS2RouteProgram;
                h.update(&.{s.logical});
                word(&h, u16, e.event);
                word(&h, u32, e.script_offset);
                word(&h, u32, a.pc);
                h.update(&.{e.trigger_mask});
                word(&h, u16, @intCast(pred.len));
                h.update(pred);
                h.update(&script);
                h.update(&branch);
                h.update(&.{@intCast(ins.len)});
                h.update(ins);
            }
        }
    }
    if (!seals.matches(o.region, o.area, h.finalResult())) return error.S2RouteOriginalMismatch;
}
pub fn verifySources(p: *const Packet) !void {
    return verifySourcesInner(p, false);
}
pub fn verifySourcesRegional(p: *const Packet) !void {
    return verifySourcesInner(p, true);
}
fn verifySourcesInner(p: *const Packet, regional: bool) !void {
    if ((!eq(p.schema, schema) and !eq(p.schema, legacy_schema)) or (!regional and !eq(p.executable_sha256, retail_exe)) or p.scope.len == 0 or p.scope.len > 2048 or p.areas.len == 0 or p.areas.len > 244) return error.InvalidS2CampaignGraph;
    _ = try digest(p.executable_sha256);
    _ = try digest(p.event_packet_sha256);
    _ = try digest(p.scene_sources_sha256);
    try @import("s2_campaign_scope").validate(p.areas, p.scope);
    if (!regional) {
        for (p.areas) |o| try exactArea(o);
    }
}
const Ledger = struct { scope: []const u8, schema: []const u8, overlays: []const struct { id: []const u8, region: u8, area: u8, lba: u32, bytes: u32, sha256: []const u8, registered: bool, scenes: []const struct { logical: u8, offset: ?u32 = null, room_id: ?[]const u8 = null, event_count: u32, random_binding: ?[64]u8 = null, withheld: []const struct { ordinal: u16, trigger_mask: u8, predicate_hex: []const u8, script_hex: []const u8, script_offset: u32 } } } };
fn checkEvent(e: Event, original: anytype, a: std.mem.Allocator) !void {
    if (e.trigger_mask != original.trigger_mask or !eq(e.predicate_hex, original.predicate_hex) or original.script_hex.len != @as(usize, e.script_bytes) * 2 or e.script_bytes > 1024 * 1024) return error.S2RouteEventMismatch;
    const raw = try a.alloc(u8, e.script_bytes);
    defer a.free(raw);
    _ = try bytes(raw, original.script_hex);
    if (!eq(e.script_sha256, &sha(raw))) return error.S2RouteEventMismatch;
    for (e.actions) |mark| if (!hasAt(original.script_hex, mark.pc, mark.instruction_hex)) return error.S2RouteEventMismatch;
    for (e.branches) |mark| if (!hasAt(original.script_hex, mark.pc, mark.instruction_hex)) return error.S2RouteEventMismatch;
}
fn hasAt(hex: []const u8, pc: u32, part: []const u8) bool {
    const i = @as(usize, pc) * 2;
    return i <= hex.len and std.mem.startsWith(u8, hex[i..], part);
}
pub fn load(a: std.mem.Allocator, scratch: std.mem.Allocator, raw: []const u8, expected: []const u8, exe: []const u8, event_hash: []const u8, ledger_raw: []const u8, events: anytype, rooms: anytype) !zon.Parsed(Packet) {
    return loadInner(a, scratch, raw, expected, exe, event_hash, ledger_raw, events, rooms, false, false);
}
pub fn loadRegional(a: std.mem.Allocator, scratch: std.mem.Allocator, raw: []const u8, expected: []const u8, exe: []const u8, event_hash: []const u8, ledger_raw: []const u8, events: anytype, rooms: anytype) !zon.Parsed(Packet) {
    return loadInner(a, scratch, raw, expected, exe, event_hash, ledger_raw, events, rooms, true, false);
}
pub fn loadModified(a: std.mem.Allocator, scratch: std.mem.Allocator, raw: []const u8, ledger_raw: []const u8, events: anytype, rooms: anytype) !zon.Parsed(Packet) {
    return loadInner(a, scratch, raw, "", "", "", ledger_raw, events, rooms, true, true);
}
fn loadInner(a: std.mem.Allocator, scratch: std.mem.Allocator, raw: []const u8, expected: []const u8, exe: []const u8, event_hash: []const u8, ledger_raw: []const u8, events: anytype, rooms: anytype, regional: bool, allow_modified: bool) !zon.Parsed(Packet) {
    if (raw.len > max_bytes or ledger_raw.len > 8 * 1024 * 1024) return error.S2RoutePacketTooLarge;
    if (!allow_modified and !eq(&sha(raw), expected)) return error.S2RoutePackageMismatch;
    const parsed = try zon.parseWire(Packet, a, raw, .{});
    errdefer parsed.deinit();
    const p = &parsed.value;
    try verifySourcesInner(p, regional);
    if (!allow_modified) {
        if (!eq(exe, p.executable_sha256) or !eq(event_hash, p.event_packet_sha256) or !eq(&sha(ledger_raw), p.scene_sources_sha256)) return error.S2RouteOwnerMismatch;
    }
    const l = try zon.parseWire(Ledger, scratch, ledger_raw, .{ .ignore_unknown_fields = true });
    defer l.deinit();
    if (!eq(l.value.schema, "suikoden2-scene-sources/1") or !eq(l.value.scope, p.scope) or l.value.overlays.len != p.areas.len) return error.S2RouteOwnerMismatch;
    // The original field registry stores half-cells; default arrivals in the
    // route packet use the low signed 16 bits of the native pixel-coordinate
    // store. World origins have no entry in the separate field registry.
    var registered_fields: usize = 0;
    for (p.areas) |o| if (o.native_default) |d| {
        registered_fields += 1;
        const entry = for (events.areas) |v| {
            if (v.region == o.region and v.area == o.area) break v;
        } else return error.S2RouteOwnerMismatch;
        const x: i16 = @bitCast(entry.default_x *% 8);
        const y: i16 = @bitCast(entry.default_y *% 8);
        if (!eq(entry.area_id, o.id) or entry.default_room != d.scene or x != d.x or y != d.y) return error.S2RouteOwnerMismatch;
    };
    if (registered_fields != events.areas.len) return error.S2RouteOwnerMismatch;
    for (p.areas, l.value.overlays) |o, src| {
        if (!eq(o.id, src.id) or o.region != src.region or o.area != src.area or (!allow_modified and (o.lba != src.lba or o.bytes != src.bytes or !eq(o.sha256, src.sha256))) or o.registered != src.registered or o.scenes.len != src.scenes.len) return error.S2RouteOwnerMismatch;
        if (!allow_modified) {
            for (src.scenes) |sc| if (sc.random_binding != null) {
                if (!o.registered or o.region >= 11) return error.S2RandomRoomMismatch;
                try events.verifyRandomArea(o.region, o.area, src.scenes);
                break;
            };
        }
        for (o.scenes, src.scenes) |sc, os| {
            if (sc.logical != os.logical or !optEq(sc.room_id, os.room_id)) return error.S2RouteOwnerMismatch;
            if (sc.room_id) |id| {
                const vr = events.findRoom(id) orelse return error.S2RouteOwnerMismatch;
                if (!eq(vr.area_id, o.id) or vr.region != o.region or vr.area != o.area or vr.scene_index != sc.logical or (!allow_modified and vr.events.len != os.event_count) or roomNamed(rooms, id) == null) return error.S2RouteOwnerMismatch;
                if (!allow_modified) {
                    if ((vr.random_source != null) != (os.random_binding != null)) return error.S2RandomRoomMismatch;
                    if (vr.random_source) |r| {
                        if (!o.registered or o.region >= 11 or r.scene_index != sc.logical or r.scene_offset != os.offset or vr.encounter_gate != r.encounter_min or
                            !eq(&r.bindingDigest(), &os.random_binding.?)) return error.S2RandomRoomMismatch;
                        try r.validate(o.bytes);
                    }
                    for (sc.events) |e| {
                        if (e.event >= vr.events.len) return error.S2RouteEventMismatch;
                        try checkEvent(e, vr.events[e.event], scratch);
                    }
                }
            } else if (!allow_modified) {
                // A geometry-withheld scene has a sealed source row but no runtime room.
                for (sc.events) |e| {
                    if (e.event >= os.withheld.len) return error.S2RouteEventMismatch;
                    const original = os.withheld[e.event];
                    if (original.ordinal != e.event or original.script_offset != e.script_offset) return error.S2RouteEventMismatch;
                    try checkEvent(e, original, scratch);
                }
            }
        }
    }
    if (!allow_modified) {
        if (!std.meta.eql(p.coverage, try classifyAll(p, rooms, false))) return error.InvalidS2RouteCoverage;
        if (eq(p.schema, schema)) {
            try paths.check(scratch, p, l.value.overlays, p.stage_paths orelse return error.MissingS2StagePaths);
        } else if (p.stage_paths != null) return error.S2StageSourceMismatch;
    }
    return parsed;
}
