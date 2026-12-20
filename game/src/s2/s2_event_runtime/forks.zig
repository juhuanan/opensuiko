//! Native S2 event-script fork and child-fiber execution helpers.
const std = @import("std");
const program = @import("s2_program_args");
const packet_mod = @import("packet.zig");
const types_mod = @import("types.zig");

const RoomEvents = packet_mod.RoomEvents;
const Fiber = types_mod.Fiber;
const NativeChild = types_mod.NativeChild;
const NativeFork = types_mod.NativeFork;

pub fn checkNativeChild(self: anytype, room: *const RoomEvents, f: *const Fiber) !NativeChild {
    const c = f.native_child orelse return error.UnboundS2ForkChild;
    const owner = f.child_of orelse return error.UnboundS2ForkChild;
    const end: usize = c.span.end_pc;
    if (c.visit != self.room_visit or c.parent >= self.fibers.len or c.generation == 0 or
        f.event_index != 0xffff or f.trigger_mask != 0x80 or
        owner >= room.events.len or !std.mem.eql(u8, f.script_hex, room.events[owner].script_hex) or
        end > f.byteLen() or end < 2 or f.pc != c.cursor or f.pc < c.span.start_pc or f.pc >= end)
        return error.UnboundS2ForkChild;
    return c;
}

pub fn stopNativeChild(self: anytype, fi: usize, err: anyerror) void {
    self.fibers[fi].actor_hold = err;
    self.actor_hold = err;
}

pub fn endNativeChild(self: anytype, room: *const RoomEvents, fi: usize) !void {
    const f = &self.fibers[fi];
    const c = try checkNativeChild(self, room, f);
    if (f.pc + 2 != c.span.end_pc or f.fork != null) return error.UnboundS2ForkChildEnd;
    const parent = &self.fibers[c.parent];
    // A valid parent may already have released while this child runs.
    // If it still watches this exact issue, leave a terminal receipt so
    // native reuse of the just-freed slot cannot impersonate this child.
    if (parent.fork) |*fork| if (fork.generation == c.generation and fork.visit == c.visit) {
        if (c.ordinal >= fork.site.body.fork.children.len or fork.children[c.ordinal].slot != fi)
            return error.UnboundS2ForkChild;
        fork.children[c.ordinal].ended = true;
    };
    f.pc += 2;
    f.active = false;
}

pub fn nativeChildOpcode(self: anytype, room: *const RoomEvents, f: *const Fiber, op: u8) !void {
    const c = try checkNativeChild(self, room, f);
    const end = @as(usize, c.span.end_pc) - 2;
    if (f.pc >= end) return error.UnboundS2ForkChildEnd;
    switch (op) {
        // Resident actor operations don't index the child's FFFF event
        // descriptor. Only source-bound spans, never an arbitrary tail.
        2, 3, 4, 5, 0x2b, 0x30, 0x31 => {
            if ((op == 4 or op == 0x2b or op == 0x30) and self.packet.actor_motion == null) return error.UnboundS2ForkChildOpcode;
            const rows = self.packet.actor_paths orelse return error.UnboundS2ActorPath;
            const op_site = program.actor_paths.lookup(rows, room.room_id, f.child_of.?, f.pc) orelse return error.UnboundS2ActorPath;
            if (!op_site.matches(f.script_hex, room.room_id, f.child_of.?, f.pc) or op_site.after() > end)
                return error.UnboundS2ActorPath;
        },
        // The existing show/hide handlers only model physical NPCs.
        0, 1 => {
            if (end - f.pc < 2) return error.UnboundS2ForkChildOpcode;
            const slot = f.peekByte(f.pc + 1) orelse return error.UnboundS2ForkChildOpcode;
            if (slot < 8 or slot >= self.actors.len or !self.actors[slot].present)
                return error.UnboundS2ForkChildOpcode;
        },
        8 => {},
        0x48 => {
            const rows = self.packet.actor_effects orelse return error.UnboundS2ForkChildOpcode;
            const s = program.effects.lookup(rows, room.room_id, f.child_of.?, f.pc) orelse return error.UnboundS2ActorEffectSite;
            if (s.after() > end or !s.matches(f.script_hex, room.room_id, f.child_of.?, f.pc)) return error.UnboundS2ActorEffectSite;
        },
        0x49 => if (end - f.pc < 2) return error.UnboundS2ForkChildOpcode,
        else => return error.UnboundS2ForkChildOpcode,
    }
}

// 8009DEFC..DF38: the active wait's PC remains at its opcode until
// the native poll count equals the literal, including count zero.
pub fn stepNativeChildWait(f: *Fiber) bool {
    if (f.native_child_wait == f.peekByte(f.pc + 1).?) {
        f.native_child_wait = 0;
        f.pc += 2;
        return true;
    }
    f.native_child_wait += 1;
    return false;
}

pub fn stepNativeFork(self: anytype, room: *const RoomEvents, fiber_idx: u8, site: *const program.actor_paths.Site) !bool {
    if (fiber_idx >= self.fibers.len or self.current_room != room or self.packet.findRoom(room.room_id) != room or site.body != .fork)
        return error.UnboundS2ActorFork;
    const f = &self.fibers[fiber_idx];
    const source_event = f.child_of orelse f.event_index;
    const rows = self.packet.actor_paths orelse return error.UnboundS2ActorFork;
    if (!f.active or f.fast_mode or f.fork_remaining != 0 or source_event >= room.events.len or
        !std.mem.eql(u8, room.events[source_event].script_hex, f.script_hex) or
        program.actor_paths.lookup(rows, room.room_id, source_event, f.pc) != site or
        !site.matches(f.script_hex, room.room_id, source_event, f.pc)) return error.UnboundS2ActorFork;
    if (f.child_of != null) {
        const outer = try checkNativeChild(self, room, f);
        if (site.after() > outer.span.end_pc - 2) return error.UnboundS2ActorFork;
    }
    const layout = site.body.fork;
    if (f.fork) |*fork| {
        if (fork.site != site or fork.visit != self.room_visit or fork.generation == 0) return error.UnboundS2ActorFork;
        var waiting = false;
        for (layout.children, fork.children[0..layout.children.len], 0..) |span, *watch, i| {
            if (watch.departed) continue;
            // 800A86D0..8708: even if the last child first leaves its PC
            // on this poll, the parent must wait for its next poll.
            waiting = true;
            if (watch.ended) {
                watch.departed = true;
                continue;
            }
            if (watch.slot >= self.fibers.len) return error.UnboundS2ForkChild;
            const child = &self.fibers[watch.slot];
            const proof = try checkNativeChild(self, room, child);
            if (!child.active or child.child_of != source_event or
                proof.generation != fork.generation or proof.parent != fiber_idx or proof.ordinal != i or
                !std.meta.eql(proof.span, span)) return error.UnboundS2ForkChild;
            if (child.pc != span.start_pc) {
                // 800A86EC..8708 only watches the first PC. A later
                // unsupported opcode neither erases that departure nor
                // gains permission to execute when this parent releases.
                watch.departed = true;
            } else if (child.actor_hold != null) return error.UnboundS2ForkChild;
        }
        if (waiting) return false;
        f.fork = null;
        f.pc = site.after(); // 800A874C..87CC; skip the structural 32
        return true;
    }

    // 800A85A4..8624: all children are real separate fiber slots, in
    // lowest-free order. Preflight the full allocation before committing.
    var free: [34]u8 = undefined;
    var n: usize = 0;
    for (&self.fibers, 0..) |*candidate, i| {
        if (candidate.active) continue;
        free[n] = @intCast(i);
        n += 1;
        if (n == layout.children.len) break;
    }
    if (n != layout.children.len) return error.S2ForkFiberCapacity;
    const generation = std.math.add(u64, self.next_fork_generation, 1) catch return error.S2ForkGenerationExhausted;
    var work: NativeFork = .{ .site = site, .visit = self.room_visit, .generation = generation };
    const script = f.script_hex;
    const script_bytes = f.script_bytes;
    for (layout.children, free[0..n], 0..) |span, slot, ordinal| {
        work.children[ordinal].slot = slot;
        self.fibers[slot] = .{
            .active = true,
            .event_index = 0xffff,
            .trigger_mask = 0x80,
            .script_hex = script,
            .script_bytes = script_bytes,
            .pc = span.start_pc,
            .child_of = source_event,
            .native_child = .{ .parent = fiber_idx, .generation = generation, .visit = self.room_visit, .ordinal = @intCast(ordinal), .span = span, .cursor = span.start_pc },
        };
    }
    self.next_fork_generation = generation;
    f.fork = work;
    return false;
}
