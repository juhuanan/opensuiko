//! SEC command window geometry and availability of the current shared bag.
//! Neither accepted item use nor character-specific command gates live here.
const std = @import("std");

pub const Spec = struct { kind: i16, x: i16, y: i16, w_cells: i16, h_cells: i16 };

pub const Rules = struct {
    pub const dogu_count = 92;
    pub const dish_count = 241;
    windows: [10]Spec,
    dogu: [(dogu_count + 7) / 8]u8,
    dish: [(dish_count + 7) / 8]u8,

    pub fn validate(r: *const Rules) !void {
        var sha = std.crypto.hash.sha2.Sha256.init(.{});
        for (r.windows) |window| {
            for ([5]i16{ window.kind, window.x, window.y, window.w_cells, window.h_cells }) |value| {
                var b: [2]u8 = undefined;
                std.mem.writeInt(i16, &b, value, .little);
                sha.update(&b);
            }
        }
        sha.update(&r.dogu);
        sha.update(&r.dish);
        if (!std.mem.eql(u8, &std.fmt.bytesToHex(sha.finalResult(), .lower), "0afbac1c5f955ed57306d0751883d5947c415c4f89fab209407eeb81ed502392"))
            return error.UnboundS2CommandRules;
    }

    fn itemKnown(r: *const Rules, tag: u8, id: u8) bool {
        if (id == 0) return false;
        const bits: []const u8 = switch (tag & 0x70) {
            0x00 => if (id < dogu_count) &r.dogu else return false,
            0x60 => if (id < dish_count) &r.dish else return false,
            else => return false,
        };
        return bits[id / 8] & (@as(u8, 1) << @intCast(id % 8)) != 0;
    }

    pub fn itemOrDish(r: *const Rules, tag: u8, id: u8) !bool {
        try r.validate();
        return r.itemKnown(tag, id);
    }

    pub fn menuCount(r: *const Rules, bag: anytype) !u8 {
        try r.validate();
        try bag.validate();
        // SLUS 701E8(mode 0) counts occupied slots across all 30. SEC
        // 380F0..381F4 then scans that many *leading physical slots*,
        // including possible holes. The caller owns the in-place native sort.
        var occupied: usize = 0;
        for (bag.slots) |slot| occupied += @intFromBool(slot != null);
        var menu: u8 = 0;
        for (bag.slots[0..occupied]) |slot| {
            if (slot) |item| {
                // These native categories dereference the corresponding physical item row.
                // A malformed current-bag ID isn't a valid but unavailable command.
                switch (item.item_type & 0x70) {
                    0x00 => if (item.item >= dogu_count) return error.UnboundS2CommandItem,
                    0x60 => if (item.item >= dish_count) return error.UnboundS2CommandItem,
                    else => {},
                }
                menu += @intFromBool(r.itemKnown(item.item_type, item.item));
            }
        }
        return menu;
    }
};
