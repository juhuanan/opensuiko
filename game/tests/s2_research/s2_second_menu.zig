//! SEC flags-zero manual command path, scoped to plain Riou and Jowy.
//! This owns the ten windows, the moving cursor and pending verbs, not actors, numbers,
//! RNG, statuses, or playback. It never writes to Actions.
const std = @import("std");
const form = @import("s2_ordinary_formations");
const Actions = form.actions.Actions;
const Bag = form.second_pilot.Bag;
const Window = @import("party_session").selector.Window;

const Pointer = struct {
    moving: bool = false,
    remaining: u8 = 0,

    fn move(p: *Pointer, duration: u8) void {
        p.* = .{ .moving = true, .remaining = duration };
    }

    fn tick(p: *Pointer) void {
        if (!p.moving) return;
        if (p.remaining != 0) p.remaining -= 1 else p.moving = false;
    }
};

pub const Phase = enum {
    opening,
    top_init,
    top_open,
    top_wait,
    top_cursor,
    top_enable,
    top,
    actor_scan,
    actor_pointer,
    actor_window,
    command_init,
    actor_command,
    target_pointer,
    attack_target,
    defend_init,
    defend_wait,
    group_init,
    group_wait,
    group_confirm,
    close_init,
    request_close,
    close_cleanup,
    close_return,
    prepared,
};

pub const Menu = struct {
    phase: Phase = .opening,
    ordinal: u32,
    held: u16,
    cursor: u8 = 0,
    actor: u8 = 0, // current COMPACT party row, not visual/physical order
    raw_commands: [6]?u8 = @splat(null), // +80 written by E744's verb edge
    commands: [6]?u8 = @splat(null), // finalized only by target or Defend callback
    targets: [6]?u8 = @splat(null), // native row +82: combined compact ID
    item_count: u8,
    windows: [10]Window,
    pointer: Pointer = .{},
    owner: *const Actions,
    generation: u64,
    n: u8,
    m: u8,
    actor_order: [2]u8,
    actor_index: u8 = 0,
    target_count: u8 = 0,
    target_ids: [6]u8 = @splat(0),

    pub fn startAt(actions: *Actions, rules: *const form.second_pilot.commands.Rules, bag: *const Bag, prior_ordinal: u32, prior_held: u16) !Menu {
        if (prior_ordinal == std.math.maxInt(u32) or actions.anchor != actions or actions.phase != .second_prepared or
            actions.generation == 0 or actions.flags != 0 or actions.n != 2 or actions.m == 0 or actions.m > 6 or actions.count != 0)
            return error.UnboundS2SecondMenu;
        var ids: std.StaticBitSet(85) = .empty;
        var highest_party: u8 = 0;
        var positions: std.StaticBitSet(7) = .empty;
        for (actions.people[0..actions.n], 0..) |p, i| {
            try p.validate(&ids, &positions);
            if ((p.cid != 1 and p.cid != 80) or p.defender.actor.status != 0 or p.defender.weapon_class != 1 or
                p.hp <= p.max_hp / 3 or actions.choices[i] != null or actions.party_turns[i].round_flags != 0)
                return error.UnboundS2SecondMenu;
            const level = p.level orelse return error.UnboundS2TopRunLabel;
            if (level == 0 or level > 99) return error.UnboundS2TopRunLabel;
            highest_party = @max(highest_party, level);
        }
        positions = .empty;
        var highest_enemy: u8 = 0;
        for (actions.enemies[0..actions.m], 0..) |e, i| {
            if (e.ref.compact != i or e.position == 0 or e.position > 6 or positions.isSet(e.position) or e.hp == 0 or e.status != 0)
                return error.UnboundS2SecondMenu;
            positions.set(e.position);
            if (!std.meta.eql(e.ref, try actions.b.actorAt(e.ref.ordinal, e.ref.physical)))
                return error.StaleS2SecondMenu;
            const variant = try actions.b.encounter.at(e.ref.ordinal);
            highest_enemy = @max(highest_enemy, actions.b.area.enemies[variant.slots[e.ref.physical].?.profile].level);
        }
        // 2D35C compares the highest current levels, and returns ordinary
        // zero before consulting encounter-strength ratios when the lead is
        // at most five. Other visible Run/Let Go labels remain unbound.
        if (@as(u16, highest_party) > @as(u16, highest_enemy) + 5)
            return error.UnboundS2TopRunLabel;
        // CCBC..CDB8 builds menu+26 by physical position, not compact ID.
        const actor_order: [2]u8 = if (actions.people[0].defender.actor.formation_slot < actions.people[1].defender.actor.formation_slot)
            .{ 0, 1 }
        else
            .{ 1, 0 };
        const item_count = try rules.menuCount(bag);
        var windows: [10]Window = undefined;
        for (&windows, rules.windows) |*w, spec| {
            const cell_h: i32 = switch (spec.kind) {
                0, 1 => 12,
                2 => 10,
                else => return error.UnboundS2SecondMenu,
            };
            w.* = try Window.init(.{
                .x = spec.x,
                .y = spec.y,
                .w = @as(i32, spec.w_cells) * 8,
                .h = @as(i32, spec.h_cells) * cell_h,
            });
        }
        return .{
            .owner = actions,
            .generation = actions.generation,
            .ordinal = prior_ordinal,
            .held = prior_held,
            .n = actions.n,
            .m = actions.m,
            .actor = actor_order[0],
            .actor_order = actor_order,
            .item_count = item_count,
            .windows = windows,
        };
    }

    pub fn needsStatusClose(self: *const Menu) bool {
        return self.phase == .request_close;
    }

    fn vertical(pos: u8, count: u8, press: u16) u8 {
        return switch (press & 0x5000) {
            0x1000 => (pos + count - 1) % count,
            0x4000 => (pos + 1) % count,
            else => pos,
        };
    }

    fn beginAttack(self: *Menu, actions: *const Actions) !void {
        self.target_count = 0;
        // SEC CDE0 constructs front 3,2,1 then rear 6,5,4; 3807C
        // applies live reach. Here the flags-zero class-1 branch has no rear targets.
        for ([_]u8{ 3, 2, 1 }) |position| {
            for (actions.enemies[0..self.m], 0..) |e, i| {
                if (e.position != position or e.hp == 0 or e.status & 0x04a00000 != 0) continue;
                self.target_ids[self.target_count] = self.n + @as(u8, @intCast(i));
                self.target_count += 1;
            }
        }
        if (self.target_count == 0) return error.UnboundS2CommandTarget;
        self.cursor = 0;
    }

    fn commitActor(self: *Menu, command: u8, target: ?u8) void {
        self.commands[self.actor] = command;
        self.targets[self.actor] = target;
        self.actor_index += 1;
        self.cursor = 0;
        self.phase = .actor_scan;
    }

    fn windowsClosing(self: *const Menu) bool {
        for (self.windows) |w| if (w.phase == .closing) return true;
        return false;
    }

    fn closeOpen(self: *Menu, duration: u8) void {
        for (&self.windows) |*w| w.closeFor(duration);
    }

    /// The host calls once per native dispatch, with unprocessed held bits.
    /// Clearing the native final windows/status work is an observed input,
    /// not a delay. A separate Yes, closure, and the native cleanup/return
    /// callbacks must finish before the host may consume any command.
    pub fn tick(self: *Menu, actions: *Actions, ordinal: u32, held: u16, status_closed: bool) !void {
        if (self.owner != actions or actions.anchor != actions or actions.generation != self.generation or
            actions.phase != .second_prepared or actions.count != 0 or actions.flags != 0 or
            actions.n != self.n or actions.m != self.m or self.ordinal == std.math.maxInt(u32) or ordinal != self.ordinal + 1 or
            self.phase == .prepared)
            return error.StaleS2SecondMenu;

        var next = self.*;
        const press = held & ~self.held;
        // A portable tap is not a native long-direction sampler or a
        // compound command. Their priority/repeat would alter this menu
        // and the draw-bearing resident cadence; never play them as a tap.
        if (held & ~@as(u16, 0xf055) != 0 or @popCount(press) > 1 or held & self.held & 0xf000 != 0)
            return error.UnboundS2CompoundInput;
        const confirm = press & 0x44 != 0;
        const cancel = press & 0x11 != 0;
        next.ordinal = ordinal;
        next.held = held;

        switch (self.phase) {
            .opening => next.phase = .top_init, // CBE8 constructs ten closed handles.
            .top_init => next.phase = .top_open, // CF9C sub0.
            .top_open => {
                // CF9C sub1 requests the first three actual windows; the
                // ordinary post-handler pass clock starts them on this call.
                for (next.windows[0..3]) |*w| w.openFor(12);
                next.phase = .top_wait;
            },
            .top_wait => {
                // CF9C sub2 observes the flag before this call's update.
                var all = true;
                for (self.windows[0..3]) |w| all = all and w.phase == .open;
                if (all) next.phase = .top_cursor;
            },
            .top_cursor => {
                // D0FC sub0 asks for an open window, then installs its
                // zero-cursor on a separate dispatch (D1A8).
                if (self.windows[2].phase != .open) return error.StaleS2SecondMenu;
                next.phase = .top_enable;
            },
            .top_enable => {
                if (self.windows[2].phase != .open) return error.StaleS2SecondMenu;
                next.cursor = 0;
                next.phase = .top; // D0FC sub1; sub2 can now see input.
            },
            .top => {
                // D0FC sub2: see the rendered cursor before taking edges.
                if (confirm) {
                    if (self.cursor != 0) return error.UnboundS2TopChoice;
                    next.phase = .actor_scan;
                    next.cursor = 0;
                } else if (cancel) return error.UnboundS2TopChoice else next.cursor = vertical(self.cursor, 4, press);
            },
            .actor_scan => {
                // E3BC sub0 closes the top choice handle and scans the menu
                // +26 cursor map. It loads each compact ID from that map.
                next.windows[2].closeFor(12);
                if (self.actor_index == self.n) {
                    next.windows[3].closeFor(12);
                    next.phase = .group_init;
                } else {
                    next.actor = self.actor_order[self.actor_index];
                    if (self.commands[next.actor] != null) return error.StaleS2SecondMenu;
                    next.cursor = 0;
                    next.windows[3].openFor(8);
                    next.phase = .actor_pointer;
                }
            },
            .actor_pointer => if (!self.pointer.moving) {
                // E3BC sub1 separately checks the shared pointer busy bit.
                next.phase = .actor_window;
            },
            .actor_window => if (self.windows[3].phase == .open) {
                next.phase = .command_init; // E3BC sub2 installs E744.
            },
            .command_init => {
                // E744 sub0 visits the already opened panel in the forward path.
                next.windows[3].openFor(8);
                if (self.windows[3].phase == .open) next.phase = .actor_command;
            },
            .actor_command => {
                // E744 sub1: confirm precedes cancel and directional input.
                if (confirm) switch (self.cursor) {
                    0 => {
                        try next.beginAttack(actions);
                        next.raw_commands[self.actor] = 0; // 2E8BC writes +80 before 2E910.
                        next.pointer.move(8);
                        next.windows[3].closeFor(8);
                        next.phase = .target_pointer;
                    },
                    1 => {
                        next.raw_commands[self.actor] = 1; // 2E8BC; 31164 reasserts on acceptance.
                        next.phase = .defend_init;
                    },
                    else => return error.UnboundS2ActorChoice,
                } else if (cancel) {
                    return error.UnboundS2ActorBacktrack;
                } else switch (press & 0x5000) {
                    0x4000 => if (self.cursor == 0) {
                        next.cursor = 1;
                    } else return error.UnboundS2ActorChoice,
                    0x1000 => if (self.cursor == 1) {
                        next.cursor = 0;
                    } else return error.UnboundS2ActorChoice,
                    else => {},
                }
            },
            .target_pointer => if (!self.pointer.moving) {
                next.phase = .attack_target; // 30E80 sub0 observes +1 bit1.
            },
            .attack_target => {
                if (confirm) {
                    if (self.raw_commands[self.actor] != 0 or self.cursor >= self.target_count) return error.UnboundS2CommandTarget;
                    const raw = self.target_ids[self.cursor];
                    const e = actions.enemies[raw - self.n];
                    if (e.hp == 0 or e.status != 0 or e.position > 3) return error.UnboundS2CommandTarget;
                    next.commitActor(0, raw);
                } else if (cancel) {
                    // 31034 has its own pointer trip and actor-window
                    // reentry. This forward-only menu does not take it.
                    return error.UnboundS2TargetBacktrack;
                } else switch (press & 0xf000) {
                    0x1000, 0x4000 => next.cursor = vertical(self.cursor, self.target_count, press),
                    // 38820 cannot change a front target to another front
                    // target; 388B0 considers eligible rear columns only.
                    // No rear row is eligible in this class-1 flags-zero path.
                    else => {},
                }
            },
            .defend_init => next.phase = .defend_wait, // 310EC sub0.
            .defend_wait => if (!self.pointer.moving) {
                if (self.raw_commands[self.actor] != 1) return error.UnpreparedS2Commands;
                next.commitActor(1, null); // 310EC sub1 writes +80=1.
            },
            .group_init => {
                // EDF8 sub0 closes all open handles, then opens handle 6.
                next.closeOpen(12);
                next.windows[6].openFor(12);
                next.cursor = 0;
                next.phase = .group_wait;
            },
            .group_wait => if (self.windows[6].phase == .open) {
                next.cursor = 0;
                next.phase = .group_confirm; // EDF8 sub1 → sub2.
            },
            .group_confirm => {
                // EFB4 accepts only raw Yes=0 on this admitted path.
                if (confirm and self.cursor == 0) {
                    for (self.commands[0..self.n]) |command| if (command == null) return error.UnpreparedS2Commands;
                    next.windows[6].closeFor(12);
                    next.phase = .close_init;
                } else if (confirm or cancel) {
                    return error.UnboundS2GroupBacktrack;
                } else next.cursor = vertical(self.cursor, 2, press);
            },
            .close_init => {
                next.closeOpen(12);
                next.phase = .request_close; // FA18 sub0.
            },
            .request_close => {
                // FA18 sub1: observe all actual closing flags plus the
                // independent nested status callback's release. The host
                // advances +156 from 1 to 2 on these visits, even while busy.
                if (!self.windowsClosing() and status_closed) next.phase = .close_cleanup;
            },
            .close_cleanup => next.phase = .close_return, // FA18 sub2 installs 99.
            .close_return => next.phase = .prepared, // FA18 99 returns 0; CB30 queues 3E68C.
            .prepared => unreachable,
        }
        // For ordinary result=-1, CB30's caller advances live handles in
        // reverse order, then the separate pointer. The return=0 path
        // changes callback ownership instead of running that update pass.
        if (next.phase != .prepared) {
            var i = next.windows.len;
            while (i != 0) {
                i -= 1;
                next.windows[i].tick();
            }
            next.pointer.tick();
        }
        self.* = next;
    }
};
