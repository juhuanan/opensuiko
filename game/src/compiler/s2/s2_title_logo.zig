//! US Suikoden II Konami startup logo (`CDROM/270_BOOT/KNMLOGO.BIN`)
//! 320x240 BGR555 plane decoder & exporter.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const lz = @import("compiler_shared").s2_lzss;
const zon_fmt = @import("compiler_shared").zon_fmt;

pub const width = 320;
pub const height = 240;
pub const plane_bytes = width * height * 2;
pub const disc_path = "CDROM/270_BOOT/KNMLOGO.BIN";
pub const expected_lba: u32 = 121740;
pub const expected_size: u64 = 34324;

const base: u32 = 0x8010dc50;
const tile = 128;

const Quad = struct { object: u3, x: i16, y: i16, u: u8 = 0, width: u8 = 128 };
const quads = [6]Quad{
    .{ .object = 0, .x = -160, .y = -120 },
    .{ .object = 1, .x = -32, .y = -120 },
    .{ .object = 2, .x = -160, .y = 8 },
    .{ .object = 3, .x = -32, .y = 8 },
    .{ .object = 4, .x = 96, .y = -120, .width = 64 },
    .{ .object = 4, .x = 96, .y = 8, .u = 64, .width = 64 },
};

fn u32at(data: []const u8, off: usize) !u32 {
    if (off > data.len or data.len - off < 4) return error.InvalidLogoWorker;
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

fn pointer(data: []const u8, off: usize, size: usize) !usize {
    const addr = try u32at(data, off);
    if (addr < base or addr & 3 != 0) return error.InvalidLogoWorker;
    const at = addr - base;
    if (at > data.len or size > data.len - at) return error.InvalidLogoWorker;
    return at;
}

fn verify(data: []const u8) !void {
    const steps = [_]u32{ 0x124, 0x224, 0x254, 0x2c0, 0x2dc, 0x2f4, 0x380, 0x3f8 };
    for (steps, 0..) |off, i| if (try u32at(data, 8 + 4 * i) != base + off) return error.InvalidLogoWorker;
    for ([_][2]u32{
        .{ 0xf8, 0x2c620008 },  .{ 0x108, 0x2442dc58 }, .{ 0x148, 0x8c64e2a4 }, .{ 0x150, 0x8c656220 },
        .{ 0x19c, 0x2484e2a4 }, .{ 0x208, 0x2a020005 }, .{ 0x228, 0x34425d04 }, .{ 0x230, 0x2484e2b8 },
        .{ 0x2a8, 0x2c420041 }, .{ 0x2c8, 0x2c4200b5 }, .{ 0x2f8, 0x34424c2c }, .{ 0x308, 0x00021b40 },
        .{ 0x30c, 0x00621821 }, .{ 0x328, 0x000383c3 }, .{ 0x32c, 0x3c038014 }, .{ 0x344, 0x34425990 },
        .{ 0x34c, 0x348403f8 }, .{ 0x350, 0x260503f8 }, .{ 0x354, 0x24061000 }, .{ 0x360, 0x14400002 },
        .{ 0x364, 0x24020003 }, .{ 0x368, 0x24020001 }, .{ 0x3e4, 0x2c420040 }, .{ 0x414, 0x96760002 },
        .{ 0x48c, 0x0c043845 }, .{ 0x528, 0x0240f809 }, .{ 0x530, 0x2a020004 }, .{ 0x548, 0x24120040 },
        .{ 0x568, 0x24020060 }, .{ 0x578, 0x2402ff88 }, .{ 0x5a4, 0x24020008 },
    }) |rule| if (try u32at(data, rule[0]) != rule[1]) return error.InvalidLogoWorker;
}

fn decodePage(a: std.mem.Allocator, file: []const u8, at: usize) ![]u8 {
    const part = try lz.decodeContainer(a, file, at);
    errdefer a.free(part.output);
    if (part.mode != 0 or part.output.len != tile * tile) return error.InvalidLogoMaterial;
    return part.output;
}

fn compose(plane: []u16, pages: [5]?[]u8, pal: []const u8) void {
    // First four complete pages; both halves of the fifth, in native order.
    // Screen origin is center; bottom 16 rows are clipped to 320x240.
    for (quads) |q| {
        const x: usize = @intCast(q.x + 160);
        const y: usize = @intCast(q.y + 120);
        const pixels = pages[q.object].?;
        for (0..@min(tile, height - y)) |sy| {
            for (0..q.width) |sx| {
                const c = @as(usize, pixels[sy * tile + q.u + sx]) * 2;
                plane[(sy + y) * width + sx + x] = std.mem.readInt(u16, pal[c..][0..2], .little);
            }
        }
    }
}

/// Export the composed 320x240 little-endian BGR555 source-colour plane.
pub fn exportPlane(a: std.mem.Allocator, file: []const u8) ![]u8 {
    try verify(file);
    const palette = try pointer(file, 0x85d0, 512);
    var pages: [5]?[]u8 = @splat(null);
    defer for (pages) |p| if (p) |buf| a.free(buf);
    for (&pages, 0..) |*p, i| {
        const target = try pointer(file, 0x654 + 4 * i, 5);
        p.* = try decodePage(a, file, target);
    }
    const pixels = try a.alloc(u16, width * height);
    defer a.free(pixels);
    compose(pixels, pages, file[palette..][0..512]);
    const out = try a.alloc(u8, plane_bytes);
    for (pixels, 0..) |v, i| std.mem.writeInt(u16, out[2 * i ..][0..2], v, .little);
    return out;
}

pub fn writeCampaign(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir: std.Io.Dir,
) ![64]u8 {
    const entry = try catalog.findEntry(entries, disc_path);
    if (entry.dir or entry.size != expected_size or entry.lba != expected_lba)
        return error.UnsupportedLogoSource;
    return writeCampaignEntry(io, allocator, image, entry, out_dir);
}

/// Regional/patched startup logo extractor (validates exact overlay structure via `exportPlane`,
/// allowing regional LBAs across EU / FR / DE / ES / IT / JP / patched S2 discs).
pub fn writeCampaignRegional(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir: std.Io.Dir,
) ![64]u8 {
    const entry = try catalog.findEntry(entries, disc_path);
    if (entry.dir or entry.size < 4096 or entry.size > 128 * 1024)
        return error.UnsupportedLogoSource;
    return writeCampaignEntry(io, allocator, image, entry, out_dir);
}

fn writeCampaignEntry(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entry: catalog.CatalogEntry,
    out_dir: std.Io.Dir,
) ![64]u8 {
    const raw = try image.extract(io, allocator, entry.lba, entry.size);
    defer allocator.free(raw);
    const plane = try exportPlane(allocator, raw);
    defer allocator.free(plane);
    const digest = catalog.sha256Hex(plane);
    const meta = try zon_fmt.stringifyAlloc(allocator, .{
        .schema = "suikoden2-startup-logo/1",
        .width = @as(u16, width),
        .height = @as(u16, height),
        .plane_path = "startup_logo.psx15",
        .plane_sha256 = digest[0..],
    });
    defer allocator.free(meta);
    try out_dir.writeFile(io, .{ .sub_path = "startup_logo.psx15", .data = plane });
    try out_dir.writeFile(io, .{ .sub_path = "startup_logo.zon", .data = meta });
    return digest;
}

test "exportPlane rejects truncated or malformed KNMLOGO overlays" {
    try std.testing.expectError(error.InvalidLogoWorker, exportPlane(std.testing.allocator, "short"));
    var blank: [64]u8 = @splat(0);
    try std.testing.expectError(error.InvalidLogoWorker, exportPlane(std.testing.allocator, &blank));
}
