//! Project the qualified ordinary source material. The authored
//! geometry is already owned by Ground. No synthesized preview or raster.
const std = @import("std");
const lz = @import("s2_lzss.zig");
const ps = @import("ps1_reader.zig");
const wire = @import("s2_ordinary_formations").backdrop;

const Source = struct {
    data: []const u8,
    base: u32,

    fn span(s: Source, off: usize, size: usize) ![]const u8 {
        if (off > s.data.len or size > s.data.len - off) return error.UnboundS2BackdropSource;
        return s.data[off..][0..size];
    }
    fn pointer(s: Source, at: usize) !usize {
        const p = try ps.readU32(s.data, at);
        if (p & 3 != 0) return error.UnboundS2BackdropSource;
        return ps.toOffset(s.base, p, s.data.len);
    }
};
fn append(a: std.mem.Allocator, out: *std.ArrayList(u8), source: usize, bytes: []const u8) !wire.Span {
    const off: u32 = @intCast(out.items.len);
    try out.appendSlice(a, bytes);
    return .{ .source = @intCast(source), .offset = off, .bytes = @intCast(bytes.len) };
}

fn texture(a: std.mem.Allocator, s: Source, section: usize, out: *std.ArrayList(u8)) !wire.Texture {
    const header = try s.span(section, 36);
    const w = std.mem.readInt(u16, header[0..2], .little);
    const h = std.mem.readInt(u16, header[2..4], .little);
    const flags = header[5];
    if (w == 0 or h == 0 or w > 64 or h > 64 or header[4] == 0 or header[4] > 32 or flags & 31 == 0 or
        (flags & 0xe0 != 0x20 and flags & 0xe0 != 0x80)) return error.UnboundS2BackdropSource;
    const four = flags & 0x20 != 0;
    const pages = try a.alloc(wire.Resource, header[4]);
    const cluts = try a.alloc(wire.Resource, flags & 31);
    const page_ids = try s.span(try s.pointer(section + 8), pages.len);
    const clut_ids = try s.span(try s.pointer(section + 12), cluts.len);
    const page_table = try s.pointer(section + 16);
    const clut_table = try s.pointer(section + 20);
    for (pages, page_ids, 0..) |*p, id, i| {
        const offset = try s.pointer(page_table + 4 * i);
        const decoded = try lz.decodeContainer(a, s.data, offset);
        defer a.free(decoded.output);
        if (decoded.mode != 0 or decoded.output.len != @as(usize, if (four) 8192 else 16384))
            return error.UnboundS2BackdropSource;
        p.* = .{ .span = try append(a, out, offset, decoded.output), .source_id = id };
    }
    for (cluts, clut_ids, 0..) |*c, id, i| {
        const offset = try s.pointer(clut_table + 4 * i);
        c.* = .{ .span = try append(a, out, offset, try s.span(offset, if (four) 32 else 512)), .source_id = id };
    }
    const tile_at = try s.pointer(section + 24);
    const cell_at = try s.pointer(section + 32);
    if (cell_at <= tile_at or cell_at - tile_at > 1024 or (cell_at - tile_at) & 3 != 0)
        return error.UnboundS2BackdropSource;
    const tiles = try append(a, out, tile_at, try s.span(tile_at, cell_at - tile_at));
    const cells = try append(a, out, cell_at, try s.span(cell_at, @as(usize, w) * h));
    return .{ .section = @intCast(section), .width = w, .height = h, .flags = flags, .pages = pages, .cluts = cluts, .tiles = tiles, .cells = cells };
}

fn decoration(a: std.mem.Allocator, s: Source, bg: u32) !?wire.Decoration {
    if (try ps.readU32(s.data, bg + 4) == 0) return null;
    const group = try s.pointer(bg + 4);
    const sprite_section = try s.pointer(group);
    const list = try s.pointer(group + 12);
    const count = (try s.span(list, 1))[0];
    if (count == 0 or count > 24) return error.UnboundS2BackdropSource;
    const placements = try a.alloc(wire.Placement, count);
    const start = try s.pointer(list + 4);
    for (placements, 0..) |*p, i| {
        const off = start + i * 12;
        const row = try s.span(off, 12);
        p.* = .{
            .source = @intCast(off),
            .flags = row[0],
            .sequence = row[1],
            .raw04 = std.mem.readInt(u16, row[4..6], .little),
            .raw_06_0a = .{
                std.mem.readInt(i16, row[6..8], .little),
                std.mem.readInt(i16, row[8..10], .little),
                std.mem.readInt(i16, row[10..12], .little),
            },
        };
    }
    return .{ .group = @intCast(group), .sprite_section = @intCast(sprite_section), .list = @intCast(list), .placements = placements };
}

const Routine = enum { initializer, terrain, secondary };

fn jumpAddress(word: u32) u32 {
    return 0x80000000 | ((word & 0x03ffffff) << 2);
}
fn call(source: Source, pc: usize) !usize {
    const word = try ps.readU32(source.data, pc);
    if (word >> 26 != 3) return error.UnboundS2BackdropSource;
    return ps.toOffset(source.base, jumpAddress(word), source.data.len);
}

/// Hash the ordinary initializer and two whole resolver routines, ignoring
/// relocated scratch stores and normalizing internal unconditional jumps.
/// Initializer call operands are followed and independently authenticated.
fn matchesRoutine(source: Source, pc: usize, kind: Routine) !bool {
    const size: usize = switch (kind) {
        .initializer => 0xcc,
        .terrain => 0x34c,
        .secondary => 0x234,
    };
    const expected = switch (kind) {
        .initializer => "bc7f8d11b5a0d37727b2e51d0f93fcc3b424d9c45b2e54cf338b684c470f9596",
        .terrain => "67de1e48300606cb2ec7276fc473a72a719623796fc50f389822848d00574712",
        .secondary => "679c023554e6266e7bafcd7baed54efb608e147665e20776098403c5be026cbf",
    };
    const input = try source.span(pc, size);
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    for (0..size / 4) |i| {
        const offset = i * 4;
        var word = try ps.readU32(input, offset);
        switch (kind) {
            .initializer => {
                if (offset == 0x20) word &= 0xffff0000;
                if (word >> 26 == 3) word &= 0xfc000000;
            },
            .terrain => {
                switch (offset) {
                    0x124, 0x14c, 0x19c, 0x200 => word &= 0xffff0000,
                    else => {},
                }
                if (word >> 26 == 2) {
                    const target = try ps.toOffset(source.base, jumpAddress(word), source.data.len);
                    if (target < pc or target - pc >= size) return false;
                    word = (word & 0xfc000000) | @as(u32, @intCast(target - pc));
                }
            },
            .secondary => switch (offset) {
                0xc4, 0xec, 0x1d0 => word &= 0xffff0000,
                else => {},
            },
        }
        var encoded: [4]u8 = undefined;
        std.mem.writeInt(u32, &encoded, word, .little);
        hash.update(&encoded);
    }
    return std.mem.eql(u8, &std.fmt.bytesToHex(hash.finalResult(), .lower), expected);
}

fn certifyCells(source: Source, bg: u32, secondary: wire.Texture) !?wire.NativeCells {
    const header = try source.span(secondary.section, 38);
    const count = header[36];
    if (header[37] != 32 or @as(u32, count) * 4 != secondary.tiles.bytes) return null;
    // 800BADE8..800BAE1C binds bg+20[0] as the area's battle callback.
    const ptr = try source.pointer(bg + 20);
    const callback = try source.pointer(ptr);
    const init = try call(source, callback + 0x44);
    if (!try matchesRoutine(source, init, .initializer)) return null;
    const terrain = try call(source, init + 0x2c);
    const other = try call(source, init + 0x84);
    if (other != try call(source, init + 0xac) or !try matchesRoutine(source, terrain, .terrain) or
        !try matchesRoutine(source, other, .secondary)) return null;
    return .{
        .callback_code = source.base + @as(u32, @intCast(callback)),
        .initializer_code = source.base + @as(u32, @intCast(init)),
        .terrain_code = source.base + @as(u32, @intCast(terrain)),
        .secondary_code = source.base + @as(u32, @intCast(other)),
        .secondary_count = count,
        .secondary_edge = header[37],
    };
}

pub fn produce(arena: std.mem.Allocator, io: std.Io, battle_dir: std.Io.Dir, data: []const u8, base: u32, region: u8, area: u8, ground: @import("s2_ordinary_formations").Ground) !?wire.Material {
    const bg = ground.source;
    if (base != 0x8010dc50 or (ps.readU32(data, bg) catch return null) != 0x51) return null;
    var source_digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &source_digest, .{});
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(arena);
    const m = project(arena, data, base, region, area, bg, source_digest, &bytes) catch |err| {
        if (err == error.OutOfMemory) return err;
        // This additive material has no fallback. An unsupported ground
        // must not erase or block its independently admitted numerical rules.
        return null;
    };
    // View-only metadata must agree with its already admitted geometry before
    // writing any payload. A mismatched optional view is absent, not a reason
    // to reject the enclosing source formation later in Catalog.validate.
    m.checkGround(ground.source, ground.width, ground.height) catch return null;
    var path: [64]u8 = undefined;
    try battle_dir.writeFile(io, .{ .sub_path = try m.filename(&path), .data = bytes.items });
    return m;
}

fn actorPages(s: Source, bg: u32, terrain: wire.Texture, secondary: wire.Texture, d: ?wire.Decoration) !?wire.layout.Prefix {
    const flags = try ps.readU32(s.data, bg);
    // C6B5C may enqueue an extra secondary at flag 2. No stage other
    // than the certified ordinary 0x51 queue may use this prefix.
    if (flags != 0x51) return null;
    const decorator: ?wire.layout.Sheet = if (d) |placement| header: {
        const bytes = try s.span(placement.sprite_section, 6);
        break :header .{ .count = bytes[4], .flags = bytes[5] };
    } else null;
    const prefix: wire.layout.Prefix = .{
        .terrain = .{ .count = @intCast(terrain.pages.len), .flags = terrain.flags },
        .secondary = .{ .count = @intCast(secondary.pages.len), .flags = secondary.flags },
        .decoration = decorator,
    };
    _ = try prefix.open();
    return prefix;
}

fn project(arena: std.mem.Allocator, data: []const u8, base: u32, region: u8, area: u8, bg: u32, source_digest: [32]u8, bytes: *std.ArrayList(u8)) !wire.Material {
    const s = Source{ .data = data, .base = base };
    const terrain = try texture(arena, s, try s.pointer(bg + 8), bytes);
    const secondary = try texture(arena, s, try s.pointer(bg + 16), bytes);
    const dec = try decoration(arena, s, bg);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes.items, &digest, .{});
    const native_cells = certifyCells(s, bg, secondary) catch null;
    const native_topology = if (native_cells) |proof|
        @import("s2_battle_topology.zig").certify(data, base, bg, proof.callback_code, proof.initializer_code, terrain.width, terrain.height) catch null
    else
        null;
    const native_secondary = if (native_cells) |proof|
        @import("s2_battle_topology.zig").certifySecondary(data, base, proof.callback_code, secondary) catch null
    else
        null;
    const m = wire.Material{
        .region = region,
        .area = area,
        .source = bg,
        .width = terrain.width,
        .height = terrain.height,
        .flags = try ps.readU32(data, bg),
        .terrain = terrain,
        .secondary = secondary,
        .decoration = dec,
        .bytes = @intCast(bytes.items.len),
        .digest = digest,
        .source_digest = source_digest,
        .native_cells = native_cells,
        .native_topology = native_topology,
        .native_secondary = native_secondary,
        .actor_pages = if (native_topology != null) actorPages(s, bg, terrain, secondary, dec) catch null else null,
        .native_light = if (native_topology != null and native_cells != null) @import("s2_battle_light.zig").read(data, base, bg, native_cells.?.initializer_code) catch null else null,
    };
    _ = try wire.Ready.open(&m, bytes.items);
    return m;
}
