//! Normal producer for the shared EVEFFECT material loaded by original
//! 80092F0C..80092F18 and used by A48. No original code or VRAM dump is shipped.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const gfx = @import("s2_duels.zig");
const rgba_png = @import("compiler_shared").rgba_png;
const color = @import("compiler_shared").ps1_color;
const us_release = @import("s2_release.zig").north_america_1_0_profile;
const wire = @import("s2_program_args").effect_art;

const base = wire.source_base;
const original_path = "CDROM/240_EVEN/EVEFFECT.BIN";

fn entry(entries: []const catalog.CatalogEntry) !?catalog.CatalogEntry {
    var found: ?catalog.CatalogEntry = null;
    for (entries) |row| {
        const same_name = std.ascii.eqlIgnoreCase(std.fs.path.basename(row.path), "EVEFFECT.BIN");
        if (!same_name and (row.dir or row.lba != wire.source_lba or row.size != wire.source_bytes)) continue;
        if (!same_name or row.dir or row.lba != wire.source_lba or row.size != wire.source_bytes or found != null or
            !std.mem.eql(u8, row.path, original_path)) return error.InvalidS2ActorEffectExtent;
        found = row;
    }
    return found;
}

// BOOT/SLUS evidence proves the physical extent, completed read and first
// pointer published to the resident field manager. CPU RAM 801D0C50 is not
// VRAM, and the cold per-actor +4C effect pointer is independently zeroed.
pub fn verifyLoad(boot: []const u8, slus: []const u8) !void {
    const exe_load = us_release.boot_load_addr;
    if (boot.len != 296484 or slus.len != us_release.boot_size or !std.mem.eql(u8, slus[0..8], "PS-X EXE") or
        std.mem.readInt(u32, slus[0x18..0x1c], .little) != exe_load or
        std.mem.readInt(u32, slus[0x1c..0x20], .little) != us_release.boot_size - 0x800)
        return error.InvalidS2ActorEffectLoad;
    const Word = struct { offset: usize, bits: u32 };
    const boot_checks = [_]Word{
        // BOOT's actual startup invokes its cold resident-asset owner.
        .{ .offset = 0x05c0, .bits = 0x0c057e5e },
        .{ .offset = 0x05c4, .bits = 0x00000000 },
        // 8015F978: load the descriptor at 80184B94 to 801D0C50,
        // then independently poll the native read until completion.
        .{ .offset = 0x1d40, .bits = 0x3c148018 },
        .{ .offset = 0x1d50, .bits = 0x3c128007 },
        .{ .offset = 0x1d54, .bits = 0x3652a67c },
        .{ .offset = 0x1d5c, .bits = 0x3c118007 },
        .{ .offset = 0x1d60, .bits = 0x3631a788 },
        .{ .offset = 0x1d68, .bits = 0x12000005 },
        .{ .offset = 0x1d6c, .bits = 0x26844b94 },
        .{ .offset = 0x1d80, .bits = 0xae72626c },
        .{ .offset = 0x1d84, .bits = 0x3c05801d },
        .{ .offset = 0x1d88, .bits = 0x0240f809 },
        .{ .offset = 0x1d8c, .bits = 0x34a50c50 },
        .{ .offset = 0x1d98, .bits = 0xae71626c },
        .{ .offset = 0x1d9c, .bits = 0x0220f809 },
        .{ .offset = 0x1da0, .bits = 0x00002021 },
        .{ .offset = 0x1da4, .bits = 0x14400003 },

        .{ .offset = 0x26f44, .bits = wire.source_bytes },
        .{ .offset = 0x26f48, .bits = wire.source_lba },
    };
    for (boot_checks) |check| {
        if (std.mem.readInt(u32, boot[check.offset..][0..4], .little) != check.bits)
            return error.InvalidS2ActorEffectLoad;
    }
    const resident_checks = [_]Word{
        // Original field manager reads the first bank pointer, not an atlas
        // address assigned by the portable renderer.
        .{ .offset = 0x80092f0c, .bits = 0x3c02801d },
        .{ .offset = 0x80092f10, .bits = 0x8c420c50 },
        .{ .offset = 0x80092f18, .bits = 0xae2202c8 },
        // Actor constructor clears the physical +4C effect pointer.
        .{ .offset = 0x80095720, .bits = 0x8ce202c4 },
        .{ .offset = 0x80095728, .bits = 0x00c21021 },
        .{ .offset = 0x8009572c, .bits = 0xac40004c },
        // Resident dispatch[48] -> effect-bank sprite allocator -> actor +4C.
        .{ .offset = 0x800eccd0, .bits = 0x800a92b8 },
        .{ .offset = 0x800a93d0, .bits = 0x8e8402c8 },
        .{ .offset = 0x800a93d4, .bits = 0x0c01dcef },
        .{ .offset = 0x800a93e4, .bits = 0xae42004c },
    };
    for (resident_checks) |check| {
        const off = 0x800 + check.offset - exe_load;
        if (std.mem.readInt(u32, slus[off..][0..4], .little) != check.bits)
            return error.InvalidS2ActorEffectLoad;
    }
}

test "original BOOT and SLUS bind the actor-effect loader, not an adjacent extent" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const boot_path = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_EFFECT_BOOT") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    const slus_path = try t.environ.getAlloc(a, "SUIKODEN_TEST_S2_EFFECT_SLUS");
    const cwd = std.Io.Dir.cwd();
    const boot = try cwd.readFileAlloc(t.io, boot_path, a, .limited(296484 + 1));
    const slus = try cwd.readFileAlloc(t.io, slus_path, a, .limited(us_release.boot_size + 1));
    try verifyLoad(boot, slus);
    boot[0x26f48] ^= 1; // same BOOT dispatcher, wrong physical extent
    try t.expectError(error.InvalidS2ActorEffectLoad, verifyLoad(boot, slus));
    boot[0x26f48] ^= 1;
    try t.expectError(error.InvalidS2ActorEffectLoad, verifyLoad(boot, slus[0 .. slus.len - 1]));
}

pub fn acquire(io: std.Io, a: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, field_dir: std.Io.Dir) !?wire.Material {
    const row = (try entry(entries)) orelse return null;
    const raw = try image.extract(io, a, row.lba, row.size);
    defer a.free(raw);
    const result = try project(a, raw);
    defer a.free(result.png);
    try field_dir.writeFile(io, .{ .sub_path = wire.filename, .data = result.png });
    return result.material;
}

pub const Projection = struct { material: wire.Material, png: []const u8 };

/// The output lists retain only pieces reached by the twelve A48 presets.
pub fn project(a: std.mem.Allocator, raw: []const u8) !Projection {
    if (raw.len != wire.source_bytes or !std.mem.eql(u8, &catalog.sha256Hex(raw), wire.source_sha256))
        return error.InvalidS2ActorEffectSource;
    const sec = try ptr(raw, 0, 32);
    var src = try gfx.parseRelocatedSection(a, raw, base, sec);
    defer src.deinit(a);
    if (src.is_8bpp or src.pages.len != 1 or src.cluts_16.len != 4 or src.pieces.len != wire.source_pieces or src.anim_count != 14)
        return error.InvalidS2ActorEffectSource;
    const ftable = try ptr(raw, sec + 28, @as(usize, src.anim_count) * 8);
    var used: [wire.source_pieces]bool = @splat(false);
    var presets: [wire.preset_count]wire.Preset = undefined;
    var presets_ready: usize = 0;
    errdefer for (presets[0..presets_ready]) |p| a.free(p.frames);
    for (&presets, 0..) |*dst, id| {
        const f = ftable + id * 8;
        const count = std.mem.readInt(u16, raw[f..][0..2], .little);
        if (count == 0 or count > 32) return error.InvalidS2ActorEffectSource;
        const first = try ptr(raw, f + 4, @as(usize, count) * 4);
        const frames = try a.alloc(wire.Frame, count);
        errdefer a.free(frames);
        for (frames, 0..) |*frame, i| {
            const o = first + i * 4;
            if (raw[o] >= used.len or raw[o + 1] == 0) return error.InvalidS2ActorEffectSource;
            frame.* = .{ .piece = raw[o], .ticks = raw[o + 1], .flags = raw[o + 2], .argument = raw[o + 3] };
            used[frame.piece] = true;
        }
        dst.* = .{ .source = @intCast(id), .attributes = raw[f + 2 ..][0..2].*, .frames = frames };
        presets_ready += 1;
    }
    const pieces = try a.alloc(wire.Piece, std.mem.count(bool, &used, &.{true}));
    errdefer a.free(pieces);
    var cursor: usize = 0;
    errdefer for (pieces[0..cursor]) |p| a.free(p.parts);

    const pixels = try a.alloc(rgba_png.Pixel, @as(usize, wire.atlas_width) * wire.atlas_height);
    defer a.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 0 });
    var atlas: AtlasCursor = .{};
    for (used, 0..) |keep, id| {
        if (!keep) continue;
        const source_parts = src.pieces[id];
        const parts = try a.alloc(wire.Part, source_parts.len);
        errdefer a.free(parts);
        for (parts, source_parts) |*part, sp| {
            if (sp.page_idx != 0) return error.InvalidS2ActorEffectSource;
            const rect = try atlas.reserve(sp.width, sp.height);
            var has_stp = false;
            for (0..sp.height) |py| for (0..sp.width) |px| {
                has_stp = has_stp or (try src.samplePartWord(sp, px, py)) & 0x8000 != 0;
            };
            const additive = if (has_stp) try atlas.reserve(sp.width, sp.height) else null;
            for (0..sp.height) |py| for (0..sp.width) |px| {
                const word = try src.samplePartWord(sp, px, py);
                if (word == 0) continue;
                // All A48 constructors set object flags 0x40, emitting a
                // 0x2E primitive at 80078400; ctor+16=1 -> ABR1 (80078660).
                // GPU texel STP then splits actual B+F from ordinary replace.
                const dst = if (word & 0x8000 != 0) additive.? else rect;
                const at = (@as(usize, dst.y) + py) * wire.atlas_width + dst.x + px;
                pixels[at] = color.rgba(word, false);
            };
            part.* = .{
                .rect = rect,
                .additive = additive,
                .dx = sp.dx,
                .dy = sp.dy,
                .source_uv = .{ sp.u, sp.v },
                .clut = sp.clut_idx,
                .source_flags = sp.source_flags,
                .has_stp = has_stp,
            };
        }
        pieces[cursor] = .{ .source = @intCast(id), .parts = parts };
        cursor += 1;
    }
    if (atlas.y + atlas.row_height != wire.atlas_height) return error.InvalidS2ActorEffectSource;
    const png = try rgba_png.encode(a, wire.atlas_width, wire.atlas_height, pixels);
    errdefer a.free(png);
    const out: wire.Material = .{
        .width = wire.atlas_width,
        .height = wire.atlas_height,
        .presets = presets,
        .pieces = pieces,
        .atlas_sha256 = catalog.sha256Hex(png),
    };
    try out.verifyAtlas(png);
    return .{ .material = out, .png = png };
}

const AtlasCursor = struct {
    x: u16 = 0,
    y: u16 = 0,
    row_height: u16 = 0,

    fn reserve(self: *AtlasCursor, w: u16, h: u16) !wire.Rect {
        if (self.x + w > wire.atlas_width) {
            self.x = 0;
            self.y += self.row_height;
            self.row_height = 0;
        }
        if (self.y + h > wire.atlas_height) return error.InvalidS2ActorEffectSource;
        const rect: wire.Rect = .{ .x = self.x, .y = self.y, .w = w, .h = h };
        self.x += w;
        self.row_height = @max(self.row_height, h);
        return rect;
    }
};

fn ptr(raw: []const u8, at: usize, size: usize) !usize {
    if (at > raw.len or raw.len - at < 4) return error.InvalidS2ActorEffectSource;
    const p = std.mem.readInt(u32, raw[at..][0..4], .little);
    if (p < base or p - base > raw.len or raw.len - (p - base) < size) return error.InvalidS2ActorEffectSource;
    return p - base;
}

test "EVEFFECT needs a unique real extent not just same name" {
    const t = std.testing;
    const right: catalog.CatalogEntry = .{ .path = original_path, .lba = wire.source_lba, .size = wire.source_bytes };
    var bad = right;
    bad.lba += 1;
    try t.expectEqual(right, (try entry(&.{right})).?);
    try t.expect((try entry(&.{})) == null);
    var alias = right;
    alias.path = "CDROM/X/EVEFFECT.BIN";
    try t.expectError(error.InvalidS2ActorEffectExtent, entry(&.{alias}));
    try t.expectError(error.InvalidS2ActorEffectExtent, entry(&.{bad}));
    try t.expectError(error.InvalidS2ActorEffectExtent, entry(&.{ right, right }));
    try t.expectError(error.InvalidS2ActorEffectSource, project(t.allocator, "EVEFFECT.BIN"));
}

test "original EVEFFECT publishes source-backed preset pixels and rejects changed metadata or atlas" {
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_EFFECT_SOURCE") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    const data = try std.Io.Dir.cwd().readFileAlloc(t.io, source, a, .limited(wire.source_bytes + 1));
    const result = try project(a, data);
    try t.expect(result.material.spriteEligible(2) and result.material.spriteEligible(3));
    try t.expect(result.material.preset(2).?.looping());
    try t.expectEqual(@as(u8, 4), result.material.preset(3).?.frames[0].piece);
    try t.expectEqual(@as(i16, -13), result.material.piece(4).?.parts[1].dy);
    var wrong = result.material;
    const wrong_frames = try a.dupe(wire.Frame, result.material.presets[2].frames);
    wrong_frames[0].ticks += 1;
    wrong.presets[2].frames = wrong_frames;
    try t.expectError(error.InvalidS2ActorEffectMetadata, wrong.validate());
    const modified = try a.dupe(u8, result.png);
    modified[26] ^= 1;
    try t.expectError(error.InvalidS2ActorEffectAtlas, result.material.verifyAtlas(modified));
    data[data.len - 1] ^= 1;
    try t.expectError(error.InvalidS2ActorEffectSource, project(a, data));
}
