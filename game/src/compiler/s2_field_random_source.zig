//! Original ordinary field descriptor and complete physical actor rows.
//! The caller must first authenticate a registered FIELD overlay; world
//! overlays use a different ABI even if a descriptor also has 24 bytes.
const std = @import("std");
const s2_area = @import("s2_area.zig");
const wire = @import("s2_program_args").random_room;

pub const Inputs = struct { scene_index: u8, actors_offset: ?u32, actor_count: u8 };

fn range(bytes: []const u8, at: usize, n: usize) bool {
    return at <= bytes.len and n <= bytes.len - at;
}
fn word(bytes: []const u8, at: usize) !u32 {
    if (!range(bytes, at, 4)) return error.InvalidS2FieldRandomSource;
    return std.mem.readInt(u32, bytes[at..][0..4], .little);
}
fn offset(bytes: []const u8, base: u32, address: u32, width: usize) !u32 {
    if (address < base or !range(bytes, address - base, width)) return error.InvalidS2FieldRandomSource;
    return address - base;
}
fn overlaps(a: u32, aw: u32, b: u32, bw: u32) bool {
    return @as(u64, a) < @as(u64, b) + bw and @as(u64, b) < @as(u64, a) + aw;
}

pub fn rawInputs(area_bytes: []const u8, scene_offset: u32) !Inputs {
    const base = s2_area.detectLoadBase(area_bytes) catch return error.InvalidS2FieldRandomSource;
    const header = try offset(area_bytes, base, try word(area_bytes, 0), 12);
    const declared = try word(area_bytes, header + 4);
    const pair = try offset(area_bytes, base, try word(area_bytes, header), 4);
    const table = try offset(area_bytes, base, try word(area_bytes, pair), wire.descriptor_bytes);
    if (declared > 64 or table < 4 or table >= pair or scene_offset < table or
        (pair - table) % wire.descriptor_bytes != 0 or (scene_offset - table) % wire.descriptor_bytes != 0)
        return error.InvalidS2FieldRandomSource;
    const physical_count = (pair - table) / wire.descriptor_bytes;
    const scene_index = (scene_offset - table) / wire.descriptor_bytes;
    if (scene_index >= @min(declared, physical_count) or !range(area_bytes, scene_offset, wire.descriptor_bytes))
        return error.InvalidS2FieldRandomSource;
    const actor_count = area_bytes[scene_offset + 8];
    const actor_span: u32 = @as(u32, actor_count) * wire.actor_bytes;
    const actors_offset = if (actor_count == 0) null else try offset(area_bytes, base, try word(area_bytes, scene_offset + 16), actor_span);
    if (actors_offset) |at| {
        if (at < 4 or overlaps(at, actor_span, table, pair - table + 4) or overlaps(at, actor_span, header, 12))
            return error.InvalidS2FieldRandomSource;
    }
    return .{ .scene_index = @intCast(scene_index), .actors_offset = actors_offset, .actor_count = actor_count };
}

pub fn observe(a: std.mem.Allocator, area_bytes: []const u8, scene_offset: u32, actors_offset: ?u32, actor_count: u8) !wire.Room {
    const overlay_size = std.math.cast(u32, area_bytes.len) orelse return error.InvalidS2FieldRandomSource;
    const input = try rawInputs(area_bytes, scene_offset);
    if (input.actors_offset != actors_offset or input.actor_count != actor_count) return error.InvalidS2FieldRandomSource;
    const scene = area_bytes[scene_offset..][0..wire.descriptor_bytes];
    const span = if (actors_offset) |from| area_bytes[from..][0 .. @as(usize, actor_count) * wire.actor_bytes] else &.{};
    var candidates: std.ArrayList(wire.Candidate) = .empty;
    errdefer candidates.deinit(a);
    for (0..actor_count) |i| {
        const at = i * wire.actor_bytes;
        const row = span[at..][0..wire.actor_bytes];
        if (row[0] != 1 or (row[5] != 1 and row[5] != 2)) continue;
        try candidates.append(a, .{
            .slot = wire.first_area_slot + @as(u16, @intCast(i)),
            .descriptor_offset = actors_offset.? + @as(u32, @intCast(at)),
            .cid = std.mem.readInt(u16, row[6..8], .little),
            .initial_active = row[1],
            .mode = row[5],
            .flags = std.mem.readInt(u16, row[8..10], .little),
            .facing_raw = row[4],
        });
    }
    var h = std.crypto.hash.sha2.Sha256.init(.{});
    h.update(scene);
    h.update(span);
    const out: wire.Room = .{
        .scene_index = input.scene_index,
        .scene_offset = scene_offset,
        .actors_offset = actors_offset,
        .actor_count = actor_count,
        .flags = std.mem.readInt(u16, scene[6..8], .little),
        .encounter_min = std.mem.readInt(u16, scene[2..4], .little),
        .encounter_threshold = std.mem.readInt(u16, scene[4..6], .little),
        .encounter_selector = scene[1],
        .source_sha256 = std.fmt.bytesToHex(h.finalResult(), .lower),
        .candidates = try candidates.toOwnedSlice(a),
    };
    errdefer a.free(out.candidates);
    try out.validate(overlay_size);
    return out;
}

test "VA01 camp, VA01 tent and distinct VD05 retain original ordered draw candidates" {
    const t = std.testing;
    const path = t.environ.getAlloc(t.allocator, "SUIKODEN_TEST_S2_AREA_DIR") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer t.allocator.free(path);
    const dir = try std.Io.Dir.cwd().openDir(t.io, path, .{});
    defer dir.close(t.io);
    const Probe = struct {
        file: []const u8,
        scene: u32,
        actors: u32,
        total: u8,
        flags: u16,
        count: usize,
        slot: u16,
        first_cid: u16,
        mode: u8,
        coverage_sha: [64]u8,
    };
    for ([_]Probe{
        .{ .file = "VA01.BIN", .scene = 0x5e7c, .actors = 0x3520, .total = 52, .flags = 0, .count = 1, .slot = 13, .first_cid = 65121, .mode = 1, .coverage_sha = "8bd7cef8798860d329ab98dbc835375a33c371cacc16294a2ef20b5e4df3409e".* },
        .{ .file = "VA01.BIN", .scene = 0x5e94, .actors = 0x3930, .total = 32, .flags = 0xc000, .count = 2, .slot = 12, .first_cid = 65143, .mode = 1, .coverage_sha = "45177fc9aa027d44a47059c392ef25ce771ee00016136514c2c5268e5996c9f7".* },
        .{ .file = "VD05.BIN", .scene = 0x6cc8, .actors = 0x3ab0, .total = 44, .flags = 0, .count = 11, .slot = 12, .first_cid = 67, .mode = 2, .coverage_sha = "ecbdd31374a4707fd07d1ef65f56277a0f57eadb57eb547b7ac5876a63114807".* },
    }) |p| {
        const b = try dir.readFileAlloc(t.io, p.file, t.allocator, .limited(1024 * 1024));
        defer t.allocator.free(b);
        const row = try observe(t.allocator, b, p.scene, p.actors, p.total);
        defer t.allocator.free(row.candidates);
        try t.expectEqual(p.flags, row.flags);
        try t.expectEqual(@as(u16, 0), row.encounter_min);
        try t.expectEqual(@as(u16, 0), row.encounter_threshold);
        try t.expectEqual(@as(u8, 0), row.encounter_selector);
        try t.expectEqual(p.count, row.candidates.len);
        try t.expectEqual(p.coverage_sha, row.source_sha256);
        const first = row.candidate(p.slot).?;
        try t.expectEqual(p.first_cid, first.cid);
        try t.expectEqual(p.mode, first.mode);
        try t.expectEqual(@as(u8, 0), first.initial_active);
        try t.expect(row.candidate(1) == null);
        if (p.mode == 2) {
            for (24..34) |slot| {
                const candidate = row.candidate(@intCast(slot)).?;
                try t.expectEqual(@as(u8, 1), candidate.initial_active);
                try t.expectEqual(@as(u8, 1), candidate.mode);
            }
        }
        try t.expectError(error.InvalidS2FieldRandomSource, observe(t.allocator, b, p.scene + 1, p.actors, p.total));
        try t.expectError(error.InvalidS2FieldRandomSource, observe(t.allocator, b, p.scene, p.actors + 20, p.total));
        try t.expectError(error.InvalidS2FieldRandomSource, observe(t.allocator, b, p.scene, p.actors, p.total - 1));
        std.mem.writeInt(u32, b[p.scene + 16 ..][0..4], 0xffffffff, .little);
        try t.expectError(error.InvalidS2FieldRandomSource, observe(t.allocator, b, p.scene, p.actors, p.total));
    }
}
