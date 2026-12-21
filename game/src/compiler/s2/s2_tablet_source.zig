//! Original North America v1 identity names, tablet cells, and indexed
//! detective text. No membership, unlock, quest trigger, or service call.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const tables = @import("s2_tables.zig");
const text = @import("s2_text.zig");
const wire = @import("s2_roster");

pub const Original = struct {
    path: []const u8,
    lba: u64,
    bytes: u64,
    sha256: *const [64]u8,

    fn matches(self: Original, data: []const u8) bool {
        return data.len == self.bytes and std.mem.eql(u8, &catalog.sha256Hex(data), self.sha256);
    }

    fn read(self: Original, io: std.Io, a: std.mem.Allocator, image: anytype, entries: []const catalog.CatalogEntry) ![]u8 {
        var match: ?catalog.CatalogEntry = null;
        for (entries) |entry| {
            if (entry.dir) continue;
            const correct_name = std.mem.eql(u8, entry.path, self.path);
            const correct_extent = entry.lba == self.lba and entry.size == self.bytes;
            if (correct_name != correct_extent) return error.WrongS2TabletSourceExtent;
            if (!correct_extent) continue;
            if (match != null) return error.AmbiguousS2TabletSource;
            match = entry;
        }
        const file = match orelse return error.MissingS2TabletSource;
        return image.extract(io, a, file.lba, file.size);
    }
};

pub const names_source: Original = .{
    .path = "CDROM/280_GAME/NAME.BIN",
    .lba = 122147,
    .bytes = 1620,
    .sha256 = "c88e874c3b4e4c4fa349858203b390e13ab04dfe00c77ad548e7966e3009c6c4",
};
pub const tablet_source: Original = .{
    .path = "CDROM/140_HONP/STONE.BIN",
    .lba = 95567,
    .bytes = 534512,
    .sha256 = "1c833ebf81caa2bac9ac824cf749ce6358fecaa3b9084fc1d29442c39873e96c",
};
pub const detective_source: Original = .{
    .path = "CDROM/140_HONP/TANTEI.BIN",
    .lba = 95857,
    .bytes = 484540,
    .sha256 = "8c83f1d8bfc6ad060d024fdbe7f632f79382466abf1129bdd9883c00c1bc5c74",
};

const base: u32 = 0x8010dc50;
const cells = 0x479c;
const cell_bytes = 11;
const hints = 0x1280c;
const no_hint = 0x10bb4;
const hint_count = 122;
const star_count = 108;

pub fn load(io: std.Io, a: std.mem.Allocator, image: anytype, entries: []const catalog.CatalogEntry) !wire.Identities {
    const name_bytes = try names_source.read(io, a, image, entries);
    defer a.free(name_bytes);
    const stone = try tablet_source.read(io, a, image, entries);
    defer a.free(stone);
    const detective = try detective_source.read(io, a, image, entries);
    defer a.free(detective);
    return parse(a, name_bytes, stone, detective);
}

pub fn parse(a: std.mem.Allocator, names_raw: []const u8, stone: []const u8, detective: []const u8) !wire.Identities {
    if (!names_source.matches(names_raw) or !tablet_source.matches(stone) or !detective_source.matches(detective))
        return error.UnrecognizedS2TabletSources;
    const names = try tables.parseFixedStrings(a, names_raw, 9);
    return .{ .names = names, .stars = try readStars(a, stone, names), .hints = try readHints(a, detective) };
}

fn word(data: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, data[at..][0..4], .little);
}

fn readStars(a: std.mem.Allocator, stone: []const u8, names: []const []const u8) ![]const wire.Star {
    // 8010EAC8..EAE4 indexes row*11; 8010EB20..EB38 renders its
    // separate label at row+1, not a name dictionary or deduplicated title.
    const end = cells + (star_count + 2) * cell_bytes;
    if (stone.len < end + 2 * cell_bytes or word(stone, 0xe8c) != 0x250823ec or word(stone, 0xee4) != 0x246323ed)
        return error.InvalidS2TabletLayout;
    if (!std.mem.allEqual(u8, stone[cells..][0 .. 2 * cell_bytes], 0) or
        !std.mem.allEqual(u8, stone[end..][0 .. 2 * cell_bytes], 0))
        return error.InvalidS2TabletLayout;
    const out = try a.alloc(wire.Star, star_count);
    errdefer a.free(out);
    var seen: [256]bool = @splat(false);
    for (out, 1..) |*entry, slot| {
        const raw = stone[cells + (slot + 1) * cell_bytes ..][0..cell_bytes];
        const cid = raw[0];
        if (cid == 0 or cid >= names.len or names[cid].len == 0 or seen[cid]) return error.InvalidS2TabletIdentity;
        seen[cid] = true;
        const label = raw[1..];
        const sentinel = std.mem.indexOfScalar(u8, label, 0) orelse return error.InvalidS2TabletLabel;
        if (!std.mem.allEqual(u8, label[sentinel..], 0)) return error.InvalidS2TabletLabel;
        var end_label = sentinel;
        while (end_label != 0 and label[end_label - 1] == 0x10) end_label -= 1;
        const value = try text.decodeAlloc(a, label[0..end_label], .{});
        if (!std.mem.startsWith(u8, value, if (slot <= 36) "Ten" else "Chi")) return error.InvalidS2TabletLabel;
        entry.* = .{ .slot = @intCast(slot), .cid = cid, .label = value, .display_rule = wire.displayRule(cid) };
    }
    return out;
}

fn clueSpan(bytes: []const u8) ![]const u8 {
    var i: usize = 0;
    while (i < bytes.len) {
        const op = bytes[i];
        i += 1;
        if (op == 0) return bytes[0..i];
        // Name and pause operands can themselves be zero.
        if (op == 5 or op == 7) i += 1;
    }
    return error.UnterminatedS2DetectiveHint;
}

fn readHints(a: std.mem.Allocator, detective: []const u8) ![]const wire.Hint {
    // 80110D00..1C loads state+4C's CID, scales it four, and passes
    // the reached PS1 string pointer unchanged, not a tablet ordinal.
    if (detective.len < hints + (hint_count + 1) * 4 or word(detective, 0x30b0) != 0x3c038012 or
        word(detective, 0x30b4) != 0x2463045c or word(detective, 0x30b8) != 0x8ea2004c or
        word(detective, 0x30c0) != 0x00021080 or word(detective, 0x30c8) != 0x8c450000 or
        word(detective, hints) != 0 or !std.mem.eql(u8, detective[no_hint..][0..7], &.{ 0xa4, 0x48, 0x1f, 0x1e, 0x15, 0xa4, 0 }))
        return error.InvalidS2DetectiveLayout;

    const out = try a.alloc(wire.Hint, hint_count);
    errdefer a.free(out);
    for (out, 1..) |*entry, cid| {
        const addr = word(detective, hints + cid * 4);
        if (addr < base + no_hint or addr >= base + hints) return error.InvalidS2DetectivePointer;
        const off = addr - base;
        entry.* = .{
            .cid = @intCast(cid),
            .text_offset = off,
            .text = if (off == no_hint) null else try text.decodeAlloc(a, try clueSpan(detective[off..hints]), .{ .dialogue_controls = true }),
        };
    }
    return out;
}

test "native detective framing keeps an embedded zero and rejects foreign pointer targets" {
    const t = std.testing;
    try t.expectEqualSlices(u8, &.{ 5, 0, 0x67, 0 }, try clueSpan(&.{ 5, 0, 0x67, 0, 0x90 }));
    try t.expectError(error.UnterminatedS2DetectiveHint, clueSpan(&.{ 5, 0 }));
    const a = t.allocator;
    const data = try a.alloc(u8, hints + (hint_count + 1) * 4);
    defer a.free(data);
    @memset(data, 0);
    for ([_][2]u32{
        .{ 0x30b0, 0x3c038012 }, .{ 0x30b4, 0x2463045c }, .{ 0x30b8, 0x8ea2004c },
        .{ 0x30c0, 0x00021080 }, .{ 0x30c8, 0x8c450000 },
    }) |kv| std.mem.writeInt(u32, data[kv[0]..][0..4], kv[1], .little);
    @memcpy(data[no_hint..][0..7], &[_]u8{ 0xa4, 0x48, 0x1f, 0x1e, 0x15, 0xa4, 0 });
    for (1..hint_count + 1) |i| std.mem.writeInt(u32, data[hints + i * 4 ..][0..4], base + no_hint, .little);
    const result = try readHints(a, data);
    defer a.free(result);
    try t.expectEqual(@as(u8, 122), result[121].cid);
    try t.expectEqual(@as(u32, no_hint), result[121].text_offset);
    try t.expect(result[121].text == null);
    std.mem.writeInt(u32, data[hints + 4 ..][0..4], base + hints, .little);
    try t.expectError(error.InvalidS2DetectivePointer, readHints(a, data));
    try t.expectError(error.UnrecognizedS2TabletSources, parse(a, &.{}, &.{}, data));
}

test "all original names, tablet rows and hints are independently addressed" {
    const t = std.testing;
    var owner = std.heap.ArenaAllocator.init(t.allocator);
    defer owner.deinit();
    const a = owner.allocator();
    const path = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_TABLET_DISC") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    var env = std.process.Environ.Map.init(a);
    defer env.deinit();
    const disc = @import("compiler_shared").disc;
    var image = try disc.resolve(.{ .io = t.io, .allocator = a, .environ = &env }, path);
    defer image.close(t.io);
    const entries = try catalog.readCatalog(t.io, a, &image);
    const got = try load(t.io, a, &image, entries);
    try t.expectEqual(@as(usize, 180), got.names.len);
    try t.expectEqual(@as(usize, 108), got.stars.len);
    try t.expectEqual(@as(usize, 122), got.hints.len);
    try t.expectEqual(@as(u8, 117), got.stars[1].cid);
    try t.expectEqual(@as(u8, 49), got.stars[11].cid);
    try t.expectEqual(@as(u8, 12), got.stars[13].cid);
    try t.expectEqual(@as(u8, 50), got.stars[24].cid);
    try t.expectEqual(@as(u8, 73), got.stars[58].cid);
    try t.expectEqualStrings("Tomo", got.names[17]);
    try t.expectEqual(@as(u32, 0x11734), got.hints[48].text_offset);
    try t.expect(got.hints[0].text == null and got.hints[0].text_offset == no_hint);
    var present: usize = 0;
    var linked: usize = 0;
    for (got.hints) |hint| if (hint.text != null) {
        present += 1;
    };
    for (got.stars) |star| if (got.hints[star.cid - 1].text != null) {
        linked += 1;
    };
    try t.expectEqual(@as(usize, 76), present);
    try t.expectEqual(@as(usize, 69), linked);
}
