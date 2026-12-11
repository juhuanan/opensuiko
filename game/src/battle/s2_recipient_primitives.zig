//! Logical allocations and published endpoints of the resident ordinary
//! particle/number banks. These are not a second combat or raster renderer.
const std = @import("std");
const form = @import("s2_ordinary_formations");
const child = form.feedback.child;
const native = form.feedback.recipient;
const draws = @import("battle_rules").Draws;
const sincos = @import("s2_child_attachment.zig").sincos;
pub const Strip = struct {
    source: u32,
    shape: u8,
    position: [3]i16,
    outer: [3]i16,
    inner: [3]i16,
    scatter: [2]i16,
    angle: i16,
    spin: u16,
    remaining: i16,
    trail: i8 = 0,
    fast_end: bool,
};
pub const Plume = struct { source: u32, palette: u8, position: [3]i16, velocity: [3]i16, angles: [2]i16, remaining: u8 };
pub const Number = struct { source: u32, amount: u16, position: [3]i16, scale: u16, remaining: u8 = 50, updating: bool = true, digits: [5]?*const child.Visual };
pub const Bank = struct {
    list: *const form.actions.Actions,
    generation: u64,
    strips: [32]?Strip = @splat(null),
    plumes: [32]?Plume = @splat(null),
    numbers: [12]?Number = @splat(null),
    births: [3]usize = .{ 0, 0, 0 },
    passes: usize = 0,
    pub fn clear(q: *const form.actions.Actions) Bank {
        return .{ .list = q, .generation = q.generation };
    }
    pub fn live(b: *const Bank, q: *const form.actions.Actions) bool {
        return b.list == q and q.anchor == q and b.generation == q.generation;
    }
    // D3034/D3108: a full 32-row bank replaces a borrower; the signed trail
    // counter (strip) or unsigned lifetime (plume) selects the actual first row.
    fn choose(rows: anytype) usize {
        for (rows, 0..) |r, i| if (r == null) return i;
        for ([_]i16{ 0, 1 }) |skip| for (rows, 0..) |r, i| if (r.?.remaining != skip) return i;
        unreachable;
    }
    fn room(b: *const Bank, r: *const draws, n: usize) !void {
        if (!b.live(b.list) or b.list.random_owner != @as(*const anyopaque, @ptrCast(r))) return error.StaleS2EffectOwner;
        if (!r.valid() or r.bios_state == null) return error.StaleS2ChildDraws;
        if (n > std.math.maxInt(usize) - r.cursor) return error.RandomInputExhausted;
    }
    pub fn spray(b: *Bank, rules: *const child.Resident, pc: u32, op: native.Spray, anchor: [3]i16, r: *draws) !void {
        if (op.profile >= 5 or op.shape >= 5 or op.count == 0 or op.count > 64 or op.magnitude[0] <= 0) return error.UnboundS2RecipientSpray;
        const spec = rules.sprays[op.profile];
        const m: i32 = op.magnitude[0];
        try b.room(r, 2 * @as(usize, op.count));
        var pos = anchor;
        for (&pos, op.offset) |*v, off| v.* +%= off;
        for (0..op.count) |_| {
            const n = choose(b.strips);
            const angle = spec.angles.sample(try r.next());
            const trig = sincos(angle);
            const k = @divTrunc(m * (@rem(angle, 64) + 64), 128);
            var outer = [3]i16{ 0, 0, 0 };
            var inner = outer;
            for (spec.scales, trig, 1..) |coef, axis, j| {
                const q: i16 = @truncate((k * axis) >> 12);
                outer[j] = @truncate(@divTrunc(@as(i32, q) * coef, 4096));
                inner[j] = @truncate(@divTrunc(@as(i32, outer[j]) * op.magnitude[1], m));
            }
            const spin: u16 = @intCast((@as(u32, try r.next()) * 4097) >> 15);
            const dir = sincos(spin);
            const radius = @divTrunc(@as(i32, spec.radius) * m, 64);
            b.strips[n] = .{ .source = pc, .shape = op.shape, .position = pos, .inner = inner, .outer = outer, .scatter = .{ @truncate((dir[1] * radius) >> 12), @truncate((dir[0] * radius) >> 12) }, .angle = @intCast(angle), .spin = spin, .remaining = spec.ticks, .fast_end = rules.fast_strip_end[op.shape] };
            b.births[0] += 1;
        }
    }
    pub fn plume(b: *Bank, rules: *const child.Resident, pc: u32, op: native.Plume, pos: [3]i16, r: *draws) !void {
        if (op.angles >= 4 or op.palette >= 4 or op.count == 0 or op.count > 64 or op.parameter <= 0 or op.parameter > 255) return error.UnboundS2RecipientPlume;
        try b.room(r, 2 * @as(usize, op.count));
        for (0..op.count) |_| {
            const n = choose(b.plumes);
            const pair = rules.plumes[op.angles];
            const a = @rem(pair[0].sample(try r.next()), 4096);
            const z = @rem(pair[1].sample(try r.next()), 4096);
            const t = sincos(a);
            const u = sincos(z);
            const m: i32 = op.radius;
            const h: i32 = @as(i16, @truncate((m * t[1]) >> 12));
            b.plumes[n] = .{ .source = pc, .palette = op.palette, .position = pos, .angles = .{ @intCast(a), @intCast(z) }, .velocity = .{ @truncate((h * u[1]) >> 12), @truncate((h * u[0]) >> 12), @truncate((m * t[0]) >> 12) }, .remaining = @intCast(op.parameter) };
            b.births[1] += 1;
        }
    }
    /// CF4D0: unlike the two 32-row effects, a full twelve-row number bank
    /// refuses the write and the actor must remain parked on raw 33.
    pub fn number(b: *Bank, rules: *const child.Resident, pc: u32, amount: u16, position: [3]i16, zoom: i32) !bool {
        if (!b.live(b.list)) return error.StaleS2EffectOwner;
        if (amount & 0x8000 != 0) return error.UnboundS2DisplayStyle;
        const n = for (b.numbers, 0..) |c, i| {
            if (c == null) break i;
        } else return false;
        var result = Number{ .source = pc, .amount = amount, .position = position, .scale = if (zoom < 6144) 4096 else 6144, .digits = @splat(null) };
        var v = amount;
        var i: usize = 5;
        while (i > 0) {
            i -= 1;
            result.digits[i] = &rules.digits[v % 10];
            v /= 10;
            if (v == 0) break;
        }
        b.numbers[n] = result;
        b.births[2] += 1;
        return true;
    }
    /// One actual enabled CF7D0 / D30B0 / D3198 pass. A detached caller
    /// cannot make the actor execute twice. Strip retirement is independent
    /// of frustum results (CBBEC..CE0); every active op48 row rolls at CB350.
    pub fn preflightGraphics(b: *const Bank, r: *draws) !void {
        var need: usize = 0;
        for (b.plumes) |c| {
            if (c != null) need += 1;
        }
        try b.room(r, need);
    }
    pub fn numberTail(b: *Bank) void {
        for (&b.numbers) |*c| if (c.*) |*s| {
            if (!s.updating or s.remaining == 0) continue;
            s.remaining -= 1;
            if (s.remaining == 0) c.* = null;
        };
    }
    pub fn particleTail(b: *Bank, r: *draws) !void {
        try b.preflightGraphics(r);
        for (&b.strips) |*c| if (c.*) |*s| {
            if (s.remaining > 0) {
                s.remaining -= 1;
                s.trail = @min(s.trail +% 1, 10);
            } else {
                s.trail -%= 1;
                if (s.fast_end or s.trail < 2) c.* = null;
            }
        };
        for (&b.plumes) |*c| if (c.*) |*s| {
            const chance = (@as(u32, try r.next()) * 101) >> 15;
            s.remaining -%= 1;
            if (chance < 8 or s.remaining == 0) c.* = null;
        };
        b.passes += 1;
    }
};
