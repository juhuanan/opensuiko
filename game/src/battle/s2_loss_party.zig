//! BB458 -> BB4D8 -> BBB60, all-KO two-human branch only.
//! Owns no original-save instance, disk slot, resource cleanup, HP recovery
//! to 1, field exit, or battle result. The borrower supplies initialized test
//! MEMORY with the original save-root offsets and live compact KO bytes.
const std = @import("std");

const party_map = 0x9465;
const saved_status = 0x9490;
const saved_effect = 0x9496;
const varia = 0x886e;
const varia_stride = 36;
const ko_status: u32 = 0x00800000;
pub const save_prefix_bytes = saved_effect + 6 * 2;

pub const Stamp = struct {
    owner: *const anyopaque,
    visit: u64,
    generation: u64,
    round: u8,
};

/// Supplied by the current BB458 dispatcher, never manufactured from a
/// numerical defeat, the first fade request, or elapsed wall time.
pub const Permit = struct {
    stamp: Stamp,
    frame: u32,
    callback: enum { bb4d8 },
    phase7_returned_zero: bool,
    sound17_dispatched: bool,
};

pub const Participant = struct {
    cid: u8,
    slot: u8, // working actor +62, original zero-based slot
    max_hp: u16,
};

pub const Knockout = struct {
    cid: u8,
    slot: u8,
    hp: u16, // working actor +18
    status: u32, // working actor +88
    ko_ack: bool, // native +106, after C9DE8
};

pub const Receipt = struct { stamp: Stamp, frame: u32, physical_slots: [2]u8 };

const Prior = struct { hp: u16, status: u8, effect: u16 };

fn hpAt(cid: u8) usize {
    return varia + varia_stride * @as(usize, cid) + 4;
}

fn half(bytes: []const u8, at: usize) u16 {
    return std.mem.readInt(u16, bytes[at..][0..2], .little);
}

fn setHalf(bytes: []u8, at: usize, value: u16) void {
    std.mem.writeInt(u16, bytes[at..][0..2], value, .little);
}

fn overlaps(a: usize, an: usize, b: usize, bn: usize) bool {
    return if (a <= b) b - a < an else a - b < bn;
}

pub const Writeback = struct {
    anchor: ?*const Writeback = null,
    owner_stamp: Stamp = undefined,
    save: *[save_prefix_bytes]u8 = undefined,
    ko_bytes: *[2]u8 = undefined,
    original_ko: [2]u8 = undefined,
    original_map: [6]u8 = undefined,
    party: [2]Participant = undefined,
    prior: [2]Prior = undefined,
    used: bool = false,

    /// Borrow only a proven initialized RAM prefix, never a newly created
    /// persistent store. A checked slot equal to compact is not assumed:
    /// C7778..C77B4 scans the actual roster map and skips empty entries.
    pub fn bind(w: *Writeback, stamp: Stamp, save: []u8, native_ko_bytes: *[2]u8, party: [2]Participant) !void {
        if (w.anchor != null or stamp.visit == 0 or stamp.generation == 0 or stamp.round != 2 or save.len < save_prefix_bytes)
            return error.UnboundS2LossPartyMemory;
        const root: *[save_prefix_bytes]u8 = save[0..save_prefix_bytes];
        const base = @intFromPtr(root);
        const snap = @intFromPtr(native_ko_bytes);
        const self_at = @intFromPtr(w);
        const owner_at = @intFromPtr(stamp.owner);
        if (overlaps(base, save.len, snap, 2) or overlaps(base, save.len, self_at, @sizeOf(Writeback)) or
            overlaps(snap, 2, self_at, @sizeOf(Writeback)) or overlaps(base, save.len, owner_at, 1) or overlaps(snap, 2, owner_at, 1))
            return error.AliasedS2LossPartyMemory;
        // This adapter's caller supplies an initialized, unused two-byte
        // work view. A second adapter may not reborrow completed loss bytes.
        if (native_ko_bytes.*[0] != 0 or native_ko_bytes.*[1] != 0)
            return error.StaleS2LossPartyMemory;
        const map = root[party_map..][0..6].*;
        var physical: [2]u8 = undefined;
        var n: usize = 0;
        for (map, 0..) |cid, slot| {
            if (cid == 0) continue;
            if (n >= party.len or party[n].cid != cid or party[n].slot != slot)
                return error.StaleS2LossPartyIdentity;
            physical[n] = @intCast(slot);
            n += 1;
        }
        if (n != party.len or party[0].cid == party[1].cid or
            (party[0].cid != 1 and party[0].cid != 80) or (party[1].cid != 1 and party[1].cid != 80))
            return error.StaleS2LossPartyIdentity;
        var prior: [2]Prior = undefined;
        for (party, physical, 0..) |p, slot, i| {
            const at = hpAt(p.cid);
            const hp = half(root, at);
            if (p.max_hp == 0 or p.max_hp > std.math.maxInt(i16) or half(root, at + 2) != p.max_hp or hp > p.max_hp)
                return error.UnboundS2LossPartyVitals;
            prior[i] = .{ .hp = hp, .status = root[saved_status + @as(usize, slot)], .effect = half(root, saved_effect + 2 * @as(usize, slot)) };
        }
        w.* = .{
            .anchor = w,
            .owner_stamp = stamp,
            .save = root,
            .ko_bytes = native_ko_bytes,
            .original_ko = native_ko_bytes.*,
            .original_map = map,
            .party = party,
            .prior = prior,
        };
    }

    /// Writes neither save nor native work bytes until ALL rows and their
    /// priors are checked. Then exactly two compact KO snapshots and the
    /// corresponding PHYSICAL slots/CID Varia fields are written at BBB60.
    pub fn write(w: *Writeback, permit: Permit, working: [2]Knockout) !Receipt {
        if (w.anchor != w or w.used or permit.frame == 0 or permit.callback != .bb4d8 or
            !std.meta.eql(w.owner_stamp, permit.stamp) or !permit.phase7_returned_zero or !permit.sound17_dispatched)
            return error.StaleS2LossPartyPermit;
        if (!std.mem.eql(u8, &w.original_map, w.save[party_map..][0..6]) or w.ko_bytes.*[0] != w.original_ko[0] or w.ko_bytes.*[1] != w.original_ko[1])
            return error.StaleS2LossPartyMemory;

        for (working, w.party, w.prior) |m, p, old| {
            if (m.cid != p.cid or m.slot != p.slot) return error.StaleS2LossPartyIdentity;
            if (!m.ko_ack or m.hp != 0 or m.status & ~@as(u32, 7) != ko_status)
                return error.UnboundS2LossPartyVitals;
            const at = hpAt(m.cid);
            const slot: usize = m.slot;
            if (half(w.save, at) != old.hp or half(w.save, at + 2) != p.max_hp or
                w.save[saved_status + slot] != old.status or half(w.save, saved_effect + 2 * slot) != old.effect)
                return error.StaleS2LossPartyMemory;
        }

        for (working, 0..) |m, i| {
            const slot: usize = m.slot;
            // BBC88's delay slot publishes the COMPACT byte before the
            // callee: BBC84's 72FD0(mode2,0,slot) reaches 73080, not min-1 mode.
            w.ko_bytes[i] = 1;
            setHalf(w.save, hpAt(m.cid), 0);
            w.save[saved_status + slot] = @intCast(m.status & 7);
            setHalf(w.save, saved_effect + 2 * slot, 0);
        }
        w.used = true;
        return .{ .stamp = permit.stamp, .frame = permit.frame, .physical_slots = .{ working[0].slot, working[1].slot } };
    }
};

test "KO writeback uses physical save slots while publishing compact native loss bytes" {
    for ([_][2]u8{ .{ 0, 1 }, .{ 1, 4 } }) |slots| {
        var memory: [save_prefix_bytes]u8 = @splat(0);
        var snapshots: [2]u8 = .{ 0, 0 };
        const owner: u8 = 0;
        const stamp: Stamp = .{ .owner = &owner, .visit = 17, .generation = 55, .round = 2 };
        const party: [2]Participant = .{ .{ .cid = 1, .slot = slots[0], .max_hp = 24 }, .{ .cid = 80, .slot = slots[1], .max_hp = 20 } };
        for (party) |p| {
            const slot: usize = p.slot;
            memory[party_map + slot] = p.cid;
            memory[saved_status + slot] = 7;
            setHalf(&memory, saved_effect + 2 * slot, 0x2233);
            setHalf(&memory, hpAt(p.cid), p.max_hp - 1);
            setHalf(&memory, hpAt(p.cid) + 2, p.max_hp);
        }
        const unused_slot: usize = if (slots[0] == 0) 4 else 0;
        memory[saved_status + unused_slot] = 0xdd;
        setHalf(&memory, saved_effect + 2 * unused_slot, 0x1234);
        var tx: Writeback = .{};
        try std.testing.expectError(error.AliasedS2LossPartyMemory, tx.bind(stamp, &memory, memory[8..10], party));
        try tx.bind(stamp, &memory, &snapshots, party);
        const permit: Permit = .{ .stamp = stamp, .frame = 401, .callback = .bb4d8, .phase7_returned_zero = true, .sound17_dispatched = true };
        var work: [2]Knockout = .{
            .{ .cid = 1, .slot = slots[0], .hp = 0, .status = ko_status | 5, .ko_ack = true },
            .{ .cid = 80, .slot = slots[1], .hp = 0, .status = ko_status, .ko_ack = false },
        };
        const before = memory;
        try std.testing.expectError(error.UnboundS2LossPartyVitals, tx.write(permit, work));
        try std.testing.expectEqualSlices(u8, &before, &memory);
        try std.testing.expectEqual([2]u8{ 0, 0 }, snapshots);
        work[1].ko_ack = true;
        var duplicate = tx;
        try std.testing.expectError(error.StaleS2LossPartyPermit, duplicate.write(permit, work));
        memory[saved_status + @as(usize, slots[1])] = 6;
        try std.testing.expectError(error.StaleS2LossPartyMemory, tx.write(permit, work));
        try std.testing.expectEqual(@as(u16, 23), half(&memory, hpAt(1)));
        try std.testing.expectEqual([2]u8{ 0, 0 }, snapshots);
        memory[saved_status + @as(usize, slots[1])] = 7;
        const got = try tx.write(permit, work);
        try std.testing.expectEqual(slots, got.physical_slots);
        try std.testing.expectEqual([2]u8{ 1, 1 }, snapshots);
        try std.testing.expectEqual(@as(u8, 5), memory[saved_status + @as(usize, slots[0])]);
        try std.testing.expectEqual(@as(u8, 0), memory[saved_status + @as(usize, slots[1])]);
        for (party) |p| {
            try std.testing.expectEqual(@as(u16, 0), half(&memory, hpAt(p.cid)));
            try std.testing.expectEqual(p.max_hp, half(&memory, hpAt(p.cid) + 2));
            try std.testing.expectEqual(@as(u16, 0), half(&memory, saved_effect + 2 * @as(usize, p.slot)));
        }
        try std.testing.expectEqual(@as(u8, 0xdd), memory[saved_status + unused_slot]);
        try std.testing.expectEqual(@as(u16, 0x1234), half(&memory, saved_effect + 2 * unused_slot));
        try std.testing.expectError(error.StaleS2LossPartyPermit, tx.write(permit, work));
        var replacement: Writeback = .{};
        try std.testing.expectError(error.StaleS2LossPartyMemory, replacement.bind(stamp, &memory, &snapshots, party));
    }
}
