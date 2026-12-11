//! Japan 1.1 field messages. Event 1C selects an area table and entry.
//! Event 04 selects an entry in the current room's table at record + 12.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const ps1 = @import("ps1_release.zig");
const region = @import("region.zig");
const Reference = @import("field_message.zig").Reference;
const jp = @import("japanese_text.zig");

/// NA MAIN 0x8013BDA0..BDB0 strips the two-line highlight flag before
/// computing the selection range. Japan 0x80141B14..1B30 uses the first
/// operand directly. Both return the logical row (NA 0x8013BF5C, JP 0x80141C40).
pub fn sameChoice(na: []const u8, japanese: []const u8) bool {
    return na.len == 3 and japanese.len == 3 and (na[0] & 0x7f) == japanese[0] and
        std.mem.eql(u8, na[1..], japanese[1..]);
}

test "Japanese choice keeps the logical rows of an NA double-height prompt" {
    try std.testing.expect(sameChoice(&.{ 0x80, 2, 1 }, &.{ 0, 2, 1 }));
    try std.testing.expect(sameChoice(&.{ 1, 3, 1 }, &.{ 1, 3, 1 }));
    try std.testing.expect(!sameChoice(&.{ 0x80, 2, 1 }, &.{ 1, 2, 1 }));
    try std.testing.expect(!sameChoice(&.{ 0x80, 2, 1 }, &.{ 0, 3, 1 }));
    try std.testing.expect(!sameChoice(&.{ 0x80, 2, 1 }, &.{ 0, 2, 0 }));
    try std.testing.expect(!sameChoice(&.{ 0x80, 2 }, &.{ 0, 2 }));
}

const Selector = union(enum) { area: u8, room: u8 };
pub const Entry = struct {
    offset: usize,
    encoding: jp.Encoding,
    tokens: []const jp.DialogueToken,
    stored_tokens: ?[]const jp.DialogueToken = null,
};
const Bank = struct { offset: usize, selectors: []const Selector, entries: []const Entry };
pub const Overlay = struct { path: []const u8, lba: u64, size: u64, sha256: []const u8, banks: []const Bank };
pub const Packet = struct {
    schema: []const u8,
    release: ps1.Id,
    common: struct { path: []const u8, sha256: []const u8, lba: u64, size: u64, table_offset: usize, entries: []const Entry },
    overlays: []const Overlay,

    pub fn lookup(self: Packet, overlay: Overlay, room: u8, ref: Reference) ?Entry {
        const local = switch (ref) {
            .common => |index| return if (index < self.common.entries.len) self.common.entries[index] else null,
            .overlay => |local| local,
        };
        const wanted: Selector = if (local.table) |table| .{ .area = table } else .{ .room = room };
        for (overlay.banks) |bank| {
            if (local.entry >= bank.entries.len) continue;
            for (bank.selectors) |selector| {
                if (std.meta.eql(wanted, selector)) return bank.entries[local.entry];
            }
        }
        return null;
    }
};

const SourceBank = struct { offset: usize, selectors: std.ArrayList(Selector) = .empty };

fn pointerFrom(data: []const u8, at: usize, base: u32) ?usize {
    const addr = catalog.readU32(data, at) catch return null;
    if (addr <= base or addr % 4 != 0) return null;
    const off = addr - base;
    if (off > data.len or data.len - off < 4) return null;
    return off;
}

fn pointer(data: []const u8, at: usize) ?usize {
    return pointerFrom(data, at, 0x80010000);
}

fn bankAt(data: []const u8, slot: usize) ?usize {
    const table = pointer(data, slot) orelse return null;
    const first = pointer(data, table) orelse return null;
    return if (first < table) table else null;
}

fn addBank(arena: std.mem.Allocator, banks: *std.ArrayList(SourceBank), offset: usize, selector: Selector) !void {
    for (banks.items) |*bank| {
        if (bank.offset == offset) return bank.selectors.append(arena, selector);
    }
    try banks.append(arena, .{ .offset = offset });
    try banks.items[banks.items.len - 1].selectors.append(arena, selector);
}

fn objectEnd(start: usize, objects: []const ?usize, end: usize) usize {
    var limit = end;
    for (objects) |maybe| {
        if (maybe) |off| {
            if (off > start) limit = @min(limit, off);
        }
    }
    return limit;
}

fn readBanks(arena: std.mem.Allocator, path: []const u8, data: []const u8) ![]Bank {
    const root = pointer(data, 0) orelse return &.{};
    if (data.len - root < 24) return error.TruncatedAreaRoot;
    const rooms = pointer(data, root + 8) orelse return &.{};
    const tables = pointer(data, root + 20);
    const objects = [_]?usize{ root, pointer(data, root + 4), rooms, pointer(data, root + 12), pointer(data, root + 16), tables };
    var sources: std.ArrayList(SourceBank) = .empty;
    if (tables) |dir| {
        const end = objectEnd(dir, &objects, data.len);
        for (0..256) |i| {
            const slot = dir + i * 4;
            if (slot + 4 > end) break;
            const bank = bankAt(data, slot) orelse break;
            try addBank(arena, &sources, bank, .{ .area = @intCast(i) });
        }
    }
    // Match the area reader's 64 candidate room slots. Sparse section or
    // entity slots do not end the room table.
    const room_end = objectEnd(rooms, &objects, data.len);
    for (0..64) |i| {
        if (rooms + 16 * (i + 1) > room_end) break;
        const room = (try region.roomRecord(data, i)) orelse continue;
        if (bankAt(data, room.record_off + 12)) |bank|
            try addBank(arena, &sources, bank, .{ .room = @intCast(i) });
    }

    const out = try arena.alloc(Bank, sources.items.len);
    for (sources.items, out) |source, *bank| {
        var limit = objectEnd(source.offset, &objects, data.len);
        for (sources.items) |other| {
            if (other.offset > source.offset) limit = @min(limit, other.offset);
        }
        // The pointer table follows its pool. Keep the VM's entry order,
        // including aliases. Physical record bounds follow address order.
        bank.* = .{
            .offset = source.offset,
            .selectors = source.selectors.items,
            .entries = try readEntries(arena, path, data, 0x80010000, source.offset, limit),
        };
    }
    return out;
}

fn readEntries(arena: std.mem.Allocator, path: []const u8, data: []const u8, base: u32, table: usize, limit: usize) ![]Entry {
    var offsets: std.ArrayList(usize) = .empty;
    for (0..256) |i| {
        const slot = table + 4 * i;
        if (slot + 4 > limit) break;
        const offset = pointerFrom(data, slot, base) orelse break;
        if (offset >= table) break;
        try offsets.append(arena, offset);
    }
    const entries = try arena.alloc(Entry, offsets.items.len);
    for (offsets.items, entries, 0..) |start, *entry, i| {
        var end = table;
        for (offsets.items) |other| {
            if (other > start) end = @min(end, other);
        }
        const d = jp.dialogue(arena, data[start..end]) catch |err| {
            std.log.err("{s} dialogue table 0x{x}, entry {d}, record 0x{x}: {t}", .{ path, table, i, start, err });
            return err;
        };
        entry.* = .{ .offset = start, .encoding = d.encoding, .tokens = d.tokens, .stored_tokens = d.stored_tokens };
    }
    return entries;
}

fn fieldOverlay(path: []const u8) bool {
    if (!std.mem.startsWith(u8, path, "DATA/") or !std.mem.endsWith(u8, path, ".BIN")) return false;
    const dir = std.fs.path.dirname(path) orelse return false;
    return std.mem.indexOf(u8, std.fs.path.basename(dir), "_AREA.") != null and std.mem.startsWith(u8, std.fs.path.basename(path), "V");
}

pub fn compile(io: std.Io, arena: std.mem.Allocator, image: *disc.Image, catalog_entries: []const catalog.CatalogEntry) !Packet {
    const exe = try ps1.executables(io, arena, image, catalog_entries);
    defer exe.deinit(arena);
    if (exe.profile.id != .japan_1_1) return error.UnsupportedDialogueRelease;
    var overlays: std.ArrayList(Overlay) = .empty;
    for (catalog_entries) |file| {
        if (file.dir or !fieldOverlay(file.path)) continue;
        const data = try image.extract(io, arena, file.lba, file.size);
        defer arena.free(data);
        const banks = try readBanks(arena, file.path, data);
        if (banks.len == 0) continue;
        try overlays.append(arena, .{
            .path = file.path,
            .lba = file.lba,
            .size = file.size,
            .sha256 = try arena.dupe(u8, &catalog.sha256Hex(data)),
            .banks = banks,
        });
    }
    if (overlays.items.len == 0) return error.MissingFieldDialogue;
    // 04 FF takes its third operand as an index into MAIN's common table.
    const body = exe.main.body;
    const load = try catalog.toOffset(catalog.main_base, 0x80141660, body.len);
    const address = try @import("war_source.zig").address(body, load);
    const table = try catalog.toOffset(catalog.main_base, address, body.len);
    return .{
        .schema = "suikoden-ps1-field-dialogue/1",
        .release = exe.profile.id,
        .common = .{
            .path = "MAIN.EXE",
            .lba = exe.main.lba,
            .size = exe.main.size,
            .sha256 = exe.profile.main_sha256[0..],
            .table_offset = table,
            .entries = try readEntries(arena, "MAIN.EXE", body, catalog.main_base, table, body.len),
        },
        .overlays = overlays.items,
    };
}

test "area and room dialogue share one bank while preserving aliased and out-of-order entry indices" {
    var bytes: [0xa0]u8 = @splat(0);
    const ptr = struct {
        fn set(b: []u8, at: usize, target: u32) void {
            std.mem.writeInt(u32, b[at..][0..4], 0x80010000 + target, .little);
        }
    }.set;
    ptr(&bytes, 0, 4);
    ptr(&bytes, 8, 0x80); // section directory
    ptr(&bytes, 12, 0x20); // room records
    ptr(&bytes, 24, 0x30); // area text directory immediately after the room
    ptr(&bytes, 0x2c, 0x60);
    ptr(&bytes, 0x30, 0x60);
    ptr(&bytes, 0x80, 0x70);
    bytes[0x70] = 2;
    bytes[0x72] = 2;
    bytes[0x58] = 0x46;
    bytes[0x5c] = 0x47;
    ptr(&bytes, 0x60, 0x5c);
    ptr(&bytes, 0x64, 0x58);
    ptr(&bytes, 0x68, 0x5c);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const banks = try readBanks(arena.allocator(), "fixture", &bytes);
    try std.testing.expectEqual(@as(usize, 1), banks.len);
    try std.testing.expectEqual(@as(u8, 0), banks[0].selectors[0].area);
    try std.testing.expectEqual(@as(u8, 0), banks[0].selectors[1].room);
    const entries = banks[0].entries;
    try std.testing.expectEqual(@as(usize, 3), entries.len);
    try std.testing.expectEqualStrings("い", entries[0].tokens[0].text);
    try std.testing.expectEqualStrings("あ", entries[1].tokens[0].text);
    try std.testing.expectEqual(entries[0].offset, entries[2].offset);
}
