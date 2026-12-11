//! Portable projection of the original field EVEFFECT section. This is an
//! atlas/animation resource, not proof of an effect's live actor ownership,
//! native packet blending, animation update timing, or host rendering.
const std = @import("std");

pub const path = "field/s2_actor_effects.png";
pub const filename = "s2_actor_effects.png";
pub const source_lba: u32 = 118712;
pub const source_bytes: u32 = 5580;
pub const source_base: u32 = 0x801d0c50;
pub const source_sha256 = "080cd6360bab4b8d9ca4c88125400de390feed89b3a727b32b18fcf47c57e3f2";
pub const atlas_width: u16 = 256;
pub const preset_count = 12;
pub const source_pieces = 74;
pub const metadata_sha256 = "f4338bc39dae85a7761d09b05344393ad7a9117fa2fe2cd5ab8858875e429e51";
pub const pixels_sha256 = "f86a4b987e861313e1d0fbbaf185bbcbf78e79cef3c5a61e35ed561a6c5ea657";
pub const atlas_height: u16 = 136;

const Sha = std.crypto.hash.sha2.Sha256;
pub const Rect = struct { x: u16, y: u16, w: u16, h: u16 };
pub const Frame = struct { piece: u8, ticks: u8, flags: u8, argument: u8 };
pub const Preset = struct {
    source: u8,
    attributes: [2]u8,
    frames: []const Frame,

    pub fn looping(self: Preset) bool {
        return self.attributes[0] == 1 and self.attributes[1] == 0;
    }
};

pub const Part = struct {
    rect: Rect, // ordinary texels in the first sprite pass
    additive: ?Rect = null, // original STP texels; true A48 ABR1 is B+F
    dx: i16,
    dy: i16,
    source_uv: [2]u8,
    clut: u8,
    source_flags: u8,
    has_stp: bool,
};
pub const Piece = struct {
    source: u8,
    parts: []const Part, // native source order; an authored empty piece remains empty
};

pub const Material = struct {
    atlas_sha256: [64]u8,
    width: u16,
    height: u16,
    presets: [preset_count]Preset,
    pieces: []const Piece,

    pub fn preset(self: *const Material, id: u8) ?*const Preset {
        return if (id < self.presets.len) &self.presets[id] else null;
    }

    pub fn piece(self: *const Material, id: u8) ?*const Piece {
        for (self.pieces) |*p| if (p.source == id) return p;
        return null;
    }

    /// The normalized source art always exists for all 12 presets. Native
    /// mirrored UV edge accommodation is outside a plain unmirrored sprite
    /// draw; holding that geometry is distinct from the STP texel bit, which
    /// is only relevant when original primitive flags enable blending.
    pub fn spriteEligible(self: *const Material, id: u8) bool {
        const p = self.preset(id) orelse return false;
        for (p.frames) |frame| {
            const draw = self.piece(frame.piece) orelse return false;
            for (draw.parts) |part| if (part.source_flags != 0) return false;
        }
        return true;
    }

    /// Hash independent of Zig layout, pointer identity, ZON spelling and PNG
    /// bytes. Project exactly the canonical source-derived record sequence.
    pub fn metadataDigest(self: *const Material) [64]u8 {
        var h = Sha.init(.{});
        put16(&h, self.width);
        put16(&h, self.height);
        put16(&h, @intCast(self.pieces.len));
        for (self.presets) |p| {
            h.update(&.{ p.source, p.attributes[0], p.attributes[1] });
            put16(&h, @intCast(p.frames.len));
            for (p.frames) |f| h.update(&.{ f.piece, f.ticks, f.flags, f.argument });
        }
        for (self.pieces) |piece_row| {
            h.update(&.{piece_row.source});
            put16(&h, @intCast(piece_row.parts.len));
            for (piece_row.parts) |p| {
                for ([_]u16{ p.rect.x, p.rect.y, p.rect.w, p.rect.h, @bitCast(p.dx), @bitCast(p.dy) }) |v| put16(&h, v);
                h.update(&.{ p.source_uv[0], p.source_uv[1], p.clut, p.source_flags, @intFromBool(p.has_stp) });
                const blend = p.additive orelse Rect{ .x = 0, .y = 0, .w = 0, .h = 0 };
                for ([_]u16{ blend.x, blend.y, blend.w, blend.h }) |v| put16(&h, v);
            }
        }
        return std.fmt.bytesToHex(h.finalResult(), .lower);
    }

    pub fn validate(self: *const Material) !void {
        if (self.width != atlas_width or self.height != atlas_height or self.pieces.len == 0 or self.pieces.len > source_pieces)
            return error.InvalidS2ActorEffectMaterial;
        for (self.atlas_sha256) |c| if (!(c >= '0' and c <= '9') and !(c >= 'a' and c <= 'f')) return error.InvalidS2ActorEffectMaterial;
        var used: [source_pieces]bool = @splat(false);
        for (self.presets, 0..) |p, i| {
            if (p.source != i or p.frames.len == 0 or p.frames.len > 32 or p.attributes[0] > 1 or p.attributes[1] != 0)
                return error.InvalidS2ActorEffectMaterial;
            for (p.frames) |f| {
                if (f.ticks == 0 or f.piece >= used.len) return error.InvalidS2ActorEffectMaterial;
                used[f.piece] = true;
            }
        }
        var prev: ?u8 = null;
        for (self.pieces) |p| {
            if (p.source >= used.len or !used[p.source] or p.parts.len > 8 or (prev != null and prev.? >= p.source))
                return error.InvalidS2ActorEffectMaterial;
            used[p.source] = false;
            prev = p.source;
            for (p.parts) |part| {
                const r = part.rect;
                if (r.w == 0 or r.h == 0 or @as(u32, r.x) + r.w > self.width or @as(u32, r.y) + r.h > self.height or
                    @as(u32, part.source_uv[0]) + r.w > 128 or @as(u32, part.source_uv[1]) + r.h > 128 or
                    part.clut >= 4 or part.source_flags & ~@as(u8, 3) != 0 or
                    part.has_stp != (part.additive != null)) return error.InvalidS2ActorEffectMaterial;
                if (part.additive) |q| {
                    if (q.w != r.w or q.h != r.h or @as(u32, q.x) + q.w > self.width or @as(u32, q.y) + q.h > self.height)
                        return error.InvalidS2ActorEffectMaterial;
                    if (r.x < @as(u32, q.x) + q.w and q.x < @as(u32, r.x) + r.w and r.y < @as(u32, q.y) + q.h and q.y < @as(u32, r.y) + r.h)
                        return error.InvalidS2ActorEffectMaterial;
                }
            }
        }
        for (used) |missing| if (missing) return error.InvalidS2ActorEffectMaterial;
        const digest = self.metadataDigest();
        if (!std.mem.eql(u8, &digest, metadata_sha256)) return error.InvalidS2ActorEffectMetadata;
    }

    /// Authenticate both the claimed PNG bytes and the original-source pixel
    /// projection. The normalized encoder writes a single IDAT and uses only
    /// filter zero; do not accept a re-digested replacement image.
    pub fn verifyAtlas(self: *const Material, png: []const u8) !void {
        try self.validate();
        var tag: [32]u8 = undefined;
        Sha.hash(png, &tag, .{});
        const hex = std.fmt.bytesToHex(tag, .lower);
        if (!std.mem.eql(u8, &hex, &self.atlas_sha256) or png.len > 1024 * 1024 or png.len < 8 or
            !std.mem.eql(u8, png[0..8], "\x89PNG\r\n\x1a\n")) return error.InvalidS2ActorEffectAtlas;
        var rest = png[8..];
        const head = try chunk(&rest, "IHDR");
        if (head.len != 13 or std.mem.readInt(u32, head[0..4], .big) != self.width or
            std.mem.readInt(u32, head[4..8], .big) != self.height or
            !std.mem.eql(u8, head[8..], &.{ 8, 6, 0, 0, 0 })) return error.InvalidS2ActorEffectAtlas;
        const payload = try chunk(&rest, "IDAT");
        if ((try chunk(&rest, "IEND")).len != 0 or rest.len != 0) return error.InvalidS2ActorEffectAtlas;
        var input = std.Io.Reader.fixed(payload);
        const flate = std.compress.flate;
        var window: [flate.max_window_len]u8 = undefined;
        var stream = flate.Decompress.init(&input, .zlib, &window);
        var rows = Sha.init(.{});
        var row: [atlas_width * 4]u8 = undefined;
        for (0..self.height) |_| {
            if ((try stream.reader.takeByte()) != 0) return error.InvalidS2ActorEffectAtlas;
            try stream.reader.readSliceAll(&row);
            rows.update(&row);
        }
        if (stream.reader.takeByte()) |_| return error.InvalidS2ActorEffectAtlas else |err| {
            if (err != error.EndOfStream or input.bufferedLen() != 0) return error.InvalidS2ActorEffectAtlas;
        }
        const pixel_tag = std.fmt.bytesToHex(rows.finalResult(), .lower);
        if (!std.mem.eql(u8, &pixel_tag, pixels_sha256)) return error.InvalidS2ActorEffectPixels;
    }
};

fn put16(h: *Sha, v: u16) void {
    var b: [2]u8 = undefined;
    std.mem.writeInt(u16, &b, v, .little);
    h.update(&b);
}

fn chunk(rest: *[]const u8, expected: *const [4]u8) ![]const u8 {
    if (rest.len < 12) return error.InvalidS2ActorEffectAtlas;
    const len = std.mem.readInt(u32, rest.*[0..4], .big);
    if (len > rest.len - 12 or !std.mem.eql(u8, rest.*[4..8], expected)) return error.InvalidS2ActorEffectAtlas;
    const end = 8 + @as(usize, len);
    if (std.hash.Crc32.hash(rest.*[4..end]) != std.mem.readInt(u32, rest.*[end..][0..4], .big))
        return error.InvalidS2ActorEffectAtlas;
    const result = rest.*[8..end];
    rest.* = rest.*[end + 4 ..];
    return result;
}
