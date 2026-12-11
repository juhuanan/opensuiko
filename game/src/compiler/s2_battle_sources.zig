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
                    .name = try text.decodeAlloc(arena, m.encoded_name, .{}),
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

test "physical area to ordinary trial ZON: duplicate weights, unsupported sibling, source and previous-package controls" {
    var mem = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer mem.deinit();
    const a = mem.allocator();
    const native = @import("s2_ordinary_formations");
    const wire = @import("zon_fmt.zig");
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
