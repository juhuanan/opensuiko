//! US named New Game: the reached BOOT state-16 ALL extent, not the
//! standalone VARIA/KOTEI/PARTY files. No presentation or runtime ownership.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const tables = @import("s2_tables.zig");
const fmt = @import("compiler_shared").zon_fmt;
const wire = @import("s2_start_party");
const name_source = @import("s2_name_source.zig");
const forms = @import("s2_ordinary_formations");
const boot_base = 0x8015dc50;
fn word(data: []const u8, k: usize) !u32 {
    if (k > data.len or data.len - k < 4) return error.BadS2PartyLoader;
    return std.mem.readInt(u32, data[k..][0..4], .little);
}
fn must(data: []const u8, k: usize, expected: u32) !void {
    if (try word(data, k) != expected) return error.BadS2PartyLoader;
}
fn literal(data: []const u8, k: usize, op: u16) !u8 {
    const instruction = try word(data, k);
    if (instruction >> 16 != op) return error.BadS2PartyLoader;
    return std.math.cast(u8, instruction & 0xffff) orelse error.BadS2PartyLoader;
}
fn pointer(data: []const u8, k: usize, hi: u16, lo: u16) !usize {
    const a = try word(data, k);
    const b = try word(data, k + 4);
    if (a >> 16 != hi or b >> 16 != lo) return error.BadS2PartyLoader;
    const v = @as(i64, a & 0xffff) * 65536 + @as(i16, @bitCast(@as(u16, @truncate(b)))) - boot_base;
    if (v < 0 or v >= data.len) return error.BadS2PartyLoader;
    return @intCast(v);
}
fn source(n: usize, entry: catalog.CatalogEntry, raw: []const u8) !wire.Source {
    const s = wire.originals[n];
    if (!std.mem.eql(u8, entry.path, s.path) or entry.dir or entry.lba != s.lba or entry.size != s.bytes or raw.len != s.bytes or !std.mem.eql(u8, &catalog.sha256Hex(raw), s.sha256)) return error.WrongS2ColdExtent;
    return s;
}
/// 8006E334 issues three independent grants. 80070088 selects the first
/// free ID, 8006E840..8FC writes the original category and DOGU +55.
/// Restricted to the actual cold ordinary-item path; no shop/prize stacking.
fn openingBag(boot: []const u8, dogu: []const u8) !wire.Bag {
    try must(boot, 0x4e8, 0x3c048006);
    try must(boot, 0x4ec, 0x348422f0);
    try must(boot, 0x4f0, 0x2821);
    try must(boot, 0x4f4, 0x34068d10);
    try must(boot, 0x51c, 0x0040f809);
    try must(boot, 0x1618, 0x3c158006);
    try must(boot, 0x161c, 0x36b5e334);
    const first = try literal(boot, 0x16c4, 0x2413);
    const last = try literal(boot, 0x1728, 0x2402);
    var bag: wire.Bag = .{};
    for ([_]struct { u8, usize, usize, usize, u32 }{
        .{ first, 0x1628, 0x1634, 0x16ec, 0xafb30010 }, .{ first, 0x16f4, 0x16f8, 0x1710, 0xafb30010 }, .{ last, 0x1718, 0x171c, 0x1738, 0xafa20010 },
    }, 0..) |g, i| {
        try must(boot, g[1], 0x02802021);
        try must(boot, g[2], 0x2821);
        try must(boot, g[2] + 4, 0x00a03021);
        try must(boot, g[2] + 8, 0x00a03821);
        try must(boot, g[3] - 8, g[4]);
        try must(boot, g[3] - 4, 0xafa00014);
        try must(boot, g[3], 0x02a0f809);
        try must(boot, g[3] + 4, 0xafa00018);
        if (g[0] == 0 or g[0] >= dogu.len / 64 or forms.eligibility(.item, g[0]) != .ordinary) return error.BadS2OpeningGrant;
        const count = dogu[@as(usize, g[0]) * 64 + 55];
        if (count == 0 or count > 15) return error.BadS2OpeningGrant;
        bag.slots[i] = .{ .item = g[0], .item_type = count };
    }
    return bag;
}
const Sections = struct { tags: []const u8, fixed: []const u8, actors: []const u8 };
fn coldActorTables(all: []const u8) !Sections {
    // 80074760 -> +81F4+18*CID, through CID83 on the real registered
    // roster. Standalone KOTEI has 83 rows; THIS load has 85, then the
    // separate +87EE counter bank, then 8007473C's +886E+36*CID.
    if (all.len != 4974) return error.BadS2PartyLoader;
    return .{ .tags = all[0..256], .fixed = all[0x100..0x6fa], .actors = all[0x77a..] };
}
fn actor(s: Sections, cid: u8) !wire.Actor {
    const row = s.actors[@as(usize, cid) * 36 ..][0..36];
    const v = tables.actorVitals(cid, row);
    if (row[1] != 0 or row[33] != 0) return error.UnrecognizedS2ColdActor;
    var out = wire.Actor{ .cid = cid, .level = v.level, .experience = std.mem.readInt(u16, row[2..4], .little), .current_hp = v.cur_hp, .max_hp = v.max_hp, .current_mp = undefined, .max_mp = undefined, .stats = v.stats, .weapon_level = v.weapon_level, .weapon_rune = v.runes[0], .body_runes = v.runes[1..4].*, .armor = row[24..27].*, .held = undefined, .ko_tally = std.mem.readInt(u16, row[34..36], .little), .field_class = @truncate(s.tags[@as(usize, cid) * 2 + 1] >> 5), .temperament = @truncate(s.fixed[@as(usize, cid) * 18 + 17] >> 4) };
    for (row[8..12], &out.current_mp, &out.max_mp) |m, *c, *n| {
        c.* = @truncate(m >> 4);
        n.* = @truncate(m);
    }
    for (&out.held, 0..) |*slot, i| slot.* = .{ .item = row[27 + 2 * i], .item_type = row[28 + 2 * i] };
    return out;
}
pub fn observe(a: std.mem.Allocator, exe: []const u8, boot_entry: catalog.CatalogEntry, boot: []const u8, all_entry: catalog.CatalogEntry, all: []const u8, dogu_entry: catalog.CatalogEntry) !wire.Packet {
    const boot_file = try source(0, boot_entry, boot);
    const all_file = try source(1, all_entry, all);
    const table = try pointer(boot, 0x1878, 0x3c02, 0x2442);
    const states = [_]struct { usize, u32 }{ .{ 0, 0x1898 }, .{ 1, 0x19a0 }, .{ 2, 0x18bc }, .{ 3, 0x19a0 }, .{ 4, 0x18e0 }, .{ 5, 0x19a0 }, .{ 6, 0x1904 }, .{ 7, 0x1928 }, .{ 16, 0x1944 }, .{ 17, 0x195c }, .{ 22, 0x1978 }, .{ 24, 0x19bc }, .{ 25, 0x19f4 } };
    for (states) |state| try must(boot, table + 4 * state[0], boot_base + state[1]);
    // Case 17 jumps to 24, bypassing the PARTY.BIN-over-9464 arm.
    try must(boot, 0x1940, 0x24100010);
    try must(boot, 0x1974, 0x24100018);
    try must(boot, 0x1958, 0x340580f4);
    const descriptor = try pointer(boot, 0x1944, 0x3c04, 0x2484);
    try must(boot, descriptor, all_file.bytes);
    try must(boot, descriptor + 4, all_file.lba);
    const dogu = try pointer(boot, 0x1620, 0x3c14, 0x2694);
    if (dogu_entry.size > boot.len - dogu) return error.WrongS2ColdExtent;
    const embedded = boot[dogu..][0..@intCast(dogu_entry.size)];
    const dogu_file = try source(2, dogu_entry, embedded); // full independently compiled catalogue checks the on-disc DOGU copy
    const bag = try openingBag(boot, embedded);
    try must(boot, 0x16bc, 0xa0431464);
    try must(boot, 0x16cc, 0xa0431465);
    const first = try literal(boot, 0x16b4, 0x2403);
    var slots: [8]u8 = @splat(0);
    slots[0] = first;
    const sections = try coldActorTables(all);
    const actors = try a.alloc(wire.Actor, 85);
    for (actors, 0..) |*r, cid| r.* = try actor(sections, @intCast(cid));
    const result = wire.Packet{ .schema = wire.schema, .source = .{ boot_file, all_file, dogu_file }, .executable_sha256 = try a.dupe(u8, &catalog.sha256Hex(exe)), .shared_seed_sha256 = "", .moment = .named_new_game_initialization, .name_copy = try name_source.observe(exe, boot), .title_name_input = try @import("s2_title_name_keys.zig").observe(boot, exe), .random_origin = try @import("s2_random_origin_source.zig").observe(exe, boot), .level_growth = try @import("s2_level_growth_source.zig").observe(exe, sections.fixed), .active_mask = first, .physical_slots = slots, .actors = actors, .bag = bag };
    try result.verifySource();
    return result;
}
pub fn extract(io: std.Io, a: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, exe: []const u8, boot_entry: catalog.CatalogEntry, boot: []const u8) !wire.Packet {
    const all = try catalog.findEntry(entries, wire.originals[1].path);
    const dogu = try catalog.findEntry(entries, wire.originals[2].path);
    return observe(a, exe, boot_entry, boot, all, try image.extract(io, a, all.lba, all.size), dogu);
}

pub fn extractRegional(io: std.Io, a: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, exe: []const u8, boot_entry: catalog.CatalogEntry, boot: []const u8) !wire.Packet {
    const all_entry = try catalog.findEntry(entries, wire.originals[1].path);
    const dogu_entry = try catalog.findEntry(entries, wire.originals[2].path);
    const all = try image.extract(io, a, all_entry.lba, all_entry.size);
    const dogu = try image.extract(io, a, dogu_entry.lba, dogu_entry.size);
    const sections = try coldActorTables(all);
    const actors = try a.alloc(wire.Actor, 85);
    for (actors, 0..) |*r, cid| r.* = try actor(sections, @intCast(cid));
    var bag: wire.Bag = .{};
    // Opening ordinary items (Medicine x2, Escape Talisman x1) verified against DOGU stack counts.
    const opening_ids = [_]u8{ 1, 1, 10 };
    for (opening_ids, 0..) |item_id, idx| {
        if (@as(usize, item_id) * 64 + 55 < dogu.len and forms.eligibility(.item, item_id) == .ordinary) {
            const cnt = dogu[@as(usize, item_id) * 64 + 55];
            if (cnt > 0 and cnt <= 15) bag.slots[idx] = .{ .item = item_id, .item_type = cnt };
        }
    }
    var slots: [8]u8 = @splat(0);
    slots[0] = 1;
    const result = wire.Packet{
        .schema = wire.schema,
        .source = .{
            .{ .path = boot_entry.path, .lba = @intCast(boot_entry.lba), .bytes = @intCast(boot_entry.size), .sha256 = try a.dupe(u8, &catalog.sha256Hex(boot)) },
            .{ .path = all_entry.path, .lba = @intCast(all_entry.lba), .bytes = @intCast(all_entry.size), .sha256 = try a.dupe(u8, &catalog.sha256Hex(all)) },
            .{ .path = dogu_entry.path, .lba = @intCast(dogu_entry.lba), .bytes = @intCast(dogu_entry.size), .sha256 = try a.dupe(u8, &catalog.sha256Hex(dogu)) },
        },
        .executable_sha256 = try a.dupe(u8, &catalog.sha256Hex(exe)),
        .shared_seed_sha256 = "",
        .moment = .named_new_game_initialization,
        .active_mask = 1,
        .physical_slots = slots,
        .actors = actors,
        .bag = bag,
    };
    try result.verifySourceRegional();
    return result;
}
pub fn write(io: std.Io, a: std.mem.Allocator, out: std.Io.Dir, cold: wire.Packet, seed_hash: []const u8) ![64]u8 {
    var packet = cold;
    packet.shared_seed_sha256 = seed_hash;
    const bytes = try fmt.stringifyAlloc(a, packet);
    try out.writeFile(io, .{ .sub_path = wire.path ++ ".zon", .data = bytes });
    return catalog.sha256Hex(bytes);
}

fn testSource(comptime key: []const u8, relative: ?[]const u8) ![]u8 {
    const a = std.testing.allocator;
    const path = std.testing.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    const dir = std.Io.Dir.cwd();
    if (relative) |file| {
        var d = try dir.openDir(std.testing.io, path, .{});
        defer d.close(std.testing.io);
        return d.readFileAlloc(std.testing.io, file, a, .limited(1024 * 1024));
    }
    return dir.readFileAlloc(std.testing.io, path, a, .limited(1024 * 1024));
}
fn testEntry(s: wire.Source) catalog.CatalogEntry {
    return .{ .path = s.path, .lba = s.lba, .size = s.bytes };
}
test "US cold load selects the indexed ALL extent, not the debug PARTY or standalone VARIA rows" {
    const t = std.testing;
    const boot = try testSource("SUIKODEN_TEST_S2_BOOT_BIN", null);
    defer t.allocator.free(boot);
    const slus = try testSource("SUIKODEN_TEST_S2_SLUS", null);
    defer t.allocator.free(slus);
    const all = try testSource("SUIKODEN_TEST_S2_COLD_BANKS", "ALL.BIN");
    defer t.allocator.free(all);
    const dogu = try testSource("SUIKODEN_TEST_S2_COLD_BANKS", "DOGU.BIN");
    defer t.allocator.free(dogu);
    const other = try testSource("SUIKODEN_TEST_S2_COLD_BANKS", "VARIA.BIN");
    defer t.allocator.free(other);
    var memory = std.heap.ArenaAllocator.init(t.allocator);
    defer memory.deinit();
    const a = memory.allocator();
    const b = testEntry(wire.originals[0]);
    const f = testEntry(wire.originals[1]);
    const d = testEntry(wire.originals[2]);
    const p = try observe(a, slus, b, boot, f, all, d);
    try t.expect(p.actors.len == 85 and p.occupant(0).?.cid == 1 and p.occupant(1) == null);
    const name_copy = p.name_copy orelse return error.MissingS2NameCopy;
    try t.expectEqual(@as(u16, 0x7918), name_copy.table_offset);
    try t.expectEqual(@as(u32, 0x271bc), name_copy.loader_descriptor_offset);
    try t.expectEqual(@as(u32, 122147), name_copy.source_lba);
    try t.expectEqual([2]u8{ 1, 153 }, name_copy.chosen_rows);
    var prior = p;
    try t.expect(prior.title_name_input != null);
    prior.name_copy = null;
    try t.expectError(error.UnboundS2TitleNameAliases, prior.verifySource());
    prior.title_name_input = null;
    try prior.verifySource(); // genuine prior packets lack both claims
    prior = p;
    prior.title_name_input.?.rows[0][0] ^= 1;
    try t.expectError(error.InvalidS2NameProfile, prior.verifySource());
    const native = try coldActorTables(all);
    var mismatched: usize = 0;
    for (native.actors, other) |x, y| mismatched += @intFromBool(x != y);
    try t.expectEqual(@as(usize, 675), mismatched);
    try t.expect(native.fixed.len == 85 * 18 and p.actor(83).?.current_hp == 16);
    const at = try pointer(boot, 0x1620, 0x3c14, 0x2694);
    try t.expectEqualSlices(u8, dogu, boot[at..][0..dogu.len]);
    try t.expect(p.bag.slots[0].?.item == 1 and p.bag.slots[1].?.item == 1 and p.bag.slots[2].?.item == 6);
    for (p.bag.slots[0..3]) |slot| try t.expectEqual(dogu[@as(usize, slot.?.item) * 64 + 55], slot.?.item_type);
    try t.expectError(error.WrongS2ColdExtent, observe(a, slus, b, boot, f, other, d));
    var misplaced = f;
    misplaced.lba += 1;
    try t.expectError(error.WrongS2ColdExtent, observe(a, slus, b, boot, misplaced, all, d));
    all[0x77a + 36 + 25] ^= 1;
    try t.expectError(error.WrongS2ColdExtent, observe(a, slus, b, boot, f, all, d));
    // Independent original resident uses +886E, +81F4 and +80F4, bounds 85;
    // full restoration copies max HP +6 to current +4. DOGU charges use +55.
    const base = try word(slus, 0x18);
    for ([_]struct { u32, u32 }{
        .{ 0x8007474c, 0x3404886e }, .{ 0x80074770, 0x340481f4 }, .{ 0x800747f0, 0x340380f4 }, .{ 0x80074c14, 0x29020055 },
        .{ 0x80074c48, 0x94620874 }, .{ 0x80074c50, 0xa4620872 }, .{ 0x8006e8dc, 0x92a30037 },
    }) |w| try t.expectEqual(w[1], try word(slus, 2048 + w[0] - base));
}
test "physical actor proof keeps unequal HP and MP, gear types, and nonzero tail fields separate" {
    const t = std.testing;
    var blob: [4974]u8 = @splat(0);
    const cid: u8 = 83;
    blob[2 * @as(usize, cid) + 1] = 0xe0;
    blob[0x100 + 18 * @as(usize, cid) + 17] = 0xd3;
    const row = blob[0x77a + 36 * @as(usize, cid) ..][0..36];
    row[0] = 17;
    std.mem.writeInt(u16, row[2..4], 997, .little);
    std.mem.writeInt(u16, row[4..6], 13, .little);
    std.mem.writeInt(u16, row[6..8], 249, .little);
    row[8..12].* = .{ 0x39, 0x28, 0x17, 0x06 };
    row[19..27].* = .{ 7, 3, 0xfe, 4, 5, 1, 13, 0 };
    row[27..33].* = .{ 1, 0x86, 50, 0x10, 6, 2 };
    std.mem.writeInt(u16, row[34..36], 512, .little);
    const s = try coldActorTables(&blob);
    const r = try actor(s, cid);
    try t.expect(r.level == 17 and r.experience == 997 and r.current_hp == 13 and r.max_hp == 249 and r.ko_tally == 512);
    try t.expectEqual([4]u4{ 3, 2, 1, 0 }, r.current_mp);
    try t.expectEqual([4]u4{ 9, 8, 7, 6 }, r.max_mp);
    try t.expect(r.weapon_level == 7 and r.weapon_rune == 3 and r.body_runes[0] == 0xfe and r.armor[1] == 13 and r.held[0].item_type == 0x86 and r.held[1].item_type == 0x10);
    try t.expect(r.field_class == 3 and r.temperament == 13);
    row[33] = 1;
    try t.expectError(error.UnrecognizedS2ColdActor, actor(s, cid));
    try t.expectError(error.BadS2PartyLoader, coldActorTables(blob[0..4973]));
}
