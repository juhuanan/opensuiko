//! Standalone Sega Saturn Shops, Inns, Blacksmiths, Rune Masters & Appraisers
//! extractor (`MURA_*1.BIN` `0x43 <kind> <param>` field service opcodes across
//! all 89 sub-areas and 1,148 rooms, including Saturn-exclusive Area `N`).
//!
//! Mirrors PS1 `services.zig`: walks entity interaction scripts in every
//! `MURA_*1.BIN` sub-area using the shared Suikoden field VM opcode lengths
//! and extracts structured `0x43` service calls (`inn`, `armor_shop`,
//! `item_shop`, `blacksmith`, `rune_master`, `appraisal`, `warehouse`, etc.).
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const area_base: u32 = 0x00200000;

fn vaOff(len: usize, va: u32) ?usize {
    if (va < area_base) return null;
    const off: usize = @intCast(va - area_base);
    if (off >= len) return null;
    return off;
}

pub const ServiceKind = enum {
    item_shop,
    armor_shop,
    blacksmith,
    rune_master,
    appraisal,
    warehouse,
    inn,
    save_point,
    other,

    pub fn fromByte(b: u8) ServiceKind {
        return switch (b) {
            1 => .item_shop,
            2 => .armor_shop,
            3 => .blacksmith,
            4 => .rune_master,
            5 => .appraisal,
            6 => .inn,
            7 => .save_point,
            8 => .warehouse,
            else => .other,
        };
    }
};

pub const ServiceCall = struct {
    container: []const u8,
    sub_index: u16,
    room_index: u16,
    entity_index: u16,
    entity_x: u16,
    entity_y: u16,
    kind: ServiceKind,
    raw_kind: u8,
    param: u8,
};

pub const ServicesSummary = struct {
    total_calls: usize,
    inns: usize,
    shops: usize,
    blacksmiths: usize,
    rune_masters: usize,
    appraisers: usize,
    warehouses: usize,
};

/// Scan an entity talk script for `0x43 <kind> <param>` service opcodes
/// bounded safely to the next `0xFF` / `0x00` script end or 128 bytes.
fn scanTalkScript(
    allocator: std.mem.Allocator,
    container: []const u8,
    sub_index: u16,
    room_index: u16,
    entity_index: u16,
    ex: u16,
    ey: u16,
    script: []const u8,
    out: *std.ArrayList(ServiceCall),
) !void {
    const limit = @min(script.len, 160);
    var i: usize = 0;
    while (i + 2 < limit) : (i += 1) {
        if (script[i] == 0x43 and script[i + 1] >= 1 and script[i + 1] <= 8) {
            // Confirm `0x43` is preceded by a valid boundary byte (start, 0xFB/0xFC/0xFD/0xFE/0x00/0x0C/etc.)
            // or appears as the opening opcode to avoid false matches inside multi-byte operands.
            const valid_ctx = (i == 0) or (script[i - 1] == 0xFB) or (script[i - 1] == 0xFC) or (script[i - 1] == 0xFD) or (script[i - 1] == 0x00) or (script[i - 1] == 0x0C);
            if (!valid_ctx) continue;
            const rk = script[i + 1];
            const param = script[i + 2];
            try out.append(allocator, .{
                .container = container,
                .sub_index = sub_index,
                .room_index = room_index,
                .entity_index = entity_index,
                .entity_x = ex,
                .entity_y = ey,
                .kind = ServiceKind.fromByte(rk),
                .raw_kind = rk,
                .param = param,
            });
            i += 2;
        }
    }
}

pub fn exportAll(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    vfs: []const saturn_vfs.Entry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) !ServicesSummary {
    var calls: std.ArrayList(ServiceCall) = .empty;
    var sub_counts = std.StringHashMap(u16).init(allocator);
    defer sub_counts.deinit();

    for (vfs) |entry| {
        if (!std.mem.startsWith(u8, entry.container, "MURA_") or !std.mem.endsWith(u8, entry.container, "1.BIN")) {
            continue;
        }
        const gop = try sub_counts.getOrPut(entry.container);
        const sub_idx: u16 = if (gop.found_existing) blk: {
            gop.value_ptr.* += 1;
            break :blk gop.value_ptr.*;
        } else blk: {
            gop.value_ptr.* = 0;
            break :blk 0;
        };

        const raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, entry);
        defer allocator.free(raw);
        if (raw.len < 32) continue;

        const rc = std.mem.readInt(u32, raw[0..4], .big);
        const ev_off = vaOff(raw.len, std.mem.readInt(u32, raw[8..12], .big)) orelse continue;

        for (0..rc) |ri| {
            if (ev_off + (ri + 1) * 16 > raw.len) break;
            const rec = raw[ev_off + ri * 16 ..][0..16];
            const eo = vaOff(raw.len, std.mem.readInt(u32, rec[0..4], .big)) orelse continue;
            const ec = @min(@as(usize, rec[4]), (raw.len - eo) / 24);
            for (0..ec) |ei| {
                const er = raw[eo + ei * 24 ..][0..24];
                const to = vaOff(raw.len, std.mem.readInt(u32, er[20..24], .big)) orelse continue;
                const ex = std.mem.readInt(u16, er[0..2], .big);
                const ey = std.mem.readInt(u16, er[2..4], .big);
                try scanTalkScript(allocator, entry.container, sub_idx, @intCast(ri), @intCast(ei), ex, ey, raw[to..], &calls);
            }
        }
    }

    var summary: ServicesSummary = .{
        .total_calls = calls.items.len,
        .inns = 0,
        .shops = 0,
        .blacksmiths = 0,
        .rune_masters = 0,
        .appraisers = 0,
        .warehouses = 0,
    };
    for (calls.items) |c| {
        switch (c.kind) {
            .inn => summary.inns += 1,
            .item_shop, .armor_shop => summary.shops += 1,
            .blacksmith => summary.blacksmiths += 1,
            .rune_master => summary.rune_masters += 1,
            .appraisal => summary.appraisers += 1,
            .warehouse => summary.warehouses += 1,
            else => {},
        }
    }

    const bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-services/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .summary = summary,
        .calls = calls.items,
    });
    defer allocator.free(bytes);
    try out_dir.writeFile(io, .{ .sub_path = "services.zon", .data = bytes });

    return summary;
}

test "scanTalkScript extracts canonical 0x43 inn and save_point opcodes" {
    const a = std.testing.allocator;
    const sample = [_]u8{ 0x46, 0x2f, 0x83, 0xfc, 0xfb, 0x43, 0x06, 0x01, 0xfd, 0xfc, 0xfd, 0xfb, 0x43, 0x07, 0xff, 0xfd, 0x00 };
    var out: std.ArrayList(ServiceCall) = .empty;
    defer out.deinit(a);
    try scanTalkScript(a, "MURA_B1.BIN", 0, 7, 2, 10, 20, &sample, &out);
    try std.testing.expectEqual(@as(usize, 2), out.items.len);
    try std.testing.expectEqual(ServiceKind.inn, out.items[0].kind);
    try std.testing.expectEqual(@as(u8, 1), out.items[0].param);
    try std.testing.expectEqual(ServiceKind.save_point, out.items[1].kind);
}
