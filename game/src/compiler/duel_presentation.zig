//! Compile the existing journey presentation contract. The fixed stage,
//! direction and clip timing are parity-only, not a full duel renderer.
const std = @import("std");
const catalog = @import("catalog.zig");
const art = @import("duel_art.zig");
const duels = @import("duels.zig");
const identity = @import("identity.zig");
const png = @import("rgba_png.zig");
const ps1 = @import("ps1_release.zig");
const zon = @import("zon_fmt.zig");

const columns = 16;
const atlas_width = columns * art.pose_width;
const stage_x = [2]u32{ 222, 394 };
const stage_y = 50;

const Rect = struct { x: u32, y: u32, w: u32, h: u32 };
const Frame = struct { rect: Rect, ticks: u32, x: u32, y: u32, mirror: bool, flash: bool, visible: bool };
const Exchange = struct { id: []const u8, clips: [2][]const Frame };
const Scene = struct {
    id: []const u8,
    idle: [2][]const Frame,
    defeat: [2][]const Frame,
    exchanges: [9]Exchange,
    gauges: [2]Rect,
};
const Packet = struct {
    schema: []const u8 = "suikoden-duel-presentation/1",
    atlas_sha256: []const u8,
    scenes: []const Scene,
    art_origin: []const u8 = "disc-extracted-duel-art/1",
};

pub const Candidate = struct { atlas: []const u8, presentation: []const u8, rules: []const u8 };

fn cellRect(cell: usize) Rect {
    return .{
        .x = @intCast(cell % columns * art.pose_width),
        .y = @intCast(cell / columns * art.pose_height),
        .w = art.pose_width,
        .h = art.pose_height,
    };
}

fn frame(family: art.FamilyArt, side: usize, pose: u8, ticks: u32, flash: bool, visible: bool) Frame {
    const rect = cellRect(family.first_cell + pose);
    return .{ .rect = rect, .ticks = ticks, .x = stage_x[side] - rect.w / 2, .y = stage_y, .mirror = side == 1, .flash = flash, .visible = visible };
}

fn stepClip(allocator: std.mem.Allocator, family: art.FamilyArt, side: usize, steps: []const duels.Step) ![]const Frame {
    const clip = try allocator.alloc(Frame, steps.len);
    for (steps, clip) |step, *out| out.* = frame(family, side, step.pose, step.duration, false, true);
    return clip;
}

fn byFamily(_: void, a: art.FamilyArt, b: art.FamilyArt) bool {
    return std.mem.lessThan(u8, a.name, b.name);
}

fn findFamily(families: []art.FamilyArt, name: []const u8) ?*art.FamilyArt {
    for (families) |*family| if (std.mem.eql(u8, family.name, name)) return family;
    return null;
}

pub fn compile(io: std.Io, allocator: std.mem.Allocator, image: anytype) !Candidate {
    const entries = try catalog.readCatalog(io, allocator, image);
    const release = (try ps1.identify(io, allocator, image, entries)).id;
    const sources = try duels.compilePresentationSources(io, allocator, image, entries);
    var families: std.ArrayList(art.FamilyArt) = .empty;
    var gauges: [sources.len]art.Gauge = undefined;
    for (sources, &gauges, 0..) |source, *gauge, i| {
        gauge.* = try art.decodeGaugeForRelease(allocator, source.raw, release);
        if (i != 0 and !std.mem.eql(u8, std.mem.sliceAsBytes(gauges[0].pixels), std.mem.sliceAsBytes(gauge.pixels)))
            return error.SharedGaugePixelsChanged;
        for (source.families) |family| {
            const candidate = try art.describeFamily(allocator, source.raw, family);
            if (findFamily(families.items, family.name)) |prior| {
                if (!std.mem.eql(u16, &prior.palette, &candidate.palette) or prior.pose_offsets.len != candidate.pose_offsets.len)
                    return error.SharedFamilyChanged;
                // Python v1 uses the last occurrence of a family for its pose atlas.
                prior.* = candidate;
            } else try families.append(allocator, candidate);
        }
    }
    std.mem.sort(art.FamilyArt, families.items, {}, byFamily);
    var next_cell: usize = 1; // cell zero reserved for a blank pose
    for (families.items) |*family| {
        family.first_cell = next_cell;
        next_cell += family.pose_offsets.len;
        try art.loadPages(family, io, allocator, image, entries);
    }
    const gauge_y: u32 = @intCast(std.math.divCeil(usize, next_cell, columns) catch unreachable);
    const gauge_top = gauge_y * art.pose_height;
    const atlas_height = gauge_top + art.plane_side;
    const atlas_pixels = try allocator.alloc(png.Pixel, @as(usize, atlas_height) * atlas_width);
    defer allocator.free(atlas_pixels);
    @memset(atlas_pixels, @splat(0));
    for (families.items) |family| {
        for (0..family.pose_offsets.len) |pose| {
            const rect = cellRect(family.first_cell + pose);
            try art.drawPose(family, pose, atlas_pixels[@as(usize, rect.y) * atlas_width + rect.x ..], atlas_width);
        }
    }
    for (0..art.plane_side) |row| {
        @memcpy(atlas_pixels[(@as(usize, gauge_top) + row) * atlas_width ..][0..art.plane_side], gauges[0].pixels[row * art.plane_side ..][0..art.plane_side]);
    }

    var scenes: [sources.len]Scene = undefined;
    var rules: [sources.len]duels.Duel = undefined;
    for (sources, gauges, &scenes, &rules) |source, gauge, *scene, *rule| {
        rule.* = source.rules;
        scene.id = rule.id;
        const pair = [2]art.FamilyArt{
            findFamily(families.items, source.families[0].name).?.*,
            findFamily(families.items, source.families[1].name).?.*,
        };
        for (pair, 0..) |family, side| {
            scene.idle[side] = try stepClip(allocator, family, side, source.idle[side]);
            scene.defeat[side] = try stepClip(allocator, family, side, source.defeat[side]);
            scene.gauges[side] = .{ .x = 0, .y = gauge_top + gauge.rows[side], .w = art.plane_side, .h = 32 };
        }
        for (source.render, rule.exchanges, &scene.exchanges) |runs, exchange, *out| {
            out.id = exchange.id;
            for (pair, &out.clips, 0..) |family, *clip, side| {
                const frames = try allocator.alloc(Frame, runs.items.len);
                for (runs.items, frames) |run, *entry| {
                    const sample = run.actors[side];
                    entry.* = frame(family, side, sample.pose, run.ticks, sample.flash, sample.visible);
                }
                clip.* = frames;
            }
        }
    }
    const atlas = try png.encode(allocator, atlas_width, atlas_height, atlas_pixels);
    const hash = identity.sha256Hex(atlas);
    const packet: Packet = .{ .atlas_sha256 = &hash, .scenes = &scenes };
    const presentation = try zon.stringifyAlloc(allocator, packet);
    return .{
        .atlas = atlas,
        .presentation = presentation,
        .rules = try duels.emit(allocator, .{ .duels = &rules }),
    };
}
