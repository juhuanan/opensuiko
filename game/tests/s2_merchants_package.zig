//! Real production-campaign packets, not fixture-authored merchant placements.
const std = @import("std");
const content = @import("journey_content");
const native = @import("s2_merchants");
const a = std.testing.allocator;
const io = std.testing.io;
fn input(key: []const u8) !std.Io.Dir {
    const path = std.testing.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    return std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true });
}
fn load(dir: std.Io.Dir) !content.Bundle {
    var d: content.Diagnostic = .{};
    return content.Bundle.loadNative(a, io, dir, &d) catch |err| {
        std.debug.print("{s}: {s}\n", .{ d.path, @errorName(err) });
        return err;
    };
}
fn site(p: *const native.Packet, area: []const u8, scene: u8, event: u16, pc: u32) !*const native.Site {
    return (p.findArea(area) orelse return error.MissingRetailArea).find(scene, event, pc) orelse error.MissingRetailSite;
}
fn row(p: *const native.Packet, area: []const u8, scene: u8, event: u16, pc: u32) !*const native.Resource {
    const s = try site(p, area, scene, event, pc);
    return p.findArea(area).?.record(s) orelse error.MissingRetailService;
}
fn checkWitness(p: *const native.Packet, pkg: *const content.Bundle) !void {
    const inn = try row(p, "VA03", 1, 58, 0);
    const other = try site(p, "VA03", 1, 59, 0); // distinct event with the same inn resource
    try std.testing.expect(other != try site(p, "VA03", 1, 58, 0) and p.findArea("VA03").?.record(other) == inn);
    try std.testing.expect(inn.program == 16 and inn.row_offset == 36848 and inn.potch_per_member.? == 100 and inn.shelf == null);
    const free = try row(p, "VB14", 2, 0, 0);
    try std.testing.expect(free.potch_per_member.? == 0 and free.program == 15);
    const r = try row(p, "VA03", 1, 63, 0);
    try std.testing.expect(r.program == 8 and r.row_offset == 37108 and r.index == 10 and r.potch_per_member == null);
    const shelf = r.shelf orelse return error.MissingRetailShelf;
    try std.testing.expect(shelf.primary_offset.? == 37096 and shelf.secondary_count_byte == 2);
    const cats = pkg.s2_item_catalogue.?;
    const prices = [_]u32{ 100, 200, 500, 300, 1000 };
    try std.testing.expectEqual(prices.len, shelf.primary.len);
    for (shelf.primary, prices) |k, price| try std.testing.expectEqual(price, cats.named(k.category, k.index).?.base_potch);
    const rune = try row(p, "VB21", 1, 0, 0);
    try std.testing.expect(rune.program == 14 and rune.shelf.?.secondary_count_byte == 0);
    try std.testing.expectEqualSlices(native.Key, &.{ .{ .category = 2, .index = 1 }, .{ .category = 2, .index = 3 }, .{ .category = 2, .index = 5 } }, rune.shelf.?.primary);
    const absent = try site(p, "VH14", 1, 27, 11);
    try std.testing.expect(absent.hold == .no_area_registration and absent.room_id == null and absent.resource == null);
    const hq = try site(p, "VK02", 1, 7, 3);
    try std.testing.expect(hq.hold == .unsupported_module and hq.room_id != null and hq.resource == null);
    const trad = try site(p, "VF01", 4, 6, 0);
    try std.testing.expectEqualStrings("vf01_room_4", trad.room_id.?); // NOT its two-scene-shared graphics key
    const br = p.findArea("VF01").?.record(trad).?;
    try std.testing.expect(br.program == 32 and br.shelf == null and br.potch_per_member == null);
    try std.testing.expectEqualStrings("CDROM/130_SHOP/KOUEKI2.BIN", p.findProgram(br.program).?.file);
    const copy = other.*;
    try std.testing.expect(p.findArea("VA03").?.record(&copy) == null);
}
test "native merchant packet reads original distinct logical callers and ordered prices, no activated services" {
    var dir = try input("SUIKODEN_TEST_S2_MERCHANTS");
    defer dir.close(io);
    var pkg = try load(dir);
    defer pkg.deinit();
    const p = pkg.s2_merchants orelse return error.NoNativeMerchants;
    try std.testing.expect(pkg.s2_retail_start_origin and pkg.shared_item_catalogue == null and pkg.s2_item_catalogue != null);
    try std.testing.expect(pkg.package.roomIndex(pkg.items.room) == null and pkg.package.roomIndex(pkg.inn.room) == null);
    try checkWitness(p, &pkg);
    const bytes = try dir.readFileAlloc(io, "services/s2_merchants.zon", a, .limited(native.max_bytes + 1));
    defer a.free(bytes);
    const encoded = try p.encode(a);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, bytes, encoded);
}
test "whole native merchant packet accounts for every scoped source A60, including withheld calls" {
    var dir = try input("SUIKODEN_TEST_S2_MERCHANTS_ALL");
    defer dir.close(io);
    var pkg = try load(dir);
    defer pkg.deinit();
    const p = pkg.s2_merchants.?;
    try checkWitness(p, &pkg);
    try std.testing.expectEqualStrings("all", p.scope);
    try std.testing.expectEqual(native.Counts{ .overlays = 244, .source_calls = 382, .event_packet_calls = 346, .source_only_calls = 36, .bound_calls = 297, .unregistered_calls = 36, .unsupported_calls = 49, .physical_resources = 121, .primary_shelves = 62, .inn_rates = 31 }, p.coverage);
    var family: [33]u16 = @splat(0);
    var zero: usize = 0;
    var lines: usize = 0;
    var keys: [7]std.StaticBitSet(256) = @splat(.empty);
    for (p.areas) |area| for (area.sites) |*s| {
        const r = area.record(s) orelse continue;
        family[r.program] += 1;
        if (r.potch_per_member) |fee| zero += @intFromBool(fee == 0);
        if (r.shelf) |sh| {
            lines += sh.primary.len;
            for (sh.primary) |k| keys[k.category].set(k.index);
        }
    };
    var count: usize = 0;
    for (keys) |k| count += k.count();
    try std.testing.expectEqual(@as(usize, 22), zero);
    try std.testing.expectEqual(@as(usize, 677), lines);
    try std.testing.expectEqual(@as(usize, 93), count);
    for (p.programs, [_]u16{ 48, 48, 5, 10, 23, 11, 25, 12, 41, 46, 22, 6 }) |module, n| try std.testing.expectEqual(n, family[module.selector]);
    // Header contains another literal 0x60 at pc20, not another instruction.
    const vh = p.findArea("VH11").?;
    try std.testing.expect(vh.find(0, 76, 14) != null and vh.find(0, 76, 20) == null);
}
test "actual S1, prior native catalogue and selected preview do not claim scoped native services" {
    inline for (.{ .{ "SUIKODEN_TEST_S1_ITEM_CAMPAIGN", false, false }, .{ "SUIKODEN_TEST_S2_MERCHANT_LEGACY", true, true }, .{ "SUIKODEN_TEST_S2_ITEM_PREVIEW", true, false } }) |c| {
        var d = try input(c[0]);
        defer d.close(io);
        var b = try load(d);
        defer b.deinit();
        try std.testing.expect(b.s2_merchants == null and b.data.isSuikoden2() == c[1] and (b.s2_item_catalogue != null) == c[2]);
        if (!c[1]) try std.testing.expect(b.shared_item_catalogue != null and b.shared_item_catalogue.?.items.len > 0);
    }
}
fn reject(dir: std.Io.Dir, cause: anyerror, path: []const u8) !void {
    var d: content.Diagnostic = .{};
    if (content.Bundle.loadNative(a, io, dir, &d)) |b| {
        var bad = b;
        defer bad.deinit();
        return error.AcceptedInvalidMerchant;
    } else |got| {
        try std.testing.expectEqual(cause, got);
        try std.testing.expectEqualStrings(path, d.path);
    }
}
fn hash(bytes: []const u8) [64]u8 {
    var raw: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &raw, .{});
    return std.fmt.bytesToHex(raw, .lower);
}
test "merchant claim requires true items and matching event source; restamping plausible rates cannot authenticate them" {
    var original = try input("SUIKODEN_TEST_S2_MERCHANTS");
    defer original.close(io);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var root = original.iterate();
    while (try root.next(io)) |e| {
        if (std.mem.eql(u8, e.name, "s2_provenance.zon") or std.mem.eql(u8, e.name, "services") or std.mem.eql(u8, e.name, "s2_scene_sources.zon")) continue;
        const p = try original.realPathFileAlloc(io, e.name, a);
        defer a.free(p);
        try tmp.dir.symLink(io, p, e.name, .{ .is_directory = e.kind == .directory });
    }
    const evidence = try original.readFileAlloc(io, "s2_scene_sources.zon", a, .limited(native.scene_max + 1));
    defer a.free(evidence);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_scene_sources.zon", .data = evidence });
    var services = try tmp.dir.createDirPathOpen(io, "services", .{});
    defer services.close(io);
    var real = try original.openDir(io, "services", .{ .iterate = true });
    defer real.close(io);
    var fs = real.iterate();
    while (try fs.next(io)) |e| {
        if (std.mem.eql(u8, e.name, "s2_merchants.zon")) continue;
        const p = try real.realPathFileAlloc(io, e.name, a);
        defer a.free(p);
        try services.symLink(io, p, e.name, .{});
    }
    const prov = try original.readFileAlloc(io, "s2_provenance.zon", a, .limited(32768));
    defer a.free(prov);
    const bytes = try real.readFileAlloc(io, "s2_merchants.zon", a, .limited(native.max_bytes + 1));
    defer a.free(bytes);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = prov });
    try reject(tmp.dir, error.FileNotFound, "services/s2_merchants.zon");
    const altered = try std.mem.replaceOwned(u8, a, bytes, ".potch_per_member = 100,", ".potch_per_member = 101,");
    defer a.free(altered);
    try std.testing.expect(!std.mem.eql(u8, bytes, altered));
    try services.writeFile(io, .{ .sub_path = "s2_merchants.zon", .data = altered });
    try reject(tmp.dir, error.S2MerchantPackageMismatch, "services/s2_merchants.zon");
    const resigned = try std.mem.replaceOwned(u8, a, prov, &hash(bytes), &hash(altered));
    defer a.free(resigned);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = resigned });
    try reject(tmp.dir, error.S2MerchantSourceMismatch, "services/s2_merchants.zon");
    const abbreviated = try std.mem.replaceOwned(u8, a, prov, &hash(bytes), "12");
    defer a.free(abbreviated);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = abbreviated });
    try reject(tmp.dir, error.InvalidS2MerchantHash, "s2_provenance.zon");
    const missing_items = try std.mem.replaceOwned(u8, a, prov, "item_catalogue_sha256", "unclaimed_items");
    defer a.free(missing_items);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = missing_items });
    try reject(tmp.dir, error.S2MerchantsRequireNativeItems, "s2_provenance.zon");
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = prov });
    try services.writeFile(io, .{ .sub_path = "s2_merchants.zon", .data = bytes });
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_scene_sources.zon", .data = ".{}\n" });
    try reject(tmp.dir, error.S2MerchantFieldMismatch, "services/s2_merchants.zon");
    // Remove only the merchant claim below. Other readers still need the source ledger.
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_scene_sources.zon", .data = evidence });
    const no_claim = try std.mem.replaceOwned(u8, a, prov, "merchant_calls_sha256", "unclaimed_merchants");
    defer a.free(no_claim);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = no_claim });
    var ok = try load(tmp.dir);
    defer ok.deinit();
    try std.testing.expect(ok.s2_merchants == null and ok.s2_item_catalogue != null);
}
