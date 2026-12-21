//! Source-only reader and reducer for regular, file-backed S2 formations.
//! Unqualified enemies and alternatives remain held; no authored weight is
//! dropped, no scene script is executed and no runtime outcome is assumed.
const std = @import("std");
const source = @import("s2_battle_encounters.zig");
const text = @import("s2_text.zig");
pub const Enemy = struct {
    offset: usize,
    name: []const u8,
    actor_scripts_offset: usize,
    ai_override: ?u32,
    targeting: source.Targeting,
    moves: [4]?source.Move,
    defeat: source.Defeat,
    neutral_resistance: u8,
    standard_attack_resistance: u8,
    combat_flags: u16,
    sprite_offset: usize,
    level: u8,
    max_hp: u16,
    stats: [7]u16,
};
pub const Slot = struct { local_id: u8, enemy_offset: usize, position: [3]i32 };
pub const Variant = struct {
    index: u8,
    fault: ?[]const u8 = null,
    offset: ?usize = null,
    /// Older and rejected rows leave this unknown; null does not mean a
    /// defeat returns to the field (or that it must abandon the field).
    native_flags: ?u32 = null,
    /// Absent in older variants: do not reconstruct enemy count or preload
    /// order from the spawned slot list (some resources never spawn).
    native_setup: ?source.Setup = null,
    slots: [6]?Slot = @splat(null),
};
pub const Encounter = struct {
    id: []const u8,
    selector: u8,
    source_offset: ?usize = null,
    fault: ?[]const u8 = null,
    variants: []const Variant = &.{},
};
pub const Provenance = struct {
    kind: enum { field, world },
    disc_path: []const u8,
    load_base: u32,
    loader_registered: bool,
};

pub const Area = struct {
    source: ?Provenance = null,
    id: []const u8,
    region: u8,
    area: u8,
    status: enum { absent, unsupported, decoded } = .absent,
    fault: ?[]const u8 = null,
    enemies: []const Enemy = &.{},
    encounters: []const Encounter = &.{},
};

pub fn decode(arena: std.mem.Allocator, region: u8, area: u8, id: []const u8, data: []const u8, base: u32) !Area {
    return decodeWithEncoding(arena, region, area, id, data, base, .english);
}

pub fn decodeWithEncoding(arena: std.mem.Allocator, region: u8, area: u8, id: []const u8, data: []const u8, base: u32, encoding: text.Encoding) !Area {
    var result: Area = .{ .region = region, .area = area, .id = try arena.dupe(u8, id) };
    const bank = (source.Bank.open(data, base) catch |err| {
        result.status = .unsupported;
        result.fault = @errorName(err);
        return result;
    }) orelse return result;
    var enemies: std.ArrayList(Enemy) = .empty;
    var seen: std.AutoHashMapUnmanaged(usize, void) = .empty;
    defer seen.deinit(arena);
    const encounters = try arena.alloc(Encounter, bank.count);
    for (encounters, 1..) |*out, raw| {
        const selector: u8 = @intCast(raw);
        out.* = .{ .id = try std.fmt.allocPrint(arena, "s2_enc_{d}_{d}_{d}", .{ region, area, selector }), .selector = selector };
        const enc = bank.encounter(selector) catch |err| {
            out.fault = @errorName(err);
            continue;
        };
        out.source_offset = enc.record_offset;
        const variants = try arena.alloc(Variant, enc.variant_count);
        for (variants, 1..) |*v, vi| {
            v.* = .{ .index = @intCast(vi) };
            const form = enc.formation(v.index) catch |err| {
                v.fault = @errorName(err);
                continue;
            };
            v.offset = form.record_offset;
            v.native_flags = form.native_flags;
            v.native_setup = form.setup;
            for (form.slots, &v.slots) |maybe, *s| {
                const m = maybe orelse continue;
                s.* = .{ .local_id = m.local_id, .enemy_offset = m.record_offset, .position = m.position };
                if ((try seen.getOrPut(arena, m.record_offset)).found_existing) continue;
                try enemies.append(arena, .{
                    .offset = m.record_offset,
                    .actor_scripts_offset = m.behavior_offset,
                    .ai_override = m.ai_override,
                    .targeting = m.targeting,
                    .moves = m.moves,
                    .defeat = m.defeat,
                    .neutral_resistance = m.neutral_resistance,
                    .standard_attack_resistance = m.standard_attack_resistance,
                    .combat_flags = m.combat_flags,
                    .sprite_offset = m.sprite_offset,
                    .name = try text.decodeAlloc(arena, m.encoded_name, .{ .encoding = encoding }),
                    .level = m.level,
                    .max_hp = m.max_hp,
                    .stats = m.stats,
                });
            }
        }
        out.variants = variants;
    }
    result.status = .decoded;
    result.encounters = encounters;
    result.enemies = try enemies.toOwnedSlice(arena);
    return result;
}

pub fn ordinaryFormations(arena: std.mem.Allocator, areas: []const Area) !@import("s2_ordinary_formations").Catalog {
    const native = @import("s2_ordinary_formations");
    var output: std.ArrayList(native.Area) = .empty;
    for (areas) |area| {
        const origin = area.source orelse continue;
        if (origin.kind != .field or !origin.loader_registered or area.status != .decoded or area.fault != null) continue;
        var profiles: std.ArrayList(native.Enemy) = .empty;
        for (area.enemies) |e| {
            const entry = native.Enemy.fromSource(e) catch |err| switch (err) {
                error.UnboundS2PhysicalProfile, error.UnboundS2OrdinaryDrop => continue,
                else => return err,
            };
            try profiles.append(arena, entry);
        }
        var encounters: std.ArrayList(native.Encounter) = .empty;
        for (area.encounters) |enc| {
            if (enc.fault != null or enc.source_offset == null or enc.variants.len == 0 or enc.variants.len > 255) continue;
            // Without the original count/position mapping, not even the
            // diagnostic lottery is known. Do not guess by sorting entries.
            for (enc.variants, 1..) |v, expected| {
                if (v.index != expected) break;
            } else {
                var variants: std.ArrayList(native.Variant) = .empty;
                var weights: std.ArrayList(native.Encounter.Ordinal) = .empty;
                for (enc.variants) |v| {
                    const offset: ?u32 = if (v.offset) |x| std.math.cast(u32, x) orelse return error.InvalidS2OrdinaryVariant else null;
                    var reason: ?native.Encounter.Reason = if (v.fault != null or offset == null) .invalid_native_reference else if (v.native_flags == null or v.native_setup == null) .missing_formation_setup else null;
                    var slots: [6]?native.Slot = @splat(null);
                    if (reason == null) for (v.slots, &slots) |slot, *dest| {
                        const member = slot orelse continue;
                        const index = for (profiles.items, 0..) |pr, i| {
                            if (pr.source_offset == member.enemy_offset) break i;
                        } else {
                            reason = .unsupported_enemy_profile;
                            break;
                        };
                        dest.* = .{ .local_id = member.local_id, .profile = @intCast(index), .position = member.position };
                    };
                    if (reason) |missing| {
                        try weights.append(arena, .{ .held = .{ .source_offset = offset, .reason = missing } });
                    } else {
                        try variants.append(arena, .{ .source_offset = offset.?, .flags = v.native_flags.?, .setup = v.native_setup.?, .slots = slots });
                        try weights.append(arena, .{ .ready = @intCast(variants.items.len) });
                    }
                }
                if (variants.items.len == 0) {
                    variants.deinit(arena);
                    weights.deinit(arena);
                    continue;
                }
                const ordinals = if (variants.items.len == weights.items.len) done: {
                    weights.deinit(arena);
                    break :done null;
                } else try weights.toOwnedSlice(arena);
                try encounters.append(arena, .{ .selector = enc.selector, .source_offset = @intCast(enc.source_offset.?), .variants = try variants.toOwnedSlice(arena), .ordinals = ordinals });
            }
        }
        if (encounters.items.len == 0) {
            profiles.deinit(arena);
            continue;
        }
        try output.append(arena, .{ .region = area.region, .area = area.area, .enemies = try profiles.toOwnedSlice(arena), .encounters = try encounters.toOwnedSlice(arena) });
    }
    const catalog_out: native.Catalog = .{ .schema = native.Catalog.schema_id, .areas = try output.toOwnedSlice(arena) };
    try catalog_out.validate();
    return catalog_out;
}

/// FST 3D3D4 reads (victim CID, observer CID) pairs from a list terminated
/// by a zero victim. Qualify the original physical file and the pointer loads
/// and loop before projecting it; a short table is not a complete negative.
pub fn koObservers(arena: std.mem.Allocator, lba: u64, data: []const u8) !@import("s2_ordinary_formations").KoRelations {
    const native = @import("s2_ordinary_formations");
    const origin: u32 = 0x8002b000;
    if (lba != 96793 or data.len != 170380) return error.InvalidS2KoSource;
    const word = struct {
        fn get(bytes: []const u8, address: u32) u32 {
            return std.mem.readInt(u32, bytes[address - origin ..][0..4], .little);
        }
    }.get;
    const hi = word(data, 0x8003d3f4);
    const first = word(data, 0x8003d3f8);
    const start = word(data, 0x8003d438);
    if (hi >> 16 != 0x3c04 or first >> 16 != 0x9083 or start >> 16 != 0x2493 or
        @as(u16, @truncate(first)) != @as(u16, @truncate(start))) return error.InvalidS2KoSource;
    // Original victim byte, observer byte, current-status call, stride and terminator.
    for ([_][2]u32{ .{ 0x8003d428, 0x1060002c }, .{ 0x8003d434, 0x36d693b0 }, .{ 0x8003d43c, 0x92620000 }, .{ 0x8003d474, 0x92a20001 }, .{ 0x8003d48c, 0x02c0f809 }, .{ 0x8003d498, 0x14400006 }, .{ 0x8003d4c8, 0x26730002 }, .{ 0x8003d4cc, 0x92620000 }, .{ 0x8003d4d4, 0x1440ffd9 } }) |w| {
        if (word(data, w[0]) != w[1]) return error.InvalidS2KoSource;
    }
    const address: i64 = @as(i64, hi & 65535) * 65536 + @as(i16, @bitCast(@as(u16, @truncate(start))));
    const off = std.math.cast(usize, address - origin) orelse return error.InvalidS2KoSource;
    const count = native.KoRelations.source_count;
    if (off > data.len - (count * 2 + 1) or data[off + count * 2] != 0) return error.InvalidS2KoSource;
    const pairs = try arena.alloc(native.KoRelation, count);
    errdefer arena.free(pairs);
    for (pairs, 0..) |*p, i| p.* = .{ .victim = data[off + i * 2], .observer = data[off + i * 2 + 1] };
    const result = native.KoRelations{ .pairs = pairs };
    try result.validate();
    return result;
}

test "physical area to ordinary trial ZON: duplicate weights, unsupported sibling, source and previous-package controls" {
    var mem = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer mem.deinit();
    const a = mem.allocator();
    const native = @import("s2_ordinary_formations");
    const wire = @import("compiler_shared").zon_fmt;
    const Trial = struct { s2_ordinary_formations: ?native.Catalog = null };
    // Build only synthetic records. This test and the area compiler have no
    // root field, party, RNG or save owner to mutate.
    var data = source.sample();
    data[112 + 0x24 ..][0..2].* = .{ 1, 100 };
    std.mem.writeInt(u16, data[112 + 0x24 + 10 ..][0..2], 0x10, .little);
    std.mem.writeInt(u16, data[112 + 0x24 + 12 ..][0..2], 0x121, .little);
    data[112 + 0xb1] = 100;
    var raw = try decode(a, 2, 1, "TEST", &data, 0x1000);
    raw.source = .{ .kind = .field, .disc_path = "test-only", .load_base = 0x1000, .loader_registered = true };
    const complete = try ordinaryFormations(a, &.{raw});
    const c = complete.find(2, 1, 1) orelse return error.LostCompleteSource;
    try std.testing.expectEqual(@as(usize, 2), c.encounter.weightCount());
    try std.testing.expectEqual((try c.encounter.at(1)).source_offset, (try c.encounter.at(2)).source_offset);
    // Break the second *original* pointer. A consumer may not index a
    // compressed 1-of-1 lottery merely because that candidate can be parsed.
    std.mem.writeInt(u32, data[64..68], 0xdeadbeec, .little);
    var broken = try decode(a, 2, 1, "TEST", &data, 0x1000);
    broken.source = raw.source;
    const partial = try ordinaryFormations(a, &.{broken});
    const save = try wire.stringifyAlloc(a, Trial{ .s2_ordinary_formations = partial });
    const back = (try wire.parseFromSliceLeaky(Trial, a, save, .{})).s2_ordinary_formations.?;
    try back.validate();
    try std.testing.expect(back.find(2, 1, 1) == null);
    const only = back.findDiagnostic(2, 1, 1) orelse return error.LostPhysicalOrdinal;
    try std.testing.expectEqual(@as(usize, 2), only.encounter.weightCount());
    try std.testing.expectEqual(@as(u32, 76), (try only.encounter.at(1)).source_offset);
    try std.testing.expectError(error.UnboundS2SelectedVariant, only.encounter.at(2));
    try std.testing.expectError(error.StaleS2Formation, only.encounter.at(0));
    raw.source.?.loader_registered = false;
    try std.testing.expectEqual(@as(usize, 0), (try ordinaryFormations(a, &.{raw})).areas.len);
    try std.testing.expect((try wire.parseFromSliceLeaky(Trial, a, ".{}", .{})).s2_ordinary_formations == null);
}

test "original FST observer reader rejects wrong extent, altered lookup, short or reordered table" {
    const a = std.testing.allocator;
    const root = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_BATTLE_PROGRAMS") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(root);
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{});
    defer dir.close(io);
    const bytes = try dir.readFileAlloc(io, "BP0_FST.BIN", a, .limited(256 * 1024));
    defer a.free(bytes);
    const original = try koObservers(a, 96793, bytes);
    defer a.free(original.pairs);
    try std.testing.expect(original.pairs.len == 17);
    try std.testing.expectError(error.InvalidS2KoSource, koObservers(a, 96949, bytes));
    try std.testing.expectError(error.InvalidS2KoSource, koObservers(a, 96793, bytes[0 .. bytes.len - 1]));
    const lookup = 0x8003d48c - 0x8002b000;
    bytes[lookup] ^= 4;
    try std.testing.expectError(error.InvalidS2KoSource, koObservers(a, 96793, bytes));
    bytes[lookup] ^= 4;
    const table = 0x8004e204 - 0x8002b000;
    std.mem.swap(u8, &bytes[table + 1], &bytes[table + 5]);
    try std.testing.expectError(error.InvalidS2KoObservers, koObservers(a, 96793, bytes));
    std.mem.swap(u8, &bytes[table + 1], &bytes[table + 5]);
    bytes[table + 32] = 0;
    try std.testing.expectError(error.InvalidS2KoObservers, koObservers(a, 96793, bytes));
}
