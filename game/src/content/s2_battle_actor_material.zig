//! Compiler-qualified native battle sprite pixels, independent of the live
//! combat actor/program. The latter still owns sequence ID, frame and pose.
const std = @import("std");
const Sha = std.crypto.hash.sha2.Sha256;

pub const Digest = [32]u8;
pub const Enemy = struct { region: u8, area: u8, base: u32, record: u32, section: u32 };
pub const Active = struct { cid: u8, lba: u32, extent: u32, section: u32 };
pub const Identity = union(enum) {
    enemy: Enemy,
    active: Active,

    pub fn filename(id: Identity, buf: []u8) ![]const u8 {
        return switch (id) {
            .enemy => |e| std.fmt.bufPrint(buf, "actor-enemy-{d}-{d}-{x}-{x}-{x}.bgr555", .{ e.region, e.area, e.base, e.record, e.section }),
            .active => |a| std.fmt.bufPrint(buf, "actor-play-{d}-{d}-{d}-{x}.bgr555", .{ a.cid, a.lba, a.extent, a.section }),
        };
    }
};
pub const Sheet = @import("s2_actor_page_layout.zig").Sheet;
pub const Sample = struct { uv: [2]u8, page: u8, clut: u8 };
pub const Part = struct {
    origin: [2]i16, // original signed dx/dy; no recentering
    size: [2]u16,
    word_offset: u32, // tightly packed part, native row order
    native: ?Sample = null, // original +4/+5 UV and +8/+9 page/CLUT, not the tight pixel offset
    flags: u8, // original subpiece +10; H/V are already applied to sampling
};
pub const Piece = struct {
    id: u8, // actual sequence frame byte; not a compact atlas index
    row: u32,
    origin: [2]i16, // minimum of the parts' original signed origins
    size: [2]u16, // tight bounds, not a scaling instruction
    parts: []const Part, // native piece draw order
};
pub const Material = struct {
    identity: Identity,
    source_bytes: u32,
    source_hash: Digest,
    word_hash: Digest,
    word_count: u32,
    pieces: []const Piece,
    sheet: ?Sheet = null, // no page allocation may be inferred from an old cropped atlas

    pub fn checkEnemy(m: *const Material, exact: Enemy) !void {
        if (m.identity != .enemy or !std.meta.eql(m.identity.enemy, exact)) return error.StaleS2ActorMaterial;
        try m.validate();
    }

    pub fn checkActive(m: *const Material, exact: Active) !void {
        if (m.identity != .active or !std.meta.eql(m.identity.active, exact)) return error.StaleS2ActorMaterial;
        try m.validate();
    }

    pub fn get(m: *const Material, id: u8) !*const Piece {
        for (m.pieces) |*piece| if (piece.id == id) return piece;
        return error.UnboundS2ActorPiece;
    }

    pub fn getFrame(m: *const Material, sequence: @import("s2_sprite_sequence.zig").Sequence, frame: u8) !*const Piece {
        try sequence.validate();
        if (frame >= sequence.frames.len) return error.UnboundS2ActorPiece;
        return m.get(sequence.frames[frame].piece);
    }

    pub fn validate(m: *const Material) !void {
        const section = switch (m.identity) {
            .enemy => |e| b: {
                if (e.base == 0 or e.record == 0 or e.record & 3 != 0 or @as(u64, e.record) + 0xc0 > m.source_bytes)
                    return error.StaleS2ActorMaterial;
                break :b e.section;
            },
            .active => |a| b: {
                if (a.cid == 0 or a.cid >= 85 or a.lba == 0 or a.extent != m.source_bytes) return error.StaleS2ActorMaterial;
                break :b a.section;
            },
        };
        if (section < 32 or section & 3 != 0 or @as(u64, section) + 32 > m.source_bytes or m.pieces.len == 0 or
            m.pieces.len > 256 or m.word_count == 0 or m.word_count > 4 * 1024 * 1024 or
            std.mem.allEqual(u8, &m.source_hash, 0) or std.mem.allEqual(u8, &m.word_hash, 0))
            return error.StaleS2ActorMaterial;
        if (m.sheet) |sheet| {
            if (sheet.count == 0 or sheet.count > @import("s2_actor_page_layout.zig").max_sheet_pages or
                sheet.flags & 31 == 0 or (sheet.flags & 0xe0 != 0x20 and sheet.flags & 0xe0 != 0x40))
                return error.StaleS2ActorMaterial;
        }
        var next_word: u64 = 0;
        for (m.pieces, 0..) |p, i| {
            if (p.row & 3 != 0 or p.row == 0 or @as(u64, p.row) + 20 > m.source_bytes or
                (i > 0 and p.id <= m.pieces[i - 1].id) or p.parts.len == 0 or p.parts.len > 255)
                return error.StaleS2ActorMaterial;
            var min: [2]i32 = @splat(std.math.maxInt(i32));
            var max: [2]i32 = @splat(std.math.minInt(i32));
            for (p.parts) |part| {
                if (part.word_offset != next_word or part.size[0] == 0 or part.size[0] > 128 or
                    part.size[1] == 0 or part.size[1] > 128) return error.StaleS2ActorMaterial;
                if (m.sheet) |sheet| {
                    const sample = part.native orelse return error.StaleS2ActorMaterial;
                    if (sample.page >= sheet.count or sample.clut >= (sheet.flags & 31) or
                        @as(u16, sample.uv[0]) + part.size[0] > 128 or @as(u16, sample.uv[1]) + part.size[1] > 128)
                        return error.StaleS2ActorMaterial;
                } else if (part.native != null) return error.StaleS2ActorMaterial;
                next_word += @as(u32, part.size[0]) * part.size[1];
                for (0..2) |axis| {
                    min[axis] = @min(min[axis], part.origin[axis]);
                    max[axis] = @max(max[axis], @as(i32, part.origin[axis]) + part.size[axis]);
                }
            }
            for (0..2) |axis| if (p.origin[axis] != min[axis] or p.size[axis] != max[axis] - min[axis])
                return error.StaleS2ActorMaterial;
        }
        if (next_word != m.word_count) return error.StaleS2ActorMaterial;
    }
};

pub const Loaded = struct {
    material: *const Material,
    bytes: []const u8,

    pub fn open(m: *const Material, bytes: []const u8) !Loaded {
        try m.validate();
        if (bytes.len != 2 * @as(usize, m.word_count) or !std.mem.eql(u8, &hash(bytes), &m.word_hash))
            return error.InvalidS2ActorWords;
        return .{ .material = m, .bytes = bytes };
    }

    /// On success caller owns bytes for the render visit.
    pub fn load(m: *const Material, io: std.Io, battle_dir: std.Io.Dir, allocator: std.mem.Allocator) !Loaded {
        try m.validate();
        var name: [96]u8 = undefined;
        const bytes = try battle_dir.readFileAlloc(io, try m.identity.filename(&name), allocator, .limited(2 * @as(usize, m.word_count) + 1));
        errdefer allocator.free(bytes);
        return open(m, bytes);
    }

    pub fn partWords(r: *const Loaded, piece: u8, index: usize) ![]const u8 {
        const p = try r.material.get(piece);
        if (index >= p.parts.len) return error.UnboundS2ActorPiece;
        const part = p.parts[index];
        const start = 2 * @as(usize, part.word_offset);
        const count = 2 * @as(usize, part.size[0]) * part.size[1];
        if (start > r.bytes.len or count > r.bytes.len - start) return error.InvalidS2ActorWords;
        return r.bytes[start..][0..count];
    }
};

pub fn hash(bytes: []const u8) Digest {
    var digest: Digest = undefined;
    Sha.hash(bytes, &digest, .{});
    return digest;
}

test "checked piece ID and signed origin do not alias another active bank" {
    const bytes = [_]u8{ 0x01, 0x80, 0x00, 0x00 };
    const id: Active = .{ .cid = 1, .lba = 91212, .extent = 0x100, .section = 0x80 };
    const m: Material = .{
        .identity = .{ .active = id },
        .source_bytes = id.extent,
        .source_hash = hash("test source"),
        .word_hash = hash(&bytes),
        .word_count = 2,
        .pieces = &.{.{
            .id = 23,
            .row = 0x30,
            .origin = .{ -2, 1 },
            .size = .{ 2, 1 },
            .parts = &.{.{ .origin = .{ -2, 1 }, .size = .{ 2, 1 }, .word_offset = 0, .flags = 0 }},
        }},
    };
    try m.checkActive(id);
    var unrelated = id;
    unrelated.cid = 80;
    try std.testing.expectError(error.StaleS2ActorMaterial, m.checkActive(unrelated));
    const asset = try Loaded.open(&m, &bytes);
    try std.testing.expectEqual([2]i16{ -2, 1 }, (try m.get(23)).origin);
    try std.testing.expectError(error.UnboundS2ActorPiece, asset.partWords(0, 0));
    try std.testing.expectEqualSlices(u8, &bytes, try asset.partWords(23, 0));
    try std.testing.expectError(error.InvalidS2ActorWords, Loaded.open(&m, &.{ 0x01, 0, 0, 0 }));
}

test "original offsets and palette/page aliases are optional together, not guessed from size" {
    const id: Active = .{ .cid = 1, .lba = 91212, .extent = 0x100, .section = 0x80 };
    var part = [_]Part{.{ .origin = .{ -2, 1 }, .size = .{ 2, 1 }, .word_offset = 0, .flags = 0, .native = .{ .uv = .{ 72, 80 }, .page = 1, .clut = 1 } }};
    const pieces = [_]Piece{.{ .id = 23, .row = 0x30, .origin = .{ -2, 1 }, .size = .{ 2, 1 }, .parts = &part }};
    var m = Material{ .identity = .{ .active = id }, .source_bytes = id.extent, .source_hash = hash("test source"), .word_hash = hash("test word"), .word_count = 2, .pieces = &pieces, .sheet = .{ .count = 2, .flags = 0x22 } };
    try m.validate();
    part[0].native.?.clut = 2;
    try std.testing.expectError(error.StaleS2ActorMaterial, m.validate());
    part[0].native.?.clut = 1;
    part[0].native.?.page = 2;
    try std.testing.expectError(error.StaleS2ActorMaterial, m.validate());
    part[0].native.?.page = 1;
    part[0].native.?.uv[0] = 127;
    try std.testing.expectError(error.StaleS2ActorMaterial, m.validate());
    part[0].native.?.uv[0] = 72;
    m.sheet = null;
    try std.testing.expectError(error.StaleS2ActorMaterial, m.validate());
    part[0].native = null;
    try m.validate();
}
