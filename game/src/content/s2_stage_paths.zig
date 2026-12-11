//! A sealed descriptor can establish its complete local control flow, not
//! that the drive finished or another live fiber left the shared bank alone.
const std = @import("std");
const m = @import("s2_route_meaning.zig");
pub const Site = struct { origin: m.Address, logical: u8, event: u16, pc: u32 };
pub const Pair = struct {
    reader: Site,
    writer_pc: u32,
    bank: u1,
    resource: m.Address,
    /// All original descriptors in this scene are themselves whole type-1
    /// pairs. This is a statement about authored roots, not a live lease.
    roots: enum { ordinary_pairs_only, other_descriptors_present },
};
pub const Report = struct {
    kind: enum { whole_script_fallthrough_not_residency } = .whole_script_fallthrough_not_residency,
    transfers: u32 = 0,
    with_earlier_same_bank: u32 = 0,
    adjacent_same_bank: u32 = 0,
    pairs: []const Pair,
};
const Writer = struct { bank: u1, address: m.Address };
fn whole(origin: m.Address, ev: anytype) ?Writer {
    if (ev.trigger_mask != 1 or ev.actions.len != 2 or ev.branches.len != 0) return null;
    const stage = ev.actions[0];
    const use = ev.actions[1];
    if (stage.pc != 0 or use.pc != 4 or stage.instruction_hex.len != 8 or use.instruction_hex.len > 14 or
        ev.script_bytes != 6 + use.instruction_hex.len / 2) return null;
    var data: [13]u8 = undefined;
    const n: usize = ev.script_bytes;
    _ = std.fmt.hexToBytes(data[0..4], stage.instruction_hex) catch return null;
    _ = std.fmt.hexToBytes(data[4 .. n - 2], use.instruction_hex) catch return null;
    if (data[0] != 0x1f or data[4] != 0x20) return null;
    data[n - 2 ..][0..2].* = .{ 0xff, 0xfe };
    var h: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data[0..n], &h, .{});
    if (!std.mem.eql(u8, ev.script_sha256, &std.fmt.bytesToHex(h, .lower))) return null;
    const w = m.decode(origin, data[0], data[1..4]);
    const r = m.decode(origin, data[4], data[5 .. n - 2]);
    if (w != .stage or r != .transfer or r.transfer.target != .stage_bank or r.transfer.target.stage_bank != w.stage.bank) return null;
    return .{ .bank = w.stage.bank, .address = w.stage.target };
}
/// Both the compiler's original scene ledger and the loader's separately
/// authenticated ledger supply the complete descriptor count, including
/// events which never mention travel. Never infer exclusivity from a graph
/// that only contains the interesting events.
pub fn collect(a: std.mem.Allocator, graph: anytype, ledger: anytype) !Report {
    var rows: std.ArrayList(Pair) = .empty;
    errdefer rows.deinit(a);
    var report = Report{ .pairs = &.{} };
    if (graph.areas.len != ledger.len) return error.S2StageSourceMismatch;
    for (graph.areas, ledger) |o, src| {
        if (o.region != src.region or o.area != src.area or o.scenes.len != src.scenes.len) return error.S2StageSourceMismatch;
        for (o.scenes, src.scenes) |sc, original| {
            if (sc.logical != original.logical or sc.events.len > original.event_count) return error.S2StageSourceMismatch;
            const isolated = sc.events.len != 0 and sc.events.len == original.event_count and for (sc.events, 0..) |ev, i| {
                if (ev.event != i or whole(o.addr(), ev) == null) break false;
            } else true;
            for (sc.events) |ev| {
                for (ev.actions) |mark| {
                    if (mark.binding.state == .staged_bank) report.transfers += 1;
                    if (mark.stage_hint) |hint| {
                        report.with_earlier_same_bank += 1;
                        report.adjacent_same_bank += @intFromBool(hint.adjacent);
                    }
                }
                if (whole(o.addr(), ev)) |w| try rows.append(a, .{ .reader = .{ .origin = o.addr(), .logical = sc.logical, .event = ev.event, .pc = 4 }, .writer_pc = 0, .bank = w.bank, .resource = w.address, .roots = if (isolated) .ordinary_pairs_only else .other_descriptors_present });
            }
        }
    }
    report.pairs = try rows.toOwnedSlice(a);
    return report;
}
pub fn check(a: std.mem.Allocator, graph: anytype, ledger: anytype, got: Report) !void {
    const expected = try collect(a, graph, ledger);
    defer a.free(expected.pairs);
    if (expected.transfers != got.transfers or expected.with_earlier_same_bank != got.with_earlier_same_bank or expected.adjacent_same_bank != got.adjacent_same_bank or expected.pairs.len != got.pairs.len) return error.S2StageSourceMismatch;
    for (expected.pairs, got.pairs) |left, right| if (!std.meta.eql(left, right)) return error.S2StageSourceMismatch;
}
