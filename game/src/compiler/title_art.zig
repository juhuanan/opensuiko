//! US v1.1 title and naming-screen resource decoder. Presentation below
//! reproduces the qualified Python crop/strip contract, not the PS1 renderer.
const std = @import("std");
const catalog = @import("catalog.zig");
const lzss = @import("lzss.zig");
const png = @import("rgba_png.zig");
const zon = @import("zon_fmt.zig");

const Allocator = std.mem.Allocator;
const base = catalog.slus_base;
const side = 128;

const Page = enum {
    water_tl,
    water_tm,
    water_tr,
    water_bl,
    water_bm,
    water_br,
    logo_left,
    logo_right,
    push_lt,
    push_lb,
    push_rt,
    push_rb,
    copyright,
    cloud_tl,
    cloud_tm,
    cloud_tr,
    cloud_bl,
    cloud_bm,
    cloud_br,
    hero_left,
    hero_right,

    fn address(self: Page) u32 {
        return ([_]u32{
            0x8006C2FC, 0x8006DBEC, 0x8006FB10, 0x800709F8, 0x80072A38, 0x800756D8,
            0x80054988, 0x800552F4, 0x80055C00, 0x80057C94, 0x80059F3C, 0x8005C020,
            0x80042A38, 0x800495F0, 0x8004B458, 0x8004D25C, 0x8004E5D8, 0x8004FC6C,
            0x80051A40, 0x800475DC, 0x80048964,
        })[@backingInt(self)];
    }
};
const Palette = enum {
    water,
    logo,
    push_start,
    copyright,
    clouds,
    hero,

    fn address(self: Palette) u32 {
        return ([_]u32{ 0x800707F8, 0x8005DCCC, 0x8005FCCC, 0x80042528, 0x80052988, 0x80047488 })[@backingInt(self)];
    }
    fn count(self: Palette) usize {
        return if (self == .hero) 32 else 256;
    }
    fn sample(self: Palette, entries: []const u16, index: u8) png.Pixel {
        // The Hero's 32-entry source palette leaves higher indices transparent.
        if (index >= entries.len) return .{ 0, 0, 0, 0 };
        const word = entries[index];
        return .{
            @intCast((word & 31) << 3),
            @intCast(((word >> 5) & 31) << 3),
            @intCast(((word >> 10) & 31) << 3),
            if (word != 0 or self == .water or self == .clouds) 255 else 0,
        };
    }
};
const Rect = struct { x: usize = 0, y: usize = 0, w: usize, h: usize };
const Frame = struct { page: Page, rect: Rect, ticks: u16, flip_x: bool = false };
const Plane = struct { indices: []const u8, compressed_len: usize };
const Resources = struct {
    planes: std.EnumArray(Page, Plane),
    palettes: std.EnumArray(Palette, []const u16),
    push: [16]Frame,
    hero: [8]Frame,
};

fn checkRect(r: Rect) !void {
    if (r.w == 0 or r.h == 0 or r.x + r.w > side or r.y + r.h > side) return error.InvalidTitleTextureRect;
}

fn pushFrame(body: []const u8, i: u32) !Frame {
    const address = 0x80042530 + i * 6;
    const texture_x = try catalog.vhalf(body, base, address);
    const v = try catalog.vhalf(body, base, address + 2);
    if (v >= 2 * side) return error.InvalidTitleTextureRect;
    const page: Page = switch (texture_x) {
        448 => if (v < side) .push_lt else .push_lb,
        512 => if (v < side) .push_rt else .push_rb,
        else => return error.InvalidTitleTexturePage,
    };
    const r: Rect = .{ .y = v % side, .w = 128, .h = 32 };
    try checkRect(r);
    return .{ .page = page, .rect = r, .ticks = try catalog.vhalf(body, base, address + 4) };
}

fn heroFrame(body: []const u8, i: u32) !Frame {
    const address = 0x80047598 + i * 2;
    const frame = try catalog.vbyte(body, base, address);
    if (frame >= 10) return error.InvalidTitleHeroFrame;
    const descriptor = try catalog.vword(body, base, 0x8004756C + @as(u32, frame) * 4);
    const off = try catalog.toOffset(base, descriptor, body.len);
    if (body.len - off < 16) return error.TruncatedTitleHeroFrame;
    const data = body[off + 8 ..][0..8];
    // Canonical strip represents one unshifted piece with the base palette.
    if (data[0] != 0 or data[1] != 0 or data[6] != 0 or data[7] & ~@as(u8, 2) != 0)
        return error.UnsupportedTitleHeroPiece;
    const page: Page = switch (data[2]) {
        0 => .hero_left,
        1 => .hero_right,
        else => return error.InvalidTitleTexturePage,
    };
    const rect: Rect = .{
        .x = @as(usize, data[3] & 15) * 8,
        .y = @as(usize, data[3] >> 4) * 8,
        .w = @as(usize, data[4]) + 1,
        .h = @as(usize, data[5]) + 1,
    };
    try checkRect(rect);
    if (rect.w != 32 or rect.h != 64) return error.InvalidTitleHeroFrame;
    return .{
        .page = page,
        .rect = rect,
        .ticks = try catalog.vbyte(body, base, address + 1),
        .flip_x = data[7] & 2 != 0,
    };
}

fn decode(allocator: Allocator, body: []const u8) !Resources {
    var res: Resources = undefined;
    for (std.enums.values(Page)) |page| {
        const off = try catalog.toOffset(base, page.address(), body.len);
        const container = try lzss.decodeContainer(allocator, body, off);
        if (container.output.len != side * side) return error.InvalidTitlePlaneSize;
        res.planes.set(page, .{ .indices = container.output, .compressed_len = container.used });
    }
    for (std.enums.values(Palette)) |palette| {
        const words = try allocator.alloc(u16, palette.count());
        for (words, 0..) |*word, i| {
            word.* = try catalog.vhalf(body, base, palette.address() + 2 * @as(u32, @intCast(i)));
        }
        res.palettes.set(palette, words);
    }
    for (&res.push, 0..) |*frame, i| frame.* = try pushFrame(body, @intCast(i));
    for (&res.hero, 0..) |*frame, i| frame.* = try heroFrame(body, @intCast(i));
    return res;
}

const Canvas = struct {
    width: usize,
    height: usize,
    pixels: []png.Pixel,

    fn init(allocator: Allocator, w: usize, h: usize) !Canvas {
        const pixels = try allocator.alloc(png.Pixel, w * h);
        @memset(pixels, .{ 0, 0, 0, 0 });
        return .{ .width = w, .height = h, .pixels = pixels };
    }
    fn draw(self: Canvas, res: Resources, palette: Palette, frame: Frame, x: usize, y: usize) void {
        const rect = frame.rect;
        const plane = res.planes.get(frame.page).indices;
        const entries = res.palettes.get(palette);
        for (0..@min(rect.h, self.height - y)) |dy| {
            for (0..@min(rect.w, self.width - x)) |dx| {
                const sx = rect.x + if (frame.flip_x) rect.w - 1 - dx else dx;
                const index = plane[(rect.y + dy) * side + sx];
                self.pixels[(y + dy) * self.width + x + dx] = palette.sample(entries, index);
            }
        }
    }
    fn blit(self: Canvas, res: Resources, palette: Palette, page: Page, rect: Rect, x: usize, y: usize) void {
        self.draw(res, palette, .{ .page = page, .rect = rect, .ticks = 0 }, x, y);
    }
    fn encode(self: Canvas, allocator: Allocator) ![]const u8 {
        return png.encode(allocator, @intCast(self.width), @intCast(self.height), self.pixels);
    }
};

pub const Art = struct {
    water: []const u8,
    clouds: []const u8,
    hero_spin: []const u8,
    logo: []const u8,
    push_start: []const u8,
    copyright: []const u8,
    hero_ticks: u16,
    push_ticks: u16,
    provenance: []const u8,
};

fn uniformTicks(frames: []const Frame) !u16 {
    for (frames) |frame| if (frame.ticks == 0 or frame.ticks != frames[0].ticks) return error.NonUniformTitleFrameTiming;
    return frames[0].ticks;
}

const PlaneEvidence = struct { address: u32, compressed_bytes: usize, indices_sha256: []const u8 };
const PaletteEvidence = struct { address: u32, source_words: []const u16 };

pub fn compile(allocator: Allocator, exe: catalog.ExeImage) !Art {
    if (try catalog.readU32(exe.file, 0x18) != base or try catalog.readU32(exe.file, 0x1c) != exe.body.len)
        return error.InvalidTitleExeMapping;
    // The address table and compatibility crops are qualified for this US disc.
    if (!std.mem.eql(u8, &exe.file_sha256, "68a41f0228ae1fca8cb8b39f29dfed552f1305a3c86a686917290124e77f131d"))
        return error.UnsupportedTitleExecutable;
    const res = try decode(allocator, exe.body);
    const water = try Canvas.init(allocator, 320, 240);
    const clouds = try Canvas.init(allocator, 320, 240);
    const water_pages = [_]Page{ .water_tl, .water_tm, .water_tr, .water_bl, .water_bm, .water_br };
    const cloud_pages = [_]Page{ .cloud_tl, .cloud_tm, .cloud_tr, .cloud_bl, .cloud_bm, .cloud_br };
    for (water_pages, cloud_pages, 0..) |wp, cp, i| {
        const x = (i % 3) * side;
        const y = (i / 3) * side;
        water.blit(res, .water, wp, .{ .w = side, .h = side }, x, y);
        clouds.blit(res, .clouds, cp, .{ .w = side, .h = side }, x, y);
    }
    const logo = try Canvas.init(allocator, 256, 96);
    logo.blit(res, .logo, .logo_left, .{ .w = side, .h = 96 }, 0, 0);
    logo.blit(res, .logo, .logo_right, .{ .w = side, .h = 96 }, side, 0);
    const copyright = try Canvas.init(allocator, 292, 8);
    for ([_]usize{ 128, 128, 36 }, 0..) |w, i| {
        copyright.blit(res, .copyright, .copyright, .{ .y = i * 8, .w = w, .h = 8 }, i * side, 0);
    }
    const hero = try Canvas.init(allocator, 256, 64);
    const push = try Canvas.init(allocator, 128, 512);
    for (res.hero, 0..) |frame, i| hero.draw(res, .hero, frame, i * 32, 0);
    for (res.push, 0..) |frame, i| push.draw(res, .push_start, frame, 0, i * 32);

    var planes: [std.enums.values(Page).len]PlaneEvidence = undefined;
    for (std.enums.values(Page), &planes) |page, *out| {
        const plane = res.planes.get(page);
        out.* = .{ .address = page.address(), .compressed_bytes = plane.compressed_len, .indices_sha256 = try zon.sha256HexAlloc(allocator, plane.indices) };
    }
    var palettes: [std.enums.values(Palette).len]PaletteEvidence = undefined;
    for (std.enums.values(Palette), &palettes) |palette, *out| {
        out.* = .{ .address = palette.address(), .source_words = res.palettes.get(palette) };
    }
    return .{
        .water = try water.encode(allocator),
        .clouds = try clouds.encode(allocator),
        .hero_spin = try hero.encode(allocator),
        .logo = try logo.encode(allocator),
        .push_start = try push.encode(allocator),
        .copyright = try copyright.encode(allocator),
        .hero_ticks = try uniformTicks(&res.hero),
        .push_ticks = try uniformTicks(&res.push),
        .provenance = try zon.stringifyAlloc(allocator, .{
            .schema = "suikoden-title-art-source/1",
            .source = catalog.slus_path,
            .lba = exe.lba,
            .size = exe.size,
            .sha256 = try allocator.dupe(u8, &exe.file_sha256),
            .planes = planes,
            .palettes = palettes,
            .push_frames = res.push,
            .hero_frames = res.hero,
        }),
    };
}

fn still(allocator: Allocator, comptime path: []const u8, w: u32, h: u32, image: []const u8) !struct {
    path: []const u8,
    width: u32,
    height: u32,
    sha256: []const u8,
} {
    return .{ .path = "title/" ++ path, .width = w, .height = h, .sha256 = try zon.sha256HexAlloc(allocator, image) };
}

fn strip(allocator: Allocator, comptime path: []const u8, w: u32, h: u32, frames: u16, ticks: u16, image: []const u8) !struct {
    path: []const u8,
    frame_width: u32,
    frame_height: u32,
    frames: u16,
    ticks_per_frame: u16,
    sha256: []const u8,
} {
    return .{
        .path = "title/" ++ path,
        .frame_width = w,
        .frame_height = h,
        .frames = frames,
        .ticks_per_frame = ticks,
        .sha256 = try zon.sha256HexAlloc(allocator, image),
    };
}

/// Link the title presentation contract to the independently owned audio
/// result. The hashes identify the encoded files this invocation writes.
pub fn manifest(allocator: Allocator, art: Art, music: @import("audio.zig").ExportedTrack) ![]const u8 {
    return zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-title-screen/1",
        .source = "SLUS_002.92@0x80018488; DATA/03_SHIRO/TITLE.8",
        .media_accepted = false,
        .water = .{
            .path = "title/water.png",
            .width = 320,
            .height = 240,
            .sha256 = try zon.sha256HexAlloc(allocator, art.water),
            .wave_amplitude = 16,
            .wave_period = 128,
            .strip_width = 16,
        },
        .clouds = try still(allocator, "clouds.png", 320, 240, art.clouds),
        .hero_spin = try strip(allocator, "hero_spin.png", 32, 64, 8, art.hero_ticks, art.hero_spin),
        .logo = try still(allocator, "logo.png", 256, 96, art.logo),
        .push_start = try strip(allocator, "push_start.png", 128, 32, 16, art.push_ticks, art.push_start),
        .copyright = try still(allocator, "copyright.png", 292, 8, art.copyright),
        .audio = .{
            .path = "title/title.wav",
            .sample_rate = music.track.sample_rate,
            .frames = music.track.frames,
            .loop_start_frame = music.track.loop_start_frame,
            .volume = music.track.volume,
            .sha256 = try zon.sha256HexAlloc(allocator, music.wav_bytes),
            .source = music.track.row.path,
        },
    });
}

test "title crops reject out-of-page rectangles and palettes preserve title alpha" {
    try std.testing.expectError(error.InvalidTitleTextureRect, checkRect(.{ .x = 127, .w = 2, .h = 1 }));
    try std.testing.expectEqual(png.Pixel{ 248, 248, 248, 255 }, Palette.logo.sample(&.{0x7fff}, 0));
    try std.testing.expectEqual(png.Pixel{ 0, 0, 0, 0 }, Palette.logo.sample(&.{0}, 0));
    try std.testing.expectEqual(png.Pixel{ 0, 0, 0, 255 }, Palette.water.sample(&.{0}, 0));
    try std.testing.expectEqual(png.Pixel{ 0, 0, 0, 255 }, Palette.logo.sample(&.{0x8000}, 0));
    try std.testing.expectEqual(png.Pixel{ 0, 0, 0, 0 }, Palette.hero.sample(&.{0}, 1));
}
