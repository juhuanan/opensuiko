//! Native shared 30-slot inventory order used by the battle program. A caller
//! lends its current bag; no cold-fill, item grants or save migrations.
const std = @import("std");
pub const Pickup = @import("s2_battle_target.zig").Accessory;
pub const Bag = struct {
    // SLUS 80070088/800701E8: thirty shared, ordered two-byte slots.
    // This is the S2 owner's serializable value. Holes and order are real.
    slots: [30]?Pickup = @splat(null),

    pub fn validate(self: *const Bag) !void {
        for (self.slots) |slot| if (slot) |p| {
            if (p.item == 0 or ((p.item_type >> 4) & 7) > 6) return error.InvalidS2Bag;
        };
    }

    // BP0_FST C5DC uses SLUS 882CC, whose heap children are *2*i and
    // 2*i+1*, not Zig's standard heap layout. Preserve whole packed slots:
    // distinct records can compare equal (notably bit7 equipment and
    // remapped item categories). A stable generic sort is not equivalent.
    fn orderKey(raw: ?Pickup) struct { id: u8, category: u8, low: u8, equipped: bool } {
        const v = raw orelse return .{ .id = 0, .category = 0, .low = 0, .equipped = false };
        var id = v.item;
        var category = v.item_type & 0x70;
        if (category == 0 and id >= 56 and id < 72) {
            category = 0x70;
            id -= 31;
        } else if (category == 0x50 and id >= 43 and id < 67) {
            category = 0x70;
            id -= 43;
        }
        return .{ .id = id, .category = category, .low = v.item_type & 15, .equipped = v.item_type & 128 != 0 };
    }
    fn nativeAfter(left: ?Pickup, right: ?Pickup) bool {
        const a = orderKey(left);
        const b = orderKey(right);
        if (a.id == 0) return b.id != 0;
        if (b.id == 0) return false;
        if (a.equipped and b.equipped) return a.id > b.id;
        if (a.equipped != b.equipped) return a.equipped;
        if (a.category != b.category) return a.category > b.category;
        if (a.id != b.id) return a.id > b.id;
        return a.low > b.low;
    }
    fn sift(self: *Bag, root: usize, end: usize) void {
        var i = root;
        while (i <= end / 2) {
            var child = 2 * i + 1;
            if (child > end) return;
            if (nativeAfter(self.slots[child - 1], self.slots[child])) child -= 1;
            if (!nativeAfter(self.slots[child], self.slots[i])) return;
            std.mem.swap(?Pickup, &self.slots[i], &self.slots[child]);
            i = child;
        }
    }
    /// On FST C5DC and SEC C15C this is a real mutation of the same bag
    /// used by saves/results. No RNG, acquisition, charge or currency change.
    pub fn sortForBattle(self: *Bag) !void {
        try self.validate();
        var parent: usize = self.slots.len / 2;
        while (parent != 0) {
            parent -= 1;
            self.sift(parent, self.slots.len - 1);
        }
        var last: usize = self.slots.len - 1;
        while (last != 0) : (last -= 1) {
            std.mem.swap(?Pickup, &self.slots[last], &self.slots[0]);
            self.sift(0, last - 1);
        }
    }
};

test "FST original bag heap keeps packed bytes, remap and unstable equal slots" {
    var camp: Bag = .{};
    camp.slots[0] = .{ .item = 1, .item_type = 6 };
    camp.slots[1] = camp.slots[0];
    camp.slots[2] = .{ .item = 6, .item_type = 2 };
    const cold = camp;
    try camp.sortForBattle();
    try std.testing.expectEqualDeep(cold, camp);
    var bag: Bag = .{};
    const positions = [_]u8{ 0, 2, 5, 8, 9, 12, 16, 21, 28 };
    const sample = [_]Pickup{
        .{ .item = 2, .item_type = 0x80 },  .{ .item = 56, .item_type = 1 },   .{ .item = 2, .item_type = 0 },    .{ .item = 43, .item_type = 0x51 }, .{ .item = 2, .item_type = 4 },
        .{ .item = 65, .item_type = 0x50 }, .{ .item = 3, .item_type = 0x90 }, .{ .item = 2, .item_type = 0x92 }, .{ .item = 2, .item_type = 3 },
    };
    for (positions, sample) |i, v| bag.slots[i] = v;
    // Independent original GPR/heap projection; remapped dish 43 has
    // comparison ID 0 but is a real slot, not silently discarded.
    try bag.sortForBattle();
    try std.testing.expectEqual(@as(?Pickup, sample[2]), bag.slots[0]);
    try std.testing.expectEqual(@as(?Pickup, sample[8]), bag.slots[1]);
    try std.testing.expectEqual(@as(?Pickup, sample[4]), bag.slots[2]);
    try std.testing.expectEqual(@as(?Pickup, sample[5]), bag.slots[3]);
    try std.testing.expectEqual(@as(?Pickup, sample[1]), bag.slots[4]);
    var kept: u8 = 0;
    for (bag.slots) |v| if (v != null) {
        kept += 1;
    };
    try std.testing.expectEqual(@as(u8, sample.len), kept);
    var f = bag;
    f.slots[3] = .{ .item = 0, .item_type = 0x20 };
    const before = f;
    try std.testing.expectError(error.InvalidS2Bag, f.sortForBattle());
    try std.testing.expectEqualDeep(before, f);
}
