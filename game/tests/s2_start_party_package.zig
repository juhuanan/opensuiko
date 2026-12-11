//! Normal compiler package -> existing Bundle/Boot, not an original save or
//! a gameplay replay. No state is written back by the native catalogue.
const std = @import("std");
const wire = @import("s2_start_party");
const content = @import("journey_content");
const host = @import("journey_boot");
const t = std.testing;
const a = t.allocator;
const io = t.io;
fn env(key: []const u8) ![]u8 {
    return t.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => error.SkipZigTest,
        else => err,
    };
}
fn open(key: []const u8) !std.Io.Dir {
    const p = try env(key);
    defer a.free(p);
    return std.Io.Dir.cwd().openDir(io, p, .{ .iterate = true });
}
fn load(dir: std.Io.Dir) !content.Bundle {
    var d: content.Diagnostic = .{};
    return content.Bundle.loadNative(a, io, dir, &d) catch |err| {
        std.debug.print("cold party {s}: {s}\n", .{ d.path, @errorName(err) });
        return err;
    };
}
test "S2 cold package: whole original cold roster, typed held keys and actual three ordered grants are distinct from party membership" {
    var d = try open("SUIKODEN_TEST_S2_COLD_WHOLE");
    defer d.close(io);
    var b = try load(d);
    defer b.deinit();
    const p = b.s2_initial_party orelse return error.ExpectedNativeInitialParty;
    const cat = b.s2_item_catalogue.?;
    const ids = b.s2_roster.?;
    try t.expect(p.actors.len == 85 and p.actor(0) == null and p.actor(84) == null);
    try t.expectEqual(@as(u8, 1), p.active_mask);
    try t.expectEqual(@as(u8, 1), p.occupant(0).?.cid);
    for (1..8) |slot| try t.expect(p.occupant(@intCast(slot)) == null);
    var weapons: usize = 0;
    var body: usize = 0;
    var worn: usize = 0;
    var held: usize = 0;
    for (p.actors[1..84]) |r| {
        try t.expect(r.level == 1 and ids.bank(.active, r.cid) != null);
        weapons += @intFromBool(r.weapon_rune != 0);
        for (r.body_runes) |v| body += @intFromBool(v != 0);
        for (r.armor) |v| worn += @intFromBool(v != 0);
        for (r.held) |v| held += @intFromBool(v.item != 0);
    }
    try t.expect(weapons == 15 and body == 56 and worn == 140 and held == 194);
    const hero = p.actor(1).?;
    const jowy = p.actor(80).?;
    try t.expectEqual([3]u8{ 1, 13, 0 }, hero.armor);
    try t.expectEqual([3]u8{ 0, 14, 0 }, jowy.armor);
    try t.expectEqual(@as(u16, 24), hero.current_hp);
    try t.expectEqual(@as(u16, 20), jowy.current_hp);
    try t.expectEqualStrings("Robe", cat.named(1, hero.armor[1]).?.name.?);
    try t.expectEqualStrings("Tunic", cat.named(1, jowy.armor[1]).?.name.?);
    try t.expectEqual([3]u8{ 0, 0, 0 }, hero.body_runes);
    try t.expect(wire.Packet.bodyRune(cat, 0) == null and wire.Packet.bodyRune(cat, 0x80 | 13) == null);
    try t.expectEqualStrings("Gloves", wire.Packet.heldItem(cat, hero.held[1]).?.name.?);
    try t.expectEqualStrings("Boots", wire.Packet.heldItem(cat, hero.held[2]).?.name.?);
    const grants = [3]wire.Held{ .{ .item = 1, .item_type = 6 }, .{ .item = 1, .item_type = 6 }, .{ .item = 6, .item_type = 2 } };
    for (grants, 0..) |g, i| try t.expectEqual(g, p.bag.slots[i].?);
    for (p.bag.slots[3..]) |slot| try t.expect(slot == null);
    try t.expectEqual(grants[2], jowy.held[1]);
    try t.expectEqualStrings("Medicine", wire.Packet.heldItem(cat, grants[0]).?.name.?);
    try t.expectEqualStrings("[scroll] Flaming Arrows", wire.Packet.heldItem(cat, grants[2]).?.name.?);
    // Registered name dictionary may repeat or name the player generically.
    try t.expectEqualStrings("Suikoden", ids.nameRow(1).?);
    try t.expectEqualStrings("Jowy", ids.nameRow(80).?);
    try t.expect(p.actor(83).?.temperament == 1 and p.actor(83).?.current_hp == 16 and p.actor(83).?.body_runes[2] == 45);
}
test "S2 cold package: normal scoped Boot initializes existing shared Riou but does not invent S1 inventory, growth or a second actor" {
    const path = try env("SUIKODEN_TEST_S2_COLD");
    defer a.free(path);
    const pz = try a.dupeSentinel(u8, path, 0);
    defer a.free(pz);
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var envmap = std.process.Environ.Map.init(a);
    defer envmap.deinit();
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const user = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(user);
    try envmap.put("SUIKODEN_USER_DATA", user);
    const init: std.process.Init = .{ .minimal = .{ .environ = t.environ, .args = std.mem.zeroes(std.process.Args) }, .arena = &arena, .gpa = a, .io = io, .environ_map = &envmap, .preopens = .empty };
    var diagnostic: content.Diagnostic = .{};
    var boot = try host.load(init, &.{ "suikoden-journey", pz }, false, &diagnostic);
    defer boot.deinit();
    const native = boot.bundle.s2_initial_party orelse return error.ExpectedNativeInitialParty;
    const seed = boot.seed.?.value;
    try native.checkProjection(seed);
    const s = &boot.state;
    s.bind();
    const party = &s.combat.progress.party;
    try t.expect(s.combat.partyCount() == 1 and s.combat.progress.money == 200 and s.field_state.x == 392 and s.field_state.y == 304);
    const live = party.at(0);
    const actor = native.occupant(0).?;
    try t.expect(live.hp == actor.current_hp and live.max_hp == actor.max_hp and s.combat.characterAt(0).level == actor.level);
    try t.expectEqualStrings("Riou", live.name);
    for (live.inventory.slots) |item| try t.expect(item == null);
    try t.expect(native.actor(80) != null and native.occupant(1) == null);
    try t.expect(seed.hero.equipped.body == null and native.actor(1).?.armor[1] == 13);
    var changed = seed;
    changed.hero.base_stats.defense += 1;
    try t.expectError(error.S2SharedHeroMismatch, native.checkProjection(changed));
}
fn verifyUnclaimed(key: []const u8, retail: bool) !void {
    var d = try open(key);
    defer d.close(io);
    var b = try load(d);
    defer b.deinit();
    try t.expect(b.s2_initial_party == null and b.s2_retail_start_origin == retail);
    const seed = try host.loadSeedForJourney(a, io, d, b.package, b.data);
    defer seed.deinit();
    try t.expect(seed.value.hero.member.hp > 0);
}
test "S2 cold package: unclaimed retail and selected-area preview keep their existing seeds" {
    try verifyUnclaimed("SUIKODEN_TEST_S2_COLD_OLD", true);
    try verifyUnclaimed("SUIKODEN_TEST_S2_ITEM_PREVIEW", false);
}
test "S1 cold compatibility: genuine S1 package and its executable keep their own seed contract" {
    try verifyUnclaimed("SUIKODEN_TEST_S1_ITEM_CAMPAIGN", false);
}
fn reject(dir: std.Io.Dir, expected: anyerror, source: []const u8) !void {
    var diag: content.Diagnostic = .{};
    if (content.Bundle.loadNative(a, io, dir, &diag)) |loaded| {
        var b = loaded;
        defer b.deinit();
        return error.AcceptedInvalidColdParty;
    } else |err| {
        try t.expectEqual(expected, err);
        try t.expectEqualStrings(source, diag.path);
    }
}
fn digest(bytes: []const u8) [64]u8 {
    var h: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &h, .{});
    return std.fmt.bytesToHex(h, .lower);
}
test "S2 cold package: missing and locally restamped cold records or acquired stacks fail at the true source boundary" {
    var src = try open("SUIKODEN_TEST_S2_COLD");
    defer src.close(io);
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const name = wire.path ++ ".zon";
    const prov = "s2_provenance.zon";
    var it = src.iterate();
    while (try it.next(io)) |e| {
        if (std.mem.eql(u8, e.name, name) or std.mem.eql(u8, e.name, prov)) continue;
        const path = try src.realPathFileAlloc(io, e.name, a);
        defer a.free(path);
        try tmp.dir.symLink(io, path, e.name, .{ .is_directory = e.kind == .directory });
    }
    const stamp = try src.readFileAlloc(io, prov, a, .limited(32768));
    defer a.free(stamp);
    const raw = try src.readFileAlloc(io, name, a, .limited(wire.max_bytes));
    defer a.free(raw);
    try tmp.dir.writeFile(io, .{ .sub_path = prov, .data = stamp });
    try reject(tmp.dir, error.FileNotFound, name);
    // A new retail claim cannot opt out of the two catalogues it refers to.
    inline for (.{ "item_catalogue_sha256", "roster_sources_sha256" }) |field| {
        const missing = try std.mem.replaceOwned(u8, a, stamp, "." ++ field ++ " =", ".unclaimed_catalogue =");
        defer a.free(missing);
        try t.expect(!std.mem.eql(u8, stamp, missing));
        try tmp.dir.writeFile(io, .{ .sub_path = prov, .data = missing });
        try reject(tmp.dir, error.S2InitialPartyMissingCatalogues, prov);
    }
    // New compiler data is conditional; old packages remain loadable. A
    // locally edited rules identity plus a restamped outer hash cannot acquire authority.
    if (std.mem.indexOf(u8, raw, ".level_growth =") != null) {
        const changed = try std.mem.replaceOwned(u8, a, raw, "suikoden2-level-growth/1", "suikoden2-level-growth/2");
        defer a.free(changed);
        try t.expect(!std.mem.eql(u8, raw, changed));
        try tmp.dir.writeFile(io, .{ .sub_path = name, .data = changed });
        const replaced = try std.mem.replaceOwned(u8, a, stamp, &digest(raw), &digest(changed));
        defer a.free(replaced);
        try tmp.dir.writeFile(io, .{ .sub_path = prov, .data = replaced });
        try reject(tmp.dir, error.InvalidS2LevelGrowthSource, name);
        // A valid legacy party packet cannot be paired with new certified
        // PCs. Both artifacts absent is handled by the compatibility case.
        const start = std.mem.indexOf(u8, raw, "    .level_growth = .{") orelse return error.MissingLevelFloor;
        const end = std.mem.indexOfPos(u8, raw, start, "    .active_mask =") orelse return error.MissingLevelFloor;
        const removed = try std.mem.concat(a, u8, &.{ raw[0..start], raw[end..] });
        defer a.free(removed);
        try tmp.dir.writeFile(io, .{ .sub_path = name, .data = removed });
        const legacy = try std.mem.replaceOwned(u8, a, stamp, &digest(raw), &digest(removed));
        defer a.free(legacy);
        try tmp.dir.writeFile(io, .{ .sub_path = prov, .data = legacy });
        try reject(tmp.dir, error.S2LevelGrowthSourceMismatch, "s2_events.zon");
    }
    inline for (.{
        .{ ".current_hp = 24", ".current_hp = 23", error.S2ColdActorMismatch },
        .{ ".active_mask = 1", ".active_mask = 3", error.InvalidS2ColdSlots },
        .{ ".lba = 122103", ".lba = 122154", error.S2InitialPartySourceMismatch },
    }) |bad| {
        const altered = try std.mem.replaceOwned(u8, a, raw, bad[0], bad[1]);
        defer a.free(altered);
        try t.expect(!std.mem.eql(u8, raw, altered));
        try tmp.dir.writeFile(io, .{ .sub_path = name, .data = altered });
        const fake = try std.mem.replaceOwned(u8, a, stamp, &digest(raw), &digest(altered));
        defer a.free(fake);
        try tmp.dir.writeFile(io, .{ .sub_path = prov, .data = fake });
        try reject(tmp.dir, bad[2], name);
    }
    // Only the bag is changed; held consumables with the same ID stay native.
    const at = std.mem.indexOf(u8, raw, ".bag = ") orelse return error.MissingOriginalBag;
    const key = ".item_type = 6";
    const k = at + (std.mem.indexOf(u8, raw[at..], key) orelse return error.MissingOriginalBag);
    const changed = try a.dupe(u8, raw);
    defer a.free(changed);
    changed[k + key.len - 1] = '5';
    try tmp.dir.writeFile(io, .{ .sub_path = name, .data = changed });
    try tmp.dir.writeFile(io, .{ .sub_path = prov, .data = stamp });
    try reject(tmp.dir, error.InvalidS2InitialPartyHash, name);
    const fake = try std.mem.replaceOwned(u8, a, stamp, &digest(raw), &digest(changed));
    defer a.free(fake);
    try tmp.dir.writeFile(io, .{ .sub_path = prov, .data = fake });
    try reject(tmp.dir, error.S2ColdBagMismatch, name);
}
