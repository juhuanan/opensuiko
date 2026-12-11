//! Original field actor +4C sprite playback and source-relative projection.
//! The VM owns issuance/retirement and the current actor binding. The frame
//! host uses the immutable draw projection; rendering never advances it.
const std = @import("std");
const art = @import("s2_program_args").effect_art;

pub const Anchor = struct { x: i32, y: i32, ground_y: i32 };
pub const Transform = struct {
    issued: u64,
    offset_x: i8 = 0,
    offset_y: i8 = 0,
    scale_x: u16 = 4096,
    scale_y: u16 = 4096,
};
pub const Draw = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    ground_y: i32,
    rect: art.Rect,
    additive: ?art.Rect,
};

pub const Playback = struct {
    preset: u8,
    issued: u64,
    frame: u8,
    remaining: u8,
    piece: u8,
    passes: u64 = 0,
    animating: bool = true,
    anchor: ?Anchor = null,

    /// 800773BC stores frame=0, piece=track[0].piece and its raw duration.
    /// Native renderer eligibility belongs to the validated immutable art.
    pub fn init(material: *const art.Material, preset: u8, issued: u64) !Playback {
        const p = material.preset(preset) orelse return error.InvalidS2ActorEffectPreset;
        if (p.frames.len == 0 or p.frames.len > 255 or !material.spriteEligible(preset))
            return error.UnboundS2ActorEffectPose;
        const first = try checkFrame(material, p, 0);
        return .{ .preset = preset, .issued = issued, .frame = 0, .remaining = first.ticks, .piece = first.piece };
    }

    /// One original actor graphics callback. Hero 80097FD0..0098 (NPC
    /// homologous) sets the current anchor and calls 80078270. At 782BC,
    /// a zero *incoming* count picks/wraps a new frame before the decrement;
    /// packet construction at 78380 onward uses that post-selection piece.
    /// A hidden/skipped actor neither clocks nor submits its drawable.
    pub fn advance(self: *Playback, material: *const art.Material, anchor: ?Anchor) !void {
        const bound = anchor orelse {
            self.anchor = null;
            return;
        };
        const p = material.preset(self.preset) orelse return error.InvalidS2ActorEffectPreset;
        const current = try checkFrame(material, p, self.frame);
        if (current.piece != self.piece or self.remaining > current.ticks) return error.UnboundS2ActorEffectPose;
        var next = self.*;
        next.anchor = bound;
        next.passes = try std.math.add(u64, next.passes, 1);
        if (next.animating) {
            if (next.remaining == 0) {
                if (@as(usize, next.frame) + 1 < p.frames.len) {
                    next.frame += 1;
                } else if (p.looping()) {
                    next.frame = 0;
                } else {
                    // A constructed one-shot normally clears its run bit
                    // on the last positive decrement, not at this guard.
                    return error.UnboundS2ActorEffectPose;
                }
                const selected = try checkFrame(material, p, next.frame);
                next.remaining = selected.ticks;
                next.piece = selected.piece;
            }
            next.remaining -= 1;
            if (next.remaining == 0 and @as(usize, next.frame) + 1 == p.frames.len and !p.looping())
                next.animating = false; // keep displaying last piece until A48 release
        }
        self.* = next;
    }

    /// Original unrotated sprite endpoints use arithmetic shift on both
    /// signed coordinates independently (80078764..78854). Width and height
    /// are the differences of those endpoints, not scaled extents alone.
    /// This returns a projection in world coordinates for the shared field
    /// camera/depth owner. It doesn't insert an OT packet or blend pixels.
    pub fn draw(self: *const Playback, material: *const art.Material, handle: anytype, index: usize) !?Draw {
        if (handle.issued != self.issued) return error.StaleS2ActorEffectPose;
        const anchor = self.anchor orelse return null;
        const p = material.preset(self.preset) orelse return error.InvalidS2ActorEffectPreset;
        const f = try checkFrame(material, p, self.frame);
        if (self.piece != f.piece or handle.scale_x > 4096 or handle.scale_y > 4096) return error.UnboundS2ActorEffectPose;
        const piece = material.piece(self.piece) orelse return error.UnboundS2ActorEffectPose;
        if (index >= piece.parts.len) return null;
        const part = piece.parts[index];
        if (part.source_flags != 0) return error.UnboundS2ActorEffectPose;
        const x1 = signedScale(part.dx, handle.scale_x);
        const y1 = signedScale(part.dy, handle.scale_y);
        const x2 = signedScale(@as(i32, part.dx) + part.rect.w, handle.scale_x);
        const y2 = signedScale(@as(i32, part.dy) + part.rect.h, handle.scale_y);
        if (x2 <= x1 or y2 <= y1) return null;
        return .{
            .x = try std.math.add(i32, anchor.x, x1 + handle.offset_x),
            .y = try std.math.add(i32, anchor.y, y1 + handle.offset_y - 52),
            .width = x2 - x1,
            .height = y2 - y1,
            .ground_y = anchor.ground_y,
            .rect = part.rect,
            .additive = part.additive,
        };
    }
};

fn checkFrame(material: *const art.Material, preset: *const art.Preset, index: usize) !art.Frame {
    if (index >= preset.frames.len) return error.UnboundS2ActorEffectPose;
    const f = preset.frames[index];
    if (f.ticks == 0 or f.flags != 0 or f.argument != 0 or material.piece(f.piece) == null)
        return error.UnboundS2ActorEffectPose;
    return f;
}

fn signedScale(coord: i32, scale: u16) i32 {
    return @divFloor(coord * @as(i32, scale), 4096);
}

// Core-step fixtures isolate native duration and signed geometry arithmetic;
// the compiler's separate original-source gate authenticates real preset art.
fn testMaterial(looping: bool) art.Material {
    const frames = [_]art.Frame{
        .{ .piece = 2, .ticks = 2, .flags = 0, .argument = 0 },
        .{ .piece = 3, .ticks = 2, .flags = 0, .argument = 0 },
    };
    const rect: art.Rect = .{ .x = 20, .y = 5, .w = 3, .h = 3 };
    const alt: art.Rect = .{ .x = 30, .y = 5, .w = 3, .h = 3 };
    const parts = [_]art.Part{
        .{
            .dx = -1,
            .dy = -3,
            .rect = rect,
            .additive = alt,
            .source_uv = .{ 1, 2 },
            .clut = 0,
            .source_flags = 0,
            .has_stp = true,
        },
    };
    return .{
        .atlas_sha256 = @splat('0'),
        .width = art.atlas_width,
        .height = art.atlas_height,
        .presets = @splat(.{ .source = 0, .frames = &frames, .attributes = .{ @intFromBool(looping), 0 } }),
        .pieces = &.{ .{ .source = 2, .parts = &parts }, .{ .source = 3, .parts = &parts } },
    };
}

test "78270 clocks only displayed actor callbacks and draws the post-selection loop frame" {
    const t = std.testing;
    const m = testMaterial(true);
    var p = try Playback.init(&m, 0, 7);
    const at: Anchor = .{ .x = 160, .y = 128, .ground_y = 144 };
    try t.expect(p.issued == 7 and p.frame == 0 and p.piece == 2 and p.passes == 0 and p.remaining == 2);
    try t.expect((try p.draw(&m, Transform{ .issued = 7 }, 0)) == null);
    try p.advance(&m, at);
    try t.expect(p.frame == 0 and p.piece == 2 and p.passes == 1 and p.remaining == 1);
    try p.advance(&m, null);
    try t.expect(p.frame == 0 and p.piece == 2 and p.passes == 1 and p.remaining == 1);
    try t.expect((try p.draw(&m, Transform{ .issued = 7 }, 0)) == null);
    for ([_]u8{ 2, 3, 3, 2 }, [_]u8{ 0, 1, 0, 1 }) |piece, left| {
        try p.advance(&m, at);
        try t.expect(p.piece == piece and p.remaining == left);
    }
    try t.expect(p.passes == 5);
}

test "non-looping sprite retains its final art and signed endpoints after animation completes" {
    const t = std.testing;
    const m = testMaterial(false);
    var p = try Playback.init(&m, 0, 9);
    const at: Anchor = .{ .x = 100, .y = 75, .ground_y = 81 };
    for (0..10) |_| try p.advance(&m, at);
    try t.expect(p.frame == 1 and p.piece == 3 and p.remaining == 0 and !p.animating and p.passes == 10);
    const d = (try p.draw(&m, Transform{ .issued = 9, .scale_x = 2048, .scale_y = 2048, .offset_x = 3, .offset_y = -5 }, 0)).?;
    try t.expect(d.x == 102 and d.y == 16 and d.width == 2 and d.height == 2 and d.ground_y == 81);
    try t.expect(d.additive != null and d.rect.x == 20 and d.additive.?.x == 30);
    try t.expect((try p.draw(&m, Transform{ .issued = 9, .scale_x = 0 }, 0)) == null);
    try t.expectError(error.UnboundS2ActorEffectPose, p.draw(&m, Transform{ .issued = 9, .scale_x = 8192 }, 0));
    try t.expectError(error.StaleS2ActorEffectPose, p.draw(&m, Transform{ .issued = 8 }, 0));
}
