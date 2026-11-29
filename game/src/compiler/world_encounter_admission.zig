//! Compiler-side encounter admission data, independent of battle execution.
//! Formation IDs and enemy level sums are supplied by the battle producer.
const std = @import("std");
const catalog = @import("catalog.zig");
const maps = @import("world_maps.zig");

const field_base = 0x80010000;

pub const Directory = union(enum) {
    external: u32,
    source_offset: usize,
};

pub const FieldConfig = struct {
    rate: u8,
    counter_threshold: u8,
    source_offset: usize,
    directory: Directory,
};

pub const FieldAdmission = union(enum) {
    section_unavailable,
    no_configuration,
    external_configuration: u32,
    configuration: FieldConfig,
};

/// `section` is the caller's decoded room-section location in this overlay.
/// For composite overlays the caller supplies the same assembled byte span
/// used by the room compiler. External references are never turned into a
/// usable directory. A zero-rate config still retains its directory.
pub fn decodeField(raw: []const u8, section: ?usize) !FieldAdmission {
    const start = section orelse return .section_unavailable;
    if (start > raw.len or raw.len - start < 0x3c) return .section_unavailable;
    const address = try catalog.readU32(raw, start + 0x38);
    if (address == 0) return .no_configuration;
    const offset = catalog.toOffset(field_base, address, raw.len) catch return .{ .external_configuration = address };
    if (raw.len - offset < 8) return .{ .external_configuration = address };
    const target = try catalog.readU32(raw, offset + 4);
    const directory_offset = catalog.toOffset(field_base, target, raw.len) catch null;
    const directory: Directory = if (directory_offset) |ptr|
        if (raw.len - ptr >= 24) .{ .source_offset = ptr } else .{ .external = target }
    else
        .{ .external = target };
    return .{ .configuration = .{
        .rate = raw[offset],
        .counter_threshold = raw[offset + 2],
        .source_offset = offset,
        .directory = directory,
    } };
}

pub const Candidate = struct {
    id: []const u8,
    enemy_level_sum: u32,
};

pub const RoomBinding = struct {
    room: []const u8,
    rate: u8,
    counter_threshold: u8,
    candidates: []const Candidate,
};

pub const Policy = struct {
    schema: []const u8 = "suikoden-field-movement-encounters/3",
    suppress_when: struct {
        kind: []const u8 = "story_mask_set",
        flag: struct { id: []const u8, mask: u8 } = .{ .id = "scenario_0043", .mask = 64 },
    } = .{},
    clear_suppression_on_world_entry: bool = true,
    rooms: []const RoomBinding,
};

/// Ordered join for an already-qualified world. The battle compiler owns the
/// stable candidate IDs and level sums. The assembler selects which world
/// rooms exist and retains the legacy room ordering.
pub fn bindWorld(allocator: std.mem.Allocator, region: maps.Region, battle_candidates: []const Candidate) !RoomBinding {
    const prefix = switch (region) {
        .j, .k => return error.NoQualifiedWorldEncounters,
        .c => "world_c_encounter_",
        inline else => |r| "area_" ++ @tagName(r) ++ "_",
    };
    if (battle_candidates.len == 0 or battle_candidates.len > 64) return error.InvalidWorldCandidates;
    const candidates = try allocator.dupe(Candidate, battle_candidates);
    errdefer allocator.free(candidates);
    const order = struct {
        fn less(p: []const u8, a: Candidate, b: Candidate) bool {
            return selector(p, a.id) < selector(p, b.id);
        }
    };
    for (candidates) |candidate| if (selector(prefix, candidate.id) == 0)
        return error.InvalidWorldCandidateId;
    std.mem.sort(Candidate, candidates, prefix, order.less);
    for (candidates[1..], candidates[0 .. candidates.len - 1]) |next, previous| {
        if (selector(prefix, next.id) == selector(prefix, previous.id))
            return error.DuplicateWorldSelector;
    }
    // Canonical Journey packet uses 8/4. This is not a replacement for
    // MAIN's draw/step semantics or for the separate legacy B/C adapter.
    return .{ .room = region.roomId(), .rate = 8, .counter_threshold = 4, .candidates = candidates };
}

fn selector(prefix: []const u8, id: []const u8) u32 {
    if (!std.mem.startsWith(u8, id, prefix)) return 0;
    const suffix = id[prefix.len..];
    if (suffix.len == 0 or suffix[0] == '0') return 0;
    for (suffix) |digit| if (!std.ascii.isDigit(digit)) return 0;
    return std.fmt.parseInt(u32, suffix, 10) catch 0;
}

test "field config keeps a zero-rate directory distinct from an absent one" {
    var bytes: [0x68]u8 = @splat(0);
    try std.testing.expectEqual(.no_configuration, std.meta.activeTag(try decodeField(&bytes, 0)));
    std.mem.writeInt(u32, bytes[0x38..0x3c], field_base + 0x40, .little);
    bytes[0x42] = 60;
    std.mem.writeInt(u32, bytes[0x44..0x48], field_base + 0x50, .little);
    const config = (try decodeField(&bytes, 0)).configuration;
    try std.testing.expectEqual(0, config.rate);
    try std.testing.expectEqual(60, config.counter_threshold);
    try std.testing.expectEqual(0x50, config.directory.source_offset);
    bytes[0x47] = 0;
    const external = (try decodeField(&bytes, 0)).configuration;
    try std.testing.expectEqual(0x10050, external.directory.external);
}

test "world candidate order is numeric and rejects unrelated or duplicate IDs" {
    const a = std.testing.allocator;
    const first: Candidate = .{ .id = "area_a_2", .enemy_level_sum = 8 };
    const later: Candidate = .{ .id = "area_a_10", .enemy_level_sum = 39 };
    const row = try bindWorld(a, .a, &.{ later, first });
    defer a.free(row.candidates);
    try std.testing.expectEqualStrings(first.id, row.candidates[0].id);
    try std.testing.expectError(error.InvalidWorldCandidateId, bindWorld(a, .b, &.{first}));
    try std.testing.expectError(error.DuplicateWorldSelector, bindWorld(a, .a, &.{ first, first }));
    try std.testing.expectError(error.NoQualifiedWorldEncounters, bindWorld(a, .j, &.{first}));
}
