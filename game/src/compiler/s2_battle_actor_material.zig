//! Pixel banks for original ordinary-battle actor sections. A field/NPC
//! atlas or portrait is never a fallback for these authored sprite rows.
const std = @import("std");
const forms = @import("s2_ordinary_formations");
const actor = forms.feedback;
const wire = forms.actor_material;
const source = @import("s2_duels.zig");
const sequences = @import("s2_sprite_sequence_source.zig");

fn word(data: []const u8, at: usize) !u32 {
    if (at > data.len or data.len - at < 4) return error.InvalidS2ActorMaterialSource;
    return std.mem.readInt(u32, data[at..][0..4], .little);
}

fn off(data: []const u8, base: u32, addr: u32, count: usize) !usize {
    if (addr < base or addr & 3 != 0) return error.InvalidS2ActorMaterialSource;
    const index = addr - base;
    if (index > data.len or count > data.len - index) return error.InvalidS2ActorMaterialSource;
    return index;
}

fn bindSequence(m: *const wire.Material, data: []const u8, base: u32, section: u32, expected: actor.Sequence) !void {
    const got = (try sequences.readSequence(data, base, section, expected.id)).sequence;
    if (got.loops != expected.loops or got.frames.len != expected.frames.len or
        !std.mem.eql(u8, std.mem.sliceAsBytes(got.frames), std.mem.sliceAsBytes(expected.frames)))
        return error.StaleS2ActorMaterial;
    for (expected.frames) |fr| _ = try m.get(fr.piece);
}

fn verifyTrack(m: *const wire.Material, data: []const u8, base: u32, section: u32, track: actor.Track) !void {
    for (track.clips) |clip| try bindSequence(m, data, base, section, clip);
}

const Built = struct { material: wire.Material, bytes: []const u8 };

fn decode(scratch: std.mem.Allocator, arena: std.mem.Allocator, data: []const u8, base: u32, section: u32, id: wire.Identity) !?Built {
    if (section > data.len or data.len - section < 32 or section & 3 != 0)
        return error.InvalidS2ActorMaterialSource;
    const flags = data[section + 5];
    // The old ordinary program can still be used without art unsupported by
    // this lane. Never silently treat another format as 4bpp or 32-color.
    switch (flags & 0xe0) {
        0x20, 0x40 => {},
        else => return null,
    }
    var bank = try source.parseRelocatedSection(scratch, data, base, section);
    defer bank.deinit(scratch);
    if (bank.pieces.len == 0 or bank.pieces.len > 256) return error.InvalidS2ActorMaterialSource;
    const sheet: ?wire.Sheet = if (bank.c_count <= forms.backdrop.layout.max_sheet_pages)
        .{ .count = bank.c_count, .flags = flags }
    else
        null;
    const rows = try off(data, base, try word(data, @as(usize, section) + 24), bank.pieces.len * 20);

    var pixels: std.ArrayList(u8) = .empty;
    // The caller's temporary allocator owns bytes returned to the writer.
    errdefer pixels.deinit(scratch);
    var pieces: std.ArrayList(wire.Piece) = .empty;
    for (bank.pieces, 0..) |subpieces, piece| {
        if (subpieces.len == 0) continue; // native source placeholder
        if (subpieces.len > 255) return error.InvalidS2ActorMaterialSource;
        const parts = try arena.alloc(wire.Part, subpieces.len);
        var low: [2]i32 = @splat(std.math.maxInt(i32));
        var high: [2]i32 = @splat(std.math.minInt(i32));
        for (parts, subpieces) |*part, src| {
            part.* = .{ .origin = .{ src.dx, src.dy }, .size = .{ src.width, src.height }, .word_offset = @intCast(pixels.items.len / 2), .flags = src.source_flags, .native = if (sheet != null) .{ .uv = .{ src.u, src.v }, .page = src.page_idx, .clut = src.clut_idx } else null };
            for (0..2) |axis| {
                low[axis] = @min(low[axis], part.origin[axis]);
                high[axis] = @max(high[axis], @as(i32, part.origin[axis]) + part.size[axis]);
            }
            if (pixels.items.len + 2 * @as(usize, src.width) * src.height > 8 * 1024 * 1024)
                return error.InvalidS2ActorMaterialSource;
            for (0..src.height) |y| for (0..src.width) |x| {
                var little: [2]u8 = undefined;
                std.mem.writeInt(u16, &little, try bank.samplePartWord(src, x, y), .little);
                try pixels.appendSlice(scratch, &little);
            };
        }
        try pieces.append(arena, .{
            .id = @intCast(piece),
            .row = @intCast(rows + piece * 20),
            .origin = .{ @intCast(low[0]), @intCast(low[1]) },
            .size = .{ std.math.cast(u16, high[0] - low[0]) orelse return error.InvalidS2ActorMaterialSource, std.math.cast(u16, high[1] - low[1]) orelse return error.InvalidS2ActorMaterialSource },
            .parts = parts,
        });
    }
    const m: wire.Material = .{
        .identity = id,
        .source_bytes = std.math.cast(u32, data.len) orelse return error.InvalidS2ActorMaterialSource,
        .source_hash = wire.hash(data),
        .sheet = sheet,
        .word_hash = wire.hash(pixels.items),
        .word_count = @intCast(pixels.items.len / 2),
        .pieces = try pieces.toOwnedSlice(arena),
    };
    _ = try wire.Loaded.open(&m, pixels.items);
    return .{ .material = m, .bytes = try pixels.toOwnedSlice(scratch) };
}

fn publish(io: std.Io, dir: std.Io.Dir, built: Built) !wire.Material {
    var name: [96]u8 = undefined;
    try dir.writeFile(io, .{ .sub_path = try built.material.identity.filename(&name), .data = built.bytes });
    return built.material;
}

fn qualifyEnemy(scratch: std.mem.Allocator, arena: std.mem.Allocator, data: []const u8, base: u32, p: actor.EnemyPrograms) !?Built {
    const b = p.binding orelse return null;
    try p.checkOwner(b.region, b.area, p.record, b.sprite);
    if (p.extent != data.len or base != b.base or
        @as(u64, base) + b.table != try word(data, @as(usize, p.record) + 0xb8) or
        @as(u64, base) + b.sprite != try word(data, @as(usize, p.record) + 0xbc))
        return error.StaleS2ActorMaterial;
    const id: wire.Enemy = .{ .region = b.region, .area = b.area, .base = base, .record = p.record, .section = b.sprite };
    const built = (try decode(scratch, arena, data, base, b.sprite, .{ .enemy = id })) orelse return null;
    errdefer scratch.free(built.bytes);
    for (p.acts) |track| try verifyTrack(&built.material, data, base, b.sprite, track);
    if (p.idle) |idle| {
        try bindSequence(&built.material, data, base, b.sprite, idle.normal.clip);
        if (idle.alternate) |alt| try bindSequence(&built.material, data, base, b.sprite, alt.clip);
    }
    if (p.recipient_clip) |clip| try bindSequence(&built.material, data, base, b.sprite, clip);
    try built.material.checkEnemy(id);
    return built;
}

fn qualifyActive(scratch: std.mem.Allocator, arena: std.mem.Allocator, data: []const u8, p: actor.ActivePrograms) !?Built {
    try p.validate();
    if (p.extent != data.len or try word(data, 0) != 4 or try word(data, 4) != p.cid or
        try word(data, 8) != p.table or try word(data, 12) != p.sprite or p.sprite == try word(data, 28))
        return error.StaleS2ActorMaterial;
    const id: wire.Active = .{ .cid = p.cid, .lba = p.lba, .extent = p.extent, .section = p.sprite };
    const built = (try decode(scratch, arena, data, 0, p.sprite, .{ .active = id })) orelse return null;
    errdefer scratch.free(built.bytes);
    try bindSequence(&built.material, data, 0, p.sprite, p.hit_clip);
    if (p.evade) |track| try verifyTrack(&built.material, data, 0, p.sprite, track);
    if (p.corpse) |corpse| try bindSequence(&built.material, data, 0, p.sprite, corpse.clip);
    try built.material.checkActive(id);
    return built;
}

/// This optional graphics qualification is deliberately separate from all
/// directory operations. Failure to decode one sprite does not remove its
/// already-qualified actor or encounter; OOM and write errors remain errors.
fn publishQualified(io: std.Io, dir: std.Io.Dir, scratch: std.mem.Allocator, candidate: anyerror!?Built) !?wire.Material {
    const built = (candidate catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    }) orelse return null;
    defer scratch.free(built.bytes);
    return try publish(io, dir, built);
}
pub fn writeEnemy(io: std.Io, scratch: std.mem.Allocator, arena: std.mem.Allocator, battle_dir: std.Io.Dir, data: []const u8, base: u32, p: actor.EnemyPrograms) !?wire.Material {
    return publishQualified(io, battle_dir, scratch, qualifyEnemy(scratch, arena, data, base, p));
}
pub fn writeActive(io: std.Io, scratch: std.mem.Allocator, arena: std.mem.Allocator, battle_dir: std.Io.Dir, data: []const u8, p: actor.ActivePrograms) !?wire.Material {
    return publishQualified(io, battle_dir, scratch, qualifyActive(scratch, arena, data, p));
}
