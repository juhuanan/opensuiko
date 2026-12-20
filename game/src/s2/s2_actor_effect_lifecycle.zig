//! Native SLUS A48 lifetime, separate from the original sprite material
//! and field renderer. Actor+4C owns the effect, fiber+80 owns its operation.
const std = @import("std");

pub const Key = struct {
    visit: u64,
    slot: u8,
    owner: u64, // caller's canonical field actor identity
};

pub const Handle = struct {
    key: Key,
    issued: u64, // unique creator, not a sprite id or reused instruction address
    preset: u8,
    scale_x: u16 = 4096,
    scale_y: u16 = 4096,
    offset_x: i8 = 0,
    offset_y: i8 = 0,
    lease: ?struct { operation: u64, revision: u16 } = null,
};

pub const Op = struct {
    key: Key,
    issued: u64,
    preset: ?u8,
    state: enum { phase0, borrow, grow, expand, shrink, descend, release, done } = .phase0,
    expected: ?u64 = null,
    frames: u8 = 0,
    scale: u16 = 4096,
    revision: u16 = 0,

    pub fn init(key: Key, mode: u8, preset: ?u8, issued: u64) !Op {
        if (key.slot == 0xff or key.visit == 0 or issued == 0 or
            (mode == 0 and preset != null) or
            (mode == 1 and (preset == null or preset.? >= 12)) or mode > 1)
            return error.UnboundS2EffectOperands;
        return .{ .key = key, .issued = issued, .preset = preset };
    }

    fn bind(op: *const Op, slot: *?Handle) !*Handle {
        if (slot.*) |*h| {
            if (!std.meta.eql(op.key, h.key) or op.expected != h.issued or h.preset >= 12 or
                (op.preset != null and h.preset != op.preset.?)) return error.StaleS2EffectOwner;
            return h;
        }
        return error.MissingS2EffectPrior;
    }

    fn leased(op: *const Op, slot: *?Handle) !*Handle {
        const h = try op.bind(slot);
        const lease = h.lease orelse return error.StaleS2EffectOperation;
        if (lease.operation != op.issued or lease.revision != op.revision) return error.StaleS2EffectOperation;
        return h;
    }

    fn nextRevision(op: *Op, h: *Handle) void {
        op.revision += 1;
        h.lease.?.revision = op.revision;
    }

    /// Exactly one native opcode callback. True once for completion. A
    /// caller may only promote material_ready from its installed source
    /// sprite lease; opening isn't the owner of that material or audio.
    pub fn step(op: *Op, slot: *?Handle, material_ready: bool) !bool {
        switch (op.state) {
            .phase0 => {
                // A9348 / A9914 allocates and rewinds, not the create or free.
                // Reject overlapping open or a foreign live actor before work.
                if (slot.*) |h| {
                    if (!std.meta.eql(op.key, h.key) or h.issued == 0 or h.preset >= 12) return error.StaleS2EffectOwner;
                    if (op.preset != null or h.lease != null) return error.OverlappingS2ActorEffect;
                    op.expected = h.issued;
                    op.frames = h.preset; // retain exact target specialization
                }
                op.state = .borrow;
                return false;
            },
            .borrow => {
                if (op.preset) |preset| {
                    if (!material_ready) return error.UnboundS2EffectMaterial;
                    if (slot.* != null) return error.OverlappingS2ActorEffect;
                    var next: Handle = .{ .key = op.key, .issued = op.issued, .preset = preset };
                    switch (preset) {
                        3 => {
                            // A97CC..A9828: start X at 10 and actor Y offset at 20.
                            next.scale_x = 10;
                            next.offset_y = 20;
                            op.state = .grow;
                        },
                        4 => {
                            // A9438..A9494: start Y at 500 and actor Y offset at −10.
                            next.scale_y = 500;
                            next.offset_y = -10;
                            op.state = .grow;
                        },
                        5 => {
                            // A9560..A95E8: both axes and temporary X offset zero.
                            next.scale_x = 0;
                            next.scale_y = 0;
                            next.offset_y = 16;
                            op.state = .grow;
                        },
                        0...2, 6...11 => op.state = .done, // A93D0 direct constructor
                        else => unreachable,
                    }
                    if (op.state != .done) next.lease = .{ .operation = op.issued, .revision = op.revision };
                    slot.* = next;
                    op.expected = op.issued;
                    return op.state == .done;
                }
                const old = try op.bind(slot);
                if (old.preset != op.frames) return error.StaleS2EffectOwner;
                if (old.lease != null) return error.OverlappingS2ActorEffect;
                switch (old.preset) {
                    // A99B8..DC: allocate close counter with independent
                    // scale 4096. The sprite scale does not change yet.
                    2...5 => {
                        old.offset_x = 0;
                        old.offset_y = 0;
                        old.lease = .{ .operation = op.issued, .revision = op.revision };
                        op.state = .shrink;
                        return false;
                    },
                    0, 1, 6...11 => {
                        // A9A94 destroys the exact actor sprite owner.
                        slot.* = null;
                        op.state = .done;
                        return true;
                    },
                    else => unreachable,
                }
            },
            .grow => {
                const h = try op.leased(slot);
                switch (h.preset) {
                    3 => {
                        h.offset_y -= 4;
                        h.scale_x += 100;
                        if (h.offset_y == 0) op.state = .expand;
                    },
                    4 => {
                        h.offset_y += 1;
                        h.scale_y = @min(h.scale_y + 440, 4096);
                        if (h.offset_y == 0) op.state = .release;
                    },
                    5 => {
                        // A9640 calls DDA9C(256*t). The signed /100 at
                        // A9648..64 truncates toward zero. These coefficients
                        // are the 16 resulting native integer offsets, not
                        // floating point approximations or an asset table.
                        const wave = [16]i8{ 0, 15, 28, 37, 40, 37, 28, 15, 0, -15, -28, -37, -40, -37, -28, -15 };
                        h.offset_y -= 1;
                        h.offset_x = wave[op.frames];
                        h.scale_x += 256;
                        h.scale_y += 256;
                        op.frames += 1;
                        if (h.offset_y == 0) {
                            h.offset_x = 0;
                            op.state = .release;
                        }
                    },
                    else => return error.StaleS2EffectOwner,
                }
                op.nextRevision(h);
            },
            .expand => {
                const h = try op.leased(slot);
                if (h.preset != 3) return error.StaleS2EffectOwner;
                const next = h.scale_x + 300;
                h.scale_x = @min(next, 4096);
                if (next > 4096) op.state = .release;
                op.nextRevision(h);
            },
            .shrink, .descend => {
                const h = try op.leased(slot);
                if (h.preset != op.frames) return error.StaleS2EffectOwner;
                if (op.state == .descend) h.offset_y += 1;
                op.scale -|= 440;
                h.scale_x = op.scale;
                h.scale_y = op.scale;
                if (op.scale < 2048) op.state = .descend;
                if (op.scale == 0) {
                    slot.* = null;
                    op.state = .done;
                    return true;
                }
                op.nextRevision(h);
            },
            .release => {
                const h = try op.leased(slot);
                h.lease = null;
                op.state = .done; // native clears fiber +75/+80, not actor+4C
                return true;
            },
            .done => return error.StaleS2EffectOperation,
        }
        return false;
    }
};

test "all authored presets allocate before creation and close the same real prior once" {
    const t = std.testing;
    const key: Key = .{ .visit = 1, .slot = 8, .owner = 71 };
    const grow = [_]u8{ 0, 0, 0, 17, 10, 16, 0, 0, 0, 0, 0, 0 };
    for (0..12) |i| {
        const preset: u8 = @intCast(i);
        var slot: ?Handle = null;
        var open = try Op.init(key, 1, preset, 1);
        try t.expect(!try open.step(&slot, false));
        try t.expect(slot == null);
        try t.expectError(error.UnboundS2EffectMaterial, open.step(&slot, false));
        try t.expectEqual(grow[i] == 0, try open.step(&slot, true));
        try t.expectEqual(preset, slot.?.preset);
        if (grow[i] > 0) {
            for (0..grow[i]) |_| try t.expect(!try open.step(&slot, true));
            try t.expect(try open.step(&slot, true)); // independent fiber work release
        }
        try t.expectEqual(@as(u16, 4096), slot.?.scale_x);
        try t.expectEqual(@as(u16, 4096), slot.?.scale_y);
        try t.expectEqual(@as(i8, 0), slot.?.offset_x);
        try t.expectEqual(@as(i8, 0), slot.?.offset_y);
        try t.expectError(error.StaleS2EffectOperation, open.step(&slot, true));

        var close = try Op.init(key, 0, null, 2);
        try t.expect(!try close.step(&slot, true));
        if (i >= 2 and i <= 5) {
            try t.expect(!try close.step(&slot, true));
            for (0..9) |_| try t.expect(!try close.step(&slot, true));
            try t.expectEqual(@as(u16, 136), slot.?.scale_y);
        }
        try t.expect(try close.step(&slot, true));
        try t.expect(slot == null);
        try t.expectError(error.StaleS2EffectOperation, close.step(&slot, true));
    }
}

test "absent or overwritten tagged actor effect cannot be acknowledged as a close" {
    const t = std.testing;
    const key: Key = .{ .visit = 1, .slot = 8, .owner = 71 };
    var slot: ?Handle = null;
    var absent = try Op.init(key, 0, null, 2);
    try t.expect(!try absent.step(&slot, true));
    try t.expectError(error.MissingS2EffectPrior, absent.step(&slot, true));
    slot = .{ .key = key, .issued = 1, .preset = 2 };
    try t.expectError(error.StaleS2EffectOwner, absent.step(&slot, true));

    var close = try Op.init(key, 0, null, 3);
    try t.expect(!try close.step(&slot, true));
    try t.expect(!try close.step(&slot, true));
    slot.?.issued = 4;
    try t.expectError(error.StaleS2EffectOwner, close.step(&slot, true));
    try t.expectEqual(@as(u64, 4), slot.?.issued);
}

test "copying issued work cannot spend the same actor transition twice" {
    const t = std.testing;
    const key: Key = .{ .visit = 2, .slot = 8, .owner = 71 };
    var slot: ?Handle = null;
    var open = try Op.init(key, 1, 3, 1);
    try t.expect(!try open.step(&slot, true));
    try t.expect(!try open.step(&slot, true));
    var open_copy = open;
    try t.expect(!try open.step(&slot, true));
    try t.expectError(error.StaleS2EffectOperation, open_copy.step(&slot, true));
    try t.expectEqual(@as(u16, 110), slot.?.scale_x);

    var close = try Op.init(key, 0, null, 2);
    try t.expectError(error.OverlappingS2ActorEffect, close.step(&slot, true));
    for (0..16) |_| try t.expect(!try open.step(&slot, true));
    try t.expect(try open.step(&slot, true));
    try t.expect(!try close.step(&slot, true));
    try t.expect(!try close.step(&slot, true));
    var close_copy = close;
    try t.expect(!try close.step(&slot, true));
    try t.expectError(error.StaleS2EffectOperation, close_copy.step(&slot, true));
    try t.expectEqual(@as(u16, 3656), slot.?.scale_x);
}
